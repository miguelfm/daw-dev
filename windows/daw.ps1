# Sen param(...) nin [CmdletBinding()]: en powershell.exe -File, [CmdletBinding()] interpreta
# --db como -Debug e param(...) captura argumentos posicionais (ex. U6/tenda) antes de $args.
$Action = 'help'
$Distribution = 'Debian'
# Ruta absoluta dentro de Debian, ou ruta Windows da copia habitual.
$ProjectPath = $null
$LinuxUser = $null
$Open = $false
$Local = $false
$Wsl = $false
$Container = $false
$PackageDirectory = $null
$SkipVSCode = $false
# daw-activate: substitúe a distribución doutro paquete e borra todo o seu contido.
$Reinstall = $false
# daw-start*, daw-code*: abre igualmente unha conta da aula atrasada, para sacar o que haxa nela.
$Force = $false
$extraArgs = @()

$rawArgs = @($args)
$i = 0
while ($i -lt $rawArgs.Count) {
    $raw = $rawArgs[$i]
    $a = [string]$raw
    $name = $a.ToLowerInvariant()
    $inlineVal = $null
    $hasColon = $false
    if ($a -match '^(-[A-Za-z]+):(.*)$') {
        $name = $Matches[1].ToLowerInvariant()
        $hasColon = $true
        if ($Matches[2].Length -gt 0) { $inlineVal = $Matches[2] }
    }
    if ($Action -eq 'laravel-new' -and $name -notin @('-distribution', '-projectpath', '-linuxuser')) {
        $extraArgs = @($rawArgs[$i..($rawArgs.Count - 1)] | ForEach-Object { [string]$_ })
        break
    }
    $readNext = {
        if ($null -ne $inlineVal) { return $inlineVal }
        $script:i++
        if ($script:i -lt $rawArgs.Count) { return $rawArgs[$script:i] }
        return $null
    }
    $readSwitch = {
        if (-not $hasColon) { return $true }
        $v = & $readNext
        if ($v -is [bool]) { return $v }
        return ([string]$v -notin @('0', 'false', '$false', ''))
    }
    switch ($name) {
        '-action'           { $v = & $readNext; if ($null -ne $v) { $Action = [string]$v } }
        '-distribution'     { $v = & $readNext; if ($null -ne $v) { $Distribution = [string]$v } }
        '-projectpath'      { $v = & $readNext; if ($null -ne $v) { $ProjectPath = [string]$v } }
        '-linuxuser'        { $v = & $readNext; if ($null -ne $v) { $LinuxUser = [string]$v } }
        '-packagedirectory' { $v = & $readNext; if ($null -ne $v) { $PackageDirectory = [string]$v } }
        '-open'             { $Open = & $readSwitch }
        '-local'            { $Local = & $readSwitch }
        '-wsl'              { $Wsl = & $readSwitch }
        '-container'        { $Container = & $readSwitch }
        '-skipvscode'       { $SkipVSCode = & $readSwitch }
        '-reinstall'        { $Reinstall = & $readSwitch }
        '-force'            { $Force = & $readSwitch }
        default {
            if ($i -eq 0 -and -not $a.StartsWith('-')) { $Action = $a }
            else { $extraArgs += $a }
        }
    }
    $i++
}
if ($LinuxUser -and $LinuxUser -notmatch '^[a-z_][a-z0-9_-]*$') {
    throw "Invalid LinuxUser: $LinuxUser"
}

$ErrorActionPreference = 'Stop'
# Ruta literal: a variable ProgramData non existe fóra de Windows (probas en Linux).
$classroomPackage = if ($env:DAW_PACKAGE_DIR) { $env:DAW_PACKAGE_DIR } else { 'C:\ProgramData\DAW-Dev' }
if (-not $ProjectPath) { $ProjectPath = Split-Path -Parent $PSScriptRoot }
$wslArgs = @('-d', $Distribution)
if ($LinuxUser) { $wslArgs += @('-u', $LinuxUser) }
# Angular (DWCC): imaxe publicada e, na aula, copia no paquete para cargala sen Internet.
# Ata o 27-11-2026 a imaxe era dwcc-angular:22: un paquete anterior trae ese arquivo, e
# scripts/daw.sh renomea a imaxe anterior que xa estea na distribución.
$angularImages = @('ghcr.io/miguelfm/daw-angular:22', 'ghcr.io/miguelfm/dwcc-angular:22')
$angularArchive = if ($env:DAW_ANGULAR_ARCHIVE) { $env:DAW_ANGULAR_ARCHIVE } else {
    @("$classroomPackage\daw-angular.tar.gz", "$classroomPackage\dwcc-angular.tar.gz") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
# Documentación sen conexión (daw-doc): na aula, as tres imaxes van no paquete.
$docImages = [ordered]@{
    'ghcr.io/miguelfm/daw-doc-php:en' = 'daw-doc-php.tar.gz'
    'ghcr.io/miguelfm/daw-doc-devdocs:latest' = 'daw-doc-devdocs.tar.gz'
    'ghcr.io/miguelfm/daw-doc-laravel:13.x' = 'daw-doc-laravel.tar.gz'
}
$docArchiveDirectory = if ($env:DAW_DOC_ARCHIVES) { $env:DAW_DOC_ARCHIVES } else { $classroomPackage }

function Get-AngularSshPort {
    $envLines = @()
    if ($ProjectPath.StartsWith('/')) {
        try {
            $envLines = @(& wsl.exe @wslArgs --cd $ProjectPath --exec sh -c 'test -f .env && cat .env 2>/dev/null || true')
            if ($LASTEXITCODE -ne 0) { $envLines = @() }
        } catch { $envLines = @() }
    } else {
        $envFile = Join-Path $ProjectPath '.env'
        if (Test-Path -LiteralPath $envFile -PathType Leaf) {
            $envLines = @(Get-Content -LiteralPath $envFile -Encoding UTF8)
        }
    }
    $port = '2222'
    foreach ($line in $envLines) {
        $trimmed = ([string]$line).Trim()
        if ($trimmed -match '^ANGULAR_SSH_PORT=(.+)$') {
            $raw = $Matches[1].Trim().Trim('"', "'")
            $candidate = ($raw -split ':')[-1]
            if ($candidate -match '^\d+$') { $port = $candidate }
        }
    }
    return $port
}

function Initialize-AngularKey([string]$Port = '2222') {
    # Chave da conta de Windows e bloque dwcc-angular de ~/.ssh/config con known_hosts propio.
    $sshDir = if ($env:DAW_SSH_DIR) { $env:DAW_SSH_DIR } else { Join-Path $HOME '.ssh' }
    New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
    $key = Join-Path $sshDir 'dwcc_angular'
    if (-not (Test-Path -LiteralPath "$key.pub")) {
        if (Test-Path -LiteralPath $key) { throw "$key exists without $key.pub. Rename it and try again." }
        $keygen = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
        if (-not $keygen) { throw 'The Windows OpenSSH client (ssh-keygen) is not installed.' }
        # Argumentos nunha soa cadea: -N "" (sen frase de paso) chega igual en PowerShell 5.1 e 7.
        $keyArgs = '-q -t ed25519 -N "" -C dwcc-angular -f "' + $key + '"'
        $p = Start-Process -FilePath $keygen.Source -ArgumentList $keyArgs -NoNewWindow -Wait -PassThru
        if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath "$key.pub")) { throw 'ssh-keygen could not create the dwcc_angular key.' }
    }
    $config = Join-Path $sshDir 'config'
    $text = if (Test-Path -LiteralPath $config) { [IO.File]::ReadAllText($config) } else { '' }
    $identity = if ($env:DAW_SSH_DIR) { '"' + $key + '"' } else { '~/.ssh/dwcc_angular' }
    $knownHostsPath = Join-Path (Join-Path $sshDir 'known_hosts.d') 'dwcc-angular'
    $knownHosts = if ($env:DAW_SSH_DIR) { '"' + $knownHostsPath + '"' } else { '~/.ssh/known_hosts.d/dwcc-angular' }
    $nl = "`r`n"
    $begin = '# >>> DAW DEV ANGULAR >>>'
    $end = '# <<< DAW DEV ANGULAR <<<'
    $block = "$begin$nl" +
        "Host dwcc-angular$nl" +
        "    HostName 127.0.0.1$nl" +
        "    Port $Port$nl" +
        "    User node$nl" +
        "    IdentityFile $identity$nl" +
        "    IdentitiesOnly yes$nl" +
        "    HostKeyAlias dwcc-angular$nl" +
        "    UserKnownHostsFile $knownHosts$nl" +
        "$end$nl"
    $markerPattern = '(?s)' + [regex]::Escape($begin) + '\r?\n.*?' + [regex]::Escape($end) + '\r?\n?'
    $updated = $text
    if ([regex]::IsMatch($text, $markerPattern)) {
        $updated = [regex]::Replace($text, $markerPattern, { param($m) $block }, 1)
    } elseif ($text -match '(?im)^\s*Host\s+dwcc-angular\s*$') {
        # Actualiza un bloque anterior xerado por daw.ps1 (sen marcadores), respectando configuracións propias.
        $lines = @($text -split '\r?\n')
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '(?i)^\s*Host\s+dwcc-angular\s*$') {
                $j = $i + 1
                while ($j -lt $lines.Count) {
                    $s = $lines[$j].Trim()
                    if ($s -and -not $s.StartsWith('#') -and $s -match '(?i)^(Host|Match)\s+') { break }
                    $j++
                }
                $endIdx = $j
                while ($endIdx -gt ($i + 1) -and (-not $lines[$endIdx - 1].Trim() -or $lines[$endIdx - 1].TrimStart().StartsWith('#'))) {
                    $endIdx--
                }
                $section = ($lines[$i..($endIdx - 1)] -join "`n")
                if ($section -match '(?im)^\s*HostName\s+127\.0\.0\.1\s*$' -and
                    $section -match '(?im)^\s*User\s+node\s*$' -and
                    $section -match '(?im)^\s*IdentityFile\s+.*dwcc_angular"?\s*$') {
                    $before = if ($i -gt 0) { ($lines[0..($i - 1)] -join $nl) + $nl } else { '' }
                    $after = if ($endIdx -lt $lines.Count) { ($lines[$endIdx..($lines.Count - 1)] -join $nl) } else { '' }
                    $updated = $before + $block + $after
                }
                break
            }
        }
    } else {
        if ($text -and -not $text.EndsWith("`n")) { $updated = $text + $nl + $block }
        else { $updated = $text + $block }
    }
    if ($updated -cne $text -or -not (Test-Path -LiteralPath $config)) {
        [IO.File]::WriteAllText($config, $updated, (New-Object Text.UTF8Encoding($false)))
    }
    ([IO.File]::ReadAllText("$key.pub")).Trim()
}

function Sync-AngularHostKey([string]$HostKey) {
    if ($HostKey.Trim() -notmatch '^(ssh-ed25519)\s+([A-Za-z0-9+/=]+)(\s.*)?$') {
        throw 'Unexpected format of the frontend SSH host key.'
    }
    $sshDir = if ($env:DAW_SSH_DIR) { $env:DAW_SSH_DIR } else { Join-Path $HOME '.ssh' }
    $knownDir = Join-Path $sshDir 'known_hosts.d'
    New-Item -ItemType Directory -Force -Path $knownDir | Out-Null
    $knownFile = Join-Path $knownDir 'dwcc-angular'
    $entry = "dwcc-angular $($Matches[1]) $($Matches[2])`n"
    [IO.File]::WriteAllText($knownFile, $entry, (New-Object Text.UTF8Encoding($false)))
}

function Get-DawWslDevContainerUri([string]$HostPath, [string]$LinuxWorkspacePath, [string]$ContainerWorkspaceFolder) {
    $cleanWorkspace = $LinuxWorkspacePath.TrimEnd('/')
    $cleanContainer = if ($ContainerWorkspaceFolder) { $ContainerWorkspaceFolder.TrimEnd('/') } else { $cleanWorkspace }
    $workspace = [ordered]@{
        hostPath = $HostPath
        localDocker = $false
        configFile = [ordered]@{
            '$mid' = 1
            path = "$cleanWorkspace/.devcontainer/devcontainer.json"
            scheme = 'vscode-fileHost'
        }
    }
    $json = ConvertTo-Json -InputObject $workspace -Depth 4 -Compress
    $authority = [BitConverter]::ToString([Text.Encoding]::UTF8.GetBytes($json)).Replace('-', '').ToLowerInvariant()
    $path = ($cleanContainer -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
    "vscode-remote://dev-container+$authority$path"
}

function Get-DawDevContainerCommand([string]$CodeExe, [string]$CodeCommand) {
    $extensions = if ($env:DAW_VSCODE_EXTENSIONS_DIR) { $env:DAW_VSCODE_EXTENSIONS_DIR } else { Join-Path $env:USERPROFILE '.vscode\extensions' }
    $extension = Get-ChildItem -LiteralPath $extensions -Directory -Filter 'ms-vscode-remote.remote-containers-*' -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'dev-containers-user-cli\bin\devcontainer.cmd') -PathType Leaf } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $extension) { throw 'The Dev Containers extension is required for daw-code -Container.' }
    $cliLine = [regex]::Match([IO.File]::ReadAllText($CodeCommand), '%~dp0([^"%]*?resources\\app\\out\\cli\.js)')
    if (-not $cliLine.Success) { throw 'Could not determine the current VS Code app directory.' }
    $cliPath = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $CodeCommand) $cliLine.Groups[1].Value))
    if (-not (Test-Path -LiteralPath $cliPath -PathType Leaf)) { throw 'The current VS Code CLI was not found.' }
    $appRoot = Split-Path -Parent (Split-Path -Parent $cliPath)
    # The official Dev Containers CLI reads these files next to its Windows shim.
    # Keep a DAW-specific shim so the extension's usual CLI is left to VS Code.
    $directory = Join-Path $env:APPDATA 'Code\User\globalStorage\ms-vscode-remote.remote-containers\daw-cli-bin'
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $metadata = @{
        'vscode-app-root' = $appRoot
        'vscode-path' = $CodeExe
        'vscode-quality' = 'stable'
        'remote-containers-path' = $extension.FullName
    }
    foreach ($entry in $metadata.GetEnumerator()) {
        [IO.File]::WriteAllText((Join-Path $directory $entry.Key), $entry.Value, (New-Object Text.UTF8Encoding($false)))
    }
    $shim = Join-Path $directory 'devcontainer.cmd'
    Copy-Item -LiteralPath (Join-Path $extension.FullName 'dev-containers-user-cli\bin\devcontainer.cmd') -Destination $shim -Force
    return $shim
}

function Initialize-DawCodeCache([string]$CodeExe, [switch]$ForContainer) {
    # Na aula, o paquete leva o VS Code Server do commit dos postos: evita descargalo
    # (e os timeouts da rede) en Remote - WSL e en Dev Containers. Noutros equipos non hai paquete.
    $module = Join-Path $classroomPackage 'daw-classroom.psm1'
    if (-not (Test-Path -LiteralPath $module -PathType Leaf)) { return }
    try {
        Import-Module $module -Force
        $result = Initialize-DawCodeServer -Distribution $Distribution -Code $CodeExe -PackageDirectory $classroomPackage -ForContainer:$ForContainer
        if ($result.Status -eq 'Missing') {
            Write-Warning "The classroom package has no VS Code Server for commit $($result.Commit); VS Code will download it."
        }
    } catch {
        Write-Warning "Could not prepare the classroom VS Code Server: $($_.Exception.Message)"
    }
}

function Get-DawPackageImageSha256([string]$ArchivePath) {
    if (-not $ArchivePath) { return $null }
    $dir = Split-Path -Parent $ArchivePath
    $leaf = Split-Path -Leaf $ArchivePath
    $manifestPath = Join-Path $dir 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return $null }
    try {
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($manifest -and $manifest.PSObject.Properties['Images']) {
            $entry = @($manifest.Images | Where-Object { $_.File -ieq $leaf }) | Select-Object -First 1
            if ($entry -and $entry.Sha256 -match '^[0-9a-fA-F]{64}$') { return $entry.Sha256.ToLowerInvariant() }
        }
    } catch { }
    return $null
}

function Sync-DawPackageImage([string[]]$ImageNames, [string]$ArchivePath, [string]$StampName, [string]$Label) {
    if (-not $ArchivePath -or -not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) { return }
    $expectedSha = Get-DawPackageImageSha256 $ArchivePath
    $stampFile = if ($expectedSha -and $ProjectPath.StartsWith('/')) { $ProjectPath.TrimEnd('/') + "/.daw-image-$StampName.sha256" } else { '' }
    # A redirección vai en sh: en PowerShell 5.1, redirixir stderr dun programa con Stop é un erro.
    # Sen aspas dobres dentro de sh -c: PowerShell 5.1 bárreas ao chamar wsl.exe e truncaría o script
    # (ou convertería "%s\n" en %sn). Con IFS= e set -f, os parámetros sen aspas non se parten.
    # Se falta a imaxe ou cambiou o SHA256 no manifesto do paquete, recárgase sen Internet.
    $check = 'IFS=; set -f; found=0; for img; do docker image inspect $img >/dev/null 2>&1 && { found=1; break; }; done; test $found = 1 && { case $DAW_STAMP_SHA in '''') exit 0 ;; esac; test -f $DAW_STAMP_FILE && read -r got < $DAW_STAMP_FILE 2>/dev/null && test x$got = x$DAW_STAMP_SHA; }'
    & wsl.exe @wslArgs --exec env "DAW_STAMP_FILE=$stampFile" "DAW_STAMP_SHA=$expectedSha" sh -c $check sh @ImageNames
    if ($LASTEXITCODE -eq 0) { return }
    Write-Output "Loading $Label from the classroom package..."
    $linuxArchive = ((& wsl.exe @wslArgs --exec wslpath -u $ArchivePath) -join '').Trim()
    & wsl.exe @wslArgs --exec docker load -i $linuxArchive
    if ($LASTEXITCODE -ne 0) { throw "Could not load $Label." }
    if ($stampFile) {
        & wsl.exe @wslArgs --exec sh -c "IFS=; set -f; printf '%s\n' `$1 > `$2" sh $expectedSha $stampFile
    }
}

function Show-DawOtherWslWarning([string]$CurrentDistribution) {
    # En WSL2 todas as distribucións da conta comparten núcleo e rede: se hai outra con
    # Docker propio en marcha (como DebianDWCC), http://localhost/ pode deixar de responder.
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $running = @(& wsl.exe -l -q --running 2>$null | ForEach-Object { ([string]$_ -replace "`0", '').Trim() } | Where-Object { $_ })
        if ($LASTEXITCODE -ne 0) { return }
        $others = @($running | Where-Object { $_ -ine $CurrentDistribution -and $_ -notmatch '^docker-desktop(-data)?$' })
        if ($others.Count -gt 0) {
            Write-Warning ("Hai outra distribución WSL en marcha ($($others -join ', ')). Se ten Docker propio, http://localhost/ pode deixar de responder: pecha VS Code e executa 'wsl --shutdown' antes de volver arrancar.")
        }
    } catch { }
    finally {
        $ErrorActionPreference = $previousPreference
    }
}

function Wait-DawDocker {
    # systemd pode estar rematando o arranque de Docker cando WSL acaba de abrir.
    & wsl.exe @wslArgs --exec bash -c 'for i in {1..30}; do docker info >/dev/null 2>&1 && exit 0; sleep 1; done; exit 1'
    if ($LASTEXITCODE -ne 0) { throw 'Docker did not start in WSL. Ask the teacher to check the Docker service.' }
}

function Test-DawAccountCurrent {
    # Na aula, a conta ten que ter o que trae o paquete do equipo: senón, arrancaría os contedores e a
    # configuración anteriores coma se fosen os novos. Se non o ten, di que facer e devolve $false. Sen
    # paquete, ou cunha distribución que non saíu del (unha instalación persoal), non hai que comparar.
    $module = "$classroomPackage\daw-classroom.psm1"
    if (-not (Test-Path -LiteralPath $module -PathType Leaf)) { return $true }
    try {
        Import-Module $module -Force
        if (-not (Get-Command Get-DawAccountStatus -ErrorAction SilentlyContinue)) { return $true }
        $account = Get-DawAccountStatus -Distribution $Distribution -PackageDirectory $classroomPackage
    } catch {
        Write-Warning "Non se puido comprobar se DAW Dev está ao día nesta conta: $($_.Exception.Message)"
        return $true
    }
    if ($account.Current -or -not $account.Activated) { return $true }
    if ($account.OtherPackage) {
        $activate = if ($account.ReplaceAccounts) { 'daw-activate' } else { 'daw-activate -Reinstall' }
        Write-Host 'Esta conta ten unha versión anterior de DAW Dev: este equipo xa ten a nova.' -ForegroundColor Yellow
        Write-Host '1. Garda fóra de WSL o que queiras conservar: daw-web-root -Open abre o código; daw-start-all -Force arranca as bases de datos, para exportalas.'
        Write-Host "2. Executa $activate`: BORRA todo o que hai agora en WSL (código, datos e bases de datos) e instala a versión nova."
    } else {
        Write-Host "DAW Dev non está ao día nesta conta. Falta: $($account.Behind -join ', ')." -ForegroundColor Yellow
        Write-Host 'Executa daw-activate e repite a orde. Tarda uns minutos, e conserva o teu código e as túas bases de datos.'
    }
    return $false
}

# Repón os lanzadores daw-* que falten e o PATH, sen tocar os existentes: unha instalación
# anterior recibe así as ordes novas (como daw-activate) ao usar calquera delas.
$launcherInstaller = Join-Path $PSScriptRoot 'install-daw-commands.ps1'
if ($env:USERPROFILE -and -not $env:DAW_SKIP_LAUNCHER_REPAIR -and (Test-Path -LiteralPath $launcherInstaller -PathType Leaf)) {
    $repairArgs = @{ Distribution = $Distribution; Repair = $true }
    if ($ProjectPath.StartsWith('/')) { $repairArgs.LinuxProjectPath = $ProjectPath }
    if ($LinuxUser) { $repairArgs.LinuxUser = $LinuxUser }
    try { & $launcherInstaller @repairArgs | Out-Null }
    catch { Write-Warning "Could not restore the missing daw-* launchers: $($_.Exception.Message)" }
}

# As ordes que arrancan ou abren a contorna, ou que borran un proxecto. As demais (parar, ver o
# estado, abrir os ficheiros...) funcionan sempre: fan falta para gardar o traballo antes de activar.
if (-not $Force -and $Action -match '^(start|code|laravel-new|remove)' -and -not ($Action -eq 'laravel-new' -and @($extraArgs) -match '^(-h|--help)$') -and -not (Test-DawAccountCurrent)) { exit 1 }

$dawAction = $null
switch ($Action.ToLowerInvariant()) {
    { $_ -in 'help', '--help' } {
        Write-Output 'Usage: daw-start | daw-start-all | daw-start-db | daw-start-frontend | daw-start-doc'
        Write-Output '       daw-stop | daw-stop-all | daw-stop-doc | daw-status | daw-logs'
        Write-Output '       daw-code | daw-code-frontend | daw-code-pfc [name] | daw-remove-pfc [name]'
        Write-Output '       daw-shell | daw-wsl-shell | daw-laravel-new | daw-web-root [-Open] | daw-activate | daw-help'
        Write-Output '  daw-activate: install or update the classroom setup from its deployed package.'
        Write-Output '                -Reinstall replaces a distribution from another package and deletes all its files.'
        Write-Output '                In the classroom, daw-start* and daw-code* ask for it when this account is out of date;'
        Write-Output '                add -Force to open it anyway and take your work out.'
        Write-Output '  daw-start: start only the backend (PHP and Apache) without starting dependencies.'
        Write-Output '  daw-start-all: start backend, db (MariaDB) and db-admin (phpMyAdmin).'
        Write-Output '  daw-start-db: start MariaDB and the backend together.'
        Write-Output '  daw-start-frontend: start the frontend (Angular); connect VS Code by SSH to dwcc-angular.'
        Write-Output '  daw-start-angular: alias for daw-start-frontend.'
        Write-Output '  daw-start-doc: start the offline docs: PHP (8080), web: HTML, HTTP and CSS (5042) and Laravel (8088).'
        Write-Output '  Other running containers are left running.'
        Write-Output '  daw-stop: stop DAW Dev containers, frontend and docs included, without deleting data.'
        Write-Output '  daw-stop-all: stop all containers: backend, db, db-admin, frontend and docs.'
        Write-Output '  daw-stop-doc: stop only the offline documentation containers.'
        Write-Output '  daw-status: show names, status and ports, including stopped containers.'
        Write-Output '  daw-logs: follow container logs; press Ctrl+C to exit.'
        Write-Output '  daw-shell: open Bash in the backend (Apache and PHP) as user ad.'
        Write-Output '  daw-web-shell: alias for daw-shell.'
        Write-Output '  daw-wsl-shell: open the WSL distribution at your home (html, data, angular) or project, without starting Docker.'
        Write-Output '  daw-laravel-new: create a Laravel project inside backend (--css, --db, --api).'
        Write-Output '  daw-code: open the project directly in its PHP Dev Container (-Container is an alias).'
        Write-Output '  daw-code -Wsl: open the project in VS Code via Remote - WSL without the Dev Container.'
        Write-Output '  daw-code -Local: edit in Windows without VS Code Server or Dev Container.'
        Write-Output '  daw-code-frontend: open the Angular projects directly in their Dev Container, without SSH.'
        Write-Output '                     Also accepts -Wsl and -Local.'
        Write-Output '  daw-code-angular: alias for daw-code-frontend.'
        Write-Output '  daw-code-pfc [name]: open the final project, with Laravel and Angular in one window.'
        Write-Output '                     If there is none, it asks for a name and creates it in the web root.'
        Write-Output '                     Also accepts -Wsl and -Local.'
        Write-Output '  daw-remove-pfc [name]: delete a final project: its folder, database and container.'
        Write-Output '                     It shows what it will delete and asks for confirmation.'
        Write-Output '  daw-web-root: show the Windows and WSL paths to the Apache web root.'
        Write-Output '                Add -Open to open the Windows path in File Explorer.'
        Write-Output '  daw-www: show only the Windows path (also accepts -Open).'
        Write-Output '  Containers: backend-c, db-c, db-admin-c, frontend-c, pfc-c, doc-php-c, doc-web-c and doc-laravel-c.'
        exit 0
    }
    'activate' {
        $package = if ($PackageDirectory) { $PackageDirectory } else { $classroomPackage }
        $activator = Join-Path $package 'activate.ps1'
        if (-not (Test-Path -LiteralPath $activator -PathType Leaf)) {
            throw "The classroom package has not been deployed to $package."
        }
        & $activator -Distribution $Distribution -Reinstall:$Reinstall -SkipVSCode:$SkipVSCode -NoPause
        exit $LASTEXITCODE
    }
    { $_ -in 'code', 'code-frontend', 'code-angular', 'code-pfc' } {
        # daw-code abre o código web no backend; daw-code-frontend, os proxectos de Angular no
        # frontend; daw-code-pfc, o proxecto de fin de ciclo, con Laravel e Angular, en pfc.
        $codeService = if ($_ -eq 'code') { 'backend' } elseif ($_ -eq 'code-pfc') { 'pfc' } else { 'frontend' }
        $codeFrontend = $codeService -eq 'frontend'
        $codePfc = $codeService -eq 'pfc'
        if (($Local -and $Container) -or ($Local -and $Wsl) -or ($Wsl -and $Container)) {
            throw 'Choose only one of -Container, -Wsl or -Local.'
        }
        if ($Wsl -and -not $ProjectPath.StartsWith('/')) {
            throw '-Wsl requires a project inside WSL.'
        }
        $codeCmd = if ($env:DAW_CODE_CMD) { $env:DAW_CODE_CMD } else { 'C:\Program Files\Microsoft VS Code\bin\code.cmd' }
        if (-not (Test-Path -LiteralPath $codeCmd -PathType Leaf)) {
            $command = Get-Command code.cmd -ErrorAction SilentlyContinue
            if (-not $command) { throw 'Non se atopou VS Code no equipo.' }
            $codeCmd = $command.Source
        }
        $codeExe = Join-Path (Split-Path -Parent (Split-Path -Parent $codeCmd)) 'Code.exe'
        if (-not (Test-Path -LiteralPath $codeExe -PathType Leaf)) { throw 'Non se atopou Code.exe.' }

        $targetPath = $ProjectPath
        $workspacePath = $ProjectPath
        $useWslRemote = $ProjectPath.StartsWith('/') -and -not $Local
        # Fóra do contedor non hai Node nin Angular CLI: sen el, daw-code-frontend e daw-code-pfc non
        # abren outra cousa.
        $explicitContainer = $Container -or $codeFrontend -or $codePfc
        $extensionError = if ($codeFrontend) {
            'The Dev Containers extension is required for daw-code-frontend. Without it, connect by SSH: daw-start-frontend.'
        } elseif ($codePfc) { 'The Dev Containers extension is required for daw-code-pfc.'
        } else { 'The Dev Containers extension is required for daw-code -Container.' }
        $openContainer = -not $Local -and -not $Wsl
        $extensions = if ($env:DAW_VSCODE_EXTENSIONS_DIR) { $env:DAW_VSCODE_EXTENSIONS_DIR } else { Join-Path $env:USERPROFILE '.vscode\extensions' }
        if ($ProjectPath.StartsWith('/')) {
            & wsl.exe @wslArgs --exec test -d $ProjectPath
            if ($LASTEXITCODE -ne 0) { throw "The project directory is unavailable in ${Distribution}:$ProjectPath" }
        }
        if ($codePfc) {
            if ($openContainer -and -not (Get-ChildItem -LiteralPath $extensions -Directory -Filter 'ms-vscode-remote.remote-containers-*' -ErrorAction SilentlyContinue)) {
                throw $extensionError
            }
            Wait-DawDocker
            # Crea o proxecto a primeira vez, ou instala o que lle falta a un clonado. A ruta vén pola
            # saída normal; as mensaxes, e a pregunta do nome dun proxecto novo, pola de erros: vense na
            # consola segundo saen.
            $pfcName = @($extraArgs | Select-Object -First 1)
            $previousEncoding = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = [Text.Encoding]::UTF8
                $prepared = @(& wsl.exe @wslArgs --cd $ProjectPath --exec bash scripts/daw.sh prepare-pfc @pfcName)
                if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
                $workspacePath = ([string]$prepared[-1]).Trim()
                if (-not $ProjectPath.StartsWith('/')) {
                    $targetPath = ((& wsl.exe @wslArgs --exec wslpath -w $workspacePath) -join '').Trim()
                    if ($LASTEXITCODE -ne 0 -or -not $targetPath) { throw "Could not translate the project directory to a Windows path: $workspacePath" }
                }
            } finally {
                [Console]::OutputEncoding = $previousEncoding
            }
        }
        if ($ProjectPath.StartsWith('/')) {
            # Na aula, a contorna está en ~/.daw e o espazo de traballo de VS Code é o código web,
            # ~/html, coa súa configuración (.vscode e .devcontainer); o de Angular, ~/angular.
            if ($codeFrontend) {
                $workspacePath = ($ProjectPath.TrimEnd('/') -replace '/\.daw$', '') + '/angular'
            } elseif (-not $codePfc -and $ProjectPath.TrimEnd('/') -match '^(.*)/\.daw$') {
                $html = $Matches[1] + '/html'
                & wsl.exe @wslArgs --exec test -d "$html/.devcontainer"
                if ($LASTEXITCODE -eq 0) { $workspacePath = $html }
            }
            if ($workspacePath.Length -gt 1) { $workspacePath = $workspacePath.TrimEnd('/') }
            $targetPath = "\\wsl.localhost\$Distribution" + ($workspacePath -replace '/', '\')
        } elseif ($codeFrontend) {
            $targetPath = Join-Path $ProjectPath 'angular'
        }
        if ($openContainer) {
            if ($useWslRemote) {
                $extension = Get-ChildItem -LiteralPath $extensions -Directory -Filter 'ms-vscode-remote.remote-containers-*' -ErrorAction SilentlyContinue |
                    Select-Object -First 1
                if (-not $extension) {
                    if ($explicitContainer) { throw $extensionError }
                    Write-Warning 'Dev Containers extension not found; opening in WSL instead. Use -Wsl to skip this check.'
                    $openContainer = $false
                } else {
                    & wsl.exe @wslArgs --exec test -f "$workspacePath/.devcontainer/devcontainer.json"
                    if ($LASTEXITCODE -ne 0) {
                        if ($explicitContainer) { throw "devcontainer.json was not found in ${Distribution}:$workspacePath/.devcontainer" }
                        Write-Warning "devcontainer.json was not found in ${Distribution}:$workspacePath/.devcontainer; opening in WSL instead."
                        $openContainer = $false
                    } else {
                        Initialize-DawCodeCache $codeExe -ForContainer
                        Show-DawOtherWslWarning $Distribution
                        if ($codeFrontend) {
                            Wait-DawDocker
                            Sync-DawPackageImage -ImageNames $angularImages -ArchivePath $angularArchive -StampName 'angular' -Label 'the Angular image'
                        }
                        # Tamén o fai initializeCommand, pero desde Windows pode non chegar a WSL: retira o
                        # contedor que non teña a definición actual do Dev Container, que o reutilizaría.
                        & wsl.exe @wslArgs --cd $ProjectPath --exec bash scripts/daw.sh prepare-devcontainer $codeService
                        if ($LASTEXITCODE -ne 0) { Write-Warning "Could not check the $codeService container before opening the Dev Container." }
                        $rawConfig = & wsl.exe @wslArgs --exec cat "$workspacePath/.devcontainer/devcontainer.json"
                        $containerFolder = $workspacePath
                        if ($LASTEXITCODE -eq 0) {
                            try {
                                $configJson = ($rawConfig | Where-Object { $_ -notmatch '^\s*//' }) -join "`n" | ConvertFrom-Json
                                if ($configJson.workspaceFolder -and $configJson.workspaceFolder.StartsWith('/')) {
                                    $containerFolder = $configJson.workspaceFolder.TrimEnd('/')
                                }
                            } catch { }
                        }
                        # En WSL, a CLI de Dev Containers falla en VS Code >= 1.122 con rutas \\wsl.localhost
                        # (ERR_UNC_HOST_NOT_ALLOWED) e non pasa localDocker=false nin configFile: ábrese co URI directo.
                        $uri = Get-DawWslDevContainerUri -HostPath $targetPath -LinuxWorkspacePath $workspacePath -ContainerWorkspaceFolder $containerFolder
                        Start-Process -FilePath $codeExe -ArgumentList @('--folder-uri', $uri) -WorkingDirectory $env:USERPROFILE
                        exit 0
                    }
                }
            } else {
                $devConfig = Join-Path $targetPath '.devcontainer\devcontainer.json'
                $cliExtension = Get-ChildItem -LiteralPath $extensions -Directory -Filter 'ms-vscode-remote.remote-containers-*' -ErrorAction SilentlyContinue |
                    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'dev-containers-user-cli\bin\devcontainer.cmd') -PathType Leaf } |
                    Select-Object -First 1
                if (-not $cliExtension -or -not (Test-Path -LiteralPath $devConfig -PathType Leaf)) {
                    if ($explicitContainer) {
                        if (-not $cliExtension) { throw $extensionError }
                        throw "devcontainer.json was not found in $targetPath\.devcontainer"
                    }
                    Write-Warning 'Dev Containers extension or configuration not found; opening locally instead. Use -Local to skip this check.'
                    $openContainer = $false
                } else {
                    $devContainer = Get-DawDevContainerCommand $codeExe $codeCmd
                    # Tamén o fai initializeCommand, pero desde Windows pode non chegar a WSL: retira o
                    # contedor que non teña a definición actual do Dev Container, que o reutilizaría.
                    & wsl.exe @wslArgs --cd $ProjectPath --exec bash scripts/daw.sh prepare-devcontainer $codeService
                    if ($LASTEXITCODE -ne 0) { Write-Warning "Could not check the $codeService container before opening the Dev Container." }
                    & $devContainer open $targetPath --disable-telemetry
                    exit $LASTEXITCODE
                }
            }
        }
        if ($useWslRemote) { Initialize-DawCodeCache $codeExe }
        $codeArgs = if ($useWslRemote) {
            $path = ($workspacePath -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
            @('--folder-uri', "vscode-remote://wsl+$Distribution$path")
        } else {
            '"' + $targetPath + '"'
        }
        Start-Process -FilePath $codeExe -ArgumentList $codeArgs -WorkingDirectory $env:USERPROFILE
        exit 0
    }
    'wsl-shell' {
        # Na aula, o home (html, data e angular), non a contorna oculta en ~/.daw.
        $shellPath = if ($ProjectPath.TrimEnd('/') -match '^(.*)/\.daw$') { $Matches[1] } else { $ProjectPath }
        & wsl.exe @wslArgs --cd $shellPath
        exit $LASTEXITCODE
    }
    # Compose vai sempre por scripts/daw.sh do proxecto. Este script non nomea servizos, así que
    # vale tamén cun proxecto doutra versión, por exemplo antes ou despois dun UpdateProject.
    { $_ -in 'start', 'start-all', 'start-db', 'start-doc', 'stop', 'stop-all', 'stop-doc', 'status', 'logs', 'remove-pfc' } { $dawAction = $_ }
    { $_ -in 'start-frontend', 'start-angular' } { $dawAction = 'start-frontend' }
    'shell' { $dawAction = 'web-shell' }
    'laravel-new' { $dawAction = 'laravel-new' }
    { $_ -in 'web-root', 'www' } { }
    default { Write-Error "Unknown command: $Action. Use: daw-help"; exit 2 }
}

if ($ProjectPath.StartsWith('/')) {
    & wsl.exe @wslArgs --exec test -f ($ProjectPath.TrimEnd('/') + '/compose.yaml')
    if ($LASTEXITCODE -ne 0) { throw "compose.yaml was not found in ${Distribution}:$ProjectPath" }
} elseif (!(Test-Path -LiteralPath (Join-Path $ProjectPath 'compose.yaml'))) {
    throw "compose.yaml was not found in $ProjectPath"
}
$skipDockerWait = $dawAction -eq 'laravel-new' -and ($extraArgs.Count -eq 0 -or ($extraArgs.Count -eq 1 -and $extraArgs[0] -in @('-h', '--help')))
if (-not $skipDockerWait) { Wait-DawDocker }
if ($Action -in 'web-root', 'www') {
    $previousEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
        # As rutas en Linux, de scripts/daw.sh: le as montaxes do backend ou, sen contedor, Compose.
        $sources = @(& wsl.exe @wslArgs --cd $ProjectPath --exec bash scripts/daw.sh web-root | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        if (-not $sources) { throw 'The backend has no host directory mounted at /var/www/html.' }
        $paths = foreach ($source in ($sources | Select-Object -Unique)) {
            $windowsPath = & wsl.exe @wslArgs --exec wslpath -w $source
            if ($LASTEXITCODE -ne 0 -or -not $windowsPath) { throw "Could not translate the web directory to a Windows path: $source" }
            [pscustomobject]@{ Windows = $windowsPath; Debian = $source }
        }
    } finally {
        [Console]::OutputEncoding = $previousEncoding
    }
    foreach ($path in $paths) {
        Write-Output $path.Windows
        if ($Action -eq 'web-root') { Write-Output $path.Debian }
        if ($Open) { Invoke-Item -LiteralPath $path.Windows }
    }
    exit 0
}
if ($dawAction -eq 'start-frontend') {
    # A chave pública vai ao proxecto (docker/angular/ssh-key.pub); os proxectos, a angular/.
    $angularSshPort = Get-AngularSshPort
    $pub = Initialize-AngularKey -Port $angularSshPort
    if ($pub -notmatch '^(ssh-ed25519) ([A-Za-z0-9+/=]+)(\s.*)?$') { throw 'Unexpected format of dwcc_angular.pub.' }
    $keyType = $Matches[1]
    $keyBody = $Matches[2]
    if ($ProjectPath.StartsWith('/')) {
        # Tipo e chave como argumentos: unha canalización a wsl.exe pode engadir un BOM,
        # e sshd non recoñece entón a liña de authorized_keys.
        # Na aula (~/.daw), os proxectos de Angular van en ../angular, non en ~/.daw/angular.
        $angularDir = if ($ProjectPath.TrimEnd('/').EndsWith('/.daw')) { '../angular' } else { 'angular' }
        & wsl.exe @wslArgs --cd $ProjectPath --exec sh -c "IFS=; set -f; mkdir -p `$1 docker/angular && printf '%s %s\n' `$2 `$3 > docker/angular/ssh-key.pub" sh $angularDir $keyType $keyBody
        if ($LASTEXITCODE -ne 0) { throw 'Could not copy the public key to the project.' }
    } else {
        New-Item -ItemType Directory -Force -Path (Join-Path $ProjectPath 'angular'), (Join-Path $ProjectPath 'docker\angular') | Out-Null
        [IO.File]::WriteAllText((Join-Path $ProjectPath 'docker\angular\ssh-key.pub'), $pub + "`n", (New-Object Text.UTF8Encoding($false)))
    }
    Sync-DawPackageImage -ImageNames $angularImages -ArchivePath $angularArchive -StampName 'angular' -Label 'the Angular image'
}
if ($dawAction -eq 'start-doc') {
    foreach ($image in $docImages.Keys) {
        $archive = Join-Path $docArchiveDirectory $docImages[$image]
        $stampName = ($docImages[$image] -replace '\.tar\.gz$', '')
        Sync-DawPackageImage -ImageNames @($image) -ArchivePath $archive -StampName $stampName -Label $image
    }
}
if ($dawAction -in @('start', 'start-db', 'start-all', 'start-frontend', 'start-doc')) {
    Show-DawOtherWslWarning $Distribution
}
# scripts/daw.sh decide como arrancar cada servizo (por exemplo, non recrea un Dev Container
# aberto) e migra a .env e os servizos anteriores: a mesma lóxica en Linux e en Windows.
# DAW_SKIP_SSH_SETUP: a chave de Angular é a da conta de Windows, que xa se copiou.
& wsl.exe @wslArgs --cd $ProjectPath --exec env DAW_SKIP_SSH_SETUP=1 bash scripts/daw.sh $dawAction @extraArgs
$composeExitCode = $LASTEXITCODE
if ($composeExitCode -eq 2 -and $dawAction -eq 'start-frontend') {
    # Un proxecto anterior ao 27-11-2026, sen UpdateProject: o servizo chamábase angular.
    & wsl.exe @wslArgs --cd $ProjectPath --exec docker compose --profile angular up -d --wait --wait-timeout 300 angular
    $composeExitCode = $LASTEXITCODE
}
if ($composeExitCode -eq 0 -and $dawAction -eq 'start-frontend') {
    try {
        # A redirección vai en sh: en PowerShell 5.1, 2>$null con Stop converte stderr en erro.
        $hostKey = (& wsl.exe @wslArgs --cd $ProjectPath --exec sh -c 'bash scripts/daw.sh frontend-host-key 2>/dev/null' | Out-String).Trim()
        if ($LASTEXITCODE -eq 0 -and $hostKey) {
            Sync-AngularHostKey $hostKey
        }
    } catch {
        Write-Warning "Could not synchronize the frontend SSH host key: $($_.Exception.Message)"
    }
}
if ($composeExitCode -eq 0 -and $dawAction -in @('start', 'start-db', 'start-all', 'start-frontend', 'start-doc')) {
    # Un proceso WSL activo evita que Debian se peche cos contedores en marcha.
    Start-Process -FilePath 'wsl.exe' -WindowStyle Hidden -ArgumentList ($wslArgs + @(
        '--cd', ('"' + $ProjectPath + '"'),
        '--exec', 'bash', 'scripts/keep-alive.sh'
    )) | Out-Null
}
exit $composeExitCode
