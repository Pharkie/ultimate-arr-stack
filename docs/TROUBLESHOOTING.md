# Troubleshooting

## Gluetun: Harmless Log Noise on Startup

**Symptom:** A scary-looking line in `docker logs gluetun` even though the VPN appears to be working:

```
INFO  [healthcheck] listening for ICMP packets: not permitted: you can try adding NET_RAW capability to resolve this; permanently falling back to plain DNS over UDP checks
```

**Cause:** Non-fatal. Gluetun's healthcheck wants to ping; we drop `NET_RAW` for security, so it falls back to DNS lookups (still a valid health signal).

> **Not the same thing:** `open /tmp/gluetun/ip: permission denied` (or `clearing public IP data: permission denied`) is **not** noise. It means gluetun lacks `DAC_OVERRIDE`, which the compose file has added back since v1.10.0; without it `/v1/publicip/ip` returns nothing. `git pull`, then recreate gluetun and its dependents ([After a Gluetun RECREATE](#after-a-gluetun-recreate-not-just-a-restart-docker-restart-cannot-save-you)).

**Confirm the VPN is actually working:**
```bash
# Should print your VPN exit IP, NOT your home IP
docker exec gluetun wget -qO- https://ifconfig.me
```

If that shows a different IP from your home connection, gluetun is fine — leave the warnings alone. If it shows your real IP (or times out), see the gluetun logs for `tunnel down`, `auth failed`, or the container restarting — those are the actual failure modes worth chasing.

## VPN: No Server Answers (Expired Subscription, Revoked Key or Blocked UDP)

**Symptom:** Several notices arrive at once and none of them names a cause: Uptime Kuma's *VPN Check is down* and *qBittorrent is down*, Sonarr's *All indexers are unavailable*, Sonarr and Radarr's *Unable to communicate with qBittorrent*, and later a stuck-request notice blaming indexer backoff. gluetun is `unhealthy`, and `docker logs gluetun` repeats this every six seconds or so, usually with a different server each time:

```
INFO [wireguard] Connecting to 81.19.208.109:51820
INFO [wireguard] Wireguard setup is complete. Note Wireguard is a silent protocol and it may or may not work, without giving any error message. ...
WARN [vpn] restarting VPN because it failed to pass the healthcheck: startup check: all check tries failed: ... dial tcp4 1.1.1.1:443: i/o timeout ...
```

`check-vpn.sh` names the cause, and so does Kuma's *VPN Check is down* notice if `VPN_CHECK_PUSH_URL` is set ([UTILITIES.md](UTILITIES.md#the-vpn-check-and-why-it-is-a-push-monitor)):

```
FAIL  No VPN server has answered for 25 h across 7 servers (14,035 attempts). Most likely the Surfshark subscription has expired or the WireGuard key was revoked: check my.surfshark.com. If the account is active, check that outbound UDP 51820 is not blocked. ...
```

**Cause:** No server sends anything back. WireGuard returns no error, so from inside the stack an expired subscription, a key the provider has revoked, and outbound UDP blocked somewhere between the NAS and the internet look identical: the tunnel sends and never receives.

```bash
docker exec gluetun ip -s link show tun0    # RX bytes 0 on the current attempt
docker logs gluetun 2>&1 | grep -o 'Connecting to [0-9.:]*' | sort | uniq -c   # every server, each failing
```

That message is from a real outage: the subscription had lapsed, and gluetun tried every server in its country for 25 hours before anyone looked.

**Fix:**
1. Check the account on the provider's site (Surfshark: my.surfshark.com) and renew it if it has lapsed.
2. If the account is active, check that nothing between the NAS and the internet blocks outbound UDP to the server port (51820 for WireGuard on most providers): a router firewall change, a new router, the ISP.
3. If it still fails ten minutes after renewing, the key may not have survived the lapse. Make a new one (Surfshark: VPN → Manual setup → Router → WireGuard), put it in `WIREGUARD_PRIVATE_KEY` in `.env`, and recreate gluetun and its dependents ([After a Gluetun RECREATE](#after-a-gluetun-recreate-not-just-a-restart-docker-restart-cannot-save-you)).

**Leave gluetun retrying. Don't stop it or restart it.** The retry is how it heals: once the account works again, the next attempt gets an answer, and the services behind it keep their network because gluetun's container never restarted. In the outage above, the first attempt after the renewal connected half a second after it started, with the same key. A restart reconnects to the same servers with the same key, so it fixes nothing, and it costs the dependents their network namespace ([below](#apps-unreachable-after-a-vpn-reconnect-stale-network-namespace)).

**Not this:** if the host can't get out either, `check-vpn.sh` says "The NAS's own connection is failing too" instead: look at the internet connection and DNS, not the VPN. If one server has failed for minutes and gluetun has tried no other, the server selection allows only that server; widen it, or bounce gluetun onto another ([Throttled VPN Exit Server](#indexers-all-slow--intermittently-failing-throttled-vpn-exit-server)).

## Indexers: New Releases Never Grab (VPN Exit Country Blocked)

**Symptom:** A monitored episode/movie that is clearly out (aired days ago) never gets grabbed. Sonarr/Radarr history is empty for it, nothing is in the queue, and an interactive search returns **0 releases**. Prowlarr health shows `Indexers unavailable due to failures for more than 6 hours: EZTV` (or another indexer), and that indexer is auto-disabled.

**Cause:** The VPN exit is in a country that legally blocks the indexer. `.env.example` used to default to `VPN_COUNTRIES=United Kingdom` (it's `Netherlands` now), and the UK now serves Cloudflare-level legal blocks for several public torrent indexers. The block returns **HTTP 451** with a body like:

```
In response to a legal order, Cloudflare has taken steps to limit access
to this website through Cloudflare's pass-through security and CDN services
within United Kingdom.
```

Prowlarr (and all `*arr` indexer traffic) rides the gluetun tunnel, so every query exits through the blocked country. EZTV — the indexer most likely to carry a niche/new TV release — is the usual casualty.

**Diagnose:**
```bash
# 1. Confirm the VPN exit country
docker exec gluetun wget -qO- https://ipinfo.io/json   # look at "country"

# 2. Test the failing indexer in Prowlarr (id 3 = EZTV here; GET /indexer to list ids)
PK=<prowlarr-apikey>
curl -s -X POST "http://localhost:9696/api/v1/indexer/test?apikey=$PK" \
  -H "Content-Type: application/json" \
  -d "$(curl -s http://localhost:9696/api/v1/indexer/3?apikey=$PK)"
# "UnavailableForLegalReasons" / 451 in the error = legal block, not a dead indexer

# 3. Which indexers are in backoff
curl -s "http://localhost:9696/api/v1/indexerstatus?apikey=$PK"
```

**Fix — switch the VPN exit out of the blocking country:**
```bash
cd /volume1/docker/arr-stack
cp .env ".env.bak-$(date +%Y%m%d-%H%M%S)"          # .env is gitignored — edit on the NAS
sed -i 's/^VPN_COUNTRIES=United Kingdom$/VPN_COUNTRIES=Netherlands/' .env

# Recreate gluetun AND every container sharing its network namespace
# (prowlarr, qbittorrent, sabnzbd, flaresolverr — all bounce together)
docker compose -f docker-compose.arr-stack.yml up -d

# Verify the new exit + that the indexer is reachable again
docker exec gluetun wget -qO- "https://eztvx.to/api/get-torrents?limit=1"   # HTTP 200 = unblocked

# Clear the indexer backoff so Prowlarr queries it again (disable then re-enable)
DEF=$(curl -s "http://localhost:9696/api/v1/indexer/3?apikey=$PK")
echo "$DEF" | python3 -c 'import sys,json;d=json.load(sys.stdin);d["enable"]=False;print(json.dumps(d))' \
  | curl -s -X PUT "http://localhost:9696/api/v1/indexer/3?apikey=$PK" -H "Content-Type: application/json" -d @-
echo "$DEF" | curl -s -X PUT "http://localhost:9696/api/v1/indexer/3?apikey=$PK" -H "Content-Type: application/json" -d @-
```

Surfshark's WireGuard key is account-wide, so changing only `VPN_COUNTRIES` is enough — gluetun picks a server in the new country with the same key. No new config from Surfshark is needed. The VPN only covers the download stack (qBittorrent, SABnzbd, Prowlarr, FlareSolverr), **not** Jellyfin, Sonarr or Radarr, so a non-UK exit has no downside for playback. Leave it on a non-blocking country (e.g. Netherlands) to avoid recurrence; revert with the `.env` backup if ever needed.

> **Diagnostic gotcha — Prowlarr masks API keys.** `GET /api/v1/indexer/<id>` returns indexer secrets as a short placeholder, **not** the real key. If you curl an indexer's newznab API directly using that masked value you'll get `<error code="102" description="Empty API Key"/>` and zero results — which looks like a dead indexer but isn't. Prowlarr's own searches use the real key (32 chars for NZBgeek). Read the real value from `prowlarr.db` (`Indexers.Settings` JSON) before testing by hand, or just trust Prowlarr's search rather than a manual curl.

## Indexers: All Slow / Intermittently Failing (Throttled VPN Exit Server)

**Symptom:** Searches feel broken but nothing is hard-down. An interactive search or `GET /api/v1/search` takes **~50s** instead of a second or two. Per-indexer tests are slow (10s+) or return **HTTP 500**, and the slowness hits *everything* riding the tunnel at once — including reliable paid indexers like NZBgeek that should never be slow. Crucially, this is **not** a 451/legal block, and `GET /api/v1/indexerstatus` may show **0 failures** because nothing has crossed the 6-hour auto-disable threshold yet. The web UIs of VPN-protected services (Prowlarr/qBittorrent) also feel laggy and jittery (response times jumping 10ms → 4s).

This can masquerade as unrelated problems: a `*.lan` service like `seerr.lan` "feeling slow" is **not** caused by this (that path is local and never touches the VPN) — but *triggering a search/request inside Seerr* is, because that call fans out seerr → Sonarr/Radarr → Prowlarr → tunnel.

**Cause:** The specific WireGuard server gluetun happened to connect to is congested or throttled (or partially degraded). The country is fine — it's just a bad server, and gluetun will sit on it indefinitely. The exit IP resolves and basic reachability works (so it's not a tunnel-down or auth failure), it's just slow. Distinct from the geo-block case above (HTTP 451), which needs a *country* change.

**Diagnose:**
```bash
PK=<prowlarr-apikey>
# Aggregate search time — the headline symptom (healthy = ~1-2s, throttled = ~50s)
time curl -s "http://localhost:9696/api/v1/search?query=ubuntu&type=search&limit=5" -H "X-Api-Key: $PK" >/dev/null

# Per-indexer latency — throttled = several seconds each and/or HTTP 500
for id in $(curl -s "http://localhost:9696/api/v1/indexer" -H "X-Api-Key: $PK" | python3 -c 'import sys,json;[print(i["id"]) for i in json.load(sys.stdin)]'); do
  cfg=$(curl -s "http://localhost:9696/api/v1/indexer/$id" -H "X-Api-Key: $PK")
  code=$(printf '%s' "$cfg" | curl -s -o /dev/null -w '%{http_code} %{time_total}s' -X POST "http://localhost:9696/api/v1/indexer/test" -H "X-Api-Key: $PK" -H "Content-Type: application/json" --data-binary @-)
  echo "indexer $id: $code"
done

# Confirm the exit IP (note it, so you can verify it changes after the restart)
docker exec gluetun wget -qO- https://ipinfo.io/ip
```

**Fix — bounce gluetun onto a fresh server (same country, no `.env` change):**
```bash
cd /volume1/docker/arr-stack
docker restart gluetun                       # reconnects to a *different* server with the same key
# Wait for healthy (~50s), confirm the exit IP changed:
docker inspect -f '{{.State.Health.Status}}' gluetun
docker exec gluetun wget -qO- https://ipinfo.io/ip

# REQUIRED: restart every container sharing gluetun's network namespace.
# Restarting gluetun alone severs their networking — they go dead (empty/000 responses)
# until bounced too.
docker restart prowlarr qbittorrent sabnzbd flaresolverr   # gluetun-recover does this if you run the utilities
```

Re-run the aggregate search to confirm it's back to ~1-2s. (Observed 2026-06-19: a throttled NL server gave a 54s search with two indexers at HTTP 500; `docker restart gluetun` + bouncing the dependents dropped it to **1.2s**, no config change.) If the new server is *also* slow, restart gluetun again to roll the dice on another. Only switch `VPN_COUNTRIES` (the section above) if you actually see HTTP 451 — that's a different problem.

## Indexers: All Unavailable Every Monday Morning (UGOS Docker Auto-Update)

**Symptom:** Early on a Monday, Sonarr and Radarr report **"All indexers are unavailable due to failures"**. Their logs show `Connection refused (gluetun:9696)`, and `docker ps` has **no `prowlarr` container at all** (or no `qbittorrent` / `sabnzbd`). A few hours later it is back, because the nightly backup's safety net ran `docker compose up -d` for whatever was missing. So it looks like a transient indexer blip, not a deleted container.

**Cause:** the UGOS Docker app's own image updater. With **Update detection** and **Update as scheduled** on (weekly, Monday 04:00 by default), UGOS pulls any image whose tag was re-pushed upstream, **removes the old container**, and creates a new one from its saved settings. That create always fails for containers with `network_mode: "service:gluetun"`:

```
failed to create new container: ... conflicting options: port exposing and the container type network mode
```

The old container is already gone by then. The containers it *can* rebuild (traefik, gluetun-recover, sonarr, …) are recreated outside compose, which is what later makes `docker compose up -d --dry-run` want to recreate them. If it ever did this to gluetun, the whole VPN side would go down with it. (Observed 2026-10-12: Prowlarr missing 04:00–06:02. The same log showed it had already deleted qBittorrent, SABnzbd and Prowlarr on earlier Mondays.)

**Fix:** UGOS **Docker** app → **Management** → **Image update** → untick **Update detection** → **Apply**. This stack pins image versions in its compose files; update them through the repo and compose, never through UGOS.

**Restore anything it deleted** (dry-run first; see [After a Gluetun RECREATE](#after-a-gluetun-recreate-not-just-a-restart-docker-restart-cannot-save-you)):
```bash
cd /volume1/docker/arr-stack
docker compose -f docker-compose.arr-stack.yml up -d --dry-run prowlarr 2>&1 | grep -iE 'recreate|creat'
docker compose -f docker-compose.arr-stack.yml up -d prowlarr
```

**See what UGOS did:** its update runs are logged in a root-only SQLite database:
```bash
sudo sqlite3 -readonly /volume1/@appstore/com.ugreen.docker/db/docker_info_log.db \
  "select created_at, content from docker_log order by id desc limit 30;"
```

## Apps Unreachable After a VPN Reconnect (Stale Network Namespace)

> **Note (v1.7.23):** Sonarr and Radarr were moved off the VPN onto the bridge, so they are **no longer affected** by this — a gluetun restart can't strand them. This section now applies only to the remaining VPN-bound apps: **qBittorrent, SABnzbd, Prowlarr, FlareSolverr**.

**Symptom:** After gluetun restarts (VPN reconnect, server switch, or container recreate), some VPN-bound apps go unreachable from the rest of the stack even though `docker ps` shows them **Up (healthy)**. Classic tells: Prowlarr reporting FlareSolverr down, or Sonarr/Radarr unable to reach their download clients (grabs not starting). The affected container answers fine on its own `localhost` but refuses connections from anything else.

**Cause:** These services use `network_mode: "service:gluetun"`, so they share gluetun's network namespace. When gluetun restarts, that namespace is destroyed. Two things can happen to each dependent:
- It is SIGKILLed and stays **Exited** (docker can't rejoin a vanished namespace), or
- It keeps **running as a zombie** on the dead namespace — alive on `127.0.0.1`, invisible to the network, and its localhost healthcheck still passes so it shows green.

The second case is the nasty one: everything *looks* fine. `deunhealth` won't touch it (it's not unhealthy) and an exited-only watcher misses it.

**Auto-recovery (built in):** The `gluetun-recover` watcher handles both cases. On every gluetun `health_status: healthy` event it restarts any `gluetun.dependent=true` container that is Exited **or** whose `StartedAt` predates gluetun's current start (a stale-namespace zombie). No action needed — give it ~30-60s after gluetun goes healthy.

**Verify / manual fix if ever needed:**
```bash
# Any dependent started BEFORE gluetun is a stale zombie:
g=$(docker inspect -f '{{.State.StartedAt}}' gluetun | cut -c1-19); echo "gluetun: $g"
for c in qbittorrent sabnzbd prowlarr flaresolverr; do
  echo "  $c: $(docker inspect -f '{{.State.StartedAt}}' $c | cut -c1-19)"
done
# Confirm reachability through the shared namespace:
docker exec seerr   wget -qO- http://gluetun:9696/ping   # prowlarr -> {"status":"OK"}
docker exec prowlarr wget -qO- http://127.0.0.1:8191/    # flaresolverr -> "ready" (use 127.0.0.1, it's IPv4-only)

# Manual recovery (gluetun-recover does this automatically):
docker restart qbittorrent sabnzbd prowlarr flaresolverr   # or whichever started before gluetun
```

## Torrents Stall Forever at 0% / `metaDL` (qBittorrent Not Bound to the Tunnel)

**Symptom:** Every *new* torrent sits at 0% indefinitely — days, not hours — with `seeds=0 peers=0`, while magnets never resolve metadata (`metaDL`). Sonarr's queue shows `qBittorrent is downloading metadata`. Everything else looks perfectly healthy: qBittorrent is `Up (healthy)`, the WebUI loads, gluetun is `healthy`, indexer searches return plenty of releases, and **usenet downloads keep working normally**. Checking the trackers on a stuck torrent shows every announce failing:

```
udp://tracker.openbittorrent.com:6969   Operation not permitted
http://tracker.opentrackr.org:1337      timed out
```

**Cause:** qBittorrent shares gluetun's network namespace, which contains four interfaces — `lo`, `eth0` (172.20.0.0/24 bridge), `eth1` (vpn-net) and `tun0` (the WireGuard tunnel). If no interface binding is configured, libtorrent announces from *every* address it can see. Gluetun's OUTPUT chain is `policy DROP` and only permits `eth0` traffic to local subnets, so every announce sourced from `eth0`/`eth1` is dropped with `EPERM` — surfacing as `Operation not permitted`.

**Nothing leaks** — this is the kill-switch working exactly as designed — but nothing works either. No announce escapes, no peers are found, and the swarm is unreachable.

Two things make this hard to spot:
- **Usenet is unaffected.** SABnzbd talks plain HTTPS over the tunnel and never needs a peer connection, so it keeps importing happily. Only titles that fall back to torrents expose the fault.
- **Every healthcheck passes.** The WebUI answers on localhost and the container's own health probe succeeds, so nothing goes red and `deunhealth` never fires.

**Diagnose:**
```bash
# 1. Confirm the binding is empty (the fault) rather than tun0 (correct)
docker exec qbittorrent grep -i Interface /config/qBittorrent/qBittorrent.conf
# Expect: Session\Interface=tun0 and Session\InterfaceName=tun0
# Fault:  no output at all

# 2. Confirm which addresses libtorrent is actually announcing from.
#    Look at "endpoints[].name" — if tun0's address is absent, this is the bug.
docker exec gluetun ip -o addr show | awk '{print $2, $4}'   # note tun0's IP

# 3. Prove the network itself is fine: a raw announce that lets the kernel
#    route normally should get clean tracker replies from inside the netns.
docker run --rm --network container:gluetun curlimages/curl:latest \
  -s --max-time 20 https://api.ipify.org        # should print the VPN exit IP
```

**Fix:** bind it once, and qBittorrent keeps the setting across restarts. Either:

- run `QBIT_PASSWORD='yourpassword' ./scripts/configure-apps.sh`, which sets it with your other settings, or
- in qBittorrent, Tools → Options → Advanced → **Network interface:** `tun0` → Save.

**If the setting keeps getting lost:** the container also runs `qbittorrent/custom-services.d/bind-vpn-interface`, which sets the binding again every 5 minutes. It has no password, so it works only where qBittorrent lets local calls in without one, which a new install doesn't. Its log says which you have:

```bash
docker logs qbittorrent 2>&1 | grep bind-vpn-interface
```

> **Do not "simplify" this into a `custom-cont-init.d` script that edits `qBittorrent.conf` directly.** That was tried and fails: qBittorrent rewrites the config from its in-memory state at startup, so keys written before the daemon starts are silently discarded. Verified against throwaway volumes — a pre-start script lost `Session\InterfaceName` every time, and on an existing config lost *both* keys. The WebUI API after startup is the only reliable path.

**From the command line instead:**
```bash
# Your qBittorrent web login
QBIT_USER='admin'
QBIT_PASSWORD='your_password'
curl -s -c /tmp/qb --data-urlencode "username=$QBIT_USER" --data-urlencode "password=$QBIT_PASSWORD" \
  http://172.20.0.3:8085/api/v2/auth/login
curl -s -b /tmp/qb -X POST http://172.20.0.3:8085/api/v2/app/setPreferences \
  --data-urlencode 'json={"current_network_interface":"tun0","current_interface_address":""}'
```

Then force a re-announce so stuck torrents pick up peers immediately instead of waiting for their next scheduled announce:
```bash
curl -s -b /tmp/qb -X POST http://172.20.0.3:8085/api/v2/torrents/reannounce --data "hashes=all"
```

> **Note — binding to `tun0` is deliberately fail-closed.** If gluetun ever renames or drops the tunnel interface, qBittorrent goes *silent* rather than falling back to the bridge and leaking. That is the safe behaviour, but it presents as this exact symptom. So if torrents stop dead again, check `docker exec gluetun ip -o addr show` for a `tun0` before assuming the binding is wrong.

## NEVER Use `--remove-orphans` (Multi-Compose-File Project)

This stack splits its services across several compose files (`docker-compose.arr-stack.yml`, `docker-compose.utilities.yml`, `docker-compose.traefik.yml`, …) that share **one project directory and project name**. To compose, any running container of the project that is not defined in the file you passed with `-f` is an *orphan*. So:

```bash
# DO NOT DO THIS — it deletes every container from the OTHER compose files:
docker compose -f docker-compose.arr-stack.yml up -d --remove-orphans
```

This happened for real on 2026-08-01 (~20:30 BST): a single `--remove-orphans` run removed **traefik, camera-listen, cloudflared, diun, uptime-kuma, beszel, beszel-agent, gluetun-recover, deunhealth, duc and configarr** in one stroke. Volumes and configs survived (downtime only), and everything had to be restored file by file.

The same split has a second face: **recreate a service only via the file that defines it.** Attachments and settings that live in one file are silently dropped if the container is ever brought up through another path — e.g. traefik's `traefik-lan` macvlan (its `192.168.1.11` LAN presence) exists only in `docker-compose.traefik.yml`; a traefik container created without that file comes up bridge-only and **every `.lan` URL dies while the container still reports healthy** (also observed 2026-08-01).

**Guard against it:** put `COMPOSE_IGNORE_ORPHANS=true` in `.env` (new installs have it from `.env.example`). Docker then stops suggesting the flag, and `up` refuses it. `down` doesn't: `down --remove-orphans` still deletes every container.

If you actually need to prune an orphan, remove that one container by name with `docker rm`.

### After a Gluetun RECREATE (not just a restart), `docker restart` cannot save you

Everything above assumes gluetun was **restarted** — same container, same ID. If gluetun is **recreated** (its config in the compose file drifted, so *any* `docker compose up -d`, even of an unrelated service like seerr, replaces it), the dependents' `network_mode: "service:gluetun"` still points at the **old container ID**. They are SIGKILLed (exit 137), and now `docker restart` — whether run by you or by `gluetun-recover` — fails with:

```
Error response from daemon: ... joining network namespace of container <old-id>: No such container
```

`gluetun-recover` logs this failure loudly but **cannot fix it** (it would need to run compose, which it can't). The only fix is a compose-level recreate of the dependents so they bind to the new gluetun container:

```bash
cd /volume1/docker/arr-stack
docker compose -f docker-compose.arr-stack.yml up -d qbittorrent sabnzbd prowlarr flaresolverr
```

**If the new containers sit at `Created` for minutes:** compose starts none of gluetun's group until every old container is deleted, and deleting one with a large writable layer can take minutes on a busy NAS. The VPN stack is down meanwhile: on 2026-12-23 an old FlareSolverr, running since September, took 12 minutes. `docker ps -a --filter status=created` lists them, and starting them by hand brought the stack back:

```bash
docker start gluetun
docker start qbittorrent sabnzbd prowlarr flaresolverr
```

**If that compose command hangs:** a dependent that died mid-netns-join can land in a `Dead` state that dockerd can never remove (`docker rm -f` → "removal of container is already in progress", forever). Compose then wedges trying to replace it, or leaves the replacement under a hash-prefixed name (`<id>_flaresolverr`). The only cure is a Docker daemon restart, which also clears the Dead container (observed 2026-08-01 with flaresolverr; check nobody is streaming first):

```bash
sudo systemctl restart docker    # bounces the whole stack; ~2-3 min to settle
```

**Prevention:** before any `docker compose up -d <service>` on the arr-stack file, check whether gluetun would be recreated too, and plan for the dependents:

```bash
docker compose -f docker-compose.arr-stack.yml up -d --dry-run <service> 2>&1 | grep -i recreate
```

## SABnzbd: Stuck Unpack Loop

**Symptom:** Radarr shows "Downloading" at 100% with 0 B file size. SABnzbd UI is unresponsive or Save fails. Logs show `Unpacked files []` repeatedly.

**Cause:** NZB had obfuscated filenames + par2 files but no RARs. The unpacker finds nothing to extract and retries on every SABnzbd restart, creating a new `_UNPACK_*` directory each time. Each copy is 20-50+ GB — this can silently eat TBs of disk space. The stuck post-processing loop also locks up SABnzbd's API and UI.

**Diagnose:**
```bash
# _UNPACK_ buildup = stuck unpack loop
ls -d /volume1/data/usenet/incomplete/_UNPACK_* | wc -l
du -shc /volume1/data/usenet/incomplete/_UNPACK_*

# Confirm in SABnzbd logs
docker logs sabnzbd --tail 200 2>&1 | grep "Unpacked files"
# "Unpacked files []" = nothing to unpack, stuck
```

**Fix:**
```bash
# 1. Stop SABnzbd (API will be unresponsive, must use docker stop)
docker stop sabnzbd

# 2. Delete the postproc queue to clear the stuck job
#    (The history API delete is NOT enough — the postproc queue is separate
#    and will re-trigger the loop on every restart)
docker run --rm -v arr-stack_sabnzbd-config:/config alpine rm /config/admin/postproc2.sab

# 3. Delete all failed _UNPACK_ attempts to reclaim disk space
rm -rf /volume1/data/usenet/incomplete/_UNPACK_<release_name>*

# 4. Move the actual file (in incomplete/) to the movie folder
mkdir -p "/volume1/data/media/movies/MovieName (Year)"
mv "/volume1/data/usenet/incomplete/<release>/obfuscated.mkv" \
   "/volume1/data/media/movies/MovieName (Year)/MovieName (Year).mkv"
rm -rf "/volume1/data/usenet/incomplete/<release>"

# 5. Start SABnzbd back up
docker start sabnzbd

# 6. Remove from Radarr queue (get queue ID from queue API)
docker exec radarr curl -s -X DELETE \
  "http://localhost:7878/api/v3/queue/ID?removeFromClient=false&blocklist=false&apikey=KEY"

# 7. Tell Radarr to pick up the file
docker exec radarr curl -s -X POST "http://localhost:7878/api/v3/command" \
  -H "Content-Type: application/json" -H "X-Api-Key: KEY" \
  -d '{"name":"RefreshMovie","movieIds":[MOVIE_ID]}'
```

**Prevention:** No SABnzbd setting fully prevents this. Monitor disk usage (Beszel/duc) and investigate if a movie stays at "Downloading 100%" for more than 30 minutes.

## Sonarr or Radarr: Can't Write to Its Media Folder

**Symptom:** New films or shows are requested and never download. `configure-apps.sh` says `Radarr can't write to /data/media/movies`, and Radarr's log says `Access to the path '/data/media/movies' is denied`. Jellyfin plays what is already there, and Radarr's own health page shows nothing wrong.

**Cause:** The folder's owner or permissions shut out `PUID`, the user the apps run as. It happens after moving a NAS from UGOS to Debian: UGOS had its own access rules and could leave a folder with no permissions at all (`d---------`).

**Fix:** With your own `PUID:PGID` and `MEDIA_ROOT` from `.env`:

```bash
sudo chown -R 1000:1000 /volume1/data/media /volume1/data/torrents /volume1/data/usenet
sudo chmod -R u+rwX /volume1/data/media /volume1/data/torrents /volume1/data/usenet
```

Then search again for what was requested meanwhile: in Radarr, Wanted → Missing → **Search All**. The same in Sonarr.

---

## dnscrypt-proxy: `permission denied` on Its Config (PGID Group Missing)

**Symptom:** On a new install, dnscrypt-proxy won't start. Its log shows `[FATAL] open /config/dnscrypt-proxy.toml: permission denied`, even though the repo's files belong to your user.

**Cause:** `PGID` in `.env` is a group number the NAS doesn't have. dnscrypt-proxy runs as its own user (uid 65532) and reads the toml from the repo through the group `PGID` names. UGOS shares refuse any user or group the NAS doesn't know, so with no such group the read fails.

**Diagnose:**
```bash
grep PGID .env
getent group 1000      # your PGID; no output means the group doesn't exist
```

**Fix:** In UGOS, open **Control Panel** → **User Management** → **User group**, create a group and add your user to it. Look up its number with `getent group <name>`, make sure `PGID` in `.env` matches it, then recreate dnscrypt-proxy:

```bash
docker compose -f docker-compose.arr-stack.yml up -d dnscrypt-proxy
```

## Docker: "Pool overlaps with other one on this address space"

**Symptom:** The first `docker compose up` stops with `Pool overlaps with other one on this address space`.

**Cause:** This stack uses the network ranges `172.20.0.0/24` and `10.8.1.0/24`. Docker also hands out `172.20.x.x` to other projects on its own, so one you started earlier may already have it.

**Diagnose:**
```bash
docker network inspect $(docker network ls -q) --format '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}'
```

Look for another network whose range starts with `172.20.` or `10.8.1.`. Its name usually starts with the project's name.

**Fix:** If nothing uses that network any more, delete it with `docker network rm` and its name. If a project uses it, let this stack start first:

1. In the other project's folder, run `docker compose down`.
2. In this stack's folder, run `docker compose -f docker-compose.arr-stack.yml up -d`.
3. In the other project's folder, run `docker compose up -d`. Docker gives it a different range, unless its compose file asks for that one. If it does, change it there.

## Pi-hole: Doesn't Start After Reboot

**Symptom:** After every NAS reboot, Pi-hole stays in `Exited (128)` state. All other containers start fine. Your network loses DNS resolution until you manually `docker start pihole`.

**Cause:** Pi-hole binds to `${NAS_IP}:53` (it can't use `0.0.0.0:53` because most NAS OS's run dnsmasq on `127.0.0.1:53`). If `NAS_IP` is assigned via DHCP, Docker starts before the DHCP handshake completes — the IP doesn't exist yet, the port bind fails with exit 128, and Docker's restart policy does not retry start failures (only process exits).

**Diagnose:**
```bash
# Check if Pi-hole is stopped
docker ps -a --filter name=pihole
# Look for: Exited (128)

# Check the error
docker inspect pihole --format "{{.State.Error}}"
# Look for: "listen tcp4 <IP>:53: bind: cannot assign requested address"

# Confirm your IP is from DHCP
ip -4 addr show | grep dynamic
# A line with your NAS's address = DHCP (the problem). No output = static (correct).
```

**Fix:** Set a static IP on the NAS itself (not just a DHCP reservation on your router). Use the address in `NAS_IP`.

**On a NAS** (Synology, QNAP), use its control panel's network settings. UGOS has the same setting but was seen going back to DHCP at reboot. If that happens to you, see [the next entry](#docker-ports-not-published-after-reboot-containers-running-nothing-listening) for starting the stack at boot.

**On Debian**, a wrong value can cut off SSH, so have a screen and keyboard within reach. Find your port's name (the word after `dev`) and your router's address (the number after `via`):

```bash
ip route get 1.1.1.1
sudo cat /etc/network/interfaces
```

If the file has a line like `iface enp2s0 inet dhcp`, back the file up, then open it:

```bash
sudo cp /etc/network/interfaces /etc/network/interfaces.bak
sudo nano /etc/network/interfaces
```

Replace that one line with these, using your own port name and addresses:

```text
iface enp2s0 inet static
    address 192.168.1.50/24
    gateway 192.168.1.1
```

Then check that `/etc/resolv.conf` has a `nameserver` line, and `sudo reboot`. Afterwards the check above should print nothing for that address, and `docker ps` should show pihole up.

If your port isn't in that file, another program manages it. With a desktop installed it's usually NetworkManager: run `sudo nmtui`, choose **Edit a connection**, and set **IPv4 CONFIGURATION** to **Manual**.

**Why DHCP reservation isn't enough:** A DHCP reservation on your router guarantees the same IP every time, but the NAS still *obtains* it via DHCP at boot. The DHCP handshake takes a few seconds — by which time Docker has already tried and failed to start Pi-hole. A static IP is configured directly on the NAS, so it's available the moment the interface comes up — no router involved, no delay.

**Keep the DHCP reservation too:** After switching to a static IP, keep the reservation on your router. The static IP means the NAS claims it instantly at boot; the reservation means the router won't hand out that same IP to another device via DHCP. Both together prevent IP conflicts.

## Docker: Ports Not Published After Reboot (Containers "Running", Nothing Listening)

**Symptom:** After any reboot — or a UGOS update — the whole network loses DNS, yet everything *looks* fine. `docker ps` shows Pi-hole `Up` and **healthy**. The giveaway is the `PORTS` column: it's **empty** for pihole, and nothing is listening on `${NAS_IP}:53`.

**This is not the exit-128 problem above.** There, Pi-hole is *stopped* and the cause is obvious. Here it is *running and answering nobody*, which is far harder to spot — `docker ps`, health status and the Pi-hole UI all look normal.

**Cause:** at boot the Docker **daemon** restores containers itself (`restart: always`) — compose is not involved, so no amount of `depends_on` affects it. Bindings pinned to a specific host IP fail to be established, and this Docker version logs it and starts the container anyway rather than refusing. Verified across three reboots on 2026-08-05: **the only three containers pinned to `${NAS_IP}` — Pi-hole, plus two from a neighbouring compose project — failed every time, while all 13 wildcard-bound containers were fine.** A single failed binding drops the container's *entire* mapping set, which is why Pi-hole also lost its `0.0.0.0:8081` web UI.

Pi-hole's healthcheck (`dig @127.0.0.1` *inside* the container) passes throughout, so neither `docker ps` nor `deunhealth` will ever flag this.

**Diagnose:**
```bash
docker ps --format "{{.Names}}\t{{.Ports}}" | grep pihole   # empty PORTS = not published
ss -tlnp | grep ':53 '                                      # only 127.0.0.1:53 = UGOS's own dnsmasq
dig @<NAS_IP> google.com                                    # "connection refused"
```

**Fix (permanent): run `docker compose up -d` across every stack at boot.** That reconciles each container against its compose file and re-establishes the bindings, which is precisely the step a `restart: always` misses. A one-shot systemd unit is the natural home for it.

This repo does **not** ship that script. Which stacks exist, where they live and what order they need is specific to your machine — the version that used to live here hardcoded a private inventory, which is no business of a public template. Orchestrating your own boxes is the operator's job. What is worth copying is the shape, and the four things that were learned painfully:

1. **Wait for `dockerd` inside the script**, in a loop, before doing anything. `@reboot` and systemd both fire before Docker is accepting connections.
2. **Order the stacks so DNS comes up first.** Pi-hole's file first means DNS is back ~20s after boot rather than after the full sweep, which takes ~5 minutes here.
3. **Let one stack's failure not stop the rest.** DNS matters more than a photo library.
4. **Never pass `--remove-orphans`** — see the entry above; it deletes the other compose files' containers.

DNS is back ~20s after boot (Pi-hole's stack first, deliberately); the full sweep takes ~5 minutes.

**Critical: use `Wants=`, never `Requires=` or `RequiresMountsFor=` in that unit.** The first version here used `RequiresMountsFor=/volume1` + `Requires=docker.service`. Those are *hard* dependencies: `/volume1` wasn't mounted nine seconds into boot, so systemd failed the job outright (`Job boot-compose-up.service/start failed with result 'dependency'`) and **never retried**. DNS stayed down and the unit sat `inactive (dead)` with no error visible in `systemctl status`. Make the unit wait for its own preconditions in `ExecStart` instead — UGOS mounts `/volume1` outside systemd's view, so the only reliable test is the file itself.

**A static IP does NOT fix this** (unlike the exit-128 case above). UGOS reverts the Control Panel setting to DHCP on reboot, and `/etc/network/interfaces.d/ifcfg-eth0` has declared `static` since February while UGOS's own `dhclient@eth0.service` overrides it regardless.

**Manual repair**, if you need DNS back right now — no root required, as long as your user is in the `docker` group. Run it against the DNS stack first, then the rest:
```bash
cd /volume1/docker/arr-stack && docker compose -f docker-compose.arr-stack.yml up -d
```

**Reading boot logs:** `nasadmin` must be in the `systemd-journal` group or `journalctl` silently returns nothing, which reads exactly like "no logs" rather than "no permission" — that mistake cost an hour of diagnosis. `sudo usermod -aG systemd-journal nasadmin`.

## Pi-hole: Gravity Update Fails With Empty Status

**Symptom:** Running `pihole -g` (or "Update Gravity" in the web UI) shows a blocklist with a blank status and falls back to cache:

```
[i] Target: https://raw.githubusercontent.com/.../SmartTV.txt
[✗] Status: https://raw.githubusercontent.com/.../SmartTV.txt ()
[✗] List download failed: using previously cached list
```

The empty `()` is the curl HTTP code — empty means curl never got a response. Other lists from the same domain succeed, so it isn't network or DNS.

**Cause:** A file in `/etc/pihole/listsCache/` is owned by `root` instead of `pihole`. Gravity runs as the `pihole` user and uses curl's `--etag-save` to update the etag file; if that file is root-owned, curl can't overwrite it and exits before producing an HTTP code. `gravity.sh` swallows curl's stderr (`2>/dev/null`), so the only visible symptom is the empty status. This typically comes from an old Pi-hole image version that didn't chown files back to `pihole` after running gravity as root.

**Diagnose:**
```bash
docker exec pihole ls -la /etc/pihole/listsCache/
# Files owned by root: that's the problem. Should all be pihole:pihole.
```

**Fix:**
```bash
docker exec -u root pihole chown -R pihole:pihole /etc/pihole/listsCache
docker exec pihole pihole -g   # confirm both lists succeed
```

Current Pi-hole versions chown files back to `pihole` after each gravity run, so once corrected this shouldn't recur.

## Seerr: Request Stuck for Weeks While the Release Exists (Three Naming Authorities)

**Symptom:** A Seerr request shows *Processing* (or *Partially Available*) for weeks. Seerr's log says Sonarr or Radarr accepted it. Sonarr or Radarr shows the title, healthy. Nothing is in any queue, nothing has errored anywhere, and the release is on the indexers: a Prowlarr search finds it in seconds.

**Cause:** Three services name the same programme three ways, and nothing checks that a request resolved into monitored, findable episodes. Seerr follows TMDB, Sonarr follows TVDB, and the release groups follow neither. In September 2026 ITV's two-part *70 Up* hit every failure mode at once and sat five weeks while EZTV and NZBgeek had both parts at 1080p:

1. **A TMDB *movie* entry for a TV broadcast.** Seerr sent it to Radarr. Radarr marked it available and searched every night for a film-shaped release that can never exist: zero results, zero history, zero errors, Seerr *Processing* for ever.
2. **A duplicate TMDB TV entry with no TVDB link** and a single "season 10". Seerr sent Sonarr `seasons: [10]`. Sonarr's TVDB record numbers the show's seasons by year (1964 … 2026), so season 10 matched nothing, every season stayed unmonitored, and Seerr logged "Sonarr accepted request".
3. **Release groups name it `70.Up.S10E01`**, while Sonarr knows the show as *The Up Series* with no scene mapping. Even with a season monitored by hand, Sonarr's own search returned 0.

The commonest cause turned out to be none of these. **Sonarr and Radarr only grab from their RSS sync; neither ever searches the backlog.** A release that RSS missed, because the indexer was in failure backoff that hour or the post fell outside the sync window, is never found until someone clicks Search. Two films sat 130 and 171 days with approved releases on NZBgeek since July; one `MoviesSearch` command grabbed and imported both within 30 seconds.

**Diagnose:** the daily check names each stuck request and what to do; run it by hand with the requests it judged fine included:

```bash
./scripts/check-stuck-requests.sh -v
```

For a never-grabbed title it runs the app's own release search and says which case you have: a release it would take (RSS missed it), releases it rejects (with the reasons), nothing while an indexer is in backoff (don't trust the zero), or nothing at all, sorted by a Prowlarr search for the title. Searches are spaced and capped: a burst of fifteen interactive searches put NZBgeek and EZTV into Prowlarr's five-minute backoff and every search in that window returned 0, which reads exactly like "no indexer carries it". `GET /api/v1/indexerstatus` on Prowlarr is empty when no indexer is backed off.

For one request by hand: open the title in Seerr and follow *Manage* to the Sonarr or Radarr entry it points at. In Sonarr, check which seasons are monitored and whether the requested season number exists at all. In Radarr, an empty *History* tab on an "available" movie means it has never found a single release.

**Fix:**
- *RSS missed it:* `./scripts/check-stuck-requests.sh --apply` queues the search, or click Search on the title in Sonarr or Radarr.
- *Wrong season numbering:* re-request from the TVDB-linked entry (Seerr's search often lists the show twice; the right entry carries a TVDB id and the full season list), or monitor the right season in Sonarr and search it.
- *TV broadcast in Radarr:* delete it from Radarr and from Seerr's requests, and request the series instead.
- *Indexers name it differently:* find the release in Prowlarr and push it to Sonarr, or download it and import it by hand (Sonarr → Wanted → Manual Import).

**Prevention:** `scripts/check-stuck-requests.sh --post --apply` runs daily from cron: it posts a panel notice the day a request passes its threshold (three days for TV, seven for a movie) and queues the search for anything RSS missed. Setup in [MAINTENANCE.md § Stuck Requests](MAINTENANCE.md#stuck-requests).

## Seerr: "/app/config volume mount was not configured properly"

**Symptom:** Seerr's setup wizard (or its settings pages) shows a banner: *The /app/config volume mount was not configured properly. All data will be cleared when the container is stopped or restarted.*

**Cause:** A false alarm; your data is in the `seerr-config` volume and survives restarts. Seerr's only check is whether a file called `/app/config/DOCKER` exists. The image ships that marker so a missing mount gets noticed, but Docker copies image contents into a new named volume, marker included. Up to v1.13.4 every fresh install saw the banner.

**Diagnose:**
```bash
docker exec seerr ls /app/config   # DOCKER in the list = this
```

**Fix:** From v1.13.5 the compose file deletes the marker each time Seerr starts. Pull and recreate Seerr:

```bash
git pull
docker compose -f docker-compose.arr-stack.yml up -d seerr
```

On an older checkout, delete it by hand; reload the page and the banner is gone:

```bash
docker exec seerr rm /app/config/DOCKER
```

Don't wipe the volume to fix this. A new volume gets the marker copied in again, and you lose your Seerr settings. If Seerr's web UI won't load at all, that's a different problem: start with `docker logs seerr --tail 30`.

## Jellyfin: Video Stutters/Freezes Every Few Minutes

**Symptom:** Playing large video files (especially 4K remuxes, 50-100+ GB) causes playback to freeze for a few seconds every 2-3 minutes, then resume. Happens on both Jellyfin apps and Kodi with Jellyfin plugin. Jellyfin dashboard may show "Direct Play" (no transcoding).

**Cause:** UGOS default RAID5 read-ahead is 384 KB — far too small for streaming large files. This forces the kernel to issue many small IO requests to spinning HDDs, each triggering a disk seek (5-10ms). At high bitrates (60+ Mbps for 4K remuxes), the IO queue backs up, disk utilization hits 90%+, and the stream buffer empties causing the stall.

**Diagnose:**
```bash
# Check current read-ahead (384 = too low for streaming)
cat /sys/block/md1/queue/read_ahead_kb
cat /sys/block/dm-0/queue/read_ahead_kb

# Check stripe cache (256 = default, too low)
cat /sys/block/md1/md/stripe_cache_size

# Monitor disk IO during playback (look for high %util and w_await)
iostat -x 1 5 | grep -E "Device|dm-0"
```

**Fix:** Increase read-ahead and stripe cache to allow larger sequential reads:
```bash
# Apply immediately (requires root)
sudo bash -c '
echo 4096 > /sys/block/md1/queue/read_ahead_kb
echo 4096 > /sys/block/dm-0/queue/read_ahead_kb
echo 4096 > /sys/block/md1/md/stripe_cache_size
'
```

**Make permanent:** Add a `@reboot` cron job for root (**not** `/etc/rc.local` — UGOS overwrites it on firmware updates):
```bash
# Add to root crontab (sleep 30 lets RAID finish initialising)
sudo crontab -e
# Add this line:
@reboot sleep 30 && echo 4096 > /sys/block/md1/queue/read_ahead_kb && echo 4096 > /sys/block/dm-0/queue/read_ahead_kb && echo 4096 > /sys/block/md1/md/stripe_cache_size
```

> **Warning:** Do NOT use `/etc/rc.local` for custom tuning on UGOS — firmware updates silently overwrite it. Use root crontab `@reboot` instead.

**Result:** Disk utilization drops from ~96% to ~8-15% during 4K playback. Read latency drops from 20ms to 3-7ms. Stalls eliminated.

**Note:** SSD caching will **not** help with video streaming — it only accelerates frequently re-read data, and video playback is sequential read-once.

## Memory: Unnecessary Swap With Plenty of Free RAM

**Symptom:** `free -h` shows several GB of swap used even though there's plenty of available RAM. System feels slower than expected for the amount of RAM installed.

**Cause:** UGOS default `vm.swappiness=60` tells the kernel to aggressively move inactive pages to swap (including zram) even when RAM is plentiful. This is fine for a desktop but suboptimal for a server where you want application pages to stay resident.

**Diagnose:**
```bash
# Check swappiness (60 = too aggressive for a server with plenty of RAM)
cat /proc/sys/vm/swappiness

# Check swap usage (zram = compressed RAM, not disk — but still has overhead)
cat /proc/swaps
free -h
```

**Fix:**
```bash
# Apply immediately
sudo bash -c 'echo 10 > /proc/sys/vm/swappiness'

# Verify
cat /proc/sys/vm/swappiness
# Should show: 10
```

**Make permanent:** Add to the root `@reboot` crontab (alongside RAID5 tuning if present):
```bash
sudo crontab -e
# Append to existing @reboot line, or add new:
@reboot sleep 30 && echo 10 > /proc/sys/vm/swappiness
```

> **Note:** `swappiness=10` doesn't disable swap — the kernel will still swap under real memory pressure. It just stops proactively swapping out app pages to make room for disk cache when there's no pressure.

## SSH: Post-Quantum Key Exchange Warning

**Symptom:** Every SSH connection to the NAS shows:
```
** WARNING: connection is not using a post-quantum key exchange algorithm.
** This session may be vulnerable to "store now, decrypt later" attacks.
```

**Cause:** macOS OpenSSH 10.x warns when the connection doesn't use a post-quantum key exchange algorithm (`sntrup761x25519-sha512@openssh.com`). UGOS ships OpenSSH 9.2 which supports the algorithm, but the UGOS-managed `/etc/ssh/sshd_config.d/high_crypt.conf` sets `KexAlgorithms` without it — so it's never offered to clients.

**Fix (two parts):**

1. **NAS — add a drop-in config** that loads before the UGOS-managed one:
```bash
sudo tee /etc/ssh/sshd_config.d/00-pq-kex.conf << 'EOF'
KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,diffie-hellman-group-exchange-sha256,diffie-hellman-group16-sha512,diffie-hellman-group18-sha512
EOF
sudo systemctl restart sshd
```

The `00-` prefix ensures it loads before `high_crypt.conf` (alphabetical order, first match wins in sshd).

2. **Client (Mac) — add to `~/.ssh/config`:**
```
Host your-nas.local
    KexAlgorithms sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org
```

**Verify:**
```bash
ssh -vv user@your-nas.local 'exit' 2>&1 | grep 'kex: algorithm'
# Should show: sntrup761x25519-sha512@openssh.com
```

**UGOS resilience:** The `sshd_config.d/` drop-in directory is less likely to be wiped than the main config (same principle as using `@reboot` crontab instead of `/etc/rc.local`). If a UGOS update does remove it, you'll just see the warning again — nothing breaks. The client-side config on your Mac is completely UGOS-proof.

