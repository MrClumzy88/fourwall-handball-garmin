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
    const MIN_GAME_WORK_S = 240;     // a game needs at least this much work before auto split
    const USE_SPO2 = true;           // try to read Pulse Ox during play
    const BEAT_GAP_S = 5;            // no beats for this long = start HRV over (don't show a frozen value)

    // ---- states ----
    enum { IDLE, RECORDING, PAUSED, DONE }
    var state = IDLE;

    var session = null;
    var logger = null;

    // FIT fields
    var fHitG, fMotion, fWorking, fHrv, fSpo2, fBeats, fCal;
    var fLapHits, fLapWork, fLapHard;
    var fHits, fWorkS, fRestS, fWorkPct, fHard, fGames;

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
    var gameStartSec = 0;
    var gameStartMs = 0;    // activity timer (ms) when this game started
    var pendingSplit = false;
    // 1 = active second; ring buffer over the last BREAK_WINDOW_S seconds
    var actRing = null;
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
        for (var i = 0; i < BREAK_WINDOW_S; i++) {
            actRing[i] = 0;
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
        fRestS    = session.createField("rest_time",   11, U32, {:mesgType => S, :units => "s"});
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
        processSecond(
            a != null ? a.x : null, a != null ? a.y : null, a != null ? a.z : null,
            hr != null ? hr.heartBeatIntervals : null,
            sp);
        WatchUi.requestUpdate();
    }

    // The core logic for one second of data. Separate so tests can feed fake data.
    function processSecond(xs, ys, zs, ib, sp) {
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
        actPos = (actPos + 1) % BREAK_WINDOW_S;

        // game break: the last 2 min were nearly all rest. Split once play has really
        // resumed (not on one stray movement), so recording never stops.
        if (pendingSplit) {
            if (recentActive(RESUME_WINDOW_S) >= RESUME_ACTIVE_S) {
                nextGame(false);
            }
        } else if (secIdx >= BREAK_WINDOW_S && actCount <= BREAK_MAX_ACTIVE_S
                   && gameWorkS >= MIN_GAME_WORK_S) {
            pendingSplit = true;
        }

        working = (secIdx - lastActiveSec) < WORK_HOLD_S;
        if (working) {
            workS++;
            gameWorkS++;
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

    // Play resumed: hits in the last RESUME_WINDOW_S belong to the new game, older ones were
    // bumps during the break.
    function creditBreakHits() {
        var now = (sampleIdx * 1000) / SAMPLE_RATE;
        for (var i = 0; i < breakHits.size(); i++) {
            var h = breakHits[i];
            if (now - h[0] <= RESUME_WINDOW_S * 1000) {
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
    }

    function writeSessionFields() {
        fHits.setData(hits);
        fWorkS.setData(workS);
        fRestS.setData(restS);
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

    // Close the current game as a lap and start the next one.
    function nextGame(manual) {
        if (state != RECORDING) {
            return;
        }
        closeHit();
        if (session != null) {
            writeLapFields();
            session.addLap();
        }
        game++;
        gameHits = 0;
        gameHardHits = 0;
        gameWorkS = 0;
        gameStartSec = secIdx;
        var ai = Activity.getActivityInfo();
        gameStartMs = (ai != null && ai.timerTime != null) ? ai.timerTime : 0;
        pendingSplit = false;
        creditBreakHits();
        flashText = "GAME " + game;
        flashUntilMs = System.getTimer() + 3000;
        vibe(manual ? 400 : 250);
        WatchUi.requestUpdate();
    }

    function save() {
        if (session == null) {
            return;
        }
        closeHit();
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
