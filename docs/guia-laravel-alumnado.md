# Laravel con DAW Dev (DWCS)

O contedor `backend` de DAW Dev inclúe PHP 8.6, Composer, Node.js 26, npm,
SQLite, o cliente de MariaDB, `hurl` e a orde `daw-laravel-new` para crear
proxectos Laravel (13 ou 14) listos para traballar na aula e na casa, tanto en
**Linux** como en **Windows 11** (WSL2).

## Antes da primeira vez

1. Arranca o contedor de backend (ou con base de datos se vas usar MariaDB):

   ```bash
   daw-start       # suficiente para SQLite (por defecto)
   daw-start-db    # se o exercicio usa MariaDB
   ```

2. Abre o terminal do contedor:
   - **Desde o terminal.** Executa `daw-shell` (entras en `/var/www/html` como `ad`).
   - **Desde VS Code.** Abre o Dev Container directamente con `daw-code` (non
     precisas `daw-start` antes se só usas SQLite) e abre **Terminal → New Terminal**
     (entras en `/home/ad/html`, que apunta ao mesmo directorio).

## Crear e executar un proxecto

Podes executar `daw-laravel-new` (con autocompletado por `Tab`) tanto desde o
terminal do equipo (Linux, macOS ou Windows PowerShell/CMD) como dentro de
`daw-shell` ou do Dev Container, e despois arrancar o servidor dentro do
contedor:

```bash
daw-laravel-new U6/tenda    # desde o equipo ou o contedor
cd U6/tenda                 # en daw-shell ou Dev Container
php artisan serve           # http://localhost:8000/
```

`daw-laravel-new` descarga Laravel con Composer (require conexión a Internet na
creación do proxecto) e créao na raíz web (`U6/tenda`).

::: note

Desde o terminal do equipo, a ruta (`U6/tenda`) é sempre relativa á raíz web
(`/var/www/html`). Non fai falta `--host=0.0.0.0`: o contedor xa ten configurado o
enderezo de escoita de Laravel.

:::

Para executar as probas automáticas do proxecto (en outro terminal do contedor):

```bash
php artisan test
```

## Vistas con compoñentes Blade

Por defecto, `daw-laravel-new` crea dous compoñentes reutilizables en
`resources/views/components/`:

- **`<x-layout>` (`layout.blade.php`).** Estrutura HTML común, cabeceira,
  navegación opcional (`<x-slot:nav>`), follas de estilos, token CSRF e
  `@stack('scripts')`.
- **`<x-alerta>` (`alerta.blade.php`).** Mensaxes flash (`tipo="ok"`, `erro` ou
  `aviso`) por atributo (`:mensaxe="session('ok')"`) ou contido interno.

O modelo de compoñentes Blade funciona de forma paralela ao que empregas con
**Angular** en DWCC:

| Concepto | Angular (DWCC) | Blade en Laravel (DWCS) |
|---|---|---|
| Compoñente | `<app-alerta [mensaxe]="ok" />` | `<x-alerta :mensaxe="session('ok')" />` |
| Contido interno | `<ng-content />` | `{{ $slot }}` |
| Interpolación segura | `{{ produto.nome }}` | `{{ $produto->nome }}` |
| Condicionais e bucles | `@if (...)` / `@for (...)` | `@if (...)` / `@foreach (...)` |

Exemplo dunha vista en `resources/views/produtos/index.blade.php`:

```html
<x-layout titulo="Produtos">
    <x-alerta tipo="ok" :mensaxe="session('ok')" />

    <h1>Produtos</h1>
    <table>
        @foreach ($produtos as $produto)
            <tr>
                <td>{{ $produto->nome }}</td>
                <td>{{ $produto->prezo }} €</td>
            </tr>
        @endforeach
    </table>
</x-layout>
```

## Escoller o perfil de estilos (`--css`)

`daw-laravel-new` separa a lóxica do servidor dos estilos visuais mediante catro
perfís intercambiables. En todos eles mantense exactamente a mesma interface
`<x-layout>` e `<x-alerta>`:

| Perfil | Opción | Como funciona |
|---|---|---|
| `pico` *(defecto)* | *(sen opción)* | Pico CSS v2 local (`public/css/pico.min.css`), sen Vite nin `npm` |
| `bootstrap` | `--css bootstrap` | Bootstrap 5 local e paxinación Bootstrap 5, sen Vite nin `npm` |
| `tailwind` | `--css tailwind` | Tailwind CSS 4 + Vite (`npm run dev -- --host 0.0.0.0`, porto `5173`) |
| `none` | `--css none` | Só un `public/css/app.css` mínimo sen dependencias externas |

Os ficheiros CSS de `pico` e `bootstrap` descárganse verificando o seu SHA-256 e
gárdanse na caché local do usuario (`~/.cache/daw-dev/assets`) para reutilizalos
en proxectos seguintes.

Se queres cambiar o perfil por defecto para todos os novos proxectos (sen
reconstruír ningunha imaxe Docker), define a variable no ficheiro `.env` de DAW
Dev e reinicia con `daw-start`:

```dotenv
DAW_LARAVEL_CSS=bootstrap   # ou pico | tailwind | none
DAW_LARAVEL_DB=sqlite       # ou mariadb
```

Para cambiar os estilos dun proxecto xa creado, abonda con modificar as
etiquetas `<link>` (ou `@vite`) en `resources/views/components/layout.blade.php`.

## Base de datos: SQLite e MariaDB (`--db`)

- **SQLite (por defecto).** Garda os datos en `database/database.sqlite` dentro
  do propio proxecto. Non require arrancar `db-c` e facilita levar a práctica
  nun único cartafol. Podes inspeccionala con `sqlite3 database/database.sqlite`.
- **MariaDB (`--db mariadb`).** Configura `.env` para conectar co contedor
  `db-c` (`DB_HOST=db`, usuario `ad`, contrasinal `abc123..`, base de datos
  `dwcs` por defecto ou outra con `--db-name`):

```bash
daw-laravel-new U6/tenda --db mariadb
daw-laravel-new U6/tenda --db mariadb --db-name tenda
```

Se usas un `--db-name` distinto de `dwcs`, crea antes esa base de datos en
phpMyAdmin (<http://localhost:8081/>) con permisos para `ad`. Con MariaDB en
marcha, `daw-laravel-new` executa xa as migracións. Se non pode conectar, crea
igual o proxecto e avisa: executa despois `php artisan migrate`.

## API REST e conexión con Angular (`--api`)

Para as unidades de API REST:

```bash
daw-laravel-new U7/api-tenda --api
```

Para o proxecto de fin de ciclo hai unha orde propia, `daw-code-pfc`, que abre
Laravel e Angular nunha soa xanela: consulta a [guía do PFC](https://github.com/miguelfm/daw-dev/blob/main/docs/guia-pfc-alumnado.md).

A opción `--api` executa `php artisan install:api` (crea `routes/api.php` e
Sanctum), publica `config/cors.php` e permite por defecto as orixes de Angular
en DAW Dev (`http://localhost:4200` e `http://127.0.0.1:4200`, configurables en
`CORS_ALLOWED_ORIGINS` no `.env` do proxecto). O modelo `User` queda preparado para
crear *tokens* de Sanctum con `createToken()`.

Para probar os dous contedores á vez:

1. No terminal do equipo, arranca o backend con `daw-start` (ou `daw-start-db`)
   e abre Angular con `daw-code-frontend`.
2. No contedor `backend`, inicia a API con `php artisan serve` (dispoñible en
   <http://localhost:8000/api/>).
3. No terminal desa xanela, no cartafol da aplicación, inicia Angular con
   `npm start` (dispoñible en <http://localhost:4200/>).

Podes probar os endpoints desde `daw-shell` con `hurl`:

```bash
hurl tests/hurl/produtos.hurl
```

## Depuración con Xdebug e documentación sen conexión

- **Xdebug.** No Dev Container de VS Code (ou en WSL na aula), a configuración
  **Escoitar Xdebug** (`F5`) xa mapea tanto `/var/www/html` como `/home/ad/html`,
  polo que os puntos de interrupción funcionan directamente con `php artisan
  serve`. Na aula lembra engadir `?XDEBUG_TRIGGER=1` á URL.
- **Documentación oficial de Laravel 13.x sen conexión.** Executa `daw-start-doc`
  no terminal do equipo e abre <http://localhost:8088/>.

## Problemas habituais

- **O navegador non abre `http://localhost:8000/`.** Comproba que `php artisan
  serve` está en marcha. Se di `Server running on [http://127.0.0.1:8000]`, o
  contedor é dunha versión anterior: recréao con `daw-stop` e `daw-start`.
- **Con `--css tailwind`, os estilos non se actualizan en quente.** Arranca Vite
  nun segundo terminal do contedor con `npm run dev -- --host 0.0.0.0` (porto
  `5173`). O ficheiro `vite.config.js` xa vén preparado para Docker.
- **`daw-laravel-new` remata cun erro.** A propia orde elimina o proxecto que
  quedou a medias: corrixe o que indica a mensaxe (case sempre, a conexión a
  Internet) e repítea. Se só fallan as migracións ou `npm`, o proxecto queda
  creado e a mensaxe di que orde executar.
- **`daw-laravel-new` non se atopa.** No terminal do equipo, abre unha xanela
  nova (en Linux executa `./scripts/install-daw-commands.sh`; na aula de
  Windows executa calquera orde `daw-*` ou **Activar DAW Dev**). Dentro de
  `daw-shell`, recrea o contedor con `daw-stop && daw-start`.
- **Erro de CORS desde Angular (`:4200`).** Verifica que creaches o proxecto con
  `--api` (ou executa `php artisan config:publish cors`) e revisa
  `CORS_ALLOWED_ORIGINS` no `.env` do proxecto Laravel.
- **Erro de conexión con MariaDB (`SQLSTATE[HY000] [2002]`).** Arranca a base
  de datos con `daw-start-db` e comproba que `DB_HOST=db` no `.env` do proxecto.
