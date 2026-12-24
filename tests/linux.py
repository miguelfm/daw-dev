#!/usr/bin/env python3
"""Automated regression tests for Linux scripts, SSH host-key sync, doc release fallback,
command installers, local Linux setup, and Compose healthchecks / pinned tags.

Everything runs in isolated temporary directories with stubbed docker when needed, leaving
the user's real ~/.local/bin, ~/.ssh, shell rc files, .env, and Docker containers untouched.

Usage: linux.py [name...] runs only the test functions whose name contains one of the words.
"""
import concurrent.futures
import hashlib
import http.server
import io
import json
import os
import pathlib
import pty
import re
import shutil
import sqlite3
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import time

repo = pathlib.Path(__file__).resolve().parents[1]


def check(name, condition, detail=''):
    if not condition:
        raise AssertionError(f'{name}: {detail}')
    print(f'PASS {name}')


def run(*args, cwd=None, env=None, check_rc=True):
    r = subprocess.run(args, cwd=cwd, env=env, capture_output=True, text=True)
    if check_rc and r.returncode != 0:
        raise AssertionError(f'{" ".join(map(str, args))} failed ({r.returncode}):\nSTDOUT:\n{r.stdout}\nSTDERR:\n{r.stderr}')
    return r


def copy_repo(dest):
    """Copy the working tree without ignored files: no .env and no compose.override.yaml."""
    listed = run('git', '-C', str(repo), 'ls-files', '-z', '--cached', '--others', '--exclude-standard').stdout
    for rel in filter(None, listed.split('\0')):
        src = repo / rel
        if src.is_file():
            dst = dest / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)


def at_terminal(typed, *args, env):
    """Run a command whose standard input is a terminal, where the answers are already typed."""
    master, slave = pty.openpty()
    try:
        os.write(master, typed.encode('utf-8'))
        return subprocess.run(args, stdin=slave, capture_output=True, encoding='utf-8', env=env, timeout=60)
    finally:
        os.close(master)
        os.close(slave)


def write_stub(path, body):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text('#!/usr/bin/env python3\n' + body, encoding='utf-8')
    path.chmod(0o755)


def clean_env(**extra):
    """The environment without the variables that compose.yaml reads, so they keep their defaults."""
    names = set(re.findall(r'\$\{(\w+)', (repo / 'compose.yaml').read_text(encoding='utf-8')))
    return {**{k: v for k, v in os.environ.items() if k not in names}, **extra}


def make_image_tarball(path, repo_tags):
    manifest = json.dumps([{'Config': 'cfg.json', 'RepoTags': repo_tags, 'Layers': []}]).encode('utf-8')
    with tarfile.open(path, 'w:gz') as tar:
        info = tarfile.TarInfo('manifest.json')
        info.size = len(manifest)
        tar.addfile(info, io.BytesIO(manifest))
    return hashlib.sha256(path.read_bytes()).hexdigest()


def test_list_commands(base):
    linux_cmds = run('bash', str(repo / 'scripts/daw.sh'), '--list-commands').stdout.splitlines()
    model_cmds = run('bash', str(repo / 'scripts/daw.sh'), '--list-commands', '--model').stdout.splitlines()
    check('daw.sh --list-commands returns unique Linux commands including daw-publicar and daw-laravel-new',
          len(linux_cmds) >= 15 and len(linux_cmds) == len(set(linux_cmds))
          and 'daw' in linux_cmds and 'daw-publicar' in linux_cmds
          and 'daw-start-frontend' in linux_cmds and 'daw-laravel-new' in linux_cmds,
          linux_cmds)
    check('daw.sh --list-commands --model returns unique classroom model commands',
          len(model_cmds) >= 9 and len(model_cmds) == len(set(model_cmds))
          and 'daw-start' in model_cmds and 'daw-laravel-new' in model_cmds
          and 'daw-code' not in model_cmds,
          model_cmds)
    bad = run('bash', str(repo / 'scripts/daw.sh'), '--list-commands', '--unknown', check_rc=False)
    check('daw.sh --list-commands rejects unknown options', bad.returncode == 2, bad.stderr)


def test_shell_rules(base):
    """Rules of docs/arquitectura.md that shellcheck does not know."""
    listed = run('git', '-C', str(repo), 'ls-files', '--cached', '--others', '--exclude-standard', '*.sh').stdout.split()
    scripts = {rel: (repo / rel).read_text(encoding='utf-8') for rel in listed if (repo / rel).is_file()}
    # With pipefail, grep -q closes the pipe early and the command that writes to it may fail.
    # A quoted sh -c script has no pipefail.
    found = [f'{rel}:{n}' for rel, text in scripts.items() if 'pipefail' in text
             for n, line in enumerate(text.splitlines(), 1)
             if re.search(r'(?<!\|)\|\s*grep\s+-\w*q', line) and not re.search(r"^\s*#|\bsh -e?c '", line)]
    check('no shell script pipes a command into grep -q under pipefail', len(scripts) >= 10 and not found, found)


def test_commands_match_across_platforms(base):
    """A new daw-* command has to reach Linux, Windows, the classroom and the help, or be listed here."""
    only_linux = {'daw', 'daw-publicar'}
    only_windows = {'daw-activate', 'daw-wsl-shell', 'daw-www'}
    daw = str(repo / 'scripts/daw.sh')
    linux = set(run('bash', daw, '--list-commands').stdout.split())
    model = set(run('bash', daw, '--list-commands', '--model').stdout.split())
    installer = (repo / 'windows/install-daw-commands.ps1').read_text(encoding='utf-8-sig')
    actions = dict(re.findall(r"^    '(daw-[a-z-]+)' = '([a-z-]+)'", installer, re.M))
    windows = set(actions)
    launcher = (repo / 'windows/daw.ps1').read_text(encoding='utf-8-sig')
    cases = set(re.findall(r"'([a-z-]+)'", ' '.join(re.findall(r"^\s*(?:\{ \$_ -in )?('[a-z-]+'(?:, '[a-z-]+')*)(?: \})? \{", launcher, re.M))))
    unknown = {name: action for name, action in actions.items() if action not in cases}
    check('daw.ps1 handles the action of every Windows launcher', len(cases) > 10 and not unknown, (unknown, cases))
    check('Linux and Windows install the same daw-* commands, except the known differences',
          linux - only_linux == windows - only_windows and only_linux <= linux and only_windows <= windows,
          {'only in Linux': linux - only_linux - windows, 'only in Windows': windows - only_windows - linux})
    check('the classroom model installs a subset of the Linux commands', model <= linux, model - linux)
    text = run('bash', daw, 'help').stdout
    undocumented = {c for c in linux if not re.search(rf'(?<![\w-]){c}(?![\w-])', text)}
    check('daw-help documents every command', not undocumented, undocumented)
    names = (repo / 'scripts/daw.sh').read_text(encoding='utf-8')
    unmapped = {c for c in linux - {'daw'} if not re.search(rf'(^|[\s|]){c}[|)]', names, re.M)}
    check('daw.sh maps every command name to an action', not unmapped, unmapped)


def test_install_daw_commands(base):
    home = base / 'install-home'
    bin_dir = home / '.local/bin'
    bin_dir.mkdir(parents=True)
    (home / '.bashrc').write_text('export FOO=1\nalias daw-start="old"\n', encoding='utf-8')
    (home / '.zshrc').write_text('export ZSH=1\n', encoding='utf-8')
    (home / '.config/fish/conf.d').mkdir(parents=True)
    (home / '.config/fish/conf.d/my_aliases.fish').write_text('alias daw-stop "old"\nset -gx BAR 1\n', encoding='utf-8')
    env = dict(os.environ, HOME=str(home))

    # 1. Preflight collision: regular file daw-stop aborts BEFORE creating ANY symlink or editing rc files
    blocker = bin_dir / 'daw-stop'
    blocker.write_text('#!/bin/sh\necho custom\n', encoding='utf-8')
    bashrc_before = (home / '.bashrc').read_text(encoding='utf-8')
    r = run('bash', str(repo / 'scripts/install-daw-commands.sh'), env=env, check_rc=False)
    check('install-daw-commands.sh fails on regular file conflict without leaving partial symlinks',
          r.returncode == 1 and 'daw-stop' in r.stderr
          and [p.name for p in bin_dir.iterdir()] == ['daw-stop']
          and (home / '.bashrc').read_text(encoding='utf-8') == bashrc_before,
          (r.stderr, [p.name for p in bin_dir.iterdir()]))
    blocker.unlink()

    # 2. Personal daw-publicar is preserved while all other launchers are installed
    personal_pub = bin_dir / 'daw-publicar'
    personal_pub.write_text('#!/bin/sh\necho personal\n', encoding='utf-8')
    r = run('bash', str(repo / 'scripts/install-daw-commands.sh'), env=env)
    expected = set(run('bash', str(repo / 'scripts/daw.sh'), '--list-commands').stdout.splitlines())
    installed = {p.name for p in bin_dir.iterdir()}
    check('install-daw-commands.sh installs all commands and preserves personal daw-publicar',
          installed == expected and not personal_pub.is_symlink()
          and personal_pub.read_text(encoding='utf-8') == '#!/bin/sh\necho personal\n'
          and 'Conservouse o publicador persoal' in r.stdout,
          (r.stdout, expected ^ installed))

    bashrc = (home / '.bashrc').read_text(encoding='utf-8')
    zshrc = (home / '.zshrc').read_text(encoding='utf-8')
    fishrc = (home / '.config/fish/conf.d/my_aliases.fish').read_text(encoding='utf-8')
    check('install-daw-commands.sh updates bash, zsh and fish rc files without old aliases',
          'alias daw-start=' not in bashrc and '# >>> DAW DEV LINUX >>>' in bashrc
          and '# >>> DAW DEV LINUX >>>' in zshrc
          and 'alias daw-stop ' not in fishrc and '# >>> DAW DEV LINUX >>>' in fishrc
          and 'daw-publicar' not in bashrc,
          (bashrc, fishrc))

    # 3. Idempotent re-run does not duplicate blocks and prunes obsolete daw.sh symlinks
    stale = bin_dir / 'daw-star'
    stale.symlink_to(repo / 'scripts/daw.sh')
    run('bash', str(repo / 'scripts/install-daw-commands.sh'), env=env)
    check('install-daw-commands.sh is idempotent across re-runs and removes obsolete daw.sh symlinks',
          (home / '.bashrc').read_text(encoding='utf-8').count('# >>> DAW DEV LINUX >>>') == 1
          and not stale.exists() and not stale.is_symlink())

    # 4. --uninstall removes only daw.sh symlinks and shell blocks, keeping personal files
    unrelated = bin_dir / 'daw-custom'
    unrelated.write_text('keep', encoding='utf-8')
    foreign_link = bin_dir / 'daw-other'
    foreign_link.symlink_to('/bin/true')
    r = run('bash', str(repo / 'scripts/install-daw-commands.sh'), '--uninstall', env=env)
    remaining = sorted(p.name for p in bin_dir.iterdir())
    check('install-daw-commands.sh --uninstall removes only daw.sh symlinks and shell rc blocks',
          remaining == ['daw-custom', 'daw-other', 'daw-publicar']
          and '# >>> DAW DEV LINUX >>>' not in (home / '.bashrc').read_text(encoding='utf-8')
          and 'export FOO=1' in (home / '.bashrc').read_text(encoding='utf-8')
          and '# >>> DAW DEV LINUX >>>' not in (home / '.zshrc').read_text(encoding='utf-8')
          and 'export ZSH=1' in (home / '.zshrc').read_text(encoding='utf-8')
          and '# >>> DAW DEV LINUX >>>' not in (home / '.config/fish/conf.d/my_aliases.fish').read_text(encoding='utf-8')
          and 'set -gx BAR 1' in (home / '.config/fish/conf.d/my_aliases.fish').read_text(encoding='utf-8'),
          (remaining, r.stdout))

    # 5. Without a personal daw-publicar, daw-publicar is installed as a daw.sh symlink
    personal_pub.unlink()
    run('bash', str(repo / 'scripts/install-daw-commands.sh'), '--no-shell-config', env=env)
    check('install-daw-commands.sh installs daw-publicar symlink when no personal script exists',
          personal_pub.is_symlink() and os.path.realpath(personal_pub) == os.path.realpath(repo / 'scripts/daw.sh'))

    # 6. macOS (Darwin) creates ~/.zshrc if absent so ~/.local/bin is added to PATH on fresh Macs
    mac_home = base / 'install-mac-home'
    mac_home.mkdir()
    mac_env = dict(os.environ, HOME=str(mac_home), DAW_OS='Darwin')
    run('bash', str(repo / 'scripts/install-daw-commands.sh'), env=mac_env)
    mac_zshrc = mac_home / '.zshrc'
    check('install-daw-commands.sh creates ~/.zshrc on macOS when missing',
          mac_zshrc.is_file() and '# >>> DAW DEV LINUX >>>' in mac_zshrc.read_text(encoding='utf-8')
          and not (mac_home / '.bashrc').exists(),
          (mac_zshrc.exists(), mac_zshrc.read_text(encoding='utf-8') if mac_zshrc.exists() else ''))


def test_setup_angular(base):
    proj = base / 'angular-proj'
    copy_repo(proj)
    ssh_dir = base / 'ssh-dir'
    env = dict(os.environ, DAW_SSH_DIR=str(ssh_dir))

    # 1. Fresh run creates keypair, ssh-key.pub, and managed config block with HostKeyAlias & UserKnownHostsFile
    run('bash', str(proj / 'scripts/setup-angular.sh'), env=env)
    cfg = (ssh_dir / 'config').read_text(encoding='utf-8')
    check('setup-angular.sh creates keypair, copies public key, and writes managed SSH config block',
          (ssh_dir / 'dwcc_angular').is_file() and (proj / 'docker/angular/ssh-key.pub').is_file()
          and '# >>> DAW DEV ANGULAR >>>' in cfg
          and 'Port 2222' in cfg
          and 'HostKeyAlias dwcc-angular' in cfg
          and f'UserKnownHostsFile {ssh_dir}/known_hosts.d/dwcc-angular' in cfg
          and stat.S_IMODE((ssh_dir / 'config').stat().st_mode) == 0o600,
          cfg)

    # 2. Port change in .env updates the managed block in place without duplicating it
    (proj / '.env').write_text('ANGULAR_SSH_PORT=127.0.0.1:2299\n', encoding='utf-8')
    (ssh_dir / 'config').write_text(cfg + '\nHost deb\n    HostName 192.168.56.200\n    User ad\n', encoding='utf-8')
    run('bash', str(proj / 'scripts/setup-angular.sh'), env=env)
    cfg2 = (ssh_dir / 'config').read_text(encoding='utf-8')
    check('setup-angular.sh updates Port from .env in place and preserves other hosts',
          cfg2.count('# >>> DAW DEV ANGULAR >>>') == 1 and 'Port 2299' in cfg2
          and 'Port 2222' not in cfg2 and 'Host deb' in cfg2,
          cfg2)

    # 3. Upgrades an older unmarked daw-dev block seamlessly while preserving surrounding hosts
    legacy_cfg = (
        'Host dwcc-angular\n'
        '    HostName 127.0.0.1\n'
        '    Port 2222\n'
        '    User node\n'
        f'    IdentityFile {ssh_dir}/dwcc_angular\n'
        '    IdentitiesOnly yes\n\n'
        '# Keep me\n'
        'Host deb\n'
        '    HostName 192.168.56.200\n'
    )
    (ssh_dir / 'config').write_text(legacy_cfg, encoding='utf-8')
    run('bash', str(proj / 'scripts/setup-angular.sh'), env=env)
    cfg3 = (ssh_dir / 'config').read_text(encoding='utf-8')
    check('setup-angular.sh upgrades legacy unmarked daw-dev block and preserves comments/hosts',
          cfg3.count('Host dwcc-angular') == 1 and '# >>> DAW DEV ANGULAR >>>' in cfg3
          and 'Port 2299' in cfg3 and 'HostKeyAlias dwcc-angular' in cfg3
          and '# Keep me\nHost deb' in cfg3,
          cfg3)

    # 4. Preserves a custom user Host dwcc-angular block untouched
    custom_cfg = 'Host dwcc-angular\n    HostName 10.0.0.5\n    User custom\n    IdentityFile ~/.ssh/id_custom\n'
    (ssh_dir / 'config').write_text(custom_cfg, encoding='utf-8')
    run('bash', str(proj / 'scripts/setup-angular.sh'), env=env)
    check('setup-angular.sh preserves a custom user Host dwcc-angular block',
          (ssh_dir / 'config').read_text(encoding='utf-8') == custom_cfg)

    # 5. --sync-host-key writes isolated known_hosts.d/dwcc-angular and rotates cleanly
    key1 = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    key2 = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'
    run('bash', str(proj / 'scripts/setup-angular.sh'), '--sync-host-key', '--key', key1, env=env)
    kh = ssh_dir / 'known_hosts.d/dwcc-angular'
    check('setup-angular.sh --sync-host-key writes known_hosts.d/dwcc-angular with 0600 permissions',
          kh.read_text(encoding='utf-8') == f'dwcc-angular {key1}\n'
          and stat.S_IMODE(kh.stat().st_mode) == 0o600
          and stat.S_IMODE(kh.parent.stat().st_mode) == 0o700,
          kh.read_text(encoding='utf-8'))
    run('bash', str(proj / 'scripts/setup-angular.sh'), '--sync-host-key', '--key', key2, env=env)
    check('setup-angular.sh --sync-host-key rotates host key cleanly after reinstall',
          kh.read_text(encoding='utf-8') == f'dwcc-angular {key2}\n')
    bad = run('bash', str(proj / 'scripts/setup-angular.sh'), '--sync-host-key', '--key', 'not-a-key', env=env, check_rc=False)
    check('setup-angular.sh --sync-host-key rejects invalid host keys without overwriting',
          bad.returncode != 0 and kh.read_text(encoding='utf-8') == f'dwcc-angular {key2}\n')


def test_ssh_config_is_safe(base):
    """setup-angular.sh never damages the user's own ~/.ssh/config."""
    proj = base / 'ssh-proj'
    copy_repo(proj)
    ssh_dir = base / 'home/.ssh'
    dotfiles = base / 'dotfiles/ssh_config'
    ssh_dir.mkdir(parents=True)
    dotfiles.parent.mkdir()
    dotfiles.write_text('Host deb\n    HostName 192.168.56.200\n', encoding='utf-8')
    (ssh_dir / 'config').symlink_to(dotfiles)
    env = dict(os.environ, DAW_SSH_DIR=str(ssh_dir))
    run('bash', str(proj / 'scripts/setup-angular.sh'), env=env)
    text = dotfiles.read_text(encoding='utf-8')
    check('setup-angular.sh writes through a symlinked SSH config and leaves no temporary files',
          (ssh_dir / 'config').is_symlink() and 'Host dwcc-angular' in text and 'Host deb' in text
          and stat.S_IMODE(dotfiles.stat().st_mode) == 0o600
          and [p.name for p in dotfiles.parent.iterdir()] == ['ssh_config'],
          (text, list(dotfiles.parent.iterdir())))

    # ssh rejects the user's config: a clear message, and the file stays as it was.
    home = base / 'broken-home'
    (home / '.ssh').mkdir(parents=True)
    broken = 'Hostt deb\n'
    (home / '.ssh/config').write_text(broken, encoding='utf-8')
    write_stub(base / 'bin/ssh', 'import sys\nsys.exit("config: line 1: Bad configuration option: hostt")\n')
    env = {k: v for k, v in os.environ.items() if k != 'DAW_SSH_DIR'}
    env.update(HOME=str(home), PATH=f'{base / "bin"}:{os.environ["PATH"]}')
    r = run('bash', str(proj / 'scripts/setup-angular.sh'), env=env, check_rc=False)
    check('setup-angular.sh explains an SSH config that ssh cannot read, without changing it',
          r.returncode != 0 and 'Bad configuration option' in r.stderr and 'Traceback' not in r.stderr
          and (home / '.ssh/config').read_text(encoding='utf-8') == broken,
          (r.returncode, r.stderr))


def test_install_linux(base):
    proj = base / 'linux-install/daw-dev'
    home = base / 'linux-install/home'
    html = home / 'html'
    data = home / 'data'
    copy_repo(proj)
    env = dict(os.environ, HOME=str(home))

    run('bash', str(proj / 'scripts/install-linux.sh'), '--html-dir', str(html), '--data-dir', str(data), '--no-commands', env=env)
    dev_json = (html / '.devcontainer/devcontainer.json').read_text(encoding='utf-8')
    override = (proj / 'compose.override.yaml').read_text(encoding='utf-8')
    dot_env = (proj / '.env').read_text(encoding='utf-8')
    check('install-linux.sh creates home layout, .env (0600), override, Dev Container and VS Code files',
          (html / 'index.php').is_file() and (html / 'info.php').is_file()
          and (data / 'README.txt').is_file()
          and (html / '.devcontainer/compose.devcontainer.yaml').is_file()
          and (html / '.vscode/launch.json').is_file()
          and (html / '.vscode/settings.json').is_file()
          and str(proj.resolve()) in dev_json and '../../.daw' not in dev_json
          and str(data.resolve()) in override
          and f'WWW_DIR={html.resolve()}' in dot_env
          and stat.S_IMODE((proj / '.env').stat().st_mode) == 0o600,
          (dev_json, override, dot_env))

    # User files and .env are preserved even with --force
    (html / 'index.php').write_text('<?php echo "custom";', encoding='utf-8')
    (html / 'app.php').write_text('<?php echo "app";', encoding='utf-8')
    (data / 'README.txt').write_text('my data\n', encoding='utf-8')
    (proj / '.env').write_text(dot_env + 'XDEBUG_MODE=off\n', encoding='utf-8')
    run('bash', str(proj / 'scripts/install-linux.sh'), '--html-dir', str(html), '--data-dir', str(data), '--no-commands', '--force', env=env)
    check('install-linux.sh --force never overwrites user web files, data files or .env',
          (html / 'index.php').read_text(encoding='utf-8') == '<?php echo "custom";'
          and (html / 'app.php').read_text(encoding='utf-8') == '<?php echo "app";'
          and (data / 'README.txt').read_text(encoding='utf-8') == 'my data\n'
          and 'XDEBUG_MODE=off' in (proj / '.env').read_text(encoding='utf-8'))

    # Default paths resolve via xdg-user-dir DOCUMENTS (<Documentos>/daw/{html,data})
    proj_xdg = base / 'linux-install/daw-dev-xdg'
    home_xdg = base / 'linux-install/home-xdg'
    stub_xdg = base / 'linux-install/stub-xdg'
    copy_repo(proj_xdg)
    stub_xdg.mkdir(parents=True)
    xdg_bin = stub_xdg / 'xdg-user-dir'
    xdg_bin.write_text('#!/usr/bin/env bash\nprintf "%s/Documentos\\n" "$HOME"\n', encoding='utf-8')
    xdg_bin.chmod(0o755)
    env_xdg = dict(os.environ, HOME=str(home_xdg), PATH=f'{stub_xdg}:{os.environ["PATH"]}', DAW_OS='Linux')
    run('bash', str(proj_xdg / 'scripts/install-linux.sh'), '--no-commands', env=env_xdg)
    expected_html = home_xdg / 'Documentos/daw/html'
    expected_data = home_xdg / 'Documentos/daw/data'
    check('install-linux.sh defaults to <xdg-user-dir DOCUMENTS>/daw/{html,data}',
          (expected_html / 'index.php').is_file()
          and (expected_data / 'README.txt').is_file()
          and f'WWW_DIR={expected_html.resolve()}' in (proj_xdg / '.env').read_text(encoding='utf-8')
          and str(expected_data.resolve()) in (proj_xdg / 'compose.override.yaml').read_text(encoding='utf-8'))

    # Fallback when xdg-user-dir returns $HOME (headless/unconfigured) -> $HOME/Documents/daw/{html,data}
    proj_fb = base / 'linux-install/daw-dev-fb'
    home_fb = base / 'linux-install/home-fb'
    stub_fb = base / 'linux-install/stub-fb'
    copy_repo(proj_fb)
    stub_fb.mkdir(parents=True)
    xdg_fb = stub_fb / 'xdg-user-dir'
    xdg_fb.write_text('#!/usr/bin/env bash\nprintf "%s\\n" "$HOME"\n', encoding='utf-8')
    xdg_fb.chmod(0o755)
    env_fb = dict(os.environ, HOME=str(home_fb), PATH=f'{stub_fb}:{os.environ["PATH"]}', DAW_OS='Linux')
    run('bash', str(proj_fb / 'scripts/install-linux.sh'), '--no-commands', env=env_fb)
    check('install-linux.sh falls back to ~/Documents/daw/{html,data} when xdg-user-dir returns $HOME',
          (home_fb / 'Documents/daw/html/index.php').is_file()
          and (home_fb / 'Documents/daw/data/README.txt').is_file()
          and not (home_fb / 'html').exists()
          and not (home_fb / 'daw').exists())

    # macOS (Darwin): omit host USER_UID/USER_GID (501:20) so prebuilt arm64 image works without local builds
    proj_mac = base / 'linux-install/daw-dev-mac'
    home_mac = base / 'linux-install/home-mac'
    copy_repo(proj_mac)
    env_mac = dict(os.environ, HOME=str(home_mac), DAW_OS='Darwin')
    run('bash', str(proj_mac / 'scripts/install-linux.sh'), '--no-commands', env=env_mac)
    mac_env_text = (proj_mac / '.env').read_text(encoding='utf-8')
    check('install-linux.sh omits USER_UID/USER_GID on macOS and uses ~/Documents/daw/{html,data}',
          'USER_UID=' not in mac_env_text and 'USER_GID=' not in mac_env_text
          and f'WWW_DIR={(home_mac / "Documents/daw/html").resolve()}' in mac_env_text,
          mac_env_text)


def test_doc_fallback_and_pinned_aliases(base):
    proj = base / 'doc-proj'
    copy_repo(proj)
    serve_dir = base / 'release-assets'
    serve_dir.mkdir()
    doc_images = {
        'daw-doc-php.tar.gz': 'ghcr.io/miguelfm/daw-doc-php:en',
        'daw-doc-devdocs.tar.gz': 'ghcr.io/miguelfm/daw-doc-devdocs:latest',
        'daw-doc-laravel.tar.gz': 'ghcr.io/miguelfm/daw-doc-laravel:13.x',
    }
    sums = {}
    for filename, tag in doc_images.items():
        sums[filename] = make_image_tarball(serve_dir / filename, [tag])
    (serve_dir / 'SHA256SUMS').write_text(''.join(f'{h}  {name}\n' for name, h in sums.items()), encoding='utf-8')

    hits = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format, *args):
            pass

        def do_GET(self):
            hits.append(self.path)
            if self.path == '/release.json':
                base_url = f'http://127.0.0.1:{self.server.server_address[1]}'
                payload = {
                    'tag_name': 'docs-test',
                    'assets': [
                        {'name': name, 'browser_download_url': f'{base_url}/{name}'}
                        for name in ('SHA256SUMS', *doc_images.keys())
                    ],
                }
                body = json.dumps(payload).encode('utf-8')
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.end_headers()
                self.wfile.write(body)
                return
            target = serve_dir / self.path.lstrip('/')
            if target.is_file():
                self.send_response(200)
                self.end_headers()
                self.wfile.write(target.read_bytes())
                return
            self.send_response(404)
            self.end_headers()

    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    stub_bin = base / 'stub-bin'
    stub_bin.mkdir()
    docker_stub = stub_bin / 'docker'
    docker_stub.write_text(r'''#!/usr/bin/env python3
import json, os, pathlib, sys, tarfile

state = pathlib.Path(os.environ['DAW_STUB_STATE'])
data = json.loads(state.read_text()) if state.exists() else {'images': {}, 'log': []}
args = sys.argv[1:]
data['log'].append(args)

def save():
    state.write_text(json.dumps(data))

if args[:1] == ['compose']:
    if '--images' in args:
        if 'db' in args or 'db-admin' in args:
            for img in os.environ.get('DAW_STUB_DB_IMAGES', 'mariadb:12.3\nphpmyadmin:5.2.3').splitlines():
                if img:
                    print(img)
        else:
            for img in ('ghcr.io/miguelfm/daw-doc-php:en', 'ghcr.io/miguelfm/daw-doc-devdocs:latest', 'ghcr.io/miguelfm/daw-doc-laravel:13.x'):
                print(img)
        save(); sys.exit(0)
    if 'config' in args:
        print('name: daw-dev')
        save(); sys.exit(0)
    if 'port' in args:
        idx = args.index('port')
        svc = args[idx + 1]
        ports = {'doc-php': '127.0.0.1:8080', 'doc-web': '127.0.0.1:5042', 'doc-laravel': '127.0.0.1:8088'}
        print(ports.get(svc, ''))
        save(); sys.exit(0)
    if 'up' in args:
        save(); sys.exit(0)
if args[:2] == ['ps', '-aq'] or args[:2] == ['ps', '-q']:
    save(); sys.exit(0)
if args[:2] == ['image', 'inspect']:
    img = args[-1]
    if img not in data['images']:
        save(); sys.exit(1)
    if '-f' in args:
        for line in data['images'][img].get('env', []):
            print(line)
    save(); sys.exit(0)
if args[:2] == ['image', 'pull']:
    img = args[-1]
    if os.environ.get('DAW_STUB_PULL_OK') == '1':
        data['images'][img] = {'env': []}
        save(); sys.exit(0)
    save(); sys.exit(1)
if args[:2] == ['image', 'load']:
    tar_path = args[args.index('--input') + 1]
    with tarfile.open(tar_path, 'r:*') as tar:
        manifest = json.loads(tar.extractfile('manifest.json').read().decode('utf-8'))
    for entry in manifest:
        for tag in entry.get('RepoTags') or []:
            data['images'][tag] = {'env': []}
    save(); sys.exit(0)
if args[:2] == ['image', 'tag']:
    src, dst = args[2], args[3]
    if src not in data['images']:
        save(); sys.exit(1)
    data['images'][dst] = data['images'][src]
    save(); sys.exit(0)
save(); sys.exit(0)
''', encoding='utf-8')
    docker_stub.chmod(0o755)

    try:
        def run_daw(action, state_file, pull_ok='0', db_images=None):
            env = dict(
                os.environ,
                PATH=f'{stub_bin}:{os.environ["PATH"]}',
                DAW_STUB_STATE=str(state_file),
                DAW_STUB_PULL_OK=pull_ok,
                DAW_DOC_RELEASE_API=f'http://127.0.0.1:{port}/release.json',
            )
            if db_images is not None:
                env['DAW_STUB_DB_IMAGES'] = db_images
            return run('bash', str(proj / 'scripts/daw.sh'), action, env=env, check_rc=False)

        # 1. Missing images + failing pull -> downloads release, verifies SHA256SUMS, loads all 3 images
        st = base / 'st1.json'
        hits.clear()
        r = run_daw('start-doc', st, pull_ok='0')
        loaded = set(json.loads(st.read_text())['images'].keys())
        check('daw-start-doc falls back to GitHub release, verifies SHA256SUMS and loads missing doc images',
              r.returncode == 0 and loaded == set(doc_images.values()) and '/SHA256SUMS' in hits,
              (r.stdout, r.stderr, loaded, hits))

        # 2. Second run with all 3 images already local -> zero HTTP hits and zero pull calls
        hits.clear()
        r = run_daw('start-doc', st, pull_ok='0')
        log = json.loads(st.read_text())['log']
        check('daw-start-doc skips network completely when doc images are already present locally',
              r.returncode == 0 and hits == [],
              (hits, log))

        # 3. Registry pull succeeds -> does not touch GitHub release
        st2 = base / 'st2.json'
        hits.clear()
        r = run_daw('start-doc', st2, pull_ok='1')
        check('daw-start-doc uses registry pull first when available without hitting GitHub release',
              r.returncode == 0 and hits == [] and set(json.loads(st2.read_text())['images'].keys()) == set(doc_images.values()),
              (hits, r.stderr))

        # 4. Tampered archive -> rejected BEFORE docker image load
        st3 = base / 'st3.json'
        orig_bytes = (serve_dir / 'daw-doc-php.tar.gz').read_bytes()
        (serve_dir / 'daw-doc-php.tar.gz').write_bytes(orig_bytes + b'tampered')
        r = run_daw('start-doc', st3, pull_ok='0')
        (serve_dir / 'daw-doc-php.tar.gz').write_bytes(orig_bytes)
        check('daw-start-doc rejects tampered doc archive before docker load',
              r.returncode != 0 and 'SHA256' in r.stderr and not json.loads(st3.read_text())['images'],
              r.stderr)

        # 5. Wrong RepoTags inside valid SHA256 tarball -> rejected BEFORE docker image load
        st4 = base / 'st4.json'
        bad_hash = make_image_tarball(serve_dir / 'daw-doc-php.tar.gz', ['evil/other:latest'])
        sums_bad = dict(sums, **{'daw-doc-php.tar.gz': bad_hash})
        (serve_dir / 'SHA256SUMS').write_text(''.join(f'{h}  {name}\n' for name, h in sums_bad.items()), encoding='utf-8')
        r = run_daw('start-doc', st4, pull_ok='0')
        check('daw-start-doc rejects doc archive with unexpected RepoTags',
              r.returncode != 0 and 'non contén a imaxe esperada' in r.stderr and not json.loads(st4.read_text())['images'],
              r.stderr)

        # 6. Offline pinned image aliasing for MariaDB 12.3 and phpMyAdmin 5.2.3
        st5 = base / 'st5.json'
        st5.write_text(json.dumps({
            'images': {
                'mariadb:lts': {'env': ['MARIADB_VERSION=1:12.3.4+maria~ubu2404']},
                'phpmyadmin:latest': {'env': ['VERSION=5.2.3']},
            },
            'log': [],
        }))
        r = run_daw('remove-old-services', st5)
        imgs5 = json.loads(st5.read_text())['images']
        check('daw.sh aliases matching local mariadb:lts (12.3.x) and phpmyadmin:latest (5.2.3) offline',
              r.returncode == 0 and 'mariadb:12.3' in imgs5 and 'phpmyadmin:5.2.3' in imgs5,
              imgs5)

        st6 = base / 'st6.json'
        st6.write_text(json.dumps({
            'images': {
                'mariadb:lts': {'env': ['MARIADB_VERSION=1:11.8.2+maria~ubu2404']},
                'phpmyadmin:latest': {'env': ['VERSION=5.2.1']},
            },
            'log': [],
        }))
        r = run_daw('remove-old-services', st6)
        imgs6 = json.loads(st6.read_text())['images']
        check('daw.sh does not mis-tag mismatched local mariadb:lts or phpmyadmin:latest versions',
              r.returncode == 0 and 'mariadb:12.3' not in imgs6 and 'phpmyadmin:5.2.3' not in imgs6,
              imgs6)

        # 7. Dynamic version matching (e.g. after a Dependabot bump in compose.yaml)
        st7 = base / 'st7.json'
        st7.write_text(json.dumps({
            'images': {
                'mariadb:lts': {'env': ['MARIADB_VERSION=1:12.4.1+maria~ubu2404']},
                'phpmyadmin:latest': {'env': ['VERSION=5.2.4']},
            },
            'log': [],
        }))
        r = run_daw('remove-old-services', st7, db_images='mariadb:12.4\nphpmyadmin:5.2.4')
        imgs7 = json.loads(st7.read_text())['images']
        check('daw.sh dynamically aliases updated pinned versions from compose.yaml',
              r.returncode == 0 and 'mariadb:12.4' in imgs7 and 'phpmyadmin:5.2.4' in imgs7,
              imgs7)
    finally:
        server.shutdown()
        server.server_close()


def test_helpers_and_keepalive(base):
    env_file = base / 'sample.env'
    env_file.write_text(
        '# comment\n'
        'export WWW_DIR="/home/demo/html"\n'
        'ANGULAR_SSH_PORT=127.0.0.1:2222 # inline comment\n'
        "ANGULAR_SSH_PORT='127.0.0.1:2299'\n",
        encoding='utf-8',
    )
    www = run('python3', str(repo / 'scripts/daw_helpers.py'), 'read-env', str(env_file), 'WWW_DIR').stdout.strip()
    port = run('python3', str(repo / 'scripts/daw_helpers.py'), 'read-env', str(env_file), 'ANGULAR_SSH_PORT').stdout.strip()
    missing = run('python3', str(repo / 'scripts/daw_helpers.py'), 'read-env', str(env_file), 'NO_SUCH', 'fallback').stdout.strip()
    check('daw_helpers.py read-env handles export, quotes, inline comments, last-wins and defaults',
          www == '/home/demo/html' and port == '127.0.0.1:2299' and missing == 'fallback',
          (www, port, missing))

    cases = {
        'NOTE="with note"  # why': 'with note',
        "HASH='a # b'": 'a # b',
        'QUOTE="it\'s"': "it's",
        'EMPTY=': '',
        'BARE=a#b': 'a#b',
    }
    env_file.write_text('\n'.join(cases) + '\n', encoding='utf-8')
    got = {line: run('python3', str(repo / 'scripts/daw_helpers.py'), 'read-env', str(env_file),
                     line.split('=', 1)[0], 'default').stdout.rstrip('\n') for line in cases}
    check('daw_helpers.py read-env reads comments after quotes and # inside them like Compose',
          got == cases, got)

    keep = (repo / 'scripts/keep-alive.sh').read_text(encoding='utf-8')
    check('keep-alive.sh uses per-user/project lock and checks profiled containers',
          '/tmp/daw-dev-keep-alive.lock' not in keep
          and 'XDG_RUNTIME_DIR' in keep
          and '--profile frontend --profile doc' in keep)

    # Portable migrar-env (no GNU sed -i): updates legacy password and removes legacy image var
    mig_proj = base / 'migrar-env-proj'
    copy_repo(mig_proj)
    mig_env = mig_proj / '.env'
    mig_env.write_text('DB_PASSWORD=abc123.\nDB_ROOT_PASSWORD=abc123.\nDAW_DEV_IMAGE=ghcr.io/miguelfm/dwcs-php\nKEEP=1\n', encoding='utf-8')
    mig_env.chmod(0o600)
    run('bash', str(mig_proj / 'scripts/daw.sh'), 'migrar-env')
    migrated = mig_env.read_text(encoding='utf-8')
    backups = list(mig_proj.glob('.env.daw-backup-*'))
    check('daw.sh migrar-env updates legacy password and removes DAW_DEV_IMAGE portably',
          'DB_PASSWORD=abc123..' in migrated and 'DB_ROOT_PASSWORD=abc123..' in migrated
          and 'DAW_DEV_IMAGE=' not in migrated and 'KEEP=1' in migrated
          and len(backups) == 1,
          (migrated, backups))

    vs_settings = (repo / '.vscode/settings.json').read_text(encoding='utf-8')
    check('.vscode/settings.json defines terminal profile for macOS (osx) alongside Windows and Linux',
          'terminal.integrated.profiles.osx' in vs_settings
          and 'terminal.integrated.defaultProfile.osx' in vs_settings)


# docker compose writes the container list line by line. A reader that closes the pipe after the
# first line (grep -q) makes it fail, and with pipefail so does the whole pipeline.
SLOW_LINES = '''
def slow(lines):
    for line in lines:
        try:
            print(line, flush=True)
        except BrokenPipeError:
            os._exit(1)
        time.sleep(0.05)
'''


def test_keep_alive(base):
    """The session that keeps WSL open ends only when there are really no containers left."""
    if not shutil.which('flock'):
        print('SKIP keep-alive.sh: no flock (it only runs in WSL)')
        return
    proj = base / 'keep-proj'
    copy_repo(proj)
    plan = base / 'plan'
    write_stub(base / 'bin/docker', 'import os, sys, time\n' + SLOW_LINES + '''
path = os.environ['DAW_STUB_PLAN']
steps = open(path).read().split()
step = steps.pop(0) if steps else 'extra'
open(path, 'w').write(' '.join(steps))
open(path + '.log', 'a').write(step + '\\n')
if step == 'up':
    slow(['1111', '2222'])
elif step == 'fail':
    sys.exit('Cannot connect to the Docker daemon')
''')
    env = dict(os.environ, PATH=f'{base / "bin"}:{os.environ["PATH"]}', XDG_RUNTIME_DIR=str(base),
               DAW_STUB_PLAN=str(plan), DAW_KEEP_ALIVE_INTERVAL='0.02')
    steps = 'up up fail up empty empty up empty fail empty'.split()
    plan.write_text(' '.join(steps), encoding='utf-8')
    run('bash', str(proj / 'scripts/keep-alive.sh'), env=env)
    seen = (base / 'plan.log').read_text(encoding='utf-8').split()
    check('keep-alive.sh survives slow, failed and isolated empty readings, and ends after three in a row',
          seen == steps, seen)

    plan.write_text('up ' * 100, encoding='utf-8')
    first = subprocess.Popen(['bash', str(proj / 'scripts/keep-alive.sh')], env=env)
    try:
        deadline = time.monotonic() + 10
        while len((base / 'plan.log').read_text(encoding='utf-8').split()) == len(steps) and time.monotonic() < deadline:
            time.sleep(0.02)
        second = subprocess.run(['bash', str(proj / 'scripts/keep-alive.sh')], env=env, timeout=10)
        check('keep-alive.sh keeps a single session per project',
              second.returncode == 0 and first.poll() is None, (second.returncode, first.poll()))
    finally:
        first.kill()
        first.wait()


def test_container_state(base):
    """container-state says when Dev Containers must not reuse the container of a service."""
    project = base / 'proj'
    project.mkdir()
    bin_dir = base / 'bin'
    write_stub(bin_dir / 'docker', '''import json, os, sys
args = sys.argv[1:]
state = json.loads(os.environ['DAW_STATE'])
service = os.environ['DAW_SERVICE']
if args[0] == 'compose' and 'ps' in args:
    print('oneoff abc' if args[-1] == service and state else '')
elif args[0] == 'compose':
    print(json.dumps({'services': {service: {'image': 'daw-base'}}}))
elif args[0] == 'inspect':
    labels = {'devcontainer.local_folder': '/x'} if state['dev'] else {}
    oneoff = {'Id': 'ffffff0123456789', 'Config': {'Labels': {'com.docker.compose.oneoff': 'True'}}}
    print(json.dumps([oneoff, {'Id': 'abcdef0123456789', 'Created': '2026-12-24T08:00:00.000000000Z', 'Image': 'sha256:used', 'Mounts': [],
                       'State': {'Running': state['running'], 'StartedAt': '2026-12-24T08:00:01.000000000Z'}, 'Config': {'Labels': labels}}]))
else:
    layers = {'daw-base': state['base'], 'sha256:used': state['used']}[args[-1]]
    if layers is None:
        sys.exit('Error response from daemon: No such image')
    print(json.dumps([{'RootFS': {'Layers': layers}}]))
''')
    current = {'dev': True, 'running': False, 'base': ['a'], 'used': ['a', 'uid']}
    cases = (
        ('no container', None, '- none - -'),
        ('a Compose container', dict(current, dev=False, running=True), 'abcdef012345 compose running -'),
        ('a current Dev Container', current, 'abcdef012345 devcontainer stopped -'),
        ('a newer base image', dict(current, base=['b']), 'abcdef012345 devcontainer stopped hai unha imaxe nova daw-base'),
        ('an image that was removed', dict(current, used=None), 'abcdef012345 devcontainer stopped a súa imaxe xa non está no equipo'),
        ('a base image not downloaded yet', dict(current, base=None), 'abcdef012345 devcontainer stopped -'),
    )
    for service in ('backend', 'frontend', 'pfc'):
        for name, state, expected in cases:
            env = dict(os.environ, PATH=f'{bin_dir}:{os.environ["PATH"]}', DAW_STATE=json.dumps(state), DAW_SERVICE=service)
            r = run('python3', str(repo / 'scripts/daw_helpers.py'), 'container-state', service, str(project), env=env)
            check(f'container-state {service}: {name}', r.stdout.strip() == expected, (r.stdout, r.stderr))


def test_restart_backend(base):
    """restart-backend recreates a running backend even if docker compose writes the list slowly."""
    proj = base / 'restart-proj'
    copy_repo(proj)
    log = base / 'docker.log'
    write_stub(base / 'bin/docker', 'import os, sys, time\n' + SLOW_LINES + '''
args = sys.argv[1:]
open(os.environ['DAW_STUB_LOG'], 'a').write(' '.join(args) + '\\n')
if 'ps' in args and '--services' in args:
    slow(os.environ['DAW_STUB_RUNNING'].split())
elif args[:2] == ['image', 'inspect']:
    sys.exit(1)
''')
    for running, expected in (('backend db db-admin', 'restarted'), ('db', '')):
        log.unlink(missing_ok=True)
        env = dict(os.environ, PATH=f'{base / "bin"}:{os.environ["PATH"]}', DAW_STUB_LOG=str(log), DAW_STUB_RUNNING=running)
        r = run('bash', str(proj / 'scripts/daw.sh'), 'restart-backend', env=env)
        recreated = '--force-recreate' in log.read_text(encoding='utf-8')
        check(f'daw.sh restart-backend with {running} running {"recreates it" if expected else "does nothing"}',
              r.stdout.strip() == expected and recreated == bool(expected), (r.stdout, r.stderr, log.read_text(encoding='utf-8')))


def test_compose_and_dockerfile(base):
    dockerfile = (repo / 'Dockerfile').read_text(encoding='utf-8')
    dockerfiles = {rel: (repo / rel).read_text(encoding='utf-8') for rel in ('Dockerfile', 'docker/angular/Dockerfile')}
    dependabot = (repo / '.github/dependabot.yml').read_text(encoding='utf-8')
    node_versions = {}
    for rel, text in dockerfiles.items():
        stages = re.findall(r'^FROM (\S+)(?: AS (\S+))?', text, re.M)
        names = {name for _, name in stages if name}
        copied = set(re.findall(r'^COPY --from=(\S+)', text, re.M))
        check(f'{rel} declares every image in a FROM line, the only ones Dependabot updates',
              copied <= names, (copied, names))
        check(f'{rel} pins every image to a version',
              all(re.search(r':(\d+(\.\d+)+|\$\{PHP_VERSION\})', image) for image, _ in stages), stages)
        directory = '/' + str(pathlib.PurePosixPath(rel).parent).strip('.')
        check(f'dependabot.yml watches the directory of {rel}', f'- "{directory}"' in dependabot, directory)
        node_versions[rel] = {image for image, _ in stages if image.startswith('node:')}
    check('both Dockerfiles use the same Node.js image',
          len(set(map(frozenset, node_versions.values()))) == 1 and all(len(v) == 1 for v in node_versions.values()),
          node_versions)
    check('Dockerfile includes Node.js, pcntl, sqlite3 and SHA256-verified Hurl for Laravel/API units',
          '/usr/local/bin/node' in dockerfile
          and 'pcntl' in dockerfile
          and 'sqlite3' in dockerfile
          and re.search(r'^ARG HURL_VERSION=\d+\.\d+\.\d+$', dockerfile, re.M)
          and 'sha256sum -c -' in dockerfile)
    # daw-code-pfc runs both sides in the PHP image; daw.sh knows by this variable that it has the CLI.
    cli = {rel: re.findall(r'^ARG ANGULAR_CLI_VERSION=(\d+\.\d+\.\d+)$', text, re.M) for rel, text in dockerfiles.items()}
    check('both Dockerfiles pin the same Angular CLI version',
          len(cli['Dockerfile']) == 1 and cli['Dockerfile'] == cli['docker/angular/Dockerfile']
          and all(re.search(r'^ENV NG_CLI_ANALYTICS=false NG_FORCE_AUTOCOMPLETE=false$', text, re.M)
                  and 'ng completion script >> /etc/bash.bashrc' in text for text in dockerfiles.values()), cli)
    check('the sample database script works with any DB_NAME',
          not re.search(r'^\s*(USE|CREATE DATABASE)\b',
                        (repo / 'docker/mariadb/init/01-exemplo.sql').read_text(encoding='utf-8'), re.M | re.I))
    check('.gitignore ignores root /compose.override.yaml without ignoring classroom overlay',
          run('git', '-C', str(repo), 'check-ignore', 'compose.override.yaml', check_rc=False).returncode == 0
          and run('git', '-C', str(repo), 'check-ignore', 'windows/classroom/overlay/compose.override.yaml', check_rc=False).returncode != 0)
    if shutil.which('docker') and run('docker', 'compose', 'version', check_rc=False).returncode == 0:
        # A copy, without the developer's .env: only compose.yaml and .env.example count.
        proj = base / 'compose-proj'
        copy_repo(proj)

        def compose_config():
            return json.loads(run('docker', 'compose', '-f', str(proj / 'compose.yaml'), '--profile', 'frontend',
                                  '--profile', 'doc', 'config', '--format', 'json', env=clean_env()).stdout)['services']

        svcs = compose_config()
        shutil.copy2(proj / '.env.example', proj / '.env')
        with_example = compose_config()
        for label, services in (('compose.yaml', svcs), ('.env.example', with_example)):
            published = {f'{name}:{p["published"]}': p.get('host_ip') for name, s in services.items() for p in s.get('ports', [])}
            check(f'{label} publishes every port only on 127.0.0.1',
                  published and set(published.values()) == {'127.0.0.1'}, published)
        check('.env.example does not freeze the MariaDB and phpMyAdmin versions of compose.yaml',
              not re.search(r'^(MARIADB_VERSION|PMA_VERSION)=', (repo / '.env.example').read_text(encoding='utf-8'), re.M))
        # Docker creates a directory in place of a missing bind source. These are created by the scripts.
        generated = {'www', 'angular', 'docker/angular/ssh-key.pub'}
        sources = {os.path.relpath(v['source'], proj.resolve()) for s in svcs.values()
                   for v in s.get('volumes', []) if v['type'] == 'bind'}
        missing = {s for s in sources - generated if not (proj / s).exists()}
        check('compose.yaml mounts only files that the repository has', not missing, missing)
        for name in ('backend', 'db', 'db-admin', 'frontend'):
            check(f'compose.yaml defines healthcheck on {name}', bool(svcs[name].get('healthcheck')), svcs[name])
        check('compose.yaml pins mariadb and phpmyadmin versions',
              re.fullmatch(r'mariadb:\d+\.\d+(\.\d+)?', svcs['db']['image'])
              and re.fullmatch(r'phpmyadmin:\d+\.\d+\.\d+', svcs['db-admin']['image']),
              (svcs['db']['image'], svcs['db-admin']['image']))
        check('compose.yaml and .env.example default DB_USER to ad and healthcheck provisions it',
              svcs['backend']['environment'].get('DB_USER') == 'ad'
              and svcs['db']['environment'].get('MARIADB_USER') == 'ad'
              and 'DB_USER=ad' in (repo / '.env.example').read_text(encoding='utf-8')
              and 'CREATE USER IF NOT EXISTS' in (repo / 'docker/mariadb/healthcheck.sh').read_text(encoding='utf-8'),
              (svcs['backend']['environment'], svcs['db']['environment']))
        check('artisan serve and composer run dev listen where Docker publishes the port',
              svcs['backend']['environment'].get('SERVER_HOST') == '0.0.0.0', svcs['backend']['environment'])

        def pfc_config(directory, *files):
            args = [a for f in files for a in ('-f', str(f))]
            services = json.loads(run('docker', 'compose', '--project-directory', str(directory), *args, '--profile', 'pfc',
                                      'config', '--format', 'json', env=clean_env()).stdout)['services']
            return services['pfc'], {name: {v['target']: v['source'] for v in services[name]['volumes']} for name in ('pfc', 'backend')}

        layouts = {'repository': (proj, proj / 'compose.yaml'),
                   'classroom': (base / 'aula/.daw', proj / 'compose.yaml', proj / 'windows/classroom/overlay/compose.override.yaml')}
        for layout, files in layouts.items():
            pfc, mounts = pfc_config(*files)
            check(f'{layout}: the PFC container has the web root and the PHP image, and publishes no port',
                  mounts['pfc']['/home/ad/html'] == mounts['backend']['/var/www/html'] and not pfc.get('ports')
                  and pfc['image'] == svcs['backend']['image'] and mounts['pfc'].get('/home/ad') == 'pfc_home', (pfc, mounts))
        check('classroom: the PFC container shares the PHP extensions installed from the package',
              mounts['pfc'].get('/home/ad/.vscode-server/extensions') == mounts['backend'].get('/home/ad/.vscode-server/extensions')
              and mounts['pfc'].get('/home/ad/.vscode-server/extensions'), mounts)
        backend_targets = {p.get('target') for p in svcs['backend'].get('ports', [])}
        check('compose.yaml exposes Laravel (8000) and Vite (5173) dev ports on backend',
              {80, 8000, 5173}.issubset(backend_targets), backend_targets)
        backend_mounts = {v.get('target') for v in svcs['backend'].get('volumes', [])}
        backend_env = svcs['backend'].get('environment', {})
        check('compose.yaml mounts daw-laravel-new and exposes configurable Laravel profile defaults',
              '/usr/local/bin/daw-laravel-new' in backend_mounts
              and backend_env.get('DAW_LARAVEL_CSS') == 'pico'
              and backend_env.get('DAW_LARAVEL_DB') == 'sqlite'
              and 'http://localhost:4200' in backend_env.get('DAW_LARAVEL_CORS_ORIGINS', ''),
              (backend_mounts, backend_env))


def test_laravel_new(base):
    script = repo / 'scripts/laravel-new.sh'
    assets_dir = base / 'laravel-assets'
    assets_dir.mkdir()
    pico_bytes = b'/* pico test css */\nbody{margin:0}\n'
    bs_bytes = b'/* bootstrap test css */\n.container{width:100%}\n'
    (assets_dir / 'pico.min.css').write_bytes(pico_bytes)
    (assets_dir / 'bootstrap.min.css').write_bytes(bs_bytes)
    pico_sha = hashlib.sha256(pico_bytes).hexdigest()
    bs_sha = hashlib.sha256(bs_bytes).hexdigest()

    hits = []

    class AssetHandler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format, *args):
            pass

        def do_GET(self):
            hits.append(self.path)
            target = assets_dir / self.path.lstrip('/')
            if target.is_file():
                self.send_response(200)
                self.end_headers()
                self.wfile.write(target.read_bytes())
                return
            self.send_response(404)
            self.end_headers()

    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), AssetHandler)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()

    stub_bin = base / 'laravel-stub-bin'
    stub_bin.mkdir()
    log_file = base / 'laravel-stub.log'

    (stub_bin / 'composer').write_text(r'''#!/usr/bin/env python3
import json, os, pathlib, sys

with open(os.environ['DAW_STUB_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(['composer'] + sys.argv[1:]) + '\n')

args = sys.argv[1:]
idx = args.index('laravel/laravel')
target = pathlib.Path(args[idx + 1])
target.mkdir(parents=True, exist_ok=True)
if os.environ.get('DAW_STUB_COMPOSER_FAIL'):
    sys.exit('curl error 28: timeout')
(target / 'public').mkdir(exist_ok=True)
(target / 'config').mkdir(exist_ok=True)
(target / 'routes').mkdir(exist_ok=True)
(target / 'resources/views').mkdir(parents=True, exist_ok=True)
(target / 'app/Providers').mkdir(parents=True, exist_ok=True)
(target / 'app/Models').mkdir(parents=True, exist_ok=True)
(target / 'app/Models/User.php').write_text(os.environ.get('DAW_STUB_USER') or
    "<?php\n\nnamespace App\\Models;\n\n"
    "use Illuminate\\Foundation\\Auth\\User as Authenticatable;\nuse Illuminate\\Notifications\\Notifiable;\n\n"
    "class User extends Authenticatable\n{\n    /** @use HasFactory<UserFactory> */\n    use HasFactory, Notifiable;\n}\n",
    encoding='utf-8',
)

env_text = (
    'APP_NAME=Laravel\n'
    'APP_ENV=local\n'
    'DB_CONNECTION=sqlite\n'
    '# DB_HOST=127.0.0.1\n'
    '# DB_PORT=3306\n'
    '# DB_DATABASE=laravel\n'
    '# DB_USERNAME=root\n'
    '# DB_PASSWORD=\n'
)
(target / '.env').write_text(env_text, encoding='utf-8')
(target / '.env.example').write_text(env_text, encoding='utf-8')
(target / 'vite.config.js').write_text(os.environ.get('DAW_STUB_VITE') or
    "import { defineConfig } from 'vite';\n"
    "export default defineConfig({\n"
    "    plugins: [],\n"
    "    server: {\n"
    "        watch: {\n"
    "            ignored: ['**/storage/framework/views/**'],\n"
    "        },\n"
    "    },\n"
    "});\n",
    encoding='utf-8',
)
(target / 'app/Providers/AppServiceProvider.php').write_text(
    "<?php\n\nnamespace App\\Providers;\n\nuse Illuminate\\Support\\ServiceProvider;\n\n"
    "class AppServiceProvider extends ServiceProvider\n{\n"
    "    public function register(): void\n    {\n        //\n    }\n\n"
    "    public function boot(): void\n    {\n        //\n    }\n}\n",
    encoding='utf-8',
)
(target / 'resources/views/welcome.blade.php').write_text('<h1>Default</h1>\n', encoding='utf-8')
''', encoding='utf-8')
    (stub_bin / 'composer').chmod(0o755)

    (stub_bin / 'php').write_text(r'''#!/usr/bin/env python3
import json, os, pathlib, sys

with open(os.environ['DAW_STUB_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(['php'] + sys.argv[1:]) + '\n')

args = sys.argv[1:]
if len(args) >= 2 and args[0] == 'artisan':
    if args[1] == os.environ.get('DAW_STUB_ARTISAN_FAIL'):
        sys.exit('artisan: stub failure')
    if args[1] == 'install:api':
        pathlib.Path('routes/api.php').write_text("<?php\n", encoding='utf-8')
    elif args[1] == 'config:publish' and 'cors' in args:
        pathlib.Path('config/cors.php').write_text(
            "<?php\nreturn [\n    'paths' => ['api/*'],\n    'allowed_origins' => ['*'],\n];\n",
            encoding='utf-8',
        )
''', encoding='utf-8')
    (stub_bin / 'php').chmod(0o755)

    (stub_bin / 'npm').write_text(r'''#!/usr/bin/env python3
import json, os, sys
with open(os.environ['DAW_STUB_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(['npm'] + sys.argv[1:]) + '\n')
sys.exit(int(os.environ.get('DAW_STUB_NPM_RC', '0')))
''', encoding='utf-8')
    (stub_bin / 'npm').chmod(0o755)

    (stub_bin / 'mariadb').write_text(r'''#!/usr/bin/env python3
import json, os, sys
with open(os.environ['DAW_STUB_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(['mariadb'] + sys.argv[1:]) + '\n')
''', encoding='utf-8')
    (stub_bin / 'mariadb').chmod(0o755)

    cache_dir = base / 'laravel-cache'
    work = base / 'laravel-work'
    work.mkdir()

    def make_env(**extra):
        env = dict(
            os.environ,
            PATH=f'{stub_bin}:{os.environ["PATH"]}',
            DAW_STUB_LOG=str(log_file),
            DAW_ASSETS_CACHE=str(cache_dir),
            DAW_PICO_CSS_URL=f'http://127.0.0.1:{port}/pico.min.css',
            DAW_PICO_CSS_SHA256=pico_sha,
            DAW_BOOTSTRAP_CSS_URL=f'http://127.0.0.1:{port}/bootstrap.min.css',
            DAW_BOOTSTRAP_CSS_SHA256=bs_sha,
        )
        env.update(extra)
        return env

    def read_calls():
        if not log_file.exists():
            return []
        return [json.loads(line) for line in log_file.read_text(encoding='utf-8').splitlines() if line]

    try:
        # 1. Help & argument validation (direct, daw laravel-new, and daw-laravel-new symlink)
        h1 = run('bash', str(script), '--help', env=make_env())
        h2 = run('bash', str(repo / 'scripts/daw.sh'), 'laravel-new', '--help', env=make_env())
        link_bin = base / 'laravel-link-bin'
        link_bin.mkdir()
        link = link_bin / 'daw-laravel-new'
        link.symlink_to(repo / 'scripts/daw.sh')
        h3 = run(str(link), '--help', env=make_env())
        no_arg = run(str(link), env=make_env(), check_rc=False)
        check('laravel-new.sh --help works directly, via daw laravel-new and via daw-laravel-new symlink',
              'daw-laravel-new' in h1.stdout and '--css' in h1.stdout
              and '--api' in h2.stdout and '--api' in h3.stdout
              and no_arg.returncode == 2 and 'daw-laravel-new' in no_arg.stderr,
              (h1.stdout, h2.stdout, h3.stdout, no_arg.returncode, no_arg.stderr))

        bad_css = run('bash', str(script), 'app', '--css', 'bulma', cwd=work, env=make_env(), check_rc=False)
        bad_db = run('bash', str(script), 'app', '--db', 'oracle', cwd=work, env=make_env(), check_rc=False)
        bad_name = run('bash', str(script), 'app', '--db', 'mariadb', '--db-name', 'a;DROP', cwd=work, env=make_env(), check_rc=False)
        check('laravel-new.sh validates --css, --db and --db-name before running composer',
              bad_css.returncode != 0 and bad_db.returncode != 0 and bad_name.returncode != 0
              and read_calls() == [],
              (bad_css.stderr, bad_db.stderr, bad_name.stderr, read_calls()))

        # 2. Default profile (pico + sqlite): downloads verified CSS, creates Blade components, skips npm
        hits.clear(); log_file.unlink(missing_ok=True)
        run('bash', str(script), 'U6/tenda', cwd=work, env=make_env())
        tenda = work / 'U6/tenda'
        calls = read_calls()
        layout = (tenda / 'resources/views/components/layout.blade.php').read_text(encoding='utf-8')
        welcome = (tenda / 'resources/views/welcome.blade.php').read_text(encoding='utf-8')
        dotenv = (tenda / '.env').read_text(encoding='utf-8')
        check('laravel-new.sh default pico profile downloads verified CSS, writes Blade components and skips npm',
              (tenda / 'public/css/pico.min.css').read_bytes() == pico_bytes
              and (tenda / 'public/css/app.css').is_file()
              and (tenda / 'public/js/app.js').is_file()
              and 'pico.min.css' in layout and 'csrf-token' in layout
              and (tenda / 'resources/views/components/alerta.blade.php').is_file()
              and '<x-layout' in welcome and '<td>pico</td>' in welcome
              and 'APP_NAME="tenda"' in dotenv
              and hits == ['/pico.min.css']
              and not any(c[0] == 'npm' for c in calls),
              (hits, calls, dotenv))
        # Apache serves public/ as www-data: the CSS must be world-readable, not 600 from mktemp
        pico_mode = stat.S_IMODE((tenda / 'public/css/pico.min.css').stat().st_mode)
        check('laravel-new.sh leaves the downloaded CSS readable by Apache (644)',
              pico_mode == 0o644, oct(pico_mode))

        # 3. Second pico project reuses verified local cache with zero HTTP downloads
        hits.clear()
        run('bash', str(script), 'U6/tenda2', cwd=work, env=make_env())
        check('laravel-new.sh reuses verified cached CSS without hitting network again',
              hits == [] and (work / 'U6/tenda2/public/css/pico.min.css').read_bytes() == pico_bytes,
              hits)
        cached_mode = stat.S_IMODE((work / 'U6/tenda2/public/css/pico.min.css').stat().st_mode)
        check('laravel-new.sh leaves the cached CSS copy readable by Apache (644)',
              cached_mode == 0o644, oct(cached_mode))

        # 4. Existing target directory is rejected cleanly
        dup = run('bash', str(script), 'U6/tenda', cwd=work, env=make_env(), check_rc=False)
        check('laravel-new.sh refuses to overwrite an existing directory',
              dup.returncode != 0 and 'xa existe' in dup.stderr, dup.stderr)

        # 5. Tampered SHA-256 is rejected before copying or caching
        tamper_cache = base / 'tamper-cache'
        bad_sha = run('bash', str(script), 'U6/tamper', cwd=work,
                      env=make_env(DAW_ASSETS_CACHE=str(tamper_cache), DAW_PICO_CSS_SHA256='0' * 64),
                      check_rc=False)
        check('laravel-new.sh rejects CSS download with mismatched SHA256',
              bad_sha.returncode != 0 and 'SHA256' in bad_sha.stderr
              and not (work / 'U6/tamper').exists(),
              bad_sha.stderr)

        # 6. Bootstrap profile downloads verified CSS and enables Paginator::useBootstrapFive()
        hits.clear(); log_file.unlink(missing_ok=True)
        run('bash', str(script), 'U6/bs-app', '--css', 'bootstrap', cwd=work, env=make_env())
        bs_app = work / 'U6/bs-app'
        provider = (bs_app / 'app/Providers/AppServiceProvider.php').read_text(encoding='utf-8')
        alerta = (bs_app / 'resources/views/components/alerta.blade.php').read_text(encoding='utf-8')
        check('laravel-new.sh --css bootstrap configures Bootstrap 5 CSS and Paginator::useBootstrapFive()',
              (bs_app / 'public/css/bootstrap.min.css').read_bytes() == bs_bytes
              and 'use Illuminate\\Pagination\\Paginator;' in provider
              and 'Paginator::useBootstrapFive();' in provider
              and 'alert alert-success' in alerta
              and not any(c[0] == 'npm' for c in read_calls()),
              (provider, alerta))

        # 7. Tailwind profile patches vite.config.js for Docker and runs npm install + build
        log_file.unlink(missing_ok=True)
        run('bash', str(script), 'U6/tw-app', '--css', 'tailwind', cwd=work, env=make_env())
        tw_app = work / 'U6/tw-app'
        vite = (tw_app / 'vite.config.js').read_text(encoding='utf-8')
        tw_layout = (tw_app / 'resources/views/components/layout.blade.php').read_text(encoding='utf-8')
        tw_calls = read_calls()
        check('laravel-new.sh --css tailwind patches vite.config.js for Docker and runs npm install/build',
              vite.count('server:') == 1 and "host: '0.0.0.0'" in vite and "hmr: { host: 'localhost' }" in vite
              and "@vite(['resources/css/app.css', 'resources/js/app.js'])" in tw_layout
              and any(c[:2] == ['npm', 'install'] for c in tw_calls)
              and any(c[:3] == ['npm', 'run', 'build'] for c in tw_calls),
              (vite, tw_calls))

        # 8. --css none + --db mariadb + --api + env defaults (DAW_LARAVEL_VERSION)
        hits.clear(); log_file.unlink(missing_ok=True)
        run('bash', str(script), 'U7/api-app', '--db', 'mariadb', '--db-name', 'tenda_db', '--api',
            cwd=work, env=make_env(DAW_LARAVEL_CSS='none', DAW_LARAVEL_VERSION='^14.0'))
        api_app = work / 'U7/api-app'
        api_env = (api_app / '.env').read_text(encoding='utf-8')
        cors = (api_app / 'config/cors.php').read_text(encoding='utf-8')
        api_calls = read_calls()
        check('laravel-new.sh supports env defaults, --db mariadb and --api with Angular CORS',
              hits == []
              and (api_app / 'public/css/app.css').is_file()
              and not (api_app / 'public/css/pico.min.css').exists()
              and 'DB_CONNECTION=mariadb' in api_env
              and 'DB_HOST=db' in api_env
              and 'DB_DATABASE=tenda_db' in api_env
              and 'DB_USERNAME=ad' in api_env
              and 'CORS_ALLOWED_ORIGINS=http://localhost:4200,http://127.0.0.1:4200' in api_env
              and 'CORS_ALLOWED_ORIGINS' in cors
              and any(c[0] == 'composer' and '^14.0' in c for c in api_calls)
              and any(c[:3] == ['php', 'artisan', 'install:api'] for c in api_calls)
              and any(c[:3] == ['php', 'artisan', 'config:publish'] for c in api_calls)
              and any(c[:3] == ['php', 'artisan', 'migrate'] for c in api_calls),
              (api_env, cors, api_calls))

        user = (api_app / 'app/Models/User.php').read_text(encoding='utf-8')
        plain = (tenda / 'app/Models/User.php').read_text(encoding='utf-8')
        check('laravel-new.sh --api lets User create access tokens, and only --api changes it',
              'use Illuminate\\Notifications\\Notifiable;\nuse Laravel\\Sanctum\\HasApiTokens;\n' in user
              and '    use HasApiTokens, HasFactory, Notifiable;\n' in user and 'HasApiTokens' not in plain, (user, plain))
        api_example = (api_app / '.env.example').read_text(encoding='utf-8')
        check('laravel-new.sh writes the MariaDB settings in .env.example too, without the password',
              'DB_DATABASE=tenda_db\n' in api_example and 'DB_CONNECTION=mariadb\n' in api_example
              and re.search(r'^DB_PASSWORD=$', api_example, re.M) and re.search(r'^DB_PASSWORD=.', api_env, re.M), api_example)
        log_file.unlink(missing_ok=True)
        run('bash', str(script), 'U7/later', '--db', 'mariadb', '--api', '--no-migrate', cwd=work, env=make_env())
        run('bash', str(script), 'U7/later-sqlite', '--api', '--no-migrate', cwd=work, env=make_env())
        check('laravel-new.sh --no-migrate leaves the database alone',
              not any('migrate' in c or c[0] == 'mariadb' for c in read_calls())
              and 'DB_CONNECTION=mariadb' in (work / 'U7/later/.env').read_text(encoding='utf-8'), read_calls())

        # 9. In the classroom Apache runs PHP as www-data: no file may keep the 600 of mktemp
        unreadable = {str(p.relative_to(work)) for app in (tenda, bs_app, tw_app, api_app) for p in app.rglob('*')
                      if p.is_file() and not p.stat().st_mode & stat.S_IROTH}
        check('laravel-new.sh leaves every generated file readable by Apache', not unreadable, unreadable)

        # 10. A failure halfway leaves nothing behind, so the same command can be repeated
        for step, extra in (('composer', {'DAW_STUB_COMPOSER_FAIL': '1'}), ('install:api', {'DAW_STUB_ARTISAN_FAIL': 'install:api'})):
            failed = run('bash', str(script), 'U7/retry', '--api', cwd=work, env=make_env(**extra), check_rc=False)
            check(f'laravel-new.sh removes the incomplete project when {step} fails',
                  failed.returncode != 0 and not (work / 'U7/retry').exists() and 'incompleto' in failed.stderr, failed.stderr)
        run('bash', str(script), 'U7/retry', '--api', cwd=work, env=make_env())
        check('laravel-new.sh can be repeated after a failure', (work / 'U7/retry/routes/api.php').is_file())

        # 11. Migrations and npm can be repeated inside the project: it is kept, with a warning
        soft = run('bash', str(script), 'U7/soft', '--api', cwd=work, env=make_env(DAW_STUB_ARTISAN_FAIL='migrate'))
        npm = run('bash', str(script), 'U7/npm', '--css', 'tailwind', cwd=work, env=make_env(DAW_STUB_NPM_RC='1'))
        check('laravel-new.sh keeps the project and says what to repeat when migrations or npm fail',
              'php artisan migrate' in soft.stderr and (work / 'U7/soft/.env').is_file()
              and 'npm install' in npm.stderr and (work / 'U7/npm/.env').is_file(),
              (soft.stderr, npm.stderr))

        # 12. A template that Laravel changed: the patch does not apply, and the student is told
        odd = run('bash', str(script), 'U7/odd', '--css', 'tailwind', cwd=work,
                  env=make_env(DAW_STUB_VITE='export default defineConfig(() => ({\n    plugins: [],\n}));\n'))
        check('laravel-new.sh warns when it cannot patch vite.config.js',
              'vite.config.js' in odd.stderr and "host: '0.0.0.0'" in odd.stderr, odd.stderr)
        model = "<?php\nuse Illuminate\\Notifications\\Notifiable;\nclass User\n{\n    use Notifiable, HasFactory;\n}\n"
        odd_user = run('bash', str(script), 'U7/odd-user', '--api', cwd=work, env=make_env(DAW_STUB_USER=model))
        check('laravel-new.sh warns when it cannot add HasApiTokens and leaves the model as it was',
              'Laravel\\Sanctum\\HasApiTokens' in odd_user.stderr
              and (work / 'U7/odd-user/app/Models/User.php').read_text(encoding='utf-8') == model, odd_user.stderr)

        # 13. .env values are literal: backslashes, spaces, #, $ and quotes
        password = 'a\\tb #1$x"'
        run('bash', str(script), 'U7/secret', '--db', 'mariadb', cwd=work, env=make_env(DB_PASSWORD=password))
        line = re.search(r'^DB_PASSWORD=(.*)$', (work / 'U7/secret/.env').read_text(encoding='utf-8'), re.M).group(1)
        check('laravel-new.sh quotes special characters in .env values',
              line == '"a\\\\tb #1\\$x\\""', line)
    finally:
        server.shutdown()
        server.server_close()


# One stub for every tool that daw-code-pfc runs in the container. The project creator itself is the real one.
PFC_TOOLS = r"""import json, os, pathlib, sys
name, args = pathlib.Path(sys.argv[0]).name, sys.argv[1:]
with open(os.environ['DAW_STUB_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps([name, *args]) + '\n')
if os.environ.get('DAW_STUB_FAIL') == name and args[:2] != ['config', 'get']:
    sys.exit(f'{name}: stub failure')

def write(path, text=''):
    path = pathlib.Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')

if name == 'ng' and args[0] == 'new':
    for file in ('package.json', 'package-lock.json', 'angular.json', 'node_modules/.package-lock.json', '.vscode/tasks.json'):
        write(f'{args[1]}/{file}', '{}')
elif name == 'daw-laravel-new':
    env = 'APP_NAME=Laravel\nAPP_KEY=\nAPP_URL=http://localhost\nDB_CONNECTION=mariadb\nDB_HOST=db\n# DB_PORT=3306\nDB_DATABASE=x\nDB_USERNAME=ad\n'
    for file, text in {'artisan': '', 'composer.json': '{}', 'vendor/autoload.php': '', 'public/css/app.css': '', 'public/js/app.js': '',
                       '.env': env + 'DB_PASSWORD=secret\n', '.env.example': env + 'DB_PASSWORD=\n'}.items():
        write(f'{args[0]}/{file}', text)
    pathlib.Path(args[0], 'storage/app/public').mkdir(parents=True)
elif name == 'composer':
    write('vendor/autoload.php')
elif name == 'npm':
    if args[0] == 'ci':
        write('node_modules/.package-lock.json')
    elif args[:2] == ['config', 'get']:
        print('https://registry.example.test/')
elif name == 'mariadb':
    print(os.environ.get('DAW_STUB_TABLES', '0'))
"""

PFC_DOCKER = r"""import json, os, pathlib, subprocess, sys
args = sys.argv[1:]
web, state = os.environ['DAW_STUB_WEB'], pathlib.Path(os.environ['DAW_STUB_LOG']).with_suffix('.image')
with open(os.environ['DAW_STUB_LOG'], 'a', encoding='utf-8') as f:
    f.write(json.dumps(['docker', *args]) + '\n')
if args[0] == 'image' and 'Labels' in ' '.join(args):
    print(os.environ.get('DAW_STUB_TITLE', 'daw-php'))
elif args[0] == 'image' and args[1] == 'inspect':
    current = not os.environ.get('DAW_STUB_OLD_IMAGE') or state.exists()
    print('PATH=/bin\n' + ('NG_CLI_ANALYTICS=false\n' if current else ''))
elif args[0] == 'image' and args[1] == 'rm':
    sys.exit(1)
elif args[0] == 'compose' and 'config' in args:
    if '--images' in args:
        print('daw-php:test')
    else:
        print(json.dumps({'name': 'x', 'services': {'pfc': {'volumes': [
            {'type': 'volume', 'source': 'pfc_home', 'target': '/home/ad'}, {'type': 'bind', 'source': web, 'target': '/home/ad/html'}]}}}))
elif args[0] == 'compose' and 'pull' in args:
    state.touch()
elif args[0] == 'compose' and 'exec' in args:
    # The script arrives whole on the standard input.
    sys.exit(0 if 'CREATE DATABASE IF NOT EXISTS' in sys.stdin.read() else 'no script')
elif args[0] == 'compose' and 'run' in args:
    inside = args[args.index('bash') + 1:]
    volumes = dict(reversed(args[i + 1].removesuffix(':ro').rsplit(':', 1)) for i, a in enumerate(args) if a == '-v')
    script = inside[0].replace('/opt/daw-pfc', volumes['/opt/daw-pfc'])
    env = dict(os.environ, DAW_PFC_ROOT=volumes['/pfc'], HOME=os.environ['DAW_STUB_HOME'], DB_HOST='db', DB_USER='ad', DB_PASSWORD='a$b"c')
    sys.exit(subprocess.run(['bash', script, *inside[1:]], env=env).returncode)
"""


def jsonc(path):
    """The JSON of VS Code, with whole-line comments."""
    lines = path.read_text(encoding='utf-8').splitlines()
    return json.loads('\n'.join(line for line in lines if not line.lstrip().startswith('//')))


def test_pfc(base):
    """daw-code-pfc creates the final project once, completes a clone and opens it in its Dev Container."""
    web, bin_dir, log = base / 'web', base / 'bin', base / 'stub.log'
    web.mkdir()
    proj = base / 'home/daw dev'
    copy_repo(proj)
    for tool in ('ng', 'daw-laravel-new', 'composer', 'npm', 'php', 'mariadb', 'curl'):
        write_stub(bin_dir / tool, PFC_TOOLS)
    write_stub(bin_dir / 'docker', PFC_DOCKER)
    env = dict(os.environ, PATH=f'{bin_dir}:{os.environ["PATH"]}', DAW_STUB_LOG=str(log), DAW_STUB_WEB=str(web),
               DAW_STUB_HOME=str(base / 'container home'), HOME=str(base / 'user home'))
    daw = str(proj / 'scripts/daw.sh')

    def prepare(*args, **extra):
        log.unlink(missing_ok=True)
        r = run('bash', daw, 'prepare-pfc', *args, env=dict(env, **extra), check_rc=False)
        calls = [json.loads(line) for line in log.read_text(encoding='utf-8').splitlines()] if log.exists() else []
        return r, calls

    def ran(calls, *words):
        return [c for c in calls if all(w in c for w in words)]

    # 1. A new project, named pfc when there is nobody to ask
    r, calls = prepare()
    pfc = web / 'pfc'
    check('daw-code-pfc prints only the project path; the messages go to stderr',
          r.returncode == 0 and r.stdout == f'{pfc}\n' and 'Proxecto pfc listo' in r.stderr, (r.stdout, r.stderr))
    check('daw-code-pfc says the name of the project, where it is and how to remove it',
          f'Proxecto pfc: {pfc}\n' in r.stderr and 'daw-remove-pfc' in r.stderr, r.stderr)
    check('daw-code-pfc creates one repository with Laravel, Angular and the VS Code tasks, and nothing else in the web root',
          sorted(p.name for p in pfc.iterdir()) == ['.devcontainer', '.git', '.vscode', 'README.md', 'backend', 'frontend']
          and [p.name for p in web.iterdir()] == ['pfc'] and not (pfc / 'frontend/.vscode').exists()
          and '# pfc' in (pfc / 'README.md').read_text(encoding='utf-8') and '__' not in (pfc / 'README.md').read_text(encoding='utf-8'),
          list(pfc.iterdir()))
    dotenvs = {name: (pfc / 'backend' / name).read_text(encoding='utf-8') for name in ('.env', '.env.example')}
    check('daw-code-pfc names the application and publishes files through the client',
          all('APP_NAME="pfc"\n' in text and 'APP_URL=http://localhost:4200\n' in text for text in dotenvs.values())
          and os.readlink(pfc / 'backend/public/storage') == '../storage/app/public'
          and not (pfc / 'backend/public/css').exists(), dotenvs)
    laravel = ran(calls, 'daw-laravel-new')[0]
    check('daw-code-pfc uses an API with its own MariaDB database, created as root before the migrations',
          '--api' in laravel and laravel[laravel.index('--db-name') + 1] == 'pfc' and ran(calls, 'exec', 'db', 'pfc')
          and calls.index(ran(calls, 'exec', 'db')[0]) < calls.index(ran(calls, 'php', 'migrate')[0]), calls)
    container = ran(calls, 'run', 'backend')[0]
    check('daw-code-pfc runs as the user of the computer in a container of its own, without starting the backend',
          container[container.index('-u') + 1] == f'{os.getuid()}:{os.getgid()}' and '--rm' in container and '--no-deps' in container, container)

    # 2. The Dev Container definition, with the paths of this computer
    definition = pfc / '.devcontainer/devcontainer.json'
    config = jsonc(definition)
    files = [(definition.parent / f).resolve() for f in config['dockerComposeFile']]
    command = config['initializeCommand'].replace('${localWorkspaceFolder}', str(pfc))
    script = re.search(r'bash "([^"]+)" prepare-devcontainer pfc \|\| exit 0$', command)
    check('the PFC Dev Container is named DAW PFC, finds this environment and stays out of Git',
          config['name'] == 'DAW PFC' and config['service'] == 'pfc' and config['runServices'] == ['pfc']
          and config['workspaceFolder'] == '/home/ad/html/pfc' and files == [(proj / 'compose.yaml').resolve()]
          and script and pathlib.Path(script.group(1)).resolve() == (proj / 'scripts/daw.sh').resolve()
          and (definition.parent / '.gitignore').read_text(encoding='utf-8') == '*\n', config)
    tasks, launch = jsonc(pfc / '.vscode/tasks.json'), jsonc(pfc / '.vscode/launch.json')
    labels = {t['label'] for t in tasks['tasks']}
    compound = launch['compounds'][0]
    check('F5 starts the API and the client: every task and configuration it names exists',
          compound['preLaunchTask'] in labels and set(tasks['tasks'][0]['dependsOn']) <= labels
          and set(compound['configurations']) == {c['name'] for c in launch['configurations']}, (tasks, launch))

    # 3. Later on it only opens the project: the definition keeps its date, which Dev Containers compares
    before = definition.stat().st_mtime_ns
    r, calls = prepare('pfc')
    check('daw-code-pfc leaves a complete project alone',
          r.stdout == f'{pfc}\n' and not ran(calls, 'run') and definition.stat().st_mtime_ns == before, (r.stderr, calls))
    (proj / 'compose.override.yaml').write_text('services: {}\n')
    prepare()
    check('daw-code-pfc rewrites its definition when the environment has an override',
          [pathlib.Path(f).name for f in jsonc(definition)['dockerComposeFile']] == ['compose.yaml', 'compose.override.yaml'])
    definition.write_text('{"name": "my own"}')
    prepare()
    check('daw-code-pfc never replaces a definition that is not its own', definition.read_text() == '{"name": "my own"}')

    # 4. A repository just created on GitHub and cloned: the project goes inside
    empty = web / 'tenda'
    empty.mkdir()
    run('git', 'init', '-q', str(empty))
    (empty / 'README.md').write_text('mine')
    (empty / 'LICENSE').write_text('MIT')
    r, calls = prepare('tenda')
    check('daw-code-pfc creates the project inside an empty GitHub repository and keeps its README',
          (empty / 'backend/artisan').is_file() and (empty / 'README.md').read_text() == 'mine'
          and ran(calls, 'exec', 'db', 'pfc_tenda'), (r.stderr, calls))

    # 5. A clone on another computer: only what Git does not keep
    clone = web / 'Meu-PFC'
    shutil.copytree(empty, clone, symlinks=True)
    shutil.rmtree(clone / 'backend/vendor')
    shutil.rmtree(clone / 'frontend/node_modules')
    (clone / 'backend/.env').unlink()
    (clone / 'backend/public/storage').unlink()
    r, calls = prepare('Meu-PFC')
    dotenv = (clone / 'backend/.env').read_text(encoding='utf-8')
    check('daw-code-pfc completes a clone: dependencies, .env, database and storage link',
          r.returncode == 0 and ran(calls, 'composer', 'install') and ran(calls, 'npm', 'ci') and ran(calls, 'key:generate')
          and ran(calls, 'exec', 'db', 'pfc_meu_pfc') and 'DB_DATABASE=pfc_meu_pfc\n' in dotenv and 'DB_PORT=3306\n' in dotenv
          and r'DB_PASSWORD="a\$b\"c"' in dotenv and (clone / 'backend/public/storage').is_symlink()
          and not ran(calls, 'daw-laravel-new'), (r.stderr, dotenv, calls))
    # An installation that was interrupted: vendor/ and node_modules/ exist, without their last file.
    (clone / 'backend/vendor/autoload.php').unlink()
    (clone / 'frontend/node_modules/.package-lock.json').unlink()
    r, calls = prepare('Meu-PFC')
    check('daw-code-pfc repeats an interrupted installation and keeps the .env',
          ran(calls, 'composer', 'install') and ran(calls, 'npm', 'ci')
          and (clone / 'backend/.env').read_text(encoding='utf-8') == dotenv, calls)

    # 6. A folder with something else is only opened
    other = web / 'exercicio'
    other.mkdir()
    (other / 'index.html').write_text('x')
    r, calls = prepare('exercicio')
    check('daw-code-pfc creates nothing in a folder with other content',
          r.returncode == 0 and sorted(p.name for p in other.iterdir()) == ['.devcontainer', 'index.html'], r.stderr)

    # 7. Failures leave nothing behind, and the command can be repeated
    for what, extra, expected in (('Angular fails', {'DAW_STUB_FAIL': 'ng'}, 'ng: stub failure'),
                                  ('Laravel fails', {'DAW_STUB_FAIL': 'daw-laravel-new'}, 'daw-laravel-new: stub failure'),
                                  ('there is no network', {'DAW_STUB_FAIL': 'curl'}, 'non hai conexión')):
        r, calls = prepare('fallo', **extra)
        check(f'daw-code-pfc leaves nothing behind when {what}',
              r.returncode == 1 and r.stdout == '' and expected in r.stderr and 'repite a orde' in r.stderr
              and not (web / 'fallo').exists() and not list(web.glob('.daw-pfc-*')), (r.returncode, r.stdout, r.stderr))
    r, calls = prepare('fallo', DAW_STUB_TABLES='7')
    check('daw-code-pfc does not migrate over the tables of an earlier project',
          r.returncode == 0 and not ran(calls, 'migrate') and 'migrate:fresh' in r.stderr, (r.stderr, calls))
    for name in ('ñu', 'a b', '../fora', '-x', '.git', 'U9/pfc', 'a' * 49):
        r, calls = prepare(name)
        check(f'daw-code-pfc refuses the name {name[:12]!r} before doing anything',
              r.returncode == 2 and not calls and 'non válido' in r.stderr, (r.returncode, r.stderr, calls))

    # 8. An image from before Angular CLI
    r, calls = prepare('antiga', DAW_STUB_OLD_IMAGE='1')
    check('daw-code-pfc downloads the current PHP image when the one of the computer has no Angular CLI',
          r.returncode == 0 and calls.index(ran(calls, 'pull', 'backend')[0]) < calls.index(ran(calls, 'run')[0]), (r.stderr, calls))
    log.with_suffix('.image').unlink()
    r, calls = prepare('propia', DAW_STUB_OLD_IMAGE='1', DAW_STUB_TITLE='')
    check('daw-code-pfc asks to rebuild an image built on the computer instead of replacing it',
          r.returncode == 1 and 'docker compose build backend' in r.stderr and not ran(calls, 'pull') and not ran(calls, 'run'),
          (r.stderr, calls))

    # 9. The command itself
    code_log = base / 'code.log'
    write_stub(bin_dir / 'code', f"import sys\nopen({str(code_log)!r}, 'w').write('\\n'.join(sys.argv[1:]))\n")
    log.unlink()
    r = run('bash', daw, 'code-pfc', 'nova', env=env, check_rc=False)
    check('daw-code-pfc asks for the Dev Containers extension before creating anything',
          r.returncode == 1 and 'para daw-code-pfc' in r.stderr and not (web / 'nova').exists() and not code_log.exists(), r.stderr)
    (base / 'user home/.vscode/extensions/ms-vscode-remote.remote-containers-0.440.0').mkdir(parents=True)
    link = base / 'daw-code-pfc'
    link.symlink_to(daw)
    run(str(link), 'nova', env=env)
    args = code_log.read_text(encoding='utf-8').splitlines()
    uri = run('python3', str(proj / 'scripts/daw_helpers.py'), 'devcontainer-uri', str(web / 'nova')).stdout.strip()
    check('daw-code-pfc opens the Dev Container of the project, without an empty VS Code profile',
          args == ['--new-window', '--folder-uri', uri] and uri.endswith('/home/ad/html/nova'), args)

    # 10. Without a name: it asks for the one of a new project, and later on it opens the only one there is
    named = base / 'named'
    named.mkdir()
    r = at_terminal('a miña tenda\ntenda\n', 'bash', daw, 'prepare-pfc', env=dict(env, DAW_STUB_WEB=str(named)))
    check('daw-code-pfc asks for the name of a new project until it is valid',
          r.returncode == 0 and r.stdout == f'{named / "tenda"}\n' and r.stderr.count('Nome do proxecto novo') == 2
          and 'non válido: a miña tenda' in r.stderr and [p.name for p in named.iterdir()] == ['tenda'], (r.stdout, r.stderr))
    r = at_terminal('outra\n', 'bash', daw, 'code-pfc', '--local', env=dict(env, DAW_STUB_WEB=str(named)))
    args = code_log.read_text(encoding='utf-8').splitlines()
    check('daw-code-pfc opens the only project without asking for its name, and --local without the container',
          args == ['--new-window', str(named / 'tenda')] and 'Nome do proxecto' not in r.stderr
          and [p.name for p in named.iterdir()] == ['tenda'], (args, r.stderr))
    for typed, expected in (('\n', ['pfc']), ('\x04', [])):
        empty = base / f'typed-{len(expected)}'
        empty.mkdir()
        r = at_terminal(typed, 'bash', daw, 'prepare-pfc', env=dict(env, DAW_STUB_WEB=str(empty)))
        check(f'daw-code-pfc creates {expected[0] if expected else "nothing"} when the answer is {typed!r}',
              (r.returncode == 0) == bool(expected) and [p.name for p in empty.iterdir()] == expected, (r.returncode, r.stderr))
    r, calls = prepare()
    check('daw-code-pfc lists the projects when there are several and does nothing else',
          r.returncode == 2 and r.stdout == '' and {'  daw-code-pfc pfc', '  daw-code-pfc tenda'} <= set(r.stderr.splitlines())
          and 'exercicio' not in r.stderr and not ran(calls, 'db'), (r.returncode, r.stderr, calls))


# Docker as far as daw-remove-pfc sees it. What exists is in a JSON file: each command reads it and changes it.
REMOVE_DOCKER = r"""import json, os, pathlib, subprocess, sys
args, file = sys.argv[1:], pathlib.Path(os.environ['DAW_STUB_STATE'])
if args == ['info']:
    sys.exit()
state = json.loads(file.read_text(encoding='utf-8'))
label = next((a.removeprefix('label=') for a in args if a.startswith('label=')), None)
if args[0] == 'compose':
    # After the files and profiles: the command and what follows.
    words = args[1:]
    while words[0].startswith('-'):
        words = words[2:]
    if words[0] == 'config':
        print(json.dumps({'name': 'x', 'volumes': {'pfc_home': {'name': 'x_pfc_home'}},
                          'services': {'pfc': {'volumes': [{'type': 'bind', 'source': state['web'], 'target': '/home/ad/html'}]}}}))
    elif words[0] == 'ps' and words[-1] == 'pfc':
        print(*state['containers'], sep='\n')
    elif words[0] == 'ps':
        print('0db' if state['db'] else '')
    elif words[0] in ('up', 'stop'):
        if state.get('broken'):
            sys.exit('db: stub failure')
        state['db'] = words[0] == 'up'
    elif words[0] == 'exec':
        name, action = words[-2:]
        assert state['db'] and action == 'drop' and 'DROP DATABASE IF EXISTS' in sys.stdin.read(), words
        state['databases'] = [d for d in state['databases'] if d != name]
    elif words[0] == 'run':
        # As root: what the user could not delete.
        assert words[words.index('-u') + 1] == '0:0' and words[-3:-1] == ['-rf', '--'], words
        path = words[-1].replace('/pfc', state['web'], 1)
        subprocess.run(['chmod', '-R', 'u+w', path], check=True)
        subprocess.run(['rm', '-rf', path], check=True)
        state['root'] = path
elif args[0] == 'inspect':
    found = state[args[2] + 's']
    print(json.dumps([{'Id': n, 'Name': n, 'State': {'Status': found[n].get('status')}, 'Labels': found[n]['labels'],
                       'Config': {'Labels': found[n]['labels']}} for n in args[3:]]))
elif args[:2] == ['volume', 'ls']:
    print(*(n for n, v in state['volumes'].items() if not label or label in v['labels']), sep='\n')
elif args[:2] == ['image', 'ls']:
    print(*state['images'], sep='\n')
elif args[0] == 'rm':
    del state['containers'][args[-1]]
elif args[:2] == ['volume', 'rm']:
    del state['volumes'][args[-1]]
elif args[:2] == ['image', 'rm']:
    state['images'].remove(args[-1])
else:
    sys.exit(f'unexpected: {args}')
file.write_text(json.dumps(state), encoding='utf-8')
"""


def test_remove_pfc(base):
    """daw-remove-pfc finds the final project, says what it deletes and touches nothing else."""
    web, bin_dir, state_file = base / 'web', base / 'bin', base / 'docker.json'
    home = base / 'user home'
    proj = base / 'home/daw dev'
    copy_repo(proj)
    write_stub(bin_dir / 'docker', REMOVE_DOCKER)
    env = dict(os.environ, PATH=f'{bin_dir}:{os.environ["PATH"]}', DAW_STUB_STATE=str(state_file), HOME=str(home),
               GIT_CONFIG_GLOBAL=os.devnull)
    env.pop('XDG_CONFIG_HOME', None)
    command = base / 'daw-remove-pfc'
    command.symlink_to(proj / 'scripts/daw.sh')
    key = 'vscode.dev-container-state.label.devcontainer.local_folder'

    def image(folder):
        return f'vsc-{pathlib.Path(folder).name.lower()}-{hashlib.sha256(str(folder).encode()).hexdigest()}-uid:latest'

    def project(name):
        for file in ('backend/artisan', 'frontend/angular.json', 'frontend/node_modules/x/y.js'):
            (web / name / file).parent.mkdir(parents=True, exist_ok=True)
            (web / name / file).write_text('x')
        return web / name

    def reset(*names, opened=None, status='exited'):
        """The web root with these projects and an exercise; the container was created for the opened one."""
        if web.exists():
            run('chmod', '-R', 'u+w', str(web))
            shutil.rmtree(web)
        project_dirs = [project(name) for name in names]
        (web / 'U4').mkdir(parents=True)
        (web / 'U4/index.php').write_text('mine')
        opened = opened or str(web / names[0])
        state = {
            'web': str(web), 'db': True, 'databases': ['dwcs', 'pfc', 'pfc_tenda', 'pfc_meu_pfc'],
            'containers': {'0pfc': {'status': status, 'labels': {'devcontainer.local_folder': opened}}},
            'volumes': {'x_db_data': {'labels': {}}, 'x_pfc_home': {'labels': {}}, 'state-html': {'labels': {key: str(web)}},
                        'state-opened': {'labels': {key: opened}}},
            'images': ['ghcr.io/miguelfm/daw-php:8.6', image(web), image(opened)],
        }
        state_file.write_text(json.dumps(state), encoding='utf-8')
        return project_dirs

    def docker():
        return json.loads(state_file.read_text(encoding='utf-8'))

    def remove(*args, answer='', **extra):
        return subprocess.run([str(command), *args], input=answer, capture_output=True, encoding='utf-8', env=dict(env, **extra))

    # 1. The only project, without knowing its name: it says it, and only typing it deletes
    pfc, = reset('pfc')
    before = docker()
    for answer in ('', '\n', 'si\n', 'PFC\n'):
        r = remove(answer=answer)
        check(f'daw-remove-pfc deletes nothing when the answer is {answer!r}',
              r.returncode == 1 and 'Non se borrou nada' in r.stdout and pfc.is_dir() and docker() == before, (r.stdout, r.stderr))
    check('daw-remove-pfc finds the project and says its name, its folder and its database',
          'Vaise borrar o proxecto pfc' in r.stdout and f'O cartafol {pfc} (' in r.stdout and 'A base de datos pfc,' in r.stdout
          and 'O seu contedor' in r.stdout and 'escribe o nome do proxecto (pfc): ' in r.stdout and 'péchaa' not in r.stdout, r.stdout)
    if sys.platform == 'darwin':
        code = home / 'Library/Application Support/Code/User/globalStorage/storage.json'
    else:
        code = home / '.config/Code/User/globalStorage/storage.json'
    code.parent.mkdir(parents=True)
    uri = 'vscode-remote://dev-container+' + json.dumps({'hostPath': str(pfc)}).encode().hex() + '/home/ad/html/pfc'
    code.write_text(json.dumps({'windowsState': {'lastActiveWindow': {'folder': uri}}}))
    r = remove(answer='pfc\n')
    after = docker()
    check('daw-remove-pfc deletes the folder, the database and all that Docker keeps of the project, and nothing else',
          r.returncode == 0 and 'Proxecto pfc borrado' in r.stdout and [p.name for p in web.iterdir()] == ['U4']
          and (web / 'U4/index.php').read_text() == 'mine' and after['databases'] == ['dwcs', 'pfc_tenda', 'pfc_meu_pfc']
          and after['containers'] == {} and list(after['volumes']) == ['x_db_data', 'state-html']
          and after['images'] == before['images'][:2] and after['db'] is True, (r.stdout, r.stderr, after))
    check('daw-remove-pfc makes VS Code forget the window of the deleted project', 'lastActiveWindow' not in code.read_text(), code.read_text())

    # 2. Nothing left: it says so, and the name cleans what remains when the folder was deleted by hand
    r = remove()
    check('daw-remove-pfc says that there is no project', r.returncode == 0 and 'Non hai ningún proxecto' in r.stdout, (r.stdout, r.stderr))
    pfc, = reset('pfc')
    shutil.rmtree(pfc)
    state_file.write_text(json.dumps(dict(docker(), db=False)), encoding='utf-8')
    r = remove('pfc', answer='pfc\n')
    after = docker()
    check('daw-remove-pfc cleans what is left of a folder deleted by hand, and leaves MariaDB stopped as it was',
          r.returncode == 0 and 'xa non existe' in r.stdout and 'pfc' not in after['databases'] and after['containers'] == {}
          and list(after['volumes']) == ['x_db_data', 'state-html'] and after['db'] is False, (r.stdout, r.stderr, after))

    # 3. Several projects: it asks which one, and what they share stays
    reset('pfc', 'tenda')
    before = docker()
    r = remove(answer='pfc\n')
    check('daw-remove-pfc asks which project when there are several',
          r.returncode == 2 and r.stderr.splitlines()[1:] == ['  daw-remove-pfc pfc', '  daw-remove-pfc tenda'] and docker() == before,
          (r.returncode, r.stderr))
    r = remove('tenda', answer='tenda\n')
    after = docker()
    check('daw-remove-pfc keeps the container and the home of the projects that remain',
          r.returncode == 0 and (web / 'pfc').is_dir() and not (web / 'tenda').exists() and 'pfc_tenda' not in after['databases']
          and 'pfc' in after['databases'] and after['containers'] == before['containers'] and after['volumes'] == before['volumes']
          and after['images'] == before['images'], (r.stdout, r.stderr, after))
    reset('tenda', 'pfc', status='running')
    r = remove('tenda', answer='tenda\n')
    after = docker()
    check('daw-remove-pfc asks to close the window, and deletes the container created for that project',
          'péchaa antes' in r.stdout and after['containers'] == {} and list(after['volumes']) == ['x_db_data', 'x_pfc_home', 'state-html'],
          (r.stdout, r.stderr, after))

    # 4. VS Code in Windows names the folders of WSL and of the disk its own way
    helper = 'import sys; sys.path.insert(0, sys.argv[1]); import daw_helpers as h; print([h._same_folder(*a.split("|")) for a in sys.argv[2:]])'
    names = [r'\\wsl.localhost\linux\home\ad\html\pfc|/home/ad/html/pfc', r'\\wsl$\linux\home\ad\html\pfc|/home/ad/html/pfc',
             r'c:\Users\Ana\daw-dev\www\pfc|/mnt/c/Users/ana/daw-dev/www/pfc', '/home/ad/html/pfc|/home/ad/html/pfc',
             r'\\wsl.localhost\linux\home\ad\html|/home/ad/html/pfc', '/home/ad/html/PFC|/home/ad/html/pfc', '|/home/ad/html/pfc']
    out = run(sys.executable, '-c', helper, str(repo / 'scripts'), *names).stdout.strip()
    check('daw-remove-pfc recognizes the folder that VS Code opened from Windows', out == str([True] * 4 + [False] * 3), out)
    windows = r'\\wsl.localhost\linux' + str(web / 'pfc').replace('/', '\\')
    reset('pfc', 'tenda', opened=windows)
    r = remove('pfc', answer='pfc\n')
    after = docker()
    check('daw-remove-pfc deletes the container, the volume and the image of a project opened from Windows',
          after['containers'] == {} and 'state-opened' not in after['volumes'] and image(windows) not in after['images'], (r.stderr, after))

    # 5. What it refuses to delete
    for args, code, expected in ((('U4',), 1, 'non é un proxecto de daw-code-pfc'), (('../web',), 2, 'non válido'),
                                 (('--force',), 2, 'Uso: daw-remove-pfc'), (('pfc', 'tenda'), 2, 'Uso: daw-remove-pfc')):
        reset('pfc')
        before = docker()
        r = remove(*args, answer=f'{args[0]}\n')
        check(f'daw-remove-pfc {" ".join(args)} deletes nothing',
              r.returncode == code and expected in r.stderr and docker() == before and (web / 'U4/index.php').is_file()
              and (web / 'pfc').is_dir(), (r.returncode, r.stdout, r.stderr))
    reset('Meu-PFC', 'meu_pfc')
    r = remove('meu_pfc', answer='meu_pfc\n')
    check('daw-remove-pfc keeps a database that another project uses',
          r.returncode == 0 and 'úsaa tamén o proxecto Meu-PFC' in r.stdout and 'pfc_meu_pfc' in docker()['databases']
          and [p.name for p in web.iterdir() if p.name != 'U4'] == ['Meu-PFC'], (r.stdout, r.stderr))
    reset('pfc')
    state_file.write_text(json.dumps(dict(docker(), broken=True)), encoding='utf-8')
    before = docker()
    r = remove(answer='pfc\n')
    check('daw-remove-pfc deletes nothing else when it cannot delete the database',
          r.returncode == 1 and 'borrado' not in r.stdout and docker() == before and (web / 'pfc').is_dir(), (r.stdout, r.stderr))

    # 6. Files that Apache created with another user: root deletes them
    pfc, = reset('pfc')
    (pfc / 'frontend/node_modules/x').chmod(0o500)
    r = remove(answer='pfc\n')
    check('daw-remove-pfc deletes the files that the user cannot',
          r.returncode == 0 and not pfc.exists() and (docker().get('root') == str(pfc) or os.getuid() == 0), (r.stdout, r.stderr, docker()))

    # 7. What would be lost, according to Git
    git_env = dict(env, GIT_AUTHOR_NAME='t', GIT_AUTHOR_EMAIL='t@example.org', GIT_COMMITTER_NAME='t', GIT_COMMITTER_EMAIL='t@example.org')
    pfc, = reset('pfc')
    # A web root inside another repository that ignores it, as www/ in this one.
    run('git', 'init', '-q', str(base))

    def git(*args):
        run('git', '-C', str(pfc), *args, env=git_env)

    def said():
        return [line for line in remove().stdout.splitlines() if 'Git' in line]

    check('daw-remove-pfc does not trust the repository around the web root', 'Non se puido comprobar' in said()[0], said())
    git('init', '-q', '-b', 'main')
    check('daw-remove-pfc warns that a project without commits is only here', 'ningún commit' in said()[0], said())
    git('add', '-A')
    git('commit', '-qm', '1')
    git('checkout', '-qb', 'outra')
    git('commit', '-qm', '2', '--allow-empty')
    (pfc / 'backend/artisan').write_text('changed')
    git('stash', '-q')
    (pfc / 'nota.txt').write_text('new')
    (pfc / 'backend/artisan').write_text('changed again')
    check('daw-remove-pfc counts the changes, the commits and the stashes that are only here',
          said() == ['Git: ficheiros con cambios sen commit: 2', 'Git: commits sen subir: 2', 'Git: cambios gardados só con git stash: 1'], said())
    run('git', 'init', '-q', '--bare', str(base / 'github'))
    git('stash', 'drop', '-q')
    git('add', '-A')
    git('commit', '-qm', '3')
    git('remote', 'add', 'origin', str(base / 'github'))
    git('push', '-q', 'origin', 'main')
    check('daw-remove-pfc counts the commits of a branch that was not pushed', said() == ['Git: commits sen subir: 2'], said())
    git('push', '-q', 'origin', 'outra')
    check('daw-remove-pfc says when all the code is on GitHub', said() == ['Git: todo o código está subido.'], said())


def test_prune_vscode_stale(base):
    """prune-vscode-stale cleans dead DAW Dev Dev Containers safely without touching live or unrelated ones."""
    helper = repo / 'scripts/daw_helpers.py'

    def dc_uri(host_path, container_path):
        payload = json.dumps({'hostPath': str(host_path), 'localDocker': False}).encode('utf-8').hex()
        return f'vscode-remote://dev-container%2B{payload}{container_path}', f'dev-container+{payload}'

    live_daw = base / 'live-daw-html'
    live_daw.mkdir()
    dead_html = base / 'deleted-daw-html'
    dead_daw = base / 'deleted-daw-proj'
    dead_angular = base / 'deleted-daw-angular'
    dead_other = base / 'deleted-other-proj'
    live_local = base / 'live-local-proj'
    live_local.mkdir()

    dead_html_uri, dead_html_auth = dc_uri(dead_html, '/home/ad/html')
    dead_daw_uri, dead_daw_auth = dc_uri(dead_daw, '/home/ad/daw/U3')
    dead_angular_uri, dead_angular_auth = dc_uri(dead_angular, '/home/node/proxectos/primeira-app')
    live_daw_uri, live_daw_auth = dc_uri(live_daw, '/home/ad/html')
    dead_other_uri, dead_other_auth = dc_uri(dead_other, '/workspaces/other')

    # Path with space mimics macOS "Application Support/Code" to exercise SQLite URI encoding.
    vscode_dir = base / 'Application Support' / 'Code'
    shared_dir = base / 'vscode-shared'
    storage_path = vscode_dir / 'User/globalStorage/storage.json'
    storage_path.parent.mkdir(parents=True)
    global_db = vscode_dir / 'User/globalStorage/state.vscdb'
    shared_db = shared_dir / 'sharedStorage/state.vscdb'
    shared_db.parent.mkdir(parents=True)

    initial_storage = {
        'windowsState': {
            'lastActiveWindow': {'folder': dead_html_uri, 'remoteAuthority': dead_html_auth},
            'openedWindows': [
                {'folder': dead_daw_uri, 'remoteAuthority': dead_daw_auth},
                {'folder': dead_angular_uri, 'remoteAuthority': dead_angular_auth},
                {'folder': live_daw_uri, 'remoteAuthority': live_daw_auth},
                {'folder': dead_other_uri, 'remoteAuthority': dead_other_auth},
            ],
        },
        'profileAssociations': {
            'workspaces': {
                dead_html_uri: '39addf7d',
                dead_html.as_uri(): '39addf7d',
                live_daw_uri: '39addf7d',
                dead_other_uri: '__default__profile__',
                live_local.as_uri(): '__default__profile__',
            },
        },
    }
    storage_path.write_text(json.dumps(initial_storage, indent=4), encoding='utf-8')

    recent_entries = [
        {'folderUri': dead_html_uri, 'label': '~/html [Dev Container]'},
        {'folderUri': dead_html.as_uri()},
        {'folderUri': live_daw_uri, 'label': '~/Documents/daw/html [Dev Container]'},
        {'folderUri': dead_other_uri, 'label': '~/other [Dev Container]'},
        {'folderUri': live_local.as_uri()},
    ]
    for db in (shared_db, global_db):
        conn = sqlite3.connect(str(db))
        conn.execute('CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)')
        conn.execute(
            'INSERT INTO ItemTable (key, value) VALUES (?, ?)',
            ('history.recentlyOpenedPathsList', json.dumps({'entries': recent_entries})),
        )
        conn.commit()
        conn.close()

    # 1. --check-only reports all missing dev-container windows without mutating files
    r_check = run('python3', str(helper), 'prune-vscode-stale', '--check-only',
                  '--vscode-dir', str(vscode_dir), '--shared-dir', str(shared_dir))
    reported = r_check.stdout.splitlines()
    check('prune-vscode-stale --check-only reports missing Dev Container windows without modifying storage.json',
          str(dead_html) in reported and str(dead_daw) in reported and str(dead_other) in reported
          and str(live_daw) not in reported
          and json.loads(storage_path.read_text(encoding='utf-8')) == initial_storage,
          reported)

    # 2. Live code.lock prevents any file mutation (warns normally, silent with --quiet)
    lock_file = vscode_dir / 'code.lock'
    lock_file.write_text(str(os.getpid()), encoding='utf-8')
    r_running = run('python3', str(helper), 'prune-vscode-stale',
                    '--vscode-dir', str(vscode_dir), '--shared-dir', str(shared_dir))
    r_quiet = run('python3', str(helper), 'prune-vscode-stale', '--quiet',
                  '--vscode-dir', str(vscode_dir), '--shared-dir', str(shared_dir))
    check('prune-vscode-stale skips writes and warns when VS Code code.lock is live',
          'VS Code está aberto' in r_running.stderr and r_quiet.stdout == '' and r_quiet.stderr == ''
          and json.loads(storage_path.read_text(encoding='utf-8')) == initial_storage,
          (r_running.stderr, r_quiet.stderr))

    # 3. Dead PID in code.lock is treated as stopped and prunes only stale DAW Dev entries
    dead_proc = subprocess.Popen([sys.executable, '-c', 'pass'])
    dead_proc.wait()
    lock_file.write_text(str(dead_proc.pid), encoding='utf-8')
    r_prune = run('python3', str(helper), 'prune-vscode-stale',
                  '--vscode-dir', str(vscode_dir), '--shared-dir', str(shared_dir))
    after = json.loads(storage_path.read_text(encoding='utf-8'))
    ws = after['profileAssociations']['workspaces']
    opened_folders = [w['folder'] for w in after['windowsState']['openedWindows']]

    db_uris = {}
    for label, db in (('shared', shared_db), ('global', global_db)):
        conn = sqlite3.connect(str(db))
        row = conn.execute("SELECT value FROM ItemTable WHERE key='history.recentlyOpenedPathsList'").fetchone()
        conn.close()
        db_uris[label] = [e['folderUri'] for e in json.loads(row[0])['entries']]

    check('prune-vscode-stale prunes dead DAW Dev entries while keeping live and non-DAW entries',
          'Limpadas referencias obsoletas' in r_prune.stdout
          and 'lastActiveWindow' not in after['windowsState']
          and opened_folders == [live_daw_uri, dead_other_uri]
          and dead_html_uri not in ws and dead_html.as_uri() not in ws
          and live_daw_uri in ws and dead_other_uri in ws and live_local.as_uri() in ws
          and all(
              dead_html_uri not in uris and dead_html.as_uri() not in uris
              and live_daw_uri in uris and dead_other_uri in uris and live_local.as_uri() in uris
              for uris in db_uris.values()
          ),
          (r_prune.stdout, after, db_uris))

    # 4. Second run is an idempotent no-op
    r_again = run('python3', str(helper), 'prune-vscode-stale',
                  '--vscode-dir', str(vscode_dir), '--shared-dir', str(shared_dir))
    check('prune-vscode-stale is idempotent when no stale DAW Dev entries remain',
          r_again.stdout == '' and r_again.stderr == '', (r_again.stdout, r_again.stderr))

    # 5. daw-code silently prunes dead DAW lastActiveWindow before launching VS Code
    home = base / 'daw-code-home'
    home.mkdir()
    default_code_dir = (
        home / 'Library/Application Support/Code'
        if sys.platform == 'darwin'
        else home / '.config/Code'
    )
    default_storage = default_code_dir / 'User/globalStorage/storage.json'
    default_storage.parent.mkdir(parents=True)
    default_storage.write_text(json.dumps({
        'windowsState': {'lastActiveWindow': {'folder': dead_html_uri, 'remoteAuthority': dead_html_auth}},
    }), encoding='utf-8')
    stub_bin = base / 'daw-code-bin'
    stub_bin.mkdir()
    code_log = base / 'daw-code-args.txt'
    (stub_bin / 'code').write_text(
        '#!/usr/bin/env python3\nimport os, sys\n'
        'open(os.environ["DAW_CODE_LOG"], "w").write("\\n".join(sys.argv[1:]))\n',
        encoding='utf-8',
    )
    (stub_bin / 'code').chmod(0o755)
    # A copy with Docker stopped: neither the developer's containers nor their .env count, and
    # the workspace has to come from the Compose files.
    proj = base / 'daw-code-proj'
    copy_repo(proj)
    web = base / 'daw-code-html'
    (web / '.devcontainer').mkdir(parents=True)
    (web / '.devcontainer/devcontainer.json').write_text('{}', encoding='utf-8')
    write_stub(stub_bin / 'docker', f'''import json, sys
if 'config' not in sys.argv:
    sys.exit('Cannot connect to the Docker daemon at unix:///var/run/docker.sock.')
print(json.dumps({{'services': {{'backend': {{'volumes': [
    {{'type': 'bind', 'source': {str(web)!r}, 'target': '/var/www/html'}}]}}}}}}))
''')
    daw = str(proj / 'scripts/daw.sh')
    env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'),
               PATH=f'{stub_bin}:{os.environ["PATH"]}', DAW_CODE_LOG=str(code_log))
    web_root = run('bash', daw, 'web-root', env=env)
    check('daw-web-root answers from the Compose files when Docker is stopped, without noise',
          web_root.stdout == f'{web}\n' and web_root.stderr == '', (web_root.stdout, web_root.stderr))
    run('bash', daw, 'code', '--local', env=env)
    cleaned = json.loads(default_storage.read_text(encoding='utf-8'))
    check('daw-code prunes stale DAW lastActiveWindow before launching VS Code',
          'lastActiveWindow' not in cleaned.get('windowsState', {})
          and '--profile\nDWCS - PHP' in code_log.read_text(encoding='utf-8'),
          (cleaned, code_log.read_text(encoding='utf-8')))

    # 6. daw-code opens Dev Container by default, supports --local/--container and falls back without extension
    expected_workspace = web
    repo_uri = run('python3', str(helper), 'devcontainer-uri', str(repo)).stdout.strip()
    check('devcontainer-uri builds a valid Dev Container URI for the repository',
          repo_uri.startswith('vscode-remote://dev-container+') and repo_uri.endswith('/home/ad/daw'),
          repo_uri)

    ext_dir = home / '.vscode' / 'extensions'
    r_fallback = run('bash', daw, 'code', env=env)
    fallback_args = code_log.read_text(encoding='utf-8').splitlines()
    check('daw-code warns and falls back to local when Dev Containers extension is missing',
          'Aviso:' in r_fallback.stderr and '--folder-uri' not in fallback_args
          and str(expected_workspace) in fallback_args,
          (r_fallback.stderr, fallback_args))

    r_need_ext = run('bash', daw, 'code', '--container', env=env, check_rc=False)
    check('daw-code --container fails clearly when Dev Containers extension is missing',
          r_need_ext.returncode == 1 and 'ms-vscode-remote.remote-containers' in r_need_ext.stderr,
          (r_need_ext.returncode, r_need_ext.stderr))

    r_conflict = run('bash', daw, 'code', '--local', '--container', env=env, check_rc=False)
    check('daw-code rejects conflicting --local and --container flags',
          r_conflict.returncode == 2, (r_conflict.returncode, r_conflict.stderr))

    (ext_dir / 'ms-vscode-remote.remote-containers-0.440.0').mkdir(parents=True)
    r_dc = run('bash', daw, 'code', env=env)
    dc_args = code_log.read_text(encoding='utf-8').splitlines()
    uri_idx = dc_args.index('--folder-uri') + 1 if '--folder-uri' in dc_args else -1
    dc_uri = dc_args[uri_idx] if 0 <= uri_idx < len(dc_args) else ''
    expected_uri = run('python3', str(helper), 'devcontainer-uri', str(expected_workspace)).stdout.strip()
    check('daw-code opens Dev Container by default when extension is installed',
          r_dc.stderr == '' and dc_uri == expected_uri
          and dc_uri.startswith('vscode-remote://dev-container+'),
          (r_dc.stderr, dc_args, expected_uri))

    r_alias = run('bash', daw, 'code', '--container', env=env)
    alias_args = code_log.read_text(encoding='utf-8').splitlines()
    check('daw-code --container acts as an explicit alias for Dev Container launch',
          r_alias.stderr == '' and expected_uri in alias_args, (r_alias.stderr, alias_args))

    r_local = run('bash', daw, 'code', '--local', env=env)
    local_args = code_log.read_text(encoding='utf-8').splitlines()
    check('daw-code --local opens local folder even when Dev Containers extension is installed',
          r_local.stderr == '' and '--folder-uri' not in local_args and str(expected_workspace) in local_args,
          (r_local.stderr, local_args))

    # 7. daw-code-frontend (alias daw-code-angular) opens the Angular projects in their own Dev Container
    angular = proj / 'angular'
    angular_uri = run('python3', str(helper), 'devcontainer-uri', str(angular)).stdout.strip()
    alias = base / 'daw-code-angular'
    alias.symlink_to(daw)
    for command in (['bash', daw, 'code-frontend'], ['bash', daw, 'code-angular'], [str(alias)]):
        r_ng = run(*command, env=env)
        ng_args = code_log.read_text(encoding='utf-8').splitlines()
        # Without --profile: VS Code would create a missing one empty, without Dev Containers.
        check(f'{pathlib.Path(command[-1]).name} opens the Angular Dev Container, without an empty VS Code profile',
              r_ng.stderr == '' and ng_args == ['--new-window', '--folder-uri', angular_uri]
              and angular_uri.endswith('/home/node/proxectos'), (r_ng.stderr, ng_args, angular_uri))
    run('bash', daw, 'code-frontend', '--local', env=env)
    ng_args = code_log.read_text(encoding='utf-8').splitlines()
    check('daw-code-frontend --local opens the Angular folder without the container',
          ng_args[:-1] == ['--new-window'] and os.path.realpath(ng_args[-1]) == os.path.realpath(angular), ng_args)

    aula = base / 'aula-code'
    copy_repo(aula / '.daw')
    shutil.copytree(repo / 'windows/classroom/overlay/angular', aula / 'angular')
    aula_uri = run('python3', str(helper), 'devcontainer-uri', str(aula / 'angular')).stdout.strip()
    run('bash', str(aula / '.daw/scripts/daw.sh'), 'code-frontend', env=env)
    ng_args = code_log.read_text(encoding='utf-8').splitlines()
    check('daw-code-frontend opens ~/angular when the environment is ~/.daw',
          ng_args == ['--new-window', '--folder-uri', aula_uri] and aula_uri.endswith('/home/node/proxectos'), (ng_args, aula_uri))

    # There is no Node outside the container: it never opens the folder on its own, as daw-code does.
    code_log.unlink()
    r_noext = run('bash', daw, 'code-frontend', env=dict(env, DAW_VSCODE_EXTENSIONS_DIR=str(base / 'no-extensions')), check_rc=False)
    check('daw-code-frontend without the Dev Containers extension fails and offers SSH',
          r_noext.returncode == 1 and 'ms-vscode-remote.remote-containers' in r_noext.stderr
          and 'daw-start-frontend' in r_noext.stderr and not code_log.exists(), (r_noext.returncode, r_noext.stderr))
    r_service = run('bash', daw, 'prepare-devcontainer', 'db', env=env, check_rc=False)
    check('prepare-devcontainer rejects a service without a Dev Container',
          r_service.returncode == 2 and 'db' in r_service.stderr, (r_service.returncode, r_service.stderr))


def run_one(name):
    """Run a test function in its own directory. Returns its output and whether it passed."""
    r = subprocess.run([sys.executable, __file__, '--one', name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return name, r.stdout, r.returncode == 0


def main(args):
    tests = [name for name, f in globals().items() if name.startswith('test_') and callable(f)]
    if args[:1] == ['--one']:
        with tempfile.TemporaryDirectory(prefix='daw-linux-tests-') as tmp:
            globals()[args[1]](pathlib.Path(tmp))
        return
    selected = [name for name in tests if not args or any(word in name for word in args)]
    if not selected:
        sys.exit('No test matches: ' + ' '.join(args))
    # The functions share nothing: they run at the same time, and a failure hides no other.
    failed, passed = [], 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as pool:
        for name, output, ok in pool.map(run_one, selected):
            print(output, end='', flush=True)
            passed += len(re.findall(r'^PASS ', output, re.M))
            if not ok:
                failed.append(name)
                print(f'FAIL {name}', flush=True)
    if failed:
        sys.exit(f'{len(failed)} of {len(selected)} test functions failed: {", ".join(failed)}')
    print(f'ALL {passed} LINUX TESTS PASSED')


if __name__ == '__main__':
    main(sys.argv[1:])
