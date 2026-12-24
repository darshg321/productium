"""productium-desk's tracking, without a desktop: python -m pytest scripts/desk"""
import sys
import urllib.error
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import productium_desk as desk  # noqa: E402

T0 = 1_800_000_000.0
DOCS = ("firefox", "Chem lab - Google Docs — Mozilla Firefox")


class Laptop:
    """A fake clock and desktop: `idle` seconds since the last input by time, and suspends that jump the clock."""

    def __init__(self, idle=lambda t: 0, suspends=None, window=lambda t: DOCS, playing=()):
        self.t, self.idle, self.suspends, self.front, self.sound = T0, idle, dict(suspends or {}), window, set(playing)

    def seconds(self):
        return self.idle(self.t - T0)

    def wait(self, s):
        self.t += s
        for at in [a for a in self.suspends if self.t - T0 >= a]:
            self.t += self.suspends.pop(at)

    def watch(self, period=desk.POLL):
        return desk.watch(period, self, lambda: f"{self.t - T0:.0f}.png", window=lambda: self.front(self.t - T0),
                          playing=lambda: self.sound, clock=lambda: self.t, wait=self.wait)


TASK = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
SEEN = {"start": T0, "end": T0 + 120, "shot": None, "visits": [], "passive": False, "touched": True,
        "windows": [{"app": "com.mitchellh.ghostty", "title": "0: darsh-box", "seconds": 120}]}


def slot(n, activity, task=None):
    """The nth 2 minutes, labelled."""
    x = {"id": f"s{n}", "start": T0 + n * 120, "end": T0 + n * 120 + 120, "activity": activity, "category": "Work",
         "focus": "focused", "confidence": 0.8}
    return x | ({"task": task} if task else {})


def day_of(*slots) -> list[tuple]:
    """The day these slots make, as the phone would have it: the last version of each stretch sent, in minutes."""
    state, sent = {}, {}
    for x in slots:
        for s in desk.follow(state, x):
            sent[s["id"]] = dict(s)
    for s in desk.settle(state):
        sent[s["id"]] = dict(s)
    return [(s["activity"], round((s["start"] - T0) / 60), round((s["end"] - T0) / 60)) for s in sorted(sent.values(), key=lambda s: s["start"])]


def test_a_screenshot_every_two_minutes_and_none_while_away():
    got = Laptop().watch()
    assert [(x["start"] - T0, x["end"] - T0, x["shot"]) for x in got] == [(0, 120, "60.png"), (120, 240, "180.png"), (240, 360, "300.png")]
    assert Laptop(idle=lambda t: 999).watch() == []
    back = Laptop(idle=lambda t: 999 if t < 200 else 0).watch()
    assert [(x["start"] - T0, x["shot"]) for x in back] == [(200, "200.png"), (240, "300.png")], "back mid-slot: seen at once"


def test_a_suspended_laptop_isnt_tracked():
    assert Laptop(suspends={200: 5100}).watch()[-1]["end"] - T0 <= 205


def test_sound_counts_only_from_the_window_in_front():
    away = lambda t: 600  # noqa: E731
    video = Laptop(idle=away, window=lambda t: ("firefox", "Lecture 4 - YouTube — Mozilla Firefox"), playing=["firefox"]).watch()
    assert len(video) == 3 and all(x["passive"] and not x["touched"] for x in video)
    assert Laptop(idle=away, window=lambda t: ("com.mitchellh.ghostty", "zsh"), playing=["spotify"]).watch() == []
    assert Laptop(idle=lambda t: desk.WATCH_MAX, playing=["firefox"]).watch() == []
    assert desk.is_playing("Google-chrome", {"google chrome", "chrome"}) and desk.is_playing("vlc", {"vlc media player (libvlc 3.0)"})


def test_a_task_keeps_growing_through_one_screenshot_of_something_else():
    asic, yt = "ASIC project: adder testbench", "YouTube: Veritasium"
    assert day_of(slot(0, asic), slot(1, asic), slot(2, yt), slot(3, asic), slot(4, asic)) == [(asic, 0, 10)]
    assert day_of(slot(0, asic), slot(1, yt), slot(2, asic), slot(3, yt), slot(4, asic)) == [(asic, 0, 10)]


def test_moving_on_is_logged_from_when_you_did():
    asic, club = "ASIC project: adder testbench", "CS club website: events page"
    assert day_of(slot(0, asic), slot(1, asic), slot(2, club), slot(3, club), slot(4, asic), slot(5, asic)) == [(asic, 0, 4), (club, 4, 8), (asic, 8, 12)]
    assert day_of(slot(0, asic), slot(1, club)) == [(asic, 0, 2), (club, 2, 4)], "the last thing before you left still counts"
    assert day_of(slot(0, "a"), slot(1, "b"), slot(2, "c"), slot(3, "c")) == [("a", 0, 2), ("b", 2, 4), ("c", 4, 8)]


def test_a_short_pause_continues_and_a_break_starts_again():
    essay = "Columbia essay: second draft"
    assert day_of(slot(0, essay), slot(3, essay)) == [(essay, 0, 8)]
    assert day_of(slot(0, essay), slot(10, essay)) == [(essay, 0, 2), (essay, 20, 22)]


def test_the_same_task_is_the_same_whatever_its_called():
    assert day_of(slot(0, "Bio lab", TASK), slot(1, "Bio lab write-up", TASK)) == [("Bio lab", 0, 4)]


def test_claude_names_the_work_and_a_matched_task_uses_your_name(monkeypatch):
    asked = {}

    def claude(cfg, slots, context):
        asked.update(context, slots=len(slots))
        return [{"activity": "ASIC: adder", "task": TASK, "category": "Work", "focus": "focused", "confidence": 0.9},
                {"activity": "CS club website: events page", "task": "made-up", "confidence": "high"}, None]
    monkeypatch.setattr(desk, "by_claude", claude)
    monkeypatch.setattr(desk, "app_name", lambda c: "Ghostty")
    day = {"tasks": [{"id": TASK, "title": "Finish the ASIC testbench"}], "categories": ["Work"]}
    a, b, c = desk.label({"claude_key": "k"}, [SEEN, SEEN, SEEN], {}, day)
    assert asked["openTasks"] == day["tasks"] and asked["slots"] == 3
    assert (a["activity"], a["task"]) == ("Finish the ASIC testbench", TASK)
    assert b["activity"] == "CS club website: events page" and "task" not in b and b["confidence"] == 0.5
    assert c["activity"] == "Ghostty" and c["guess"]
    state = {}
    desk.follow(state, c)
    assert "recent" not in state, "an app's name isn't offered as a name to reuse"
    ruled = desk.label({"claude_key": "k", "rules": [{"match": "ghostty", "activity": "Shell"}]}, [SEEN], {}, day)
    assert ruled[0]["activity"] == "Shell"


def test_slots_wait_for_claude_then_give_up(monkeypatch):
    def offline(*a):
        raise desk.NotNow("unreachable")
    monkeypatch.setattr(desk, "by_claude", offline)
    monkeypatch.setattr(desk, "app_name", lambda c: "Ghostty")
    state = {"slots": [dict(SEEN)]}
    assert desk.take_in({"claude_key": "k"}, state, T0 + 600) == [] and len(state["slots"]) == 1
    monkeypatch.setattr(desk, "by_claude", lambda cfg, slots, context: [{"activity": "ASIC project"}] * len(slots))
    assert [s["activity"] for s in desk.take_in({"claude_key": "k"}, state, T0 + 700)] == ["ASIC project"] and state["slots"] == []
    monkeypatch.setattr(desk, "by_claude", offline)
    late = {"slots": [dict(SEEN)]}
    assert [s["activity"] for s in desk.take_in({"claude_key": "k"}, late, T0 + 13 * 3600)] == ["Ghostty"]


def test_leaving_right_after_switching_sends_the_switch():
    state = {"stretch": slot(0, "a"), "aside": slot(1, "b")}
    assert desk.take_in({}, state, T0 + 300) == []
    assert [s["activity"] for s in desk.take_in({}, state, T0 + 1000)] == ["b"]


def test_spinners_and_counts_dont_split_a_window():
    assert {desk.clean_title(t) for t in ("⠐ Fix the build", "⠂ Fix the build", "✳ Fix the build", "(3) Fix the build")} == {"Fix the build"}
    assert desk.clean_title("(draft) Essay") == "(draft) Essay"
    assert desk.clean_title("★") == "★"


def test_unlabelled_time_gets_a_readable_name():
    name = lambda app, title, visits=(): desk.plain_name([{"app": app, "title": title}], list(visits))  # noqa: E731
    assert name(*DOCS) == "Google Docs"
    assert name("firefox", "Admissions | UW — Mozilla Firefox", [{"host": "uwaterloo.ca", "title": "Admissions | UW"}]) == "uwaterloo.ca"
    assert name("org.no_such.App-name", "x") == "App Name"


def test_an_old_running_entry_isnt_current():
    day = {"postedAt": T0, "running": {"title": "Essay", "isWork": True}}
    assert desk.running_now(day, T0 + 60) and desk.running_now(day, T0 + 2 * 86400) is None and desk.running_now(None, T0) is None


def test_a_long_queue_goes_in_parts_and_a_refusal_keeps_it(monkeypatch):
    sent = []
    monkeypatch.setattr(desk, "call", lambda cfg, method, path, body: sent.append(len(body["cards"])))
    state = {"queue": [{"id": str(i)} for i in range(450)], "problem": "offline"}
    desk.send({}, state)
    assert sent == [200, 200, 50] and state["queue"] == [] and "problem" not in state

    def refuse(*a):
        raise urllib.error.HTTPError("u", 401, "no", {}, None)
    monkeypatch.setattr(desk, "call", refuse)
    monkeypatch.setattr(desk.shutil, "which", lambda c: None)
    state = {"queue": [{"id": "a"}]}
    desk.send({}, state)
    assert state == {"queue": [{"id": "a"}], "problem": "signed out"}
