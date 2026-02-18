# AI Stack

The AI stack is split across two machines: processing services (Open WebUI, Perplexica, SearXNG, Qdrant) run as Docker containers on `debian-vm`, while the GPU inference engines (Ollama, ComfyUI) run directly on `anon-client` to access the AMD GPU.

This means the browser and Ollama live on the **same physical machine**, yet most LLM requests make a round trip through the VM before the inference call arrives back at the local GPU.

---

## Component Topology

```mermaid
graph TB
    subgraph client["anon-client · 192.168.0.30 · CachyOS"]
        browser["Browser / Mobile App"]

        subgraph rocm["GPU Services · AMD RX 6700 XT · ROCm"]
            ollama["Ollama :11434\nLLM Inference"]
            comfyui["ComfyUI :8188\nImage Generation"]
            gpu[["AMD RX 6700 XT\nRDNA2 · 12 GB VRAM"]]
        end

        ollama --> gpu
        comfyui --> gpu
    end

    subgraph vm["debian-vm · 192.168.0.11 · Proxmox VM"]
        caddy["Caddy\nReverse Proxy"]

        subgraph ia["ia_internal  ·  isolated Docker network"]
            owui["Open WebUI"]
            perp["Perplexica"]
            sxng["SearXNG"]
            qdrant["Qdrant\nVector DB"]
        end

        kara["Karakeep"]
    end

    pihole["Pi-hole\n*.lan → 192.168.0.11"]
    internet{{"External\nSearch Engines"}}

    browser -- "① openwebui.lan" --> pihole
    pihole -- "② resolves → :443" --> caddy
    caddy -- "③ reverse proxy" --> owui
    caddy --> perp
    caddy --> kara

    owui -- "web search" --> sxng
    perp -- "search" --> sxng
    sxng --> internet

    owui <-- "embed + retrieve" --> qdrant

    owui -- "④ LLM inference · HTTP :11434" --> ollama
    perp -- "LLM inference · HTTP :11434" --> ollama
    kara -- "AI tagging · HTTP :11434" --> ollama

    browser -- "direct · no VM hop" --> comfyui
```

**Key pattern:** services on the VM (center) make outbound HTTP calls back to `192.168.0.30:11434` for every LLM inference request — crossing the LAN twice for each prompt. ComfyUI bypasses this entirely since both the browser and the container live on the same host.

---

## Request Flow — Open WebUI with RAG + Web Search

A single chat message triggers up to four parallel or sequential operations before generating a response:

```mermaid
sequenceDiagram
    actor User as User (browser · anon-client)
    participant Caddy as Caddy (debian-vm)
    participant OWI as Open WebUI (debian-vm)
    participant SXG as SearXNG (debian-vm)
    participant QDR as Qdrant (debian-vm)
    participant OLL as Ollama (anon-client)
    participant GPU as AMD RX 6700 XT

    User->>Caddy: HTTPS openwebui.lan — chat message
    Caddy->>OWI: reverse proxy

    par Web search
        OWI->>SXG: search query
        SXG-->>OWI: results from external engines
    and RAG — embed query
        OWI->>OLL: POST /api/embeddings [query text]
        OLL->>GPU: compute embedding vector (ROCm)
        GPU-->>OLL: 768-dim vector
        OLL-->>OWI: embedding
        OWI->>QDR: nearest-neighbor search
        QDR-->>OWI: relevant document chunks
    end

    Note over OWI,OLL: Builds final prompt: user message + search results + RAG context

    OWI->>OLL: POST /api/chat [full context window]

    loop Token streaming (one forward pass per token)
        OLL->>GPU: inference
        GPU-->>OLL: next token
        OLL-->>OWI: token chunk
        OWI-->>Caddy: SSE chunk
        Caddy-->>User: SSE chunk
    end
```

### What happens at each step

| Step | Where | What |
|------|--------|------|
| DNS resolution | Pi-hole | `openwebui.lan` → `192.168.0.11` |
| TLS + routing | Caddy (debian-vm) | Terminates HTTPS, proxies to `open-webui:8080` |
| Web search | SearXNG (debian-vm) | Queries Brave, Google, DDG simultaneously |
| Query embedding | Ollama (anon-client) | Converts the user's question to a vector via `nomic-embed-text` on GPU |
| RAG retrieval | Qdrant (debian-vm) | Finds the most relevant document chunks by cosine similarity |
| LLM inference | Ollama (anon-client) | Runs the language model on GPU, streams tokens back to the VM |
| Response delivery | Caddy → browser | Server-Sent Events stream the tokens as they are generated |

---

## Direct GPU Access — ComfyUI

ComfyUI does not go through Caddy or the VM. The browser accesses it directly:

```
Browser (anon-client) ──── HTTP :8188 ────► ComfyUI container (anon-client)
                                                      │
                                              /dev/kfd + /dev/dri
                                                      │
                                             AMD RX 6700 XT (ROCm6)
```

`HSA_OVERRIDE_GFX_VERSION=10.3.0` is required to enable ROCm on RDNA2 (RX 6700 XT), which is not officially supported but works correctly with this override.

---

## Why This Split Architecture

| Concern | Decision |
|---------|----------|
| GPU access | Ollama and ComfyUI run on `anon-client` — the GPU cannot be passed through to a Proxmox VM without PCIe passthrough configuration |
| TLS and routing | All web-facing services go through Caddy on `debian-vm` — single point for HTTPS termination and security headers |
| Network isolation | AI backend services (Qdrant, Redis, SearXNG) are on `ia_internal` — unreachable from outside their stack |
| LAN reachability | Ollama binds to `0.0.0.0` and allows `OLLAMA_ORIGINS=192.168.0.*` — any container on the LAN can call it |
| Remote access | All `*.lan` services are reachable via Tailscale subnet routing — Ollama at `:11434` is also accessible from the tailnet |
