# Contorna DAW Dev en Windows 11 con WSL2 (alumnado)

Esta guía serve para preparar DAW Dev nunha conta de Windows con WSL2. Se o profesorado xa
despregou DAW Dev no equipo, só tes que activalo na túa conta. Nun equipo persoal, habilitar
WSL por primeira vez require permisos de administración.

A contorna funciona dentro de **Debian**, un Linux que corre integrado en Windows grazas a WSL2. O navegador
e VS Code seguen sendo os de Windows.

## Se a aula usa a instalación automática

Co [modelo de aula](aula-windows11.md), escolle **DAW Dev → Activar DAW Dev** no menú Inicio: prepárase
na túa conta a distribución **`linux`**, baseada en Debian. Agarda a que remate e abre unha terminal nova
de PowerShell ou CMD:

```powershell
daw-help
daw-start       # Só PHP e Apache
daw-start-all   # Inclúe MariaDB e phpMyAdmin
daw-stop        # Conserva os teus ficheiros e a BD
daw-code        # Abre ~/html directamente no Dev Container de VS Code (-Wsl para WSL, -Local para Windows)
daw-code-frontend    # Abre ~/angular directamente no Dev Container de Angular
daw-code-pfc    # Crea e abre o proxecto de fin de ciclo, con Laravel e Angular
daw-remove-pfc  # Borra o proxecto de fin de ciclo
daw-web-root -Open   # Abre a raíz web no Explorador de ficheiros
daw-wsl-shell   # Abre a distribución linux no teu cartafol persoal (html, data e angular)
daw-shell   # Abre o contedor de Apache e PHP
```

No Explorador, o teu traballo na aula está en `\\wsl.localhost\linux\home\ad`: o código web en
`html`, os datos das tarefas en `data` e os proxectos de Angular en `angular`. A contorna vai oculta
en `.daw`. O acceso directo **«DAW - Web»** do Escritorio abre `html`.

Para traballar con **VS Code e Dev Containers** (recomendado):
Executa `daw-code` en calquera terminal de Windows: VS Code abre `html` directamente no contedor (sen precisar `daw-start` antes; `-Container` mantense como alias). Con `daw-code -Wsl`, ábreo en WSL e detecta a configuración; fai clic en **«Reopen in Container»** no cadro emerxente inferior (ou preme `F1` e elixe **«Dev Containers: Reopen in Container»**). As extensións de VS Code quedan preinstaladas durante a preparación da aula.

Para entrar no teu cartafol persoal directamente en WSL:

```powershell
wsl -d linux --cd /home/ad
```

Para a primeira comprobación, os portos dos servizos e a depuración con Xdebug, consulta
a guía de DAW Dev ([Markdown](guia-daw-dev.md) · [PDF](guia-daw-dev.pdf)).
Co modelo xa tes a distribución e Docker preparados. A instalación manual que segue é
para equipos sen o paquete da aula.

## 1. Instalación (só a primeira vez)

### 1.1. Instalar Debian

Abre **PowerShell** (normal, non como administrador) e executa:

```powershell
wsl --install -d Debian
```

Ao rematar ábrese Debian e pide un **nome de usuario** e un **contrasinal** de Linux. Escolle un nome sen
espazos nin maiúsculas (por exemplo `uxia`) e **apunta o contrasinal**: pedirácheo `sudo` cando instales algo.
Mentres o escribes non se ve nada na pantalla; é normal.

Desde agora podes abrir **Debian** desde o menú Inicio ou desde PowerShell / Windows Terminal:

```powershell
wsl -d Debian
```

Para entrar cun usuario concreto, por exemplo `ad`, usa `wsl -d Debian -u ad`. O usuario de Linux é
independente do de Windows; usa o nome que creaches e o contrasinal indicado polo profesorado.
Todos os comandos que seguen, salvo os que digan PowerShell, escríbense **dentro de Debian**.

Comproba en PowerShell que Debian usa WSL2:

```powershell
wsl --list --verbose
```

Debe aparecer `Debian` con `VERSION 2`. Se aparece `1`, executa `wsl --set-version Debian 2`.

### 1.2. Descargar o proxecto

Primeiro actualiza os paquetes de Debian e instala as ferramentas de descarga:

```bash
sudo apt update && sudo apt upgrade
sudo apt install -y git wget
git clone https://github.com/miguelfm/daw-dev.git ~/daw
```

`apt upgrade` pide confirmación para actualizar os paquetes instalados; `wget` instálase explicitamente
co segundo comando. O instalador de Docker tamén inclúe `wget` entre as dependencias.

Se o profesorado che indica outro repositorio, usa esa URL. Se en vez diso che dan un `.zip`, descomprímeo en Windows, executa
`mkdir -p ~/daw && cd ~/daw && explorer.exe .` en Debian e arrastra á xanela que se abre o contido do cartafol `daw-dev`.

> Garda o proxecto dentro de Debian (`~/daw`) para que Docker e as
> ferramentas Linux lean os ficheiros directamente. O proxecto tamén admite
> [unha copia en Windows](windows11-contedores.md#rendemento).
> Nunha instalación persoal o proxecto é o clon do repositorio, aquí en `~/daw`, co código en
> `~/daw/www`; na aula, a contorna vai en `~/.daw` e o código en `~/html`. Se xa o descargaches
> noutra ruta, como `~/workspace` ou `~/proxectos/daw-dev`, conserva esa ruta e substitúe a ruta dos exemplos seguintes pola túa.

### 1.3. Instalar Docker

```bash
sudo bash ~/daw/scripts/install-docker.sh
```

Cando remate:

1. Pecha a xanela de Debian.
2. En **PowerShell** executa `wsl --shutdown`.
3. Volve abrir Debian e comproba que Docker funciona:

```bash
sudo systemctl enable --now docker
docker run --rm hello-world
```

Ten que aparecer `Hello from Docker!`.

### 1.4. Primeiro arranque da contorna

```bash
cd ~/daw
test -f .env || cp .env.example .env
```

Os servizos só atenden no teu equipo. Se xa tiñas un `.env` anterior ao 23-12-2026, comproba que
`WEB_PORT`, `PMA_PORT` e `DB_PORT` levan `127.0.0.1:` diante do número (por exemplo,
`WEB_PORT=127.0.0.1:80`): sen iso, ábrense tamén á rede.

Executa `docker compose up -d` en Debian. A primeira vez descarga as imaxes e tarda
uns minutos. Despois abre no navegador de Windows:

- <http://localhost>: listaxe de ficheiros e subdirectorios.
- <http://localhost/index.php>: páxina de comprobación. Debe saír todo en verde.
- <http://localhost:8081>: phpMyAdmin (usuario `ad`, contrasinal `abc123..`).

Para comprobar todo (servidor, base de datos, Composer, permisos e Xdebug):

```bash
./scripts/check.sh
```

Ao final ten que poñer `OK todo correcto`.

### 1.5. VS Code

1. Instala [VS Code](https://code.visualstudio.com) en Windows. O instalador de usuario non pide permisos de
   administrador.
2. Instala a extensión **WSL** (`ms-vscode-remote.remote-wsl`).
3. En Debian, desde o proxecto:

   ```bash
   cd ~/daw
   code .
   ```

   VS Code ábrese conectado a Debian: abaixo á esquerda pon **WSL: Debian**. A primeira vez tarda un pouco
   porque se instala o seu servidor dentro de Debian.
4. VS Code proporá as extensións recomendadas do proxecto (PHP Debug, Intelephense). Instálaas: quedan
   instaladas **en WSL: Debian**.

## 2. Uso diario

1. Abre **Debian** desde Inicio ou executa `wsl -d Debian` en PowerShell.
2. Arranca a contorna:

   ```bash
   cd ~/daw && docker compose up -d
   ```

3. Abre VS Code con `code .` e o navegador en <http://localhost>.

O teu código vai en `~/daw/www/`. Os cambios vense ao recargar o navegador.
Para saír do terminal de Debian escribe `exit`.

Se ao pechar as sesións de Debian deixa de responder `localhost`, mantén aberta
unha terminal de Debian mentres traballas. Docker en systemd non garante que WSL
permaneza aberto. Consulta [o diagnóstico e as diferenzas entre os métodos de arranque](windows11-contedores.md#localhost-deixa-de-responder-pouco-despois-do-arranque):
os alias que executan directamente `docker compose up -d` non inclúen a sesión
de mantemento dos lanzadores de Windows.

> Despois de reiniciar Windows ou executar `wsl --shutdown`, abre Debian e volve executar
> `docker compose up -d` no proxecto. Docker inicia con Debian; os contedores DAW Dev necesitan ese arranque.
> Non se configura o inicio automático da contorna ao iniciar sesión en Windows.

Os demais comandos (shell no contedor, MariaDB, Composer, logs...) están no [README](../README.md#comandos-do-día-a-día).

### Consola do backend

Co contedor en marcha, executa **dentro de Debian**, desde calquera cartafol:

```bash
docker exec -it -u ad backend-c bash
```

Entrarás como `ad` en `/var/www/html`. Escribe `exit` para saír; o contedor segue funcionando.
Consulta o [README](../README.md#consola-do-backend) para o acceso como root, a alternativa con
Docker Compose e o acceso remoto por SSH ao equipo anfitrión. Para entrar directamente desde
PowerShell ou CMD, consulta a [guía de Windows](windows11-contedores.md#consola-do-backend).

### Atallos opcionais para a terminal

Para usar `daw-start`, `daw-code` e `daw-web-root` desde Windows, instala
[os lanzadores para unha copia en Debian](windows11-contedores.md#copia-do-proxecto-en-debian).
Para atallos manuais de Bash ou PowerShell, consulta
[a sección de atallos do README](../README.md#atallos-daw-para-a-terminal).

Se usas Bash, cambia a ruta dos exemplos a `$HOME/daw/compose.yaml` e garda os alias en `~/.bashrc`.
En PowerShell, usa a ruta de Debian `/home/<o-teu-usuario>/daw/compose.yaml`.
Se conservas unha instalación anterior en `~/dwcs`, usa esa ruta nos atallos.

- `daw-start`: arranca só PHP + Apache, para exercicios sen base de datos.
- `daw-start-all`: arranca tamén MariaDB e phpMyAdmin; úsao para a contorna completa desta guía.
- `daw-stop`: para os contedores, conservando os datos.
- `daw-status`: mostra unha táboa compacta co nome, estado e portos dos contedores existentes, incluídos os parados.

### Depurar con Xdebug

1. Abre o proxecto **desde Debian con `code .`** (ten que poñer **WSL: Debian** abaixo á esquerda).
2. Pon un punto de interrupción nun `.php` de `www/`.
3. Pulsa **F5** («Escoitar Xdebug») e recarga a páxina no navegador.

Estes pasos son para a instalación manual en Debian. Tamén podes usar
[VS Code dentro do contedor](windows11-contedores.md#integración-con-vs-code-en-windows-11).
Na aula, abre o Dev Container con `daw-code` e engade
`?XDEBUG_TRIGGER=1` ao enderezo da páxina que queres depurar.

### Ver os ficheiros desde Windows

En Debian, `explorer.exe .` abre o cartafol actual no Explorador de Windows. Tamén podes ir a
`\\wsl.localhost\Debian\home\<o-teu-usuario>\daw\www` no Explorador
se seguiches a instalación manual desta guía. `daw-web-root -Open` abre o
cartafol que usa Apache, mesmo cun `WWW_DIR` personalizado. Tamén podes
[configurar unha ruta fixa en `/home/ad/www`](windows11-contedores.md#ruta-fixa-opcional-nunha-instalación-manual).

### Portainer CE: xestión gráfica opcional

[Portainer CE](https://docs.portainer.io/start/install-ce/server/docker/linux) execútase como un contedor
adicional sobre Docker Engine. Permite consultar logs, abrir consolas e xestionar contedores, imaxes,
volumes e redes desde o navegador. Non require Docker Desktop.

Dentro de Debian, crea `~/portainer/compose.yaml`:

```bash
mkdir -p ~/portainer
nano ~/portainer/compose.yaml
```

Copia este contido e gárdao (en nano: Ctrl+O, Intro e Ctrl+X):

```yaml
name: portainer
services:
  portainer:
    image: portainer/portainer-ce:lts
    container_name: portainer
    restart: unless-stopped
    ports:
      - "127.0.0.1:9443:9443"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - portainer_data:/data
volumes:
  portainer_data:
    name: portainer_data
```

Arráncao e consulta o token de configuración:

```bash
docker compose -f ~/portainer/compose.yaml up -d
docker logs portainer
```

Abre <https://localhost:9443> no navegador de Windows. O certificado inicial é autofirmado e o navegador
mostra un aviso. Na configuración inicial, copia o valor `setup_token=` dos logs e crea unha conta
administradora cun contrasinal que cumpra os requisitos da pantalla. É unha conta propia de Portainer,
independente de Linux e da BD; non gardes o contrasinal nin o token no repositorio.

Completa a configuración nos primeiros cinco minutos. Se caduca, executa `docker restart portainer`,
consulta de novo os logs e recarga. Véxase a [guía oficial do token](https://docs.portainer.io/faqs/installing/setup-token).

Selecciona o contorno local (ou engádeo como Docker Standalone mediante Socket, usando
`/var/run/docker.sock`). En **Containers** deben aparecer `backend-c`, `db-c` e `db-admin-c`.
Portainer ten acceso administrativo ao motor Docker a través dese socket.

O proxecto DAW Dev segue xestionándose co seu `compose.yaml` e `docker compose up -d` desde o terminal.
Non despregues unha segunda copia desde Portainer: os nomes dos contedores son fixos e entrarían en conflito.
Os datos de Portainer persisten no volume `portainer_data`; inicia con Docker salvo que o pares expresamente.

## 3. Problemas habituais

Executa primeiro `cd ~/daw && ./scripts/check.sh`: indica que parte falla. Se non o sabes arranxar,
pásalle a saída ao profesorado.

| Síntoma | Solución |
|---|---|
| <http://localhost> non carga | Abre Debian e executa `cd ~/daw && docker compose up -d`. Se segue sen responder (por exemplo, tras usar outra distribución de WSL2 con Docker na mesma sesión), pecha VS Code, executa `wsl --shutdown` en PowerShell e volve arrancar. |
| `permission denied ... docker.sock` | Non fixeches o `wsl --shutdown` despois de instalar Docker (paso 1.3). |
| `Cannot connect to the Docker daemon` | Dentro de Debian executa `sudo systemctl enable --now docker`. Se persiste, executa `wsl --shutdown` en PowerShell e volve abrir Debian. |
| `port is already allocated` | Outro programa usa ese porto. Párao ou cambia o porto no `.env` do proxecto; por exemplo `WEB_PORT=127.0.0.1:8090`. |
| Os puntos de interrupción non paran | Abre o proxecto desde Debian con `code .` e comproba que abaixo á esquerda pon **WSL: Debian**. |
| `wsl --install` dá o erro `0x80370102` ou di que falta virtualización | Se acabas de activar WSL, reinicia Windows. Se persiste, avisa ao profesorado para revisar a BIOS/UEFI e Plataforma de máquina virtual. |
| Debian non aparece / `WSL_E_DISTRO_NOT_FOUND` | Despois de reiniciar, executa `wsl --install -d Debian` co teu usuario de Windows. |
| Esquecín o contrasinal de Linux | En PowerShell: `wsl -d Debian -u root passwd <o-teu-usuario>`. |

## 4. Empezar de cero ou desinstalar

Isto **borra Debian e todo o que haxa dentro**, incluído o teu código. Garda antes o teu traballo (en git, por
exemplo). En PowerShell:

```powershell
wsl --unregister Debian
```

Despois podes volver ao paso 1.1.

## 5. Instalación verificada

Probado en Windows 11 Pro Education (compilación 26200), Debian 13 en WSL2, Docker Engine 29.8.2,
Compose 5.6.0 e Portainer CE 2.45.1. A contorna Apache superou `scripts/check.sh`: PHP 8.5,
MariaDB, Composer, permisos, actualización dos ficheiros e conexión de Xdebug. Comprobáronse o acceso
desde Windows a PHP e Portainer e a consulta dos catro contedores mediante a API de Portainer.
