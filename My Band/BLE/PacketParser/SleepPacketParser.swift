import Foundation

// MARK: - SleepDetailsParser
//
// Parses the binary sleep file returned by Mi Band 10. Faithful port of GadgetBridge
// SleepDetailsParser.java (XiaomiActivityFileFetcher → SleepDetailsParser).
//
// File layout (received from activity characteristic after CRC-32 validation):
//
//   [0..6]   XiaomiActivityFileId (7 bytes)
//   [7]      padding (expect 0x00)
//   [...]    header bitmask: 1 byte (versions 1–4) or 2 bytes (version 5).
//            validData(header, i) gates whether optional field `i` is present.
//   then, in order (each gated/sized by version + header bits):
//     isAwake (u8), bedTime (u32 LE), wakeupTime (u32 LE),
//     sleepQuality (v≥4), bedTime2/wakeupTime2 block (v≥5),
//     Heart-rate section, SpO₂ section, snore section (v≥3),
//     then interleaved stage packets.
//
// Each section: [unit: u16 LE][count: u16 LE]([firstRecordTime: u32 LE] if v≥2)[samples].
//   HR/SpO₂ samples are one u8 each; sample i timestamp = firstRecordTime + unit·i (seconds).
//   Snore samples are 4 bytes each (skipped).
//
// Stage packet header (17 bytes):
//   [0..3]   magic = 0xFFFCFAFB read **little-endian** → on-wire bytes FB FA FC FF
//   [4]      headerLen (= 17)
//   [5..12]  ts (Int64 LE, seconds for types 16/17)
//   [13]     parity
//   [14]     type
//   [15..16] dataLen (UInt16 **big-endian**)
//   [17..]   payload (dataLen bytes, big-endian fields)
//
// Stage packet types: 16 = summary, 17 = stages. Types 2/3/9/12/13/14/15/18 are flag-only
// (no payload). Type 1 is beat-to-beat intervals (`HeartRateVariability`): ts in milliseconds = the
// block's first beat, then one u8 per interval in 10 ms units; a block spans ~600 s. HR still comes
// from the header HR section. A file carries one 16 + 17 pair per re-scoring of the night; see
// `latestRevisionWins`.
//
// Type 17 entries are UInt16 BE: bits[15:12] = stage, bits[11:0] = duration_minutes of
// that stage. The stage starts at the running cursor; the cursor advances by the duration.
// Stage codes: 0 awake · 1 light · 2 deep · 3 rem · 4 not-sleeping (skipped).

struct ParsedSleep {
    var sessions: [SleepSession] = []
    var heartRates: [(date: Date, bpm: Int)] = []
    var spo2: [(date: Date, pct: Int)] = []
    /// isAwake header byte (0x08 only): 0 while the night is open, non-zero once the band closed it.
    var awakeFlag: Int?
    /// Type-1 blocks, one per start, in time order.
    var beatWindows: [BeatWindow] = []

    /// The sessions and sleep HR/SpO₂ dated inside `range`; a corrupt header stamps them outside it.
    func inRange(_ range: ClosedRange<Date>) -> (sessions: [SleepSession], vitals: [ActivityMinuteSample]) {
        let sessions = sessions.filter { range.contains($0.startDate) && range.contains($0.endDate) }
        let vitals = (heartRates.map { ActivityMinuteSample(date: $0.date, heartRate: $0.bpm) }
            + spo2.map { ActivityMinuteSample(date: $0.date, spo2: $0.pct) })
            .filter { range.contains($0.date) }
        return (sessions, vitals)
    }
}

enum SleepDetailsParser {

    private static let stagePacketLen = 17

    // MARK: - Public API

    /// Parses a complete, CRC-validated sleep file. `meta.version` selects the header layout.
    static func parse(_ data: Data, meta: XiaomiActivityFileMeta) -> ParsedSleep {
        var result = ParsedSleep()
        guard data.count > 4 else { return result }

        let version = meta.version
        // The header layout is only known for 1–5 (GadgetBridge rejects the rest too). Guessing
        // misreads every offset after it, and the HR/SpO₂ sections would then write garbage to Health.
        guard (1...5).contains(version) else { return result }
        let headerSize = version == 5 ? 2 : 1

        // Strip trailing CRC-32 before parsing fixed-length sections.
        let r = LEReader(Data(data.dropLast(4)))
        r.skip(7)                              // fileId
        _ = r.u8()                             // padding (expected 0)

        var header = [UInt8]()
        for _ in 0 ..< headerSize { header.append(r.u8()) }

        var headerIdx = 0
        result.awakeFlag = Int(r.u8()); headerIdx += 1   // isAwake
        let bedTime = Int(r.i32()); headerIdx += 1
        let wakeupTime = Int(r.i32()); headerIdx += 1

        if version >= 4 {
            if validData(header, headerIdx) { _ = r.u8() }   // sleepQuality
            headerIdx += 1
        }
        if version >= 5 {
            r.skip(9)
            _ = r.i32()                        // bedTime2
            _ = r.i32()                        // wakeupTime2
            // Takes bits 4..7 of header[0]; HR is bit 8, SpO₂ bit 9, snore bit 10 (real header DF C0).
            headerIdx += 4
        }

        // Heart-rate samples recorded during sleep — the data Apple Health's sleep
        // "Comparisons" tab correlates against the sleep window.
        if validData(header, headerIdx) {
            result.heartRates = readSamples(r, version: version, bedTime: bedTime, range: 30...250)
                .map { (date: $0.0, bpm: $0.1) }
        }
        headerIdx += 1

        // SpO₂ samples during sleep.
        if validData(header, headerIdx) {
            result.spo2 = readSamples(r, version: version, bedTime: bedTime, range: 50...100)
                .map { (date: $0.0, pct: $0.1) }
        }
        headerIdx += 1

        // Snore section (v≥3) — 4 bytes/sample, skipped.
        if version >= 3 {
            if validData(header, headerIdx) {
                _ = r.u16()                    // unit
                let count = Int(r.u16())
                if count > 0 {
                    if version >= 2 { _ = r.i32() }
                    r.skip(count * 4)
                }
            }
            headerIdx += 1
        }

        // Stage packets.
        guard bedTime > 0, wakeupTime > bedTime else { return result }
        let sessionStart = Date(timeIntervalSince1970: TimeInterval(bedTime))
        let sessionEnd   = Date(timeIntervalSince1970: TimeInterval(wakeupTime))

        var revisions: [Revision] = []
        var beatBlocks: [Int64: BeatWindow] = [:]
        var summaryMinutes: (sleep: Int, deep: Int, light: Int, rem: Int, wake: Int)?
        // Type 2 / type 3 bound each stretch the band detected as asleep (ts in ms). A night the band
        // closes without ever scoring keeps only these: its summary total stops at the first stretch.
        var segmentStart: Int64?
        var segments: [Range<Date>] = []
        // A stage packet stamped far outside the night is a misread (an empty one was seen stamped
        // three days early); widening the session to enclose it would make writeSleep clear the gap.
        // Dropped whole before reconciling, so it never claims a stretch from a valid revision.
        let plausible = sessionStart.addingTimeInterval(-6 * 3600) ... sessionEnd.addingTimeInterval(6 * 3600)

        while r.remaining >= stagePacketLen {
            guard scanForStageMagic(r) else { break }   // leaves cursor after the 4 magic bytes
            guard r.remaining >= 13 else { break }

            _ = r.u8()                          // headerLen (== 17)
            let ts = r.i64()                    // LE; milliseconds for types 1, 2 and 3, seconds for the others
            _ = r.u8()                          // parity
            let type = Int(r.u8())
            let dataLen = (Int(r.u8()) << 8) | Int(r.u8())   // big-endian

            if type == 2 { segmentStart = ts }
            if type == 3, let start = segmentStart {
                segmentStart = nil
                let from = Date(timeIntervalSince1970: TimeInterval(start) / 1000)
                let to = Date(timeIntervalSince1970: TimeInterval(ts) / 1000)
                if from < to, plausible.contains(from), plausible.contains(to) { segments.append(from ..< to) }
            }
            // Flag-only packets: the dataLen bytes are flags, no payload follows.
            if [0x2, 0x3, 0x9, 0xC, 0xD, 0xE, 0xF, 0x12].contains(type) { continue }
            guard dataLen >= 0, r.remaining >= dataLen else { break }
            let payload = r.read(dataLen)

            switch type {
            case 1:
                let start = Date(timeIntervalSince1970: TimeInterval(ts) / 1000)
                guard plausible.contains(start), !payload.isEmpty else { break }
                beatBlocks[ts] = BeatWindow(start: start, intervalsMs: payload.map { Int($0) * 10 })
            case 16: summaryMinutes = parseSleepSummary(payload)
            case 17:
                let revision = parseSleepStages(payload, base: TimeInterval(ts))
                guard !revision.phases.isEmpty, plausible.contains(revision.start) else { break }
                revisions.append(revision)
            default: break
            }
        }
        result.beatWindows = beatBlocks.keys.sorted().compactMap { beatBlocks[$0] }

        // A re-scoring stamped before bedTime is a stray when another starts at or after it, dropped so
        // it can't override that scoring; with none there, it is the night itself and is kept.
        let scored = revisions.contains { $0.start >= sessionStart }
            ? revisions.filter { $0.start >= sessionStart } : revisions
        let stages = sanitizeStages(latestRevisionWins(scored).compactMap { clip($0, to: plausible) })
        if let first = stages.first, let last = stages.last {
            // Widened to enclose every phase: the session is the range writeSleep clears, so a
            // phase outside it would survive a rewrite next to its replacement.
            result.sessions = [SleepSession(startDate: min(sessionStart, first.startDate),
                                            endDate: max(sessionEnd, last.endDate),
                                            phases: stages, rawDataHash: hashOf(data))]
        } else if let s = summaryMinutes {
            var phases = buildPhasesFromSummary(start: sessionStart,
                                                deepMin: s.deep, lightMin: s.light,
                                                remMin: s.rem, wakeMin: s.wake)
            // A short nap the band closed carries only its total, unstaged; while the night is still
            // open the same shape is a night not yet scored, so it stays without a session.
            if phases.isEmpty, s.sleep > 0, result.awakeFlag != 0 {
                let stretches = Set(segments).sorted { $0.lowerBound < $1.lowerBound }
                phases = stretches.isEmpty
                    ? [SleepPhase(startDate: sessionStart,
                                  endDate: sessionStart.addingTimeInterval(TimeInterval(s.sleep * 60)),
                                  type: .unspecified)]
                    : stretches.map { SleepPhase(startDate: $0.lowerBound, endDate: $0.upperBound, type: .unspecified) }
            }
            // Widened to enclose every phase, as above: a marker stretch can start before bedtime.
            if let first = phases.first, let lastEnd = phases.map(\.endDate).max() {
                result.sessions = [SleepSession(startDate: min(sessionStart, first.startDate),
                                                endDate: max(sessionEnd, lastEnd),
                                                phases: phases, rawDataHash: hashOf(data))]
            }
        }
        return result
    }

    // MARK: - HR / SpO₂ section

    private static func readSamples(_ r: LEReader, version: Int, bedTime: Int,
                                    range: ClosedRange<Int>) -> [(Date, Int)] {
        let unit = Int(r.u16())
        let count = Int(r.u16())
        guard count > 0 else { return [] }
        let rawFirst = version >= 2 ? Int(r.u32()) : bedTime
        let first: Int
        if rawFirst > 1_500_000_000 {
            first = rawFirst
        } else if bedTime > 1_500_000_000 && rawFirst > 0 && rawFirst < 86400 {
            let bedDate = Date(timeIntervalSince1970: TimeInterval(bedTime))
            let dayStart = Calendar.current.startOfDay(for: bedDate).timeIntervalSince1970
            first = Int(dayStart) + rawFirst
        } else {
            first = bedTime
        }
        var out: [(Date, Int)] = []
        out.reserveCapacity(count)
        for i in 0 ..< count {
            let v = Int(r.u8())
            guard range.contains(v) else { continue }
            let sampleTime = TimeInterval(first + unit * i)
            guard sampleTime > 1_500_000_000 else { continue }
            out.append((Date(timeIntervalSince1970: sampleTime), v))
        }
        return out
    }

    // MARK: - Stage packet magic finder
    //
    // Sliding 4-byte search for FB FA FC FF (0xFFFCFAFB little-endian), matching
    // GadgetBridge readStagePacketHeader. Leaves the cursor just past the magic.

    private static func scanForStageMagic(_ r: LEReader) -> Bool {
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0, b3: UInt8 = 0
        var filled = 0
        while r.remaining > 0 {
            b0 = b1; b1 = b2; b2 = b3; b3 = r.u8()
            filled += 1
            if filled >= 4 && b0 == 0xFB && b1 == 0xFA && b2 == 0xFC && b3 == 0xFF { return true }
        }
        return false
    }

    // MARK: - Type 0x11 (17): Sleep stages

    /// The revision spans every entry, including the not-sleeping ones it drops: that stretch is
    /// still the band's latest verdict, and an older revision must not fill it.
    private static func parseSleepStages(_ data: Data, base: TimeInterval) -> Revision {
        let start = Date(timeIntervalSince1970: base)
        guard data.count >= 2 else { return Revision(start: start, end: start, phases: []) }
        var phases: [SleepPhase] = []
        var cursor = base
        let count = data.count / 2

        for idx in 0 ..< count {
            let word        = data.readUInt16BE(at: idx * 2)
            let stageRaw    = UInt8(word >> 12)        // bits [15:12]
            let durationMin = Int(word & 0x0FFF)       // bits [11:0]

            let start = Date(timeIntervalSince1970: cursor)
            cursor += TimeInterval(durationMin * 60)
            let end = Date(timeIntervalSince1970: cursor)

            guard end > start else { continue }        // zero-length marker

            let stage: SleepPhaseType
            switch stageRaw {
            case 0: stage = .awake
            case 1: stage = .light
            case 2: stage = .deep
            case 3: stage = .rem
            default: continue                           // 4 = not sleeping, others
            }
            phases.append(SleepPhase(startDate: start, endDate: end, type: stage))
        }
        return Revision(start: start, end: Date(timeIntervalSince1970: cursor), phases: phases)
    }

    // MARK: - Type 0x10 (16): Sleep summary
    //
    //   byte[0]:   (sleep_index << 4) | wake_count
    //   [1..2]:    sleep_duration (minutes, UInt16 BE)
    //   [3..4]:    wake_duration
    //   [5..6]:    light_duration
    //   [7..8]:    rem_duration
    //   [9..10]:   deep_duration

    private static func parseSleepSummary(_ data: Data) -> (sleep: Int, deep: Int, light: Int, rem: Int, wake: Int)? {
        guard data.count >= 11 else { return nil }
        return (
            sleep: Int(data.readUInt16BE(at: 1)),
            deep:  Int(data.readUInt16BE(at: 9)),
            light: Int(data.readUInt16BE(at: 5)),
            rem:   Int(data.readUInt16BE(at: 7)),
            wake:  Int(data.readUInt16BE(at: 3))
        )
    }

    // MARK: - Fallback: synthesise phases from the summary durations

    fileprivate static func buildPhasesFromSummary(
        start: Date, deepMin: Int, lightMin: Int, remMin: Int, wakeMin: Int
    ) -> [SleepPhase] {
        var phases: [SleepPhase] = []
        var cursor = start

        func add(_ type: SleepPhaseType, minutes: Int) {
            guard minutes > 0 else { return }
            let end = cursor.addingTimeInterval(TimeInterval(minutes * 60))
            phases.append(SleepPhase(startDate: cursor, endDate: end, type: type))
            cursor = end
        }

        add(.light, minutes: lightMin)
        add(.deep,  minutes: deepMin)
        add(.rem,   minutes: remMin)
        add(.awake, minutes: wakeMin)
        return phases
    }

    // MARK: - Re-scorings

    struct Revision {
        var start: Date
        var end: Date
        var phases: [SleepPhase]
    }

    /// Each type-17 packet is a full re-scoring of the night from its own start, and the band
    /// re-classifies earlier stretches as it goes; only the latest is its verdict. Each revision
    /// claims its whole span, so an older one survives only outside every newer revision's span.
    /// `revisions` runs oldest first.
    static func latestRevisionWins(_ revisions: [Revision]) -> [SleepPhase] {
        var kept: [SleepPhase] = []
        var claimed: [(start: Date, end: Date)] = []
        for revision in revisions.reversed() where revision.end > revision.start {
            kept += revision.phases.flatMap { outside($0, claimed) }
            claimed.append((revision.start, revision.end))
        }
        return kept.sorted { $0.startDate < $1.startDate }
    }

    /// Several stored reports of one night (resyncs of a night in progress, or a night's stages and
    /// details files) merged the same way: a report of an open night grows with each sync, so the
    /// one reaching furthest is the newest, and it wins wherever it overlaps an older one.
    static func mergeReports(_ sessions: [SleepSession]) -> [SleepPhase] {
        let ordered = sessions.enumerated()
            .sorted { ($0.element.endDate, $0.offset) < ($1.element.endDate, $1.offset) }
            .map { Revision(start: $0.element.startDate, end: $0.element.endDate, phases: $0.element.phases) }
        return sanitizeStages(latestRevisionWins(ordered))
    }

    private static func clip(_ phase: SleepPhase, to window: ClosedRange<Date>) -> SleepPhase? {
        let start = max(phase.startDate, window.lowerBound), end = min(phase.endDate, window.upperBound)
        return end > start ? SleepPhase(startDate: start, endDate: end, type: phase.type) : nil
    }

    private static func outside(_ phase: SleepPhase, _ claimed: [(start: Date, end: Date)]) -> [SleepPhase] {
        claimed.reduce([phase]) { pieces, span in
            pieces.flatMap { p -> [SleepPhase] in
                guard span.start < p.endDate, span.end > p.startDate else { return [p] }
                var out: [SleepPhase] = []
                if p.startDate < span.start { out.append(SleepPhase(startDate: p.startDate, endDate: span.start, type: p.type)) }
                if span.end < p.endDate { out.append(SleepPhase(startDate: span.end, endDate: p.endDate, type: p.type)) }
                return out
            }
        }
    }

    // MARK: - Helpers

    /// Eliminates overlapping phases caused by cumulative Xiaomi stage packets. Also reused by
    /// `HealthKitManager.writeSleep` to collapse phases pooled across multiple `SleepSession`s —
    /// incremental resyncs of the same still-in-progress night arrive as separate sessions, each
    /// already sanitized on its own, but not against each other.
    static func sanitizeStages(_ stages: [SleepPhase]) -> [SleepPhase] {
        let sorted = stages.sorted { $0.startDate < $1.startDate }
        var merged: [SleepPhase] = []
        for s in sorted {
            guard s.endDate > s.startDate else { continue }
            if let last = merged.last, s.startDate < last.endDate {
                if s.endDate <= last.endDate { continue }
                merged.append(SleepPhase(startDate: last.endDate, endDate: s.endDate, type: s.type))
            } else {
                merged.append(s)
            }
        }
        return merged
    }

    /// header bit `i`: byte `i/8`, MSB-first within the byte.
    private static func validData(_ header: [UInt8], _ i: Int) -> Bool {
        let byteIdx = i / 8
        guard byteIdx < header.count else { return false }
        return (header[byteIdx] & (1 << (7 - (i % 8)))) != 0
    }

    /// FNV-1a 64-bit over the whole file. The previous XOR-fold collapsed to a single byte
    /// (0–255), so distinct nights collided and the store's dedup silently dropped legitimate new
    /// sessions from SwiftData (Apple Health was unaffected — it always rewrites).
    fileprivate static func hashOf(_ data: Data) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Int(bitPattern: UInt(truncatingIfNeeded: hash))
    }
}

// MARK: - SleepStagesParser
//
// Subtype 0x03 (ACTIVITY_SLEEP_STAGES), version 2. Port of GadgetBridge SleepStagesParser.java.
// A different layout from 0x08: a fixed summary header, then phase *transition events* instead of
// duration-encoded packets. Both subtypes used to go through SleepDetailsParser, which read these
// bytes at the wrong offsets — at best no session, at worst stray bytes passing as HR/SpO₂.
//
//   [0..6]   fileId · [7] padding · [8..14] unknown
//   [15..16] sleepDuration (i16 LE, minutes)
//   [17..20] bedTime · [21..24] wakeupTime (u32 LE)
//   [25..27] unknown
//   [28..35] deep / light / rem / wake durations (i16 LE each, minutes)
//   [36]     unknown
//   then 5-byte records [time: u32 LE][phase: u8] — the phase in effect *from* `time`; the last
//   one runs until wakeupTime.
//
// Phase codes are GadgetBridge's own sample codes: 2 deep · 3 light · 4 rem · 5 awake
// (0 not sleeping, 1 unknown — skipped).

enum SleepStagesParser {

    /// How far before bedTime the first transition may sit (the band's "real" sleep start) and still
    /// belong to the night when later transitions exist.
    static let strayLead = 3600

    static func parse(_ data: Data, meta: XiaomiActivityFileMeta) -> ParsedSleep {
        var result = ParsedSleep()
        guard meta.version == 2, data.count > 4 else { return result }

        // CRC stripped: GadgetBridge reads records up to the buffer limit, CRC included.
        let r = LEReader(Data(data.dropLast(4)))
        r.skip(7 + 1 + 7)                       // fileId, padding, unknown
        let sleepDuration = Int(r.i16())
        let bedTime = Int(r.u32())
        let wakeupTime = Int(r.u32())
        r.skip(3)
        let deep = Int(r.i16()), light = Int(r.i16()), rem = Int(r.i16()), wake = Int(r.i16())
        r.skip(1)

        guard bedTime > 0, wakeupTime > bedTime, sleepDuration > 0 else { return result }

        // The first transition can precede bedTime (the band's "real" sleep start), but not by
        // hours; anything outside that window is a misread, not a phase.
        let window = (bedTime - 6 * 3600)...wakeupTime
        var events: [(time: Int, code: UInt8)] = []
        while r.remaining >= 5 {
            let event = (time: Int(r.u32()), code: r.u8())
            if window.contains(event.time) { events.append(event) }
        }
        // Over `strayLead` before bedTime an event is a stray when another falls at or after bedTime;
        // with none there, the events are the night itself and the session widens back to them.
        if events.contains(where: { $0.time >= bedTime }) {
            events.removeAll { $0.time < bedTime - strayLead }
        }
        events.sort { $0.time < $1.time }

        var phases: [SleepPhase] = []
        for (i, event) in events.enumerated() {
            let end = i + 1 < events.count ? events[i + 1].time : wakeupTime
            guard end > event.time, let type = phaseType(event.code) else { continue }
            phases.append(SleepPhase(startDate: Date(timeIntervalSince1970: TimeInterval(event.time)),
                                     endDate: Date(timeIntervalSince1970: TimeInterval(end)),
                                     type: type))
        }

        let bed = Date(timeIntervalSince1970: TimeInterval(bedTime))
        let wakeup = Date(timeIntervalSince1970: TimeInterval(wakeupTime))
        if phases.isEmpty {
            phases = SleepDetailsParser.buildPhasesFromSummary(start: bed, deepMin: deep, lightMin: light,
                                                              remMin: rem, wakeMin: wake)
        }
        guard let first = phases.first, let last = phases.last else { return result }

        // Widened to enclose every phase — the window becomes the in-bed sample.
        result.sessions = [SleepSession(startDate: min(bed, first.startDate),
                                        endDate: max(wakeup, last.endDate),
                                        phases: phases,
                                        rawDataHash: SleepDetailsParser.hashOf(data))]
        return result
    }

    private static func phaseType(_ code: UInt8) -> SleepPhaseType? {
        switch code {
        case 2: .deep
        case 3: .light
        case 4: .rem
        case 5: .awake
        default: nil
        }
    }
}

// MARK: - Data reading helpers

private extension Data {
    func readUInt16BE(at offset: Int) -> UInt16 {
        guard offset + 1 < count else { return 0 }
        let base = startIndex + offset
        return (UInt16(self[base]) << 8) | UInt16(self[base + 1])
    }
}
