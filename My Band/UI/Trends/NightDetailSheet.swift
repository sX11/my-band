import SwiftUI

// MARK: - NightDetailSheet
//
// One night of the Sleep & trends window (ADR 0010 addendum): its stages and the vitals Apple Health
// holds inside its main sleep, on one timeline, and how it felt. Everything but the rating is read, not stored.

struct NightDetailSheet: View {
    let nights: [SleepTrend.Night]
    let vitals: [Date: NightVitals]
    @Binding var day: Date

    private var night: SleepTrend.Night? { nights.first { $0.day == day } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MB.Space.x4) {
                NightDayStrip(nights: nights, day: $day)
                if let night {
                    NightHeader(night: night)
                    NightTiles(night: night, nights: nights, vitals: vitals)
                    NightRatingCard(day: night.day).id(night.day)
                    NightTimelineCard(night: night, vitals: vitals[night.day] ?? NightVitals())
                    Text("Read from Apple Health, every source. The rating stays on this iPhone.")
                        .font(.mbCaption).foregroundStyle(MB.textTertiary)
                }
            }
            .padding(.horizontal, MB.Space.screenPad)
            .padding(.top, MB.Space.x6)
            .padding(.bottom, MB.Space.x8)
        }
        .background(MB.bgApp.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(MB.bgApp)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Day strip

private struct NightDayStrip: View {
    let nights: [SleepTrend.Night]
    @Binding var day: Date

    private var days: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0 ..< SleepTrend.days).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { d in
                let has = nights.contains { $0.day == d }
                let selected = d == day
                Button { day = d } label: {
                    VStack(spacing: 2) {
                        Text(d.formatted(.dateTime.weekday(.abbreviated).locale(MBFormat.locale))).font(.system(size: 11))
                        Text(d.formatted(.dateTime.day().locale(MBFormat.locale))).font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(selected ? MB.textPrimary : has ? MB.textSecondary : MB.textDisabled)
                    .background(selected ? MB.accentSoft : MB.surfaceCard)
                    .overlay(RoundedRectangle(cornerRadius: MB.Radius.md, style: .continuous)
                        .strokeBorder(selected ? MB.accent : MB.hairline, lineWidth: 1))
                    .mbCornerRadius(MB.Radius.md)
                }
                .buttonStyle(.plain)
                .disabled(!has)
                .accessibilityLabel(d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(MBFormat.locale)))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

// MARK: - Header

private struct NightHeader: View {
    let night: SleepTrend.Night

    var body: some View {
        let cal = Calendar.current
        let eve = cal.date(byAdding: .day, value: -1, to: night.day) ?? night.day
        let short = Date.FormatStyle.dateTime.weekday(.abbreviated).day().locale(MBFormat.locale)
        let time = Date.FormatStyle.dateTime.hour().minute().locale(MBFormat.locale)
        VStack(alignment: .leading, spacing: 2) {
            Text("Night of \(eve.formatted(short)) → \(night.day.formatted(short))")
                .font(.mbTitle1).foregroundStyle(MB.textPrimary)
            Text("\(night.start.formatted(time)) – \(night.end.formatted(time)) asleep")
                .font(.mbSubhead).monospacedDigit().foregroundStyle(MB.textSecondary)
        }
    }
}

// MARK: - Tiles

private struct NightTiles: View {
    let night: SleepTrend.Night
    let nights: [SleepTrend.Night]
    let vitals: [Date: NightVitals]

    private var others: [SleepTrend.Night] { nights.filter { $0.day != night.day } }
    private var own: NightVitals { vitals[night.day] ?? NightVitals() }

    var body: some View {
        let asleepDelta = NightVitals.delta(Double(night.mainAsleep), others: others.map { Double($0.mainAsleep) })
        let hrv = own.hrvMedian
        let hrvDelta = NightVitals.delta(hrv, others: others.compactMap { vitals[$0.day]?.hrvMedian })
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                NightTile(label: "Asleep", value: MBFormat.hoursMinutesShort(Double(night.mainAsleep) * 60), unit: nil,
                          tint: MB.textPrimary, foot: delta(asleepDelta) { MBFormat.hoursMinutesShort(abs($0) * 60) })
                NightTile(label: "HRV, median", value: number(hrv), unit: "ms", tint: MB.accent400,
                          foot: delta(hrvDelta) { "\(Int(abs($0).rounded())) ms" })
            }
            GridRow {
                NightTile(label: "Lowest heart rate", value: number(own.hrMin), unit: "bpm", tint: MB.hr,
                          foot: own.hrAvg.map { .plain("avg \(Int($0.rounded())) bpm") })
                NightTile(label: "Blood oxygen", value: number(own.spo2Avg), unit: "%", tint: MB.spo2,
                          foot: own.spo2Min.map { .plain("lowest \(Int($0.rounded()))%") })
            }
        }
    }

    private func number(_ v: Double?) -> String? { v.map { "\(Int($0.rounded()))" } }

    /// Up is mint and down amber for both tiles: more sleep and a higher HRV both read as better.
    private func delta(_ d: Double?, _ format: (Double) -> String) -> NightTile.Foot? {
        guard let d else { return nil }
        if format(d) == format(0) { return .plain("same as avg") }
        return d > 0 ? .tinted("▲ \(format(d)) vs avg", MB.ok) : .tinted("▼ \(format(d)) vs avg", MB.warn)
    }
}

private struct NightTile: View {
    enum Foot {
        case plain(String)
        case tinted(String, Color)
    }

    let label: String
    /// nil reads as a dash: Apple Health returns nothing for a denied read, so none and denied look alike.
    let value: String?
    let unit: String?
    let tint: Color
    let foot: Foot?

    var body: some View {
        VStack(alignment: .leading, spacing: MB.Space.x1) {
            Text(label).font(.mbCaption).foregroundStyle(MB.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "—").font(.system(size: 26, weight: .bold)).monospacedDigit()
                    .foregroundStyle(value == nil ? MB.textTertiary : tint)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let unit, value != nil {
                    Text(unit).font(.mbSubhead).foregroundStyle(MB.textSecondary)
                }
            }
            switch foot {
            case .plain(let text)?: Text(text).font(.mbCaption).foregroundStyle(MB.textSecondary)
            case .tinted(let text, let color)?: Text(text).font(.mbCaption).foregroundStyle(color)
            case nil: Text(" ").font(.mbCaption)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MB.surfaceCard)
        .overlay(RoundedRectangle(cornerRadius: MB.Radius.lg, style: .continuous).strokeBorder(MB.hairline, lineWidth: 1))
        .mbCornerRadius(MB.Radius.lg)
    }
}

// MARK: - Rating

private struct NightRatingCard: View {
    let day: Date
    @State private var value: Double = 0
    @State private var rated = false

    var body: some View {
        MBCard(padding: MB.Space.x4) {
            VStack(alignment: .leading, spacing: MB.Space.x2) {
                HStack {
                    Text("How did it feel?").font(.mbSubheadEmph).foregroundStyle(MB.textPrimary)
                    Spacer()
                    if rated {
                        Text("\(Int(value)) of \(NightRatings.range.upperBound)")
                            .font(.mbSubheadEmph).monospacedDigit().foregroundStyle(MB.accent400)
                        Button("Clear") {
                            NightRatings.set(nil, for: day)
                            rated = false
                            value = 0
                        }
                        .font(.mbSubhead).tint(MB.accent).padding(.leading, MB.Space.x2)
                    } else {
                        Text("Slide to rate").font(.mbSubhead).foregroundStyle(MB.textTertiary)
                    }
                }
                Slider(value: $value,
                       in: Double(NightRatings.range.lowerBound) ... Double(NightRatings.range.upperBound),
                       step: 1) { editing in
                    if !editing { save() }
                }
                .tint(MB.accent)
                .opacity(rated ? 1 : 0.45)
                .accessibilityLabel("Night rating")
                .accessibilityValue(rated ? "\(Int(value)) of \(NightRatings.range.upperBound)" : "Not rated")
                // VoiceOver's swipe adjusts without an editing callback, so it saves here.
                .accessibilityAdjustableAction { direction in
                    let range = NightRatings.range
                    switch direction {
                    case .increment: value = Double(min(Int(value) + 1, range.upperBound))
                    case .decrement: value = Double(max(Int(value) - 1, range.lowerBound))
                    @unknown default: return
                    }
                    save()
                }
            }
        }
        .onAppear {
            let stored = NightRatings.rating(for: day)
            rated = stored != nil
            value = Double(stored ?? 0)
        }
    }

    private func save() {
        NightRatings.set(Int(value), for: day)
        rated = true
    }
}

// MARK: - Timeline

/// The night on one hour axis: the stages as a hypnogram, then heart rate, HRV and SpO₂ lanes.
private struct NightTimelineCard: View {
    let night: SleepTrend.Night
    let vitals: NightVitals
    @State private var cursor: Date?

    var body: some View {
        MBCard(padding: MB.Space.x4) {
            VStack(alignment: .leading, spacing: MB.Space.x3) {
                readout.frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                NightTimelineChart(segments: night.segments, vitals: vitals,
                                   domain: NightTimeline.domain(night.span, calendar: .current), cursor: $cursor)
                NightTimelineLegend(segments: night.segments)
            }
        }
    }

    @ViewBuilder private var readout: some View {
        if let cursor {
            let stage = NightTimeline.stage(at: cursor, in: night.segments)
            let time = cursor.formatted(.dateTime.hour().minute().locale(MBFormat.locale))
            let hr = reading(vitals.hr, at: cursor, within: 5, unit: " bpm")
            let hrv = reading(vitals.hrv, at: cursor, within: 10, unit: " ms")
            let spo2 = reading(vitals.spo2, at: cursor, within: 10, unit: "%")
            VStack(alignment: .leading, spacing: 2) {
                Text("\(time) · \(Text(stageName(stage)).foregroundStyle(stageTint(stage)))")
                    .font(.mbHeadline).monospacedDigit().foregroundStyle(MB.textPrimary)
                Text("\(Text(hr).foregroundStyle(MB.hr))  ·  \(Text(hrv).foregroundStyle(NightTimelineChart.hrvTint))  ·  \(Text(spo2).foregroundStyle(MB.spo2))")
                    .font(.mbFootnote).monospacedDigit().foregroundStyle(MB.textSecondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Night timeline").font(.mbHeadline).foregroundStyle(MB.textPrimary)
                Text("Drag across the chart to read any minute").font(.mbFootnote).foregroundStyle(MB.textSecondary)
            }
        }
    }

    private func reading(_ points: [VitalPoint], at date: Date, within minutes: Double, unit: String) -> String {
        let value = NightTimeline.nearest(points, to: date, within: minutes * 60).map { "\(Int($0.value.rounded()))" }
        return (value ?? "–") + unit
    }

    private func stageName(_ stage: SleepTrend.Stage?) -> String {
        switch stage {
        case .unspecified?: "Asleep, unstaged"
        case let stage?: stage.title
        case nil: "No sleep recorded"
        }
    }

    private func stageTint(_ stage: SleepTrend.Stage?) -> Color {
        switch stage {
        case .unspecified?: MB.accent400
        case let stage?: stage.color
        case nil: MB.textSecondary
        }
    }
}

private struct NightTimelineChart: View {
    let segments: [SleepTrend.Segment]
    let vitals: NightVitals
    let domain: DateInterval
    @Binding var cursor: Date?

    static let hrvTint = MB.sleepLight
    static let labelTint = Color(hex: 0xC9CCD8)

    /// Geometry of the approved mockup, in points from the chart's top-left corner.
    private enum Layout {
        static let height: CGFloat = 246
        static let labelWidth: CGFloat = 40
        static let gridTop: CGFloat = 14
        static let gridBottom: CGFloat = 240
        static let hourBaseline: CGFloat = 10
        static let separators: [CGFloat] = [90, 152, 200]
        static let stageTop: CGFloat = 20
        static let rowPitch: CGFloat = 16
        static let blockHeight: CGFloat = 14
        static let hr = Lane(top: 98, height: 48, label: 114, max: 104, min: 144)
        static let hrv = Lane(top: 162, height: 32, label: 176, max: 166, min: 194)
        static let spo2 = Lane(top: 206, height: 32, label: 224, max: 212, min: 238)
    }

    private struct Lane {
        let top: CGFloat
        let height: CGFloat
        let label: CGFloat
        let max: CGFloat
        let min: CGFloat
        var bottom: CGFloat { top + height }
    }

    private static let rows: [SleepTrend.Stage] = [.awake, .rem, .core, .deep]
    private static let rowLabels = ["Wake", "REM", "Light", "Deep"]

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in draw(in: ctx, size: size) }
                .contentShape(Rectangle())
                // Simultaneous, and scrubbing only once a drag goes sideways: a vertical swipe that
                // starts on the chart still scrolls the sheet.
                .simultaneousGesture(DragGesture(minimumDistance: 8)
                    .onChanged { drag in
                        guard cursor != nil || abs(drag.translation.width) > abs(drag.translation.height) else { return }
                        cursor = date(atX: drag.location.x, width: geo.size.width)
                    }
                    .onEnded { _ in cursor = nil })
        }
        .frame(height: Layout.height)
        .accessibilityElement()
        .accessibilityLabel("Night timeline")
        .accessibilityValue(summary)
    }

    private var summary: String {
        [("Heart rate", vitals.hr, " bpm"), ("HRV", vitals.hrv, " ms"), ("Blood oxygen", vitals.spo2, "%")]
            .map { name, points, unit in
                guard let lo = points.map(\.value).min(), let hi = points.map(\.value).max() else { return "\(name), no readings" }
                return "\(name) \(Int(lo.rounded())) to \(Int(hi.rounded()))\(unit)"
            }
            .joined(separator: ". ")
    }

    private func date(atX x: CGFloat, width: CGFloat) -> Date? {
        let plot = width - Layout.labelWidth
        guard plot > 0 else { return nil }
        let f = min(max((x - Layout.labelWidth) / plot, 0), 1)
        return domain.start.addingTimeInterval(domain.duration * f)
    }

    private func x(_ date: Date, _ size: CGSize) -> CGFloat {
        guard domain.duration > 0 else { return Layout.labelWidth }
        return Layout.labelWidth + (size.width - Layout.labelWidth) * date.timeIntervalSince(domain.start) / domain.duration
    }

    private func rowY(_ row: Int) -> CGFloat { Layout.stageTop + CGFloat(row) * Layout.rowPitch }

    // MARK: Drawing

    private func draw(in ctx: GraphicsContext, size: CGSize) {
        drawAxis(ctx, size)
        drawStages(ctx, size)
        drawLine(ctx, size, name: "HR", points: vitals.hr, lane: Layout.hr, tint: MB.hr, minGap: 5 * 60)
        drawHRV(ctx, size)
        drawLine(ctx, size, name: "SpO₂", points: vitals.spo2, lane: Layout.spo2, tint: MB.spo2, minGap: 15 * 60)
        if let cursor {
            let cx = x(cursor, size)
            ctx.stroke(line(from: CGPoint(x: cx, y: Layout.gridTop), to: CGPoint(x: cx, y: Layout.gridBottom)),
                       with: .color(MB.textPrimary), lineWidth: 1)
        }
    }

    private func drawAxis(_ ctx: GraphicsContext, _ size: CGSize) {
        let cal = Calendar.current
        var hours: [Date] = []
        var hour = domain.start
        while hour <= domain.end {
            hours.append(hour)
            guard let next = cal.date(byAdding: .hour, value: 1, to: hour) else { break }
            hour = next
        }
        let every = hours.count > 7 ? 2 : 1
        for (i, h) in hours.enumerated() {
            let hx = x(h, size)
            ctx.stroke(line(from: CGPoint(x: hx, y: Layout.gridTop), to: CGPoint(x: hx, y: Layout.gridBottom)),
                       with: .color(MB.hairline), lineWidth: 1)
            guard i % every == 0 else { continue }
            let anchor: CGFloat = i == hours.count - 1 ? 1 : 0.5
            text(ctx, String(format: "%02d", cal.component(.hour, from: h)), x: hx, baseline: Layout.hourBaseline,
                 size: 10, color: MB.textSecondary, anchor: anchor)
        }
        for y in Layout.separators {
            ctx.stroke(line(from: CGPoint(x: 0, y: y), to: CGPoint(x: size.width, y: y)), with: .color(MB.hairline), lineWidth: 1)
        }
    }

    private func drawStages(_ ctx: GraphicsContext, _ size: CGSize) {
        for (row, label) in Self.rowLabels.enumerated() {
            text(ctx, label, x: 0, baseline: rowY(row) + 11, size: 10, color: Self.labelTint)
            let mid = rowY(row) + 8
            ctx.stroke(line(from: CGPoint(x: Layout.labelWidth, y: mid), to: CGPoint(x: size.width, y: mid)),
                       with: .color(MB.hairlineFaint), lineWidth: 1)
        }
        let unstagedTop = rowY(1)
        let unstagedBottom = rowY(Self.rows.count - 1) + Layout.blockHeight
        for s in segments where s.stage == .unspecified {
            let rect = CGRect(x: x(s.start, size), y: unstagedTop,
                              width: x(s.end, size) - x(s.start, size), height: unstagedBottom - unstagedTop)
            Self.hatch(ctx, in: rect, cornerRadius: 3, stripe: 2.5, period: 7, opacity: 0.6)
        }
        var step = Path()
        var previous: SleepTrend.Segment?
        for s in segments {
            guard let row = Self.rows.firstIndex(of: s.stage) else { continue }
            let start = x(s.start, size)
            let width = max(x(s.end, size) - start, 1)
            ctx.fill(Path(roundedRect: CGRect(x: start, y: rowY(row) + 1, width: width, height: Layout.blockHeight),
                          cornerRadius: 2), with: .color(s.stage.color))
            let mid = rowY(row) + 8
            if let previous, previous.end == s.start {
                step.addLine(to: CGPoint(x: start, y: mid))
            } else {
                step.move(to: CGPoint(x: start, y: mid))
            }
            step.addLine(to: CGPoint(x: start + width, y: mid))
            previous = s
        }
        ctx.stroke(step, with: .color(MB.textPrimary.opacity(0.35)), lineWidth: 1)
    }

    private func drawLine(_ ctx: GraphicsContext, _ size: CGSize, name: String, points: [VitalPoint],
                          lane: Lane, tint: Color, minGap: TimeInterval) {
        text(ctx, name, x: 0, baseline: lane.label, size: 11, weight: .semibold, color: tint)
        let values = points.map(\.value)
        guard let lo = values.min(), let hi = values.max() else { return }
        text(ctx, "\(Int(hi.rounded()))", x: 0, baseline: lane.max, size: 9, color: MB.textSecondary)
        text(ctx, "\(Int(lo.rounded()))", x: 0, baseline: lane.min, size: 9, color: MB.textSecondary)
        let pad = max((hi - lo) * 0.08, 1)
        func y(_ v: Double) -> CGFloat { lane.bottom - lane.height * (v - (lo - pad)) / (hi - lo + 2 * pad) }
        for run in NightTimeline.runs(points, minGap: minGap) {
            guard let first = run.first else { continue }
            let origin = CGPoint(x: x(first.date, size), y: y(first.value))
            if run.count == 1 {
                ctx.fill(Path(ellipseIn: CGRect(x: origin.x - 1.5, y: origin.y - 1.5, width: 3, height: 3)), with: .color(tint))
                continue
            }
            var path = Path()
            path.move(to: origin)
            for p in run.dropFirst() { path.addLine(to: CGPoint(x: x(p.date, size), y: y(p.value))) }
            ctx.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawHRV(_ ctx: GraphicsContext, _ size: CGSize) {
        let lane = Layout.hrv
        text(ctx, "HRV", x: 0, baseline: lane.label, size: 11, weight: .semibold, color: Self.hrvTint)
        let values = vitals.hrv.map(\.value)
        guard let lo = values.min(), let hi = values.max(), hi > 0 else { return }
        text(ctx, "\(Int(hi.rounded()))", x: 0, baseline: lane.max, size: 9, color: MB.textSecondary)
        text(ctx, "\(Int(lo.rounded()))", x: 0, baseline: lane.min, size: 9, color: MB.textSecondary)
        for p in vitals.hrv {
            let px = x(p.date, size)
            let py = lane.bottom - lane.height * max(p.value, 0) / hi
            ctx.stroke(line(from: CGPoint(x: px, y: lane.bottom), to: CGPoint(x: px, y: py)),
                       with: .color(Self.hrvTint), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: px - 2.5, y: py - 2.5, width: 5, height: 5)), with: .color(Self.hrvTint))
        }
    }

    private func line(from a: CGPoint, to b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    /// `anchor` is horizontal, 0 leading to 1 trailing. The descent offset puts the text's
    /// baseline, not its bottom, on `baseline`, as the mockup's SVG text does.
    private func text(_ ctx: GraphicsContext, _ string: String, x: CGFloat, baseline: CGFloat, size: CGFloat,
                      weight: Font.Weight = .regular, color: Color, anchor: CGFloat = 0) {
        let t = Text(string).font(.system(size: size, weight: weight)).monospacedDigit().foregroundStyle(color)
        ctx.draw(t, at: CGPoint(x: x, y: baseline + size * 0.24), anchor: UnitPoint(x: anchor, y: 1))
    }

    /// Asleep minutes no source staged. Stripes start on a canvas-wide grid so neighbouring
    /// stretches read as one band.
    static func hatch(_ ctx: GraphicsContext, in rect: CGRect, cornerRadius: CGFloat,
                      stripe: CGFloat, period: CGFloat, opacity: Double) {
        guard rect.width > 0, rect.height > 0 else { return }
        let shape = Path(roundedRect: rect, cornerRadius: min(cornerRadius, rect.width / 2))
        var clipped = ctx
        clipped.clip(to: shape)
        var stripes = Path()
        var sx = ((rect.minX - rect.height) / period).rounded(.down) * period
        while sx < rect.maxX {
            stripes.move(to: CGPoint(x: sx, y: rect.maxY))
            stripes.addLine(to: CGPoint(x: sx + rect.height, y: rect.minY))
            sx += period
        }
        clipped.stroke(stripes, with: .color(MB.sleepLight.opacity(opacity)), lineWidth: stripe)
        ctx.stroke(shape, with: .color(MB.sleepLight.opacity(0.55)), lineWidth: 1)
    }
}

private struct NightTimelineLegend: View {
    let segments: [SleepTrend.Segment]

    var body: some View {
        let totals = NightTimeline.totals(segments)
        let stages: [SleepTrend.Stage] = [.deep, .core, .rem, .awake] + ((totals[.unspecified] ?? 0) > 0 ? [.unspecified] : [])
        LazyVGrid(columns: [GridItem(.flexible(), spacing: MB.Space.x4), GridItem(.flexible())],
                  alignment: .leading, spacing: MB.Space.x2) {
            ForEach(stages, id: \.self) { stage in
                HStack(spacing: MB.Space.x2) {
                    swatch(stage)
                    Text(stage == .unspecified ? "Unstaged" : stage.title)
                        .font(.mbFootnote).foregroundStyle(NightTimelineChart.labelTint)
                    Spacer(minLength: 0)
                    Text(MBFormat.hoursMinutesShort(Double(totals[stage] ?? 0) * 60))
                        .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(MB.textPrimary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, MB.Space.x3)
        .overlay(alignment: .top) { Rectangle().fill(MB.hairline).frame(height: 1) }
    }

    @ViewBuilder private func swatch(_ stage: SleepTrend.Stage) -> some View {
        if stage == .unspecified {
            Canvas { ctx, size in
                NightTimelineChart.hatch(ctx, in: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5),
                                         cornerRadius: 3, stripe: 2, period: 5.6, opacity: 0.75)
            }
            .frame(width: 10, height: 10)
        } else {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(stage.color).frame(width: 10, height: 10)
        }
    }
}

// MARK: - Stage colour

extension SleepTrend.Stage {
    var color: Color {
        switch self {
        case .deep: MB.sleepDeep
        case .core: MB.sleepLight
        case .rem: MB.sleepREM
        case .unspecified: MB.accent
        case .awake: MB.sleepAwake
        }
    }
}
