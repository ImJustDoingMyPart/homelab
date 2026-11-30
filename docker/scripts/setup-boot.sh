#!/usr/bin/env bash
# ============================================================
# setup-boot.sh — Instalacion one-time del arranque resiliente
# Ejecutar con: sudo ./setup-boot.sh
# ============================================================
# Instala docker-stacks.service, nacido del incidente del 2026-07-27 (un
# reboot dejo 5 de 32 contenedores arriba): corre stacks-up.sh en cada boot,
# para que un `homelab reboot` no deje el server mudo. Ver stacks-up.sh.
#
# Idempotente: se puede volver a correr sin romper nada.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "Error: este script debe ejecutarse con sudo."
	echo "Uso: sudo $0"
	exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_USER="${SUDO_USER:-anon}"

echo "═══════════════════════════════════════"
echo "  Setup: arranque resiliente del homelab"
echo "═══════════════════════════════════════"

chmod +x "${SCRIPT_DIR}/stacks-up.sh"

echo "[1/2] docker-stacks.service"
cat > /etc/systemd/system/docker-stacks.service << EOF
[Unit]
Description=Levanta los stacks Docker del homelab tras el boot
Documentation=file://${SCRIPT_DIR}/stacks-up.sh
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=${REAL_USER}
ExecStart=${SCRIPT_DIR}/stacks-up.sh
TimeoutStartSec=900

[Install]
WantedBy=multi-user.target
EOF

echo "[2/2] recargando systemd y habilitando"
systemctl daemon-reload
systemctl enable docker-stacks.service

echo
echo "Listo. Estado:"
systemctl is-enabled docker-stacks.service | sed 's/^/  docker-stacks.service: /'
