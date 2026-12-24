# Proxecto de fin de ciclo con DAW Dev (Laravel e Angular)

`daw-code-pfc` abre nunha soa xanela de Visual Studio Code todo o proxecto de
fin de ciclo: a API en **Laravel** (`backend/`), o cliente en **Angular**
(`frontend/`) e a base de datos **MariaDB**, nun único repositorio de Git.
Funciona igual nos equipos da aula e na casa, en **Linux**, **macOS** e
**Windows 11** (WSL2).

## Antes da primeira vez

1. Prepara DAW Dev no teu equipo:
   - **Na aula (Windows).** No menú Inicio, escolle **DAW Dev → Activar DAW
     Dev**, e abre un terminal novo cando remate.
   - **Na casa.** Segue a [guía de DAW Dev](https://github.com/miguelfm/daw-dev/blob/main/docs/guia-daw-dev.md#posta-en-marcha).
2. Comproba que VS Code ten a extensión **Dev Containers**
   (`ms-vscode-remote.remote-containers`). Na aula xa vén instalada.

## Crear e abrir o proxecto

Nun terminal do equipo:

```bash
daw-code-pfc
```

A primeira vez pregunta o nome do proxecto. Escribe un con letras sen acento,
díxitos, `-` e `_`, ou preme Intro para chamarlle `pfc`. Despois crea o proxecto na
raíz web, cunha base de datos propia, e tarda uns minutos: descarga Laravel e
Angular de Internet. As seguintes veces, a mesma orde só o abre.

Para crear outro proxecto, ou para escoller entre varios, indica o nome:
`daw-code-pfc tenda`.

Cando remata, a esquina inferior esquerda de VS Code indica
`Dev Container: DAW PFC`. No equipo, o proxecto está nun cartafol co seu nome:

- **Na aula (Windows / WSL2).** `\\wsl.localhost\linux\home\ad\html\pfc`
- **Na casa.** `pfc`, dentro da raíz web, que che amosa `daw-web-root`.

| Dentro do proxecto | Contido |
|---|---|
| `backend/` | API en Laravel: rutas en `routes/api.php` |
| `frontend/` | Cliente en Angular: compoñentes en `src/app/` |
| `.vscode/` | As tarefas e a depuración de `F5` |
| `README.md` | Presentación do proxecto: complétaa ti |

## Executalo e depuralo

Preme `F5`. VS Code arranca a API e o cliente, cada un no seu terminal, e abre
<http://localhost:4200/> en Chrome. Os puntos de interrupción funcionan nos
ficheiros `.php` e nos `.ts`, e ao gardar un ficheiro de Angular a páxina
actualízase.

Para executalo sen depurar, usa **Terminal → Run Task... → PFC** e abre ti
<http://localhost:4200/> no navegador.

Ao rematar, pecha a xanela: o contedor do proxecto párase só. A base de datos
segue en marcha ata que executes `daw-stop`.

## A primeira petición

Engade unha ruta en `backend/routes/api.php`:

```php
use Illuminate\Support\Facades\DB;

Route::get('/estado', fn () => [
    'laravel' => app()->version(),
    'base' => DB::connection()->getDatabaseName(),
]);
```

Pídea desde `frontend/src/app/app.ts`:

```typescript
import { httpResource } from '@angular/common/http';

interface Estado { laravel: string; base: string }

export class App {
  protected readonly title = signal('frontend');
  protected readonly estado = httpResource<Estado>(() => '/api/estado');
}
```

E substitúe todo o contido de exemplo de `frontend/src/app/app.html`:

```html
<h1>Hello, {{ title() }}</h1>

@if (estado.hasValue()) {
  <p>Laravel {{ estado.value().laravel }}</p>
  <p>Base de datos {{ estado.value().base }}</p>
} @else if (estado.error()) {
  <p>A API non responde.</p>
}

<router-outlet />
```

::: note

Escribe sempre as rutas da API sen enderezo: `/api/estado`, non
`http://localhost:8000/api/estado`. O servidor de Angular pásalle a Laravel o que
empeza por `/api`, `/sanctum` ou `/storage` (`frontend/proxy.conf.json`). Para o
navegador todo vén de `localhost:4200`, así que non hai que configurar CORS.

:::

## Base de datos

`backend/.env` xa ten a conexión: servidor `db`, usuario `ad`, contrasinal
`abc123..` e a base de datos `pfc` (ou `pfc_tenda`, se o proxecto se chama
`tenda`). No terminal da xanela:

```bash
cd backend
php artisan make:model Produto -mfc --api
php artisan migrate
```

A primeira orde crea o modelo, a migración, a *factory* e o controlador. Para
borrar todas as táboas e volver cargar os datos de proba, usa
`php artisan migrate:fresh --seed`.

Para ver as táboas en phpMyAdmin, executa `daw-start-all` nun terminal do equipo
e abre <http://localhost:8081/>.

## Usuarios e inicio de sesión

Para un cliente propio, Laravel recomenda a sesión con *cookie* de Sanctum.
Actívaa en `backend/bootstrap/app.php`:

```php
->withMiddleware(function (Middleware $middleware): void {
    $middleware->statefulApi();
})
```

Engade o inicio de sesión en `backend/routes/api.php`:

```php
use Illuminate\Support\Facades\Auth;
use Illuminate\Validation\ValidationException;

Route::post('/login', function (Request $request) {
    $datos = $request->validate([
        'email' => 'required|email',
        'password' => 'required',
    ]);

    if (! Auth::attempt($datos)) {
        throw ValidationException::withMessages([
            'email' => 'Credenciais incorrectas.',
        ]);
    }

    $request->session()->regenerate();

    return $request->user();
});
```

En Angular, pide antes a *cookie* que protexe os formularios (CSRF). As demais
peticións xa levan a sesión, sen gardar nada no navegador:

```typescript
private readonly http = inject(HttpClient);

entrar(datos: { email: string; password: string }) {
  return this.http.get('/sanctum/csrf-cookie').pipe(
    switchMap(() => this.http.post('/api/login', datos)),
  );
}
```

As rutas con `->middleware('auth:sanctum')`, como `/api/user`, só responden con
sesión iniciada. `php artisan db:seed` crea o usuario de proba
`test@example.com`, con contrasinal `password`. Se prefires *tokens*, por exemplo
para unha aplicación móbil, o modelo `User` xa ten `createToken()`.

## Imaxes e ficheiros subidos

Garda os ficheiros no disco `public` e devolve o seu enderezo. A ligazón
`public/storage` xa está creada:

```php
use Illuminate\Support\Facades\Storage;

Route::post('/foto', function (Request $request) {
    $request->validate(['foto' => 'required|image|max:2048']);
    $ruta = $request->file('foto')->store('fotos', 'public');

    return ['url' => Storage::disk('public')->url($ruta)];
});
```

## Probas

- **API.** `php artisan test` en `backend/`. Usa unha base de datos temporal: non
  toca os teus datos.
- **Compoñentes de Angular.** `npm test` en `frontend/`.

Para probar a aplicación enteira nun navegador, instala Playwright en
`frontend/`, escribe as probas en `frontend/e2e/` e execútaas co proxecto en
marcha (`F5`):

```bash
npm install --save-dev @playwright/test
npx playwright install --with-deps chromium
npx playwright test e2e
```

## Git, e traballar na aula e na casa

O proxecto xa é un repositorio. Para subilo, abre **Source Control**
(`Ctrl+Maiús+G`), fai o primeiro *commit* e preme **Publish Branch**: VS Code
pide iniciar sesión en GitHub e crea alí o repositorio. Se Git di que non sabe
quen es, executa no terminal:

```bash
git config --global user.name 'O teu nome'
git config --global user.email 'o-teu@correo.gal'
```

**Sobe os cambios ao rematar cada sesión.** Os equipos da aula poden
reinstalarse, e o que non estea en GitHub pérdese.

Noutro equipo, clona o repositorio na raíz web. Faino desde o terminal da xanela
de `daw-code`, onde VS Code tamén che dá acceso a GitHub:

```bash
git clone https://github.com/USUARIO/pfc.git /home/ad/html/pfc
```

Despois, no terminal do equipo, executa `daw-code-pfc`. Instala as
dependencias, crea `backend/.env` e a base de datos, e executa as migracións.

En Git non van `backend/.env`, `vendor/`, `node_modules/` nin os datos da base de
datos. Para ter os mesmos datos nos dous equipos, créaos con *seeders*. Se un
compañeiro engade dependencias ou migracións, despois de `git pull` executa
`composer install` e `php artisan migrate` en `backend/`, e `npm install` en
`frontend/`.

::: note

Se xa creaches en GitHub un repositorio baleiro (ou só con `README` e licenza),
clónao na raíz web e executa `daw-code-pfc` co nome do cartafol: crea o proxecto
dentro.

:::

## Borrar o proxecto

Para borrar todo o que creou `daw-code-pfc`, pecha a súa xanela de VS Code e
executa nun terminal do equipo:

```bash
daw-remove-pfc
```

Non tes que recordar o nome: a orde atopa o proxecto, di o que vai borrar e avisa
do código que non está en GitHub. Para confirmar, escribe o nome que aparece na
pantalla. Con calquera outra resposta non borra nada.

Borra o cartafol do proxecto, a súa base de datos e o seu contedor, e non se poden
recuperar. GitHub non garda os datos da base, `backend/.env` nin os ficheiros
subidos á aplicación. O demais queda igual: os outros cartafoles, as outras bases
de datos e o repositorio de GitHub.

Se tes varios proxectos, indica cal: `daw-remove-pfc tenda`. Faino tamén se xa
borraches o cartafol á man, para borrar o resto.

## Problemas habituais

- **O terminal non recoñece `daw-code-pfc`.** Abre un terminal novo. Na aula,
  volve executar **Activar DAW Dev**; en Linux e macOS, executa
  `./scripts/install-daw-commands.sh` no repositorio de DAW Dev.
- **A creación remata cun erro.** Non queda nada a medias: corrixe o que indica a
  mensaxe (case sempre, a conexión a Internet) e repite a orde.
- **A API responde `500` ou `SQLSTATE[HY000] [2002]`.** MariaDB está parada, por
  exemplo despois de `daw-stop`: executa `daw-start-db`. Os demais erros
  explícaos `backend/storage/logs/laravel.log`.
- **<http://localhost:4200/> non abre ou amosa outra aplicación.** O contedor de
  Angular de `daw-code-frontend` ou `daw-start-frontend` xa usa ese porto. Páralo
  con `daw-stop frontend`, pecha a súa xanela e volve premer `F5`.
- **Un cambio en `backend/.env` non se nota.** Pecha o terminal **API (Laravel)**
  e preme `F5`.
- **VS Code amosa «Cannot reconnect».** O contedor parouse, por exemplo cun
  `daw-stop`. Pecha a xanela e executa outra vez `daw-code-pfc`.
- **Non tes Google Chrome.** Cambia `"type": "chrome"` por `"type": "msedge"` en
  `.vscode/launch.json` para usar Microsoft Edge.

Esta guía non trata a publicación nun servidor. Alí non existe o servidor de
desenvolvemento de Angular: a API e o cliente compilado (`npm run build`) teñen
que servirse desde o mesmo dominio, ou hai que configurar CORS en Laravel.
