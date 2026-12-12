#!/bin/bash
# Cotube relay (12 Dec 2026). Unit: cotube-relay.service, on the SERVER.
# Why: the AI Breakthroughs Daily chat (agent2) kept forgetting to re-arm watch2.sh, then went quiet, so his
# Cotube messages went nowhere. This unit runs watch-cotube.sh forever and delivers each batch into that chat,
# which lives on THIS server:
#   - session live (has a pid in `claude agents --json`): paste it in through `claude attach` (inject.py);
#   - session retired: `claude --bg --resume <full id> "<batch>"` from ~ (never headless -p).
# Delivered = a unique token shows up in the chat's transcript. Retry every 30 s; after 3 failures one short
# note goes to the Cotube group. A batch waits in relay-pending until delivered, so a restart never loses it.
# A resume of a session that is still running starts a COPY with a new id (that is what happened 12 Dec
# 19:36: 18ed73ee -> 627562e0). The relay follows such copies by finding the token, and remembers the
# current id in relay-session. To point it at another chat by hand: change S (and T) below and restart.
#   relay-cotube.sh --say "text"   delivers one line to the chat the same way, then exits.
S=627562e0-0098-412f-af92-036f8dd7c424
T=/home/eitan/.claude/projects/-home-eitan/627562e0-0098-412f-af92-036f8dd7c424.jsonl
G=120363414400879304@g.us
DIR=$HOME/.local/state/agent2
P=$(dirname "$T")
CUR=$DIR/relay-session
PEND=$DIR/relay-pending
cd "$DIR" || exit 1
log(){ echo "$(date '+%F %T') $*"; }

load(){ SN=$S; TN=$T; [ -f "$CUR" ] && { read -r top s t < "$CUR"; [ "$top" = "$S" ] && { SN=$s; TN=$t; }; }; }
save(){ echo "$S $SN $TN" > "$CUR"; }
seen(){ grep -qF -e "\"content\":\"[Cotube relay $2]" -e "\"text\":\"[Cotube relay $2]" "$1" 2>/dev/null; }
live_id(){ claude agents --json 2>/dev/null | python3 -c '
import json, sys
for a in json.load(sys.stdin):
    if a.get("sessionId") == sys.argv[1] and a.get("pid"):
        print(a.get("id") or sys.argv[1][:8]); break' "$SN"; }

# deliver_once FILE TOKEN: one attempt, 0 when the token is in the chat's transcript.
deliver_once(){
  load
  local id mode i f
  id=$(live_id)
  if [ -n "$id" ]; then
    mode="inject into $id"; timeout 60 python3 "$DIR/inject.py" "$id" "$1" >/dev/null 2>&1
  else
    mode="resume of $SN"; (cd ~ && timeout 90 claude --bg --resume "$SN" "$(cat "$1")") >> "$DIR/relay-resume.log" 2>&1
  fi
  for i in $(seq 12); do
    seen "$TN" "$2" && { log "delivered $2 ($mode)"; return 0; }
    for f in $(ls -t "$P"/*.jsonl 2>/dev/null | head -15); do
      if seen "$f" "$2"; then
        SN=$(basename "$f" .jsonl); TN=$f; save
        log "delivered $2 ($mode), the chat is now session $SN"; return 0
      fi
    done
    sleep 5
  done
  log "no sign of $2 after $mode"; return 1
}

# deliver FILE: retry until delivered, note in the group after 3 failures (once).
deliver(){
  local tok tries=0 told=0
  tok=$(head -1 "$1" | sed -n 's/^\[Cotube relay \([^]]*\)\].*/\1/p')
  until deliver_once "$1" "$tok"; do
    tries=$((tries+1)); log "delivery of $tok failed (try $tries), retrying in 30 s"
    if [ $tries -ge 3 ] && [ $told -eq 0 ]; then
      curl -s -m 10 -X POST http://localhost:8080/api/send -H 'Content-Type: application/json' \
        -d "{\"recipient\":\"$G\",\"message\":\"[agent2] Got your message, but the AI Breakthroughs Daily chat is not answering right now. The relay keeps retrying every 30 seconds and it gets there the moment the chat is back.\"}" >/dev/null 2>&1
      told=1
    fi
    sleep 30
  done
}

newtok(){ echo "cot-$(date +%s%N | tail -c 9)"; }

if [ "$1" = "--say" ]; then
  f=$(mktemp); printf '[Cotube relay %s] %s\n' "$(newtok)" "$2" > "$f"; deliver "$f"; rm -f "$f"; exit 0
fi

while true; do
  if [ ! -s "$PEND" ]; then
    out=$(./watch-cotube.sh)
    [ -z "$out" ] && { sleep 5; continue; }
    printf '[Cotube relay %s] New WhatsApp message(s) from Eitan in the Cotube group, for you (agent2). Reply to him IN THE GROUP with ~/bin/cotube-send -t "[agent2] ...". They already got a check-mark reaction. The server unit cotube-relay.service delivers his Cotube messages to you permanently, so do NOT run watch2.sh yourself any more.\n\n%s\n' "$(newtok)" "$out" > "$PEND.tmp" && mv "$PEND.tmp" "$PEND"
  fi
  deliver "$PEND"
  rm -f "$PEND"
done
