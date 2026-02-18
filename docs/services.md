# Services Reference

Full reference for all services, including what problem each one solves, configuration notes, and integration points.

---

## AI Stack (`docker/ia-stack/`)

### Open WebUI
- **Replaces:** ChatGPT, Claude.ai — provides a full-featured chat UI backed by locally-running models. No data sent to OpenAI or Anthropic.
- **Image:** `ghcr.io/open-webui/open-webui:main`
- **URL:** `https://openwebui.lan`
- **Features enabled:** Web search (SearXNG), RAG (Qdrant + Ollama embeddings), multi-model switching
- **Embedding model:** `nomic-embed-text:latest` via Ollama
- **Notes:** Uploads and RAG docs stored in `/mnt/archivos/openwebui_uploads` and `/mnt/archivos/RAG`

### Perplexica
- **Replaces:** Perplexity AI — AI-powered search that answers questions with cited sources. Runs entirely on local hardware with Ollama as the LLM backend.
- **Image:** `itzcrazykns1337/perplexica`
- **URL:** `https://perplexica.lan`
- **LLM backend:** Ollama (`llama3.1`)
- **Search backend:** SearXNG

### SearXNG
- **Replaces:** Google Search, Bing — a self-hosted metasearch engine that aggregates results from 70+ sources without tracking search history or building a user profile.
- **Image:** `searxng/searxng:latest`
- **URL:** `https://searxng.lan`
- **Notes:** Runs with minimal capabilities (`cap_drop: ALL`); config in `./searxng/config/`

### Qdrant
- **Purpose:** Vector database that stores and queries semantic embeddings for Open WebUI's RAG feature. When you ask a question about a document, Qdrant finds the relevant chunks.
- **Image:** `qdrant/qdrant:v1`
- **Access:** Internal only (no external port)
- **Data:** `./qdrant_data/`

---

## Local GPU Services (`docker/ollama/`, `docker/comfyui/`)

### Ollama
- **Purpose:** Local LLM inference runtime. Serves language models (Llama, Mistral, Gemma, etc.) over a REST API to any service on the LAN — Open WebUI, Perplexica, Karakeep, and n8n all connect to it. No API costs, no rate limits, no data leaving the network.
- **Host:** anon-client (192.168.0.30)
- **Image:** `ollama/ollama:rocm`
- **Port:** 11434
- **GPU:** AMD RX 6700 XT via `/dev/kfd`, `/dev/dri`
- **Env:** `HSA_OVERRIDE_GFX_VERSION=10.3.0` (RDNA2 patch), `OLLAMA_ORIGINS=192.168.0.*`
- **Data:** `./ollama_data/`

### ComfyUI
- **Replaces:** Midjourney, DALL-E, Adobe Firefly — local Stable Diffusion image generation with a node-based workflow editor. Full control over models, LoRAs, and pipelines.
- **Host:** anon-client (192.168.0.30)
- **Image:** `yanwk/comfyui-boot:rocm6`
- **Port:** 8188
- **GPU:** AMD RX 6700 XT via `/dev/kfd`, `/dev/dri`
- **Env:** `HSA_OVERRIDE_GFX_VERSION=10.3.0`, `CLI_ARGS=--disable-xformers`
- **Mounts:** `./models/`, `./input/`, `./output/`, `./workflows/`

---

## Media (`docker/immich/`, `docker/frigate/`)

### Immich
- **Replaces:** Google Photos, iCloud Photos — automatic photo and video backup from phones, with ML-powered face recognition, CLIP semantic search ("show me photos at the beach"), and timeline browsing. All data stays on local storage.
- **Image:** `ghcr.io/immich-app/immich-server:release`
- **URL:** `https://immich.lan`
- **Port exposed:** 2283 (direct LAN access, also used by mobile app)
- **Database:** PostgreSQL with pgvector (custom image)
- **Machine learning:** `immich-machine-learning` container (face recognition, CLIP)
- **Album automation:** `salvoxia/immich-folder-album-creator` — creates albums hourly from folder structure
- **Media path:** `/mnt/archivos/immich_media`, `/mnt/archivos/multimedia/personal` (read-only)
- **Secrets:** `.env` (not committed)

### Frigate
- **Replaces:** Nest Cam, Ring, Arlo, and similar cloud NVR services — processes security camera feeds locally using AI object detection (people, vehicles, animals). Recordings are stored on local disks. No subscription fees, no video uploaded to vendor servers, no vendor app required.
- **Image:** `ghcr.io/blakeblackshear/frigate:stable`
- **URL:** `https://frigate.lan`
- **Ports exposed:** 8554 (RTSP restream), 8555 TCP/UDP (WebRTC for live view)
- **Shared memory:** 128MB for frame buffer
- **Cache:** tmpfs (1GB) for processing
- **MQTT broker:** Mosquitto (internal only, used for Home Assistant integration)
- **Config:** `./config/`
- **Media:** `/mnt/archivos/frigate_media`

---

## Media Stack (`docker/stremio-stack/`)

### Comet
- **Purpose:** Self-hosted Stremio addon backend for media discovery and debrid service integration.
- **Image:** `g0ldyy/comet:latest`
- **URL:** `https://comet.lan` + `https://pihole-lxc.<tailnet>.ts.net` (via Tailscale Serve)
- **Port exposed:** 8000 (required for Tailscale Serve)
- **Database:** PostgreSQL
- **External access:** Tailscale Serve proxies port 8000 externally for remote Stremio app configuration

### Jackett
- **Purpose:** Unified content indexer aggregator — provides a single API endpoint that normalizes results from multiple indexer sources. Includes Cloudflare bypass via Flaresolverr.
- **Image:** `lscr.io/linuxserver/jackett:latest`
- **URL:** `https://jackett.lan`
- **Config:** `./jackett/`
- **Auto-update:** enabled

### Flaresolverr
- **Purpose:** Headless browser proxy that solves Cloudflare challenges on behalf of Jackett, enabling access to protected indexers.
- **Image:** `ghcr.io/flaresolverr/flaresolverr:latest`
- **Access:** Internal only (used by Jackett)

---

## Tools

### Vaultwarden
- **Replaces:** 1Password, LastPass, Bitwarden cloud — a self-hosted implementation of the Bitwarden server protocol. Works with all official Bitwarden clients (browser extensions, mobile apps, desktop). Passwords never leave local hardware.
- **Image:** `vaultwarden/server:latest`
- **URL:** `https://vaultwarden.lan`
- **Signups:** disabled after initial setup
- **Data:** `./data/`

### n8n
- **Replaces:** Zapier, Make (Integromat) — visual workflow automation with 400+ built-in integrations. Can trigger on webhooks, schedules, or external events, and connect any combination of services (Telegram, HTTP APIs, databases, AI models, etc.). No per-task pricing.
- **Image:** `docker.n8n.io/n8nio/n8n:stable`
- **URL:** `https://n8n.lan`
- **Database:** PostgreSQL (separate container)
- **Data:** `./data/` + `./db/`

### Forgejo
- **Replaces:** GitHub, GitLab — self-hosted Git forge with repository hosting, issue tracking, pull requests, and CI/CD pipelines. Lightweight and fully functional without an internet connection.
- **Image:** `codeberg.org/forgejo/forgejo:10`
- **URL:** `https://forgejo.lan`
- **SSH port:** 222 (exposed)
- **Data:** `./data/`

### Syncthing
- **Replaces:** Dropbox, Google Drive for device-to-device sync — continuously syncs folders between machines without any cloud intermediary. Data is transferred directly between devices (P2P), encrypted in transit. Combined with Tailscale, syncing works across networks as if devices were on the same LAN.
- **Image:** `syncthing/syncthing:2`
- **URL:** `https://syncthing.lan`
- **Sync ports:** 22000 TCP/UDP, 21027 UDP
- **Synced path:** `/mnt/archivos/documentos/vault`

### Karakeep
- **Replaces:** Pocket, Raindrop.io, Instapaper — saves bookmarks with full-page snapshots (via headless Chrome), full-text search (MeiliSearch), and AI-generated tags and summaries via Ollama. Works as a personal read-later archive that never disappears behind a paywall.
- **Image:** `ghcr.io/karakeep-app/karakeep:latest`
- **URL:** `https://karakeep.lan`
- **Backend:** MeiliSearch (full-text), Chrome headless (page snapshots), Ollama (AI tags)
- **Data:** `./data/`, `./meili_data/`

### JDownloader 2
- **Purpose:** Multi-source download manager with automatic link decryption and queue management. Accessed via browser-based VNC — no desktop environment needed on the server.
- **Image:** `jlesage/jdownloader-2`
- **URL:** `https://jdownloader.lan` (web VNC)
- **VNC port:** 5900
- **Download path:** `/mnt/juegos_software/juegos`
- **Config:** `./config/`

---

## Infrastructure

### Caddy + CrowdSec
- **Purpose:** Caddy is the single entry point for all HTTPS traffic. It terminates TLS, routes requests to the correct container by hostname, and adds security headers. CrowdSec inspects traffic and blocks IPs flagged by its global threat intelligence network.
- **Image:** `caddy:2` (official)
- **Config:** `Caddyfile` (centralized, 19 virtual hosts)
- **TLS:** Internal CA (`tls internal`) — self-signed certs issued automatically, no Let's Encrypt needed
- **Admin API:** `:2019` (internal)

### Watchtower
- **Purpose:** Watches all running containers for new image versions and automatically recreates them on update. Eliminates manual `docker pull` + `docker compose up` cycles. Sends a Telegram message listing every updated container.
- **Image:** `containrrr/watchtower`
- **Schedule:** Daily at 10:00 AM (America/Argentina/Buenos_Aires)
- **Notifications:** Telegram via shoutrrr
- **Metrics API:** `:8080` (used by Homepage widget)

### Beszel
- **Replaces:** Datadog, Grafana Cloud, Netdata — lightweight server monitoring with historical graphs for CPU, RAM, disk I/O, network, and per-container stats. Hub+Agent architecture: the agent runs with host networking and reports to the hub via an encrypted channel.
- **Image:** `henrygd/beszel:latest` + `henrygd/beszel-agent:latest`
- **URL:** `https://beszel.lan`
- **Agent:** Runs with `network_mode: host` on debian-vm; monitors CPU, RAM, disk, Docker
- **Monitored volumes:** `/mnt/archivos`, `/mnt/juegos_software`

### Dozzle
- **Replaces:** Papertrail, Datadog Logs for local use — streams Docker container logs in real time through a web UI. No log storage or indexing; useful for live debugging without SSH.
- **Image:** `amir20/dozzle:latest`
- **URL:** `https://dozzle.lan`
- **Access:** Docker socket read-only

### Dockge
- **Purpose:** Web UI for managing all Docker Compose stacks. Allows starting, stopping, updating, and editing stacks from a browser without SSH access. The stacks directory on the host is mounted directly.
- **Image:** `louislam/dockge:1`
- **URL:** `https://dockge.lan`
- **Stacks dir:** `/home/anon/docker` on debian-vm
- **Access:** Docker socket + stacks directory

### Samba
- **Replaces:** Google Drive, NAS vendor apps — exposes `/mnt/archivos` and `/mnt/juegos_software` as SMB shares, making them available as mapped network drives on Windows, macOS, and Linux. Combined with Tailscale's subnet routing, the same shares are reachable remotely from any device on the tailnet without a cloud intermediary.
- **Image:** `crazymax/samba`
- **Mode:** `network_mode: host` (required for SMB broadcast/discovery)
- **Shares:** `/mnt/archivos`, `/mnt/juegos_software`
- **Auth:** SMB password via Docker secret (`SMB_PASSWORD` env var)

### Homepage
- **Purpose:** A single dashboard that aggregates live status widgets from all services (container health, active downloads, photo count, monitoring graphs, etc.). Configured via YAML; service metadata is pulled automatically from Docker container labels.
- **Image:** `ghcr.io/gethomepage/homepage:latest`
- **URL:** `https://homepage.lan`
- **Config:** `./config/` (services.yaml, widgets.yaml, etc.)
- **Docker integration:** socket read-only for container status
