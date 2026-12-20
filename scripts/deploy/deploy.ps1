<#
.SYNOPSIS
  Frontend ueber die Coolify-API deployen und danach live pruefen.

.DESCRIPTION
  Ablauf:
    1. preflight.ps1  (Git gepusht? check, Build, Bundle-Scan)
    2. check-env.ps1  (Coolify-Variablen, Build-Flags, Altlasten)
    3. Deploy ausloesen, Status verfolgen, bei Fehler die letzten Logzeilen
    4. warten bis die Seite antwortet, dann smoke-test.ps1

  Mit -Restart wird nur der Container neu gestartet, ohne Build. Das reicht,
  wenn sich in Directus die Redirects geaendert haben (sie werden nur beim
  Prozessstart geladen) oder eine Runtime-Variable. Bei geaenderten
  PUBLIC_*-Werten oder DRAFT_MODE_SECRET muss neu GEBAUT werden.

  Braucht in der .env: COOLIFY_URL, COOLIFY_TOKEN, COOLIFY_APP_UUID.

.EXAMPLE
  .\scripts\deploy\deploy.ps1
  .\scripts\deploy\deploy.ps1 -Force            # Build ohne Docker-Cache
  .\scripts\deploy\deploy.ps1 -Restart          # nur Neustart (Redirects)
  .\scripts\deploy\deploy.ps1 -SkipPreflight    # z.B. wenn gerade erst geprueft
#>
param(
	[switch]$Force,
	[switch]$Restart,
	[switch]$SkipPreflight,
	[switch]$SkipEnvCheck,
	[switch]$SkipSmoke,
	[int]$TimeoutMinutes = 20
)

. "$PSScriptRoot\lib.ps1"
Import-DotEnv
Assert-CoolifyConfig

$ps = (Get-Process -Id $PID).Path
function Invoke-Step([string]$Script, [string[]]$ScriptArgs = @()) {
	& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $Script) @ScriptArgs
	return $LASTEXITCODE
}

if (-not $Restart -and -not $SkipPreflight) {
	if ((Invoke-Step 'preflight.ps1') -ne 0) { throw 'Preflight fehlgeschlagen - Deploy abgebrochen.' }
}
if (-not $SkipEnvCheck) {
	if ((Invoke-Step 'check-env.ps1') -ne 0) { throw 'Coolify-Variablen unvollstaendig - Deploy abgebrochen (-SkipEnvCheck zum Uebergehen).' }
}

$uuid = Get-Setting 'COOLIFY_APP_UUID'
Write-Section ($(if ($Restart) { 'Neustart ausloesen' } else { 'Deploy ausloesen' }))

if ($Restart) {
	# Aktuelle Coolify-Versionen nehmen Aktionen nur noch per POST an,
	# GET liefert nur "POST required".
	$res = Invoke-Coolify "/applications/$uuid/restart" -Method POST
	$deploymentUuid = $res.deployment_uuid
} else {
	$forceArg = if ($Force) { 'true' } else { 'false' }
	$res = Invoke-Coolify "/deploy?uuid=$uuid&force=$forceArg" -Method POST
	$deploymentUuid = @($res.deployments)[0].deployment_uuid
}
if (-not $deploymentUuid) { throw "Coolify hat keine deployment_uuid geliefert: $($res | ConvertTo-Json -Compress)" }
Write-Ok "Deployment $deploymentUuid"
Write-Info "$(Get-Setting 'COOLIFY_URL')  ->  Application > Deployments fuer das volle Log"

# --- Status verfolgen --------------------------------------------------------
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$last = ''
$started = Get-Date
$d = [pscustomobject]@{ status = 'queued'; logs = $null }
do {
	Start-Sleep -Seconds 5
	try { $d = Invoke-Coolify "/deployments/$deploymentUuid" } catch { continue }
	if ($d.status -ne $last) {
		$elapsed = [int]((Get-Date) - $started).TotalSeconds
		Write-Info "[$elapsed s] $($d.status)"
		$last = $d.status
	}
} while ($d.status -in 'queued', 'in_progress' -and (Get-Date) -lt $deadline)

if ($d.status -ne 'finished') {
	Write-Fail "Deployment endete mit Status '$($d.status)'"
	if ($d.logs) {
		try {
			$lines = $d.logs | ConvertFrom-Json | Where-Object { -not $_.hidden } | ForEach-Object { $_.output }
			Write-Section 'Letzte Logzeilen'
			$lines | Select-Object -Last 30 | ForEach-Object { Write-Host "  $_" }
		} catch {}
	}
	exit 1
}
Write-Ok "Deployment fertig nach $([int]((Get-Date) - $started).TotalSeconds) s"

if ($SkipSmoke) { exit 0 }

# --- Warten, bis der neue Container antwortet ------------------------------
# Coolify schaltet erst nach dem Healthcheck um; trotzdem kurz pollen, statt
# den Smoke-Test in den Umschaltmoment laufen zu lassen.
$site = Get-Setting 'DEPLOY_SITE_URL' 'https://sv-koweg.de'
$until = (Get-Date).AddMinutes(2)
do {
	$r = Invoke-Http "$site/api/forms/token"
	if ($r.Status -eq 200) { break }
	Start-Sleep -Seconds 3
} while ((Get-Date) -lt $until)

exit (Invoke-Step 'smoke-test.ps1')
