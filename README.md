# SNAIL

## Simple New-project Automation &amp; Installation Launcher

Ein grafischer Assistent für Windows Server, der Anwendungen auf Basis der **projektvorlage** (PHP 8.5+, IIS, PostgreSQL 18, `config.php`) **installiert und aktualisiert**: Programmcode aus der GitHub-ZIP, Datenordner, IIS-App-Pool und Website, gehärtete Ordnerrechte, optional eine Firewallregel, PostgreSQL-Rolle und Datenbank, `config.php` (mit dem Schlüssel `app.key`), Migrationen, erster Administrator, Eintrag in der `services.json` (App-Switcher), Windows-Aufgabe – und zum Schluss die Selbstprüfung der Anwendung und das Prüfskript der Vorlage.

Den Server richtet vorher **[WIPP](../WIPP)** ein (IIS, PHP, PostgreSQL, pgAdmin, optional Python). SNAIL liest dessen Schnittstellendateien unter `C:\ProgramData\WIPP` und funktioniert ohne sie auch auf einem anders eingerichteten Server. Der Vertrag zwischen SNAIL und den Anwendungen steht in der projektvorlage unter `docs/03-installation-betrieb.md`.

Aktueller Stand: **SNAIL 7.16**. SNAIL 7 ist nur für die projektvorlage (PostgreSQL, `config.php`); MySQL und `.env` gibt es nicht mehr. Entfernen von Installationen gehört bewusst nicht zum Umfang.

## Katalog und Server

| | Woher | Inhalt |
|---|---|---|
| **Katalog** | `projekte.json` neben der EXE – wird mit SNAIL ausgeliefert, wächst mit jedem neuen Programm und wird bei jedem SNAIL-Update mitkopiert | welche Programme es gibt (`dienste`): Name, Icon, Farbe, Logo, Beschreibung, vorgeschlagene ZIP, Upload-Grenze, zusätzliche PHP-Module, `braucht` |
| **Installationen** | vom Server: jeder Ordner `C:\AK\<Ordner>` mit `config.php` **und** `bin\console` → `php bin\console info` | Dienst (`app.service`), Mandant (`app.installation`), Adresse, Pfade, Datenbank (ohne Passwort), Upload-Grenze, Version. Port aus dem IIS-Binding der gleichnamigen Website, Mandanten-Name aus der `services.json` |

Es gibt keine zusätzliche Zustandsdatei: Wird der Katalog ausgetauscht, erkennt SNAIL die Installationen trotzdem (fehlt ein Dienst im Katalog, gilt sein Name aus der `services.json` bzw. `app.name`). Mehrere Mandanten desselben Programms auf einem Server – mit eigenem Port und eigener öffentlicher Adresse – sind der Normalfall.

## Ablauf

1. **Auswahl** – zwei Bereiche: „Auf diesem Server installiert“ (Dienst – Mandant, Ordner, Port, Adresse, Version) und „Katalog – neu installieren“.
2. **Angaben** (nur Neuinstallation) – siehe [Eingabeseite](#eingabeseite).
3. **Prüfen** – bevor irgendetwas geändert wird: Administrator, IIS/appcmd, URL Rewrite, WebDAV (Warnung), Windows-Firewall aktiv (Warnung), PHP-Version und -Module nach `requirements` der Vorlage, Python (falls `braucht`), psql, PostgreSQL erreichbar und Superuser-Anmeldung, Programmcode nach Vorlage aufgebaut, ZIP passt zum Katalog-Eintrag (Warnung, siehe unten), Port frei, Datenpfade, Datenbank, `services.json`, Mandanten-Schlüssel, Logo. Eingaben: ZIP-Datei oder vorhandener Programmordner, beim Aktualisieren die Sicherung, Superuser-Passwort (mit „Verbindung testen“).
4. **Installation** – Schrittliste mit Live-Status und Protokoll daneben. Jeder Schritt ist wiederholbar; „Erneut versuchen“ macht dort weiter, wo es geklemmt hat.
5. **Fertig** – Zugangsdaten; Initialpasswort, DB-Passwort und `app.key` (wenn SNAIL ihn erzeugt oder nachgetragen hat) nur **maskiert** (`********`), je Wert „Anzeigen“/„Verbergen“ und „Kopieren“ (kopiert in die Zwischenablage, ohne anzuzeigen; seit 7.6, damit sie nicht in Bildschirmfotos landen – die Zugangsdatei bleibt unverändert). Ein DB-Passwort aus der vorhandenen `config.php` (Wiederholen) ist kein neues Geheimnis: „vorhanden, unverändert“ ohne Knöpfe, Sicherung (Ort, Größe), Hinweise von `php bin\console check`, Ergebnis von `tools\windows-pruefung.ps1`; Schaltflächen: Anwendung öffnen, lokal öffnen, `config.php` öffnen, Prüfbericht, Zugangsdaten-Datei, zurück zur Auswahl.

| Auswahl | Programmcode | Modus |
|---|---|---|
| Katalog | ZIP (oder ein schon befüllter Ordner ohne `config.php`) | **Neuinstallation** |
| Installiert | vorhandener Ordner | **Einrichtung wiederholen** – alles angleichen, Code bleibt |
| Installiert | ZIP | **Aktualisieren** |

### Eingabeseite

| Feld | Vorschlag | Hinweis |
|---|---|---|
| Mandant | Auswahl der Schlüssel aus der `services.json` + „neuer Mandant“ | **gleicher Kunde in mehreren Diensten = gleicher Schlüssel**, sonst verliert der App-Switcher den Mandanten beim Programmwechsel. Schlüssel, die für diesen Dienst schon installiert sind, sind markiert |
| Mandanten-Schlüssel | `standard` bei der allerersten Installation, sonst leer | `app.installation`: `a-z`, `0-9`, `_`, `-`, erstes Zeichen Buchstabe oder Ziffer, max. 64 |
| Mandanten-Name | aus der `services.json` beim gewählten Schlüssel | Anzeige im App-Switcher; steht zusätzlich in der Zugangsdatei, damit er einen Abbruch vor dem `services.json`-Schritt übersteht |
| Öffentliche URL | leer = `http://localhost:<port>/` | `app.url` und `url` in der `services.json`; falls ein Cloudflare Tunnel genutzt wird, die `https://…`-Adresse |
| Port | nächster freie ab `einstellungen.portStart` (21100); gibt es die Website schon (abgebrochener Lauf), deren Port | frei heißt: in keinem IIS-Binding, kein TCP-Listener, nicht in `netsh interface ipv4 show excludedportrange protocol=tcp`. HTTP.sys trägt den Port jeder laufenden Website dort ein – der Port der eigenen Website zählt deshalb nicht als reserviert. Änderbar, die Eingabe wird genauso geprüft |
| Upload-Grenze (MB) | aus dem Katalog (`uploadsMaxMb`, Standard 25) | `uploads.max_mb` und IIS-Grenze der Website |
| Admin-Login, -Name, -E-Mail | `admin`, `Administrator`, leer | die E-Mail braucht die Cloudflare-SSO-Anmeldung |
| Datenordner | `D:\AK\<Ordner>`; ohne D: (oder kein Festplattenlaufwerk) `C:\AKDaten\<Ordner>` | darin Data, Cache, Logs, Temp; einzeln änderbar unter „Details“ |
| Im Netzwerk erreichbar | aus | legt eine Firewallregel an (Vorschau auf der Seite) – ohne Häkchen ist der Port nur auf dem Server erreichbar; das reicht, falls ein Cloudflare Tunnel auf `localhost:<port>` zeigt |
| Cloudflare Access | leer | nur falls genutzt: **Team-Name** → `cloudflare.team_domain`, z. B. `firma` (für `firma.cloudflareaccess.com`; die lange Form kürzt SNAIL selbst), **AUD-Tag** → `cloudflare.aud` (*Application Audience Tag* der Access-Anwendung: Cloudflare Zero Trust → Access → Applications → Anwendung → Overview), Haken „Verbindungs-Waechter immer an“ → `.guard` `true` (sonst Standard der Vorlage). Später nachtragen: siehe [Cloudflare Access nachtragen](#cloudflare-access-nachtragen-7132) |
| E-Mail-Versand | aus | `mail.*`; das Passwort landet nur in der `config.php` |

Ordner/Site/App-Pool, Programmordner, Datenbank und Windows-Aufgabe werden daneben **angezeigt, nicht eingegeben** – sie folgen aus Dienst und Mandanten-Schlüssel.

### Schritte

| Schritt | Neuinstallation / Wiederholen | Aktualisieren |
|---|---|---|
| Windows-Aufgaben anhalten | Wiederholen: wie Aktualisieren | **erster Schritt** (seit 7.11): Aufgaben unter `\AK\` mit Namen `<Ordner> Aufgabenplanung` bzw. `<Ordner> …` deaktivieren, laufende Exemplare abwarten (höchstens 300 s, nie hart beenden). Läuft danach noch eine, bricht SNAIL ab, **bevor** etwas geändert ist. Nach `migrate` wieder aktivieren – auch nach Fehler oder Abbruch (`finally`); eine vom Admin deaktivierte Aufgabe bleibt aus |
| Sicherung | – | `pg_dump -Fc` + Kopie der `config.php` nach `<Datenordner>\Sicherung\<Zeit>\` (nur Administratoren/SYSTEM). Abwählbar nur mit dem Pflicht-Häkchen „Ich habe eine andere funktionierende Sicherung (z. B. Veeam/VM-Sicherung)“ – steht im Protokoll |
| Programmcode | ZIP in einen Temp-Ordner außerhalb von `C:\AK` entpacken, Projektstamm erkennen (Ordner mit `bin\console` und `public\index.php`, auch bei doppelter Verschachtelung), mit `robocopy /MIR` nach `C:\AK\<Ordner>`, Temp-Ordner löschen | App-Pool anhalten, `robocopy /MIR … /XF C:\AK\<Ordner>\config.php` (voller Pfad!); der App-Pool bleibt **bis nach `migrate`** aus (IIS antwortet 503), damit keine Anfrage halb kopierten Code oder eine halb migrierte Datenbank sieht. `app_offline.htm` hilft hier nicht – das kennt nur das ASP.NET Core Module, nicht FastCGI/PHP |
| Datenordner | Data, Cache, Logs, Temp anlegen | fehlende ergänzen (Pfade aus der `config.php`) |
| Virenscanner | Defender-Ausnahmen (immer, wenn `Add-MpPreference` da ist – auch bei passivem oder abgeschaltetem Defender) für Programmordner, `paths.temp`, `paths.cache` – **nie** `paths.data` (siehe [Virenscanner-Ausnahmen](#virenscanner-ausnahmen-715)). Anderer Virenscanner: Warnung mit Produkt und Pfaden. Nicht fatal, abwählbar | gleich (idempotent) |
| IIS | App-Pool (kein verwalteter Code, ApplicationPoolIdentity), Website auf `<Ordner>\public`, Binding `http *:<port>:` **nur beim Anlegen**, anonyme Anfragen als App-Pool-Benutzer (`userName=""`), Upload-Grenze je Website (`/commit:apphost`) | angleichen – **Bindings einer vorhandenen Website fasst SNAIL nie an** |
| Kaltstart vermeiden | App-Pool `processModel.idleTimeout` 0, `startMode` AlwaysRunning, kein Recycling nach Laufzeit (`periodicRestart.time` 0), dafür genau ein Zeitpunkt täglich `03:MM` (MM aus dem Ordnernamen, je Programm versetzt, stabil); Website/Anwendung `preloadEnabled`, `applicationInitialization` mit `doAppInitAfterRestart` und Aufwärm-URL `/aufwaermen` (steht sie nicht in `config\routes.php` – Vorlage vor 1.64 –, dann `/login`) (in der `applicationHost.config`, nicht in `public\web.config`). Seit 7.12, nicht fatal | gleich (idempotent: fremde Zeitpunkte am Pool und Aufwärm-URLs werden ersetzt). Seit 7.12.1 liest SNAIL den Zeitplan aus dem Abschnitt `applicationPools` und entfernt nur Einträge, die am Pool selbst stehen; geerbte aus `applicationPoolDefaults` bleiben (Hinweis „recycelt zusätzlich um …“). Scheitert der Zeitplan, gibt es eine Warnung, Preload und Aufwärmen laufen trotzdem. Seit 7.12.2 gilt dasselbe für die Aufwärm-Seite: entfernt werden nur Seiten, die an der Website selbst stehen (nicht die von der Serverebene geerbten), gescheitertes Setzen ist eine Warnung mit dem Befehl für Hand. Beim Aktualisieren bleibt der Pool dabei aus; er startet nach `migrate` und wärmt sich dann auf |
| Rechte | Programmordner, Datenordner, `C:\AK` (siehe [Rechte](#rechte)) | angleichen |
| Firewall | nur auf Wunsch: Regel `SNAIL <Ordner> (TCP <port>)` | – |
| PostgreSQL | Rolle und Datenbank (siehe [PostgreSQL](#postgresql)) | – |
| `config.php` | aus `config.example.php` mit neu erzeugtem `app.key`; eine vorhandene wird **nie** überschrieben | – (bleibt) |
| `app.key` nachtragen | Wiederholen: nur wenn `app.key` fehlt oder leer ist (siehe [app.key](#appkey)) | ebenso, nach dem neuen Programmcode |
| `migrate` | `php bin\console migrate` | ebenso |
| Datenbank-Locale | prüfen (siehe [Locale der Datenbank](#locale-der-datenbank)); passt sie nicht: Hinweis auf „Fertig“, nichts geändert | ebenso |
| Administrator | `php bin\console user:create <login> "<Name>" admin [email]`, Initialpasswort wird angezeigt und abgelegt. Beim Wiederholen nur, wenn es noch **kein** Benutzerkonto gibt | – |
| `services.json` | Dienst und Installation ergänzen/angleichen, Logo nach `C:\AK\logos\` | ebenso |
| Windows-Aufgabe | `setup\Aufgabenplanung\aufgabe_erstellen.ps1 -ProjektPfad … -PhpExe … -Unbeaufsichtigt` (Exit 0/1/2/3), danach einmal anstoßen (`Start-ScheduledTask`), Ende abwarten (höchstens 2 Minuten), Ergebnis 0 erwartet, sonst Warnung | ebenso |
| `check` | `php bin\console check` – Exit 0 = startklar (Warnungen auf „Fertig“), Exit 1 = Einrichtung fehlgeschlagen | ebenso; neue Konfigurationsschlüssel meldet `check` als Hinweis |
| Prüfskript | `tools\windows-pruefung.ps1 -Url http://localhost:<port>` unter **Windows PowerShell 5.1**, Bericht nach `C:\ProgramData\SNAIL\pruefberichte\` | ebenso |

`app.key` nachtragen, `services.json`, Windows-Aufgabe und Prüfskript halten die Installation nicht an: Scheitern sie, steht der Grund auf „Fertig“. Alle anderen Schritte bauen aufeinander auf und brechen bei einem Fehler ab. **Neue Konfigurationsschlüssel** nach einem Update ergänzt SNAIL nicht selbst (Ausnahme: `app.key`, `app.key_previous`, `mail.redirect_to`, siehe [app.key](#appkey)) – die Anwendung läuft mit Standardwerten weiter (Vorlage, `docs/04`), `check` nennt sie, „Fertig“ bietet „config.php öffnen“.

### Fertig: Hinweis auf die Ersteinrichtung

Seit 7.12.6 steht nach einem erfolgreichen Lauf (Neuinstallation, Wiederholen, Aktualisieren) unter den Zugangsdaten: „Naechster Schritt: Melden Sie sich als Administrator an und oeffnen Sie System -> Einstellungen -> Ersteinrichtung (Adresse: `<Programm-URL>/system/einrichtung`) …“ – nur wenn das Programm die Route hat (`'GET /system/einrichtung'` in `config\routes.php`, Vorlage ab v2.11); ältere Stände bekommen keinen Hinweis. Die Adresse ist die `url` des Programms (`app.url`, so auch in der `services.json`). Kein neuer Schlüssel, keine neue Konsolenausgabe.

## Namen und Ordner

| | Erste Installation eines Dienstes | Jede weitere desselben Dienstes |
|---|---|---|
| `<Ordner>` | `<dienst>` (z. B. `olaf`) | `<dienst>-<installation>` (z. B. `olaf-beispiel`) |
| Programm | `C:\AK\olaf` | `C:\AK\olaf-beispiel` |
| Daten (Vorschlag) | `D:\AK\olaf\{Data,Cache,Logs,Temp}` | `D:\AK\olaf-beispiel\…` |
| IIS-Site, App-Pool | `olaf` | `olaf-beispiel` |
| Windows-Aufgabe | `\AK\olaf Aufgabenplanung` | `\AK\olaf-beispiel Aufgabenplanung` |
| Datenbank / Rolle | `olaf` / `olaf_user` | `olaf_beispiel` / `olaf_beispiel_user` |

„Erste Installation“ entscheiden die am Server gefundenen Installationen: Gibt es den Dienst schon, wird es `<dienst>-<installation>`. Ist der Dienst noch nicht installiert, aber `C:\AK\<dienst>` trotzdem belegt (dort liegt eine `config.php`, oder eine fremde IIS-Website heißt so, z. B. eine alte Site `Olaf` aus `C:\inetpub`), ebenfalls.

## Der Katalog (projekte.json)

```json
{
  "format": 1,
  "einstellungen": {
    "programmOrdner": "C:\\AK",
    "datenOrdner": "D:\\AK",
    "zeitzone": "Europe/Berlin",
    "portStart": 21100,
    "phpExe": "",
    "psqlBin": "",
    "postgresPort": 0
  },
  "dienste": [
    {
      "key": "olaf",
      "name": "Olaf",
      "icon": "package",
      "tone": "info",
      "logo": "logos/olaf.svg",
      "description": "Warenwirtschaft",
      "zip": "olaf-main.zip",
      "uploadsMaxMb": 250,
      "phpModule": [],
      "braucht": ["python"]
    }
  ]
}
```

**`einstellungen`** (alles optional)

| Feld | Standard | Bedeutung |
|---|---|---|
| `programmOrdner` | `C:\AK` | Programme; dort liegen auch `services.json` und `logos\` |
| `datenOrdner` | `D:\AK` | Vorschlag für den Datenordner (`<datenOrdner>\<Ordner>`); fehlt das Laufwerk: `C:\AKDaten` |
| `zeitzone` | `Europe/Berlin` | `app.timezone` |
| `portStart` | `21100` | ab hier schlägt SNAIL den nächsten freien Port vor (1024–65535) |
| `phpExe` | leer | übersteuert `php-pfad.txt` von WIPP (Datei oder Ordner) |
| `psqlBin` | leer | übersteuert `bin` aus `postgres.json` (Ordner mit `psql.exe`, `pg_dump.exe`) |
| `postgresPort` | `0` | übersteuert `port` aus `postgres.json` (0 = automatisch, ohne WIPP 5432) |

**`dienste[]`**

| Feld | Pflicht | Bedeutung |
|---|---|---|
| `key` | ja | `app.service` und Schlüssel in der `services.json`: `a-z`, `0-9`, `_`, `-`, erstes Zeichen Buchstabe oder Ziffer, max. 64 |
| `name` | ja | Anzeigename, `app.name` (ohne Mandant), `mail.from_name` |
| `icon`, `tone`, `description` | – | für die `services.json` (Icon aus dem Designsystem – SNAIL zeichnet in seinen Listen `archive` und `box` selbst, andere als Buchstabenkachel in der Farbe von `tone`; `tone`: `info`, `success`, `warning`, `danger`, `primary`, `purple`, `amber`, `muted`, `neutral`) |
| `logo` | – | Bilddatei neben der `projekte.json` (z. B. `logos/olaf.svg`), wird mit SNAIL ausgeliefert; svg, png, webp, jpg, höchstens 1 MB, Format am Inhalt erkannt (Base64 geht auch). SNAIL kopiert es nach `C:\AK\logos\<dienst>.<ext>` |
| `zip` | – | vorgeschlagene ZIP-Datei (relativ zur `projekte.json`); auf „Prüfen“ per Dateidialog änderbar |
| `uploadsMaxMb` | – | Vorschlag für die Upload-Grenze (1–4000, Standard 25) |
| `phpModule` | – | zusätzliche PHP-Module über `requirements.extensions` der Vorlage hinaus |
| `braucht` | – | `["python"]`: SNAIL prüft, dass `python.exe` vorhanden ist (PATH, Registry; WIPP installiert es optional), und trägt den Pfad als `python.exe` in die `config.php` ein, **wenn** die `config.example.php` des Projekts diesen Schlüssel hat. Die Skripte laufen über den Aufgabenplaner der Anwendung (`tasks:run`), nicht als eigene Windows-Aufgaben |
| `anfrageMinMb` | 0 | kleinste Upload-Grenze der Website in MB, unabhängig von `uploads.max_mb` (werner: **48** für die KI-Routen, siehe [Server-Werte für KI](#server-werte-für-ki-über-das-dms)) |
| `memoryMinMb` | 256 | `memory_limit`, unter dem „Prüfen“ warnt (werner: **512**) |
| `anmeldestelle` | false | `true` = das DMS eines Mandanten (werner): `auth.mode = 'provider'`, siehe [Anmeldung über das DMS](#anmeldung-über-das-dms-a5) |

**ZIP und Katalog-Eintrag:** Auf „Prüfen“ warnt SNAIL, wenn die gewählte ZIP nicht zum Eintrag passt – zuerst nach `app.service` in der `config.example.php` der ZIP (die Vorlage selbst: `projekt`, werner: `werner`), sonst nach dem Projektstamm gegen den Namen der vorgeschlagenen ZIP (`zip` `werner-main.zip` → Projektstamm `werner-main`). Beim Aktualisieren gilt dasselbe gegen den installierten Dienst. Es bleibt eine Warnung: Ein Programm kann bewusst aus einer anderen ZIP installiert werden (z. B. die Vorlage als Renate zum Testen).

Die Liste „Katalog – neu installieren“ zeigt Name, Schlüssel und Beschreibung in eigenen Spalten (z. B. „werner | werner | DMS“); in die `services.json` gehen `name` und `description` unverändert.

Eine `projekte.json` im alten Format (Projektliste mit MySQL) lehnt SNAIL mit einem Hinweis ab; ein Feld `installationen` wird ignoriert und gemeldet.

## config.php

SNAIL schreibt die `config.php` aus der `config.example.php` der Vorlage per **Textersetzung**: Zeile für Zeile wird der Bereich (`'db' => [`) verfolgt und nur das Literal hinter `'schlüssel' =>` ersetzt – Kommentare, Reihenfolge und `CONFIG_VERSION` bleiben wie in der Vorlage. In `'…'` werden nur `\` und `'` maskiert (Vertrag: nur Literale). Fehlt ein Pflichtschlüssel, bricht der Schritt mit Namen ab; optionale Schlüssel (`python.exe`, `app.key`) werden nur gesetzt, wenn die Vorlage sie hat.

Gesetzt werden `app.name`, `app.url`, `app.timezone`, `app.service`, `app.installation`, `db.host/port/name/user/password`, `paths.data/cache/logs/temp/services_json` (absolut), `uploads.max_mb`, `uploads.audio_max_mb` (Wert der Vorlage, wenn sie den Schlüssel hat), `mail.from_name`, `app.key` (neu erzeugt) und – falls angegeben – `cloudflare.*`, `mail.*`, `python.exe`. `session.name` bleibt leer (die Anwendung bildet `<service>_<installation>_session`).

Geschrieben wird **UTF-8 ohne BOM** (`[IO.File]::WriteAllText` mit `UTF8Encoding($false)`) zuerst nach `config.php.neu`, dann `php -l`, dann umbenannt. Eine vorhandene `config.php` wird nie überschrieben und nur über PHP gelesen (`php bin\console info`; das DB-Passwort nur wenn nötig per `php -r`), nie per Regex. Einzige Ausnahme ist das Nachtragen eines fehlenden `app.key` (unten).

### app.key

Schlüssel für Geheimnisse in der Datenbank (z. B. SMTP-Passwörter der Mailkonten, `SecretBox` der Vorlage, seit `CONFIG_VERSION` 4): Base64 (Standard-Alphabet mit `=`) von genau 32 Zufallsbytes, 44 Zeichen. **Ohne ihn sind gespeicherte Passwörter verloren** – mit der `config.php` sichern und im Passwortmanager ablegen.

- **Neuinstallation:** SNAIL erzeugt ihn in PowerShell (32 Bytes aus `RandomNumberGenerator`, `[Convert]::ToBase64String`) und schreibt ihn wie das DB-Passwort in die `config.php`, dazu als `app_key` in die Zugangsdatei; „Fertig“ zeigt ihn zum Kopieren. Kennt die `config.example.php` den Schlüssel nicht (Vorlage vor v0.39), bleibt es bei einer Protokollzeile.
- **Wiederholen/Aktualisieren** (Schritt „config.php: app.key nachtragen“, nach dem neuen Programmcode, nicht fatal): nur wenn die `config.example.php` des Programmcodes `app.key` kennt und er in der `config.php` **fehlt oder leer** ist. Ein vorhandener Schlüssel wird **nie** geändert; ist er ungültig, ändert SNAIL gar nichts und warnt („Fertig“).
  1. Zustand per `php -r` (nur Zustände wie fehlt/leer/gültig/ungültig, nie Werte).
  2. Text ergänzen: im Bereich `'app' => [` (oberste Ebene, genau einmal) `'key' => ''` füllen bzw. eine Zeile vor dem schließenden `]` einfügen (Einrückung der Nachbarn, Kommentar „von SNAIL ergaenzt“); Kommentare, Reihenfolge, Zeilenenden und ein BOM bleiben. Bei derselben Gelegenheit kommen `app.key_previous` und `mail.redirect_to` als `''` dazu, falls sie fehlen, seit 7.7 auch `uploads.audio_max_mb` (Wert der `config.example.php`, sonst 300; ein vorhandener Wert bleibt), seit 7.12.5 `auth.allow_lan_http` als `false` (Vorlage v1.90, CONFIG_VERSION 7; ein vorhandener Wert – auch `true` auf Testsystemen – bleibt) – feste Liste, kein allgemeiner Abgleich – und `CONFIG_VERSION` eine Stufe höher (3 → 4, 5 → 6, 6 → 7), aber nur wenn danach **kein** Schlüssel der Vorlage mehr fehlt.
  3. `config.php.neu` → `php -l` → **Vergleich in PHP**: beide Dateien laden, die neuen Werte müssen stimmen (Sollwerte über die Standardeingabe), alle anderen Werte gleich (Typ und Reihenfolge); die Ausgabe nennt nur Schlüsselnamen, nie Werte. Die `config.php` darf sich seit dem Lesen nicht geändert haben.
  4. Erst dann Sicherung `<Datenordner>\Sicherung\config.php.vor-snail-<JJJJMMTT_HHMMSS>` (nur Administratoren/SYSTEM – sie enthält das DB-Passwort; im Programmordner würde `robocopy /MIR` sie beim nächsten Update löschen) und atomar ersetzen (`[IO.File]::Replace`, die Rechte der `config.php` bleiben). Der Schlüssel kommt in die Zugangsdatei und auf „Fertig“.
  5. Geht etwas schief (Bereich `app` in einer Zeile, Schlüssel doppelt oder in `"…"`, `php -l`, Vergleich): `config.php` bleibt unverändert, `.neu` wird gelöscht. „Fertig“ zeigt einen fertigen Schlüssel **zum Selbsteintragen** – er gilt erst, wenn er in der `config.php` steht, und darf nur eingetragen werden, wenn `app.key` dort wirklich fehlt oder leer ist.
- Der Schlüssel steht nie im Protokoll und nie auf einer Kommandozeile. Ein zweiter Lauf ändert nichts (keine weitere Sicherung).

## PostgreSQL

| | |
|---|---|
| `db.host` (7.15) | neue `config.php`: `127.0.0.1` statt `localhost` (Windows versucht bei `localhost` zuerst `::1`), wenn PostgreSQL auf `127.0.0.1:<Port>` antwortet – sonst bleibt `localhost`. PostgreSQL von WIPP hört auf beiden (`listen_addresses = 'localhost'` bzw. `'*'`, `pg_hba` mit `127.0.0.1/32`). Vorhandene `config.php`: Hinweis auf „Prüfen“, umstellen nur im Dialog „Leistung prüfen …“ mit Häkchen und Bestätigung (Sicherung, `php -l`, Vergleich) |
| `psql.exe`, Port | `einstellungen.psqlBin`/`postgresPort` → `C:\ProgramData\WIPP\postgres.json` (`bin`, `port`) → Suche unter `C:\Program Files\PostgreSQL\<Version>\bin`, Port 5432 |
| Superuser-Passwort | `C:\ProgramData\WIPP\postgres-zugangsdaten.txt` (Format von WIPP: Wert nach dem ersten `=`, ungetrimmt); fehlt die Datei, Eingabe auf „Prüfen“ mit „Verbindung testen“ |
| Übergabe | SQL über die **Standardeingabe** an `psql -f -`; das Superuser-Passwort steht nur in einer temporären **pgpass-Datei** (ACL nur Administratoren/SYSTEM, `PGPASSFILE` nur für den Kindprozess, sofort gelöscht). Nie auf der Kommandozeile |
| Rolle | `CREATE ROLE <benutzer> LOGIN PASSWORD '…'` – das Passwort geht als **SCRAM-SHA-256-Hash** zum Server (wie bei WIPP). Rolle vorhanden → `ALTER ROLE … PASSWORD` mit dem Passwort der vorhandenen `config.php` (bzw. dem neuen, das gleich hineingeschrieben wird) |
| Datenbank | `CREATE DATABASE <name> OWNER <benutzer> ENCODING 'UTF8' TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE 'de-DE' LC_COLLATE 'C' LC_CTYPE '<Locale>'` (seit 7.5, siehe unten). Vorhanden mit richtigem Eigentümer → nichts zu tun; mit anderem → Fehler auf „Prüfen“ |
| Vorhanden bei einer Neuinstallation | wird **nie stillschweigend** übernommen (siehe unten) |
| Passwort | 24 Zeichen aus Buchstaben und Ziffern (ohne Verwechsler) |

### Locale der Datenbank

Seit 7.5 legt SNAIL neue Datenbanken für die deutsche Volltextsuche der Vorlage an (Plan D3, auf PostgreSQL 18 erprobt): **Sortierung ICU `de-DE`** (Ä bei A statt hinter Z), `LC_COLLATE 'C'`, **`LC_CTYPE` mit UTF-8-Zeichenklassen** (sonst zerlegen Trigramme `ü` falsch), weiter `ENCODING 'UTF8' TEMPLATE template0`.

| Server | `LC_CTYPE` (der Reihe nach versucht) | Begründung |
|---|---|---|
| Windows (`version()` nennt „Visual C++“ oder „mingw“, z. B. WIPP/EDB) | `German_Germany.1252`, dann `de-DE` | Unter Windows ist `ENCODING 'UTF8'` mit **jeder** Locale erlaubt (PostgreSQL-Doku „Character Set Support“: „On Windows, however, UTF-8 encoding can be used with any locale“); PostgreSQL wandelt Texte für die Zeichenklassen in UTF-16 und nutzt die Windows-Funktionen, die Codepage 1252 spielt dafür keine Rolle. `German_Germany.1252` ist der klassische Name, `de-DE` der BCP-47-Name, den `initdb` seit PostgreSQL 16 unter Windows verwendet; Windows kennt beide unabhängig von der Sprache des Systems |
| sonst (Linux) | `C.UTF-8`, dann `de_DE.UTF-8`, `en_US.UTF-8` | `C.UTF-8` gibt es in jeder glibc ab 2.35 |

Eine unbekannte Locale lässt `CREATE DATABASE` ohne Folgen scheitern, dann kommt der nächste Kandidat. Fehlt ICU im Server, bricht der Schritt mit der Meldung von PostgreSQL ab.

**Prüfung** (Schritt „Datenbank: Locale für Suche und Sortierung prüfen“, bei Neuinstallation, Wiederholen und Aktualisieren, nicht fatal): `datlocprovider`, ICU-Locale (`datlocale`, vor PostgreSQL 17 `daticulocale`), `datctype`, `datcollate` aus `pg_database`, dazu `to_tsvector('german', 'Müller Straße')` = `'mull':1 'strass':2` (der deutsche Stemmer kürzt „Müller“ zu `mull`) und `'Äpfel' < 'Birne'`. Auf PostgreSQL 18 ist der Volltext auch mit `C` schon richtig – Sortierung und Trigramme nicht, deshalb zählen Provider und `LC_CTYPE` mit.

**Bestehende Datenbanken bleiben unverändert** (die Locale einer Datenbank lässt sich nicht ändern). Passt sie nicht, steht auf „Fertig“ ein Hinweis mit dem Weg: Sicherung und Wiederherstellung in eine neu angelegte Datenbank (Vorlage, `docs/02-datenbank.md`, „Backup & Serverumzug“). Einen Umzug macht SNAIL nicht.

**Kollisionen bei einer Neuinstallation.** Datenbank- und Rollenname folgen aus dem Ordner (`-` → `_`), deshalb können zwei Ordner dieselben Namen ergeben (`olaf-muster` und `olaf_muster` → `olaf_muster` / `olaf_muster_user`), und nach einer von Hand entfernten Installation bleibt ihre Datenbank oft liegen. „Prüfen“ gleicht deshalb ab, sobald es Datenbank **oder** Rolle schon gibt bzw. eine Installation sie nutzt:

| Lage | Ergebnis |
|---|---|
| Eine erkannte Installation (`db.name`/`db.user` aus `php bin\console info`) nutzt die Datenbank oder Rolle – auch wenn es sie gerade nicht gibt | ✗ „Datenbank/Rolle '<name>' gehört zur Installation <Ordner> (<dienst>/<mandant>).“ |
| Datenbank gehört einer anderen Rolle | ✗ wie bisher |
| Fortsetzen eines abgebrochenen Laufs **desselben** Ordners: Programmordner da (ohne `config.php`), die Zugangsdatei `zugangsdaten\<Ordner>.txt` nennt dieselbe Datenbank und Rolle und ist nicht älter als der Programmordner | ✓ ohne Rückfrage, Passwort der Rolle wird neu gesetzt. Eine alte Zugangsdatei einer von Hand entfernten Installation ist älter als der neu angelegte Ordner und zählt nicht |
| Vorhanden, aber keiner erkannten Installation zugeordnet | ⚠ und Pflicht-Häkchen „Vorhandene Datenbank übernehmen (alte Daten bleiben erhalten)“ (nur Rolle: „Vorhandene Rolle … übernehmen“). Ohne Häkchen bleibt „Installieren“ grau; erst damit `ALTER ROLE` und Weiterverwendung, im Protokoll als Warnung vermerkt. Nicht lesbare Installationen werden in der Meldung genannt |

Der Schritt „PostgreSQL: Rolle und Datenbank“ prüft das bei einer Neuinstallation noch einmal und bricht ab, ohne etwas zu ändern, wenn inzwischen etwas vorhanden ist, das weder bestätigt noch als Fortsetzen erkannt wurde.

Genauso für den **Ordnernamen** (zugleich Site und App-Pool), der ebenfalls zusammenfallen kann (Dienst `olaf` + Mandant `a-b` und Dienst `olaf-a` + Mandant `b` → `olaf-a-b`): Gehört der Ordner einer erkannten Installation, zeigt eine gleichnamige Website woandershin, nutzt eine andere Website den gleichnamigen App-Pool oder gibt es den App-Pool ohne Website und ohne Programmordner → ✗ auf „Prüfen“.

## services.json

`C:\AK\services.json` (Vertrag in `docs/03` der Vorlage) legt SNAIL an und pflegt sie:

- Beim Installieren **und** Aktualisieren genau den eigenen Dienst bzw. die eigene Installation (Zuordnung über `key`) ergänzen oder angleichen: `services[].key/name/icon/tone/description` aus dem Katalog, `logo` als `logos/<dienst>.<ext>`, `installations[].key/name/url` aus der Eingabe (neu) bzw. aus `app.url` der `config.php` (vorhanden; eine abweichende `url` wird angeglichen und gemeldet). Felder, die der Katalog nicht setzt – auch bei einem Dienst, der gar nicht im Katalog steht –, bleiben stehen.
- Alle anderen Einträge (auch von Hand ergänzte, mit eigenen Feldern) bleiben unverändert, die Reihenfolge bleibt, Neues kommt ans Ende.
- Vor dem Schreiben prüft SNAIL die Regeln aus `docs/03` (Schlüssel, Eindeutigkeit, `name`, `tone`, `url` mit `http(s)://` ohne Leerzeichen, Logo-Pfad svg/png/webp/jpg ohne Leerzeichen, höchstens 1 MB). Bei einem Verstoß – oder wenn die vorhandene Datei kein gültiges JSON bzw. ein anderes `format` hat – wird **nicht** geschrieben, der Grund steht auf „Fertig“.
- Schreiben: `ConvertTo-Json -Depth 5 -InputObject` (Listen mit einem Eintrag bleiben Listen), UTF-8 ohne BOM, erst `services.json.neu`, dann ersetzen. Das Logo genauso, und nur wenn es sich geändert hat.

## Rechte

Wie `docs/03` „Ordner härten“ – mit SIDs statt Gruppennamen (`*S-1-5-32-544` Administratoren, `*S-1-5-18` SYSTEM, `*S-1-5-32-545` Benutzer):

```powershell
icacls "C:\AK\<Ordner>" /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "IIS AppPool\<Ordner>:(OI)(CI)RX"
icacls "D:\AK\<Ordner>" /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "IIS AppPool\<Ordner>:(OI)(CI)M"
icacls "C:\AK"          /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX"
```

Reihenfolge: erst anonyme Anfragen auf den App-Pool-Benutzer stellen (sonst 401.3), dann Programm- und Datenordner, zuletzt `C:\AK`. Liegen Data/Cache/Logs/Temp nicht unter einem gemeinsamen Datenordner, bekommt jeder Pfad die Datenrechte einzeln. `<Datenordner>\Sicherung` hat eigene Rechte (nur Administratoren/SYSTEM). Die `config.php` entsteht erst nach dem Härten. Unterordner von `C:\AK`, die noch Rechte erben, nennt das Protokoll als Warnung. Ein Sicherungsprogramm, das nicht als SYSTEM oder Administrator läuft, braucht auf dem Datenordner zusätzlich Leserechte.

## Firewall

Die Website bindet `*:<port>`; „nur lokal“ heißt: **keine** Firewallregel – das reicht, wenn ein Cloudflare Tunnel (falls genutzt) auf `localhost:<port>` zeigt. „Prüfen“ warnt, wenn die Windows-Firewall nicht für alle Profile aktiv ist, und – bei gewählter Regel – wenn ein Netzwerk im Profil Öffentlich ist (dort greift die Regel nicht). Mit „Im Netzwerk erreichbar“ legt SNAIL bei der Neuinstallation eine Regel an (wie WIPP „Lokales Netzwerk“): Name `SNAIL <Ordner> (TCP <port>)` (intern `SNAIL-<Ordner>`), eingehend, TCP `<port>`, Profile Domäne und Privat, Remote-Adressen 10/8, 172.16/12, 192.168/16, fc00::/7, fe80::/10. Vorhandene Regeln fasst SNAIL beim Wiederholen/Aktualisieren nicht an.

## Ablage

| Ort | Inhalt |
|---|---|
| `C:\ProgramData\SNAIL\snail_JJJJMMTT_HHMMSS.log` | Protokoll je Lauf (ohne Passwörter – die Zeile mit dem Initialpasswort wird geschwärzt) |
| `C:\ProgramData\SNAIL\zugangsdaten\<Ordner>.txt` | Adresse, Datenbank, DB-Passwort, `app_key` (= `app.key`, mit der `config.php` sichern), Admin-Login und Initialpasswort – abgelegt, sobald der Wert feststeht. **Nach dem Übertragen in den Passwortmanager löschen** |
| `C:\ProgramData\SNAIL\pruefberichte\<Ordner>_<Zeit>.txt` | Bericht von `tools\windows-pruefung.ps1` |
| `<Datenordner>\Sicherung\<Zeit>\` | `pg_dump` und `config.php` vor einem Update. SNAIL löscht sie nie, „Prüfen“ zeigt Anzahl und Größe. Der Data-Ordner gehört in die reguläre Sicherung |
| `<Datenordner>\Sicherung\config.php.vor-snail-<Zeit>` | `config.php` vor dem Nachtragen von `app.key` (enthält das DB-Passwort). SNAIL löscht sie nie automatisch |

`C:\ProgramData\SNAIL` und `Sicherung` sind nur für Administratoren und SYSTEM lesbar.

## Voraussetzungen

- Windows Server 2022/2025, eingerichtet mit **WIPP** (IIS mit CGI, URL Rewrite 2, PHP 8.5+ NTS mit `pdo_pgsql` usw., PostgreSQL ab 18 – maßgeblich ist `requirements` der Vorlage, ohne Angabe gilt 8.5.0 / 18) – oder gleichwertig von Hand; dann `phpExe`/`psqlBin` im Katalog setzen
- Administratorrechte; SNAIL fordert sie beim Start selbst an
- Windows PowerShell 5.1 (im System enthalten), .NET Framework ≥ 4.7.2 (SCRAM-Hash)
- Programmcode der Anwendung als ZIP (GitHub „Download ZIP“; der Zwischenordner `<repo>-<branch>\` wird erkannt)

## Verwendung

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\Projekt-Installer.ps1
```

Als EXE (PS2EXE, eine Datei, Doppelklick, UAC-Abfrage):

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Build-Projekt-Installer.ps1
```

Neben die EXE gehören `projekte.json`, der Ordner `logos\` und gern die ZIP-Dateien. Ein eigenes Symbol erzeugt `New-Icon.ps1` aus einem PNG.

### Release mit fertiger EXE

Der Workflow `.github/workflows/release.yml` baut bei jedem Tag `v<Version>` (z. B. `v7.14`, passend zu `$script:AppVersion`, sonst bricht er ab) auf `windows-latest` die EXE mit `Build-Projekt-Installer.ps1` und hängt `SNAIL-<Version>.zip` (EXE, `projekte.json`, `logos\`, `LIESMICH.txt`) an das Release; fehlt das Release, legt er es an. Die EXE startet ohne Änderung der Ausführungsrichtlinie.

- Neues Release: auf GitHub „Releases → Draft a new release“, Tag `v7.14` auf `main` neu anlegen, veröffentlichen – oder den Tag pushen. Das ZIP erscheint nach wenigen Minuten.
- Neu bauen: „Actions → Release → Run workflow“ mit dem Tag; das Asset wird ersetzt.
- PS2EXE (Markus Scholtes) steht unter der Microsoft Limited Public License 1.1: kostenlos, auch kommerziell, ohne Copyleft für die erzeugte EXE; beschränkt auf Windows, Urheberhinweise bleiben erhalten (`LIESMICH.txt`).
- Virenscanner melden PS2EXE-Dateien gelegentlich fälschlich; dann die EXE beim Hersteller als Fehlalarm melden oder das Skript direkt starten (oben).

## Dateien

| Datei | Zweck |
|---|---|
| `Projekt-Installer.ps1` | SNAIL selbst (UTF-8 mit BOM, CRLF – beim Bearbeiten beibehalten) |
| `projekte.json` | Katalog: Testdienst `projekt` (die Vorlage selbst), `werner` (das DMS, Beschreibung „DMS“, ZIP `werner-main.zip`) und die Programme aus SNAIL 5, noch ohne ZIP |
| `logos/` | Logos des Katalogs |
| `Build-Projekt-Installer.ps1` | erzeugt die verteilbare EXE |
| `.github/workflows/release.yml` | baut die EXE bei einem Tag `v…` und hängt das ZIP an das Release |
| `New-Icon.ps1` | wandelt ein PNG in eine `.ico` |
| `PSScriptAnalyzerSettings.psd1` | Regeln für die statische Prüfung |
| `tests/SNAIL.Tests.ps1` | Funktionstests (Linux oder Windows, PowerShell 7) |
| `docs/windows-test.md` | Testcheckliste für eine Windows-Server-VM |

## Tests

Unter Linux geprüft (PowerShell 7, PHP 8.5, PostgreSQL 18): Parser und PSScriptAnalyzer ohne Befund, dazu `tests/SNAIL.Tests.ps1` – lädt die Funktionen über den Parser (die Oberfläche startet nicht) und prüft gegen die echte projektvorlage:

- Kommandozeilen-Maskierung als Rundreise über `php`
- Katalog: Datei im Repository (Logos als Dateien, werner mit Icon `archive` aus dem Designsystem der Vorlage), eingebaute Vorlage, Fehlerfälle, altes Format; ZIP passt/passt nicht zum Eintrag
- Eingaben: Standardwerte, Fehlerfälle, Cloudflare/Mail, angepasste Pfade, zweiter Mandant (`<dienst>-<installation>`), schon installiert, belegter Name; Datenpfade (absolut, nicht im Programmordner, Temp/Data auf einem Laufwerk, UNC); Ports (IIS-Binding, Listener, `excludedportrange`, nächster freier); Firewall-Vorschau
- `config.php` aus der echten `config.example.php`: Escaping, ohne BOM, `php -l`, Ladeversuch, Schlüssel-Abgleich, optionaler Schlüssel `python.exe`
- Audio-Grenze: Rechnung der IIS-Grenze (mit/ohne Audio), Wert aus der Vorlage (fehlt/450/ungültig → 300), Reihenfolge config.php → info → Vorlage, Neuinstallation schreibt ihn, Update 5 → 6 ergänzt ihn mit Sicherung und `CONFIG_VERSION` 6, vorhandener Wert bleibt, Vorlage 5 ändert nichts
- `app.key`: Format (gegen `SecretBox::parseKey` der Vorlage), Neuinstallation, Vorlage ohne Schlüssel; Ergänzen als Text (Bereich vorhanden/fehlend/in einer Zeile/doppelt, Schlüssel leer/vorhanden/in `"…"`, letzte Zeile ohne Komma, verschachtelter `key`, CRLF, Kommentare bleiben) und als Datei (Update v0.37 → v0.39 mit Sicherung, `CONFIG_VERSION` 4 und `Config::comparisonMessages()` ohne Hinweis, zweiter Lauf ohne Änderung, vorhandener/leerer/ungültiger Schlüssel, BOM, Fallback zum Selbsteintragen, PHP-Vergleich ohne Werte in der Ausgabe), Zugangsdatei
- Installationen am Server: zwei Mandanten, `config.php` mit BOM, Ordner ohne `config.php`/`bin\console`, älterer Stand ohne `db` in `info`, ausgetauschter Katalog
- `services.json`: neu, angleichen, fremde Einträge/Felder/Reihenfolge, Ein-Element-Liste und BOM, Regelverstöße – und Lesen mit `ServiceDirectory::parse()` der Vorlage
- ZIP mit einfachem und doppeltem Zwischenordner
- Kollisionen: Namensgleichheit `olaf`/`muster` gegen `olaf_muster`, Rolle einer anderen Installation, Rest-Datenbank (Häkchen, nur Rolle, nicht lesbare Installation), Fortsetzen nach Abbruch (Zugangsdatei passend, älter, anderer Name, ohne Ordner), Ordnername `olaf` + `a-b` gegen `olaf-a` + `b`, fremde Website, fremder und verwaister App-Pool
- Datenbank-Locale: SQL-Text von `CREATE DATABASE` (ICU, `LC_COLLATE`, `LC_CTYPE`, ungültige Werte), Kandidaten Windows/Linux, Bewertung (passend, alte Datenbank mit `C`, builtin, falscher Volltext); mit PostgreSQL 18: neue Datenbank mit `de-DE`/`C.UTF-8` und Probe, alte Datenbank → Hinweis ohne Änderung, unbekannte Locale → nächster Kandidat
- PostgreSQL: Superuser über pgpass (Passwort mit `:` und `\`), Rolle + Datenbank anlegen und wiederholen, Anmeldung mit dem SCRAM-Hash, fremder Eigentümer, Benutzerzahl; Rest-Datenbank: Sperre ohne Häkchen, Übernahme mit (alte Daten mit neuem Passwort lesbar), Fortsetzen ohne
- Durchlauf: Rolle/Datenbank → `config.php` → `migrate` → `user:create` (Umlaute im Namen) → `services.json` (url angleichen) → `check` mit Exit 0 (Zeile `app.key` OK, keine fehlenden Schlüssel) → Erkennung am Server über `info` → Sicherung nach `<Datenordner>\Sicherung`

```sh
pwsh tests/SNAIL.Tests.ps1 -Vorlage ../projektvorlage -PgPassword '<postgres>' -PgBin /usr/lib/postgresql/18/bin
pwsh -c "Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1"
```

Was nur Windows zeigen kann (Oberfläche, appcmd, icacls, robocopy, Firewall, Windows-Aufgabe, Prüfskript unter 5.1), steht in `docs/windows-test.md`.

## Was intern passiert

- **appcmd statt WebAdministration** – das Modul lädt nicht überall zuverlässig und gar nicht unter PowerShell 7. Argumente für appcmd bleiben wie bisher (`/userName:""` muss unverändert ankommen); alle anderen Programme bekommen ihre Argumente nach den Regeln von `CommandLineToArgvW` maskiert.
- **Programme ohne Fenster** über `System.Diagnostics.Process`, Ausgabe von `php.exe` als UTF-8, von `psql`/`pg_dump` zeilenweise UTF-8 oder – für Meldungen von libpq selbst, die unter Windows in der ANSI-Codepage kommen – Codepage des Systems (seit 7.8.1, vorher erschienen Umlaute als „?“), Standardeingabe als UTF-8 ohne BOM direkt in den Datenstrom, immer geschlossen.
- **Upload-Grenze** je Website (`requestLimits.maxAllowedContentLength` per appcmd in der applicationHost.config): kennt die Vorlage `uploads.audio_max_mb` (seit `CONFIG_VERSION` 6, Audio-Transkription D5), dann `max(uploads.max_mb, uploads.audio_max_mb) × 1 048 576 + 10 485 760` Bytes (300 MB → 325 058 560), sonst wie bisher `uploads.max_mb + 1 MB` (Rahmen einer multipart-Anfrage). Die Audio-Grenze kommt aus der vorhandenen `config.php`, sonst aus `info` (`uploads_audio_max_mb`), sonst aus der `config.example.php` (Standard 300). „Prüfen“ zeigt beide Werte und die Bytes; die php.ini-Warnung vergleicht mit dem größeren Wert. Mit `anfrageMinMb` aus dem Katalog (werner 48) zählt dieser Wert mit: `max(anfrageMinMb, max_mb, audio_max_mb) × 1 MiB + 10 MiB`. Ein höherer gültiger Wert wird nie gesenkt. Nicht in `public\web.config` – die überschreibt jedes Update.
- **Prüfen vor Ändern:** Die ZIP wird schon auf „Prüfen“ entpackt, damit Aufbau und `requirements` (`php_min`, `postgres_min`, `extensions` aus `config/app.php`) feststehen, bevor etwas angelegt wird. Version (und Name) des Programmcodes für „Neuinstallation, Version …“ bzw. „Aktualisieren: alt -> neu“ kommen aus `config/projekt/app.php` (Literal-Array `name`/`version`/`description`, überschreibt `config/app.php`), falls es die Datei gibt, sonst wie bisher aus `version` in `config/app.php`.
- **Pfade ohne Laufwerksprüfung** (`[IO.Path]::Combine` statt `Join-Path`): ein Datenordner auf einem fehlenden Laufwerk wird gemeldet statt abzustürzen.
- **Abbrechen:** „Fenster schließen“ während eines Schritts hält nach diesem Schritt an und schließt dann; ein laufendes Programm wird nicht hart beendet. Beim nächsten Lauf ist jeder Schritt wiederholbar; das DB-Passwort kommt dann aus der schon geschriebenen `config.php`.

## Anmeldung über das DMS (A5)

Seit 7.9, Vertrag in der Vorlage `docs/03`, „Anmeldung über das DMS“. Je Mandant ist das DMS (werner, Katalogfeld `anmeldestelle`) die Anmeldestelle; die anderen Programme desselben Mandanten melden sich darüber an. SNAIL richtet je Lauf **eine** Installation ein – „DMS zuerst“ heißt: Ein Programm wird nur angebunden, wenn das DMS **seines Mandanten** (gleicher Schlüssel `app.installation`, `info` → `auth.mode = provider`) schon auf dem Server ist.

| Rolle | Wann | Was SNAIL tut |
|---|---|---|
| DMS (`provider`) | Katalogeintrag mit `anmeldestelle` bzw. `info` meldet `provider` | Neuinstallation: `auth.mode = 'provider'` in die `config.php`; `migrate` – die Zeile „Anmeldestelle eingerichtet …“ steht im Protokoll; `services.json`: `installations[].local_url = http://localhost:<port>/` (bei jedem Lauf). Hat eine vorhandene Installation einen anderen `auth.mode`, nur Hinweis auf „Prüfen“ |
| Programm (`dms`) | Neuinstallation, das DMS des Mandanten ist da (und die Vorlage kennt den Bereich `auth`) | `auth.mode = 'dms'`, `auth.dms_service` = Dienst des DMS, `auth.dms_url` leer; **Programm-Token** im Ordner des DMS mit `php bin\console api:token <dienst> <installation> --name=<Name>` (stdout: die eine Zeile `pt1_…` (47 Zeichen, auch mit BOM/Leerraum), weitere stdout-Zeilen als Warnung ins Protokoll, token-artige Teile unkenntlich; keine oder mehrere Treffer = Fehler mit dem Hinweis, dass das alte Token schon ungültig sein kann; stderr ins Protokoll) – sofort in die neue `config.php` (`auth.program_token`) und als `program_token` in die Zugangsdatei, auf „Fertig“ nur maskiert; fehlt dem DMS-Eintrag die `local_url`, trägt SNAIL sie nach; Notfallkonto **`notfall`** statt `admin` (seit 7.12.7 für **jedes** lokale Konto, das SNAIL im Modus dms neu anlegt – auch beim Wiederholen mit neu angelegter bzw. leerer Datenbank; vorhandene Konten benennt SNAIL nie um); seit 7.10 danach **Programmzugriff** für alle aktiven Admins des DMS: `php bin\console dms:programmzugriff <dienst> --installation=<mandant> --admins` im Ordner des DMS (stdout `gegeben:`/`bestand:`/`unbekannt:` ins Protokoll, nicht fatal: ⚠ mit dem Text von stderr; „Fertig“: „Programmzugriff im DMS: N Admin(s)“); seit 7.12.4 danach **Admins übernehmen**: `php bin\console dms:admins-uebernehmen` im Ordner des **Programms** (Vorlage v1.87, docs/03 Schritt 3b) stuft die Admins des DMS im Programm zur Rolle admin hoch (stdout mit festem Präfix ins Protokoll: `[OK] <login> -> admin`, `[INFO] <login> schon admin`, `[WARNUNG] <login>: …`, `[INFO] nicht im Modus dms …`, `[FEHLER] <code>: …`; „Fertig“: „Admins DMS : N uebernommen (A neu admin, B bestand)“). Nie fatal, SNAIL wertet die **Codes** aus, nicht die Texte: `dms_zu_alt` → „werner zuerst aktualisieren, dann Einrichtung wiederholen“; andere `[FEHLER]` (`dms_nicht_erreichbar`, `niemand_uebernommen`, `dms_fehler`) → ⚠ mit Code und Text; `[WARNUNG]` → ⚠ „Konflikt bei <login>“ (lokales Konto gleichen Namens); `Unbekannter Befehl:` auf stderr (Programm älter als v1.87) → ⚠ „Programm aktualisieren“ |
| Programm, Wiederholen/Aktualisieren | `info` meldet `dms` | Schritt „Anmeldung ueber das DMS: Programm-Token“: ein **gültiges Token bleibt** (Probe mit `check` des Programms) – jeder `api:token`-Aufruf entwertet das alte. Den Programmzugriff im DMS ruft SNAIL nur nach einem **neu** ausgestellten Token auf – ein von Hand entfernter Zugriff bleibt die Entscheidung des Admins. `dms:admins-uebernehmen` ruft SNAIL beim **Wiederholen** immer auf (idempotent, `[INFO] <login> schon admin`), beim **Aktualisieren** nicht. Neu nur, wenn es fehlt, das Format nicht stimmt oder das DMS es ablehnt – und bei einer Ablehnung nur, wenn das Programm das DMS wirklich unter `http://localhost:<Port des DMS>/` anspricht (sonst „local_url veraltet“) und `api:tokens` im DMS kein aktives Token mit derselben Kennung führt (sonst kommt die Ablehnung nicht vom DMS); eingetragen wie beim `app.key` (Prüfung, Sicherung `config.php.vor-snail-*`). Scheitert das Eintragen, steht das neue Token in der Zugangsdatei (`program_token`) zum Eintragen von Hand. Ein Programm meldet sich nur über das in `auth.dms_service` eingetragene DMS an – kein Rückfall auf ein anderes; gibt es mehrere DMS im Mandanten, nimmt eine Neuinstallation das aus dem Katalog und warnt |
| Programm ohne DMS | kein DMS dieses Mandanten am Server | bleibt lokal (`auth.mode` wie in der Vorlage: `local`), ℹ auf „Prüfen“ mit dem Tipp, zuerst das DMS zu installieren. Vorhandene lokale Programme stellt SNAIL nicht um (Vorlage, Punkt 7: bewusster Schritt) |

**Umstellen auf https (z. B. Cloudflare Tunnel):** `check` des DMS verlangt für alle Programme des Mandanten eine https-`url` in der `services.json` („Anmeldestelle: Programme nur über https“). Reihenfolge deshalb: zuerst jedes Programm umstellen (`app.url` auf https, „Einrichtung wiederholen“ – das trägt die url in die `services.json` ein), **danach** beim DMS „Einrichtung wiederholen“. Schlägt der Schritt `check` beim DMS mit diesem Fehler fehl, nennt SNAIL seit 7.12.4 die betroffenen Programme und diese Reihenfolge. Stehen dort private IP-Adressen (z. B. `http://10.0.0.126:…`), nennt SNAIL seit 7.12.5 zusätzlich `auth.allow_lan_http => true` (Vorlage ab v1.90) – **nur für Testsysteme**, SNAIL setzt es nie selbst.

**Kontrolle:** Der letzte Schritt `check` muss im Programm „Anmeldung über das DMS (…): erreichbar, Programm-Token gültig“ melden; ein Fehler in dieser Zeile stoppt mit ihrem Text, „nicht erreichbar“ ist eine Warnung auf „Fertig“. Das Token kommt nie ins Protokoll, nie auf eine Kommandozeile und nie in eine Meldung (ein Test prüft das über den Parser). Der Vertrag mit den Projekten (Konsolenausgaben, `config.example.php`) bleibt unverändert; neu ist nur das optionale `local_url` in der `services.json` (Format 1).

## Server-Werte für KI über das DMS

Programme mit `auth.mode = dms` rufen KI nur über werner auf (Vorlage `docs/03`, „KI im Betrieb über das DMS“). Was SNAIL dafür tut (seit 7.8):

| Wert | werner | Programme | SNAIL |
|---|---|---|---|
| FastCGI `activityTimeout`/`requestTimeout` | ≥ 960 s | ≥ 960 s | **setzt WIPP** global (IIS kennt die Werte nur je FastCGI-Anwendung, sie gelten für alle Websites dieser `php-cgi.exe`); SNAIL zeigt sie auf „Prüfen“ für die `php-cgi.exe` neben `php.exe` und warnt unter 960 s (IIS-Standard ohne Eintrag: 30/90 s) |
| `maxAllowedContentLength` | ≥ max(48, `max_mb`, `audio_max_mb`) | ≥ max(`max_mb`, `audio_max_mb`) | Katalogfeld `anfrageMinMb` (werner 48), Rechnung siehe „Was intern passiert“ |
| `memory_limit` | ≥ 512 MB | ≥ 256 MB | **setzt WIPP** global (512M in der php.ini); SNAIL nur Hinweis auf „Prüfen“ (Katalogfeld `memoryMinMb`), die Anwendungen heben es für große Aufrufe per `ini_set` selbst an. Kein Wert je Website – dafür bräuchte IIS je Wert eine eigene FastCGI-Anwendung (`php-cgi.exe` mit `-d memory_limit=…`) und Handler je Website, und `windows-pruefung.ps1` läse dann die falsche Anwendung |
| `post_max_size`/`upload_max_filesize` | ≥ 48 MB und ≥ Upload-Grenzen | ≥ Upload-Grenzen | Hinweis auf „Prüfen“ gegen den größten Wert (WIPP setzt 520M/512M) |
| `max_input_time` | -1 | -1 | Hinweis auf „Prüfen“, wenn nicht -1 (WIPP setzt es) |
| `max_execution_time` | Vorgabe | Vorgabe | nichts (die Anwendungen setzen es je Aufruf) |

`memory_limit` und `max_input_time` liest SNAIL mit `php.exe`; das ist dieselbe php.ini wie für `php-cgi.exe`, wenn beide im selben Ordner liegen (prüft `windows-pruefung.ps1`). Globale IIS- und PHP-Werte gehören zu WIPP, SNAIL ändert sie nicht. Der Vertrag mit den Projekten (`services.json`, Konsolenausgaben, `config.example.php`) bleibt unverändert.

## Kaltstart (SNAIL 7.12)

Ohne Einstellungen beendet IIS einen App-Pool nach 20 min Leerlauf; die erste Seite danach braucht einige Sekunden (PHP-Prozesse starten, OPcache leer). SNAIL setzt je Programm den Schritt „Kaltstart vermeiden“ (siehe [Schritte](#schritte)). Global für alle Websites gelten:

| Wert | Ziel | SNAIL |
|---|---|---|
| IIS-Feature Application Initialization (`warmup.dll`) | installiert | **installiert WIPP** (ab 1.11.4); SNAIL warnt auf „Prüfen“ und im Schritt, wenn es fehlt (dann setzt SNAIL nur App-Pool und `preloadEnabled`) |
| FastCGI `idleTimeout` / `instanceMaxRequests` / `PHP_FCGI_MAX_REQUESTS` | ≥ 3600 / genau 10000 / genau 10000 | **setzt WIPP** (ab 1.11.4; ein von Hand höherer `idleTimeout` bleibt); SNAIL warnt auf „Prüfen“ (IIS-Standard 300 / 200) |
| php.ini: `opcache.enable` 1, `memory_consumption` ≥ 256, `max_accelerated_files` ≥ 20000, `validate_timestamps` 1, `revalidate_freq` 60, `realpath_cache_size` ≥ 4096K, `realpath_cache_ttl` ≥ 600, **kein** `opcache.file_cache` | wie links | **setzt WIPP** (ab 1.11.4, Option „OPcache“; realpath und das Auskommentieren von `file_cache` immer); SNAIL liest die Werte mit `php.exe` (`ini_get`) und warnt auf „Prüfen“, `file_cache` gilt bei leerem `ini_get` als nicht gesetzt |

Aufwärm-URL ist `GET /aufwaermen` (Vorlage ab 1.64, `Router::NO_SESSION`, schreibt nichts, übersetzt das ganze Programm in den OPcache; Antwort wertet IIS nicht aus). SNAIL nimmt sie, wenn sie in `config\routes.php` des Programms steht (Schlüssel `'GET /aufwaermen'`; bis 7.12.3 wurde diese Form nicht erkannt und immer `/login` gesetzt), sonst `/login`; beim nächsten Lauf nach einem Update der Vorlage wird umgestellt. Die Werte stehen auch in der Vorlage, `docs/03` „Kaltstart nach Leerlauf“, und `windows-pruefung.ps1` prüft sie. Der Vertrag mit den Programmen (`services.json`, Konsolenausgaben, `config.example.php`) ändert sich nicht.

## Fähigkeiten vom DMS melden (7.16, Vorlage ab v3.19.1)

Plan in der Vorlage: `docs/plan-faehigkeiten-meldung.md`. Ein Programm erklärt in `config/projekt/dms_braucht.json`, welche Fähigkeiten es im DMS (werner) freigeschaltet braucht; `php bin\console info` gibt die geprüften Einträge **immer** als `dms_braucht` aus (`[{"faehigkeit": "kontakte_lesen", "grund": "…"}]`, auch `[]`).

- **SNAIL** liest bei jedem Lauf im Schritt `services.json` die `info` des gerade kopierten Programmstands und schreibt die Liste je Installation nach `installations[].dms_braucht` (neben `local_url`/`extern_url`). Nie aus der ZIP-Datei – so prüft nur das Programm, und „Wiederholen“ ohne ZIP geht auch.
- **Werte:** Liste (auch `[]` = braucht nichts). `info` ohne Schlüssel (ältere Vorlage) → Feld entfernen (kein veralteter Stand); `info` nicht lesbar → Feld bleibt, wie es ist.
- **Prüfung** wie in der Vorlage (`DmsNeeds`): `faehigkeit` `^[a-z][a-z_]{1,39}$`, `grund` 10–200 Zeichen ohne `< >` und Steuerzeichen, höchstens 10, keine Doppel – Ungültiges fällt weg (⚠ auf „Fertig“).
- **Fertig:** `DMS braucht: kontakte_lesen, …   (im DMS freischalten)`, wenn die Liste nicht leer ist. SNAIL schaltet nichts frei – das macht der Administrator im DMS, das die Liste mit `ServiceDirectory::dmsNeeds()` liest.

## Virenscanner-Ausnahmen (7.15)

Echtzeitschutz prüft jede Datei beim Lesen – ohne Ausnahme für den Programmordner kostet das bei jeder Anfrage Zeit (bei Rubenbauer ~130 ms je Aufruf).

- **Liste:** `tools\virenscanner.json` der Vorlage (ab v3.16), gemeinsam mit WIPP und `tools\windows-pruefung.ps1`. SNAIL liest sie aus dem Programmordner der Installation; fehlt sie (ältere Vorlage) oder hat sie ein anderes `format` als 1, gilt die in SNAIL eingebaute Kopie (`$script:AvListFallback`, Herkunft `$script:AvListOrigin` = Vorlage v3.16, 318c5668; beim Ändern der Liste mitziehen – ein Test vergleicht sie mit der Vorlage). Ausgenommen werden `ausnahmen.ordner` (`programm`, `paths.temp`, `paths.cache`), **nie** `ausnahmen.nicht` (`paths.data` – hochgeladene Dokumente bleiben geprüft) und auch kein Ordner, der den Datenordner enthält. Keine Prozessausnahme für `php-cgi.exe` (die nähme auch jede Datei aus, die PHP aus Data liest).
- **Erkennung** wie `windows-pruefung.ps1`: Defender aktiv = `Get-MpComputerStatus` mit `AntivirusEnabled` und `AMRunningMode` weder `Passive` noch `EDR`; fehlt das Cmdlet, ist Defender nicht installiert. Andere Virenscanner = laufender Dienst aus `dienste` mit `art` `fremd` (Dienstname, `*` erlaubt, z. B. `AVP*`); `art` `info` (Sense = Defender for Endpoint) ist nur ein Hinweis (`root\SecurityCenter2` gibt es auf Windows Server nicht).
- **Schritt** „Virenscanner“ direkt nach den Datenordnern, bei jedem Lauf, nie fatal, idempotent: `Get-MpPreference` lesen (gleicher Ordner oder Elternordner zählt), nur Fehlendes mit `Add-MpPreference -ExclusionPath`, danach erneut lesen. Fehlt es dann noch (Gruppenrichtlinie/Intune, Manipulationsschutz) → ⚠ mit Pfaden. Die Defender-Ausnahmen setzt SNAIL **immer**, wenn `Add-MpPreference` verfügbar ist – auch bei passivem Defender (anderer Virenscanner aktiv) oder abgeschaltetem Echtzeitschutz (Entscheidung 15.12., gleich wie WIPP 1.13: wird Defender nur für die Installation abgeschaltet und später wieder an, fehlen sonst die Ausnahmen); ℹ „… werden trotzdem gesetzt“. Anderer Virenscanner erkannt → zusätzlich ⚠ „<Produkt> erkannt – dort ausnehmen: …“. Defender passiv ohne bekannten anderen Scanner → ⚠ „beim aktiven Virenscanner ausnehmen“. Fehlt `Add-MpPreference` (Defender deinstalliert) oder scheitert es → nur Hinweis, der Lauf geht weiter.
- **Abwählbar:** Häkchen „Virenscanner-Ausnahmen setzen (Programm, Cache, Temp - nicht Data)“ auf „Prüfen“ (Standard an); abgewählt prüft der Schritt nur.
- **Berichte:** „Prüfen“ zeigt den Stand je Ordner, „Fertig“ die Zeile `Virenscanner: Defender - 3 Ausnahmen (2 neu, 1 vorhanden)` bzw. die Warnung.
- **Vorhandene Installationen:** Knopf „Leistung prüfen …“ auf „Prüfen“ (nur bei installierten Programmen): Stand, „Ausnahmen setzen“, **verwaiste Ausnahmen** (unter `C:\AK` bzw. dem Datenstamm, Ordner gibt es nicht mehr – Rest einer von Hand entfernten Installation) mit „Verwaiste entfernen“ nach Rückfrage (nie die Pfade aus `C:\ProgramData\WIPP\defender-ausnahmen.json`, `gesetzt_von_wipp` und `vorhanden` – WIPP ab 1.13 nimmt serverweit PHP und den PostgreSQL-Datenordner aus), und `db.host` von `localhost` auf `127.0.0.1` umstellen. Ein Austragen „beim Entfernen der Installation“ gibt es nicht, weil SNAIL Installationen nicht entfernt (siehe oben); dafür sind die verwaisten Ausnahmen da.

## Einrichtungsschritte des Programms (7.14, Vorlage ab v2.75)

Vertrag in der Vorlage `docs/03`, „Einrichtung mit SNAIL“ → „Einrichtungsschritte des Projekts“. Ein Programm kann einmalige Schritte haben (z. B. ASK Besucher: Konto für das Empfangs-Tablet). Das **Programm** führt sie je Installation genau einmal aus und vermerkt das in seiner Datenbank (wie Migrationen; übersprungene Versionen werden nachgeholt) – SNAIL hält keinen Stand.

- **Wann:** bei **jedem** Lauf (Neuinstallation, Wiederholen, Aktualisieren) als eigener Schritt nach `migrate`, `user:create` bzw. `dms:admins-uebernehmen` und `services.json`, vor der Windows-Aufgabe und `check`.
- **Ob:** SNAIL liest `php bin\console info` des gerade kopierten Programmstands; nur bei `"einrichtung": true` ruft es `php bin\console einrichtung` auf (ohne Argumente, Zeitlimit 600 s). Ältere Stände: nichts.
- **Ausgabe:** die Zeilen `[OK]`/`[INFO]`/`[WARNUNG]`/`[FEHLER]` ins Protokoll (Stufe je Präfix); „Fertig“: „Einrichtung: n erledigt, m schon erledigt“.
- **Fehler sind nie fatal:** Exit 1 (Schritt fehlgeschlagen) bzw. 2 (nicht ausführbar, z. B. offene Migrationen) → ⚠ mit der letzten `[FEHLER]`/`[WARNUNG]`-Zeile; beim nächsten Lauf versucht das Programm es erneut (`php bin\console einrichtung --liste` zeigt den Stand).

## Cloudflare Access nachtragen (7.13.2)

Bei vorhandenen Installationen zeigt „Prüfen“ die Zeile „Cloudflare Access: eingetragen / unvollständig / nicht eingetragen“ und den Knopf **„Cloudflare nachtragen …“** (im Kasten „Programmcode“). Der Dialog fragt:

- **Team-Name** (`cloudflare.team_domain`): z. B. `firma` – der Teil vor `.cloudflareaccess.com` (Cloudflare Zero Trust → Settings → Custom Pages bzw. „Team domain“). `firma.cloudflareaccess.com` oder `https://firma.cloudflareaccess.com/` kürzt SNAIL auf `firma` (die Vorlage hängt `.cloudflareaccess.com` selbst an).
- **AUD-Tag** (`cloudflare.aud`): *Application Audience (AUD) Tag* der Access-Anwendung – Cloudflare Zero Trust → Access → Applications → Anwendung → Overview.

Eingetragen werden **nur leere** Werte, ein gesetzter Wert bleibt (ändern nur von Hand); beide Felder oder keines. Geschrieben wird wie beim `app.key` (php -l, Vergleich, Sicherung `config.php.vor-snail-*`). Den Verbindungs-Wächter fasst SNAIL dabei nicht an – mit `'auto'` (Vorlage ab v2.65) ist er an, sobald beide Werte gesetzt sind. Danach prüft SNAIL neu.

## Verbindungs-Wächter `cloudflare.guard` (7.13.1, Vorlage ab v2.65)

Seit Vorlage v2.65 ist der Standard `'auto'` (an, sobald `team_domain` und `aud` gesetzt sind).

- **Einrichten:** Ohne Haken „Verbindungs-Waechter immer an“ schreibt SNAIL nichts – es gilt der Standard der Vorlage (`'auto'`, bei älteren Vorlagen `false`). Mit Haken `true`.
- **Aktualisieren/Wiederholen** (nur wenn die neue `config.example.php` `'auto'` vorgibt): `true` → `'auto'`; `false` → `'auto'`, wenn kein Cloudflare eingetragen ist (dann ändert sich nichts am Verhalten). `false` **mit** Cloudflare kann bewusst abgeschaltet sein: SNAIL lässt es und meldet ⚠ „cloudflare.guard steht auf false … 'guard' => 'auto' setzen“. Fehlt die Zeile, gilt `'auto'`, SNAIL ändert nichts. Verfahren wie beim `app.key` (Prüfung, Sicherung).
- `CONFIG_VERSION` 8 der Vorlage bringt auch den neuen Bereich `extern` (`extern.host`). Den schreibt SNAIL nicht (Absprache) und kann einen fehlenden Bereich auch nicht ergänzen – `CONFIG_VERSION` bleibt dann bei 7; die Anwendung läuft mit dem Standard (leer = Einstellung im Browser).

## Externe Adresse (7.13, Vorlage ab v2.61)

Zweite Adresse je Programm (`ext.<programm>.<domain>`) ohne Cloudflare Access, mit Gerätekopplung (Vorlage `docs/plan-externe-adresse.md`). Den Hostnamen pflegt der Admin im Programm (System → Einstellungen, „Externe Adresse“); SNAIL liest ihn aus `php bin\console info` (`"extern": {"host": "…"}`, additiv – **Vorschlag, Freigabe der Vorlage-Änderung steht aus**). Solange `info` kein `extern` liefert, ändert SNAIL nichts.

| Was | SNAIL |
|---|---|
| `services.json` | je **Installation** `"extern_url": "https://<host>/"` (neben `url`/`local_url`) bei jedem Lauf; Host leer → Schlüssel entfernt; ungültiger Host bzw. gleich dem Host von `app.url` → unverändert, ⚠ |
| IIS | Bindung `http *:<port>:<host>` **nur**, wenn die Website auf dem Port schon an Hostnamen gebunden ist (SNAIL bindet sonst nur an den Port – dann kommt jeder Host an, keine zweite Bindung nötig). Vorhandene Bindungen entfernt SNAIL nie; Fehler beim Ergänzen sind ⚠, nicht fatal |
| „Prüfen“ | Zeile „Externe Adresse“: Host, extern_url, was mit der IIS-Bindung geschieht, Hinweis auf Cloudflare von Hand |
| Cloudflare | Tunnel-Hostname, **keine** Access-Anwendung, Rate-Limit: von Hand (Vorlage docs/03, „Externe Adresse“) |
| `config.php` `extern.host` | noch nicht (erst nach Freigabe) |

## Ideen (nicht gebaut)

- **Seite statt „HTTP Error 503“ während des Aktualisierens** (Befund SRV-Test, 21.11.): Solange der App-Pool angehalten ist (7.11: bis nach `migrate`), antwortet HTTP.sys mit der nackten 503-Seite – eine IIS-Fehlerseite greift dann nicht, weil kein Worker läuft. Möglich wäre, den Pool laufen zu lassen und die Website während Code und `migrate` auf einen kleinen Wartungsordner (z. B. `C:\AK\_wartung`, statische Seite „Programm wird aktualisiert – bitte in einigen Minuten erneut versuchen bzw. Administrator fragen“, Status 503 mit `Retry-After`) umzustellen und danach zurück; für Fälle außerhalb von SNAIL (Pool von Hand gestoppt, Absturz) zusätzlich eine eigene 5xx-Seite in Cloudflare. Vorschlag beim Manager, Entscheidung offen.

## Sicherheitshinweise

- SNAIL legt Datenbanken mit Superuser-Rechten an und führt Skripte der Vorlage (`aufgabe_erstellen.ps1`, `windows-pruefung.ps1`) als Administrator aus – nur Programmcode aus vertrauenswürdiger Quelle installieren.
- `C:\ProgramData\SNAIL\zugangsdaten\` und `C:\ProgramData\WIPP\postgres-zugangsdaten.txt` enthalten Klartextpasswörter: nach dem Übertragen in den Passwortmanager löschen. SNAIL fragt das Superuser-Passwort dann von Hand ab.
- `app.key` gehört in den Passwortmanager und mit der `config.php` in die Sicherung: geht er verloren, sind die in der Datenbank gespeicherten Passwörter (Mailkonten) nicht mehr lesbar. Einen vorhandenen Schlüssel nie ersetzen; Wechsel nur über `app.key_previous` und `php bin\console app:key-rotate` (Vorlage, `docs/03`).
- `config.php.vor-snail-*` in `<Datenordner>\Sicherung` enthält das DB-Passwort (nur Administratoren/SYSTEM) und wird nicht automatisch gelöscht.
