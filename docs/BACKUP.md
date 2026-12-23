# Backup & Restore

Your apps keep their settings in Docker volumes, storage that Docker looks after for each app. This guide covers backing them up. To put a backup back, see the [Restore Guide](RESTORE.md). Films, TV and downloads are not included.

## Prerequisites

**USB Drive for Automated Backups (Recommended)**

For the automated daily backup to work, plug a USB drive into your NAS:

1. **Format** the USB drive (ext4 recommended, FAT32 works but has file size limits)
2. **Mount** it at `/mnt/arr-backup` (or use your own path in the commands below)
3. The script keeps 7 days of backups. It deletes an old one only once a complete new one is safely on the drive

> Without a USB drive, backups go to `/tmp`, which is cleared on reboot. Copy them off the NAS yourself.

> **The archive holds your secrets:** `.env`, your VPN key, every app's API key and login, and your Cloudflare tunnel's credentials. Only the user who made it can read it. Keep copies somewhere private, or use `--encrypt`.

---

## What Gets Backed Up

`scripts/arr-backup.sh` backs up what you would have to set up again by hand. An app you haven't installed is skipped. Sizes are from one NAS; yours depend on your library.

| In the archive | Size | Contents |
|--------|------|----------|
| gluetun-config | ~7MB | VPN provider settings |
| qbittorrent-config | ~8MB | Client settings, categories |
| sabnzbd-config | ~28MB | Usenet provider credentials and settings |
| prowlarr-config | ~122MB | Indexer configs, API keys |
| bazarr-config | ~16MB | Subtitle provider credentials |
| pihole-etc-pihole | ~7MB | Settings, the block lists you chose, allow rules, groups and clients |
| uptime-kuma-data | ~35MB | Monitor configurations |
| beszel-data | ~7MB | Beszel account, systems and alerts |
| tailscale-state | not measured, small | This NAS's identity on your Tailscale network |
| seerr-config | ~7MB | User accounts, requests |
| sonarr-config | ~7.5MB | Sonarr's own backup zip: `config.xml` and `sonarr.db` |
| radarr-config | ~4MB | Radarr's own backup zip: `config.xml` and `radarr.db` |
| jellyfin-config | ~57MB | `config/`, `root/` (library definitions), `plugins/`, and a snapshot of `data/jellyfin.db` |
| dot-env | tiny | Your `.env` |
| stack-files | tiny | The config files you made that git doesn't hold: Traefik, `.lan` names, Cloudflare tunnel, Configarr, `docker-compose.override.yml` |

**Expect roughly 300MB before compression.** The same NAS made a 66MB archive before Pi-hole, Beszel and Tailscale were added, so allow about 0.5GB for seven days.

### How the databases are copied

The apps keep running, and most of what matters is in databases they are writing to. Copying one of those as a file can give you a broken copy, so the script never does:

- **Sonarr and Radarr** make their own backup zip, the same as *System → Backup → Backup Now*. The script copies it out and deletes the app's copy. Both must be running.
- **Every other app:** the script takes a snapshot with SQLite's own backup feature, from a read-only mount, so nothing is written to the app's volume.

Each copy is then checked. One that fails is left out, and the backup counts as failed. This runs in the official `python:3.13-alpine` image, which Docker downloads on the first run.

**Uptime Kuma:** this covers its default SQLite database. If you chose MariaDB when you set Kuma up, its files are copied while it runs and may not restore: export from Kuma as well.

## What's NOT Backed Up

What regenerates on its own is excluded:

| Volume or folder | Size | Why Excluded |
|--------|------|--------------|
| jellyfin-config: `metadata/`, `log/`, `data/subtitles`, `data/attachments` | ~3GB | Images and metadata re-download on the next library scan; the rest are logs and extracted subtitles and fonts |
| sonarr-config, radarr-config: `MediaCover/`, `logs/`, `logs.db` | ~0.7GB | Posters re-download; logs |
| pihole-etc-pihole: `pihole-FTL.db`, `gravity_old.db`, `listsCache/` | ~0.7GB | Query history and statistics (not needed to run); the rest downloads again |
| prowlarr-config: `logs.db` | varies | Logs |
| jellyfin-cache | ~43MB | Transcoding cache, fully regenerates |
| duc-index | ~20MB | Disk usage index, regenerates on restart |
| dnscrypt-config, configarr-repos | not measured | Downloaded again |

---

## Running a Backup

### On the NAS

```bash
# SSH into your NAS first, then:
cd /volume1/docker/arr-stack   # change this to your stack folder
./scripts/arr-backup.sh --tar
```

Output:
```
=== Arr-Stack Backup ===
Volume prefix: arr-stack_*
Backup dir:    /tmp/arr-stack-backup-20260929

Backing up .env... OK
Backing up config files... OK (3)
Backing up gluetun-config... OK (7.1M)
Backing up qbittorrent-config... OK (8.2M)
...
Backing up sonarr-config... OK (7.4M, sonarr.db integrity ok)
Backing up radarr-config... OK (3.7M, radarr.db integrity ok)
Backing up jellyfin-config... OK (57M, data/jellyfin.db integrity ok)

Summary: 14 backed up, 1 skipped, 0 failed
Total size: 300M

Created: /tmp/arr-stack-backup-20260929.tar.gz (68M)
```

If anything fails, the script says what and why, sends the alert if you set up [Home Assistant](HOME-ASSISTANT.md), and **exits 1**. That includes a full or unplugged drive. Everything that did work is still in the archive, which stays in `/tmp` if it couldn't be moved. If an earlier backup from the same day is already there, the new one is named `...-incomplete` and doesn't replace it.

### Copying Off-NAS

**Ugreen NAS** (scp doesn't work with /tmp):
```bash
ssh user@nas "cat /tmp/arr-stack-backup-*.tar.gz" > ./backup.tar.gz
```

**Other systems** (Synology, QNAP, Linux):
```bash
scp user@nas:/tmp/arr-stack-backup-*.tar.gz ./backup.tar.gz
```

If you get `Permission denied`, root made the backup. Give it to yourself first, on the NAS: `sudo chown "$(whoami)" /tmp/arr-stack-backup-*.tar.gz`

> **Important:** Backups in `/tmp` are cleared on reboot. Copy off-NAS promptly!

---

## Restore

See the [Restore Guide](RESTORE.md), for a whole new NAS or a single app.

---

## Script Options

```bash
./scripts/arr-backup.sh [OPTIONS] [BACKUP_DIR]

Options:
  --tar           Create .tar.gz archive (recommended)
  --encrypt       GPG-encrypt the tarball, symmetric (requires --tar);
                  the archive is named .tar.gz.gpg
  --prefix NAME   Override volume prefix (default: auto-detect)
  --usb DIR_NAME  Save to DIR_NAME on whichever USB drive is under /mnt/@usb/sd*/
                  (device letters change on reboot, so don't hardcode one)
  --test          Send a test alert to Home Assistant and do nothing else

Examples:
  ./scripts/arr-backup.sh --tar                    # Default location
  ./scripts/arr-backup.sh --tar /path/to/backup    # Custom location
  ./scripts/arr-backup.sh --tar --encrypt          # Encrypted tarball
  ./scripts/arr-backup.sh --tar --usb arr-backups  # Find the USB drive, save to arr-backups/
  ./scripts/arr-backup.sh --prefix media-stack     # Custom prefix
```

### Volume Prefix Auto-Detection

The compose files pin every volume's name to `arr-stack_<volume>`, so the prefix is `arr-stack` whatever your deploy directory is called. The script still detects it from the running gluetun container, and `--prefix` is there for volumes created under another prefix before the names were pinned:
```bash
./scripts/arr-backup.sh --tar --prefix media-stack
```

### Request Manager Detection

The script auto-detects which request manager volume exists and backs it up:
- `seerr-config` (Seerr)
- `overseerr-config` (Overseerr, if used instead)

---

## Automated Daily Backup

Nothing in the repo installs this. Open root's list of scheduled jobs:

```bash
sudo crontab -e
```

Add this line at the bottom, then save and close. It runs every day at 6am. Change `/volume1/docker/arr-stack` to your stack folder, and `/mnt/arr-backup` to your drive if it is mounted elsewhere:

```bash
0 6 * * * /volume1/docker/arr-stack/scripts/arr-backup.sh --tar /mnt/arr-backup >> /var/log/arr-backup.log 2>&1
```

The next day, check that `/var/log/arr-backup.log` shows a run and the archive is on the drive.

**What it does:**
- Builds the archive in `/tmp`, checks it, copies it to the drive and compares the two. If `/tmp` is too small, put `ARR_BACKUP_STAGING_ROOT=/path/with/space` in front of the script's path in the cron line
- Deletes backups older than 7 days, only after a complete new one is on the drive
- Leaves your apps running
- Exits 1 and sends an alert if anything is missing

**To modify the schedule:**
```bash
sudo crontab -e
# Change "0 6" to preferred hour (e.g., "0 4" for 4am)
```

---

## Troubleshooting

### "Permission denied" errors
The backup script runs docker containers which handle permissions internally. If you see permission errors, ensure:
- You're in the docker group: `groups` should show `docker`
- Docker daemon is running: `docker ps`

### "Cannot talk to Docker"
Nothing was backed up. Run the script with `sudo`, or as a user in the docker group.

### "no drive is mounted" or "does not exist"
The USB drive is unplugged or mounted somewhere else. The archive is in `/tmp`: copy it before you reboot.

### "Volume not found"
- Ensure services have been started at least once (volumes are created on first run)
- Check the volume prefix matches: `docker volume ls | grep config`

### `sonarr-config` or `radarr-config` FAILED
- `(sonarr is not running)`: the app has to be up, because the script asks it for the backup. Start it and re-run.
- `(... Backup command not finished after 300s)`: the app is busy or stuck. Check *System → Tasks*, or give it longer with `ARR_BACKUP_API_TIMEOUT=600`.
- `(backed up, but ... is still in sonarr)`: the copy is in the archive, but the app's zip could not be deleted. Delete it under *System → Backup*.

### Any other app FAILED
The lines above it say why. `integrity_check` or `malformed` means the copy of the database is damaged, which usually means the live database is too: check that app's log before anything else.

### Backup too large
If the archive is far over ~70MB compressed, extract it and check what grew: `du -sh arr-stack-backup-*/*`. Jellyfin's `metadata/` and the *arr `MediaCover/` folders are never included.
