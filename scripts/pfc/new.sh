#!/usr/bin/env bash
# Crea ou completa un proxecto de fin de ciclo: Laravel (backend/) e Angular (frontend/) nun só
# repositorio. Execútao daw-code-pfc nun contedor temporal do backend, co usuario do equipo e:
#   /pfc           a raíz web do equipo (~/html na aula)
#   /opt/daw-pfc   este directorio
# Un cartafol con outro contido non se toca: só se instala o que non se garda en Git.
#
# Uso: new.sh NOME BASE_DE_DATOS DIRECTORIO_TEMPORAL (dentro de /pfc; bórrao quen chama)
set -euo pipefail

root=${DAW_PFC_ROOT:-/pfc}
name=$1 database=$2 tmp=$root/$3
templates=$(cd "$(dirname "$0")" && pwd)
project=$root/$name

say() { printf '\n== %s\n' "$*"; }
warn() { printf 'Aviso: %s\n' "$*" >&2; }

# Pon CLAVE=valor nun .env: na liña que xa a ten, aínda que estea comentada, ou ao final.
set_env() {
    local file=$1 key=$2 value=$3 new
    new=$(DAW_ENV_VALUE=$value awk -v k="$key" '
        !done && $0 ~ "^(#[[:space:]]*)?" k "=" { print k "=" ENVIRON["DAW_ENV_VALUE"]; done = 1; next }
        { print }
        END { if (!done) print k "=" ENVIRON["DAW_ENV_VALUE"] }
    ' "$file")
    printf '%s\n' "$new" > "$file"
}

# Entre comiñas, como o le Laravel: \, " e $ van escapados.
quoted() {
    local value=${1//\\/\\\\}
    value=${value//\"/\\\"}
    printf '"%s"' "${value//\$/\\\$}"
}

# Sen rede, npm tarda minutos en dar erro.
need_network() {
    local url
    for url in "$(npm config get registry)" https://repo.packagist.org/packages.json; do
        if ! curl -sS -o /dev/null --connect-timeout 15 -m 30 "$url"; then
            echo "Erro: non hai conexión con $url, e fai falta para instalar Laravel e Angular." >&2
            exit 1
        fi
    done
}

migrate() {
    (cd "$1" && php artisan migrate --force --no-interaction) \
        || warn 'Fallaron as migracións. Corrixe o erro e, no terminal de DAW PFC, executa: cd backend && php artisan migrate'
}

# Só hai o que pon GitHub ao crear un repositorio (ou nada): é un proxecto novo.
is_new() {
    local entry
    [[ -d $project ]] || return 0
    for entry in "$project"/* "$project"/.[!.]*; do
        [[ -e $entry || -L $entry ]] || continue
        case ${entry##*/} in
            .git|.github|.gitignore|.gitattributes|.devcontainer|README*|LICENSE*) ;;
            *) return 1 ;;
        esac
    done
}

# Créase en $tmp e móvese ao rematar: se algo falla, non queda un proxecto a medias.
create() {
    local file count
    need_network
    cd "$tmp"

    say "1/3 Angular en $name/frontend"
    ng new frontend --defaults --skip-git --style css --ssr false --package-manager npm
    # O cliente pide /api e /storage ao seu propio servidor, que llos pasa a Laravel: sen CORS.
    cp -- "$templates/proxy.conf.json" frontend/proxy.conf.json
    (cd frontend && ng config projects.frontend.architect.serve.options.proxyConfig proxy.conf.json)
    # As tarefas e F5 están en .vscode/, na raíz do proxecto.
    rm -rf -- frontend/.vscode

    say "2/3 Laravel en $name/backend"
    daw-laravel-new backend --api --css none --no-scaffold --db mariadb --db-name "$database" --no-migrate
    # APP_URL é o do cliente, que reenvía /api e /storage: as imaxes subidas e as ligazóns dos
    # correos saen con ese enderezo.
    for file in backend/.env backend/.env.example; do
        set_env "$file" APP_NAME "$(quoted "$name")"
        set_env "$file" APP_URL http://localhost:4200
    done
    # Follas de estilo e JavaScript das vistas Blade: a API non as usa.
    rm -rf -- backend/public/css backend/public/js
    # Relativa: artisan storage:link gardaría a ruta deste contedor.
    ln -sfn ../storage/app/public backend/public/storage

    say '3/3 VS Code, Git e base de datos'
    mkdir .vscode
    cp -- "$templates/tasks.json" "$templates/launch.json" .vscode/
    sed "s/__NAME__/$name/g" "$templates/README.md" > README.md

    mkdir -p -- "$project"
    [[ -e $project/README.md ]] || mv -- README.md "$project/"
    mv -- backend frontend .vscode "$project/"
    [[ -e $project/.git ]] || git init -q -b main "$project"

    count=$(MYSQL_PWD=$DB_PASSWORD mariadb --protocol=TCP -h "$DB_HOST" -u "$DB_USER" -N -B \
        -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$database'" 2>/dev/null) || count=
    if [[ $count == 0 ]]; then
        migrate "$project/backend"
    elif [[ -n $count ]]; then
        warn "A base de datos $database xa ten táboas doutro proxecto: non se cambiou. Para empezar de cero, no terminal de DAW PFC: cd backend && php artisan migrate:fresh (borra os seus datos)."
    else
        warn "Non se puido entrar na base de datos $database. Cando MariaDB funcione, no terminal de DAW PFC: cd backend && php artisan migrate"
    fi
    say "Proxecto $name listo. En VS Code, F5 arrinca a API e o cliente: http://localhost:4200/"
    echo 'Para abrilo outra vez: daw-code-pfc. Para borrar todo o que creou: daw-remove-pfc.'
}

# Un proxecto clonado doutro equipo non trae vendor/, node_modules/ nin .env. Mírase o último ficheiro
# que escriben Composer e npm: unha instalación interrompida repítese.
complete() {
    local backend=$project/backend frontend=$project/frontend connection
    if [[ -f $backend/composer.json && ! -f $backend/vendor/autoload.php ]]; then
        say 'Dependencias de Laravel (composer install)'
        need_network
        (cd "$backend" && composer install --no-interaction)
    fi
    if [[ -f $backend/artisan && ! -e $backend/.env && -f $backend/.env.example ]]; then
        say "Configuración deste equipo ($name/backend/.env)"
        cp -- "$backend/.env.example" "$backend/.env"
        connection=$(sed -n 's/^DB_CONNECTION=//p' "$backend/.env" | tr -d "\"'\r" | tail -n 1)
        case $connection in
            mariadb|mysql)
                set_env "$backend/.env" DB_HOST "$DB_HOST"
                set_env "$backend/.env" DB_PORT 3306
                set_env "$backend/.env" DB_DATABASE "$database"
                set_env "$backend/.env" DB_USERNAME "$(quoted "$DB_USER")"
                set_env "$backend/.env" DB_PASSWORD "$(quoted "$DB_PASSWORD")"
                ;;
            sqlite) [[ -e $backend/database/database.sqlite ]] || : > "$backend/database/database.sqlite" ;;
        esac
        (cd "$backend" && php artisan key:generate --no-interaction)
        migrate "$backend"
    fi
    if [[ -d $backend/storage/app/public && ! -e $backend/public/storage && ! -L $backend/public/storage ]]; then
        ln -s ../storage/app/public "$backend/public/storage"
    fi
    if [[ -f $frontend/package-lock.json && ! -e $frontend/node_modules/.package-lock.json ]]; then
        say 'Dependencias de Angular (npm ci)'
        need_network
        (cd "$frontend" && npm ci --no-audit --no-fund)
    fi
}

# Ctrl+C só chega a este proceso, o 1 do contedor: con wait aténdeo no momento, e o contedor
# remata con todo o que estea facendo.
trap 'exit 130' INT TERM
mkdir -p "$HOME"
(if is_new; then create; else complete; fi) &
wait "$!"
