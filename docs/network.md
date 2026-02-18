# Network

## Overview

```
Internet
   │
   ▼
Tailscale VPN ──────────────────────────────────────────────────┐
   │                                                            │
pihole-lxc (192.168.0.12)                             Remote clients
   ├─ Pi-hole + Unbound (DNS)                          via tailnet
   └─ Tailscale subnet router → 192.168.0.0/24
                    │
                    ▼
              LAN 192.168.0.0/24
                    │
     ┌──────────────┴──────────────┐
     │                            │
debian-vm (192.168.0.11)   anon-client (192.168.0.30)
  └─ Caddy (ports 80/443)     └─ Ollama :11434
      └─ 19 *.lan routes           └─ ComfyUI :8188
```

---

## DNS — Pi-hole Wildcard

All `*.lan` domains resolve to `192.168.0.11` (Caddy) via a single Pi-hole wildcard rule:

```
address=/.lan/192.168.0.11
```

Exceptions (explicit A records):
- `router.lan` → `192.168.0.1`

Pi-hole runs Unbound as upstream resolver for full DNS-over-DNSSEC resolution without relying on third-party DNS providers.

**Pi-hole API** (v6, unauthenticated reads): `http://192.168.0.12/api/`

---

## Tailscale — Zero-Trust Remote Access

Pi-hole LXC runs Tailscale with three roles:

### 1. Subnet Router
Advertises `192.168.0.0/24` to the tailnet. Remote clients can reach all LAN devices (including Caddy, Proxmox, the router) without split-DNS hacks.

```bash
tailscale up --advertise-routes=192.168.0.0/24 --accept-routes
```

### 2. Exit Node
Routes all internet traffic through the home connection when enabled.

```bash
tailscale up --advertise-exit-node
```

ACL requirement: `"dst": ["autogroup:internet:*"]` — without this, exit node silently blocks all traffic.

### 3. Tailnet DNS
MagicDNS enabled with Pi-hole (Tailscale IP) as the global nameserver. This means:
- `*.lan` domains resolve correctly for Tailscale clients (routed through Pi-hole wildcard)
- MagicDNS names (`hostname.<tailnet>.ts.net`) also resolve

### Tailscale Serve (Comet external access)
```bash
tailscale serve --bg https+insecure://192.168.0.11:8000
```
Exposes Comet (port 8000) at `https://pihole-lxc.<tailnet>.ts.net/` for external Stremio access.

---

## Caddy — Reverse Proxy & Internal PKI

Caddy handles all HTTP/HTTPS routing for `debian-vm` services.

**Config location:** `/home/anon/docker/caddy-crowdsec/Caddyfile`

### Internal CA

```caddy
pki {
    ca local {
        name "Local Authority"
    }
}
```

All sites use `tls internal` — Caddy issues certs from its own CA. No Let's Encrypt, no port 443 exposure to the internet, no ACME challenges.

Clients need to trust Caddy's root CA once (available at `https://caddy:2019/pki/ca/local/certificates`).

### Base Security Snippet

Applied to every virtual host:

```caddy
(base_security) {
    tls internal
    encode zstd gzip
    header {
        X-Frame-Options "SAMEORIGIN"
        X-Content-Type-Options "nosniff"
        X-XSS-Protection "1; mode=block"
        Strict-Transport-Security "max-age=31536000;"
        -Server
    }
}
```

### Service Discovery

Internal services are resolved by Docker container name via `caddy_net`:

```caddy
immich.lan {
    import base_security
    reverse_proxy immich_server:2283
}
```

External services (not in Docker) use IP:

```caddy
proxmox.lan {
    import base_security
    reverse_proxy https://192.168.0.10:8006 {
        transport http { tls_insecure_skip_verify }
    }
}
```

### WebSocket Support

Caddy handles WebSocket upgrades automatically — no special configuration needed. HTTP/2 is enabled by default; browsers establish separate HTTP/1.1 connections for WebSocket upgrade.

---

## CrowdSec

CrowdSec runs alongside Caddy as a collaborative IPS. The Caddy Bouncer reads CrowdSec decisions and blocks malicious IPs at the proxy layer before requests reach backend services.

Community threat intelligence feeds block known bad actors automatically.
