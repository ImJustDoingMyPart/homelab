#!/usr/bin/env bash
# pve-scheduled-reboot.sh — reinicio ordenado del homelab, disparado por el
# timer que arma auto-update.sh cuando una actualización deja un kernel nuevo
# esperando.
#
# CORRE EN PROXMOX, no en la VM. Reiniciar el hipervisor mata a la VM, así que
# un script alojado ahí no sobreviviría a su propia ejecución — la misma razón
# por la que `homelab` vive en la PC personal. Vive versionado en este repo y
# auto-update.sh lo copia a /usr/local/sbin/homelab-scheduled-reboot cada vez
# que programa un reinicio, para que no haya una copia suelta en el hipervisor
# que se olvide de actualizar.
#
#   Uso: homelab-scheduled-reboot host|vm
#
# El apagado ordenado de los invitados NO lo hace este script: lo hace Proxmox.
# `systemctl reboot` en el host detiene pve-guests.service, cuyo ExecStop llama
# a la API `stopall` → shutdown gracioso de cada invitado (180 s cada uno,
# hard-stop si se pasa) con TimeoutSec=infinity, así que systemd no lo corta a
# los 90 s del DefaultTimeoutStopSec. Este script aporta lo que falta alrededor,
# igual que `homelab`: el guard de tareas largas y el quiesce de Docker.
#
# Documentado en el vault: sistema/Servidor/Auto-update.md

set -uo pipefail

TARGET="${1:-host}"
VMID="${VMID:-100}"
DOCKER_STOP_TIMEOUT="${DOCKER_STOP_TIMEOUT:-60}"
NOTIFY="/home/anon/docker/scripts/notify.sh"

log() { echo "$(date '+%F %T') $*"; logger -t homelab-reboot -- "$*"; }

# Ejecuta un comando adentro de la VM por el guest agent de QEMU (`agent: 1` en
# la config de la 100, qemu-guest-agent activo adentro). Se usa el agente y no
# SSH a propósito: el hipervisor no necesita llave hacia la VM, que es una
# puerta menos. Devuelve el JSON crudo de `qm guest exec`; lo que se busca son
# marcas puestas por el propio comando, no un parseo fino.
#
# El error de `qm` se registra, no se descarta: tragárselo con 2>/dev/null deja
# un "no se pudo" sin causa a las tres de la mañana, que es exactamente lo que
# no sirve.
in_vm() {
    local timeout="$1" cmd="$2" out rc errfile
    errfile=$(mktemp)
    out=$(qm guest exec "$VMID" --timeout "$timeout" -- /bin/bash -c "$cmd" 2>"$errfile")
    rc=$?
    if [ "$rc" -ne 0 ]; then
        log "guest agent: el comando falló (rc=$rc) — $(head -c 300 "$errfile" | tr '\n' ' ')"
    fi
    rm -f "$errfile"
    printf '%s' "$out"
    return "$rc"
}

# Mismo criterio que la Fase 0 del actualizador y que `homelab`: no cortar por la
# mitad un backup ni una actualización. Si hay algo corriendo no se reinicia y
# listo — el próximo auto-update ve el kernel todavía pendiente y lo reprograma.
guard_busy() {
    local busy
    busy=$(in_vm 30 'systemctl is-active --quiet restic-backup.service && echo BUSY-restic
systemctl is-active --quiet auto-update.service && echo BUSY-update')

    if printf '%s' "$busy" | grep -q 'BUSY-'; then
        log "abortado: hay tareas largas corriendo en la VM. El próximo auto-update lo reprograma."
        exit 0
    fi
    log "guard: no hay backup ni actualización en curso"
}

# Avisar ANTES de tocar nada: es un reinicio sin nadie mirando, y el mensaje
# tiene que salir mientras la VM todavía está entera.
# notify.sh nunca falla a propósito (un aviso caído no debe abortar nada), así
# que su código de salida no dice si Telegram aceptó el mensaje: lo que lo dice
# es que haya escrito algo por stderr, y eso llega en el `err-data` del agente.
#
# > [!danger] Por QMP solo viaja ASCII
# > El mensaje va en base64 y se decodifica adentro de la VM. Mandar el emoji
# > del título tal cual cuelga el comando QMP `guest-exec` ("got timeout") y
# > **deja el canal del agente inservible por varios minutos**, así que el paso
# > siguiente —el quiesce— también falla, con un "QEMU guest agent is not
# > running" que no tiene nada que ver con el estado real del agente. Las
# > tildes no cuelgan nada pero vuelven mal codificadas.
avisar() {
    local que="$1" out cuerpo_b64 titulo_b64
    cuerpo_b64=$(printf '%s' "Kernel pendiente desde el último auto-update. Guard OK (sin restic ni auto-update en curso); <code>docker stop -t ${DOCKER_STOP_TIMEOUT}</code> y reboot. Al volver, <code>docker-stacks.service</code> levanta los stacks." | base64 -w0)
    titulo_b64=$(printf '%s' "🔄 <b>homelab-reboot</b> — ${que}" | base64 -w0)

    out=$(in_vm 60 "printf %s ${cuerpo_b64} | base64 -d | ${NOTIFY} \"\$(printf %s ${titulo_b64} | base64 -d)\"")

    if printf '%s' "$out" | grep -q 'err-data'; then
        log "el aviso a Telegram dio problemas: $(printf '%s' "$out" | tr '\n' ' ' | head -c 200)"
    elif printf '%s' "$out" | grep -q '"exitcode" : 0'; then
        log "aviso mandado a Telegram"
    else
        log "no se pudo mandar el aviso a Telegram; sigo igual"
    fi
}

# Parar los contenedores a mano les da 60 s reales. Sin esto el SIGTERM les llega
# recién desde systemd al apagar la VM, con el default de Docker: 10 s. Importa
# para las bases de datos (Immich).
# Quedan marcados como detenidos a mano, así que `restart: unless-stopped` no los
# levanta al volver: de eso se encarga docker-stacks.service en cada boot.
# La salida se captura en una variable y DESPUÉS se busca la marca. Encadenar
# `in_vm ... | grep -q` mete el `qm` en un pipeline, y con `pipefail` cualquier
# cosa que le pase a `qm` —incluido el SIGPIPE de un grep que ya encontró lo que
# buscaba— se lee como "no se pudo parar Docker" aunque los contenedores hayan
# quedado detenidos.
quiesce_docker() {
    local out
    log "parando contenedores en la VM (hasta ${DOCKER_STOP_TIMEOUT}s cada uno)…"
    out=$(in_vm 600 'running=$(docker ps -q)
if [ -n "$running" ]; then docker stop -t '"$DOCKER_STOP_TIMEOUT"' $running >/dev/null; fi
echo QUIESCED')

    if printf '%s' "$out" | grep -q QUIESCED; then
        log "contenedores detenidos"
    else
        log "no se pudo parar Docker por el guest agent; sigo igual (systemd los baja con 10 s)"
    fi
}

case "$TARGET" in
    host)
        log "reinicio programado del hipervisor: arranca"
        guard_busy
        avisar "Proxmox (host + invitados)"
        quiesce_docker
        log "reiniciando el hipervisor (pve-guests baja los invitados en orden inverso al arranque)"
        systemctl reboot
        ;;
    vm)
        # Solo la VM tenía kernel nuevo: no hay motivo para bajar la casa entera.
        # El DNS y la VPN son LXC del hipervisor y ni se enteran.
        log "reinicio programado de la VM ${VMID}: arranca"
        guard_busy
        avisar "VM ${VMID}"
        quiesce_docker
        log "reiniciando la VM ${VMID} (shutdown gracioso por guest agent + arranque)"
        qm reboot "$VMID"
        # `qm reboot` vuelve antes de que la VM haya terminado de arrancar, así
        # que "volvió" no se declara hasta que el guest agent conteste. Los 20 s
        # de gracia son para no darle la mano al agente viejo, el de antes del
        # apagado.
        sleep 20
        for _ in $(seq 1 60); do
            if qm guest cmd "$VMID" ping >/dev/null 2>&1; then
                log "VM ${VMID} de vuelta (guest agent respondiendo)"
                exit 0
            fi
            sleep 5
        done
        log "la VM ${VMID} no contestó en 5 minutos después del reinicio: revisar"
        exit 1
        ;;
    *)
        log "destino desconocido: '$TARGET' (esperaba host|vm)"
        exit 2
        ;;
esac
