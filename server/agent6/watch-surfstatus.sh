#!/bin/bash
# agent6 watcher (9 Dec 2026): his ask, "u will be agent6, connected to Surf Status group. listen there like the other agents do".
# Exits, printing the messages, when Eitan's account writes in the "Surf Status" group (120363426471499182@g.us),
# or a message starting with "agent6" in My Claude (fallback). Skips the chat's own sends ("[agent6]") and every post
# that starts with an emoji (automated feeds). Reacts with a check mark as a read receipt.
D=/home/eitan/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db
C=$HOME/.local/state/agent6/cursor
G=120363426471499182@g.us
W="is_from_me=1 and ((chat_jid='$G' and coalesce(content,'') not like '[agent6]%' and coalesce(unicode(substr(ltrim(coalesce(content,'')),1,1)),0) < 8000 and not (coalesce(content,'')='' and coalesce(media_type,'')='')) or (chat_jid='120363410856554324@g.us' and lower(ltrim(content)) like 'agent6%'))"
[ -f "$C" ] || date -u "+%Y-%m-%d %H:%M:%S" > "$C"
while true; do
  cur=$(cat "$C")
  r=$(sqlite3 "file:$D?mode=ro" "select datetime(timestamp) || ' | ' || case chat_jid when '$G' then 'Surf Status' else 'My Claude' end || ' | ' || coalesce(content,'') || case when coalesce(media_type,'')<>'' then ' [' || media_type || ': ' || coalesce(filename,'') || ']' else '' end from messages where $W and datetime(timestamp) > '$cur' order by datetime(timestamp)" 2>/dev/null)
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
