# Services Reference

Full reference for all services, configuration notes, and integration points.

---

## AI Stack (`docker/ia-stack/`)

### Open WebUI
- **Image:** `ghcr.io/open-webui/open-webui:main`
- **URL:** `https://openwebui.lan`
- **Features enabled:** Web search (SearXNG), RAG (Qdrant + Ollama embeddings), multi-model switching
- **Embedding model:** `nomic-embed-text:latest` via Ollama
- **Notes:** Uploads and RAG docs stored in `/mnt/archivos/openwebui_uploads` and `/mnt/archivos/RAG`

### Perplexica
- **Image:** `itzcrazykns1337/perplexica`
- **URL:** `https://perplexica.lan`
- **LLM backend:** Ollama (`llama3.1`)
- **Search backend:** SearXNG

### SearXNG
- **Image:** `searxng/searxng:latest`
- **URL:** `https://searxng.lan`
- **Notes:** Runs with minimal capabilities (`cap_drop: ALL`); config in `./searxng/config/`

### Qdrant
- **Image:** `qdrant/qdrant:v1`
- **Access:** Internal only (no external port)
- **Data:** `./qdrant_data/`

---

## Local GPU Services (`docker/ollama/`, `docker/comfyui/`)

### Ollama
- **Host:** anon-client (192.168.0.30)
- **Image:** `ollama/ollama:rocm`
- **Port:** 11434
- **GPU:** AMD RX 6700 XT via `/dev/kfd`, `/dev/dri`
- **Env:** `HSA_OVERRIDE_GFX_VERSION=10.3.0` (RDNA2 patch), `OLLAMA_ORIGINS=192.168.0.*`
- **Data:** `./ollama_data/`

### ComfyUI
- **Host:** anon-client (192.168.0.30)
- **Image:** `yanwk/comfyui-boot:rocm6`
- **Port:** 8188
- **GPU:** AMD RX 6700 XT via `/dev/kfd`, `/dev/dri`
- **Env:** `HSA_OVERRIDE_GFX_VERSION=10.3.0`, `CLI_ARGS=--disable-xformers`
- **Mounts:** `./models/`, `./input/`, `./output/`, `./workflows/`

---

## Media (`docker/immich/`, `docker/frigate/`)

### Immich
- **Image:** `ghcr.io/immich-app/immich-server:release`
- **URL:** `https://immich.lan`
- **Port exposed:** 2283 (direct LAN access)
- **Database:** PostgreSQL with pgvector (custom image)
- **Machine learning:** `immich-machine-learning` container (face recognition, CLIP)
- **Album automation:** `salvoxia/immich-folder-album-creator` — creates albums hourly from folder structure
- **Media path:** `/mnt/archivos/immich_media`, `/mnt/archivos/multimedia/personal` (read-only)
- **Secrets:** `.env` (not committed)

### Frigate
- **Image:** `ghcr.io/blakeblackshear/frigate:stable`
- **URL:** `https://frigate.lan`
- **Ports exposed:** 8554 (RTSP), 8555 TCP/UDP (WebRTC)
- **Shared memory:** 128MB for frame buffer
- **Cache:** tmpfs (1GB) for processing
- **MQTT broker:** Mosquitto (internal only)
- **Config:** `./config/`
- **Media:** `/mnt/archivos/frigate_media`

---

## Streaming (`docker/stremio-stack/`)

### Comet
- **Image:** `g0ldyy/comet:latest`
- **URL:** `https://comet.lan` + `https://pihole-lxc.<tailnet>.ts.net` (via Tailscale Serve)
- **Port exposed:** 8000 (required for Tailscale Serve)
- **Database:** PostgreSQL
- **Indexers:** Jackett (local), optional Torrentio/Zilean
- **External access:** Tailscale Serve proxies port 8000 externally for Stremio app configuration

### Jackett
- **Image:** `lscr.io/linuxserver/jackett:latest`
- **URL:** `https://jackett.lan`
- **Config:** `./jackett/`
- **Auto-update:** enabled

### Flaresolverr
- **Image:** `ghcr.io/flaresolverr/flaresolverr:latest`
- **Access:** Internal only (used by Jackett)

---

## Tools

### Vaultwarden
- **Image:** `vaultwarden/server:latest`
- **URL:** `https://vaultwarden.lan`
- **Signups:** disabled after initial setup
- **Data:** `./data/`

### n8n
- **Image:** `docker.n8n.io/n8nio/n8n:stable`
- **URL:** `https://n8n.lan`
- **Database:** PostgreSQL (separate container)
- **Data:** `./data/` + `./db/`

### Forgejo
- **Image:** `codeberg.org/forgejo/forgejo:10`
- **URL:** `https://forgejo.lan`
- **SSH port:** 222 (exposed)
- **Data:** `./data/`

### Syncthing
- **Image:** `syncthing/syncthing:2`
- **URL:** `https://syncthing.lan`
- **Sync ports:** 22000 TCP/UDP, 21027 UDP
- **Synced path:** `/mnt/archivos/documentos/vault`

### Karakeep
- **Image:** `ghcr.io/karakeep-app/karakeep:latest`
- **URL:** `https://karakeep.lan`
- **Backend:** MeiliSearch (full-text), Chrome headless (page snapshots), Ollama (AI tags)
- **Data:** `./data/`, `./meili_data/`

### JDownloader 2
- **Image:** `jlesage/jdownloader-2`
- **URL:** `https://jdownloader.lan` (web VNC)
- **VNC port:** 5900
- **Download path:** `/mnt/juegos_software/juegos`
- **Config:** `./config/`

---

## Infrastructure

### Caddy + CrowdSec
- **Image:** `caddy:2` (official)
- **Config:** `Caddyfile` (centralized, 19 virtual hosts)
- **TLS:** Internal CA (`tls internal`)
- **Admin API:** `:2019` (internal)

### Watchtower
- **Image:** `containrrr/watchtower`
- **Schedule:** Daily at 10:00 AM (America/Argentina/Buenos_Aires)
- **Notifications:** Telegram via shoutrrr
- **Metrics API:** `:8080` (used by Homepage widget)

### Beszel
- **Image:** `henrygd/beszel:latest` + `henrygd/beszel-agent:latest`
- **URL:** `https://beszel.lan`
- **Agent:** Runs with `network_mode: host` on debian-vm; monitors CPU, RAM, disk, Docker
- **Monitored volumes:** `/mnt/archivos`, `/mnt/juegos_software`

### Dozzle
- **Image:** `amir20/dozzle:latest`
- **URL:** `https://dozzle.lan`
- **Access:** Docker socket read-only

### Dockge
- **Image:** `louislam/dockge:1`
- **URL:** `https://dockge.lan`
- **Stacks dir:** `/home/anon/docker` on debian-vm
- **Access:** Docker socket + stacks directory

### Samba
- **Image:** `crazymax/samba`
- **Mode:** `network_mode: host` (required for SMB broadcast)
- **Shares:** `/mnt/archivos`, `/mnt/juegos_software`
- **Auth:** SMB password via Docker secret (`SMB_PASSWORD` env var)

### Homepage
- **Image:** `ghcr.io/gethomepage/homepage:latest`
- **URL:** `https://homepage.lan`
- **Config:** `./config/` (services.yaml, widgets.yaml, etc.)
- **Docker integration:** socket read-only for container status
