# Angular con DAW Dev (DWCC)

O contedor `frontend` de DAW Dev trae Node.js 26, npm e Angular CLI 22.
Funciona tanto nos equipos da aula (en Windows con WSL2, distribución `linux`)
como nun equipo persoal con **Linux** ou **Windows 11**. Entras nel desde
Visual Studio Code por SSH, coa conexión `dwcc-angular`, e dentro do contedor os
proxectos están sempre en `/home/node/proxectos`.

## Antes da primeira vez

1. Prepara DAW Dev no teu equipo:
   - **Na aula (Windows).** No menú Inicio, escolle **DAW Dev → Activar DAW
     Dev**, e abre un terminal novo cando remate.
   - **Na casa (Linux ou Windows 11).** Segue a [guía de DAW Dev](https://github.com/miguelfm/daw-dev/blob/main/docs/guia-daw-dev.md#posta-en-marcha).
2. Comproba que VS Code ten a extensión **Remote - SSH**
   (`ms-vscode-remote.remote-ssh`). Nos postos da aula o paquete xa a
   preinstala ao activar DAW Dev; nun equipo persoal, instálaa desde o panel
   de extensións (`Ctrl+Maiús+X`).

## Arrancar o contedor

Nun terminal (Bash, Zsh ou Fish en Linux; PowerShell ou CMD en Windows):

```bash
daw-start-frontend
```

A primeira vez, a orde prepara o acceso SSH e obtén a imaxe do contedor (desde
o paquete da aula ou desde GitHub na casa). Esta primeira execución pode tardar
máis ca as seguintes:

- crea a chave `dwcc_angular` no directorio `~/.ssh` da túa conta;
- xestiona o bloque `dwcc-angular` de `~/.ssh/config` e sincroniza a chave
  pública do contedor en `~/.ssh/known_hosts.d/dwcc-angular` (así non se
  bloquea a conexión aínda que se reinstale a contorna).

Ao rematar, a orde indica como conectar e o enderezo da aplicación.

## Entrar desde Visual Studio Code

1. Preme `F1`, escribe `Remote-SSH: Connect to Host...` e escolle
   `dwcc-angular`. Se VS Code pregunta pola plataforma, escolle **Linux**.
2. VS Code instala os seus compoñentes no contedor (a identidade do servidor
   xa está sincronizada); cando remata, a esquina inferior esquerda indica
   `SSH: dwcc-angular`.
3. Abre o cartafol `/home/node/proxectos` (**File → Open Folder...**) e acepta
   a confianza no cartafol se a pide.
4. Abre un terminal (**Terminal → New Terminal**). É o do contedor, co usuario
   `node`.

No equipo anfitrión, os mesmos proxectos gárdanse en:

- **Na aula (Windows / WSL2).** `\\wsl.localhost\linux\home\ad\angular`
  (`~/angular` dentro de WSL).
- **Na casa (Linux ou Windows).** Cartafol `angular/` dentro do repositorio
  `daw-dev`.

## Crear e executar unha aplicación

No terminal de VS Code, en `/home/node/proxectos`:

```bash
ng new primeira-app --defaults --skip-git --package-manager=npm
cd primeira-app
ng serve --host 0.0.0.0
```

`ng new` descarga as dependencias de Internet. Cando `ng serve` remata de
compilar, abre `http://localhost:4200/` no teu navegador. Ao gardar un ficheiro
en VS Code, a páxina actualízase.

::: note

`--host 0.0.0.0` é necesario: sen el, `ng serve` só atende dentro do contedor e
o navegador do equipo non chega á aplicación.

:::

## Ao rematar

1. No terminal onde se executa `ng serve`, preme `Ctrl+C`.
2. Pecha a xanela remota de VS Code.
3. No terminal do equipo, `daw-stop` para todos os contedores de DAW Dev,
   tamén o de Angular. Os proxectos consérvanse.

Outro día: `daw-start-frontend`, conecta VS Code a `dwcc-angular`, abre
`/home/node/proxectos/primeira-app` e executa `ng serve --host 0.0.0.0`.
`daw-status` amosa se o contedor `frontend-c` está en marcha.

## Problemas habituais

- **O terminal non recoñece `daw-start-frontend`.** Abre un terminal novo. Na
  aula (Windows), volve executar **Activar DAW Dev**; en Linux, comproba que
  `~/.local/bin` está no `PATH` ou executa `./scripts/install-daw-commands.sh`.
- **VS Code non conecta con `dwcc-angular`.** Comproba con `daw-status` que
  `frontend-c` está `Up`; se non, executa `daw-start-frontend`.
- **O navegador non abre `http://localhost:4200/`.** `ng serve` ten que estar
  en marcha no terminal do contedor, con `--host 0.0.0.0`.
- **O porto 2222 ou o 4200 xa está ocupado.** Se tamén usas outro contedor
  DWCC-Angular (por exemplo en Docker Desktop), párao antes ou cambia
  `ANGULAR_SSH_PORT` ou `ANGULAR_PORT` no `.env` de DAW Dev (por exemplo,
  `ANGULAR_PORT=127.0.0.1:4201`) e executa de novo `daw-start-frontend`.
