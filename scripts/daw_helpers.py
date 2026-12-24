#!/usr/bin/env python3
"""Helper routines shared by the DAW Dev shell scripts (Python 3 stdlib only).

Centralizes container inspection, bind-mount resolution, .env parsing, SSH config
management, offline documentation release fetching, and VS Code Dev Container URIs
so Bash launchers remain small, readable, and easy to unit-test.
"""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import urllib.parse
import urllib.request


def _docker(*args, quiet=False):
    return subprocess.run(
        ('docker', *args), check=True, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL if quiet else None, encoding='utf-8'
    ).stdout


def _write_atomic(path: Path, text: str, mode: int):
    """Replace a text file in one step: an interrupted write never leaves it truncated.

    Symlinks are followed, so a file managed as dotfiles keeps its link.
    """
    target = Path(os.path.realpath(path))
    fd, tmp_name = tempfile.mkstemp(prefix=f'.{target.name}.', suffix='.tmp', dir=target.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as handle:
            handle.write(text)
        os.chmod(tmp_name, mode)
        os.replace(tmp_name, target)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def _nanoseconds(stamp: str) -> int:
    # Docker uses RFC 3339 UTC timestamps with up to 9 fractional digits.
    stamp = stamp.rstrip('Z')
    whole, _, fraction = stamp.partition('.')
    seconds = datetime.fromisoformat(whole).replace(tzinfo=timezone.utc).timestamp()
    return int(seconds) * 10**9 + int((fraction + '000000000')[:9])


def read_env_value(env_path: Path, key: str, default: str = '') -> str:
    """Read the last assignment to KEY from a .env file, as Docker Compose does: a comment may
    follow a quoted value, and a # inside the quotes belongs to the value."""
    if not env_path.is_file():
        return default
    value = default
    prefix = f'{key}='
    for raw_line in env_path.read_text(encoding='utf-8').splitlines():
        line = raw_line.strip()
        if not line or line.startswith('#'):
            continue
        if line.startswith('export '):
            line = line[7:].lstrip()
        if not line.startswith(prefix):
            continue
        val = line[len(prefix):].strip()
        quoted = re.fullmatch(r"""(["'])(.*?)\1\s*(?:#.*)?""", val)
        if quoted:
            val = quoted.group(2)
        elif ' #' in val:
            val = val.split(' #', 1)[0].rstrip()
        value = val
    return value


def cmd_read_env(args):
    if len(args) not in (2, 3):
        sys.exit('Uso: daw_helpers.py read-env <env_file> <key> [default]')
    env_path = Path(args[0])
    key = args[1]
    default = args[2] if len(args) == 3 else ''
    print(read_env_value(env_path, key, default))


def cmd_container_state(args):
    """Print '<id> <mode> <status> <reason>' for the container of a service with a Dev Container."""
    if len(args) < 2:
        sys.exit('Uso: daw_helpers.py container-state <service> <project_dir> [compose_args...]')
    service, project = args[:2]
    compose = ('compose', '--project-directory', project, *args[2:])

    ids = [i for i in _docker(*compose, 'ps', '--all', '--quiet', service).split() if i]
    if not ids:
        print('- none - -')
        return
    containers = json.loads(_docker('inspect', '--type', 'container', *ids))
    # docker compose run (daw-code-pfc creates the project with it) also makes containers of the service.
    containers = [c for c in containers if (c['Config'].get('Labels') or {}).get('com.docker.compose.oneoff') != 'True']
    if not containers:
        print('- none - -')
        return
    container = containers[0]
    labels = container['Config'].get('Labels') or {}
    mode = 'devcontainer' if labels.get('devcontainer.local_folder') else 'compose'
    running = container['State']['Running']
    reason = None

    if mode == 'devcontainer':
        # Compose checks its own changes on start; Dev Containers does not.
        created = _nanoseconds(container['Created'])
        paths = [
            f for f in labels.get('com.docker.compose.project.config_files', '').split(',')
            if f and '/devcontainercli' not in f
        ]
        paths += [labels.get('devcontainer.config_file', ''), os.path.join(project, '.env')]
        for path in dict.fromkeys(paths):
            if path and os.path.isfile(path) and os.stat(path).st_mtime_ns > created:
                name = os.path.relpath(path, project) if path.startswith(project + os.sep) else path
                reason = f'cambiou {name}'
                break
        if not reason:
            image = json.loads(_docker(*compose, 'config', '--format', 'json'))['services'][service].get('image')
            if image:
                try:
                    base = json.loads(_docker('image', 'inspect', image))[0]['RootFS']['Layers']
                except subprocess.CalledProcessError:
                    base = None
                try:
                    used = json.loads(_docker('image', 'inspect', container['Image'], quiet=True))[0]['RootFS']['Layers']
                except subprocess.CalledProcessError:
                    # Removed with docker rmi -f: Dev Containers could not reopen the container.
                    used = None
                    reason = 'a súa imaxe xa non está no equipo'
                if base and used and used[:len(base)] != base:
                    reason = f'hai unha imaxe nova {image}'

    if running and not reason:
        # Docker bind-mounts single files by inode: replacing the host file requires recreation.
        started = _nanoseconds(container['State']['StartedAt'])
        for mount in container.get('Mounts') or []:
            source = mount.get('Source', '')
            if mount.get('Type') == 'bind' and os.path.isfile(source) and os.stat(source).st_mtime_ns > started:
                rel = os.path.relpath(source, project) if source.startswith(project + os.sep) else source
                reason = f'cambiou {rel}'
                break

    print(container['Id'][:12], mode, 'running' if running else 'stopped', reason or '-')


def cmd_web_root(args):
    """Print the host directory mounted at /var/www/html."""
    if len(args) < 1:
        sys.exit('Uso: daw_helpers.py web-root <project_dir> [compose_args...]')
    web_roots = {'/var/www/html'}
    compose = ('compose', '--project-directory', *args)

    def native_path(source: str) -> str:
        if sys.platform == 'darwin' and not os.path.isdir(source):
            for prefix in ('/host_mnt', '/run/desktop/mnt/host'):
                if source.startswith(prefix + '/'):
                    return source[len(prefix):]
        return source

    try:
        containers = _docker(*compose, 'ps', '--all', '--quiet', 'backend', quiet=True).split()
    except subprocess.CalledProcessError:
        # Docker is stopped: the Compose files still say where the web root is.
        containers = []
    try:
        mounts = []
        if containers:
            template = '{{if ne (index .Config.Labels "com.docker.compose.oneoff") "True"}}{{json .Mounts}}{{end}}'
            inspected = _docker('inspect', '--type', 'container', '--format', template, *containers)
            mounts = [json.loads(line) for line in inspected.splitlines() if line]

        if mounts:
            sources = (
                mount['Source'] for container in mounts for mount in container
                if mount['Type'] == 'bind' and mount['Destination'] in web_roots
            )
        else:
            config = json.loads(_docker(*compose, 'config', '--format', 'json', 'backend'))
            sources = (
                mount['source'] for mount in config['services']['backend'].get('volumes', [])
                if mount['type'] == 'bind' and mount['target'] in web_roots
            )
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)

    paths = dict.fromkeys(native_path(source) for source in sources)
    if not paths:
        sys.exit('Erro: a raíz web non está montada desde un cartafol do anfitrión.')
    print(*paths, sep='\n')


def cmd_service_mount(args):
    """Print the host directory that Compose mounts at a path of a service, without its container."""
    if len(args) < 3:
        sys.exit('Uso: daw_helpers.py service-mount <service> <target> <project_dir> [compose_args...]')
    service, target, project = args[:3]
    try:
        config = json.loads(_docker('compose', '--project-directory', project, *args[3:], 'config', '--format', 'json', service))
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    for mount in config['services'][service].get('volumes', []):
        if mount['type'] == 'bind' and mount['target'] == target:
            print(mount['source'])
            return
    sys.exit(f'Erro: {service} non ten montado {target} desde un cartafol do anfitrión.')


PFC_MARKER = '// Xerado por daw-code-pfc'


def cmd_pfc_devcontainer(args):
    """Write the Dev Container definition of a final project, with the paths of this computer.

    It stays out of Git, and someone else's definition is never replaced. Dev Containers compares its
    date with the container's: the file is only written when it changes.
    """
    if len(args) != 2:
        sys.exit('Uso: daw_helpers.py pfc-devcontainer <project_dir> <workspace_dir>')
    project, workspace = (Path(a).resolve() for a in args)
    directory = workspace / '.devcontainer'
    config = directory / 'devcontainer.json'
    current = config.read_text(encoding='utf-8') if config.is_file() else ''
    if current and PFC_MARKER not in current:
        return

    def quoted(path):
        return json.dumps(path, ensure_ascii=False)[1:-1]

    files = [project / name for name in ('compose.yaml', 'compose.override.yaml') if (project / name).is_file()]
    text = (Path(__file__).resolve().parent / 'pfc' / 'devcontainer.json').read_text(encoding='utf-8')
    text = text.replace('__COMPOSE_FILES__', json.dumps([os.path.relpath(f, directory) for f in files], ensure_ascii=False))
    text = text.replace('__DAW__', quoted(os.path.relpath(project, workspace))).replace('__NAME__', quoted(workspace.name))
    directory.mkdir(exist_ok=True)
    ignore = directory / '.gitignore'
    if not ignore.exists():
        ignore.write_text('*\n', encoding='utf-8')
    if text != current:
        _write_atomic(config, text, 0o644)


VSCODE_STATE_LABEL = 'vscode.dev-container-state.label.devcontainer.local_folder'


def _same_folder(name: str, path: str) -> bool:
    r"""Whether VS Code means this folder. In Windows it says \\wsl.localhost\linux\home\ad or C:\Users\..."""
    windows = re.fullmatch(r'(?:\\\\wsl(?:\.localhost|\$)\\[^\\]+|([a-z]):)(\\.*)', name, re.I)
    if not windows:
        return name == path
    drive, rest = windows.group(1), windows.group(2).replace('\\', '/')
    return f'/mnt/{drive}{rest}'.lower() == path.lower() if drive else rest == path


def cmd_pfc_docker(args):
    """Print what Docker keeps for a final project, one '<kind> <name> [status]' per line.

    All the final projects use the same container and home volume. The volume goes with the last one;
    the container, also with the project it was created for, whose image and VS Code volume it uses.
    """
    if len(args) < 3 or args[1] not in ('', 'shared'):
        sys.exit("Uso: daw_helpers.py pfc-docker <workspace_dir> <''|shared> <project_dir> [compose_args...]")
    paths, last, project = {args[0], str(Path(args[0]).resolve())}, not args[1], args[2]
    compose = ('compose', '--project-directory', project, *args[3:])
    names = set(paths)

    def is_mine(folder):
        mine = any(_same_folder(folder, path) for path in paths)
        if mine:
            names.add(folder)
        return mine

    def inspect(kind, ids):
        return json.loads(_docker('inspect', '--type', kind, *ids)) if ids else []

    for container in inspect('container', _docker(*compose, 'ps', '--all', '--quiet', 'pfc').split()):
        mine = is_mine((container['Config'].get('Labels') or {}).get('devcontainer.local_folder', ''))
        if mine or last:
            print('container', container['Id'][:12], container['State']['Status'])
    for volume in inspect('volume', _docker('volume', 'ls', '--quiet', '--filter', f'label={VSCODE_STATE_LABEL}').split()):
        if is_mine(volume['Labels'][VSCODE_STATE_LABEL]):
            print('volume', volume['Name'])
    if last:
        home = json.loads(_docker(*compose, 'config', '--format', 'json'))['volumes']['pfc_home']['name']
        if home in _docker('volume', 'ls', '--quiet').split():
            print('volume', home)
    # Dev Containers names the image it builds after the folder.
    hashes = [hashlib.sha256(name.encode('utf-8')).hexdigest() for name in names]
    for image in _docker('image', 'ls', '--format', '{{.Repository}}:{{.Tag}}', '--filter', 'reference=vsc-*').split():
        if any(digest in image for digest in hashes):
            print('image', image)


def cmd_fetch_doc_images(args):
    """Download missing daw-doc-*.tar.gz archives from GitHub Releases, verify and docker load."""
    if not args:
        return
    archives = {}
    for img in args:
        name = img.rsplit('/', 1)[-1].split(':', 1)[0]
        if not re.fullmatch(r'daw-doc-[a-z0-9-]+', name):
            sys.exit(f'Erro: non se puido descargar {img} desde o rexistro.')
        archives[f'{name}.tar.gz'] = img

    repo = os.environ.get('DAW_DOC_REPO', 'miguelfm/daw-doc')
    tag = os.environ.get('DAW_DOC_RELEASE_TAG', 'latest')
    api = os.environ.get('DAW_DOC_RELEASE_API')
    if not api:
        if tag == 'latest':
            api = f'https://api.github.com/repos/{repo}/releases/latest'
        else:
            api = f'https://api.github.com/repos/{repo}/releases/tags/{tag}'

    headers = {'User-Agent': 'daw-dev', 'Accept': 'application/vnd.github+json'}
    try:
        req = urllib.request.Request(api, headers=headers)
        with urllib.request.urlopen(req, timeout=30) as resp:
            release = json.loads(resp.read().decode('utf-8'))
    except Exception as err:
        sys.exit(f'Erro: non se puido consultar a release de documentación en {repo}: {err}')

    assets = {a['name']: a['browser_download_url'] for a in release.get('assets') or []}
    for required in ('SHA256SUMS', *archives.keys()):
        if required not in assets:
            sys.exit(f"Erro: a release {release.get('tag_name', '?')} de {repo} non contén {required}.")

    def download(url: str, dest: str):
        req = urllib.request.Request(url, headers={'User-Agent': 'daw-dev'})
        with urllib.request.urlopen(req, timeout=1800) as resp, open(dest, 'wb') as out:
            while True:
                chunk = resp.read(1024 * 1024)
                if not chunk:
                    break
                out.write(chunk)

    def sha256_file(path: str) -> str:
        digest = hashlib.sha256()
        with open(path, 'rb') as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b''):
                digest.update(chunk)
        return digest.hexdigest().lower()

    print(f"Descargando imaxes de documentación da release {release.get('tag_name', '?')} de {repo}...")
    with tempfile.TemporaryDirectory(prefix='daw-doc-') as tmp:
        sums_path = os.path.join(tmp, 'SHA256SUMS')
        download(assets['SHA256SUMS'], sums_path)
        sums = {}
        with open(sums_path, encoding='utf-8') as handle:
            for line in handle:
                match = re.match(r'^([0-9a-fA-F]{64})\s+\*?(\S+)$', line.strip())
                if match:
                    sums[match.group(2)] = match.group(1).lower()

        for filename, img in archives.items():
            if filename not in sums:
                sys.exit(f'Erro: SHA256SUMS non inclúe {filename}.')
            dest = os.path.join(tmp, filename)
            print(f'  {filename}...')
            download(assets[filename], dest)
            if sha256_file(dest) != sums[filename]:
                sys.exit(f'Erro: o SHA256 de {filename} non coincide con SHA256SUMS.')
            try:
                with tarfile.open(dest, 'r:*') as tar:
                    member = tar.getmember('manifest.json')
                    manifest = json.loads(tar.extractfile(member).read().decode('utf-8'))
            except Exception as err:
                sys.exit(f'Erro: {filename} non é un arquivo de imaxe Docker válido ({err}).')
            tags = [t for entry in manifest for t in (entry.get('RepoTags') or [])]
            if img not in tags:
                sys.exit(f'Erro: {filename} non contén a imaxe esperada {img}.')
            subprocess.run(['docker', 'image', 'load', '--input', dest], check=True)
            subprocess.run(['docker', 'image', 'inspect', img], check=True, stdout=subprocess.DEVNULL)


def cmd_update_ssh_config(args):
    """Manage the dwcc-angular SSH config block with HostKeyAlias and isolated known_hosts."""
    if len(args) != 3:
        sys.exit('Uso: daw_helpers.py update-ssh-config <ssh_dir> <key_path> <env_file>')
    ssh_dir, key, env_file = map(Path, args)
    config = ssh_dir / 'config'
    use_tilde = ssh_dir.resolve() == (Path.home() / '.ssh').resolve()

    def ssh_path(path: Path, rel: str) -> str:
        value = f'~/.ssh/{rel}' if use_tilde else str(path)
        return f'"{value}"' if ' ' in value else value

    raw_port = read_env_value(env_file, 'ANGULAR_SSH_PORT', '2222')
    port = raw_port.rsplit(':', 1)[-1]
    if not port.isdigit():
        sys.exit('ANGULAR_SSH_PORT non válido')

    begin = '# >>> DAW DEV ANGULAR >>>'
    end = '# <<< DAW DEV ANGULAR <<<'
    block = (
        f'{begin}\n'
        f'Host dwcc-angular\n'
        f'    HostName 127.0.0.1\n'
        f'    Port {port}\n'
        f'    User node\n'
        f'    IdentityFile {ssh_path(key, "dwcc_angular")}\n'
        f'    IdentitiesOnly yes\n'
        f'    HostKeyAlias dwcc-angular\n'
        f'    UserKnownHostsFile {ssh_path(ssh_dir / "known_hosts.d" / "dwcc-angular", "known_hosts.d/dwcc-angular")}\n'
        f'{end}\n'
    )

    old = config.read_text(encoding='utf-8') if config.exists() else ''
    marker_re = re.compile(re.escape(begin) + r'\r?\n.*?' + re.escape(end) + r'\r?\n?', re.S)

    def is_legacy_daw_block(text: str) -> bool:
        opts = {}
        for line in text.splitlines()[1:]:
            stripped = line.strip()
            if not stripped or stripped.startswith('#'):
                continue
            parts = stripped.split(None, 1)
            if len(parts) == 2:
                opts[parts[0].lower()] = parts[1].strip().strip('"')
        return (
            opts.get('hostname') == '127.0.0.1'
            and opts.get('user') == 'node'
            and opts.get('identityfile', '').endswith('dwcc_angular')
        )

    def replace_legacy_block(text: str):
        lines = text.splitlines(keepends=True)
        for i, line in enumerate(lines):
            if re.match(r'^\s*Host\s+dwcc-angular\s*$', line, re.I):
                j = i + 1
                while j < len(lines):
                    stripped = lines[j].strip()
                    if stripped and not stripped.startswith('#') and re.match(r'^(Host|Match)\s+', stripped, re.I):
                        break
                    j += 1
                end_idx = j
                while end_idx > i + 1 and (not lines[end_idx - 1].strip() or lines[end_idx - 1].lstrip().startswith('#')):
                    end_idx -= 1
                section = ''.join(lines[i:end_idx])
                if is_legacy_daw_block(section):
                    return ''.join(lines[:i]) + block + ''.join(lines[end_idx:])
                return text
        return None

    if marker_re.search(old):
        new = marker_re.sub(lambda _: block, old, count=1)
    else:
        upgraded = replace_legacy_block(old)
        if upgraded is not None:
            new = upgraded
        else:
            skip = False
            if use_tilde:
                resolved = subprocess.run(['ssh', '-G', 'dwcc-angular'], capture_output=True, text=True)
                if resolved.returncode != 0:
                    sys.exit(f'Erro: ssh non puido ler {config}: {resolved.stderr.strip()}')
                skip = 'hostname dwcc-angular\n' not in resolved.stdout
            new = old if skip else (block + ('\n' if old and not old.startswith('\n') else '') + old)

    if new != old or not config.exists():
        _write_atomic(config, new, 0o600)


def _parse_devcontainer_uri(uri: str):
    """Return (host_path, container_path) for a local POSIX dev-container URI, or (None, None)."""
    if not isinstance(uri, str):
        return None, None
    match = re.match(r'^vscode-remote://dev-container(?:%2[bB]|\+)([0-9a-fA-F]+)(/.*)?$', uri)
    if match:
        hex_part, raw_container = match.group(1), match.group(2) or ''
    else:
        auth_match = re.match(r'^dev-container\+([0-9a-fA-F]+)$', uri)
        if not auth_match:
            return None, None
        hex_part, raw_container = auth_match.group(1), ''
    try:
        payload = json.loads(bytes.fromhex(hex_part).decode('utf-8'))
    except (ValueError, UnicodeDecodeError):
        return None, None
    if not isinstance(payload, dict):
        return None, None
    host_path = payload.get('hostPath')
    if not isinstance(host_path, str) or not host_path.startswith('/'):
        return None, None
    return host_path, urllib.parse.unquote(raw_container).rstrip('/')


# The folders that the PHP and Angular Dev Containers open.
DAW_CONTAINER_PATHS = ('/home/ad/html', '/home/ad/daw', '/home/node/proxectos')


def _is_daw_container_path(container_path: str) -> bool:
    return any(f'{container_path.rstrip("/")}/'.startswith(f'{path}/') for path in DAW_CONTAINER_PATHS)


def _is_vscode_running(vscode_dir: Path) -> bool:
    def pid_alive(pid: int) -> bool:
        if pid <= 0:
            return False
        try:
            os.kill(pid, 0)
            return True
        except PermissionError:
            return True
        except OSError:
            return False

    lock = vscode_dir / 'code.lock'
    if lock.is_file():
        try:
            if pid_alive(int(lock.read_text(encoding='utf-8').strip())):
                return True
        except (OSError, ValueError):
            pass

    singleton = vscode_dir / 'SingletonLock'
    if singleton.is_symlink():
        try:
            target = os.readlink(singleton)
            if pid_alive(int(target.rsplit('-', 1)[-1])):
                return True
        except (OSError, ValueError):
            pass

    return False


def _file_uris_for(host_path: str) -> set:
    uris = {f'file://{host_path}'}
    try:
        uris.add(Path(host_path).as_uri())
    except ValueError:
        pass
    return uris


def _stale_window_host_path(win, *, daw_only: bool):
    if not isinstance(win, dict):
        return None
    for candidate in (win.get('folder'), win.get('remoteAuthority')):
        host_path, container_path = _parse_devcontainer_uri(candidate)
        if not host_path:
            continue
        if daw_only and not _is_daw_container_path(container_path):
            continue
        if not Path(host_path).exists():
            return host_path
    return None


def _default_vscode_dirs():
    home = Path.home()
    if sys.platform == 'darwin':
        vscode_dir = home / 'Library' / 'Application Support' / 'Code'
    else:
        xdg_cfg = os.environ.get('XDG_CONFIG_HOME')
        vscode_dir = (Path(xdg_cfg) if xdg_cfg else home / '.config') / 'Code'
    return vscode_dir, home / '.vscode-shared'


def cmd_prune_vscode_stale(args):
    """Detect or prune VS Code Dev Container references whose host folder no longer exists.

    When VS Code tries to reopen a Dev Container whose hostPath was deleted (e.g. after moving
    WWW_DIR), Node.js spawn('docker', ..., {cwd: hostPath}) fails with 'spawn docker ENOENT' and
    Dev Containers misleadingly shows 'docker command not found'.
    """
    check_only = False
    quiet = False
    vscode_dir, shared_dir = _default_vscode_dirs()

    i = 0
    while i < len(args):
        arg = args[i]
        if arg == '--check-only':
            check_only = True
            i += 1
        elif arg == '--quiet':
            quiet = True
            i += 1
        elif arg == '--vscode-dir' and i + 1 < len(args):
            vscode_dir = Path(args[i + 1])
            i += 2
        elif arg == '--shared-dir' and i + 1 < len(args):
            shared_dir = Path(args[i + 1])
            i += 2
        else:
            sys.exit(
                'Uso: daw_helpers.py prune-vscode-stale [--check-only] [--quiet] '
                '[--vscode-dir DIR] [--shared-dir DIR]'
            )

    storage_path = vscode_dir / 'User' / 'globalStorage' / 'storage.json'
    storage_data = None
    if storage_path.is_file():
        try:
            parsed = json.loads(storage_path.read_text(encoding='utf-8'))
            if isinstance(parsed, dict):
                storage_data = parsed
        except (OSError, ValueError):
            storage_data = None

    if check_only:
        if not storage_data:
            return
        win_state = storage_data.get('windowsState')
        if not isinstance(win_state, dict):
            return
        candidates = []
        if isinstance(win_state.get('lastActiveWindow'), dict):
            candidates.append(win_state['lastActiveWindow'])
        opened = win_state.get('openedWindows')
        if isinstance(opened, list):
            candidates.extend(w for w in opened if isinstance(w, dict))
        found = []
        for win in candidates:
            host_path = _stale_window_host_path(win, daw_only=False)
            if host_path and host_path not in found:
                found.append(host_path)
        for path in found:
            print(path)
        return

    # Collect stale DAW Dev hostPaths across storage.json and recent-paths DBs.
    stale_paths = []

    def remember_stale(uri: str):
        host_path, container_path = _parse_devcontainer_uri(uri)
        if host_path and _is_daw_container_path(container_path) and not Path(host_path).exists():
            if host_path not in stale_paths:
                stale_paths.append(host_path)
            return True
        return False

    if storage_data:
        win_state = storage_data.get('windowsState')
        if isinstance(win_state, dict):
            last_win = win_state.get('lastActiveWindow')
            if isinstance(last_win, dict):
                remember_stale(last_win.get('folder'))
            opened = win_state.get('openedWindows')
            if isinstance(opened, list):
                for win in opened:
                    if isinstance(win, dict):
                        remember_stale(win.get('folder'))
        assoc = storage_data.get('profileAssociations')
        if isinstance(assoc, dict) and isinstance(assoc.get('workspaces'), dict):
            for key in assoc['workspaces']:
                remember_stale(key)

    state_dbs = [
        shared_dir / 'sharedStorage' / 'state.vscdb',
        vscode_dir / 'User' / 'globalStorage' / 'state.vscdb',
    ]
    for db_path in state_dbs:
        if not db_path.is_file():
            continue
        try:
            ro_uri = f"file:{urllib.parse.quote(str(db_path), safe='/')}?mode=ro"
            conn = sqlite3.connect(ro_uri, uri=True, timeout=2.0)
            try:
                row = conn.execute(
                    "SELECT value FROM ItemTable WHERE key = 'history.recentlyOpenedPathsList'"
                ).fetchone()
            finally:
                conn.close()
            if row and row[0]:
                hist = json.loads(row[0])
                for entry in (hist.get('entries') or []) if isinstance(hist, dict) else []:
                    if isinstance(entry, dict):
                        remember_stale(entry.get('folderUri'))
        except (OSError, ValueError, sqlite3.Error):
            continue

    if not stale_paths:
        return

    if _is_vscode_running(vscode_dir):
        if not quiet:
            joined = ', '.join(stale_paths)
            print(
                f'Aviso: VS Code está aberto e garda referencias a Dev Containers eliminados ({joined}). '
                'Se ao abrir VS Code aparece «docker command not found», abre a contorna actual con '
                'daw-code ou pecha VS Code e volve executar ./scripts/install-linux.sh.',
                file=sys.stderr,
            )
        return

    stale_file_uris = set()
    for p in stale_paths:
        stale_file_uris.update(_file_uris_for(p))

    def is_stale_uri(uri: str) -> bool:
        if not isinstance(uri, str):
            return False
        if uri in stale_file_uris:
            return True
        host_path, container_path = _parse_devcontainer_uri(uri)
        return bool(host_path and _is_daw_container_path(container_path) and not Path(host_path).exists())

    changed_any = False

    if storage_data is not None:
        storage_changed = False
        win_state = storage_data.get('windowsState')
        if isinstance(win_state, dict):
            last_win = win_state.get('lastActiveWindow')
            if isinstance(last_win, dict) and _stale_window_host_path(last_win, daw_only=True):
                win_state.pop('lastActiveWindow', None)
                storage_changed = True
            opened = win_state.get('openedWindows')
            if isinstance(opened, list):
                new_opened = [w for w in opened if not _stale_window_host_path(w, daw_only=True)]
                if len(new_opened) != len(opened):
                    win_state['openedWindows'] = new_opened
                    storage_changed = True
        assoc = storage_data.get('profileAssociations')
        if isinstance(assoc, dict) and isinstance(assoc.get('workspaces'), dict):
            ws = assoc['workspaces']
            new_ws = {k: v for k, v in ws.items() if not is_stale_uri(k)}
            if len(new_ws) != len(ws):
                assoc['workspaces'] = new_ws
                storage_changed = True

        if storage_changed:
            try:
                text = json.dumps(storage_data, indent=4, ensure_ascii=False) + '\n'
                _write_atomic(storage_path, text, storage_path.stat().st_mode & 0o777)
                changed_any = True
            except OSError:
                pass

    for db_path in state_dbs:
        if not db_path.is_file():
            continue
        try:
            conn = sqlite3.connect(str(db_path), timeout=2.0)
            try:
                row = conn.execute(
                    "SELECT value FROM ItemTable WHERE key = 'history.recentlyOpenedPathsList'"
                ).fetchone()
                if not row or not row[0]:
                    continue
                hist = json.loads(row[0])
                if not isinstance(hist, dict) or not isinstance(hist.get('entries'), list):
                    continue
                entries = hist['entries']
                new_entries = [
                    e for e in entries
                    if not (isinstance(e, dict) and is_stale_uri(e.get('folderUri')))
                ]
                if len(new_entries) != len(entries):
                    hist['entries'] = new_entries
                    conn.execute(
                        "UPDATE ItemTable SET value = ? WHERE key = 'history.recentlyOpenedPathsList'",
                        (json.dumps(hist, ensure_ascii=False, separators=(',', ':')),),
                    )
                    conn.commit()
                    changed_any = True
            finally:
                conn.close()
        except (OSError, ValueError, sqlite3.Error):
            continue

    if changed_any and not quiet:
        print(f"Limpadas referencias obsoletas de VS Code a Dev Containers eliminados: {', '.join(stale_paths)}")


def cmd_devcontainer_uri(args):
    """Build a VS Code vscode-remote://dev-container+... URI for a local POSIX workspace."""
    if len(args) != 1:
        sys.exit('Uso: daw_helpers.py devcontainer-uri <workspace_dir>')
    workspace = Path(args[0]).resolve()
    config_path = workspace / '.devcontainer' / 'devcontainer.json'
    if not config_path.is_file():
        sys.exit(f'Erro: non se atopou {config_path}')
    container_folder = str(workspace)
    try:
        raw_lines = [
            line for line in config_path.read_text(encoding='utf-8').splitlines()
            if not line.lstrip().startswith('//')
        ]
        config = json.loads('\n'.join(raw_lines))
        ws_folder = config.get('workspaceFolder') if isinstance(config, dict) else None
        if isinstance(ws_folder, str) and ws_folder.startswith('/'):
            container_folder = ws_folder.rstrip('/') or '/'
    except (OSError, ValueError):
        pass
    payload = json.dumps({'hostPath': str(workspace)}, separators=(',', ':'), ensure_ascii=False)
    authority = payload.encode('utf-8').hex()
    encoded_folder = '/'.join(urllib.parse.quote(part, safe='') for part in container_folder.split('/'))
    print(f'vscode-remote://dev-container+{authority}{encoded_folder}')


COMMANDS = {
    'read-env': cmd_read_env,
    'container-state': cmd_container_state,
    'web-root': cmd_web_root,
    'service-mount': cmd_service_mount,
    'pfc-devcontainer': cmd_pfc_devcontainer,
    'pfc-docker': cmd_pfc_docker,
    'fetch-doc-images': cmd_fetch_doc_images,
    'update-ssh-config': cmd_update_ssh_config,
    'prune-vscode-stale': cmd_prune_vscode_stale,
    'devcontainer-uri': cmd_devcontainer_uri,
}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(f"Uso: {Path(sys.argv[0]).name} <{'|'.join(COMMANDS)}> [args...]")
    COMMANDS[sys.argv[1]](sys.argv[2:])


if __name__ == '__main__':
    main()
