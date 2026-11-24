import Toybox.Lang;

// Guided calibration: walks Kevin through known movements so the raw data is labeled.
// Pure logic (time is passed in), so tests can drive it without a watch.
//
// Every second of the recording gets a "cal_step" label (see label()):
//   0 = not calibrating   1-99 = doing that step   101-199 = getting ready for step (label - 100)
// A redone step shows up as a second run of the same id: the LAST run counts.
class Calibration {
    const READY_S = 5;          // countdown before every step
    const REP_TIMEOUT_S = 180;  // no button press for this long = he forgot: end calibration
    const RESULTS_S = 60;       // how long the results stay up on their own
    const MIN_REP_S = 2;        // ignore a button press this soon after GO (double press)
    const REPS = 5;

    enum { READY, GO, RESULTS }
    // what tick() / press() report back so the caller can buzz
    enum { EV_NONE, EV_GO, EV_NEXT, EV_FINISHED, EV_CLOSE }
    // how a step's detected hits are scored
    enum { K_LEFT, K_RIGHT, K_NOT, K_FREE }

    // [id, who, what, reps (0 = timed), seconds (0 = reps), kind]. Never reuse or renumber ids.
    var steps = [
        [1,  "BODY",       "STAND STILL",      0, 30, K_NOT],
        [2,  "BODY",       "WALK",             0, 20, K_NOT],
        [3,  "BODY",       "RUN",              0, 20, K_NOT],
        [4,  "BODY",       "SIDE SHUFFLE",     0, 20, K_NOT],
        [5,  "LEFT HAND",  "THROW UNDERHAND",  REPS, 0, K_NOT],
        [6,  "LEFT HAND",  "THROW OVERHAND",   REPS, 0, K_NOT],
        [7,  "LEFT HAND",  "HIT UNDERHAND",    REPS, 0, K_LEFT],
        [8,  "LEFT HAND",  "HIT SIDEARM",      REPS, 0, K_LEFT],
        [9,  "LEFT HAND",  "HIT OVERHAND",     REPS, 0, K_LEFT],
        [10, "LEFT HAND",  "HIT SOFT",         REPS, 0, K_LEFT],
        [11, "LEFT HAND",  "HIT HARD",         REPS, 0, K_LEFT],
        [12, "LEFT HAND",  "SWING, NO BALL",   REPS, 0, K_NOT],
        [13, "LEFT HAND",  "CATCH BALL",       REPS, 0, K_NOT],
        [14, "LEFT HAND",  "BOUNCE BALL",      REPS, 0, K_NOT],
        [15, "RIGHT HAND", "THROW UNDERHAND",  REPS, 0, K_NOT],
        [16, "RIGHT HAND", "THROW OVERHAND",   REPS, 0, K_NOT],
        [17, "RIGHT HAND", "HIT UNDERHAND",    REPS, 0, K_RIGHT],
        [18, "RIGHT HAND", "HIT SIDEARM",      REPS, 0, K_RIGHT],
        [19, "RIGHT HAND", "HIT OVERHAND",     REPS, 0, K_RIGHT],
        [20, "RIGHT HAND", "SERVE",            REPS, 0, K_RIGHT],
        [21, "BOTH HANDS", "CLAP",             REPS, 0, K_NOT],
        [22, "BOTH HANDS", "FIX GLOVES",       0, 15, K_NOT],
        [23, "ANY HAND",   "RALLY ALONE",      0, 60, K_FREE],
        [24, "BODY",       "STAND STILL",      0, 60, K_NOT]
    ];

    var idx = 0;
    var phase = READY;
    var phaseMs;        // when this phase started
    var startMs;
    var seen;           // hits the app detected, per step
    var done;           // step finished?

    function initialize(nowMs) {
        startMs = nowMs;
        phaseMs = nowMs;
        seen = new [steps.size()];
        done = new [steps.size()];
        for (var i = 0; i < steps.size(); i++) {
            seen[i] = 0;
            done[i] = false;
        }
    }

    function active() { return phase != RESULTS; }
    function step() { return steps[idx]; }
    function isTimed() { return steps[idx][3] == 0; }
    function elapsed(now) { return (now - phaseMs) / 1000; }

    function label() {
        if (phase == RESULTS) {
            return 0;
        }
        return phase == GO ? steps[idx][0] : 100 + steps[idx][0];
    }

    // seconds left in the countdown or a timed step
    function left(now) {
        var total = phase == READY ? READY_S : steps[idx][4];
        var l = total - elapsed(now);
        return l < 0 ? 0 : l;
    }

    // call about once a second
    function tick(now) {
        var e = elapsed(now);
        if (phase == READY) {
            if (e >= READY_S) {
                phase = GO;
                phaseMs = now;
                return EV_GO;
            }
        } else if (phase == GO) {
            if (isTimed()) {
                if (e >= steps[idx][4]) {
                    return finishStep(now);
                }
            } else if (e >= REP_TIMEOUT_S) {
                // forgot about it and is just playing: hits must start counting again
                return toResults(now);
            }
        } else if (e >= RESULTS_S) {
            return EV_CLOSE;
        }
        return EV_NONE;
    }

    // bottom button: "done" on a counted step, close on the results screen
    function press(now) {
        if (phase == RESULTS) {
            return EV_CLOSE;
        }
        if (phase == GO && !isTimed() && elapsed(now) >= MIN_REP_S) {
            return finishStep(now);
        }
        return EV_NONE;
    }

    function hit() {
        if (phase == GO) {
            seen[idx]++;
        }
    }

    function finishStep(now) {
        done[idx] = true;
        return nextStep(now);
    }

    function nextStep(now) {
        if (idx + 1 >= steps.size()) {
            return toResults(now);
        }
        idx++;
        enter(now);
        return EV_NEXT;
    }

    function skip(now) {
        done[idx] = false;
        return nextStep(now);
    }

    // during a step: start it over. During the countdown: go back to the step just finished.
    function redo(now) {
        if (phase == RESULTS) {
            return;
        }
        if (phase == READY && idx > 0) {
            idx--;
        }
        enter(now);
    }

    function enter(now) {
        seen[idx] = 0;
        done[idx] = false;
        phase = READY;
        phaseMs = now;
    }

    function toResults(now) {
        phase = RESULTS;
        phaseMs = now;
        return EV_FINISHED;
    }

    // [hits seen, hits expected] over finished steps of one kind (expected = 0 for K_NOT)
    function score(kind) {
        var s = 0;
        var x = 0;
        for (var i = 0; i < steps.size(); i++) {
            if (done[i] && steps[i][5] == kind) {
                s += seen[i];
                x += steps[i][3];
            }
        }
        return [s, x];
    }

    function doneCount() {
        var c = 0;
        for (var i = 0; i < steps.size(); i++) {
            if (done[i]) { c++; }
        }
        return c;
    }
}
