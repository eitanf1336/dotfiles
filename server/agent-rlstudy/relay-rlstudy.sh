#!/bin/bash
# RL study relay (21 Dec 2026), copy of relay-focusrace.sh. Unit: rlstudy-relay.service, on the SERVER.
# Every message of his in the "Technion Claude" WhatsApp group goes into the RL study chat 0fc374d9 (moved to the server
# with chat-move, runs in tmux chat-0fc374d9). TEMPORARY: he asked for 3 days. At END it tells the group, disables
# its own unit and exits 0 (Restart=on-failure keeps it down). The group is later reused by other agents.
S=0fc374d9-0b99-4ebe-b0b1-f416c84efce9
T=/home/eitan/.claude/projects/-home-eitan-code-Technion/0fc374d9-0b99-4ebe-b0b1-f416c84efce9.jsonl
G=120363415162101267@g.us
END=1798132538
TM=chat-0fc374d9
DIR=$HOME/.local/state/agent-rlstudy
P=$(dirname "$T")
CUR=$DIR/relay-session
PEND=$DIR/relay-pending
cd "$DIR" || exit 1
log(){ echo "$(date '+%F %T') $*"; }
send(){ curl -s -m 10 -X POST http://localhost:8080/api/send -H 'Content-Type: application/json' \
  -d "$(python3 -c 'import json,sys;print(json.dumps({"recipient":sys.argv[1],"message":sys.argv[2]}))' "$G" "$1")" >/dev/null 2>&1; }

load(){ SN=$S; TN=$T; [ -f "$CUR" ] && { read -r top s t < "$CUR"; [ "$top" = "$S" ] && { SN=$s; TN=$t; }; }; }
save(){ echo "$S $SN $TN" > "$CUR"; }
seen(){ grep -qF -e "[RL study relay $2]" "$1" 2>/dev/null; }
live_id(){ claude agents --json 2>/dev/null | python3 -c '
import json, sys
for a in json.load(sys.stdin):
    if a.get("sessionId") == sys.argv[1] and a.get("pid"):
        print(a.get("id") or sys.argv[1][:8]); break' "$SN"; }

deliver_once(){
  load
  local id mode i f
  seen "$TN" "$2" && { log "delivered $2 (already in the chat)"; return 0; }
  if tmux has-session -t "$TM" 2>/dev/null; then
    mode="tmux paste into $TM"
    tmux load-buffer -b rlrelay "$1" && tmux paste-buffer -p -d -b rlrelay -t "$TM" && sleep 1 && tmux send-keys -t "$TM" Enter
  elif id=$(live_id) && [ -n "$id" ]; then
    mode="inject into $id"; timeout 60 python3 "$HOME/.local/state/agent2/inject.py" "$id" "$1" >/dev/null 2>&1
  else
    mode="resume of $SN"; (cd ~/code/Technion && timeout 90 claude --bg --resume "$SN" "$(cat "$1")") >> "$DIR/relay-resume.log" 2>&1
  fi
  for i in $(seq 12); do
    seen "$TN" "$2" && { log "delivered $2 ($mode)"; return 0; }
    for f in $(ls -t "$P"/*.jsonl 2>/dev/null | head -15); do
      if seen "$f" "$2"; then SN=$(basename "$f" .jsonl); TN=$f; save; log "delivered $2 ($mode), chat is now $SN"; return 0; fi
    done
    sleep 5
  done
  log "no sign of $2 after $mode"; return 1
}

deliver(){
  local tok tries=0 told=0
  tok=$(head -1 "$1" | sed -n 's/^\[RL study relay \([^]]*\)\].*/\1/p')
  until deliver_once "$1" "$tok"; do
    tries=$((tries+1)); log "delivery of $tok failed (try $tries), retrying in 30 s"
    if [ $tries -ge 3 ] && [ $told -eq 0 ]; then
      send "[rl-study] Got it, but the RL study chat is not taking messages right now. It will be delivered as soon as it is back."; told=1
    fi
    sleep 30
  done
}

newtok(){ echo "rl-$(date +%s%N | tail -c 9)"; }

if [ "${1:-}" = "--say" ]; then
  f=$(mktemp); printf '[RL study relay %s] %s\n' "$(newtok)" "$2" > "$f"; deliver "$f"; rm -f "$f"; exit 0
fi

while true; do
  if [ "$(date +%s)" -ge "$END" ] && [ ! -s "$PEND" ]; then
    log "3 days are up: disconnecting"
    send "[rl-study] The 3 days are up, so this group is no longer connected to the RL study chat. The chat itself still exists on the server (tmux $TM, or the claude-c board)."
    systemctl --user disable rlstudy-relay.service >/dev/null 2>&1
    exit 0
  fi
  if [ ! -s "$PEND" ]; then
    out=$(timeout 60 ./watch-rlstudy.sh)
    [ -z "$out" ] && continue
    printf '[RL study relay %s] New WhatsApp message(s) from Eitan in the "Technion Claude" group, for you. Reply to him IN THE GROUP (%s) with the whatsapp send_message tool, every message starting with "🤖". Apply the same rules as in the terminal (quiz one question at a time, mistakes log). The terminal tags/You asked line are not needed in WhatsApp; keep replies phone-short. They already got a check mark.\n\n%s\n' "$(newtok)" "$G" "$out" > "$PEND.tmp" && mv "$PEND.tmp" "$PEND"
  fi
  deliver "$PEND"
  rm -f "$PEND"
done
