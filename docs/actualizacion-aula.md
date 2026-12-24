# Guía de actualización segura da aula (posto do profesor)

Esta guía recolle os comandos exactos no **posto do profesor** (PowerShell con
permisos de administración, por exemplo en `A34EQ100` ou `A31EQ100`) para levar
calquera cambio de `daw-dev` a todos os postos da aula **sen reinstalar WSL nin
perder o traballo do alumnado** (`~/html`, `~/data`, `~/angular` e MariaDB).

Todas as ordes supoñen:

- Repositorio actualizado no posto do profesor (`cd C:\ruta\daw-dev` e `git pull`).
- Paquete da aula en `$pkg = 'C:\DAW-Paquete-2026'` (substitúeo pola túa ruta).
- Aula `34` e postos `1..35` (para a aula `31`, cambia `-Classroom 31 -Number @(1..30)`).

## Regra de ouro antes de despregar en toda a aula

1. **Proba sempre primeiro nun único posto** (por exemplo `-Number 16` na aula 34
   ou `-Number 1` na aula 31) e comproba cunha conta de proba (`daw-activate` +
   `-Action Verify`) antes de lanzar `-Number @(1..35) -ThrottleLimit 5`.
2. **Non uses `-Reinstall`** nas actualizacións normais: `-Reinstall` elimina a
   distribución `linux` da conta (e a súa base de datos). As receitas 1 a 5
   conservan sempre o código web, os datos, Angular e MariaDB.
3. **`CopyPackage` é incremental:** só transfire pola rede os ficheiros cuxo
   tamaño ou data cambiou (non volve copiar `linux.tar.gz` se non se reconstruíu)
   e comproba o SHA-256 de todo o paquete en cada posto.

## Táboa de decisión rápida

| Que cambiou en `daw-dev`? | Cómpre reconstruír `linux.tar.gz`? | Receita |
|---|---|---|
| Scripts (`daw.sh`, `laravel-new.sh`, `daw.ps1`), `compose.yaml`, configuración de Apache ou MariaDB (`docker/`), `overlay/`, guías PDF ou lanzadores `daw-*` | **Non** | [Receita 1](#receita-1-scripts-compose-overlay-lanzadores-ou-guías) |
| Nova versión de `ghcr.io/miguelfm/daw-php:8.6` coa mesma etiqueta (ex.: a do 23-12-2026, con PHP 8.6.1, ou futuro **Xdebug 3.6.0 estable**) | **Non** | [Receita 2](#receita-2-actualizar-a-imaxe-daw-php86-sen-reconstruír-o-modelo) |
| Nova versión de `daw-angular:22` ou documentación sen conexión (`daw-doc-*`) | **Non** | [Receita 3](#receita-3-actualizar-angular-ou-a-documentación-sen-conexión) |
| Nova extensión de VS Code (ex.: `onecentlin.laravel-blade`) ou actualización de VS Code nos postos (novo commit de VS Code Server) | **Non** | [Receita 4](#receita-4-extensións-de-vs-code-ou-actualización-de-vs-code-nos-postos) |
| Varios cambios á vez (imaxes + extensións + scripts + `overlay/`) | **Non** | [Receita 5](#receita-5-posta-ao-día-completa-combinada) |
| Cambio maior de base Debian, Docker Engine do modelo ou inicio de curso novo | **Si** | [Receita 6](#receita-6-cando-reconstruír-o-modelo-completo-build-packageps1) |

---

## Preparación común no posto do profesor

```powershell
cd C:\ruta\daw-dev
git pull
$pkg = 'C:\DAW-Paquete-2026'
$aula = 34
$proba = 16
$todos = @(1..35)
```

---

## Receita 1: Scripts, Compose, `overlay/`, lanzadores ou guías

Vale para cambios en `compose.yaml`, `scripts/daw.sh`, `scripts/laravel-new.sh`,
`docker/apache/`, `docker/mariadb/`, `windows/daw.ps1`, `windows/install-daw-commands.ps1`,
`windows/classroom/overlay/`, `docs/guia-*.pdf` ou variables por defecto (por exemplo cambiar
`DAW_LARAVEL_CSS`).

```powershell
# 1. Actualizar os scripts do paquete local (conserva linux.tar.gz e o seu SHA256)
.\windows\classroom\update-package.ps1 -PackageDirectory $pkg

# 2. Probar nun posto: copia o paquete + ficheiros do proxecto e aplica na conta conectada
.\windows\classroom\manage.ps1 -Action CopyPackage -Classroom $aula -Number $proba -PackageDirectory $pkg
.\windows\classroom\manage.ps1 -Action UpdateProject -Classroom $aula -Number $proba -Restart

# 3. Se o posto de proba vai ben, estender ao resto da aula en paralelo
.\windows\classroom\manage.ps1 -Action CopyPackage -Classroom $aula -Number $todos -ThrottleLimit 5 -PackageDirectory $pkg
.\windows\classroom\manage.ps1 -Action UpdateProject -Classroom $aula -Number $todos -ThrottleLimit 5 -Restart
```

- `-Restart` só recrea `backend-c` se estaba en marcha (para coller ficheiros montados novos como `scripts/laravel-new.sh` ou `compose.yaml`); se hai unha xanela de Dev Containers aberta, VS Code pedirá **Reopen in Container**.
- Se cambiaron os lanzadores de Windows (`windows/daw.ps1` ou `install-daw-commands.ps1`), os alumnos conectados reciben os novos lanzadores automaticamente ao executar calquera orde `daw-*` ou ao repetir `daw-activate`.

---

## Receita 2: Actualizar a imaxe `daw-php:8.6` sen reconstruír o modelo

Serve sempre que o CI publique unha `ghcr.io/miguelfm/daw-php:8.6` nova baixo a
**mesma etiqueta `:8.6`** (por exemplo, a do 23-12-2026, con PHP 8.6.1, ou, no
futuro, **Xdebug 3.6.0 estable**).

`UpdateProject` e `daw-activate` gardan en `~/.daw/.daw-web-image.sha256` o
SHA-256 do arquivo `daw-php.tar.gz` cargado. Cando o paquete leva un arquivo
novo con outro SHA-256, cárgano automaticamente con `docker image load` sen
Internet, verifican a conta `ad` e recrean `backend-c` conservando `~/html`,
`~/data`, `~/angular` e toda a base de datos.

### Paso 1: Exportar a nova imaxe `linux/amd64` a `daw-php.tar.gz`

Desde o teu portátil Linux (ou desde a distribución WSL do posto do profesor):

```bash
docker pull --platform linux/amd64 ghcr.io/miguelfm/daw-php:8.6
docker save ghcr.io/miguelfm/daw-php:8.6 | gzip > daw-php.tar.gz
```

*(Indica `--platform linux/amd64` se exportas desde un equipo ARM64; nun PC x86_64 é o valor por defecto).*

### Paso 2: Rexistrala no paquete e despregala na aula

```powershell
# 1. Rexistrar a imaxe e actualizar os scripts do paquete
.\windows\classroom\add-package-image.ps1 -PackageDirectory $pkg -Archive C:\ruta\daw-php.tar.gz -Name ghcr.io/miguelfm/daw-php:8.6
.\windows\classroom\update-package.ps1 -PackageDirectory $pkg

# 2. Probar nun posto
.\windows\classroom\manage.ps1 -Action CopyPackage -Classroom $aula -Number $proba -PackageDirectory $pkg
.\windows\classroom\manage.ps1 -Action UpdateProject -Classroom $aula -Number $proba -Restart
.\windows\classroom\manage.ps1 -Action Verify -Classroom $aula -Number $proba

# 3. Estender a toda a aula
.\windows\classroom\manage.ps1 -Action CopyPackage -Classroom $aula -Number $todos -ThrottleLimit 5 -PackageDirectory $pkg
.\windows\classroom\manage.ps1 -Action UpdateProject -Classroom $aula -Number $todos -ThrottleLimit 5 -Restart
```

---

## Receita 3: Actualizar Angular ou a documentación sen conexión

`windows/daw.ps1` comproba o SHA-256 rexistrado en `manifest.json` para
`daw-angular.tar.gz` e `daw-doc-*.tar.gz` fronte ao selo gardado en
`~/.daw/.daw-image-*.sha256`. Cando cambia o SHA-256 no paquete, cada conta
recarga automaticamente a nova imaxe sen Internet a seguinte vez que executa
`daw-code-frontend`, `daw-start-frontend` ou `daw-start-doc`.

```powershell
# A) Documentación sen conexión (descarga e verifica a última release de daw-doc):
.\windows\classroom\add-doc-images.ps1 -PackageDirectory $pkg

# B) Angular (tras exportar en Linux/WSL: docker pull --platform linux/amd64 ghcr.io/miguelfm/daw-angular:22 && docker save ... | gzip > daw-angular.tar.gz):
.\windows\classroom\add-package-image.ps1 -PackageDirectory $pkg -Archive C:\ruta\daw-angular.tar.gz -Name ghcr.io/miguelfm/daw-angular:22

# C) Actualizar scripts (se houbo cambios) e copiar á aula:
.\windows\classroom\update-package.ps1 -PackageDirectory $pkg
.\windows\classroom\manage.ps1 -Action CopyPackage -Classroom $aula -Number $todos -ThrottleLimit 5 -PackageDirectory $pkg
```

---

## Receita 4: Extensións de VS Code ou actualización de VS Code nos postos

Cando se engade unha extensión nova a `Get-DawCodeExtensionIds` (como
`onecentlin.laravel-blade` para Blade/Laravel) ou cando a administración
actualiza VS Code nos postos (cambia o commit do VS Code Server):

```powershell
# 1. Actualizar os scripts do paquete
.\windows\classroom\update-package.ps1 -PackageDirectory $pkg

# 2. Completar automaticamente extensións (.vsix compatibles co VS Code máis vello da aula)
#    e novos commits de VS Code Server, e copiar o paquete aos postos:
.\windows\classroom\deploy.ps1 -Classroom $aula -Number $proba -PackageDirectory $pkg
.\windows\classroom\deploy.ps1 -Classroom $aula -Number $todos -PackageDirectory $pkg
```

Para que as contas **xa activadas** instalen a nova extensión `.vsix` de PHP
(en WSL e no volume do Dev Container), basta con que o alumno execute
**`daw-activate`** (ou **Menú Inicio → DAW Dev → Activar DAW Dev**), ou que o
profesor execute na sesión activa:

```powershell
.\windows\classroom\manage.ps1 -Action InstallUser -Classroom $aula -Number $todos -ThrottleLimit 5
.\windows\classroom\manage.ps1 -Action UpdateProject -Classroom $aula -Number $todos -ThrottleLimit 5 -Restart
```

*(Sen `-Reinstall`, `InstallUser` nunca borra a distribución nin os datos: só actualiza lanzadores, VS Code Server e extensións `.vsix`.)*

---

## Receita 5: Posta ao día completa (combinada)

Cando acumulaches varios cambios á vez (por exemplo: nova imaxe `daw-php:8.6`,
nova imaxe `daw-angular:22`, nova extensión `onecentlin.laravel-blade`,
`daw-laravel-new` e guías):

```powershell
# 1. Incorporar as novas imaxes Docker (se cambiaron) e os scripts do repositorio ao paquete
.\windows\classroom\add-package-image.ps1 -PackageDirectory $pkg -Archive C:\ruta\daw-php.tar.gz -Name ghcr.io/miguelfm/daw-php:8.6
.\windows\classroom\add-package-image.ps1 -PackageDirectory $pkg -Archive C:\ruta\daw-angular.tar.gz -Name ghcr.io/miguelfm/daw-angular:22
.\windows\classroom\update-package.ps1 -PackageDirectory $pkg

# 2. Probar primeiro nun único posto (descarga extensións/VS Code Server que falten e fai CopyPackage)
.\windows\classroom\deploy.ps1 -Classroom $aula -Number $proba -PackageDirectory $pkg
#    (Na conta de proba do posto, executar daw-activate e comprobar con -Verify)
.\windows\classroom\deploy.ps1 -Classroom $aula -Number $proba -PackageDirectory $pkg -Verify -SkipCopy

# 3. Despregar o paquete en toda a aula (en paralelo, só copia o que cambiou)
.\windows\classroom\deploy.ps1 -Classroom $aula -Number $todos -PackageDirectory $pkg -ThrottleLimit 5

# 4. Opcional: aplicar xa nas contas que teñan sesión aberta agora mesmo
.\windows\classroom\manage.ps1 -Action InstallUser -Classroom $aula -Number $todos -ThrottleLimit 5
.\windows\classroom\manage.ps1 -Action UpdateProject -Classroom $aula -Number $todos -ThrottleLimit 5 -Restart
```

### Que pasa co alumnado que non tiña sesión aberta?

Non hai que facer nada extra desde o posto do profesor. `CopyPackage` /
`deploy.ps1` xa deixaron o paquete actualizado en `C:\ProgramData\DAW-Dev` e os
ficheiros do proxecto en `C:\ProgramData\DAW-Dev\project`. Cando ese alumno
inicie sesión outro día:

- Unha única execución de **`daw-activate`** (ou **DAW Dev → Activar DAW Dev**)
  actualiza os lanzadores, as extensións de VS Code, os ficheiros do proxecto,
  carga a nova `daw-php:8.6` polo seu SHA-256 e recrea `backend-c` sen perder
  ningún ficheiro nin base de datos.

---

## Receita 6: Cando reconstruír o modelo completo (`build-package.ps1`)

**Durante o curso case nunca é necesario.** Só cómpre crear un paquete novo nun
directorio novo (`C:\DAW-Paquete-2027`) cando:

- Comeza un curso novo e queres unha distribución modelo limpa desde cero.
- Cambia a versión base de Debian de WSL ou o Docker Engine instalado dentro da
  distribución modelo.

Se algún día despregas un modelo novo con outro SHA-256 de `linux.tar.gz`:

1. Avisa antes ao alumnado para gardar fóra de WSL `~/data`, `~/angular` e
   calquera exportación de MariaDB (a raíz web `~/html` cópiase automaticamente
   a `Documentos\DAW-Dev-www-...` antes de reinstalar).
2. Constrúe e desprega nun directorio novo con `deploy.ps1 -Classroom $aula -PackageDirectory C:\DAW-Paquete-2027`.
3. As contas xa existentes pasan ao modelo novo só se executan explicitamente
   `daw-activate -Reinstall` (ou `manage.ps1 -Action InstallUser -Reinstall`).

---

## Comprobación posterior e diagnóstico

```powershell
# Ver o estado de activación por usuario en toda a aula (non modifica nada)
.\windows\classroom\manage.ps1 -Action Status -Classroom $aula -Number $todos

# Verificar as contas conectadas (Apache, MariaDB, documentación, VS Code Server e extensións)
.\windows\classroom\deploy.ps1 -Classroom $aula -Number $todos -PackageDirectory $pkg -Verify -SkipCopy
```

- **Informes CSV de `deploy.ps1`:** gárdanse automaticamente en `%LOCALAPPDATA%\DAW-Dev\tools\deploy-<aula>-*.csv`.
- **Rexistros en cada conta de alumno:** `%LOCALAPPDATA%\DAW-Dev\` (`install.log`, `project.log`, `verify.log`).
- **Copia de seguridade automática dos ficheiros substituídos:** dentro de WSL en `~/.daw/.daw-backup/<data>-<pid>/` (nunca se toca o código web de `~/html` nin os ficheiros existentes de `~/data` ou `~/angular`).
