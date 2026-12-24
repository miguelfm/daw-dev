# Guía de DAW Dev

DAW Dev é a contorna de desenvolvemento con contedores Docker para o ciclo de
DAW. Funciona tanto nos equipos da aula (na túa conta de Windows, con WSL2 e
sen permisos de administración) como no teu equipo persoal en **Linux**,
**Windows 11** ou **macOS** (Apple Silicon).

En todos os sistemas ofrece os mesmos servizos: `backend` (Apache, PHP 8.6,
Composer e Xdebug), `db` (MariaDB) e `db-admin` (phpMyAdmin) para DWCS,
`frontend` (Node.js e Angular) para DWCC e os manuais de documentación sen
conexión.

Cada conta e cada computador teñen os seus propios ficheiros e bases de datos.
Para continuar o traballo noutro equipo (por exemplo, da aula á casa ou
viceversa), leva o código con Git ou cunha copia dos ficheiros. Se precisas a
base de datos, expórtaa e impórtaa con phpMyAdmin.

## Posta en marcha

### Na aula (Windows)

A primeira vez que o usas nun computador da aula, no menú Inicio, escolle
**DAW Dev → Activar DAW Dev**. Unha xanela amosa o progreso; tarda uns minutos
e remata con «DAW Dev está activado». Despois abre un terminal novo para que
as ordes `daw-*` estean dispoñibles. Se xa tes as ordes `daw-*`, `daw-activate`
fai o mesmo desde PowerShell ou CMD. Se o menú Inicio aínda non amosa a
entrada, abre `C:\DAW-Dev` no Explorador de ficheiros e fai dobre clic en
**Activar DAW Dev.cmd**.

Cando o docente actualiza DAW Dev no equipo, `daw-start`, `daw-code` e as demais
ordes que abren a contorna non arrancan a versión anterior: din que falta e
piden `daw-activate`. Case sempre a activación conserva o teu traballo e as
bases de datos. Se a mensaxe di que **BORRA** o que hai en WSL, garda antes o que
queiras conservar (véxase [Problemas habituais](#problemas-habituais)).

### Na casa (Linux)

Precisas Docker Engine e o plugin Docker Compose co teu usuario no grupo
`docker` (consulta os requisitos no [README do repositorio][instalacion-linux]).
Clona o repositorio e executa o instalador reproducible:

```bash
git clone https://github.com/miguelfm/daw-dev.git
cd daw-dev
./scripts/install-linux.sh
```

O instalador prepara a mesma disposición da aula fóra do repositorio —o código
web en `~/Documents/daw/html` (ou no teu cartafol `Documentos` de XDG), os
datos en `~/Documents/daw/data`, o Dev Container, `.env` e as ordes `daw-*` en
`~/.local/bin`—. Podes escoller outras rutas con `--html-dir` e `--data-dir`,
ou usar directamente `www/` dentro do repositorio seguindo o [README][instalacion-linux].
Ao rematar, abre un terminal novo para ter dispoñibles as ordes `daw-*`.

### Na casa (macOS con Apple Silicon)

Soportado en Mac con procesador **Apple Silicon** (M1 ou posterior) e macOS
recente. Precisas **Docker Desktop** ou **OrbStack** en marcha e as ferramentas
de liña de ordes de Xcode (`xcode-select --install`, que inclúen `git` e
`python3`). A posta en marcha é a mesma ca en Linux:

```bash
git clone https://github.com/miguelfm/daw-dev.git
cd daw-dev
./scripts/install-linux.sh
```

O instalador crea `~/Documents/daw/{html,data}`, configura o Dev Container e
engade as ordes `daw-*` ao teu `~/.zshrc`. Abre un terminal novo ao rematar.
Ten en conta que o sistema de ficheiros de macOS non distingue maiúsculas e
minúsculas por defecto, mentres que Linux e Apache na aula si: respecta sempre
o nome exacto dos ficheiros en `require`, `use` e URLs.

### Na casa (Windows 11)

Segue a [guía de instalación manual con Debian e WSL2][instalacion-windows].
A instalación manual garda o código web en `www/` dentro do repositorio por
defecto. Para levar unha práctica da aula á casa, copia o código ao teu
directorio web local (`daw-web-root` indica sempre a ruta activa).

### Comprobar o primeiro arranque

Nun terminal (Bash, Zsh ou Fish en Linux/macOS; PowerShell ou CMD en Windows):

1. Executa `daw-start-all` e agarda a que remate. No primeiro arranque,
   MariaDB tarda un pouco en preparar a base de datos.
2. Abre <http://localhost/index.php>. Na páxina de comprobación podes
   verificar PHP, Xdebug e a conexión a MariaDB.
3. Abre <http://localhost:8081/> para entrar en phpMyAdmin. Usa o usuario
   `ad` e o contrasinal `abc123..` da táboa de MariaDB.

## Onde están os ficheiros

Dentro dos contedores as rutas son sempre iguais na aula e na casa. No equipo
anfitrión dependen do tipo de instalación:

| Contido | Dentro do contedor | Na aula (Windows / WSL2) | En Linux / macOS (`install-linux.sh`) |
|---|---|---|---|
| Código web | `/var/www/html` e `/home/ad/html` | `\\wsl.localhost\linux\home\ad\html` | `~/Documents/daw/html` |
| Datos fóra da web | `/home/ad/data` | `\\wsl.localhost\linux\home\ad\data` | `~/Documents/daw/data` |
| Angular (DWCC) | `/home/node/proxectos` | `\\wsl.localhost\linux\home\ad\angular` | `angular/` (no repositorio) |

- **Raíz web.** Na aula tamén se abre co acceso directo **DAW - Web** do
  Escritorio ou con `daw-web-root -Open`. En Linux co sistema en galego ou
  castelán, `install-linux.sh` usa `~/Documentos/daw/{html,data}`. Nunha
  instalación manual sen `install-linux.sh` (en Linux ou Windows), a raíz web
  por defecto é `www/` dentro do repositorio. En calquera caso, `daw-web-root`
  amosa a ruta activa. Por exemplo, `U3/A4/code/index.php` dentro da raíz web
  ábrese en `http://localhost/U3/A4/code/index.php` (respecta as maiúsculas).
- **Datos (`data`).** Garda os ficheiros que unha aplicación le ou escribe fóra
  da raíz web; no contedor están en `/home/ad/data`.
- **Contorna na aula.** A configuración de Docker Compose e os scripts viven no
  cartafol oculto `~/.daw`. Garda os teus ficheiros nos tres cartafoles de
  traballo (`html`, `data` e `angular`).

Na aula, Apache executa PHP como `www-data`, que non pode escribir na raíz web
nin en `data`. Se unha tarefa necesita que PHP cree ficheiros nun directorio,
executa as ordes de permisos do enunciado no terminal do contedor (véxase *Abrir
un terminal de Linux*). Na casa execútao como `ad`, que si pode escribir: o que
alí funciona sen esas ordes pode fallar na aula.

## Ordes diarias

As ordes `daw-*` son iguais en Linux (Bash, Zsh ou Fish) e en Windows
(CMD ou PowerShell):

| Orde | Que fai |
|---|---|
| `daw-start` | Arranca só o contedor `backend` |
| `daw-start-db` | Arranca o backend e MariaDB |
| `daw-start-all` | Arranca o backend, MariaDB e phpMyAdmin |
| `daw-start-frontend` | Arranca o contedor de Angular (DWCC) para conectar por SSH |
| `daw-start-doc` | Arranca a documentación sen conexión (`daw-stop-doc` páraa) |
| `daw-status` | Amosa os contedores, o seu estado e os portos |
| `daw-logs` | Segue os rexistros dos contedores. Preme `Ctrl+C` para saír |
| `daw-code` | Abre o proxecto directamente no Dev Container de VS Code (en Windows tamén `-Wsl` e `-Local`; en Linux/macOS `--local`) |
| `daw-code-frontend` | Abre os proxectos de Angular (DWCC) en VS Code, dentro do seu contedor |
| `daw-code-pfc` | Crea e abre o proxecto de fin de ciclo, con Laravel e Angular na mesma xanela |
| `daw-remove-pfc` | Borra o proxecto de fin de ciclo. Antes di o que vai borrar e pide confirmación |
| `daw-web-root` | Amosa a ruta da raíz web (en Windows, `-Open` ábrea no Explorador) |
| `daw-shell` | Abre a terminal do contedor de Apache e PHP como `ad` |
| `daw-laravel-new` | Crea un proxecto Laravel (`--css`, `--db`, `--api`) na raíz web |
| `daw-wsl-shell` | *(Só Windows/WSL2)* Abre a distribución Linux en `~` ou no proxecto |
| `daw-stop` | Para DAW Dev ao rematar e conserva os ficheiros e a base de datos |
| `daw-help` | Lista as ordes |

Para Angular, executa `daw-code-frontend`, que abre VS Code dentro do contedor.
Consulta a [guía de Angular para DWCC][guia-angular].
Para crear e executar proxectos de Laravel con `daw-laravel-new` (desde o
terminal do equipo ou dentro de `daw-shell`), consulta a [guía de Laravel para DWCS][guia-laravel].
Para o proxecto de fin de ciclo, consulta a [guía do PFC][guia-pfc].

## Enderezos dos servizos

| Servizo | Enderezo | Arranque |
|---|---|---|
| Web (Apache) | <http://localhost/> | `daw-start` |
| Laravel (desenvolvemento) | <http://localhost:8000/> | `artisan serve` |
| Vite (Tailwind / JS) | <http://localhost:5173/> | `npm run dev` |
| phpMyAdmin | <http://localhost:8081/> | `daw-start-all` |
| MariaDB | `localhost`, porto `3306` | `daw-start-db` |
| Manual de PHP | <http://localhost:8080/> | `daw-start-doc` |
| HTML, HTTP e CSS (MDN) | <http://localhost:5042/> | `daw-start-doc` |
| Documentación de Laravel 13.x | <http://localhost:8088/> | `daw-start-doc` |

Estes portos só atenden no propio computador. Apache amosa a listaxe
de ficheiros ao abrir un cartafol; para executar un `index.php`, abre o seu
enderezo completo. Para Vite dentro de `daw-shell`, indica o enderezo de escoita
(`npm run dev -- --host 0.0.0.0`) para chegar desde o navegador do equipo.

As contas incluídas en MariaDB son as seguintes:

| Usuario | Contrasinal | Uso |
|---|---|---|
| `ad` | `abc123..` | Aplicacións; base de datos `dwcs` |
| `root` | `abc123..` | Administración |

Desde PHP, usa `db` como servidor de MariaDB. O contedor pasa os datos de
conexión ao código nas variables `DB_HOST`, `DB_NAME`, `DB_USER` e
`DB_PASSWORD`, que podes ler con `getenv()`.

Na aula, `daw-start-doc` carga os manuais desde o paquete do equipo a primeira
vez (avisa ao docente se falta algunha imaxe nunha sesión sen Internet). Na
casa, descárgaos automaticamente a primeira vez desde GitHub e despois
funcionan sen conexión. `daw-stop-doc` para só os manuais.

## Abrir un terminal de Linux

Para entrar no contedor de Apache e PHP (en Linux e en Windows):

```bash
daw-shell
```

`daw-shell` entra no contedor `backend` como `ad`, en `/var/www/html`. Tes
PHP, Composer, Node.js/npm (para Laravel/Vite), `sqlite3`, `hurl`, o cliente
de MariaDB (`mariadb -u ad -p dwcs`, xa configurado para o servidor `db`) e os
datos das tarefas en `/home/ad/data`. Se o contedor está parado, arráncao antes
con `daw-start` (ou `daw-start-db` se precisas MariaDB). Dentro do contedor,
`sudo` funciona sen contrasinal. Escribe `exit` para volver á terminal anterior.

Para traballar con Git, Docker ou `curl --manual` fóra do contedor:

- **En Linux.** Usa directamente o teu terminal habitual do sistema.
- **En Windows (WSL2).** Executa `daw-wsl-shell`, que abre a distribución
  `linux` no teu cartafol persoal (`~`, con `html`, `data` e `angular`), mesmo
  con Docker parado. Traballas como `ad`, sen `sudo` en WSL.

## Traballar con Visual Studio Code

- **En Linux e macOS.** Executa `daw-code` para abrir directamente o Dev
  Container da raíz web en VS Code (ou `daw-code --local` para abrir o cartafol
  local e premer **Reopen in Container** se o prefires).
- **En Windows.** Executa `daw-code` para abrir directamente o Dev Container
  (sen precisar `daw-start` antes; `-Container` mantense como alias). Usa
  `daw-code -Wsl` se prefires abrir en WSL sen contedor, ou `daw-code -Local`
  para editar localmente en Windows.

Dentro do Dev Container, o Explorador amosa directamente os teus cartafoles en
`~/html` (`/home/ad/html`). Abre **Terminal → New Terminal** para traballar
como `ad` dentro do contedor (`ad@backend:~/html$`).

Ao abrir ou reconstruír o Dev Container arranca o servidor web. Cando precises
MariaDB, executa `daw-start-db` no terminal do equipo, ou `daw-start-all` para
usar tamén phpMyAdmin. Podes facelo coa xanela do Dev Container aberta e seguir
traballando nela.

Se antes usaches `daw-start`, VS Code recrea `backend-c` coa configuración do
Dev Container. Ao pechar a xanela do Dev Container, podes volver iniciar o
servidor web con `daw-start`. Conservas os ficheiros dos cartafoles de traballo
e a base de datos.

Para depurar unha petición con Xdebug desde VS Code dentro do contedor:

1. Pon un punto de interrupción e preme `F5` coa configuración
   **Escoitar Xdebug**.
2. Na aula (onde Xdebug esixe disparador), abre a páxina engadindo
   `?XDEBUG_TRIGGER=1` ao enderezo, por exemplo
   `http://localhost/U3/A4/code/index.php?XDEBUG_TRIGGER=1` (ou
   `&XDEBUG_TRIGGER=1` se xa ten parámetros). Nunha instalación na casa por
   defecto abonda con recargar a páxina.

## Problemas habituais

- **`http://localhost/` non responde.** Executa `daw-status`. Se `backend-c`
  está parado ou aínda non aparece, executa `daw-start`.
- **`http://localhost/` segue sen responder en Windows/WSL2 mesmo tras
  `daw-stop` e `daw-start`.** Todas as distribucións de WSL2 da mesma conta
  comparten o mesmo núcleo Linux, a rede e o reenvío de portos cara a Windows.
  Se antes estivo aberta outra distribución de WSL2 con Docker propio (por
  exemplo, `DebianDWCC`) ou o reenvío de portos de WSL2 quedou bloqueado,
  parar os contedores non abonda porque a outra distribución e a rede de WSL2
  seguen activas. Pecha VS Code e reinicia WSL2 desde PowerShell ou CMD antes
  de arrancar de novo (non fai falta reiniciar Windows nin se perden ficheiros
  nin bases de datos):

  ```powershell
  wsl --shutdown
  daw-start
  ```

  Como prevención ao cambiar entre dúas distribucións de WSL2 que usen Docker
  Engine, executa `wsl --shutdown` antes de abrir a seguinte.
- **phpMyAdmin non abre ou non conecta.** Arranca con `daw-start-all`.
- **VS Code repite «Cannot reconnect. Please reload the window.».** O contedor
  do Dev Container parouse, por exemplo cun `daw-stop`. Preme **Reload Window**
  e, se non conecta, `F1` → **Dev Containers: Reopen in Container**: o contedor
  arranca de novo, cos teus ficheiros.
- **VS Code avisa de «docker command not found» (ou `spawn docker ENOENT`)
  aínda con Docker instalado e en marcha.** Ocorre cando VS Code tenta reabrir
  un Dev Container dun cartafol que xa non existe (por exemplo, tras mover a
  raíz web ou reinstalar a contorna). Non fai falta reinstalar Docker: abre a
  contorna actual con `daw-code` e elimina as entradas antigas en **File → Open
  Recent** (`Ctrl+R`). En Linux e macOS, `./scripts/install-linux.sh` e
  `daw-code` limpan automaticamente esas referencias obsoletas de DAW Dev cando
  VS Code está pechado.
- **O terminal non recoñece `daw-start`.** Abre un terminal novo. En Linux,
  comproba que `~/.local/bin` está no `PATH` ou volve executar
  `./scripts/install-daw-commands.sh`. Na aula (Windows), escolle **DAW Dev →
  Activar DAW Dev** no menú Inicio.
- **`daw-start` ou `daw-code` din que DAW Dev non está ao día (aula).** Executa
  `daw-activate` e repite a orde: tarda uns minutos e conserva o teu código e as
  túas bases de datos.
- **`daw-start` ou `daw-code` din que a conta ten unha versión anterior e que
  `daw-activate` BORRA o que hai en WSL (aula).** O docente instalou unha
  contorna nova, que substitúe a túa enteira: código, datos, Angular e bases de
  datos. Primeiro garda fóra o que queiras conservar:
  - o código, con `daw-web-root -Open`, que abre o cartafol no Explorador. Os
    datos e os proxectos de Angular están ao lado, en
    `\\wsl.localhost\linux\home\ad`;
  - as bases de datos: `daw-start-all -Force` arranca a contorna anterior, e
    phpMyAdmin (`http://localhost:8081`) expórtaas.

  Despois executa a orde que di a mensaxe. Ata que o fagas, non abras os proxectos
  desde a lista de recentes de VS Code: arrancaría a contorna anterior.
- **A activación na aula remata cun erro.** Avisa ao docente. En
  `%LOCALAPPDATA%\DAW-Dev` están `install.log` e `project.log`.
- **VS Code queda en «Retrying to download VS Code Server» (Windows/aula).** O
  servidor vén no paquete da aula, pero só para a versión de VS Code dos
  postos: se `daw-code` avisa de que falta, avisa ao docente. Mentres, usa
  `daw-code -Local` para seguir editando e `daw-shell` para usar PHP ou
  Composer.
- **PHP non pode escribir un ficheiro (`Permission denied`).** O directorio
  necesita os permisos que indica o enunciado: na aula, Apache é `www-data`.
- **Non podes gardar un ficheiro creado como `root`.** Devólvello a `ad`. Abre
  `daw-shell` e executa esta orde coa ruta do teu ficheiro:

  ```bash
  sudo chown ad /var/www/html/U3/A4/code/index.php
  ```

## Convivencia con VirtualBox (Hyper-V en Windows e KVM en Linux)

### En Windows 11 (WSL2 e Hyper-V)

WSL2 (e, polo tanto, DAW Dev en Windows) executa sobre o hipervisor de Windows
(**Hyper-V**), que ao arrancar toma o control das extensións de virtualización
da CPU (**Intel VT-x / AMD-V**). Cando Hyper-V está activo, VirtualBox pode
arrancar usando a capa de compatibilidade de Windows (icona da tartaruga verde
na barra de estado), pero con menor rendemento e posibles erros nalgunhas
máquinas virtuais.

Os cambios con `bcdedit` requiren **permisos de administración** e un reinicio
de Windows; están pensados para o teu equipo persoal na casa.

**Comprobar se Hyper-V está activo** (en PowerShell normal, sen administrador):

```powershell
(Get-CimInstance Win32_ComputerSystem).HypervisorPresent
```

Devolve `True` se o hipervisor está en marcha (WSL2 e DAW Dev funcionan) ou
`False` se VT-x/AMD-V está libre para VirtualBox a rendemento nativo.

**Desactivar ou volver activar Hyper-V** (PowerShell **como administrador** e
reiniciar Windows despois):

```powershell
# Desactivar Hyper-V (VirtualBox nativo; WSL2/DAW Dev non arrancarán)
bcdedit /set hypervisorlaunchtype off

# Volver activar Hyper-V (necesario para WSL2 e DAW Dev)
bcdedit /set hypervisorlaunchtype auto
```

Se tras poñelo en `off` e reiniciar `HypervisorPresent` segue devolvendo
`True`, desactiva tamén **Integridade da memoria** (*Seguridade de Windows →
Seguridade do dispositivo → Illamento do núcleo*) e reinicia de novo.

**Crear un menú de arranque dual** para escoller ao encender o equipo sen
executar `bcdedit` cada vez (PowerShell **como administrador**; mantén as
comiñas arredor de `"{current}"` e `"{GUID}"`):

```powershell
# 1. Copiar a entrada actual (anota o {GUID} que devolve)
bcdedit /copy "{current}" /d "Windows 11 (VirtualBox sen Hyper-V)"

# 2. Desactivar Hyper-V só nesa copia (usa o {GUID} anterior)
bcdedit /set "{GUID}" hypervisorlaunchtype off

# 3. Opcional: renomear a entrada orixinal e fixar o tempo do menú
bcdedit /set "{current}" description "Windows 11 (DAW Dev / WSL2)"
bcdedit /timeout 5
```

Para eliminar a entrada extra no futuro, executa `bcdedit /delete "{GUID}"`
como administrador.

::: note

Se o teu equipo ten **BitLocker** activado, modificar o arranque con `bcdedit`
pode pedir a chave de recuperación ao reiniciar. Comproba que tes a chave
gardada antes de facer o cambio.

:::

### En Linux (Docker, VirtualBox e KVM)

En Linux, **DAW Dev (Docker) non entra en conflito con VirtualBox**: os
contedores corren directamente sobre o núcleo Linux, sen hipervisor nin acceso
exclusivo a VT-x/AMD-V, polo que podes usar DAW Dev e VirtualBox á vez a
rendemento nativo.

A incompatibilidade equivalente en Linux dáse entre **KVM/QEMU** (virt-manager,
GNOME Boxes, emulador de Android) e **VirtualBox**, xa que ambos reclaman
VT-x/AMD-V. En núcleos Linux recentes (6.12 ou superior), o módulo `kvm`
reserva a virtualización xa no arranque e VirtualBox pode fallar con
`VERR_VMX_IN_USE` ou `VERR_SVM_IN_USE` aínda sen ningunha máquina de KVM aberta:

```bash
# Comprobar se o módulo KVM está cargado
lsmod | grep kvm

# Liberar KVM ata o seguinte reinicio (en AMD usa kvm_amd)
sudo modprobe -r kvm_intel
```

Se usas VirtualBox con frecuencia en Linux 6.12+, podes engadir o parámetro do
núcleo `kvm.enable_virt_at_load=0` no xestor de arranque (GRUB ou
systemd-boot): así KVM só toma a CPU cando realmente arrancas unha máquina de
KVM, permitindo alternar con VirtualBox sen reiniciar.

[guia-angular]: https://github.com/miguelfm/daw-dev/blob/main/docs/guia-angular-alumnado.md
[guia-laravel]: https://github.com/miguelfm/daw-dev/blob/main/docs/guia-laravel-alumnado.md
[guia-pfc]: https://github.com/miguelfm/daw-dev/blob/main/docs/guia-pfc-alumnado.md
[instalacion-windows]: https://github.com/miguelfm/daw-dev/blob/main/docs/wsl2-alumnado.md#1-instalaci%C3%B3n-s%C3%B3-a-primeira-vez
[instalacion-linux]: https://github.com/miguelfm/daw-dev#posta-en-marcha
