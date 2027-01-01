#!/bin/bash
# wa-relay: the ONE WhatsApp relay engine (28 Dec 2026, his ask: "future join requests to whatsapp groups won't take
# that long"). Grown from agent-dontletmedown/relay.sh. A relay is a folder agents/<name>/ with a `conf`, made by
# `wa-add-agent`; nothing here is copied or edited per agent. Doc: ~/.local/state/WA-AGENTS.md
#   relay.sh <name>                run forever (the systemd unit)
#   relay.sh <name> --say "text"   deliver one line to the chat the same way, then exit
# conf: NAME (agent-x) UNIT VIA WHERE (server|laptop) S (session) P (projects dir) CWD TAG TOKP, and for tests
# WA_AGENTS WA_DB WA_BRIDGE. Which groups and prefixes: only the registry wa-agents.json (watch.sh).
# Delivery, WHERE=server: tmux chat = paste + Enter (Ctrl+X Ctrl+S when it is mid-turn); live bg chat = inject.py;
# retired = claude --bg --resume. Never presses Enter unless the box holds this relay's own text (prompt_box.py): the
# box often shows a grey suggested answer, and Enter would send it as if he had said it.
# WHERE=laptop: ../laptop-chat-relay-lib.sh over ssh. The batch waits in relay-pending, so a restart never loses it.
HERE=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
STATE=$HOME/.local/state
export PATH=$HOME/.local/bin:$HOME/bin:/usr/local/bin:$PATH   # a timer starts --say with a bare PATH
DIR=$HERE/agents/$1
[ -n "$1" ] && [ -f "$DIR/conf" ] || { echo "relay.sh: no conf for '$1'" >&2; exit 1; }
set -a; . "$DIR/conf"; set +a
BRIDGE=${WA_BRIDGE:-http://localhost:8080}
CUR=$DIR/relay-session
PEND=$DIR/relay-pending
TM=chat-${S:0:8}
GROUPS_TO=""          # group jids of the batch in hand: the "queued" and "not reachable" notes go there
cd "$DIR" || exit 1

if [ "$WHERE" = laptop ]; then
  GROUP=""; . "$STATE/laptop-chat-relay-lib.sh"
else
  log(){ echo "$(date '+%F %T') $*"; }
  newtok(){ echo "$TOKP-$(date +%s%N | tail -c 9)"; }
  SN=$S; [ -f "$CUR" ] && { read -r top s < "$CUR"; [ "$top" = "$S" ] && [ -n "$s" ] && SN=$s; }

  rec(){ tail -c 8000000 "$1" 2>/dev/null | grep -aF -e "$MARK" | grep -qE "$2"; }
  # In the chat = a user/attachment record; a queue-operation line has the token too while it merely waits.
  seen(){ local f s
    for f in "$P/$SN.jsonl" $(ls -t "$P"/*.jsonl 2>/dev/null | head -8); do
      rec "$f" '"type":"(user|attachment)"' || continue
      s=$(basename "$f" .jsonl); [ "$s" != "$SN" ] && { SN=$s; echo "$S $SN" > "$CUR"; log "the chat is now session $SN"; }
      return 0
    done; return 1; }
  queued(){ rec "$P/$SN.jsonl" '"operation":"enqueue"'; }
  info(){ claude agents --json 2>/dev/null | python3 -c '
import json, sys
for a in json.load(sys.stdin):
    if a.get("sessionId") == sys.argv[1] and a.get("pid"):
        print(a.get("kind") or "?", a.get("id") or sys.argv[1][:8], a.get("status") or "?"); break' "$SN"; }
  box(){ tmux capture-pane -e -p -t "=$TM:" 2>/dev/null | python3 "$HERE/prompt_box.py" "$MARK"; }
  wait_seen(){ local i; for i in $(seq "$1"); do seen && return 0; sleep 2; done; return 1; }
  on_laptop(){ # the chat was moved back: it is live there, or its transcript there is newer than ours
    local out; out=$(ssh -o ConnectTimeout=8 -o BatchMode=yes laptop "PATH=\$HOME/.local/bin:\$PATH claude agents --json | python3 -c 'import json,sys; print(\"live\" if any(a.get(\"sessionId\")==\"$S\" and a.get(\"pid\") for a in json.load(sys.stdin)) else \"no\")'; stat -c %Y '$P/$S.jsonl' || true" 2>/dev/null) || return 1
    grep -q live <<< "$out" && return 0
    [ "$(tail -1 <<< "$out")" -gt $(( $(stat -c %Y "$P/$SN.jsonl" 2>/dev/null || echo 0) + 120 )) ] 2>/dev/null; }

  # One attempt. 0 = in the chat, 4 = queued behind its current turn, 3 = its window is not free (draft, question,
  # other terminal), 6 = it lives on the laptop, 1 = failed.
  deliver_once(){
    local b i kind id status
    seen && return 0
    if tmux has-session -t "=$TM" 2>/dev/null; then
      if queued && [ "$REPASTE" -eq 0 ]; then return 4; fi
      REPASTE=0
      b=$(box)
      if [ "$b" = empty ]; then
        tmux load-buffer -b "$TOKP-relay" "$1" && tmux paste-buffer -p -d -b "$TOKP-relay" -t "=$TM:" || return 1
        PASTED=1
        for i in 1 2 3 4 5 6; do sleep 1; b=$(box); [ "$b" = ours ] || [ "$b" = pasted ] && break; done
      fi
      [ "$b" = ours ] || { [ "$b" = pasted ] && [ "$PASTED" -eq 1 ]; } || { log "not pressing Enter, the box is: $b"; return 3; }
      tmux send-keys -t "=$TM:" Enter; PASTED=0
      wait_seen 5 && return 0
      for i in 1 2; do
        queued && tmux capture-pane -p -t "=$TM:" | tr -d ' \n' | grep -q 'ctrl+xctrl+s' && tmux send-keys -t "=$TM:" C-x C-s
        wait_seen 6 && return 0
      done
      queued && return 4
      return 1
    fi
    read -r kind id status <<< "$(info)"
    if [ "$kind" = background ]; then
      timeout 100 python3 "$STATE/agent2/inject.py" "$id" "$1" >/dev/null 2>&1; [ $? -eq 4 ] && ! seen && return 4
    elif [ -n "$kind" ]; then return 3
    elif on_laptop; then return 6
    else # in its own scope, so stopping this unit never kills the chat it woke
      (cd "$CWD" && timeout 90 systemd-run --user --scope -q --collect claude --bg --resume "$SN" "$(cat "$1")") >> "$DIR/relay-resume.log" 2>&1 </dev/null; fi
    wait_seen 20
  }

  deliver(){  # FILE: retry until it is in the chat; at most one "queued" and one "not reachable" note in the group
    local fails=0 idle=0 told_busy=0 told_down=0 rc kind id status
    MARK=$(head -1 "$1" | grep -oE '^\[[^]]* relay [^] ]+\]'); PASTED=0; REPASTE=0
    [ -n "$MARK" ] || { log "no marker in $1, dropped"; return; }
    while true; do
      deliver_once "$1"; rc=$?
      case $rc in
        0) log "delivered $MARK to $SN"; return ;;
        4) [ $told_busy -eq 0 ] && { log "$MARK queued, the chat is busy"; say_group "Got it. I'm still finishing your previous ask, so this one is queued and I'll answer right after."; told_busy=1; }
           read -r kind id status <<< "$(info)"
           if [ "$status" = idle ]; then idle=$((idle+1)); else idle=0; fi
           [ $idle -ge 3 ] && { log "$MARK never arrived, pasting again"; REPASTE=1; idle=0; }
           sleep 15 ;;
        *) fails=$((fails+1)); log "delivery of $MARK failed (rc $rc, try $fails), retrying in 30 s"
           if [ $fails -ge 3 ] && [ $told_down -eq 0 ]; then
             case $rc in
               3) say_group "Got it, but my chat window has a question or a half typed message open, so I can't be typed into. You get an answer once that is cleared." ;;
               6) log "the chat is on the laptop now, fix: wa-add-agent $NAME --chat $S"
                  say_group "Got it, but my chat was moved to the laptop and this relay still looks on the server. The message is kept until the relay is pointed there." ;;
               *) say_group "Got it, but my chat is not taking messages right now. It will be delivered as soon as it is back." ;;
             esac
             told_down=1
           fi
           sleep 30 ;;
      esac
    done
  }
fi

# Defined after the lib on purpose: replaces its one-group version.
# An open group is read by the whole family: one short Hebrew line there instead of the technical English one.
say_group(){ local g t; for g in $GROUPS_TO; do
  t=$1; python3 -c 'import json,sys; sys.exit(json.load(open(sys.argv[1]))["groups"][sys.argv[2]].get("open") is not True)' "${WA_AGENTS:-$STATE/wa-agents.json}" "$g" 2>/dev/null && t="קיבלתי! אני באמצע משהו, אענה מיד כשאסיים."
  curl -s -m 10 -X POST "$BRIDGE/api/send" -H 'Content-Type: application/json' \
    -d "$(python3 -c 'import json,sys; print(json.dumps({"recipient":sys.argv[1],"message":sys.argv[2]}))' "$g" "[$NAME] $t")" >/dev/null 2>&1; done; }

if [ "$2" = "--say" ]; then
  f=$(mktemp); printf '[%s %s] %s\n' "$TAG" "$(newtok)" "$3" > "$f"; deliver "$f"; rm -f "$f"; exit 0
fi

log "relay up: $NAME, chat $SN on the $WHERE"
while true; do
  if [ ! -s "$PEND" ]; then
    out=$("$HERE/watch.sh" "$DIR" | ~/.local/bin/wa-voice-expand)
    [ -z "$out" ] && { sleep 5; continue; }
    printf '%s\n' "$out" | python3 "$HERE/relay_info.py" preamble "$DIR" "$(newtok)" > "$PEND.tmp" && [ -s "$PEND.tmp" ] || { sleep 5; continue; }
    mv "$PEND.tmp" "$PEND" && mv -f cursor.next cursor   # only now is the batch safe on disk
  fi
  GROUPS_TO=$(cat relay-groups 2>/dev/null)
  deliver "$PEND"
  rm -f "$PEND"
done
