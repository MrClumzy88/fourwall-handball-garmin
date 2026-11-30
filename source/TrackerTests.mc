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

function feed(t, moving, spikesAt, spikeMg, ib) {
    var s = second(moving, spikesAt, spikeMg);
    t.processSecond(s[0], s[1], s[2], ib, 0);
}

function feedMany(t, n, moving) {
    for (var i = 0; i < n; i++) {
        feed(t, moving, [], 0, null);
    }
}

// one smooth swing: climbs to peakMg over riseSamples and back down, resting at 1 g otherwise
function feedSmoothSwing(t, peakMg, riseSamples) {
    var n = 100;
    var xs = new [n];
    var ys = new [n];
    var zs = new [n];
    for (var i = 0; i < n; i++) {
        xs[i] = 0;
        ys[i] = 0;
        var up = i < riseSamples ? i : 2 * riseSamples - i;
        zs[i] = up > 0 ? 1000 + (up * (peakMg - 1000)) / riseSamples : 1000;
    }
    t.processSecond(xs, ys, zs, null, 0);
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
function shortSmoothSpikeIsNotAHit(logger as Logger) as Boolean {
    // 10.5 g but not sharp (190 mg/ms) and only 5 samples above 6 g
    var t = makeTracker();
    feedSmoothSwing(t, 10500, 5);
    feed(t, false, [], 0, null);
    logger.debug("hits=" + t.hits);
    return t.hits == 0;
}

(:test)
function longBigSwingIsAHardHit(logger as Logger) as Boolean {
    // smooth 11 g swing, well above 6 g for a while (clipped impact) -> hard hit
    var t = makeTracker();
    feedSmoothSwing(t, 11000, 50);
    feed(t, false, [], 0, null);
    logger.debug("hits=" + t.hits + " hard=" + t.hardHits);
    return t.hits == 1 && t.hardHits == 1 && t.gameHardHits == 1;
}

(:test)
function longSwingUnder10gIsNotAHit(logger as Logger) as Boolean {
    var t = makeTracker();
    feedSmoothSwing(t, 8000, 50);
    feed(t, false, [], 0, null);
    return t.hits == 0 && t.hardHits == 0;
}

(:test)
function bumpsDuringBreakAreNotHits(logger as Logger) as Boolean {
    // 2026-11-23: 6 bumps counted while sitting between games
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 130, false);
    feed(t, false, [40], 10000, null);
    feedMany(t, 60, false);
    var during = t.hits;
    feedMany(t, 10, true);
    logger.debug("during=" + during + " after=" + t.hits + " game=" + t.game);
    return during == 0 && t.hits == 0 && t.game == 2;
}

(:test)
function hitsAsPlayResumesCountInNewGame(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 130, false);
    feed(t, true, [40], 10000, null);      // first rally after the break
    feedMany(t, 10, true);
    logger.debug("hits=" + t.hits + " gameHits=" + t.gameHits + " game=" + t.game);
    return t.game == 2 && t.hits == 1 && t.gameHits == 1;
}

(:test)
function manualNextGameDuringBreakDropsOldBumps(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 130, false);
    feed(t, false, [40], 10000, null);
    feedMany(t, 60, false);
    t.nextGame(true);
    feed(t, true, [40], 10000, null);
    feedMany(t, 2, true);
    logger.debug("hits=" + t.hits + " game=" + t.game);
    return t.game == 2 && t.hits == 1 && t.gameHits == 1;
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
function briefWalkOffAfterBreakDoesNotSplit(logger as Logger) as Boolean {
    // 2026-11-28: 5 active seconds + bumps while walking off before Save made a 2.3 s Game 8
    var t = makeTracker();
    feedMany(t, 320, true);
    feedMany(t, 130, false);
    feed(t, true, [40], 10000, null);
    feedMany(t, 4, true);
    logger.debug("game=" + t.game + " hits=" + t.hits);
    return t.game == 1 && t.hits == 0;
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
    return t.game == 2 && t.gameHits == 1 && t.hits == 2;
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

(:test)
function hrvBlanksWhenBeatsStop(logger as Logger) as Boolean {
    // must not keep showing an old value for minutes
    var t = makeTracker();
    feed(t, false, [], 0, [800, 820, 800, 820, 800, 820]);
    var had = t.rmssd;
    feedMany(t, 6, false);
    var gone = t.rmssd;
    feed(t, false, [], 0, [500, 510]);     // old beats must not mix in
    logger.debug("had=" + had + " gone=" + gone + " after=" + t.rmssd);
    return had == 20 && gone == 0 && t.rmssd == 0;
}

// ---- calibration ----
// run the clock in 1 s steps; returns the new time
function calRun(c, now, secs) {
    for (var i = 0; i < secs; i++) {
        now += 1000;
        c.tick(now);
    }
    return now;
}

(:test)
function calStepLabelsAndTimes(logger as Logger) as Boolean {
    var c = new Calibration(10000);
    var ok = c.label() == 101;
    var now = calRun(c, 10000, 5);
    ok = ok && c.label() == 1;
    now = calRun(c, now, 29);
    ok = ok && c.label() == 1 && c.left(now) == 1;
    now = calRun(c, now, 1);
    logger.debug("label=" + c.label());
    return ok && c.label() == 102 && c.done[0];
}

(:test)
function calIdsAreUniqueAndOneKindEach(logger as Logger) as Boolean {
    var c = new Calibration(0);
    for (var i = 0; i < c.steps.size(); i++) {
        var s = c.steps[i];
        if (s[0] < 1 || s[0] > 99 || (s[3] > 0) == (s[4] > 0)) { return false; }
        for (var j = 0; j < i; j++) {
            if (c.steps[j][0] == s[0]) { return false; }
        }
    }
    return true;
}

// jump to the first counted step (id 5), in GO
function calAtReps() {
    var c = new Calibration(0);
    c.skip(0); c.skip(0); c.skip(0); c.skip(0);
    calRun(c, 0, 5);
    return c;   // now = 5000
}

(:test)
function calRepStepWaitsForButton(logger as Logger) as Boolean {
    var c = calAtReps();
    var ok = c.label() == 5;
    c.press(5500);                         // double press: ignored
    ok = ok && c.label() == 5;
    var now = calRun(c, 5000, 100);        // slow is fine
    ok = ok && c.label() == 5;
    c.press(now);
    logger.debug("label=" + c.label());
    return ok && c.label() == 106 && c.done[4];
}

(:test)
function calPressDuringCountdownIgnored(logger as Logger) as Boolean {
    var c = new Calibration(0);
    c.press(3000);
    return c.label() == 101;
}

(:test)
function calRedoGoesBackOrRestarts(logger as Logger) as Boolean {
    var c = calAtReps();
    c.hit();
    c.redo(9000);                          // mid-step: start over, forget hits
    var ok = c.label() == 105 && c.seen[4] == 0;
    calRun(c, 9000, 5);
    c.press(20000);
    ok = ok && c.label() == 106;
    c.redo(21000);                         // countdown: back to the one just done
    return ok && c.label() == 105 && !c.done[4];
}

(:test)
function calForgottenEndsItself(logger as Logger) as Boolean {
    var c = calAtReps();
    calRun(c, 5000, 181);
    return !c.active() && c.label() == 0 && !c.done[4];
}

(:test)
function calWholeRunFinishes(logger as Logger) as Boolean {
    var c = new Calibration(0);
    var now = 0;
    for (var i = 0; i < 2000 && c.active(); i++) {
        now += 1000;
        c.tick(now);
        if (c.phase == Calibration.GO && !c.isTimed() && c.elapsed(now) == 10) {
            for (var k = 0; k < 5; k++) { c.hit(); }
            c.press(now);
        }
    }
    var l = c.score(Calibration.K_LEFT);
    logger.debug("secs=" + now / 1000 + " done=" + c.doneCount() + " left=" + l);
    return c.doneCount() == c.steps.size() && l[0] == 25 && l[1] == 25;
}

(:test)
function calHitsDoNotTouchTotals(logger as Logger) as Boolean {
    var t = makeTracker();
    feedMany(t, 100, true);
    var w = t.workS;
    var r = t.restS;
    t.startCal(0);
    t.cal.tick(5000);                      // GO
    feed(t, true, [40], 10000, null);
    feedMany(t, 200, false);
    var ok = t.hits == 0 && t.cal.seen[0] == 1 && t.workS == w && t.restS == r && t.game == 1;
    t.calEnd(60000);
    feed(t, true, [40], 10000, null);      // counts again right away
    feedMany(t, 2, true);
    logger.debug("hits=" + t.hits + " work=" + t.workS + " game=" + t.game);
    return ok && t.hits == 1 && t.workS == w + 3 && t.gameStartMs == 60000;
}

(:test)
function calDoesNotFakeABreak(logger as Logger) as Boolean {
    // standing still during calibration after real play must not split the game
    var t = makeTracker();
    feedMany(t, 320, true);
    t.startCal(0);
    feedMany(t, 300, false);
    t.calEnd(300000);
    feedMany(t, 30, true);
    return t.game == 1 && !t.pendingSplit;
}
