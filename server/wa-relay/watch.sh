#!/bin/bash
# wa-relay watcher: watch.sh <agent dir>. Waits for new messages of Eitan's (in an "open" group: of everyone) that the registry routes to this agent,
# prints them (each line says its group), reacts with a check-mark, writes cursor.next and relay-groups, exits.
# relay.sh moves cursor.next to cursor once the batch is on disk. Who gets what comes only from wa-agents.json through
# wa_route.py, re-read whenever it changes, so /default, /shortcut and wa-add-agent need no restart.
# When the routing changes, messages older than the change still follow the OLD rules (where.last), so being added to
# a group or made its default never replays old messages. WATCH_ONCE=1 checks one time and changes nothing.
HERE=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
DIR=$1; cd "$DIR" || exit 1
set -a; . ./conf; set +a
D=${WA_DB:-$HOME/code/claude-stuff/whatsapp-mcp/whatsapp-bridge/store/messages.db}
REG=${WA_AGENTS:-$HOME/.local/state/wa-agents.json}
BRIDGE=${WA_BRIDGE:-http://localhost:8080}
q(){ sqlite3 -cmd '.timeout 5000' "$@" 2>/dev/null; }
now(){ date -u "+%Y-%m-%d %H:%M:%S"; }
[ -f cursor ] || now > cursor
W=$(cat where.last 2>/dev/null); LAB="chat_jid"; BODY="coalesce(content,'')"; RM=; UPTO=; NEWW=
route(){ local m w
  m=$(stat -c %y "$REG" 2>/dev/null); [ -n "$m" ] || return; [ "$m" = "$RM" ] && return
  w=$(python3 "$HERE/relay_info.py" where "$DIR") && [ -n "$w" ] || return
  LAB=$(python3 "$HERE/relay_info.py" label "$DIR"); BODY=$(python3 "$HERE/relay_info.py" body "$DIR"); RM=$m
  if [ -z "$W" ] || [ "$w" = "$W" ]; then W=$w; [ -n "$WATCH_ONCE" ] || echo "$w" > where.last
  else NEWW=$w; UPTO=$(date -u -d "$m" "+%Y-%m-%d %H:%M:%S"); fi; }
while true; do
  route
  [ -n "$W" ] || { sleep 10; continue; }
  cur=$(cat cursor)
  T="datetime(timestamp) > '$cur'"; [ -n "$NEWW" ] && T="$T and datetime(timestamp) <= '$UPTO'"
  new=$(q "file:$D?mode=ro" "select max(datetime(timestamp)) from messages where $W and $T")
  if [ -n "$new" ]; then
    R="$W and datetime(timestamp) > '$cur' and datetime(timestamp) <= '$new'"
    r=$(q "file:$D?mode=ro" "select '[' || strftime('%H:%M', timestamp, 'localtime') || '] ' || $LAB || ' id=' || id || ': ' || $BODY || case when coalesce(media_type,'')<>'' then ' [' || media_type || ': ' || coalesce(filename,'') || ']' else '' end from messages where $R order by datetime(timestamp)")
    if [ -n "$r" ]; then
      echo "$r"
      [ -n "$WATCH_ONCE" ] && exit 0
      q "file:$D?mode=ro" "select distinct chat_jid from messages where $R" > relay-groups
      q -separator ' ' "file:$D?mode=ro" "select chat_jid, id from messages where $R" | while read -r j i; do
        curl -s -m 10 -X POST "$BRIDGE/api/react" -H 'Content-Type: application/json' -d "{\"chat_jid\":\"$j\",\"message_id\":\"$i\",\"emoji\":\"✅\"}" >/dev/null 2>&1
      done
      echo "$new" > cursor.next
      exit 0
    fi
  elif [ -n "$NEWW" ]; then      # nothing left under the old rules: switch to the new ones from the change on
    W=$NEWW; NEWW=
    [ -n "$WATCH_ONCE" ] || { [[ "$UPTO" > "$cur" ]] && echo "$UPTO" > cursor; echo "$W" > where.last; }
    [ -n "$WATCH_ONCE" ] || continue
  fi
  [ -n "$WATCH_ONCE" ] && exit 0
  sleep 10
done
