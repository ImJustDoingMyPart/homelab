#!/usr/bin/env bash
# ============================================================
# ipv6-off.sh — Saca el IPv6 de internet de la interfaz de LAN
# Ejecutar con: sudo ./ipv6-off.sh [interfaz]
# ============================================================
# Por que existe:
#   La LAN tenia IPv6 nativo del ISP, pero el prefijo se renegocia cada vez
#   que se recarga la config del router: ninguna direccion v6 se puede
#   escribir en una config porque muere en el proximo reload. Sin
#   direcciones estables no hay forma de gestionarlo (ni RDNSS hacia el
#   resolver, ni reglas de firewall, ni vhosts). Se decide apagarlo.
#
# Que hace, y que NO hace:
#   Deja de aceptar Router Advertisements y borra las direcciones globales
#   de la interfaz de LAN. NO desactiva el stack IPv6 entero
#   (`disable_ipv6=1`), a proposito:
#     - `::1` sigue vivo, asi que nada que haga bind a `::` se rompe
#       (sshd, Caddy y Docker escuchan ahi sin ListenAddress explicito). El
#       template Debian de los LXC ademas trae Postfix escuchando en
#       `[::1]:25`, asi que apagar `lo` rompe algo real.
#     - La interfaz de la VPN conserva su IPv6 interna, que no tiene nada
#       que ver con la del ISP. Apagar el stack entero romperia la malla.
#       Hoy eso es `wt0` (NetBird, ULA `fd6e:...`) en el LXC 103; antes era
#       `tailscale0`, que ya no existe en ningun nodo (2026-07-29).
#
# Es idempotente y reversible: borrar el drop-in y reiniciar la red.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
	echo "Error: este script debe ejecutarse con sudo."
	echo "Uso: sudo $0 [interfaz]"
	exit 1
fi

# La interfaz de LAN = por donde sale la ruta por defecto de IPv4.
IFACE="${1:-$(ip -o -4 route show default | awk '{print $5}' | head -1)}"

if [ -z "${IFACE}" ] || ! ip link show "${IFACE}" >/dev/null 2>&1; then
	echo "Error: no pude determinar la interfaz de LAN (probe: '${IFACE}')."
	echo "Pasala a mano: sudo $0 eth0"
	exit 1
fi

# Guarda: nunca la interfaz de la VPN. Su IPv6 es interna de la malla y
# apagarla la rompe. `wt0` es NetBird; `tailscale0` queda por si alguna vez
# se corre este script sobre un nodo viejo que todavia lo tenga.
case "${IFACE}" in
wt0 | tailscale0)
	echo "Error: no se toca ${IFACE} (interfaz de la VPN)."
	exit 1
	;;
esac

echo "Interfaz de LAN: ${IFACE}"
echo

DROPIN="/etc/sysctl.d/99-no-ipv6-lan.conf"
echo "[1/3] Escribiendo ${DROPIN}"
cat > "${DROPIN}" << EOF
# IPv6 del ISP apagado a proposito (2026-07-27): el prefijo rota en cada
# reload del router, asi que no hay direcciones estables que gestionar.
# Ver "Plan de consolidacion de red" en el vault.
#
# Solo la interfaz de LAN. El stack IPv6 sigue vivo para ::1 y para la
# IPv6 interna de la VPN (wt0, NetBird).
net.ipv6.conf.${IFACE}.accept_ra = 0
net.ipv6.conf.${IFACE}.autoconf = 0
EOF

echo "[2/3] Aplicando"
sysctl -q -p "${DROPIN}"

echo "[3/3] Borrando direcciones globales que quedaron de los RA previos"
borradas=0
while read -r addr; do
	[ -n "${addr}" ] || continue
	echo "  - ${addr}"
	ip -6 addr del "${addr}" dev "${IFACE}" 2>/dev/null && borradas=$((borradas + 1)) || true
done < <(ip -6 -o addr show dev "${IFACE}" scope global 2>/dev/null | awk '{print $4}')

[ "${borradas}" -eq 0 ] && echo "  (ninguna: ya estaba limpio)"

echo
echo "Estado final de ${IFACE}:"
ip -6 -o addr show dev "${IFACE}" 2>/dev/null | awk '{print "  " $4 " (" $NF ")"}' \
	|| echo "  (sin direcciones IPv6)"
echo
echo "Nota: hasta que el router deje de mandar RA, la ruta por defecto v6"
echo "puede seguir figurando un rato hasta que expire. Sin direccion global"
echo "de origen ya no se usa."
