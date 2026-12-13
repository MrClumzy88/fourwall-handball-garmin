# Research brief: why wrist heart-beat intervals only sometimes reach our Garmin watch app

Written 2026-12-11 for a research agent. Research only: do not change the app's code, do not post on any forum
or bug tracker (draft it and show Kevin first), and keep personal details out of anything you write publicly.

## The question
Our Connect IQ watch app (four-wall handball, Garmin **Venu 2**) asks for beat-to-beat intervals
(`Sensor.HeartRateData.heartBeatIntervals`) from the built-in wrist (optical) sensor while it records an activity.
In most sessions it gets **none at all**. In two sessions it got some. Find out **what decides whether the wrist
sensor delivers beat intervals to a Connect IQ app during an activity**, and whether the app (or a watch setting)
can make it reliable. If it can't be made reliable, say so with sources.

## Setup (identical in every session unless noted)
- Watch: Venu 2 (not 2S), part 006-B3703-00. Firmware 19.05. Component versions in every FIT file: optical HR
  sensor (FIT device_type 10) **0.06**, sensor hub (device_type 12, product 3707) **27.16**. Connect IQ API 5.0.
- App type: watch-app (not a data field). Permissions: Fit, FitContributor, Sensor, SensorHistory, SensorLogging, UserProfile.
- Sport: `SPORT_RACKET` / `SUB_SPORT_RACQUETBALL`, activity name "Handball".
- Sensor code (source/Tracker.mc), in this order:
  1. On app start: `Sensor.setEnabledSensors([SENSOR_ONBOARD_HEARTRATE, SENSOR_ONBOARD_PULSE_OXIMETRY])`,
     then `Sensor.enableSensorEvents(onInfo)` (1 Hz).
  2. When Kevin presses Start: create `SensorLogging.SensorLogger({:accelerometer => {:enabled => true},
     :gyroscope => {:enabled => true}})` (raw 100 Hz into the FIT file), `ActivityRecording.createSession(...)`
     with that logger, then `Sensor.registerSensorDataListener(onSensor, {:period => 1,
     :accelerometer => {:enabled => true, :sampleRate => 100}, :heartBeatIntervals => {:enabled => true}})`,
     then `session.start()`.
  3. `onSensor` reads `data.heartRateData.heartBeatIntervals` every second and stores the count in a FIT field `beats`.
- Kevin says he wears the watch the same way every time.

## What the data shows (files in `data/sessions/`, FIT field `beats` = intervals received that second)
| Session | App | Length | Seconds with beats | Notes |
|---|---|---|---|---|
| 2026-11-21 9:36 AM | v0.1.0 (listener: accel + beats; no `beats` field, counted from `hrv_rmssd` changes) | 93 min | 142 | some |
| 2026-11-23 4:32 PM | v0.2.2 (listener also had gyro at 100 Hz) | 81 min | 0 | 19 min sitting still, still 0 |
| 2026-11-28 10:04 AM | v0.4.0 | 114 min | 0 | |
| 2026-11-30 4:26 PM | v0.4.1 | 113 min | 0 | |
| 2026-12-05 10:07 AM | v0.4.2 | 171 min | 0 | **69 min of near-stillness** (motion < 100 mg), still 0 |
| 2026-12-10 10:30 AM | v0.4.2 | 74 min | **662** | beats in 35-44% of still seconds, 2-3% during play |
| 2026-12-11 8:31 AM | test build, Pulse Ox **not** enabled by the app | 9.6 min at a desk, HR 53-92 | 0 | 511 still seconds |

So: when beats come, they come mostly while still (motion artifacts, as expected for optical). But whether they
come **at all** is on or off for a whole session, and stillness doesn't turn it on.

## Already ruled out
- Firmware or sensor-firmware update (all three versions identical in every file).
- Watch settings: FIT `device_settings`, `user_profile`, and sport-settings messages are identical across sessions.
- App sensor code: unchanged from v0.4.0 through v0.4.3 (git).
- The app asking for Pulse Ox (one test only, 12-11). Pulse Ox values in the files are the watch's background
  reading (change at most once per session), not a live reading.
- Gyro in the live listener: removed in v0.3.0; still mostly zero after.

## Leads to check (none confirmed)
1. **Does the firmware only compute beat intervals when its own beat-interval/stress engine is running?** Garmin
   computes "BBI" (beat-to-beat intervals) on the wrist for stress, Body Battery and HRV Status, and offers it to
   partners through the Garmin Health SDK / Health API ("BBI logging", "Enhanced BBI"). Does an activity suspend it?
   Can a watch setting (stress tracking, Body Battery, Health Snapshot, Pulse Ox All Day vs Sleep vs Off, battery
   saver) or the timing of an activity start toggle it? Garmin's Enhanced BBI paper:
   https://www8.garmin.com/garminhealth/news/Garmin-Enhanced-BBI_Final.pdf
2. **Does the SensorLogger (raw 100 Hz accel + gyro) compete with the optical sensor?** It ran in every session,
   including the two with beats, so probably not, but check for reports.
3. **Startup order / listener lifetime.** Does enabling sensors before vs after `registerSensorDataListener`, or
   re-registering the listener when intervals stay empty for N seconds, change anything? One bug report notes
   startup order mattering: https://forums.garmin.com/developer/connect-iq/i/bug-reports/array-out-of-bounds-error-in-trivial-heartbeatintervalscallback
4. **The watch's own Pulse Ox "All Day" mode** taking background readings with the same sensor (the app's own
   request was ruled out, the watch's mode was not).
5. **Sport/activity type**: does the firmware treat the optical sensor differently by sport?
6. **What other Connect IQ HRV apps see.** Apps that read the optical sensor: TestHrv
   (https://github.com/vtrifonov-esfiddle/TestHrv), HRV Tracker (https://apps.garmin.com/en-US/apps/3d646bc2-7dea-47d0-bc10-b52b3ef31f22),
   fbbbrown HeartMonitor (https://www.fbbbrown.com/garmin-connect-iq/help-faq/app-help/heartmonitor/). Do their
   docs, code or reviews describe the same on/off behaviour or a workaround (e.g. code that re-registers)?
7. **SDK release notes** (https://forums.garmin.com/developer/connect-iq/b/news-announcements) for anything on
   heart-beat intervals or onboard HR; 6.3.0 fixed `getRegisteredSensors()` states for onboard HR and Pulse Ox.

Sources already read (forum users only, no Garmin staff answer found):
https://forums.garmin.com/developer/connect-iq/f/discussion/376050/heartbeatintervals-on-a-data-field ("system doesn't
provide heartBeatIntervals during activity"),
https://forums.garmin.com/developer/connect-iq/f/discussion/6644/reading-hrv-r-r-intervals-from-built-in-heart-rate-sensor,
https://forums.garmin.com/developer/connect-iq/f/discussion/235708/getting-started-in-monkey-c-with-hrv.
Official API pages (no conditions given): https://developer.garmin.com/connect-iq/api-docs/Toybox/Sensor/HeartRateData.html,
https://developer.garmin.com/connect-iq/api-docs/Toybox/Sensor.html

## What to hand back
1. A ranked list of likely causes, each with sources (link + who said it: Garmin staff, official doc, or user) and how sure you are.
2. Up to 3 tests Kevin can run at a desk (about 10 minutes each, wearing the watch), each changing one thing,
   with exactly what to change in the app or on the watch. Watch menu steps must come from the Venu 2 manual, not guesses.
3. A plain answer: can a Connect IQ app on a Venu 2 get beat intervals reliably during an activity without a chest strap? Yes, no, or unknown.

Project log with all session details: `README.md` (Tuning log). Garmin notes: `C:\Users\axel4\.claude\skills\garmin-connectiq\SKILL.md`.
