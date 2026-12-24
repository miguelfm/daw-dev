# Arquitectura e mantemento

Para quen modifique daw-dev. Para usalo, a [guía de DAW Dev](guia-daw-dev.md).

## As pezas

Todo xira arredor de `compose.yaml`. As ordes `daw-*` son capas finas por riba, e en todos os
sistemas acaban no mesmo script, `scripts/daw.sh`:

```
Linux e macOS   ~/.local/bin/daw-*  ─────────────────────────────┐
                                                                 ├─► scripts/daw.sh ─► docker compose
Windows         daw-*.cmd ─► windows/daw.ps1 ─► wsl.exe ─────────┘        │
                                                                          └─► scripts/daw_helpers.py
Aula            windows/classroom/ (paquete, WinRM) ─► a mesma contorna en ~/.daw de cada conta
```

- **`scripts/daw.sh`** decide a acción polo nome co que o chaman. É o único sitio con lóxica de arranque.
- **`scripts/daw_helpers.py`** ten o que en Bash sería fráxil: JSON, `.env`, configuración de SSH e de VS
  Code. Só usa a biblioteca estándar.
- **`windows/daw.ps1`** busca a distribución e o proxecto, e manda a orde a `daw.sh` dentro de WSL.
- **`windows/classroom/daw-classroom.psm1`** ten as funcións comúns do despregamento. O [README dos
  scripts de aula](../windows/classroom/README.md) explica cada script. Cada conta ten a súa copia da
  contorna: `Get-DawAccountStatus` compáraa co paquete do posto, e as ordes `daw-*` non arrancan a
  dunha conta atrasada.
- **A aula** non ten unha copia dos ficheiros: `overlay/` só leva o que é distinto, e o resto cópiase
  deste repositorio (`$sharedPaths`, no módulo).

## Onde se define cada cousa

| Que | Onde |
|---|---|
| Servizos, portos, montaxes e versións de MariaDB e phpMyAdmin | `compose.yaml` |
| Valores que pode cambiar cada persoa | `.env.example` |
| Versións de PHP, Node.js, Hurl e extensións | `Dockerfile` |
| Versións de Node.js e Angular CLI do frontend | `docker/angular/Dockerfile`. A de Angular CLI, tamén no `Dockerfile` de PHP, para o PFC |
| Dev Containers de PHP e de Angular | `.devcontainer/` e `angular/.devcontainer/`; na aula, `html/` e `angular/` de `windows/classroom/overlay/` |
| Proxecto de fin de ciclo (`daw-code-pfc`, `daw-remove-pfc`) | `scripts/pfc/`: quen o crea, a súa base de datos e os modelos de VS Code e do Dev Container. Quen o borra: `remove_pfc`, en `scripts/daw.sh` |
| Lista de ordes de Linux, macOS e o modelo da aula | `LINUX_COMMANDS` e `MODEL_COMMANDS`, en `scripts/daw.sh` |
| Lista de ordes de Windows | `$commands`, en `windows/install-daw-commands.ps1` |
| Rutas, nomes e rede da aula | primeiras funcións e `Get-DawComputer`, en `daw-classroom.psm1` |

As versións dos `Dockerfile` propónaas Dependabot, que só le as liñas `FROM`: unha imaxe nova ten que ir
nunha delas. As de MariaDB e phpMyAdmin súbense á man.

## Engadir unha orde

1. En `scripts/daw.sh`: a lista `LINUX_COMMANDS` (e `MODEL_COMMANDS`, se vai na aula), o nome no `case` que
   escolle a acción, a acción e a axuda.
2. En `windows/install-daw-commands.ps1`, a lista `$commands`; en `windows/daw.ps1`, a acción e a axuda.
3. Se é só dun sistema, a excepción en `test_commands_match_across_platforms`, en `tests/linux.py`.

As probas detectan unha orde que falte nun dos sistemas, na axuda de Linux ou nas accións.

## Regras do código

- **Bash 3.2 e ferramentas BSD** nos scripts do anfitrión, polos Mac: sen táboas asociativas, `mapfile` nin
  `sed -i`, e unha matriz que poida estar baleira escríbese `${A[@]+"${A[@]}"}`.
- **Nunca `orde | grep -q` con `pipefail`**: `grep` pecha a canalización ao atopar o texto e a orde pode rematar
  con erro. Garda a saída nunha variable e usa `grep -q … <<< "$saida"`.
- **Windows PowerShell 5.1**, o que trae Windows: os `.ps1` van en CRLF e con BOM. Sen BOM, le mal os acentos.
- **Sen comiñas dobres** nos textos de `sh -c '…'` que `daw.ps1` pasa a `wsl.exe`: pérdense polo camiño.
- **Ficheiros da persoa** (`~/.ssh/config`, VS Code): escríbense dunha vez, con `_write_atomic`.
- **Portos** en `127.0.0.1`, porque as credenciais por defecto son públicas.

## Probas

```bash
./tests/run.sh                 # todas, á vez (menos dun minuto)
./tests/run.sh linux lint      # só esas; --list amosa os nomes
./tests/run.sh devcontainer    # con Docker de verdade e a CLI de Dev Containers
./scripts/check.sh --build     # a contorna completa, cos contedores
```

Fan falta `python3`, `git` e PowerShell 7 (`pwsh`, ou a súa ruta en `PWSH_BIN`). Sen `pwsh`, as suites que o
precisan sáltanse e dío ao final. Un ficheiro novo en `tests/*.py` xa conta como suite.

En GitHub Actions, `classroom.yml` executa o mesmo en Linux e nas dúas versións de PowerShell de Windows, e
`macos.yml`, os scripts do anfitrión nun Mac. Vai á parte porque GitHub ás veces non ten máquinas macOS libres:
se aparece cancelado e sen pasos, non é un fallo, e repítese con `gh run rerun`.

`ci.yml` constrúe e proba as imaxes e publícaas desde `main`. Cada luns reconstrúeas sen caché: coa caché, sen
unha imaxe base nova, as actualizacións de seguridade non entraban. Os traballos que publican non se executan nas
PR: un cambio neles, ou nas accións de GitHub que usan, só se proba ao fusionalo. Se fallan, segue publicada a
imaxe anterior.

## Documentación

| Para | Ficheiros |
|---|---|
| Alumnado, tamén en PDF | `docs/guia-daw-dev.md`, `docs/guia-laravel-alumnado.md`, `docs/guia-angular-alumnado.md` e `docs/guia-pfc-alumnado.md` |
| Windows na casa | `docs/wsl2-administracion.md`, `docs/wsl2-alumnado.md`, `docs/windows11-contedores.md` e `docs/vscode-perfis.md` |
| Aula | `docs/aula-windows11.md` (instalación), `docs/actualizacion-aula.md` (cambios) e `windows/classroom/README.md` (scripts) |
| Rexistros dunha data, que non se actualizan | `docs/aula-correccions-*.md`, `docs/aula-despregamento-*.md` e `docs/aula-validacion.md` |

A aula leva os PDF das guías do alumnado. Ao cambiar unha, xera tamén o seu PDF con
[md2pdf](https://github.com/miguelfm/md2pdf), porque ningunha proba comproba que estea ao día:

```bash
md2pdf --no-toc docs/guia-daw-dev.md
```
