import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.System;
import Toybox.Timer;
import Toybox.UserProfile;
import Toybox.WatchUi;

// White text on black only. State is always shown as a word, never by color alone.
class HandballView extends WatchUi.View {
    const BLUE = 0x2896FF;   // handball blue (labels, lines, accents)
    var t;
    var icon = null;
    var zones = null;   // [zone1 min, zone1 max, zone2 max, zone3 max, zone4 max, zone5 max]
    const PAGES = 3;    // play screen pages: 0 main, 1 hits, 2 effort
    var page = 0;

    function initialize(tracker) {
        View.initialize();
        t = tracker;
        icon = WatchUi.loadResource(Rez.Drawables.Killshot);
        // use the HR zones set on the watch; fall back to % of max HR 185
        try {
            zones = UserProfile.getHeartRateZones(UserProfile.HR_ZONE_SPORT_GENERIC);
        } catch (e) {
            zones = null;
        }
        if (zones == null || zones.size() < 6) {
            zones = [93, 111, 130, 148, 167, 185];
        }
    }

    // redraw once a second even if sensor data is late (keeps clock and timers moving)
    var tick = null;

    function onShow() {
        tick = new Timer.Timer();
        tick.start(method(:onTick), 1000, true);
    }

    function onHide() {
        if (tick != null) {
            tick.stop();
            tick = null;
        }
    }

    function onTick() as Void {
        t.calTick();
        WatchUi.requestUpdate();
    }

    // 0 = below zone 1, otherwise 1-5
    function zoneOf(h) {
        if (h == null || h < zones[0]) {
            return 0;
        }
        for (var i = 1; i < 6; i++) {
            if (h <= zones[i]) {
                return i;
            }
        }
        return 5;
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.clear();
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        var w = dc.getWidth();
        var cx = w / 2;

        if (t.state == Tracker.IDLE) {
            drawIdle(dc, cx);
        } else if (t.state == Tracker.DONE) {
            drawSummary(dc, cx);
        } else if (t.cal != null && t.state == Tracker.RECORDING) {
            if (t.cal.active()) {
                drawCal(dc, cx);
            } else {
                drawCalResults(dc, cx);
            }
        } else if (t.asking(t.nowMs())) {
            drawAsk(dc, cx);
        } else {
            drawLive(dc, cx);
        }
    }

    // "New game?" after a bottom press right after an auto split. Answers sit next to their
    // buttons (top right = yes, bottom right = no); solid vs outline pill, never color alone.
    function drawAsk(dc, cx) {
        vc(dc, cx, 38, Graphics.FONT_MEDIUM, clock());
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(100, 66, cx * 2 - 100, 66);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        pill(dc, 318, 128, 0, 34, "YES", true);
        pill(dc, 318, 288, 0, 34, "NO", false);
        lab(dc, cx - 30, 176, "GAME " + t.game + " ALREADY");
        lab(dc, cx - 30, 200, "STARTED ON ITS OWN");
        vc(dc, cx - 30, 240, Graphics.FONT_MEDIUM, "New game?");
        lab(dc, cx, 362, "NO ANSWER = NO");
    }

    // rounded label centered on (x, y). solid = filled blue, black text ("go", "yes", WORK);
    // outline = blue border, white text ("wait", "no", REST): shape + word, never color alone.
    // pw = 0: as wide as the text plus padding.
    function pill(dc, x, y, pw, ph, text, solid) {
        var f = Graphics.FONT_XTINY;
        if (pw == 0) {
            pw = dc.getTextWidthInPixels(text, f) + 36;
        }
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        if (solid) {
            dc.fillRoundedRectangle(x - pw / 2, y - ph / 2, pw, ph, ph / 2);
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        } else {
            dc.setPenWidth(2);
            dc.drawRoundedRectangle(x - pw / 2, y - ph / 2, pw, ph, ph / 2);
            dc.setPenWidth(1);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        }
        vc(dc, x, y, f, text);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
    }

    // one calibration step: who / what / how many, then countdown, timer or hits seen
    function drawCal(dc, cx) {
        var c = t.cal;
        var s = c.step();
        var now = t.nowMs();
        var w = cx * 2;
        var ready = c.phase == Calibration.READY;

        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(100, 66, w - 100, 66);
        dc.drawLine(24, 210, w - 24, 210);
        dc.drawLine(50, 346, w - 50, 346);
        lab(dc, cx, 44, "STEP " + (c.idx + 1) + " OF " + c.steps.size());
        lab(dc, cx, 92, s[1]);
        // long names ("THROW UNDERHAND") don't fit the round screen in MEDIUM
        var f = dc.getTextWidthInPixels(s[2], Graphics.FONT_MEDIUM) > 350 ? Graphics.FONT_SMALL : Graphics.FONT_MEDIUM;
        vc(dc, cx, 132, f, s[2]);
        vc(dc, cx, 178, Graphics.FONT_SMALL, s[3] > 0 ? s[3] + " TIMES" : s[4] + " SECONDS");

        if (ready) {
            lab(dc, cx, 234, "GET READY");
            vc(dc, cx, 290, Graphics.FONT_NUMBER_MEDIUM, c.left(now).toString());
        } else if (c.isTimed()) {
            lab(dc, cx, 234, "SECONDS LEFT");
            vc(dc, cx, 290, Graphics.FONT_NUMBER_MEDIUM, c.left(now).toString());
        } else {
            lab(dc, cx, 234, "HITS SEEN");
            vc(dc, cx, 290, Graphics.FONT_NUMBER_MEDIUM, c.seen[c.idx].toString());
        }

        // bottom pill, same idea as WORK/REST: solid = go, outline = wait
        if (ready) {
            pill(dc, cx, 372, 0, 30, "WAIT", false);
        } else {
            pill(dc, cx, 372, 0, 30, c.isTimed() ? "GO" : "PRESS = DONE", true);
        }
    }

    function drawCalResults(dc, cx) {
        var c = t.cal;
        var w = cx * 2;
        var num = Graphics.FONT_NUMBER_MILD;
        var lx = cx - 92;
        var rx = cx + 92;
        var l = c.score(Calibration.K_LEFT);
        var r = c.score(Calibration.K_RIGHT);
        var f = c.score(Calibration.K_NOT);

        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        vc(dc, cx, 62, Graphics.FONT_SMALL, "CALIBRATION");
        dc.drawLine(60, 100, w - 60, 100);
        dc.drawLine(18, 206, w - 18, 206);
        dc.drawLine(40, 312, w - 40, 312);
        dc.drawLine(cx, 100, cx, 312);
        // "seen / real" uses words, not color: the second number is what he actually did
        lab(dc, lx, 126, "LEFT SEEN");
        vc(dc, lx, 170, num, l[0].toString());
        lab(dc, rx, 126, "LEFT REAL");
        vc(dc, rx, 170, num, l[1].toString());
        lab(dc, lx, 232, "FALSE HITS");
        vc(dc, lx, 276, num, f[0].toString());
        lab(dc, rx, 232, "RIGHT SEEN");
        vc(dc, rx, 276, num, r[0].toString());
        lab(dc, cx, 344, c.doneCount() + " OF " + c.steps.size() + " STEPS");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
    }

    function drawIdle(dc, cx) {
        var info = Sensor.getInfo();
        var hr = (info != null && info.heartRate != null) ? info.heartRate.toString() : "--";
        // killshot player icon (130 x 130)
        if (icon != null) {
            dc.drawBitmap(cx - 65, 38, icon);
        }
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        vc(dc, cx, 196, Graphics.FONT_MEDIUM, "HANDBALL");
        dc.drawLine(90, 226, cx * 2 - 90, 226);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        lab(dc, cx, 250, "HEART RATE");
        vc(dc, cx, 296, Graphics.FONT_NUMBER_MILD, hr);
        lab(dc, cx, 366, "PRESS START");
    }

    function drawLive(dc, cx) {
        var ai = Activity.getActivityInfo();
        var timeMs = (ai != null && ai.timerTime != null) ? ai.timerTime : 0;
        var hr = (ai != null && ai.currentHeartRate != null) ? ai.currentHeartRate.toString() : "--";

        var gameMs = timeMs - t.gameStartMs;
        if (gameMs < 0) { gameMs = 0; }
        var sp = t.spo2 > 0 ? t.spo2.toString() : "--";
        var w = cx * 2;
        var num = Graphics.FONT_NUMBER_MILD;
        var lx = cx - 92;   // left cell center
        var rx = cx + 92;   // right cell center

        // Fixed bands for the 416 px round screen (text is vertically centered in each)
        //   clock 40 | line 66 | HR 86/140 | line 182 | row2 204/242 | line 274 | row3 294/332 | status 382
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(100, 66, w - 100, 66);
        dc.drawLine(24, 182, w - 24, 182);
        dc.drawLine(18, 274, w - 18, 274);
        dc.drawLine(70, 362, w - 70, 362);
        var flash = t.flash();
        var showWord = (t.state == Tracker.PAUSED) || (flash != null);
        dc.drawLine(cx, showWord ? 182 : 66, cx, 362);   // divider runs through the HR row too
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        // clock
        vc(dc, cx, 38, Graphics.FONT_MEDIUM, clock());

        // heart rate | zone (or a status word across the whole row)
        if (t.state == Tracker.PAUSED) {
            vc(dc, cx, 124, Graphics.FONT_LARGE, "PAUSED");
        } else if (flash != null) {
            dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
            vc(dc, cx, 124, Graphics.FONT_LARGE, flash);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        } else {
            // same cell layout as the rows below, numbers one size bigger
            var z = zoneOf(ai != null ? ai.currentHeartRate : null);
            lab(dc, lx, 92, "HEART RATE");
            vc(dc, lx, 138, Graphics.FONT_NUMBER_MEDIUM, hr);
            lab(dc, rx, 92, "ZONE");
            vc(dc, rx, 138, Graphics.FONT_NUMBER_MEDIUM, z == 0 ? "--" : z.toString());
        }

        // rows 2-3 change with swipes; heart rate stays on top on every page
        if (page == 1) {
            // hits
            lab(dc, lx, 204, "HITS");
            vc(dc, lx, 242, num, t.hits.toString());
            lab(dc, rx, 204, "HARD HITS");
            vc(dc, rx, 242, num, t.hardHits.toString());
            gameLab(dc, lx, 294, " HITS");
            vc(dc, lx, 332, num, t.gameHits.toString());
            gameLab(dc, rx, 294, " HARD");
            vc(dc, rx, 332, num, t.gameHardHits.toString());
        } else if (page == 2) {
            // effort
            var tot = t.workS + t.restS;
            lab(dc, lx, 204, "WORK %");
            vc(dc, lx, 242, num, tot > 0 ? ((t.workS * 100) / tot).toString() : "--");
            // WORK MIN made way for HR RECOVERY (2026-12-11); work time is still in the FIT file
            lab(dc, rx, 204, "CALORIES");
            vc(dc, rx, 242, num, (ai != null && ai.calories != null) ? ai.calories.toString() : "--");
            lab(dc, lx, 294, "HRV MS");
            vc(dc, lx, 332, num, t.rmssd > 0 ? t.rmssd.toString() : "--");
            // heart-rate drop in the first minute of the last game break (bpm)
            lab(dc, rx, 294, "HR RECOVERY");
            vc(dc, rx, 332, num, t.lastRec > 0 ? t.lastRec.toString() : "--");
        } else {
            // main: game time | total time, pulse ox | hits
            gameLab(dc, lx, 204, "");
            vc(dc, lx, 242, num, fmtTime(gameMs));
            lab(dc, rx, 204, "TOTAL");
            vc(dc, rx, 242, num, fmtTime(timeMs));
            lab(dc, lx, 294, "PULSE OX %");
            vc(dc, lx, 332, num, sp);
            lab(dc, rx, 294, "HITS");
            vc(dc, rx, 332, num, t.hits.toString());
        }
        drawPageDots(dc);

        // bottom: WORK = solid pill, REST = outlined pill; same width so it doesn't jump
        pill(dc, cx, 384, 96, 30, t.working ? "WORK" : "REST", t.working);
    }

    // swipe up = next page, swipe down = previous (wraps around)
    function turnPage(step) {
        page = (page + step + PAGES) % PAGES;
        WatchUi.requestUpdate();
    }

    // page dots on the left edge: current = filled, others = outline (shape, not color)
    function drawPageDots(dc) {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < PAGES; i++) {
            var y = 208 + (i - 1) * 18;
            if (i == page) {
                dc.fillCircle(20, y, 5);
            } else {
                dc.drawCircle(20, y, 5);
            }
        }
    }

    // blue "GAME n<suffix>" label centered on (x, y), with the number in bold
    function gameLab(dc, x, y, suffix) {
        var f = Graphics.FONT_XTINY;
        var a = "GAME ";
        var n = t.game.toString();
        var wa = dc.getTextWidthInPixels(a, f);
        var wn = dc.getTextWidthInPixels(n, f) + 2;
        var ws = suffix.length() > 0 ? dc.getTextWidthInPixels(suffix, f) : 0;
        var left = x - (wa + wn + ws) / 2;
        var j = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left, y, f, a, j);
        // fake bold: no bold system font, so draw the number 3 times, 1 px apart
        for (var k = 0; k < 3; k++) {
            dc.drawText(left + wa + k, y, f, n, j);
        }
        if (ws > 0) {
            dc.drawText(left + wa + wn, y, f, suffix, j);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
    }

    // small blue label centered on (x, y)
    function lab(dc, x, y, text) {
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        vc(dc, x, y, Graphics.FONT_XTINY, text);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
    }

    // draw text centered on (x, y)
    function vc(dc, x, y, font, text) {
        dc.drawText(x, y, font, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function clock() {
        var c = System.getClockTime();
        var h = c.hour;
        if (!System.getDeviceSettings().is24Hour) {
            h = h % 12;
            if (h == 0) { h = 12; }
        }
        return h + ":" + c.min.format("%02d");
    }

    function drawSummary(dc, cx) {
        var s = t.summary;
        if (s == null) {
            vc(dc, cx, 208, Graphics.FONT_MEDIUM, "DISCARDED");
            return;
        }
        var tot = t.workS + t.restS;
        var pct = tot > 0 ? (t.workS * 100) / tot : 0;
        var w = cx * 2;
        var num = Graphics.FONT_NUMBER_MILD;
        var lx = cx - 92;
        var rx = cx + 92;

        // same grid as the play screen
        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(100, 74, w - 100, 74);
        dc.drawLine(22, 166, w - 22, 166);
        dc.drawLine(18, 258, w - 18, 258);
        dc.drawLine(60, 348, w - 60, 348);
        dc.drawLine(cx, 74, cx, 348);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        dc.setColor(BLUE, Graphics.COLOR_TRANSPARENT);
        vc(dc, cx, 46, Graphics.FONT_SMALL, "SAVED");
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);

        lab(dc, lx, 98, "AVG HR");
        vc(dc, lx, 134, num, val(s[:avgHr]));
        lab(dc, rx, 98, "MAX HR");
        vc(dc, rx, 134, num, val(s[:maxHr]));

        lab(dc, lx, 190, "TIME");
        vc(dc, lx, 226, num, fmtTime(s[:timeMs]));
        lab(dc, rx, 190, "CALORIES");
        vc(dc, rx, 226, num, val(s[:cal]));

        lab(dc, lx, 280, "HITS");
        vc(dc, lx, 316, num, t.hits.toString());
        // max g is useless here: the sensor clips at ~13.9 g, so nearly every session reads 13.8
        lab(dc, rx, 280, "HARD HITS");
        vc(dc, rx, 316, num, t.hardHits.toString());

        lab(dc, cx, 374, "WORK " + pct + "%   GAMES " + t.game);
    }

    function val(v) {
        return v == null ? "--" : v.toString();
    }

    function fmtTime(ms) {
        if (ms == null) { ms = 0; }
        var s = ms / 1000;
        var h = s / 3600;
        var m = (s % 3600) / 60;
        var sec = s % 60;
        if (h > 0) {
            return h + ":" + m.format("%02d") + ":" + sec.format("%02d");
        }
        return m + ":" + sec.format("%02d");
    }
}
