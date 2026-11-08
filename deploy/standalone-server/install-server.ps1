[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$AppRoot,
  [Parameter(Mandatory = $true)][string]$DataRoot,
  [int]$Port = 3000,
  [int]$DatabasePort = 3307
)

$ErrorActionPreference = 'Stop'
$AppRoot = [System.IO.Path]::GetFullPath($AppRoot)
$DataRoot = [System.IO.Path]::GetFullPath($DataRoot)
$DatabaseServiceName = 'SLLConsultELMSDatabase'
$ServerServiceName = 'SLLConsultELMSServer'
$DatabaseDirectory = Join-Path $DataRoot 'database'
$StorageDirectory = Join-Path $DataRoot 'storage'
$LogDirectory = Join-Path $DataRoot 'logs'
$EnvironmentFile = Join-Path $DataRoot '.env'
$RootPasswordFile = Join-Path $DataRoot 'database-root-password.txt'
$NodeExe = Join-Path $AppRoot 'node\node.exe'
$MariaRoot = Join-Path $AppRoot 'database\mariadb-11.8.9-winx64'
$MariaBin = Join-Path $MariaRoot 'bin'
$MariaInstallDb = Join-Path $MariaBin 'mariadb-install-db.exe'
$MariaClient = Join-Path $MariaBin 'mariadb.exe'
$ServiceDirectory = Join-Path $AppRoot 'services'
$DatabaseWrapper = Join-Path $ServiceDirectory 'ELMS-Database-Service.exe'
$ServerWrapper = Join-Path $ServiceDirectory 'ELMS-Server-Service.exe'

function Write-Utf8NoBom([string]$Path, [string]$Content) {
  $encoding = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function New-RandomHex([int]$ByteCount) {
  $bytes = New-Object byte[] $ByteCount
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
  return ([System.BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
}

function ConvertTo-XmlText([string]$Text) {
  return [System.Security.SecurityElement]::Escape($Text)
}

function Set-RestrictedDataAcl([string]$Path) {
  & "$env:SystemRoot\System32\icacls.exe" $Path '/inheritance:r' '/grant:r' '*S-1-5-19:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '/T' '/C' | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Could not restrict access to $Path." }
}

function Wait-ForTcpPort([string]$HostName, [int]$TargetPort, [int]$TimeoutSeconds, [string]$ServiceLabel) {
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
      $async = $client.BeginConnect($HostName, $TargetPort, $null, $null)
      if ($async.AsyncWaitHandle.WaitOne(1000, $false) -and $client.Connected) {
        $client.EndConnect($async)
        $client.Close()
        return
      }
    } catch {
    } finally {
      $client.Close()
    }
    Start-Sleep -Seconds 1
  }
  throw "$ServiceLabel did not open TCP port $TargetPort within $TimeoutSeconds seconds. Check $LogDirectory."
}

function Invoke-WinSW([string]$Wrapper, [string[]]$Arguments) {
  & $Wrapper @Arguments
  if ($LASTEXITCODE -ne 0) { throw "WinSW operation '$($Arguments -join ' ')' failed for $Wrapper (exit $LASTEXITCODE)." }
}

function Stop-AndRemoveService([string]$ServiceName, [string]$Wrapper, [string]$LogFile) {
  $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
  if (-not $service) { return }
  if ($service.Status -ne 'Stopped') {
    Stop-Service -Name $ServiceName -Force
    $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
  }
  if (Test-Path $Wrapper) {
    & $Wrapper uninstall 2>&1 | Tee-Object -FilePath $LogFile
    if ($LASTEXITCODE -ne 0) { throw "Could not remove existing service $ServiceName." }
  } else {
    & "$env:SystemRoot\System32\sc.exe" delete $ServiceName | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not remove stale service $ServiceName." }
  }
}

if (-not [Environment]::Is64BitOperatingSystem) { throw 'This installer requires 64-bit Windows 10 or later.' }
if (-not (Test-Path $NodeExe)) { throw "Bundled Node.js was not found: $NodeExe" }
if (-not (Test-Path $MariaInstallDb)) { throw "Bundled MariaDB was not found: $MariaInstallDb" }
if (-not (Test-Path (Join-Path $AppRoot 'server\index.mjs'))) { throw 'The standalone server bundle is missing.' }
if (-not (Test-Path (Join-Path $AppRoot 'tools\WinSW-x64.exe'))) { throw 'The Windows service wrapper is missing.' }

New-Item -ItemType Directory -Force -Path $DataRoot, $DatabaseDirectory, $StorageDirectory, $LogDirectory, (Join-Path $LogDirectory 'database'), (Join-Path $LogDirectory 'server'), $ServiceDirectory | Out-Null
$databaseIsNew = -not (Test-Path (Join-Path $DatabaseDirectory 'mysql'))
if (-not $databaseIsNew -and -not (Test-Path $EnvironmentFile)) {
  throw "Existing database files were found without $EnvironmentFile. Refusing to overwrite or guess credentials. Restore the matching configuration backup and retry."
}

Stop-AndRemoveService $ServerServiceName $ServerWrapper (Join-Path $LogDirectory 'server-service-update.log')
Stop-AndRemoveService $DatabaseServiceName $DatabaseWrapper (Join-Path $LogDirectory 'database-service-update.log')

if ($databaseIsNew) {
  if (Test-Path $EnvironmentFile) {
    if (-not (Test-Path $RootPasswordFile)) { throw "The configuration exists but its generated database root password is missing: $RootPasswordFile" }
    $existingEnv = Get-Content -Raw -Path $EnvironmentFile
    if ($existingEnv -notmatch 'DATABASE_URL=mysql://elms_app:([0-9a-f]+)@127\.0\.0\.1:') { throw "The existing configuration at $EnvironmentFile is incomplete or has a non-generated database URL. Preserve it and restore a matching database backup before retrying." }
    $appPassword = $Matches[1]
    if ($existingEnv -notmatch '(?m)^MANUS_JWT_SECRET=([^\r\n]+)$') { throw "The existing configuration at $EnvironmentFile is missing MANUS_JWT_SECRET." }
    $jwtSecret = $Matches[1]
    $rootPassword = (Get-Content -Raw -Path $RootPasswordFile).Trim()
  } else {
    $rootPassword = New-RandomHex 32
    $appPassword = New-RandomHex 32
    $jwtSecret = New-RandomHex 48
    $envContent = @"
NODE_ENV=production
PORT=$Port
DATABASE_URL=mysql://elms_app:$appPassword@127.0.0.1:$DatabasePort/elms
MANUS_PROJECT_ID=
MANUS_JWT_SECRET=$jwtSecret
MANUS_OAUTH_API_URL=
MANUS_OAUTH_PORTAL_URL=
MANUS_API_URL=
MANUS_API_KEY=
OWNER_OPEN_ID=
STORAGE_MODE=local
STORAGE_PATH=$StorageDirectory
COOKIE_SECURE=true
COOKIE_SAMESITE=lax
SMTP_HOST=
SMTP_PORT=587
SMTP_USER=
SMTP_PASSWORD=
SMTP_FROM=ELMS <noreply@sll-consult.com>
"@
    Write-Utf8NoBom $EnvironmentFile ($envContent.Trim() + "`r`n")
    Write-Utf8NoBom $RootPasswordFile ($rootPassword + "`r`n")
    Set-RestrictedDataAcl $DataRoot
  }

  $configTemplate = Join-Path $AppRoot 'database\my.ini.template'
  if (-not (Test-Path $configTemplate)) { throw "MariaDB configuration template is missing: $configTemplate" }
  $initArgs = @("--datadir=$DatabaseDirectory", "--password=$rootPassword", "--port=$DatabasePort", "--config=$configTemplate")
  Push-Location $MariaRoot
  try {
    & $MariaInstallDb @initArgs 2>&1 | Tee-Object -FilePath (Join-Path $LogDirectory 'database-initialize.log')
    if ($LASTEXITCODE -ne 0) { throw "MariaDB initialization failed with exit code $LASTEXITCODE. See $LogDirectory\database-initialize.log." }
  } finally {
    Pop-Location
  }
  if (-not (Test-Path (Join-Path $DatabaseDirectory 'my.ini'))) { throw "MariaDB did not create $DatabaseDirectory\my.ini." }
}

$xmlSafeAppRoot = ConvertTo-XmlText $AppRoot
$xmlSafeDataRoot = ConvertTo-XmlText $DataRoot
$xmlSafeMariaRoot = ConvertTo-XmlText $MariaRoot
$xmlSafeDatabaseDirectory = ConvertTo-XmlText $DatabaseDirectory
$databaseXml = @"
<service>
  <id>$DatabaseServiceName</id>
  <name>SLL-Consult ELMS Database</name>
  <description>Private local MariaDB database used by SLL-Consult ELMS.</description>
  <executable>$xmlSafeMariaRoot\bin\mariadbd.exe</executable>
  <arguments>--defaults-file=&quot;$xmlSafeDatabaseDirectory\my.ini&quot; --console</arguments>
  <workingdirectory>$xmlSafeMariaRoot</workingdirectory>
  <serviceaccount><username>NT AUTHORITY\LocalService</username></serviceaccount>
  <startmode>Automatic</startmode>
  <stoptimeout>60sec</stoptimeout>
  <onfailure action="restart" delay="5sec" />
  <logpath>$xmlSafeDataRoot\logs\database</logpath>
  <log mode="roll" />
</service>
"@
$serverXml = @"
<service>
  <id>$ServerServiceName</id>
  <name>SLL-Consult ELMS Server</name>
  <description>Node.js application server for SLL-Consult ELMS.</description>
  <depend>$DatabaseServiceName</depend>
  <executable>$xmlSafeAppRoot\node\node.exe</executable>
  <arguments>&quot;$xmlSafeAppRoot\server\index.mjs&quot;</arguments>
  <workingdirectory>$xmlSafeDataRoot</workingdirectory>
  <serviceaccount><username>NT AUTHORITY\LocalService</username></serviceaccount>
  <env name="NODE_ENV" value="production" />
  <env name="PORT" value="$Port" />
  <startmode>Automatic</startmode>
  <stoptimeout>20sec</stoptimeout>
  <onfailure action="restart" delay="5sec" />
  <logpath>$xmlSafeDataRoot\logs\server</logpath>
  <log mode="roll" />
</service>
"@
Write-Utf8NoBom (Join-Path $ServiceDirectory 'ELMS-Database-Service.xml') ($databaseXml.Trim() + "`r`n")
Write-Utf8NoBom (Join-Path $ServiceDirectory 'ELMS-Server-Service.xml') ($serverXml.Trim() + "`r`n")
Copy-Item -Force (Join-Path $AppRoot 'tools\WinSW-x64.exe') $DatabaseWrapper
Copy-Item -Force (Join-Path $AppRoot 'tools\WinSW-x64.exe') $ServerWrapper

Invoke-WinSW $DatabaseWrapper @('install')
$databaseService = Get-Service -Name $DatabaseServiceName -ErrorAction SilentlyContinue
if (-not $databaseService) { throw "MariaDB service $DatabaseServiceName was not registered." }
Start-Service -Name $DatabaseServiceName
Wait-ForTcpPort '127.0.0.1' $DatabasePort 90 'MariaDB'

if ($databaseIsNew) {
  $rootPassword = (Get-Content -Raw -Path $RootPasswordFile).Trim()
  $envText = Get-Content -Raw -Path $EnvironmentFile
  if ($envText -notmatch 'DATABASE_URL=mysql://elms_app:([0-9a-f]+)@127\.0\.0\.1:') { throw 'Could not read the newly generated application database credentials.' }
  $appPassword = $Matches[1]
  $sql = "DROP DATABASE IF EXISTS test; CREATE DATABASE IF NOT EXISTS elms CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; CREATE USER IF NOT EXISTS 'elms_app'@'localhost' IDENTIFIED BY '$appPassword'; CREATE USER IF NOT EXISTS 'elms_app'@'127.0.0.1' IDENTIFIED BY '$appPassword'; ALTER USER 'elms_app'@'localhost' IDENTIFIED BY '$appPassword'; ALTER USER 'elms_app'@'127.0.0.1' IDENTIFIED BY '$appPassword'; GRANT ALL PRIVILEGES ON elms.* TO 'elms_app'@'localhost'; GRANT ALL PRIVILEGES ON elms.* TO 'elms_app'@'127.0.0.1'; FLUSH PRIVILEGES;"
  & $MariaClient '--protocol=tcp' '--host=127.0.0.1' "--port=$DatabasePort" '--user=root' "--password=$rootPassword" "--execute=$sql" 2>&1 | Tee-Object -FilePath (Join-Path $LogDirectory 'database-create-app-user.log')
  if ($LASTEXITCODE -ne 0) { throw "Could not create the ELMS database user. See $LogDirectory\database-create-app-user.log." }
}

Push-Location $DataRoot
try {
  $env:NODE_ENV = 'production'
  $env:PORT = [string]$Port
  & $NodeExe (Join-Path $AppRoot 'server\migrate.mjs') 2>&1 | Tee-Object -FilePath (Join-Path $LogDirectory 'database-migrations.log')
  if ($LASTEXITCODE -ne 0) { throw "Database migrations failed. See $LogDirectory\database-migrations.log." }
  & $NodeExe (Join-Path $AppRoot 'server\seed.mjs') 2>&1 | Tee-Object -FilePath (Join-Path $LogDirectory 'database-seed.log')
  if ($LASTEXITCODE -ne 0) { throw "Initial reference data could not be installed. See $LogDirectory\database-seed.log." }
} finally {
  Pop-Location
}

Invoke-WinSW $ServerWrapper @('install')
$serverService = Get-Service -Name $ServerServiceName -ErrorAction SilentlyContinue
if (-not $serverService) { throw "ELMS server service $ServerServiceName was not registered." }
Start-Service -Name $ServerServiceName

$healthDeadline = (Get-Date).AddSeconds(45)
$healthy = $false
while ((Get-Date) -lt $healthDeadline) {
  try {
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/api/health" -TimeoutSec 3
    if ($health.status -eq 'ok') { $healthy = $true; break }
  } catch {
  }
  Start-Sleep -Seconds 1
}
if (-not $healthy) { throw "ELMS did not pass its local HTTP health check. Inspect $LogDirectory\server." }

$firewallRule = 'SLL-Consult ELMS Server TCP ' + $Port
if (-not (Get-NetFirewallRule -DisplayName $firewallRule -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -DisplayName $firewallRule -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Domain,Private -RemoteAddress LocalSubnet | Out-Null
}
Set-RestrictedDataAcl $DataRoot

$setupNotes = @"
SLL-Consult ELMS Server is installed.

1. Edit .env in this folder and set MANUS_PROJECT_ID, MANUS_OAUTH_API_URL, MANUS_OAUTH_PORTAL_URL, and OWNER_OPEN_ID to the values for your approved OAuth broker and initial administrator.
2. Keep COOKIE_SECURE=true and put the server behind an HTTPS reverse proxy before employees sign in. Do not expose the database port; MariaDB is bound to 127.0.0.1 only.
3. Restart the SLL-Consult ELMS Server service after editing .env.
4. Verify the server locally at http://127.0.0.1:$Port/api/health. Employee clients should use the HTTPS URL configured by IT.
5. Back up this entire folder together with the database. It contains credentials, the database, and local attachment files.

Data and configuration: $DataRoot
Application files: $AppRoot
"@
Write-Utf8NoBom (Join-Path $DataRoot 'START-HERE.txt') ($setupNotes.Trim() + "`r`n")
Set-RestrictedDataAcl $DataRoot

Write-Host "ELMS server service: $ServerServiceName"
Write-Host "Database service: $DatabaseServiceName (local-only port $DatabasePort)"
Write-Host "Application health: http://127.0.0.1:$Port/api/health"
Write-Host "Required first-run OAuth configuration: $EnvironmentFile"
