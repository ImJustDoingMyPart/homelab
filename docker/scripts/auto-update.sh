#!/usr/bin/env bash
# ============================================================
# auto-update.sh — Orquestador de actualizaciones de infraestructura
# Ejecuta: LXC DNS (AdGuard) → VM Debian (OS) → Docker → Proxmox (OS) → Limpieza
#          → LXC VPN (NetBird, último y condicional) → aviso de cambios sin commitear
# Repo: https://github.com/ImJustDoingMyPart/server-config (privado)
# ============================================================
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/update.env"

# El script NO usa `set -u`, así que una variable faltante en update.env se
# expandiría a vacío y armaría comandos silenciosamente mal (`pct snapshot ""`).
# Estas guardas la convierten en un error visible al arrancar.
for _v in PROXMOX_HOST DNS_HOST DNS_IP DNS_VMID VPN_VMID DOCKER_DIR; do
    if [ -z "${!_v:-}" ]; then
        echo "FATAL: falta ${_v} en ${SCRIPT_DIR}/update.env" >&2
        exit 2
    fi
done
unset _v

# --- Globals ---
DRY_RUN=false
REPORT=""
ERRORS=0
START_TIME=$(date +%s)
# ServerAlive: una conexión muerta (red caída, host reiniciado) corta a los
# ~2 min en vez de colgar la corrida hasta el TimeoutStartSec=2h de la unidad,
# que la mata sin reporte. No corta comandos lentos: el keepalive lo contesta
# sshd, aunque el comando remoto no escriba nada. Ver ssh_config(5).
SSH_OPTS="-o ConnectTimeout=10 -o BatchMode=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=4"

# Hay DOS salidas y no una sola, a proposito:
#   · REPORT  → el informe largo en Markdown, que queda en
#     ~/docker/backups/last-update-report.md para cuando haga falta el detalle.
#   · SUM/TODO/VER → el resumen que va a Telegram: una linea por frente, en
#     castellano, mas lo que quedo pendiente de mano humana. Telegram no entiende
#     Markdown (los # y ** se ven literales), asi que el resumen se arma en HTML.
SUM_LINES=()    # una linea por fase: como quedo cada cosa
TODO_LINES=()   # lo que necesita al admin: reboots, revisiones
VER_LINES=()    # "servicio: version vieja → nueva"
FREED_KIB=0     # espacio recuperado por la limpieza, sumado

# Kernel nuevo esperando: lo detectan las fases 2 y 4, y lo resuelve
# schedule_reboot() al final (ver el bloque REINICIO PROGRAMADO).
REBOOT_VM=false
REBOOT_PVE=false

# apt sin prompts. Va EXPORTADA y no como prefijo `sudo DEBIAN_FRONTEND=... apt-get`:
# sudo rechaza las variables puestas en la línea de comandos salvo que el sudoers
# lo habilite, y esa fue la razón de que la Fase 2 no actualizara nada entre el
# 2026-07-05 y el 2026-07-26 ("sorry, you are not allowed to set the following
# environment variables"). El sudoers la deja pasar con env_keep (ver setup.sh).
export DEBIAN_FRONTEND=noninteractive

# Conffiles: si un paquete trae una versión nueva de un archivo de config que
# fue modificado a mano, dpkg PREGUNTA, y sin terminal aborta el configure a
# mitad (en Proxmox, con el hipervisor a medio actualizar). confdef toma la
# acción por defecto cuando el paquete la define; si no, confold conserva la
# config local. Ver dpkg(1), --force-confdef / --force-confold. El .dpkg-dist
# con la versión nueva queda al lado para mirarlo a mano.
# Estas opciones son parte de la línea exacta que permite el sudoers de setup.sh:
# si se cambian acá, cambiarlas allá.
APT_CONFFILE_OPTS="-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

# --- Parse arguments ---
for arg in "$@"; do
    case $arg in
        --dry-run) DRY_RUN=true ;;
        --help)
            echo "Uso: $0 [--dry-run]"
            echo "  --dry-run  Simula todo sin ejecutar cambios"
            exit 0
            ;;
    esac
done

# ============================================================
# LOGGING
# ============================================================
log_info()  { echo "$(date '+%F %T') [INFO]  $1"; }
log_ok()    { echo "$(date '+%F %T') [ OK ]  $1"; }
log_warn()  { echo "$(date '+%F %T') [WARN]  $1"; }
log_error() { echo "$(date '+%F %T') [FAIL]  $1"; }
report_add() { REPORT+="$1"$'\n'; }
sum_add()    { SUM_LINES+=("$1"); }
todo_add()   { TODO_LINES+=("$1"); }

# Texto de afuera (nombres, versiones, mensajes de error) -> seguro para el
# parse_mode=HTML de Telegram.
tg_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# Fecha en castellano sin depender del locale: el service corre sin LANG y
# `date` contestaria en ingles.
DIAS_ES=(domingo lunes martes miércoles jueves viernes sábado)
MESES_ES=(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)
fecha_amena() {
    printf '%s %s de %s, %s' \
        "${DIAS_ES[$(date +%w)]}" "$(date +%-d)" "${MESES_ES[$(( $(date +%-m) - 1 ))]}" "$(date +%H:%M)"
}

# Wrapper para dry-run
run() {
    if $DRY_RUN; then
        log_info "[DRY-RUN] $*"
        return 0
    fi
    "$@"
}

# Helper: comprobar si un valor está en un array
in_array() {
    local needle="$1"; shift
    for item in "$@"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

# Versiones previas de lo que no es Docker, para que el resumen muestre el salto
# ("v0.107.79 → v0.107.80") y no solo "actualizado".
AGH_PRE=""
NB_PRE=""

# Lo pone la Fase 0 si `pct snapshot` del LXC de DNS salió bien. Sin él, la
# Fase 1 no toca nada: su rollback depende de ese snapshot.
DNS_SNAP_OK=false

# "AdGuard Home, version v0.107.79" -> "v0.107.79"
agh_version_of() { grep -oE 'v[0-9]+(\.[0-9]+)+' <<< "$1" | head -1; }
agh_version_now() {
    agh_version_of "$(ssh $SSH_OPTS "$DNS_HOST" '/opt/AdGuardHome/AdGuardHome --version 2>/dev/null' | head -1)"
}

# "a" si no cambió, "a → b" si cambió; siempre en <code>.
ver_jump() {
    local antes="${1:-?}" ahora="${2:-?}"
    if [ "$antes" = "$ahora" ]; then
        printf '<code>%s</code>' "$antes"
    else
        printf '<code>%s</code> → <code>%s</code>' "$antes" "$ahora"
    fi
}

# Un tarball que "existe" no alcanza: `tar czf -` de una ruta inexistente igual
# escribe ~45 bytes de gzip vacío, y así estuvo el de NetBird desde que se creó
# (el tar corría en Proxmox en vez de adentro del LXC). Lo que prueba que sirve
# es que liste al menos una entrada.
tarball_ok() {
    [ -s "$1" ] && tar tzf "$1" 2>/dev/null | grep -q .
}

# ------------------------------------------------------------
# PAQUETES RETENIDOS
# ------------------------------------------------------------
# Lo que dist-upgrade haría y el upgrade de recién no hizo. En Debian 13 cada
# kernel es un paquete NUEVO (linux-image-6.12.107+deb13-amd64): un `apt-get
# upgrade` a secas retiene el metapaquete linux-image-amd64 para siempre, y así
# la VM se quedó en 6.12.94 con el reporte diciendo "Kernel al día" (comparaba
# el corriendo contra el instalado, nunca contra el disponible). Por eso los
# upgrades van con --with-new-pkgs, y esto queda de control: si algo sigue
# pendiente es porque apt necesita BORRAR paquetes, y eso se decide a mano.
#
# `apt-get -s` no necesita root. $1 = cómo se llama el host en el reporte; el
# resto, el comando que corre la simulación en ese host.
report_held() {
    local label="$1" held; shift
    held=$("$@" 2>/dev/null | awk '/^Inst/ {print $2}')
    [ -z "$held" ] && return 0

    if $DRY_RUN; then
        report_add "- 🧪 \`$label\`: pendientes que se actualizarían: $(printf '%s' "$held" | tr '\n' ' ')"
        return 0
    fi
    log_warn "$label: paquetes retenidos: $(printf '%s' "$held" | tr '\n' ' ')"
    report_add "- ⚠️ \`$label\`: **retenidos** (apt pide borrar algo para instalarlos): \`$(printf '%s' "$held" | tr '\n' ' ')\`"
    todo_add "⚠️ <b>${label}</b>: paquetes retenidos (requieren remover otros) → <code>apt-get -s dist-upgrade</code>"
}

# ============================================================
# IMÁGENES: qué versión había antes y cómo volver a ella
# ============================================================
# No guardamos la imagen vieja en disco (no hay margen: ~29 GB libres y 48 GB de
# imágenes). Guardamos su *digest*, que es inmutable y el registry conserva:
# con el digest se recupera la imagen exacta cuando haga falta, gratis.
declare -A IMG_STACK IMG_PREV_VER IMG_PREV_DIGEST
RUNNING_BEFORE=""
ROLLBACK_FILE=""

# Refs de imagen de un stack, incluyendo los servicios con profile (Frigate, IA).
stack_images() {
    docker compose -f "$1" --profile manual config --images 2>/dev/null ||
        docker compose -f "$1" config --images 2>/dev/null
}

# Versión legible: la etiqueta OCI si la imagen la trae, si no el id corto.
image_version() {
    local v
    v=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' "$1" 2>/dev/null)
    if [ -z "$v" ] || [ "$v" = "<no value>" ]; then
        v=$(docker image inspect -f '{{.Id}}' "$1" 2>/dev/null | cut -c8-19)
    fi
    echo "$v"
}

# Digest inmutable (repo@sha256:...). Vacío si la imagen se construyó local.
image_digest() {
    docker image inspect -f '{{if .RepoDigests}}{{index .RepoDigests 0}}{{end}}' "$1" 2>/dev/null
}

# Foto del estado ANTES de tocar nada.
snapshot_images() {
    local compose_file stack_name ref
    for compose_file in "${DOCKER_DIR}"/*/compose.yml; do
        stack_name=$(basename "$(dirname "$compose_file")")
        [[ "$stack_name" == "scripts" || "$stack_name" == "backups" ]] && continue
        while read -r ref; do
            [ -z "$ref" ] && continue
            IMG_STACK["$ref"]="$stack_name"
            IMG_PREV_VER["$ref"]=$(image_version "$ref")
            IMG_PREV_DIGEST["$ref"]=$(image_digest "$ref")
        done < <(stack_images "$compose_file")
    done

    ROLLBACK_FILE="${DOCKER_DIR}/backups/rollback-last.md"

    # En dry-run NO se escribe: el archivo guarda los digests previos al último update
    # REAL, y pisarlo con el estado de hoy dejaría sin rollback a ese update.
    if $DRY_RUN; then
        log_info "[DRY-RUN] No se toca $ROLLBACK_FILE (conserva el del último update real)"
        return 0
    fi

    mkdir -p "${DOCKER_DIR}/backups"
    {
        echo "# Imágenes ANTES del update del $(date '+%F %T')"
        echo
        echo "Para volver un servicio a la versión previa:"
        echo
        echo '    docker pull <digest>'
        echo '    docker tag  <digest> <ref>'
        echo '    docker compose -f ~/docker/<stack>/compose.yml up -d'
        echo
        echo "Las que dicen *(imagen local)* se construyen con Dockerfile: se vuelven con"
        echo "\`docker compose build\` desde el commit anterior del repo."
        echo
        local ref
        for ref in "${!IMG_STACK[@]}"; do
            printf '%-16s %-48s %s\n' \
                "${IMG_STACK[$ref]}" "$ref" "${IMG_PREV_DIGEST[$ref]:-*(imagen local)*}"
        done | sort
    } > "$ROLLBACK_FILE"
    log_ok "Estado previo de las imágenes guardado en $ROLLBACK_FILE"
}

# Qué cambió realmente, para que el reporte diga a dónde te movió.
report_image_changes() {
    local ref nueva cambios=0
    report_add ""
    report_add "### Versiones"
    for ref in "${!IMG_STACK[@]}"; do
        nueva=$(image_version "$ref")
        [ -z "$nueva" ] && continue
        if [ "${IMG_PREV_VER[$ref]}" != "$nueva" ]; then
            report_add "- \`${IMG_STACK[$ref]}\` — ${ref##*/}: ${IMG_PREV_VER[$ref]:-(nueva)} → ${nueva}"
            # Para el resumen de Telegram: sin el stack ni el registry, solo
            # "nombre: de donde → a donde".
            VER_LINES+=("${ref##*/}: ${IMG_PREV_VER[$ref]:-(nueva)} → ${nueva}")
            cambios=$((cambios + 1))
        fi
    done
    [ $cambios -eq 0 ] && report_add "- Sin cambios de versión."
    report_add "- Rollback: \`~/docker/backups/rollback-last.md\`"
}

# ¿Sobrevivieron los contenedores al update?
#
# Solo miramos los que ESTABAN CORRIENDO antes: así no damos por rotos a los que
# están apagados a propósito (Frigate cuando la cámara no está, los stacks manuales).
# El health check viejo solo veía "unhealthy", que únicamente existe si la imagen
# define un HEALTHCHECK: un contenedor en crash loop o muerto pasaba desapercibido.
verify_containers() {
    if $DRY_RUN; then
        log_info "[DRY-RUN] Se verificaría que los contenedores sigan sanos"
        return 0
    fi

    log_info "Esperando 60s a que los contenedores terminen de arrancar..."
    sleep 60

    local nombre estado salud code
    local -a rotos=() avisos=()
    local -A rc_antes

    # Un contenedor en crash loop pasa la mayor parte del tiempo en estado "running":
    # el estado "restarting" es un parpadeo entre reinicio y reinicio, así que mirar
    # el estado puntual NO lo detecta. La señal fiable es el RestartCount SUBIENDO.
    # Lo medimos dos veces con 20s de por medio.
    while read -r nombre; do
        [ -z "$nombre" ] && continue
        rc_antes["$nombre"]=$(docker inspect -f '{{.RestartCount}}' "$nombre" 2>/dev/null || echo 0)
    done <<< "$RUNNING_BEFORE"
    sleep 20

    while read -r nombre; do
        [ -z "$nombre" ] && continue
        estado=$(docker inspect -f '{{.State.Status}}' "$nombre" 2>/dev/null)
        if [ -z "$estado" ]; then
            rotos+=("$nombre (desapareció)")
            continue
        fi
        salud=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$nombre" 2>/dev/null)
        code=$(docker inspect -f '{{.State.ExitCode}}' "$nombre" 2>/dev/null)

        local rc_ahora
        rc_ahora=$(docker inspect -f '{{.RestartCount}}' "$nombre" 2>/dev/null || echo 0)
        if [ "${rc_ahora:-0}" -gt "${rc_antes[$nombre]:-0}" ]; then
            rotos+=("$nombre (crash loop, reinició $((rc_ahora - ${rc_antes[$nombre]:-0}))x en 20s)")
            continue
        fi

        case "$estado" in
            running)
                [ "$salud" = "unhealthy" ] && rotos+=("$nombre (unhealthy)")
                ;;
            restarting)
                rotos+=("$nombre (crash loop)")
                ;;
            exited|dead)
                if [ "${code:-1}" -eq 0 ]; then
                    avisos+=("$nombre")
                else
                    rotos+=("$nombre (murió, exit=$code)")
                fi
                ;;
        esac
    done <<< "$RUNNING_BEFORE"

    if [ ${#rotos[@]} -gt 0 ]; then
        log_error "Contenedores rotos tras actualizar: ${rotos[*]}"
        report_add "- ❌ **Rotos tras actualizar:** ${rotos[*]}"
        report_add "  Volver atrás: \`~/docker/backups/rollback-last.md\`"
        todo_add "❌ <b>Contenedores</b> caídos tras el update: <code>${rotos[*]}</code> · rollback por digest: <code>~/docker/backups/rollback-last.md</code>"
        ERRORS=$((ERRORS + ${#rotos[@]}))
    else
        log_ok "Todos los contenedores que estaban corriendo siguen sanos"
        report_add "- ✅ Todos los contenedores que estaban corriendo siguen sanos."
    fi

    if [ ${#avisos[@]} -gt 0 ]; then
        # Apagado limpio (exit 0): no es un error. P.ej. el vigilante apagó Frigate.
        report_add "- ⚠️ Apagados limpiamente (no es error): ${avisos[*]}"
    fi
}

# ============================================================
# FASE 0: Pre-vuelo
# ============================================================
phase0_preflight() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 0: Pre-vuelo"
    log_info "═══════════════════════════════════════"

    # Exclusión con el backup: los dos toman el mismo lock y el segundo ESPERA.
    # Antes era `Conflicts=restic-backup.service` en la unidad, que hace lo
    # contrario de lo que parece: arrancar una unidad DETIENE a la otra
    # (systemd.unit(5)), así que el update mataba al backup en curso antes de
    # llegar a esta guarda. Con Persistent=true en los dos timers, después de un
    # reinicio pueden dispararse juntos.
    #
    # El archivo lo puede crear cualquiera de los dos (root o anon): si es de
    # root, anon no lo abre para escribir y cae al `<` — flock(2) no necesita
    # escritura. Vive en backups/, que está en .gitignore y no es /run/lock (ahí
    # fs.protected_regular no deja a uno abrir el archivo creado por el otro).
    local lock_file="${DOCKER_DIR}/backups/.mantenimiento.lock"
    mkdir -p "${DOCKER_DIR}/backups"
    exec 9>>"$lock_file" 2>/dev/null || exec 9<"$lock_file"
    if ! flock -n 9; then
        log_info "Hay un backup en curso: espero hasta 60 min a que termine..."
        if ! flock -w 3600 9; then
            log_error "El backup sigue en curso tras 60 min. Abortando."
            report_add "## ❌ ABORTADO: el backup no terminó en 60 min"
            sum_add "⏸️ <b>Abortado</b> — lock de mantenimiento tomado por restic durante 60 min; no se tocó nada"
            todo_add "🔁 Relanzar cuando termine el backup: <code>sudo systemctl start auto-update.service</code>"
            ERRORS=$((ERRORS + 1))
            send_report
            exit 1
        fi
    fi
    log_ok "Lock de mantenimiento tomado (no hay backup en curso)"

    # Verificar conectividad SSH
    for host in "$PROXMOX_HOST" "$DNS_HOST"; do
        if ! ssh $SSH_OPTS "$host" 'true' 2>/dev/null; then
            log_error "No se puede conectar a $host. Abortando."
            report_add "## ❌ ABORTADO: Sin conectividad SSH a $host"
            sum_add "🚫 <b>Abortado</b> — sin SSH a <code>${host}</code>; no se tocó nada"
            todo_add "🔌 <code>${host}</code> no responde por SSH (BatchMode, timeout 10 s)"
            ERRORS=$((ERRORS + 1))
            send_report
            exit 1
        fi
    done
    log_ok "Conectividad SSH verificada (proxmox + pihole-lxc)"

    # Registrar versiones pre-update
    report_add "## Versiones Pre-Update"
    local agh_ver
    agh_ver=$(ssh $SSH_OPTS "$DNS_HOST" '/opt/AdGuardHome/AdGuardHome --version 2>/dev/null' | head -1)
    [ -z "$agh_ver" ] && agh_ver="desconocido"
    # NetBird va por `pct exec`: la VM no tiene llave SSH en el LXC 103, a propósito.
    local netbird_ver
    netbird_ver=$(ssh $SSH_OPTS "$PROXMOX_HOST" "pct exec ${VPN_VMID} -- netbird version 2>/dev/null" | head -1 || true)
    [ -z "$netbird_ver" ] && netbird_ver="desconocido"
    local debian_kernel
    debian_kernel=$(uname -r)
    report_add "- AdGuard Home: ${agh_ver}"
    report_add "- NetBird: ${netbird_ver}"
    AGH_PRE=$(agh_version_of "$agh_ver")
    NB_PRE="$netbird_ver"
    report_add "- Kernel VM: ${debian_kernel}"
    report_add ""

    # Snapshot de la LXC
    log_info "Creando snapshot de LXC ${DNS_VMID}..."
    # Borrar snapshot previo si existe (por si quedó de una ejecución fallida)
    run ssh $SSH_OPTS "$PROXMOX_HOST" "pct delsnapshot ${DNS_VMID} pre-update 2>/dev/null || true"
    # Sin snapshot no hay a qué volver si el DNS no resuelve después del update:
    # la Fase 1 se saltea entera, mismo criterio que la Fase 6 con la VPN.
    if run ssh $SSH_OPTS "$PROXMOX_HOST" "pct snapshot ${DNS_VMID} pre-update --description 'Auto-update $(date +%F_%T)'"; then
        DNS_SNAP_OK=true
        log_ok "Snapshot LXC creado"
    else
        log_error "No se pudo crear el snapshot del LXC ${DNS_VMID}: el DNS no se actualiza sin red de seguridad"
    fi

    # Backup de configs de LXC para cobertura offsite de Restic.
    # AdGuard Home tiene TODA su config en un solo YAML, así que esto pasó de
    # cuatro rutas (/etc/pihole, /etc/unbound, /etc/dnsmasq.d, /var/lib/tailscale)
    # a un archivo. El estado de NetBird (/var/lib/netbird, en el LXC 103) se
    # respalda en su propia fase, que es la única que lo toca.
    log_info "Respaldando config del LXC de DNS para Restic..."
    mkdir -p "${DOCKER_DIR}/backups"
    if ! $DRY_RUN; then
        ssh $SSH_OPTS "$DNS_HOST" \
            'tar czf - /opt/AdGuardHome/AdGuardHome.yaml 2>/dev/null' \
            > "${DOCKER_DIR}/backups/lxc-dns-config.tar.gz" || {
                log_warn "No se pudo respaldar la config de AdGuard Home"
                ERRORS=$((ERRORS + 1))
            }
        # Un tarball vacío significa que el backup no sirve: avisar.
        if ! tarball_ok "${DOCKER_DIR}/backups/lxc-dns-config.tar.gz"; then
            log_warn "El tarball de config del LXC quedó vacío"
            report_add "- ⚠️ El backup de \`AdGuardHome.yaml\` quedó vacío — revisar"
            ERRORS=$((ERRORS + 1))
        fi
    fi
    log_ok "Config del LXC de DNS respaldada en ~/docker/backups/"
}

# ============================================================
# FASE 1: LXC de DNS (AdGuard Home) — el DNS va primero
# ============================================================
phase1_lxc() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 1: LXC de DNS (AdGuard Home)"
    log_info "═══════════════════════════════════════"

    report_add "## LXC de DNS (AdGuard Home)"

    if ! $DNS_SNAP_OK; then
        report_add "- ❌ \`pct snapshot ${DNS_VMID}\` falló → **no se actualizó** (a propósito: el rollback depende de ese snapshot)"
        sum_add "🛡️ <b>LXC ${DNS_VMID} · AdGuard Home</b> — ❌ falló <code>pct snapshot</code>; no se actualizó"
        todo_add "❌ <b>DNS</b>: sin snapshot no se actualizó → <code>ssh proxmox 'pct snapshot ${DNS_VMID} prueba'</code> para ver el error"
        ERRORS=$((ERRORS + 1))
        return
    fi

    # Estado real de cada actualización (para reporte fiable, no hardcodeado)
    local apt_line agh_line

    # Actualización del OS. Ya no hay Unbound: AdGuard Home no viene de apt, se
    # actualiza con su propio flag más abajo.
    log_info "Actualizando OS de LXC (apt)..."
    if run ssh $SSH_OPTS "$DNS_HOST" "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get upgrade --with-new-pkgs -y -qq ${APT_CONFFILE_OPTS}"; then
        apt_line="- ✅ OS actualizado (apt)"
    else
        apt_line="- ⚠️ OS (apt): falló o con advertencias"
        log_warn "apt upgrade en LXC falló o con advertencias"
        ERRORS=$((ERRORS + 1))
    fi

    # AdGuard Home. El helper de community-scripts NO lo actualiza (su
    # update_script sale con error a propósito), así que se usa el flag propio del
    # binario: "Update the current binary and restart the service in case it's
    # installed" — o sea que el reinicio del servicio lo hace él.
    # Verificado el 2026-07-29: si ya está al día imprime "no updates available"
    # y sale con 0, así que esto NO produce un falso fallo cada semana.
    log_info "Actualizando AdGuard Home..."
    if run ssh $SSH_OPTS "$DNS_HOST" 'cd /opt/AdGuardHome && ./AdGuardHome --update'; then
        agh_line="- ✅ AdGuard Home al día"
    else
        agh_line="- ❌ AdGuard Home: \`--update\` FALLÓ"
        log_error "AdGuardHome --update falló"
        ERRORS=$((ERRORS + 1))
    fi

    # Health check DNS
    local dns_txt="resolución sin verificar (dry-run)"
    log_info "Verificando resolución DNS..."
    if ! $DRY_RUN; then
        local dns_ok=false
        # Intentar 3 veces con pausa
        for i in 1 2 3; do
            if dig @"${DNS_IP}" google.com +short +timeout=5 +tries=1 >/dev/null 2>&1; then
                dns_ok=true
                break
            fi
            log_warn "DNS check intento $i/3 falló, esperando 10s..."
            sleep 10
        done

        if ! $dns_ok; then
            log_error "DNS health check FALLÓ tras 3 intentos. Ejecutando rollback..."
            ssh $SSH_OPTS "$PROXMOX_HOST" "pct rollback ${DNS_VMID} pre-update --start 1" || {
                # Si rollback falla con --start, intentar rollback + start manual
                ssh $SSH_OPTS "$PROXMOX_HOST" "pct rollback ${DNS_VMID} pre-update" || true
                ssh $SSH_OPTS "$PROXMOX_HOST" "pct start ${DNS_VMID}" 2>/dev/null || true
            }
            # Esperar a que arranque y re-verificar
            sleep 15
            if dig @"${DNS_IP}" google.com +short +timeout=5 >/dev/null 2>&1; then
                log_ok "LXC restaurada y DNS funcionando tras rollback"
            else
                log_error "DNS sigue fallando tras rollback. INTERVENCIÓN MANUAL REQUERIDA."
            fi
            report_add "- ❌ **DNS FALLÓ post-update. Rollback ejecutado.**"
            sum_add "🛡️ <b>LXC ${DNS_VMID} · AdGuard Home</b> — ❌ no resolvía tras el update · rollback a <code>pre-update</code>"
            todo_add "❌ <b>DNS</b>: restaurado del snapshot, sin el update. Revisar a mano antes del próximo domingo."
            ERRORS=$((ERRORS + 1))
            # Continuar con el resto del script (la VM y Docker no dependen
            # críticamente del resolver para funcionar).
            return
        fi

        # Segundo chequeo: el split-brain. Se agregó el 2026-07-29 porque durante la
        # migración a AdGuard los rewrites quedaron inertes DOS veces sin dar ningún
        # error: `dig` devolvía el 127.0.0.1 público de DuckDNS, que parece una
        # respuesta correcta. Resolver google.com no prueba que los rewrites vivan.
        #
        # Esto NO dispara rollback: el rollback queda reservado para "el DNS está
        # muerto", que es la falla catastrófica. Un rewrite roto rompe los servicios
        # internos pero deja la casa navegando, así que se reporta fuerte y se
        # decide a mano.
        local rewrite_ip
        rewrite_ip=$(dig @"${DNS_IP}" jellyfin.example.duckdns.org +short +timeout=5 2>/dev/null | head -1)
        if [ "$rewrite_ip" = "192.168.0.11" ]; then
            log_ok "Split-brain OK (jellyfin.* → 192.168.0.11)"
            dns_txt="resuelve · rewrites OK"
        else
            log_error "Split-brain ROTO: jellyfin.* devolvió '${rewrite_ip:-vacío}' en vez de 192.168.0.11"
            report_add "- ❌ **Split-brain roto**: \`jellyfin.example.duckdns.org\` → \`${rewrite_ip:-vacío}\` (esperado \`192.168.0.11\`). Revisar \`filtering.rewrites\` en \`AdGuardHome.yaml\`: cada entrada necesita \`enabled: true\`."
            todo_add "❌ <b>Split-brain</b>: <code>jellyfin.example.duckdns.org</code> → <code>${rewrite_ip:-vacío}</code> (esperado <code>192.168.0.11</code>). Revisar <code>filtering.rewrites</code>: cada entrada necesita <code>enabled: true</code>."
            dns_txt="resuelve · ❌ rewrites"
            ERRORS=$((ERRORS + 1))
        fi
    fi

    log_ok "DNS funcionando correctamente"
    report_add "$apt_line"
    report_add "$agh_line"
    # La línea dice lo que se verificó: si los rewrites fallaron, el ❌ ya está
    # arriba y esto no puede decir "verificado" a secas.
    case "$dns_txt" in
        *❌*)       report_add "- ⚠️ DNS resuelve tras la actualización, pero con los rewrites rotos (ver arriba)" ;;
        *dry-run*) report_add "- 🧪 DNS sin verificar (dry-run)" ;;
        *)         report_add "- ✅ DNS verificado tras la actualización (resuelve + rewrites)" ;;
    esac
    report_held "LXC DNS" ssh $SSH_OPTS "$DNS_HOST" 'apt-get -s dist-upgrade'

    # Una linea: version de AdGuard (con el salto si hubo), estado de apt y del
    # resolver. El detalle queda en el informe.
    local dns_upd="apt OK"
    case "$apt_line" in *❌*|*⚠️*) dns_upd="⚠️ apt con errores" ;; esac
    case "$agh_line" in *❌*) dns_upd+=" · ❌ --update falló" ;; esac
    sum_add "🛡️ <b>LXC ${DNS_VMID} · AdGuard Home</b> $(ver_jump "$AGH_PRE" "$($DRY_RUN && echo "$AGH_PRE" || agh_version_now)") — ${dns_upd} · ${dns_txt}"

    # Limpiar snapshot exitoso
    log_info "Limpiando snapshot de LXC..."
    run ssh $SSH_OPTS "$PROXMOX_HOST" "pct delsnapshot ${DNS_VMID} pre-update" || true
    log_ok "Snapshot eliminado"
}

# ============================================================
# FASE 2: VM Debian (OS)
# ============================================================
phase2_debian() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 2: VM Debian (OS)"
    log_info "═══════════════════════════════════════"

    report_add "## VM Debian"

    log_info "Actualizando paquetes del sistema..."
    local apt_ok=true
    run sudo apt-get update -qq || apt_ok=false
    # --with-new-pkgs: sin esto el kernel no se actualiza nunca (ver report_held).
    # Instala paquetes nuevos pero nunca borra; lo que necesite borrar queda
    # retenido y se reporta. El sudoers `upgrade*` ya lo cubre.
    # Sin comillas a propósito: APT_CONFFILE_OPTS son cuatro argumentos.
    # shellcheck disable=SC2086
    run sudo apt-get upgrade --with-new-pkgs -y -qq $APT_CONFFILE_OPTS || apt_ok=false

    # El veredicto sale del código de salida real. Antes esto solo escribía un
    # log_warn y el reporte decía "✅ OS actualizado" igual, mirando únicamente el
    # kernel: cuatro semanas de upgrades rechazados por sudo pasaron como ✅.
    local apt_txt
    if $apt_ok; then
        log_ok "Paquetes del sistema actualizados"
        report_add "- ✅ Paquetes del sistema actualizados (\`apt upgrade\`)"
        apt_txt="apt OK"
    else
        log_error "apt update/upgrade FALLÓ — la VM no se actualizó"
        report_add "- ❌ \`apt upgrade\` FALLÓ — **la VM no se actualizó** (ver \`journalctl -u auto-update.service\`)"
        apt_txt="❌ apt upgrade falló"
        todo_add "❌ <b>VM</b>: <code>apt upgrade</code> falló → <code>journalctl -u auto-update.service -e</code>"
        ERRORS=$((ERRORS + 1))
    fi
    report_held "VM Debian" apt-get -s dist-upgrade

    # Detectar kernel pendiente de reboot
    local running_kernel
    running_kernel=$(uname -r)
    local installed_kernel
    installed_kernel=$(dpkg -l 'linux-image-*' 2>/dev/null | grep '^ii' | awk '{print $2}' | sed 's/linux-image-//' | grep -v 'dbg' | grep '^[0-9]' | sort -V | tail -1)

    if [ -n "$installed_kernel" ] && [ "$running_kernel" != "$installed_kernel" ]; then
        log_warn "Kernel nuevo instalado ($installed_kernel) — corriendo $running_kernel — REBOOT PENDIENTE"
        report_add "- ⚠️ **Kernel pendiente de reboot:** corriendo \`$running_kernel\`, instalado \`$installed_kernel\`"
        # El aviso al admin lo da schedule_reboot(), que es quien sabe si el
        # reinicio quedó programado o hay que pedirlo a mano.
        REBOOT_VM=true
        sum_add "🖥️ <b>VM Debian</b> — ${apt_txt} · kernel <code>${running_kernel}</code> → <code>${installed_kernel}</code>, pendiente de reboot"
    else
        report_add "- ✅ Kernel al día, sin reboot pendiente"
        sum_add "🖥️ <b>VM Debian</b> — ${apt_txt} · kernel <code>${running_kernel}</code>"
    fi
}

# ============================================================
# FASE 3: Docker Containers
# ============================================================
phase3_docker() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 3: Docker Containers"
    log_info "═══════════════════════════════════════"

    report_add "## Docker"

    # Quién estaba corriendo y con qué imagen, ANTES de tocar nada.
    RUNNING_BEFORE=$(docker ps --format '{{.Names}}' 2>/dev/null)
    snapshot_images

    # Cargar listas de configuración
    local -a excluded=()
    local -a pullonly=()
    local -a buildstacks=()

    local exclude_file="${SCRIPT_DIR}/update-exclude.conf"
    local pullonly_file="${SCRIPT_DIR}/update-pullonly.conf"
    local build_file="${SCRIPT_DIR}/update-build.conf"

    [ -f "$exclude_file" ] && mapfile -t excluded < <(grep -v '^#\|^$' "$exclude_file")
    [ -f "$pullonly_file" ] && mapfile -t pullonly < <(grep -v '^#\|^$' "$pullonly_file")
    [ -f "$build_file" ] && mapfile -t buildstacks < <(grep -v '^#\|^$' "$build_file")

    local -a failed_stacks=()
    local stacks_updated=0
    local stacks_pulled=0
    local stacks_skipped=0
    local stacks_failed=0

    # Iterar sobre cada stack
    for compose_file in "${DOCKER_DIR}"/*/compose.yml; do
        local stack_dir
        stack_dir=$(dirname "$compose_file")
        local stack_name
        stack_name=$(basename "$stack_dir")

        # Ignorar directorios no-stack
        [[ "$stack_name" == "scripts" ]] && continue
        [[ "$stack_name" == "backups" ]] && continue

        # --- EXCLUIDO ---
        if in_array "$stack_name" "${excluded[@]+"${excluded[@]}"}"; then
            log_info "⏭  $stack_name — excluido"
            report_add "- ⏭ \`$stack_name\` (excluido)"
            stacks_skipped=$((stacks_skipped + 1))
            continue
        fi

        # --- BUILD (Dockerfile custom) ---
        if in_array "$stack_name" "${buildstacks[@]+"${buildstacks[@]}"}"; then
            log_info "🔨 $stack_name — build + update..."
            if run docker compose -f "$compose_file" build --pull --quiet 2>&1 && \
               run docker compose -f "$compose_file" up -d --quiet-pull 2>&1; then
                log_ok "$stack_name actualizado (build)"
                report_add "- 🔨 \`$stack_name\` (build + update)"
                stacks_updated=$((stacks_updated + 1))
            else
                log_error "$stack_name falló el build/update"
                report_add "- ❌ \`$stack_name\` (build FALLÓ)"
                failed_stacks+=("$stack_name")
                stacks_failed=$((stacks_failed + 1))
                ERRORS=$((ERRORS + 1))
            fi
            continue
        fi

        # --- PULL-ONLY (profiles manuales, no levantar) ---
        if in_array "$stack_name" "${pullonly[@]+"${pullonly[@]}"}"; then
            log_info "📥 $stack_name — solo pull..."
            # Usar --profile manual para descargar imágenes de servicios con perfil
            run docker compose -f "$compose_file" --profile manual pull --quiet 2>&1 || {
                log_warn "$stack_name: pull con profile falló, intentando sin profile"
                run docker compose -f "$compose_file" pull --quiet 2>&1 || true
            }
            log_ok "$stack_name imágenes descargadas"
            report_add "- 📥 \`$stack_name\` (pull only)"
            stacks_pulled=$((stacks_pulled + 1))
            continue
        fi

        # --- APAGADO: solo pull ---
        # `up -d` levantaría un stack que alguien bajó a propósito. Si no tiene
        # ningún contenedor corriendo, se le baja la imagen y se lo deja como estaba.
        if [ -z "$(docker compose -f "$compose_file" ps -q 2>/dev/null)" ]; then
            log_info "⏸  $stack_name — apagado, solo pull..."
            if run docker compose -f "$compose_file" pull --quiet 2>&1; then
                report_add "- ⏸ \`$stack_name\` (apagado: solo pull, no se levantó)"
            else
                report_add "- ⚠️ \`$stack_name\` (apagado: el pull falló)"
            fi
            stacks_pulled=$((stacks_pulled + 1))
            continue
        fi

        # --- AUTO-UPDATE (default) ---
        log_info "🔄 $stack_name — pull + update..."
        if run docker compose -f "$compose_file" pull --quiet 2>&1 && \
           run docker compose -f "$compose_file" up -d --quiet-pull 2>&1; then
            log_ok "$stack_name actualizado"
            report_add "- 🔄 \`$stack_name\` (updated)"
            stacks_updated=$((stacks_updated + 1))
        else
            log_error "$stack_name falló"
            report_add "- ❌ \`$stack_name\` (FALLÓ)"
            failed_stacks+=("$stack_name")
            stacks_failed=$((stacks_failed + 1))
            ERRORS=$((ERRORS + 1))
        fi
    done

    # Verificar que lo que actualizamos siga en pie, ANTES de podar nada.
    verify_containers

    # Limpieza de imágenes huérfanas. Se poda al final y a propósito: el camino de
    # vuelta no depende de que la imagen vieja siga en disco, sino de su digest
    # (ver snapshot_images), así que podar no nos deja sin rollback.
    log_info "Limpiando imágenes antiguas..."
    run docker image prune -f >/dev/null 2>&1

    report_image_changes

    report_add ""
    report_add "Resumen Docker: $stacks_updated actualizados, $stacks_pulled solo pull, $stacks_skipped excluidos, $stacks_failed fallidos"

    # Una sola linea para Telegram: conteo por politica y, si hubo fallidos,
    # cuales. Los excluidos estan asi a proposito, no son un problema.
    local docker_linea="🐳 <b>Docker</b> — ${stacks_updated} stacks pull + up"
    [ $stacks_pulled -gt 0 ] && docker_linea+=" · ${stacks_pulled} pull-only"
    [ $stacks_skipped -gt 0 ] && docker_linea+=" · ${stacks_skipped} excluidos"
    if [ $stacks_failed -gt 0 ]; then
        docker_linea+=" · ❌ ${stacks_failed} fallidos"
        todo_add "❌ <b>Docker</b>: pull/up falló en <code>${failed_stacks[*]}</code>"
    fi
    sum_add "${docker_linea}"
}

# ============================================================
# FASE 4: Proxmox (OS)
# ============================================================
phase4_proxmox() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 4: Proxmox (OS)"
    log_info "═══════════════════════════════════════"

    report_add "## Proxmox"

    local pve_apt
    log_info "Actualizando OS de Proxmox (apt)..."
    if run ssh $SSH_OPTS "$PROXMOX_HOST" \
        "apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get dist-upgrade -y -qq ${APT_CONFFILE_OPTS}"; then
        report_add "- ✅ OS actualizado (\`apt dist-upgrade\`, el modo que recomienda Proxmox para sus propios paquetes)"
        pve_apt="dist-upgrade OK"
    else
        log_warn "apt dist-upgrade en Proxmox falló o con advertencias"
        report_add "- ⚠️ OS (apt): falló o con advertencias"
        pve_apt="⚠️ dist-upgrade con errores"
        todo_add "⚠️ <b>Proxmox</b>: <code>apt-get dist-upgrade</code> salió con error → <code>journalctl -u auto-update.service -e</code>"
        ERRORS=$((ERRORS + 1))
    fi
    report_held "Proxmox" ssh $SSH_OPTS "$PROXMOX_HOST" 'apt-get -s dist-upgrade'

    # Detectar kernel pendiente de reboot — mismo criterio que Fase 2 (comparar
    # `uname -r` contra el último paquete de kernel instalado), adaptado a los
    # nombres de paquete de Proxmox (proxmox-kernel-* / pve-kernel-*, con o sin
    # sufijo -signed). El script NUNCA reinicia el hipervisor solo: un reboot acá
    # tira abajo la LXC y la VM Debian (con ella, este mismo script) sin aviso.
    local running_kernel installed_kernel
    running_kernel=$(ssh $SSH_OPTS "$PROXMOX_HOST" 'uname -r' 2>/dev/null)
    installed_kernel=$(ssh $SSH_OPTS "$PROXMOX_HOST" \
        "dpkg -l 'proxmox-kernel-*' 'pve-kernel-*' 2>/dev/null | grep '^ii' | awk '{print \$2}'" 2>/dev/null \
        | grep -E '^(proxmox-kernel|pve-kernel)-[0-9]+\.[0-9]+(\.[0-9]+)?-[0-9]+-pve(-signed)?$' \
        | sed -E 's/^(proxmox-kernel|pve-kernel)-//; s/-signed$//' | sort -V | tail -1)

    if [ -n "$running_kernel" ] && [ -n "$installed_kernel" ] && [ "$running_kernel" != "$installed_kernel" ]; then
        log_warn "Proxmox: kernel nuevo instalado ($installed_kernel) — corriendo $running_kernel — REBOOT PENDIENTE"
        report_add "- ⚠️ **Kernel pendiente de reboot en Proxmox:** corriendo \`$running_kernel\`, instalado \`$installed_kernel\`"
        # Igual que en la Fase 2: el aviso lo da schedule_reboot().
        REBOOT_PVE=true
        sum_add "🧱 <b>Proxmox</b> — ${pve_apt} · kernel <code>${running_kernel}</code> → <code>${installed_kernel}</code>, pendiente de reboot"
    elif [ -z "$running_kernel" ] || [ -z "$installed_kernel" ]; then
        report_add "- ⚠️ No se pudo determinar el estado del kernel (revisar conectividad)"
        sum_add "🧱 <b>Proxmox</b> — ${pve_apt} · kernel: sin datos"
    else
        log_ok "Proxmox al día (kernel al día)"
        report_add "- ✅ Kernel al día, sin reboot pendiente"
        sum_add "🧱 <b>Proxmox</b> — ${pve_apt} · kernel <code>${running_kernel}</code>"
    fi
}

# ============================================================
# FASE 5: Limpieza (la basura que deja el propio update)
# ============================================================
# Corre al final, cuando las cuatro fases ya actualizaron y verify_containers
# dijo que lo nuevo quedó en pie: no se poda nada antes de saber que hay a qué
# volver.
#
# Lo que NO se hace acá, a propósito:
#   · `docker container prune`: los contenedores de Frigate pasan parados casi
#     todo el día (el vigilante los levanta cuando aparece la cámara). Podarlos
#     los borraría todas las semanas para recuperar ~5 MB.
#   · `docker volume prune`: Frigate y qBittorrent están abajo la mayor parte del
#     tiempo, así que sus volúmenes figuran como "no usados" y un prune ahí
#     borra datos de verdad. (Es la razón por la que el alias `docker-nuke` los
#     enciende ANTES de podar.)

# KiB disponibles en / del host indicado ("" = esta VM).
disk_avail() {
    local host="$1"
    if [ -z "$host" ]; then
        df --output=avail / 2>/dev/null | tail -1 | tr -d ' '
    else
        ssh $SSH_OPTS "$host" 'df --output=avail / | tail -1' 2>/dev/null | tr -d ' '
    fi
}

# KiB → texto legible. Negativo o vacío (el disco se movió por otra cosa) → "0 B".
kib_human() {
    awk -v k="${1:-0}" 'BEGIN {
        if (k + 0 <= 0) { print "0 B"; exit }
        split("KiB MiB GiB TiB", u, " ")
        i = 1; v = k + 0
        while (v >= 1024 && i < 4) { v /= 1024; i++ }
        printf "%.1f %s\n", v, u[i]
    }'
}

# apt-get autoremove + clean en un host. `clean` y no `autoclean`: lo que hay en
# /var/cache/apt/archives es cache de descarga y se recupera solo (autoclean
# conserva los .deb que todavía se pueden bajar, que son justamente los que
# ocupan — 460 MB en Proxmox al 2026-07-28).
apt_cleanup() {
    local label="$1" host="$2"
    local before after ok=true

    before=$(disk_avail "$host")

    if [ -z "$host" ]; then
        # Esta VM: el service corre como User=anon, así que va por sudo y el
        # sudoers de setup.sh tiene que permitir autoremove/clean sin password.
        # La sonda es un `--dry-run` real y no `sudo -l`: anon también tiene un
        # `(ALL:ALL) ALL` general, así que `sudo -l` contesta que sí a todo y no
        # distingue lo que está cubierto por NOPASSWD, que es lo que importa acá.
        if ! sudo -n apt-get autoremove --dry-run -qq >/dev/null 2>&1; then
            log_warn "$label: sudo no permite 'apt-get autoremove' sin contraseña"
            report_add "- ⚠️ \`$label\`: falta ampliar el sudoers — correr una vez \`sudo ~/docker/scripts/setup.sh\`"
            return 0
        fi
        run sudo apt-get autoremove -y -qq || ok=false
        run sudo apt-get clean || ok=false
    else
        run ssh $SSH_OPTS "$host" \
            'DEBIAN_FRONTEND=noninteractive apt-get autoremove -y -qq && apt-get clean' || ok=false
    fi

    after=$(disk_avail "$host")

    if $ok; then
        log_ok "$label: autoremove + clean"
        report_add "- ✅ \`$label\`: \`apt autoremove\` + \`apt clean\` — ~$(kib_human $((after - before))) recuperados"
        [ $((after - before)) -gt 0 ] && FREED_KIB=$((FREED_KIB + after - before))
    else
        log_warn "$label: la limpieza de apt falló o dio advertencias"
        report_add "- ⚠️ \`$label\`: \`apt autoremove/clean\` falló o con advertencias"
        ERRORS=$((ERRORS + 1))
    fi
}

# Cache de build de BuildKit: nadie la tocaba y crecía sin techo (4,8 GB al
# 2026-07-28, con 0 activa). `until=168h` conserva la de la última semana —el
# ciclo del timer—, así que el build de caddy sigue teniendo de dónde
# tirar. Filtro documentado en:
#   https://docs.docker.com/reference/cli/docker/buildx/prune/
# (`--keep-storage` ya NO existe en Docker 29: es --reserved-space/--max-used-space.)
docker_cache_cleanup() {
    local before after
    before=$(disk_avail "")
    if run docker builder prune -f --filter until=168h; then
        after=$(disk_avail "")
        log_ok "Cache de build podada"
        report_add "- ✅ Docker: build cache podada (\`until=168h\`) — ~$(kib_human $((after - before))) recuperados"
        [ $((after - before)) -gt 0 ] && FREED_KIB=$((FREED_KIB + after - before))
    else
        log_warn "docker builder prune falló"
        report_add "- ⚠️ Docker: \`builder prune\` falló"
        ERRORS=$((ERRORS + 1))
    fi
}

# ------------------------------------------------------------
# KERNELS VIEJOS: el que corre + UNO de respaldo
# ------------------------------------------------------------
# Misma política en todos lados: se conservan los DOS kernels versionados más
# nuevos y el que está corriendo nunca se toca. En régimen —ya reiniciado— eso
# es "el corriendo + un respaldo"; con un reboot pendiente el corriendo queda
# protegido aparte y por una semana pueden convivir tres. Cada host la aplica
# distinto:
#
#   · LXC (DNS 102 y VPN 103): no hay nada que limpiar. Un container comparte el
#     kernel del hipervisor —`uname -r` adentro devuelve el de Proxmox— y no
#     tienen ningún paquete linux-image instalado.
#   · VM Debian: no necesita código. apt 3.0 protege de autoremove el corriendo
#     y los dos más nuevos, y los viejos quedan marcados `auto`, así que el
#     `apt-get autoremove` de apt_cleanup los baja solo. kernels_check_vm lo
#     VERIFICA en vez de darlo por sentado.
#   · Proxmox: sí necesita código. proxmox-kernel-helper protege el último
#     kernel de cada una de las dos series más nuevas y deja alguno marcado
#     `manual` (/etc/kernel/postinst.d/proxmox-auto-removal →
#     kernel_keep_versions), así que `apt autoremove` no baja ninguno: hace
#     falta un `apt-get remove` explícito. Ver kernels_cleanup_pve.

# La VM se verifica, no se toca: si algún día quedan tres o más sin reboot
# pendiente es que la protección de apt cambió o alguien los marcó `manual`, y
# eso hay que mirarlo a mano (no bajar kernels a ciegas).
kernels_check_vm() {
    local running versions total newest
    running=$(uname -r)
    versions=$(dpkg -l 2>/dev/null | awk '/^ii/ {print $2}' \
        | grep -E '^linux-image-[0-9]' \
        | sed 's/^linux-image-//' \
        | sort -Vru)
    total=$(printf '%s\n' "$versions" | grep -c . || true)
    newest=$(printf '%s\n' "$versions" | head -n1)

    if [ "$total" -le 2 ]; then
        log_ok "VM: $total kernels instalados (corriendo $running)"
        report_add "- ✅ Kernels de la VM: $total instalados (corriendo \`$running\`) — el que corre + un respaldo"
    elif [ "$running" != "$newest" ]; then
        log_info "VM: $total kernels, uno de más hasta reiniciar"
        report_add "- ℹ️ Kernels de la VM: $total instalados; el de más se va con el próximo \`autoremove\`, después de reiniciar"
    else
        log_warn "VM: $total kernels instalados y sin reboot pendiente"
        report_add "- ⚠️ Kernels de la VM: **$total instalados** sin reboot pendiente — \`apt autoremove\` debería dejar dos. Revisar \`apt-mark showmanual | grep linux-image\`"
        todo_add "⚠️ <b>VM</b>: ${total} kernels instalados sin reboot pendiente y autoremove no los baja → <code>apt-mark showmanual | grep linux-image</code>"
    fi
}

# Baja de kernels viejos en Proxmox. Es el único host sin snapshot de rescate,
# así que la ejecución está condicionada a cuatro guardas:
#   1. el kernel corriendo nunca entra en la lista de baja;
#   2. nunca se baja de dos kernels versionados instalados;
#   3. se respeta lo pineado con proxmox-boot-tool (/etc/kernel/proxmox-boot-pin,
#      next-boot-pin y proxmox-boot-manual-kernels — los mismos archivos que lee
#      kernel_keep_versions del helper de Proxmox);
#   4. `apt-get -s remove` primero: si la simulación se lleva UN paquete que no
#      está en la lista calculada (proxmox-ve, pve-manager, proxmox-default-kernel…)
#      no se ejecuta nada y se reporta.
# El metapaquete de serie (proxmox-kernel-6.17) se va con su serie: si se queda,
# apt vuelve a bajar kernels nuevos de una serie que ya no se usa.
kernels_cleanup_pve() {
    local running all versioned metas versions pinned keep
    local pkg ver serie total to_remove_versions remaining
    local -a remove_pkgs=()

    running=$(ssh $SSH_OPTS "$PROXMOX_HOST" 'uname -r' 2>/dev/null)
    # El parseo se hace acá, no en el remoto, para no pelear con el quoting.
    all=$(ssh $SSH_OPTS "$PROXMOX_HOST" 'dpkg -l' 2>/dev/null | awk '/^ii/ {print $2}')

    if [ -z "$running" ] || [ -z "$all" ]; then
        log_warn "Kernels de Proxmox: no se pudo leer el estado"
        report_add "- ⚠️ Kernels de Proxmox: no se pudo leer el estado (revisar conectividad)"
        return 0
    fi

    versioned=$(printf '%s\n' "$all" | grep -E '^(proxmox|pve)-kernel-[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-pve(-signed)?$')
    metas=$(printf '%s\n' "$all" | grep -E '^(proxmox|pve)-kernel-[0-9]+\.[0-9]+$')
    versions=$(printf '%s\n' "$versioned" | sed -E 's/^(proxmox|pve)-kernel-//; s/-signed$//' | sort -Vru)
    total=$(printf '%s\n' "$versions" | grep -c . || true)

    # Guarda 3: lo pineado se conserva aunque sea viejo.
    pinned=$(ssh $SSH_OPTS "$PROXMOX_HOST" \
        'cat /etc/kernel/proxmox-boot-pin /etc/kernel/next-boot-pin /etc/kernel/proxmox-boot-manual-kernels 2>/dev/null' 2>/dev/null)

    # Guarda 1: el corriendo entra sí o sí en la lista de conservados.
    keep=$(printf '%s\n%s\n%s\n' \
        "$(printf '%s\n' "$versions" | head -n2)" "$running" "$pinned" \
        | sed '/^$/d' | sort -u)

    to_remove_versions=$(printf '%s\n' "$versions" | grep -vxF -f <(printf '%s\n' "$keep") || true)
    remaining=$(( total - $(printf '%s\n' "$to_remove_versions" | grep -c . || true) ))

    # Guarda 2: dos kernels es el piso, no un objetivo a superar por abajo.
    if [ "$remaining" -lt 2 ]; then
        log_warn "Kernels de Proxmox: la baja dejaría menos de dos, no se toca nada"
        report_add "- ⚠️ Kernels de Proxmox: **no se bajó ninguno** — la cuenta dejaba menos de dos instalados"
        return 0
    fi

    while read -r pkg; do
        [ -z "$pkg" ] && continue
        ver=$(printf '%s' "$pkg" | sed -E 's/^(proxmox|pve)-kernel-//; s/-signed$//')
        printf '%s\n' "$keep" | grep -qxF "$ver" || remove_pkgs+=("$pkg")
    done <<< "$versioned"

    while read -r pkg; do
        [ -z "$pkg" ] && continue
        serie=$(printf '%s' "$pkg" | sed -E 's/^(proxmox|pve)-kernel-//')
        printf '%s\n' "$keep" | grep -qE "^${serie//./\\.}\." || remove_pkgs+=("$pkg")
    done <<< "$metas"

    if [ ${#remove_pkgs[@]} -eq 0 ]; then
        log_ok "Proxmox: $total kernels instalados (corriendo $running)"
        report_add "- ✅ Kernels de Proxmox: $total instalados (corriendo \`$running\`) — el que corre + un respaldo"
        return 0
    fi

    # Guarda 4: simular antes de ejecutar. Si apt se quiere llevar algo que no
    # calculamos, no se ejecuta: en el hipervisor no hay a qué volver.
    local sim sim_extra
    sim=$(ssh $SSH_OPTS "$PROXMOX_HOST" "apt-get -s remove ${remove_pkgs[*]}" 2>/dev/null \
        | awk '/^Remv/ {print $2}')
    sim_extra=$(printf '%s\n' "$sim" | sed '/^$/d' \
        | grep -vxF -f <(printf '%s\n' "${remove_pkgs[@]}") || true)

    if [ -z "$sim" ] || [ -n "$sim_extra" ]; then
        log_warn "Kernels de Proxmox: la simulación no cuadra, no se borra nada"
        report_add "- ⚠️ Kernels de Proxmox: **no se bajó ninguno**. \`apt-get -s remove\` no coincide con lo calculado:"
        report_add "  \`\`\`"
        report_add "$(printf '%s\n' "${sim_extra:-simulación vacía}" | sed 's/^/  /')"
        report_add "  \`\`\`"
        todo_add "⚠️ <b>Proxmox</b>: baja de kernels viejos abortada; <code>apt-get -s remove</code> arrastraba paquetes fuera de la lista (detalle en el informe)"
        return 0
    fi

    local before after n noun verb
    n=${#remove_pkgs[@]}
    noun="paquetes"; verb="se dieron de baja"
    [ "$n" -eq 1 ] && { noun="paquete"; verb="se dio de baja"; }

    before=$(disk_avail "$PROXMOX_HOST")
    if run ssh $SSH_OPTS "$PROXMOX_HOST" \
        "DEBIAN_FRONTEND=noninteractive apt-get -y -qq remove ${remove_pkgs[*]}"; then
        after=$(disk_avail "$PROXMOX_HOST")
        log_ok "Proxmox: $verb $n $noun de kernel viejo"
        report_add "- ✅ Kernels de Proxmox: $verb **$n $noun** de kernel viejo — ~$(kib_human $((after - before))) recuperados. Queda el que corre (\`$running\`) + un respaldo:"
        report_add "  \`\`\`"
        report_add "$(printf '%s\n' "${remove_pkgs[@]}" | sed 's/^/  - /')"
        report_add "  \`\`\`"
        [ $((after - before)) -gt 0 ] && FREED_KIB=$((FREED_KIB + after - before))
    else
        log_warn "Proxmox: falló la baja de kernels viejos"
        report_add "- ⚠️ Kernels de Proxmox: \`apt-get remove\` falló — siguen instalados"
        ERRORS=$((ERRORS + 1))
    fi
}

phase5_cleanup() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 5: Limpieza"
    log_info "═══════════════════════════════════════"

    report_add "## Limpieza"

    apt_cleanup "LXC DNS" "$DNS_HOST"
    apt_cleanup "VM Debian" ""
    apt_cleanup "Proxmox" "$PROXMOX_HOST"
    docker_cache_cleanup
    kernels_check_vm
    kernels_cleanup_pve

    if [ "$FREED_KIB" -gt 0 ]; then
        sum_add "🧹 <b>Limpieza</b> — $(kib_human "$FREED_KIB" | tr '.' ',') liberados (apt, build cache, kernels)"
    fi
}

# ============================================================
# FASE 6: LXC de VPN (NetBird) — ÚLTIMO y condicional
# ============================================================
# Es la puerta de acceso remoto: si se rompe y el rollback no sale bien, se pierde
# la forma de entrar a arreglar. De ahí las tres reglas:
#
#   1. Va al final, después de que todo lo demás pasó su health check.
#   2. Si hubo CUALQUIER error antes, NO se toca: en ese escenario es justo la caja
#      que hace falta intacta para intervenir a mano.
#   3. Snapshot propio antes de actualizar.
#
# Todo va por `pct exec` desde Proxmox: la VM no tiene llave SSH en el 103, y así
# queda (una caja menos con acceso a la puerta de entrada).
#
# NetBird se instala desde el repo apt oficial, así que un `apt upgrade` adentro lo
# cubre; no hace falta un comando propio.
phase6_vpn() {
    log_info "═══════════════════════════════════════"
    log_info "  FASE 6: LXC de VPN (NetBird)"
    log_info "═══════════════════════════════════════"

    report_add "## LXC de VPN (NetBird)"

    if [ $ERRORS -gt 0 ]; then
        log_warn "Hubo $ERRORS error(es) antes: NO se toca el LXC de VPN"
        report_add "- ⏭️ **Omitido a propósito**: hubo $ERRORS error(es) en fases anteriores, y esta es la caja que da el acceso remoto para arreglarlos."
        sum_add "🔐 <b>LXC ${VPN_VMID} · NetBird</b> — omitido: hubo errores antes y es la vía de acceso remoto"
        return
    fi

    # Snapshot propio
    log_info "Creando snapshot de LXC ${VPN_VMID}..."
    run ssh $SSH_OPTS "$PROXMOX_HOST" "pct delsnapshot ${VPN_VMID} pre-update 2>/dev/null || true"
    if ! run ssh $SSH_OPTS "$PROXMOX_HOST" "pct snapshot ${VPN_VMID} pre-update --description 'Auto-update $(date +%F_%T)'"; then
        log_error "No se pudo crear el snapshot del LXC de VPN: no se actualiza sin red de seguridad"
        report_add "- ❌ Snapshot falló → **no se actualizó** (a propósito)"
        sum_add "🔐 <b>LXC ${VPN_VMID} · NetBird</b> — ❌ falló <code>pct snapshot</code>; no se actualizó"
        ERRORS=$((ERRORS + 1))
        return
    fi

    # Backup del estado de enrolamiento, para cobertura de Restic. El tar corre
    # ADENTRO del LXC (`pct exec`): /var/lib/netbird no existe en Proxmox, y
    # cuando esto era un `tar` directo en el hipervisor el archivo salía vacío
    # todas las semanas con solo un WARN en el journal.
    if ! $DRY_RUN; then
        local vpn_tar="${DOCKER_DIR}/backups/lxc-vpn-config.tar.gz"
        ssh $SSH_OPTS "$PROXMOX_HOST" "pct exec ${VPN_VMID} -- tar czf - -C / var/lib/netbird" \
            > "$vpn_tar" 2>/dev/null
        if tarball_ok "$vpn_tar"; then
            report_add "- ✅ Estado de NetBird respaldado para Restic (\`lxc-vpn-config.tar.gz\`)"
        else
            log_warn "No se pudo respaldar /var/lib/netbird del LXC ${VPN_VMID}"
            report_add "- ⚠️ El backup de \`/var/lib/netbird\` quedó vacío — revisar"
            todo_add "⚠️ <b>NetBird</b>: <code>lxc-vpn-config.tar.gz</code> vacío; <code>/var/lib/netbird</code> sin copia offsite esta semana"
            ERRORS=$((ERRORS + 1))
        fi
    fi

    # apt upgrade (cubre el paquete netbird, que viene del repo oficial)
    local apt_ok=true
    log_info "Actualizando OS + NetBird (apt)..."
    run ssh $SSH_OPTS "$PROXMOX_HOST" \
        "pct exec ${VPN_VMID} -- sh -c 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get upgrade --with-new-pkgs -y -qq ${APT_CONFFILE_OPTS}'" \
        || apt_ok=false

    if $apt_ok; then
        report_add "- ✅ OS + NetBird actualizados (apt)"
    else
        report_add "- ⚠️ OS/NetBird (apt): falló o con advertencias"
        log_warn "apt upgrade en el LXC de VPN falló"
        todo_add "⚠️ <b>NetBird</b>: apt salió con error (el health check se evalúa aparte)"
        ERRORS=$((ERRORS + 1))
    fi
    report_held "LXC VPN" ssh $SSH_OPTS "$PROXMOX_HOST" "pct exec ${VPN_VMID} -- apt-get -s dist-upgrade"

    # Health check. Ojo con lo que prueba y lo que no: demuestra que el demonio
    # levantó y habla con el management, NO que se puede entrar desde afuera. Esa
    # prueba necesita un cliente externo y un job semanal no la puede hacer. La red
    # de seguridad real acá es el snapshot.
    $DRY_RUN && sum_add "🔐 <b>LXC ${VPN_VMID} · NetBird</b> $(ver_jump "$NB_PRE" "$NB_PRE") — health check sin correr (dry-run)"
    if ! $DRY_RUN; then
        sleep 10
        local nb_status
        nb_status=$(ssh $SSH_OPTS "$PROXMOX_HOST" "pct exec ${VPN_VMID} -- netbird status" 2>/dev/null || true)
        if printf '%s' "$nb_status" | grep -q 'Management: Connected'; then
            log_ok "NetBird conectado al management"
            report_add "- ✅ \`netbird status\`: Management Connected"
            sum_add "🔐 <b>LXC ${VPN_VMID} · NetBird</b> $(ver_jump "$NB_PRE" "$(ssh $SSH_OPTS "$PROXMOX_HOST" "pct exec ${VPN_VMID} -- netbird version" 2>/dev/null | head -1)") — $($apt_ok && echo 'apt OK' || echo '⚠️ apt con errores') · management Connected"
            run ssh $SSH_OPTS "$PROXMOX_HOST" "pct delsnapshot ${VPN_VMID} pre-update" || true
            log_ok "Snapshot del LXC de VPN eliminado"
        else
            log_error "NetBird NO está conectado tras el update. Rollback del LXC ${VPN_VMID}..."
            ssh $SSH_OPTS "$PROXMOX_HOST" "pct rollback ${VPN_VMID} pre-update --start 1" || {
                ssh $SSH_OPTS "$PROXMOX_HOST" "pct rollback ${VPN_VMID} pre-update" || true
                ssh $SSH_OPTS "$PROXMOX_HOST" "pct start ${VPN_VMID}" 2>/dev/null || true
            }
            sleep 20
            if ssh $SSH_OPTS "$PROXMOX_HOST" "pct exec ${VPN_VMID} -- netbird status" 2>/dev/null | grep -q 'Management: Connected'; then
                report_add "- ⚠️ NetBird falló post-update → **rollback OK**, VPN funcionando"
                log_ok "Rollback OK, NetBird conectado"
                sum_add "🔐 <b>LXC ${VPN_VMID} · NetBird</b> — ⚠️ management caído tras el update · rollback OK, Connected"
            else
                report_add "- ❌ **NetBird sigue caído tras el rollback. INTERVENCIÓN MANUAL — el acceso remoto puede estar perdido.**"
                log_error "NetBird sigue caído tras rollback. INTERVENCIÓN MANUAL REQUERIDA."
                sum_add "🔐 <b>LXC ${VPN_VMID} · NetBird</b> — ❌ sin management, también después del rollback"
                todo_add "🚨 <b>NetBird no conecta tras el rollback</b>: el acceso remoto puede estar perdido. Desde la LAN: <code>ssh proxmox 'pct exec ${VPN_VMID} -- netbird status'</code>"
            fi
            ERRORS=$((ERRORS + 1))
        fi
    fi
}

# ============================================================
# REINICIO PROGRAMADO (cuando la actualización deja un kernel esperando)
# ============================================================
# Un kernel nuevo no hace nada hasta que se reinicia, y el reinicio a mano se
# posterga solo. Si la corrida deja uno esperando, se programa el reinicio
# ordenado para las 03:00 siguientes (el update corre los domingos a la mañana,
# así que cae esa misma madrugada del lunes).
#
# El timer se arma EN PROXMOX, no en la VM, incluso cuando lo único que hay que
# reiniciar es la VM: si el reinicio es del hipervisor, un timer alojado en la
# VM no sobreviviría a su propia ejecución. Misma razón por la que `homelab`
# vive en la PC personal ([[Apagado y encendido remoto]]).
#
# Es un timer TRANSITORIO a propósito (`systemd-run --on-calendar`): si Proxmox
# se reinicia antes por cualquier otro motivo, el timer se va con él, que es
# justo lo que se quiere — el kernel ya se estrenó.
#
# Qué se reinicia:
#   · Proxmox con kernel pendiente → el hipervisor, que arrastra a la VM y a los
#     dos LXC (vuelven solos: onboot=1).
#   · Solo la VM → solo la VM. El DNS y la VPN son LXC del hipervisor y ni se
#     enteran; no hay motivo para bajar la casa entera por un kernel de la VM.
schedule_reboot() {
    $REBOOT_VM || $REBOOT_PVE || return 0

    local target label
    if $REBOOT_PVE; then
        target="host"; label="Proxmox (host + invitados)"
    else
        target="vm";   label="VM Debian"
    fi

    report_add "## Reinicio"

    # Una corrida con errores no se reinicia sola. El reinicio del hipervisor es
    # la operación sin red de la casa —no hay snapshot del host, la recuperación
    # es física— y no se lanza a las 3 de la mañana sobre un update que ya dio
    # problemas. Mismo criterio que la Fase 6 con el LXC de la VPN.
    if [ $ERRORS -gt 0 ]; then
        log_warn "Kernel pendiente, pero la corrida tuvo errores: no se programa el reinicio"
        report_add "- ⚠️ Hay un kernel esperando y **no se programó el reinicio**: esta corrida terminó con errores."
        report_add "  Revisar primero y después reiniciar a mano: \`homelab reboot\`"
        todo_add "🔄 Kernel pendiente; reboot <b>no</b> programado porque la corrida tuvo errores. Tras revisar: <code>homelab reboot</code>"
        return 0
    fi

    # La hora la calcula Proxmox: OnCalendar se interpreta en SU zona horaria.
    local when
    when=$(ssh $SSH_OPTS "$PROXMOX_HOST" \
        'if [ "$(date +%H%M)" -lt 300 ]; then date -d "today 03:00" "+%Y-%m-%d %H:%M:%S"; else date -d "tomorrow 03:00" "+%Y-%m-%d %H:%M:%S"; fi' \
        2>/dev/null)

    if [ -z "$when" ]; then
        log_warn "No se pudo calcular la hora del reinicio en Proxmox"
        report_add "- ⚠️ Hay un kernel esperando y no se pudo programar el reinicio (sin respuesta de Proxmox). A mano: \`homelab reboot\`"
        todo_add "🔄 Kernel pendiente; Proxmox no devolvió la hora para programar el reboot. Manual: <code>homelab reboot</code>"
        return 0
    fi

    if $DRY_RUN; then
        log_info "[DRY-RUN] programaría el reinicio de $label para el $when"
        report_add "- 🧪 Programaría el reinicio de $label para el **$when**"
        return 0
    fi

    # El script del reinicio se copia desde el repo en cada programación: la
    # fuente única sigue siendo ~/docker/scripts y no una copia suelta en el
    # hipervisor que se olvida de actualizar. Va por stdin para no pelear con
    # el quoting.
    if ! ssh $SSH_OPTS "$PROXMOX_HOST" \
        'cat > /usr/local/sbin/homelab-scheduled-reboot && chmod 755 /usr/local/sbin/homelab-scheduled-reboot' \
        < "${SCRIPT_DIR}/pve-scheduled-reboot.sh" 2>/dev/null; then
        log_error "No se pudo copiar el script de reinicio a Proxmox"
        report_add "- ❌ Hay un kernel esperando y **no se pudo instalar el script de reinicio** en Proxmox. A mano: \`homelab reboot\`"
        todo_add "🔄 Kernel pendiente; falló la copia de <code>homelab-scheduled-reboot</code> a Proxmox. Manual: <code>homelab reboot</code>"
        ERRORS=$((ERRORS + 1))
        return 0
    fi

    # RemainAfterElapse=no → es de una sola vez: el timer se descarga solo
    # después de disparar, en vez de quedar cargado para siempre.
    #   https://www.freedesktop.org/software/systemd/man/systemd.timer.html
    # El stop + reset-failed de arriba hace la programación idempotente: si ya
    # había un reinicio pendiente de la semana pasada, se pisa.
    if ssh $SSH_OPTS "$PROXMOX_HOST" \
        "systemctl stop homelab-reboot.timer 2>/dev/null; \
         systemctl reset-failed homelab-reboot.service 2>/dev/null; \
         systemd-run --unit=homelab-reboot \
             --description='Reinicio ordenado tras kernel nuevo (auto-update)' \
             --on-calendar='$when' \
             --timer-property=RemainAfterElapse=no \
             --timer-property=AccuracySec=1min \
             /usr/local/sbin/homelab-scheduled-reboot $target" >/dev/null 2>&1; then
        log_ok "Reinicio de $label programado para el $when"
        report_add "- 🔄 Reinicio de **$label** programado para el **$when**."
        report_add "  Ordenado: guard de backup/update en curso, \`docker stop -t 60\` y apagado de los invitados por Proxmox."
        report_add "  Cancelarlo: \`ssh proxmox 'systemctl stop homelab-reboot.timer'\` · verlo: \`ssh proxmox 'systemctl list-timers homelab-reboot.timer'\`"
        sum_add "🔄 <b>Reboot</b> — ${label}, programado para <code>${when%:00}</code>"
        todo_add "🔄 Cancelar el reboot: <code>ssh proxmox 'systemctl stop homelab-reboot.timer'</code>"
    else
        log_error "No se pudo programar el reinicio en Proxmox"
        report_add "- ❌ Hay un kernel esperando y **falló la programación del reinicio**. A mano: \`homelab reboot\`"
        todo_add "🔄 Kernel pendiente; falló <code>systemd-run</code> en Proxmox. Manual: <code>homelab reboot</code>"
        ERRORS=$((ERRORS + 1))
    fi
}

# ============================================================
# FASE 6: Reporte + Git-Ops
# ============================================================

# El mensaje de Telegram. NO es el informe: es el titular.
#
# Telegram no entiende Markdown —los `#`, `**` y backticks se ven literales—,
# solo un HTML muy chico (b, i, code, a, blockquote):
#   https://core.telegram.org/bots/api#html-style
# El informe largo, con cada paquete y cada versión, queda en
# ~/docker/backups/last-update-report.md, que es donde se lo va a buscar cuando
# de verdad haga falta.
telegram_resumen() {
    local duracion="$1"
    local titulo cuerpo

    if $DRY_RUN; then
        titulo="🧪 <b>auto-update</b> — dry-run"
    elif [ $ERRORS -gt 0 ]; then
        titulo="⚠️ <b>auto-update</b> — ${ERRORS} error(es)"
    elif [ ${#TODO_LINES[@]} -gt 0 ]; then
        titulo="🛠️ <b>auto-update</b> — OK, con pendientes"
    else
        titulo="✅ <b>auto-update</b> — OK"
    fi

    cuerpo="<i>$(fecha_amena) · ${duracion}</i>"$'\n'

    # Estado: una línea por host/frente, dentro de una cita para que quede como
    # bloque con barra lateral.
    local linea estado=""
    for linea in "${SUM_LINES[@]+"${SUM_LINES[@]}"}"; do
        estado+="${estado:+$'\n'}${linea}"
    done
    [ -n "$estado" ] && cuerpo+=$'\n'"<blockquote>${estado}</blockquote>"

    # Pendientes afuera de la cita: son lo que requiere acción.
    if [ ${#TODO_LINES[@]} -gt 0 ]; then
        cuerpo+=$'\n'"<b>Pendientes</b>"
        for linea in "${TODO_LINES[@]}"; do
            cuerpo+=$'\n'"${linea}"
        done
        cuerpo+=$'\n'
    fi

    # Cambios de imagen plegados: "nombre: vieja → nueva" → nombre en <code>.
    if [ ${#VER_LINES[@]} -gt 0 ]; then
        cuerpo+=$'\n'"<blockquote expandable><b>📦 Imágenes actualizadas (${#VER_LINES[@]})</b>"
        for linea in "${VER_LINES[@]}"; do
            cuerpo+=$'\n'"<code>$(printf '%s' "${linea%%: *}" | tg_escape)</code>  $(printf '%s' "${linea#*: }" | tg_escape)"
        done
        cuerpo+="</blockquote>"
    fi

    printf '%s' "$cuerpo" | "${SCRIPT_DIR}/notify.sh" "$titulo"
}

send_report() {
    local elapsed=$(( $(date +%s) - START_TIME ))
    local duration="$((elapsed / 60))m $((elapsed % 60))s"

    local status="✅ EXITOSO"
    [ $ERRORS -gt 0 ] && status="⚠️ CON ERRORES ($ERRORS)"
    $DRY_RUN && status="🧪 DRY-RUN (simulación — sin cambios reales)"

    # Encabezado del reporte
    local header="# Auto-Update $(date +%F) — ${status}"
    header+=$'\n'"Duración: ${duration}"
    header+=$'\n'
    local full_report="${header}"$'\n'"${REPORT}"

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "$full_report"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # Guardar reporte
    mkdir -p "${DOCKER_DIR}/backups"
    echo "$full_report" > "${DOCKER_DIR}/backups/last-update-report.md"

    # Notificación
    case "${NOTIFY_METHOD}" in
        telegram)
            telegram_resumen "$duration"
            ;;
        webhook)
            curl -fsS -o /dev/null --max-time 10 \
                -X POST -H "Content-Type: application/json" \
                -d "$(printf '{"text":"%s"}' "$(echo "$full_report" | sed 's/"/\\"/g' | head -20)")" \
                "${NOTIFY_URL}" 2>/dev/null || true
            ;;
    esac
}

phase7_gitops() {
    log_info "═══════════════════════════════════════"
    log_info "  Git-Ops"
    log_info "═══════════════════════════════════════"

    # Solo AVISA. Antes hacía `git add -A && commit && push`, pero este script
    # no modifica ningún archivo versionado (lo que escribe va a backups/, que
    # está en .gitignore): lo único que podía commitear eran cambios ajenos a
    # medio hacer, con un mensaje "auto-update: fecha" que no dice qué son.
    # Quien toca una config la commitea con su razón.
    cd "${DOCKER_DIR}" || { log_warn "No se pudo acceder a ${DOCKER_DIR}"; return; }
    local pendientes n
    pendientes=$(git status --porcelain 2>/dev/null)
    if [ -n "$pendientes" ]; then
        n=$(printf '%s\n' "$pendientes" | grep -c .)
        log_warn "~/docker tiene $n cambio(s) sin commitear"
        report_add "## Git-Ops"
        report_add "- ⚠️ $n cambio(s) sin commitear en \`~/docker\` (no se commitean solos):"
        report_add "  \`\`\`"
        report_add "$(printf '%s\n' "$pendientes" | sed 's/^/  /')"
        report_add "  \`\`\`"
        todo_add "📦 ${n} cambio(s) sin commitear en <code>~/docker</code> → <code>git -C ~/docker status</code>"
    else
        log_info "Sin cambios en ~/docker"
    fi
}

# ============================================================
# MAIN
# ============================================================
main() {
    log_info "╔══════════════════════════════════════╗"
    log_info "║   AUTO-UPDATE — $(date '+%F %T')    ║"
    log_info "╚══════════════════════════════════════╝"
    $DRY_RUN && log_warn "*** MODO DRY-RUN ACTIVADO ***"

    phase0_preflight
    phase1_lxc
    phase2_debian
    phase3_docker
    phase4_proxmox
    phase5_cleanup
    phase6_vpn
    schedule_reboot
    phase7_gitops
    send_report

    if [ $ERRORS -gt 0 ]; then
        log_warn "Finalizado con $ERRORS error(es)"
        exit 1
    fi

    log_ok "Finalizado exitosamente"
}

main "$@"
