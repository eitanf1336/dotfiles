#!/bin/bash
# agent-ervin watcher (25 Dec 2026, his ask: "I want u both in this chat, ervin the default").
# Prints new messages from his account that are for agent-ervin, reacts with a check-mark, moves the
# cursor, exits. For agent-ervin =
#   - anything in the "Claude Wisp" group that does NOT start with "agent-robots" or "ar" (space, comma
#     or end after it). Those belong to the other chat (agent-robots, wisp-relay.service, dir agent3).
#   - "agent-ervin ..." in My Claude (fallback).
# Skips the chats' own sends ("[agent-...]") and the bot's ("🤖").
# Run only by ervin-relay.service. WATCH_ONCE=1 checks one time, changes nothing.
D=/home/eitan/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db
C=${CURSOR:-$HOME/.local/state/agent-ervin/cursor}
G=120363434438540388@g.us
M=120363410856554324@g.us
L="lower(ltrim(coalesce(content,'')))"
N="replace(replace(replace($L,' ',''),'-',''),'_','')"
ROBOTS="($N like 'agentrobots%' or $N like 'agentcobots%' or $N like 'agent3%' or $L = 'ar' or $L like 'ar %' or $L like 'ar,%' or $L like 'ar' || char(10) || '%')"
OWN="(coalesce(content,'') like '[agent%' or coalesce(content,'') like '🤖%')"
W="is_from_me=1 and ((chat_jid='$G' and not $OWN and not $ROBOTS) or (chat_jid='$M' and $N like 'agentervin%'))"
q(){ sqlite3 -cmd '.timeout 5000' "$@" 2>/dev/null; }
[ -f "$C" ] || date -u "+%Y-%m-%d %H:%M:%S" > "$C"
while true; do
  cur=$(cat "$C")
  new=$(q "file:$D?mode=ro" "select max(datetime(timestamp)) from messages where $W and datetime(timestamp) > '$cur'")
  if [ -n "$new" ]; then
    R="$W and datetime(timestamp) > '$cur' and datetime(timestamp) <= '$new'"
    r=$(q "file:$D?mode=ro" "select '[' || strftime('%H:%M', timestamp, 'localtime') || '] ' || case chat_jid when '$G' then 'Claude Wisp' else 'My Claude' end || ' id=' || id || ': ' || coalesce(content,'') || case when coalesce(media_type,'')<>'' then ' [' || media_type || ': ' || coalesce(filename,'') || ']' else '' end from messages where $R order by datetime(timestamp)")
    if [ -n "$r" ]; then
      echo "$r"
      [ -n "$WATCH_ONCE" ] && exit 0
      q -separator ' ' "file:$D?mode=ro" "select chat_jid, id from messages where $R" | while read -r j i; do
        curl -s -m 10 -X POST http://localhost:8080/api/react -H 'Content-Type: application/json' -d "{\"chat_jid\":\"$j\",\"message_id\":\"$i\",\"emoji\":\"✅\"}" >/dev/null 2>&1
      done
      echo "$new" > "$C"
      exit 0
    fi
  fi
  [ -n "$WATCH_ONCE" ] && exit 0
  sleep 10
done
