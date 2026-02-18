# Architecture

## Overview

The homelab spans two physical machines and one LXC container, all on a local LAN (192.168.0.0/24):

| Host | IP | Role | OS |
|------|----|------|-----|
| anon-client | 192.168.0.30 | Desktop, GPU workloads | CachyOS (Arch-based) |
| debian-vm | 192.168.0.11 | Docker services host | Debian (Proxmox VM) |
| pihole-lxc | 192.168.0.12 | DNS + VPN gateway | Debian (Proxmox LXC) |
| Proxmox | 192.168.0.10 | Hypervisor | Proxmox VE |

---

## Docker Networking Pattern

All services on `debian-vm` follow a two-network pattern:

```
                    ┌─────────────────────────────────┐
                    │  caddy_net  (external, bridge)  │
                    │                                 │
   Caddy ──────────►  web-facing container            │
                    └───────────────┬─────────────────┘
                                    │
                    ┌───────────────▼─────────────────┐
                    │  <stack>_internal  (internal)   │
                    │                                 │
                    │  db ◄── backend ◄── cache       │
                    └─────────────────────────────────┘
```

- **`caddy_net`** — shared external network; Caddy and one container per stack join this
- **`<stack>_internal`** — `internal: true`; backend services (DBs, caches, workers) are isolated here, unreachable from outside Docker

This prevents cross-stack service discovery exploits and limits the blast radius of any single compromised container.

### Network Inventory

| Network | Type | Members |
|---------|------|---------|
| `caddy_net` | external bridge | caddy, open-webui, perplexica, searxng, immich-server, frigate, vaultwarden, n8n, beszel-hub, forgejo, syncthing, jdownloader-2, karakeep, dozzle, dockge, homepage, watchtower, comet, jackett |
| `ia_internal` | internal | open-webui, perplexica, searxng, redis, qdrant |
| `immich_default` | internal | immich-server, immich-machine-learning, redis, postgres, album-creator |
| `frigate_internal` | internal | frigate, mosquitto |
| `karakeep_backend` | internal | karakeep_web, meilisearch, chrome |
| `n8n_internal` | internal | n8n, postgres |
| `stremio_internal` | internal | comet, comet-postgres, jackett, flaresolverr |
| `beszel_internal` | internal | beszel-hub |

---

## Volume Strategy

Data persistence uses bind mounts to host paths:

```
/home/anon/docker/<service>/
├── data/          ← application data
├── postgres/      ← database files
├── config/        ← service configuration
└── compose.yml    ← stack definition
```

Large media files mount from a dedicated volume:
```
/mnt/archivos/         ← main storage (photos, documents, uploads)
/mnt/juegos_software/  ← games and software downloads
```

---

## Local GPU Stack (anon-client)

The desktop runs AMD ROCm workloads directly (no Proxmox virtualization):

```
┌─────────────────────────────────────────┐
│  anon-client  ·  AMD RX 6700 XT (12GB) │
│                                         │
│  Ollama :11434                          │
│  ├─ /dev/kfd, /dev/dri                 │
│  ├─ HSA_OVERRIDE_GFX_VERSION=10.3.0    │  ← RDNA2 compatibility patch
│  └─ OLLAMA_ORIGINS=192.168.0.*         │  ← LAN access
│                                         │
│  ComfyUI :8188 (ROCm6 image)           │
│  ├─ /dev/kfd, /dev/dri                 │
│  └─ CLI_ARGS=--disable-xformers        │  ← NVIDIA-only lib disabled
└─────────────────────────────────────────┘
```

Services on `debian-vm` connect to Ollama via `http://192.168.0.30:11434`.

---

## Update Strategy

Watchtower runs daily at 10:00 AM (Buenos Aires time) and auto-updates all containers. Images use:
- `stable` / `release` / `latest` tags for most services
- Pinned minor versions where stability matters (e.g., `postgres:16`, `redis:6.2-alpine`, `meilisearch:v1.13.3`)
- Telegram notifications on every update

---

## Secrets Management

All secrets are injected via environment variables from `.env` files:
- Never committed to version control (`.gitignore` excludes `.env`)
- Each stack has a `.env.example` with placeholder values
- `samba` uses Docker secrets (`secrets.smb_password.environment: SMB_PASSWORD`) for the SMB password
