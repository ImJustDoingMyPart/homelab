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
| [Open WebUI](https://github.com/open-webui/open-webui) | Chat interface with RAG, web search, multi-model | `openwebui.lan` |
| [Perplexica](https://github.com/ItzCrazyKns/Perplexica) | AI-powered search engine | `perplexica.lan` |
| [SearXNG](https://github.com/searxng/searxng) | Privacy-respecting metasearch engine | `searxng.lan` |
| [Qdrant](https://github.com/qdrant/qdrant) | Vector database for embeddings | internal |
| [Ollama](https://github.com/ollama/ollama) | LLM inference — AMD ROCm (local client) | `:11434` |
| [ComfyUI](https://github.com/comfyanonymous/ComfyUI) | Stable Diffusion — AMD ROCm6 (local client) | `:8188` |

### Media

| Service | Description | URL |
|---------|-------------|-----|
| [Immich](https://github.com/immich-app/immich) | Self-hosted Google Photos alternative | `immich.lan` |
| [Frigate](https://github.com/blakeblackshear/frigate) | NVR with real-time object detection | `frigate.lan` |

### Streaming

| Service | Description | URL |
|---------|-------------|-----|
| [Comet](https://github.com/g0ldyy/comet) | Stremio addon with debrid support | `comet.lan` |
| [Jackett](https://github.com/Jackett/Jackett) | Torrent indexer aggregator | `jackett.lan` |
| [JDownloader 2](https://jdownloader.org/) | Download manager | `jdownloader.lan` |

### Tools

| Service | Description | URL |
|---------|-------------|-----|
| [Vaultwarden](https://github.com/dani-garcia/vaultwarden) | Bitwarden-compatible password manager | `vaultwarden.lan` |
| [n8n](https://github.com/n8n-io/n8n) | Workflow automation | `n8n.lan` |
| [Forgejo](https://forgejo.org/) | Self-hosted Git service | `forgejo.lan` |
| [Syncthing](https://syncthing.net/) | Continuous file synchronization | `syncthing.lan` |
| [Karakeep](https://github.com/karakeep-app/karakeep) | AI-powered bookmark manager | `karakeep.lan` |
| [Homepage](https://github.com/gethomepage/homepage) | Service dashboard | `homepage.lan` |

### Infrastructure

| Service | Description | URL |
|---------|-------------|-----|
| [Caddy](https://caddyserver.com/) | Reverse proxy with internal TLS CA | — |
| [CrowdSec](https://www.crowdsec.net/) | Collaborative WAF/IPS | — |
| [Watchtower](https://github.com/containrrr/watchtower) | Automated container updates | — |
| [Beszel](https://github.com/henrygd/beszel) | Lightweight server monitoring | `beszel.lan` |
| [Dozzle](https://dozzle.dev/) | Real-time Docker log viewer | `dozzle.lan` |
| [Dockge](https://github.com/louislam/dockge) | Docker Compose stack manager | `dockge.lan` |
| [Pi-hole](https://pi-hole.net/) | Network-wide DNS + ad blocker | `pihole.lan` |
| [Samba](https://www.samba.org/) | SMB network shares | — |

---

## Technical Highlights

**GPU-accelerated local AI**
Ollama and ComfyUI run on a CachyOS desktop with AMD RX 6700 XT using ROCm. Open WebUI connects over LAN for RAG pipelines with `nomic-embed-text` embeddings and Qdrant vector storage. `HSA_OVERRIDE_GFX_VERSION=10.3.0` patches GFX compatibility for RDNA2.

**Zero-trust remote access via Tailscale**
Pi-hole LXC acts as Tailscale subnet router (192.168.0.0/24), exit node, and tailnet DNS server. All `*.lan` domains resolve correctly over VPN without any changes to remote clients.

**Centralized TLS termination**
Caddy runs an internal PKI (`tls internal`) issuing self-signed certs for all `*.lan` domains. Zero manual cert management. CrowdSec Bouncer provides WAF capabilities at the proxy layer.

**Docker network isolation**
Each stack uses a dedicated `internal: true` backend network (e.g., `ia_internal`, `immich_default`). Only the web-facing container joins `caddy_net`. Backends are never reachable from the proxy or other stacks.

**Automated updates with notifications**
Watchtower checks for new images daily at 10:00 AM and sends Telegram notifications on updates. All containers use pinned or stable tags; `latest` only where upstream doesn't provide alternatives.

**DNS-based service discovery**
Caddy resolves backends by Docker container name (e.g., `reverse_proxy immich_server:2283`). No hardcoded IPs for internal services. Pi-hole wildcard `address=/.lan/192.168.0.11` routes all `*.lan` to Caddy.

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
- [Network](docs/network.md) — Pi-hole wildcard DNS, Tailscale routing, Caddy TLS
- [Services](docs/services.md) — Full service reference with configuration notes
