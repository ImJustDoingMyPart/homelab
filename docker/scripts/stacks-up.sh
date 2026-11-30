#!/usr/bin/env bash
# ============================================================
# stacks-up.sh — Levanta los stacks Docker del homelab
# ============================================================
# Por que existe:
#   Todos los compose.yml usan `restart: unless-stopped`. El quiesce de
#   `homelab off/reboot` hace `docker stop -t 60` sobre los contenedores
#   corriendo, y eso los marca como *detenidos a mano*: Docker entonces NO
#   los vuelve a levantar en el arranque siguiente. El 2026-07-27 un reboot
#   dejo 5 de 32 contenedores arriba — solo volvio Immich, que usa
#   `restart: always`.
#
#   Este script cierra ese agujero. Lo corre docker-stacks.service en cada
#   boot, y sirve igual a mano para recuperar el server tras un incidente.
#   Es idempotente: sobre un stack ya arriba, `up -d` no hace nada.
#
# Que NO hace:
#   No toca los stacks pesados. `docker compose up -d` arranca solo el
#   profile *default*, y los servicios grandes de frigate estan
#   bajo `profiles: ["manual"]` (regla de RAM del vault). De frigate, solo el camera-watch.
#
# Uso:  ./stacks-up.sh     (como anon, que ya esta en el grupo docker)
set -uo pipefail

DOCKER_DIR="/home/anon/docker"
NOTIFY="${DOCKER_DIR}/scripts/notify.sh"

# Orden: estos van primero, el resto se descubre solo (un stack nuevo entra
# sin tocar este archivo).
#   caddy -> es el ingress de todo lo demas.
PRIMEROS=(caddy)

fallidos=()

levantar() {
	local stack="$1"
	[ -f "${DOCKER_DIR}/${stack}/compose.yml" ] || return 0
	# Stack sin servicios en el profile default: nada que levantar.
	[ -n "$(cd "${DOCKER_DIR}/${stack}" && docker compose config --services)" ] || return 0
	echo "==> ${stack}"
	# cd real: el nombre del proyecto compose sale del directorio, y los
	# contenedores existentes fueron creados asi. Con -f/--project-directory
	# se renombrarian los proyectos y quedarian huerfanos.
	if ( cd "${DOCKER_DIR}/${stack}" && docker compose up -d ); then
		return 0
	fi
	echo "!!! fallo ${stack}" >&2
	fallidos+=("${stack}")
	return 1
}

es_primero() {
	local s="$1" p
	for p in "${PRIMEROS[@]}"; do [ "$p" = "$s" ] && return 0; done
	return 1
}

# `caddy_net` esta declarada `external: true` en TODOS los compose, incluido
# el de caddy: ningun stack la crea. Si falta, no levanta nada.
if ! docker network inspect caddy_net >/dev/null 2>&1; then
	echo "==> caddy_net no existe, creandola"
	docker network create caddy_net
fi

for s in "${PRIMEROS[@]}"; do
	levantar "$s" || true
done

for d in "${DOCKER_DIR}"/*/; do
	s="$(basename "$d")"
	es_primero "$s" && continue
	levantar "$s" || true
done

if [ ${#fallidos[@]} -gt 0 ]; then
	echo "Stacks con error: ${fallidos[*]}" >&2
	if [ -x "$NOTIFY" ]; then
		printf '<code>docker compose up -d</code> falló en: <code>%s</code>\n<code>journalctl -u docker-stacks.service -b</code>\n' "${fallidos[*]}" \
			| "$NOTIFY" "🔴 <b>docker-stacks</b> — stacks sin levantar tras el boot"
	fi
	exit 1
fi

echo "OK: todos los stacks del profile default estan arriba."
exit 0
