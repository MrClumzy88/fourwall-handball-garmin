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
    // 12-14 g plateau where the "sharpness" test is luck. A swing this big AND this fast counts
    // as a (hard) hit even when it isn't sharp. 2026-11-21: ~82 of 256 hits.
    const HARD_HIT_MG = 10000;
    const HARD_HIT_DPS = 1000;       // gyro peak (deg/s) in the hit window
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
    const RESUME_ACTIVE_S = 5;       // ...within the last RESUME_WINDOW_S
    const MIN_GAME_WORK_S = 240;     // a game needs at least this much work before auto split
    const USE_SPO2 = true;           // try to read Pulse Ox during play
    const USE_GYRO = true;           // gyro is needed to spot hard (clipped) swings

    // ---- states ----
    enum { IDLE, RECORDING, PAUSED, DONE }
    var state = IDLE;

    var session = null;
    var logger = null;

    // FIT fields
    var fHitG, fMotion, fWorking, fHrv, fSpo2;
    var fLapHits, fLapWork, fLapMaxG, fLapHard;
    var fHits, fWorkS, fRestS, fWorkPct, fMaxG, fHard, fGames;

    // running totals
    var hits = 0;
    var hardHits = 0;
    var maxG = 0.0;
    var workS = 0;
    var restS = 0;
    var game = 1;
    var gameHits = 0;
    var gameHardHits = 0;
    var gameMaxG = 0.0;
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
    var hitDps = 0.0;
    var lastHitMs = -100000;
    var prevMg = 1000.0;
    var secPeakG = 0.0;

    // heart-beat intervals for HRV
    var beats = [];

    // shown on screen for a moment after a game split
    var flashText = null;
    var flashUntilMs = 0;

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
            var ok = false;
            if (USE_GYRO) {
                try {
                    Sensor.registerSensorDataListener(method(:onSensor), {
                        :period => 1,
                        :accelerometer => {:enabled => true, :sampleRate => SAMPLE_RATE},
                        :gyroscope => {:enabled => true, :sampleRate => SAMPLE_RATE},
                        :heartBeatIntervals => {:enabled => true}
                    });
                    ok = true;
                } catch (e) {
                    ok = false;
                }
            }
            if (!ok) {
                Sensor.registerSensorDataListener(method(:onSensor), {
                    :period => 1,
                    :accelerometer => {:enabled => true, :sampleRate => SAMPLE_RATE},
                    :heartBeatIntervals => {:enabled => true}
                });
            }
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

        fLapHits  = session.createField("game_hits",    5, U16, {:mesgType => L, :units => "hits"});
        fLapWork  = session.createField("game_work",    6, U32, {:mesgType => L, :units => "s"});
        fLapMaxG  = session.createField("game_max_hit", 7, F,   {:mesgType => L, :units => "g"});
        // ids 8 (game_avg_hit) and 14 (avg_hit) retired 2026-11-21: avg g is meaningless when
        // the sensor clips at ~13.9 g. New ids so old and new files never mix field types.
        fLapHard  = session.createField("game_hard_hits", 16, U16, {:mesgType => L, :units => "hits"});

        fHits     = session.createField("total_hits",   9, U16, {:mesgType => S, :units => "hits"});
        fWorkS    = session.createField("work_time",   10, U32, {:mesgType => S, :units => "s"});
        fRestS    = session.createField("rest_time",   11, U32, {:mesgType => S, :units => "s"});
        fWorkPct  = session.createField("work_pct",    12, U8,  {:mesgType => S, :units => "%"});
        fMaxG     = session.createField("max_hit",     13, F,   {:mesgType => S, :units => "g"});
        fHard     = session.createField("hard_hits",   17, U16, {:mesgType => S, :units => "hits"});
        fGames    = session.createField("games",       15, U8,  {:mesgType => S, :units => "games"});
    }

    // Called once a second with the last second of raw sensor data.
    function onSensor(data as Sensor.SensorData) as Void {
        if (state != RECORDING) {
            return;
        }
        var a = data.accelerometerData;
        var g = (data has :gyroscopeData) ? data.gyroscopeData : null;
        var hr = data.heartRateData;
        var sp = 0;
        var info = Sensor.getInfo();
        if (info has :oxygenSaturation && info.oxygenSaturation != null) {
            sp = info.oxygenSaturation;
        }
        processSecond(
            a != null ? a.x : null, a != null ? a.y : null, a != null ? a.z : null,
            g != null ? g.x : null, g != null ? g.y : null, g != null ? g.z : null,
            hr != null ? hr.heartBeatIntervals : null,
            sp);
        WatchUi.requestUpdate();
    }

    // The core logic for one second of data. Separate so tests can feed fake data.
    // gx/gy/gz (deg/s) may be null or a different length than the accel arrays.
    function processSecond(xs, ys, zs, gx, gy, gz, ib, sp) {
        secIdx++;
        secPeakG = 0.0;

        if (xs != null && xs.size() > 0) {
            var n = xs.size();
            var gn = (gx != null && gy != null && gz != null) ? gx.size() : 0;
            var sum = 0.0;
            var sumSq = 0.0;
            for (var i = 0; i < n; i++) {
                var x = xs[i];
                var y = ys[i];
                var z = zs[i];
                var m = Math.sqrt(x * x + y * y + z * z);
                sum += m;
                sumSq += m * m;
                var dps = 0.0;
                if (gn > 0) {
                    var k = (i * gn) / n;    // matching gyro sample
                    dps = Math.sqrt(gx[k] * gx[k] + gy[k] * gy[k] + gz[k] * gz[k]);
                }
                sampleIdx++;
                checkHit(m, dps, (sampleIdx * 1000) / SAMPLE_RATE);
            }
            var mean = sum / n;
            var v = sumSq / n - mean * mean;
            motion = v > 0 ? Math.sqrt(v).toNumber() : 0;
        } else {
            motion = 0;
        }

        // HRV from beat-to-beat intervals
        if (ib != null) {
            for (var j = 0; j < ib.size(); j++) {
                var b = ib[j];
                if (b >= 300 && b <= 2000) {
                    beats.add(b);
                }
            }
            if (beats.size() > 60) {
                beats = beats.slice(-60, null);
            }
            rmssd = calcRmssd();
        }

        // Pulse Ox (0 = no reading this second)
        spo2 = sp;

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

        // write this second's values
        if (session != null) {
            fHitG.setData(secPeakG);
            fMotion.setData(motion > 65000 ? 65000 : motion);
            fWorking.setData(working ? 1 : 0);
            fHrv.setData(rmssd > 65000 ? 65000 : rmssd);
            fSpo2.setData(spo2);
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

    function checkHit(m, dps, tMs) {
        // sharpness: change in force per ms since the previous sample
        var jerk = (m - prevMg).abs() * SAMPLE_RATE / 1000.0;
        prevMg = m;
        if (hitOpen) {
            if (tMs - hitStartMs <= HIT_WINDOW_MS) {
                if (m > hitPeakMg) { hitPeakMg = m; }
                if (jerk > hitJerk) { hitJerk = jerk; }
                if (dps > hitDps) { hitDps = dps; }
                return;
            }
            closeHit();
        }
        if (m >= HIT_THRESHOLD_MG && tMs - lastHitMs >= HIT_REFRACTORY_MS) {
            hitOpen = true;
            hitStartMs = tMs;
            hitPeakMg = m;
            hitJerk = jerk;
            hitDps = dps;
        }
    }

    function closeHit() {
        if (!hitOpen) {
            return;
        }
        hitOpen = false;
        // sharp jolt = ball impact. Big + fast swing = hard hit whose jolt is hidden by clipping.
        // Big but smooth and slow = running / arm swing, not a hit.
        var hard = hitPeakMg >= HARD_HIT_MG && hitDps >= HARD_HIT_DPS;
        if (hitJerk < HIT_JERK_MG_PER_MS && !hard) {
            return;
        }
        lastHitMs = hitStartMs;
        var g = hitPeakMg / 1000.0;
        hits++;
        gameHits++;
        if (hard) {
            hardHits++;
            gameHardHits++;
        }
        if (g > maxG) { maxG = g; }
        if (g > gameMaxG) { gameMaxG = g; }
        if (g > secPeakG) { secPeakG = g; }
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
        fLapMaxG.setData(gameMaxG);
        fLapHard.setData(gameHardHits);
    }

    function writeSessionFields() {
        fHits.setData(hits);
        fWorkS.setData(workS);
        fRestS.setData(restS);
        var tot = workS + restS;
        fWorkPct.setData(tot > 0 ? (workS * 100) / tot : 0);
        fMaxG.setData(maxG);
        fHard.setData(hardHits);
        fGames.setData(game);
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
        gameMaxG = 0.0;
        gameWorkS = 0;
        gameStartSec = secIdx;
        var ai = Activity.getActivityInfo();
        gameStartMs = (ai != null && ai.timerTime != null) ? ai.timerTime : 0;
        pendingSplit = false;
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
