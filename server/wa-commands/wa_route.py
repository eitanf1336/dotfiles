#!/usr/bin/env python3
"""wa_route: the WhatsApp agent registry and the routing SQL built from it (27 Dec 2026, his ask).

The registry ~/.local/state/wa-agents.json says, per Claude WhatsApp group, which agent chats can be
called there, their shortcuts there, and which one is the default (gets every message with no prefix).
/default and /shortcut (wa-commands.py) edit it; every relay watcher builds its SQL filter from it on
each loop, so a change takes effect within one poll and no script is edited.

Who gets a message from Eitan in group G:
  * agent X if the message STARTS with one of X's names (normalized: lower case, spaces, '-' and '_'
    removed, so "Agent Ervin", "agent-ervin", "agentervin" all count; aliases are SQL LIKE patterns,
    '_' = any one letter) and no other agent of G has a longer name that also matches
    (so "agent-focusrace2" is never agent-focusrace's);
  * agent X if it starts with one of X's shortcuts in G followed by end, space, comma, newline or any
    other non letter/digit (any case), like "ar ..." in Claude Wisp;
  * otherwise the group's default.
A group with "open": true (the family's printer group, 1 Jan 2027) also passes messages of the OTHER people in it;
the relay then writes who sent each one. Everywhere else only Eitan is heard.
Never routed: his own agent posts ("[agent..." or the robot emoji), the five commands, and the group's
"skip" feed rules. "skip_default" rules only stop the no-prefix path (bridge sends in My Claude).

CLI (used by the watchers):
  wa_route.py where <agent> [unit]   the full WHERE clause for that agent's watcher (or its extra "via" unit)
  wa_route.py pred <agent> <jid>     the routing part only (watch-mainchat.py)
  wa_route.py check                  validate the registry, print a summary
  wa_route.py list <jid>             print the /list reply for a group
"""
import json, os, re, subprocess, sys, tempfile

HOME = os.path.expanduser("~")
REG = os.environ.get("WA_AGENTS", os.path.join(HOME, ".local/state/wa-agents.json"))
COMMANDS = ("commands", "list", "default", "shortcut", "add")

C = "coalesce(content,'')"
L = "lower(ltrim(coalesce(content,'')))"
N = f"replace(replace(replace({L},' ',''),'-',''),'_','')"
OWN = f"(ltrim({C}) like '[agent%' or ltrim({C}) like '🤖%')"
# A command is the whole message: "/commands" or "/list" alone, "/default ..." or "/shortcut ..." as one
# short line. So a sentence like "/commands will list all the commands" is NOT one and goes on as before.
_T = "trim(lower(coalesce(content,'')), ' '||char(9)||char(10)||char(13))"
CMD = (f"({_T} in ('/commands','/list','/default','/shortcut','/add') or (({_T} glob '/default *' or "
       f"{_T} glob '/shortcut *' or {_T} glob '/add *') and instr({_T}, char(10))=0 and length({_T}) <= 60))")


def command(text):
    """('list', []) style for a command message, None for anything else. Same rule as CMD."""
    t = (text or "").strip(" \t\n\r").lower()
    if t in ("/commands", "/list", "/default", "/shortcut", "/add"):
        return t[1:], []
    m = re.match(r"/(default|shortcut|add) (.*)", t, re.S)
    if m and "\n" not in t and len(t) <= 60:
        return m.group(1), m.group(2).split()
    return None

# Feed filters a group can list under "skip" / "skip_default" (copied from the old watchers).
RULES = {
    "emoji_first": f"coalesce(unicode(substr(ltrim({C}),1,1)),0) >= 8000",   # store/surf feeds
    "empty_no_media": f"({C}='' and coalesce(media_type,'')='')",
    "alert_icons": f"({C} like '🛰️%' or {C} like '🐦%')",                   # Apeirion alerts
    "x_commands": f"({L} like 'x post%' or {L} like 'x skip%')",              # x-post.service
    "via_bridge": "(timestamp glob '*:[0-9][0-9].[0-9]*')",                   # sent by a tool, not typed
    "notices": f"(ltrim({C}) like '📣%' or ltrim({C}) like '🦊%')",
}

SAFE_ALIAS = re.compile(r"[a-z0-9_]+")
SAFE_SHORT = re.compile(r"[^\W_]{2,12}")   # letters/digits only (Hebrew too), 2 to 12


def norm(s):
    return re.sub(r"[\s\-_]", "", (s or "").lower())


def load(path=REG):
    with open(path, encoding="utf-8") as f:
        reg = json.load(f)
    validate(reg)
    return reg


def save(reg, path=REG):
    validate(reg)
    try:                                    # one step of undo
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f, open(path + ".prev", "w", encoding="utf-8") as g:
                g.write(f.read())
    except OSError:
        pass
    d = os.path.dirname(path)
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".wa-agents.")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(reg, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, path)


def validate(reg):
    agents = reg["agents"]
    for name, a in agents.items():
        for al in [norm(name)] + list(a.get("aliases", [])):
            if not SAFE_ALIAS.fullmatch(al):
                raise ValueError(f"bad alias {al!r} of {name}")
    for jid, g in reg["groups"].items():
        if not re.fullmatch(r"[0-9]+@g\.us", jid):
            raise ValueError(f"bad group {jid!r}")
        if g.get("open", False) not in (True, False):
            raise ValueError(f"open of {jid} must be true or false")
        for r in g.get("skip", []) + g.get("skip_default", []):
            if r not in RULES:
                raise ValueError(f"unknown rule {r} in {jid}")
        for name, m in g["agents"].items():
            if name not in agents:
                raise ValueError(f"{name} in {jid} is not in agents")
            for s in m.get("shortcuts", []):
                if not SAFE_SHORT.fullmatch(s) or s != s.lower():
                    raise ValueError(f"bad shortcut {s!r} of {name}")
        if g.get("default") and g["default"] not in g["agents"]:
            raise ValueError(f"default {g['default']} of {jid} is not one of its agents")


def aliases(reg, name):
    out = [norm(name)]
    for a in reg["agents"][name].get("aliases", []):
        if a not in out:
            out.append(a)
    return out


def extends(a, b):
    """True if alias pattern b is longer than a and a text can start with both."""
    return len(b) > len(a) and all(x == y or "_" in (x, y) for x, y in zip(a, b))


def _like(p):
    return f"{N} like '{p}%'"


def calls(reg, name, jid):
    """SQL: the message explicitly calls agent `name` in group `jid`."""
    g = reg["groups"][jid]
    others = [y for y in g["agents"] if y != name]
    parts = []
    for a in aliases(reg, name):
        longer = [b for y in others for b in aliases(reg, y) if extends(a, b)]
        p = _like(a)
        if longer:
            p = f"({p} and not ({' or '.join(_like(b) for b in longer)}))"
        parts.append(p)
    for s in g["agents"][name].get("shortcuts", []):
        parts.append(f"({L} = '{s}' or {L} glob '{s}[^0-9a-z]*')")
    return "(" + " or ".join(parts) + ")" if parts else "(0)"


def route(reg, name, jid):
    """SQL: agent `name` gets this message of group `jid` (explicit call, or default and nobody called)."""
    g = reg["groups"][jid]
    c = calls(reg, name, jid)
    if g.get("default") != name:
        return c
    conds = [f"not {calls(reg, y, jid)}" for y in g["agents"] if y != name]
    conds += [f"not {RULES[r]}" for r in g.get("skip_default", [])]
    return f"({c} or ({' and '.join(conds) if conds else '1'}))"


def where(reg, name, via=None):
    """via: a membership marked "via": "<unit>" is served by that extra relay unit (wa-add-agent makes one
    when an agent on an old one-group relay joins another group), never by the agent's own relay."""
    if name not in reg["agents"]:
        raise KeyError(name)
    per, any_open = [], False
    for jid, g in reg["groups"].items():
        if name not in g["agents"] or g["agents"][name].get("via") != via:
            continue
        any_open = any_open or g.get("open") is True
        sk = "".join(f" and not {RULES[r]}" for r in g.get("skip", []))
        per.append((g.get("open") is True, f"(chat_jid='{jid}'{sk} and {route(reg, name, jid)})"))
    if not per:
        return "(0)"
    if any_open:
        per = [p if o else f"(is_from_me=1 and {p})" for o, p in per]
        return f"(not {OWN} and not {CMD} and ({' or '.join(per)}))"
    per = [p for _, p in per]
    return f"(is_from_me=1 and not {OWN} and not {CMD} and ({' or '.join(per)}))"


def pred(reg, name, jid):
    """Routing part only (no is_from_me / own-post checks): used by watch-mainchat.py."""
    g = reg["groups"][jid]
    sk = "".join(f" and not {RULES[r]}" for r in g.get("skip", []))
    if name not in g["agents"]:
        return "(0)"
    return f"(not {CMD}{sk} and {route(reg, name, jid)})"


# ---------- helpers for the commands ----------

def find_agent(reg, jid, text):
    """Agent of group jid named by text (full name, name without 'agent', alias or shortcut)."""
    g = reg["groups"][jid]
    t = norm(text)
    if not t:
        return None
    for name, m in g["agents"].items():
        if t == norm(name) or t in m.get("shortcuts", []):
            return name
    for name in g["agents"]:
        if norm(name).startswith("agent") and t == norm(name)[5:]:
            return name
        for a in aliases(reg, name):
            if len(a) == len(t) and all(x == y or x == "_" for x, y in zip(a, t)):
                return name
    return None


def unit_active(unit):
    try:
        r = subprocess.run(["systemctl", "--user", "is-active", unit], capture_output=True, text=True, timeout=5)
        return r.stdout.strip() == "active"
    except Exception:
        return True


def list_text(reg, jid):
    g = reg["groups"][jid]
    lines = [f"🤖 Agents in {g.get('name', jid)}:"]
    for i, (name, m) in enumerate(g["agents"].items(), 1):
        a = reg["agents"][name]
        bits = [name]
        if g.get("default") == name:
            bits.append("DEFAULT")
        sc = m.get("shortcuts", [])
        if sc:
            bits.append("shortcut " + ", ".join(f'"{s}"' for s in sc))
        bits.append(a.get("where", "?"))
        unit = m.get("via") or a.get("unit")
        if unit and not unit_active(unit):
            bits.append("relay OFF")
        lines.append(f"{i}. " + " | ".join(bits))
    lines.append("")
    lines.append("No prefix = the default. Others: start with the name or shortcut.")
    return "\n".join(lines)


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    reg = load()
    cmd = argv[0]
    if cmd == "where":
        print(where(reg, argv[1], argv[2] if len(argv) > 2 else None))
    elif cmd == "pred":
        print(pred(reg, argv[1], argv[2]))
    elif cmd == "list":
        print(list_text(reg, argv[1]))
    elif cmd == "check":
        for jid, g in reg["groups"].items():
            print(f"{g.get('name', jid)}: default {g.get('default')}, agents " +
                  ", ".join(n + ("(" + "/".join(m.get("shortcuts", [])) + ")" if m.get("shortcuts") else "")
                            for n, m in g["agents"].items()))
        for n in reg["agents"]:
            where(reg, n)
        print("ok")
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
