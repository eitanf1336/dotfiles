#!/bin/bash
# Cotube watcher for cotube-relay.service (12 Dec 2026). Same rules as watch2.sh, but its own cursor
# (cursor-relay), so it never races a chat that still runs watch2.sh. Read only on the DB.
# Exits, printing the message(s), when Eitan's own account writes:
#   - ANYTHING in the Cotube group, except lines starting with "[agent2]" or the robot emoji (the chat's
#     own sends through his account; cotube-send prefixes the robot);
#   - or a message starting with "agent2" / "agent 2" in the My Claude group (fallback).
# Receipt: a check-mark REACTION on each message, like watch2.sh (his ask, 28 Nov).
# NO_REACT=1 skips the reactions and the cursor update (for tests).
D=/home/eitan/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db
C=${C:-$HOME/.local/state/agent2/cursor-relay}
CT=120363414400879304@g.us
MC=120363410856554324@g.us
[ -f "$C" ] || date -u "+%Y-%m-%d %H:%M:%S" > "$C"
W="is_from_me=1 and ((chat_jid='$CT' and ltrim(coalesce(content,'')) not like '[agent2]%' and ltrim(coalesce(content,'')) not like '🤖%') or (chat_jid='$MC' and (lower(ltrim(content)) like 'agent2%' or lower(ltrim(content)) like 'agent 2%')))"
while true; do
  cur=$(cat "$C")
  r=$(sqlite3 "file:$D?mode=ro" "select datetime(timestamp) || ' | ' || case chat_jid when '$CT' then 'Cotube' else 'My Claude' end || ' | ' || case when coalesce(media_type,'')<>'' then '[' || media_type || ' id=' || id || '] ' else '' end || coalesce(content,'') from messages where $W and datetime(timestamp) > '$cur' order by datetime(timestamp)" 2>/dev/null)
  if [ -n "$r" ]; then
    if [ -z "$NO_REACT" ]; then
      sqlite3 -separator ' ' "file:$D?mode=ro" "select chat_jid, id from messages where $W and datetime(timestamp) > '$cur'" 2>/dev/null | while read -r j i; do
        curl -s -m 10 -X POST http://localhost:8080/api/react -H 'Content-Type: application/json' \
          -d "{\"chat_jid\":\"$j\",\"message_id\":\"$i\",\"emoji\":\"✅\"}" >/dev/null 2>&1
      done
      sqlite3 "file:$D?mode=ro" "select max(datetime(timestamp)) from messages where $W" > "$C"
    fi
    echo "MESSAGE(S) FROM EITAN'S ACCOUNT (times UTC):"; echo "$r"; exit 0
  fi
  sleep 20
done
