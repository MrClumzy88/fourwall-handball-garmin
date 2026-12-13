"""Replay a recorded session through the app's hit and game-split rules (Tracker.mc).

  python tools/replay.py data/sessions/<file>.fit [button_minutes] [--v05]

Prints the app's own games (laps) next to the replay, so you can check the replay reproduces
the app before testing new rule values. button_minutes = comma list of minutes where Kevin
pressed "next game" (lap ends the replay can't explain as auto splits); without it the replay
runs on auto splits only. --v05 = the rules of v0.5.0 and older (split right when play resumes,
no deep-break rule, latest recovery wins), to reproduce sessions recorded with those versions.
Change the numbers in RULES to test new values.
Needs: pip install fitparse.  Takes ~30 s for a 3 h session.
"""
import math, sys
import fitparse

# Same names and values as the top of source/Tracker.mc (v0.6.0)
RULES = dict(HIT_MG=5000, JERK=300, WINDOW_MS=350, REFRACTORY_MS=1000, HARD_MG=10000,
             HOLD_MG=6000, HOLD_N=7, WORK_MG=500, HOLD_S=3, BREAK_S=120, BREAK_MAX=14,
             RESUME_S=30, RESUME_N=8, MIN_GAME_WORK=240,
             DEEP_MAX=3, DEEP_MIN_WORK=120,
             CONFIRM_S=120, CONFIRM_QUIET_S=3, CONFIRM_N=4, CONFIRM_ALL=12,
             REC_S=60, REC_PEAK_S=10, REC_PLAY_WINDOW_S=10, REC_PLAY_ACTIVE_S=4, REC_KEEP="max")
# v0.5.0 and older: CONFIRM_N = 0 splits right away, DEEP_MAX = -1 never matches
V05 = dict(RULES, DEEP_MAX=-1, CONFIRM_N=0, REC_KEEP="latest")


def load(path):
    recs, laps, mags, sess, act = [], [], [], {}, {}
    for m in fitparse.FitFile(path).get_messages():
        if m.name == "record":
            recs.append(m.get_values())
        elif m.name == "lap":
            laps.append(m.get_values())
        elif m.name == "session":
            sess = m.get_values()
        elif m.name == "activity":
            act = m.get_values()
        elif m.name == "accelerometer_data":
            v = m.get_values()
            for x, y, z in zip(v["calibrated_accel_x"], v["calibrated_accel_y"], v["calibrated_accel_z"]):
                mags.append(math.sqrt(x * x + y * y + z * z))
    return recs, laps, sess, act, mags


def candidate_hits(mags, R):
    """Hits as the app finds them, before break filtering: [(time ms, hard)]."""
    prev, open_, hs, hp, hj, hh, last, out = 1000.0, False, 0, 0, 0, 0, -10**9, []
    for s, m in enumerate(mags, start=1):
        jerk = abs(m - prev) * 0.1
        prev = m
        t = s * 10
        if open_:
            if t - hs <= R["WINDOW_MS"]:
                hp, hj, hh = max(hp, m), max(hj, jerk), hh + (m >= R["HOLD_MG"])
                continue
            open_ = False
            hard = hp >= R["HARD_MG"] and hh >= R["HOLD_N"]
            if hj >= R["JERK"] or hard:
                last = hs
                out.append((hs, hard))
        if m >= R["HIT_MG"] and t - last >= R["REFRACTORY_MS"]:
            open_, hs, hp, hj, hh = True, t, m, jerk, int(m >= R["HOLD_MG"])
    return out


def motion(mags):
    out = []
    for i in range(len(mags) // 100):
        ch = mags[i * 100:(i + 1) * 100]
        mean = sum(ch) / 100
        v = sum(x * x for x in ch) / 100 - mean * mean
        out.append(int(math.sqrt(v)) if v > 0 else 0)
    return out


def replay(mo, hits, R, buttons_min=(), hr=()):
    """Per-second game logic. Returns games: [dict(start_s, kind, hits, hard, work_s, rec, wait, cancelled)].
    start_s = where play resumed; wait = seconds until the split was confirmed (the lap starts then);
    cancelled = resume times inside this game's break that weren't confirmed (bursts).
    rec = heart-rate recovery kept for the break that ended the game (bpm), None = not measured."""
    btn = set(int(round(b * 60)) for b in buttons_min)
    n = R["BREAK_S"]
    ring, pos, cnt, pend, last, hi, brk = [0] * n, 0, 0, False, -100, 0, []
    hring, play, rec = [0] * n, -1000, dict(val=-1, at=-1)
    conf = None     # while confirming: dict(at, quiet, after, all, work)
    games = [dict(start_s=0, kind="start", hits=0, hard=0, work_s=0, rec=None, wait=0, cancelled=[])]

    def take():
        g = games[-1]
        if rec["at"] >= 0 and rec["at"] == play and rec["val"] >= 0:
            if R["REC_KEEP"] == "max" and g["rec"] is not None and rec["val"] <= g["rec"]:
                return      # a burst in the break: keep the bigger drop from the game's end
            g["rec"] = rec["val"]
            rec["at"] = -1

    for i, m in enumerate(mo):
        end = (i + 1) * 1000
        g = games[-1]
        while hi < len(hits) and hits[hi][0] <= end:
            if pend:
                brk.append(hits[hi])
            else:
                g["hits"] += 1
                g["hard"] += hits[hi][1]
            hi += 1
        a = m >= R["WORK_MG"]
        if a:
            last = i
        cnt += a - ring[pos]
        ring[pos] = int(a)
        hring[pos] = (hr[i] or 0) if i < len(hr) else 0
        pos = (pos + 1) % n

        recent = lambda k: sum(ring[(pos - j) % n] for j in range(1, k + 1))
        if a and recent(R["REC_PLAY_WINDOW_S"]) >= R["REC_PLAY_ACTIVE_S"]:
            play = i
        if i - play == R["REC_S"]:
            ago = lambda k: hring[(pos - 1 - k) % n]
            pk = max(ago(k) for k in range(R["REC_S"] - R["REC_PEAK_S"], R["REC_S"] + R["REC_PEAK_S"] + 1))
            now = ago(0)
            rec.update(at=play, val=max(pk - now, 0) if pk > 0 and now > 0 else -1)
            if pend:
                take()

        def split(kind):
            # while confirming, the new game starts where play resumed and takes its work
            nonlocal conf
            take()
            at, carry = (conf["at"], conf["work"]) if conf else (i, 0)
            games[-1]["work_s"] -= carry
            ng = dict(start_s=at, kind=kind, hits=0, hard=0, work_s=carry, rec=None, wait=i - at, cancelled=[])
            cut = (at + 1) * 1000 - R["RESUME_S"] * 1000   # hits from 30 s before play resumed on
            for t, h in brk:
                if t >= cut:
                    ng["hits"] += 1
                    ng["hard"] += h
            games.append(ng)
            brk.clear()
            conf = None

        if pend:
            if conf is None:
                if recent(R["RESUME_S"]) >= R["RESUME_N"]:
                    conf = dict(at=i, quiet=0, after=0, all=0, work=0)
                    if R["CONFIRM_N"] == 0:
                        split("auto")
                        pend = False
            else:
                if conf["quiet"] < R["CONFIRM_QUIET_S"]:
                    conf["quiet"] = 0 if a else conf["quiet"] + 1
                else:
                    conf["after"] += a
                conf["all"] += a
                if conf["after"] >= R["CONFIRM_N"] or conf["all"] >= R["CONFIRM_ALL"]:
                    split("auto")
                    pend = False
                elif i - conf["at"] >= R["CONFIRM_S"]:
                    games[-1]["cancelled"].append(conf["at"])
                    conf = None
        elif i >= n and ((cnt <= R["BREAK_MAX"] and games[-1]["work_s"] >= R["MIN_GAME_WORK"]) or
                         (cnt <= R["DEEP_MAX"] and games[-1]["work_s"] >= R["DEEP_MIN_WORK"])):
            pend = True
            take()
        if i in btn:
            split("button")
            pend = False
        if i - last < R["HOLD_S"]:
            games[-1]["work_s"] += 1
            if conf:
                conf["work"] += 1
    take()      # Save: the last game's recovery
    return games


def main():
    path = sys.argv[1]
    args = [x for x in sys.argv[2:] if not x.startswith("--")]
    rules = V05 if "--v05" in sys.argv else RULES
    buttons = [float(x) for x in args[0].split(",")] if args and args[0] else []
    recs, laps, sess, act, mags = load(path)
    t0 = recs[0]["timestamp"]
    off = (act["local_timestamp"] - act["timestamp"]) if act.get("local_timestamp") else t0 - t0
    clock = lambda s: (t0 + off + __import__("datetime").timedelta(seconds=s)).strftime("%H:%M")
    hr = [r.get("heart_rate") for r in recs]

    def avg_hr(a, b):
        v = [x for x in hr[int(a):int(b)] if x]
        return round(sum(v) / len(v)) if v else 0

    print("App: %s hits (%s hard), %s games, work %s%%, %.0f min, cal_step used: %s" % (
        sess.get("total_hits"), sess.get("hard_hits"), sess.get("games"), sess.get("work_pct"),
        len(recs) / 60, any(r.get("cal_step") for r in recs)))
    print("App games:")
    s = 0
    for lap in laps:
        e = (lap["timestamp"] - t0).total_seconds()
        print("  %s-%s  %5.1f-%5.1f min  hits %3s (hard %2s)  work %4.1f min  HR %3d  recovery %s" % (
            clock(s), clock(e), s / 60, e / 60, lap.get("game_hits"), lap.get("game_hard_hits"),
            (lap.get("game_work") or 0) / 60, avg_hr(s, e), lap.get("game_recovery", "n/a")))
        s = e

    hits = candidate_hits(mags, rules)
    games = replay(motion(mags), hits, rules, buttons, hr)
    print("Replay, %s rules (%s): %d hits (%d hard) of %d candidates" % (
        "v0.5" if rules is V05 else "current",
        "buttons at " + ",".join(map(str, buttons)) if buttons else "auto splits only",
        sum(g["hits"] for g in games), sum(g["hard"] for g in games), len(hits)))
    for k, g in enumerate(games):
        e = games[k + 1]["start_s"] if k + 1 < len(games) else len(recs)
        print("  %-6s %s  %5.1f min  hits %3d (hard %2d)  work %4.1f min  HR %3d  recovery %-3s%s%s" % (
            g["kind"], clock(g["start_s"]), g["start_s"] / 60, g["hits"], g["hard"], g["work_s"] / 60,
            avg_hr(g["start_s"], e), "--" if g["rec"] is None else g["rec"],
            "  (split confirmed %d s later)" % g["wait"] if g["wait"] else "",
            "  (burst in break, no split: %s)" % ", ".join(clock(c) for c in g["cancelled"]) if g["cancelled"] else ""))


if __name__ == "__main__":
    main()
