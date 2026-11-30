#!/bin/bash
# Reporta a Telegram el resultado de restic-backup.service, en castellano y corto.
#
# Lo llama systemd via ExecStopPost, asi que corre SIEMPRE: cuando el backup
# termina bien y cuando revienta. Systemd nos pasa el resultado en el entorno:
#   SERVICE_RESULT  -> "success" si salio todo bien
#   EXIT_STATUS     -> codigo de salida de backup.sh
#   INVOCATION_ID   -> id de ESTA corrida, para pescar sus lineas del journal
#
# El mensaje se arma leyendo el journal de la corrida: cuanto se agrego, cuantos
# archivos cambiaron y si cada repo (B2 y PC local) quedo verificado. Si algo
# falla, va el final crudo del log adentro de una cita plegable, para no tapar
# la pantalla del telefono.
#
# No toca /etc/restic/backup.sh: se cuelga de systemd por afuera.
set -uo pipefail

NOTIFY="/home/anon/docker/scripts/notify.sh"
[ -x "$NOTIFY" ] || exit 0

resultado="${SERVICE_RESULT:-desconocido}"
codigo="${EXIT_STATUS:-?}"

# Texto de afuera (logs) -> seguro para parse_mode=HTML.
tg_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# Fecha en castellano sin depender del locale: bajo systemd no hay LANG y `date`
# contestaria en ingles.
DIAS=(domingo lunes martes miércoles jueves viernes sábado)
MESES=(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre)
fecha_amena() {
	printf '%s %s de %s, %s' \
		"${DIAS[$(date +%w)]}" "$(date +%-d)" "${MESES[$(( $(date +%-m) - 1 ))]}" "$(date +%H:%M)"
}

# "811.741 MiB" -> "811,7 MiB". Si no matchea, devuelve lo que vino.
#
# LC_ALL=C no es decorativo: restic escribe el numero con punto decimal y awk
# lo PARSEA segun el locale. Con es_AR (punto = separador de miles) "811.741"
# se lee como 811 y el mensaje decia "811,0 MiB".
tamano_lindo() {
	LC_ALL=C awk '{ if ($1 ~ /^[0-9.]+$/) { printf "%.1f %s", $1, $2 } else { print } }' \
		<<< "$1" | tr '.' ','
}

# Las lineas que dejo esta corrida concreta, no las de la anterior.
if [ -n "${INVOCATION_ID:-}" ]; then
	log=$(journalctl "_SYSTEMD_INVOCATION_ID=${INVOCATION_ID}" --no-pager -o cat 2>/dev/null)
else
	log=$(journalctl -u restic-backup.service -n 200 --no-pager -o cat 2>/dev/null)
fi

# --- Que dijo la corrida -------------------------------------------------
duracion=$(grep -oP 'Backup finalizado exitosamente en \K.*?(?=\.)' <<< "$log" | tail -1)

# "Files:  613 new,  921 changed, 32516 unmodified" (la primera pasada, la de B2)
nuevos=$(grep -m1 -oP 'Files:\s+\K[0-9]+' <<< "$log")
cambiados=$(grep -m1 -oP 'Files:.*?,\s+\K[0-9]+(?= changed)' <<< "$log")

# "Added to the repository: 811.741 MiB (283.124 MiB stored)"
agregado=$(grep -m1 -oP 'Added to the repository: \K[0-9.]+ [KMGT]iB' <<< "$log")
subido=$(grep -m1 -oP 'Added to the repository:.*\(\K[0-9.]+ [KMGT]iB(?= stored)' <<< "$log")

# "processed 34050 files, 214.497 GiB in 0:14"
total=$(grep -m1 -oP 'processed [0-9]+ files, \K[0-9.]+ [KMGT]iB' <<< "$log")

# Por destino: snapshot guardado y porcentaje leído por el check. Se asocia por
# el "Iniciando backup a X" que precede a cada pasada, no por posición: si B2
# falla, el primer "snapshot … saved" es el de la PC.
por_destino=$(awk '
	/Iniciando backup a B2/       { d = "B2" }
	/Iniciando backup a PC local/ { d = "PC local" }
	match($0, /snapshot [0-9a-f]+ saved/) { snap[d] = substr($0, RSTART + 9, RLENGTH - 15) }
	match($0, /read [0-9.]+% of data packs/) { pct[d] = substr($0, RSTART + 5, RLENGTH - 19) }
	END { for (k in snap) print k "|" snap[k] "|" pct[k] }
' <<< "$log")

# $1 = destino en "Backup a … completado", $2 = repo en "Repo … verificado"
estado_repo() {
	local snap pct
	snap=$(awk -F'|' -v d="$1" '$1 == d { print $2 }' <<< "$por_destino")
	pct=$(awk -F'|' -v d="$1" '$1 == d { print $3 }' <<< "$por_destino")
	if grep -q "Repo $2 verificado" <<< "$log"; then
		printf 'snapshot <code>%s</code> · check %sOK ✅' "${snap:-?}" "${pct:+${pct/./,} }"
	elif grep -q "Backup a $1 completado" <<< "$log"; then
		printf 'snapshot <code>%s</code> · ⚠️ check falló' "${snap:-?}"
	else
		printf '❌ sin snapshot'
	fi
}

# Lo que backup.sh marcó como AVISO/ERROR sin cortar la corrida: un dump que
# falló, la PC que no contesta, archivos que restic no pudo leer. Sin esto una
# corrida "exitosa" con B2 bien tapaba todo lo demás. `awk` saca duplicados
# (backup.sh escribe cada linea por stdout y por logger).
avisos=$(grep -oP '(AVISO|ERROR): .*' <<< "$log" | awk '!visto[$0]++')

# Dumps: los "→ … completado" contra los "→ AVISO/ERROR" (uno por base).
dumps_ok=$(grep -cE '→ Dump de .* completado' <<< "$log")
dumps_mal=$(grep -cE '→ (AVISO|ERROR):' <<< "$log")

# --- El mensaje ----------------------------------------------------------
if [ "$resultado" = "success" ]; then
	titulo="💾 <b>restic</b> — OK"
	[ -n "$avisos" ] && titulo="💾 <b>restic</b> — OK, con avisos"
	{
		printf '<i>%s' "$(fecha_amena)"
		[ -n "$duracion" ] && printf ' · %s' "$duracion"
		printf '</i>\n'

		printf '<blockquote>'
		printf '☁️ <b>B2</b> — %s\n' "$(estado_repo 'B2' 'B2')"
		printf '🏠 <b>PC local</b> — %s\n' "$(estado_repo 'PC local' 'local')"
		if [ "$dumps_mal" -eq 0 ]; then
			printf '🗄️ <b>Dumps</b> — %s/%s OK' "$dumps_ok" "$dumps_ok"
		else
			printf '🗄️ <b>Dumps</b> — %s OK · ❌ %s' "$dumps_ok" "$dumps_mal"
		fi
		printf '</blockquote>\n'

		# Estadísticas de la primera pasada (B2); la de la PC es la misma data.
		if [ -n "$nuevos" ] || [ -n "$cambiados" ]; then
			printf '🆕 %s nuevos · %s modificados\n' "${nuevos:-0}" "${cambiados:-0}"
		fi
		if [ -n "$agregado" ]; then
			printf '📦 +%s' "$(tamano_lindo "$agregado")"
			[ -n "$subido" ] && printf ' (%s almacenados)' "$(tamano_lindo "$subido")"
			printf '\n'
		fi
		[ -n "$total" ] && printf '🗃️ %s procesados\n' "$(tamano_lindo "$total")"

		if [ -n "$avisos" ]; then
			printf '\n<b>Avisos</b>\n'
			printf '%s\n' "$avisos" | tg_escape | sed 's/^/⚠️ /'
		fi
	} | "$NOTIFY" "$titulo"
	exit 0
fi

# --- Salio mal -----------------------------------------------------------
titulo="🔴 <b>restic</b> — falló"
{
	printf '<i>%s · %s, exit %s</i>\n' "$(fecha_amena)" "$resultado" "$codigo"
	printf '<blockquote>'
	printf '☁️ <b>B2</b> — %s\n' "$(estado_repo 'B2' 'B2')"
	printf '🏠 <b>PC local</b> — %s' "$(estado_repo 'PC local' 'local')"
	printf '</blockquote>\n'
	printf '<blockquote expandable><b>Últimas 20 líneas</b>\n'
	printf '%s' "$log" | tail -20 | tg_escape
	printf '</blockquote>\n'
	printf '<code>journalctl -u restic-backup.service -e</code>\n'
} | "$NOTIFY" "$titulo"

exit 0
