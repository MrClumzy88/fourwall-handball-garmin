import Toybox.Lang;
import Toybox.Test;

// Run with: monkeydo bin/HandballTest.prg venu2 /t
// Feeds fake wrist data through the tracker logic (no watch needed).

function makeTracker() {
    var t = new Tracker();
    t.state = Tracker.RECORDING;
    return t;
}

// One second of data at 100 Hz. spikesAt = sample indexes (0-99) that get a hard spike.
// Moving = 400/1600 mg alternating (std dev 600 mg, above the 500 mg "active" line).
function second(moving, spikesAt, spikeMg) {
    var n = 100;
    var xs = new [n];
    var ys = new [n];
    var zs = new [n];
    for (var i = 0; i < n; i++) {
        xs[i] = 0;
        ys[i] = 0;
        zs[i] = moving ? ((i % 2 == 0) ? 400 : 1600) : 1000;
        for (var k = 0; k < spikesAt.size(); k++) {
            if (spikesAt[k] == i) { zs[i] = spikeMg; }
        }
    }
    return [xs, ys, zs];
}

// gyro: same speed (deg/s) on one axis for the whole second
function gyro(dps) {
    var n = 100;
    var gx = new [n];
    var gy = new [n];
    var gz = new [n];
    for (var i = 0; i < n; i++) {
        gx[i] = dps;
        gy[i] = 0;
        gz[i] = 0;
    }
    return [gx, gy, gz];
}

function feed(t, moving, spikesAt, spikeMg, ib) {
    var s = second(moving, spikesAt, spikeMg);
    t.processSecond(s[0], s[1], s[2], null, null, null, ib, 0);
}

function feedMany(t, n, moving) {
    for (var i = 0; i < n; i++) {
        feed(t, moving, [], 0, null);
    }
}

// a smooth swing that climbs to peakMg and back over one second (2-3 mg/ms: not sharp)
function feedSmoothSwing(t, peakMg, dps) {
    var n = 100;
    var xs = new [n];
    var ys = new [n];
    var zs = new [n];
    var step = (peakMg - 1000) / 50;
    for (var i = 0; i < n; i++) {
        xs[i] = 0;
        ys[i] = 0;
        var up = i < 50 ? i : 100 - i;
        zs[i] = 1000 + up * step;
    }
    var g = gyro(dps);
    t.processSecond(xs, ys, zs, g[0], g[1], g[2], null, 0);
}

(:test)
function oneSpikeIsOneHit(logger as Logger) as Boolean {
    var t = makeTracker();
    feed(t, true, [40], 10000, null);
    feed(t, true, [], 0, null);
    logger.debug("hits=" + t.hits + " maxG=" + t.maxG);
    return t.hits == 1 && t.maxG > 9.9 && t.maxG < 10.1 && t.hardHits == 0;
}

(:test)
function closeSpikesCountOnce(logger as Logger) as Boolean {
    var t = makeTracker();
    feed(t, true, [20, 30], 10000, null);  // 100 ms apart = same hit
    feed(t, true, [], 0, null);
    logger.debug("hits=" + t.hits);
    return t.hits == 1;
}

(:test)
function ringingWithinOneSecondCountsOnce(logger as Logger) as Boolean {
    // 700 ms apart: the follow-through, not a second hit (seen 16x on 2026-11-21)
    var t = makeTracker();
    feed(t, true, [10, 80], 10000, null);
    feed(t, true, [], 0, null);
    logger.debug("hits=" + t.hits);
    return t.hits == 1;
}

(:test)
function separateSpikesCountTwice(logger as Logger) as Boolean {
    var t = makeTracker();
    feed(t, true, [10], 10000, null);
    feed(t, true, [30], 10000, null);      // 1.2 s later = a new hit
    feed(t, true, [], 0, null);
    logger.debug("hits=" + t.hits);
    return t.hits == 2;
}

(:test)
function smallBumpsAreNotHits(logger as Logger) as Boolean {
    var t = makeTracker();
    feed(t, true, [40], 4000, null);       // under 5 g
    feed(t, true, [], 0, null);
    return t.hits == 0;
}

(:test)
function bigSmoothSwingIsNotAHit(logger as Logger) as Boolean {
    // force climbs to 11 g gradually with a slow wrist -> no hit
    var t = makeTracker();
    feedSmoothSwing(t, 11000, 500);
    feed(t, true, [], 0, null);
    logger.debug("hits=" + t.hits);
    return t.hits == 0;
}

(:test)
function hardFastSwingIsAHardHit(logger as Logger) as Boolean {
    // same smooth 11 g shape (clipped impact) but a fast wrist -> hard hit
    var t = makeTracker();
    feedSmoothSwing(t, 11000, 1200);
    feed(t, true, [], 0, null);
    logger.debug("hits=" + t.hits + " hard=" + t.hardHits);
    return t.hits == 1 && t.hardHits == 1 && t.gameHardHits == 1;
}

(:test)
function fastSwingUnder10gIsNotAHardHit(logger as Logger) as Boolean {
    var t = makeTracker();
    feedSmoothSwing(t, 8000, 1500);
    feed(t, true, [], 0, null);
    return t.hits == 0 && t.hardHits == 0;
}

(:test)
function workAndRestAddUp(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 30, true);
    feedMany(t, 20, false);
    logger.debug("work=" + t.workS + " rest=" + t.restS);
    // the last ~3 s of movement carries over into the rest block
    return t.workS + t.restS == 50 && t.workS >= 30 && t.workS <= 33;
}

(:test)
function longRestSplitsGameWhenPlayResumes(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 130, false);
    var gameDuringRest = t.game;
    feedMany(t, 10, true);
    logger.debug("during rest=" + gameDuringRest + " after=" + t.game + " state=" + t.state);
    return gameDuringRest == 1 && t.game == 2 && t.state == Tracker.RECORDING;
}

(:test)
function breakWithOddMovementsStillSplits(logger as Logger) as Boolean {
    // picking up the ball / a drink now and then must not hide a game break
    var t = makeTracker();
    feedMany(t, 320, true);
    for (var i = 0; i < 4; i++) {
        feedMany(t, 39, false);
        feedMany(t, 1, true);
    }
    feedMany(t, 10, true);
    logger.debug("game=" + t.game);
    return t.game == 2;
}

(:test)
function busyRestBetweenRalliesDoesNotSplit(logger as Logger) as Boolean {
    // normal play: 2 active seconds every 15 s (16 in 2 min) must not look like a break
    var t = makeTracker();
    feedMany(t, 320, true);
    for (var i = 0; i < 12; i++) {
        feedMany(t, 13, false);
        feedMany(t, 2, true);
    }
    logger.debug("game=" + t.game);
    return t.game == 1;
}

(:test)
function strayMovementAfterBreakDoesNotSplitYet(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 130, false);
    feedMany(t, 2, true);       // stood up, stretched
    feedMany(t, 20, false);
    var g1 = t.game;
    feedMany(t, 10, true);      // real play
    logger.debug("after stray=" + g1 + " after play=" + t.game);
    return g1 == 1 && t.game == 2;
}

(:test)
function shortRestDoesNotSplit(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 100, false);
    feedMany(t, 10, true);
    return t.game == 1;
}

(:test)
function manualNextGameWorks(logger as Logger) as Boolean {
    var t = makeTracker();
    feed(t, true, [40], 11000, null);
    feedMany(t, 2, true);
    t.nextGame(true);
    feed(t, true, [40], 9000, null);
    feedMany(t, 2, true);
    logger.debug("game=" + t.game + " gameHits=" + t.gameHits + " hits=" + t.hits);
    return t.game == 2 && t.gameHits == 1 && t.hits == 2 && t.gameMaxG < 9.1;
}

(:test)
function noAutoSplitRightAfterManual(logger as Logger) as Boolean {
    // pressed next game, then a long break before much play -> no extra game
    var t = makeTracker();
    feedMany(t, 320, true);
    t.nextGame(true);
    feedMany(t, 60, true);
    feedMany(t, 150, false);
    feedMany(t, 10, true);
    return t.game == 2;
}

(:test)
function hrvFromBeats(logger as Logger) as Boolean {
    var t = makeTracker();
    feed(t, false, [], 0, [800, 820, 800, 820, 800, 820, 800, 820]);
    logger.debug("rmssd=" + t.rmssd);
    return t.rmssd == 20;
}

(:test)
function warmupDoesNotCountAsGame(logger as Logger) as Boolean {
    // only 3 min of play, then a long break -> still game 1
    var t = makeTracker();
    feedMany(t, 180, true);
    feedMany(t, 150, false);
    feedMany(t, 10, true);
    return t.game == 1;
}
