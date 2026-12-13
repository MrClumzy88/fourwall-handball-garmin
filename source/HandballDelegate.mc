import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Buttons do everything that matters. Taps are ignored so ball/glove contact can't change anything.
// Swipe up/down only flips the play screen's pages (Kevin asked, 2026-11-21): a stray swipe
// can change what's shown, never the recording.
//   Top button:    start  /  pause (opens menu)
//   Bottom button: next game while playing; "done" while calibrating; exit when idle or done
//   "New game?" popup (bottom pressed soon after an auto split): top = yes, bottom = no
class HandballDelegate extends WatchUi.InputDelegate {
    var t;
    var v;

    function initialize(tracker, view) {
        InputDelegate.initialize();
        t = tracker;
        v = view;
    }

    function onKey(evt) {
        var k = evt.getKey();
        if (k == WatchUi.KEY_ENTER) {
            if (t.asking(t.nowMs())) {
                t.askYes();     // "new game?" popup: top = yes
            } else if (t.state == Tracker.IDLE) {
                t.start();
            } else if (t.state == Tracker.RECORDING) {
                t.pause();
                openMenu();
            } else if (t.state == Tracker.PAUSED) {
                openMenu();
            } else {
                System.exit();
            }
            return true;
        }
        if (k == WatchUi.KEY_ESC) {
            if (t.state == Tracker.RECORDING) {
                if (t.cal != null) {
                    t.calPress(t.nowMs());
                } else {
                    t.gamePress(t.nowMs());   // may ask "new game?" first
                }
                return true;
            }
            if (t.state == Tracker.PAUSED) {
                return true; // never exit with an unsaved session
            }
            System.exit();
        }
        return true;
    }

    function onTap(evt) { return true; }
    function onSwipe(evt) {
        if (t.cal == null && (t.state == Tracker.RECORDING || t.state == Tracker.PAUSED)) {
            var d = evt.getDirection();
            if (d == WatchUi.SWIPE_UP) {
                v.turnPage(1);
            } else if (d == WatchUi.SWIPE_DOWN) {
                v.turnPage(-1);
            }
        }
        return true;
    }
    function onHold(evt) { return true; }

    function openMenu() {
        var menu = new WatchUi.Menu2({:title => "Paused"});
        menu.addItem(new WatchUi.MenuItem("Resume", null, :resume, null));
        if (t.calibrating()) {
            // no Save/Discard here: end calibration first
            menu.addItem(new WatchUi.MenuItem("Redo step", null, :calRedo, null));
            menu.addItem(new WatchUi.MenuItem("Skip step", null, :calSkip, null));
            menu.addItem(new WatchUi.MenuItem("End calibrate", null, :calEnd, null));
        } else {
            menu.addItem(new WatchUi.MenuItem("Save", null, :save, null));
            menu.addItem(new WatchUi.MenuItem("Discard", null, :discard, null));
            menu.addItem(new WatchUi.MenuItem("Calibrate", null, :calibrate, null));
        }
        WatchUi.pushView(menu, new PauseMenuDelegate(t), WatchUi.SLIDE_UP);
    }
}

class PauseMenuDelegate extends WatchUi.Menu2InputDelegate {
    var t;

    function initialize(tracker) {
        Menu2InputDelegate.initialize();
        t = tracker;
    }

    function onSelect(item) {
        var id = item.getId();
        if (id == :discard) {
            WatchUi.pushView(
                new WatchUi.Confirmation("Discard activity?"),
                new DiscardDelegate(t),
                WatchUi.SLIDE_UP);
            return;
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (id == :save) {
            t.save();
            return;
        }
        t.start();      // every other item resumes play first
        var now = t.nowMs();
        if (id == :calibrate) {
            t.startCal(now);
        } else if (id == :calRedo) {
            t.calRedo(now);
        } else if (id == :calSkip) {
            t.calSkip(now);
        } else if (id == :calEnd) {
            t.calEnd(now);
        }
    }

    function onBack() {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        t.start(); // back from the menu = resume
    }
}

class DiscardDelegate extends WatchUi.ConfirmationDelegate {
    var t;

    function initialize(tracker) {
        ConfirmationDelegate.initialize();
        t = tracker;
    }

    function onResponse(response) {
        if (response == WatchUi.CONFIRM_YES) {
            // pop the menu too (confirmation pops itself)
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            t.discard();
        }
        return true;
    }
}
