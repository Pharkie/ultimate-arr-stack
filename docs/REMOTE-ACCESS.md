# + remote access — Cloudflared path

> Return to [Setup Guide](SETUP.md) · For private full-LAN access, see [Tailscale](TAILSCALE.md) instead (or alongside)

Watch and request media from anywhere via `jellyfin.yourdomain.com` and `seerr.yourdomain.com`.

**Requirements:**
- Buy a new, external domain name (~$10/year) — [Cloudflare Registrar](https://www.cloudflare.com/products/registrar/) is simplest
- Cloudflare account (free tier)
- **Traefik must already be running.** Cloudflared forwards traffic to `http://traefik:80` — without it you'll see Cloudflare error 1016 / "no such host" in the tunnel logs. Complete [+ local DNS](LOCAL-DNS.md) first, or run `docker compose -f docker-compose.traefik.yml up -d` and verify it's healthy before continuing.

## Cloudflare Tunnel Setup

Cloudflare Tunnel lets you access services from outside your home without opening ports on your router. We use CLI commands (faster than clicking through the web dashboard).

**1. Login to Cloudflare (run on NAS via SSH):**

```bash
cd /volume1/docker/arr-stack  # or your folder
mkdir -p cloudflared
sudo chown -R 65532:65532 cloudflared/   # NAS ACLs override POSIX perms; 65532 is cloudflared's nonroot UID inside the container
docker run --rm -v ./cloudflared:/home/nonroot/.cloudflared cloudflare/cloudflared tunnel login
```

This prints a URL. Open it in your browser, select your domain, and authorize. **Leave the container running** until you've clicked authorize — the cert is delivered to it via callback and saved into `cloudflared/cert.pem`. If you Ctrl+C before authorizing, no cert is written and step 2 will fail with `No file cert.pem in [...]`.

**2. Create the tunnel:**

```bash
docker run --rm -v ./cloudflared:/home/nonroot/.cloudflared cloudflare/cloudflared tunnel create nas-tunnel
```

Note the tunnel ID (e.g., `6271ac25-f8ea-4cd3-b269-ad9778c61272`).

**3. Rename credentials and create config:**

> `cloudflared/` is now owned by UID 65532 (the container's user), so the file ops below use `sudo`.

```bash
# Rename the tunnel credentials file (idempotent — safe to re-run)
sudo find cloudflared -maxdepth 1 -name '*.json' -not -name 'credentials.json' \
    -exec mv {} cloudflared/credentials.json \;

# Create config (replace TUNNEL_ID and DOMAIN)
sudo tee cloudflared/config.yml > /dev/null << 'EOF'
tunnel: YOUR_TUNNEL_ID
credentials-file: /home/nonroot/.cloudflared/credentials.json

ingress:
  - hostname: "*.yourdomain.com"
    service: http://traefik:80
  - hostname: yourdomain.com
    service: http://traefik:80
  - service: http_status:404
EOF
sudo chown 65532:65532 cloudflared/config.yml
```

**4. Add DNS routes:**

```bash
docker run --rm -v ./cloudflared:/home/nonroot/.cloudflared cloudflare/cloudflared tunnel route dns nas-tunnel "*.yourdomain.com"
docker run --rm -v ./cloudflared:/home/nonroot/.cloudflared cloudflare/cloudflared tunnel route dns nas-tunnel yourdomain.com
```

> If either command errors with `An A, AAAA, or CNAME record with that host already exists`, Cloudflare auto-created a record for that hostname (commonly the apex) when you added the domain. Delete the existing record in Cloudflare dashboard → DNS → Records, then re-run the failing command.

**5. Take `cert.pem` off the NAS:**

`cert.pem` can change DNS for your whole domain. The tunnel runs without it, so don't leave it on the NAS. To keep a copy, print it and paste it into your password manager:

```bash
sudo cat cloudflared/cert.pem
```

Then delete it:

```bash
sudo rm cloudflared/cert.pem
```

If you need it later, to add another DNS route, repeat step 1 to get a new one.

> **Tunnel already running from before?** [Update the stack](UPGRADING.md) and recreate cloudflared before you delete the file. Older versions used it for the tunnel's health check.

## Update Traefik Config

Copy the example configs and customize with your domain:

```bash
# Copy example configs. Skip a line if you already have that file.
cp traefik/traefik.yml.example traefik/traefik.yml
cp traefik/dynamic/vpn-services.yml.example traefik/dynamic/vpn-services.yml
```

Put your domain into every rule in `traefik/dynamic/vpn-services.yml` (change `example.com` to yours):

```bash
sed -i 's/yourdomain\.com/example.com/g' traefik/dynamic/vpn-services.yml
```

The file also limits password guessing. Each address gets five tries at signing in to Jellyfin or Seerr, then one a minute. After a minute without trying, it gets five again. Devices at home that use the `.lan` or IP addresses aren't limited.

> **Note:** The `.yml` files are gitignored. Your customized configs won't be overwritten when you `git pull` updates.

**Already had `traefik/traefik.yml`?** Check that its `web` section has the `forwardedHeaders` lines, and add them if not. They let Traefik see visitors' real addresses instead of the tunnel's:

```yaml
entryPoints:
  web:
    address: ":80"
    forwardedHeaders:
      trustedIPs:
        - "172.20.0.12/32"
```

Next, set these two in `.env`. They give the Traefik dashboard its address and login:

- `DOMAIN`: your domain, for example `DOMAIN=example.com`
- `TRAEFIK_DASHBOARD_AUTH`: the comment above it in `.env` shows how to make one

Restart Traefik so it reads all of this:

```bash
docker compose -f docker-compose.traefik.yml up -d --force-recreate
```

**Tell Jellyfin about the proxies.** Without this, Jellyfin treats every visitor from the internet as if they were at home. In Jellyfin, go to **Dashboard** → **Networking**, set **Known proxies** to this and save:

```text
172.20.0.2, 172.20.0.12
```

Both are needed: the first is Traefik, the second is the tunnel. Then restart Jellyfin:

```bash
docker restart jellyfin
```

## Deploy + remote access

```bash
# Deploy Cloudflare Tunnel
docker compose -f docker-compose.cloudflared.yml up -d

# Optional: Improve tunnel stability (increases UDP buffer for QUIC)
sudo sysctl -w net.core.rmem_max=7500000
sudo sysctl -w net.core.wmem_max=7500000
```

<details>
<summary><strong>Make sysctl settings permanent (optional)</strong></summary>

The `sysctl -w` commands above are lost on reboot. To persist them:

```bash
# Add these lines to /etc/sysctl.conf
echo "net.core.rmem_max=7500000" | sudo tee -a /etc/sysctl.conf
echo "net.core.wmem_max=7500000" | sudo tee -a /etc/sysctl.conf
```

Some NAS systems (like Ugreen) may reset `/etc/sysctl.conf` on firmware updates. If your settings disappear after an update, re-run the commands above.

</details>

<details>
<summary><strong>Using the tunnel for other services</strong></summary>

The tunnel config uses a wildcard (`*.yourdomain.com`) that routes all subdomains to Traefik. To route specific subdomains to other services, add hostname rules **before** the wildcard (rules are evaluated top-to-bottom, first match wins):

```yaml
ingress:
  # Specific routes first
  - hostname: homeassistant.yourdomain.com
    service: http://homeassistant:8123
  - hostname: blog.yourdomain.com
    service: http://192.168.1.100:80

  # Then wildcard for media stack
  - hostname: "*.yourdomain.com"
    service: http://traefik:80
  - hostname: yourdomain.com
    service: http://traefik:80
  - service: http_status:404
```

Add DNS records for the new hostnames. This needs `cert.pem`, so repeat step 1 first and delete the file again afterwards:
```bash
docker run --rm -v ./cloudflared:/home/nonroot/.cloudflared cloudflare/cloudflared tunnel route dns nas-tunnel homeassistant.yourdomain.com
```

**Tip:** For Docker containers on the `arr-stack` network, use the container name as hostname. For services outside Docker, use the IP address.

</details>

## Test Cloudflare Tunnel

From your phone on cellular data (not WiFi):
- Visit `https://jellyfin.yourdomain.com`
- Check SSL certificate is valid (padlock icon)

---

## ✅ + remote access Complete!

**Congratulations!** You now have:
- Jellyfin and Seerr accessible from anywhere via `yourdomain.com`
- HTTPS encryption for all external traffic
- No ports exposed on your router

**You're done!** The sections below are optional but recommended:
- **[Backup](SETUP.md#backup)** — Protect your configs
- **[Optional Utilities](UTILITIES.md)** — Monitoring, auto-recovery, disk usage

> **Need full network access remotely?** Cloudflare Tunnel only exposes HTTP services (Jellyfin, Seerr). For admin UIs (Sonarr, Radarr, etc.) or `.lan` domains from anywhere — including CGNAT and hotel WiFi — add [Tailscale](TAILSCALE.md). Free for personal use, complementary to Cloudflared.

Issues? [Report on GitHub](https://github.com/Pharkie/ultimate-arr-stack/issues) or [chat on Reddit](https://www.reddit.com/user/Jeff46K4/).
