#!/usr/bin/env bash
# Comproba que a contorna DAW Dev funciona e mostra un informe.
#
# Uso:  ./scripts/check.sh [--build] [--all | --doc | --frontend]
#   --build        reconstrúe a imaxe antes de comprobar
#   --doc          comproba tamén a documentación sen conexión (daw-start-doc)
#   --frontend     comproba tamén o frontend Angular e o acceso SSH dwcc-angular
#   --all          equivalente a --doc --frontend
#
# Arranca a contorna se non está en marcha. Non borra datos nin cambia a configuración:
# os ficheiros de proba que crea en www/ elimínanse ao rematar.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

BUILD=()
CHECK_DOC=0
CHECK_FRONTEND=0
for opcion in "$@"; do
    case $opcion in
        --build) BUILD=(--build) ;;
        --doc) CHECK_DOC=1 ;;
        --frontend) CHECK_FRONTEND=1 ;;
        --all) CHECK_DOC=1; CHECK_FRONTEND=1 ;;
        -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Opción descoñecida: $opcion (usa --help)" >&2; exit 2 ;;
    esac
done

LOG=$(mktemp "${TMPDIR:-/tmp}/daw-dev-check.XXXXXX")
ESCOITA=""
WWW=""
PROBA=".comprobar-$$"
OS_NAME=$(uname -s)
cleanup() {
    rm -f -- "$LOG"
    [[ -n $ESCOITA ]] && rm -f -- "$ESCOITA"
    [[ -n $WWW ]] && rm -f -- "$WWW/$PROBA.php" "$WWW/$PROBA.txt"
}
trap cleanup EXIT

FALLOS=0
ok()     { printf '\033[32mOK\033[0m     %s\n' "$*"; }
fallo()  { printf '\033[31mFALLO\033[0m  %s\n' "$*"; FALLOS=$((FALLOS + 1)); }
aviso()  { printf '\033[33mAVISO\033[0m  %s\n' "$*"; }
seccion() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
# Últimas liñas dun arranque fallido. Na CI vai antes o rexistro enteiro: as últimas liñas dun
# build só repiten a orde do Dockerfile, e a causa queda máis arriba.
amosar_log() {
    if [[ ${GITHUB_ACTIONS:-} == true ]]; then
        echo '::group::Rexistro completo'
        cat "$LOG"
        echo '::endgroup::'
    fi
    tail -n 40 "$LOG"
}
# Páxina de estado como táboa de texto: "✔ nome detalle"
estado() { curl -sk "${1%/}/index.php" | sed -n '/<table>/,/<\/table>/p' | sed 's/<[^>]*>/ /g' | tr -s ' \n' | grep -v '^ *$' | paste - - -; }

seccion "Sistema"
if [[ $OS_NAME == Darwin ]]; then
    echo "$(sw_vers -productName 2>/dev/null || echo macOS) $(sw_vers -productVersion 2>/dev/null || true) · $(uname -m)"
elif [[ -r /etc/os-release ]]; then
    # shellcheck source=/dev/null
    . /etc/os-release && echo "${PRETTY_NAME:-?} · kernel $(uname -r)"
fi
grep -qi microsoft /proc/version 2>/dev/null && echo "WSL2 detectado"
echo "Usuario: $(id -un) (uid $(id -u))"
docker version --format 'Docker Engine {{.Server.Version}}' 2>/dev/null || { fallo "Docker non responde"; exit 1; }
docker compose version
if command -v python3 >/dev/null 2>&1; then
    stale_vscode=$(python3 scripts/daw_helpers.py prune-vscode-stale --check-only 2>/dev/null || true)
    if [[ -n $stale_vscode ]]; then
        while IFS= read -r stale_path; do
            [[ -n $stale_path ]] || continue
            aviso "VS Code lembra un Dev Container nun cartafol inexistente ($stale_path): ao abrilo pode mostrar «docker command not found»; abre a contorna con daw-code"
        done <<< "$stale_vscode"
    fi
fi

seccion "Arranque"
# Os contedores dos servizos anteriores ao 27-11-2026 ocuparían os portos.
bash scripts/daw.sh remove-old-services
# Un Dev Container aberto compróbase tal como está: Compose recrearía backend-c coa
# definición de daw-start e VS Code quedaría en «Cannot reconnect».
en_devcontainer() {
    [[ -n $1 && -n $(docker inspect -f '{{index .Config.Labels "devcontainer.local_folder"}}' "$1" 2>/dev/null) ]]
}
SERVIZOS=()
DEVCONTAINER=
if en_devcontainer "$(docker compose ps -q --status running backend 2>/dev/null)"; then
    DEVCONTAINER=1 SERVIZOS=(db db-admin)
    aviso "backend-c está aberto en Dev Containers: compróbase sen recrealo${BUILD[*]:+, e sen --build}"
    BUILD=()
fi
inicio=$SECONDS
# ${X[@]+"${X[@]}"}: no Bash 3.2 de macOS, un array baleiro con set -u é unha variable sen definir.
if docker compose up -d ${BUILD[@]+"${BUILD[@]}"} --wait --wait-timeout 300 ${SERVIZOS[@]+"${SERVIZOS[@]}"} > "$LOG" 2>&1; then
    ok "docker compose up${BUILD[*]:+ ${BUILD[*]}} en $((SECONDS - inicio)) s"
else
    fallo "docker compose up: últimas liñas do log:"; amosar_log
    exit 1
fi
docker compose ps --format '{{.Service}}: {{.Status}}'

# Portos e cartafol reais (respectan o .env)
porto() { docker compose --profile frontend --profile doc port "$1" "$2" 2>/dev/null | head -n 1 | sed 's/.*://'; }
WEB="http://localhost:$(porto backend 80)"
PMA="http://localhost:$(porto db-admin 80)"
CONTEDOR=$(docker compose ps -q backend)
WWW=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/www/html"}}{{.Source}}{{end}}{{end}}' "$CONTEDOR")
IMAXE=$(docker inspect -f '{{.Config.Image}}' "$CONTEDOR")

seccion "Páxina de estado ($WEB)"
for _ in $(seq 1 15); do curl -s -o /dev/null "$WEB/" && break; sleep 1; done
# A saída vai a variables antes de grep -q: con pipefail, grep pecha a canalización coa primeira
# coincidencia e a orde que escribe pode dar erro.
listaxe=$(curl -fsS "$WEB/")
if grep -Eq 'href="(\./)?index\.php"' <<< "$listaxe"; then
    ok "listaxe de directorios mesmo con index.php"
else
    fallo "a raíz non mostra a listaxe de ficheiros"
fi
E=$(estado "$WEB/")
echo "$E"
if [ "$(grep -c '✔' <<< "$E")" -ge 10 ] && ! grep -q '✘' <<< "$E"; then ok "todo en verde"; else fallo "hai comprobacións en vermello"; fi
SERVIDOR=$(grep -o 'Servidor web.*' <<< "$E" | awk -F'\t' '{print $2}' | sed 's/^ *//')

seccion "Ferramentas no contedor"
if docker compose exec -T -u ad backend sh -ec 'test "$HOME" = /home/ad && ! id dev >/dev/null 2>&1 && ! getent group dev && test ! -e /home/dev && test ! -L /home/dev'; then
    ok "conta ad e directorio /home/ad"
else
    fallo "a imaxe web non ten a conta ad limpa"
fi
alumnado=$(docker compose exec -T -u ad backend sh -c 'MYSQL_PWD="$DB_PASSWORD" mysql -h "$DB_HOST" -u "$DB_USER" "$DB_NAME" -e "SELECT nome FROM alumnado"' 2>/dev/null)
if grep -q 'Uxía' <<< "$alumnado"; then
    ok "cliente mysql e acentos (utf8mb4)"
else
    fallo "cliente mysql (credenciais cambiadas no .env? BD sen os datos de exemplo?)"
fi
if docker compose exec -T -u ad backend bash -c 'd=$(mktemp -d) && cd "$d" && composer require -q psr/log >/dev/null 2>&1 && test -f vendor/autoload.php; r=$?; rm -rf "$d"; exit $r'; then
    ok "composer require"
else
    fallo "composer require (sen acceso a packagist.org?)"
fi
if tools=$(docker compose exec -T -u ad backend sh -ec 'php -m | grep -qx pcntl && printf "Node %s · npm %s · SQLite %s · %s" "$(node -v)" "$(npm -v)" "$(sqlite3 --version | cut -d" " -f1)" "$(hurl --version | head -n 1 | cut -d" " -f1-2)"' 2>/dev/null); then
    ok "ferramentas Laravel/API (ext/pcntl · $tools)"
else
    fallo "faltan ferramentas de Laravel/API en backend (pcntl, node, npm, sqlite3 ou hurl)"
fi
if laravel_cfg=$(docker compose exec -T -u ad backend sh -ec 'test -x /usr/local/bin/daw-laravel-new && daw-laravel-new --help >/dev/null && printf "CSS=%s · BD=%s" "${DAW_LARAVEL_CSS:-pico}" "${DAW_LARAVEL_DB:-sqlite}"' 2>/dev/null); then
    ok "daw-laravel-new dispoñible ($laravel_cfg)"
else
    fallo "daw-laravel-new non está montado ou executable en backend"
fi

seccion "Ficheiros e permisos"
echo '<?php file_put_contents(__DIR__ . "/'"$PROBA"'.txt", "x"); echo "v1";' > "$WWW/$PROBA.php"
if [ "$(curl -s "$WEB/$PROBA.php")" = v1 ] && [ -f "$WWW/$PROBA.txt" ]; then
    if [[ $OS_NAME == Darwin ]]; then
        dono=$(stat -f %u "$WWW/$PROBA.txt")
    else
        dono=$(stat -c %u "$WWW/$PROBA.txt")
    fi
    if [ "$dono" = "$(id -u)" ]; then
        ok "os ficheiros que crea PHP son de $(id -un)"
    else
        fallo "os ficheiros que crea PHP son do uid $dono, non do teu ($(id -u)): pon USER_UID/USER_GID no .env e executa docker compose build"
    fi
else
    fallo "PHP non executa ficheiros novos de www/"
fi
echo '<?php file_put_contents(__DIR__ . "/'"$PROBA"'.txt", "x"); echo "v2";' > "$WWW/$PROBA.php"
if [ "$(curl -s "$WEB/$PROBA.php")" = v2 ]; then ok "os cambios vense ao momento (OPcache)"; else fallo "os cambios non se ven ao recargar"; fi

seccion "Xdebug"
# Simula VS Code escoitando no porto 9003 deste equipo (en WSL2: dentro de Debian) ou, nun
# Dev Container, dentro do contedor, onde Xdebug conecta (client_host=localhost)
ESCOITA=$(mktemp "${TMPDIR:-/tmp}/daw-dev-xdebug.XXXXXX")
ESCOITA_PHP='
    $s = @stream_socket_server("tcp://0.0.0.0:9003");
    if (!$s) { echo "OCUPADO"; exit; }
    $c = @stream_socket_accept($s, 15);
    echo $c ? fread($c, 4096) : "SEN_CONEXION";'
if [[ -n $DEVCONTAINER ]]; then
    docker compose exec -T backend php -n -r "$ESCOITA_PHP" > "$ESCOITA" 2>&1 &
elif [[ $OS_NAME == Darwin ]] && command -v python3 >/dev/null 2>&1; then
    python3 -c '
import socket
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
try:
    s.bind(("0.0.0.0", 9003))
except OSError:
    print("OCUPADO"); raise SystemExit(0)
s.listen(1); s.settimeout(15)
try:
    c, _ = s.accept(); c.settimeout(5)
    print(c.recv(4096).decode("utf-8", "replace"))
except OSError:
    print("SEN_CONEXION")
' > "$ESCOITA" 2>&1 &
else
    docker run --rm --network host --entrypoint php "$IMAXE" -n -r "$ESCOITA_PHP" > "$ESCOITA" 2>&1 &
fi
sleep 3
curl -s -m 10 -o /dev/null "$WEB/info.php"
wait
if grep -q 'fileuri=' "$ESCOITA"; then
    ok "Xdebug conecta co depurador do porto 9003"
elif grep -q OCUPADO "$ESCOITA"; then
    aviso "o porto 9003 está ocupado (VS Code xa escoitando?): non se comproba"
else
    fallo "Xdebug non conectou co porto 9003 (cortalumes?)"
fi
t=$(curl -s -o /dev/null -w '%{time_total}' "$WEB/info.php")
echo "       tempo de resposta sen depurador: ${t}s"

seccion "phpMyAdmin ($PMA)"
codigo=$(curl -s -o /dev/null -w '%{http_code}' "$PMA/")
if [ "$codigo" = 200 ]; then ok "phpMyAdmin responde"; else fallo "phpMyAdmin responde $codigo"; fi

if [[ $CHECK_DOC -eq 1 ]]; then
    seccion "Documentación sen conexión"
    if bash scripts/daw.sh start-doc > "$LOG" 2>&1; then
        ok "daw-start-doc"
        for spec in "doc-php:80:PHP:/pagefind/pagefind-ui.js" "doc-web:9292:Web:/pagefind/pagefind-ui.js" "doc-laravel:80:Laravel:"; do
            IFS=: read -r svc cport label extra <<< "$spec"
            hport=$(porto "$svc" "$cport")
            if [[ -z $hport ]]; then
                fallo "$label ($svc): sen porto publicado"
                continue
            fi
            url="http://localhost:$hport"
            code=$(curl -s -o /dev/null -w '%{http_code}' "$url/")
            if [[ $code == 200 ]]; then
                if [[ -n $extra ]]; then
                    extra_code=$(curl -s -o /dev/null -w '%{http_code}' "$url$extra")
                    if [[ $extra_code == 200 ]]; then
                        ok "$label responde ($url/) con buscador"
                    else
                        fallo "$label ($url$extra) responde $extra_code"
                    fi
                else
                    ok "$label responde ($url/)"
                fi
            else
                fallo "$label ($url/) responde $code"
            fi
        done
    else
        fallo "daw-start-doc: últimas liñas do log:"; amosar_log
    fi
fi

if [[ $CHECK_FRONTEND -eq 1 ]]; then
    seccion "Frontend (Angular)"
    versions='printf "Node %s · Angular CLI %s\n" "$(node -v)" "$(ng version 2>/dev/null | sed -n "s/.*Angular CLI[[:space:]]*:[[:space:]]*//p" | head -n 1)"'
    fe_id=$(docker compose --profile frontend ps -q --status running frontend 2>/dev/null)
    if en_devcontainer "$fe_id"; then
        aviso "frontend-c está aberto en Dev Containers, sen SSH: compróbase sen recrealo"
        if fe_out=$(docker exec -u node "$fe_id" sh -c "$versions" 2>"$LOG"); then
            ok "frontend-c (${fe_out})"
        else
            fallo "frontend-c non executa Node ou Angular CLI:"; tail -10 "$LOG"
        fi
    elif bash scripts/daw.sh start-frontend > "$LOG" 2>&1; then
        ok "daw-start-frontend"
        fe_id=$(docker compose --profile frontend ps -q frontend 2>/dev/null)
        fe_health=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$fe_id" 2>/dev/null)
        if [[ $fe_health == healthy ]]; then
            ok "frontend-c healthy"
        else
            fallo "frontend-c estado de saúde: ${fe_health:-descoñecido}"
        fi
        if command -v ssh >/dev/null 2>&1; then
            if ssh_out=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=5 dwcc-angular \
                "$versions" 2>"$LOG"); then
                ok "SSH dwcc-angular (${ssh_out})"
            else
                fallo "SSH dwcc-angular fallou:"; tail -10 "$LOG"
            fi
        else
            aviso "non se atopou ssh; non se comproba a conexión dwcc-angular"
        fi
    else
        fallo "daw-start-frontend: últimas liñas do log:"; amosar_log
    fi
fi

seccion "Resultado"
echo "Servidor: ${SERVIDOR:-?} · imaxe: $IMAXE"
if [ "$FALLOS" -eq 0 ]; then ok "todo correcto"; else fallo "$FALLOS comprobacións fallaron"; fi
exit $(( FALLOS > 0 ))
