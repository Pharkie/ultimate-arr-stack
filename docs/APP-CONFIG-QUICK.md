# Step 4: Configure Each App (Script-Assisted)

> Return to [Setup Guide](SETUP.md) · [Manual setup instead?](APP-CONFIG.md)

The [configure-apps.sh](../scripts/configure-apps.sh) script automates ~30 configuration steps across qBittorrent, SABnzbd, Sonarr, Radarr, Prowlarr, Bazarr, Seerr and Pi-hole — root folders, download clients, naming schemes, NFO metadata, custom formats, delay profiles, subtitle sync and languages, qBittorrent's executable exclusion list, Seerr's TVDB metadata provider, and more. `--dry-run` shows exactly what would change on your stack.

> **Note:** This script is LLM-generated and human-reviewed. Best not to blindly run scripts from the internet — review [configure-apps.sh](../scripts/configure-apps.sh) for security before running it.

## Step 1: Set up access to each app

Work through these in order. Each app needs you to create an account or complete a first-run wizard before anything else works.

**Jellyfin** — `http://NAS_IP:8096`
Complete the setup wizard (language, admin user, etc.). Skip adding libraries for now — you'll do that in Step 3.

**qBittorrent** — `http://NAS_IP:8085`
Get the temporary password:
```bash
docker logs qbittorrent 2>&1 | grep "temporary password"
```
Login as `admin` with the temp password, then set your own straight away: Tools → Options → WebUI → Authentication. The script needs the new one in Step 2, and qBittorrent makes a different temporary password every time it restarts.

**SABnzbd** *(skip if not using Usenet)* — `http://NAS_IP:8082`
Complete the Quick-Start Wizard with your Usenet provider details (host, username, password, SSL on, port `563`).

**Sonarr** — `http://NAS_IP:8989`
Create admin account when prompted.

**Radarr** — `http://NAS_IP:7878`
Create admin account when prompted.

**Prowlarr** — `http://NAS_IP:9696`
Create admin account when prompted.

**Bazarr** — `http://NAS_IP:6767`
Bazarr doesn't ask for a login, so anyone on your network can open it until you set one: Settings → Application → General → Security → **Authentication:** Forms, choose a username and password, then Save.
Nothing else to do here. The script manages a subtitle profile named **English** — adopting an existing one whose languages are exactly English whatever it's called, or creating it — makes it the series/movie default, and leaves any other profiles you have alone.

## Step 2: Run the script

```bash
# SSH to your NAS:
cd /volume1/docker/arr-stack  # or your folder

# Use the qBittorrent password you set in Step 1:
QBIT_PASSWORD='yourpassword' ./scripts/configure-apps.sh
```

If you change that password later, run the same command with the new one and it updates Sonarr, Radarr and Prowlarr.

Preview what it will do without making changes:

```bash
QBIT_PASSWORD='yourpassword' ./scripts/configure-apps.sh --dry-run
```

Useful flags and knobs (the full list is in the script's header, `./scripts/configure-apps.sh --help`):

- `--only <section>` — run one section (`qbittorrent`, `sabnzbd`, `sonarr`, `radarr`, `prowlarr`, `bazarr`, `seerr`, `pihole`) and touch nothing else.
- `SUBTITLE_LANGUAGES="en fr"` — what the managed Bazarr profile contains (default `en`). The script owns that one profile's contents; your other profiles are never touched.
- `API_TIMEOUT` (default 60 s) bounds every request; `BAZARR_SCAN_TIMEOUT` (default 600 s) bounds the one Bazarr write that rescans the whole library.

> **Safe to re-run:** The script checks each setting first and skips anything already configured, so you can run it again after an update or a restore. It leaves your own qBittorrent limits, seeding and encryption settings, and any delay profile you changed, as they are. It does put back what the stack needs: the VPN binding, the blocked file types, the subtitle settings, and the scores and conditions of the custom formats it adds.

**What the script configures:**

| Service | Settings |
|---------|----------|
| qBittorrent | Categories (`tv`/`movies`/`other`), executable exclusions, binding to the VPN interface. On the first run only: auto torrent management, UPnP off, stall timeout, concurrent limits |
| Sonarr | Root folder, qBittorrent + SABnzbd download clients, TRaSH naming, NFO metadata, custom formats (Reject ISO, Dolby Vision profile scoring), Usenet delay profile |
| Radarr | Root folder, qBittorrent + SABnzbd download clients, TRaSH naming, NFO metadata, custom formats (Reject ISO, Dolby Vision profile scoring), Usenet delay profile |
| Prowlarr | FlareSolverr proxy (tag `flaresolverr`), Sonarr + Radarr app sync, qBittorrent + SABnzbd as its *own* download clients so the search page can grab (→ category `other`) |
| SABnzbd | `other` category for Prowlarr search-page grabs (`/data/usenet/complete/other`); `gluetun` and `sabnzbd.lan` in its hostname whitelist, so Sonarr, Radarr and Traefik can reach it |
| Bazarr | English subtitle profile (found, adopted or created) + series/movie defaults pointing at it, Sonarr + Radarr connections (after the profile, so the first library sync gets it), subtitle sync (ffsubsync), Sub-Zero content mods |
| Seerr | TV and anime metadata from TVDB (only once its setup wizard has run, see Step 3) |
| Pi-hole | Upstream DNS set to the stack's dnscrypt-proxy (`172.20.0.6#5053`) |

## Step 3: Configure the remaining services

The script handles qBittorrent, Sonarr, Radarr, Prowlarr, Bazarr and Pi-hole. Complete these remaining services in order:

### 1. Jellyfin — Add libraries

- Movies → Content type "Movies" → Folder `/data/media/movies`
- TV Shows → Content type "Shows" → Folder `/data/media/tv`
- Dashboard → Plugins → **Available** → install **TheTVDB** and restart; tick **Import season name** in its settings; then in the TV library's settings move **TheTVDB** above TheMovieDb for Series, Seasons and Episodes (metadata and images) — Sonarr files shows by TVDB, and TMDB alone mislabels split anthologies ([why](APP-CONFIG.md#41-jellyfin-media-server))

> **Optional:** [Enable hardware transcoding](APP-CONFIG-ADVANCED.md#hardware-transcoding-intel-quick-sync) for GPU-accelerated playback (recommended for Ugreen NAS).

### 2. SABnzbd — Set download folders (skip if not using Usenet)

Config (⚙️) → Folders → set **absolute paths**:
- Temporary Download Folder: `/data/usenet/incomplete`
- Completed Download Folder: `/data/usenet/complete`

> For hardening settings, see [SABnzbd Advanced Setup](APP-CONFIG-ADVANCED.md#sabnzbd-hardening-trash-recommended).

### 3. Prowlarr — Add your indexers

1. Indexers (left sidebar) → + → search by name → add your torrent indexers
2. If a site is behind Cloudflare, put the tag `flaresolverr` in the indexer's **Tags** box. Prowlarr only sends tagged indexers through FlareSolverr
3. If using Usenet: add a Usenet indexer the same way (e.g., NZBGeek, DrunkenSlug)

### 4. Seerr — Run its setup wizard

Open `http://NAS_IP:5055`. Seerr walks you through four steps:

1. **Choose Server Type:** click **Configure Jellyfin**.
2. **Sign In:** **Jellyfin URL** `jellyfin`, **Port** `8096`, **Use SSL** off, **URL Base** empty, an **Email Address** for your Seerr account, and your Jellyfin admin username and password → **Sign In**. That account becomes Seerr's admin.
3. **Configure Media Server:** click **Sync Libraries**, toggle **Movies** and **TV** on, then **Start Scan** (it carries on in the background) → **Continue**. Continue stays greyed out until a library is on.
4. **Configure Services:** add Radarr and Sonarr, then **Finish Setup**. For each, turn **Default Server** on (without it, requests never reach Radarr or Sonarr) and paste its **API Key** (in that app: Settings → General):
   - Radarr: Hostname `radarr`, Port `7878`, Quality Profile your choice ([Configarr](UTILITIES.md#configarr-setup)'s is `UHD Bluray + WEB`; the built-in `Ultra-HD` is 4K-only), Root Folder `/data/media/movies`, External URL `http://radarr.lan` (or `http://NAS_IP:7878`)
   - Sonarr: Hostname `sonarr`, Port `8989`, Quality Profile your choice (Configarr's is `WEB-2160p`), Root Folder `/data/media/tv`, External URL `http://sonarr.lan` (or `http://NAS_IP:8989`)

Then:

5. Settings → Jellyfin → set **External URL** to `http://jellyfin.lan` (or `http://NAS_IP:8096`) → Save. Skip this if you filled it in during the wizard. It makes "Play on Jellyfin" links work in your browser.
6. Re-run `./scripts/configure-apps.sh --only seerr`. Until the wizard is finished Seerr refuses the script's API key, so the first run only says the wizard is still to do. This run sets series metadata to TVDB, so the seasons Seerr offers are the ones Sonarr fetches ([why](APP-CONFIG.md#47-seerr-request-manager)).

> **Hostnames, not `gluetun`:** Sonarr and Radarr sit on the `arr-stack` bridge with their own Docker DNS names, so Seerr reaches them directly. `gluetun` only works for services genuinely inside the VPN namespace — qBittorrent and SABnzbd — and it refuses connections on 8989/7878.

### 5. Bazarr — Add subtitle providers

Settings → Providers → add a provider (e.g., OpenSubtitles).

> The script already configured Sonarr/Radarr connections and subtitle sync.

### 6. Pi-hole — Check it

The script already pointed Pi-hole's upstream DNS at the stack's dnscrypt-proxy (`172.20.0.6#5053`), so there is nothing to set. To look:

1. Open `http://NAS_IP:8081/admin`
2. Login with the password from `PIHOLE_UI_PASS` in your `.env` (password only, no username)
3. Settings → DNS should list `172.20.0.6#5053` as the only upstream

---

**You're done!** Return to [Setup Guide → Step 5: Check It Works](SETUP.md#step-5-check-it-works).
