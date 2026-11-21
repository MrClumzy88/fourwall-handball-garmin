import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class HandballApp extends Application.AppBase {
    var tracker = null;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        tracker = new Tracker();
    }

    function onStop(state) {
        if (tracker != null) {
            tracker.shutdown();
        }
    }

    function getInitialView() {
        var view = new HandballView(tracker);
        return [view, new HandballDelegate(tracker, view)];
    }
}
