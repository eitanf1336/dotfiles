#!/bin/bash
# agent-ervin relay (25 Dec 2026, his ask), from the agent-movie relay, for a chat that runs on the LAPTOP.
# Unit: ervin-relay.service on the SERVER. Everything he writes in the "Claude Wisp" group goes into the
# Ervin build chat (b5e78ef8, was 6ebac724 until it was restarted in the background on 25 Dec 2026), except messages that start with "agent-robots" or "ar", which belong to
# the other chat (agent-robots, wisp-relay.service, dir agent3). "agent-ervin ..." in My Claude also lands here.
# Live background chat = inject.py, retired = claude --bg --resume, both over ssh. A chat that is open in a
# terminal window (kind interactive) cannot be typed into: the message waits until it runs in the background.
# Follows resume copies by token. Laptop asleep = delayed, not lost (relay-pending survives restarts).
#   relay.sh --say "text"   delivers one line to the chat the same way, then exits.
S=b5e78ef8-3321-44b1-abab-468ea5491a2f
P=/home/eitan/.claude/projects/-home-eitan-code-MyProjects-Ervin
CWD=/home/eitan/code/MyProjects/Ervin
DIR=$HOME/.local/state/agent-ervin
CUR=$DIR/relay-session
PEND=$DIR/relay-pending
cd "$DIR" || exit 1
log(){ echo "$(date '+%F %T') $*"; }

SN=$S; [ -f "$CUR" ] && { read -r top s < "$CUR"; [ "$top" = "$S" ] && [ -n "$s" ] && SN=$s; }

# Runs on the laptop. Args: session, token, projects dir, cwd. Message on stdin. Prints the session that has it.
REMOTE='
s=$1; tok="[ervin relay $2]"; p=$3; cwd=$4
export PATH=$HOME/.local/bin:$HOME/bin:/usr/local/bin:$PATH
f=$(mktemp); trap "rm -f $f" EXIT; cat > "$f"
find_it(){ for j in "$p/$s.jsonl" $(ls -t "$p"/*.jsonl 2>/dev/null | head -8); do
  tail -c 8000000 "$j" 2>/dev/null | grep -qaF -e "$tok" && { basename "$j" .jsonl; return 0; }; done; return 1; }
find_it && exit 0
info=$(claude agents --json 2>/dev/null | python3 -c "
import json, sys
for a in json.load(sys.stdin):
    if a.get(\"sessionId\") == sys.argv[1] and a.get(\"pid\"):
        print(a.get(\"kind\") or \"?\", a.get(\"id\") or sys.argv[1][:8]); break" "$s")
kind=${info%% *}; id=${info#* }
if [ -n "$info" ] && [ "$kind" != background ]; then exit 3   # open in a terminal window: cannot type into it
elif [ -n "$info" ]; then timeout 60 python3 ~/.local/state/agent3/inject.py "$id" "$f" >/dev/null 2>&1
else (cd "$cwd" && timeout 90 claude --bg --resume "$s" "$(cat "$f")") >/dev/null 2>&1 </dev/null; fi
for i in $(seq 12); do find_it && exit 0; sleep 5; done
exit 1'

deliver_once(){  # FILE TOKEN
  local got
  got=$(timeout 240 ssh -o ConnectTimeout=10 -o BatchMode=yes laptop \
        "bash -c $(printf %q "$REMOTE") _ $SN $2 $P $CWD" < "$1") || return 1
  [ -n "$got" ] || return 1
  [ "$got" != "$SN" ] && { SN=$got; echo "$S $SN" > "$CUR"; log "the chat is now session $SN"; }
  log "delivered $2 to $SN"
}

deliver(){
  local tok tries=0
  tok=$(head -1 "$1" | sed -n 's/^\[ervin relay \([^]]*\)\].*/\1/p')
  until deliver_once "$1" "$tok"; do
    tries=$((tries+1)); log "delivery of $tok failed (try $tries), retrying in 30 s"
    [ $tries -eq 3 ] && curl -s -m 10 -X POST http://localhost:8080/api/send -H 'Content-Type: application/json' -d '{"recipient":"120363434438540388@g.us","message":"[agent-ervin] Got it, but the Ervin chat is not reachable right now (laptop asleep, or the chat is open in a terminal window and not in the background). It gets your message the moment it is reachable."}' >/dev/null 2>&1
    sleep 30
  done
}

newtok(){ echo "ev-$(date +%s%N | tail -c 9)"; }

if [ "$1" = "--say" ]; then
  f=$(mktemp); printf '[ervin relay %s] %s\n' "$(newtok)" "$2" > "$f"; deliver "$f"; rm -f "$f"; exit 0
fi

while true; do
  if [ ! -s "$PEND" ]; then
    out=$(./watch.sh)
    [ -z "$out" ] && { sleep 5; continue; }
    printf '[ervin relay %s] New WhatsApp message(s) from Eitan in the "Claude Wisp" group, for you. Your name there is agent-ervin: since 25 Dec 2026 everything he writes in that group reaches you, except messages that start with "agent-robots" or "ar", which go to the other robots chat. Reply to him IN THE GROUP (120363434438540388@g.us) with the WhatsApp send_message tool, and start every message with [agent-ervin]. He already got a check-mark. Do not run any watcher yourself, this relay listens permanently. Media: ssh server, then POST {"message_id":"<id>","chat_jid":"<the chat jid>"} to http://localhost:8080/api/download.\n\n%s\n' "$(newtok)" "$out" > "$PEND.tmp" && mv "$PEND.tmp" "$PEND"
  fi
  deliver "$PEND"
  rm -f "$PEND"
done
