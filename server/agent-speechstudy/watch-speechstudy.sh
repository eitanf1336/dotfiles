#!/bin/bash
# speech study watcher (28 Dec 2026). His ask: "move this chat to the server and track the group Technion Claude in the whatsapp.
# like the other agents ... track it for 3 days, then disconnect. it will be a chat with moving agents."
# Exits, printing the messages, when Eitan's account writes in "Technion Claude" (120363415162101267@g.us).
# Skips the chat's own sends (start with the robot emoji or "[speech-study]") and posts starting with any emoji. Reacts with a check mark.
D=/home/eitan/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db
C=$HOME/.local/state/agent-speechstudy/cursor
G=120363415162101267@g.us
W="is_from_me=1 and chat_jid='$G' and coalesce(content,'') not like '[speech-study]%' and coalesce(unicode(substr(ltrim(coalesce(content,'')),1,1)),0) < 8000 and not (coalesce(content,'')='' and coalesce(media_type,'')='')"
[ -f "$C" ] || date -u "+%Y-%m-%d %H:%M:%S" > "$C"
while true; do
  cur=$(cat "$C")
  r=$(sqlite3 "file:$D?mode=ro" "select datetime(timestamp) || ' | ' || coalesce(content,'') || case when coalesce(media_type,'')<>'' then ' [' || media_type || ': ' || coalesce(filename,'') || ']' else '' end from messages where $W and datetime(timestamp) > '$cur' order by datetime(timestamp)" 2>/dev/null)
  if [ -n "$r" ]; then
    sqlite3 -separator ' ' "file:$D?mode=ro" "select chat_jid, id from messages where $W and datetime(timestamp) > '$cur'" 2>/dev/null | while read -r j i; do
      curl -s -m 10 -X POST http://localhost:8080/api/react -H 'Content-Type: application/json' \
        -d "{\"chat_jid\":\"$j\",\"message_id\":\"$i\",\"emoji\":\"✅\"}" >/dev/null 2>&1
    done
    sqlite3 "file:$D?mode=ro" "select max(datetime(timestamp)) from messages where $W" > "$C"
    echo "MESSAGE(S) FROM EITAN IN TECHNION CLAUDE:"; echo "$r"; exit 0
  fi
  sleep 3
done
