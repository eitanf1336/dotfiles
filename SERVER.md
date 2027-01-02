# Working with eitan-vivobook-server (read this before touching anything that runs 24/7)

Eitan has two Linux machines on one Tailscale network:

| | laptop `eitan-u` | server `eitan-vivobook-server` |
|---|---|---|
| role | where he works: chats, claude-c, screens, GPU, all code editing | runs 24/7, lid closed or showing its screen; always-on and long jobs |
| reach | `ssh laptop` (from the server; Tailscale only, key only) | `ssh server` (key auth, NOPASSWD sudo), `ssh server-lan` (home WiFi) |
| Tailscale | 100.110.61.68 | 100.85.207.11 |

`server` on the laptop: `server` (health + services), `server logs <unit>`, `server restart <unit>`,
`server run <cmd>`, `server ssh`, `server link` (port forwards).

## The five rules

1. **Code lives on the laptop.** The server runs rsynced copies at the SAME paths (`/home/eitan/...`).
   Never edit code on the server; edit here, then deploy (below). Venvs are never copied: rebuild on the
   server with `uv` (python 3.12 via `uv python install 3.12`).
2. **One owner per thing.** A service, the WhatsApp session, the PolyArena wallet, a Claude login: exactly
   ONE machine runs it. The other machine's copy stays `disable`d (or `mask`ed) as a rollback. Never start both.
3. **localhost keeps working.** `server-link.service` (laptop) forwards every port listed in
   `~/.config/server-link/ports` from laptop `127.0.0.1:PORT` to the server's `127.0.0.1:PORT`.
   Currently: 7777 Dashboard, 7790 PolyArena, 7800 ServerScreen, 7830 Technion VPN screen (noVNC), 8080 WhatsApp bridge, 8090 Whatclaude, 5302 Kolot.
   The service is reachable at localhost, but its FILES and DB live on the server: read/change them with `ssh server`.
4. **Where work goes.** Long, unattended, overnight work: server. Anything touching his screen, browser,
   GPU, or laptop files: laptop. Renders: server by day, laptop only inside a blackout HE started (`farm`).
5. **Check before assuming.** `server` or `cat ~/.config/server-link/ports` tells you what moved.

## What runs where

**Server** (user units, linger on, `systemctl --user` on the server; copies of every unit file in
`~/code/linux-setup/server/systemd/`):
- PolyArena (CLOSED 4 Oct 2026, every unit disabled, never restart): `polyarena.service` (core, 127.0.0.1:7790), `polyarena-bot@*` (10 bots), `polyarena-contest.timer`.
  **After ANY core restart the wallet is locked**: Eitan runs `~/code/MyProjects/PolyArena/bin/arena-wallet unlock`
  on the LAPTOP (zenity popup; `ARENA_SHOW_PASS=1` shows what he types). Never restart the core without his yes.
  Fable wakes run on the server (`ssh server`, then `bin/arena wake ...` in the repo), only on his word.
- The Dashboard: `the-dashboard.service` (:7777), sync and marketing timers, `advertising-post-stats.timer`.
  `dash` on the laptop is a wrapper that runs on the server (spools offline). Devstats, Cloudflare token and
  Ko-fi/credential files are pushed hourly from the laptop by `dashboard-laptop-push.timer`.
- WhatsApp: `whatsapp-bridge` (127.0.0.1:8080), `mainchat-relay` (My Claude since 19 Dec 2026: ONE persistent `claude --bg` chat named "My Claude"; the old per-message bot `claude-whatsapp` is disabled, files kept, undo = `claude-whatsapp-bot/mainchat/rollback.sh`; see that README), `claude-whatsapp-monitor`,
  `ervin-relay` + `wisp-relay` ("Claude Wisp" group since 25 Dec 2026: everything goes to the Ervin build chat agent-ervin on the laptop, except messages starting "agent-robots" or "ar", which go to the robots chat 8fd9f833; code server/agent-ervin/ and server/agent3/),
  `dontletmedown-relay` (since 28 Dec 2026: messages starting "agent-dontletmedown" or "a3" in the "FocusRace" group -> the Don't Let Me Down chat bb8f99bf in tmux chat-bb8f99bf on the server; never presses Enter on a suggested or half typed answer; runs on the shared engine server/wa-relay/),
  `speechstudy-relay` (TEMPORARY, 28 to 30 Dec 2026: "Technion Claude" group -> the speech quiz chat 677bc6ea in tmux chat-677bc6ea; disables itself 30 Dec 12:00, code server/agent-speechstudy/),
  `rlstudy-relay` (TEMPORARY, 21 to 24 Dec 2026: "Technion Claude" group -> the RL study chat 0fc374d9 in tmux chat-0fc374d9; disables itself after 3 days, code server/agent-rlstudy/; the group is later reused by other agents),
  `whatclaude` (:8090), doctor/assist timers, `surf-report.timer`, `facing-report-check.timer` (SurfStatus readers' "wrong direction?" reports, verdict to the Surf Status group), `ai-detect-*` timers.
  The laptop has a READ-ONLY mirror of messages.db (`wa-mirror.timer`, ~30 s lag) and a guard file
  `~/.config/whatsapp-claude/REMOTE` that stops any laptop bridge from starting. Never start a bridge on the laptop.
- **Adding a chat to a WhatsApp group is ONE command on the server (28 Dec 2026):** `wa-add-agent agent-X --chat <id or title> --group "Y" --shortcut Z` (`--dry-run`, `--remove`, `/add X Z` in the group for known agents). It makes the relay from the shared engine `~/.local/state/wa-relay` (source server/wa-relay/, server/bin/wa-add-agent). Never hand-build a relay. Doc: server `~/.local/state/WA-AGENTS.md`.
- Open groups (1 Jan 2027): a group with `"open": true` in wa-agents.json also passes messages of the OTHER people in it, and the relay writes who sent each one (only "from EITAN" is him). Only the family printer group (agent-family3d, project `~/code/MyProjects/Family3D`) is open. Source of the routing file: `server/wa-commands/wa_route.py`.
- WhatsApp agent routing (27 Dec 2026): ONE registry `~/.local/state/wa-agents.json` says which agent chats can be called in each Claude group, their shortcuts and the default; every relay watcher (and `watch-mainchat.py`) builds its SQL from it via `~/.local/state/wa-commands/wa_route.py` (old hardcoded filter = fallback). `wa-commands.service` answers his `/commands`, `/list`, `/default <agent>`, `/shortcut <agent> <short>`, `/add <agent> <short>` in any of those groups and edits the registry. Undo one command: `cp wa-agents.json.prev wa-agents.json`. Full story and rollback: `~/.local/state/wa-commands/REPORT.md`.
- PolyArena daily: `polyarena-daily.timer` runs `bin/arena-daily` at 05:00 (first run: one-off polyarena-daily-once.timer, 26 Sep 11:00) (live bots first, sleeps through the Claude limit and
  retries the same day). After each session `bin/arena-inbox` posts numbered `📊 Message N` items (passages, money asks, questions)
  to the "PolyArena" WhatsApp group; `polyarena-whatsapp.service` (a second bot.py, cwd PolyArena, guide WHATSAPP-LISTENER.md)
  answers him there. Its env file is `~/.config/polyarena-whatsapp/env` (system prompt + CWB_GROUP_JID).
- PolyArena self-check: `bin/arena-selfcheck` runs daily right after the 05:00 wakes finish (`OnSuccess=`/`OnFailure=` on `polyarena-daily.service`; `polyarena-selfcheck.timer` is a 12:00 fallback, skipped if today's report exists) (read only): coverage of the real venue (the 30 Sep bug: core saw 40k of 233k markets), feed freshness, accounting and sim-exchange invariants, the live wallet, bots, wakes, services, disk, and the pytest suite. One line per check in `data/selfcheck/YYYY-MM-DD.md`, a short verdict to the "PolyArena" group, exit 1 (unit failed) on any FAIL. `--no-post` / `--quick` / `--only feed,live` for manual runs; log `data/logs/selfcheck.log`.
- PolyArena deals: `polyarena-deals.timer` runs `bin/arena-deals check` every 10 min: Eitan's deals/ultimatums live in `deals.json` (DEALS.md is generated), fired state in `data/deals-state.json` (never rsync over it). On fire it words the bot and posts a numbered group message with the commands; it never moves money or cuts a bot.
- PolyArena hunt (4 Oct): `polyarena-hunt.timer` runs `bin/arena-hunt tick` hourly at :20 (the gate: hunter corners move board, tape, sim 48 h, live $25, scale by numbers only; it moves pool money itself, inside $300 and the real wallet cash; live corner down 20% = real orders cancelled, money back to the pool, back to sim; $15 wallet loss in a day freezes trials 24 h). State `data/hunt/state.json` (never rsync over it), log `data/hunt/log.md` + `data/logs/hunt.log`. Corner accounts are `<fable>-cN` (sim) and `<fable>-cN-lK` (live), dirs with LAB_OF so no wake touches them. `polyarena-hunt-pm.timer` (15:00) is the afternoon hunter wake, gated by PolyArena's 15% Claude budget (`bin/arena-hunt quota`; it asks in the group before cutting anything, answers via `bin/arena-hunt quota-answer`). One hunt line a day to the group at 21:00.
- Bots first: `server-priority-guard.service` (bin/server-priority-guard). PolyArena units run at CPUWeight=1000 with
  MemoryLow (drop-ins in server/systemd/polyarena*.d). Every Blender gets CPUWeight=10, MemoryHigh=4G and OOM score 1000,
  ffmpeg gets nice 15, and when memory runs tight the guard FREEZES the newest render and thaws it when memory is easy again.
  A render that seems stuck may just be frozen: `systemctl --user list-units --state=frozen`, log `~/.local/state/server-priority-guard.log`.
- Internet watch: `server-netwatch.service` (bin/server-netwatch, unit in server/systemd) probes ping, DNS and Polymarket HTTPS every 15 s;
  after ~30 s down it pops a laptop notification, and on recovery says how long in My Claude (WhatsApp can't send mid-outage).
  Log `~/.local/state/server-netwatch.log`, outages in `server-netwatch-outages.log`.
- ServerScreen: `server-screen.service` (:7800) and the kiosk on the server's own display.
- OkBuy 2.2 (1 Jan 2027): `okbuy.service` on 127.0.0.1:7870 (API, practice shop) and :7871 (its card frame), phone by `tailscale serve --http=7870` and `--http=7871`, never funnel. `okbuy-broker.service` (node, unix socket only, about 50 MB) prepares an order: while one is open it runs ONE Chrome of its own on a hidden display (scope `okbuy-chrome-*`, limit 1.7 GB, seen about 0.6 to 1.2 GB) and one headless `claude -p` (Sonnet, limit 900 MB, 10 minutes). Chrome stays up to 2 hours with a prepared order and closes 45 s after the last one. Never touch that Chrome by hand, use `okbuy shop ID ...`. The last button needs a signature from Eitan's phone; `okbuy switch on|off` is the test switch. When an order needs a Claude, the broker sends agent-stone one line through the WhatsApp relay (`relay.sh agent-stone --say`), once per order and reason. Code `~/code/MyProjects/OkBuy`, deploy with `server/deploy.sh`, data `~/.local/share/okbuy` (never rsync over it).
- Guitar Path sync (31 Dec 2026): `guitarsync.service` (node) on 127.0.0.1:7890, phone and laptop by `tailscale serve --http=7890`, never funnel. Keeps the one shared copy of his guitar and singing progress; the laptop's `serve.py` (localhost:8799) passes sync on, the phone app connects by itself (the server asks `tailscale whois` and only gives a key to his own `eitans-s25`); `guitar-sync pair` is only the fallback, `guitar-sync forget NAME` takes a key back. Code `~/guitar`, deploy with `server/deploy.sh`, data `~/.local/share/guitar-sync` (never rsync over it, NO-DELETE).
- Kit Call: OFF since 31 Dec 2026 (he did not want it; service disabled, port 7880 closed, files kept). Was: `kitcall.service` on 127.0.0.1:7880, phone by `tailscale serve --http=7880`, never funnel. Voice calls with Kit from his phone app, with cards, camera and Room mode (camera pictures and room words stay in memory only): one `claude` process per live call, ends 3 min after hanging up; other chats are reached through their own relay's `--say`. `kitcall pair|calls|show|model`. Code `~/code/MyProjects/KitCall`, deploy with `server/deploy.sh` (cuts a live call), data `~/.local/share/kitcall` (his call transcripts, never rsync over it).
- Nonstop, the exam prep app (30 Dec 2026): `nonstop.service` on 127.0.0.1:7855, laptop localhost:7855 by server-link, phone by `tailscale serve --http=7850`. Code `~/code/Technion/Semester 5/ExamPrep` (built on the server, it is the real copy), his answers `~/.local/share/nonstop`, weekly Moodle update `nonstop-refresh.timer`. Needed until 21 Mar 2027.
- Kolot live status (15 Dec 2026): `kolot-live.service` runs `tools/fetch_live.py --loop 60` and writes `web/live.json` (what the Knesset Channel shows now, live committees, newest recordings) from the Knesset site's broadcast service. No port.
- Kolot (15 Dec 2026): `kolot.service` (site and API, runs with `--show-codes` until a mailbox and SMS provider exist, remove that flag at public launch; 127.0.0.1:5302, laptop port forwarded by server-link). Code at `/home/eitan/home/eitan/code/MyProjects/Kolot` (same doubled path as the laptop), deploy with `tools/deploy.sh` there, which never copies the database: `server/kolot.db` lives only on the server. Phones reach it inside the tailnet only, through `sudo tailscale serve --bg --http=5302 http://127.0.0.1:5302` (address `http://eitan-vivobook-server.tail10084f.ts.net:5302`; undo with `sudo tailscale serve --http=5302 off`). Never use `tailscale funnel` for it: the footage and portraits have no rights check for a public site.
  Project stats reach it as: laptop `dashboard-laptop-push stats` (hourly; SurfStatus D1/KV via the laptop's wrangler, FocusRace Firebase; Eitan and tests dropped, rules in `TheDashboard/dashboard/collectors/projectstats.py`) -> `dash metric` on the server -> the screen reads The Dashboard. PolyArena was closed on 4 Oct 2026 and is gone from the screen and its money.
- Technion VPN jump host (29 Oct 2026): the Perimeter81 / Harmony SASE app holds the VPN login on the server (the ONLY owner: the laptop app stays disconnected); `ssh srv3` on the laptop hops through it. Split tunnel since 3 Nov 2026: the app sets a full tunnel, `vpn-watch` swaps it for Technion only (132.68.0.0/16 + the VPN's DNS, *.technion.ac.il names only) and pins Tailscale's own packets to the home router (ip rule fwmark 0x80000 -> table 181). The full tunnel had dragged Tailscale through the VPN: 400-800 ms server chats. See "Technion VPN jump host" below.
- Render farm: `cuteworld-farm.service` + the `farm` CLI (`farm day|night|status|queue|results`).
- Apeirion launch recorder: `apeirion-launchrec.service` (scheduler, `launchwatch.mjs`) starts a transient `launchrec-<T0>-<id8>`
  unit 20 min before every SpaceX T-0: headless Chrome (Iris Xe, ANGLE gl-egl) films the live Apeirion page, `edit.py` cuts an
  X post package, rsynced to the laptop `~/Videos/Launch Posts/`. One Chrome at a time; never posts. Code in
  `apeirion-client/scripts/live-timelapse/` (dist copy at `apeirion-client/dist`), data `~/launch-recorder-data/`.
- Group finder (17 Dec 2026): `groupfinder.timer` starts or resumes `groupfinder.service` at 02:00, which runs
  `Advertising/tools/groupfinder/groupfinder.py run -j 6`: Sonnet agents with web search list communities where a
  FocusRace post is ALLOWED by their rules (quoted), worldwide, deduplicated, links checked against what the agent
  actually saw. Builds a list only, never joins or posts. Data `~/.local/share/groupfinder/` (groups.db, groups.csv,
  run.log; never rsync over it), `python3 groupfinder.py status` there. Exits when the queue is empty.
- Shorts auto-publisher (10 Dec 2026): `advertising-publish.timer` runs `Advertising/bin/adv publish-tick` every 10 min
  for SurfStatus, FocusRace and Apeirion: reads `release <name>` from HIS messages in each project's group, then posts
  released videos once a day to every connected platform. `live = false` in each `projects/<key>/publish.toml` until he
  says go (while false it posts and sends nothing). Browser platforms (YouTube, TikTok, X) use ONE Chrome profile per
  project, `~/.local/share/advertising/chrome/<project>` (CDP ports 9341-9343), never opened while another Chrome has
  it; Apeirion's X goes through x-post's cookies. Queue and state in `projects/<key>/publish/` (never rsync over it).
  Docs: `Advertising/PUBLISH.md`, `ACCOUNTS.md`.
  `publish-watch.timer` (15 Dec 2026, 23:00 Israel) runs `SurfStatus/scripts/ops/publish-watch.py`: a READ-only
  daily check of the SurfStatus queue; reports what posted to the Surf Status group, problems also to My Claude.
  `publish-nag.timer` (09/13/17/21) re-sends any still-open problem to My Claude; silent when all is well.
- `claude-login-watch.timer` (server AND laptop): a Claude login ends on a fixed date; this warns in My Claude
  5 d, 2 d, 1 d and 6 h before, and when one is dead. State: `claude-login-watch --show`.
- `claude-swapback.timer` (server AND laptop, every minute): when a machine is lent to another Claude login for a while,
  brings it home at a set time, or earlier if that login is 97% used or refused. Each machine does its own swap.
  `claude-swapback arm --away eden --home dad --at "YYYY-MM-DD HH:MM"` right after `claude-account use eden --force`; `status` shows it.
- Deed job: see `~/fleet-staging/deed-cutover.sh` (moves the deed chat, watcher, canary, push-limits and the
  deed login to the server; after it, `claude-c-deed` opens the deed board ON the server over ssh).

**Laptop**: claude-c and all chats, quota/account tools, creds-guard (main login), takeover/blackout,
dev testbeds, desktop tools, `server-link`, `server-chats-sync`, `server-claude-sync`, `wa-mirror`,
`learning-db-push`, `dashboard-laptop-push`, `server-screen-sync`.

## Technion VPN jump host

srv3 (132.68.161.39) is reachable only over the Technion VPN (Check Point "Harmony SASE", formerly Perimeter81).
Technion WiFi blocks the VPN and the phone hotspot is unusable, so the VPN login lives on the SERVER and the
laptop reaches srv3 through it. Connected for the first time 29 Oct 2026 23:21.

- **ONE OWNER: the server.** The laptop's Perimeter81 app stays installed (rollback) but must stay
  DISCONNECTED from now on. Never connect both.
- **What runs** (user units on the server, copies in `server/systemd/vpn-*`):
  `vpn-xvfb` (virtual display :81, 1280x800), `vpn-wm` (openbox), `vpn-vnc` (x11vnc on 127.0.0.1:5981, no password,
  localhost only), `vpn-novnc` (websockify + noVNC on **127.0.0.1:7830**), `vpn-p81` (the app,
  `/opt/Perimeter81/perimeter81`, same 10.0.3.933 .deb as the laptop, `~/Downloads/Perimeter81_10.0.3.933.deb`),
  `vpn-chrome` (the sign-in browser, always up, restarted if it dies; since 28 Nov 2026, see "Login browser"),
  `vpn-watch.timer` (every 2 min, `server/bin/vpn-watch` -> server `~/bin/vpn-watch`; also re-applies the split tunnel), and the root
  `perimeter81helper.service` from the package.
- **The screen**: http://localhost:7830 on the laptop (server-link port) shows display :81 in a browser tab.
- **The login** (the workspace is on the EU region; the US page `technion.perimeter81.com` says the account is
  "not activated" and rejects the password):
  https://technion.eu.sase.checkpoint.com/sign-in?redirectUrl=perimeter81://eu.sase.checkpoint.com/callback
  -> "Sign in with Microsoft" (Technion SSO, login.microsoftonline.com/technion.ac.il) ->
  `eitanfrenkel@campus.technion.ac.il` + his Technion password -> Microsoft Authenticator number match on his
  phone ("Don't ask again for 30 days" ticked 29 Oct, so MFA is skipped until about 28 Nov 2026) -> Chrome's
  "Open Perimeter81?" ("Always allow" ticked) -> Connect in the app, network **Technion-Users**.
- **Re-login is automatic, phone-free (30 Oct 2026)**: `server/bin/vpn-relogin` (server `~/bin/vpn-relogin`, run by
  vpn-watch at most once per 15 min, or by hand `ssh server vpn-relogin`) opens the EU page, clicks Sign in with
  Microsoft, then hands the Microsoft pages to `vpn-mslogin`, which reads them through Chrome's localhost debugging
  port 9333 (`vpn-cdp.js`, the port is set in `vpn-xdg-open`) and walks: account picker -> password (Chrome's saved
  one, filled by a real click, Enter) -> "Approve sign in request" -> "I can't use my Authenticator" -> "Use a
  verification code" -> the 6-digit code from `vpn-totp` -> "Stay signed in" Yes. Then the app's token arrives and
  it clicks Connect. The 30-day "don't ask again" tick did NOT hold (Technion forces a fresh sign-in; 29 Oct night
  it asked again at 07:26 next morning), hence the code method. If anything is off it exits 5 and vpn-watch sends
  "Technion VPN needs you ... Open localhost:7830" (laptop popup + My Claude WhatsApp, once per outage, reminder
  every 2 h). Screenshots of each run in `~/.local/state/vpn-relogin/`. TESTED end to end 30 Oct 2026 18:45 (laptop time) on the first real drop: the
  walker had stalled on the "Verify your identity" option list because Microsoft's tiles ignore a synthetic .click();
  click_text now does a real xdotool click at the element (fallback .click()); re-login then took 3 minutes, no phone.
- **Drops, what they are and what heals them (15 Nov 2026)**: (1) Technion ends every VPN session after 8 hours
  (`accessTokenExpire` in the app log): unavoidable, `vpn-relogin` signs in again, about 4 minutes, no phone.
  (2) The home wifi (`Tofi`) vanished twice for 2 minutes (`ssid-not-found` in the NetworkManager log); the app then
  sits on "disconnected" with a valid login. `vpn-watch` now clicks Connect on every run in that case (fast path, no
  15 minute wait), closes the dead sign-in tabs the robot login leaves behind (`prune-tabs`: 317 tabs had eaten
  13 GB), and alerts Eitan only when Microsoft wants him or an outage passes 10 minutes. A wired link for the server
  would remove cause (2).
- **The code authenticator**: a second "authenticator app" method on his Microsoft account (added 30 Oct 2026 09:28,
  one phone tap of his). Its secret exists only on the server, sealed by `systemd-creds encrypt --user` into
  `~/.config/vpn-jump/totp.cred` (bound to that machine's key: a copied file decrypts nowhere else; no plain copy
  anywhere, never printed). `vpn-totp` prints the current code; `vpn-totp-store <file>` seals a new secret.
  Default sign-in method is still "notification", so his phone also buzzes at each server login; he can switch it
  to "code" himself at mysignins.microsoft.com/security-info (Kit's classifier refused that account change).
  Security cost, said plainly: the server now holds both factors (Chrome's password store + the sealed code secret),
  so root on the server equals his Technion login; the server is Tailscale-only with key auth.
- **The password lives only in Chrome's own password manager** in the dedicated profile
  `~/.local/share/vpn-jump/chrome-profile` (Chrome stores it encrypted with `--password-store=basic`; no plain file,
  never printed; protection is the server account's file permissions). It is saved by clicking Save on Chrome's
  "Save password?" bubble at a human login; after that the Microsoft page autofills it.
- **Login browser**: the app's links open through `server/bin/vpn-xdg-open` (server
  `~/.local/share/vpn-jump/bin/xdg-open`, first on vpn-p81's PATH): Google Chrome stable (official .deb,
  `/opt/google/chrome`, updates via Google's apt repo) with that profile. It hands `perimeter81://` callbacks
  straight to the app and logs only scheme://host/path (callbacks carry tokens). Fallbacks in the wrapper:
  Playwright's Chrome for Testing, then the snap Chromium (which cannot pass the callback on), each started as
  its own transient unit. Note the app's own "Sign In" button opens the US page; use the EU URL above instead.
- **The 28-hour outage and the fix (26 to 28 Nov 2026)**: the VPN dropped at 19:53 on 26 Nov and stayed down
  28 hours, nobody was told. Cause: the wrapper used to `exec` Chrome in the foreground. With a Chrome already up
  on the profile that call only hands the URL over and returns; with none up (it had died some time after
  11:52 that day, the journal no longer says why) the call BECOMES the browser and never returns. So
  `vpn-relogin` hung at "opening the EU sign-in page", `vpn-watch.service` (a oneshot, no start timeout by
  default) stayed "activating", the timer never fired again and the alert never ran. Fix:
  (1) the browser is its own unit, `server/systemd/vpn-chrome.service` (`Restart=always`, `MemoryMax=3G` as a
  backstop for the tab pile-up, `ConditionPathExists=!~/.config/vpn-jump/off`), running the wrapper as
  `xdg-open --browser-main`, which execs Chrome on about:blank with the same flags (plus
  `--hide-crash-restore-bubble`). If another Chrome holds the profile it waits for that one to exit instead of
  starting a second (a second start would only hand it a tab and exit, and the restart loop would pile up tabs).
  (2) The wrapper never blocks: it opens a page as a new tab through the debugging port (`PUT /json/new`), and
  if the port is down it starts the unit first, waits at most 20 s, logs and returns. (3) Time limits:
  `vpn-watch` runs `vpn-relogin` under `timeout 480` (logs "vpn-relogin cut off after 8 min (hung)"), writes
  its "down since" state before the login try, and `vpn-watch.service` has `TimeoutStartSec=12min` as the
  backstop; `vpn-relogin` calls `timeout 40 xdg-open`. So whatever hangs, the next tick runs and the
  "Technion VPN dropped" alert fires after 10 minutes. Note: Chrome moves its own browser process into an
  `app-com.google.Chrome-<pid>.scope`; systemd still tracks it as the unit's main PID (stop and restart work).
  Tested 29 Nov 2026 with the tunnel up; a full signed-out robot login through the new wrapper was NOT tested
  then (it would drop the tunnel): the first real 8-hourly drop is that test, check the log after it.
- **App settings** (gear, bottom left): Connect on launch, Always-On VPN, Automatic Wi-Fi Security, Trusted
  Wi-Fi, notifications and Automatic Updates are all "Set by Admin"; there is no auto-reconnect switch in the UI
  (its policy value is off). Token lifetimes: access 8 h / 16 h, refresh 24 h / 14.6 days,
  `sessionExpirationPreferredTime` 03:00. vpn-watch + vpn-relogin stand in for auto-reconnect.
- **The tunnel is FULL** on this network: `0.0.0.0/1` + `128.0.0.0/1 dev p81` (tunnel address 10.250.88.x), so
  ALL the server's internet leaves through Technion's gateway in Israel (public IP 212.59.64.200), not just
  132.68.0.0/16. Tailscale keeps working. vpn-watch checks `ip route get 132.68.161.39` says `dev p81` plus a
  TCP connect to srv3:22.
- **DNS trap**: the helper DNATs ALL outgoing DNS to its proxy on 127.0.0.1:5354, which answers SERVFAIL while
  logged out; on 29 Oct 2026 that broke DNS for the whole server the moment the package was installed.
  `vpn-watch` keeps three nat OUTPUT RETURN rules (systemd-resolve's own queries, and anything to 127.0.0.0/8)
  above that DNAT, re-adding them after a reboot (timer fires 15 s after boot). Check: `sudo iptables -t nat -S OUTPUT`.
- **Laptop side**: `~/.ssh/config` has `Match originalhost srv3 !exec "ip route get 132.68.161.39 2>/dev/null | grep -q ' dev p81 '"`
  -> `ProxyJump server`: direct if the LAPTOP's own VPN carries srv3, through the server otherwise. The srv3 key
  stays on the laptop (passphrase + agent); the server only forwards TCP. 29 Oct: `ssh srv3` 1.1 s, 10 MB in 1.9 s.
- **Rollback** (laptop owns the VPN again): on the server
  `touch ~/.config/vpn-jump/off; systemctl --user disable --now vpn-p81 vpn-chrome vpn-watch.timer` (Disconnect and sign out
  in the app first, through localhost:7830), then connect the laptop's Perimeter81 app (EU workspace, Microsoft
  sign-in). Never have both connected at once. Forward again: `rm ~/.config/vpn-jump/off;
  systemctl --user enable --now vpn-p81 vpn-chrome vpn-watch.timer`, then `ssh server vpn-relogin`.
- Logs: `~/.local/state/vpn-jump.log` (watch, relogin, redacted xdg-open lines) on the server; the app's own log is
  `~/.config/Perimeter81/logs/gui.log`.

## Deploying a code change to something that runs on the server

1. Edit and commit on the laptop.
2. `rsync -a --exclude .git --exclude .venv --exclude __pycache__ <repo>/ server:<same path>/`
   (never `--delete` a data dir; exclude the project's data/ and state files).
3. If dependencies changed: `ssh server 'cd <repo> && uv pip sync ...'` (or rebuild its venv).
4. `server restart <unit>` and check `server logs <unit>`. (PolyArena core: only with his yes.)

## Adding a NEW always-on service to the server (checklist, all of it)

1. Unit file on the server in `~/.config/systemd/user/`, with
   `Environment=PATH=%h/bin:%h/.local/bin:/usr/local/bin:/usr/bin:/bin` if it runs claude/uv/node, and
   `After=network-online.target` + `Wants=network-online.target` if it fetches anything (the server boots
   before WiFi is up; a collector that caches a failed fetch will show empty data until restart).
2. Bind to `127.0.0.1`. If the laptop needs it, append the port to `~/.config/server-link/ports` and
   `systemctl --user restart server-link` (the port must be FREE on the laptop first).
3. Copy the unit into `~/code/linux-setup/server/systemd/` and commit (the server must be rebuildable).
4. If a laptop copy existed: `systemctl --user disable --now` it there (rule 2).
5. **ServerScreen** (the server's own screen) lists running user services with CPU/RAM automatically in its
   SERVER panel; if yours is noise, add it to `HIDE_UNITS` in `~/code/MyProjects/ServerScreen/server.py`.
   If it is a PROJECT (has users or money), make sure its numbers reach The Dashboard (`dash ...`) and money
   reaches the Dashboard revenue table or the Money War (`contest`), because the screen reads only those;
   a new project scene is added in `ServerScreen/web/index.html` + `server.py` (real numbers only: real people,
   real users, real money; never page views or internal counters; every project leads with money earned).
   Deploy ServerScreen like any project and `ssh server 'systemctl --user restart server-screen'`.
   Its bottom-right "Running now" list shows every project with one live word (auto from services and
   `claude agents`; add auto rules in `AUTO_NOW` in server.py). Any Claude sets its own word with
   `server-now <project> <word> [detail] [--ttl 2h]` / `--clear` (POST :7800/api/now, works from the laptop too).
6. Report: `dash milestone fleet "<what moved>"`, and a line in `~/fleet-staging/PROGRESS.md`.
7. Anything that pops a GUI (`notify-send`, `zenity`) on the server is forwarded to the laptop screen
   through `~/bin/laptop-gui` symlinks; don't rely on it for anything critical, alert via WhatsApp instead.

## Claude on the server

- It uses a COPY of the laptop's main login (his choice). If either machine suddenly demands `/login`,
  re-copy: `scp ~/.claude/.credentials.json server:.claude/` (or the reverse, whichever still works).
- `server-claude-sync.timer` (every 5 min) copies CLAUDE.md, settings, skills, commands, prompts, statusline
  and Kit to the server and syncs memory both ways, so server Claudes follow the same rules.
- `/delete` (`bin/claude-c-delete`, symlinked to `~/bin` on both machines) deletes a chat: it stops the session, moves the transcript, sidecar, job folder,
  per-chat state, prompt-history lines and board entries into `~/.claude/chat-trash/<date>-<id8>/` (0700) on the machine that holds them, and asks the other
  machine over ssh to do the same with its copy or mirror. `claude-c-delete list|restore <id>|purge`; `claude-c-delete-purge.timer` (daily, both machines)
  removes copies older than 30 days. The trash is excluded from `home-backup`, and each delete is also scrubbed from that machine's restic repository
  (`claude-c-delete scrub`: `rewrite --forget --exclude` of the chat's paths after a dry run that must list only those paths, then `prune --max-unused 0`;
  queued in `chat-trash/pending-scrub.json`, never run while a backup holds its lock, prune waits for an unmetered link and a first completed backup). It is private: see the rule in `~/.claude/CLAUDE.md`. Tests: `tests/test-claude-c-delete.sh`.
- Server chats appear on the claude-c board as `[srv]`; `n` then `s` starts one on the server; Enter attaches
  over ssh; Ctrl+Z detaches and it keeps running; `B` reopens a chat with permission checks off.

## The server's screen

tty1 autologins and runs `~/bin/server-kiosk` (cage + chromium kiosk on http://127.0.0.1:7800).
Keys on the server's keyboard: `b` sleep/wake (backlight), `←` `→` previous/next slide, nothing else.
Ctrl+Alt+F2 gives a normal console. Disable the kiosk with
`touch ~/.config/server-kiosk-off` on the server.
`kiosk-watchdog.timer` (every minute, code in `ServerScreen/bin/kiosk-watchdog`) kills cage when the page has not called
server.py for 3 min (chromium's renderer wedged for 5 days once, 11 to 16 Oct 2026); tty1 then relogs and restarts the kiosk. Log `~/.local/state/kiosk-watchdog.log`.

## grandpa (the second server)

Late grandpa Chaim's ThinkPad E570 (GTX 950M), Ubuntu 26.04 on its NVMe since 2 Oct 2026.
- Reach it: `ssh grandpa` (laptop `~/.ssh/config`: user eitan, key `~/.ssh/id_ed25519_fleet`, NOPASSWD sudo,
  `HostKeyAlias grandpa`). Today that is home WiFi `192.168.68.69` (DHCP, may move: find it with
  `nmap -p22 --open 192.168.68.0/22` and `ssh -i ~/.ssh/id_ed25519_fleet eitan@<ip> hostname`).
  Tailscale is installed but logged out; after `sudo tailscale up --hostname grandpa` switch HostName to its 100.x IP.
- Claude: `claude-account-grandpa [list|whoami|use|add <name>]` (`~/.local/bin/claude` + claude-account there).
- Runs: the backup of its 1 TB disk to Drive (system units `grandpa-pack`, `grandpa-stallguard`, logs in
  `~/grandpa/logs/main.log`). The 1 TB WD disk (`/dev/sda`, serial WD-WXM1A5731ZTT) holds his files: kernel
  read-only (`hdd-readonly.service`) and mounted ro at /mnt/data. NEVER write to it or wipe it.
- Screen: little's ServerScreen half a cycle ahead (`?role=grandpa`, tunnel `grandpa-screen-tunnel`), with its own
  SERVER panel and Running now list from a local `server-screen-local` (:7801). Files: `server/grandpa/`.
  `kiosk-watchdog.timer` there runs `kiosk-watchdog grandpa` (same 3 min rule, watches the grandpa role).

## Never mass delete (after the 15 Nov 2026 wipe)

- On 15 Nov 2026 `chat-move laptop`, run on the server from the non-git `~/code/Technion/Research`, took that folder as the
  project root and ran `rsync --delete` from a partial copy: 6 of the laptop's 8 folders there were wiped.
- `chat-move` now lives in `bin/chat-move` (`~/bin/chat-move` is a symlink on both machines). It never deletes, keeps every
  file it overwrites in `~/.local/state/chat-move/backups/<date>-<id8>/` on the receiver, dry-runs first and ABORTS if the
  receiver has top-level entries the sender lacks or more than 25 files would be overwritten (`--force` only after his yes),
  refuses a non-git root unless `--cwd` names it (and refuses a non-git parent of several repos even then), and remembers the
  excludes per chat so the way back is symmetric. Tests: `tests/test-chat-move.sh` (run on the server, throwaway trees in /tmp).
- `~/.claude/hooks/delete-guard.py` (source `claude/hooks/delete-guard.py`, PreToolUse on Bash, both machines; hooks are now
  copied by `server-claude-sync`) blocks `rsync --delete*`, `rclone sync/bisync/purge`, `git clean -f` with `-d`/`-x`, and
  `rm -r` of `~`, `~/code`, `~/code/*`, `~/code/*/*`, unless the command carries `# I-CHECKED-DRY-RUN`. Tests: `claude/hooks/test-delete-guard.sh`.
- `server-claude-sync` still mirrors skills/commands/prompts with `--delete`, but every file it removes or replaces on the server
  is kept there in `~/.local/state/server-claude-sync/replaced/<date>/`, and it skips the mirror if the laptop's skills dir looks wiped.

## Backups (since 15 Nov 2026)

- `home-backup` (`bin/home-backup`, both machines) = restic (encrypted, deduplicated snapshots) to Google Drive through rclone:
  laptop -> `gdrive:Backups/restic-laptop` (paths `backup/laptop.paths`: ~/code, ~/.claude, ~/bin, ~/.config, ~/.ssh,
  ~/.local/bin, ~/fleet-staging, Documents, Desktop, Pictures; excludes `backup/laptop.excludes`),
  server -> `gdrive:Backups/restic-server` (its whole home minus `backup/server.excludes`).
- Timers (units in `systemd-user/` and `server/systemd/`): `home-backup.timer` daily (laptop 13:00, server 03:30, Persistent),
  `home-backup-check.timer` weekly (`restic check` with a 1% data sample; alerts if no successful backup for 3 days).
  Retention: 7 daily, 4 weekly, 6 monthly.
- Passwords: `~/.config/restic/laptop.pass` and `~/.config/restic/server.pass` (0600). BOTH files are on BOTH machines,
  so either machine can open either repository. A third copy belongs in his password manager.
- Profiles: `~/.config/restic/<laptop|server>.env` (repo, password file, cache dir, rclone path, upload cap 3000 KiB/s on the server).
  The server uses rclone 1.74 at `~/.local/lib/rclone-1.74/rclone` (copied from the laptop): the system rclone 1.60 hangs as restic's backend.
- A failed run shows a popup and the word `failed` for `backup-laptop` / `backup-server` in the server screen's Running now list
  (26 h). Log `~/.local/state/home-backup/<profile>.log`; `home-backup status` shows snapshots and the last success.
- Restore: `home-backup restic restore latest --host laptop --include /home/eitan/code/X --target /tmp/restore`
  (or `home-backup restic mount /tmp/m`). Proof the repo works: `home-backup restore-test`.
- **Room siren: `room-siren`** (user unit on the server AND the laptop, both on purpose; code laptop `~/code/MyLittleProjects/RoomSiren`, 2 Jan 2027).
  A Home Front Command alert for Netanya West = loud siren and red-white screens. SAFETY: never stop, mute or freeze it; after touching sound, the kiosk
  or blackout-screens run `room_siren.py quiet`. Loud `test` only when he asks.
- **Full copy by parts: `drive-snapshot`** (`bin/drive-snapshot`, both machines, 2 Jan 2027). `home-backup` still has never finished, so this
  sends the whole machine as tar+zstd in 500 MB parts to `gdrive:Backups/<laptop|server>-2027-01-02/`. Unit `drive-snapshot`,
  `drive-snapshot status`, log `~/.local/state/drive-snapshot/log`; finished groups have a marker in `done/`, so starting it again continues.
  Restore is in the script's header (group `secrets` is encrypted with the restic password). No chats in it, on purpose.
  While it runs on the laptop, `~/.config/restic/laptop.HOLD` pauses `home-backup`; the unit removes the hold at its end.
- Laptop HOLD (15 Nov 2026): `~/.config/restic/laptop.HOLD` makes the daily laptop run a no-op while a disk-level undelete may
  still run on /home, and restic's cache sits in RAM (`RESTIC_CACHE_DIR=/tmp/restic-cache` in `laptop.env`). `home-backup start-first`
  lifts the hold and starts the first full run; afterwards set the cache to `/home/eitan/.cache/restic`.
- **`kit-backup`** (`bin/kit-backup`, runs on the SERVER, `kit-backup.timer` 01:30, before home-backup, since 1 Jan 2027) = the small backup that does not depend on
  Google behaving: restic writes to the server's disk (`~/.local/share/kit-backup/repo`), then the finished files are copied to the laptop
  (`~/.local/share/kit-backup/server-repo`) and to `gdrive:Backups/kit-core-server`, and a refused upload is simply repeated. Holds: Claude's memory,
  Kit's notes, skills, hooks, settings by name (never a browser profile), keys, relay state, the WhatsApp database, and every laptop project whose
  commits are not on GitHub (`laptop-git`: a mirror, or only the unpushed commits, without files over 5 MB when those pass 300 MB) with its loose files and signing keys (`laptop-files`; a project
  with over 300 MB of loose files is skipped and named in the log). NOT in it: chats (a deleted chat must leave every backup), photos, videos, big renders.
  Password: `server.pass`, on both machines. `kit-backup status`, `kit-backup test` (restores the memory from Drive and compares). It never deletes.
- git bundle of `robot_knot_tying` (all refs, 15 Nov 2026): server `~/backups/git-bundles/`, Drive `Backups/git-bundles/`.

## Plans, history, rollbacks

`~/fleet-staging/SERVER-PLAN.md` (the plan), `~/fleet-staging/PROGRESS.md` (what moved, with rollbacks),
`~/fleet-staging/*-cutover.sh` / `*-rollback.sh`.

- **/tmp scratch cleanup (26 Sep 2026):** server crontab entry `# claude-scratch-clean` deletes files older than 2 h under /tmp/claude-1000/*MinecraftArena-runs* every hour (xx:17). /tmp is tmpfs, and the arena bots' headless claude sessions leaked 2.5 GB of cached camera frames into RAM. The Minecraft chat confirmed nothing reads them after a chapter (15-25 min).
- **zram swappiness 180 (26 Sep 2026):** /etc/sysctl.d/99-zram-swappiness.conf on the server so idle pages compress into the 7.7 GB zram before renders get frozen. Undo: delete the file and `sudo sysctl vm.swappiness=60`.
- **Root reserve 5% -> 2% (29 Oct 2026):** the server's disk hit 100% (0 bytes free for user services; MinecraftArena alone is 106 GB, `runs/` 68 GB) while installing the VPN jump host. `sudo tune2fs -m 2 /dev/nvme0n1p2` freed ~7 GB for users without deleting anything. Undo: `sudo tune2fs -m 5 /dev/nvme0n1p2`. The real fix is clearing old MinecraftArena runs/out (his call).
- **Disk full again 15 Nov 2026** killed the WhatsApp bot 05:09-13:45 ("failed to store sender key ... database or disk is full"; every unit still active). Reserve now 1% (`sudo tune2fs -m 1`). Guard added: `server-disk-guard.timer` (every 10 min, `bin/server-disk-guard`) prunes only regenerable caches below 20G free and alerts in My Claude + laptop popup (daily under 20G, every 2h under 8G). The WhatsApp doctor also alerts when bridge sends fail (check 8). Log `~/.local/state/server-disk-guard/log`.
- **Parking on Drive (29 Dec 2026):** leftovers leave the server with `drive-park park [--tar] PATH...` (bin/drive-park): upload to `gdrive:Backups/server-parked/`, checksum check, then the local copy is removed. `drive-park.timer` (daily 12:30, server) deletes from Drive what nobody used for 30 days. Get something back with `drive-park list` / `drive-park restore NAME`, never a plain download (that is not counted as use). State and log in `~/.local/state/drive-park/`.

## Laptop <-> server link (why server chats can lag)

- Home internet is behind the ISP's carrier NAT (router WAN `100.84.23.159`, outside UDP `147.235.196.120`), so a
  router port forward or UPnP can never make the server reachable from outside. TechPublic WiFi is a strict
  (symmetric) NAT. Together: from the Technion, Tailscale is ALWAYS relayed through a DERP in Germany, about
  150-250 ms per round trip at best, worse when TechPublic is lossy. Check with `tailscale ping 100.85.207.11`.
- Never let a bulk copy hog that relay: the transcript mirrors (`server-chats-sync`, `quota-budget`) use
  `rsync --append --bwlimit=96`. A big copy at full speed made every keystroke in a server chat wait behind it.
- The only real fixes (not done): a public IP from the home ISP (then UPnP gives a direct link), or a small
  public VPS near Israel as a Tailscale peer relay. Asked Bezeq 4 Nov 2026: no free CGNAT removal, only a
  fixed IP at 15.10 NIS/month; Eitan spends no money on this, so declined. Oracle free tier sign-up failed for him.
- If `ssh server` hangs but `ssh -o ControlPath=none server` works, the shared master is wedged:
  `systemctl --user restart ssh-mux-server`.

- **bezeq-watch (STOPPED 4 Nov 2026, Eitan handles Bezeq himself; timer disabled):** `bezeq-watch.timer` (every minute) runs `server/bin/bezeq-watch`, which chats
  with Bezeq's WhatsApp (972506777700) via `claude -p --model sonnet` to get the home line off CGNAT (free public IP),
  asks Eitan in his WhatsApp self-chat (never My Claude) when it needs a detail, and disables itself once
  `tailscale debug portmap` shows a public router address. State + conversation: `~/.local/state/bezeq-watch/`.

## If the server dies: its chats are already on the laptop

`server-chats-sync` mirrors every server transcript to `~/.claude/remote/server/projects/<dir>/<id>.jsonl` every 15 s
(read-only, MinecraftArena bot runs skipped). To revive one on the laptop: copy the file into
`~/.claude/projects/<same dir>/`, then `cd <its cwd> && claude --resume <id>`.


## WiFi stability (15 Nov 2026)
The server has the same Intel AX201 as the laptop. With WiFi power save on, it lost the AP (beacon loss,
"ssid-not-found") for 1 to 2 minutes at a time, which froze every ssh/mosh session and dropped p81.
Applied on the server: `/etc/NetworkManager/conf.d/zz-wifi-powersave-off.conf` (from `wifi/`, live via
`iw dev wlo1 set power_save off`) and `/etc/modprobe.d/iwlwifi-server-stability.conf` (power_save=0,
uapsd_disable=1, regdom IL; next boot). `disable_11ax` is NOT set: no firmware crashes seen on the server.
If drops continue, check `sudo journalctl -k | grep -E "BEACON-LOSS|deauth|Microcode"` first; a cable is the real cure.
DNS after a VPN drop (15 Nov 2026): the Perimeter81 helper leaves wlo1's DNS on the VPN's DNS server (10.250.x),
dead once the tunnel drops or reconnects with a new one, so the server loses all DNS (Claude: "can't reach the API").
Repaired automatically by `/etc/NetworkManager/dispatcher.d/60-dns-fallback` (source `server/networkmanager/`) on
every network change and by `dns_fallback` in `vpn-watch` every 2 min: wlo1 goes back to the DHCP DNS.
