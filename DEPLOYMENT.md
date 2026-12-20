# Production Deployment

Stand: 2026-12-06. Alle Angaben sind am Repo und an der laufenden Directus-Instanz
geprüft, nicht aus Erinnerung geschrieben.

## Architektur

| Teil | Technik | Hinweis |
| --- | --- | --- |
| Frontend | SvelteKit + `adapter-node`, Docker, Port 3000, eigene Coolify-Application | live unter `https://sv-koweg.de` (geprüft 2026-12-20) |
| Backend | Directus 11.17.4, eigene Coolify-Ressource | `https://cms.sv-koweg.de`; `directus.skeme.dev` ist nur noch die alte Quelle |
| Server | Coolify auf `87.106.161.47` (IONOS) | `www.sv-koweg.de` zeigt dorthin, ist in Coolify aber nicht als Domain eingetragen → selbstsigniertes Zertifikat |

## 1. Umgebungsvariablen

Entscheidend ist der Unterschied zwischen Build- und Laufzeit. `$env/static/*`
wird beim Build ins Bundle gebacken, `$env/dynamic/private` erst zur Laufzeit
gelesen.

### Build-Zeit (als `--build-arg`, sonst schlägt der Build fehl)

| Variable | Verwendet in | Produktionswert |
| --- | --- | --- |
| `PUBLIC_DIRECTUS_URL` | 14 Stellen, u. a. `directus.ts` | URL der **Produktions**-Directus-Instanz |
| `PUBLIC_SITE_URL` | `+layout.server.ts`, SEO | `https://www.sv-koweg.de` |
| `PUBLIC_ENABLE_VISUAL_EDITING` | Layout, Blocks | `false` |
| `PUBLIC_FALLBACK_IMAGE_ID` | `HeroImage.svelte` | Datei-ID aus der Produktionsinstanz |
| `DRAFT_MODE_SECRET` | `blog/[slug]/+page.server.ts` | eigenes Secret |

### Laufzeit (beim `docker run` / in der Plattform-Konfiguration)

| Variable | Verwendet in | Ohne sie passiert |
| --- | --- | --- |
| `DIRECTUS_FORM_TOKEN` | `src/lib/server/formSubmit.ts:35` | Formular-Submit wirft „DIRECTUS_FORM_TOKEN ist nicht gesetzt" |
| `FORM_HMAC_SECRET` | `src/lib/server/botGuard.ts:5` | **jedes** Formular antwortet „Das Formular ist abgelaufen" – `verifyFormToken` gibt ohne Secret immer `invalid` zurück (fail closed) |

### Nicht mehr nötig

- `PUBLIC_DIRECTUS_TOKEN` – nur in `generateDirectusTypes.ts` über `process.env`,
  also ein reines Dev-Werkzeug. Gehört **nicht** in den Produktionsbuild.
- `PUBLIC_DIRECTUS_FORM_TOKEN` – kommt im `src/` nicht mehr vor, seit der Submit
  serverseitig läuft. Steht aber noch als `ARG`/`ENV` im Dockerfile sowie in
  `.env` und `.env.example`. Entfernen, sonst wird ein Token mit Schreibrecht
  weiter ins Client-Bundle gebacken.

## 2. Vier Fallen im aktuellen Setup

1. **Ein Image pro Umgebung.** Die `PUBLIC_*`-Werte stecken im Bundle. Ein Image,
   das gegen `directus.skeme.dev` gebaut wurde, zeigt in Produktion weiter dorthin
   – egal welche Env-Variablen der Container bekommt.
2. **Runtime-Envs fehlen im Dockerfile.** Die zweite Stage setzt nur `NODE_ENV`,
   `HOST`, `PORT`. `DIRECTUS_FORM_TOKEN` und `FORM_HMAC_SECRET` müssen von außen
   kommen.
3. **Redirects nur beim Prozessstart.** `hooks.server.ts` lädt sie einmal im
   Modul-Scope. Eine Änderung in Directus wirkt erst nach einem Neustart des
   Containers. Fällt Directus beim Start aus, läuft die Seite ohne Redirects
   weiter (der Fehler wird nur geloggt).
4. **Rate-Limit ist in-memory.** `botGuard.ts` hält die Zähler im Prozess. Mit
   mehreren Replicas zählt jede für sich – also entweder eine Instanz oder den
   Rate-Limit vorziehen (Reverse Proxy).

## 3. Code aufräumen

- [x] `src/routes/api/migrate/+server.ts` (0 Byte) gelöscht
- [x] `src/routes/api/draft/+server.ts` gelöscht – war ungenutzt und hatte keine
      Referenzen. `DRAFT_MODE_SECRET` bleibt nötig, die Draft-Vorschau läuft über
      `?token=` in `blog/[slug]/+page.server.ts`.
- [x] `PUBLIC_DIRECTUS_FORM_TOKEN` aus `Dockerfile`, `.env` und `.env.example`
      entfernt; die Laufzeit-Variablen sind im Dockerfile jetzt dokumentiert
- [ ] Kein `robots.txt`, kein `sitemap.xml` in `static/` → entscheiden, ob nötig
- [ ] `pnpm lint` und `pnpm run check` laufen lassen
- [ ] `pnpm run build` – läuft durch (am 2026-12-06 in 30 s geprüft)

## 4. Inhaltliche Blocker in Directus

**6 von 13 Seiten sind nicht veröffentlicht.** Die Fetcher filtern auf
`status: published` (`fetchers.ts:604`), die Seiten sind also nicht erreichbar:

| Permalink | Titel | Status |
| --- | --- | --- |
| `/blog` | Blog | draft |
| `/historie` | Vereinshistorie | unpublished |
| `/impressum` | Imprint | draft |
| `/kontakt` | Kontakt | draft |
| `/privacy-policy` | Datenschutzerklärung | draft |
| `/sportlerklause` | Sportlerklause | draft |

`/impressum` und `/privacy-policy` sind in Deutschland Pflicht – damit kann die
Seite nicht online gehen.

Weitere Punkte:

- [ ] E-Mail-Templates: Admin-Empfänger steht bei Kontaktformular und
      Sportlerklause auf `lukas.schneider@hszg.de` → auf eine Vereinsadresse ändern
- [ ] Newsletter-Formular zeigt noch auf `sales@example.com` (Platzhalter aus dem
      Directus-Template)
- [ ] `globals.directus_url` steht auf `http://0.0.0.0:8055` → Produktions-URL
      eintragen
- [ ] Der Backend-Link im Admin-E-Mail-Template zeigt fest auf
      `directus.skeme.dev` (siehe `directus-emails/README.md`)

## 5. Directus produktiv setzen

- [ ] **Schema übertragen.** Das Schema lebt in der laufenden Instanz,
      `snapshot.yaml` ist nur ein Export. Vor der Migration `pnpm run snapshot`
      neu ziehen. `docker/directus-entrypoint.sh` wendet den Snapshot beim Start
      automatisch an (`directus schema apply --yes`).
- [ ] **SMTP konfigurieren** (`EMAIL_TRANSPORT` etc.). Ohne das scheitert die
      `mail`-Operation still im Flow-Log – es kommen schlicht keine
      Formular-Mails an.
- [ ] **Public-Leserechte prüfen.** Das Frontend liest anonym. Eine Collection
      ohne Leserecht liefert keinen Fehler, sondern eine leere Relation.
- [ ] **Formular-Lockdown** (bisher offen): Jetzt, wo der Submit serverseitig mit
      `DIRECTUS_FORM_TOKEN` läuft, das `create`-Recht auf `form_submissions` aus
      der Public-Policy entfernen und den alten Token des „Frontend Bot User"
      widerrufen.
- [ ] **Rollen einspielen:** `node directus-roles/apply-roles.cjs`
- [ ] **Writer-Rolle entschärfen.** Sie hängt an der Policy `$t:public_label`,
      die `admin_access: true` hat – wer Writer ist, ist faktisch Administrator.
- [ ] **Accounts aufräumen:** Beispiel-Accounts (`writer@example.com`,
      `cms@example.com`) löschen, Zahl der Administratoren prüfen, doppelte
      „Administrator"-Policies zusammenführen (es existieren drei).
- [ ] **CORS und Referrer** auf die Produktionsdomain begrenzen.
- [ ] **Backup** der Datenbank und des Upload-Verzeichnisses einrichten.

## 6. Deployen (Coolify)

Coolify baut aus `origin/master` auf GitHub – was nicht gepusht ist, geht nicht
mit. Die Skripte in `scripts/deploy/` erledigen den Ablauf:

| Skript | Was es tut | Braucht |
| --- | --- | --- |
| `preflight.ps1` | Git gepusht?, `svelte-check`, Produktions-Build, Secrets im Client-Bundle | nur lokal |
| `check-env.ps1` | Coolify-Variablen: Build-Flags, Runtime-Secrets, Altlasten, `ADDRESS_HEADER`, www-Domain | Coolify-API |
| `deploy.ps1` | preflight → check-env → Deploy auslösen → Status verfolgen → Smoke-Test | Coolify-API |
| `smoke-test.ps1` | Live-Prüfung von Website und Directus (nur lesend) | nichts |

Einmalig in die `.env` (Vorlage in `.env.example`): `COOLIFY_URL`,
`COOLIFY_TOKEN` (API-Token mit `read` + `deploy`), `COOLIFY_APP_UUID`.

```powershell
.\scripts\deploy\deploy.ps1
```

Nur Neustart, ohne Build – reicht nach geänderten Redirects oder
Runtime-Variablen (Falle 3):

```powershell
.\scripts\deploy\deploy.ps1 -Restart
```

Geänderte `PUBLIC_*`-Werte oder `DRAFT_MODE_SECRET` brauchen dagegen einen
neuen Build (Falle 1). Neue Secrets erzeugst du mit:

```powershell
openssl rand -hex 32
```

Danach weiter mit [TESTPLAN.md](TESTPLAN.md).

## 7. Nach dem Go-Live

- [ ] Logs auf `[hooks] Loaded N redirects` prüfen – steht dort ein Fehler, war
      Directus beim Start nicht erreichbar
- [ ] Eine echte Formular-Anfrage absenden und beide Mails kontrollieren
- [ ] Monitoring auf `/` (Healthcheck) und auf die Directus-Instanz
