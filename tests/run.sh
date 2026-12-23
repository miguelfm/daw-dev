#!/usr/bin/env bash
# Executa as probas do proxecto, todas á vez e cada suite no seu proceso: un fallo non agocha
# as demais. É o mesmo que fai a CI (.github/workflows/classroom.yml).
#
#   tests/run.sh                todas, agás devcontainer
#   tests/run.sh lint linux     só esas
#   tests/run.sh --list         os nomes das suites
#
# Cada tests/*.py é unha suite co seu nome; ademais están lint e powershell (classroom.ps1).
# devcontainer usa Docker de verdade e a CLI de Dev Containers: hai que pedila polo nome.
# As demais traballan en directorios temporais e non tocan a instalación do equipo.
# Fan falta python3, git e, para case todas, PowerShell 7 (pwsh, ou a súa ruta en PWSH_BIN).
set -euo pipefail
cd "$(dirname "$0")/.."

SHELLCHECK_IMAGE=koalaman/shellcheck:v0.11.0
SKIP=77

list_suites() {
    printf '%s\n' lint powershell
    local file
    for file in tests/*.py; do basename "$file" .py; done
}

# Fóra da CI, unha ferramenta que falta salta a suite e dío ao final; na CI é un erro.
missing_tool() {
    echo "Falta $1."
    [[ -z ${CI:-} ]] || exit 1
    exit "$SKIP"
}

run_suite() {
    case "$1" in
        lint)
            local scripts=() file
            while IFS= read -r file; do
                [[ ! -f $file ]] || scripts+=("$file")
            done < <(git ls-files --cached --others --exclude-standard '*.sh')
            for file in "${scripts[@]}"; do bash -n "$file"; done
            python3 - scripts/*.py tests/*.py <<'PY'
import ast, pathlib, sys
for name in sys.argv[1:]:
    ast.parse(pathlib.Path(name).read_text(encoding='utf-8'), name)
PY
            if command -v shellcheck >/dev/null 2>&1; then
                shellcheck -S warning "${scripts[@]}"
            elif docker info >/dev/null 2>&1; then
                docker run --rm --network none -v "$PWD:/mnt:ro" -w /mnt "$SHELLCHECK_IMAGE" -S warning "${scripts[@]}"
            else
                missing_tool 'shellcheck (ou Docker)'
            fi
            echo "OK: ${#scripts[@]} scripts de shell e a sintaxe de Python"
            ;;
        powershell)
            command -v "${PWSH_BIN:-pwsh}" >/dev/null 2>&1 || missing_tool 'PowerShell 7 (pwsh)'
            # En catro quendas á vez: é a suite máis longa.
            local part pid pids=() status=0
            for part in 1 2 3 4; do
                "${PWSH_BIN:-pwsh}" -NoProfile -File tests/classroom.ps1 -Part "$part" -Parts 4 &
                pids+=("$!")
            done
            for pid in "${pids[@]}"; do wait "$pid" || status=1; done
            return "$status"
            ;;
        *)
            [[ -f tests/$1.py ]] || { echo "Suite descoñecida: $1 (usa --list)" >&2; exit 2; }
            if grep -q PWSH_BIN "tests/$1.py"; then
                command -v "${PWSH_BIN:-pwsh}" >/dev/null 2>&1 || missing_tool 'PowerShell 7 (pwsh)'
            fi
            python3 "tests/$1.py"
            ;;
    esac
}

case "${1:-}" in
    --list) list_suites; exit 0 ;;
    --one) run_suite "$2"; exit 0 ;;
    -h|--help) sed -n '2,13s/^# \{0,1\}//p' "$0"; exit 0 ;;
esac

if [[ $# -eq 0 ]]; then
    # shellcheck disable=SC2046
    set -- $(list_suites | grep -vx devcontainer)
fi
if [[ $# -eq 1 ]]; then
    run_suite "$1"
    exit 0
fi

LOGS=$(mktemp -d "${TMPDIR:-/tmp}/daw-tests.XXXXXX")
for suite in "$@"; do
    (
        status=0 start=$SECONDS
        "$BASH" "$0" --one "$suite" > "$LOGS/$suite.log" 2>&1 || status=$?
        echo "$status $((SECONDS - start))" > "$LOGS/$suite.status"
    ) &
done
wait

failed='' skipped=''
for suite in "$@"; do
    read -r status seconds < "$LOGS/$suite.status"
    case "$status" in
        0) result=OK ;;
        "$SKIP") result="SALTADA: $(tail -n 1 "$LOGS/$suite.log")"; skipped+=" $suite" ;;
        *) result=FALLO; failed+=" $suite" ;;
    esac
    printf '%-14s %3ss  %s\n' "$suite" "$seconds" "$result"
    [[ -z ${GITHUB_ACTIONS:-} ]] || { echo "::group::$suite"; cat "$LOGS/$suite.log"; echo '::endgroup::'; }
done
[[ -z $skipped ]] || echo "Sen probar:$skipped"
if [[ -n $failed ]]; then
    for suite in $failed; do
        printf '\n===== %s =====\n' "$suite"
        tail -n 60 "$LOGS/$suite.log"
    done
    printf '\nFallaron:%s. Rexistros completos en %s\n' "$failed" "$LOGS"
    exit 1
fi
rm -rf -- "$LOGS"
