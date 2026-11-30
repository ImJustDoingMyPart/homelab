#!/bin/bash
# Avisa a Telegram cuando auto-update.service se corta SIN haber mandado su
# propio reporte. Lo llama systemd via ExecStopPost (drop-in que instala
# setup.sh), así que corre siempre, termine como termine.
#
# auto-update.sh manda el reporte él mismo y después sale con 0 (todo bien) o 1
# (con errores, ya reportados). Todo lo demás es una corrida que no llegó a
# reportar: exit 2 (falta una variable en update.env), el TimeoutStartSec que la
# mata, una señal, un core dump. systemd pasa el resultado en el entorno
# (systemd.exec(5), "Environment Variables in Spawned Processes"):
#   SERVICE_RESULT  -> success, exit-code, timeout, signal, core-dump, ...
#   EXIT_STATUS     -> código de salida o nombre de la señal
#   INVOCATION_ID   -> id de esta corrida, para pescar sus líneas del journal
set -uo pipefail

NOTIFY="/home/anon/docker/scripts/notify.sh"
[ -x "$NOTIFY" ] || exit 0

resultado="${SERVICE_RESULT:-desconocido}"
codigo="${EXIT_STATUS:-?}"

[ "$resultado" = "success" ] && exit 0
[ "$resultado" = "exit-code" ] && [ "$codigo" = "1" ] && exit 0

tg_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

if [ -n "${INVOCATION_ID:-}" ]; then
	log=$(journalctl "_SYSTEMD_INVOCATION_ID=${INVOCATION_ID}" --no-pager -o cat 2>/dev/null)
else
	log=$(journalctl -u auto-update.service -n 50 --no-pager -o cat 2>/dev/null)
fi

{
	printf '<i>%s, exit %s · la corrida se cortó antes de mandar su reporte</i>\n' \
		"$(printf '%s' "$resultado" | tg_escape)" "$(printf '%s' "$codigo" | tg_escape)"
	printf '<blockquote expandable><b>Últimas 20 líneas</b>\n'
	printf '%s' "$log" | tail -20 | tg_escape
	printf '</blockquote>\n'
	printf '<code>journalctl -u auto-update.service -e</code>\n'
} | "$NOTIFY" "🔴 <b>auto-update</b> — se cortó"

exit 0
