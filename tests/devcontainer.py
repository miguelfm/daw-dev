#!/usr/bin/env python3
"""Alternate daw-start and Dev Containers on one container, with real Docker: PHP and Angular.

Dev Containers reuses whatever container of the service exists, and Compose recreates a Dev Container's.
The main scenarios use the classroom layout: the environment in ~/.daw, and the web code and the
Angular projects, with their VS Code settings, in ~/html and ~/angular. Shorter ones use the
repository layout of personal installs. They run at the same time, each on a copy with its own
project name, container names and ports, so they leave the user's containers alone. They need
Docker, the backend and frontend images and the Dev Containers CLI (DEVCONTAINER_BIN,
`devcontainer` by default).
"""
import concurrent.futures, json, os, pathlib, shutil, subprocess, tempfile, time

repo = pathlib.Path(__file__).resolve().parents[1]
devcontainer = os.environ.get('DEVCONTAINER_BIN', 'devcontainer')
CLASSROOM = repo / 'windows/classroom/overlay'


def override(name, ports, mounts='', angular=''):
    web, db, admin, ssh, ng = ports
    return f'''services:
  backend:
    container_name: {name}-backend-c
    ports: !override ["127.0.0.1:{web}:80"]
{mounts}  db:
    container_name: {name}-db-c
    ports: !override ["127.0.0.1:{db}:3306"]
  db-admin:
    container_name: {name}-db-admin-c
    ports: !override ["127.0.0.1:{admin}:80"]
  frontend:
    container_name: {name}-frontend-c
    ports: !override ["127.0.0.1:{ssh}:22", "127.0.0.1:{ng}:4200"]
{angular}'''


# As in the classroom override: the web code and the task data, in the home next to ~/.daw.
CLASSROOM_MOUNTS = '''    volumes:
      - ../html:/var/www/html
      - ../html:/home/ad/html
      - ../data:/home/ad/data
'''
CLASSROOM_ANGULAR = '''    volumes:
      - ../angular:/home/node/proxectos
'''


def run(*args, cwd=None, check=True):
    result = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding='utf-8')
    if check and result.returncode:
        raise AssertionError(f'{" ".join(map(str, args))} failed ({result.returncode}):\n{result.stdout}')
    return result.stdout


def check(name, condition, detail=''):
    if not condition:
        raise AssertionError(f'{name}: {detail}')
    print(f'PASS {name}')


def copy_repository(project):
    for rel in filter(None, run('git', '-C', str(repo), 'ls-files', '-z').split('\0')):
        source = repo / rel
        if source.is_file():
            target = project / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)


class Env:
    def __init__(self, project, workspace, name):
        self.project, self.workspace, self.name = project, workspace, name
        self.compose_name = f'daw-dev-test-{name}'
        self.backend = f'{name}-backend-c'
        self.images = set()
        # Its own MariaDB volume: compose.yaml names it daw-dev_db_data unless DB_VOLUME_NAME says otherwise.
        (project / '.env').write_text(f'COMPOSE_PROJECT_NAME={self.compose_name}\nDB_VOLUME_NAME={self.compose_name}_db_data\n'
                                      f'USER_UID={os.getuid()}\nUSER_GID={os.getgid()}\n')

    def web(self, service='backend'):
        ids = run('docker', 'compose', '-p', self.compose_name, '--profile', 'frontend', 'ps', '--all', '--quiet', service,
                  cwd=self.project).split()
        assert len(ids) == 1, ids
        info = json.loads(run('docker', 'inspect', ids[0]))[0]
        labels = info['Config'].get('Labels') or {}
        # The tag Dev Containers gave to the image it built on top of the project's.
        if info['Config']['Image'].startswith('vsc-'):
            self.images.add(info['Config']['Image'])
        return {
            'id': info['Id'], 'running': info['State']['Running'],
            'devcontainer': bool(labels.get('devcontainer.local_folder')),
            'mounts': {m['Destination']: m['Source'] for m in info['Mounts']},
            'env': dict(e.split('=', 1) for e in info['Config']['Env']),
            'hostname': info['Config']['Hostname'],
            'ports': sorted(info['HostConfig']['PortBindings'] or {}),
        }

    def daw(self, *action, check=True):
        # The launcher of Windows prepares the SSH key: the tests never touch the user's ~/.ssh.
        return run('env', 'DAW_SKIP_SSH_SETUP=1', 'bash', 'scripts/daw.sh', *action, cwd=self.project, check=check)

    def up(self):
        out = run(devcontainer, 'up', '--workspace-folder', str(self.workspace), cwd=self.workspace)
        assert '"outcome":"success"' in out, out
        return out

    def down(self):
        run('docker', 'compose', '-p', self.compose_name, '--profile', 'frontend', '--profile', 'doc', 'down', '-v',
            '--remove-orphans', cwd=self.project, check=False)
        # By tag and without -f: the user's own Dev Container can share the image, with another tag.
        for tag in self.images:
            run('docker', 'image', 'rm', tag, check=False)


def classroom(tmp):
    # ~/.daw: the environment; ~/html: www with the classroom VS Code settings; ~/data.
    home = pathlib.Path(tmp) / 'aula/home'
    project, html = home / '.daw', home / 'html'
    copy_repository(project)
    shutil.move(project / 'www', html)
    shutil.copytree(CLASSROOM / 'html', html, dirs_exist_ok=True)
    shutil.copy(repo / '.vscode/settings.json', html / '.vscode/settings.json')
    (home / 'data').mkdir()
    env = Env(project, html, 'aula')
    (project / 'compose.override.yaml').write_text(override('aula', (18180, 13406, 18181, 12222, 14200), CLASSROOM_MOUNTS))
    try:
        # Before 27-11-2026 the service was web: its container, still running, holds the port.
        image = run('docker', 'compose', 'config', '--images', 'backend', cwd=project).split()[0]
        run('docker', 'run', '-d', '--name', 'daw-test-old-web', '--label', f'com.docker.compose.project={env.compose_name}',
            '--label', 'com.docker.compose.service=web', '-p', '127.0.0.1:18180:80', image)
        out = env.daw('start')
        gone = run('docker', 'ps', '-aq', '--filter', 'name=^daw-test-old-web$').strip()
        check('daw-start removes the container of the previous service and takes its port',
              not gone and 'servizo anterior web' in out and env.web()['running'], out)
        state = env.web()
        check('daw-start creates the Compose definition, with ~/html mounted',
              state['running'] and not state['devcontainer'] and 'XDEBUG_CONFIG' not in state['env']
              and state['mounts'].get('/var/www/html') == state['mounts'].get('/home/ad/html') == str(html), state)

        env.up()
        state = env.web()
        check('Dev Containers replaces the container daw-start created and opens ~/html',
              state['devcontainer'] and state['mounts'].get('/home/ad/html') == str(html)
              and state['env'].get('XDEBUG_CONFIG') == 'client_host=localhost' and state['hostname'] == 'backend', state)
        opened = state['id']
        out = run(devcontainer, 'exec', '--workspace-folder', str(html), 'bash', '-c', 'pwd; ls -a', cwd=html)
        check('the Dev Container opens in ~/html, with its VS Code settings', out.startswith('/home/ad/html')
              and '.vscode' in out and 'index.php' in out, out)

        out = env.daw('start')
        state = env.web()
        check('daw-start keeps an open Dev Container', state['id'] == opened and state['running'] and 'Dev Containers' in out, out)
        out = env.daw('start-db')
        db = run('docker', 'inspect', '-f', '{{.State.Health.Status}}', 'aula-db-c').strip()
        check('daw-start-db starts MariaDB and keeps the Dev Container', env.web()['id'] == opened and db == 'healthy', (out, db))
        out = env.daw('start-all')
        pma = run('docker', 'inspect', '-f', '{{.State.Running}}', 'aula-db-admin-c').strip()
        check('daw-start-all keeps the Dev Container', env.web()['id'] == opened and pma == 'true', out)

        # check.sh starts Compose itself: on 27-11-2026 it recreated an open Dev Container and
        # VS Code stayed in «Cannot reconnect». Xdebug connects inside the container there.
        out = run('bash', 'scripts/check.sh', cwd=project, check=False)
        check('check.sh keeps an open Dev Container and checks Xdebug inside it',
              env.web()['id'] == opened and 'aberto en Dev Containers' in out
              and 'Xdebug conecta' in out and 'todo correcto' in out, out)
        out = env.daw('stop')
        check('daw-stop warns that VS Code loses the Dev Container',
              'perderá a conexión' in out and not env.web()['running'], out)

        env.up()
        check('Dev Containers reuses its own current container', env.web()['id'] == opened)

        # A change in a file of the definition: here, the Dev Container's own, in ~/html.
        time.sleep(0.05)
        dev = html / '.devcontainer/compose.devcontainer.yaml'
        dev.write_text(dev.read_text() + '      DAW_TEST: "1"\n')
        env.up()
        state = env.web()
        check('Dev Containers recreates its container after a change of its definition in ~/html',
              state['id'] != opened and state['devcontainer'] and state['env'].get('DAW_TEST') == '1',
              {'id': state['id'], 'opened': opened, 'DAW_TEST': state['env'].get('DAW_TEST')})

        run('docker', 'stop', '-t', '2', state['id'])
        env.daw('start')
        state = env.web()
        check('daw-start recreates a closed Dev Container with its own definition',
              state['running'] and not state['devcontainer'] and 'XDEBUG_CONFIG' not in state['env'], state)

        # git and the classroom copy replace files: the running container keeps the old inode.
        conf = project / 'docker/apache/daw-dev.conf'
        replacement = conf.with_name('.daw-dev.conf.new')
        replacement.write_text(conf.read_text() + '# daw-test-marker\n')
        time.sleep(0.05)
        replacement.replace(conf)
        before = state['id']
        out = env.daw('start')
        seen = run('docker', 'exec', env.backend, 'cat', '/etc/apache2/conf-available/daw-dev.conf')
        check('daw-start recreates the backend when a mounted file was replaced',
              env.web()['id'] != before and 'daw-test-marker' in seen and 'Recréase' in out, out)
        out = env.daw('start')
        check('daw-start leaves a current backend alone', 'Recréase' not in out, out)
        out = env.daw('web-root')
        check('daw-web-root shows ~/html', out.split() == [str(html)], out)

        env.daw('prepare-devcontainer')
        check('prepare-devcontainer removes the Compose container',
              not run('docker', 'compose', '-p', env.compose_name, 'ps', '--all', '--quiet', 'backend', cwd=project).strip())
    finally:
        run('docker', 'rm', '-f', 'daw-test-old-web', check=False)
        env.down()


def repository(tmp):
    # Personal installs: the clone, with www/ inside and the project in ~/daw in the container.
    project = pathlib.Path(tmp) / 'repo/daw-dev'
    copy_repository(project)
    env = Env(project, project, 'repo')
    (project / 'compose.override.yaml').write_text(override('repo', (18190, 13416, 18191, 12232, 14210)))
    # Only in the copy: the repository Dev Container does not read the override, which here gives
    # the test its own container names and ports.
    config = project / '.devcontainer/devcontainer.json'
    text = config.read_text()
    assert text.count('"../compose.yaml", ') == 1, 'devcontainer.json changed: update the test'
    config.write_text(text.replace('"../compose.yaml", ', '"../compose.yaml", "../compose.override.yaml", '))
    try:
        env.daw('start')
        env.up()
        state = env.web()
        check('repository layout: the Dev Container replaces the daw-start container and mounts the project in ~/daw',
              state['devcontainer'] and state['mounts'].get('/home/ad/daw') == str(project)
              and state['mounts'].get('/var/www/html') == str(project / 'www'), state)
        opened = state['id']
        time.sleep(0.05)
        (project / '.devcontainer/compose.devcontainer.yaml').touch()
        env.up()
        check('repository layout: a change in .devcontainer/ recreates the Dev Container', env.web()['id'] != opened)
    finally:
        env.down()


def angular_classroom(tmp):
    # ~/.daw: the environment; ~/angular: the projects, with the definition of their Dev Container.
    home = pathlib.Path(tmp) / 'aula-ng/home'
    project, projects = home / '.daw', home / 'angular'
    copy_repository(project)
    shutil.copytree(CLASSROOM / 'angular', projects)
    (projects / 'app.txt').write_text('student work')
    env = Env(project, projects, 'aula-ng')
    (project / 'compose.override.yaml').write_text(
        override('aula-ng', (18200, 13426, 18201, 12242, 14220), angular=CLASSROOM_ANGULAR))
    key = project / 'docker/angular/ssh-key.pub'

    def inside(command):
        return run(devcontainer, 'exec', '--workspace-folder', str(projects), 'bash', '-c', command, cwd=projects)

    try:
        assert not key.exists()
        env.up()
        state = env.web('frontend')
        check('Angular: the Dev Container opens ~/angular without an SSH key or published ports',
              state['devcontainer'] and state['running'] and state['mounts'].get('/home/node/proxectos') == str(projects)
              and '/chave.pub' not in state['mounts'] and not state['ports'], state)
        opened = state['id']
        out = inside('pwd; whoami; cat app.txt; ng version 2>/dev/null; touch ~/kept')
        check('Angular: it opens in the projects folder, as node and with Angular CLI',
              out.startswith('/home/node/proxectos\nnode\nstudent work') and 'Angular CLI' in out, out)
        # VS Code forwards the port over IPv4. On 24-12-2026 ng serve and F5 listened only on [::1].
        out = inside("node -e \"require('net').createServer().listen(0,'localhost',function(){console.log(this.address().address);this.close()})\"")
        check('Angular: a server on localhost listens where VS Code forwards the port', out.strip() == '127.0.0.1', out)

        out = env.daw('start-frontend', check=False)
        state = env.web('frontend')
        check('Angular: daw-start-frontend keeps an open Dev Container and says how to use SSH',
              state['id'] == opened and state['running'] and 'pecha antes a xanela' in out and 'dispoñible' not in out, out)
        # Only its section: with the published image, the PHP ones need a user with uid 1000 (not in the CI).
        out = run('bash', 'scripts/check.sh', '--frontend', cwd=project, check=False)
        check('Angular: check.sh --frontend checks an open Dev Container without recreating it',
              env.web('frontend')['id'] == opened and 'frontend-c está aberto en Dev Containers' in out
              and 'frontend-c (Node v' in out, out)

        # What VS Code runs when the window closes: runServices, without the profile.
        run('docker', 'compose', '-p', env.compose_name, '-f', 'compose.yaml', '-f', 'compose.override.yaml',
            '-f', str(projects / '.devcontainer/compose.devcontainer.yaml'), 'stop', '-t', '0', 'frontend', cwd=project)
        check('Angular: closing the window stops only its container',
              not env.web('frontend')['running'] and env.web()['running'])

        key.write_text('ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMockKeyOnlyForTheTestsAAAAAAAAAAAAAAAAAAAAAAA test\n')
        env.daw('start-frontend')
        state = env.web('frontend')
        health = run('docker', 'inspect', '-f', '{{.State.Health.Status}}', state['id']).strip()
        check('Angular: afterwards, daw-start-frontend goes back to SSH with the same home and projects',
              not state['devcontainer'] and health == 'healthy' and state['ports'] == ['22/tcp', '4200/tcp']
              and run('docker', 'exec', state['id'], 'ls', '/home/node/kept', '/home/node/proxectos/app.txt').count('\n') == 2, state)

        env.up()
        state = env.web('frontend')
        check('Angular: the Dev Container replaces the SSH container',
              state['devcontainer'] and state['running'] and not state['ports'], state)
        run('docker', 'compose', '-p', env.compose_name, 'stop', '-t', '0', 'backend', cwd=project)
        check('Angular: closing the PHP window keeps the Angular Dev Container',
              env.web('frontend')['running'] and not env.web()['running'])
        out = env.daw('stop')
        check('Angular: daw-stop warns that VS Code loses the Dev Container',
              'frontend-c está aberto en Dev Containers' in out and 'backend-c está aberto' not in out
              and not env.web('frontend')['running'], out)
    finally:
        env.down()


def angular_repository(tmp):
    project = pathlib.Path(tmp) / 'repo-ng/daw-dev'
    copy_repository(project)
    env = Env(project, project / 'angular', 'repo-ng')
    (project / 'compose.override.yaml').write_text(override('repo-ng', (18210, 13436, 18211, 12252, 14230)))
    config = project / 'angular/.devcontainer/devcontainer.json'
    text = config.read_text()
    assert text.count('"../../compose.yaml", ') == 1, 'devcontainer.json changed: update the test'
    config.write_text(text.replace('"../../compose.yaml", ', '"../../compose.yaml", "../../compose.override.yaml", '))
    try:
        env.up()
        state = env.web('frontend')
        check('Angular, repository layout: the Dev Container opens the angular folder of the project',
              state['devcontainer'] and state['mounts'].get('/home/node/proxectos') == str(project / 'angular'), state)
        opened = state['id']
        env.up()
        check('Angular, repository layout: Dev Containers reuses its own current container', env.web('frontend')['id'] == opened)
        time.sleep(0.05)
        (project / 'angular/.devcontainer/compose.devcontainer.yaml').touch()
        env.up()
        check('Angular, repository layout: a change in .devcontainer/ recreates the Dev Container', env.web('frontend')['id'] != opened)
    finally:
        env.down()


with tempfile.TemporaryDirectory(prefix='daw-devcontainer-') as tmp, concurrent.futures.ThreadPoolExecutor() as pool:
    scenarios = [pool.submit(f, tmp) for f in (classroom, repository, angular_classroom, angular_repository)]
    concurrent.futures.wait(scenarios)
    for scenario in scenarios:
        scenario.result()
print('ALL DEV CONTAINER TESTS PASSED')
