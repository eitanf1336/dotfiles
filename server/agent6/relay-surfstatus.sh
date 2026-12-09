#!/bin/bash
# Surf Status relay (9 Dec 2026), copy of the Apeirion relay. surfstatus-relay.service runs watch-surfstatus.sh forever and types
# each batch into the SurfStatus shorts chat (25c4d191, on the LAPTOP) via the laptop agent3 inject.py.
# A batch is retried until the chat's transcript shows it, so laptop sleep only delays, never loses.
S=25c4d191
T=/home/eitan/.claude/projects/-home-eitan-code-MyProjects-SurfStatus/25c4d191-6daa-4ac6-a3c0-c2827109815b.jsonl
G=120363426471499182@g.us
cd ~/.local/state/agent6
log(){ echo "$(date '+%F %T') $*"; }
while true; do
  out=$(./watch-surfstatus.sh)
  [ -z "$out" ] && { sleep 5; continue; }
  tok="surf-$(date +%s%N | tail -c 9)"
  msg=$(printf '[Surf Status relay %s] New WhatsApp message(s) from Eitan in the Surf Status group, for you. Reply to him IN THE GROUP (%s), starting with [agent6]. They already got a check-mark.\n\n%s\n' "$tok" "$G" "$out")
  tries=0; told=0
  while true; do
    tries=$((tries+1))
    if printf '%s' "$msg" | ssh -o ConnectTimeout=10 -o BatchMode=yes laptop "f=\$(mktemp); cat > \$f; python3 ~/.local/state/agent3/inject.py $S \$f >/dev/null 2>&1; rm -f \$f; sleep 3; grep -q '$tok' $T" ; then
      log "delivered $tok after $tries tries"; break
    fi
    log "delivery of $tok failed (try $tries), retrying"
    if [ $tries -eq 3 ] && [ $told -eq 0 ]; then
      curl -s -m 10 -X POST http://localhost:8080/api/send -H 'Content-Type: application/json' \
        -d "{\"recipient\":\"$G\",\"message\":\"[agent6] Got it, but the laptop is not reachable right now (asleep?). It will be delivered the moment the laptop wakes.\"}" >/dev/null 2>&1
      told=1
    fi
    sleep 30
  done
done
