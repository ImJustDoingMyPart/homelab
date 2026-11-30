#!/bin/bash
# ============================================================
# backup.sh — Restic a Backblaze B2 + PC local (3-2-1)
# ============================================================
# Fuente versionada en ~/docker/scripts/backup.sh. Lo que corre es la copia
# instalada como root en /etc/restic/backup.sh (lo lanza restic-backup.service):
#
#   sudo install -o root -g root -m 700 ~/docker/scripts/backup.sh /etc/restic/backup.sh
#
# Se instala y no se ejecuta desde el repo a propósito: corre como root, y un
# script de root editable por anon sería un sudo sin contraseña.
#
# Secretos en /etc/restic/b2.env (fuera del repo): credenciales de B2,
# RESTIC_PASSWORD, RESTIC_REPOSITORY, RESTIC_REPOSITORY_LOCAL y MAESTRO_PUSH_URL.
#
# El reporte a Telegram lo arma notify-restic.sh (ExecStopPost) leyendo ESTE
# log: busca literalmente "Dumps de bases de datos completados", "Backup a B2
# completado", "Repo B2 verificado", "Backup a PC local completado", "Repo local
# verificado", "Backup finalizado exitosamente en …" y las líneas "AVISO:" /
# "ERROR:". Si se cambia un texto acá, cambiarlo allá.
#
# Sin `set -e`, a propósito: cada paso decide su propio veredicto. Con `set -e`
# un `forget` fallido en B2 cortaba el script antes del backup a la PC —el
# 3-2-1 quedaba en un solo destino justo cuando algo andaba mal—, y un dump
# fallido cortaba todo antes de copiar un solo archivo.
set -uo pipefail

source /etc/restic/b2.env
export HOME="/root"

# Los dumps tienen hashes de contraseñas y tokens (Immich), y
# /mnt/archivos entero está compartido por Samba: nada de lo que escriba este
# script queda legible para otros.
umask 077

LOG_TAG="restic-backup"
DUMP_DIR="/mnt/archivos/db_dumps"
MAESTRO_PUSH_URL="${MAESTRO_PUSH_URL:-}"
START_TIME=$(date +%s)

# Mismo lock que auto-update.sh: el que llega segundo espera. Reemplaza al
# `Conflicts=` de la unidad del update, que mataba al backup en curso.
LOCK_FILE="/home/anon/docker/backups/.mantenimiento.lock"

log() { logger -t "$LOG_TAG" "$1"; echo "$(date '+%Y-%m-%d %H:%M:%S') $1"; }

avisar_maestro() {
  [ -n "$MAESTRO_PUSH_URL" ] || { log "AVISO: falta MAESTRO_PUSH_URL en b2.env, no se avisa a Maestro."; return 0; }
  curl -fsS -m 10 --retry 3 "${MAESTRO_PUSH_URL}?status=$1&msg=$2&ping=" >/dev/null || true
}

# --- Qué se respalda ---
# Directorios, no archivos sueltos: así una migración no deja nada afuera en
# silencio. /etc/systemd/system y /etc/sudoers.d son unos KB y guardan lo que
# no está en el repo (el drop-in notify.conf, las unidades y el sudoers que
# instalan los setup*.sh).
BACKUP_PATHS=(
  /mnt/archivos/
  /home/anon/docker/
  /home/anon/privado/
  /etc/restic/
  /etc/systemd/system/
  /etc/sudoers.d/
)
BACKUP_EXCLUDES=(
  --exclude='/home/anon/docker/*/data/cache'
)
BACKUP_TAGS=(--tag archivos --tag config)

# Retención. --group-by host y no el default (host,paths): con el default,
# cambiar la lista de rutas abre un grupo nuevo y el último snapshot del grupo
# viejo queda FUERA de la política para siempre. Así quedó uno del 2026-02-19
# (solo /mnt/archivos, 82 GiB) hasta que se cambió esto.
FORGET_ARGS=(--group-by host --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune --cleanup-cache)

# Si otro proceso de restic tiene el repo, esperar en vez de fallar al toque.
LOCK_WAIT=(--retry-lock 10m)

exec 9>>"$LOCK_FILE"
if ! flock -n 9; then
  log "Hay una actualización en curso: espero hasta 60 min a que termine..."
  if ! flock -w 3600 9; then
    log "ERROR: la actualización no terminó en 60 min. No se respalda."
    avisar_maestro down UPDATE_RUNNING
    exit 1
  fi
fi

# --- Dumps de bases de datos ---
# Cada dump se escribe a .tmp y se renombra solo si salió bien: si uno falla,
# el snapshot conserva el dump anterior en vez de quedarse sin ninguno.
DUMP_FAIL=()

dump_pg() {  # nombre, contenedor, comando dentro del contenedor
  local name="$1" ctr="$2"; shift 2
  local out="$DUMP_DIR/$name.sql.gz"
  if ! docker ps --format '{{.Names}}' | grep -qx "$ctr"; then
    log "  → AVISO: $ctr no está corriendo, se conserva el dump anterior de $name."
    DUMP_FAIL+=("$name")
    return
  fi
  if docker exec "$ctr" "$@" | gzip > "$out.tmp"; then
    mv -f "$out.tmp" "$out"
    log "  → Dump de $name completado."
  else
    rm -f "$out.tmp"
    log "  → ERROR: falló el dump de $name, se conserva el anterior."
    DUMP_FAIL+=("$name")
  fi
}

log "Creando dumps de bases de datos..."
mkdir -p "$DUMP_DIR"
# umask cubre lo nuevo; esto corrige lo que quedó de antes con 644.
chmod -R go-rwx "$DUMP_DIR"
dump_pg     "Immich PostgreSQL" immich_postgres pg_dumpall -U postgres

if [ ${#DUMP_FAIL[@]} -eq 0 ]; then
  log "Dumps de bases de datos completados."
else
  log "AVISO: dumps con problemas: ${DUMP_FAIL[*]}. El backup sigue igual."
fi

# --- Un repo: unlock → backup → forget → check ---
# La misma secuencia para los dos destinos. Antes eran dos bloques escritos a
# mano y ya no coincidían: el local hacía `unlock` y B2 no, que es justo el que
# se queda con locks huérfanos (ver "Backups del servidor" en el vault).
#
#   $1 = nombre en el log ("B2" / "PC local")
#   $2 = nombre del repo en "Repo … verificado" ("B2" / "local")
#   $3 = porcentaje de datos que lee el check (el check a secas solo mira la
#        estructura; --read-data-subset baja y verifica packs de verdad)
#   resto = flags de repo para restic ("" = RESTIC_REPOSITORY de b2.env)
# Devuelve 0 si el snapshot quedó guardado y el repo verificado.
repo_cycle() {
  local name="$1" repo_name="$2" subset="$3"; shift 3
  local -a r=("$@")
  local rc

  # Solo saca locks viejos (sin refrescar hace >30 min, o de un PID muerto en
  # este host); nunca uno de un proceso vivo. --remove-all queda para mano.
  restic "${r[@]}" unlock || true

  log "Iniciando backup a ${name}..."
  restic "${r[@]}" "${LOCK_WAIT[@]}" backup "${BACKUP_PATHS[@]}" "${BACKUP_TAGS[@]}" "${BACKUP_EXCLUDES[@]}"
  rc=$?
  # Un reintento solo para el exit 1 (error fatal, sin snapshot): es lo que deja
  # un corte pasajero del backend, como el 408 de b2_list_buckets al abrir el
  # repo. Los otros códigos (10 no existe, 11 lock, 12 contraseña) no se curan
  # esperando. Ver `restic backup --help`, "Exit status".
  if [ "$rc" -eq 1 ]; then
    log "AVISO: ${name}: restic salió con 1; reintento en 5 min."
    sleep 300
    restic "${r[@]}" unlock || true
    restic "${r[@]}" "${LOCK_WAIT[@]}" backup "${BACKUP_PATHS[@]}" "${BACKUP_TAGS[@]}" "${BACKUP_EXCLUDES[@]}"
    rc=$?
  fi
  case $rc in
    0) ;;
    3) log "AVISO: ${name}: algunos archivos no se pudieron leer; el snapshot se guardó igual." ;;
    *) log "ERROR: Backup a ${name} falló (restic salió con ${rc})."; return 1 ;;
  esac

  if restic "${r[@]}" "${LOCK_WAIT[@]}" forget -q "${FORGET_ARGS[@]}"; then
    log "Backup a ${name} completado."
  else
    # El snapshot ya está guardado: una poda fallida no lo invalida.
    log "Backup a ${name} completado."
    log "AVISO: ${name}: falló forget/prune; la retención se aplica en la próxima corrida."
  fi

  log "Verificando integridad del repo ${repo_name} (leyendo ${subset} de los datos)..."
  if restic "${r[@]}" "${LOCK_WAIT[@]}" check --read-data-subset="${subset}"; then
    log "Repo ${repo_name} verificado."
    return 0
  fi
  log "ERROR: Verificación del repo ${repo_name} falló."
  return 1
}

# --- Backblaze B2 ---
B2_OK=false
repo_cycle "B2" "B2" 2% && B2_OK=true

# --- PC local (SFTP) ---
# Antes de culpar a "¿PC apagada?", preguntar: si SSH no contesta, el log dice
# a qué dirección se intentó, que es lo que hay que mirar si la PC cambió de IP.
# La sonda abre el subsistema sftp —el mismo camino que usa restic— y no un
# comando: si la llave está restringida a sftp, un `ssh pc true` fallaría
# aunque la PC esté perfecta. Con stdin vacío sftp-server sale con 0.
LOCAL_OK=false
pc="${RESTIC_REPOSITORY_LOCAL#sftp:}"; pc="${pc#//}"; pc="${pc%%:*}"; pc="${pc%%/*}"
if ssh -o BatchMode=yes -o ConnectTimeout=5 -s "$pc" sftp </dev/null 2>/dev/null; then
  # 5% por LAN: gratis y rápido; B2 cobra la bajada por encima del cupo.
  repo_cycle "PC local" "local" 5% -r "$RESTIC_REPOSITORY_LOCAL" && LOCAL_OK=true
else
  log "AVISO: la PC local (${pc}) no contesta por SSH: ¿apagada o con otra IP? No se respalda ahí. $(if $B2_OK; then echo 'B2 sí se completó.'; else echo 'B2 también falló.'; fi)"
fi

# --- Cierre ---
ELAPSED=$(( $(date +%s) - START_TIME ))
DURATION="$(( ELAPSED / 60 ))m $(( ELAPSED % 60 ))s"

if $B2_OK; then
  avisar_maestro up OK
  log "Backup finalizado exitosamente en ${DURATION}."
else
  avisar_maestro down B2_FAILED
  log "Backup finalizado con errores en ${DURATION}."
  exit 1
fi
