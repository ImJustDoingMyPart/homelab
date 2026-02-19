> **AI Disclosure:** Este setup fue construído y parcialmente documentado con una gran asistencia de herramientas de IA (Gemini, modelos locales vía Ollama).

> 🌐 **[English](README.md)** · **Español**

# 🏗️ Arquitectura

![Linux](https://img.shields.io/badge/Linux-CachyOS%20%2B%20Debian-blue?logo=linux)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker)
![Caddy](https://img.shields.io/badge/Caddy-Reverse%20Proxy-00ADD8?logo=caddy)
![Tailscale](https://img.shields.io/badge/Tailscale-VPN-242424?logo=tailscale)
![Pi-hole](https://img.shields.io/badge/Pi--hole-DNS-96060C?logo=pi-hole)
![AMD](https://img.shields.io/badge/AMD-ROCm%20GPU-ED1C24?logo=amd)
![Ollama](https://img.shields.io/badge/Ollama-LLM%20Inference-000000)
![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python)
![Restic](https://img.shields.io/badge/Restic-Backups-00b4d8)
![Backblaze](https://img.shields.io/badge/Backblaze-B2%20Cloud-E21B29)

```mermaid
graph TD
    %% Internet y Perímetro
    Internet(("Internet")) --- ISP["Router ISP - Modo Bridge/Passthru"]
    ISP --- Router["Router Dedicado - Control Total"]

    subgraph Proxmox_Node ["Servidor Proxmox"]
        PVE["Hypervisor Proxmox"]

        subgraph LXC_Net ["LXC: Network Services"]
            Pihole["Pi-hole + Unbound"]
            TS["Tailscale - Acceso Remoto Seguro"]
        end

        subgraph VM_Debian ["VM: Debian Trixie"]
            Docker["Docker Engine"]
            Docker --- Caddy["Caddy - Reverse Proxy"]
            Docker --- CS["CrowdSec - IPS/IDS"]
            Docker --- Apps["Resto de Apps"]
            Restic["Restic - Backups Cifrados"]
        end
    end

    %% Conexiones de red
    Router --- Switch["Switch / AP"]
    Switch --- PVE
    Router ---|"DNS"| Pihole

    %% Acceso remoto
    Internet ---|"VPN"| TS

    %% Flujo de DNS
    Apps -.->|"Consultas DNS"| Pihole

    %% Destinos de backup
    Restic -.->|"Copia Local"| WS["Workstation"]
    Restic -.->|"Copia Offsite"| B2[("Backblaze B2")]

    %% Estilo
    style Router fill:#f96,stroke:#333,stroke-width:2px
    style Pihole fill:#4f4,stroke:#333
    style Caddy fill:#44f,color:#fff
    style CS fill:#f44,color:#fff
    style Restic fill:#00b4d8,color:#fff
    style B2 fill:#e21b29,color:#fff
```

---

# 🛠️ Servicios

## 🛜 Red

| Servicio | Descripción | Rol |
|---------|-------------|-----|
| [Pi-hole](https://pi-hole.net/) | Bloquea anuncios y rastreadores en el nivel DNS para todos los dispositivos de la red — teléfonos, televisores inteligentes, consolas — sin configuración por dispositivo | Bloqueador |
| [Unbound](https://nlnetlabs.nl/projects/unbound/about/) | Resolutor DNS recursivo — consulta DNS directamente a los servidores raíz sin depender de proveedores externos | DNS |
| [Tailscale](https://tailscale.com/) | VPN sin configuración — acceso remoto seguro a todos los servicios desde cualquier lugar | Acceso remoto |
| [Caddy](https://caddyserver.com/) | Proxy inverso con CA TLS interna — HTTPS y URLs cómodas (en vez de IP:puerto) para cada servicio sin Let's Encrypt ni exposición del puerto 443 | Red, Proxy inverso |
| [CrowdSec](https://www.crowdsec.net/) | WAF/IPS colaborativo — bloquea actores maliciosos conocidos utilizando feeds de inteligencia de amenazas de la comunidad | Seguridad |
| [Restic](https://restic.net/) + [Backblaze B2](https://www.backblaze.com/cloud-storage) | Backups cifrados y deduplicados siguiendo una estrategia 3-2-1 — los datos se respaldan en la workstation local y en Backblaze B2 (nube offsite). Corre a nivel de sistema mediante tareas programadas | Backups |
| [Watchtower](https://github.com/containrrr/watchtower) | Mantiene todos los contenedores actualizados automáticamente con notificaciones de Telegram en cada actualización | Actualizaciones |
| [Forgejo](https://forgejo.org/) | Alternativa a GitHub — forge de Git autoalojada con issues, pull requests y CI/CD | Git |
| [Beszel](https://github.com/henrygd/beszel) | Alternativa ligera a Datadog/Grafana Cloud — monitoreo de CPU, RAM, disco y contenedores Docker | Monitoreo |
| [Dozzle](https://dozzle.dev/) | Visor de logs de Docker en tiempo real — alternativa a Papertrail para el seguimiento de logs de contenedores locales | Logs |
| [Dockge](https://github.com/louislam/dockge) | Interfaz web para gestionar todas las pilas de Docker Compose desde una única interfaz | Gestión de Compose |
| [Homepage](https://github.com/gethomepage/homepage) | Dashboard unificado con widgets de estado en tiempo real para todos los servicios | Dashboard |

## 📁 Archivos
| Servicio | Descripción | Rol |
|---------|-------------|-----|
| [Samba](https://www.samba.org/) | Recursos compartidos de archivos SMB accesibles en la LAN; combinado con Tailscale, actúa como un Google Drive autoalojado accesible desde cualquier lugar | Acceso a archivos |
| [Syncthing](https://syncthing.net/) | Protocolo de sincronización de archivos P2P, continuo y cifrado. Garantiza que los datos (ej. Obsidian) sean idénticos y locales en todos los dispositivos sin depender de un servidor central (o de SMB) | Sincronización P2P |
| [Immich](https://github.com/immich-app/immich) | Galería con funciones de IA para reconocimiento de rostro, búsqueda semántica, mapa con ubicación y álbumes automáticos (gracias al script de Python [immich-album-folder-creator](https://github.com/Salvoxia/immich-folder-album-creator) de @Salvoxia) | Galería con IA |

## ⛵ Navegación
| Servicio | Descripción | Rol |
|---------|-------------|-----|
| [Vaultwarden](https://github.com/dani-garcia/vaultwarden) | Gestor de contraseñas, reemplaza o complementa 1Password/LastPass | Gestión de contraseñas |
| [Karakeep](https://github.com/karakeep-app/karakeep) | Gestor de marcadores con IA (Ollama), reemplaza o complementa Pocket/Raindrop | Gestión de marcadores |
| [SearXNG](https://github.com/searxng/searxng) | Buscador web altamente personalizable. Alternativa local a Google | Buscador |
| [JDownloader 2](https://jdownloader.org/) | Gestor de descargas multifuente con descifrado de enlaces y soporte para extensiones de navegador | Gestor de descargas |

## 🤖 Stack de IA
| Servicio | Descripción | Rol |
|---------|-------------|-----|
| [Open WebUI](https://github.com/open-webui/open-webui) | Alternativa local a servicios de IA, propulsado por modelos locales (Ollama) y con muchas funcionalidades (RAG, pipelines, functions, etc.) y alta integración con otras soluciones locales (Searxng, Perplexica, Qdrant, Ollama, ComfyUI, etc.) | GUI IA |
| [Perplexica](https://github.com/ItzCrazyKns/Perplexica) | Alternativa local a Perplexity AI | Buscador IA |
| [Qdrant](https://github.com/qdrant/qdrant) | Base de datos vectorial para búsqueda semántica y RAG | DB Vectorial |
| [Ollama](https://github.com/ollama/ollama) | Local LLM inference runtime — sirve modelos a toda la red local a través de la GPU AMD ROCm | LLM |
| [ComfyUI](https://github.com/comfyanonymous/ComfyUI) | Alternativa local a Midjourney/DALL-E — editor de nodos Stable Diffusion ejecutándose en la GPU AMD | Generador de imágenes IA |

```mermaid
graph LR
    subgraph Workstation ["Desktop - CachyOS"]
        GPU[("AMD RX 6700 XT")]
        Ollama_svc["Ollama Service"]
        Comfy["ComfyUI"]
        GPU --- Ollama_svc
        GPU --- Comfy
    end

    subgraph Server ["Home Server - Proxmox VM"]
        OWUI["Open WebUI"]
        PX["Perplexica"]
    end

    %% Conexiones de API
    OWUI <-->|"API :11434"| Ollama_svc
    PX <-->|"API :11434"| Ollama_svc
    OWUI -->|"Image Gen API"| Comfy

    %% Acceso Usuario
    User(("Usuario")) -->|"Browser"| OWUI
    User -->|"Browser"| Comfy

    style GPU fill:#e11,color:#fff
    style Ollama_svc fill:#333,color:#fff
    style OWUI fill:#00adff,color:#fff
```

## 📊 Otros

| Servicio | Descripción | Rol |
|---------|-------------|-----|
| [Frigate](https://github.com/blakeblackshear/frigate) | Reemplaza las suscripciones NVR en la nube (Nest/Ring/Arlo) — detección local de objetos por IA en cámaras de seguridad, las grabaciones nunca salen de la red | Vigilancia |
| [n8n](https://github.com/n8n-io/n8n) | Zapier/Make replacement — automatización visual de flujos de trabajo con más de 400 integraciones, sin suscripción | Automatización |

## 📺 Streaming

| Servicio | Descripción | Rol |
|---------|-------------|-----|
| [Comet](https://github.com/g0ldyy/comet) | Backend de addons de Stremio autoalojado para descubrimiento de medios e integración con Debrid | Addon Stremio |
| [Jackett](https://github.com/Jackett/Jackett) | Agregador unificado de indexadores de contenido con soporte para bypass de Cloudflare | Agregador de indexadores |

---

## 🏆 Logros

**Sin suscripciones a la nube, todo corre local**
Todo el stack reemplaza o complementa servicios que requieren suscripciones a partir de cierto punto: Google Photos (Immich), Google Drive (Samba + Syncthing), ChatGPT/Claude (Ollama + Open WebUI), 1Password (Vaultwarden), Zapier (n8n), GitHub (Forgejo), Perplexity AI (Perplexica), Pocket (Karakeep), Nest/Ring (Frigate). Los datos de estos también se mantienen locales bajo mi control.

**Estrategia de backup 3-2-1**
Restic gestiona backups cifrados y deduplicados a nivel de sistema. Cada tarea de backup escribe en dos destinos: la workstation personal (copia local) y Backblaze B2 (copia offsite en la nube). Esto garantiza que los datos sobrevivan a fallos de hardware, borrado accidental o ransomware — sin depender de una única ubicación de almacenamiento.

**IA acelerada por GPU**
Ollama y ComfyUI corren en mi computadora de uso personal, que tiene una RX 6700 XT con soporte ROCm (I use arch btw). Open WebUI se conecta por LAN con estas instancias.

**Acceso remoto sin intermediario de la nube**
Todos mis servicios y archivos son accesibles desde cualquier lugar a través de Tailscale, que enruta el tráfico a través de la red local en lugar de un servidor VPN de tercera parte. Pi-hole maneja DNS para la red, por lo que los dominios creados por Caddy resuelven de la misma manera local y remota.

**Cámaras de seguridad sin exposición a la nube**
Frigate procesa las transmisiones de las cámaras localmente usando detección de objetos por IA (personas, vehículos, animales). Las grabaciones se almacenan en discos locales y nunca se suben a ningún servicio en la nube.

**Aislamiento de red Docker**
Cada stack utiliza una red backend dedicada (`internal: true`) (e.g., `ia_internal`, `immich_default`). Solo el contenedor web se une a `caddy_net`. Las bases de datos, caches y workers nunca son alcanzables desde fuera de su stack.

**Actualizaciones automáticas con notificaciones**
Watchtower verifica diariamente las imágenes a las 10:00 AM y envía notificaciones de Telegram en caso de actualizaciones. Todos los contenedores usan etiquetas fijas o estables; `latest` solo donde no proporciona alternativas upstream.

**Backups cifrados offsite**
Restic cifra todos los datos de backup en reposo. Backblaze B2 provee redundancia geográfica a ~$6/TB/mes — mucho más económico que los servicios de backup en la nube tradicionales, asegurando que exista una copia offsite en caso de desastre local.

**Descubrimiento de servicios basado en DNS**
Caddy resuelve backends por nombre de contenedor Docker (e.g., `reverse_proxy immich_server:2283`). No IP codificadas para servicios internos. Pi-hole wildcard `address=/.dominio/192.168.0.11` enruta todo `*.dominio` a Caddy.

---

# 🧠 Decisiones varias

A lo largo del armado de este servidor, tomé varias decisiones con criterios altamente circunstanciales, según necesidad, practicidad y ganas de aprender en un momento dado.

### Por qué Proxmox?
El servidor empezó siendo un sistema muy simple con Open Media Vault, pero la interfaz de OMV y sus plugins me fueron resultando más y más insuficientes. Además, la interfaz no siempre reflejaba los cambios que se hicieran por fuera de esta. Por otro lado, Proxmox VE me permitía aprender un poco sobre virtualización, y sus LXC me daban la oportunidad de aislar ciertos servicios críticos pero livianos.

### Por qué Docker Compose vs Kubernetes?
Kubernetes es el estándar de la industria, pero para un solo servidor, **Docker Compose** es mucho más fácil de mantener. No necesito la complejidad adicional de K8s porque no tengo cientos de servidores ni necesito autoescalado. Prefiero la estabilidad y la simplicidad.

### Por qué Tailscale? Por qué no Wireguard?
Tailscale me permite acceder a mis servicios de forma segura desde cualquier lugar **sin abrir puertos** en mi router. Es más seguro que exponer un servidor VPN tradicional a internet.

### Por qué Pihole vs. Adguard? Por qué una LXC?
También fue muy importante su complementariedad con Unbound.

### Por qué Caddy vs Nginx? Por qué no las URL de Tailscale? Por qué certificados autofirmados?
Elegí Caddy porque maneja **HTTPS automáticamente**. Con Nginx, necesitaría configurar Certbot por separado y escribir archivos de configuración más largos. Caddy hace el mismo trabajo con solo unas pocas líneas.

### Por qué Dockge + Dozzle vs. Portainer?
La VM de Debian tuvo a Portainer como su primer gestor de Docker, pero me empezó a parecer pesado, con funcionalidades que realmente no usaba (al menos no vía Portainer) y poco respetuoso para con mis estructuras de archivos (crea su propia carpeta para los compose). En cambio, Dockge y Dozzle me dan justo las cosas que busco en ambas aplicaciones, y me permiten mantener la estructura de archivos que yo quiera, y hasta modificar los archivos por fuera de Dockge.

---

# 🛠️ Recursos de Hardware
La selección de hardware para este homelab se rige por una filosofía de eficiencia y relación costo-beneficio, priorizando la estabilidad del sistema y el control total sobre el flujo de datos.

**1. Servidor Principal (Nodo de Virtualización)**

Este equipo actúa como el "cerebro" de la infraestructura, corriendo Proxmox VE como hypervisor.

* CPU: Intel i5 11400F (6 núcleos / 12 hilos)

* RAM: 16GB DDR4

* Almacenamiento:

* Sistema y Apps: SSD (NVMe) para alta velocidad de respuesta.

* Datos y Media: 2x HDD en configuración de almacenamiento masivo.

* Rol: Host de máquinas virtuales (Debian/Docker) y contenedores LXC (Networking).

**2. Workstation & Inferencia de IA**

Mi estación de trabajo personal, que sirve como nodo de cómputo de alto rendimiento para tareas de Inteligencia Artificial.

OS: Arch based, btw

CPU: Ryzen 5 7600

GPU: AMD Radeon RX 6700 XT (12GB VRAM) – Utilizada para inferencia local de LLMs y generación de imágenes. La GPU AMD fue integrada en el flujo de trabajo del servidor para demostrar un entorno de cómputo distribuido, donde el servidor solicita la potencia de procesamiento a la Workstation solo cuando es necesario.

RAM: 32GB DDR5

**3. Infraestructura de Red y Perímetro**

He optado por una arquitectura de red segmentada para maximizar el control y la cobertura:

* Router Principal: Router Wi-Fi 6 de alto rendimiento (Dual-Band). Elegido por su capacidad de gestionar múltiples flujos de datos y permitir la configuración de DNS personalizados a nivel de DHCP. El uso de un Router dedicado permite separar el tráfico y mejorar la seguridad que los equipos estándar de los ISP no pueden garantizar.

* Extensión de Señal: Punto de acceso Gigabit cableado, configurado para eliminar puntos muertos y mantener la estabilidad de los servicios IoT.

* Seguridad Física: Cámara de seguridad Wi-Fi con integración local, gestionada de forma privada para evitar la dependencia de nubes propietarias.

---

# 🖥️ ¿Qué es un homelab?

Un homelab es un entorno de tecnología personal que se construye a nivel doméstico, donde los profesionales o los entusiastas de IT aprendemos y experimentamos sistemas informáticos. Puede ir desde un simple Raspberry Pi o una computadora sin uso hasta a un conjunto de servidores, switches y equipos de red.

# 🚀 ¿Por qué hice un homelab?

Mi objetivo principal fue ganar más control sobre mis dispositivos y herramientas de uso diario. ¿Estaban mis archivos personales seguros en los servicios de nube provistos por terceros?

El cierre de la popular MegaUpload, que coincidió con mi adolescencia y mis primeros años como internauta, sembró una desconfianza temprana al respecto. Pero también contribuyeron eventos más ordinarios, como:

* Los cambios en las tarifas de los servicios de nube.

* La eliminación de archivos por incumplimientos reales o ficticios de los siempre cambiantes ToS (Terms of Service) de las plataformas.

Finalmente, creo también que:

1) prácticamente ninguna plataforma de nube garantiza un nivel de privacidad adecuado para el alojamiento de archivos personales y,

2) un usuario nunca debería depender de una sola opción (ni siquiera autoalojada) para la preservación de los mismos (ver estrategias 3-2-1, por ejemplo).

> Siempre que aquí se habla de "reemplazo", puede hablarse también de "complementariedad". Adoptar una solución no implica abandonar otra, sino reducir la dependencia.

Por otro lado, creo que el autoalojamiento de servicios permite y fuerza al usuario a entender (así como a adpatar) un poco más cómo los mismos funcionan y gestionan su información, lo cual contribuye al ejercicio de un control más auténtico sobre ambos.

En suma, esto permite lograr: más control y conocimiento de nuestros sistemas, más privacidad, menos gastos (aunque esto depende de cuán lejos quiera uno llevar el hobby).



# 🎯 ¿Quién puede beneficiarse de un homelab?

Si bien este homelab nace para satisfacer necesidades y curiosidades personales, distintas partes de su arquitectura pueden aprovecharse en otros escenarios de mayor escala.

**🏠 Uso personal y familiar**
* Control de almacenamientos: Reemplazo de servicios de almacenamiento en la nube (Google Photos/Drive) por soluciones simples como Samba (+ Tailscale para acceso remoto)
* Seguridad doméstica: Gestión de cámaras de seguridad con Frigate, procesando el video localmente sin enviar datos a servidores externos, con mayor seguridad que las aplicaciones propietarias y sin sus límites de pago.
* Higiene digital: Navegación limpia de publicidad y rastreadores mediante el filtrado DNS de Pihole.
* Gestión de contraseñas: Reemplazo de servicios como LastPass por Vaultwarden, una alternativa de código abierto y autoalojada.

**💼 Pequeños Emprendimientos y PyMEs**

Muchas de estas soluciones permiten a pequeñas organizaciones profesionalizar su infraestructura con costos mínimos de licenciamiento:

* Infraestructura de red segura: La combinación de un router dedicado + Tailscale permite conectar sucursales o empleados remotos de forma cifrada sin configuraciones complejas de VPN tradicionales.
* Protección de activos: Implementar Caddy + CrowdSec ofrece una capa de seguridad empresarial (WAF e IPS) para proteger sitios web o herramientas internas contra ataques de fuerza bruta y bots.
* IA privada y productividad: El despliegue de Open WebUI + Ollama permite que una empresa utilice modelos de lenguaje (LLMs) para analizar documentos internos confidenciales sin que esos datos salgan de su infraestructura ni alimenten modelos de terceros.
* Vigilancia: Implementar Frigate permite monitorear cámaras de seguridad localmente, procesando el video en el servidor y almacenando solo los eventos relevantes, lo que reduce los costos, así como la carga de datos en la nube y mejora la privacidad.

---

## 📂 Estructura del repositorio

```
homelab/
├── docker/
│   ├── beszel/             # Monitoreo
│   ├── caddy-crowdsec/     # Caddyfile + compose (proxy inverso + WAF)
│   ├── comfyui/            # Generación de imágenes (local, ROCm6)
│   ├── dockge/             # Gestor web de Docker Compose
│   ├── dozzle/             # Visor de logs de contenedores
│   ├── forgejo/            # Servicio Git
│   ├── frigate/            # NVR + detección de objetos por IA
│   ├── homepage/           # Dashboard de servicios
│   ├── ia-stack/           # Open WebUI, Perplexica, SearXNG, Qdrant, Redis
│   ├── immich/             # Galería de fotos con IA
│   ├── jdownloader-2/      # Gestor de descargas
│   ├── karakeep/           # Marcadores con IA
│   ├── n8n/                # Automatización de flujos
│   ├── ollama/             # Inferencia LLM (local, AMD ROCm)
│   ├── samba/              # Compartición de archivos SMB
│   ├── stremio-stack/      # Comet, Jackett
│   ├── syncthing/          # Sincronización P2P
│   ├── vaultwarden/        # Gestor de contraseñas
│   └── watchtower/         # Actualizaciones automáticas
├── .gitignore
├── README.md
└── README.es.md
```

Cada directorio contiene un `compose.yml` (o `docker-compose.yaml`) con la configuración del servicio. Los secretos se gestionan mediante archivos `.env` excluidos por `.gitignore`.
