#!/usr/bin/env python3
"""Offline checks for claude-reboot and its hand-over in claude-session.

Runs entirely in a temp HOME with fake agents, boards and launchers: nothing
is stopped, launched, opened or rebooted. Usage:

  python3 tests/test-claude-reboot.py [BIN_DIR] [--agents-json FILE]

--agents-json feeds a saved `claude agents --json` through the target picker
and prints what a reboot would carry on (informational, not asserted).
"""
import importlib.machinery
import importlib.util
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path

REPO_BIN = Path(__file__).resolve().parent.parent / "bin"
args = [a for a in sys.argv[1:]]
agents_json = None
if "--agents-json" in args:
    i = args.index("--agents-json")
    agents_json = args[i + 1]
    del args[i:i + 2]
BIN = Path(args[0]) if args else REPO_BIN

REAL_HOME = Path.home()
TMP = Path(tempfile.mkdtemp(prefix="claude-reboot-test-"))
os.environ["HOME"] = str(TMP)
os.environ.pop("CLAUDE_CODE_SESSION_ID", None)
os.environ.pop("CLAUDE_JOB_DIR", None)
os.environ.pop("CLAUDE_BIN", None)

FAILS = []


def ok(cond, what):
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        FAILS.append(what)


def load(name, as_name=None):
    loader = importlib.machinery.SourceFileLoader(
        as_name or name.replace("-", "_"), str(BIN / name))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


rb = load("claude-reboot", "claude_reboot_under_test")
cs, cp = rb.cs, rb.cp
ok(str(cs.STATE).startswith(str(TMP)), "state dir is inside the temp HOME")

# Never touch the real desktop, bus or daemon from here on.
cs._notify = lambda *a, **k: NOTES.append(a)
NOTES = []
BOOT = 1_800_000_000.0
cs.boot_time = lambda: BOOT
cs.boot_id = lambda: "boot-new"

# Something quota-watcher left behind must survive every step untouched.
paused = Path(cp.PAUSED_FILE)
paused.parent.mkdir(parents=True, exist_ok=True)
QW = {"paused": [{"sessionId": "0ld0ld00-0000", "reason": "quota-watcher",
                  "at": "2026-10-01T00:00:00+00:00"}]}
paused.write_text(json.dumps(QW))

print("reboot_verdict")
v = cs.reboot_verdict
ok(v(None, "b", BOOT) == "none", "no marker -> none")
ok(v({"created": BOOT - 60, "boot_id": "b"}, "b", BOOT) == "same-boot",
   "same boot id -> same-boot (reboot not done yet)")
ok(v({"created": BOOT - 120, "boot_id": "a"}, "b", BOOT, now=BOOT + 7200)
   == "fresh", "armed 2 min before boot, login 2 h later -> fresh")
ok(v({"created": BOOT - 3600, "boot_id": "a"}, "b", BOOT, now=BOOT + 60)
   == "stale", "armed an hour before boot -> stale")
ok(v({"created": BOOT + 600, "boot_id": "a"}, "b", BOOT, now=BOOT + 700)
   == "stale", "armed after the boot on another boot id -> stale")
ok(v({"created": BOOT - 60, "boot_id": "a"}, "b", BOOT,
     now=BOOT + 8 * 86400) == "stale", "older than a week -> stale")

print("mosh / ssh server chats are recognised")
mosh = ("-# --predict-overwrite server -- /home/eitan/bin/mosh-dimfix sh -c "
        "pkill -f '^claude attach 3cc7e744$'; sleep 0.3; claude attach "
        "3cc7e744 | 100.85.207.11 60002")
m = cs._ATTACH_RE.search(mosh)
ok(bool(m) and m.group(1) == "3cc7e744", "mosh argv -> 3cc7e744")
m = cs._ATTACH_RE.search("-t server CLAUDE_CONFIG_DIR=x claude attach ab12cd34")
ok(bool(m) and m.group(1) == "ab12cd34", "ssh argv -> ab12cd34")

print("snapshot keeps boards that were opened for a chat")
FAKE_BOARDS = [
    {"pid": 1, "project": "system", "cwd": "/w", "opening": "b22c1105",
     "chat": {"id": "b22c1105", "cwd": "/w"}},
    {"pid": 2, "project": "focusrace", "cwd": "/fr", "opening": "d4c22693",
     "chat": None},
    {"pid": 3, "project": "research", "cwd": "/r", "opening": None,
     "chat": None},
    {"pid": 4, "project": "cotube", "cwd": "/c", "opening": None,
     "chat": {"id": "3cc7e744", "cwd": "/c"}},
    {"pid": 5, "project": "system", "cwd": "/w", "opening": "b22c1105",
     "chat": None},                                  # duplicate of pid 1
]
cs.open_boards = lambda: [dict(b) for b in FAKE_BOARDS]
cs.live_layout = lambda timeout=3: None
snap = cs.snapshot()
ids = [e["chat"] for e in snap["chats"]]
ok(ids == ["b22c1105", "d4c22693", "3cc7e744"],
   f"chats {ids} (opening-only board kept, duplicate dropped)")
ok(len(snap["boards"]) == 1 and snap["boards"][0]["project"] == "research",
   "one empty board")
ok(snap["chats"][1]["cwd"] == "/fr", "opening-only chat keeps its board's cwd")

print("fill_unmatched places /bin/bash and [mosh] columns")
lay = {"monitors": {"0": ["/bin/bash", "/bin/bash", "/bin/bash",
                          "[mosh] episode 3", "* surfstatus"],
                    "1": ["/bin/bash", "* scientist", "/bin/bash"]}}
ents = [{"chat": c} for c in ("57e1fa15", "b8120e1d", "d4c22693",
                              "b22c1105", "8fd9f833", "f41951ea")]
ents.append({"chat": "3cc7e744", "remote": True})
sp = {"57e1fa15": {"monitor": 0, "column": 4},
      "b8120e1d": {"monitor": 1, "column": 1}}
known = {"d4c22693": {"monitor": 0, "column": 2},
         "8fd9f833": {"monitor": 1, "column": 0},
         "f41951ea": {"monitor": 1, "column": 2},
         "b22c1105": {"monitor": 1, "column": 1},     # now taken: stays put
         "57e1fa15": {"monitor": 0, "column": 0}}
cs.fill_unmatched(ents, sp, lay, known)
ok(sp.get("d4c22693") == {"monitor": 0, "column": 2}
   and sp.get("8fd9f833") == {"monitor": 1, "column": 0}
   and sp.get("f41951ea") == {"monitor": 1, "column": 2},
   "history spots reused where the column is unidentified")
ok("b22c1105" not in sp, "a spot now held by another chat is not reused")
ok(sp.get("3cc7e744") == {"monitor": 0, "column": 3}, "lone mosh chat placed")
ok(sp["57e1fa15"] == {"monitor": 0, "column": 4}, "live match beats history")

print("carry_on_targets")
procs = {
    101: ["claude", "--resume", "s4", "-p", "You were interrupted"],
    102: ["claude", "-p", "whatsapp reply"],
    103: ["claude", "--resume", "s6"],
}
parents = {101: ["python3", "/x/bin/claude-pause", "resume", "--runner"],
           102: ["python3", "/x/bin/wa-monitor"], 103: ["bash"]}
cp.alive = lambda pid: bool(pid)
AG = [
    {"sessionId": "s1-full", "id": "s1short", "kind": "background",
     "state": "working", "status": "busy", "pid": 9, "cwd": str(TMP),
     "name": "working bg"},
    {"sessionId": "s2-full", "id": "s2short", "kind": "background",
     "state": "done", "status": "idle", "pid": 8, "name": "idle bg"},
    {"sessionId": "s3-full", "id": "s3short", "kind": "background",
     "state": "blocked", "name": "remembered"},
    {"sessionId": "s4-full", "kind": "interactive", "status": "busy",
     "pid": 101, "cwd": str(TMP), "name": "claude-resume run"},
    {"sessionId": "s5-full", "kind": "interactive", "status": "busy",
     "pid": 102, "name": "bot"},
    {"sessionId": "s6-full", "kind": "interactive", "status": "busy",
     "pid": 103, "cwd": str(TMP), "name": "foreground chat"},
    {"sessionId": "me-full", "id": "meshort", "kind": "background",
     "state": "working", "pid": 7, "name": "me"},
]
t, sk = rb.carry_on_targets(AG, {"me-full", "meshort"},
                            cmdline=lambda p: procs.get(p, []),
                            parent_cmdline=lambda p: parents.get(p, []))
got = {x["sessionId"]: x["how"] for x in t}
ok(got == {"s1-full": "stop", "s4-full": "cut", "s6-full": "cut"},
   f"targets {got}")
ok({s["sessionId"] for s in sk} == {"s5-full", "me-full"},
   "bot -p run and self are left alone")

print("reboot(): snapshot and marker are written BEFORE anything is stopped")
order = []
rb.session_up = lambda: True
cp.agents = lambda: [dict(a) for a in AG]
cp.self_ids = lambda: {"me-full"}
rb.carry_on_targets.__defaults__ = (lambda p: procs.get(p, []),
                                    lambda p: parents.get(p, []))


def fake_stop(short):
    order.append(("stop", short, cs.REBOOT_SNAPSHOT.exists(),
                  cs.REBOOT_PENDING.exists()))
    return True


cp.stop_agent = fake_stop
rb.request_reboot = lambda: order.append(("reboot",)) or 0
cs.boot_id = lambda: "boot-old"
rc = rb.reboot()
ok(rc == 0, "reboot() returns 0")
ok(order and order[0] == ("stop", "s1short", True, True),
   f"stop came after snapshot+marker: {order[:1]}")
ok(order[-1] == ("reboot",), "reboot requested last")
pend = json.loads(cs.REBOOT_PENDING.read_text())
ok(len(pend["carry_on"]) == 3 and pend["boot_id"] == "boot-old",
   "pending marker lists 3 and the old boot id")
ok(json.loads(cs.REBOOT_SNAPSHOT.read_text())["chats"][0]["chat"]
   == "b22c1105", "snapshot written")
ok(json.loads(paused.read_text()) == QW, "paused.json untouched by reboot()")

print("a second run right away reuses the first snapshot")
cs.open_boards = lambda: []                     # desktop now looks empty
order.clear()
pend_created = pend["created"]
rb.reboot()
snap2 = json.loads(cs.REBOOT_SNAPSHOT.read_text())
ok(len(snap2["chats"]) == 3, "snapshot not overwritten by the poorer desktop")
cs.open_boards = lambda: [dict(b) for b in FAKE_BOARDS]

print("timer save does not touch the reboot snapshot")
before = cs.REBOOT_SNAPSHOT.read_text()
cs.save()
ok(cs.REBOOT_SNAPSHOT.read_text() == before and cs.SESSION.exists(),
   "save() wrote session.json, left reboot/snapshot.json alone")

print("login: claim, carry on, restore, status in that order")
# Put the marker just before the (fake) boot, as a real reboot would.
pend = json.loads(cs.REBOOT_PENDING.read_text())
pend["created"] = BOOT - 90
cs._write_json(cs.REBOOT_PENDING, pend)
cs.boot_id = lambda: "boot-new"
steps = []
cs._reboot_tool = lambda: "/x/claude-reboot"
cs._run_logged = lambda argv, timeout, scope=None: \
    steps.append(tuple(argv[1:])) or 0


def fake_restore(data=None):
    steps.append(("restore", len((data or {}).get("chats") or []),
                  cs.NOTIFY))
    return 0


real_restore = cs.restore
cs.restore = fake_restore
cs.restore_at_login()
ok(steps == [("--carry-on",), ("restore", 3, False),
             ("--status", "--login")], f"order {steps}")
ok(not cs.REBOOT_PENDING.exists() and cs.REBOOT_LAST.exists(),
   "marker claimed (pending -> last)")
steps.clear()
cs.restore_at_login()
ok(steps == [("restore", 0, True)], f"second login: plain restore only {steps}")
cs.restore = real_restore

print("carry_on(): bg resume with the prompt, once")
launches = []
LIVE = []


def fake_launch(cmd, cwd, tag):
    launches.append((cmd, cwd))
    sid = cmd[cmd.index("--resume") + 1]
    LIVE.append({"sessionId": sid, "id": sid[:8], "kind": "background",
                 "state": "working", "pid": 4242})
    return sid[:8], "backgrounded · " + sid[:8]


cp.transcript_path = lambda sid: None
cp.chat_token_flags = lambda sid: []
rc = rb.carry_on(launch=fake_launch, list_agents=lambda: list(LIVE), wait=2)
ok(rc == 0, "carry_on returns 0")
ok(len(launches) == 3, f"3 launches ({len(launches)})")
c0 = launches[0][0]
ok(c0[1:4] == ["--bg", "--resume", "s1-full"] and c0[-1] == rb.PROMPT
   and "-p" not in c0, "claude --bg --resume <id> <prompt>, no -p")
ok(os.path.isabs(c0[0]), f"absolute claude binary {c0[0]}")
src = (BIN / "claude-reboot").read_text()
ok("CEILING_MS=\"0\"" not in src and "CEILING_MS=0\"" not in src
   and "PAUSED_FILE" not in src, "no 0 ceiling, never touches paused.json")
rc = rb.carry_on(launch=fake_launch, list_agents=lambda: list(LIVE), wait=2)
ok(len(launches) == 3, "second carry_on launches nothing")
last = json.loads(cs.REBOOT_LAST.read_text())
ok(all(e["carry"]["ok"] for e in last["carry_on"]), "all marked ok")
ok(json.loads(paused.read_text()) == QW, "paused.json still untouched")

print("status / check")
ALL_UP = [dict(b, chat=b["chat"] or {"id": b["opening"], "cwd": b["cwd"]})
          if b["opening"] else dict(b) for b in FAKE_BOARDS[:4]]
rows, missing = rb.check(last, snap2, ALL_UP, LIVE,
                         in_transcript=lambda s, t: False)
ok(missing == [], f"all back: {missing}")
rows, missing = rb.check(last, snap2, FAKE_BOARDS[:1], LIVE[:1],
                         in_transcript=lambda s, t: False)
ok(len(missing) == 5, f"missing reported: {missing}")
rows, missing = rb.check(last, snap2, FAKE_BOARDS, LIVE,
                         in_transcript=lambda s, t: False)
ok(missing == ["window d4c22693 /fr: board up, chat not open"],
   f"a board stuck before its chat opens is reported: {missing}")
rows, missing = rb.check(last, snap2, ALL_UP, [],
                         in_transcript=lambda s, t: True)
ok(missing == [], "finished carry-ons found in the transcript count as back")

print("resolve_claude picks the newest, ~/.local/bin on a tie")
fake = TMP / "fakebin"
(fake / "old").mkdir(parents=True)
(TMP / ".local/share/claude/versions").mkdir(parents=True)
(TMP / ".local/bin").mkdir(parents=True, exist_ok=True)
old = fake / "old" / "claude"
old.write_text("#!/bin/sh\necho '2.1.191 (Claude Code)'\n")
old.chmod(0o755)
new = TMP / ".local/share/claude/versions/2.1.337"
new.write_text("#!/bin/sh\necho '2.1.337 (Claude Code)'\n")
new.chmod(0o755)
(TMP / ".local/bin/claude").symlink_to(new)
saved_path = os.environ["PATH"]
os.environ["PATH"] = f"{fake / 'old'}:/usr/bin:/bin"
pick = cp.resolve_claude()
ok(pick == str(TMP / ".local/bin/claude"), f"picked {pick}")
(TMP / ".local/bin/claude").unlink()
pick = cp.resolve_claude()
ok(pick != str(TMP / ".local/bin/claude"), f"without it: {pick}")
os.environ["PATH"] = saved_path

if agents_json:
    print("\nreal agents (informational):")
    real = json.loads(Path(agents_json).read_text())
    t, sk = rb.carry_on_targets(real, set(),
                                cmdline=rb._cmdline,
                                parent_cmdline=rb._parent_cmdline)
    for line in rb._target_lines(t, sk):
        print(line)

shutil.rmtree(TMP, ignore_errors=True)
print(f"\n{'ALL OK' if not FAILS else str(len(FAILS)) + ' FAILED'}")
sys.exit(1 if FAILS else 0)
