# Homelab

Self-hosted infrastructure running 20+ services across two machines: a Proxmox VM for Docker workloads and a local desktop with AMD GPU for AI inference. Managed with Docker Compose, Caddy reverse proxy, Pi-hole DNS, and Tailscale for zero-trust remote access.

> **AI Disclosure:** This setup was built and documented with significant guidance from AI tools (Claude). The configurations, troubleshooting, and documentation reflect real implementation decisions made through iterative human-AI collaboration.

---

## Architecture

```mermaid
graph TB
    internet(("Internet"))

    subgraph client["anon-client · CachyOS · 192.168.0.30"]
        ollama["Ollama :11434\nAMD ROCm"]
        comfyui["ComfyUI :8188\nROCm6"]
    end

    subgraph vm["debian-vm · Proxmox VM · 192.168.0.11"]
        caddy["Caddy\nReverse Proxy\n19 routes · TLS internal CA"]

        subgraph ai_net["AI Stack  [ia_internal]"]
            openwebui["Open WebUI\nRAG + Web Search"]
            perplexica["Perplexica\nAI Search"]
            searxng["SearXNG\nMetasearch"]
            qdrant["Qdrant\nVector DB"]
        end

        subgraph media_net["Media  [immich_default / frigate_internal]"]
            immich["Immich\nPhoto Backup"]
            frigate["Frigate\nNVR + Detection"]
        end

        subgraph tools_net["Tools"]
            vaultwarden["Vaultwarden\nPasswords"]
            n8n["n8n\nAutomation"]
            forgejo["Forgejo\nGit"]
            syncthing["Syncthing\nFile Sync"]
            karakeep["Karakeep\nBookmarks"]
        end

        subgraph infra_net["Infrastructure"]
            watchtower["Watchtower\nAuto-update"]
            beszel["Beszel\nMonitoring"]
            dozzle["Dozzle\nLog viewer"]
            crowdsec["CrowdSec\nWAF"]
        end
    end

    subgraph net["pihole-lxc · LXC · 192.168.0.12"]
        pihole["Pi-hole + Unbound\nDNS resolver"]
        tailscale["Tailscale\nSubnet Router + Exit Node"]
    end

    internet -->|"VPN"| tailscale
    tailscale -->|"192.168.0.0/24"| vm
    client -->|LAN| caddy
    vm -->|DNS| pihole
    openwebui -->|":11434"| ollama
    perplexica -->|":11434"| ollama
    karakeep -->|"AI tagging"| ollama
    caddy --> ai_net & media_net & tools_net & infra_net
```

---

## Services

### AI Stack

| Service | Description | URL |
|---------|-------------|-----|
| [Open WebUI](https://github.com/open-webui/open-webui) | Local ChatGPT/Claude alternative — LLM chat with RAG pipelines, web search, and document Q&A | `openwebui.lan` |
| [Perplexica](https://github.com/ItzCrazyKns/Perplexica) | Local Perplexity AI alternative — AI-powered answers with cited sources, fully private | `perplexica.lan` |
| [SearXNG](https://github.com/searxng/searxng) | Private Google alternative — aggregates 70+ search engines with zero tracking or profiling | `searxng.lan` |
| [Qdrant](https://github.com/qdrant/qdrant) | Vector database powering semantic search and RAG embeddings for Open WebUI | internal |
| [Ollama](https://github.com/ollama/ollama) | Local LLM inference runtime — serves models to the entire LAN via AMD ROCm GPU | `:11434` |
| [ComfyUI](https://github.com/comfyanonymous/ComfyUI) | Local Midjourney/DALL-E alternative — Stable Diffusion node editor running on AMD GPU | `:8188` |

### Media

| Service | Description | URL |
|---------|-------------|-----|
| [Immich](https://github.com/immich-app/immich) | Google Photos replacement — automatic phone backup with ML face recognition, CLIP search, and auto-albums | `immich.lan` |
| [Frigate](https://github.com/blakeblackshear/frigate) | Replaces cloud NVR subscriptions (Nest/Ring/Arlo) — local AI object detection on security cameras, footage never leaves the network | `frigate.lan` |

### Streaming

| Service | Description | URL |
|---------|-------------|-----|
| [Comet](https://github.com/g0ldyy/comet) | Self-hosted Stremio addon backend for media discovery and debrid integration | `comet.lan` |
| [Jackett](https://github.com/Jackett/Jackett) | Unified content indexer aggregator with Cloudflare bypass support | `jackett.lan` |
| [JDownloader 2](https://jdownloader.org/) | Multi-source download manager with link decryption and browser extension support | `jdownloader.lan` |

### Tools

| Service | Description | URL |
|---------|-------------|-----|
| [Vaultwarden](https://github.com/dani-garcia/vaultwarden) | 1Password/LastPass replacement — self-hosted Bitwarden-compatible server, full client support | `vaultwarden.lan` |
| [n8n](https://github.com/n8n-io/n8n) | Zapier/Make replacement — visual workflow automation with 400+ integrations, no subscription | `n8n.lan` |
| [Forgejo](https://forgejo.org/) | GitHub alternative — self-hosted Git forge with issues, pull requests, and CI/CD | `forgejo.lan` |
| [Syncthing](https://syncthing.net/) | Dropbox/Google Drive alternative — decentralized P2P file sync across devices, no cloud intermediary | `syncthing.lan` |
| [Karakeep](https://github.com/karakeep-app/karakeep) | Pocket/Raindrop replacement — AI-powered bookmarks with full-page snapshots and automatic tagging via Ollama | `karakeep.lan` |
| [Homepage](https://github.com/gethomepage/homepage) | Unified dashboard with live status widgets for all services | `homepage.lan` |

### Infrastructure

| Service | Description | URL |
|---------|-------------|-----|
| [Caddy](https://caddyserver.com/) | Reverse proxy with internal TLS CA — HTTPS for every service without Let's Encrypt or port 443 exposure | — |
| [CrowdSec](https://www.crowdsec.net/) | Collaborative WAF/IPS — blocks known bad actors using community threat intelligence feeds | — |
| [Watchtower](https://github.com/containrrr/watchtower) | Keeps all containers up to date automatically with Telegram notifications on each update | — |
| [Beszel](https://github.com/henrygd/beszel) | Lightweight Datadog/Grafana Cloud alternative — CPU, RAM, disk, and Docker container monitoring | `beszel.lan` |
| [Dozzle](https://dozzle.dev/) | Real-time Docker log viewer — Papertrail alternative for local container log tailing | `dozzle.lan` |
| [Dockge](https://github.com/louislam/dockge) | Web UI for managing all Docker Compose stacks from a single interface | `dockge.lan` |
| [Pi-hole](https://pi-hole.net/) | Blocks ads and trackers at the DNS level for every device on the network — phones, smart TVs, consoles — no per-device setup | `pihole.lan` |
| [Samba](https://www.samba.org/) | SMB file shares accessible on LAN; combined with Tailscale, acts as a self-hosted Google Drive accessible from anywhere | — |

---

## Technical Highlights

**No cloud subscriptions — everything runs locally**
The entire stack replaces a collection of paid cloud services: Google Photos (Immich), Google Drive (Samba + Syncthing), ChatGPT/Claude (Ollama + Open WebUI), 1Password (Vaultwarden), Zapier (n8n), GitHub (Forgejo), Perplexity AI (Perplexica), Pocket (Karakeep), Nest/Ring (Frigate). Data stays on local hardware under full personal control.

**GPU-accelerated local AI**
Ollama and ComfyUI run on a CachyOS desktop with AMD RX 6700 XT using ROCm. Open WebUI connects over LAN for RAG pipelines with `nomic-embed-text` embeddings and Qdrant vector storage. `HSA_OVERRIDE_GFX_VERSION=10.3.0` patches GFX compatibility for RDNA2.

**Remote access without a cloud middleman**
Samba shares and all `*.lan` services are reachable from anywhere via Tailscale, which routes traffic through the home network rather than a third-party VPN server. Pi-hole handles DNS for the tailnet, so `*.lan` domains resolve the same way locally and remotely.

**Security cameras without cloud exposure**
Frigate processes camera feeds locally using AI object detection (people, vehicles, animals). Footage is stored on local disks and never uploaded to any cloud service — unlike Nest, Ring, or Arlo which require subscriptions and send video to vendor servers.

**Centralized TLS termination**
Caddy runs an internal PKI (`tls internal`) issuing self-signed certs for all `*.lan` domains. Zero manual cert management. CrowdSec Bouncer provides WAF capabilities using community threat intelligence at the proxy layer.

**Docker network isolation**
Each stack uses a dedicated `internal: true` backend network (e.g., `ia_internal`, `immich_default`). Only the web-facing container joins `caddy_net`. Databases, caches, and workers are never reachable from outside their stack.

**Automated updates with notifications**
Watchtower checks for new images daily at 10:00 AM and sends Telegram notifications on updates. All containers use pinned or stable tags; `latest` only where upstream doesn't provide alternatives.

**DNS-based service discovery**
Caddy resolves backends by Docker container name (e.g., `reverse_proxy immich_server:2283`). No hardcoded IPs for internal services. Pi-hole wildcard `address=/.lan/192.168.0.11` routes all `*.lan` to Caddy.

---


## Engineering Decisions

### Why Docker Compose vs Kubernetes?
Kubernetes is the industry standard, but for a single server, **Docker Compose** is much easier to maintain. I don't need the extra complexity of K8s because I don't have hundreds of servers or need auto-scaling. I prefer stability and simplicity.

### Why Caddy vs Nginx?
I chose Caddy because it handles **HTTPS automatically**. With Nginx, I would need to configure Certbot separately and write longer config files. Caddy does the same job with just a few lines.

### Why Tailscale?
Tailscale lets me access my services securely from anywhere **without opening ports** on my router. It is safer than exposing a traditional VPN server to the internet.

---

## Future Roadmap

- [ ] **Automate Installation**:  
  Currently, I install everything manually. I would like to learn **Ansible** to script the setup in case I need to reformat.

- [ ] **Cloud Backups**:  
  My data is on local disks, but I want to set up automatic encrypted backups to the cloud (like Backblaze) to follow the 3-2-1 rule.

- [ ] **Secrets Management**:  
  Move passwords from `.env` files to a more secure solution in the future.

---

## Stack


![Linux](https://img.shields.io/badge/Linux-CachyOS%20%2B%20Debian-blue?logo=linux)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker)
![Caddy](https://img.shields.io/badge/Caddy-Reverse%20Proxy-00ADD8?logo=caddy)
![Tailscale](https://img.shields.io/badge/Tailscale-VPN-242424?logo=tailscale)
![Pi-hole](https://img.shields.io/badge/Pi--hole-DNS-96060C?logo=pi-hole)
![AMD](https://img.shields.io/badge/AMD-ROCm%20GPU-ED1C24?logo=amd)
![Ollama](https://img.shields.io/badge/Ollama-LLM%20Inference-000000)
![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python)

---

## Repository Structure

```
homelab/
├── docker/
│   ├── caddy-crowdsec/     # Caddyfile + compose (reverse proxy)
│   ├── ia-stack/           # Open WebUI, Perplexica, SearXNG, Qdrant
│   ├── immich/             # Photo backup
│   ├── stremio-stack/      # Comet, Jackett, Flaresolverr
│   ├── ollama/             # LLM inference (local, AMD ROCm)
│   ├── comfyui/            # Image generation (local, ROCm6)
│   ├── karakeep/           # AI bookmarks
│   ├── watchtower/         # Auto-updates
│   ├── vaultwarden/        # Password manager
│   ├── n8n/                # Workflow automation
│   ├── beszel/             # Monitoring
│   ├── forgejo/            # Git service
│   ├── syncthing/          # File sync
│   ├── frigate/            # NVR
│   └── ...
└── docs/
    ├── architecture.md     # Detailed multi-machine architecture
    ├── network.md          # DNS, Tailscale, Caddy routing
    └── services.md         # Full service reference
```

Each stack includes a `.env.example` with placeholder values. Copy to `.env` and fill in secrets before running.

---

## Docs

- [Architecture](docs/architecture.md) — Multi-machine setup, Docker networking patterns
- [AI Stack](docs/ai-stack.md) — Component topology and request flow diagrams for the GPU/LLM pipeline
- [Network](docs/network.md) — Pi-hole wildcard DNS, Tailscale routing, Caddy TLS
- [Services](docs/services.md) — Full service reference with configuration notes
