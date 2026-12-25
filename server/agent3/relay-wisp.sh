#!/bin/bash
# Wisp relay (6 Dec 2026). His ask: "make it not stop working every time".
# Old design: the laptop chat ran watch-wisp.sh, which exits after each message, and the chat had to
# re-arm it; it kept forgetting. This unit (wisp-relay.service, on the server) runs watch-wisp.sh forever
# and types each batch into the Cobots/Wisp chat (8fd9f833, on the LAPTOP) via inject.py over ssh.
# A batch is retried until the chat's transcript shows it, so laptop sleep only delays, never loses.
S=8fd9f833
T=/home/eitan/.claude/projects/-home-eitan/8fd9f833-b8a0-4a44-9166-9ce8f3e9d46d.jsonl
cd ~/.local/state/agent3
log(){ echo "$(date '+%F %T') $*"; }
while true; do
  out=$(./watch-wisp.sh)
  [ -z "$out" ] && { sleep 5; continue; }
  tok="wisp-$(date +%s%N | tail -c 9)"
  msg=$(printf '[Wisp relay %s] New WhatsApp message(s) from Eitan, addressed to you with "agent-robots" or "ar" in the Claude Wisp group. Reply to him IN THE GROUP (120363434438540388@g.us), starting with [agent-robots] (your name is agent-robots since 25 Dec 2026, formerly agent-cobots; the group default now goes to agent-ervin, chat b5e78ef8). They already got a check-mark. The server unit wisp-relay now listens for you permanently, so do NOT run watch-wisp.sh yourself any more.\n\n%s\n' "$tok" "$out")
  tries=0; told=0
  while true; do
    tries=$((tries+1))
    if printf '%s' "$msg" | ssh -o ConnectTimeout=10 -o BatchMode=yes laptop "f=\$(mktemp); cat > \$f; python3 ~/.local/state/agent3/inject.py $S \$f >/dev/null 2>&1; rm -f \$f; sleep 3; grep -q '$tok' $T" ; then
      log "delivered $tok after $tries tries"; break
    fi
    log "delivery of $tok failed (try $tries), retrying"
    if [ $tries -eq 3 ] && [ $told -eq 0 ]; then
      curl -s -m 10 -X POST http://localhost:8080/api/send -H 'Content-Type: application/json' \
        -d '{"recipient":"120363434438540388@g.us","message":"[agent-robots] Got it, but the laptop is not reachable right now (asleep?). It will be delivered the moment the laptop wakes."}' >/dev/null 2>&1
      told=1
    fi
    sleep 30
  done
done
