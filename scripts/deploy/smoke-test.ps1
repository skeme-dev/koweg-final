<#
.SYNOPSIS
  Prueft die Live-Seite und Directus nach einem Deploy. Aendert nichts.

.DESCRIPTION
  Deckt Abschnitt A und J aus TESTPLAN.md ab, soweit sie ohne Browser gehen:
  Erreichbarkeit, HTTPS, www, Formular-Secret, Bundle ohne Token, gebackene
  Directus-URL, Pflichtseiten, Redirects und die Public-Rechte in Directus.

  URLs kommen aus der .env (DEPLOY_SITE_URL, DEPLOY_DIRECTUS_URL) oder den
  Parametern. Exit-Code 1, wenn ein Check fehlschlaegt.

.EXAMPLE
  .\scripts\deploy\smoke-test.ps1
  .\scripts\deploy\smoke-test.ps1 -SiteUrl https://sv-koweg.de
#>
param(
	[string]$SiteUrl,
	[string]$DirectusUrl
)

. "$PSScriptRoot\lib.ps1"
Import-DotEnv

if (-not $SiteUrl) { $SiteUrl = Get-Setting 'DEPLOY_SITE_URL' 'https://sv-koweg.de' }
if (-not $DirectusUrl) { $DirectusUrl = Get-Setting 'DEPLOY_DIRECTUS_URL' 'https://cms.sv-koweg.de' }
$SiteUrl = $SiteUrl.TrimEnd('/')
$DirectusUrl = $DirectusUrl.TrimEnd('/')
$siteHost = ([Uri]$SiteUrl).Host

Write-Host "Smoke-Test  Site: $SiteUrl   Directus: $DirectusUrl"

# --- Website ---------------------------------------------------------------
Write-Section 'Website'

$index = Invoke-Http "$SiteUrl/"
if ($index.Status -eq 200) {
	$title = [regex]::Match($index.Body, '<title>([^<]*)</title>').Groups[1].Value
	Write-Ok "/ liefert 200 (Titel: '$title')"
} else {
	Write-Fail "/ liefert $($index.Status) $($index.Error)"
}

$http = Invoke-Http "http://$siteHost/"
$loc = if ($http.Headers) { $http.Headers['Location'] } else { '' }
if ($http.Status -in 301, 302, 307, 308 -and $loc -like 'https://*') {
	Write-Ok "HTTP leitet auf HTTPS um ($($http.Status))"
} else {
	Write-Fail "HTTP leitet nicht auf HTTPS um (Status $($http.Status))"
}

# www und Apex: einer von beiden muss auf den anderen umleiten, beide mit
# gueltigem Zertifikat. Coolify liefert sonst sein selbstsigniertes
# Default-Zertifikat aus.
$otherHost = if ($siteHost.StartsWith('www.')) { $siteHost.Substring(4) } else { "www.$siteHost" }
$other = Invoke-Http "https://$otherHost/"
if ($other.Status -eq 0) {
	Write-Warn "https://$otherHost ist nicht erreichbar oder hat kein gueltiges Zertifikat"
	Write-Info "Domain in Coolify zusaetzlich eintragen und auf $siteHost umleiten lassen."
	Write-Info "Fehler: $($other.Error)"
} elseif ($other.Status -in 301, 302, 307, 308) {
	Write-Ok "https://$otherHost leitet um ($($other.Status) -> $($other.Headers['Location']))"
} else {
	Write-Warn "https://$otherHost liefert $($other.Status) statt einer Umleitung (doppelter Inhalt)"
}

$nf = Invoke-Http "$SiteUrl/gibt-es-nicht-$(Get-Random)"
if ($nf.Status -eq 404) { Write-Ok 'Unbekannter Pfad liefert 404' } else { Write-Warn "Unbekannter Pfad liefert $($nf.Status)" }

# Pflichtseiten (rechtlich) und die uebrigen Seiten aus TESTPLAN.md B.
foreach ($p in '/impressum', '/privacy-policy') {
	$r = Invoke-Http "$SiteUrl$p"
	if ($r.Status -eq 200) { Write-Ok "$p erreichbar" } else { Write-Fail "$p liefert $($r.Status) - rechtlich Pflicht" }
}
$missing = @()
foreach ($p in '/join', '/mitglieder', '/satzung', '/sponsoren', '/sportstaetten', '/vorstand', '/kontakt', '/blog', '/historie', '/sportlerklause', '/events') {
	$r = Invoke-Http "$SiteUrl$p"
	if ($r.Status -ne 200) { $missing += "$p ($($r.Status))" }
}
if ($missing.Count -eq 0) { Write-Ok 'Alle Inhaltsseiten liefern 200' } else { Write-Warn "Nicht erreichbar: $($missing -join ', ')" }

# --- Formulare -------------------------------------------------------------
Write-Section 'Formulare'

$tok = Invoke-Http "$SiteUrl/api/forms/token"
if ($tok.Status -ne 200) {
	Write-Fail "/api/forms/token liefert $($tok.Status)"
} else {
	$t = ($tok.Body | ConvertFrom-Json).token
	$parts = "$t".Split('.')
	# Ohne FORM_HMAC_SECRET signiert der Server mit leerem Schluessel - dann
	# meldet jedes Formular "abgelaufen". Das laesst sich von aussen erkennen.
	$hmac = New-Object Security.Cryptography.HMACSHA256 (, [byte[]]@())
	$emptySig = -join ($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($parts[0])) | ForEach-Object { $_.ToString('x2') })
	if ($parts.Count -ne 2) {
		Write-Fail "Token hat unerwartetes Format: $t"
	} elseif ($parts[1] -eq $emptySig) {
		Write-Fail 'FORM_HMAC_SECRET ist in Produktion NICHT gesetzt - alle Formulare melden "abgelaufen"'
	} else {
		Write-Ok 'Formular-Token wird mit gesetztem FORM_HMAC_SECRET signiert'
	}
}

# --- Bundle ----------------------------------------------------------------
Write-Section 'Client-Bundle'

$assetPaths = @()
if ($index.Body) { $assetPaths += [regex]::Matches($index.Body, '_app/immutable/[^"''>\s]+\.js') | ForEach-Object { $_.Value } }
if ($index.Headers -and $index.Headers['Link']) {
	$assetPaths += [regex]::Matches($index.Headers['Link'], '_app/immutable/[^>]+\.js') | ForEach-Object { $_.Value }
}
$assetPaths = $assetPaths | Sort-Object -Unique
$bundle = New-Object Text.StringBuilder
[void]$bundle.Append($index.Body)
foreach ($a in $assetPaths) {
	$r = Invoke-Http "$SiteUrl/$a"
	if ($r.Status -eq 200) { [void]$bundle.Append($r.Body) }
}
$all = $bundle.ToString()
Write-Info "$($assetPaths.Count) JS-Dateien geladen"

if ($all -match '(Bearer\s+|access_token=)[A-Za-z0-9_\-]{20,}') {
	Write-Fail 'Im Client-Bundle steckt ein Directus-Token (Bearer/access_token)'
} else {
	Write-Ok 'Kein Token im Client-Bundle'
}
if ($all.Contains($DirectusUrl)) {
	Write-Ok "Bundle zeigt auf $DirectusUrl"
} else {
	Write-Fail "Bundle enthaelt $DirectusUrl nicht - mit falscher PUBLIC_DIRECTUS_URL gebaut?"
}
foreach ($bad in 'directus.skeme.dev', 'localhost:8055', '0.0.0.0:8055') {
	if ($all.Contains($bad)) { Write-Fail "Bundle/HTML enthaelt noch '$bad'" }
}

# --- Directus --------------------------------------------------------------
Write-Section 'Directus'

$ping = Invoke-Http "$DirectusUrl/server/ping"
if ($ping.Status -eq 200) { Write-Ok '/server/ping 200' } else { Write-Fail "/server/ping liefert $($ping.Status) $($ping.Error)" }

$teams = Invoke-Http "$DirectusUrl/items/teams?fields=title&limit=1"
if ($teams.Status -eq 200 -and $teams.Body -match '"title"') {
	Write-Ok 'Anonymes Lesen (teams) funktioniert'
} else {
	Write-Fail "Anonymes Lesen auf teams liefert $($teams.Status) - der Website fehlen dann Inhalte"
}

$fid = Get-Setting 'PUBLIC_FALLBACK_IMAGE_ID'
if ($fid) {
	$img = Invoke-Http "$DirectusUrl/assets/$fid`?width=16"
	if ($img.Status -eq 200) { Write-Ok 'Fallback-Bild liefert 200' } else { Write-Fail "Fallback-Bild $fid liefert $($img.Status)" }
}

# Lockdown: Einreichungen nur noch ueber /api/forms/submit mit Server-Token.
# Probe mit einer nicht existierenden Formular-ID: ist der Lockdown offen,
# scheitert sie an der Relation (400) statt eine leere Einreichung in
# Produktion anzulegen.
$probe = '{"form":"00000000-0000-0000-0000-000000000000","values":[]}'
$fs = Invoke-Http "$DirectusUrl/items/form_submissions" -Method POST -Body $probe
if ($fs.Status -eq 403) {
	Write-Ok 'Anonymes Anlegen von form_submissions ist gesperrt (403)'
} elseif ($fs.Status -in 200, 204) {
	Write-Fail 'Anonymer POST auf form_submissions wurde ANGENOMMEN - Lockdown fehlt, Testeintrag in Directus loeschen'
} else {
	Write-Fail "Anonymer POST auf form_submissions liefert $($fs.Status) statt 403 - Lockdown fehlt"
}

$st = Invoke-Http "$DirectusUrl/settings"
if ($st.Status -eq 403) { Write-Ok '/settings anonym gesperrt' } else { Write-Fail "/settings liefert anonym $($st.Status)" }

# directus_users ist fuer Personenkarten lesbar. Sensible Felder duerfen
# trotzdem nicht herauskommen.
# Jedes Feld einzeln abfragen: ein verbotenes Feld laesst sonst die ganze
# Anfrage mit 403 scheitern. password/token kommen von Directus nur maskiert
# heraus - dass sie lesbar sind, verraet aber, wer einen Login/Token hat.
$exposed = @()
$withMail = 0
foreach ($f in 'role', 'last_access', 'last_page', 'password', 'token', 'tfa_secret', 'email') {
	$r = Invoke-Http "$DirectusUrl/users?fields=id,$f&limit=-1"
	if ($r.Status -ne 200) { continue }
	$vals = @(($r.Body | ConvertFrom-Json).data | Where-Object { $_.$f })
	if ($vals.Count -eq 0) { continue }
	if ($f -eq 'email') { $withMail = $vals.Count; continue }
	if ($f -in 'password', 'token', 'tfa_secret' -and @($vals | Where-Object { $_.$f -ne '**********' }).Count -gt 0) {
		Write-Fail "directus_users.$f kommt anonym UNMASKIERT heraus"
	}
	$exposed += $f
}
if ($exposed.Count -gt 0) {
	Write-Warn "directus_users anonym lesbar inkl. $($exposed -join ', ')"
	Write-Info 'Public-Policy: Leserecht auf directus_users auf die Felder der Personenkarten begrenzen.'
} else {
	Write-Ok 'directus_users: keine Login-/Rollendaten anonym lesbar'
}
if ($withMail -gt 0) { Write-Info "$withMail E-Mail-Adressen oeffentlich lesbar - gewollt (Kontaktpersonen)?" }

# Redirects aus Directus: Ziel muss existieren, sonst landet der 301 auf 404.
$red = Invoke-Http "$DirectusUrl/items/redirects?fields=url_from,url_to&limit=-1"
if ($red.Status -eq 200) {
	$rows = ($red.Body | ConvertFrom-Json).data
	$broken = @()
	foreach ($row in $rows) {
		$target = if ($row.url_to -like 'http*') { $row.url_to } else { "$SiteUrl$($row.url_to)" }
		$r = Invoke-Http $target
		if ($r.Status -ne 200) { $broken += "$($row.url_from) -> $($row.url_to) ($($r.Status))" }
	}
	if ($rows.Count -eq 0) {
		Write-Ok 'Keine Redirects definiert'
	} elseif ($broken.Count -eq 0) {
		Write-Ok "$($rows.Count) Redirects, alle Ziele erreichbar"
	} else {
		Write-Warn "Redirect-Ziele ohne 200: $($broken.Count) von $($rows.Count)"
		$broken | ForEach-Object { Write-Info $_ }
	}
}

Write-Summary
if ($script:Failures -gt 0) { exit 1 }
