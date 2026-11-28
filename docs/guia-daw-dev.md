# Guía de DAW Dev

DAW Dev é a contorna de desenvolvemento con contedores Docker para o ciclo de
DAW. Funciona tanto nos equipos da aula (na túa conta de Windows, con WSL2 e
sen permisos de administración) como no teu equipo persoal en **Linux** ou en
**Windows 11**.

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

Repetir a activación co mesmo paquete actualiza as ordes e os ficheiros do
proxecto conservando o teu traballo e as bases de datos. Se xa tes a
distribución `linux` co proxecto en `~/daw` ou `~/workspace`, a activación move
os cartafoles á disposición descrita abaixo. Se a activación indica que `linux`
procede doutro paquete, fala co docente antes de reinstalar.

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

### Na casa (Windows 11)

Segue a [guía de instalación manual con Debian e WSL2][instalacion-windows].
A instalación manual garda o código web en `www/` dentro do repositorio por
defecto. Para levar unha práctica da aula á casa, copia o código ao teu
directorio web local (`daw-web-root` indica sempre a ruta activa).

### Comprobar o primeiro arranque

Nun terminal (Bash, Zsh ou Fish en Linux; PowerShell ou CMD en Windows):

1. Executa `daw-start-all` e agarda a que remate. No primeiro arranque,
   MariaDB tarda un pouco en preparar a base de datos.
2. Abre <http://localhost/index.php>. Na páxina de comprobación podes
   verificar PHP, Xdebug e a conexión a MariaDB.
3. Abre <http://localhost:8081/> para entrar en phpMyAdmin. Usa o usuario
   `ad` e o contrasinal `abc123..` da táboa de MariaDB.

## Onde están os ficheiros

Dentro dos contedores as rutas son sempre iguais na aula e na casa. No equipo
anfitrión dependen do tipo de instalación:

| Contido | Dentro do contedor | Na aula (Windows / WSL2) | En Linux (`install-linux.sh`) |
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

Apache executa PHP como `www-data`, que non pode escribir na raíz web nin en
`data`. Se unha tarefa necesita que PHP cree ficheiros nun directorio, executa
as ordes de permisos do enunciado no terminal do contedor (véxase *Abrir un
terminal de Linux*).

## Ordes diarias

As ordes `daw-*` son iguais en Linux (Bash, Zsh ou Fish) e en Windows
(CMD ou PowerShell):

| Orde | Que fai |
|---|---|
| `daw-start` | Arranca só o contedor `backend` |
| `daw-start-db` | Arranca o backend e MariaDB |
| `daw-start-all` | Arranca o backend, MariaDB e phpMyAdmin |
| `daw-start-frontend` | Arranca o contedor de Angular (DWCC) |
| `daw-start-doc` | Arranca a documentación sen conexión (`daw-stop-doc` páraa) |
| `daw-status` | Amosa os contedores, o seu estado e os portos |
| `daw-logs` | Segue os rexistros dos contedores. Preme `Ctrl+C` para saír |
| `daw-code` | Abre a raíz web en Visual Studio Code (en Windows tamén `-Container` e `-Local`) |
| `daw-web-root` | Amosa a ruta da raíz web (en Windows, `-Open` ábrea no Explorador) |
| `daw-shell` | Abre a terminal do contedor de Apache e PHP como `ad` |
| `daw-wsl-shell` | *(Só Windows/WSL2)* Abre a distribución Linux en `~` ou no proxecto |
| `daw-stop` | Para DAW Dev ao rematar e conserva os ficheiros e a base de datos |
| `daw-help` | Lista as ordes |

Para Angular, executa `daw-start-frontend` e conéctate en VS Code por
**Remote - SSH** a `dwcc-angular`. Consulta a [guía de Angular para DWCC][guia-angular].

## Enderezos dos servizos

| Servizo | Enderezo | Arranque |
|---|---|---|
| Web | <http://localhost/> | `daw-start` |
| phpMyAdmin | <http://localhost:8081/> | `daw-start-all` |
| MariaDB | `localhost`, porto `3306` | `daw-start-db` |
| Manual de PHP | <http://localhost:8080/> | `daw-start-doc` |
| HTML, HTTP e CSS (MDN) | <http://localhost:5042/> | `daw-start-doc` |
| Documentación de Laravel 13.x | <http://localhost:8088/> | `daw-start-doc` |

Estes portos son accesibles desde o propio computador. Apache amosa a listaxe
de ficheiros ao abrir un cartafol; para executar un `index.php`, abre o seu
enderezo completo.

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
PHP, Composer, o cliente de MariaDB (`mariadb -u ad -p dwcs`, xa configurado
para o servidor `db`) e os datos das tarefas en `/home/ad/data`. Se o contedor
está parado, arráncao antes con `daw-start` (ou `daw-start-db` se precisas
MariaDB). Dentro do contedor, `sudo` funciona sen contrasinal. Escribe `exit`
para volver á terminal anterior.

Para traballar con Git, Docker ou `curl --manual` fóra do contedor:

- **En Linux.** Usa directamente o teu terminal habitual do sistema.
- **En Windows (WSL2).** Executa `daw-wsl-shell`, que abre a distribución
  `linux` no teu cartafol persoal (`~`, con `html`, `data` e `angular`), mesmo
  con Docker parado. Traballas como `ad`, sen `sudo` en WSL.

## Traballar con Visual Studio Code

- **En Linux.** Executa `daw-code` para abrir a raíz web en VS Code. Preme
  **Reopen in Container** no aviso emerxente (ou `F1` → **Dev Containers:
  Reopen in Container**) para traballar dentro do contedor de PHP.
- **En Windows.** Executa `daw-code -Container` para abrir directamente o Dev
  Container, ou `daw-code` para abrir en WSL e despois escoller **Dev
  Containers: Reopen in Container**.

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
- **phpMyAdmin non abre ou non conecta.** Arranca con `daw-start-all`.
- **VS Code repite «Cannot reconnect. Please reload the window.».** O contedor
  do Dev Container parouse, por exemplo cun `daw-stop`. Preme **Reload Window**
  e, se non conecta, `F1` → **Dev Containers: Reopen in Container**: o contedor
  arranca de novo, cos teus ficheiros.
- **O terminal non recoñece `daw-start`.** Abre un terminal novo. En Linux,
  comproba que `~/.local/bin` está no `PATH` ou volve executar
  `./scripts/install-daw-commands.sh`. Na aula (Windows), escolle **DAW Dev →
  Activar DAW Dev** no menú Inicio.
- **A activación na aula remata cun erro.** Avisa ao docente. En
  `%LOCALAPPDATA%\DAW-Dev` están `install.log` e `project.log`.
- **VS Code queda en «Retrying to download VS Code Server» (Windows/aula).** O
  servidor vén no paquete da aula, pero só para a versión de VS Code dos
  postos: se `daw-code` avisa de que falta, avisa ao docente. Mentres, usa
  `daw-code -Local` para seguir editando e `daw-shell` para usar PHP ou
  Composer.
- **PHP non pode escribir un ficheiro (`Permission denied`).** O directorio
  necesita os permisos que indica o enunciado: Apache é `www-data`.
- **Non podes gardar un ficheiro creado como `root`.** Devólvello a `ad`. Abre
  `daw-shell` e executa esta orde coa ruta do teu ficheiro:

  ```bash
  sudo chown ad /var/www/html/U3/A4/code/index.php
  ```

[guia-angular]: https://github.com/miguelfm/daw-dev/blob/main/docs/guia-angular-alumnado.md
[instalacion-windows]: https://github.com/miguelfm/daw-dev/blob/main/docs/wsl2-alumnado.md#1-instalaci%C3%B3n-s%C3%B3-a-primeira-vez
[instalacion-linux]: https://github.com/miguelfm/daw-dev#posta-en-marcha
