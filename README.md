> 🌐 **English** · **[Español](README.es.md)**

# 🏠 My homelab

A home server for our photos, files, movies and cameras, built from what was at hand: a PC that was sitting unused and some drives I was given in exchange for repair work.

![Proxmox](https://img.shields.io/badge/Proxmox-VE%209-E57000?logo=proxmox&logoColor=white)
![Debian](https://img.shields.io/badge/Debian-13-A81D33?logo=debian&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)
![Caddy](https://img.shields.io/badge/Caddy-HTTPS-1F88C0?logo=caddy&logoColor=white)
![Restic](https://img.shields.io/badge/Restic-encrypted-00ADD8)

This is a small, one-person project. It serves my household, and it lets me learn system administration on real problems: things that break, updates, backups and access for other people.

## 🧭 Priorities

The homelab started as a place to try everything, and at one point this repo advertised 19 services. Daily use settled the priorities in this order:

1. 🎯 **Real use.** What I use day to day stays.
2. 🧰 **Simple maintenance.** I need to understand it and fix it without losing a weekend.
3. 🔒 **Privacy.** I go for it whenever it leaves the two points above intact.

So self-hosted services live alongside third-party ones. Photos stay at home, while passwords are in Bitwarden's cloud, code is on GitHub and one documents folder syncs with Google Drive.

I still distrust depending on a single platform. It goes back to the Megaupload shutdown, and changing prices and terms in cloud services have kept it alive. My practical answer is that no important data should exist in only one place.

## 🖥️ Hardware

| Part | What's in there |
|---|---|
| 🧠 CPU | Intel Core i5-10400F (6 cores, 12 threads) |
| 🧮 RAM | 16 GB. The main VM uses 8 to 12 GB (ballooning) |
| ⚡ System | 240 GB SATA SSD |
| 💾 Data | Two 1 TB 7200 RPM drives, mounted separately |
| 🎮 GPU | GeForce GT 1030, installed and unused: its chip can't encode video, so Jellyfin transcodes on the CPU |

RAM is the resource I watch most closely. Heavy or occasional services stay off, and Frigate (the camera) starts only when it detects the camera is plugged in, then stops 15 minutes after losing it.

## 🗺️ Architecture

```mermaid
graph TD
    Home["📱 Devices at home"] --> DNS
    Outside["🌍 Outside"] -->|"NetBird"| VPN

    subgraph PVE["🖥️ Proxmox VE"]
        DNS["LXC dns<br/>AdGuard Home"]
        VPN["LXC vpn<br/>NetBird"]
        subgraph VM["Debian VM + Docker"]
            Caddy["Caddy<br/>HTTPS"]
            Apps["Services"]
            Maestro["Maestro<br/>my own panel"]
            Restic["Restic"]
            Caddy --> Apps
            Caddy --> Maestro
        end
    end

    VPN --> Caddy
    Home --> Caddy
    Restic -->|"local copy"| PC["💻 My PC"]
    Restic -->|"encrypted offsite copy"| B2[("☁️ Backblaze B2")]
```

DNS and VPN run in LXC containers, apart from Docker. I can reboot the services VM without leaving the house without DNS or losing remote access.

## 📦 What runs today

| Service | What I use it for |
|---|---|
| 📸 [Immich](https://immich.app/) | Family photos, with search and albums built from my folders ([Salvoxia's sidecar](https://github.com/Salvoxia/immich-folder-album-creator)) |
| 🗂️ [Samba](https://github.com/crazy-max/docker-samba) | Network files, with a scoped user for each person |
| 🔄 [Syncthing](https://syncthing.net/) | Notes and work folders synced across PC, server and phone |
| 🎬 [Jellyfin](https://jellyfin.org/) | A small, permanent, hand-curated library |
| 🍿 [AIOStreams](https://github.com/Viren070/AIOStreams) | A single Stremio addon for everything watched once and not kept |
| ⬇️ [JDownloader 2](https://jdownloader.org/) | Downloads. [qBittorrent](https://www.qbittorrent.org/) stays off for the odd case |
| 📹 [Frigate](https://frigate.video/) | Camera with local detection and Telegram alerts |
| 🏋️ Entreno | My own workout app, which keeps data on each device; the server only serves it |
| 🛡️ [AdGuard Home](https://adguard.com/adguard-home/overview.html) | Network-wide DNS and ad blocking, with encrypted queries to Quad9 |
| 🔑 [NetBird](https://netbird.io/) | Remote access |
| 🌐 [Caddy](https://caddyserver.com/) | An HTTPS name for every service |
| 🎼 [Maestro](https://github.com/ImJustDoingMyPart/maestro) | Home page, status, logs, metrics, compose and alerts |

Local AI inference ([Ollama](https://ollama.com/)) lives on my PC, which has a capable GPU (RX 6700 XT), and I switch it on when I need it.

## 🎼 Maestro: my own panel

To keep an eye on the server I had Homepage as a landing page, Dozzle for logs, Beszel for metrics and Uptime Kuma for alerts. The four partly overlapped, and I found nothing that merged them without dropping features or being too much for a server this size (Grafana with Prometheus and Loki, Netdata, Zabbix).

That led to [**Maestro**](https://github.com/ImJustDoingMyPart/maestro), written in Go, with a Svelte interface and a SQLite database. It replaced all four and added `compose.yml` editing from the browser. Software of my own is also maintenance of my own, and I took that on for three reasons:

- 🔍 **I can understand it.** It is sized for this server and one person, with no roles or clusters.
- 🪄 **It needs little configuration.** It discovers containers, systemd units and Proxmox guests by itself.
- 📚 **It's a reason to learn.** I wanted to get to know Go through a problem I actually had.

The design separates a **hub** (web, login and history), which has no access to the Docker socket, from one **agent** per machine that reads data and runs actions. The split shrinks the exposed surface without removing the risk, because an agent that can edit and start stacks is equivalent to root.

## 🪓 What I removed, and why

Removing things was a large part of the work.

| Before | Today | Reason |
|---|---|---|
| Homepage, Dozzle, Beszel, Uptime Kuma | 🎼 Maestro | One place to watch and operate the server |
| Dockge | 🎼 Maestro | It went before the others; today stacks are edited from the panel |
| Pi-hole + Unbound | AdGuard Home | Queries now leave encrypted. In exchange, one provider (Quad9) sees them |
| Tailscale | NetBird | Group policies let each person reach only what they need |
| CrowdSec | Nothing | With no open ports, the only traffic it saw came from my own network, which was allowlisted. It had nothing to detect and broke often |
| Vaultwarden | Bitwarden cloud | With two vaults I kept wondering where each password was, and bringing the server back could require passwords stored on it |
| Forgejo | GitHub | I barely used it |
| Watchtower | My own update script | I needed ordering across machines, post-update checks and a report I could trust |
| Radarr, Sonarr, Prowlarr, Comet and friends | AIOStreams + manual Jellyfin | I download rarely and very specific things. One addon covers viewing without the whole chain |
| Open WebUI, Qdrant, Perplexica, SearXNG, n8n, Karakeep | Nothing | They weren't part of my daily use, though I experimented with them quite a bit (see below) |

Those experiments showed me what local AI can do and, above all, where its limits are on machines that aren't dedicated to it or were built for something else.

> [!NOTE]
> The CrowdSec call depends on this perimeter. If I ever publish a service to the internet, it makes sense again.

## 🛠️ Maintenance

### 🔄 Updates

A [script of my own](docker/scripts/auto-update.sh) runs on Sundays and updates, in order, DNS, the VM, the containers, Proxmox and finally the VPN.

- Before touching DNS or VPN it snapshots the LXC. If the service then stops responding, it rolls back on its own.
- For Docker it records the previous images, checks that whatever was running is still up and, on errors, puts what's needed for a manual rollback in the report.
- The VPN is updated only if everything before it succeeded, since it is the way in from outside.
- Immich is excluded, and I update it by hand after reading each release's notes.
- The result arrives on Telegram.

### 💾 3-2-1 backups

[Restic](https://restic.net/) runs every three days and sends encrypted copies to Backblaze B2 and to my PC. It dumps the Immich database first, and verifies a sample of the data after each copy. It keeps 7 daily, 4 weekly and 6 monthly snapshots. The game installers on the second drive are left out.

I chose Backblaze B2 for the offsite copy after researching which services suited me. For my needs, it turned out to be extremely cheap.

### 🔐 Network and access

- The router has no open ports. Access from outside goes through NetBird.
- Remote access is split into groups: family reaches the web services and their own folder; guests reach a single read-only share.
- Caddy uses a Let's Encrypt wildcard certificate with the DNS challenge, and internal DNS points the domain to the local IP.
- Secrets live in files outside Git. The repo ships `.env.example` files with empty keys.

## 🤖 How I use AI

Much of this homelab is run with AI agents, today mainly [Claude Code](https://claude.com/claude-code) (I also used Gemini before). The AI researches, diagnoses, proposes, applies changes and documents, and it also wrote much of the code in the scripts and in Maestro. Priorities, scope and the final call are mine.

It works under written rules:

| Rule | In practice |
|---|---|
| 🔎 The machine is the source of truth | What runs, and in which version, is checked on the server before anyone assumes it |
| 📖 Official docs | A config option comes from the docs of the installed version. If it isn't documented, it doesn't get written |
| ✅ Validate before calling it done | `docker compose config`, `caddy validate` or whatever check exists |
| 🧾 Every change is recorded | Configuration lives in a private Git repo |
| 🙋 Scoped permissions | Anything that asks for the `sudo` password I run myself, and VPN policy changes need my approval |
| 📝 The why gets written down | Decisions, pitfalls and discards go into my Obsidian notes, which give the next session its context |

Delegating has its risks. An agent can state something it never verified with full confidence, and a script can report success for an operation that failed (it happened to me with system updates). That is why the orchestrator takes each result from the exit code and checks the state afterwards. I also push back on proposals: several parts of the design, such as splitting Maestro in two, were settled after my questions.

This README was drafted with Claude Code from the server's state, the configuration history and my notes.

## 📂 The repo

```
docker/
├── aiostreams/      🍿 Stremio addon
├── caddy/           🌐 reverse proxy and certificates
├── entreno/         🏋️ serves the workout app
├── frigate/         📹 camera and power watcher
├── immich/          📸 photos
├── jdownloader-2/   ⬇️ downloads
├── jellyfin/        🎬 library
├── maestro/         🎼 panel (the code has its own repo)
├── qbittorrent/     🧲 torrents, off by default
├── samba/           🗂️ network files
├── syncthing/       🔄 sync
└── scripts/         🛠️ updates, backups, alerts and boot
```

It is a sanitized copy of the private configuration running at home: the domain and third-party names are replaced, and secrets are absent. Code comments are in Spanish. Treat it as a reference. Paths, IPs and scripts assume my network, so adapt whatever interests you before starting anything.
