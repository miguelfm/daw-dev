#!/usr/bin/env bash
# Mantén WSL aberto mentres haxa servizos deste proxecto en marcha.
set -euo pipefail
cd "$(dirname "$0")/.."

COMPOSE_ARGS=(-f compose.yaml)
if [[ -f compose.override.yaml ]]; then
    COMPOSE_ARGS+=(-f compose.override.yaml)
fi

# Bloqueo illado por usuario e proxecto para evitar colisións entre copias ou contas.
LOCK_BASE="${XDG_RUNTIME_DIR:-/tmp}"
[[ -d $LOCK_BASE && -w $LOCK_BASE ]] || LOCK_BASE=/tmp
PROJ_HASH=$(printf '%s' "$PWD" | cksum | awk '{print $1}')
LOCK_FILE="$LOCK_BASE/daw-dev-keep-alive-$(id -u)-${PROJ_HASH}.lock"

# Os arranques repetidos comparten unha única sesión de mantemento.
exec 9>"$LOCK_FILE"
flock -n 9 || exit 0

# A saída vai a unha variable, non a `| grep -q .`: grep pecha a canalización coa primeira liña e,
# con pipefail, Docker Compose remataba con erro nun 1 % das comprobacións aínda con contedores en
# marcha. A sesión acababa aos poucos minutos e WSL pechábase con eles.
# Tampouco remata por unha soa lectura baleira ou fallida (Docker reiniciándose, ou un contedor
# que se está a recrear): fan falta varias seguidas.
INTERVALO=${DAW_KEEP_ALIVE_INTERVAL:-20}
sen_contedores=0
while ((sen_contedores < 3)); do
    ids=$(docker compose "${COMPOSE_ARGS[@]}" --profile frontend --profile doc --profile pfc ps --status running -q 2>/dev/null) || ids=
    if [[ -n $ids ]]; then
        sen_contedores=0
    else
        sen_contedores=$((sen_contedores + 1))
    fi
    sleep "$INTERVALO"
done
