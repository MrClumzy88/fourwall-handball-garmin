# Four-Wall Handball for Garmin

A Connect IQ watch app for **four-wall handball**: the American court sport where you hit a small
rubber ball against the walls with your gloved hand (like racquetball without the racquet).
**Not** team/Olympic handball.

Built for and tested on a **Garmin Venu 2** (part 006-B3703, firmware 19.05). You start it instead of Tennis.
Recorded sessions (`data/`) are not in the repo.

## Goal
Health stats only. No scoring and no opponent tracking.

## v1 features
- **Every stat the watch lets apps read:** HR, beat-to-beat intervals (HRV), motion, pressure/altitude, temperature, calories, steps, time. Pulse Ox is TBD (may be blocked for apps during activities).
- **Work vs. rest:** rally time vs. standing time, from motion + HR.
- **Hits:** count + rough strength, left (off) hand only.
- **Games:** auto-detected from long rests, plus an optional "next game" button. Recording never stops either way.
- **Raw motion saved** so we can tune the detection later and try right-hand detection.
- **Results:** summary screen on the watch, custom charts in Garmin Connect, one row per session in an Excel log.

## Calibration session (to tune hits from real data)
Use the bottom button (next game) to mark each part:
1. Game 1: ~1 min moving around the court, no hitting
2. Game 2: 20 left-hand hits, counted
3. Game 3: 20 right-hand hits, counted
4. Game 4: a few minutes of normal play
Then plug in the watch. Session files are saved in `data/sessions/`.

## Tuning log
- 2026-11-17: 38 s test (~6 real hits per Kevin, then moving around) → 14 hits counted at 3.5 g. 8 g + 600 mg/ms at 100 Hz found only 3. Settled on 5 g + 300 mg/ms: finds the same 5 hits (seconds 3-8) across a wide range of settings and ignores the moving-around part. Pulse Ox read fine (99%). HRV came through empty (to investigate).
- 2026-11-17: 37 tennis sessions (data/tennis): no motion data, but HR dips show ~8 breaks per session, median 125 s, a quarter under 75 s (timeouts). Game split changed to 120 s rest after at least 5 min of play. Time in zone (max HR 185): Z1 21%, Z2 35%, Z3 26%, Z4 9%, Z5 1%.
- 2026-11-21: first real game, 93 min (v0.1.0). App said 233 hits, 3 games (both splits were Kevin's button), work 77%. HRV worked all session (median RMSSD 16 ms). Findings, all replayed from the raw 100 Hz data (the replay reproduces the 233 exactly):
  - The sensor clips at 8 g per axis (~13.9 g total) and ~1150 deg/s per axis. Hard swings read as a flat 12-14 g plateau, so the "sharp" test counted some and missed identical ones by luck. Max hit was 13.8 g in every game: max/avg g say nothing.
  - 16 hits were double-counted (follow-through within 1 s).
  - Walking between rallies is 100-400 mg; rallies are 3-10 s bursts above ~500 mg. 250 mg called almost everything work.
  - Auto game split never fired: no rest lasted even 60 s unbroken. There was a clear ~3 min break at min 69-72 (HR 175 → 123) that wasn't marked. Possible short break at min 30 too.
  - Pulse Ox changed only twice in 93 min (95/96): it's the watch's background value, not a live reading.
  - v0.2.0: hard hit = ≥10 g AND gyro ≥1000 deg/s (counted even if not sharp); 1 s between hits; active = 500 mg, hold 3 s; game break = ≤10 active seconds in the last 2 min, split after 5 active seconds in 30 s. Replay: 256 hits (82 hard), work 40%, one auto split at min 71.5 (the real break), none at cool-down. Summary screen shows HARD HITS instead of MAX HIT G. FIT: game_avg_hit/avg_hit replaced by game_hard_hits/hard_hits (new ids 16/17).
  - Kevin confirmed breaks at ~10:06 (min 30) and ~10:45 (min 70), besides his two button presses (min 15, 42). Break rule loosened to ≤14 active seconds in 2 min: with no button presses it finds all four breaks (15.6, 31.1, 43.9, 71.5) and nothing else; with his presses it adds just 31.1 and 71.5. Narrow margin (12 misses one, 16 adds a false split at cool-down), so re-check on the next sessions.
  - Not verified: which spikes are really ball contacts. The ~90 sharp spikes with little wrist rotation could be catches. Needs the labeled drill session above.

## Later
- Detect right-hand hits from left-wrist body motion (needs a labeled drill session: ~20 counted right-hand hits).
- Tune hit and rest thresholds after each batch of real sessions.

## Not doing
Chest strap, scoring/serve tracking, opponent records, screen lock.

## Using it on the watch
- Top button: START. During play: pause, which opens the menu (Resume / Save / Discard).
- Bottom button during play: next game. Taps are ignored.
- Swipe up/down during play flips pages (dots on the left): main (game time, total, Pulse Ox, hits) / hits (total, hard, this game's) / effort (work %, work minutes, HRV, calories). Heart rate stays on top of every page.
- Saves as Racquetball sport, named "Handball", in Garmin Connect.

## Build / install
Uses the `garmin-connectiq` skill (`C:\Users\axel4\.claude\skills\garmin-connectiq`): scripts + all the gotchas.
- Test / build / simulator: `bash ~/.claude/skills/garmin-connectiq/scripts/ciq.sh test|build|run`
- Install: `watch.ps1 -Action install -Prg bin\Handball.prg`, then unplug the watch.
- Tuning numbers are at the top of `source/Tracker.mc`.

## Setup (done 2026-11-17)
- Java: Eclipse Temurin JDK 17 (winget)
- SDK Manager: `%LOCALAPPDATA%\Programs\ConnectIQ-SDK-Manager\sdkmanager.exe`
