#!/usr/bin/env bash
# Crea un proxecto Laravel configurado para DAW Dev (DWCS), con perfís de CSS
# intercambiables (pico, bootstrap, tailwind, none), base de datos (sqlite ou
# mariadb) e configuración opcional de API REST con CORS para Angular (:4200).
#
# Execútase como `daw-laravel-new` tanto desde o terminal do equipo (Linux,
# macOS ou Windows PowerShell/CMD) como dentro de `daw-shell` ou do Dev Container.
set -euo pipefail

PICO_VERSION='2.1.1'
PICO_URL="${DAW_PICO_CSS_URL:-https://raw.githubusercontent.com/picocss/pico/v${PICO_VERSION}/css/pico.min.css}"
PICO_SHA256="${DAW_PICO_CSS_SHA256:-fbc9a63fc9fc9f72d12fd7fc9806e11fa9f77ae4f9cad146b27003a1119ba3db}"

BOOTSTRAP_VERSION='5.3.9'
BOOTSTRAP_URL="${DAW_BOOTSTRAP_CSS_URL:-https://cdn.jsdelivr.net/npm/bootstrap@${BOOTSTRAP_VERSION}/dist/css/bootstrap.min.css}"
BOOTSTRAP_SHA256="${DAW_BOOTSTRAP_CSS_SHA256:-9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d}"

PICO_CACHE_NAME="pico-${PICO_VERSION}.min.css"
BOOTSTRAP_CACHE_NAME="bootstrap-${BOOTSTRAP_VERSION}.min.css"
DEFAULT_CORS_ORIGINS="${DAW_LARAVEL_CORS_ORIGINS:-http://localhost:4200,http://127.0.0.1:4200}"
ASSETS_CACHE="${DAW_ASSETS_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/daw-dev/assets}"

show_help() {
    cat << EOF
Uso: daw-laravel-new <cartafol> [opcións]

Crea un proxecto Laravel configurado para DAW Dev (DWCS), con perfís de estilos
intercambiables e soporte opcional de API REST lista para Angular (DWCC).

Opcións:
  --css <perfil>     Estilos: pico | bootstrap | tailwind | none
                     (por defecto: \${DAW_LARAVEL_CSS:-pico}, actual: ${DAW_LARAVEL_CSS:-pico})
  --db <motor>       Base de datos: sqlite | mariadb
                     (por defecto: \${DAW_LARAVEL_DB:-sqlite}, actual: ${DAW_LARAVEL_DB:-sqlite})
  --db-name <nome>   Nome da base de datos en MariaDB (por defecto: \${DB_NAME:-dwcs})
  --api              Instala API REST (install:api + CORS para Angular :4200)
  --version <ver>    Restrición de versión de laravel/laravel (ex.: ^13.0 ou ^14.0)
  --no-scaffold      Non engadir compoñentes Blade iniciais (<x-layout>, <x-alerta>)
  --no-migrate       Non executar as migracións
  -h, --help         Mostra esta axuda

Exemplos:
  daw-laravel-new U6/tenda
  daw-laravel-new U6/tenda --css bootstrap --db mariadb
  daw-laravel-new U6/tenda --css tailwind
  daw-laravel-new U7/api-tenda --api
EOF
}

die() {
    printf 'Erro: %s\n' "$*" >&2
    exit 1
}

warn() {
    printf 'Aviso: %s\n' "$*" >&2
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum < "$1" | awk '{print tolower($1)}'
    else
        shasum -a 256 < "$1" | awk '{print tolower($1)}'
    fi
}

# Pon en $2 o contido do temporal $1 e conserva os permisos de $2. Con mv quedaría o modo 600 de
# mktemp, e na aula Apache executa PHP como www-data: non podería ler o .env nin as vistas.
replace_content() {
    cat < "$1" > "$2"
    rm -f -- "$1"
}

# Laravel corta un valor sen comiñas no primeiro espazo ou #; entre comiñas dobres hai que
# escapar \, " e $.
dotenv_value() {
    local value=$1
    if [[ ! $value =~ ^[A-Za-z0-9_.,:/@%+=-]*$ ]]; then
        value=${value//\\/\\\\}
        value=${value//\"/\\\"}
        value=${value//\$/\\\$}
        value="\"$value\""
    fi
    printf '%s' "$value"
}

set_env_var() {
    local file=$1 key=$2 value=$3 tmp
    [[ -f $file ]] || return 0
    tmp=$(mktemp "${file}.XXXXXX")
    # O valor vai no contorno: con -v, awk interpretaría as súas barras invertidas.
    DAW_ENV_VALUE=$value awk -v k="$key" '
        BEGIN { done = 0; v = ENVIRON["DAW_ENV_VALUE"] }
        !done && ($0 ~ "^" k "=" || $0 ~ "^#[[:space:]]*" k "=") {
            print k "=" v
            done = 1
            next
        }
        { print }
        END {
            if (!done) {
                print k "=" v
            }
        }
    ' "$file" > "$tmp"
    replace_content "$tmp" "$file"
}

# Copia o recurso $1 da caché a $2. A caché garda os ficheiros co modo 600
# de mktemp; a copia leva 644 para que Apache (www-data) poida servila.
copy_cached_asset() {
    mkdir -p -- "$(dirname -- "$2")"
    cp -- "$ASSETS_CACHE/$1" "$2"
    chmod 644 "$2"
}

# Deixa na caché un recurso co SHA256 comprobado. Chámase antes de crear o proxecto: sen rede ou
# cun ficheiro alterado, a orde remata sen deixar nada a medias.
cache_verified_asset() {
    local label=$1 url=$2 expected_sha=$3 cache_name=$4
    local cached tmp actual
    expected_sha=$(printf '%s' "$expected_sha" | tr '[:upper:]' '[:lower:]')
    mkdir -p -- "$ASSETS_CACHE"
    cached="$ASSETS_CACHE/$cache_name"

    if [[ -f $cached ]]; then
        actual=$(sha256_of "$cached")
        if [[ $actual == "$expected_sha" ]]; then
            printf 'Estilos (%s): reutilizados desde a caché local verificada.\n' "$label"
            return 0
        fi
        rm -f -- "$cached"
    fi

    printf 'Descargando %s...\n' "$label"
    tmp=$(mktemp "$ASSETS_CACHE/.download-XXXXXX")
    if ! curl -fsSL --connect-timeout 15 --max-time 60 -o "$tmp" "$url"; then
        rm -f -- "$tmp"
        die "Non se puido descargar $label desde $url."
    fi
    actual=$(sha256_of "$tmp")
    if [[ $actual != "$expected_sha" ]]; then
        rm -f -- "$tmp"
        die "O SHA256 de $label non coincide (obtido: $actual; esperado: $expected_sha)."
    fi
    mv -f -- "$tmp" "$cached"
}

write_app_js() {
    local target=$1
    mkdir -p -- "$target/public/js"
    cat << 'EOF' > "$target/public/js/app.js"
// Punto de entrada de JavaScript para vistas Blade (ex. peticións con fetch()).
// O token CSRF de Laravel está dispoñible en:
//   document.querySelector('meta[name="csrf-token"]')?.content
EOF
}

write_pico_files() {
    local target=$1
    copy_cached_asset "$PICO_CACHE_NAME" "$target/public/css/pico.min.css"

    cat << 'EOF' > "$target/public/css/app.css"
/* Axustes mínimos sobre Pico CSS para alertas flash, erros e accións en táboas. */
.navegacion {
    border-bottom: 1px solid var(--pico-muted-border-color);
    margin-bottom: 1.5rem;
}

.alerta {
    padding: 0.75rem 1rem;
    margin-bottom: 1rem;
    border-radius: var(--pico-border-radius);
    border-left: 4px solid currentColor;
    background: var(--pico-card-background-color);
}

.alerta-ok {
    color: #1b6e35;
}

.alerta-erro {
    color: #b42318;
}

.alerta-aviso {
    color: #9a5b13;
}

.accions {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    align-items: center;
}

.accions form {
    margin: 0;
}

.accions button,
.accions [role="button"] {
    width: auto;
    margin: 0;
    padding: 0.35rem 0.75rem;
}

.erro-campo {
    display: block;
    margin-top: -0.5rem;
    margin-bottom: 0.75rem;
    font-size: 0.875rem;
    color: #b42318;
}
EOF
    write_app_js "$target"
}

write_bootstrap_files() {
    local target=$1
    copy_cached_asset "$BOOTSTRAP_CACHE_NAME" "$target/public/css/bootstrap.min.css"

    cat << 'EOF' > "$target/public/css/app.css"
/* Axustes mínimos sobre Bootstrap 5 para accións en táboas. */
.accions {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    align-items: center;
}

.accions form {
    margin: 0;
}
EOF
    write_app_js "$target"
    patch_bootstrap_paginator "$target/app/Providers/AppServiceProvider.php"
    check_patched "$target/app/Providers/AppServiceProvider.php" 'Paginator::useBootstrapFive' \
        "Engade \\Illuminate\\Pagination\\Paginator::useBootstrapFive(); no método boot() para paxinar con Bootstrap."
}

# Os parches dependen do formato dos ficheiros de Laravel, que pode cambiar nunha versión nova.
# Despois de cada un compróbase que quedou feito: se non, avisa e di como facelo á man.
check_patched() {
    local file=$1 expected=$2 advice=$3
    grep -Fq -- "$expected" "$file" 2>/dev/null || warn "Non se puido axustar $file automaticamente. $advice"
}

patch_bootstrap_paginator() {
    local provider=$1 tmp
    [[ -f $provider ]] || return 0
    if grep -q 'Paginator::useBootstrapFive' "$provider"; then
        return 0
    fi
    tmp=$(mktemp "${provider}.XXXXXX")
    awk '
        BEGIN { imported = 0; in_boot = 0; patched = 0 }
        /use Illuminate\\Pagination\\Paginator;/ { imported = 1 }
        {
            print
            if (!imported && /^use Illuminate\\Support\\ServiceProvider;/) {
                print "use Illuminate\\Pagination\\Paginator;"
                imported = 1
            }
            if (/function boot\(/) {
                in_boot = 1
            } else if (in_boot && !patched && /^[[:space:]]*\{[[:space:]]*$/) {
                print "        Paginator::useBootstrapFive();"
                patched = 1
                in_boot = 0
            }
        }
    ' "$provider" > "$tmp"
    replace_content "$tmp" "$provider"
}

write_none_files() {
    local target=$1
    mkdir -p -- "$target/public/css"
    cat << 'EOF' > "$target/public/css/app.css"
/* Folla de estilos mínima sen dependencias externas. */
:root {
    color-scheme: light dark;
    font-family: system-ui, -apple-system, sans-serif;
    line-height: 1.5;
}

body {
    margin: 0;
    padding: 0 1rem 2rem;
}

.contedor {
    max-width: 60rem;
    margin: 0 auto;
}

.navegacion {
    display: flex;
    justify-content: space-between;
    align-items: center;
    padding: 1rem 0;
    margin-bottom: 1.5rem;
    border-bottom: 1px solid color-mix(in srgb, currentColor 18%, transparent);
}

.navegacion ul {
    list-style: none;
    display: flex;
    gap: 1rem;
    margin: 0;
    padding: 0;
}

.alerta {
    padding: 0.75rem 1rem;
    margin-bottom: 1rem;
    border-radius: 0.375rem;
    border-left: 4px solid currentColor;
    background: color-mix(in srgb, currentColor 8%, transparent);
}

.alerta-ok { color: #1b6e35; }
.alerta-erro { color: #b42318; }
.alerta-aviso { color: #9a5b13; }

.accions {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    align-items: center;
}

.accions form { margin: 0; }
.erro-campo { display: block; font-size: 0.875rem; color: #b42318; }

table {
    width: 100%;
    border-collapse: collapse;
    margin: 1rem 0;
}

th, td {
    text-align: left;
    padding: 0.5rem 0.75rem;
    border-bottom: 1px solid color-mix(in srgb, currentColor 15%, transparent);
}
EOF
    write_app_js "$target"
}

patch_vite_config() {
    local vite_file=$1 tmp
    [[ -f $vite_file ]] || return 0
    if grep -q "host:[[:space:]]*'0.0.0.0'" "$vite_file" || grep -q 'host:[[:space:]]*"0.0.0.0"' "$vite_file"; then
        return 0
    fi
    tmp=$(mktemp "${vite_file}.XXXXXX")
    if grep -qE '^[[:space:]]*server:[[:space:]]*\{' "$vite_file"; then
        awk -v q="'" '
            BEGIN { patched = 0 }
            {
                print
                if (!patched && $0 ~ /^[[:space:]]*server:[[:space:]]*\{/) {
                    print "        host: " q "0.0.0.0" q ","
                    print "        hmr: { host: " q "localhost" q " },"
                    patched = 1
                }
            }
        ' "$vite_file" > "$tmp"
    else
        awk -v q="'" '
            BEGIN { patched = 0 }
            !patched && /^\}\);[[:space:]]*$/ {
                print "    server: {"
                print "        host: " q "0.0.0.0" q ","
                print "        hmr: { host: " q "localhost" q " },"
                print "    },"
                patched = 1
            }
            { print }
        ' "$vite_file" > "$tmp"
    fi
    replace_content "$tmp" "$vite_file"
}

write_blade_components() {
    local target=$1 css=$2 api=$3
    local comp_dir="$target/resources/views/components"
    mkdir -p -- "$comp_dir"

    case "$css" in
        pico)
            cat << 'EOF' > "$comp_dir/layout.blade.php"
@props(['titulo' => config('app.name', 'Laravel')])
<!DOCTYPE html>
<html lang="gl">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="csrf-token" content="{{ csrf_token() }}">
    <title>{{ $titulo }}</title>
    <link rel="stylesheet" href="{{ asset('css/pico.min.css') }}">
    <link rel="stylesheet" href="{{ asset('css/app.css') }}">
</head>
<body>
    <header class="container navegacion">
        <nav>
            <ul>
                <li><strong><a href="{{ url('/') }}">{{ config('app.name', 'Laravel') }}</a></strong></li>
            </ul>
            @isset($nav)
                <ul>{{ $nav }}</ul>
            @endisset
        </nav>
    </header>

    <main class="container">
        {{ $slot }}
    </main>

    <script src="{{ asset('js/app.js') }}" defer></script>
    @stack('scripts')
</body>
</html>
EOF
            cat << 'EOF' > "$comp_dir/alerta.blade.php"
@props(['tipo' => 'ok', 'mensaxe' => null])
@php
    $contido = $mensaxe ?? trim((string) $slot);
    $clases = [
        'ok' => 'alerta alerta-ok',
        'erro' => 'alerta alerta-erro',
        'aviso' => 'alerta alerta-aviso',
    ];
    $clase = $clases[$tipo] ?? 'alerta';
@endphp
@if ($contido !== '')
    <div role="alert" {{ $attributes->merge(['class' => $clase]) }}>
        {{ $contido }}
    </div>
@endif
EOF
            ;;
        bootstrap)
            cat << 'EOF' > "$comp_dir/layout.blade.php"
@props(['titulo' => config('app.name', 'Laravel')])
<!DOCTYPE html>
<html lang="gl">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="csrf-token" content="{{ csrf_token() }}">
    <title>{{ $titulo }}</title>
    <link rel="stylesheet" href="{{ asset('css/bootstrap.min.css') }}">
    <link rel="stylesheet" href="{{ asset('css/app.css') }}">
</head>
<body class="bg-light">
    <header class="navbar navbar-expand bg-white border-bottom mb-4">
        <div class="container">
            <a class="navbar-brand fw-semibold" href="{{ url('/') }}">{{ config('app.name', 'Laravel') }}</a>
            @isset($nav)
                <ul class="navbar-nav ms-auto gap-2">{{ $nav }}</ul>
            @endisset
        </div>
    </header>

    <main class="container pb-5">
        {{ $slot }}
    </main>

    <script src="{{ asset('js/app.js') }}" defer></script>
    @stack('scripts')
</body>
</html>
EOF
            cat << 'EOF' > "$comp_dir/alerta.blade.php"
@props(['tipo' => 'ok', 'mensaxe' => null])
@php
    $contido = $mensaxe ?? trim((string) $slot);
    $clases = [
        'ok' => 'alert alert-success',
        'erro' => 'alert alert-danger',
        'aviso' => 'alert alert-warning',
    ];
    $clase = $clases[$tipo] ?? 'alert alert-info';
@endphp
@if ($contido !== '')
    <div role="alert" {{ $attributes->merge(['class' => $clase]) }}>
        {{ $contido }}
    </div>
@endif
EOF
            ;;
        tailwind)
            cat << 'EOF' > "$comp_dir/layout.blade.php"
@props(['titulo' => config('app.name', 'Laravel')])
<!DOCTYPE html>
<html lang="gl">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="csrf-token" content="{{ csrf_token() }}">
    <title>{{ $titulo }}</title>
    @if (file_exists(public_path('build/manifest.json')) || file_exists(public_path('hot')))
        @vite(['resources/css/app.css', 'resources/js/app.js'])
    @endif
</head>
<body class="min-h-screen bg-slate-50 text-slate-900 antialiased">
    <header class="border-b border-slate-200 bg-white">
        <nav class="mx-auto flex max-w-5xl items-center justify-between px-4 py-3">
            <a class="text-lg font-semibold text-slate-900" href="{{ url('/') }}">{{ config('app.name', 'Laravel') }}</a>
            @isset($nav)
                <ul class="flex items-center gap-4 text-sm">{{ $nav }}</ul>
            @endisset
        </nav>
    </header>

    <main class="mx-auto max-w-5xl px-4 py-6">
        {{ $slot }}
    </main>

    @stack('scripts')
</body>
</html>
EOF
            cat << 'EOF' > "$comp_dir/alerta.blade.php"
@props(['tipo' => 'ok', 'mensaxe' => null])
@php
    $contido = $mensaxe ?? trim((string) $slot);
    $clases = [
        'ok' => 'mb-4 rounded-md border-l-4 border-emerald-600 bg-emerald-50 px-4 py-3 text-emerald-900',
        'erro' => 'mb-4 rounded-md border-l-4 border-red-600 bg-red-50 px-4 py-3 text-red-900',
        'aviso' => 'mb-4 rounded-md border-l-4 border-amber-600 bg-amber-50 px-4 py-3 text-amber-900',
    ];
    $clase = $clases[$tipo] ?? 'mb-4 rounded-md border-l-4 border-slate-500 bg-slate-100 px-4 py-3 text-slate-900';
@endphp
@if ($contido !== '')
    <div role="alert" {{ $attributes->merge(['class' => $clase]) }}>
        {{ $contido }}
    </div>
@endif
EOF
            ;;
        none)
            cat << 'EOF' > "$comp_dir/layout.blade.php"
@props(['titulo' => config('app.name', 'Laravel')])
<!DOCTYPE html>
<html lang="gl">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="csrf-token" content="{{ csrf_token() }}">
    <title>{{ $titulo }}</title>
    <link rel="stylesheet" href="{{ asset('css/app.css') }}">
</head>
<body>
    <header class="contedor navegacion">
        <strong><a href="{{ url('/') }}">{{ config('app.name', 'Laravel') }}</a></strong>
        @isset($nav)
            <ul>{{ $nav }}</ul>
        @endisset
    </header>

    <main class="contedor">
        {{ $slot }}
    </main>

    <script src="{{ asset('js/app.js') }}" defer></script>
    @stack('scripts')
</body>
</html>
EOF
            cat << 'EOF' > "$comp_dir/alerta.blade.php"
@props(['tipo' => 'ok', 'mensaxe' => null])
@php
    $contido = $mensaxe ?? trim((string) $slot);
    $clases = [
        'ok' => 'alerta alerta-ok',
        'erro' => 'alerta alerta-erro',
        'aviso' => 'alerta alerta-aviso',
    ];
    $clase = $clases[$tipo] ?? 'alerta';
@endphp
@if ($contido !== '')
    <div role="alert" {{ $attributes->merge(['class' => $clase]) }}>
        {{ $contido }}
    </div>
@endif
EOF
            ;;
    esac

    local api_label='Non configurada (engádea con php artisan install:api)'
    if [[ $api -eq 1 ]]; then
        api_label='Activa en routes/api.php (CORS para Angular :4200)'
    fi

    cat << 'EOF' > "$target/resources/views/welcome.blade.php"
<x-layout :titulo="config('app.name', 'Laravel')">
    <x-alerta tipo="ok" mensaxe="Proxecto Laravel configurado en DAW Dev." />

    <article>
        <header>
            <h1>{{ config('app.name', 'Laravel') }}</h1>
        </header>

        <table>
            <tbody>
                <tr>
                    <th scope="row">Laravel</th>
                    <td>{{ app()->version() }}</td>
                </tr>
                <tr>
                    <th scope="row">PHP</th>
                    <td>{{ PHP_VERSION }}</td>
                </tr>
                <tr>
                    <th scope="row">Estilos (CSS)</th>
                    <td>__CSS_PROFILE__</td>
                </tr>
                <tr>
                    <th scope="row">Base de datos</th>
                    <td>{{ config('database.default') }}</td>
                </tr>
                <tr>
                    <th scope="row">API REST</th>
                    <td>__API_LABEL__</td>
                </tr>
            </tbody>
        </table>

        <p>
            Edita <code>routes/web.php</code> e os compoñentes de
            <code>resources/views/components/</code>, e executa as probas con
            <code>php artisan test</code>.
        </p>
    </article>
</x-layout>
EOF

    local tmp
    tmp=$(mktemp "$target/resources/views/.welcome-XXXXXX")
    awk -v css="$css" -v api="$api_label" '
        {
            gsub(/__CSS_PROFILE__/, css)
            gsub(/__API_LABEL__/, api)
            print
        }
    ' "$target/resources/views/welcome.blade.php" > "$tmp"
    replace_content "$tmp" "$target/resources/views/welcome.blade.php"
}

patch_cors_config() {
    local cors_file=$1 tmp
    [[ -f $cors_file ]] || return 0
    if grep -q 'CORS_ALLOWED_ORIGINS' "$cors_file"; then
        return 0
    fi
    tmp=$(mktemp "${cors_file}.XXXXXX")
    awk -v q="'" '
        BEGIN { patched = 0; pat = q "allowed_origins" q "[[:space:]]*=>" }
        !patched && $0 ~ pat {
            print "    " q "allowed_origins" q " => array_values(array_filter(explode(" q "," q ", (string) env(" q "CORS_ALLOWED_ORIGINS" q ", " q "http://localhost:4200,http://127.0.0.1:4200" q ")))),"
            patched = 1
            next
        }
        { print }
    ' "$cors_file" > "$tmp"
    replace_content "$tmp" "$cors_file"
}

# Sen o trait HasApiTokens, $user->createToken() dá erro 500: install:api só pide engadilo.
patch_user_model() {
    local model=$1 tmp
    [[ -f $model ]] || return 0
    if grep -q 'HasApiTokens' "$model"; then
        return 0
    fi
    tmp=$(mktemp "${model}.XXXXXX")
    awk '
        !imported && /^use Illuminate\\Notifications\\Notifiable;/ {
            print
            print "use Laravel\\Sanctum\\HasApiTokens;"
            imported = 1
            next
        }
        imported && !used && /^[[:space:]]+use [A-Za-z, ]*Notifiable;/ {
            sub(/use /, "use HasApiTokens, ")
            used = 1
        }
        { print }
    ' "$model" > "$tmp"
    # As dúas liñas ou ningunha: só co import ou só co trait, a clase non funcionaría.
    if [[ $(grep -c 'HasApiTokens' "$tmp") -eq 2 ]]; then
        replace_content "$tmp" "$model"
    else
        rm -f -- "$tmp"
    fi
}

# As migracións e npm pódense repetir no proxecto xa creado: se fallan, avisa e segue.
run_migrations() {
    [[ $MIGRATE -eq 1 ]] || return 0
    (cd "$1" && php artisan migrate --force --no-interaction) \
        || warn "Fallaron as migracións. Corrixe o erro e executa: cd $1 && php artisan migrate"
}

configure_mariadb() {
    local target=$1 db_name=$2
    local db_host="${DB_HOST:-db}"
    local db_user="${DB_USER:-ad}"
    local db_pass="${DB_PASSWORD:-abc123..}"

    set_env_var "$target/.env" DB_CONNECTION mariadb
    set_env_var "$target/.env" DB_HOST "$(dotenv_value "$db_host")"
    set_env_var "$target/.env" DB_PORT 3306
    set_env_var "$target/.env" DB_DATABASE "$db_name"
    set_env_var "$target/.env" DB_USERNAME "$(dotenv_value "$db_user")"
    set_env_var "$target/.env" DB_PASSWORD "$(dotenv_value "$db_pass")"
    # O .env non vai a Git: a mostra leva o mesmo, sen o contrasinal.
    set_env_var "$target/.env.example" DB_CONNECTION mariadb
    set_env_var "$target/.env.example" DB_HOST "$(dotenv_value "$db_host")"
    set_env_var "$target/.env.example" DB_PORT 3306
    set_env_var "$target/.env.example" DB_DATABASE "$db_name"
    set_env_var "$target/.env.example" DB_USERNAME "$(dotenv_value "$db_user")"
    set_env_var "$target/.env.example" DB_PASSWORD ""
    [[ $MIGRATE -eq 1 ]] || return 0

    if command -v mariadb >/dev/null 2>&1 \
        && MYSQL_PWD="$db_pass" mariadb --protocol=TCP -h "$db_host" -u "$db_user" "$db_name" -e 'SELECT 1' >/dev/null 2>&1; then
        printf 'MariaDB dispoñible (%s@%s/%s): executando migracións...\n' "$db_user" "$db_host" "$db_name"
        run_migrations "$target"
    else
        warn "Non se puido conectar á base de datos '$db_name' en MariaDB ($db_host) como '$db_user'."
        warn "Arranca MariaDB con 'daw-start-db' (e crea a BD '$db_name' se non é 'dwcs') e executa: cd $target && php artisan migrate"
    fi
}

CSS_PROFILE="${DAW_LARAVEL_CSS:-pico}"
DB_ENGINE="${DAW_LARAVEL_DB:-sqlite}"
DB_TARGET_NAME="${DB_NAME:-dwcs}"
LARAVEL_VERSION="${DAW_LARAVEL_VERSION:-}"
ENABLE_API=0
SCAFFOLD=1
MIGRATE=1
TARGET=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --css)
            [[ $# -ge 2 ]] || die "Falta o argumento de --css (pico | bootstrap | tailwind | none)."
            CSS_PROFILE=$2
            shift 2
            ;;
        --db)
            [[ $# -ge 2 ]] || die "Falta o argumento de --db (sqlite | mariadb)."
            DB_ENGINE=$2
            shift 2
            ;;
        --db-name)
            [[ $# -ge 2 ]] || die "Falta o argumento de --db-name."
            DB_TARGET_NAME=$2
            shift 2
            ;;
        --version)
            [[ $# -ge 2 ]] || die "Falta o argumento de --version (ex.: ^13.0)."
            LARAVEL_VERSION=$2
            shift 2
            ;;
        --api)
            ENABLE_API=1
            shift
            ;;
        --no-scaffold)
            SCAFFOLD=0
            shift
            ;;
        --no-migrate)
            MIGRATE=0
            shift
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        -*)
            die "Opción descoñecida: $1 (usa --help)."
            ;;
        *)
            [[ -z $TARGET ]] || die "Só se admite un cartafol de destino (sobra: $1)."
            TARGET=$1
            shift
            ;;
    esac
done

[[ -n $TARGET ]] || { show_help >&2; exit 2; }
[[ ! -e $TARGET ]] || die "O destino xa existe: $TARGET"

case "$CSS_PROFILE" in
    pico|bootstrap|tailwind|none) ;;
    *) die "Perfil --css non válido: '$CSS_PROFILE' (usa: pico, bootstrap, tailwind ou none)." ;;
esac

case "$DB_ENGINE" in
    sqlite|mariadb) ;;
    *) die "Motor --db non válido: '$DB_ENGINE' (usa: sqlite ou mariadb)." ;;
esac

[[ $DB_TARGET_NAME =~ ^[A-Za-z0-9_]+$ ]] || die "Nome de base de datos non válido: '$DB_TARGET_NAME' (só letras, díxitos e _)."

if [[ -n $LARAVEL_VERSION && $LARAVEL_VERSION =~ [[:space:]] ]]; then
    die "Restrición de versión non válida: '$LARAVEL_VERSION'."
fi

command -v composer >/dev/null 2>&1 || die "Non se atopou composer. Executa esta orde dentro de daw-shell ou do Dev Container."
command -v php >/dev/null 2>&1 || die "Non se atopou php. Executa esta orde dentro de daw-shell ou do Dev Container."

case "$CSS_PROFILE" in
    pico) cache_verified_asset "Pico CSS v${PICO_VERSION}" "$PICO_URL" "$PICO_SHA256" "$PICO_CACHE_NAME" ;;
    bootstrap) cache_verified_asset "Bootstrap v${BOOTSTRAP_VERSION}" "$BOOTSTRAP_URL" "$BOOTSTRAP_SHA256" "$BOOTSTRAP_CACHE_NAME" ;;
esac

# Un proxecto a medias impediría repetir a orde («O destino xa existe»). O destino non existía
# (comprobouse arriba): o que hai nel creouno esta execución.
discard_incomplete_project() {
    local status=$?
    [[ $status -ne 0 && -d $TARGET ]] || return 0
    rm -rf -- "$TARGET"
    warn "Borrouse o proxecto incompleto $TARGET. Corrixe o erro e repite a orde."
}

parent_dir=$(dirname -- "$TARGET")
mkdir -p -- "$parent_dir"
trap discard_incomplete_project EXIT

composer_args=(create-project --prefer-dist --no-interaction laravel/laravel "$TARGET")
if [[ -n $LARAVEL_VERSION ]]; then
    composer_args+=("$LARAVEL_VERSION")
fi

printf 'Creando proxecto Laravel en %s (css=%s, db=%s%s)...\n' \
    "$TARGET" "$CSS_PROFILE" "$DB_ENGINE" "$( [[ $ENABLE_API -eq 1 ]] && printf ', api=si' || true )"
composer "${composer_args[@]}"

app_name=$(basename -- "$TARGET")
if [[ $app_name =~ ^[A-Za-z0-9._-]+$ ]]; then
    set_env_var "$TARGET/.env" APP_NAME "\"$app_name\""
fi

case "$CSS_PROFILE" in
    pico)
        write_pico_files "$TARGET"
        ;;
    bootstrap)
        write_bootstrap_files "$TARGET"
        ;;
    tailwind)
        patch_vite_config "$TARGET/vite.config.js"
        check_patched "$TARGET/vite.config.js" 0.0.0.0 \
            "Engade server: { host: '0.0.0.0', hmr: { host: 'localhost' } } para abrir Vite desde o navegador do equipo."
        if command -v npm >/dev/null 2>&1; then
            printf 'Instalando dependencias de Vite e Tailwind...\n'
            (cd "$TARGET" && npm install --no-audit --no-fund && npm run build) \
                || warn "Fallou npm; executa 'npm install && npm run build' dentro de $TARGET."
        else
            warn "Non se atopou npm; executa 'npm install && npm run build' dentro de $TARGET."
        fi
        ;;
    none)
        write_none_files "$TARGET"
        ;;
esac

if [[ $SCAFFOLD -eq 1 ]]; then
    write_blade_components "$TARGET" "$CSS_PROFILE" "$ENABLE_API"
fi

if [[ $ENABLE_API -eq 1 ]]; then
    printf 'Configurando API REST e CORS para Angular (%s)...\n' "$DEFAULT_CORS_ORIGINS"
    (cd "$TARGET" && php artisan install:api --without-migration-prompt --no-interaction)
    (cd "$TARGET" && php artisan config:publish cors --no-interaction)
    patch_cors_config "$TARGET/config/cors.php"
    check_patched "$TARGET/config/cors.php" CORS_ALLOWED_ORIGINS \
        "Pon en allowed_origins as orixes de Angular: $DEFAULT_CORS_ORIGINS."
    set_env_var "$TARGET/.env" CORS_ALLOWED_ORIGINS "$DEFAULT_CORS_ORIGINS"
    set_env_var "$TARGET/.env.example" CORS_ALLOWED_ORIGINS "$DEFAULT_CORS_ORIGINS"
    patch_user_model "$TARGET/app/Models/User.php"
    check_patched "$TARGET/app/Models/User.php" HasApiTokens \
        'Engade o trait Laravel\Sanctum\HasApiTokens á clase User para crear tokens de acceso.'
fi

if [[ $DB_ENGINE == mariadb ]]; then
    configure_mariadb "$TARGET" "$DB_TARGET_NAME"
elif [[ $ENABLE_API -eq 1 ]]; then
    run_migrations "$TARGET"
fi
trap - EXIT

printf '\nProxecto listo en %s\n' "$TARGET"
printf '  cd %s\n' "$TARGET"
printf '  php artisan serve                  # http://localhost:8000/\n'
if [[ $CSS_PROFILE == tailwind ]]; then
    printf '  npm run dev -- --host 0.0.0.0      # Vite en http://localhost:5173/\n'
fi
printf '  php artisan test                   # Probas automáticas\n'
