[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$AppRoot)

$ErrorActionPreference = 'Stop'
$AppRoot = [System.IO.Path]::GetFullPath($AppRoot)
$services = @(
  @{ Name = 'SLLConsultELMSServer'; Wrapper = Join-Path $AppRoot 'services\ELMS-Server-Service.exe' },
  @{ Name = 'SLLConsultELMSDatabase'; Wrapper = Join-Path $AppRoot 'services\ELMS-Database-Service.exe' }
)

foreach ($item in $services) {
  $service = Get-Service -Name $item.Name -ErrorAction SilentlyContinue
  if (-not $service) { continue }
  if ($service.Status -ne 'Stopped') {
    Stop-Service -Name $item.Name -Force
    $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
  }
  if (Test-Path $item.Wrapper) {
    & $item.Wrapper uninstall
    if ($LASTEXITCODE -ne 0) { throw "Could not unregister service $($item.Name)." }
  } else {
    & "$env:SystemRoot\System32\sc.exe" delete $item.Name | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not remove stale service $($item.Name)." }
  }
}
