# Mi Band 10 data inventory

> Translated from upstream matheusdanoite/my-band (docs/research/miband10-data-inventory.md, v1.4, 2026-11-05).

## Scope

This inventory separates four situations:

1. observed directly in the supplied BLE log;
2. supported by the protocol/code, but not observed as a value in the log;
3. calculated or transformed by the app;
4. not proven.

Main log source:

The upstream author's BLE log of 2026-11-05 (`my-band-log-2026-11-05-1209.txt`, not in this repo).

The log proves authenticated BLE communication with a `Xiaomi Smart Band 10 3567`; it does not prove collection or upload to the Xiaomi cloud.

## Data observed directly in the log

| Data | Evidence |
|---|---|
| Band identification and connection | Log header, lines 4–6 |
| Battery | `via GATT 2A19` and via-protocol readings, for example lines 586–590 and 1894–1901 |
| Sleep file | `sleep-details v5`, lines 600–604 |
| Sleep interval and phases | Session and 76 phases, lines 325–326 |
| Heart rate during sleep | 1,875 samples in the sleep file, line 325 |
| Beat-to-beat RR intervals | 177 blocks and 107,239 intervals, line 327 |
| Stage reclassification | 13 reclassifications, line 327 |
| Daily activity files | `daily-details v4` and `daily-summary v5`, lines 191–194 and 600–604 |
| Calendar and reminders sent to the band | Sync logged on lines 91–97 |
| Weather and forecast sent to the band | `Weather pushed` entries, for example lines 37–51 |

The sleep file analyzed explicitly records **zero SpO₂**:

`Sleep file ... 1 session(s), 76 phase(s), 1875 HR, 0 SpO₂ (no SpO₂ section in the header)` (line 325).

## Data supported by the protocol/code but not observed as values in this log

The daily details parser recognizes steps, calories, distance, heart rate, SpO₂ and stress:

- `My Band/BLE/PacketParser/DailyActivityParser.swift:1-14,92-146`
- Gadgetbridge, `DailyDetailsParser.java`:  
  <https://codeberg.org/Freeyourgadget/Gadgetbridge/src/branch/master/app/src/main/java/nodomain/gadgetbridge/service/devices/xiaomi/activity/impl/DailyDetailsParser.java>

The daily summary parser also defines steps, calories, heart rate, stress, SpO₂ and stand hours:

- `My Band/BLE/PacketParser/DailySummaryParser.swift:1-84`
- Gadgetbridge, `DailySummaryParser.java`:  
  <https://codeberg.org/Freeyourgadget/Gadgetbridge/src/branch/master/app/src/main/java/nodomain/gadgetbridge/service/devices/xiaomi/activity/impl/DailySummaryParser.java>

The protocol/code supports, but the log does not show unambiguous decoded values for:

- steps;
- calories;
- distance;
- daily heart rate;
- daily SpO₂;
- stress;
- stand hours;
- training load and vitality;
- manual measurements of HR, SpO₂, stress and temperature;
- workout summary and details;
- workout GPS.

The manual records recognized by the parser are:

- `My Band/BLE/PacketParser/ManualSamplesParser.swift:1-68`
- Gadgetbridge, `ManualSamplesParser.java`:  
  <https://codeberg.org/Freeyourgadget/Gadgetbridge/src/branch/master/app/src/main/java/nodomain/gadgetbridge/service/devices/xiaomi/activity/impl/ManualSamplesParser.java>

The sleep parser recognizes sections for phases, HR, SpO₂, snoring, RR and respiratory rate, but the presence of these fields varies by file and version:

- `My Band/BLE/PacketParser/SleepPacketParser.swift:1-35,90-142`
- Gadgetbridge, `SleepDetailsParser.java`:  
  <https://codeberg.org/Freeyourgadget/Gadgetbridge/src/branch/master/app/src/main/java/nodomain/gadgetbridge/service/devices/xiaomi/activity/impl/SleepDetailsParser.java>

Therefore, it is not correct to claim that snoring, respiratory rate or SpO₂ were present in this log's sleep file.

## Metrics derived by the app

The RR intervals are data received from the band. HRV/SDNN is calculated on the phone:

- log: `177 beat-to-beat block(s), 107239 interval(s)` (line 327);
- log: `HRV: 1748 minute value(s) (median SDNN 53 ms)` (lines 51 and 358).

The following are also derived by the app:

- consolidation and sanitization of sleep phases (`SleepPacketParser.swift:286-298`);
- MET/physical effort (`Health/HealthKitManager.swift:224-247`);
- reconciliation of steps, distance and calories with the iPhone (`Health/HealthKitManager.swift:250-325`);
- workout effort (`Health/HealthKitManager.swift:523-548`);
- stride length (`Health/HealthKitManager.swift:449-456`);
- heart rate recovery (`Health/HealthKitManager.swift:718-755`).

These metrics must not be presented as additional band sensors.

## Raw motion capture

The repository contains an experimental path to request and decode raw accelerometer and gyroscope batches:

- `My Band/BLE/RawSensorProtocol.swift:1-30` defines samples with a timestamp and `x/y/z` axes;
- `My Band/BLE/RawSensorProtocol.swift:31-78` builds the start, stop and ACK commands;
- `My Band/BLE/RawSensorCaptureService.swift:1-145` writes CSV to `Application Support/RawSensorCaptures` and limits the default capture to 60 seconds;
- `My Band/BLE/BandManager.swift:839-856` recognizes the synthetic workout `sport=810` and forwards the batches;
- `My BandTests/RawSensorProtocolTests.swift:1-45` validates the accelerometer and gyroscope decoding.

The supplied log does **not** contain:

- accelerometer XYZ samples;
- gyroscope XYZ samples;
- raw capture start or stop;
- raw batch ACKs;
- confirmation of the sampling rate or axis unit on real hardware.

Conclusion: the code has protocol support for investigating the capture in another project, but effective capture was not demonstrated in this log. It is not possible to conclude that the flow is continuous, that it works during normal use, or that every firmware accepts it.

## Not proven

There is not enough evidence, in the log and the sources analyzed, to claim that the Mi Band 10:

- measures blood pressure;
- measures glucose;
- provides body composition;
- continuously sends accelerometer or gyroscope data during normal use;
- included SpO₂, snoring or respiratory rate in the sleep file analyzed;
- sent the observed data to the Xiaomi cloud.

## Conclusion

The log proves sleep, phases, heart rate, RR intervals, battery, activity files and data sent to the band. The app calculates HRV/SDNN from the RR intervals. The protocol/code supports other families of data, but they must not be treated as observed in this session without a log that shows the decoded values.

For a motion sensor project, the correct next experiment is to explicitly run the `sport=810` mode, record the full log and check whether `rawSensorBatch` batches appear with a timestamp and `x/y/z` axes. Until that validation, accelerometer and gyroscope must be classified as an **experimental possibility**, not as a proven capability in operation.
