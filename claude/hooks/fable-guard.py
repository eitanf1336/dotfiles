#!/usr/bin/env python3
"""fable-guard: Fable never runs on the eden login.

Eitan, 17 Dec 2026: "make fable not work on eden token". Any chat whose billing login is
eden (the machine login of its config dir, or a /token eden long-lived token) is stopped
while its model is Fable:

  SessionStart       remembers the chat's starting model (and warns if it is Fable)
  UserPromptSubmit   blocks the prompt
  PreToolUse         denies every tool call, and denies Agent calls that ask for model fable

The fix is /model opus (or /token to another login). Other logins are untouched.
Fails open: any error here lets the call through, so a bug never locks a chat.
"""
import hashlib
import json
import os
import sys

BLOCKED_SLOTS = {"eden"}
HOME = os.path.expanduser("~")
ACCOUNTS = os.path.join(HOME, ".claude", "accounts")
# Emails stay out of this public repo: one per line in ~/.config/fable-guard/emails,
# plus whatever the blocked slots' meta.json say.
EMAILS_FILE = os.path.join(HOME, ".config", "fable-guard", "emails")


def blocked_emails():
    out = set()
    try:
        out |= {ln.strip().lower() for ln in open(EMAILS_FILE) if ln.strip()}
    except OSError:
        pass
    for slot in BLOCKED_SLOTS:
        try:
            out.add(json.load(open(os.path.join(ACCOUNTS, slot, "meta.json")))["email"].lower())
        except (OSError, ValueError, KeyError):
            pass
    return out
STATE = os.path.join(HOME, ".cache", "fable-guard")
MSG = ("Fable is switched off on the eden login (Eitan's rule, 17 Dec 2026). "
       "Switch this chat with /model opus, or move it to another login with /token.")


def model_name(m):
    if isinstance(m, dict):
        m = m.get("id") or m.get("model") or m.get("display_name") or ""
    return m if isinstance(m, str) else ""


def is_fable(m):
    return "fable" in model_name(m).lower()


def transcript_model(path):
    """Model of the last assistant message in the transcript (reads only the tail)."""
    try:
        with open(path, "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - 400_000))
            lines = f.read().decode("utf-8", "replace").splitlines()
    except OSError:
        return ""
    for ln in reversed(lines):
        if '"assistant"' not in ln or '"model"' not in ln:
            continue
        try:
            msg = json.loads(ln).get("message") or {}
        except ValueError:
            continue
        m = msg.get("model")
        if isinstance(m, str) and m and m != "<synthetic>":
            return m
    return ""


def session_account(sid):
    """Slot name or email the chat bills, best effort."""
    tok = os.environ.get("CLAUDE_CODE_OAUTH_TOKEN")
    if tok:
        for slot in BLOCKED_SLOTS:
            try:
                saved = json.load(open(os.path.join(ACCOUNTS, ".long-tokens", slot + ".json")))
                if saved.get("token") == tok:
                    return slot
            except (OSError, ValueError):
                pass
    try:
        e = json.load(open(os.path.join(ACCOUNTS, "chat-tokens.json"))).get(sid)
        if e and e.get("account"):
            return e["account"]
    except (OSError, ValueError):
        pass
    cfg = os.environ.get("CLAUDE_CONFIG_DIR")
    cfg_json = os.path.join(cfg, ".claude.json") if cfg else os.path.join(HOME, ".claude.json")
    try:
        return (json.load(open(cfg_json)).get("oauthAccount") or {}).get("emailAddress", "")
    except (OSError, ValueError):
        return ""


def main():
    try:
        p = json.load(sys.stdin)
    except ValueError:
        return
    ev = p.get("hook_event_name", "")
    sid = p.get("session_id", "")
    acct = session_account(sid)
    if acct not in BLOCKED_SLOTS and acct.lower() not in blocked_emails():
        return
    os.makedirs(STATE, exist_ok=True)
    key = hashlib.sha1(sid.encode()).hexdigest()[:16]
    statef = os.path.join(STATE, key)

    model = model_name(p.get("model"))
    if ev == "SessionStart":
        if model:
            with open(statef, "w") as f:
                f.write(model)
        if is_fable(model):
            print(json.dumps({"hookSpecificOutput": {"hookEventName": "SessionStart",
                                                     "additionalContext": MSG}}))
        return

    # The chat's current model: the payload if it says, else what the status line saw
    # last (follows /model within seconds), else the newest reply in the transcript.
    # The transcript alone is wrong right after a /model switch (17 Dec: an Opus chat
    # was blocked because its last reply was still Fable).
    if not model:
        try:
            live = os.path.join(STATE, "live-" + sid)
            tp = p.get("transcript_path") or ""
            if os.path.isfile(live) and (not os.path.isfile(tp)
                                         or os.path.getmtime(live) >= os.path.getmtime(tp) - 5):
                model = open(live).read().strip()
        except OSError:
            model = ""
    if not model and ev == "PreToolUse":
        model = transcript_model(p.get("transcript_path") or "")
    if not model:
        try:
            model = open(statef).read().strip()
        except OSError:
            model = ""

    if ev == "UserPromptSubmit":
        if is_fable(model):
            print(json.dumps({"decision": "block", "reason": MSG}))
        return

    if ev == "PreToolUse":
        ti = p.get("tool_input") or {}
        asks_fable = p.get("tool_name") in ("Agent", "Task") and is_fable(ti.get("model"))
        if is_fable(model) or asks_fable:
            print(json.dumps({"hookSpecificOutput": {
                "hookEventName": "PreToolUse", "permissionDecision": "deny",
                "permissionDecisionReason": MSG}}))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
