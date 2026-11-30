#!/bin/sh
# Enciende y apaga Frigate siguiendo la presencia de la camara en la LAN.
# La camara solo esta enchufada de a ratos: tenerla como unica senal evita
# dejar Frigate corriendo (y comiendo CPU) las 20 horas que esta apagada.

CAM_HOST=192.168.0.60
CAM_PORT=554          # RTSP: responde solo cuando la camara termino de bootear
POLL=30               # segundos entre sondeos
GRACE_TICKS=30        # 30 x 30s = 15 min de ausencia antes de apagar

PROJ=/home/anon/docker/frigate
HOLD=$PROJ/.hold      # si existe, Frigate queda encendido pase lo que pase
COMPOSE="docker compose -f $PROJ/compose.yml"
SERVICES="frigate mosquitto frigate-notify"

log() { echo "$(date '+%F %T') $*"; }

cam_up()     { nc -z -w 3 "$CAM_HOST" "$CAM_PORT" 2>/dev/null; }
is_running() { [ "$(docker inspect -f '{{.State.Running}}' frigate 2>/dev/null)" = "true" ]; }

start_frigate() {
	log "camara en $CAM_HOST:$CAM_PORT -> encendiendo Frigate"
	# shellcheck disable=SC2086
	$COMPOSE up -d $SERVICES
}

stop_frigate() {
	log "camara ausente hace $((GRACE_TICKS * POLL / 60)) min -> apagando Frigate"
	# shellcheck disable=SC2086
	$COMPOSE stop $SERVICES
}

log "vigilante iniciado (sondeo cada ${POLL}s, gracia $((GRACE_TICKS * POLL / 60)) min)"

fails=0
while :; do
	if [ -f "$HOLD" ]; then
		fails=0
		is_running || start_frigate
	elif cam_up; then
		fails=0
		is_running || start_frigate
	else
		fails=$((fails + 1))
		if is_running && [ "$fails" -ge "$GRACE_TICKS" ]; then
			stop_frigate
		fi
	fi
	sleep "$POLL"
done
