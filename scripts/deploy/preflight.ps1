<#
.SYNOPSIS
  Lokale Pruefung vor dem Deploy: Git-Stand, Typcheck, Produktions-Build,
  Secrets im Client-Bundle.

.DESCRIPTION
  Coolify baut aus dem GitHub-Repo, nicht aus diesem Ordner. Was nicht
  committet UND gepusht ist, landet nicht in Produktion - das prueft der
  erste Block.

  Der Build laeuft mit den Produktions-URLs (DEPLOY_SITE_URL,
  DEPLOY_DIRECTUS_URL), damit der Bundle-Scan dasselbe sieht wie Coolify.
  Danach wird build/client nach den echten Werten aus der .env durchsucht:
  findet sich dort ein Token oder Secret, bricht das Skript ab.

.EXAMPLE
  .\scripts\deploy\preflight.ps1
  .\scripts\deploy\preflight.ps1 -SkipCheck     # ohne svelte-check
  .\scripts\deploy\preflight.ps1 -StrictCheck   # Typfehler brechen ab
#>
param(
	[switch]$SkipCheck,
	[switch]$StrictCheck,
	[switch]$SkipBuild
)

. "$PSScriptRoot\lib.ps1"
Import-DotEnv
Push-Location $script:RepoRoot
try {
	$branch = Get-Setting 'DEPLOY_BRANCH' 'master'

	Write-Section "Git (Coolify baut origin/$branch)"
	git fetch --quiet origin $branch
	$current = (git rev-parse --abbrev-ref HEAD).Trim()
	if ($current -ne $branch) { Write-Warn "Du bist auf '$current', deployt wird '$branch'" } else { Write-Ok "Branch $branch" }

	$dirty = @(git status --porcelain)
	if ($dirty.Count -gt 0) {
		Write-Warn "$($dirty.Count) uncommittete Aenderungen - die gehen NICHT mit in den Deploy"
		$dirty | Select-Object -First 10 | ForEach-Object { Write-Info $_ }
	} else {
		Write-Ok 'Arbeitsverzeichnis sauber'
	}

	$ahead = [int](git rev-list --count "origin/$branch..HEAD")
	$behind = [int](git rev-list --count "HEAD..origin/$branch")
	if ($ahead -gt 0) { Write-Fail "$ahead Commit(s) noch nicht gepusht - erst 'git push'" }
	if ($behind -gt 0) { Write-Warn "origin/$branch ist $behind Commit(s) weiter als dein Stand - Coolify baut den neueren" }
	if ($ahead -eq 0 -and $behind -eq 0) { Write-Ok "HEAD = origin/$branch ($((git rev-parse --short HEAD).Trim()))" }

	if (-not $SkipCheck) {
		Write-Section 'svelte-check'
		# Es gibt Altlasten (Stand 2026-12-20: 68 Fehler, v. a. bits-ui-Typen),
		# die den Build nicht stoppen. Deshalb standardmaessig nur Warnung -
		# mit -StrictCheck wird daraus ein Abbruch.
		# PS 5.1 macht aus umgeleitetem stderr Fehlerobjekte - mit 'Stop' wuerde
		# schon die pnpm-Warnung das Skript beenden.
		$ErrorActionPreference = 'Continue'
		$checkOut = pnpm run check 2>&1 | ForEach-Object { "$_" }
		$checkExit = $LASTEXITCODE
		$ErrorActionPreference = 'Stop'
		$summary = $checkOut | Where-Object { $_ -match 'svelte-check found' } | Select-Object -Last 1
		if ($checkExit -eq 0) {
			Write-Ok 'svelte-check ohne Fehler'
		} elseif ($StrictCheck) {
			$checkOut | Where-Object { $_ -match '^(Error|Warn)' } | Select-Object -First 20 | ForEach-Object { Write-Info $_ }
			Write-Fail "svelte-check: $summary"
		} else {
			Write-Warn "svelte-check: $summary (Details: pnpm run check)"
		}
	}

	if (-not $SkipBuild) {
		Write-Section 'Produktions-Build'
		# Prozess-Umgebung schlaegt .env (Vite loadEnv), so entsteht dasselbe
		# Bundle wie in Coolify. Die alten Werte werden danach wiederhergestellt.
		$overrides = @{
			PUBLIC_DIRECTUS_URL          = Get-Setting 'DEPLOY_DIRECTUS_URL' 'https://cms.sv-koweg.de'
			PUBLIC_SITE_URL              = Get-Setting 'DEPLOY_SITE_URL' 'https://sv-koweg.de'
			PUBLIC_ENABLE_VISUAL_EDITING = 'false'
		}
		$saved = @{}
		foreach ($k in $overrides.Keys) {
			$saved[$k] = [Environment]::GetEnvironmentVariable($k)
			[Environment]::SetEnvironmentVariable($k, $overrides[$k])
		}
		try {
			pnpm run build
			$buildOk = ($LASTEXITCODE -eq 0)
		} finally {
			foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
		}
		if ($buildOk) { Write-Ok 'Build erfolgreich' } else { Write-Fail 'Build fehlgeschlagen' }

		Write-Section 'Secrets im Client-Bundle'
		$client = Join-Path $script:RepoRoot 'build\client'
		if (Test-Path $client) {
			$files = Get-ChildItem $client -Recurse -File -Include *.js, *.html, *.json
			$text = ($files | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
			$secretNames = 'DIRECTUS_FORM_TOKEN', 'FORM_HMAC_SECRET', 'PUBLIC_DIRECTUS_TOKEN', 'TARGET_DIRECTUS_TOKEN', 'DRAFT_MODE_SECRET', 'COOLIFY_TOKEN'
			$leaks = @()
			foreach ($n in $secretNames) {
				$v = Get-Setting $n
				if ($v -and $v.Length -ge 8 -and $text.Contains($v)) { $leaks += $n }
			}
			if ($leaks.Count -gt 0) {
				Write-Fail "Wert von $($leaks -join ', ') steckt in build/client"
			} else {
				Write-Ok "Keiner der $($secretNames.Count) Secret-Werte aus .env in build/client ($($files.Count) Dateien)"
			}
			if ($text.Contains($overrides.PUBLIC_DIRECTUS_URL)) { Write-Ok "Bundle zeigt auf $($overrides.PUBLIC_DIRECTUS_URL)" }
			else { Write-Warn "$($overrides.PUBLIC_DIRECTUS_URL) nicht im Client-Bundle gefunden" }
		} else {
			Write-Fail 'build/client fehlt'
		}
	}
} finally {
	Pop-Location
}

Write-Summary
if ($script:Failures -gt 0) { exit 1 }
