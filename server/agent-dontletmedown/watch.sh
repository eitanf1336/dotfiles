#!/bin/bash
# agent-dontletmedown watcher (28 Dec 2026), copy of agent-ervin/watch.sh. Prints new messages of Eitan's that are for
# agent-dontletmedown, reacts with a check-mark, moves the cursor, exits. Who gets what comes only from the registry
# ~/.local/state/wa-agents.json through wa_route.py, re-read whenever it changes (/default and /shortcut just work).
# The W below is the fallback if the registry cannot be read. WATCH_ONCE=1 checks one time, changes nothing.
D=/home/eitan/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db
C=${CURSOR:-$HOME/.local/state/agent-dontletmedown/cursor}
G=120363434930390611@g.us
L="lower(ltrim(coalesce(content,'')))"
N="replace(replace(replace($L,' ',''),'-',''),'_','')"
W="(is_from_me=1 and chat_jid='$G' and ($N like 'agentdontletmedown%' or $L = 'a3' or $L glob 'a3[^0-9a-z]*'))"
RM=
route(){ local m w; m=$(stat -c %y "$HOME/.local/state/wa-agents.json" 2>/dev/null); [ -n "$m" ] && [ "$m" = "$RM" ] && return
  w=$(python3 "$HOME/.local/state/wa-commands/wa_route.py" where agent-dontletmedown 2>/dev/null) && [ -n "$w" ] && { W=$w; RM=$m; }; }
q(){ sqlite3 -cmd '.timeout 5000' "$@" 2>/dev/null; }
[ -f "$C" ] || date -u "+%Y-%m-%d %H:%M:%S" > "$C"
while true; do
  route
  cur=$(cat "$C")
  new=$(q "file:$D?mode=ro" "select max(datetime(timestamp)) from messages where $W and datetime(timestamp) > '$cur'")
  if [ -n "$new" ]; then
    R="$W and datetime(timestamp) > '$cur' and datetime(timestamp) <= '$new'"
    r=$(q "file:$D?mode=ro" "select '[' || strftime('%H:%M', timestamp, 'localtime') || '] ' || case chat_jid when '$G' then 'FocusRace' else chat_jid end || ' id=' || id || ': ' || coalesce(content,'') || case when coalesce(media_type,'')<>'' then ' [' || media_type || ': ' || coalesce(filename,'') || ']' else '' end from messages where $R order by datetime(timestamp)")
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
