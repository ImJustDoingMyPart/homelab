#!/bin/bash
# Manda un mensaje a Telegram. Lo usan auto-update.sh y el backup de Restic.
#
#   notify.sh "titulo"            -> el cuerpo se lee de stdin
#   echo "cuerpo" | notify.sh "titulo"
#
# El mensaje va con parse_mode=HTML, que es el unico formato que Telegram
# entiende de verdad (el Markdown "de toda la vida" con # y ** NO existe acá:
# se veria literal). Quien llama arma el HTML; para meter texto de afuera
# —logs, mensajes de error— hay que escaparlo antes con tg_escape.
#
# Etiquetas admitidas: b, i, u, s, a, code, pre, blockquote (y poco mas), y hay
# que escapar < > & que no sean parte de una etiqueta:
#   https://core.telegram.org/bots/api#html-style
#
# TELEGRAM_CHATID admite VARIOS destinos separados por espacios o comas, para
# mandarle la misma novedad a otra persona sin que se arme su propio bot:
#   TELEGRAM_CHATID="1418192704 -1001234567890"
#
# El token vive en notify.env, que esta
# fuera del Git-Ops a proposito.
#
# NUNCA falla: si Telegram rechaza el HTML reintenta en texto plano, y si aun
# asi no sale, lo registra y devuelve 0. Un aviso caido no debe abortar un
# backup ni una actualizacion.
set -uo pipefail

ENV_FILE="$(dirname "$(readlink -f "$0")")/notify.env"

# Escapa texto que viene de afuera para que Telegram no lo lea como etiquetas.
# Se exporta para que los scripts que hacen `source` de este archivo la tengan;
# los que lo invocan como comando la definen igual (es una linea).
tg_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# Quita las etiquetas para el reintento en texto plano.
tg_strip() {
	sed -e 's/<[^>]*>//g' \
	    -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&quot;/"/g' -e 's/&#39;/'"'"'/g' \
	    -e 's/&amp;/\&/g'
}

# Si a alguien le sirve solo el escapador: `. notify.sh` no ejecuta el envio.
# (No es el caso hoy, pero evita sorpresas si mañana se hace.)
if [ "${BASH_SOURCE[0]}" != "${0}" ]; then
	return 0
fi

if [ ! -r "$ENV_FILE" ]; then
	echo "notify: no puedo leer $ENV_FILE" >&2
	exit 0
fi
# shellcheck disable=SC1090
. "$ENV_FILE"

if [ -z "${TELEGRAM_TOKEN:-}" ] || [ -z "${TELEGRAM_CHATID:-}" ]; then
	echo "notify: faltan TELEGRAM_TOKEN o TELEGRAM_CHATID en $ENV_FILE" >&2
	exit 0
fi

titulo="${1:-Servidor}"
cuerpo="$(cat)"

texto="$(printf '%s\n\n%s' "$titulo" "$cuerpo")"

# Telegram corta a los 4096 caracteres (sendMessage > text). Recortamos por
# renglon para no partir una etiqueta al medio, con margen de sobra.
if [ "${#texto}" -gt 3800 ]; then
	recorte="$(printf '%s' "$texto" | head -c 3700 | sed '$d')"
	# Si todo era un solo renglon larguisimo, sed lo borra: mejor cortar crudo.
	[ -z "$recorte" ] && recorte="$(printf '%s' "$texto" | head -c 3700)"
	texto="${recorte}"$'\n\n'"<i>…mensaje recortado.</i>"
fi

# Un POST. $2 vacio = texto plano (sin parse_mode).
enviar() {
	local chat="$1" cuerpo_msg="$2" modo="${3:-}"
	local -a args=(
		--data-urlencode "chat_id=${chat}"
		--data-urlencode "text=${cuerpo_msg}"
		--data-urlencode 'link_preview_options={"is_disabled":true}'
	)
	[ -n "$modo" ] && args+=(--data-urlencode "parse_mode=${modo}")
	curl -sS --max-time 20 \
		-X POST "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" \
		"${args[@]}" 2>&1
}

fallo=0
# Sin comillas a proposito: es la lista de destinos, se quiere el split.
# shellcheck disable=SC2086
for chat in ${TELEGRAM_CHATID//,/ }; do
	[ -z "$chat" ] && continue

	respuesta=$(enviar "$chat" "$texto" "HTML")
	case "$respuesta" in
		*'"ok":true'*) continue ;;
	esac

	# El HTML no le gusto (etiqueta mal cerrada, algo sin escapar...). Antes de
	# perder el aviso, va el mismo texto sin formato.
	echo "notify: Telegram rechazo el HTML para ${chat}: ${respuesta:0:200}" >&2
	respuesta=$(enviar "$chat" "$(printf '%s' "$texto" | tg_strip)" "")
	case "$respuesta" in
		*'"ok":true'*) continue ;;
		*)
			# Sin el token en el log.
			echo "notify: Telegram rechazo el mensaje para ${chat}: ${respuesta:0:200}" >&2
			fallo=1
			;;
	esac
done

[ $fallo -eq 1 ] && echo "notify: hubo destinos sin avisar" >&2
exit 0
