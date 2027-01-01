# Changelog

All notable changes to this project will be documented in this file.

## [Unreleased]

### Added
- **Traefik limits how often a stranger can guess a Jellyfin or Seerr password.** Over the Cloudflare tunnel, each address gets five tries, then one a minute. There was no limit before, and `ARCHITECTURE.md` wrongly said Cloudflare had one. Your own `vpn-services.yml` needs the new lines: see [UPGRADING.md](docs/UPGRADING.md).

### Changed
- **qBittorrent 5.3.2, SABnzbd 5.2.1, Radarr 7.1.2, Uptime Kuma 2.5.14, Beszel 0.22.** SABnzbd's update fixes several security holes.

## [1.24.0] - 2027-01-01

Two optional settings for people who don't watch on the Jellyfin app for Android TV. Without them nothing changes.

### Added
- **`CAPABLE_PLAYER=true` in `.env` says your player handles Dolby Vision Profile 5, HDR10+ and DTS 6.1.** The Jellyfin app for Android TV doesn't, so `configure-apps.sh` scores all three `-1000` and Sonarr and Radarr refuse them. An mpv-based Jellyfin client on a Fire TV Cube played them all. With the setting on, Profile 5 scores `100` (above plain HDR10, below 8.1 at `500`) and the other two `0`. `check-playback-formats.sh` reads the same line from `.env`, so its weekly cron run no longer reports those files or searches for replacements. Radarr still refuses 4K remuxes.
- **`KEEP_QUALITY_PROFILES` names quality profiles `configure-apps.sh` leaves alone.** It sets its scores in every profile, so each run undid the scores of a profile you had made yourself, and raised its upgrade-until score to 500. List the names, separated by commas, and it changes nothing in them.

## [1.23.0] - 2026-12-23

A full review of the repo, and the first time a new install was tested from start to finish: on a clean Debian 13 machine, following the guide. It found seven faults that each stopped a new install, or broke a restore or requests, and they're fixed. Every pull request now tries a fresh install, so they stay fixed.

### Fixed: installing
- **OpenVPN providers work from `.env` alone.** `OPENVPN_USER` and `OPENVPN_PASSWORD` were in `.env.example` but never reached gluetun, so Private Internet Access and every other OpenVPN provider stopped at "user is empty". `WIREGUARD_PRESHARED_KEY` (AirVPN, Windscribe) is passed too.
- **The setup guide no longer strands a first install.** It creates its own folders, sets `NAS_IP`, your user and your group before the first start (basic users were told to skip `NAS_IP`, and nothing behind the VPN started), and checks for `/dev/dri` and `/dev/net/tun`. Synology and QNAP have their own steps. I haven't tested either.
- **`configure-apps.sh` gives Usenet its 30-minute head start.** It said "already configured" without setting it. A delay you chose is left alone.
- **FlareSolverr is used.** The script added it to Prowlarr with no tag, and Prowlarr ignores one without. Put the tag `flaresolverr` on each indexer behind Cloudflare.
- **qBittorrent's temporary password is no longer saved in the other apps**, which cut them off at its next restart. The script now tests the download clients already there. If you changed the password, run it with `QBIT_PASSWORD='yourpassword'` and it updates all three apps.
- **The Seerr steps mention Default Server.** Without it Seerr approves a request and sends it nowhere.
- **`configure-apps.sh` checks that Sonarr and Radarr can write to their media folders.** After my own NAS moved from UGOS to Debian 13, the films folder had no permissions left. Radarr called it accessible, Jellyfin still played from it, and new requests went nowhere. The guide's steps for that move now cover it.
- **`check-network.sh` finds address clashes.** It names any Docker network using this stack's addresses and says how to free them.

### Fixed: backup and restore
- **The restore guide works on a new NAS.** Following it left Prowlarr with a corrupt database, and Seerr unable to write to its own files if root had made the backup.
- **A backup that isn't complete says so.** If the script can't reach Docker, finds no volumes or can't put the archive on your drive, it sends an alert and exits 1. Some of these looked like success. Old backups go only once a complete new one is in place.
- **Every app's database is copied safely while it runs.** Prowlarr, Bazarr, Seerr, Uptime Kuma and others were copied as plain files, which can give a broken copy.
- **The cron lines in the guides run.** They used `$NAS_STACK_DIR`, which cron doesn't know.

### Fixed: running
- **Apps are asked to stop instead of being killed.** Root in the LinuxServer and Pi-hole containers wasn't allowed to signal the app, so every stop was a hard kill. The same gap could leave gluetun stuck when it restarted a failed OpenVPN tunnel.
- **qBittorrent's wait for the VPN uses only the VPN.** If the VPN was slow after a reboot, the wait could succeed for a moment before gluetun raised its firewall. That made one HTTPS request to ghcr.io from your home address, with no torrent traffic, and then stalled qBittorrent's start for up to 2 minutes.
- **The Cloudflare tunnel's health check checks the tunnel.** It used to pass with no connection at all.
- **`queue-cleanup.sh` leaves good downloads alone when the NAS is at fault**, such as a full disk or a missing folder, and names them in its notice. Blocked imports get 24 hours first.
- **`fix-sonarr-folders.sh --apply` renames.** It changed nothing before, and it worked out some names wrongly. They now come from Sonarr. `fix-radarr-paths.sh` no longer matches a film in another alphabet to a different one from the same year.
- **The daily and weekly checks say when Sonarr or Radarr couldn't be read**, instead of reporting nothing wrong.
- **Two audiobooks with the same disc folder and file name both appear on the TV.**

### Changed
- **Re-running `configure-apps.sh` keeps your qBittorrent settings.** It used to reset limits, seeding and encryption every time. It now insists only on the VPN binding and the blocked file types. It also runs from any folder and without Bazarr or Pi-hole, and no longer prints API keys.
- **The backup includes Pi-hole, Beszel, Tailscale and the config files git doesn't hold.** The archive holds passwords and keys, and only the user who made it can read it. `arr-backup.sh --test` sends a test alert.
- **`COMPOSE_IGNORE_ORPHANS=true` is in `.env.example`.** Docker kept suggesting `--remove-orphans`, which would delete the other compose files' containers. With this set it stops, and `up` refuses the flag.
- **Traefik's example config passes on who is really visiting through the tunnel**, so Jellyfin can stop treating internet visitors as devices at home. It also logs to `docker logs traefik`.
- **Jellyfin no longer publishes port 1900.** It has no built-in DLNA server any more, and the port stopped the stack starting on some NASes.
- **`DUC_SCAN_PATH`** sets the folder duc measures. The default is still `/volume1`.
- **`restart-stack.sh` restarts only what you have set up.**
- **`UPGRADING.md` covers old versions**: what to do when you're several behind, and notes for v1.7.23 and v1.9.0. Before v1.9.0, a folder not called `arr-stack` needs its volumes copied, or every app starts blank. The guide used to say otherwise.

### Added
- **Every pull request tries a fresh install and a restore.** CI starts the stack from `.env.example` with nothing set up, and runs `configure-apps.sh` twice. Then it backs up, starts from nothing and restores with the guide's own commands. It fails if a step fails, the second run changes anything or a setting doesn't come back. Run against the scripts from before their fixes, it caught issues #98 and #99.
- **Tests for what the stack exposes**: gluetun's killswitch stays on, only the listed ports are published, and every service has a healthcheck.

### Contributors
- **The commit hook runs the checks of the folder you commit in**, and checks commits that only rename or delete files. Its secret check catches Cloudflare tokens (it never could), quoted and YAML values, WireGuard `.conf` files and short passwords. If you use the hook, run `./setup-hooks.sh` once.
- **The nightly image scan fails when an image couldn't be scanned**, and the devcontainer no longer starts Claude Code with permission prompts off.
- **Removed** the out-of-date AI instructions and finished plans in `.claude/`, and the separate off-VPN migration page (now in `UPGRADING.md`).

## [1.22.2] - 2026-12-23

qBittorrent's VueTorrent add-on is pinned like an image, and the weekly update check now covers it. Prowlarr 3.2.1 and configarr 1.43.1.

### Changed
- **The VueTorrent add-on is pinned at 2.40.0.** qBittorrent's `DOCKER_MODS` fetched `:latest` at every start, so whatever version of third-party code was newest at that moment ran, untested here, and the weekly check couldn't see it. It is now pinned, the weekly check lists a newer version as it does for an image, and `tests/compose-validation.bats` fails a `:latest` or untagged mod. On the NAS the WebUI came up on 2.40.0, the version it already ran, and its traffic still leaves through the VPN.
- **Prowlarr 3.1.0 → 3.2.1**: indexer fixes, .NET 10.0.16, and Telegram bot tokens and Slack webhook URLs hidden from its logs. No database migration. On the NAS it kept its indexers, its Sonarr and Radarr links and a clean health check.
- **configarr 1.43.0 → 1.43.1**: an instance whose download client change is refused now fails instead of reporting success, and a run that stops early still writes its diff file. Run against a throwaway Sonarr with the example config, it made the same changes as 1.43.0.

## [1.22.1] - 2026-12-23

`configure-apps.sh` sets the TRaSH naming and adds SABnzbd to Sonarr and Radarr on a fresh install, and `--verbose` says why a step failed. The weekly update check no longer hides a pin it couldn't check.

### Fixed
- **TRaSH naming is set on a fresh install** (issue #99, from VsevolodGolovanov). Sonarr and Radarr check a naming change as a whole config, and the script sent only the TRaSH formats: no `id`, and for Sonarr no specials folder format. Both answered 400 on every install still on default naming, and an install that had been renamed by hand was skipped, so it went unseen. The formats are now laid over the app's own naming config.
- **Sonarr and Radarr can add SABnzbd on a fresh install** (issue #99). SABnzbd answers only to host names in its `host_whitelist`, and a fresh install lists just its container ID, so Sonarr and Radarr, which reach it as `gluetun:8080`, got 403. The SABnzbd section now adds `gluetun` and `sabnzbd.lan`, which also lets `sabnzbd.lan` through Traefik, and the change takes effect without a restart.
- **`--verbose` shows why a request failed.** Most writes threw away the error output that `--verbose` prints, so it changed nothing (issue #99). A refused download client or naming change now also gives the app's reason on the ✗ line, without `--verbose`, with any API key in it masked.
- **The weekly update check keeps its issue open while a pin can't be checked.** An image or action whose lookup failed was listed only in the job's step summary, which needs a GitHub sign-in to read, and with nothing else behind the run closed the issue as current. It is now listed under "Not checked" in the issue until a week checks it, and the report is in the job log too.

### Changed
- **`SABNZBD_CONTAINER` and `SABNZBD_PORT` point the SABnzbd section at a throwaway SABnzbd**, as `BAZARR_CONTAINER` and `SEERR_CONTAINER` do for theirs. Pair with `--only sabnzbd`.
- **`docs/TROUBLESHOOTING.md`: what to do when gluetun's group sits at `Created` after a recreate**, waiting for compose to delete a large old container.

## [1.22.0] - 2026-12-23

From 23 December 2026 the stack is tested on Debian 13 only. Private Internet Access users can pick a server by region, `configure-apps.sh` copes with a Seerr whose setup wizard hasn't run, and qBittorrent no longer stalls at start after a reboot.

### Changed
- **Tested on Debian 13 only, from 23 December 2026.** The NAS this stack was built on moved from UGOS to Debian 13, keeping its data and containers. Nothing in the stack needs UGOS, and the UGOS notes in the guides stay, so it should still work there, but it's no longer tested. To report a UGOS problem, open an issue with "UGOS" in the title (README). `docs/SETUP.md` says how to install Docker on Debian 13, which three `.env` settings differ there (`LAN_INTERFACE`, `PGID` and `RENDER_GROUP_ID`), and the folder permissions a move from UGOS needs. A fresh install on Debian 13 hasn't been tried yet.

### Fixed
- **qBittorrent no longer sits for about 2 minutes at start after a reboot.** Docker starts every container at once at boot, so qBittorrent could start before gluetun's tunnel was up. The image's VueTorrent download then opened a connection with no timeout, which kept its pre-tunnel source address and waited out the kernel's SYN retries before the WebUI came up. qBittorrent now waits for the tunnel first, with short tries that each open a fresh connection, and starts anyway after about 2 minutes with no way out.
- **`configure-apps.sh` no longer fails on a Seerr whose setup wizard hasn't run** (issue #98, from VsevolodGolovanov). Seerr writes its API key at first start, but the key acts as the admin account the wizard creates, so until then every settings call answers 403 and the script reported "could not read metadata providers". It now asks Seerr's public settings whether the wizard has finished, and if not, says so and tells you to re-run with `--only seerr` afterwards. `SEERR_CONTAINER` and `SEERR_PORT` point the section at a throwaway Seerr, as `BAZARR_CONTAINER` does for Bazarr.
- **The Seerr setup steps follow its first-run wizard** (`docs/APP-CONFIG.md` 4.7, `docs/APP-CONFIG-QUICK.md` step 4): choose Jellyfin, sign in, libraries, Radarr and Sonarr, Finish Setup, then Jellyfin's External URL, which the wizard doesn't ask for.

### Added
- **Private Internet Access works: `VPN_REGIONS` sets gluetun's server region** (PR #97, from frankkienl). Gluetun knows PIA's servers only by region, so `VPN_COUNTRIES` could never select one, and gluetun stopped at start. `VPN_REGIONS` maps to `SERVER_REGIONS` and is empty by default: for Surfshark, NordVPN and AirVPN a region is a continent, and Mullvad and ProtonVPN have none, so a country name there stops gluetun too. PIA users empty `VPN_COUNTRIES` and set `VPN_REGIONS` (`.env.example`, `docs/SETUP.md`).

## [1.21.1] - 2026-12-21

Pi-hole 2026.12.0 fixes 21 security advisories, 7 of them High, and dnscrypt-proxy 2.1.22 moves to post-quantum signed resolver lists.

### Changed
- **Pi-hole 2026.12.0 and dnscrypt-proxy 2.1.22**, the first bumps the weekly check asked for (issue #96).
  - **Pi-hole** fixes 21 advisories, 7 of them High. The worst, GHSA-x9cg-8x46-m9cp, let anyone who could reach the web port stop DNS, DHCP and the web interface with one request: the request body was parsed before the login check.
  - **dnscrypt-proxy** fixes its cache and UDP retries, and checks resolver lists signed with post-quantum Minisign 2 keys. `dnscrypt-proxy.toml` now uses upstream's new key, as its example does, so the lists keep refreshing once the old signatures stop being published.

## [1.21.0] - 2026-12-20

A weekly check replaces Renovate, and 14 images are on their newest releases, Radarr 7 and Prowlarr 3 among them. Pi-hole, Bazarr, SABnzbd, Traefik, Uptime Kuma and cloudflared each carry security fixes.

### Added
- **A weekly check opens one GitHub issue when any pin has a newer release.** Renovate is switched off. It opened a PR for each bump, often several a week, each one waiting for a NAS test, and it stopped running without saying so: from 30 November 2026 it opened nothing while 14 images fell behind. `.github/workflows/updates.yml` runs every Monday at 06:17 UTC, and on manual dispatch. `scripts/report-updates.sh` checks every compose image and every SHA-pinned GitHub Action, with the registry lookups the pre-commit hook already used, and `scripts/sync-update-issue.sh` keeps one issue labelled `updates-available` listing what is behind. The issue opens when something falls behind, gets a comment when its list changes (editing an issue notifies nobody), and closes when everything is current. A run that couldn't check (no network, no registry answered, nothing pinned) fails, so GitHub emails the failure, and the issue is left as it was. Nothing is bumped automatically: each bump is still tested on the NAS. Run the report locally with `scripts/report-updates.sh`. 12 bats tests, including each way the check can fail to see.

### Changed
- **Fourteen images are on their newest releases.** Radarr 7.0.3 and Prowlarr 3.1.0 are major versions; the others are qBittorrent 5.3.1, SABnzbd 5.2.0, Bazarr 1.6.3, dnscrypt-proxy 2.1.21, Pi-hole 2026.11.0, Traefik v3.8, cloudflared 2026.12.2, Tailscale v1.106.6, Uptime Kuma 2.5.13, configarr 1.43.0, duc-service v1.2.0 and the docker CLI 29.10 that `gluetun-recover` runs. Several carry security fixes:
  - **Pi-hole 2026.11.0:** 11 advisories, five of them High: an admin RCE in FTL (GHSA-pj9m-9623-2g75) and four in Core (GHSA-wp3p-45h3-2v82, GHSA-5w4v-f65m-323f, GHSA-jvg9-fm8x-2jqq, GHSA-cq9w-mv93-mxh7).
  - **Bazarr 1.6.3:** a critical path traversal that reads and writes files (GHSA-2876-64fx-p4m9, CVE-2026-130156). Three advisories are fixed only in the 1.6.4 betas and remain open: an open redirect (GHSA-8gf8-24fh-m9f6), CSRF leading to blind SSRF (GHSA-42qv-6v4m-5r9w) and a subtitle regex denial of service (GHSA-jgpq-3ghf-jr77). Bazarr is reachable on the LAN only.
  - **SABnzbd 5.2.0:** two XSS fixes, a path traversal through the NZB name and Sorting writing outside the complete folder.
  - **Traefik v3.8:** ten advisories, three of which apply here (GHSA-3rh5-223h-cpwr and GHSA-jh7r-pf92-7jp8 in the `compress` middleware, GHSA-42x2-976f-ph52 for provider credentials in debug logs).
  - **Uptime Kuma 2.5.9 to 2.5.13:** a Host-header injection (GHSA-86ch-2247-gr56) and an admin-only RCE (GHSA-437w-j82f-9vjh).
  - **cloudflared 2026.11.0:** Access could be bypassed with matrix parameters.

  SABnzbd 5.2 refuses a request that comes through a proxy it doesn't trust, so `sabnzbd.lan` answered 403 after the bump. `configure-apps.sh` now sets it to trust Traefik's `X-Forwarded-For`. SABnzbd's API can't change those two settings, so the script writes them into `sabnzbd.ini` with SABnzbd stopped, which restarts it once.

  Radarr 7's first start migrates its database, and that can't be undone: back up its config volume first. It also refreshes every film from TMDB and re-reads every file's media info, so expect a busy first day. Its API stays at `/api/v3`, and `configure-apps.sh --dry-run` finds nothing to change against it, Prowlarr 3 or the rest. Radarr now scores an import under the name it will be renamed to, as well as its release title. The custom formats here match the release title and never a file's own name, so they score as before. Existing installs: see `docs/UPGRADING.md`.
- **Radarr no longer downloads 4K remuxes.** A Fire TV Cube 3rd gen has a 10/100 Ethernet port, and Kodi on it stalled on them. On one install the 25 4K remuxes averaged 43 to 95 Mbps (median 62), against a median of 21 Mbps for its 4K Blu-ray encodes, and 12 of them also kept the disc's Dolby Vision Profile 7, which the Jellyfin Android TV client can't play, so Jellyfin transcoded them to SDR. Radarr ranks quality before score, and Remux-2160p ranks above Bluray-2160p, so a remux beat every encode whatever the custom formats said. A new `Remux 2160p` custom format (resolution 2160p and quality modifier Remux, both required) is scored `-1000` in every Radarr profile, so with the minimum score at `0` a 4K remux is refused and the best 4K encode is taken instead. 1080p remuxes and Sonarr are unchanged. Existing installs: see `docs/UPGRADING.md`.

### Fixed
- **A manual duc scan asked for during a running scan was dropped.** The repo's `duc/scan.sh` exited 0 when another scan held its lock, which told duc's `manual_scan.sh` that the scan had run. It now exits 75, as upstream's `scan.sh` does since duc-service v1.2.0, and the request is kept until the running scan ends.
- **The setup guide didn't say that `PGID` must be a group the NAS has.** On a UGOS NAS with no group 1000, dnscrypt-proxy stopped with `open /config/dnscrypt-proxy.toml: permission denied`, because the share refuses the image's uid 65532 without a group it knows (issue #95, solved by its reporter). `docs/SETUP.md` now says to check with `getent group <PGID>`, `docs/TROUBLESHOOTING.md` has the error and the fix, and `.env.example` states the rule.

### Removed
- **Renovate.** `renovate.json` is gone. On a fork with the Renovate app installed, uninstall the app or leave it: with no config it opens a "Configure Renovate" PR, which can be closed.

## [1.20.0] - 2026-11-16

Sonarr now refuses releases that put a dub ahead of English, as Radarr already did, so a newly grabbed episode no longer starts in Turkish or Italian.

### Fixed
- **Sonarr grabbed dual-audio releases of English shows, and episodes started in Turkish, Italian or Portuguese.** On one install 59 of 1,408 episodes, across 14 shows, came from releases titled `DUAL`, `ITA.ENG` or `ita-eng` (TURG, MeM, TOSSATO, BiOMA, NAHOM), and every one had the dub as its default track. All 21 episodes of one show played in Turkish. Most were grabbed as upgrades: the group had rebuilt the Dolby Vision 8.1 picture, and `DV HDR10 (Profile 8.1)` scored them +500. Radarr has refused these releases with `Foreign dub first` since 1.19.0. Sonarr was left out, on the grounds that a foreign-language show leads with its original track, but these groups put their own dub first whatever the show's language: a Korean show on that install had a file that started in French. `configure-apps.sh` now adds `Foreign dub first` to Sonarr too, with the same title regex, scored `-1000`. Against that library it matches those 59 files and no others. It refuses the Dolby Vision 8.1 releases too, so a show can stay on an SDR or HDR10 file when the only 8.1 release puts a dub first. Anime releases marked `Dual-Audio` are refused as well. As in Radarr, it misses French `MULTi` releases and Italian groups that don't name the language in the title. Existing installs: see `docs/UPGRADING.md`.

## [1.19.0] - 2026-11-13

Seerr 3.5.2's security fixes, Sonarr and Radarr scoring by what the Fire TV client actually plays, and a VPN outage that arrives as one notice and says why.

### Added
- **A weekly check names the library files the Jellyfin Android TV client can't play.** The custom formats judge a release by its title, once, at grab time. They never look at a file already on disk, and they can't see a format the title doesn't name. One library held twelve Dolby Vision Profile 5 episodes, green and magenta on a Fire TV for the whole episode. Eleven were grabbed before the Profile 5 format existed. The twelfth was a Simpsons episode grabbed the day it was found, from a release titled `1080p.web.h264` that held 2160p Profile 5. `scripts/check-playback-formats.sh` reads Sonarr's and Radarr's own mediainfo for every file. It reports Dolby Vision Profile 5 (mediainfo `DV`) and DTS 6.1, the two formats that failed on a Fire TV Cube when one file of each format in the library was played. It posts one panel-only notice (tag `playback-formats`) naming each file and what to do. With `--apply` it queues the app's own search for Profile 5 files, which score `-1000` and so are replaced by any release of the same quality without it. A DTS 6.1 file still scores 0, so the notice says to replace it by hand. Run it weekly from cron; see `docs/MAINTENANCE.md`. 10 bats tests, each of four deliberate breaks of the check failing at least one of them.
- **A VPN outage is one notice in Home Assistant, not seven.** When the VPN went down on one install, the panel and the phone got *VPN Check is down*, *qBittorrent is down* (then back up and down again 12 times in 75 minutes), Sonarr's *All indexers are unavailable*, Sonarr's and Radarr's *Unable to communicate with qBittorrent*, and a stuck-request report blaming indexer backoff. Every one of them was the VPN. `docs/HOME-ASSISTANT-notifications.yaml` now folds them into the *VPN Check is down* notice while Kuma's `VPN Check` is down. Kuma's monitors of the services inside gluetun count, as do Sonarr and Radarr's indexer and download-client health checks and the stuck-request report. A held notice gets no notice or push of its own, and its recovery takes its line out again, including after the VPN is back. A follow-on posted in the 30 minutes before the VPN notice is pulled in when it opens. State lives in a template sensor, `docs/HOME-ASSISTANT-vpn-fold.yaml`; without it the automation posts everything as before. This file was replayed through Home Assistant's own template engine for 16 bodies from that outage, where 8 pushes became 4. The same fold logic, panel-only, then ran on a live Home Assistant with eight test webhooks. Existing installs: see `docs/UPGRADING.md`.

### Fixed
- **The Dolby Vision 8.1 score went to UHD Blu-ray remuxes, which the Jellyfin client plays in SDR.** A remux keeps the disc's Dolby Vision Profile 7, and its title says `DV HDR10` like an 8.1 release, so `DV HDR10 (Profile 8.1)` gave it +500. A plain HDR10 remux got 0. On one install 18 of 22 Dolby Vision remuxes were Profile 7, about 1 TB. Played in the Jellyfin Android TV client on a Fire TV Cube, each Profile 7 remux tried (Coraline, Zootopia, The Lighthouse) failed `VideoRangeTypeNotSupported`, and Jellyfin transcoded it with the picture tone-mapped to SDR. An HDR10 remux of X-Men direct-played in HDR. The format now has a third condition: not a remux, unless the title marks it as converted to Profile 8 (`HYBRID`, `P8`, `For LGTVs`). Run against that library, with each condition matching the release title or the file name as Sonarr and Radarr do, it scores 20 of the 22 remuxes the way their files' Dolby Vision records say: 17 Profile 7 at 0, 3 converted at 500. The other two are a Profile 7 file imported with no release name, which keeps 500, and a NAHOM `BDRemux` that was Profile 8 and drops to 0, a release `Foreign dub first` refuses anyway. Blu-ray encodes keep the score: 46 of the 47 with Dolby Vision were Profile 8 or (AV1) 10, and the one Profile 7 encode says nothing in its title that could tell it apart. Profile 7 isn't penalised: a remux still beats an encode on quality, and plays. The regex skips the `[Remux-2160p]` in a file's own name, so a converted remux keeps its 500 once renamed and can't set off a run of re-downloads. Existing installs: see `docs/UPGRADING.md`.
- **A DTS-HD MA 6.1 remux stopped at 0 ms in the Jellyfin client, every time.** X-Men: The Last Stand (FraMeSToR, DTS-HD MA 6.1) direct-played for no time at all on a Fire TV Cube, then fell back to a full 4K transcode, though ffmpeg decoded the whole track clean. The client passes DTS through as its core, and this track's core is 6.1. A DTS-HD MA 7.1 film, whose core is 5.1, direct-played. `configure-apps.sh` adds a custom format, `DTS 6.1`, scored `-1000` in every Sonarr and Radarr profile, which refuses the release. It matches `DTS-HD MA 6.1`, `DTS 6.1` and `DTS-ES` titles, and never a file's own `[DTS-HD MA 6.1]` name, so an imported file scores what its release did. For that film the next release was a DD 5.1 encode of the same disc, which played.
- **A custom format changed in the repo never reached a running Sonarr or Radarr.** `ensure_custom_format` created a format when it was missing and otherwise left it alone, so a change to a format's conditions applied to new installs only. It now compares each format's conditions with the repo's (by name, type, negate, required and value, ignoring order and the fields the API adds) and replaces them when they differ, leaving the format's name, id and scores as they are. The script owns the formats it names, so a condition edited by hand in the app is put back. 4 bats tests.
- **Radarr chose Italian and Turkish dual-audio releases over English ones, and the film started in Italian.** On one install X2 came as `X2.2003.4K.HDR.2160p.BDRemux.Ita.Eng.x265-NAHOM`. Its first audio track was the director's commentary, its default track was the Italian FLAC 5.1, its default subtitles were Italian, and its English subtitles had been OCR'd from the disc (`It's one of my fiwor/tes`). Radarr ranks quality before score, so this "BDRemux" outranked every English 4K encode, and it tied at score 0 with three English FraMeSToR remuxes of the same disc. Nothing scored it lower. Across that library of 192 films, 25 came from such releases (CYBER `iTA-ENG`, NAHOM `Ita.Eng`, TURG `DUAL`), and every one of them defaulted to the dub. `configure-apps.sh` now adds a Radarr custom format, `Foreign dub first`, scored `-1000` in every profile, which with the minimum score at 0 refuses the release. It matches a release title that names a dub before English, or says `DUAL`. Against that library it matched those 25 and nothing else: English-first titles such as `Eng.Fre.Ger…` and `Eng.Rus`, and remuxes that carry extra dubs, are left alone. It reads the title, not Radarr's Language condition. That condition reads a file's languages from its mediainfo, which lists extra dubs for 46 of the 192 films, ordinary English remuxes among them. Each would score `-1000` against an English-only release and be downloaded again after every import. Sonarr is left out, because a foreign-language show's original track is the one wanted. French `MULTi` releases are left out too: in that library two put French first and three put English first, and the title can't tell them apart. Existing installs: see `docs/UPGRADING.md`.
- **Bazarr's notifications never reached Home Assistant.** On one install its JSON notifier had been set by hand to `json://homeassistant.lan:8123/api/webhook/…`. From inside a container, `homeassistant.lan` resolves to Traefik's macvlan address, and Traefik refuses port 8123, so every notice failed with apprise's "A Connection error occurred sending JSON notification". Nothing in the repo configured Bazarr's notifications. `configure-apps.sh` now points the JSON notifier at `HA_WEBHOOK_URL` from `.env`, the same webhook every other sender uses, as `json://<host>:<port>/api/webhook/<id>?:type=level&:version=&:attachments=`. Those arguments are apprise payload remaps. Against the apprise 1.11.0 that Bazarr 1.6.2 bundles, the body comes out as exactly `{"title", "message", "level": "info"}`, sent as `application/json`. The notifier is replaced only when it points at a Home Assistant webhook. A JSON notifier pointed anywhere else, or one switched off by hand, is left alone. The write is read back, because Bazarr answers 204 whether or not it updated a row. Existing installs: see `docs/UPGRADING.md`.
- **A PROPER outranked a Dolby Vision 8.1 release, and once on disk no 8.1 release could replace it.** Sonarr and Radarr were left on their default *Propers and Repacks: Prefer and Upgrade*, which compares a release's revision before its custom format score. For an Apple TV+ show's episode Sonarr grabbed `S02E04.PROPER.HDR.2160p.WEB.h265-ETHEL` (score 0: a scene title names no service, so `HDR10+ (no DV)` can't judge it, and Apple TV+ `HDR` is HDR10+, which an HDR10-only TV can't direct-play) over seven DV + HDR releases scoring 500. Each rejection read *Release in queue is of equal or higher revision: v2*. That download failed. Had it imported, the upgrade-until score couldn't have helped, because a lower revision is refused before scores are compared. `configure-apps.sh` now sets *Do not Prefer* and scores the TRaSH formats `Repack/Proper`, `Repack2` and `Repack3` at 5, 6 and 7 in every profile, creating them if absent, so a repack still beats its own release and loses to 8.1. Every repack score is below the 8.1 score, so upgrades still end at the cutoff. A file from a PROPER already on disk can now be replaced by an 8.1 release of the same quality. Existing installs: see `docs/UPGRADING.md`.
- **When the VPN could not connect, nothing said why.** On one install the VPN subscription lapsed, and gluetun spent the next 25 hours retrying, 14,035 times across all seven servers in its country. WireGuard returns no error, so six notices arrived (VPN Check down, qBittorrent down, all indexers unavailable, Sonarr and Radarr unable to reach qBittorrent, a stuck request blamed on indexer backoff) and none named the cause. `check-vpn.sh` said only "no IP-echo service answered". It now reads gluetun's log when gluetun cannot get out. When gluetun has been restarting for 5 minutes across several servers with no answer, and the host's own connection works, it says "No VPN server has answered for 25 h across 7 servers (14,035 attempts). Most likely the Surfshark subscription has expired or the WireGuard key was revoked: check my.surfshark.com. If the account is active, check that outbound UDP 51820 is not blocked." It tells that apart from an outage too young to judge, one server failing on its own, and the host's connection being down too. With `VPN_CHECK_PUSH_URL` in `.env`, a failing run pushes `status=down` with that line to Uptime Kuma, so the down notice names the cause instead of saying "No heartbeat in the time window". The threshold is 5 minutes, not 15, because Kuma sends that notice only once, 5 to 10 minutes in (`VPN_NO_ANSWER_MINUTES` changes it). gluetun keeps retrying: that is what reconnects it on its own once the account is renewed. Tested by replaying the real gluetun log at four points in the outage and its three earlier single-restart blips, and by 14 new bats tests. Existing installs: see `docs/UPGRADING.md`.
- **A 4K HDR10+ release without Dolby Vision counted as an upgrade.** The profiles scored HDR10+ at 0, the same as HDR10, so a 1080p file kept in its place because the TV can't play HDR10+ was still open to any 4K HDR10+ release, and Sonarr would grab it as a quality upgrade. A display with HDR10 and no HDR10+ doesn't get direct play from Jellyfin for those (see the Dolby Vision 8.1 entry below). `configure-apps.sh` adds a custom format, `HDR10+ (no DV)`, scored `-1000` in every profile, which with the minimum score at 0 refuses the release. Titles rarely say HDR10+: in one library 2 of 68 HDR10+-only files came from a title saying so, and 66 from one saying `HDR`. So the format also reads the streaming service: Amazon's `HDR` was HDR10+ 36 times in 37, Apple TV+'s and Paramount+'s every time, Netflix's never. Against that library it refuses 40 of the 68 and one HDR10 file (an Amazon WEBRip re-encode), and leaves the other 1,469 alone. Scene titles name no service and split 27 HDR10+ to 25 HDR10, so they are not refused; the Dolby Vision upgrade is what replaces those. The regex never matches the file's own `[HDR10Plus]` name, so an imported file scores what its release did and can't set off a run of re-downloads. Checked on live Sonarr and Radarr with their own parser: Amazon and Apple TV+ `HDR` titles and explicit `HDR10+` score `-1000`, Netflix and scene `HDR` titles 0, DV + HDR10+ 500. A scene HDR10+ file already in the library still scores 0. Existing installs: see `docs/UPGRADING.md`.
- **No assertion in `tests/configure-helpers.bats` could fail.** `configure-helpers.sh` defines its own `fail()` (print ✗, count, return 0) and the tests sourced it after bats-support, so every failing `assert_*` and `refute_*` called the helpers' version and passed. A write reported as ✓ after the server refused it passed the very test written to catch that. The setup now keeps both and picks by caller. All 27 tests in the file pass, and each of five deliberate breaks of the new format fails its test.
- **A Dolby Vision 8.1 release never replaced a file already on disk.** `configure-apps.sh` scored `DV HDR10 (Profile 8.1)` at +500 but left the profile's **Upgrade Until Custom Format Score** at 0. Any file at or above the quality cutoff therefore counted as finished at score 0, and the +500 only ever chose between releases at grab time. The files this stranded were HDR10+-only 4K WEB releases. Most of their titles say only `HDR` and the HDR10+ metadata only shows up in mediainfo after import, so no custom format can turn those away. A display with HDR10 but no HDR10+ can't direct-play them: Jellyfin 12.4 sent an LG OLED55BX on a Fire TV Cube a QSV transcode tone-mapped to SDR, then a remux over HLS, and playback froze within seconds both times. The same episode as DV + HDR10+ direct-played. `configure-apps.sh` now raises every profile's upgrade-until score to the 8.1 score (only ever raising, so a higher value set on purpose stays), and the two are one variable. It can't loop: an upgrade must raise the score, nothing but 8.1 scores as high as the cutoff (the repack formats added since score 5 to 7), and an imported file scores at least what its release did, so an upgraded file sits at the cutoff. One live library had 64 HDR10+-only episodes and 4 films stranded this way. Any other file below 500 can now also be replaced, but only by an 8.1 release of the same quality, because Sonarr and Radarr refuse a higher-quality release for a file that meets the quality cutoff before they compare scores. A file from a REPACK or PROPER release was refused at that same earlier step too, until propers stopped being preferred (the PROPER entry above). Existing installs: see `docs/UPGRADING.md`.
- **dnscrypt-proxy could hand Pi-hole NAT64 addresses that nothing on the LAN can route.** The image's default config leaves `server_names` unset, so every resolver in the public list that is DNSSEC, no-log and no-filter is in the pool (335 live on 26 October 2026), and the load balancer's estimator keeps trying the idle ones. One of them, `yunzheng-dns64`, is a DNS64 resolver (RFC 6147): a name with no AAAA record is answered with one synthesised in `64:ff9b::/96`, meant for IPv6-only networks with a NAT64 gateway. Whenever it was picked, Pi-hole cached that answer for every client, and an IPv6-first client then hung on an IPv4-only host: `api.gitguardian.com` came back as `64:ff9b::6812:fb0` and stalled a pre-commit secret scan. The config now ships in the repo as `dnscrypt-proxy/dnscrypt-proxy.toml`, the image default with `disabled_server_names = ['yunzheng-dns64']`, bind-mounted read-only over the copy in the `dnscrypt-config` volume; the volume keeps only the resolver-list cache. The service also joins group `PGID`: a UGOS share admits only the NAS's own accounts and groups, whatever the file's mode bits say, so the image's uid 65532 was refused the mounted file (`open /config/dnscrypt-proxy.toml: permission denied`, restart loop, Pi-hole without an upstream) until it carried a group the share knows, as the *arr services already do. With the pinned image the startup latency list has no `yunzheng-dns64`, `api.gitguardian.com` gets no AAAA answer, `www.google.com` still gets its native ones, and a run pinned to `yunzheng-dns64` alone reproduces the synthesised address. A denylist is the smallest change: a curated `server_names` list would also shut out any DNS64 resolver that joins the list later, at the cost of picking resolvers by hand and losing the pool. Existing installs: see `docs/UPGRADING.md`.

### Changed
- **Seerr `v3.5.1`→`v3.5.2`, which fixes three security vulnerabilities.** Seerr is holding back the details until it publishes the advisories on 15 November 2026, and asks everyone to update before then. The release also stops a background cache refresh from logging credentials, and makes the API itself enforce the advanced request permission. It adds no database migrations. It corrects three old ones, which have already run. The config volume was backed up with Seerr stopped. After the bump the settings file, the database integrity check and the row counts matched a snapshot taken before.
- **Renovate opens its PRs once a week, for versions at least 7 days old.** It had been opening a PR whenever the hosted app ran, which came to 20 PRs in the month to 12 November 2026, often one or two a day. Several were superseded within days, such as uptime-kuma `2.5.7` by `2.5.8` three days later and jellyfin `12.3` by `12.4` four days later. Each PR has to be tested on the NAS before it's merged. `renovate.json` now opens PRs only on Mondays and Tuesdays (UK time). The window is two whole days because a "before 9am Monday" window was missed in October with eight bumps queued. A version also has to be 7 days old, so a quick follow-up release replaces it before any PR is opened. Renovate knows release dates only for Docker Hub images, so the wait applies to those (Jellyfin, Traefik, gluetun, Pi-hole, cloudflared, Tailscale, Uptime Kuma and others). LinuxServer and `ghcr.io` images are offered as soon as the window opens, because under Renovate's default an image with no release date would be held back for good (`minimumReleaseAgeBehaviour: timestamp-optional`). A security fix in a Docker Hub image can now take up to two weeks to show up as a PR. The Dependency Dashboard issue lists what is waiting, and can open any of it at once. Checked with Renovate 44's `renovate-config-validator --strict`, which rejects a misspelled option or an unparseable schedule.
- **Seven image bumps, five of them carrying security fixes.** jellyfin `12.3`→`12.4`, prowlarr `2.6.5`→`2.7.0`, uptime-kuma `2.5.7`→`2.5.8`, configarr `1.36.0`→`1.38.0`, tailscale `v1.104.2`→`v1.104.4`, cloudflared `2026.10.3`→`2026.10.7`, pihole `2026.10.0`→`2026.10.1`. None of them migrates a database. Each config volume with state was backed up with its service stopped, and each service was compared with a snapshot taken before.
  - **Jellyfin 12.4 is .NET 10.0.14**, the out-of-band runtime release that fixes a High Brotli decoder out-of-bounds write (CVE-2026-111497). Jellyfin's HTTP client accepts Brotli (`DecompressionMethods.All`, read on its main branch), so its outbound fetches are in reach. There are no server changes beyond the runtime. `Startup complete` in 14 s, and `encoding.xml`, `system.xml` and `network.xml` are byte-identical, with hardware transcoding (`qsv`) intact. The 3.3 GB config backup took ten minutes of the downtime.
  - **Tailscale 1.104.4 fixes four bulletins** (TS-2026-014 to -017), all in Tailscale SSH and Serve: socket forwarding that reached root-only sockets, a session memory exhaustion, Serve reaching privileged Unix sockets, and capability headers leaking across Serve mounts. The stack runs neither SSH nor Serve (`RunSSH` false, no serve config), so it was never exposed.
  - **cloudflared 2026.10.4–.7** stop serving the full command line on the metrics server's `/debug/vars`, which leaked `--token` to any container on the same network. The stack passes no token on the command line, so it did not leak here. They also take go-jose and chi security bumps, set `NO_AUTOUPDATE=true` in the image, and fix an HTTP/2 stream cap introduced in 2026.10.1. All four tunnel connections registered within four seconds.
  - **Uptime Kuma 2.5.8 fixes an admin-only RCE** (GHSA-v2p3-6f5h-6hhf, still private; the release's Apprise argument-injection fix is the likely cause) and **removes TLS from the TCP Port monitor**. The stack's monitors are all HTTP or push, so none changed. 2.5.9, which fixes an unauthenticated Host-header injection (GHSA-86ch-2247-gr56, Medium), came out the same day and is left for Renovate. Kuma is reachable on the LAN only.
  - **Pi-hole 2026.10.1 rebuilds on Alpine 3.24.3**: ca-certificates distrust the eMudhra intermediates, and there are musl, zlib, PHP and OpenSSL fixes. FTL v6.8, Web v6.6.1 and Core v6.5 are unchanged, and the exported FTL config is byte-identical. DNS was down for about a minute while the 680 MB volume was archived.
  - **Prowlarr 2.7.0** (2.6.6 promoted) ships indexer definitions v12, uses each indexer's recommended page size, and drops `0.0.0.0`/`[::]` from Allowed Hosts (this stack leaves the list empty). Indexers, priorities, app sync and the FlareSolverr proxy are unchanged, and gluetun was not recreated.
  - **configarr 1.38.0** adds Radarr v7 support (1.37.0 added `LOG_FORMAT=json`). A dry run reached Sonarr and Radarr, with nothing applied.
- **Live Prowlarr change, not in this repo: The Pirate Bay and YTS re-enabled (2026-10-31), LimeTorrents still off.** 1.11.0 switched off all three public movie indexers after LimeTorrents served disguised executables. Since then `excluded_file_names` drops an executable at the metadata stage, before the download, so the reason no longer holds for the two that never served one. While they were off, Radarr had one film source: of six requests the stuck-requests check had reported for weeks, The Pirate Bay carried two and NZBgeek none. They return at priority 50 behind NZBgeek's 10, and both pass Prowlarr's connection test.

## [1.18.0] - 2026-10-24

Eight image bumps, three of them security releases: Pi-hole closes 17 advisories, qBittorrent closes a WebUI authentication bypass, and Uptime Kuma, Tailscale and cloudflared are rebuilt to distrust the compromised eMudhra certificate authority.

### Security
**If you run cloudflared for remote access, upgrade it now.** cloudflared before 2026.10.2 trusts eight eMudhra intermediate certificates whose private keys are weak enough to recover, so anyone holding them can forge a certificate for any name and, from a position on the path between your NAS and Cloudflare, impersonate Cloudflare's edge to your tunnel. Cloudflare's review has found no exploitation, and it is emailing every account that runs a tunnel to ask for the upgrade ([Cloudflare's write-up, 20 October](https://blog.cloudflare.com/emudhra-certificate-compromise/)). This release pins `cloudflare/cloudflared:2026.10.3`, past the fix. Pull and recreate it through its own compose file; a container restarted on the old image is not fixed:

```bash
docker compose -f docker-compose.cloudflared.yml pull cloudflared
docker compose -f docker-compose.cloudflared.yml up -d --no-deps cloudflared
docker exec cloudflared cloudflared --version   # cloudflared version 2026.10.3
```

The Cloudflare dashboard shows the same version under Networking → Tunnels → your tunnel's connectors. If an HTTPS origin of yours fails verification afterwards, replace its certificate rather than setting `noTLSVerify`; the stack's own ingress rules point at plain HTTP, so that does not arise here. Tailscale 1.104.2 and Uptime Kuma 2.5.7 in this release are the same rebuild for their own TLS clients.

### Changed
- **Eight image bumps.** jellyfin `12.2`→`12.3`, qbittorrent `5.2.4`→`5.3.0`, pihole `2026.09.0`→`2026.10.0`, cloudflared `2026.10.0`→`2026.10.3`, tailscale `v1.102.5`→`v1.104.2`, uptime-kuma `2.5.6`→`2.5.7`, dnscrypt-proxy `2.1.18`→`2.1.20`, configarr `1.34.1`→`1.36.0`. Each config volume was backed up with its service stopped, and each service was compared with a snapshot of its settings taken through its API before the bump. Jellyfin's libraries, users, item count, scheduled tasks and `encoding.xml`; qBittorrent's port, server domains, auth whitelist, categories and VueTorrent; Pi-hole's lists, domains, groups, clients and config; Kuma's monitors and notification; Tailscale's identity, routes and exit node; and dnscrypt-proxy's DNSSEC and NXDOMAIN answers all came out identical, apart from the settings each new version adds.
  - **Pi-hole 2026.10.0 migrates the gravity database one way** (schema 20→21; FTL v6.8, Web v6.6.1, Core v6.5) and closes **17 security advisories**, five of them High: an authenticated file read and four local escalations to root. Two FTL 6.8 behaviour changes reach this stack. `http://pihole.lan/` now answers 404 instead of redirecting, so use `/admin/` (Kuma's monitor and the e2e tests already do). And queries older than `database.maxDBdays` (91) are deleted in the first night after a start, 10,000 at a time, so a `pihole-FTL.db` that kept growing will shrink. Recreating Pi-hole takes LAN DNS down for about 35 seconds; an uncompressed backup (`tar cf`) keeps that short. Core v6.5 also tightens file modes under `/etc/pihole` (`gravity.db` is now 640).
  - **qBittorrent 5.3.0 fixes a WebUI authentication bypass** through a spoofed `X-Forwarded-For` header, an SMTP injection in mail notifications, and plain-HTTP dynamic DNS updates. Its config file migrates from version 8 to 12 (the `Preferences\WebUI\*` keys move to a `[WebUI]` section); port, server domains, auth subnet whitelist, categories and VueTorrent all carried over. New settings appear with defaults: a WebUI session limit of 15, `.torrent` file backup in place of the export directories (both off), and libtorrent 2.1's 100 MiB disk queue instead of 1 MiB. The LinuxServer image also moves libtorrent `2.0.15`→`2.1.2`, and the Web API goes `2.15.1`→`2.16.2`.
  - **Jellyfin 12.3 is seven bug fixes**: crashes on a subtitle charset with no .NET encoding and on streams without a frame size, non-finite ratings and gains no longer stored, a TMDb ranking tweak that treats a year off by one as a tie, and quieter logs. No migration ran, `Startup complete` in 9 s, hardware transcoding (`qsv`, `EncoderPreset=auto`) intact. The backup was the slow part: `jellyfin-config` is about 4 GB, almost all `metadata/` (which the nightly backup leaves out, see `docs/BACKUP.md`), and gzipping it with Jellyfin stopped took 12 minutes. Jellyfin 12 also returns 401 to the legacy `X-Emby-Token` header; API callers need `Authorization: MediaBrowser … Token="…"`.
  - **Three images are rebuilt to distrust the compromised eMudhra intermediate CA**, as Seerr 3.5.1 was in v1.17.0: Uptime Kuma 2.5.7 (Node 22.23.4; it also fixes retries being ignored by TCP monitors with SSL/STARTTLS), Tailscale 1.104.2 (Go 1.27.3, bulletin TS-2026-013) and cloudflared 2026.10.3 (Go 1.27.3, and a fix for dropping the tail of messages larger than its buffer). Tailscale 1.104 also caches the netmap on Linux, so a node starts faster and keeps its connections when the control plane is unreachable.
  - **dnscrypt-proxy 2.1.20**: suffix rules match only at label boundaries, forwarded local and DHCP queries use UDP by default, name lists take `regex:` rules, and the monitoring dashboard no longer allows cross-origin access. None of it touches this stack's config, which uses no forwarding rules, name lists or dashboard.
  - **configarr 1.36.0** adds Sonarr v5 support and TRaSH profile quality sizes for it. The stack runs Sonarr 4.0.20, and configarr stays opt-in (`profiles: ["manual"]`); its dry run gives the same output on both versions.

## [1.17.0] - 2026-10-23

A daily check for requests that sit undownloaded while every step reports success, Seerr 3.5.1's security fix, and Uptime Kuma setup steps that can be followed.

### Added
- **A daily check for requests stuck between Seerr, Sonarr/Radarr and the indexers** (`scripts/check-stuck-requests.sh`). Two Seerr requests for ITV's two-part *70 Up* sat five weeks undownloaded while EZTV and NZBgeek had both parts at 1080p, and every step reported success: a TMDB *movie* entry for a TV broadcast had Radarr searching for a film that can't exist; a duplicate TMDB TV entry made Seerr ask Sonarr for "season 10" of a show whose TVDB seasons are numbered 1964 … 2026, so Sonarr monitored nothing and Seerr logged "accepted"; and the release groups name it `70.Up.S10E01` while Sonarr knows *The Up Series*. Three naming authorities, and nothing checking that a request became monitored, findable episodes. The check reads Seerr's requests and asks Sonarr and Radarr what became of each: a season number TVDB doesn't have, requested seasons left unmonitored, episodes aired `STUCK_DAYS` (3) ago with no file and no grab in history, an available movie in Radarr for `MOVIE_STUCK_DAYS` (7) with no history, Seerr's own *Failed* state or a request never handed over, and any monitored series with no monitored season. One `info` notice goes to the Home Assistant panel (tag `stuck-requests`, so each day's replaces the last); nothing is posted on a clean run. Dry run by default; `--post` sends, `--test` proves the webhook. Keys are read from the containers and never printed. Bats tests stub `docker` and `curl` and model the real cases. Setup and the cron line are in `docs/MAINTENANCE.md`; the case is written up in `docs/TROUBLESHOOTING.md`.
  - **The commonest cause turned out to be "RSS missed it".** Sonarr and Radarr only grab from their RSS sync and never search the backlog, so a release RSS missed (an indexer in backoff that hour, a post outside the window) is never found until someone clicks Search. Two films had sat 130 and 171 days with approved releases on NZBgeek the whole time; one `MoviesSearch` grabbed and imported both. A never-grabbed title now gets the app's own release search and is sorted, in order: a release it would take → RSS missed it, and `--apply` queues the search; every release rejected → the reasons; nothing while Prowlarr has an indexer in failure backoff → the zero is not trusted; nothing → a Prowlarr title search tells a TV broadcast with a TMDB movie entry (only `S01E01`-style hits: delete it and request the series) from "no enabled indexer carries it, or names it differently". Every release search hits the indexers for real, so they run `SEARCH_PAUSE` (3 s) apart under a `MAX_SEARCHES` (20) cap: fifteen back to back put NZBgeek and EZTV into Prowlarr's five-minute backoff, and every search in that window returned a zero that read as "nobody carries it". A film still in cinemas with no home release date, or whose home release is still to come, is waiting correctly and is not reported.
  - **An imported file that cannot be its episode.** The opposite failure looks like success to every step: three shows share the plain title *Queer as Folk*, NZBgeek's untagged `Queer.as.Folk.S01Exx` names belong to the US run and the 2022 reboot, and Sonarr files an untagged name under whichever library series carries the title, so the UK series' season 1 was "imported" as the reboot's first episode and the US run's episodes 2 to 8. Seerr and Jellyfin called it done; only the runtimes (44 to 55 minutes against TVDB's 32 to 36) said otherwise. Every imported episode file's length is now compared with TVDB's runtime for its episode. A file `RUNTIME_TOLERANCE` percent (40) or more off is reported with its scene name and both runtimes when another series in the library shares the plain title, since that is the mechanism; without a same-named sibling the mismatch is shown under `-v` only, because TVDB's slot lengths and extended episodes are off by that much on their own. Delete the files in Sonarr and search again, and check the season's other files: five of the eight were 29 to 39 percent long.

### Changed
- **Seerr `v3.5.0`→`v3.5.1`.** Security-only: Node.js `22.23.2`→`22.23.4`, which distrusts the compromised eMudhra intermediate CA certificates ([CVE-2026-113470](https://www.cve.org/CVERecord?id=CVE-2026-113470)). Upstream changed its Dockerfiles and `package.json` only; no database migration (55 before and after). The config volume was backed up with the container stopped, and a snapshot of its settings, request and user counts and `integrity_check` taken before the bump matched afterwards apart from the version line. Seerr takes about three minutes from container start to `Server ready` on a NAS CPU; the healthcheck's `interval: 2m` × 3 retries allows for it.
- **Dev dependencies:** dotenv `16`→`18` for the e2e tests, and CI's `upload-artifact` `v7.0.1`→`v7.0.2`.

### Fixed
- **The Uptime Kuma setup steps couldn't be followed on a real install.** `docs/HOME-ASSISTANT.md` said "Post URL as above" and left out HTTP Method, the Additional Headers checkbox and removing the notification it replaces. It now walks Kuma 2.5.6's *Setup Notification* form in Kuma's own labels, says where the Post URL comes from (`HA_WEBHOOK_URL` in `.env`, with a one-liner that copies it to a Mac clipboard without displaying it), and says to delete an older notification so alerts don't arrive twice. It also mis-stated Kuma's *Home Assistant* type: that type notifies every device by default; the objection is that it bypasses this automation's wording, levels and replace-on-recovery.

## [1.16.1] - 2026-10-12

DIUN is gone.

### Removed
- **DIUN.** 1.16.0 made it opt-in, but there is no reason to opt in. New image versions reach you as tag bumps in this repo: Renovate opens a PR for each, and a release ships them. A DIUN notice could only report a version the repo hadn't adopted yet or, for "rebuilt upstream", a tag that may not be the one you run. The service, its volume, its `.env` variables and the DIUN branch of the Home Assistant automation are gone, and 172.20.0.16 is free. `docs/UPGRADING.md` says what to remove from a running install.

## [1.16.0] - 2026-10-12

Alerts that actually arrive, one Home Assistant automation for all of them, consistent database backups, eight image bumps, and the UGOS updater that was quietly deleting VPN-side containers every Monday.

### Changed
- **Eight image bumps.** jellyfin `12.1`→`12.2`, qbittorrent `5.2.3`→`5.2.4`, cloudflared `2026.9.3`→`2026.10.0`, docker `29.8-cli`→`29.9-cli` (gluetun-recover), uptime-kuma `2.5.5`→`2.5.6`, beszel and beszel-agent `0.20`→`0.21`, configarr `1.32.0`→`1.34.1`. Config volumes were backed up with each service stopped, and a snapshot taken before each bump was compared afterwards. Jellyfin's libraries, item counts, plugins and `encoding.xml`, qBittorrent's preferences and categories, and Kuma's and Beszel's monitors, notifications and alerts all came out identical.
  - **Jellyfin 12.2 runs four one-way migrations** (`Startup complete` in 15 s here). One of them rewrites `encoding.xml` when `EncoderPreset` is empty; a valid preset is left alone. It also streams Dolby Vision profile 8 as `hvc1` instead of `dvh1`.
  - **Beszel 0.21 adds two fields to its database**, so 0.20 can't read it afterwards.
  - **qBittorrent 5.2.4's new "add torrent" dialog can fail on very large torrents added by hand** in the web UI ([qBittorrent#24989](https://github.com/qbittorrent/qBittorrent/issues/24989)). Sonarr and Radarr add through the API and are unaffected.
- **One Home Assistant automation on one LAN-only webhook takes every notification**: Sonarr and Radarr, Uptime Kuma, Beszel, the backup and the queue cleanup. It ships as `docs/HOME-ASSISTANT-notifications.yaml`. Every notice says what happened and what to do; `info` goes to the panel, `warning` and `critical` also push to the phone. The scripts' alerts carry a level: a failed backup is `critical`, the weekly queue report `info`.
- **Uptime Kuma alerts go through that webhook.** The docs had Kuma use its *Home Assistant* notification type, which calls `notify.notify` directly and on a typical install reaches no phone. Kuma now posts a custom JSON body: a monitor going down pushes, coming back up replaces it in the panel. A monitor's description is added to its down message; the VPN Check monitor's says where its failures are logged.
- **DIUN is opt-in** (`--profile diun`). Renovate opens a PR for each new image tag, which is the thing to act on, so DIUN only repeated it. Its "rebuilt upstream" notice also fired for tags you don't run, because its payload doesn't say which tag a container uses; that wording now says so.
- **Renovate opens its PRs whenever it runs.** Its "before 9am Monday" window passed with eight bumps queued and no PR, because the hosted app didn't run in it. Its config is migrated to current syntax, and qBittorrent's `14.x` and `20.04.x` tags from old LinuxServer builds, which sort above 5.x, are ignored.
- **The nightly backup now includes the Sonarr, Radarr and Jellyfin databases**, consistently. Sonarr and Radarr are backed up through their own Backup API; Jellyfin's database is copied with SQLite's online backup API from a read-only mount. Every copy must pass `integrity_check`. A failed volume no longer ends in exit 0: the rest is archived, then the script exits 1.
- **Seerr and Bazarr no longer depend on gluetun.** Neither talks to anything behind the VPN, and the dependency meant an `up -d seerr` also processed gluetun, recreating it if it had drifted.
- **The weekly queue sweep leaves downloads "matched by ID"** for a manual import instead of blocklisting and deleting them, and names them in its report.

### Fixed
- **UGOS's Docker image updater deleted VPN-side containers.** Every Monday at 04:00 it removes a container whose tag was re-pushed upstream and recreates it from its saved settings. That always fails for containers in gluetun's network namespace, after the old one is gone. Prowlarr, qBittorrent and SABnzbd disappeared this way for two hours at a time until the 06:00 backup's safety net ran `compose up` for them. Turn the updater off (see `docs/SETUP.md`; `docs/UPGRADING.md` used to recommend it). The safety net now covers every arr-stack service, flaresolverr, seerr and bazarr included, and a bats test keeps its list in step with the compose file.
- **Backup failures and queue reports were never sent.** Both scripts read `HA_WEBHOOK_URL` only from the environment, which cron doesn't set; they now read it from `.env`.
- **DIUN's webhook arrived with an empty body**: it sent no `Content-Type`, so Home Assistant didn't parse it. The DIUN docs also read a field DIUN never sends.
- **The port/IP conflict check saw 3 of 18 published ports.** It grepped the YAML; it now reads each file's rendered compose model.
- **Hook check 8 relied on the NAS's `grep -P`** and reported OK when `pihole.toml` couldn't be read. It now parses both DNS files locally and also flags a name defined twice.

## [1.15.0] - 2026-09-28

One licence for the whole repository, and the fixes found on the way.

### Changed
- **The repository is PolyForm Noncommercial 1.0.0, code and docs alike.** Everything adapted from leonardoazeredo/ultimate-arr-stack (CC BY-NC 4.0) was removed and written again from this repo's own requirements, without reference to the removed code: the compose architecture tests and their helper, the e2e helpers and the networking, VPN, resilience and API tests, `check-vpn.sh`, `detect-vpn-zombies.sh`, the shellcheck, VPN-zombie and hook-installation bats files, the CI workflow, the quality-control map, `setup-hooks.sh`, and a few smaller pieces. Copies distributed earlier keep the terms they came with.
- **The rewrite checks more than it replaced.** e2e runs 59 checks (was 44), including routing for every `.lan` host and egress measured inside each container. The architecture tests also require every static IP to sit outside the dynamic range. `check-vpn.sh` compares IPv4 exits only, so an IPv6 answer can't hide a leak. The zombie detector suggests a forced recreate, since `docker restart` can't rejoin a namespace. CI builds an npm lockfile so the SBOM and trivy see the JS dependencies (dev dependencies now block on HIGH/CRITICAL), and the nightly scan now includes configarr.
- **Tailscale runs with every capability dropped except NET_ADMIN and NET_RAW**, and with `no-new-privileges`. Without NET_RAW the legacy iptables it uses can't install the subnet-router and exit-node rules, and says nothing.

### Fixed
- **The pre-commit hook died mid-run.** Under bash 4.1+ (Linux, CI, Homebrew bash) `((ERRORS++))` from 0 tripped `set -e`, so the first failure ended the hook with no later checks and no summary, and a warning-only hit blocked silently. A NAS hostname in a tracked file did the same on every bash.
- **Backups:** `--encrypt` with a destination renamed the ciphertext to `.tar.gz`; encrypted archives were never rotated; and the plain-text working copy (every volume, `.env` included) was never removed. On the NAS, whose `/tmp` is RAM, 26 of them had reached 5.8 GB.
- **The secret scanner let one `${VAR}` line excuse a real password elsewhere in the same file.** Each assignment is now judged on its own.
- **Docs:** stale capability claims, the Seerr/Bazarr `depends_on` comments, quality-profile names that only exist after configarr runs, and CONTRIBUTING's fixed test count.

## [1.14.1] - 2026-09-28

The three things meant to announce image updates had all been silent. This fixes the two that live in the repo.

### Changed
- **Seerr v3.4.1 → v3.5.0.** Its one breaking change is to direct callers of `GET /settings/{plex,jellyfin}/library` with `sync`/`enable`; nothing here uses them. It also sends Jellyfin the `Authorization` header Jellyfin 12 requires. Config volume backed up first; the 1.13.5 start command still applies (same `npm start`, same `DOCKER` marker).
- **Renovate never auto-merges, and every PR it opens says to test on the NAS first.** The patch auto-merge rule for LinuxServer images would have put untested bumps on `main`. Renovate itself has never run here: `renovate.json` landed in March, but the Renovate GitHub App was never installed, so there has never been a PR or a dependency dashboard. Installing the app is the one step the repo can't take for you.

### Fixed
- **The image check read one page of a GHCR tag listing.** GHCR lists tags oldest first, so Seerr's first page stopped at v3.1.0 and v3.5.0 went unreported while the check cached "current". It now follows the `Link: rel="next"` header, requires every page to be a real answer, never sends the token off `ghcr.io`, and reports a listing too long to finish as a named skip rather than "current".
- **Image-check cache entries now expire on their own clock.** The 24 h TTL was the cache file's age, and every write rewrote the file, so any new entry renewed all the stale ones. Entries now carry a timestamp; old-format lines are re-checked.
- **Docs caught up with the code:** combined compose commands that put Cloudflared or Tailscale in the same call as the core files, which runs the stack under the wrong project name; Radarr's SABnzbd host and Pi-hole's upstream in APP-CONFIG; Prowlarr → Sonarr/Radarr addresses in the VPN migration guide; WireGuard leftovers in REFERENCE; backup/restore details; and more (commit `f8ab5dc`).

## [1.14.0] - 2026-09-28

Twelve image bumps, and three things that had been quietly broken for months: configarr, duc's web UI, and the image check's view of dnscrypt-proxy.

### Changed
- **Twelve image bumps.** sonarr `4.0.19`→`4.0.20`, radarr `6.3.0`→`6.4.4`, prowlarr `2.5.2`→`2.6.5`, bazarr `1.6.0`→`1.6.2`, jellyfin `12.0`→`12.1`, pihole `2026.07.2`→`2026.09.0`, cloudflared `2026.9.1`→`2026.9.3`, tailscale `v1.102.3`→`v1.102.5`, uptime-kuma `2.5.4`→`2.5.5`, beszel and beszel-agent `0.19`→`0.20`, configarr `1.30.2`→`1.32.0`. Every config volume was backed up with its service stopped, and each service was checked against a snapshot taken before the bump, not just its healthcheck. Series, movies, root folders, download clients, indexers, quality profiles, custom formats, Bazarr's profiles and providers, Pi-hole's lists and resolution, Kuma's monitors and Jellyfin's libraries, plugins, item counts and `encoding.xml` all came out identical.
  - **Sonarr, Radarr and Prowlarr trust `X-Forwarded-For` only from a new *Trusted Networks* setting** (empty by default). Through Traefik, *Authentication Required: Disabled for Local Addresses* no longer counts as local, so `sonarr.lan` and the rest will ask for a login. Set it to **Enabled** rather than trusting `172.20.0.0/24`: Cloudflare Tunnel traffic reaches the apps from cloudflared's bridge address, so on older versions that mode let tunnel visitors past the login.
  - **Jellyfin 12.1 runs three one-way database migrations** (27 s here, `Startup complete` in the log is the signal). It rewrote `encoding.xml` with identical content; hardware transcoding settings survived.
  - **Pi-hole 2026.09.0 (FTL 6.7.1) and Bazarr 1.6.1–1.6.2 are security releases.** Pi-hole's `webserver.advancedOpts` and `misc.dnsmasq_lines` can no longer be changed from the API or web UI; env vars and `pihole.toml` still work.
- **configarr is opt-in.** It sat in the utilities file as an ordinary service, so any bare `docker compose -f docker-compose.utilities.yml up -d` ran it. A run creates the quality profiles its config names and, with `reset_unmatched_scores`, zeroes every score on them it doesn't list. It now sits in a `manual` compose profile; `docker compose ... run --rm configarr` works as before.

### Fixed
- **configarr pointed at `gluetun:8989` and `gluetun:7878`**, which stopped answering when Sonarr and Radarr moved off the VPN in 1.7.23. Every run since failed both instances and still exited 0. The example config now uses `sonarr:8989` and `radarr:7878`.
- **duc's web UI hadn't answered since its container was recreated on 2026-09-02.** nginx's workers died on `setgid(33)`: `cap_drop: ALL` removed SETUID/SETGID and only CHOWN and DAC_OVERRIDE were added back. Both are now added.
- **duc's index had not updated since 2026-03-30.** A scan killed mid-write left `duc.db` corrupt (tokyocabinet has no journal, and the image's `startup.sh` ignores SIGTERM, so any `docker stop` during a scan ends in SIGKILL), and every scan since died a few seconds in with `fatal error: out of memory`. `duc/scan.sh` replaces the image's `/scan.sh`: it indexes into a scratch file and renames it over the live index only when duc succeeds, so a killed scan never touches what the UI reads. It also takes a `flock` instead of the upstream lock directory, which outlived a killed scan and turned every later scan into a silent no-op. The shellcheck test now lints every tracked `*.sh` file; its globs had missed this script, `setup-hooks.sh` and `tests/run-tests.sh`.
- **The pre-commit image check could never report a dnscrypt-proxy release.** All 100 of its newest Docker Hub tags are CI builds, so no version tag survived the filter and the image was "skipped - registry unavailable or rate-limited" on every run. It now re-queries for dotted tags when the first page has none, and names each skip with its real reason: the registry did not answer, or it answered with no version tags. bats covers both, and both new tests fail on the old script.
- **The compose checks couldn't see a service behind `profiles:`.** They render each file with `docker compose config`, which drops inactive profiles, so configarr would have vanished from every architecture check. They now render with `--profile '*'`, and a new test hides an untunnelled qBittorrent behind a profile and expects the violation.
- **The Sonarr, Radarr and Prowlarr screenshot tests** waited for `networkidle`, which Radarr only reached after its telemetry call to a dead `sentry.servarr.com` timed out (~20 s of a 30 s budget). They now wait for the dashboard's own toolbar. The Prowlarr test had been saving a blank page.

## [1.13.5] - 2026-09-28

### Fixed
- **Seerr no longer warns that its config volume isn't mounted** ([#49](https://github.com/Pharkie/ultimate-arr-stack/issues/49)). The warning (*"The /app/config volume mount was not configured properly. All data will be cleared…"*) was a false alarm on every fresh install. Seerr checks for a marker file, `/app/config/DOCKER`, which its image ships so a missing mount gets noticed. Docker copies image contents into a new named volume, so the marker landed in the very volume it was meant to detect. The data always persisted. The Seerr service now deletes the marker on start (`command:` in `docker-compose.arr-stack.yml`, keeping the image's own `npm start`). A new e2e test asserts Seerr's `/api/v1/status/appdata` passes; it fails against the unpatched live stack. TROUBLESHOOTING.md said to wipe and recreate the volume. That can't work, because the new volume gets the marker too, and the documented `compose stop` leaves the stopped container holding the volume, so `docker volume rm` refuses. The section now explains the cause and the one-line fix.

### Changed
- **Seerr drops `cap_add: CHOWN, DAC_OVERRIDE`.** They never took effect. Seerr runs as UID 1000, and a non-root process gets no effective capabilities from `cap_add`: `CapEff` was 0 for every process in the container. Their comments assumed a root-owned volume, but Docker creates it with the image's node ownership. The container now runs with `cap_drop: ALL` and nothing added back.

## [1.13.4] - 2026-09-15

### Changed
- **Jellyfin's TV library runs TheTVDB first.** Jellyfin ships with only TMDB, and TMDB's split anthology entries can carry the anthology's TVDB id: Sonarr's *Monster (2022) [tvdbid-389492]* folder was identified as *Monster: The Lizzie Borden Story*, with her posters and title over the Ed Gein episodes and the anthology's cast underneath. APP-CONFIG.md §4.1 now installs the TheTVDB plugin, puts it first for Series, Seasons and Episodes, and turns on season-name import so anthology seasons label themselves. Docs only; the setting lives in Jellyfin, not in the compose files or the configure script.

## [1.13.3] - 2026-09-15

### Added
- **Seerr takes series metadata from TVDB.** Seerr searches TMDB, Sonarr speaks only TVDB, and they disagree on how some shows are cut up: TMDB follows the streamer's marketing (three separate *Monster* series), TVDB files one anthology with four seasons, and release groups name files by TVDB. With TMDB metadata Seerr asked Sonarr for "Season 1" of the split entry — the wrong season of the anthology, or nothing — so a show that looked fine on the page failed after the click (*Monster: The Ed Gein Story*, added in Sonarr by hand). `configure-apps.sh` now has a Seerr section (`--only seerr`) that sets both the TV and anime provider to TVDB, reads the value back rather than trusting the write, and skips when the wizard hasn't run yet; bats checks the read-back and that the section never demands gluetun, and the e2e suite asserts the live setting. Documented in APP-CONFIG.md with the failure it prevents and the one it can't (a show TVDB files only as someone else's season still needs Sonarr directly).

## [1.13.2] - 2026-09-14

### Added
- **Audiobooks play on the TV.** Jellyfin classifies a `.m4b` as an AudioBook item in any library type, and the Android TV app cannot play AudioBook items — only the web client implements the Books library. `scripts/audiobooks-tv-mirror.sh` hardlinks every `.m4b` in the audiobook folders and the two `other` lanes as a `.m4a` under `/data/media/audiobooks-tv/`, where a Music-type library gives the TV a plain audio track: same bytes, no space, originals and the web's chapter UI untouched; links whose source is gone are pruned. Unit-tested on a throwaway tree by inode; a cron line and the library setup are in MAINTENANCE.md and APP-CONFIG.md.

## [1.13.1] - 2026-09-14

### Changed
- **`uptime-kuma` pinned to `2.5.4`** instead of the major-only `2`. The floating tag meant the version changed whenever the container was recreated — the UGOS Monday maintenance run had already moved it to 2.5.4 without anyone choosing to — and the pinning test could not see it. Renovate now proposes the bumps like every other image.

## [1.13.0] - 2026-09-14

The repo gets CI, three guards for the rules the compose files could silently lose, and a shared project name that is written down instead of inherited from a directory. Everything in it went through the new gate — and through three reviews that found the first cut's own blind spots.

### Added
- **CI.** `.github/workflows/ci.yml` runs on every pull request and on `main`: the bats suite (which now also drives the hook's doc-link check, and is guaranteed a network for the registry-tag checks), lint (actionlint, hadolint, shellcheck at warning as an advisory), and a supply-chain job (syft SBOM as an artifact; trivy over the tree for vulnerabilities, misconfiguration and secrets, blocking at HIGH/CRITICAL). A nightly job scans every image the compose files pin and publishes a per-image count table — diagnostic, never blocking. Every action is pinned to a commit SHA and every tool image to a digest; Renovate keeps the SHAs current. This does not change the NAS rule; it is the gate a contributor without the local hooks passes through. `CONTRIBUTING.md` documents the jobs and the pinning policy.
- **Three architecture tests** in `tests/compose-validation.bats`, each with a negative case that proves it can fail: every BitTorrent or Usenet client runs inside gluetun's namespace (by name and by image pattern — the positive rule nothing asserted before); every compose file pins its project name and the core three share `arr-stack`; the `arr-stack` subnet, `ip_range` and gateway stay pinned — the lines CLAUDE.md calls a live hazard.
- **`docs/QUALITY-CONTROL-MAP.md`** — which surface (hook, local, CI, nightly, NAS) checks which capability, and the five gaps it makes visible. Adapted, with the tests above, from leonardoazeredo/ultimate-arr-stack's quality plan.

### Changed
- **The three core compose files pin `name: arr-stack`.** They have always been one project — it is why `--remove-orphans` on any of them deletes the others' containers — but the name came from the deploy directory. No-op on a directory called `arr-stack`; `docs/UPGRADING.md` covers the two paths for any other name, including `COMPOSE_PROJECT_NAME` in `.env` as the zero-migration one.

## [1.12.2] - 2026-09-13

### Changed
- **Jellyfin mounts the whole data root read-only** (`${MEDIA_ROOT}:/data:ro` instead of `${MEDIA_ROOT}/media:/data/media:ro`) so a Books library can index the `other` download lane — an audiobook grabbed from Prowlarr's search page appears in Jellyfin without being moved. Existing library paths under `/data/media` are unchanged. Recreate Jellyfin after pulling; on 12.0 wait for `Startup complete` in the log, not the healthcheck.

## [1.12.1] - 2026-09-13

### Changed
- **Image bumps** — `cloudflared` 2026.9.0 → 2026.9.1, `flaresolverr` v3.5.0 → v3.5.2.

### Fixed
- **SABnzbd's `other` category now has its folder set**, so Prowlarr search-page grabs land in `<complete_dir>/other/` as documented. 1.12.0 created the category with the folder empty, which SABnzbd treats as "straight into the completed folder" — the first real grab landed beside `tv/` and `movies/`. `configure-apps.sh` corrects an existing empty-folder category on its next run.

## [1.12.0] - 2026-09-11

A review of the previous release's Bazarr work found it wrong in three ways and the script's success reporting wrong in one; both are rebuilt and proven against throwaway instances, and a fresh install now gets working cross-namespace connections and a download lane for everything that isn't TV or a movie.

### Added
- **An `other` lane for downloads that are neither TV nor a movie.** Prowlarr's search page had a download button that did nothing — Prowlarr had no download clients of its own, so a grab produced no event, no error and no History entry; only Sonarr and Radarr could ever send anything anywhere. `configure-apps.sh` now gives Prowlarr qBittorrent and SABnzbd as its own clients (both `localhost` — it shares Gluetun's namespace) with category `other`, creates that category in both clients (`/data/torrents/other`, `/data/usenet/complete/other`), and the e2e suite asserts Prowlarr's clients pass their own connection test and the categories exist. Nothing imports from `other`; it is a landing spot, and it inherits the executable exclusions and the scan.
- **`--only <section>`** runs one section of `configure-apps.sh` — `bazarr`, `qbittorrent`, … — and touches nothing else. `BAZARR_CONTAINER=<throwaway> --only bazarr` is now a genuinely isolated test; before, the documented "test against a throwaway" workflow still reconfigured the live qBittorrent, Sonarr, Radarr, Prowlarr and Pi-hole, and setting the container without `BAZARR_PORT` read the throwaway's API key while writing to the live port. The port is now read from `docker port`.
- **Tests for the HTTP layer and the language plan**: `tests/configure-helpers.bats` stubs curl to prove a refused connection is not a ✓, a timeout returns 2 with the diagnosis, a dry run sends nothing and a bad timeout value is refused; `tests/bazarr-language-plan.bats` drives the plan through every profile state above; the e2e suite asserts the live Bazarr has an English profile that both defaults point at.

### Fixed
- **`configure-apps.sh` wrote `localhost` for every cross-namespace connection, which reaches nothing on a fresh install.** Sonarr and Radarr live on the bridge since the VPN migration, so their download clients must be `gluetun:8085`/`gluetun:8080`, and Prowlarr — inside Gluetun's namespace, where DNS is Pi-hole — must reach them by static IP (`172.20.0.10`/`.11`) with `http://gluetun:9696` as its callback URL. `docs/MIGRATION-arr-off-vpn.md` had listed exactly those values; the script never got them, and passed on this stack only because it skips what already exists. Verified against the live configs, which were corrected by hand at migration time. The REFERENCE connection table said `sonarr:8989` for the same hop; corrected to the IP.
- **Bazarr's subtitle profile is managed by name or contents, and both defaults point at its real id.** `configure-apps.sh` manages the profile named `English` — adopting an existing profile whose languages match whatever it's called, or creating one with the next free id — makes its languages exactly `SUBTITLE_LANGUAGES` (default `en`; add or remove a language and the script follows), and never touches any other profile. It runs *before* the Sonarr/Radarr connections, because Bazarr gives a series or movie its profile when it first inserts the row and connecting starts that sync at once. Before: a profile was created only when the list was empty, the defaults were hard-coded to id 1 (which reported ✓ against a profile that didn't exist), every profile was pruned to English, and the profile came after the connections — so a fresh install's whole library ended up with no profile. The decision is `scripts/lib/bazarr-language-plan.py`, unit-tested against each of those states.
- **A failed write is reported as a failure.** `_api_request` returned the HTTP status as its exit code, and bash reads curl's `000` — its write-out on a failed connection — as 0, so every `if api_post …; then ok` was green on connection-refused. Both wrappers now share one bounded curl capture (`--connect-timeout 5`, `--max-time` from `API_TIMEOUT`, default 60 s; `BAZARR_SCAN_TIMEOUT`, default 600 s, for the one Bazarr write that rescans the library) and return 1 on any failure; a timeout prints what may have happened and which knob raises the bound. Knob values are validated — `90s` used to make curl print a usage error, `0` silently removed the bound. The qBittorrent and SABnzbd sections' own curls are bounded the same way.
- **No `docker restart bazarr` after the Bazarr section, and no hang.** Bazarr applies settings inside the POST and never restarts its process for them (v1.6.0 source: the only restarts on that path are its SignalR clients). The bounce cost the ~40 s healthcheck window on every fresh run and, once writes were bounded, could fire into a request Bazarr was still executing. `docs/APP-CONFIG-ADVANCED.md`'s contract, which said the opposite, is corrected.
- **`configure-apps.sh` exits non-zero when any step failed.** It printed "Some steps failed" and then exited 0, so a cron line or CI step reading its status saw success.
- **`--help` printed a truncated header.** It used fixed `head`/`tail` offsets, so the "What stays manual after this script" section fell off the end the moment lines were added above it. It now prints the whole comment block.

## [1.11.0] - 2026-09-10

A public indexer served malware for a day, the stack's defences held, and the tool meant to preview changes turned out to be incapable of previewing anything.

### Added
- **qBittorrent rejects executables at the metadata stage** (`excluded_file_names`, set by `configure-apps.sh`). On 2026-09-10 LimeTorrents served five poisoned results against routine new-episode searches: three ~1 GB Windows executables named after real release groups (CAKES, ETHEL), and two "S06" season packs that actually contained S05. Sonarr refused every one on import ("Caution: Found executable file"), so nothing reached the library — but the refusal happens *after* the full download, and ~2.9 GB of malware then sat in `/data/torrents/tv` where nothing would ever have looked. Now a poisoned release arrives as a no-op.
- **`scripts/scan-executables.sh`** reports executables already on disk, on demand or from cron; **`tests/e2e/media-hygiene.spec.ts`** asserts the steady state. Both were proven to fail on a planted decoy before being trusted.
- **Bazarr enforces which subtitle languages it searches for.** The existing step only checked that profile 1 was the *default*, never what it contained, which is how Latvian sat inside it while reporting "already configured" — and Bazarr spent every nightly search hunting Latvian subtitles for the whole movie library. The POST semantics were read from Bazarr's own `api/system/settings.py`: `languages-profiles` is authoritative and deletes any profile you leave out, so the full list is always read and sent back.

### Fixed
- **`configure-apps.sh --dry-run` reports real deltas.** Every section opened with an early-return block that printed "Would:" for all 29 settings unconditionally and ended `0 configured, 0 skipped` — it could not distinguish already-set from missing, which is the one thing a dry run exists to do. State reads now run in both modes and only the writes are suppressed, at the choke points every write already passes through. Proven with a canary: a missing category is reported as `Would:` and not created.

### Changed
- **Image bumps** — `cloudflared` 2026.8.2 → 2026.9.0, `docker` cli 29.7 → 29.8 (gluetun-recover), `beszel` and `beszel-agent` 0.18 → 0.19, `sabnzbd` 5.1.2 → 5.1.3, `jellyfin` 10.11 → 12.0 (major; config volume backed up first, all 34 migrations verified in the logs, `Startup complete` in 3m41s). Two traps found on the way, both in `docs/UPGRADING.md`: 12.0 rejects the `<EncoderPreset xsi:nil="true" />` that 10.11 writes and silently resets hardware transcoding to defaults — acceleration `none`, tonemapping off — while playback carries on in software; and its healthcheck reports healthy about ten seconds in, while the migration is still running.
- **Live Prowlarr changes, not in this repo:** LimeTorrents, The Pirate Bay and YTS disabled; EZTV and showRSS dropped to priority 50 with NZBgeek at 10. Every indexer had been sitting at the default 25, so usenet held no ranking advantage. The delay profile (usenet 0 min / torrent 30 min) was already correct and is not the control here — it sequences protocols, it does not vet content.


## [1.10.1] - 2026-08-28

1.10.0's OpenVPN fix was incomplete, and the way it was verified is why.

### Fixed
- **Gluetun also needs SETUID on the OpenVPN path.** Once the tunnel establishes, OpenVPN drops privileges and died on `setuid('nonrootuser') failed: Operation not permitted (errno=1)` — one step further than the chown error 1.10.0 fixed, and reported by the same person. gluetun writes `user nonrootuser` into `target.ovpn` unconditionally: its own settings summary prints "Run OpenVPN as: root" while writing that line, and `OPENVPN_PROCESS_USER=root` does not remove it either, so the setuid cannot be configured away. SETGID is deliberately not granted — there is no `group` directive and the tunnel completes without it.

### Added
- **`tests/openvpn-caps.bats` exercises the OpenVPN path against a real tunnel.** 1.10.0 was verified with dummy credentials, where OpenVPN exits at AUTH_FAILED — and setuid happens *after* authentication, so the check could not have observed the failure it claimed to rule out. Provider credentials were never the obstacle: a second container running OpenVPN in static-key mode is a real peer, with no PKI and no secrets in the repo. The test reads the capability list from `docker-compose.arr-stack.yml` rather than restating it, so it fails when that file changes, and it carries its own negative case — deleting the SETUID line fails it with the exact setuid error.


## [1.10.0] - 2026-08-27

A reader's Gluetun wouldn't start on a UGREEN NAS. The capability that was missing turned out to break a second thing on every VPN type, and three more checks nearby turned out to be incapable of failing.

### Added
- **`check-vpn.sh` runs every 5 minutes from cron into an Uptime Kuma push monitor**, which alerts when the pings *stop* — so it also catches the check not running at all. `detect-vpn-zombies.sh` would have caught this release's namespace breakage; nothing invoked it.
- **A DNS probe in `check-vpn.sh`**, covering what Gluetun's health check deliberately stopped watching. It runs before the egress checks, which all resolve hostnames and would otherwise blame egress for a DNS fault.
- **Tests harvested from `feat/harvest-e2e-coverage`** — unit tests for `detect-vpn-zombies.sh`, a live namespace check in the e2e suite, *arr reachability assertions, and shellcheck over the repo's own scripts.

### Fixed
- **Gluetun's `cap_drop: ALL` was removing CHOWN and DAC_OVERRIDE, which it needs.** `VPN_TYPE=openvpn` could never start (`chown /etc/openvpn/target.ovpn: operation not permitted`, retrying forever), and on *every* VPN type Gluetun couldn't write `/tmp/gluetun/ip` — 347 permission-denied errors in the running container, and `/v1/publicip/ip` returning an empty string throughout. Adding only `NET_ADMIN` is what every guide says, and it's correct, but only if you kept Docker's default capability set.
- **A Pi-hole wobble could tear down the VPN and never recover.** The health check resolved `github.com`/`cloudflare.com` by name, through Pi-hole, so a stall was indistinguishable from a dead tunnel — and Gluetun answers a failed health check by rebuilding the tunnel, which cannot fix DNS. On 5 August: 323 VPN rebuilds and 10 container restarts in under two hours, ending only when the container was restarted by hand. `HEALTH_TARGET_ADDRESSES` now pins the check to bare IPs.
- **`check-vpn.sh` exited 0 when it couldn't measure a service at all.** An empty egress result printed `WARN` and was skipped without touching the exit code, so the run in which all four tunneled services had lost their network still ended on "OK: every tunneled service egresses through Gluetun". The script advertises cron use, where a 0 is silence.
- **Seerr's server ids are probed rather than hardcoded to `/0`.**

### Changed
- **Image bump** — `sabnzbd` 5.1.1 → 5.1.2.
- **Never point a container at a `.lan` name** (`docs/REFERENCE.md`). They all resolve to Traefik's macvlan address, which is unreachable from the container bridge by design. Found because Sonarr's Home Assistant webhook was set to one and had been failing silently for days; Radarr already had it right.
- **The UGOS crontab trap** (`docs/UTILITIES.md`). Writing `/var/spool/cron/crontabs/<user>` directly looks like it works — the write succeeds and `crontab -l` lists the entry — but cron never reloads it and the job silently never runs. Needs `sudo crontab -u <user> <file>`.

## [1.9.1] - 2026-08-24

The licence question is settled, and one more keyword the sweep was guessing at.

### Changed
- **The four files held back under CC BY-NC 4.0 are gone, reimplemented rather than relicensed.** They were adapted from [leonardoazeredo/ultimate-arr-stack](https://github.com/leonardoazeredo/ultimate-arr-stack), so moving them was never ours to do; the request sat in issue #20 from 2026-08-15 with the author tagged and went unanswered. Silence is not agreement and was not treated as agreement. Instead the dependency was removed: `tests/e2e/helpers.ts`, `tests/e2e/vpn-security.spec.ts`, `tests/e2e/networking.spec.ts` and `scripts/detect-vpn-zombies.sh` were rewritten from their behaviour, contain none of that work, and now sit under `LICENSE-code` with everything else. **The whole repository is on PolyForm Noncommercial for code and CC BY-NC 4.0 for prose, with no carve-outs.** Nothing is withdrawn from anyone — every copy already distributed under CC BY-NC 4.0, including that fork, keeps those terms permanently, and the original stays credited in this repository's history. Stated precisely, because the distinction matters to anyone relying on it: this was a *behavioural* reimplementation, not a formal clean-room one — the author had read the originals while debugging earlier the same night, so the expression is independent but the provenance is not blind. The public API of `helpers.ts` is unchanged, since the names the specs import are an interface rather than expression.
- **`scripts/detect-vpn-zombies.sh` now separates two failures it previously reported identically** — a container joined to a namespace that has been destroyed, versus one joined to a live container that is not the Gluetun in service. Both are broken and both need the same fix, but they describe very different events, and the distinction is worth having at 2am. Absent or stopped containers are now listed as unchecked rather than passing silently.

### Fixed
- **The queue sweep tested for a phrase Sonarr does not use.** It matched `not an upgrade`, while Sonarr actually says `Not a quality revision upgrade for existing episode file(s)`, so the check never fired — the same guessed-keyword mistake as the `.scr` case fixed in 1.9.0, and missed for the same reason: the wording was assumed rather than read off a live record. A completed 2160p House of the Dragon grab had been sitting in the queue for **49 days** because of it, holding its full size in `/data/usenet/complete` for a file Sonarr already had at equal or better quality. Now matches `upgrade for existing`, which covers both that phrasing and the shorter variant.

## [1.9.0] - 2026-08-24

Five fixes, and the theme from 1.8.0 continues: **most of them were checks that ran, reported success or failure confidently, and were structurally incapable of being right.**

> The two download-path fixes below compounded each other: the sweep was doing its job, but every replacement it grabbed then stalled again on the unbound client. It was bailing out a boat with a hole in it.

### Added
- **Dolby Vision profile scoring for Sonarr and Radarr** — `DV (Profile 5)` at `-1000` and `DV HDR10 (Profile 8.1)` at `+500`, applied by `configure-apps.sh` to both services and documented for manual setup in `docs/APP-CONFIG.md`. Profile 5 encodes its base layer as IPT-PQ-C2, which is meaningless unless the player applies the Dolby Vision RPU, and it carries no HDR10 fallback. A Profile 5 grab of Ted Lasso S04E02 played on the Fire TV as a sharp picture with a green/magenta cast for the entire episode — the file had no colour metadata, no HDR10 static metadata and **no Dolby Vision configuration record in the MKV at all**, so nothing downstream was even told it was Dolby Vision. Sonarr had 34 custom formats and none that could tell Profile 5 from 8.1, so every candidate scored 0 and the unplayable file won on resolution alone. Disc sources are deliberately excluded from the penalty: UHD Blu-ray Dolby Vision is **Profile 7**, whose base layer *is* HDR10-compatible, and an earlier pass of the matcher flagged two Blu-ray remuxes that it would have traded away for worse WEB rips.
- **`ensure_custom_format`** in `scripts/lib/configure-helpers.sh` — create-if-absent plus score-in-every-profile, idempotent on both halves. `Reject ISO` moved onto it rather than growing a third copy of fifty near-identical lines.

### Fixed
- **qBittorrent was never bound to the VPN tunnel, so no torrent could reach a single peer.** It shares gluetun's network namespace, which holds `lo`, `eth0` (the arr-stack bridge), `eth1` (vpn-net) and `tun0` (the WireGuard tunnel). With no interface binding set, libtorrent announces from *every* address it can see — and gluetun's OUTPUT chain is `policy DROP`, permitting `eth0` only to local subnets. Every announce sourced from the bridge was dropped with `EPERM`, surfacing as `Operation not permitted` against each tracker. **Nothing leaked; the kill-switch did exactly its job.** But nothing worked either: no announce escaped, no peers were found, and magnets sat in `metaDL` for days. It hid because the failure is invisible from every angle the stack watches — the WebUI answers, the container healthcheck passes, gluetun reports healthy, indexer searches return results, and **usenet is entirely unaffected**, since SABnzbd talks plain HTTPS over the tunnel and never needs a peer. Nine of ten episodes in one season arrived over usenet without touching qBittorrent; only the tenth, whose usenet articles were gone, ever fell through to torrents and exposed it. Fixed in two layers: `configure-apps.sh` now sets the binding alongside its other qBittorrent preferences (the volume-rebuild path — it already recovers the temporary password from the container log and authenticates, which a fresh volume requires), and `qbittorrent/custom-services.d/bind-vpn-interface` re-asserts it every five minutes on a configured stack, forcing a reannounce when it has to correct one so stuck torrents recover in seconds rather than waiting out a 30-minute announce interval. Editing `qBittorrent.conf` from a `custom-cont-init.d` script **does not work** and the attempt is documented so nobody reintroduces it: qBittorrent rewrites the file from memory at startup, discarding `Session\InterfaceName` on a fresh volume and both keys on an existing one. Binding to `tun0` is deliberately fail-closed — if the tunnel disappears, torrent traffic stops rather than falling back to the bridge, which presents as this same symptom.
- **The weekly queue sweep ran every Thursday, removed items, and was blind to four whole classes of stuck.** Because it *was* removing things its log looked healthy, while the queue silted up to 37 records, 34 of them dead. Stalled torrents were never tested at all: the keyword check was gated on `trackedDownloadStatus == "warning"`, but Sonarr reports a stall as `status="warning"` with `trackedDownloadStatus="ok"`, so the branch guarding the single most common failure could not execute. Partially-downloaded stalls matched no branch whatsoever — the age rules fire only at exactly 0% (`sizeleft == size`) or with no size information, so anything that pulled a few percent and then lost every peer was permanently invisible; **Star Trek Discovery S05E08 sat at 32% for 45 days across roughly six sweeps.** Usenet failures were unreachable from both directions: they arrive as `status="failed"` with `not on your server(s)`, absent from the keyword list, and carry no `added` timestamp, so no age rule could reach them either — eighteen copies of one Andor grab had accumulated. And imports blocked on `.scr` padding were missed because Sonarr words them `potentially dangerous file`, not `executable`, leaving those releases at 100%, refusing to import, several stuck over a month. All four are now covered, with the stall rules guarded by a 24-hour grace so a torrent that briefly loses its peers is left alone.

- **`configure-apps.sh` reported "qBittorrent: authentication failed" on every run, while the credentials were fine.** Two faults stacked. The username was defaulted to `admin` at declaration and never read from `.env`, which stores it as `QBIT_USER` — so it was never empty and no lookup could have run even had one existed. And with `WebUI\AuthSubnetWhitelist` covering the NAS's own subnet, qBittorrent skips the login for local callers and answers `204 No Content` with an empty body, where the check demanded `200` and `"Ok."`. Widening it to accept `204` alone would have produced a check that **cannot fail** — a deliberately wrong password returns `204` too, and `/api/v2/app/version` returns `200` with no cookie at all. The login is now followed by a real API call through the cookie jar, which fails closed against a dead port or the wrong service.
- **Bazarr's Sonarr/Radarr connection step reconfigured itself and restarted the container on every run**, contradicting the script's documented "safe to re-run". Bazarr only accepts flat form keys at `/api/system/settings`; a nested JSON body is answered `204` and then silently discarded — so the step reported success, wrote nothing, and did it again next time. `bazarr_settings_post` now sends flat keys, and the `406` that a bad value returns is the evidence the request reaches Bazarr's validator at all.
- **`APP-CONFIG-QUICK.md` still told users to point Seerr at `gluetun` for Sonarr and Radarr.** The arr-off-VPN migration updated the manual guide and `REFERENCE.md` but missed the script-assisted one, so the two contradicted each other and the quick path handed out an address that cannot work — from the Seerr container, `gluetun:8989` and `gluetun:7878` are refused outright while `sonarr:8989` and `radarr:7878` connect. Also finished the Seerr rename in the docs that still called the running service Jellyseerr; the changelog's own history of the rebrand is left alone.
- **Bazarr's other three settings steps — subtitle sync, Sub-Zero mods, default subtitle language — carried the same discarded write.** They skipped only because their values happened to match; any drift and each would have restarted the container on every run while reporting success. Two also compared far less than they wrote: subtitle sync checked `use_subsync` alone, so an edited threshold read as "already configured", and the language step checked `serie_default_enabled`, leaving the movie half and both profile ids unverified. Sub-Zero mods turned out not to be writable through `settings-general-subzero_mods` **at all** — Bazarr stores the value as a comma-separated string while also listing `subzero_mods` among its array fields, so the parser hands the validator a list against a schema demanding a string and every value is refused `406 must is_type_of <class 'str'>`. Mods are toggled one at a time through a separate `subzero-<mod>` key space, which adds on a truthy value and removes on a falsy one after normalising numeric strings to integers and literal `true`/`false` to booleans — so any other non-empty string adds regardless of intent — and adding runs without a membership check, so re-sending an already-enabled mod stores it twice. Only missing mods are sent; mods outside the intended set are deliberately left alone, since stripping one enabled by hand would put the live config permanently at odds with the script and rebuild the same restart loop. The whole API contract is now written down in `docs/APP-CONFIG-ADVANCED.md`.

### Changed
- **Image bumps** — `sabnzbd` 5.1.0 → 5.1.1, `tailscale` v1.102.2 → v1.102.3. Both patch releases surfaced by the pre-commit image check; neither needed a config change. `sabnzbd-config` was backed up before the recreate anyway, on the principle that a version bump gets a backup whether or not it is expected to migrate.
- **`CLAUDE.md` no longer hardcodes the e2e test count.** It said "All 14 tests must pass" while the suite had grown to 25, so the one number a reader would check against was wrong. It now says every test must pass, and records the two things that trip up a run: the suite needs the untracked `.env.e2e` (a git worktree won't have it, and it fails rather than skips without it — by design, since a VPN leak check that didn't run is not a pass), and one killswitch test stays skipped unless `ALLOW_DISRUPTIVE_TESTS=1`.

## [1.8.0] - 2026-08-16

A large batch. Two themes: **this repo stopped carrying things that weren't a media stack**, and **several checks turned out to be blind** — running, reporting success, and structurally unable to see the failure they existed for.

### Added
- **Licence files, and a real structure.** `LICENSE-code` (PolyForm Noncommercial 1.0.0) for compose files, scripts, tests and hooks; `LICENSE-docs` (CC BY-NC 4.0) for prose; `LICENSE` as an index explaining which applies where. Creative Commons explicitly recommend against CC licences for software — no patent grant, no source provisions, "NonCommercial" loosely defined for code. Four test/script files adapted from a downstream fork **stay on CC BY-NC 4.0** pending their author's agreement; relicensing someone else's copyright isn't ours to do. Forward-only: every existing fork keeps CC BY-NC 4.0 permanently.
- **`tests/e2e/networking.spec.ts`** — automated guards for two real incidents. Traefik recreated via the wrong compose file loses its `traefik-lan` macvlan and every `.lan` URL dies while the container reports healthy (2026-08-01); and Pi-hole's `${NAS_IP}`-pinned bindings silently fail to establish while its own healthcheck passes, because that healthcheck digs `127.0.0.1` from inside its netns (2026-08-05). Both look fine to `docker ps`.
- **`tests/e2e/vpn-security.spec.ts`** — per-service egress comparison, plus a killswitch chaos test behind `ALLOW_DISRUPTIVE_TESTS=1`, and a regression guard that Sonarr/Radarr stay *off* the VPN.
- **`scripts/detect-vpn-zombies.sh`** — detects containers bound to a Gluetun network namespace that no longer exists after a *recreate*. They stay healthy on their own localhost while being unreachable from the stack; `docker ps`, health status and deunhealth are all blind to it.
- **`tests/hooks-installed.bats`** — asserts the pre-commit hook is installed, points at `scripts/pre-commit`, and is **executable** (git skips a non-executable hook silently).
- **Tailscale exit node** (`--advertise-exit-node`) — lets a tailnet device route all its internet traffic via the NAS. Inert until approved in the admin console.

### Changed
- **Eleven image bumps.** cloudflared `2026.7.3`→`2026.8.2`, dnscrypt-proxy `2.1.16`→`2.1.18`, flaresolverr `v3.4.6`→`v3.5.0`, configarr `1.24.0`→`1.30.2`, bazarr `1.5.6`→`1.6.0`, prowlarr `2.3.0`→`2.5.2`, qBittorrent `5.1.4`→`5.2.3`, radarr `6.1.1`→`6.3.0`, sonarr `4.0.17`→`4.0.19`, tailscale `v1.98.10`→`v1.102.2`, and **SABnzbd `4.5.5`→`5.1.0` (major)**. All verified on the NAS: Radarr's DB migration clean with its library intact, qBittorrent's API and categories intact, and SABnzbd's news server, categories and paths compared against a snapshot taken *before* the bump — a healthy container proves nothing about a Usenet pipeline. Config volumes backed up first.
- **`scripts/check-vpn.sh` rewritten.** It compared Gluetun's *public* exit IP against the NAS's *LAN* IP. A routable address and an RFC 1918 one can never be equal, so the leak branch could never fire and it printed "OK: VPN is active" unconditionally. It now measures the host's real egress via a bridge-only container and requires each tunneled service to match Gluetun **exactly** — merely differing from the host would also be true of a service escaping down a third route.
- **The e2e suite is split by domain** — `ui-screenshots`, `api-assertions`, `networking`, `vpn-security`, sharing `helpers.ts`. Same 13 tests, verified by count.
- **Documentation no longer uses the maintainer's real home network** as its worked example. `192.168.1.x`, a placeholder MAC and `nasadmin` throughout. Docker's `172.20.0.0/24` and `10.8.1.0/24` are untouched — they're internal ranges, not anyone's LAN.

### Fixed
- **The update checker reported 2 available updates when there were 11.** Three independent faults, each failing toward a false all-clear: GHCR was queried **without the bearer token it requires**, so the tag list came back empty for every `ghcr.io` and `lscr.io` image — most of the stack; a **failed lookup was cached as "current"**, turning one rate-limited run into a permanent false all-clear; and `lscr.io` was routed to GHCR, whose `tags/list` **cannot sort**, so linuxserver's constant nightly pushes crowded every stable tag out of the window. Tag selection is now a positive match on `^v?[0-9]+(\.[0-9]+)*$` rather than a denylist of shapes previously seen.
- **Three checks that were quietly not checking.** `scripts/pre-commit` read `$?` *after* `fi` — that's the `if` statement's status, always 0 — so the env-var check never once blocked a commit. `setup-hooks.sh` tested `[[ -d .git ]]`, which is false in a worktree where `.git` is a file, so it exited "not a git repository" and installed nothing. `check-secrets.sh` flagged unquoted `PASSWORD=${VAR}` as a plaintext password.
- **A CHANGELOG heading deleted by an earlier edit** — the `## [1.7.26]` heading was replaced rather than pushed down when 1.7.27 was inserted, so 1.7.26's entry was absorbed into 1.7.27 and the 5 August image bumps appeared to have shipped on the 15th. Content was never lost, only its attribution to a date.

### Notes
- Releases **1.7.25 – 1.7.28 were changelogged but never tagged**; this release includes them.
- GitHub reports this repository as unlicensed. Its detector recognises thirteen licences and includes neither PolyForm nor any NonCommercial CC variant. Cosmetic — the licence files are what have legal effect.

## [1.7.28] - 2026-08-15

### Removed
- **`scripts/boot-compose-up.sh` and `scripts/boot-compose-up.service` have moved out**, to a private repo that owns the machine they run on. They were added in 1.7.25 to fix a real and nasty problem — Docker leaving `${NAS_IP}`-pinned ports unpublished after a reboot — but the script did that by hardcoding a list of *one particular NAS's* stacks, including private ones this repo has no business knowing exist. Worse, it was symlinked into place, so a public template repo was not documenting a boot sequence, it **was** the boot sequence for private infrastructure. Which stacks exist, where they live and in what order they need to start is the operator's business, not a template's.

### Changed
- **TROUBLESHOOTING.md's "Ports Not Published After Reboot" entry now teaches the fix instead of shipping it.** The symptom, the diagnosis and — more valuable — the four things that were learned painfully are all still here: wait for `dockerd` inside the script rather than trusting systemd ordering; put DNS first so it returns in ~20s rather than after the full ~5 minute sweep; let one stack's failure not stop the rest; and never `--remove-orphans`. The `Wants=` vs `Requires=`/`RequiresMountsFor=` warning stays too, since that mistake left the unit `inactive (dead)` with DNS down and nothing in `systemctl status`. Manual repair is now a plain `docker compose up -d` against this stack's own file, which is all a reader of *this* repo needs.

## [1.7.27] - 2026-08-15

### Removed
- **Camera Listen is gone from this repo**, to `Pharkie/sofa-panel-tab5` where its only consumer lives. It was a private audio bridge — Reolink camera audio transcoded to MP3 for a sofa-mounted ESPHome panel — and it had nothing to do with a media stack. Every fork of this repo was cloning it. The commit that added it (2026-08-01) argued that NAS services must deploy from here; that stopped being true once this NAS started booting stacks from four separate directories, and stack orchestration is moving out to a private `nas-ops` repo that holds paths rather than code (Frigate and Immich already work that way). Deleted: `camera-listen/`, `docker-compose.camera-listen.yml`, and its `.gitignore` entry. `scripts/boot-compose-up.sh` now points at the new location. The TROUBLESHOOTING.md reference is left alone — it is a factual record of what the 2026-08-01 `--remove-orphans` incident deleted, and rewriting history is not the job of a changelog.

### Fixed
- **The bats suite is green again — 23/23, up from 19/23.** All four failures were Camera Listen, and all four were the test suite being right. It was the only service built from a Dockerfile rather than pulled, so `camera-listen:latest` failed *both* `:latest` pinning tests *and* the registry-existence test (which tried to query a registry for an image that only ever existed locally, returning curl 56). It was also the only user of `env_file:`, which `security.bats` forbids on infrastructure containers. None of that was a flaw in the tests: they are written for a stack of pulled images, and the service that broke the assumption did not belong here. A downstream fork ([leonardoazeredo](https://github.com/leonardoazeredo/ultimate-arr-stack)) had independently hit the same four failures and worked around them with a `get_pulled_images()` helper that skips services with a sibling `build:` directive — a sound fix, and no longer needed here.

## [1.7.26] - 2026-08-05

### Changed
- **Image bumps:** cloudflared `2026.6.1` → `2026.7.3`, Pi-hole `2026.06.0` → `2026.07.2`, Tailscale `v1.98.4` → `v1.98.10`, and the docker CLI used by `gluetun-recover` `26.1-cli` → `29.7-cli`. Verified on the NAS from the branch before merge: all four containers healthy on the new tags, no unhealthy containers anywhere, Pi-hole resolving public and `.lan` names with its `${NAS_IP}:53` bindings published, Tailscale re-registered on the tailnet, and all `.lan` services answering through Traefik. The docker-CLI jump is three majors, so `gluetun-recover` was checked specifically — 0 restarts and it can still drive the docker socket (`docker exec gluetun-recover docker ps` lists containers), which is the only API surface it uses.

### Documentation
- **A Pi-hole restart poisons macOS's DNS cache for `.lan` when clients have a public fallback resolver.** While Pi-hole is down, `.lan` lookups fall through to the secondary (e.g. `1.1.1.1`), which answers **NXDOMAIN** authoritatively; macOS caches that negative answer and keeps serving it after Pi-hole returns, so every `.lan` domain looks dead while `dig @<NAS_IP>` works perfectly. Observed during this bump. The fix on each Mac is an `/etc/resolver/lan` file pinning that TLD to Pi-hole, which bypasses the fallback for `.lan` only and keeps the fallback protecting general internet access.

## [1.7.25] - 2026-08-05

### Fixed
- **Docker no longer leaves host-IP-pinned ports unpublished after a reboot** — the fault that took the entire home network's DNS down on 2026-08-05. At boot the Docker *daemon* restores `restart: always` containers itself (compose is never involved), and bindings pinned to `${NAS_IP}` silently fail to be established while the container starts anyway. Reproduced on three consecutive reboots: **the only three `${NAS_IP}`-pinned containers — Pi-hole, plus two from a neighbouring compose project — failed every time; all 13 wildcard-bound containers were unaffected.** One failed binding drops the container's whole mapping set, so Pi-hole also lost its `0.0.0.0:8081` UI. Pi-hole reported **healthy** throughout, because its healthcheck digs `127.0.0.1` from *inside* the container — so `docker ps`, health status and `deunhealth` were all blind to it. Fixed by `scripts/boot-compose-up.sh`, run at boot via `scripts/boot-compose-up.service`, which runs `docker compose up -d` across all nine deployed stacks and re-establishes the bindings. DNS is back ~20s after boot (Pi-hole's stack is ordered first); the full sweep takes ~5 minutes.

### Added
- **`scripts/boot-compose-up.sh` + `scripts/boot-compose-up.service`**, deployed to `/volume1/docker/boot-compose-up.sh` (symlinked into this repo so `git pull` updates it) and `/etc/systemd/system/`. The script waits for dockerd to accept connections before doing anything, brings each stack up independently so one failure can't block the rest (DNS matters more than Immich), logs to `/volume1/docker/boot-compose-up.log` with self-trimming, and deliberately never passes `--remove-orphans` (see the existing TROUBLESHOOTING entry — it would delete the other compose files' containers).

### Documentation
- **TROUBLESHOOTING.md "Docker: Ports Not Published After Reboot"**: the full incident, and how it differs from the neighbouring exit-128 Pi-hole entry — there the container is *stopped*; here it is *running and answering nobody*, which is much harder to spot. Three things learned the hard way and now written down: (1) the systemd unit must use `Wants=`, never `Requires=`/`RequiresMountsFor=` — the first version failed the job nine seconds into boot because `/volume1` wasn't mounted yet and **never retried**, leaving it `inactive (dead)` with nothing in `systemctl status`; (2) a **static IP does not fix this**, unlike the exit-128 case — UGOS reverts the Control Panel setting to DHCP on reboot and overrides `ifcfg-eth0` (which has said `static` since February) via its own `dhclient@eth0.service`; (3) `nasadmin` must be in the `systemd-journal` group or `journalctl` returns nothing in a way that reads as "no logs" rather than "no permission".

## [1.7.24] - 2026-08-01

### Changed
- **Seerr** v3.3.0 → v3.4.1. The bump was made live on the NAS first (config volume backed up to `seerr-config-backup-20260801-202225.tgz` beforehand); this release absorbs it into the repo. Verified on the NAS: container healthy, `/api/v1/status` reports 3.4.1, and Seerr reaches qBittorrent through `gluetun:8085`.
- **Diun now notifies about new release tags, not just digest changes of the pinned tag**: added `DIUN_DEFAULTS_WATCHREPO=true` plus a semver-only `DIUN_DEFAULTS_INCLUDETAGS=^v?\d+\.\d+\.\d+$` filter (nightlies/betas/rc tags stay silent), capped at the 25 highest tags per repo (`SORTTAGS=semver` + `MAXTAGS=25`) so daily scans don't hammer registries. Without `watchRepo`, diun only reported when e.g. `:v3.3.0` itself was re-pushed — which is why the Seerr v3.4.x releases were never noticed. Deployment gotcha (verified in diun's source — `db.First()` tracks "first check" per *repo*, not per tag): enabling `watchRepo` against an existing diun DB fires a notification for every historical tag it hasn't seen, several hundred across the stack. The DB was moved aside (`diun.db.pre-watchrepo`) so the first scan primed silently; only genuinely new releases notify from now on.

### Fixed
- **`gluetun-recover` no longer fails silently after a gluetun RECREATE**: `docker restart` of a dependent only works when gluetun was *restarted* (same container ID). When gluetun is *recreated* — which any `docker compose up -d`, even of an unrelated service, will do if gluetun's config has drifted — the dependents still point at the old container ID and restart fails with "joining network namespace … No such container". The watcher now logs that failure loudly, including the exact `docker compose up -d --force-recreate <service>` command to run. (It cannot self-heal this case: fixing it requires compose, which the watcher doesn't have.)

### Documentation
- **TROUBLESHOOTING.md "After a Gluetun RECREATE"**: documents the 2026-08-01 incident — `docker compose up -d seerr` recreated gluetun (config drift), SIGKILLing qBittorrent/SABnzbd/Prowlarr/FlareSolverr (exit 137); `gluetun-recover` and plain `docker restart` both failed on the stale container ID; FlareSolverr then wedged in a `Dead` state dockerd could never remove ("removal of container is already in progress"), which blocked compose and required a Docker daemon restart to clear. Includes the compose-recreate fix, the daemon-restart escape hatch, and a `--dry-run` check to spot an imminent gluetun recreate before it bites.

## [1.7.23] - 2026-06-27

### Changed
- **Sonarr and Radarr moved off the VPN onto the `arr-stack` bridge** (static IPs `172.20.0.10` / `172.20.0.11`), dropping `network_mode: service:gluetun`. They only ever contact metadata providers (TVDB/TMDB) and internal services — never indexers or peers — so they gain nothing from the VPN, and sharing gluetun's namespace meant every VPN reconnect briefly cut them off from Jellyseerr/Bazarr. qBittorrent, SABnzbd, Prowlarr and FlareSolverr **stay** behind gluetun (that is the traffic the VPN exists to hide). Gluetun no longer publishes 8989/7878; Sonarr/Radarr publish their own ports. Traefik routes updated to the new IPs.

### Fixed
- **Jellyseerr requests no longer fail when the VPN reconnects.** This is the structural fix for the class of problem patched defensively in 1.7.21 (gluetun namespace churn leaving Jellyseerr unable to reach Radarr/Sonarr, requests stuck on *Failed*, `Unable to get queue` errors). With Sonarr/Radarr on the bridge, the Jellyseerr/Bazarr → Sonarr/Radarr path is immune to VPN flaps. Verified end-to-end on the NAS: download-client / app-sync / Bazarr / Jellyseerr connections all test green, `Unable to get queue` errors dropped to 0, qBittorrent + Prowlarr still exit via the VPN IP (Sonarr via the home IP, as intended), and all 14 E2E tests pass.
- **Uptime Kuma monitors** for Sonarr/Radarr were still pinging `gluetun:8989`/`7878` (dead after the move) and false-alarming — repointed to `sonarr:8989` / `radarr:7878`, both back to `200 - OK`.

### Documentation
- **`docs/MIGRATION-arr-off-vpn.md`**: full runbook (backups, recreate, the NAS-side app-config changes, verification incl. a VPN-still-protects check, rollback).
- **Swept all docs to the new topology**: `REFERENCE.md` (Service Connection Guide, IP table, startup order), `APP-CONFIG.md` (download-client hosts → `gluetun`, Prowlarr apps → bridge IPs, Seerr/Bazarr → `sonarr`/`radarr`, SAB `host_whitelist` note), `ARCHITECTURE.md` (data-flow + VPN diagrams, connection examples, network table), `UTILITIES.md` (monitor URLs), `TROUBLESHOOTING.md` (stale-namespace section now scoped to qBit/SAB/Prowlarr/FlareSolverr), `MAINTENANCE.md`. Two boundary gotchas documented: VPN-side services reach bridge services by **IP** (the VPN namespace's DNS is Pi-hole, which can't resolve container names), and SABnzbd's `host_whitelist` must include `gluetun`.

## [1.7.22] - 2026-06-19

### Changed
- **Cloudflared** 2026.6.0 → 2026.6.1. Verified on the live tunnel (container healthy, Jellyfin returned HTTP 302 through the tunnel via HTTPS).
- **Pi-hole** 2026.05.0 → 2026.06.0. Config volume backed up before the bump; verified after recreate (FTL healthy in ~24s, `.lan` domains and external DNS both resolving).

## [1.7.21] - 2026-06-19

### Fixed
- **`gluetun-recover` now revives *running* zombies, not just `Exited` containers**: when gluetun restarts to rebuild its tunnel, its shared network namespace is destroyed and dependents (`network_mode: service:gluetun`) lose networking. Some are SIGKILLed and stay `Exited` (already handled); others keep **running** on the dead namespace — reachable on `localhost`, invisible to the rest of the stack, and still showing **Up (healthy)** because their healthcheck is localhost-based. The old exited-only `recover()` skipped these, which is how Jellyseerr lost Radarr/Sonarr (requests stuck on *Failed*) and Prowlarr lost FlareSolverr while every container looked healthy. `recover()` now also restarts any `gluetun.dependent=true` container whose `StartedAt` predates gluetun's current start (whole-second RFC3339 comparison, busybox-safe). Verified end-to-end on the NAS: a `docker restart gluetun` left all 6 dependents as running zombies, and the watcher auto-restarted every one once gluetun went healthy — no manual intervention.

### Documentation
- **TROUBLESHOOTING.md "Apps Unreachable After a VPN Reconnect (Stale Network Namespace)"**: documents the zombie symptom (Seerr "Unable to connect to Radarr/Sonarr", Failed requests, everything showing Up), why localhost healthchecks mask it, the built-in auto-recovery, and the manual StartedAt check/fix

## [1.7.20] - 2026-06-10

### Changed
- **Jellyseerr** v3.2.0 → v3.3.0

## [1.7.19] - 2026-06-09

### Changed
- **Cloudflared** 2026.5.2 → 2026.6.0

## [1.7.18] - 2026-06-06

### Changed
- **Cloudflared** 2026.5.1 → 2026.5.2
- **Diun** 4.31.0 → 4.33.0
- **Tailscale** v1.98.3 → v1.98.4

## [1.7.17] - 2026-06-06

### Added
- **`gluetun-recover` service**: a lightweight `docker:cli` watcher that revives any VPN-bound container that was SIGKILLed (exit 137) and left `Exited` when gluetun restarts to rebuild its tunnel. Closes a gap deunhealth structurally cannot cover — deunhealth only restarts *running-but-unhealthy* containers, never `Exited` ones, and compose's `depends_on: restart: true` only fires for compose-driven restarts, not gluetun's own `restart: always`. The watcher recovers dead dependents both on its own startup and on each gluetun `health_status: healthy` event. Triggered after qBittorrent silently stayed down for ~8h following a gluetun restart (uptime-kuma alerted but nothing auto-recovered it)

### Changed
- **Six VPN-bound services** (qBittorrent, SABnzbd, Sonarr, Radarr, Prowlarr, FlareSolverr) now carry a `gluetun.dependent=true` label so `gluetun-recover` can identify and restart them

## [1.7.16] - 2026-05-26

### Changed
- **Cloudflared** 2026.5.0 → 2026.5.1. Tested against the live tunnel via one-off container swap (precheck PASS on all 5 DNS/UDP/TCP targets, Jellyfin returned 302 via HTTPS, no behaviour change observed)

### Fixed
- **`configure-apps.sh` timing out on first-boot installs**: `wait_for_service` had a hard 60s deadline, but Sonarr/Radarr first-run DB migrations routinely take 90-120s on NAS hardware. The script would fail every app in sequence on a fresh stack. Default raised to 180s with a `WAIT_TIMEOUT` env override for tuning. Reported on Reddit
- **Cloudflared `config.yml` silently failing to write**: REMOTE-ACCESS.md instructed `sudo chown -R 65532:65532 cloudflared/` at step 1 (correctly — the container needs to write `cert.pem` during `tunnel login`), then `cat > cloudflared/config.yml` at step 3 — which now silently fails because the shell user no longer owns the directory. Step 3 file ops switched to `sudo tee` + `sudo chown`, with a one-line note explaining why. Reported on Reddit
- **`mv cloudflared/*.json cloudflared/credentials.json` erroring on re-run**: if a user re-ran setup, the glob matched only the already-renamed `credentials.json` and `mv` refused to move a file to itself. Replaced with `find ... -not -name credentials.json` which is idempotent. Reported on Reddit

### Added
- **REMOTE-ACCESS.md Traefik prerequisite callout**: the Cloudflare tunnel forwards to `http://traefik:80`; without Traefik running the tunnel comes up clean and then errors with 1016 / `no such host`, which is hard to diagnose. Added an upfront prereq pointing to LOCAL-DNS.md (or a single deploy command). Reported on Reddit
- **REMOTE-ACCESS.md note on apex DNS conflicts**: Cloudflare auto-creates an A record for the apex when a domain is added, so `tunnel route dns ... yourdomain.com` errors with "already exists" on the apex command (the wildcard succeeds). Added a one-liner pointing users to delete the existing record in the Cloudflare dashboard
- **TROUBLESHOOTING.md "Gluetun: Harmless Log Noise on Startup"**: documents the two cosmetic gluetun warnings (`/tmp/gluetun/ip permission denied` and the ICMP healthcheck falling back to DNS) that users keep reading as fatal. Includes a `wget ifconfig.me` test to confirm the VPN is actually working. Reported on Reddit
- **SETUP.md docker group tip**: kept the existing `sudo` recommendation but added the `usermod -aG docker $USER` one-liner so users who want to skip the `sudo` prefix know how

### Documentation
- **REFERENCE.md FlareSolverr row**: now notes the service is inactive until added as an Indexer Proxy in Prowlarr (with a link to the APP-CONFIG step). New users had FlareSolverr running but no Prowlarr proxy configured, then assumed it was broken when no traffic appeared in its logs

---

## [1.7.15] - 2026-05-25

### Changed
- **dnscrypt-proxy** 2.1.14 → 2.1.16

### Added
- **Tailscale subnet router** (optional): new `docker-compose.tailscale.yml` and [docs/TAILSCALE.md](docs/TAILSCALE.md) for reaching the whole LAN (Pi-hole, `*.lan` domains, admin UIs, Home Assistant) from anywhere — including hotel WiFi and CGNAT networks where IPv4 inbound is unavailable. Pinned to `tailscale/tailscale:v1.98.3`, runs as a host-network container with `NET_ADMIN`, advertises `LAN_SUBNET` from `.env`. Complementary to Cloudflared, not a replacement

### Documentation
- **`+ remote access` reframed as one tier with two combinable paths** — Cloudflared (public HTTPS for Jellyfin/Seerr) and Tailscale (private mesh VPN for the whole LAN). Updated across SETUP, README, REMOTE-ACCESS, TAILSCALE, REFERENCE, ARCHITECTURE. The decision point lives in SETUP.md's "+ remote access" section; per-path docs are scoped to that path with a brief cross-link to the other
- **REMOTE-ACCESS.md**: now scoped to the Cloudflared path, with a one-line callout pointing to TAILSCALE.md for the alternate path

---

## [1.7.14] - 2026-05-23

### Changed
- **Pi-hole** 2026.04.1 → 2026.05.0
- **Cloudflared** 2026.3.0 → 2026.5.0
- **Traefik** v3.6 → v3.7

### Fixed
- **`configure-apps.sh` hanging at "Configuring qBittorrent..."**: `wait_for_service` polled with `curl` and no `--max-time`, so a single hung connection (qBit accepting TCP but not responding during Gluetun init) silently extended the advertised 60s timeout into many minutes. Now bounded per-call, bounded wall-clock, with a 10s heartbeat showing the last HTTP code so users know it's working. Reported on Reddit
- **Cloudflared `No file cert.pem` on tunnel create**: the `sudo chown -R 65532:65532 cloudflared/` step (required on UGOS/Synology where NAS ACLs override POSIX perms) was buried as a "troubleshooting note" after the `tunnel login` command. Most users hit this on first run before seeing the note. Promoted to a required pre-step. Dropped the `chmod 777` line — doesn't actually work under ACLs. Reported on Reddit

### Added
- **`configure-apps.sh` Gluetun pre-flight check**: bail fast with a clear message if Gluetun isn't `healthy`. qBittorrent and the *arr services share Gluetun's network namespace, so without it they can't respond — without this check, the user just sees a long hang
- **TROUBLESHOOTING.md "Seerr: /app/config volume mount was not configured properly"**: documents the Seerr first-run startup check (stricter than Jellyseerr was), usually caused by a half-initialised `seerr-config` volume from an interrupted start. Fix is wipe + recreate. Reported on Reddit

---

## [1.7.13] - 2026-05-02

### Changed
- **Sonarr** 4.0.16 → 4.0.17 (patch)
- **Radarr** 6.0.4 → 6.1.1 (minor)

---

## [1.7.12] - 2026-04-28

### Changed
- **Pi-hole** 2026.04.0 → 2026.04.1 (Core 6.4.1 → 6.4.2, FTL 6.6 → 6.6.1)

### Documentation
- **TROUBLESHOOTING.md**: Added "Pi-hole: Gravity Update Fails With Empty Status" — the empty `Status: ()` symptom comes from a root-owned file in `/etc/pihole/listsCache/` (a relic from older Pi-hole images). Includes diagnose and `chown` fix
- **Routine `up -d` examples** (REFERENCE.md, UPGRADING.md): Note that users who also run utilities (beszel, configarr, duc, diun, deunhealth, uptime-kuma) should add `-f docker-compose.utilities.yml` to suppress the "orphan containers" warning. Core-only users can ignore. MAINTENANCE.md already has a dedicated "All Stacks" section for the multi-file invocation

---

## [1.7.11] - 2026-04-25

### Documentation
- **SETUP.md Step 2.1**: Added a short "How to edit `.env`" note covering `nano` for SSH users and GUI options (NAS web file manager, VS Code Remote-SSH). Beginners were trying to paste `.env` line snippets straight into the shell because the docs never said which editor to use. Reported on Reddit

---

## [1.7.10] - 2026-04-21

### Fixed
- **SETUP.md clone block**: The Ugreen and Synology sections referenced `$NAS_STACK_DIR` in `chown` before `.env` existed, causing `chown: missing operand`. The variable is now set as a shell var at the top of the clone block, so volume2 users change one line and the whole block works. Reported by u/OatStraw on Reddit

---

## [1.7.9] - 2026-04-19

### Fixed
- **Pi-hole startup failure on multi-volume NAS setups** (#16): Introduced `NAS_STACK_DIR` env var so Pi-hole's config bind-mount resolves correctly when the stack lives on a non-default volume (e.g. `/volume2/docker/arr-stack`). Pi-hole's `dnsmasq.d` config moved under `pihole/dnsmasq.d/` — see UPGRADING.md for the migration command

### Changed
- **Pi-hole** 2026.02.0 → 2026.04.0

### Documentation
- **SETUP.md**: Added multi-volume NAS note explaining `NAS_STACK_DIR` vs `MEDIA_ROOT` split (stack on one volume, media library on another)
- **README**: Clarified LLM attribution; mention Opus 4.7

---

## [1.7.8] - 2026-04-17

### Added
- **dnscrypt-proxy service** (#15, from @gncnpk): Encrypts DNS queries between Pi-hole and upstream resolvers. Runs internally on the arr-stack network with no host port exposure. Configure-apps.sh now sets up Pi-hole to use it

### Changed
- **Seerr** v3.1.0 → v3.2.0

### Fixed
- **Queue-cleanup cron silently failing**: Log path moved from `/var/log/` (which `nasadmin` can't write to on UGOS) to `$NAS_STACK_DIR/logs/`. Also added detection for `importBlocked` and `importPending` items (already-imported packs, executable files, quality mismatches) that were accumulating unhandled
- **Pi-hole config**: Removed unsupported `-q` flag from `pihole-FTL --config` and switched from `pihole restartdns` (which fails under `cap_drop: ALL`) to `docker restart pihole`

### Security
- **dnscrypt-proxy hardening**: Pinned image to 2.1.14 (from `:latest`), removed unnecessary `NET_ADMIN`/`NET_RAW` caps (port 5053 is unprivileged), set `no-new-privileges: true`

### Documentation
- **MAINTENANCE.md** and HA webhook: Updated queue-cleanup log path references

---

## [1.7.7] - 2026-03-31

### Fixed
- **`cap_drop: ALL` breaking non-LSIO services on fresh install**: v1.7.6 dropped all Linux capabilities by default, but several non-LSIO services (Pi-hole, etc.) need `CHOWN` + `DAC_OVERRIDE` to write to volume directories. Added them back via targeted `cap_add`. Existing installs were unaffected — this only bit fresh deploys

### Added
- **Pi-hole DNS in Uptime Kuma**: Uptime Kuma now uses Pi-hole as its DNS resolver so `.lan` monitor URLs resolve correctly

### Documentation
- **ARCHITECTURE.md**: Corrected security docs — x-security services aren't "fully locked down"; volume-writing services need `CHOWN` + `DAC_OVERRIDE`

---

## [1.7.6] - 2026-03-28

### Security
- **Container security hardening**: Every container across all four compose files now runs with `cap_drop: ALL` and `no-new-privileges: true`. LSIO images get `CHOWN`/`SETUID`/`SETGID`/`DAC_OVERRIDE` back for s6-overlay init. Gluetun keeps `NET_ADMIN` for VPN tunnels. Pi-hole gets targeted caps for the FTL binary. See [Container Security](docs/ARCHITECTURE.md#container-security)

### Added
- **Weekly queue cleanup script** (`scripts/queue-cleanup.sh`): Identifies stuck Sonarr/Radarr queue items (stalled torrents, metadata-stuck, failed imports, 0% for 24h+), removes them with blocklist, and triggers fresh searches. Dry-run by default; suggested cron: Thu 2am
- **Renovate config**: Automated Docker image update PRs, grouped by category (LSIO, infrastructure, utilities), scheduled weekly Monday mornings. Auto-merges LSIO patch updates

---

## [1.7.5] - 2026-03-18

### Changed
- **Bazarr** 1.5.5 → 1.5.6
- **Cloudflared** 2026.2.0 → 2026.3.0
- **Configarr** 1.23.0 → 1.24.0
- **Pre-commit image cache TTL** increased from 1 hour to 24 hours to reduce registry rate-limiting during repeated commits

### Documentation
- **Plex setup guide**: Rewritten with full YAML example, option to run Plex alongside Jellyfin (not just replace), anchor link (`SETUP.md#plex`), and reference to old Plex compose in git history. Clarified that Seerr supports Plex natively

---

## [1.7.3] - 2026-03-06

### Added
- **`fix-sonarr-folders.sh` script**: Renames Sonarr series folders via the API so that Sonarr's database stays in sync (renaming folders directly on disk breaks tracking). LLM-generated and human-reviewed — check the script before running
- **qBittorrent stall timeout**: Pauses torrents after 30 minutes of inactivity so Sonarr/Radarr can detect them and automatically search for alternatives
- **Pi-hole AAAA DNS fix**: `address=/lan/::` entry in dnsmasq config returns `::` for AAAA queries on `.lan` domains instead of NXDOMAIN. Fixes DNS failures in Alpine/musl containers (e.g., Gluetun) that treat AAAA NXDOMAIN as a hard failure

### Removed
- **qbit-scheduler**: Removed the cron-based torrent scheduler (paused all torrents overnight). Replaced by qBittorrent's built-in stall timeout (30-min inactivity → pause) which is more targeted — only pauses stalled torrents instead of everything

### Fixed
- **Seerr library sync and quality defaults**: Documented that Jellyfin libraries must be enabled in Seerr settings and synced, otherwise movies/shows stay stuck at "Requested". Default quality profiles set to `UHD Bluray + WEB` (Radarr) and `Ultra-HD` (Sonarr)
- **qBittorrent auth subnet whitelist**: Documented local network whitelist (`172.20.0.0/24, 192.168.1.0/24, 127.0.0.0/8`) to prevent IP bans from Sonarr/Radarr reconnections and API scripts after container restarts

### Documentation
- **UPGRADING.md**: v1.7.3 migration steps for Seerr library sync, quality profile defaults, and qBit auth whitelist
- **APP-CONFIG docs**: Seerr quality profiles and library sync steps added to both script-assisted and manual guides
- **APP-CONFIG-ADVANCED.md**: qBittorrent auth bypass section with subnet whitelist instructions
- **SETUP.md**: Clarified script-assisted vs manual setup trade-offs, security review note for configure-apps.sh

---

## [1.7.2] - 2026-03-01

### Changed
- **Container renamed: `jellyseerr` → `seerr`**: Container name, service name, and Docker volume all renamed from `jellyseerr`/`jellyseerr-config` to `seerr`/`seerr-config`. Completes the rebrand started in v1.6.4. Existing users must migrate the volume — see UPGRADING.md
- **Parallel domain checks in pre-commit hook**: `.lan` and external domain lookups now run concurrently instead of sequentially — reduces check time from ~28s to <1s

### Fixed
- **Uptime Kuma monitor URL**: Updated from `http://jellyseerr:5055` to `http://seerr:5055`
- **Missing `sudo` in UGOS setup**: `mkdir` and `chown` commands for media directories now use `sudo`, matching the Linux Server section. Fixes "not writable by user" errors for non-root NAS users (fixes #11)

### Documentation
- **App configuration split into 3 focused guides**: [Script-Assisted](docs/APP-CONFIG-QUICK.md) (~5 min), [Manual](docs/APP-CONFIG.md) (~30 min), and [Advanced](docs/APP-CONFIG-ADVANCED.md) (optional tuning). Clearer step-by-step flow with strict separation of access setup vs. configuration
- **SETUP.md improvements**: Slimmed Step 4 handoff, added SABnzbd/Bazarr to Stack Overview, clearer "Core Complete" section with service URLs and Quick Reference link

---

## [1.7.1] - 2026-02-28

### Security
- **VPN leak check script**: New `scripts/check-vpn.sh` compares Gluetun's exit IP against the NAS LAN IP and exits non-zero on leak. Suitable for cron monitoring
- **Backup encryption**: `scripts/arr-backup.sh --encrypt` encrypts tarballs with GPG symmetric encryption (AES-256). Opt-in via `--encrypt` flag
- **`.env` included in backups**: `arr-backup.sh` now backs up `.env` (saved as `dot-env` with 600 permissions). Use `--encrypt` to protect secrets at rest

### Fixed
- **Network definition duplication**: `arr-stack` network was fully defined in 3 compose files. Now owned by `docker-compose.arr-stack.yml` only; traefik and utilities compose files use `external: true`
- **Bazarr missing healthcheck start_period**: Added `start_period: 60s` to prevent false unhealthy status during startup
- **Inconsistent script error handling**: All scripts now use `set -euo pipefail` (`arr-backup.sh`, `check-network.sh`)
- **Consolidated backup scripts**: Merged `backup-volumes.sh` into `arr-backup.sh` — one script for all backups (volumes, `.env`, encryption, USB discovery, HA webhooks)

### Added
- **`--verbose` mode for configure-apps.sh**: Prints curl response bodies on API failures for easier debugging
- **`--help` flag for configure-apps.sh**: Shows usage and confirms idempotency
- **Shared `qbit_auth()` helper**: Extracted qBittorrent authentication into `scripts/lib/configure-helpers.sh`, reducing duplication with `configure-apps.sh`
- **VPN connectivity E2E test**: Verifies VPN-tunneled services are reachable (Gluetun healthy)
- **Maintenance guide** (`docs/MAINTENANCE.md`): Multi-compose command reference, VPN verification, health check guidance
- **Restore guide** (`docs/RESTORE.md`): Step-by-step restore procedures for volume backups and arr-backup tarballs

### Documentation
- SETUP.md: Pi-hole static IP warning added to Step 2.5
- APP-CONFIG.md: Idempotency note for configure-apps.sh (safe to re-run)

---

## [1.7.0] - 2026-02-28

### Added
- **Hardlinks and instant moves**: All download services (qBittorrent, SABnzbd, Sonarr, Radarr) now share a single `/data` volume mount instead of separate `/downloads`, `/tv`, `/movies` mounts. This enables hardlinks — imports are instant and use zero extra disk space. Follows [TRaSH Guides hardlink recommendations](https://trash-guides.info/Hardlinks/Hardlinks-and-Instant-Moves/)
- **TRaSH naming schemes**: Radarr and Sonarr now use TRaSH-recommended file naming with quality, codec, HDR, and release group info. Existing files mass-renamed on upgrade
- **Separated download directories**: Torrents and Usenet downloads now go to separate directories (`torrents/{tv,movies}` and `usenet/{incomplete,complete/{tv,movies}}`) instead of a flat `downloads/` folder
- **SABnzbd hardening**: Sorting disabled, propagation delay, SFV checking, deobfuscation — follows TRaSH SABnzbd recommendations
- **qBittorrent tuning**: UPnP disabled, uTP rate limiting, LAN peer limiting, encryption mode — follows TRaSH qBittorrent recommendations
- **NFO metadata for Radarr and Sonarr**: Recommended setup step — Radarr and Sonarr now write `.nfo` files containing correct TMDB/IMDB/TVDB IDs alongside each media file. Jellyfin reads these instead of guessing from filenames, preventing metadata mismatches that cause Seerr to show "Requested" when files are already downloaded. Especially important for foreign-language films and titles shared by multiple movies
- **Configarr**: New utility container that syncs TRaSH Guides quality profiles and custom formats to Sonarr/Radarr. One-shot job (runs once and exits) — run manually with `docker compose -f docker-compose.utilities.yml run --rm configarr`. Includes dry-run mode
- **AI disclosure**: README now discloses that this codebase was generated with Claude Code, with human oversight throughout
- **Playwright E2E tests**: Automated UI screenshot tests for all 9 services plus API assertions for root folders and media libraries. Run with `npm run test:e2e`

### Changed
- **Volume mounts restructured**: qBittorrent, SABnzbd, Sonarr, Radarr now mount `${MEDIA_ROOT}:/data` (single mount). Jellyfin and Bazarr mount specific subdirectories under `/data/`. This is a breaking change for existing users — see UPGRADING.md
- **Download categories renamed**: qBittorrent categories changed from `sonarr`/`radarr` to `tv`/`movies` to match directory structure and SABnzbd categories
- **Jellyfin library paths**: Changed from `/media/movies` and `/media/tv` to `/data/media/movies` and `/data/media/tv` — follows TRaSH recommended `media/` subdirectory structure
- **Repo renamed**: `arr-stack-ugreennas` → `ultimate-arr-stack`. GitHub auto-redirects old URLs

### Documentation
- APP-CONFIG.md: Complete rewrite of paths, categories, and folder setup for all services
- APP-CONFIG.md: TRaSH naming scheme configuration added to Sonarr and Radarr setup steps
- APP-CONFIG.md: SABnzbd hardening section added with TRaSH recommendations
- APP-CONFIG.md: qBittorrent tuning section added with TRaSH recommendations
- APP-CONFIG.md: Bazarr subtitle sync (`ffsubsync`) added as setup step
- APP-CONFIG.md: NFO metadata added as step 4 in both Sonarr and Radarr setup
- SETUP.md: Updated directory structure diagram and mkdir commands for hardlink-compatible layout
- UPGRADING.md: Full v1.6.5→v1.7 migration guide with step-by-step root folder migration, category changes, naming config
- TROUBLESHOOTING.md: Updated SABnzbd paths from `downloads/` to `usenet/`
- TROUBLESHOOTING.md: SSH post-quantum key exchange warning fix for macOS OpenSSH 10.x connecting to UGOS NAS
- UTILITIES.md: Configarr setup and usage guide
- REFERENCE.md: Configarr added to service tables
- CONTRIBUTING.md: E2E tests added to pre-release checklist

---

## [1.6.5] - 2026-02-22

### Fixed
- **FlareSolverr Cloudflare bypass fails** (fixes #5): FlareSolverr was running outside the VPN, so it solved Cloudflare challenges from a different IP than Prowlarr's VPN exit IP — Cloudflare rejected the mismatched cookies. FlareSolverr now runs behind Gluetun (`network_mode: "service:gluetun"`), sharing the same tunnel and IP as Prowlarr. This also fixes ISP DNS blocking of torrent domains, since FlareSolverr inherits Gluetun's Pi-hole DNS automatically

### Changed
- Prowlarr FlareSolverr host: `http://172.20.0.10:8191` → `http://localhost:8191` (same network namespace)
- Uptime Kuma FlareSolverr monitor: `http://172.20.0.10:8191` → `http://172.20.0.3:8191` (via Gluetun)
- Removed `flaresolverr.lan` DNS entry (no longer has its own IP)
- Removed FlareSolverr static IP `172.20.0.10` from network tables (docs, config templates)

---

## [1.6.4] - 2026-02-20

### Changed
- **Jellyseerr → Seerr**: Migrated from `fallenbagel/jellyseerr:2.7` to `ghcr.io/seerr-team/seerr:v3.0.1` (the official rebrand). Runs as non-root (UID 1000), requires `init: true`. Container and volume renamed to `seerr` / `seerr-config` in v1.7.2
- **jellyseerr.lan → seerr.lan**: Primary domain renamed. Permanent 301 redirects from `jellyseerr.lan` and `jellyseer.lan` to `seerr.lan` (Traefik + external). Existing bookmarks continue to work
- **FlareSolverr healthcheck**: Reduced `start_period` from 2m to 60s to exit `starting` state faster

### Removed
- **Plex compose file deleted**: `docker-compose.plex-arr-stack.yml` and `vpn-services-plex.yml.example` removed. Plex users should modify the Jellyfin compose directly — see "Prefer Plex?" section in SETUP.md
- **Compose drift pre-commit check**: Removed (was comparing Jellyfin/Plex files for consistency — no longer needed)

### Documentation
- All docs updated: Jellyseerr → Seerr throughout (SETUP, REFERENCE, ARCHITECTURE, LEGAL, README, instructions)
- Pi-hole DNS: clarified that `pihole reloaddns` does NOT pick up bind-mount file changes — must use `docker restart pihole`
- CONTRIBUTING.md: updated scripts structure, pre-commit hooks table, project structure

---

## [1.6.3] - 2026-02-18

### Fixed
- **Bazarr, Overseerr, Plex, DIUN images fail to pull** (fixes #4): Five image tags were wrong — `bazarr:v1.5.5` (should be `1.5.5`), `overseerr:1.33` (should be `1.35.0`), `plex:1.41` (should be `1.43.0`), `diun:v4.31.0` (should be `4.31.0`). Containers kept running from cached `:latest` pulls so the bad tags were never caught
- **WireGuard secret detection test was always passing**: Test fixture path matched the `tests/fixtures/*` skip rule in `check_secrets`, so the test never actually ran the detection logic

### Added
- **Image tag registry validation test**: New BATS test checks every `image:tag` in all compose files actually exists on its registry (Docker Hub, GHCR, LSCR) via HTTP API. No Docker CLI or pull required — would have caught all five bad tags instantly
- **Pre-release checklist**: `CONTRIBUTING.md` now documents mandatory steps before any release — run BATS tests, full `docker compose pull` on the NAS, bring stack up and verify

---

## [1.6.2] - 2026-02-13

### Added
- **Swappiness tuning**: Set `vm.swappiness=10` via root `@reboot` crontab. UGOS default (60) aggressively swaps out app pages even with plenty of free RAM. Reduces unnecessary zram overhead and keeps container memory resident
- **Backup to USB**: `arr-backup.sh --usb DIR_NAME` dynamically finds USB devices under `/mnt/@usb/sd*/` (device letters change on reboot). Includes 7-day rotation
- **Backup failure notifications**: Home Assistant webhook alerts when backup fails, with step-level error reporting (`HA_WEBHOOK_URL` env var)

### Documentation
- **RAM upgrade 5-day analysis**: Full Beszel comparison (97 pre vs 289 post samples) showing 91% disk read reduction, 40% CPU drop, zero disk swap. Container memory steady-state measurements. NVMe-for-Docker assessment reconfirmed as not worth it
- **Swappiness troubleshooting**: New section in TROUBLESHOOTING.md for diagnosing and fixing unnecessary swap with free RAM available

---

## [1.6.1] - 2026-02-12

### Fixed
- **Gluetun fails to start after power cut**: On simultaneous restart, containers from other compose projects (sharing the arr-stack network) could grab Gluetun's reserved IP (172.20.0.3) dynamically, causing "Address already in use" and taking down all VPN-dependent services. Fixed by adding `ip_range: 172.20.0.128/25` to the arr-stack network definition in `docker-compose.traefik.yml`, confining dynamic allocations to 128-255 and protecting static IPs
- **RAID5 tuning lost on reboot**: UGOS firmware updates silently overwrite `/etc/rc.local`, wiping custom tuning. Moved RAID5 streaming tuning (read-ahead + stripe cache) from rc.local to root crontab `@reboot` which survives UGOS updates

### Changed
- **arr-stack network ownership**: Network definition moved from manual `docker network create` (referenced as `external: true`) to `docker-compose.traefik.yml` with full IPAM config — `ip_range` is now version-controlled and applied automatically on `up -d`

### Documentation
- **rc.local warning**: All docs updated to recommend crontab `@reboot` instead of `/etc/rc.local` for UGOS

---

## [1.6.0] - 2026-02-08

### Fixed
- **Pi-hole fails to start on every reboot**: Pi-hole binds to `${NAS_IP}:53`, but if the IP comes from DHCP, Docker starts before the address is assigned — causing a silent exit 128 that Docker never retries. Removed Pi-hole from unnecessary `vpn-net` network (was causing a secondary race condition). Documented the root cause and fix (static IP on NAS) across `.env.example`, SETUP.md, and TROUBLESHOOTING.md
- **Jellyfin 4K playback stuttering**: UGOS default RAID5 read-ahead (384 KB) is too small for streaming large files, causing disk utilization to hit 96% and playback to freeze every 2-3 minutes. Increased read-ahead to 4096 KB and stripe cache to 4096 pages. Disk utilization during 4K playback drops from ~96% to ~10%

### Documentation
- **Static IP requirement for Pi-hole**: `.env.example` now explains why `NAS_IP` must be a static IP (not DHCP reservation), how to check, and how to fix
- **Pi-hole reboot troubleshooting guide**: Full diagnose/fix section in TROUBLESHOOTING.md with copy-paste commands
- **SETUP.md Pi-hole prerequisite**: Static IP callout with link to troubleshooting
- Clarified difference between static IP and DHCP reservation across all docs
- **RAID5 streaming tuning**: SETUP.md Jellyfin section + full diagnose/fix in TROUBLESHOOTING.md with iostat commands and permanent fix via crontab

---

## [1.5.7] - 2026-02-07

### Added
- **DIUN (Docker Image Update Notifier)**: New utility container that monitors all running containers and sends webhook notifications to Home Assistant when newer image versions are available on registries. Daily check at 6am (configurable via `DIUN_SCHEDULE`)
- **Pre-commit check 11 — Image version staleness**: Queries Docker Hub and GHCR to warn when pinned image versions have newer releases. Non-blocking (warning only), with 1-hour result cache for fast commits
- **BATS test framework**: 22 automated tests across 5 test suites validating compose structure, security policies, pre-commit checks, port/IP conflicts, and env var coverage. Run with `./tests/run-tests.sh`

### Security
- **Cross-file port/IP conflict detection**: Pre-commit hook now detects duplicate ports and IPs across different compose files (not just within each file)
- **New secret detection patterns**: OpenVPN credentials, Bearer/auth tokens, and SSH/generic passwords now caught by pre-commit secret scanner
- **Cron injection prevention**: qbit-scheduler validates `PAUSE_HOUR`/`RESUME_HOUR` are 0-23 before interpolating into crontab
- **Traefik logging**: Added missing `json-file` log driver with rotation (10m/3 files) — the only service that was missing it

### Documentation
- Home Assistant integration guide for DIUN webhook setup
- DIUN added to reference tables (network, utilities compose)

---

## [1.5.6] - 2026-02-06

### Documentation
- **SABnzbd troubleshooting guide**: Step-by-step fix for stuck unpack loops (obfuscated filenames + par2 files, no RARs). Covers diagnosis, `_UNPACK_*` cleanup, postproc queue reset, and Radarr re-import.
- **Beszel webhook setup**: How to configure Beszel alert webhooks for Discord/ntfy notifications, plus UGOS antivirus scanning tip
- **Fix Gluetun VPN check command**: Changed `grep -i "connected"` to `grep "Public IP address" | tail -1` — Gluetun (WireGuard) never logs "connected", it logs the public IP on successful connection
- **Fix VPN IP check command**: Replaced `ifconfig.me` with `ipinfo.io/ip` — ifconfig.me now returns HTML to wget instead of plain text

---

## [1.5.5] - 2026-01-23

### Changed
- **Removed unused traefik labels**: Services had `traefik.enable=true` labels that did nothing (routing uses file config, not Docker labels). Cleaned up to avoid confusion for users adding their own services.

### Documentation
- **Using tunnel for other services**: Added guide for routing additional subdomains through the same Cloudflare Tunnel (e.g., Home Assistant, blogs). Explains ingress rule ordering and DNS setup.
- **Kodi for Fire TV**: Added guide for using Kodi with Jellyfin add-on when experiencing passthrough issues (Dolby Vision, TrueHD Atmos). Includes Fire TV sideload instructions and fix for "Unable to connect" error caused by Docker networking.

---

## [1.5.4] - 2026-01-22

### Removed
- **WireGuard VPN server (wg-easy)**: Removed from stack. WireGuard requires port forwarding, which doesn't work for users behind CGNAT (common with many ISPs). Cloudflare Tunnel covers the main use case of remote access to Jellyfin/Jellyseerr.

### Documentation
- Added Tailscale note for users who need full remote network access (admin UIs, `.lan` domains from outside home)
- Clarified remote access is for watching/requesting (Jellyfin + Jellyseerr), not full network access

### Note
WireGuard as VPN *client* protocol (for Gluetun connecting to your VPN provider) is unchanged. This only removes the VPN *server* for incoming connections.

---

## [1.5.3] - 2026-01-20

### Added
- **Intel Quick Sync hardware transcoding**: GPU-accelerated video transcoding for Jellyfin on Intel NAS (Ugreen DXP4800+, etc.). Reduces CPU usage from ~80% to ~20% when transcoding.

### Documentation
- Hardware transcoding setup guide with Transcoding and Trickplay screenshots
- Verification steps to confirm hardware acceleration is working
- Fork recommended over clone in setup guide

---

## [1.5.2] - 2026-01-16

### Fixed
- **Cloudflared healthcheck**: Was always failing (missing tunnel ID), causing deunhealth to restart cloudflared every ~2.5 minutes. Now uses `cloudflared tunnel info nas-tunnel`
- **DNS config git tracking**: `pihole/02-local-dns.conf` was tracked despite being in `.gitignore`, causing `git pull` to overwrite user's local DNS config
- **DNS resolution conflicts**: Stale entries in `pihole.toml` could conflict with dnsmasq config, causing unpredictable `.lan` domain resolution

### Added
- **Beszel system monitoring**: Lightweight metrics for CPU, RAM, disk, network, and Docker containers (hub + agent with healthchecks)
- **DNS duplicate detection**: Pre-commit hook (check 9) and standalone script (`./scripts/check-dns-duplicates.sh`) to warn if same `.lan` domain defined in both dnsmasq and pihole.toml
- **Domain accessibility check**: Pre-commit hook (check 10) verifies all `.lan` and external domains are reachable

### Changed
- **Renamed "Optional extras"**: Now "Utilities (optional)" for consistency with `docker-compose.utilities.yml`

### Documentation
- Beszel setup instructions in SETUP.md
- Clarified `.lan` DNS guidance: don't define same domain in both dnsmasq config and Pi-hole web UI
- Clarified Docker requirements: NAS users often have Docker preinstalled (UGOS) or one-click install (Synology/QNAP)

---

## [1.5.1] - 2026-01-13

### Added
- **Auto-restart VPN services**: When Gluetun reconnects to VPN, dependent services (qBittorrent, Sonarr, Radarr, Prowlarr, SABnzbd) now automatically restart via `deunhealth` container

### Fixed
- VPN reconnection previously left services with stale network attachments, causing "Unable to connect" errors until manual restart

---

## [1.5] - 2026-01-08

### Changed
- **Removed env var fallbacks**: Compose files no longer have default values for required variables. Missing variables now fail fast with clear errors instead of silently using defaults

### Documentation
- Clarified which variables are required vs optional in `.env.example`

---

## [1.4] - 2026-01-02

### Changed
- **Network renamed**: `traefik-proxy` → `arr-stack` (clearer - network is used by all services, not just Traefik)
- **qbit-scheduler configurable**: Pause/resume hours now set via `QBIT_PAUSE_HOUR` and `QBIT_RESUME_HOUR` env vars

### Documentation
- **Setup levels clarified**: Core / + local DNS / + remote access terminology consistent throughout
- **Step 4 reordered**: Jellyfin first (user-facing), then backend services in dependency order
- **Removed redundant tables**: Service connection table now only in REFERENCE.md

### Migration
See [UPGRADING.md](docs/UPGRADING.md) for network rename instructions.

---

## [1.3] - 2025-12-25

### Changed
- **Network subnet**: Changed from `192.168.100.0/24` to `172.20.0.0/24` to avoid conflicts with common LAN ranges
- **Jellyfin discovery ports**: Added 7359/udp (client discovery) and 1900/udp (DLNA) for better app auto-detection
- **duc.lan support**: duc now on arr-stack network (172.20.0.14) with .lan domain access

### Documentation
- **Prerequisites consolidated**: Simplified to just Hardware and Software/Services lists
- **SETUP.md restructured**: External Access moved to end; steps renumbered for clearer flow
- **Cloudflare Tunnel expanded**: No longer in collapsed section

### Migration
See [UPGRADING.md](docs/UPGRADING.md) for network migration instructions.

## [1.2] - 2025-12-17

### Documentation
- **Restructured docs**: Split into focused files (SETUP.md, REFERENCE.md, UPGRADING.md, HOME-ASSISTANT.md)
- **Setup screenshots**: Step-by-step Surfshark WireGuard and Cloudflare Tunnel setup with images
- **Home Assistant integration**: Notification setup guide for download events
- **VPN provider agnostic**: Documentation now generic; supports 30+ Gluetun providers (was Surfshark-specific)

### Added
- **docker-compose.utilities.yml**: Separate compose file for optional services:
  - **deunhealth**: Auto-restart services when VPN recovers
  - **Uptime Kuma**: Service monitoring dashboard
  - **duc**: Disk usage analyzer with treemap UI
  - **qbit-scheduler**: Pauses torrents overnight (20:00-06:00) for disk spin-down
- **VueTorrent**: Mobile-friendly alternative UI for qBittorrent
- **Pre-commit hooks**: Automated validation for secrets, env vars, YAML syntax, port/IP conflicts

### Changed
- **Cloudflare Tunnel**: Now uses local config file instead of Cloudflare web dashboard - simpler setup, version controlled, supports wildcard routing with just 2 DNS records
- **Security hardening**: Admin services now local-only; only Jellyfin, Jellyseerr, WireGuard exposed via Cloudflare Tunnel
- **Deployment workflow**: Git-based deployment (commit/push locally, git pull on NAS)
- **Pi-hole web UI**: Now on port 8081

### Fixed
- qBittorrent API v5.0+ compatibility (`stop`/`start` instead of `pause`/`resume`)
- Pre-commit drift check service counting

## [1.1] - 2025-12-07

### Added
- Initial public release
- Complete media automation stack with Jellyfin, Sonarr, Radarr, Prowlarr, Bazarr
- VPN-protected downloads via Gluetun
- Remote access via Cloudflare Tunnel
- WireGuard VPN server for secure home network access
- Pi-hole for DNS and ad-blocking
