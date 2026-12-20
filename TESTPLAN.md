# Testplan SV Koweg – Frontend und Admin-Dashboard

Stand: 2026-12-06. Die Mengenangaben stammen aus der laufenden Directus-Instanz,
die Routen aus `src/routes`. Vor dem Go-Live einmal komplett durchgehen, danach
reicht der Smoke-Test (Abschnitt A und J).

Legende: ❗ = beim Prüfen schon als Problem bekannt, siehe [DEPLOYMENT.md](DEPLOYMENT.md).

---

## A. Smoke-Test (nach jedem Deploy)

- [ ] `/` lädt, Navigation und Footer sichtbar
- [ ] Container ist `healthy` (`docker ps`)
- [ ] Log zeigt `[hooks] Loaded 3 redirects` ohne Fehler davor
- [ ] Ein Bild aus Directus lädt (Datei-Transformationen funktionieren)
- [ ] Eine Formular-Anfrage kommt an und löst beide Mails aus
- [ ] Browser-Konsole ohne Fehler auf Startseite, einer Abteilungs- und einer Teamseite

---

## B. Frontend – Seiten

Alle 13 Seiten aus `pages` (Route `[...permalink]`):

- [ ] `/` Home
- [ ] `/join` Mitglied werden
- [ ] `/mitglieder` Mitgliederstruktur
- [ ] `/satzung` Satzung
- [ ] `/sponsoren` Sponsoren
- [ ] `/sportstaetten` Sportstätten
- [ ] `/vorstand` Vorstand
- [ ] ❗ `/blog` – Status `draft`, aktuell nicht erreichbar
- [ ] ❗ `/historie` – Status `unpublished`
- [ ] ❗ `/impressum` – Status `draft`, rechtlich Pflicht
- [ ] ❗ `/kontakt` – Status `draft`
- [ ] ❗ `/privacy-policy` – Status `draft`, rechtlich Pflicht
- [ ] ❗ `/sportlerklause` – Status `draft`

Weitere Routen:

- [ ] `/abteilungen/<slug>` für Tischtennis, Handball, Volleyball
- [ ] ❗ Bambinisport, Kegeln, Rollstuhltanz, Bogensport sind `unpublished` – entweder veröffentlichen oder aus der Navigation nehmen
- [ ] `/abteilungen/<slug>/teams/<teamSlug>` – Stichprobe je Abteilung (7 + 12 + 5 Teams)
- [ ] `/blog/<slug>` für alle 5 Beiträge
- [ ] `/events` Übersicht
- [ ] ❗ `/events/<slug>` – es existiert nur ein Event mit Titel und Slug `test-1`
- [ ] 404-Seite bei unbekanntem Pfad
- [ ] Trailing Slash: `/satzung/` verhält sich wie `/satzung`

Navigation und Verlinkung:

- [ ] Alle 34 Navigationseinträge führen auf eine existierende Seite
- [ ] Footer-Links, Social-Links aus `globals.social_links`
- [ ] Haupt-Sponsoren im Footer (7 Sponsoren)
- [ ] Breadcrumbs / Zurück-Links auf Team- und Abteilungsseiten

Redirects (3 Regeln aus `redirects`):

- [ ] ❗ Alle drei zeigen auf `/blog/bericht-1`, `-2`, `-3` – diese Slugs existieren
      nicht mehr. Der 301 landet also auf einer 404. Ziele korrigieren oder die
      Regeln löschen.
- [ ] Nach einer Änderung an den Redirects: Container neu starten, sonst greift
      sie nicht (siehe DEPLOYMENT.md, Falle 3)

---

## C. Frontend – Blöcke

Diese Blocktypen sind auf Seiten im Einsatz (Anzahl der Vorkommen):

- [ ] Richtext (16) – Überschriften, Listen, Links, Tabellen im Fließtext
- [ ] Person Card (8)
- [ ] Location Card (5) – Karte/Adresse
- [ ] Sponsor Gallery (4) – Karussell, Logos verlinkt
- [ ] Form (4) – siehe Abschnitt D
- [ ] Posts (3) – Beitragsliste, Paginierung
- [ ] Table (2) – Umbruch auf dem Handy
- [ ] Timeline (2)
- [ ] Gallery (2) – Lightbox, Bildreihenfolge
- [ ] Person Gallery (2) – Sortierung über `department_sort` / `team_sort`
- [ ] Hero (1) – Fallback-Bild, wenn kein Bild gesetzt (`PUBLIC_FALLBACK_IMAGE_ID`)
- [ ] Opening Time (1) – Öffnungszeiten
- [ ] Pricing (1)
- [ ] File Card (1) – Download startet, richtiger Dateiname

Verfügbar, aber nirgends eingesetzt – entweder testweise einbauen oder bewusst
ignorieren: Team Card, Team Gallery, Button, Button Group.

---

## D. Formulare und Bot-Schutz

Drei Formulare: Kontaktformular, Sportlerklause, Newsletter.

Normalfall je Formular:

- [ ] Pflichtfelder werden erzwungen, Fehlermeldungen auf Deutsch
- [ ] E-Mail-Feld prüft das Format
- [ ] Auswahlfelder (Anrede) senden den richtigen Wert
- [ ] Absenden erfolgreich → `success_message` bzw. Weiterleitung laut
      `on_success`
- [ ] Eintrag erscheint in Directus unter `form_submissions` mit allen Werten
- [ ] Datei-Upload (falls ein Formular ein Dateifeld bekommt)

Bot-Schutz (`src/lib/server/botGuard.ts`, `/api/forms/submit`):

- [ ] Honeypot gefüllt → Antwort `ok`, aber **kein** Eintrag in Directus
- [ ] Schneller als 2 Sekunden abgeschickt → „Bitte einen kurzen Moment warten"
- [ ] Mehr als 5 Absendungen in 10 Minuten von derselben IP → HTTP 429
- [ ] Formular älter als 2 Stunden → „Das Formular ist abgelaufen"
- [ ] Token manipuliert → abgelehnt
- [ ] `FORM_HMAC_SECRET` fehlt → **alle** Formulare melden „abgelaufen". Gutes
      Negativtest-Signal, falls in Produktion plötzlich nichts mehr geht.
- [ ] Direkter POST auf `/api/forms/submit` mit erfundener Feld-ID → die Feldnamen
      werden serverseitig aus Directus geholt, untergeschobene IDs greifen nicht
- [ ] Nach dem Lockdown: anonymer POST direkt an die Directus-API auf
      `form_submissions` wird abgelehnt

---

## E. E-Mail-Benachrichtigungen

Pro Formular zwei Mails (siehe `directus-emails/README.md`):

- [ ] Bestätigung erreicht den Absender, Betreff korrekt
- [ ] Anrede stimmt („Sehr geehrter Herr …" / „Sehr geehrte Frau …" / „Hallo …")
- [ ] Zusammenfassungstabelle enthält alle ausgefüllten Felder
- [ ] Auswahlfelder zeigen das Label, nicht den technischen Wert (`Herr` statt `male`)
- [ ] Mehrzeilige Nachricht behält die Zeilenumbrüche
- [ ] Sonderzeichen (`&`, `<`, Umlaute) kommen korrekt an
- [ ] Datum „Eingegangen am" in deutscher Schreibweise
- [ ] Admin-Mail erreicht die Vereinsadresse ❗ (steht noch auf einer privaten Adresse)
- [ ] „Direkt antworten"-Button öffnet das Mailprogramm mit der richtigen Adresse
- [ ] Backend-Link in der Admin-Mail öffnet den richtigen Eintrag ❗ (zeigt noch auf
      `directus.skeme.dev`)
- [ ] Darstellung in mindestens zwei Clients prüfen (Outlook und ein Webmailer)
- [ ] Mail landet nicht im Spam (SPF/DKIM für die Absenderdomain)
- [ ] Flow-Log in Directus ohne Fehler

---

## F. Admin-Dashboard – Rollen

Für jede Rolle einen Testaccount anlegen und einmal durchspielen. Die beiden
neuen Rollen kommen aus `directus-roles/apply-roles.cjs`.

### Administrator
- [ ] Login, alle Collections sichtbar und bearbeitbar

### Abteilungsleiter (Testperson als Leiter von Tischtennis eintragen)
- [ ] Login ins Backend funktioniert
- [ ] Eigene Abteilung bearbeitbar (Titel, Beschreibung, Hero-Bild)
- [ ] `slug` ist gesperrt
- [ ] Alle 7 Teams der Abteilung bearbeitbar
- [ ] Neues Team in der eigenen Abteilung anlegen und wieder löschen
- [ ] Trainingszeiten eines eigenen Teams anlegen/ändern/löschen
- [ ] Beitrag mit Bezug zur eigenen Abteilung anlegen und veröffentlichen
- [ ] Trainer einem eigenen Team zuordnen
- [ ] Person der eigenen Abteilung bearbeiten – E-Mail, Passwort und Rolle sind
      **nicht** sichtbar
- [ ] Bild hochladen und im Beitrag verwenden
- [ ] **Negativtest:** fremde Abteilung (Handball) ist lesbar, aber nicht speicherbar
- [ ] **Negativtest:** Team aus fremder Abteilung nicht bearbeitbar
- [ ] **Negativtest:** keine Benutzer anlegen oder löschen
- [ ] **Negativtest:** `forms` zeigt nur Titel, keine E-Mail-Konfiguration
- [ ] **Negativtest:** keine Einstellungen, Flows oder Rollen erreichbar

### Trainer (Testperson als Trainer von 2 Teams eintragen)
- [ ] Login ins Backend funktioniert
- [ ] Eigene Teams bearbeitbar (Titel, Beschreibung, Bild)
- [ ] Trainingszeiten der eigenen Teams anlegen/ändern/löschen
- [ ] Beitrag mit Bezug zu einem eigenen Team anlegen
- [ ] Bild hochladen
- [ ] **Negativtest:** Trainer-Zuordnung ist nicht änderbar – das verhindert
      Selbstzuweisung an fremde Teams (bewusste Entscheidung, siehe
      `directus-roles/README.md`)
- [ ] **Negativtest:** fremdes Team nicht bearbeitbar
- [ ] **Negativtest:** Abteilung nicht bearbeitbar
- [ ] **Negativtest:** eigenes Profil ja, andere Benutzer nein

### Bestehende Rollen
- [ ] Editor / Inhaltsadmin: Inhalte pflegen, keine Einstellungen
- [ ] ❗ Writer: hängt an einer Policy mit `admin_access: true` und ist damit
      faktisch Administrator – vor dem Go-Live trennen und danach erneut prüfen
- [ ] Anonym (ohne Login): `/settings` und `/users` der Directus-API liefern 403

---

## G. Admin-Dashboard – Redaktionsalltag

- [ ] Neue Seite anlegen, Blöcke hinzufügen, sortieren, löschen
- [ ] Seite von `draft` auf `published` setzen → erscheint im Frontend
- [ ] Beitrag anlegen, Bild setzen, SEO-Felder füllen
- [ ] Event anlegen mit Anmeldeformular
- [ ] Sponsor anlegen und in der Galerie einsortieren
- [ ] Navigation umsortieren → Reihenfolge ändert sich im Frontend
- [ ] Redirect anlegen → wirkt erst nach Neustart des Frontends
- [ ] Medien-Upload: großes Bild, SVG, PDF
- [ ] Live Preview / Visual Editing (in Produktion ist
      `PUBLIC_ENABLE_VISUAL_EDITING=false`, also hier nur auf Staging testen)
- [ ] Neue Collection oder neues Feld anlegen → **Public-Leserecht nicht vergessen**,
      sonst liefert das Frontend still eine leere Relation

Flows:

- [ ] „Form Submissions → Email Notifications" läuft ohne Fehler
- [ ] „Redirects" greift beim Speichern einer Seite
- [ ] AI-Flows (Ghostwriter, Image Generator) – nur wenn ein OpenAI-Key gesetzt ist
- [ ] „Utils → Duplicate Page" funktioniert

---

## H. Darstellung und Barrierefreiheit

- [ ] Mobil (375 px), Tablet (768 px), Desktop – Startseite, Abteilung, Team, Beitrag
- [ ] Navigation als Burger-Menü auf dem Handy, schließt nach Klick
- [ ] Accessibility-Widget (`AccessibilityWidget.svelte`) funktioniert und bleibt
      über Seitenwechsel erhalten
- [ ] Tastaturbedienung: Tab-Reihenfolge, Fokus sichtbar, Formular ohne Maus
      absendbar
- [ ] Bilder haben Alt-Texte
- [ ] Kontraste (Akzentfarbe `#161A4E` auf Weiß)
- [ ] Schriften (Quicksand) laden aus `static/fonts`, kein Fallback-Flackern

---

## I. SEO und Metadaten

- [ ] Seitentitel und Meta-Description je Seitentyp
- [ ] Open-Graph-Bild beim Teilen eines Beitrags
- [ ] Canonical-URL nutzt `PUBLIC_SITE_URL`, nicht die Staging-Domain
- [ ] ❗ `robots.txt` und `sitemap.xml` existieren nicht – entscheiden, ob nötig
- [ ] Keine `noindex`-Reste aus der Staging-Phase
- [ ] Favicon und Icons laden

---

## J. Technik und Betrieb

- [ ] Im Client-Bundle steckt kein Directus-Token:
      `grep -r "PUBLIC_DIRECTUS_FORM_TOKEN\|PUBLIC_DIRECTUS_TOKEN" build/client`
      findet nichts
- [ ] Die gebackene `PUBLIC_DIRECTUS_URL` zeigt auf die Produktionsinstanz, nicht
      auf `directus.skeme.dev`
- [ ] `/api/draft` und `/api/migrate` sind entfernt oder absichtlich vorhanden
- [ ] `/api/search` liefert sinnvolle Ergebnisse
- [ ] Verhalten bei abgeschaltetem Directus: Seite liefert eine Fehlerseite, keinen
      Stacktrace
- [ ] 429-Retry greift (`directus.ts` versucht es bis zu dreimal)
- [ ] Container-Neustart: Seite kommt ohne Handgriff wieder hoch
- [ ] HTTPS erzwungen, HTTP leitet um
- [ ] Ladezeit der Startseite messen (Lighthouse)
