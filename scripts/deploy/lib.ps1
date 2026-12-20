# Gemeinsame Helfer fuer die Deploy-Skripte. Wird per Dot-Sourcing geladen:
#   . "$PSScriptRoot\lib.ps1"
#
# Laeuft unter Windows PowerShell 5.1 und PowerShell 7. Bewusst nur ASCII,
# weil 5.1 Skripte ohne BOM als ANSI liest.

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:Failures = 0
$script:Warnings = 0

function Import-DotEnv {
	# Liest KEY=VALUE aus der .env im Repo-Wurzelverzeichnis. Bereits gesetzte
	# Umgebungsvariablen gewinnen, damit man einzelne Werte pro Aufruf
	# ueberschreiben kann ($env:DEPLOY_SITE_URL = '...').
	$path = Join-Path $script:RepoRoot '.env'
	if (-not (Test-Path $path)) { return }
	foreach ($line in Get-Content $path) {
		if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
		$idx = $line.IndexOf('=')
		$key = $line.Substring(0, $idx).Trim()
		$val = $line.Substring($idx + 1).Trim().Trim('"').Trim("'")
		if (-not [Environment]::GetEnvironmentVariable($key)) {
			[Environment]::SetEnvironmentVariable($key, $val)
		}
	}
}

function Get-Setting([string]$Name, [string]$Default = '') {
	$v = [Environment]::GetEnvironmentVariable($Name)
	if ($v) { return $v.TrimEnd('/') }
	return $Default
}

function Write-Section([string]$Title) {
	Write-Host ''
	Write-Host "== $Title" -ForegroundColor Cyan
}

function Write-Ok([string]$Msg) { Write-Host "  [OK]   $Msg" -ForegroundColor Green }

function Write-Warn([string]$Msg) {
	$script:Warnings++
	Write-Host "  [WARN] $Msg" -ForegroundColor Yellow
}

function Write-Fail([string]$Msg) {
	$script:Failures++
	Write-Host "  [FAIL] $Msg" -ForegroundColor Red
}

function Write-Info([string]$Msg) { Write-Host "         $Msg" -ForegroundColor DarkGray }

function Write-Summary {
	Write-Host ''
	if ($script:Failures -gt 0) {
		Write-Host "Ergebnis: $($script:Failures) Fehler, $($script:Warnings) Warnungen" -ForegroundColor Red
	} elseif ($script:Warnings -gt 0) {
		Write-Host "Ergebnis: keine Fehler, $($script:Warnings) Warnungen" -ForegroundColor Yellow
	} else {
		Write-Host 'Ergebnis: alles gruen' -ForegroundColor Green
	}
}

function Invoke-Http {
	# Schlanker HTTP-Aufruf, der bei 4xx/5xx nicht wirft und nie Redirects
	# folgt. Liefert Status, Header, Body und ggf. den TLS-Fehler.
	param(
		[string]$Url,
		[string]$Method = 'GET',
		[string]$Body = $null,
		[string]$ContentType = 'application/json',
		[hashtable]$Headers = @{},
		[int]$TimeoutSec = 15
	)
	$req = [Net.HttpWebRequest]::Create($Url)
	$req.Method = $Method
	$req.AllowAutoRedirect = $false
	$req.Timeout = $TimeoutSec * 1000
	$req.UserAgent = 'koweg-deploy-check'
	foreach ($k in $Headers.Keys) { $req.Headers[$k] = $Headers[$k] }
	if ($Body) {
		$bytes = [Text.Encoding]::UTF8.GetBytes($Body)
		$req.ContentType = $ContentType
		$req.ContentLength = $bytes.Length
		$s = $req.GetRequestStream(); $s.Write($bytes, 0, $bytes.Length); $s.Close()
	}
	$resp = $null
	try {
		$resp = $req.GetResponse()
	} catch [Net.WebException] {
		if ($_.Exception.Response) {
			$resp = $_.Exception.Response
		} else {
			return [pscustomobject]@{ Status = 0; Headers = $null; Body = ''; Error = $_.Exception.Message }
		}
	}
	$reader = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
	$text = $reader.ReadToEnd()
	$reader.Close()
	$result = [pscustomobject]@{
		Status  = [int]$resp.StatusCode
		Headers = $resp.Headers
		Body    = $text
		Error   = $null
	}
	$resp.Close()
	return $result
}

# --- Coolify-API -----------------------------------------------------------
# Token anlegen: Coolify > Keys & Tokens > API tokens. Rechte: "deploy" und
# "read" genuegen. "read:sensitive" ist nicht noetig - die Skripte geben nie
# Werte von Secrets aus und vergleichen nur die oeffentlichen URLs.

function Assert-CoolifyConfig {
	foreach ($n in 'COOLIFY_URL', 'COOLIFY_TOKEN', 'COOLIFY_APP_UUID') {
		if (-not (Get-Setting $n)) {
			throw "$n fehlt. In die .env eintragen (Vorlage: .env.example, Abschnitt Deploy)."
		}
	}
}

function Invoke-Coolify([string]$Path, [string]$Method = 'GET') {
	$base = Get-Setting 'COOLIFY_URL'
	$headers = @{ Authorization = "Bearer $(Get-Setting 'COOLIFY_TOKEN')"; Accept = 'application/json' }
	return Invoke-RestMethod -Uri "$base/api/v1$Path" -Method $Method -Headers $headers -TimeoutSec 30
}
