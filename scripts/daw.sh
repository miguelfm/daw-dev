#!/usr/bin/env bash
# Xestión dos contedores DAW Dev (PHP + Apache + MariaDB + phpMyAdmin)
set -eo pipefail

# Resolver a ruta real do proxecto mesmo a través de ligazóns simbólicas
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
    DIR="$( cd -P "$( dirname "$SOURCE" )" >/dev/null 2>&1 && pwd )"
    SOURCE="$(readlink "$SOURCE")"
    [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
SCRIPT_DIR="$( cd -P "$( dirname "$SOURCE" )" >/dev/null 2>&1 && pwd )"
PROJECT_DIR="$( cd -P "$SCRIPT_DIR/.." >/dev/null 2>&1 && pwd )"
COMPOSE_FILE="$PROJECT_DIR/compose.yaml"

if [ ! -f "$COMPOSE_FILE" ]; then
    echo "Erro: non se atopou compose.yaml en $PROJECT_DIR" >&2
    exit 1
fi

COMPOSE_ARGS=(-f "$COMPOSE_FILE")
if [[ -f $PROJECT_DIR/compose.override.yaml ]]; then
    COMPOSE_ARGS+=(-f "$PROJECT_DIR/compose.override.yaml")
fi

# Arranxos dun .env anterior, cunha copia do .env antes de cambialo. Outros valores consérvanse:
# - Un .env copiado do .env.example antes do 24-11-2026 leva o contrasinal por defecto anterior
#   de MariaDB; agora é abc123.., o da MV da aula.
# - Ata o 27-11-2026 a imaxe PHP era DAW_DEV_IMAGE=ghcr.io/miguelfm/dwcs-php; compose.yaml
#   xa non le esa variable, e a liña do .env.example retírase para non confundir.
migrar_env() {
    local env=$PROJECT_DIR/.env copia tmp
    [[ -f $env && ! -L $env ]] || return 0
    if grep -qE '^DAW_DEV_IMAGE=' "$env" && ! grep -qxF 'DAW_DEV_IMAGE=ghcr.io/miguelfm/dwcs-php' "$env"; then
        echo 'Aviso: o .env ten DAW_DEV_IMAGE, que xa non se usa: indica a imaxe con DAW_PHP_IMAGE (sen a etiqueta).' >&2
    fi
    grep -qE '^DB_(ROOT_)?PASSWORD=abc123\.$|^DAW_DEV_IMAGE=ghcr\.io/miguelfm/dwcs-php$' "$env" || return 0
    copia="$env.daw-backup-$(date +%Y%m%d%H%M%S)-$$"
    cp -p "$env" "$copia"
    if grep -qE '^DB_(ROOT_)?PASSWORD=abc123\.$' "$env"; then
        tmp=$(mktemp "${env}.XXXXXX")
        awk '
            /^DB_PASSWORD=abc123\.$/ { print "DB_PASSWORD=abc123.."; next }
            /^DB_ROOT_PASSWORD=abc123\.$/ { print "DB_ROOT_PASSWORD=abc123.."; next }
            { print }
        ' "$env" > "$tmp"
        chmod --reference="$copia" "$tmp" 2>/dev/null || chmod 600 "$tmp"
        mv -f -- "$tmp" "$env"
        echo "O contrasinal de MariaDB do .env é agora abc123.. (copia do anterior en $copia)."
    fi
    if grep -qxF 'DAW_DEV_IMAGE=ghcr.io/miguelfm/dwcs-php' "$env"; then
        tmp=$(mktemp "${env}.XXXXXX")
        awk '$0 != "DAW_DEV_IMAGE=ghcr.io/miguelfm/dwcs-php" { print }' "$env" > "$tmp"
        chmod --reference="$copia" "$tmp" 2>/dev/null || chmod 600 "$tmp"
        mv -f -- "$tmp" "$env"
        echo "Retirouse do .env DAW_DEV_IMAGE, que xa non se usa (copia do anterior en $copia)."
    fi
}

# Os contedores backend e frontend teñen dúas definicións: a de Compose (daw-start e
# daw-start-frontend) e a de Dev Containers. En backend, esta engade o proxecto en ~/daw, Xdebug
# cara a localhost e a súa propia entrada; en frontend, quita o servidor SSH. Dev Containers
# reutiliza sen recrealo calquera contedor do servizo que xa exista, e Compose recrea o de Dev Containers.
# pfc só ten a de Dev Containers (daw-code-pfc).
# read_state SERVIZO garda o do seu contedor: STATE_MODE é compose, devcontainer ou none;
# STATE_STATUS, running ou stopped; e STATE_STALE, «-» ou por que o contedor xa non corresponde
# aos ficheiros do proxecto.
read_state() {
    STATE_ID=- STATE_MODE=unknown STATE_STATUS=unknown STATE_STALE=-
    command -v python3 >/dev/null || return 1
    local state
    state=$(python3 "$SCRIPT_DIR/daw_helpers.py" container-state "$1" "$PROJECT_DIR" \
        "${COMPOSE_ARGS[@]}" --profile frontend --profile pfc) || return 1
    read -r STATE_ID STATE_MODE STATE_STATUS STATE_STALE <<< "$state"
}

# Compose recrearía o contedor dun Dev Container aberto e pecharía a sesión de VS Code. Ao pechar
# a xanela, VS Code para o contedor: se está en marcha, está aberto.
in_devcontainer() {
    [[ $STATE_MODE == devcontainer && $STATE_STATUS == running ]]
}

# Ata o 27-11-2026 os servizos eran web, phpmyadmin, angular e doc-devdocs, cos contedores
# daw-*. Compose recoñece os contedores polo servizo: os anteriores quedarían órfos, quizais en
# marcha e cos portos ocupados. Retíranse; os datos están en volumes e no proxecto, non neles.
# OLD_RUNNING garda os servizos anteriores que estaban en marcha.
# Pares anterior:actual, sen táboas asociativas: o Bash 3.2 de macOS non as ten.
OLD_SERVICES='web:backend phpmyadmin:db-admin angular:frontend doc-devdocs:doc-web'
remove_old_services() {
    local project pair service ids
    OLD_RUNNING=
    project=$(docker compose "${COMPOSE_ARGS[@]}" config 2>/dev/null | sed -n 's/^name: //p' | head -n 1) || true
    [[ -n $project ]] || return 0
    for pair in $OLD_SERVICES; do
        service=${pair%%:*}
        ids=$(docker ps -aq --filter "label=com.docker.compose.project=$project" \
            --filter "label=com.docker.compose.service=$service" 2>/dev/null) || return 0
        [[ -n $ids ]] || continue
        if [[ -n $(docker ps -q --filter "label=com.docker.compose.project=$project" \
            --filter "label=com.docker.compose.service=$service" 2>/dev/null) ]]; then
            OLD_RUNNING+=" $service"
        fi
        echo "Retírase o contedor do servizo anterior $service: agora é ${pair#*:}."
        # shellcheck disable=SC2086
        docker rm -f $ids >/dev/null
    done
}

# Ata o 27-11-2026 as imaxes eran dwcs-php:8.6-ad e dwcc-angular:22. Sen Internet (nun exame),
# a anterior que xa estea no equipo pasa a levar o nome actual; despois retírase o nome
# anterior (docker image rm non borra unha imaxe que use un contedor).
OLD_IMAGES='ghcr.io/miguelfm/dwcs-php:8.6-ad=ghcr.io/miguelfm/daw-php:8.6 ghcr.io/miguelfm/dwcc-angular:22=ghcr.io/miguelfm/daw-angular:22'
# Nun modelo da aula anterior a fixar as versións de MariaDB e phpMyAdmin, as imaxes locais
# están etiquetadas como mariadb:lts e phpmyadmin:latest: se coinciden coa versión configurada
# en compose.yaml/.env, engádeselles a etiqueta fixada sen rede (conservando a anterior).
ensure_pinned_image_aliases() {
    local img tag env
    while IFS= read -r img; do
        case "$img" in
            mariadb:*)
                tag=${img#mariadb:}
                [[ $tag != lts && $tag =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || continue
                if ! docker image inspect "$img" >/dev/null 2>&1 \
                    && docker image inspect mariadb:lts >/dev/null 2>&1; then
                    env=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' mariadb:lts 2>/dev/null) || env=
                    if grep -Eq "^MARIADB_VERSION=([0-9]+:)?${tag//./\\.}(\\.|\\+|$)" <<< "$env"; then
                        docker image tag mariadb:lts "$img" >/dev/null 2>&1 || true
                    fi
                fi
                ;;
            phpmyadmin:*)
                tag=${img#phpmyadmin:}
                [[ $tag != latest && $tag =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || continue
                if ! docker image inspect "$img" >/dev/null 2>&1 \
                    && docker image inspect phpmyadmin:latest >/dev/null 2>&1; then
                    env=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' phpmyadmin:latest 2>/dev/null) || env=
                    if grep -Eq "^VERSION=${tag//./\\.}(\\.|$)" <<< "$env"; then
                        docker image tag phpmyadmin:latest "$img" >/dev/null 2>&1 || true
                    fi
                fi
                ;;
        esac
    done < <(docker compose "${COMPOSE_ARGS[@]}" config --images db db-admin 2>/dev/null)
}

rename_old_images() {
    local pair old new
    for pair in $OLD_IMAGES; do
        old=${pair%%=*} new=${pair#*=}
        docker image inspect "$old" >/dev/null 2>&1 || continue
        if ! docker image inspect "$new" >/dev/null 2>&1; then
            docker image tag "$old" "$new" || continue
            echo "A imaxe $old chámase agora $new."
        fi
        docker image rm "$old" >/dev/null 2>&1 || true
    done
    ensure_pinned_image_aliases
}

# Fonte única da lista de ordes daw-* (sen táboas asociativas, compatible con Bash 3.2 de macOS).
LINUX_COMMANDS='daw daw-start daw-start-all daw-start-db daw-start-frontend daw-start-angular daw-start-doc daw-code daw-code-frontend daw-code-angular daw-code-pfc daw-remove-pfc daw-web-root daw-stop daw-stop-all daw-stop-doc daw-status daw-logs daw-web-shell daw-shell daw-laravel-new daw-publicar daw-help'
MODEL_COMMANDS='daw daw-start daw-start-all daw-start-db daw-start-doc daw-stop daw-stop-all daw-stop-doc daw-status daw-logs daw-web-root daw-web-shell daw-shell daw-laravel-new daw-help'

list_commands() {
    local mode=${1:-linux} list cmds
    case "$mode" in
        --model|model) list=$MODEL_COMMANDS ;;
        --linux|linux|'') list=$LINUX_COMMANDS ;;
        *)
            echo "Opción descoñecida para --list-commands: $mode (usa --model ou sen opción)" >&2
            return 2
            ;;
    esac
    read -r -a cmds <<< "$list"
    printf '%s\n' "${cmds[@]}"
}

compose_port() {
    local service=$1 container_port=$2 fallback=$3 mapped
    mapped=$(docker compose "${COMPOSE_ARGS[@]}" --profile frontend --profile doc port "$service" "$container_port" 2>/dev/null | head -n 1) || mapped=
    if [[ -n $mapped ]]; then
        printf '%s\n' "${mapped##*:}"
    else
        printf '%s\n' "$fallback"
    fi
}

# As imaxes da documentación publícanse como release de daw-doc (arquivos .tar.gz + SHA256SUMS)
# e, opcionalmente, en GHCR. Se xa están en local (por exemplo cargadas do paquete da aula),
# non se toca a rede. Se faltan, inténtase primeiro docker pull e, se falla, descárganse da
# release de GitHub comprobando SHA256SUMS e o manifest.json de cada arquivo.
ensure_doc_images() {
    local img missing=() need_release=()
    while IFS= read -r img; do
        [[ -n $img ]] || continue
        if ! docker image inspect "$img" >/dev/null 2>&1; then
            missing+=("$img")
        fi
    done < <(docker compose "${COMPOSE_ARGS[@]}" --profile doc config --images doc-php doc-web doc-laravel)
    [[ ${#missing[@]} -gt 0 ]] || return 0

    for img in "${missing[@]}"; do
        if ! docker image pull "$img" >/dev/null 2>&1; then
            need_release+=("$img")
        fi
    done
    [[ ${#need_release[@]} -gt 0 ]] || return 0

    if ! command -v python3 >/dev/null 2>&1; then
        echo "Erro: faltan imaxes de documentación (${need_release[*]}) e non se atopou python3 para descargalas da release de daw-doc." >&2
        return 1
    fi

    python3 "$SCRIPT_DIR/daw_helpers.py" fetch-doc-images "${need_release[@]}"
}

wait_docker() {
    local i
    for ((i = 0; i < 30; i++)); do
        docker info >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

# --- daw-code-pfc e daw-remove-pfc: o proxecto de fin de ciclo ---
# Vai en <raíz web>/<nome>, cun só repositorio: Laravel en backend/ e Angular en frontend/.

# Con LC_ALL=C: noutras linguas, [a-z] vale tamén para o ñ e as letras con acento.
pfc_valid_name() {
    local LC_ALL=C
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$ ]]
}

pfc_check_name() {
    pfc_valid_name "$1" && return
    echo "Erro: nome de proxecto non válido: $1 (só letras sen acento, díxitos, - e _)." >&2
    return 2
}

# O cartafol do equipo onde van os proxectos.
pfc_web_root() {
    command -v python3 >/dev/null || { echo 'Erro: o proxecto de fin de ciclo require Python 3.' >&2; return 1; }
    wait_docker || { echo 'Erro: Docker non responde.' >&2; return 1; }
    python3 "$SCRIPT_DIR/daw_helpers.py" service-mount pfc /home/ad/html "$PROJECT_DIR" \
        "${COMPOSE_ARGS[@]}" --profile pfc
}

# Os proxectos que hai no cartafol $1, un por liña.
pfc_projects() {
    local dir
    for dir in "$1"/*; do
        if [[ -f $dir/backend/artisan && -f $dir/frontend/angular.json ]] && pfc_valid_name "${dir##*/}"; then
            printf '%s\n' "${dir##*/}"
        fi
    done
}

# O proxecto de que fala a orde $2 cando non leva nome: o único que hai no cartafol $1, ou ningún.
pfc_only_project() {
    local projects
    projects=$(pfc_projects "$1")
    if [[ $projects == *$'\n'* ]]; then
        echo "Hai varios proxectos en $1. Indica cal:" >&2
        sed "s/^/  $2 /" <<< "$projects" >&2
        return 2
    fi
    printf '%s' "$projects"
}

# Como chamarlle a un proxecto novo. Sen un terminal onde preguntalo, pfc.
pfc_ask_name() {
    local name=
    while [[ -t 0 ]]; do
        read -r -p 'Nome do proxecto novo (Intro para «pfc»): ' name || { echo >&2; return 1; }
        [[ -n $name ]] || break
        ! pfc_check_name "$name" || break
    done
    printf '%s' "${name:-pfc}"
}

# O prefixo evita usar a base de datos dun exercicio de clase co mesmo nome.
pfc_database_name() {
    if [[ $1 == pfc ]]; then
        echo pfc
    else
        echo "pfc_$(LC_ALL=C tr 'A-Z-' 'a-z_' <<< "$1")"
    fi
}

# A imaxe de PHP trae Angular CLI desde o 24-12-2026: NG_CLI_ANALYTICS di se a deste equipo é das novas.
pfc_image_current() {
    local env
    env=$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null) || return 0
    [[ $env == *NG_CLI_ANALYTICS=* ]]
}

pfc_image() {
    local image title
    image=$(docker compose "${COMPOSE_ARGS[@]}" --profile pfc config --images pfc) || return 1
    # Se non está no equipo, descárgaa docker compose run.
    ! pfc_image_current "$image" || return 0
    title=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.title"}}' "$image" 2>/dev/null) || title=
    if [[ $title != daw-php ]]; then
        echo "Erro: a imaxe $image deste equipo é anterior ao PFC. Constrúea de novo: docker compose build backend" >&2
        return 1
    fi
    echo 'A imaxe de PHP deste equipo é anterior ao PFC: descárgase a actual.' >&2
    docker compose "${COMPOSE_ARGS[@]}" pull backend >&2 || return 1
    if ! pfc_image_current "$image"; then
        echo "Erro: a imaxe $image publicada aínda non trae Angular CLI. Repite a orde máis tarde." >&2
        return 1
    fi
}

# Crea a base de datos $1 do proxecto ou, con $2 = drop, bórraa, cando MariaDB atende: nun volume novo
# tarda uns segundos.
pfc_database() {
    local out='' i
    if ! docker compose "${COMPOSE_ARGS[@]}" up -d db >&2; then
        echo 'Erro: MariaDB non arrancou.' >&2
        return 1
    fi
    for ((i = 0; i < 120; i++)); do
        out=$(docker compose "${COMPOSE_ARGS[@]}" exec -T db sh -s "$@" < "$SCRIPT_DIR/pfc/database.sh" 2>&1) && return 0
        # Nun volume anterior ao 24-11-2026, o contrasinal cámbiao antes docker/mariadb/healthcheck.sh.
        [[ $i -lt 20 || $out != *'Access denied'* ]] || break
        sleep 0.5
    done
    if [[ ${2:-} == drop ]]; then
        echo "Erro: non se borrou nada, porque non se puido borrar a base de datos $1: ${out##*$'\n'}" >&2
        return 1
    fi
    echo "Aviso: non se puido crear a base de datos $1: ${out##*$'\n'}" >&2
}

# Deixa o proxecto listo e a súa ruta en PFC_WORKSPACE: créao se é novo e, se vén doutro equipo,
# instala o que non se garda en Git. As mensaxes van á saída de erros: daw.ps1 le a ruta na normal.
PFC_WORKSPACE='' PFC_TMP=''
prepare_pfc() {
    local name=${1:-} web database
    [[ -z $name ]] || pfc_check_name "$name" || return 2
    web=$(pfc_web_root) || return 1
    if [[ -z $name ]]; then
        name=$(pfc_only_project "$web" daw-code-pfc) || return 2
        [[ -n $name ]] || name=$(pfc_ask_name) || return 1
    fi
    echo "Proxecto $name: $web/$name" >&2
    { migrar_env; remove_old_services; rename_old_images; } >&2
    database=$(pfc_database_name "$name")
    pfc_database "$database" || return 1
    if [[ ! -f $web/$name/backend/vendor/autoload.php || ! -e $web/$name/backend/.env
        || ! -e $web/$name/frontend/node_modules/.package-lock.json ]]; then
        pfc_image || return 1
        mkdir -p "$web"
        # Os restos dunha creación que se matou sen deixala rematar.
        find "$web" -maxdepth 1 -name '.daw-pfc-*' -mmin +120 -exec rm -rf -- {} + 2>/dev/null || true
        PFC_TMP=$(mktemp -d "$web/.daw-pfc-XXXXXX") || return 1
        # Con Ctrl+C, docker compose run remata antes ca o contedor, que aínda estaría escribindo.
        trap 'docker rm -f "${PFC_TMP##*/.}" >/dev/null 2>&1; rm -rf -- "$PFC_TMP"' EXIT
        # Co usuario do equipo, para que os ficheiros sexan seus aínda que a imaxe leve outro uid.
        if ! docker compose "${COMPOSE_ARGS[@]}" run --rm --no-deps -T --name "${PFC_TMP##*/.}" \
            -u "$(id -u):$(id -g)" -e HOME=/tmp/daw-pfc -v "$web:/pfc" -v "$SCRIPT_DIR/pfc:/opt/daw-pfc:ro" \
            backend bash /opt/daw-pfc/new.sh "$name" "$database" "${PFC_TMP##*/}" >&2; then
            echo "Erro: non se rematou de preparar $web/$name. Corrixe o erro de arriba e repite a orde." >&2
            return 1
        fi
    fi
    python3 "$SCRIPT_DIR/daw_helpers.py" pfc-devcontainer "$PROJECT_DIR" "$web/$name" || return 1
    PFC_WORKSPACE=$web/$name
}

# Di se o código do cartafol $1 está gardado noutro sitio.
pfc_git_state() {
    local git=(git -C "$1") files commits stashes
    # Sen o seu propio .git, Git miraría o repositorio onde estea a raíz web.
    if [[ ! -e $1/.git ]] || ! "${git[@]}" rev-parse --git-dir >/dev/null 2>&1; then
        echo 'Non se puido comprobar con Git se o código está gardado noutro sitio.'
        return
    fi
    if [[ -z $("${git[@]}" rev-list -n 1 --all) ]]; then
        echo 'Git: non hai ningún commit. O código só está neste equipo.'
        return
    fi
    files=$("${git[@]}" status --porcelain | wc -l)
    commits=$("${git[@]}" rev-list --count --exclude=refs/stash --all --not --remotes)
    stashes=$("${git[@]}" stash list | wc -l)
    if ((files + commits + stashes == 0)); then
        echo 'Git: todo o código está subido.'
        return
    fi
    ((files == 0)) || echo "Git: ficheiros con cambios sen commit: $((files))"
    ((commits == 0)) || echo "Git: commits sen subir: $commits"
    ((stashes == 0)) || echo "Git: cambios gardados só con git stash: $((stashes))"
}

# Borra o que creou daw-code-pfc: o cartafol, a base de datos e o que Docker garda do proxecto. O demais da
# contorna queda como estaba. O cartafol vai ao final: se algo falla antes, pódese repetir a orde.
remove_pfc() {
    local name=${1:-} web folder projects others other database shared_by='' owned answer db_running kind id
    [[ -z $name ]] || pfc_check_name "$name" || return 2
    web=$(pfc_web_root) || return 1
    if [[ -z $name ]]; then
        name=$(pfc_only_project "$web" daw-remove-pfc) || return 2
        if [[ -z $name ]]; then
            echo "Non hai ningún proxecto de fin de ciclo en $web."
            echo 'Se xa borraches o seu cartafol, indica o nome para borrar o resto: daw-remove-pfc pfc'
            return
        fi
    fi
    folder=$web/$name
    projects=$(pfc_projects "$web")
    if [[ -e $folder ]] && ! grep -Fxq -- "$name" <<< "$projects"; then
        echo "Erro: $folder non ten Laravel en backend/ e Angular en frontend/: non é un proxecto de daw-code-pfc." >&2
        return 1
    fi
    others=$(grep -Fxv -- "$name" <<< "$projects") || others=
    database=$(pfc_database_name "$name")
    # Dous nomes que só cambian en maiúsculas ou en - e _ usan a mesma base de datos.
    for other in $others; do
        [[ $(pfc_database_name "$other") != "$database" ]] || shared_by=$other
    done
    owned=$(python3 "$SCRIPT_DIR/daw_helpers.py" pfc-docker "$folder" "${others:+shared}" "$PROJECT_DIR" \
        "${COMPOSE_ARGS[@]}" --profile pfc) || return 1

    echo "Vaise borrar o proxecto $name, sen facer copia:"
    if [[ -e $folder ]]; then
        echo "  - O cartafol $folder ($(du -sh "$folder" 2>/dev/null | awk '{ print $1 }'))"
    else
        echo "  - O cartafol $folder xa non existe"
    fi
    [[ -n $shared_by ]] || echo "  - A base de datos $database, con todos os seus datos"
    [[ -z $owned ]] || echo '  - O seu contedor e o que VS Code instalou nel'
    [[ -z $shared_by ]] || echo "A base de datos $database non se borra: úsaa tamén o proxecto $shared_by."
    [[ ! -e $folder ]] || pfc_git_state "$folder"
    [[ $owned != *' running'* ]] || echo 'Se tes aberta a xanela «DAW PFC» de VS Code, péchaa antes de seguir.'
    printf 'Para borralo, escribe o nome do proxecto (%s): ' "$name"
    read -r answer || { answer=; echo; }
    if [[ $answer != "$name" ]]; then
        echo 'Non se borrou nada.'
        return 1
    fi

    if [[ -z $shared_by ]]; then
        db_running=$(docker compose "${COMPOSE_ARGS[@]}" ps -q --status running db 2>/dev/null) || db_running=
        pfc_database "$database" drop || return 1
        [[ -n $db_running ]] || docker compose "${COMPOSE_ARGS[@]}" stop db >&2
    fi
    while read -r kind id _; do
        case $kind in
            container) docker rm -f "$id" ;;
            volume) docker volume rm "$id" ;;
            image) docker image rm "$id" ;;
        esac >/dev/null || echo "Aviso: Docker non puido borrar $id." >&2
    done <<< "$owned"
    # O que crea Apache é do usuario ad da imaxe, que pode non ser o deste equipo: iso bórrao root.
    if ! rm -rf -- "$folder" 2>/dev/null; then
        docker compose "${COMPOSE_ARGS[@]}" run --rm --no-deps -T -u 0:0 -v "$web:/pfc" \
            backend rm -rf -- "/pfc/$name" >&2 || return 1
    fi
    python3 "$SCRIPT_DIR/daw_helpers.py" prune-vscode-stale --quiet || true
    echo "Proxecto $name borrado."
}

show_help() {
    cat << 'EOF'
Uso: daw-start | daw-start-all | daw-start-db | daw-start-frontend | daw-start-doc
     daw-code | daw-code-frontend | daw-code-pfc | daw-remove-pfc | daw-web-root
     daw-stop | daw-stop-all | daw-stop-doc | daw-status | daw-logs | daw-shell | daw-laravel-new
     daw-publicar | daw-help

Comandos dispoñibles:
  daw-start      Arranca só o backend: PHP 8.6, Apache, Xdebug e acceso con daw-shell.
                 Os demais servizos arráncanse cos seus comandos específicos.
  daw-start-all  Arranca backend, db (MariaDB) e db-admin (phpMyAdmin).
  daw-start-db   Arranca a base de datos MariaDB e o backend xuntos.
  daw-start-frontend  Arranca o frontend (Angular) e prepara o acceso SSH dwcc-angular.
  daw-start-angular   Alias de daw-start-frontend.
  daw-start-doc  Arranca a documentación sen conexión: PHP (8080), web: HTML, HTTP e CSS (5042)
                 e Laravel (8088).
  daw-code       Abre o Dev Container no perfil DWCS - PHP de VS Code (--container é alias;
                 --local abre o cartafol local sen contedor).
  daw-code-frontend  Abre os proxectos de Angular en VS Code, dentro do contedor frontend e sen
                 SSH. Ten as mesmas opcións ca daw-code.
  daw-code-angular   Alias de daw-code-frontend.
  daw-code-pfc [nome]  Abre o proxecto de fin de ciclo, con Laravel e Angular na mesma xanela. Se
                 non hai ningún, pregunta o nome e créao en <raíz web>/<nome>. Admite --local.
  daw-remove-pfc [nome]  Borra un proxecto de fin de ciclo: o cartafol, a base de datos e o contedor.
                 Antes di o que vai borrar e pide confirmación.
  daw-web-root   Amosa a ruta da raíz web de Apache no sistema anfitrión.
  daw-stop       Para os contedores da contorna DAW Dev sen borrar datos.
  daw-stop-all   Para todos os contedores: backend, db, db-admin, frontend e documentación.
  daw-stop-doc   Para só os contedores da documentación sen conexión.
  daw-status     Mostra o estado e portos dos contedores da contorna.
  daw-logs       Mostra e segue as últimas liñas de logs dos contedores (Ctrl+C para saír).
  daw-shell      Abre Bash no backend (Apache e PHP) co usuario ad.
  daw-web-shell  Alias de daw-shell.
  daw-laravel-new  Crea un proxecto Laravel en backend (--css, --db, --api).
  daw-publicar   Publica o código e as solucións de DWCS na raíz web (www/U3/A4/code...).
  daw-help       Mostra esta axuda.

Tamén podes invocar:
  daw <start|start-all|start-db|start-frontend|start-doc|code|code-frontend|code-pfc|remove-pfc|web-root|stop|stop-all|stop-doc|status|logs|shell|laravel-new|check|publicar|help> [argumentos...]

Os contedores levan o nome do servizo con -c: backend-c, db-c, db-admin-c, frontend-c, pfc-c,
doc-php-c, doc-web-c e doc-laravel-c (docker exec -it backend-c bash).
EOF
}

PROG_NAME="$(basename "$0")"
ACTION=""

case "$PROG_NAME" in
    daw-start)          ACTION="start" ;;
    daw-start-all)      ACTION="start-all" ;;
    daw-start-db)       ACTION="start-db" ;;
    daw-start-frontend|daw-start-angular) ACTION="start-frontend" ;;
    daw-start-doc)      ACTION="start-doc" ;;
    daw-code)           ACTION="code" ;;
    daw-code-frontend|daw-code-angular) ACTION="code-frontend" ;;
    daw-code-pfc)       ACTION="code-pfc" ;;
    daw-remove-pfc)     ACTION="remove-pfc" ;;
    daw-web-root)       ACTION="web-root" ;;
    daw-stop)           ACTION="stop" ;;
    daw-stop-all)       ACTION="stop-all" ;;
    daw-stop-doc)       ACTION="stop-doc" ;;
    daw-status)         ACTION="status" ;;
    daw-logs)           ACTION="logs" ;;
    daw-web-shell|daw-shell|daw-bash) ACTION="web-shell" ;;
    daw-laravel-new)    ACTION="laravel-new" ;;
    daw-publicar)       ACTION="publicar" ;;
    daw-help)           ACTION="help" ;;
    daw|daw.sh)
        ACTION="${1:-help}"
        shift || true
        ;;
    *)
        ACTION="${1:-help}"
        shift || true
        ;;
esac
case "$ACTION" in
    start-angular) ACTION=start-frontend ;;
    code-angular) ACTION=code-frontend ;;
esac

case "$ACTION" in
    start|start-all|start-db|start-doc|start-frontend|migrar-env) migrar_env ;;
esac
case "$ACTION" in
    start|start-all|start-db|start-doc|start-frontend|remove-old-services) remove_old_services; rename_old_images ;;
esac

case "$ACTION" in
    start|start-db|start-all)
        if ! read_state backend; then
            echo 'Aviso: non se puido comprobar o backend (precisa Python 3); arráncase con Compose.' >&2
        fi
        if in_devcontainer; then
            # Apache segue servindo no Dev Container; Compose recrearíao e pecharía VS Code.
            echo 'backend-c está aberto en Dev Containers: segue en marcha así. Para usar a definición de daw-start, pecha antes a xanela de VS Code do contedor.'
        elif [[ $STATE_STATUS == running && $STATE_STALE != - ]]; then
            echo "Recréase backend-c: $STATE_STALE."
            docker compose "${COMPOSE_ARGS[@]}" up -d --wait --wait-timeout 300 --no-deps --force-recreate backend
        fi
        services=()
        case $ACTION in
            start) in_devcontainer || services=(--no-deps backend) ;;
            start-db) if in_devcontainer; then services=(db); else services=(db backend); fi ;;
            start-all) if in_devcontainer; then services=(db db-admin); fi ;;
        esac
        if ((${#services[@]})); then
            docker compose "${COMPOSE_ARGS[@]}" up -d --wait --wait-timeout 300 "${services[@]}" "$@"
        elif [[ $ACTION == start-all ]]; then
            docker compose "${COMPOSE_ARGS[@]}" up -d --wait --wait-timeout 300 "$@"
        fi
        ;;
    prepare-devcontainer)
        # initializeCommand dos devcontainer.json e daw.ps1, co servizo (backend, se non se indica):
        # Dev Containers usa o contedor que atope, así que se retira o que non teña a súa definición
        # actual. O código, a base de datos e os volumes non están no contedor: non se perde traballo.
        service=${1:-backend}
        case "$service" in
            backend) creator=daw-start ;;
            frontend) creator=daw-start-frontend ;;
            pfc) creator='docker compose' ;;
            *) echo "Servizo sen Dev Container: $service (backend, frontend ou pfc)." >&2; exit 2 ;;
        esac
        if ! wait_docker; then
            echo "Aviso: Docker non responde; Dev Containers usará o contedor $service que atope." >&2
            exit 0
        fi
        remove_old_services
        rename_old_images
        if [[ $service == pfc ]] && ! docker compose "${COMPOSE_ARGS[@]}" up -d db; then
            echo 'Aviso: MariaDB non arrancou; o proxecto ábrese sen base de datos.' >&2
        fi
        if ! read_state "$service"; then
            echo "Aviso: non se puido comprobar o contedor $service (precisa Python 3)." >&2
            exit 0
        fi
        reason=
        if [[ $STATE_MODE == compose ]]; then
            reason="creouno $creator, sen a configuración do Dev Container"
        elif [[ $STATE_MODE == devcontainer && $STATE_STALE != - ]]; then
            reason=$STATE_STALE
        fi
        if [[ -n $reason ]]; then
            echo "Retírase $service-c para que Dev Containers o cree de novo: $reason."
            docker rm -f "$STATE_ID" >/dev/null
        fi
        ;;
    prepare-pfc)
        # daw-code-pfc sen abrir VS Code: para daw.ps1, que le a ruta.
        prepare_pfc "$@"
        printf '%s\n' "$PFC_WORKSPACE"
        ;;
    remove-pfc)
        if [[ $# -gt 1 || ${1:-} == -* ]]; then
            echo 'Uso: daw-remove-pfc [nome]' >&2
            exit 2
        fi
        remove_pfc "$@"
        ;;
    restart-backend)
        # A activación da aula, despois de copiar os ficheiros do proxecto: recrea backend se
        # estaba en marcha (ou o web anterior), aínda que só cambiase un ficheiro montado.
        wait_docker || { echo 'Docker non responde.' >&2; exit 1; }
        remove_old_services
        rename_old_images >&2
        # Nunha variable: con pipefail, `| grep -q` pode dar erro aínda que backend estea na lista.
        running=$(docker compose "${COMPOSE_ARGS[@]}" ps --status running --services)
        if grep -Fxq backend <<< "$running" || [[ " $OLD_RUNNING " == *" web "* ]]; then
            docker compose "${COMPOSE_ARGS[@]}" up -d --no-deps --force-recreate --wait --wait-timeout 300 backend >&2
            echo restarted
        fi
        ;;
    migrar-env|remove-old-services)
        # Para daw.ps1, que arranca os contedores desde Windows
        ;;
    stop|stop-all)
        for service in backend frontend pfc; do
            # Con argumentos (daw-stop frontend) só se paran os servizos indicados.
            [[ $# -eq 0 || " $* " == *" $service "* ]] || continue
            if read_state "$service" 2>/dev/null && in_devcontainer; then
                echo "$service-c está aberto en Dev Containers: a xanela de VS Code perderá a conexión («Cannot reconnect»). Ábrea de novo con Reopen in Container."
            fi
        done
        docker compose "${COMPOSE_ARGS[@]}" --profile frontend --profile doc --profile pfc stop "$@"
        ;;
    stop-doc)
        docker compose "${COMPOSE_ARGS[@]}" --profile doc stop doc-php doc-web doc-laravel "$@"
        ;;
    status)
        docker compose "${COMPOSE_ARGS[@]}" ps --all --format "table {{.Name}}\t{{.Status}}\t{{.Ports}}" "$@"
        ;;
    logs)
        docker compose "${COMPOSE_ARGS[@]}" --profile frontend --profile doc --profile pfc logs --tail 100 -f "$@"
        ;;
    start-doc)
        ensure_doc_images
        docker compose "${COMPOSE_ARGS[@]}" --profile doc up -d --wait --wait-timeout 300 \
            doc-php doc-web doc-laravel "$@"
        printf 'PHP:     http://localhost:%s/\n' "$(compose_port doc-php 80 8080)"
        printf 'Web:     http://localhost:%s/ (HTML, HTTP e CSS)\n' "$(compose_port doc-web 9292 5042)"
        printf 'Laravel: http://localhost:%s/\n' "$(compose_port doc-laravel 80 8088)"
        ;;
    start-frontend)
        if read_state frontend && in_devcontainer; then
            echo 'Erro: frontend-c está aberto en Dev Containers, sen SSH, e segue en marcha así. Para entrar por SSH, pecha antes a xanela de VS Code do contedor.' >&2
            exit 1
        fi
        # daw.ps1 prepara a chave da conta de Windows e pasa DAW_SKIP_SSH_SETUP=1.
        [[ ${DAW_SKIP_SSH_SETUP:-} == 1 ]] || "$SCRIPT_DIR/setup-angular.sh"
        docker compose "${COMPOSE_ARGS[@]}" --profile frontend up -d --wait --wait-timeout 300 frontend "$@"
        [[ ${DAW_SKIP_SSH_SETUP:-} == 1 ]] || "$SCRIPT_DIR/setup-angular.sh" --sync-host-key
        printf '%s\n' 'Frontend (Angular) dispoñible por SSH: dwcc-angular' \
            'VS Code: Remote-SSH → dwcc-angular → /home/node/proxectos' \
            "Aplicación: ng serve --host 0.0.0.0 → http://localhost:$(compose_port frontend 4200 4200)"
        ;;
    frontend-host-key)
        # Devolve a chave pública ed25519 do servidor SSH do contedor frontend (para Linux e daw.ps1).
        key=$(docker compose "${COMPOSE_ARGS[@]}" --profile frontend exec -T frontend cat /claves-host/ed25519.pub 2>/dev/null) || {
            echo 'Erro: non se puido ler a chave pública do servidor SSH de frontend.' >&2
            exit 1
        }
        if [[ $key =~ ^(ssh-ed25519)[[:space:]]+([A-Za-z0-9+/=]+)([[:space:]].*)?$ ]]; then
            printf '%s %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        else
            echo 'Erro: formato inesperado en /claves-host/ed25519.pub.' >&2
            exit 1
        fi
        ;;
    --list-commands|list-commands)
        list_commands "${1:-}"
        ;;
    code|code-frontend|code-pfc)
        code_mode=default
        code_args=()
        pfc_name=
        while [[ $# -gt 0 ]]; do
            case "$1" in
                --local)
                    [[ $code_mode != container ]] || { echo 'Erro: escolle só unha opción entre --container e --local.' >&2; exit 2; }
                    code_mode=local
                    shift
                    ;;
                --container)
                    [[ $code_mode != local ]] || { echo 'Erro: escolle só unha opción entre --container e --local.' >&2; exit 2; }
                    code_mode=container
                    shift
                    ;;
                --)
                    shift
                    code_args+=("$@")
                    break
                    ;;
                *)
                    if [[ $ACTION == code-pfc && -z $pfc_name && $1 != -* ]]; then
                        pfc_name=$1
                    else
                        code_args+=("$1")
                    fi
                    shift
                    ;;
            esac
        done
        # Fóra do contedor pode non haber Node nin Angular CLI: sen el, daw-code-frontend e
        # daw-code-pfc non abren outra cousa.
        code_name='daw-code --container'
        if [[ $ACTION != code ]]; then
            code_name=daw-$ACTION
            [[ $code_mode == local ]] || code_mode=container
        fi
        code_bin=$(command -v code 2>/dev/null || true)
        if [[ -z $code_bin && -x '/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code' ]]; then
            code_bin='/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code'
        fi
        [[ -n $code_bin ]] || { echo 'Erro: non se atopou VS Code (code).' >&2; exit 1; }
        has_dc_ext=0
        for ext in "${DAW_VSCODE_EXTENSIONS_DIR:-$HOME/.vscode/extensions}"/ms-vscode-remote.remote-containers-*; do
            if [[ -d $ext ]]; then
                has_dc_ext=1
                break
            fi
        done
        if [[ $code_mode == container && $has_dc_ext -ne 1 ]]; then
            echo "Erro: precísase a extensión Dev Containers (ms-vscode-remote.remote-containers) para $code_name." >&2
            [[ $ACTION != code-frontend ]] || echo 'Sen ela, podes conectar por SSH: daw-start-frontend.' >&2
            exit 1
        fi
        if [[ $ACTION == code-frontend ]]; then
            # Os proxectos de Angular; na aula van fóra da contorna (~/.daw), en ~/angular.
            workspace=$PROJECT_DIR/angular
            [[ $PROJECT_DIR != */.daw ]] || workspace=${PROJECT_DIR%/.daw}/angular
        elif [[ $ACTION == code-pfc ]]; then
            prepare_pfc "$pfc_name"
            workspace=$PFC_WORKSPACE
        else
            # Se a raíz web ten o seu propio .devcontainer, é o espazo de traballo: na aula, ~/html (a
            # contorna está en ~/.daw), ou unha instalación local con WWW_DIR fóra do proxecto.
            workspace=$PROJECT_DIR
            web=$("$SCRIPT_DIR/daw.sh" web-root 2>/dev/null | head -n 1) || web=
            if [[ -n $web && -f $web/.devcontainer/devcontainer.json ]]; then
                workspace=$web
            fi
        fi
        open_code=("$code_bin" --new-window)
        # Angular e o PFC ábrense co perfil que VS Code teña asociado ao cartafol, ou co predeterminado:
        # un perfil que non existise crearíase baleiro, sen a extensión Dev Containers.
        [[ $ACTION != code ]] || open_code+=(--profile 'DWCS - PHP')
        if command -v python3 >/dev/null 2>&1; then
            python3 "$SCRIPT_DIR/daw_helpers.py" prune-vscode-stale --quiet || true
        fi
        if [[ $code_mode != local ]]; then
            if [[ $has_dc_ext -eq 1 && -f $workspace/.devcontainer/devcontainer.json ]] && command -v python3 >/dev/null 2>&1; then
                dc_uri=$(python3 "$SCRIPT_DIR/daw_helpers.py" devcontainer-uri "$workspace")
                "${open_code[@]}" --folder-uri "$dc_uri" ${code_args[@]+"${code_args[@]}"}
                exit $?
            fi
            if [[ $code_mode == container ]]; then
                if [[ ! -f $workspace/.devcontainer/devcontainer.json ]]; then
                    echo "Erro: non se atopou .devcontainer/devcontainer.json en $workspace." >&2
                else
                    echo "Erro: $code_name require Python 3." >&2
                fi
                exit 1
            fi
            echo 'Aviso: non se atopou a extensión Dev Containers ou a súa configuración; ábrese en local. Usa daw-code --local para omitir esta comprobación.' >&2
        fi
        "${open_code[@]}" "$workspace" ${code_args[@]+"${code_args[@]}"}
        ;;
    web-root)
        if ! command -v python3 >/dev/null; then
            echo 'Erro: daw-web-root require Python 3.' >&2
            exit 1
        fi
        python3 "$SCRIPT_DIR/daw_helpers.py" web-root "$PROJECT_DIR" "${COMPOSE_ARGS[@]}"
        ;;
    web-shell|shell|bash)
        docker compose "${COMPOSE_ARGS[@]}" exec -u ad backend bash "$@"
        ;;
    laravel-new)
        if [[ $# -eq 0 ]]; then
            bash "$SCRIPT_DIR/laravel-new.sh" --help >&2
            exit 2
        fi
        if [[ $# -eq 1 && ( $1 == -h || $1 == --help ) ]]; then
            bash "$SCRIPT_DIR/laravel-new.sh" --help
            exit 0
        fi
        if [[ -z $(docker compose "${COMPOSE_ARGS[@]}" ps -q --status running backend 2>/dev/null) ]]; then
            echo 'Erro: backend-c non está en marcha. Arráncao antes con daw-start (ou daw-start-db para MariaDB).' >&2
            exit 1
        fi
        docker compose "${COMPOSE_ARGS[@]}" exec -T -u ad backend bash /usr/local/bin/daw-laravel-new "$@"
        ;;
    check|comprobar)
        "$PROJECT_DIR/scripts/check.sh" "$@"
        ;;
    publicar)
        if command -v publicar-daw-dev >/dev/null 2>&1; then
            publicar-daw-dev "$@"
        elif [ -x "$PROJECT_DIR/../docencia/scripts/publicar-daw-dev.sh" ]; then
            "$PROJECT_DIR/../docencia/scripts/publicar-daw-dev.sh" "$@"
        else
            echo "Erro: non se atopou o script publicar-daw-dev.sh" >&2
            exit 1
        fi
        ;;
    help|--help|-h)
        show_help
        ;;
    *)
        echo "Comando descoñecido: $ACTION" >&2
        echo "Usa: daw-help (ou daw help) para ver os comandos dispoñibles." >&2
        exit 2
        ;;
esac
