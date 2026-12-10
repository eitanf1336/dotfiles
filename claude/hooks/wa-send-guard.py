#!/usr/bin/env python3
"""PreToolUse guard for WhatsApp sends (mcp__whatsapp__send_message / send_file / send_audio_message).

Why: on 10 Dec 2026 the WhatsApp bot sent a TMinus APK meant for "My Claude" to
"The agents alliance", a group with other people in it, by typing the wrong JID.

Rule: sends to his own self-groups (no one but him ever posts there) pass. Any send
to a chat with other people in it, or to a person, is refused ONCE with the chat's
real name, so the sender has to look again. Repeating the exact same call within
3 minutes passes, so intended sends to people still work.
"""
import json, os, sqlite3, sys, time, hashlib

DBS = [os.path.expanduser("~/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db"),
       os.path.expanduser("~/code/whatsapp-mcp/whatsapp-bridge/store/messages.db")]
SELF_IDS = {"193729012973593", "972584498447"}
STATE = os.path.expanduser("~/.cache/wa-send-guard.json")
WINDOW = 180

def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return 0
    tool = data.get("tool_name", "")
    if not tool.startswith("mcp__whatsapp__send_"):
        return 0
    inp = data.get("tool_input") or {}
    rcpt = str(inp.get("recipient", "")).strip()
    if not rcpt:
        return 0
    jid = rcpt if "@" in rcpt else rcpt + "@s.whatsapp.net"
    user = jid.split("@")[0]
    if user in SELF_IDS:
        return 0

    name, others = jid, None
    for db in DBS:
        if not os.path.exists(db):
            continue
        try:
            con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=3)
            row = con.execute("select name from chats where jid=?", (jid,)).fetchone()
            if row and row[0]:
                name = row[0]
            n = con.execute("select count(*) from messages where chat_jid=? and is_from_me=0", (jid,)).fetchone()[0]
            others = n > 0
            con.close()
            break
        except Exception:
            pass

    is_group = jid.endswith("@g.us")
    if is_group and others is False:
        return 0  # one of his own self-groups

    key = hashlib.sha1(json.dumps([tool, inp], sort_keys=True).encode()).hexdigest()
    now = time.time()
    try:
        state = json.load(open(STATE))
    except Exception:
        state = {}
    state = {k: v for k, v in state.items() if now - v < WINDOW}
    if key in state:
        state.pop(key)
        json.dump(state, open(STATE, "w"))
        return 0
    state[key] = now
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    json.dump(state, open(STATE, "w"))

    kind = "a group with OTHER PEOPLE in it" if is_group else "a PERSON"
    what = "a file" if tool.endswith("send_file") else "a message"
    print(f"wa-send-guard: you are about to send {what} to \"{name}\" ({jid}), which is {kind}. "
          f"Check this is the chat Eitan asked for: replies and files for him go to the chat his "
          f"message came from (usually \"My Claude\", 120363410856554324@g.us). If \"{name}\" is "
          f"really right, repeat the exact same call within 3 minutes and it will go through.",
          file=sys.stderr)
    return 2

if __name__ == "__main__":
    sys.exit(main())
