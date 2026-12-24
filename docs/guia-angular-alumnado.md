# Angular con DAW Dev (DWCC)

O contedor `frontend` de DAW Dev trae Node.js 26, npm e Angular CLI 22.
Funciona tanto nos equipos da aula (en Windows con WSL2, distribución `linux`)
como nun equipo persoal con **Linux** ou **Windows 11**. A orde
`daw-code-frontend` abre Visual Studio Code dentro do contedor, onde os
proxectos están sempre en `/home/node/proxectos`.

## Antes da primeira vez

1. Prepara DAW Dev no teu equipo:
   - **Na aula (Windows).** No menú Inicio, escolle **DAW Dev → Activar DAW
     Dev**, e abre un terminal novo cando remate.
   - **Na casa (Linux ou Windows 11).** Segue a [guía de DAW Dev](https://github.com/miguelfm/daw-dev/blob/main/docs/guia-daw-dev.md#posta-en-marcha).
2. Comproba que VS Code ten a extensión **Dev Containers**
   (`ms-vscode-remote.remote-containers`). Nos postos da aula o paquete xa a
   preinstala ao activar DAW Dev; nun equipo persoal, instálaa desde o panel
   de extensións (`Ctrl+Maiús+X`).

## Abrir Angular en Visual Studio Code

Nun terminal (Bash, Zsh ou Fish en Linux; PowerShell ou CMD en Windows):

```bash
daw-code-frontend
```

A orde arranca o contedor e abre nel os teus proxectos. A primeira vez tarda
máis, porque obtén a imaxe do contedor (desde o paquete da aula ou desde GitHub
na casa) e VS Code instala nel os seus compoñentes e a extensión de Angular.
Cando remata, a esquina inferior esquerda indica
`Dev Container: DAW Angular`.

Abre un terminal (**Terminal → New Terminal**). É o do contedor, co usuario
`node`.

No equipo anfitrión, os mesmos proxectos gárdanse en:

- **Na aula (Windows / WSL2).** `\\wsl.localhost\linux\home\ad\angular`
  (`~/angular` dentro de WSL).
- **Na casa (Linux ou Windows).** Cartafol `angular/` dentro do repositorio
  `daw-dev`.

## Crear unha aplicación

No terminal de VS Code, en `/home/node/proxectos`:

```bash
ng new primeira-app --defaults --skip-git --package-manager=npm
code -r primeira-app
```

`ng new` descarga as dependencias de Internet. `code -r` abre o cartafol da
aplicación na mesma xanela; tamén podes usar **File → Open Folder...**

## Executala e depurala

Co cartafol da aplicación aberto, preme `F5`. VS Code arranca a aplicación con
`npm start`, agarda a que compile e abre `http://localhost:4200/` en Chrome. Se
pos un punto de interrupción nun ficheiro `.ts`, a execución para nel. Ao gardar
un ficheiro, a páxina actualízase.

Para executala sen depurar, usa o terminal e abre ti
`http://localhost:4200/` no navegador:

```bash
npm start
```

::: note

`F5` necesita ter aberto o cartafol da aplicación, non o de todos os proxectos:
a súa configuración está en `primeira-app/.vscode/`. Se no equipo non hai Google
Chrome, cambia `"type": "chrome"` por `"type": "msedge"` en
`.vscode/launch.json` para usar Microsoft Edge.

:::

## Probas nun navegador (Playwright)

O contedor xa trae as bibliotecas que precisa Chromium. No cartafol da
aplicación, instala Playwright e o navegador:

```bash
npm install --save-dev @playwright/test
npx playwright install chromium
```

Escribe as probas en `e2e/` e, coa aplicación en marcha noutro terminal,
execútaas con `npx playwright test e2e`.

## Ao rematar

Pecha a xanela de VS Code: o contedor de Angular párase só aos poucos segundos.
Os proxectos consérvanse. Se tamén usas PHP ou a base de datos, seguen en marcha
ata que executes `daw-stop`.

Outro día, executa `daw-code-frontend` e, no terminal de VS Code,
`code -r primeira-app`.

## Alternativa: conectar por SSH

O acceso por SSH de antes segue funcionando, por exemplo se non podes usar a
extensión Dev Containers. Precisa a extensión **Remote - SSH**
(`ms-vscode-remote.remote-ssh`), que na aula tamén está preinstalada.

1. Nun terminal do equipo, executa `daw-start-frontend`. A primeira vez crea a
   chave `dwcc_angular` no directorio `~/.ssh` da túa conta e prepara a conexión
   `dwcc-angular`.
2. En VS Code, preme `F1`, escribe `Remote-SSH: Connect to Host...` e escolle
   `dwcc-angular`. Se pregunta pola plataforma, escolle **Linux**.
3. Cando a esquina inferior esquerda indique `SSH: dwcc-angular`, abre o cartafol
   `/home/node/proxectos/primeira-app` (**File → Open Folder...**).
4. No terminal de VS Code, arranca a aplicación e abre
   `http://localhost:4200/` no navegador:

   ```bash
   ng serve --host 0.0.0.0
   ```

Por SSH, `--host 0.0.0.0` é necesario: sen el, `ng serve` só atende dentro do
contedor e o navegador do equipo non chega á aplicación. Por iso aquí non serve
`F5`, que usa `npm start`.

Ao rematar, preme `Ctrl+C` no terminal onde se executa `ng serve`, pecha a
xanela de VS Code e executa `daw-stop` no terminal do equipo.

As dúas maneiras usan o mesmo contedor e os mesmos proxectos, pero non á vez:
pecha a xanela dunha antes de abrir a outra.

## Problemas habituais

- **O terminal non recoñece `daw-code-frontend`.** Abre un terminal novo. Na
  aula (Windows), volve executar **Activar DAW Dev**; en Linux, executa
  `./scripts/install-daw-commands.sh` no repositorio e comproba que
  `~/.local/bin` está no `PATH`.
- **VS Code amosa «Cannot reconnect».** O contedor parouse, por exemplo cun
  `daw-stop`. Pecha a xanela e executa outra vez `daw-code-frontend`.
- **`F5` non arranca a aplicación.** Comproba que o cartafol aberto é o da
  aplicación, co seu `package.json` á vista no Explorador.
- **`http://localhost:4200/` non abre ou amosa outra aplicación.** Comproba que
  `npm start` segue en marcha. Se outro programa xa usaba o porto 4200, VS Code
  escolle outro: na vista **Ports** está o enderezo correcto.
- **`daw-start-frontend` avisa de que `frontend-c` está aberto en Dev
  Containers.** Pecha a xanela de VS Code do contedor, agarda uns segundos e
  repite a orde.
- **Por SSH, o porto 2222 ou o 4200 xa está ocupado.** Se tamén usas outro
  contedor DWCC-Angular (por exemplo en Docker Desktop), párao antes ou cambia
  `ANGULAR_SSH_PORT` ou `ANGULAR_PORT` no `.env` de DAW Dev (por exemplo,
  `ANGULAR_PORT=127.0.0.1:4201`) e executa de novo `daw-start-frontend`.
