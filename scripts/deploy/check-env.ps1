<#
.SYNOPSIS
  Prueft die Environment-Variablen der Frontend-Application in Coolify.

.DESCRIPTION
  Liest die Variablen ueber die Coolify-API (nur lesend) und prueft:
    - Build-Variablen vorhanden UND als Build-Variable markiert
      (sie kommen aus $env/static/* und werden ins Bundle gebacken)
    - Runtime-Secrets vorhanden (DIRECTUS_FORM_TOKEN, FORM_HMAC_SECRET)
    - Altlasten entfernt (PUBLIC_DIRECTUS_FORM_TOKEN, PUBLIC_DIRECTUS_TOKEN)
    - Proxy-Header fuer das Rate-Limit pro IP gesetzt
    - PUBLIC_DIRECTUS_URL / PUBLIC_SITE_URL zeigen auf die Produktion
  Werte von Secrets werden nie ausgegeben.

  Braucht in der .env: COOLIFY_URL, COOLIFY_TOKEN, COOLIFY_APP_UUID.

.EXAMPLE
  .\scripts\deploy\check-env.ps1
#>
. "$PSScriptRoot\lib.ps1"
Import-DotEnv
Assert-CoolifyConfig

$siteUrl = Get-Setting 'DEPLOY_SITE_URL' 'https://sv-koweg.de'
$directusUrl = Get-Setting 'DEPLOY_DIRECTUS_URL' 'https://cms.sv-koweg.de'
$uuid = Get-Setting 'COOLIFY_APP_UUID'

Write-Section 'Coolify-Application'
$app = Invoke-Coolify "/applications/$uuid"
Write-Ok "$($app.name)  (Branch: $($app.git_branch), Status: $($app.status))"
Write-Info "Domains: $($app.fqdn)"
$domains = "$($app.fqdn)".Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
$siteHost = ([Uri]$siteUrl).Host
$otherHost = if ($siteHost.StartsWith('www.')) { $siteHost.Substring(4) } else { "www.$siteHost" }
if (-not ($domains | Where-Object { $_ -like "*://$otherHost*" })) {
	Write-Warn "$otherHost ist nicht als Domain eingetragen - Besucher bekommen dort Coolifys selbstsigniertes Zertifikat"
	Write-Info "Coolify > Application > Domains: '$siteUrl,https://$otherHost' und unter Advanced"
	Write-Info "'Direction' auf die gewuenschte Variante setzen (Redirect www <-> non-www)."
}

Write-Section 'Environment-Variablen'
$envs = @(Invoke-Coolify "/applications/$uuid/envs" | Where-Object { -not $_.is_preview })
$byKey = @{}
foreach ($e in $envs) { $byKey[$e.key] = $e }

function Test-BuildFlag($e) {
	# Coolify hat das Feld umbenannt: aeltere Versionen is_build_time, neuere
	# is_buildtime (plus is_runtime). Fehlt beides, laesst es sich nicht pruefen.
	if ($null -ne $e.PSObject.Properties['is_buildtime']) { return [bool]$e.is_buildtime }
	if ($null -ne $e.PSObject.Properties['is_build_time']) { return [bool]$e.is_build_time }
	return $null
}

$buildVars = 'PUBLIC_DIRECTUS_URL', 'PUBLIC_SITE_URL', 'PUBLIC_ENABLE_VISUAL_EDITING', 'PUBLIC_FALLBACK_IMAGE_ID', 'DRAFT_MODE_SECRET'
foreach ($k in $buildVars) {
	if (-not $byKey.ContainsKey($k)) { Write-Fail "$k fehlt (Build-Variable)"; continue }
	$flag = Test-BuildFlag $byKey[$k]
	if ($flag -eq $false) {
		Write-Fail "$k ist nicht als Build-Variable markiert - beim Build leer"
	} elseif ($null -eq $flag) {
		Write-Warn "$k vorhanden, Build-Flag nicht pruefbar (Coolify-Version?)"
	} else {
		Write-Ok "$k (Build)"
	}
}

foreach ($k in 'DIRECTUS_FORM_TOKEN', 'FORM_HMAC_SECRET') {
	if (-not $byKey.ContainsKey($k)) { Write-Fail "$k fehlt (Runtime) - Formulare funktionieren nicht"; continue }
	$e = $byKey[$k]
	if ($null -ne $e.PSObject.Properties['is_runtime'] -and -not $e.is_runtime) {
		Write-Fail "$k ist nicht zur Laufzeit verfuegbar ('Available at Runtime' aus)"
	} else {
		Write-Ok "$k (Runtime)"
	}
}

foreach ($k in 'PUBLIC_DIRECTUS_FORM_TOKEN', 'PUBLIC_DIRECTUS_TOKEN') {
	if ($byKey.ContainsKey($k)) { Write-Fail "$k ist noch gesetzt - entfernen, sonst landet ein Token im Client-Bundle" }
}

# adapter-node sieht hinter Coolifys Traefik sonst nur die Proxy-IP: alle
# Besucher teilen sich dann EIN Rate-Limit von 5 Formularen pro 10 Minuten.
if ($byKey.ContainsKey('ADDRESS_HEADER')) {
	Write-Ok 'ADDRESS_HEADER gesetzt'
	if (-not $byKey.ContainsKey('XFF_DEPTH')) { Write-Warn 'XFF_DEPTH fehlt (bei direktem Traefik: 1)' }
} else {
	Write-Warn 'ADDRESS_HEADER fehlt - Rate-Limit zaehlt alle Besucher als eine IP'
	Write-Info 'Setzen: ADDRESS_HEADER=X-Forwarded-For und XFF_DEPTH=1 (Runtime)'
}

# Werte nur fuer die beiden oeffentlichen URLs vergleichen. Ohne
# read:sensitive liefert Coolify keine Werte - dann bleibt es beim Hinweis.
$checks = @{ 'PUBLIC_DIRECTUS_URL' = $directusUrl; 'PUBLIC_SITE_URL' = $siteUrl }
foreach ($k in $checks.Keys) {
	if (-not $byKey.ContainsKey($k)) { continue }
	$v = "$($byKey[$k].value)".TrimEnd('/')
	if (-not $v) { Write-Info "$k`: Wert nicht lesbar (Token ohne read:sensitive)"; continue }
	if ($v -eq $checks[$k]) { Write-Ok "$k = $v" } else { Write-Fail "$k = $v, erwartet $($checks[$k])" }
}

Write-Summary
if ($script:Failures -gt 0) { exit 1 }
