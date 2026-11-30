#!/usr/bin/env bash
# ============================================================
# setup.sh — Instalación one-time del sistema de auto-update
# Ejecutar con: sudo ./setup.sh
# ============================================================
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "Error: Este script debe ejecutarse con sudo."
    echo "Uso: sudo $0"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_USER="${SUDO_USER:-anon}"

echo "═══════════════════════════════════════"
echo "  Setup: Auto-Update Infrastructure"
echo "═══════════════════════════════════════"

# 1. Verificar dependencias
echo "[1/5] Verificando dependencias..."
for cmd in dig docker ssh git; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "  Instalando $cmd..."
        case "$cmd" in
            dig) apt-get install -y -qq dnsutils ;;
            *) echo "  ERROR: $cmd no encontrado. Instalarlo manualmente." && exit 1 ;;
        esac
    else
        echo "  ✓ $cmd"
    fi
done

# 2. Sudoers para apt sin password
echo "[2/5] Configurando sudoers para apt..."
cat > /etc/sudoers.d/auto-update << EOF
# Permitir al usuario $REAL_USER ejecutar apt sin contraseña (para auto-update)
#
# env_keep: apt necesita DEBIAN_FRONTEND=noninteractive para no colgarse en un
# prompt. Sin esta línea sudo la rechaza y el upgrade no corre — así estuvo la
# Fase 2 entre el 2026-07-05 y el 2026-07-26 ("sorry, you are not allowed to set
# the following environment variables"). Se preserva del entorno del script (que
# la exporta) en vez de habilitar el tag SETENV, que dejaría poner CUALQUIER
# variable delante de apt-get. Ver sudoers(5), opción env_keep.
Defaults:$REAL_USER env_keep += "DEBIAN_FRONTEND"

# Líneas EXACTAS, sin comodines. Con 'apt-get update*' sudo aceptaba cualquier
# argumento, y apt-get con '-o' ejecuta comandos arbitrarios como root (p. ej.
# '-o APT::Update::Pre-Invoke::=sh'): era un root sin contraseña para anon.
# Tienen que coincidir carácter por carácter con lo que corre auto-update.sh
# (Fases 2 y 5, y APT_CONFFILE_OPTS); si se cambian allá, cambiarlas acá. En los
# argumentos, ':' y '=' van escapados (sudoers(5), "Command line arguments").
#
# autoremove/clean: la limpieza de la Fase 5 (kernels viejos y cache de .deb);
# 'autoremove --dry-run -qq' es la sonda con la que la Fase 5 comprueba el sudoers.
Cmnd_Alias AUTO_UPDATE_APT = /usr/bin/apt-get update -qq, \\
    /usr/bin/apt-get upgrade --with-new-pkgs -y -qq -o Dpkg\:\:Options\:\:\=--force-confdef -o Dpkg\:\:Options\:\:\=--force-confold, \\
    /usr/bin/apt-get autoremove -y -qq, \\
    /usr/bin/apt-get autoremove --dry-run -qq, \\
    /usr/bin/apt-get clean
$REAL_USER ALL=(root) NOPASSWD: AUTO_UPDATE_APT
EOF
chmod 440 /etc/sudoers.d/auto-update
# Validar sintaxis
if ! visudo -cf /etc/sudoers.d/auto-update >/dev/null 2>&1; then
    echo "  ERROR: Sudoers inválido, eliminando..."
    rm -f /etc/sudoers.d/auto-update
    exit 1
fi
echo "  ✓ Sudoers configurado"

# 3. Hacer ejecutables los scripts que corre systemd
echo "[3/5] Configurando permisos..."
chmod +x "${SCRIPT_DIR}/auto-update.sh" "${SCRIPT_DIR}/notify-update-failure.sh"
echo "  ✓ auto-update.sh y notify-update-failure.sh marcados como ejecutables"

# 4. Instalar systemd service + timer
echo "[4/5] Instalando systemd service y timer..."

cat > /etc/systemd/system/auto-update.service << EOF
[Unit]
Description=Automated Infrastructure Update
After=network-online.target
Wants=network-online.target
# Sin Conflicts=restic-backup.service: esa directiva DETIENE la otra unidad al
# arrancar (systemd.unit(5)), o sea que el update mataba al backup en curso. La
# exclusión la hacen los dos scripts con flock sobre
# ~/docker/backups/.mantenimiento.lock, y el que llega segundo espera.

[Service]
Type=oneshot
ExecStart=${SCRIPT_DIR}/auto-update.sh
User=${REAL_USER}
Nice=10
StandardOutput=journal
StandardError=journal
# 2h = hasta 60 min esperando el lock del backup + la corrida (~15 min).
TimeoutStartSec=2h
EOF

# OnCalendar se interpreta en la zona horaria de la VM (America/Argentina, -03).
cat > /etc/systemd/system/auto-update.timer << EOF
[Unit]
Description=Run Infrastructure Update Weekly (Sun 06:00 hora local)

[Timer]
OnCalendar=Sun *-*-* 06:00:00
Persistent=true
RandomizedDelaySec=10min

[Install]
WantedBy=timers.target
EOF

# Aviso cuando la corrida se corta sin reporte propio (timeout, señal, exit 2).
# Drop-in y no dentro de la unidad, igual que notify.conf de restic-backup.
mkdir -p /etc/systemd/system/auto-update.service.d
cat > /etc/systemd/system/auto-update.service.d/notify-failure.conf << EOF
# ExecStopPost corre siempre, incluso si auto-update.sh revienta o lo mata el
# TimeoutStartSec. notify-update-failure.sh solo avisa si el script no llegó a
# mandar su propio reporte.
[Service]
ExecStopPost=${SCRIPT_DIR}/notify-update-failure.sh
EOF

systemctl daemon-reload
systemctl enable auto-update.timer
systemctl start auto-update.timer

echo "  ✓ Timer habilitado"
echo "  Próxima ejecución:"
systemctl list-timers auto-update.timer --no-pager 2>/dev/null | tail -2

# 5. Resumen
echo ""
echo "═══════════════════════════════════════"
echo "  Setup completado"
echo "═══════════════════════════════════════"
echo ""
echo "Comandos útiles:"
echo "  Ver timer:       systemctl list-timers auto-update.timer"
echo "  Ejecutar ahora:  ${SCRIPT_DIR}/auto-update.sh"
echo "  Dry-run:         ${SCRIPT_DIR}/auto-update.sh --dry-run"
echo "  Ver logs:        journalctl -u auto-update.service -f"
echo "  Desactivar:      sudo systemctl disable auto-update.timer"
echo ""
