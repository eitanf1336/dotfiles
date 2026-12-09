#!/bin/bash
# FocusRace relay (9 Dec 2026), copy of the Apeirion relay. focusrace-relay.service runs watch-focusrace.sh forever and types
# each batch into the FocusRace Shorts chat (5df28089, on the LAPTOP) via the laptop agent3 inject.py.
# A batch is retried until the chat's transcript shows it, so laptop sleep only delays, never loses.
S=5df28089
T=/home/eitan/.claude/projects/-home-eitan-code-MyProjects-FocusRace/5df28089-065a-4718-8793-4779708b4178.jsonl
G=120363434930390611@g.us
cd ~/.local/state/agent5
log(){ echo "$(date '+%F %T') $*"; }
while true; do
  out=$(./watch-focusrace.sh)
  [ -z "$out" ] && { sleep 5; continue; }
  tok="focus-$(date +%s%N | tail -c 9)"
  msg=$(printf '[FocusRace relay %s] New WhatsApp message(s) from Eitan in the FocusRace group, for you. Reply to him IN THE GROUP (%s), starting with [agent5]. They already got a check-mark.\n\n%s\n' "$tok" "$G" "$out")
  tries=0; told=0
  while true; do
    tries=$((tries+1))
    if printf '%s' "$msg" | ssh -o ConnectTimeout=10 -o BatchMode=yes laptop "f=\$(mktemp); cat > \$f; python3 ~/.local/state/agent3/inject.py $S \$f >/dev/null 2>&1; rm -f \$f; sleep 3; grep -q '$tok' $T" ; then
      log "delivered $tok after $tries tries"; break
    fi
    log "delivery of $tok failed (try $tries), retrying"
    if [ $tries -eq 3 ] && [ $told -eq 0 ]; then
      curl -s -m 10 -X POST http://localhost:8080/api/send -H 'Content-Type: application/json' \
        -d "{\"recipient\":\"$G\",\"message\":\"[agent5] Got it, but the laptop is not reachable right now (asleep?). It will be delivered the moment the laptop wakes.\"}" >/dev/null 2>&1
      told=1
    fi
    sleep 30
  done
done
