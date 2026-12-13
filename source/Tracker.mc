import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Attention;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Sensor;
import Toybox.SensorHistory;
import Toybox.SensorLogging;
import Toybox.System;
import Toybox.WatchUi;

// Records a handball session and works out hits, work/rest time and games.
// All tuning numbers are at the top so they can be adjusted after real sessions.
class Tracker {
    // ---- tuning (adjust after looking at real sessions) ----
    // 2026-11-17 test (38 s, no hits, just moving): spikes of 3.5-11 g, so 3.5 g was far too low.
    const SAMPLE_RATE = 100;         // accelerometer samples per second
    const HIT_THRESHOLD_MG = 5000;   // peak must reach this (milli-g)...
    const HIT_JERK_MG_PER_MS = 300;  // ...and be a sudden jolt (impact), not a smooth swing
    // 5 g + 300 picks the same 5 hits (seconds 3-8) across 4-6 g and 300-400 mg/ms; Kevin said ~6.
    const HIT_WINDOW_MS = 350;       // one hit can't be counted twice within this window
    // 2026-11-21 game (93 min): 16 hits were counted twice (follow-through ringing < 1 s later).
    const HIT_REFRACTORY_MS = 1000;  // no new hit starts within this long of a counted one
    // The sensor clips at 8 g per axis and ~1150 deg/s per axis, so a full swing reads as a flat
    // 12-14 g plateau where the "sharpness" test is luck. A swing this big AND this long counts
    // as a (hard) hit even when it isn't sharp. v0.2 used gyro >= 1000 deg/s instead; replayed,
    // this accel-only rule gives 256/78 vs 256/82 (11-21) and 178/77 vs 177/75 (11-23), and
    // barely moves for 5-9 samples.
    const HARD_HIT_MG = 10000;
    const HARD_HOLD_MG = 6000;       // samples at or above this...
    const HARD_HOLD_SAMPLES = 7;     // ...in the hit window (10 ms each)
    // 2026-11-21: rallies are 3-10 s bursts above ~500 mg; walking between rallies is 100-400 mg.
    // The old 250 mg / 4 s called 77% of the session "work"; 500 / 3 gives ~40%.
    const WORK_MOTION_MG = 500;      // wrist movement (std dev, milli-g) that counts as active
    const WORK_HOLD_S = 3;           // stay "working" this long after the last active second
    // Game break = in the last 2 min, at most 14 active seconds. (The old "120 s of unbroken rest"
    // never fired: picking up the ball or a drink reset it.) Split once play really resumes.
    // 2026-11-21 (Kevin confirmed breaks at min ~15, ~30, ~42, ~70): with no button presses this
    // finds all four (15.6, 31.1, 43.9, 71.5) and nothing else. Thin margin: 12 misses min 15,
    // 16 adds a false split at the cool-down. Re-check after more sessions.
    const BREAK_WINDOW_S = 120;
    const BREAK_MAX_ACTIVE_S = 14;
    const RESUME_WINDOW_S = 30;      // play resumed = this many active seconds...
    // 2026-11-28: 5 made a 2.3 s Game 8 while walking off before Save. Replayed (100-sample
    // chunks, reproduces the app's splits exactly): 8 drops that split and keeps every real
    // break on 11-21, 11-23 and 11-28; splits land 0-2 min later (hits in the last 30 s still
    // go to the new game).
    const RESUME_ACTIVE_S = 8;       // ...within the last RESUME_WINDOW_S
    // 2026-12-05 and 2026-12-12: a 15 s burst of hitting 2 min into a long break passed "play
    // resumed" and split; nothing followed (1 active second in the next 2 min), so the break
    // became a fake game and the real restart couldn't split (too little work). So a resume is
    // only kept once play goes on: after the burst that triggered it ends (3 quiet seconds),
    // 4 more active seconds, or 12 in all (nonstop play), within 2 min. Otherwise the break
    // continues. Replayed on all 7 sessions: both false splits gone, every real split kept;
    // real restarts confirm 7-74 s later (median ~27 s) with >= 8 active s vs 1 for the bursts.
    // The lap starts when confirmed; the game clock, work and hits count from the resume.
    const CONFIRM_QUIET_S = 3;
    const CONFIRM_ACTIVE_S = 4;
    const CONFIRM_ALL_ACTIVE_S = 12;
    const CONFIRM_WINDOW_S = 120;
    const MIN_GAME_WORK_S = 240;     // a game needs at least this much work before auto split
    // 2026-12-12: two ~6 min games (162 and 189 s work) never split. A near-total rest (at most
    // 3 active seconds in 2 min) after 2 min of work is a break too. Replayed: finds the clear
    // one (12:01, HR 143 -> 91), moves 11-28's 55.0 split back to the real restart at 52.5,
    // nothing else changes. 7 active / 60 s work started splitting warm-ups and lulls.
    const DEEP_BREAK_MAX_ACTIVE_S = 3;
    const DEEP_MIN_GAME_WORK_S = 120;
    // 2026-11-30: Kevin pressed "next game" 54 s after an auto split (missed the buzz) and got a
    // 0.9 min extra game; 11-23 had the same. A press this soon after an AUTO split asks
    // "new game?" first: top = yes, bottom = no, no answer = no.
    const ASK_AFTER_AUTO_S = 180;
    const ASK_SHOW_S = 10;
    const USE_SPO2 = true;           // try to read Pulse Ox during play
    const BEAT_GAP_S = 5;            // no beats for this long = start HRV over (don't show a frozen value)
    // Heart-rate recovery (2026-12-11; wrist beats for HRV rarely arrive, plain HR always does)
    // = peak HR around the moment play stops minus HR one minute later, in bpm. Measured after
    // every pause but only KEPT for the break that ends a game (auto break, button, or Save):
    // replayed, 1-min lulls between rallies are common and noisy (-19..+34), game breaks 31-42.
    // Within one break the biggest drop is kept (v0.6.0): a burst of hitting in the break would
    // otherwise overwrite the game's 23 with ~0 (12-12), and the game's real end gives the
    // biggest drop (12-05: 6 then 17 as play petered out).
    // "Play" = an active second in a dense burst, so one stray movement in the break doesn't count.
    const REC_S = 60;                // measure this long after the last play second
    const REC_PEAK_S = 10;           // peak = highest HR within this many s either side of it
    const REC_PLAY_WINDOW_S = 10;    // play second = active, with at least...
    const REC_PLAY_ACTIVE_S = 4;     // ...this many active seconds in the last REC_PLAY_WINDOW_S

    // ---- states ----
    enum { IDLE, RECORDING, PAUSED, DONE }
    var state = IDLE;

    var session = null;
    var logger = null;

    // FIT fields
    var fHitG, fMotion, fWorking, fHrv, fSpo2, fBeats, fCal;
    var fLapHits, fLapWork, fLapHard, fLapRec;
    var fHits, fWorkS, fWorkPct, fHard, fGames;

    // running totals
    var hits = 0;
    var hardHits = 0;
    var maxG = 0.0;
    var workS = 0;
    var restS = 0;
    var game = 1;
    var gameHits = 0;
    var gameHardHits = 0;
    var gameWorkS = 0;
    var gameStartMs = 0;    // activity timer (ms) when this game started
    var pendingSplit = false;
    // play resumed after a break, waiting to see it go on (confirmSec = -1: not waiting)
    var confirmSec = -1;
    var confirmMs = 0;          // activity time when play resumed: the new game's start
    var confirmHitMs = 0;       // sample time then: hits from RESUME_WINDOW_S before it count
    var confirmQuiet = 0;       // quiet seconds in a row since (until CONFIRM_QUIET_S)
    var confirmAfter = 0;       // active seconds after those quiet seconds
    var confirmAll = 0;         // active seconds since play resumed
    var confirmWork = 0;        // work seconds since play resumed (go to the new game)
    var lastSplitAuto = false;  // was the last game split automatic?
    var askUntilMs = -1;        // "new game?" popup shown until this activity time (ms)
    // 1 = active second; ring buffer over the last BREAK_WINDOW_S seconds
    var actRing = null;
    var hrRing = null;      // heart rate for the same seconds (0 = no reading)
    var lastPlaySec = -1000;
    var recVal = -1;        // last measurement (bpm), -1 = none / no heart rate
    var recFor = -1;        // the play second it was measured from (-1 = used up)
    var lastRec = 0;        // shown on screen: last game's recovery, 0 = none yet
    var gameRec = 0;        // this game's recovery, written to its lap (0 = not measured)
    var recKept = false;    // gameRec holds a measurement (it can be 0)
    var actPos = 0;
    var actCount = 0;
    var working = false;
    var motion = 0;
    var rmssd = 0;
    var spo2 = 0;

    // hit detection state
    var sampleIdx = 0;
    var secIdx = 0;
    var lastActiveSec = -100;
    var hitOpen = false;
    var hitStartMs = 0;
    var hitPeakMg = 0.0;
    var hitJerk = 0.0;
    var hitHold = 0;        // samples >= HARD_HOLD_MG in the open window
    var lastHitMs = -100000;
    var prevMg = 1000.0;
    var secPeakG = 0.0;

    // Hits seen during a game break: [time ms, hard, g]. Only counted if play resumes within
    // RESUME_WINDOW_S (2026-11-23: 6 bumps were counted in 19 min of sitting).
    var breakHits = [];

    // heart-beat intervals for HRV
    var beats = [];
    var beatGapS = 0;

    // shown on screen for a moment after a game split
    var flashText = null;
    var flashUntilMs = 0;

    // guided calibration (null = not calibrating)
    var cal = null;

    var summary = null;

    function initialize() {
        actRing = new [BREAK_WINDOW_S];
        hrRing = new [BREAK_WINDOW_S];
        for (var i = 0; i < BREAK_WINDOW_S; i++) {
            actRing[i] = 0;
            hrRing[i] = 0;
        }
        try {
            if (USE_SPO2) {
                Sensor.setEnabledSensors([Sensor.SENSOR_ONBOARD_HEARTRATE, Sensor.SENSOR_ONBOARD_PULSE_OXIMETRY]);
            } else {
                Sensor.setEnabledSensors([Sensor.SENSOR_ONBOARD_HEARTRATE]);
            }
        } catch (e) {
            Sensor.setEnabledSensors([Sensor.SENSOR_ONBOARD_HEARTRATE]);
        }
        Sensor.enableSensorEvents(method(:onInfo));
    }

    // 1 Hz sensor info (used for the screen while idle)
    function onInfo(info as Sensor.Info) as Void {
        if (state == IDLE) {
            WatchUi.requestUpdate();
        }
    }

    function start() {
        if (state == IDLE) {
            try {
                logger = new SensorLogging.SensorLogger({
                    :accelerometer => {:enabled => true},
                    :gyroscope => {:enabled => true}
                });
            } catch (e) {
                logger = null;
            }
            var opts = {
                :name => "Handball",
                :sport => Activity.SPORT_RACKET,
                :subSport => Activity.SUB_SPORT_RACQUETBALL
            };
            if (logger != null) {
                opts[:sensorLogger] = logger;
            }
            session = ActivityRecording.createSession(opts);
            makeFields();
            // No gyro here on purpose: v0.2.x asked for it and got zero heart beats in 81 min
            // (2026-11-23), v0.1.0 without it got some. Raw gyro is still saved by the logger.
            Sensor.registerSensorDataListener(method(:onSensor), {
                :period => 1,
                :accelerometer => {:enabled => true, :sampleRate => SAMPLE_RATE},
                :heartBeatIntervals => {:enabled => true}
            });
            session.start();
            state = RECORDING;
            vibe(300);
        } else if (state == PAUSED) {
            session.start();
            state = RECORDING;
            vibe(200);
        }
        WatchUi.requestUpdate();
    }

    function pause() {
        if (state == RECORDING) {
            closeHit();
            session.stop();
            state = PAUSED;
            vibe(200);
            WatchUi.requestUpdate();
        }
    }

    function makeFields() {
        var R = FitContributor.MESG_TYPE_RECORD;
        var L = FitContributor.MESG_TYPE_LAP;
        var S = FitContributor.MESG_TYPE_SESSION;
        var F = FitContributor.DATA_TYPE_FLOAT;
        var U8 = FitContributor.DATA_TYPE_UINT8;
        var U16 = FitContributor.DATA_TYPE_UINT16;
        var U32 = FitContributor.DATA_TYPE_UINT32;

        fHitG     = session.createField("hit_strength", 0, F,   {:mesgType => R, :units => "g"});
        fMotion   = session.createField("motion",       1, U16, {:mesgType => R, :units => "mg"});
        fWorking  = session.createField("working",      2, U8,  {:mesgType => R, :units => "0/1"});
        fHrv      = session.createField("hrv_rmssd",    3, U16, {:mesgType => R, :units => "ms"});
        fSpo2     = session.createField("spo2",         4, U8,  {:mesgType => R, :units => "%"});
        fBeats    = session.createField("beats",       18, U8,  {:mesgType => R, :units => "beats"});
        fCal      = session.createField("cal_step",    19, U8,  {:mesgType => R, :units => "step"});

        fLapHits  = session.createField("game_hits",    5, U16, {:mesgType => L, :units => "hits"});
        fLapWork  = session.createField("game_work",    6, U32, {:mesgType => L, :units => "s"});
        // id 7 (game_max_hit) retired 2026-11-24: always ~13.8, its slot went to "beats".
        // ids 8 (game_avg_hit) and 14 (avg_hit) retired 2026-11-21: avg g is meaningless when
        // the sensor clips at ~13.9 g. New ids so old and new files never mix field types.
        fLapHard  = session.createField("game_hard_hits", 16, U16, {:mesgType => L, :units => "hits"});

        fHits     = session.createField("total_hits",   9, U16, {:mesgType => S, :units => "hits"});
        fWorkS    = session.createField("work_time",   10, U32, {:mesgType => S, :units => "s"});
        // id 11 (rest_time) retired 2026-12-11: rest = total time - work. Its slot went to
        // game_recovery (new id 20, lap): heart-rate drop in the first minute of the break.
        fLapRec   = session.createField("game_recovery", 20, U8, {:mesgType => L, :units => "bpm"});
        fWorkPct  = session.createField("work_pct",    12, U8,  {:mesgType => S, :units => "%"});
        // id 13 (max_hit) retired 2026-11-24 for "cal_step" (16 fields is the limit)
        fHard     = session.createField("hard_hits",   17, U16, {:mesgType => S, :units => "hits"});
        fGames    = session.createField("games",       15, U8,  {:mesgType => S, :units => "games"});
    }

    // Called once a second with the last second of raw sensor data.
    function onSensor(data as Sensor.SensorData) as Void {
        if (state != RECORDING) {
            return;
        }
        calTick();
        var a = data.accelerometerData;
        var hr = data.heartRateData;
        var sp = 0;
        var info = Sensor.getInfo();
        if (info has :oxygenSaturation && info.oxygenSaturation != null) {
            sp = info.oxygenSaturation;
        }
        var bpm = (info != null && info.heartRate != null) ? info.heartRate : 0;
        processSecond(
            a != null ? a.x : null, a != null ? a.y : null, a != null ? a.z : null,
            hr != null ? hr.heartBeatIntervals : null,
            sp, bpm);
        WatchUi.requestUpdate();
    }

    // The core logic for one second of data. Separate so tests can feed fake data.
    function processSecond(xs, ys, zs, ib, sp, bpm) {
        secIdx++;
        secPeakG = 0.0;

        if (xs != null && xs.size() > 0) {
            var n = xs.size();
            var sum = 0.0;
            var sumSq = 0.0;
            for (var i = 0; i < n; i++) {
                var x = xs[i];
                var y = ys[i];
                var z = zs[i];
                var m = Math.sqrt(x * x + y * y + z * z);
                sum += m;
                sumSq += m * m;
                sampleIdx++;
                checkHit(m, (sampleIdx * 1000) / SAMPLE_RATE);
            }
            var mean = sum / n;
            var v = sumSq / n - mean * mean;
            motion = v > 0 ? Math.sqrt(v).toNumber() : 0;
        } else {
            motion = 0;
        }

        // HRV from beat-to-beat intervals. Beats come in bursts on the wrist (2026-11-21: the
        // value changed only 142 times in 93 min), so drop old ones after a gap.
        var newBeats = 0;
        if (ib != null) {
            for (var j = 0; j < ib.size(); j++) {
                var b = ib[j];
                if (b >= 300 && b <= 2000) {
                    if (newBeats == 0 && beatGapS >= BEAT_GAP_S) {
                        beats = [];
                    }
                    beats.add(b);
                    newBeats++;
                }
            }
            if (beats.size() > 60) {
                beats = beats.slice(-60, null);
            }
            rmssd = calcRmssd();
        }
        beatGapS = newBeats > 0 ? 0 : beatGapS + 1;
        if (beatGapS >= BEAT_GAP_S) {
            rmssd = 0;    // shows "--"
        }

        // Pulse Ox (0 = no reading this second)
        spo2 = sp;

        // calibration is not play: leave work/rest, break and game logic exactly as they were
        if (calibrating()) {
            working = false;
            writeSecond(newBeats);
            return;
        }

        // work vs rest
        var active = motion >= WORK_MOTION_MG;
        if (active) {
            lastActiveSec = secIdx;
        }
        actCount += (active ? 1 : 0) - actRing[actPos];
        actRing[actPos] = active ? 1 : 0;
        hrRing[actPos] = (bpm != null && bpm > 0) ? bpm : 0;
        actPos = (actPos + 1) % BREAK_WINDOW_S;

        // heart-rate recovery: one minute after the last burst of play
        if (active && recentActive(REC_PLAY_WINDOW_S) >= REC_PLAY_ACTIVE_S) {
            lastPlaySec = secIdx;
        }
        if (secIdx - lastPlaySec == REC_S) {
            measureRecovery();
            if (pendingSplit) {
                takeRecovery();     // already on a game break: this is its recovery
            }
        }

        // game break: the last 2 min were nearly all rest. Split once play has really
        // resumed (not on one stray movement or one burst), so recording never stops.
        if (pendingSplit) {
            if (confirmSec < 0) {
                if (recentActive(RESUME_WINDOW_S) >= RESUME_ACTIVE_S) {
                    confirmSec = secIdx;
                    confirmMs = nowMs();
                    confirmHitMs = (sampleIdx * 1000) / SAMPLE_RATE;
                    confirmQuiet = 0;
                    confirmAfter = 0;
                    confirmAll = 0;
                    confirmWork = 0;
                }
            } else {
                if (confirmQuiet < CONFIRM_QUIET_S) {
                    confirmQuiet = active ? 0 : confirmQuiet + 1;
                } else if (active) {
                    confirmAfter++;
                }
                if (active) {
                    confirmAll++;
                }
                if (confirmAfter >= CONFIRM_ACTIVE_S || confirmAll >= CONFIRM_ALL_ACTIVE_S) {
                    nextGame(false);
                } else if (secIdx - confirmSec >= CONFIRM_WINDOW_S) {
                    confirmSec = -1;    // just a burst: still on the break
                }
            }
        } else if (secIdx >= BREAK_WINDOW_S
                   && ((actCount <= BREAK_MAX_ACTIVE_S && gameWorkS >= MIN_GAME_WORK_S)
                       || (actCount <= DEEP_BREAK_MAX_ACTIVE_S && gameWorkS >= DEEP_MIN_GAME_WORK_S))) {
            pendingSplit = true;
            takeRecovery();
        }

        working = (secIdx - lastActiveSec) < WORK_HOLD_S;
        if (working) {
            workS++;
            gameWorkS++;
            if (confirmSec >= 0) {
                confirmWork++;
            }
        } else {
            restS++;
        }

        writeSecond(newBeats);
    }

    function writeSecond(newBeats) {
        if (session != null) {
            fHitG.setData(secPeakG);
            fMotion.setData(motion > 65000 ? 65000 : motion);
            fWorking.setData(working ? 1 : 0);
            fHrv.setData(rmssd > 65000 ? 65000 : rmssd);
            fSpo2.setData(spo2);
            fBeats.setData(newBeats);
            fCal.setData(cal != null ? cal.label() : 0);
            writeLapFields();
            writeSessionFields();
        }
    }

    // heart rate k seconds ago (0 = this second, k < BREAK_WINDOW_S); 0 = no reading
    function hrAgo(k) {
        return hrRing[(actPos - 1 - k + 2 * BREAK_WINDOW_S) % BREAK_WINDOW_S];
    }

    // Called REC_S after the last play second: peak HR around it minus HR now.
    function measureRecovery() {
        var peak = 0;
        for (var k = REC_S - REC_PEAK_S; k <= REC_S + REC_PEAK_S; k++) {
            var h = hrAgo(k);
            if (h > peak) { peak = h; }
        }
        var now = hrAgo(0);
        recFor = lastPlaySec;
        if (peak > 0 && now > 0) {
            recVal = peak > now ? peak - now : 0;
        } else {
            recVal = -1;
        }
    }

    // Keep the measurement as this game's recovery, if it belongs to the latest pause in play
    // and is the biggest drop of this break.
    function takeRecovery() {
        if (recFor >= 0 && recFor == lastPlaySec && recVal >= 0) {
            if (recKept && recVal <= gameRec) {
                return;
            }
            recKept = true;
            gameRec = recVal;
            lastRec = recVal;
            recFor = -1;
        }
    }

    // active seconds among the last n (n <= BREAK_WINDOW_S)
    function recentActive(n) {
        var c = 0;
        for (var i = 1; i <= n; i++) {
            c += actRing[(actPos - i + BREAK_WINDOW_S) % BREAK_WINDOW_S];
        }
        return c;
    }

    function checkHit(m, tMs) {
        // sharpness: change in force per ms since the previous sample
        var jerk = (m - prevMg).abs() * SAMPLE_RATE / 1000.0;
        prevMg = m;
        if (hitOpen) {
            if (tMs - hitStartMs <= HIT_WINDOW_MS) {
                if (m > hitPeakMg) { hitPeakMg = m; }
                if (jerk > hitJerk) { hitJerk = jerk; }
                if (m >= HARD_HOLD_MG) { hitHold++; }
                return;
            }
            closeHit();
        }
        if (m >= HIT_THRESHOLD_MG && tMs - lastHitMs >= HIT_REFRACTORY_MS) {
            hitOpen = true;
            hitStartMs = tMs;
            hitPeakMg = m;
            hitJerk = jerk;
            hitHold = m >= HARD_HOLD_MG ? 1 : 0;
        }
    }

    function closeHit() {
        if (!hitOpen) {
            return;
        }
        hitOpen = false;
        // sharp jolt = ball impact. Big + long swing = hard hit whose jolt is hidden by clipping.
        // Anything else over the threshold = running / arm swing, not a hit.
        var hard = hitPeakMg >= HARD_HIT_MG && hitHold >= HARD_HOLD_SAMPLES;
        if (hitJerk < HIT_JERK_MG_PER_MS && !hard) {
            return;
        }
        lastHitMs = hitStartMs;
        var g = hitPeakMg / 1000.0;
        if (calibrating()) {
            cal.hit();              // scored per step, never in the totals
            if (g > secPeakG) { secPeakG = g; }
            return;
        }
        if (pendingSplit) {
            breakHits.add([hitStartMs, hard, g]);   // on a break: count later, maybe
            return;
        }
        addHit(hard, g);
        if (g > secPeakG) { secPeakG = g; }
    }

    function addHit(hard, g) {
        hits++;
        gameHits++;
        if (hard) {
            hardHits++;
            gameHardHits++;
        }
        if (g > maxG) { maxG = g; }
    }

    // Play resumed at fromMs (sample time): hits from RESUME_WINDOW_S before it on belong to the
    // new game, older ones were bumps during the break.
    function creditBreakHits(fromMs) {
        for (var i = 0; i < breakHits.size(); i++) {
            var h = breakHits[i];
            if (fromMs - h[0] <= RESUME_WINDOW_S * 1000) {
                addHit(h[1], h[2]);
            }
        }
        breakHits = [];
    }

    function calcRmssd() {
        var n = beats.size();
        if (n < 5) {
            return 0;
        }
        var s = 0.0;
        var c = 0;
        for (var i = 1; i < n; i++) {
            var d = beats[i] - beats[i - 1];
            if (d < 300 && d > -300) {   // skip obvious artifacts
                s += d * d;
                c++;
            }
        }
        return c > 0 ? Math.sqrt(s / c).toNumber() : 0;
    }

    function writeLapFields() {
        fLapHits.setData(gameHits);
        fLapWork.setData(gameWorkS);
        fLapHard.setData(gameHardHits);
        fLapRec.setData(gameRec > 255 ? 255 : gameRec);
    }

    function writeSessionFields() {
        fHits.setData(hits);
        fWorkS.setData(workS);
        var tot = workS + restS;
        fWorkPct.setData(tot > 0 ? (workS * 100) / tot : 0);
        fHard.setData(hardHits);
        fGames.setData(game);
    }

    // ---- guided calibration ----
    function calibrating() {
        return cal != null && cal.active();
    }

    // activity time: stands still while paused
    function nowMs() {
        var ai = Activity.getActivityInfo();
        return (ai != null && ai.timerTime != null) ? ai.timerTime : 0;
    }

    function startCal(now) {
        closeHit();
        lastPlaySec = -1000;    // the HR ring stops during calibration: no recovery across it
        cal = new Calibration(now);
        buzz(1);
        WatchUi.requestUpdate();
    }

    // once a second from the screen timer and the sensor callback
    function calTick() {
        if (cal != null && state == RECORDING) {
            calEvent(cal.tick(nowMs()));
        }
    }

    function calPress(now) {
        if (cal != null) {
            closeHitIfCal();
            calEvent(cal.press(now));
        }
    }

    function calRedo(now) {
        if (calibrating()) {
            cal.redo(now);
            buzz(1);
        }
    }

    function calSkip(now) {
        if (calibrating()) {
            calEvent(cal.skip(now));
        }
    }

    function calEnd(now) {
        if (calibrating()) {
            calEvent(cal.toResults(now));
        }
    }

    // a hit still open when the step ends belongs to that step
    function closeHitIfCal() {
        if (calibrating()) {
            closeHit();
        }
    }

    function calEvent(ev) {
        if (ev == Calibration.EV_GO) {
            buzz(2);
        } else if (ev == Calibration.EV_NEXT) {
            buzz(1);
        } else if (ev == Calibration.EV_FINISHED) {
            // back to normal counting right away; the results screen is only a display.
            // The game clock skips the calibration time.
            gameStartMs += cal.phaseMs - cal.startMs;
            buzz(3);
        } else if (ev == Calibration.EV_CLOSE) {
            cal = null;
        }
        if (ev != Calibration.EV_NONE) {
            WatchUi.requestUpdate();
        }
    }

    // 1 short = next step coming, 1 long = GO, 3 short = calibration over. Also wakes the screen.
    function buzz(kind) {
        if (Attention has :vibrate) {
            var p = [];
            if (kind == 2) {
                p.add(new Attention.VibeProfile(100, 700));
            } else {
                for (var i = 0; i < kind; i++) {
                    p.add(new Attention.VibeProfile(70, 200));
                    p.add(new Attention.VibeProfile(0, 150));
                }
            }
            Attention.vibrate(p);
        }
        if (Attention has :backlight) {
            try {
                Attention.backlight(true);
            } catch (e) {
                // AMOLED screens refuse if it's been on too long; the buzz is enough
            }
        }
    }

    // Close the current game as a lap and start the next one. While a resume is waiting to be
    // confirmed (auto, or the button pressed then), the new game starts where play resumed.
    function nextGame(manual) {
        if (state != RECORDING) {
            return;
        }
        closeHit();
        takeRecovery();     // button pressed during the break, after the minute was measured
        var startMs = nowMs();
        var fromMs = (sampleIdx * 1000) / SAMPLE_RATE;
        var carryWork = 0;
        if (confirmSec >= 0) {
            startMs = confirmMs;
            fromMs = confirmHitMs;
            carryWork = confirmWork;
            gameWorkS -= confirmWork;
        }
        if (session != null) {
            writeLapFields();
            session.addLap();
        }
        game++;
        gameHits = 0;
        gameHardHits = 0;
        gameWorkS = carryWork;
        gameRec = 0;
        recKept = false;
        gameStartMs = startMs;
        pendingSplit = false;
        confirmSec = -1;
        lastSplitAuto = !manual;
        askUntilMs = -1;
        creditBreakHits(fromMs);
        flashText = "GAME " + game;
        flashUntilMs = System.getTimer() + 3000;
        vibe(manual ? 400 : 250);
        WatchUi.requestUpdate();
    }

    // Bottom button during play. Right after an auto split, ask before adding another game.
    function gamePress(now) {
        if (asking(now)) {
            askNo();
        } else if (lastSplitAuto && now - gameStartMs < ASK_AFTER_AUTO_S * 1000) {
            askUntilMs = now + ASK_SHOW_S * 1000;
            vibe(150);
            WatchUi.requestUpdate();
        } else {
            nextGame(true);
        }
    }

    function asking(now) {
        return state == RECORDING && now < askUntilMs;
    }

    function askYes() {
        askUntilMs = -1;
        nextGame(true);
    }

    function askNo() {
        askUntilMs = -1;
        WatchUi.requestUpdate();
    }

    function save() {
        if (session == null) {
            return;
        }
        closeHit();
        takeRecovery();     // the last game's: rested a minute before Save
        writeLapFields();
        writeSessionFields();
        var ai = Activity.getActivityInfo();
        summary = {
            :timeMs => ai != null ? ai.timerTime : 0,
            :avgHr => ai != null ? ai.averageHeartRate : null,
            :maxHr => ai != null ? ai.maxHeartRate : null,
            :cal => ai != null ? ai.calories : null
        };
        if (session.isRecording()) {
            session.stop();
        }
        session.save();
        finish();
        vibe(500);
    }

    function discard() {
        if (session == null) {
            return;
        }
        if (session.isRecording()) {
            session.stop();
        }
        session.discard();
        summary = null;
        finish();
    }

    function finish() {
        try { Sensor.unregisterSensorDataListener(); } catch (e) { }
        session = null;
        state = DONE;
        WatchUi.requestUpdate();
    }

    function shutdown() {
        if (session != null) {
            // app is closing unexpectedly: keep the data rather than lose it
            save();
        }
        try { Sensor.unregisterSensorDataListener(); } catch (e) { }
        Sensor.enableSensorEvents(null);
    }

    function flash() {
        if (flashText != null && System.getTimer() < flashUntilMs) {
            return flashText;
        }
        return null;
    }

    function vibe(ms) {
        if (Attention has :vibrate) {
            Attention.vibrate([new Attention.VibeProfile(60, ms)]);
        }
    }
}
