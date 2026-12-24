#requires -Version 5.1
<#
.SYNOPSIS
Instala DAW Dev na conta que o executa, sen elevación.
.DESCRIPTION
Retira primeiro a instalación anterior desta conta (distribución Debian do modelo DAW-Aula,
o seu estado e os seus lanzadores). Antes de eliminar unha distribución copia a súa raíz web
(WWW_DIR, ou ~/html) en Documentos\DAW-Dev-www-<data>-<distribución>, e despois copia ese
contido no ~/html da distribución nova. O resto do contido da distribución pérdese: o alumnado garda antes o que precise.
Unha distribución co mesmo paquete consérvase. Se procede doutro paquete, só se substitúe
con -Reinstall, que a elimina con todo o seu contido, ou se o docente despregou o paquete con
-ReplaceAccounts: daquela substitúese soa, e sen copiar nada. Nunca se elimina unha distribución
sen o marcador do modelo. SkipVSCode omite as extensións e o VS Code Server do paquete.
#>
[CmdletBinding()]
param(
    [string]$PackageDirectory,
    [ValidatePattern('^([a-zA-Z0-9._-]+)?$')][string]$Distribution,
    [ValidatePattern('^[a-fA-F0-9]{32}$')][string]$RequestId=([guid]::NewGuid().ToString('N')),
    [string]$ExpectedUserSid,
    [switch]$Reinstall,
    [switch]$SkipVSCode
)
$ErrorActionPreference='Stop'
# Con [CmdletBinding()] e -File, Windows PowerShell 5.1 deixa baleiro $PSScriptRoot nos valores por defecto.
if(-not $PackageDirectory){$PackageDirectory=$PSScriptRoot}
$env:WSL_UTF8='1'
Import-Module (Join-Path $PSScriptRoot 'daw-classroom.psm1') -Force
if(-not $Distribution){$Distribution=Get-DawDistribution}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$principal=New-Object Security.Principal.WindowsPrincipal($identity)
if($identity.IsSystem -or $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Executar como alumno sen elevación.'}
if($ExpectedUserSid -and $identity.User.Value -ne $ExpectedUserSid){throw 'Identidade incorrecta: non se iniciou a instalación.'}
$stateDir=Get-DawStateDirectory
$stateFiles=Get-DawStateFiles
$project=Get-DawLinuxProjectPath
New-Item -ItemType Directory -Path $stateDir -Force|Out-Null
$lock=[IO.File]::Open((Join-Path $stateDir $stateFiles.Lock),'OpenOrCreate','ReadWrite','None')
$statusPath=Join-Path $stateDir $stateFiles.Install
$status=[ordered]@{Schema=2;RequestId=$RequestId;User=$identity.Name;UserSid=$identity.User.Value;Distribution=$Distribution;Phase='Running';StartedUtc=[DateTime]::UtcNow.ToString('o');Success=$false;Error=$null;Removed=@();WebBackups=@();WebRestored=@();Imported=$false;CodeExtensions=@();CodeExtensionsError=$null;CodeServer=$null;PhpExtensions=@();CodeSettings=@();CodeSkipped=$SkipVSCode.IsPresent;Shortcut=$null;ProjectMoved=$false;LinksRemoved=@()}
$transcriptStarted=$false
try{
    Write-DawState $statusPath $status
    Start-Transcript -LiteralPath (Join-Path $stateDir $stateFiles.InstallLog) -Append|Out-Null
    $transcriptStarted=$true
    $manifest=Assert-DawPackage $PackageDirectory
    $status.ModelSha256=$manifest.Sha256
    # Unha copia que quedou sen restaurar nunha execución anterior restáurase ao final desta.
    $pendingRestore=Join-Path $stateDir $stateFiles.PendingRestore
    # -Reinstall copia sempre a raíz web, tamén cun paquete despregado con -ReplaceAccounts.
    $withoutBackup=(Test-DawPackageReplacement $manifest) -and -not $Reinstall
    $legacy=Remove-DawLegacyInstall -PendingRestore $pendingRestore -WithoutBackup:$withoutBackup
    $status.Removed=@($legacy.Removed)
    if($legacy.Backup){$status.WebBackups+=$legacy.Backup}
    $originPath=Join-Path $stateDir ($Distribution+'.sha256')
    $import=$true
    if($Distribution -in @(Get-DawDistributions)){
        if(-not(Test-DawModelMarker $Distribution)){throw "A distribución $Distribution non é de DAW Dev; conservouse. Indicar outro nome con -Distribution."}
        $origin=if(Test-Path -LiteralPath $originPath){(Get-Content -LiteralPath $originPath -Raw -Encoding UTF8).Trim()}else{''}
        $plan=Get-DawInstallPlan $origin $manifest -Reinstall:$Reinstall
        if($plan -eq 'Refuse'){throw "$Distribution procede doutro paquete. Gardar o traballo e repetir con -Reinstall, que a elimina."}
        elseif($plan -eq 'Keep'){$import=$false}
        else{
            if($plan -eq 'Discard'){Write-Output "A distribución $Distribution é dunha versión anterior: substitúese enteira, sen copiar o que ten, como indicou o docente."}
            else{
                # Tamén na ruta anterior do proxecto: unha conta pode non ter repetido a activación.
                $backup=Backup-DawWebRoot $Distribution (@($project)+@(Get-DawPreviousLinuxProjectPaths)) $pendingRestore
                if($backup){$status.WebBackups+=$backup}
            }
            Remove-DawDistribution $Distribution
            $status.Removed+="wsl:$Distribution"
        }
    }
    if($import){
        # Os rexistros da distribución que había non din nada da nova: ata que update-project.ps1 copie
        # os ficheiros do proxecto, a conta non está ao día (Get-DawAccountStatus).
        foreach($path in $originPath,(Join-Path $stateDir $stateFiles.Project)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
        # Os restos dunha importación que non chegou a rexistrarse.
        Remove-DawInstallDirectory $Distribution
        $installDir=Join-Path $env:LOCALAPPDATA "wsl\$Distribution"
        New-Item -ItemType Directory -Path $installDir|Out-Null
        Invoke-DawNative 'wsl.exe' @('--import',$Distribution,$installDir,(Join-Path $PackageDirectory $manifest.Image),'--version','2')|Out-Null
        if(-not(Test-DawModelMarker $Distribution)){throw 'A imaxe importada non ten o marcador do modelo.'}
        Set-Content -LiteralPath $originPath -Value $manifest.Sha256 -Encoding ASCII
        $status.Imported=$true
        # Un modelo anterior ao 27-11-2026 trae o proxecto en ~/daw (ou en ~/workspace).
        $status.ProjectMoved=Move-DawProjectDirectory $Distribution
        $settingsPath=ConvertTo-DawWslPath $Distribution "$(Get-DawLinuxWebPath)/.vscode/settings.json"
        if(Test-Path -LiteralPath $settingsPath){
            $text=[IO.File]::ReadAllText($settingsPath).Replace('"Debian"',('"'+$Distribution+'"'))
            [IO.File]::WriteAllText($settingsPath,$text,(New-Object Text.UTF8Encoding($false)))
        }
    }
    # A distribución que xa tiña a conta, co proxecto aínda en ~/daw (ou en ~/workspace).
    if(-not $import){$status.ProjectMoved=Move-DawProjectDirectory $Distribution}
    if($status.ProjectMoved){Write-Output "A contorna está agora en $project, e o código web en $(Get-DawLinuxWebPath)."}
    Invoke-DawNative 'wsl.exe' @('-d',$Distribution,'-u','ad','--exec','bash','-c','for i in {1..60}; do docker info >/dev/null 2>&1 && exit 0; sleep 1; done; exit 1')|Out-Null
    Invoke-DawNative 'wsl.exe' @('-d',$Distribution,'-u','ad','--cd',$project,'--exec','docker','compose','config','--quiet')|Out-Null
    $status.WebRestored=@(Restore-DawPendingWebRoot $Distribution $pendingRestore)
    foreach($backup in $status.WebRestored){Write-Output "Copiouse en $(Get-DawLinuxWebPath) o contido da raíz web anterior. A copia consérvase en $backup."}
    & (Join-Path $PackageDirectory 'install-daw-commands.ps1') -Distribution $Distribution -LinuxProjectPath $project -LinuxUser ad
    # Cos lanzadores xa na contorna actual, as ligazóns das rutas anteriores (~/daw, ~/workspace) sobran.
    $status.LinksRemoved=@(Remove-DawPreviousProjectLinks $Distribution)
    if(-not $SkipVSCode){
        # Dev Containers e WSL, do paquete ou do Marketplace. Sen elas non se abre o proxecto en VS Code,
        # pero o resto da contorna funciona: avísase, séguese e verify-user.ps1 compróbaas.
        try{$status.CodeExtensions=@(Install-DawCodeExtensions $PackageDirectory)}
        catch{
            $status.CodeExtensionsError=$_.Exception.Message
            Write-Warning "Non se instalaron as extensións de VS Code: $($_.Exception.Message) Repetir daw-activate cando haxa conexión."
        }
        # VS Code Server do paquete, para non descargalo na aula. É unha axuda: sen el, VS Code descárgao.
        try{
            $server=Initialize-DawCodeServer -Distribution $Distribution -Code (Find-DawCode) -PackageDirectory $PackageDirectory -ForContainer
            $status.CodeServer="$($server.Status) $($server.Commit)"
            if($server.Status -eq 'Missing'){Write-Warning "O paquete non ten VS Code Server para o commit $($server.Commit): VS Code descargarao."}
            # As extensións de PHP do paquete, en WSL e no volume do Dev Container, sen Internet.
            else{$status.PhpExtensions=@(Install-DawPackageCodeExtensions $Distribution $server.Commit $PackageDirectory)}
        }catch{
            $status.CodeServer="Error: $($_.Exception.Message)"
            Write-Warning "Non se preparou VS Code Server: $($_.Exception.Message)"
        }
        # Evita conexións en segundo plano a Microsoft (telemetría, actualizacións automáticas e Marketplace)
        # sen sobrescribir ningunha preferencia que o usuario xa teña configurada.
        try{$status.CodeSettings=@(Set-DawCodeUserSettings)}
        catch{Write-Warning "Non se aplicaron os axustes de VS Code: $($_.Exception.Message)"}
    }
    $status.Shortcut=New-DawShortcut $Distribution
    $status.Success=$true
    Write-Output "Instalación $RequestId comprobada. Código web: $(ConvertTo-DawWslPath $Distribution (Get-DawLinuxWebPath))"
}catch{$status.Error=$_.Exception.Message;throw}
finally{
    try{
        $status.Phase='Completed';$status.CheckedUtc=[DateTime]::UtcNow.ToString('o')
        Write-DawState $statusPath $status
    }finally{if($transcriptStarted){Stop-Transcript|Out-Null};$lock.Dispose()}
}
