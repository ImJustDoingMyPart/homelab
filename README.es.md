> 🌐 **[English](README.md)** · **Español**

# 🏠 Mi homelab

Un server casero para las fotos, los archivos, las películas y las cámaras de casa, armado con lo que había a mano: una PC que estaba sin usar y discos que me regalaron a cambio de unos arreglos.

![Proxmox](https://img.shields.io/badge/Proxmox-VE%209-E57000?logo=proxmox&logoColor=white)
![Debian](https://img.shields.io/badge/Debian-13-A81D33?logo=debian&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)
![Caddy](https://img.shields.io/badge/Caddy-HTTPS-1F88C0?logo=caddy&logoColor=white)
![Restic](https://img.shields.io/badge/Restic-cifrado-00ADD8)

Es un proyecto chico, de una sola persona. Sirve a mi casa y me sirve para aprender administración de sistemas con problemas reales: cosas que se rompen, actualizaciones, backups y accesos para otras personas.

## 🧭 El criterio

El homelab empezó con ganas de probar de todo y llegó a anunciar 19 servicios en este repo. Con el uso, las prioridades quedaron en este orden:

1. 🎯 **Uso real.** Se queda lo que se usa en el día a día.
2. 🧰 **Mantenimiento simple.** Tengo que poder entenderlo y arreglarlo sin dedicarle el fin de semana.
3. 🔒 **Privacidad.** La busco siempre que no complique los dos puntos anteriores.

Por eso conviven cosas autoalojadas con servicios de terceros. Las fotos están en casa, mientras que las contraseñas están en la nube de Bitwarden, el código en GitHub y una carpeta de documentos se sincroniza con Google Drive.

La desconfianza hacia depender de una sola plataforma sigue ahí. Viene de la época en que cerró Megaupload, y se sostiene con los cambios de precios y de condiciones de los servicios en la nube. La respuesta práctica es que ningún dato importante exista en un solo lugar.

## 🖥️ El hardware

| Pieza | Qué hay |
|---|---|
| 🧠 CPU | Intel Core i5-10400F (6 núcleos, 12 hilos) |
| 🧮 RAM | 16 GB. La VM principal usa entre 8 y 12 GB (ballooning) |
| ⚡ Sistema | SSD SATA de 240 GB |
| 💾 Datos | 2 discos de 1 TB y 7200 RPM, montados por separado |
| 🎮 GPU | GeForce GT 1030, instalada y sin uso: su chip no puede codificar video, así que Jellyfin transcodifica por CPU |

La RAM es el recurso que más cuido. Lo pesado o de uso ocasional queda apagado, y Frigate (las cámaras) se enciende solo cuando detecta que la cámara está enchufada y se apaga 15 minutos después de perderla.

## 🗺️ Cómo está armado

```mermaid
graph TD
    Casa["📱 Dispositivos de casa"] --> DNS
    Afuera["🌍 Desde afuera"] -->|"NetBird"| VPN

    subgraph PVE["🖥️ Proxmox VE"]
        DNS["LXC dns<br/>AdGuard Home"]
        VPN["LXC vpn<br/>NetBird"]
        subgraph VM["VM Debian + Docker"]
            Caddy["Caddy<br/>HTTPS"]
            Apps["Servicios"]
            Maestro["Maestro<br/>panel propio"]
            Restic["Restic"]
            Caddy --> Apps
            Caddy --> Maestro
        end
    end

    VPN --> Caddy
    Casa --> Caddy
    Restic -->|"copia local"| PC["💻 Mi PC"]
    Restic -->|"copia externa cifrada"| B2[("☁️ Backblaze B2")]
```

DNS y VPN van en contenedores LXC separados de Docker. Así puedo reiniciar la VM de servicios sin dejar la casa sin DNS ni perder el acceso remoto.

## 📦 Qué corre hoy

| Servicio | Para qué lo uso |
|---|---|
| 📸 [Immich](https://immich.app/) | Fotos de la casa, con búsqueda y álbumes armados según mis carpetas ([sidecar de Salvoxia](https://github.com/Salvoxia/immich-folder-album-creator)) |
| 🗂️ [Samba](https://github.com/crazy-max/docker-samba) | Archivos en red, con un usuario acotado para cada persona |
| 🔄 [Syncthing](https://syncthing.net/) | Notas y carpetas de trabajo sincronizadas entre la PC, el server y el celular |
| 🎬 [Jellyfin](https://jellyfin.org/) | Una biblioteca chica y permanente, curada a mano |
| 🍿 [AIOStreams](https://github.com/Viren070/AIOStreams) | Un único addon de Stremio para todo lo que se ve una vez y no se guarda |
| ⬇️ [JDownloader 2](https://jdownloader.org/) | Descargas. [qBittorrent](https://www.qbittorrent.org/) queda apagado para el caso puntual |
| 📹 [Frigate](https://frigate.video/) | Cámara con detección local y avisos a Telegram |
| 🏋️ Entreno | Una app propia de entrenamiento que guarda los datos en cada dispositivo; el server solo la publica |
| 🛡️ [AdGuard Home](https://adguard.com/adguard-home/overview.html) | DNS y bloqueo de publicidad para toda la red, con consultas cifradas hacia Quad9 |
| 🔑 [NetBird](https://netbird.io/) | Acceso remoto |
| 🌐 [Caddy](https://caddyserver.com/) | Un nombre con HTTPS para cada servicio |
| 🎼 [Maestro](https://github.com/ImJustDoingMyPart/maestro) | Portada, estado, logs, métricas, compose y avisos |

La inferencia de IA local ([Ollama](https://ollama.com/)) vive en mi PC, que tiene una GPU capaz (RX 6700 XT), y se prende a mano cuando la necesito.

## 🎼 Maestro: un panel propio

Para mirar el server tenía Homepage como portada, Dozzle para los logs, Beszel para las métricas y Uptime Kuma para los avisos. Eran cuatro herramientas que se pisaban en parte, y no encontré una que las juntara sin perder funciones o sin resultar demasiado para un server de este tamaño (Grafana con Prometheus y Loki, Netdata, Zabbix).

Así nació [**Maestro**](https://github.com/ImJustDoingMyPart/maestro), escrito en Go, con interfaz en Svelte y base SQLite. Reemplazó a esas cuatro y sumó la edición de los `compose.yml` desde el navegador. Un programa propio también es mantenimiento propio, y lo acepté por tres motivos:

- 🔍 **Se entiende.** Está hecho a la medida de este server, para una sola persona, sin roles ni clusters.
- 🪄 **Pide poca configuración.** Descubre solo los contenedores, las unidades de systemd y las máquinas de Proxmox.
- 📚 **Es una excusa para aprender.** Quería conocer Go con un problema que tenía de verdad.

El diseño separa un **hub** (web, login e historial), sin acceso al socket de Docker, de un **agent** por máquina que lee los datos y ejecuta las acciones. Esa separación reduce la superficie expuesta sin eliminar el riesgo, porque un agent capaz de editar y levantar stacks equivale a root.

## 🪓 Lo que di de baja, y por qué

Sacar cosas fue una parte grande del trabajo.

| Antes | Hoy | Motivo |
|---|---|---|
| Homepage, Dozzle, Beszel, Uptime Kuma | 🎼 Maestro | Un solo lugar para mirar y operar el server |
| Dockge | 🎼 Maestro | Salió antes que el resto; hoy los stacks se editan desde el panel |
| Pi-hole + Unbound | AdGuard Home | Hoy las consultas salen cifradas. A cambio, las ve un proveedor (Quad9) |
| Tailscale | NetBird | Las políticas por grupo dejan a cada persona llegar solo a lo que necesita |
| CrowdSec | Nada | Sin puertos abiertos, el tráfico que veía era el de mi propia red, que estaba en la lista blanca. No tenía qué detectar y se rompía seguido |
| Vaultwarden | Bitwarden en la nube | Con dos bóvedas dudaba dónde estaba cada contraseña, y levantar el server podía requerir claves guardadas en él |
| Forgejo | GitHub | Casi no lo usaba |
| Watchtower | Script de actualización propio | Necesitaba orden entre máquinas, verificación posterior y un reporte confiable |
| Radarr, Sonarr, Prowlarr, Comet y compañía | AIOStreams + Jellyfin a mano | Descargo poco y muy puntual. Un addon cubre el consumo sin toda la cadena |
| Open WebUI, Qdrant, Perplexica, SearXNG, n8n, Karakeep | Nada | No formaban parte de mi uso diario, aunque experimenté bastante con ellos (ver abajo) |

Esa etapa de experimentos me mostró lo que puede hacer la IA local y, sobre todo, sus límites en equipos que no están dedicados a eso o que se armaron para otro uso.

> [!NOTE]
> El caso de CrowdSec depende de este perímetro. Si algún día publico un servicio en internet, vuelve a tener sentido.

## 🛠️ Cómo se mantiene

### 🔄 Actualizaciones

Un [script propio](docker/scripts/auto-update.sh) corre los domingos y actualiza en orden el DNS, la VM, los contenedores, Proxmox y, al final, la VPN.

- Antes de tocar el DNS o la VPN toma un snapshot del LXC. Si después el servicio no responde, vuelve atrás solo.
- En Docker anota las imágenes anteriores, revisa que lo que estaba corriendo siga en pie y, ante un error, deja en el reporte los datos para volver a mano.
- La VPN se actualiza solo si lo anterior salió bien, porque es la puerta de entrada remota.
- Immich queda afuera y lo actualizo a mano, después de leer las notas de cada versión.
- El resultado llega por Telegram.

### 💾 Backups 3-2-1

[Restic](https://restic.net/) corre cada tres días y manda copias cifradas a Backblaze B2 y a mi PC. Antes genera un dump de la base de Immich, y después de cada copia verifica una muestra de los datos. Guarda 7 copias diarias, 4 semanales y 6 mensuales. Los instaladores del segundo disco quedan fuera del backup.

Para la copia externa elegí Backblaze B2 después de investigar qué servicios me convenían. Para mis necesidades, resultó tremendamente barato.

### 🔐 Red y acceso

- No hay puertos abiertos en el router. Desde afuera se entra por NetBird.
- El acceso remoto va por grupos: mi familia llega a los servicios web y a su carpeta; las personas invitadas, solo a una carpeta compartida de solo lectura.
- Caddy usa un certificado wildcard de Let's Encrypt con desafío DNS, y el DNS interno apunta el dominio a la IP local.
- Los secretos viven en archivos fuera de Git. El repo lleva los `.env.example` con las claves vacías.

## 🤖 Cómo uso la IA

Buena parte de este homelab se administra con agentes de IA, hoy sobre todo [Claude Code](https://claude.com/claude-code) (antes también usé Gemini). La IA investiga, diagnostica, propone, ejecuta cambios y documenta, y también escribió buena parte del código de los scripts y de Maestro. Las prioridades, el alcance y la decisión final son míos.

Trabaja con reglas escritas:

| Regla | En la práctica |
|---|---|
| 🔎 La máquina manda | Qué corre y en qué versión se consulta en el server antes de suponerlo |
| 📖 Documentación oficial | Una opción de configuración sale de la doc de la versión instalada. Si no está documentada, no se escribe |
| ✅ Validar antes de dar por hecho | `docker compose config`, `caddy validate` o el chequeo que exista |
| 🧾 Todo cambio queda registrado | La configuración vive en un repo Git privado |
| 🙋 Permisos acotados | Lo que pide contraseña de `sudo` lo corro yo, y los cambios en las políticas de la VPN necesitan mi aprobación |
| 📝 El porqué se escribe | Decisiones, trampas y descartes van a mis notas en Obsidian, que sirven de contexto a la próxima sesión |

Delegar tiene sus riesgos. Un agente puede afirmar con seguridad algo que no verificó, y un script puede reportar éxito sobre una operación que falló (me pasó con las actualizaciones del sistema). Por eso el orquestador decide cada resultado según el código de salida y verifica el estado después. También discuto las propuestas: varias partes del diseño, como separar Maestro en dos piezas, se terminaron de definir a partir de mis preguntas.

Este README se redactó con Claude Code a partir del estado del server, el historial de la configuración y mis notas.

## 📂 El repo

```
docker/
├── aiostreams/      🍿 addon de Stremio
├── caddy/           🌐 reverse proxy y certificados
├── entreno/         🏋️ publicación de la app de entrenamiento
├── frigate/         📹 cámara y vigilante de encendido
├── immich/          📸 fotos
├── jdownloader-2/   ⬇️ descargas
├── jellyfin/        🎬 biblioteca
├── maestro/         🎼 panel (el código está en su propio repo)
├── qbittorrent/     🧲 torrents, apagado por defecto
├── samba/           🗂️ archivos en red
├── syncthing/       🔄 sincronización
└── scripts/         🛠️ actualización, backups, avisos y arranque
```

Es una copia saneada de la configuración privada que corre en casa: el dominio y los nombres de terceros están reemplazados, y los secretos no están. Sirve como referencia. Las rutas, las IPs y los scripts asumen mi red, así que conviene adaptar las partes que te interesen antes de levantar nada.
