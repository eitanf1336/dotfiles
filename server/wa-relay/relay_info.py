#!/usr/bin/env python3
"""relay_info: what a wa-relay needs from the registry. Used by watch.sh and relay.sh only.
  relay_info.py where <agent dir>              the SQL filter (only the groups this unit serves)
  relay_info.py label <agent dir>              SQL expression naming the group of a message
  relay_info.py preamble <agent dir> <token>   batch on stdin -> the text that is typed into the chat"""
import os, shlex, sys


def conf(d):
    out = {}
    with open(os.path.join(d, "conf"), encoding="utf-8") as f:
        for tok in shlex.split(f.read(), comments=True):
            k, _, v = tok.partition("=")
            out[k] = v
    return out


def main(cmd, d, tok=""):
    c = conf(d)
    if c.get("WA_AGENTS"):
        os.environ["WA_AGENTS"] = c["WA_AGENTS"]
    sys.path.insert(0, os.path.expanduser("~/.local/state/wa-commands"))
    import wa_route
    reg, me = wa_route.load(), c["NAME"]
    via = c["UNIT"] if c.get("VIA") == "1" else None
    if cmd == "where":
        print(wa_route.where(reg, me, via) if me in reg["agents"] else "(0)")
        return
    mine = {j: g for j, g in reg["groups"].items() if me in g["agents"] and g["agents"][me].get("via") == via}
    if cmd == "label":
        cases = "".join(" when '%s' then '%s (%s)'" % (j, g.get("name", j).replace("'", "''"), j)
                        for j, g in mine.items())
        print(f"(case chat_jid{cases} else chat_jid end)" if cases else "chat_jid")
        return
    where = []
    for j, g in mine.items():
        names = " or ".join(f'"{x}"' for x in [me] + g["agents"][me].get("shortcuts", []))
        if g.get("default") == me:
            what = "you are the default, you get every message that does not call another agent by name"
        else:
            what = f"you get ONLY messages that start with {names}, the rest goes to {g.get('default')}"
        where.append(f'- "{g.get("name", j)}" ({j}): {what}')
    api = c.get("WA_BRIDGE") or "http://localhost:8080"
    tool = "" if c.get("WA_BRIDGE") else "the WhatsApp send_message tool, or "
    print(f"""[{c['TAG']} {tok}] New WhatsApp message(s) from Eitan, for you. Your name in WhatsApp is {me}. Your groups:
{chr(10).join(where)}
Reply to him IN THE GROUP THE MESSAGE CAME FROM (its jid is on the message line) with {tool}POST {{"recipient":"<group jid>","message":"..."}} to {api}/api/send, and start every message with [{me}]. Keep it phone-short. He already got a check-mark. Answer within a minute, even if only "on it", and run anything long in the background so you stay free. Do not run any watcher yourself, this relay listens permanently. Media: POST {{"message_id":"<id>","chat_jid":"<group jid>"}} to {api}/api/download.

{sys.stdin.read().rstrip()}""")


if __name__ == "__main__":
    main(*sys.argv[1:])
