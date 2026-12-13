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

## Calibration (guided, v0.4.0)
Start, press the top button, scroll to **Calibrate** (under Discard). About 10-12 min, 24 steps:
still / walk / run / shuffle, left throws, left hits (underhand, sidearm, overhand, soft, hard), air swings,
catches, bounces, right throws, right hits, serve, clap, fix gloves, rally alone, stand still 60 s.
- Each step: 5 s countdown, long buzz = go. Timed steps move on by themselves. Counted steps (5 times): press the
  bottom button when done. Top button = menu: Redo step (during the countdown: redo the one just finished) /
  Skip step / End calibrate.
- Calibration hits and time stay out of the totals, work/rest and games. No press for 3 min on a counted step ends it, so
  forgetting never stops normal counting.
- Results screen: left hits seen vs real, false hits, right hits seen. The watch does NOT retune itself; the labeled
  data is for tuning on the PC.
- FIT: `cal_step` (id 19) every second: 0 = normal, 1-99 = doing that step, 100 + id = getting ready. If an id
  appears twice (redo), the last run counts. Step ids are in `source/Calibration.mc`.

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
- 2026-11-23: second real session, 81 min (v0.2.2): 8 min warm-up, 19 min sitting, then 5 games (53 min). App said 177 hits (75 hard), work 29%, 6 games. Replay of the raw data matches exactly (177 / 75 / 1459 s work). Games only: 116 hits, work 36%.
  - HRV was zero the whole session, even sitting still for 19 min. v0.2.x added the gyro to the live listener; that is the prime suspect, not proven. Also, the 11-21 note above was wrong: HRV was NOT working. The value changed only 142 times in 93 min and froze for up to 285 s, so ignore that 16 ms median.
  - 8 bumps counted as hits while sitting (6 clearly inside the break).
  - Game splits: with the button presses, 5 for 5, no extras (the first was automatic, after the sit). With no presses, auto alone would find only 2 of 5 (28.2, 71.5) plus one extra at 44.8. A shorter minimum game (200 s work) finds 4 of 5, but it fires just before the button and makes duplicate games, so left alone.
  - Hits split into two clear groups by wrist speed: above 1000 deg/s (swings) and below 800 (jolts, maybe catches). All 8 sitting bumps were in the slow group, and so are ~60% of game hits. Can't tell catches from soft hits without the labeled drill.
  - v0.3.0: live gyro removed (raw gyro still saved). Hard hit = >= 10 g and >= 7 samples above 6 g; replay 256/78 vs 256/82 (11-21), 178/77 vs 177/75 (11-23). Hits during a detected break don't count unless play resumes within 30 s; with both changes 253/78 and 172/77. HRV shows "--" after 5 s without beats. FIT: game_max_hit (7) replaced by beats per second (new id 18) so the next session shows whether HRV data is arriving.
  - Not verified: that removing the gyro brings heart beats back. Heart rate was far lower than 11-21; Kevin confirmed it was easy play, so the reading is fine.
- 2026-11-24: v0.4.0 adds guided calibration. FIT: max_hit (13) replaced by cal_step (19), the 16-field limit is full.
- 2026-11-28 session (114 min): auto split 7 times (29.2, 39.9, 54.6, 71.7, 81.6, 94.5, 114.4). The last made a 2.3 s "Game 8" from walking off before Save.
  - v0.4.1 (2026-11-30): play-resumed needs 8 active s in 30 s (was 5). Replay in 100-sample chunks reproduces the app's splits exactly. With 8: 11-28 loses only the bogus 114.4 split; 11-21 (15.7, 31.3, 44.0, 71.6) and 11-23 keep every break. Splits land 0-2 min later. The change was drafted by Google's agent; checked by replay before shipping.
- 2026-11-30 session (113 min, 4:26-6:19 PM, v0.4.1): app said 227 hits (71 hard), work 31%, 6 games. No calibration run (cal_step all 0).
  - Splits: button 5.5 (end of warm-up), **auto 29.0 and 54.9** (replay from the recorded motion field matches within 1 s), button 55.8, button 83.0 (auto would have fired at 84.1). v0.4.1 auto splits worked; no bogus split at the walk-off.
  - Problem: the 55.8 press came 54 s after the auto split, so a 0.9-min "game" with 5 hits. Same duplicate pattern as 11-23. Fix idea: a button press soon after an auto split (little work in the new game) confirms it instead of adding a lap.
  - Last lap (83-113.5) = ~15 min of light play (HR ~110) + ~14 min cool-down. Paused and resumed once at 102.4.
  - HRV: zero beats the whole session, with no gyro in the live listener. So the gyro was NOT the cause; heart-beat intervals look unavailable to the app during this activity. Pulse Ox flat at 99 (background value again). Garmin forum reports agree: the wrist sensor gives apps no beat intervals during activities, and apps can't start a live Pulse Ox reading. Only real HRV fix is a chest strap (listed under "Not doing"). Asked Kevin 2026-12-02 whether to drop both from the screen.
  - v0.4.2 (2026-12-02): bottom button within 3 min of an AUTO split opens a "New game?" popup: top = yes, bottom = no, no answer in 10 s = no. Presses after a button split, or later than 3 min, split right away as before. 5 new unit tests (37 pass); layout checked in the simulator. Installed on the watch 2026-12-02.
- 2026-12-05 session (171 min, 10:07 AM-12:58 PM, v0.4.2): app said 284 hits (78 hard), 6 games, work 25%. `tools/replay.py` reproduces it exactly (hits, hard hits, every game). No Calibrate run again; zero heart beats again; Pulse Ox 95/96 (background).
  - Shape: play 10:07-10:29, 20 min break, play 10:50-11:02, 25 min break, three games 11:27-12:17 (auto splits at 11:47 and 12:03 after ~2 min breaks), then 41 min resting before Save (no bogus split, good).
  - **First wrong auto split (1 of 21 across 5 sessions):** 11:08, inside the 25 min break. About 3 min of light hitting (11:05-11:08, HR ~110, a few hits) passed "play resumed". Play stopped right after (1 active second in the next 2 min; real splits have 4-30 in the next minute, 10-52 in two). So app "Game 3" (11:08-11:29, 2.5 min work, HR 103) is a break. Because it had < 240 s work, the real restart at ~11:27 couldn't auto split; Kevin pressed the button at 11:29 (21 min after the auto split, so no popup).
  - Nothing before a split tells this one apart (its last 30/60/90 s look like real restarts). "Need >= 1 hit in the resume window" avoids it only by luck (hits 30 s earlier) and delays 11-30's last split by 5 min. The only robust fix is confirming a split ~2 min later, which puts every game boundary in Garmin Connect ~2 min late. Left as is for now; revisit if it happens again.
  - The "New game?" popup never came up (the one press was 21 min after an auto split): still untested in a real game.
  - Hit counts and right-hand hits can't be tuned further without labeled data: next session should include one Calibrate run.
- 2026-12-05 session (171 min, 10:07 AM-12:59 PM, v0.4.2): app said 284 hits (78 hard), work 25%, 6 games, avg HR 117, max 169. No calibration run (cal_step all 0).
  - Splits at 43.8, 60.9, 81.9, 100.2, 115.9 min. Replaying the break rule from the recorded motion field: 43.8, 60.9, 100.2, 115.9 were auto (exact match), 81.9 was the button. Last lap (116-171) = 55 min with only 452 s work, no break found.
  - FIT laps all say trigger "manual", so the file alone can't tell auto from button splits, and there's no record of whether the "New game?" popup came up.
  - HRV: zero beats again (3rd session in a row). Pulse Ox only 95/96 (background value). Kevin decided 2026-12-06: keep both on the screen and in the FIT file. Don't ask again.
- v0.4.3 (2026-12-06): code cleanup only, no behavior change. One pill helper for WORK/REST, YES/NO and calibration pills; pause-menu actions merged; dead code removed. 37 tests pass; play screen, WORK/REST and popup pills checked in the simulator. Not installed (watch has 0.4.2, which behaves the same).
- 2026-12-10 session (74 min, 10:30-11:43 AM, v0.4.2, **cut-throat**, 3 players): app said 184 hits (65 hard), 4 games, work 35%, avg HR 133, max 175, 750 cal. `tools/replay.py` reproduces it exactly; all 3 splits were auto (10:40, 11:00, 11:23), no button, no Calibrate run.
  - Kevin remembered "about 4 games". Data reads as warm-up + 3 games: 10:30-10:40 never above HR 130 (avg 106), then three ~20 min games with clear 3 min breaks (10:57-11:00, 11:20-11:23, HR down to ~110).
  - Two lulls didn't split: 10:49-10:51 (10 active s in 2 min, but the game had only 200 s work, < 240) and 11:32-11:34 (15 active s, one over the limit; HR 147 → 121). Not clear breaks; left alone.
  - Cut-throat = more work: 35% vs 25-31% in the last 3 sessions, HR 133 vs 117 on 12-05. Hits per work minute about the same (~7).
  - **Heart beats came through for the first time since 11-21** (662 of 4416 s; RMSSD 18-33 ms at rest, 1-10 ms in play). Pulse Ox 96/97 (background).
  - Why (checked 2026-12-11): when beats come, they come when still: beats in 35-44% of still seconds (motion < 100 mg) vs 2-3% in play (11-21 the same pattern, weaker: 7-8% vs ~1%). But 12-05 had 69 min still (more than 12-10's 20) and zero beats, so waiting between rallies (Kevin's idea, cut-throat had more) doesn't explain on vs off. It's on or off for a whole session. Same in every file: firmware 19.05, optical sensor 0.06, sensor hub 27.16, device settings, user profile, sport settings; app sensor code unchanged since v0.4.0. Kevin wore the watch the same.
  - Garmin's docs (HeartRateData, Sensor) give no conditions at all for wrist beat intervals. Only forum users: "system doesn't provide heartBeatIntervals during activity" and optical beat data is rough. So: undocumented and per-session; can't be fixed from our side without a test. Test idea: Start, sit still 1 min, check HRV on the effort page, Discard; repeat a few times, then once with Pulse Ox off in the app (USE_SPO2 = false), since Pulse Ox shares the optical sensor. No sign of a conflict in the data: the app enables Pulse Ox every session (12-10 too), the value updates at most once a session, and 12-10's one update (11:00, in a break) came mid-burst of beats (94 in the 2 min before, beats after too).
  - 2026-12-11 test, Pulse Ox off in the app (scratch build, "Beat test", 9.6 min at Kevin's desk, 8:31 AM): **zero beats** in 511 still seconds, HR 53-92. So the app's Pulse Ox request isn't what blocks beats, and stillness + low HR isn't enough. Pulse Ox still read 95/96 with the app not asking for it: confirms it's the watch's own background value. Cause of the on/off still unknown; beats are a rare bonus, HRV shows "--" otherwise. Stopped digging here; open questions handed off in `heartbeat-research-brief.md` for a research agent.
- v0.4.3 installed 2026-12-11 (normal build, Pulse Ox on) after the test. The same code (as the test build) ran fine on the watch, Save worked.
- **v0.5.0 (2026-12-11): heart-rate recovery**, installed on the watch 9:01 AM. = peak HR within 10 s of the last burst of play minus HR 60 s later (bpm). "Play" = active second with >= 4 active in the last 10 s, so a stray move in the break doesn't restart it. Measured after every pause, but only kept for the break that ends a game: auto break, button press during the break, or Save.
  - Why only game breaks: replayed on all sessions, 1-min lulls between rallies happen several times a game and read -19..+34 (walking, serving). Exact replay (`tools/replay.py`, hits and games still match the app), recovery per game in order: 12-10: --, 19, 35, 6; 12-05: 17, 4, --, 37, 26, 23; 11-30: --, 27, 19, --, 13, 9 ("--" = warm-up or a 1-min fake game). Harder games give bigger drops; Save right after play gives a weak last value (12-10's 6: walked off 2 min after the last rally).
  - Screen: effort page is now WORK % | CALORIES / HRV MS | HR RECOVERY (last game's, "--" until the first). WORK MIN dropped from the screen (still in the FIT file as work_time).
  - FIT: lap field `game_recovery` (id 20, bpm, 0 = not measured). Session field rest_time (id 11) retired for it (rest = total - work; the 16-field limit is full).
  - `tools/replay.py` replays recovery too and prints the app's `game_recovery` next to it, so the next session checks the watch against the replay. 42 unit tests pass (5 new); layout checked in the simulator with worst-case numbers.
- 2026-12-12 session (178 min, 10:00 AM-12:57 PM, **first real game on v0.5.0**): app said 309 hits (83 hard), 8 games, work 29%, avg HR 114, max 172, 1207 cal. `tools/replay.py ... 48.6,91.1,111.8` reproduces it exactly (hits, hard hits, every game). Auto splits 21.4, 37.9, 60.9, 136.2; button 48.6, 91.1, 111.8. No Calibrate run; zero heart beats again; Pulse Ox 94/95 (background).
  - **HR recovery works on the watch**: 29, 14, --, 23, --, 17, 27, 29, identical to the replay. The two "--" games ended with a button press during play (no break measured).
  - **Second wrong auto split (2 of ~30, after 12-05):** 11:01, a 15 s burst (4 hits, 13 active s) 2 min into a 25 min break (10:59-11:25). The break had gone pending only 13 s before. Next 2 min: 1 active s (12-05's false split: also 1). Fake "Game 5" (11:01-11:31, HR 97) had < 240 s work, so the real restart at 11:25 couldn't split; Kevin pressed at 11:31. Without his 10:48 press, auto alone would have split right (55.1, 85.4).
  - Two clear breaks not split because the game before had < 240 s work (MIN_GAME_WORK): 10:43-10:46 (162 s work, 13 active s in 2 min, HR 158 → 115) and 11:58-12:01 (189 s work, 1 active s, HR 143 → 91). Looks like short games (~6 min). Kevin's presses at 10:48 and 11:31 came 3-6 min after the restarts.
  - The 11:51:48 press landed the same second auto would have split. "New game?" popup still never came up.
  - Kevin said fix it (2026-12-13): v0.6.0 below.
- **v0.6.0 (2026-12-13): game splits confirmed**, installed on the watch 12:24 PM (v0.5.0 backup: `bin\Handball-0.5.0.prg`).
  - After "play resumed", the split is kept only once play goes on: when the burst that triggered it ends (3 quiet s), 4 more active s, or 12 active s in all (nonstop play), within 2 min. Otherwise the break goes on (the burst's hits don't count). The lap starts when confirmed; the game's clock, work and hits count from the resume. Button pressed while it's waiting = new game from the resume, no popup.
  - Deep break: <= 3 active s in 2 min after >= 120 s game work also ends a game (normal break still needs 240 s), for short games.
  - HR recovery: within one break the biggest drop is kept (a burst in the break replaced 12-12's 23 with 0 in the replay; 12-05 game 1 would read 6 instead of 17).
  - Replayed on all 7 sessions (`tools/replay.py`, now `--v05` reproduces v0.4.1-v0.5.0 sessions exactly): both false splits gone (12-05 now splits at the real restart 11:27, 12-12 at 11:25), 12-12 gets 12:01, 11-28's 55.0 moves to the real restart at 52.5, nothing else changes. Real restarts confirm 7-74 s later (median ~27 s); they all had >= 8 active s after the burst, the false ones 1. Tried and dropped: lower MIN_GAME_WORK (180/150/120 split mid-game lulls and blocked real breaks), deep break at 5-7 active / 60 s (split warm-ups).
  - 12-12's 10:43-10:46 break (13 active s, 162 s work) still doesn't split: too close to normal lulls.
  - 48 unit tests pass (6 new). Simulator: starts and records. Not checked yet: a real game with v0.6.0 (watch the split buzz come ~30 s into the new game).

## Later
- Detect right-hand hits from left-wrist body motion (needs a labeled drill session: ~20 counted right-hand hits).
- Tune hit and rest thresholds after each batch of real sessions.

## Not doing
Chest strap, scoring/serve tracking, opponent records, screen lock.

## Using it on the watch
- Top button: START. During play: pause, which opens the menu (Resume / Save / Discard / Calibrate).
- Bottom button during play: next game (during calibration: done with this step). Within 3 min of an automatic split it asks "New game?" first (top = yes, bottom = no, no answer = no). Taps are ignored.
- Automatic split: after a break, the "GAME n" buzz comes once play has clearly started again (usually 10-60 s in); the new game's clock counts from the restart.
- Swipe up/down during play flips pages (dots on the left): main (game time, total, Pulse Ox, hits) / hits (total, hard, this game's) / effort (work %, calories, HRV, HR recovery). Heart rate stays on top of every page.
- Saves as Racquetball sport, named "Handball", in Garmin Connect.

## Build / install
Uses the `garmin-connectiq` skill (`C:\Users\axel4\.claude\skills\garmin-connectiq`): scripts + all the gotchas.
- Test / build / simulator: `bash ~/.claude/skills/garmin-connectiq/scripts/ciq.sh test|build|run`
- Install: `watch.ps1 -Action install -Prg bin\Handball.prg`, then unplug the watch.
- Tuning numbers are at the top of `source/Tracker.mc`.
- New session: `watch.ps1 -Action pull -Dest data\sessions`, then `python tools/replay.py data/sessions/<file>.fit [button minutes]` to compare the app with a replay of its rules (edit `RULES` to test new values; add `--v05` for sessions recorded with v0.5.0 or older).

## Setup (done 2026-11-17)
- Java: Eclipse Temurin JDK 17 (winget)
- SDK Manager: `%LOCALAPPDATA%\Programs\ConnectIQ-SDK-Manager\sdkmanager.exe`
