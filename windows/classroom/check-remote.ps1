#requires -Version 5.1
<#
.SYNOPSIS
Comproba WinRM e Veyon sen modificar os equipos. Por defecto, aula 34, equipos 1-35.
.EXAMPLE
.\check-remote.ps1 -Classroom 31 -Number 1 | Format-Table -AutoSize
#>
[CmdletBinding()]
param(
    [ValidateRange(1,254)][int]$Classroom = 34,
    [ValidateRange(1,35)][int[]]$Number = (1..35),
    # Por defecto, o de Get-DawDomain.
    [string]$Domain,
    [ValidateRange(200,10000)][int]$TimeoutMs = 2500
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'daw-classroom.psm1') -Force
if (-not $Domain) { $Domain = Get-DawDomain }
$pending = foreach ($n in $Number) {
    $address = (Get-DawComputer $Classroom $n $Domain).Address
    foreach ($port in 5985,5986,11100) {
        $client = New-Object System.Net.Sockets.TcpClient
        [pscustomobject]@{
            Number = $n; Address = $address; Port = $port
            Client = $client; Async = $client.BeginConnect($address, $port, $null, $null)
        }
    }
}
Start-Sleep -Milliseconds $TimeoutMs
$ports = @{}
foreach ($request in $pending) {
    $open = $false
    try {
        if ($request.Async.IsCompleted) { $request.Client.EndConnect($request.Async); $open = $true }
    } catch { } finally { $request.Client.Dispose() }
    $ports["$($request.Number):$($request.Port)"] = $open
}
foreach ($n in $Number) {
    $post = Get-DawComputer $Classroom $n $Domain
    $wsman = 'Sen resposta TCP'
    if ($ports["${n}:5985"]) {
        try { $null = Test-WSMan -ComputerName $post.Name -ErrorAction Stop; $wsman = 'WSMan responde' }
        catch { $wsman = $_.Exception.Message }
    }
    [pscustomobject]@{
        Computer = $post.Name; IP = $post.Address
        WinRM_HTTP = $ports["${n}:5985"]; WinRM_HTTPS = $ports["${n}:5986"]
        Veyon = $ports["${n}:11100"]; Diagnostico = $wsman
    }
}
