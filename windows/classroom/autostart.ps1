#requires -Version 5.1
# Só para aulas que optaron expresamente polo autoarranque (CopyPackage -AutoStart).
# Valida o paquete en cada inicio de sesión; un install-state.json antigo non o evita.
$ErrorActionPreference='Stop'
# activate.ps1 e non só install-user.ps1: sen os ficheiros do proxecto, a conta quedaría atrasada.
& (Join-Path $PSScriptRoot 'activate.ps1') -NoPause
