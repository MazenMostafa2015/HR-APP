[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$AppRoot,
  [Parameter(Mandatory = $true)][string]$DataRoot,
  [int]$Port = 3000
)

$ErrorActionPreference = 'Stop'
$AppRoot = [System.IO.Path]::GetFullPath($AppRoot)
$serviceScript = Join-Path $AppRoot 'scripts\stop-services.ps1'
if (Test-Path $serviceScript) {
  & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $serviceScript -AppRoot $AppRoot
  if ($LASTEXITCODE -ne 0) { throw 'Service shutdown failed; the application files will not be removed.' }
}

$ruleName = 'SLL-Consult ELMS Server TCP ' + $Port
$rule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
if ($rule) { Remove-NetFirewallRule -DisplayName $ruleName }

Write-Host 'ELMS server services and firewall rule were removed.'
Write-Host "Persistent data was deliberately preserved at $DataRoot. Remove it manually only after taking any required backups."
