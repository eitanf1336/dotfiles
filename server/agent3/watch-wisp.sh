#!/bin/bash
# agent3 watcher v2 (3 Dec 2026): his ask, "move to the new group, every message there reaches you".
# Exits, printing the messages, when Eitan's own account writes ANY message in the "Claude Wisp" group
# (120363434438540388@g.us), or a message starting with "agent3" in My Claude (fallback).
# Renamed 17 Dec 2026: agent3 -> agent-cobots (old number still matches; skips "[agent-cobots]" too).
# Changed 25 Dec 2026 (his ask: "I want u both in this chat, ervin the default"): this chat is now
# agent-robots and gets ONLY group messages that start with "agent-robots" or "ar" (space, comma or end
# after it; old names agent-cobots/agent3 still match). Everything else in the group goes to agent-ervin
# (ervin-relay.service, dir agent-ervin). In My Claude: "agent-robots ..." (and the old names).
# Skips my own sends ("[agent3]...") and the Kit bot's ("🤖..."). Reacts ✅ to each one as a read receipt.
D=/home/eitan/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db
C=$HOME/.local/state/agent3/cursor
L="lower(ltrim(coalesce(content,'')))"
N="replace(replace(replace($L,' ',''),'-',''),'_','')"
NAMED="($N like 'agentrobots%' or $N like 'agentcobots%' or $N like 'agent3%')"
ROBOTS="($NAMED or $L = 'ar' or $L like 'ar %' or $L like 'ar,%' or $L like 'ar' || char(10) || '%')"
OWN="(coalesce(content,'') like '[agent%' or coalesce(content,'') like '🤖%')"
W="is_from_me=1 and ((chat_jid='120363434438540388@g.us' and not $OWN and $ROBOTS) or (chat_jid='120363410856554324@g.us' and $NAMED))"
[ -f "$C" ] || date -u "+%Y-%m-%d %H:%M:%S" > "$C"
while true; do
  cur=$(cat "$C")
  r=$(sqlite3 "file:$D?mode=ro" "select datetime(timestamp) || ' | ' || case chat_jid when '120363434438540388@g.us' then 'Claude Wisp' else 'My Claude' end || ' | ' || coalesce(content,'') || case when coalesce(media_type,'')<>'' then ' [' || media_type || ': ' || coalesce(filename,'') || ']' else '' end from messages where $W and datetime(timestamp) > '$cur' order by datetime(timestamp)" 2>/dev/null)
  if [ -n "$r" ]; then
    sqlite3 -separator ' ' "file:$D?mode=ro" "select chat_jid, id from messages where $W and datetime(timestamp) > '$cur'" 2>/dev/null | while read -r j i; do
      curl -s -m 10 -X POST http://localhost:8080/api/react -H 'Content-Type: application/json' \
        -d "{\"chat_jid\":\"$j\",\"message_id\":\"$i\",\"emoji\":\"✅\"}" >/dev/null 2>&1
    done
    sqlite3 "file:$D?mode=ro" "select max(datetime(timestamp)) from messages where $W" > "$C"
    echo "MESSAGE(S) FROM EITAN'S ACCOUNT:"; echo "$r"; exit 0
  fi
  sleep 20
done
