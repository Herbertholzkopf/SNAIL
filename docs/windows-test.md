# SNAIL 7 – Testcheckliste für Windows Server

Was sich unter Linux prüfen ließ, ist geprüft (Parser, PSScriptAnalyzer und `tests/SNAIL.Tests.ps1`:
Katalog, Eingaben, Ports, Datenpfade, `config.php` gegen die echte `config.example.php`,
`services.json` gegen `ServiceDirectory::parse()` der Vorlage, Erkennung der Installationen über
`php bin\console info`, Kollisionen von Datenbank/Rolle und Ordnername, psql-Schritte gegen PostgreSQL 18 (PHP 8.5), Ergänzen von `app.key` in einer vorhandenen `config.php`, Durchlauf ZIP → `config.php` → `migrate`
→ `user:create` → `check`). Hier steht, was nur Windows zeigen kann: Oberfläche, appcmd, icacls,
robocopy, Firewall, Windows-Aufgabe, `windows-pruefung.ps1` unter 5.1, WIPP-Dateien.

Alle Befehle in einer **Windows PowerShell 5.1 als Administrator**. `$pg` meint
`C:\Program Files\PostgreSQL\18\bin`, `$php` meint `(Get-Content C:\ProgramData\WIPP\php-pfad.txt)`, `$appcmd` meint `& "$env:windir\System32\inetsrv\appcmd.exe"`.
„SNAIL starten“: `powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File C:\SNAIL\Projekt-Installer.ps1`.

Verwendete Installationen (Ports = Vorschläge auf einem frischen Server):

| Name | Dienst / Mandant | Ordner | Port |
|---|---|---|---|
| A | `projekt` / `muster` („Muster GmbH“) | `projekt` | 21100 |
| B | `projekt` / `beispiel` („Beispiel AG“) | `projekt-beispiel` | 21101 |
| C | `renate` / `muster` (Vorlage als Renate installiert) | `renate` | 21102 |

## 0 Vorbereitung

| # | Schritt | Erwartet |
|---|---|---|
| 0.1 | VM auf den Checkpoint mit fertigem WIPP zurücksetzen | `Test-Path C:\ProgramData\WIPP\postgres.json`, `php-pfad.txt`, `postgres-zugangsdaten.txt` → `True` |
| 0.2 | SNAIL nach `C:\SNAIL` (mit `projekte.json` und `logos\`); projektvorlage `main` als ZIP („Code → Download ZIP“) als `C:\SNAIL\projektvorlage-main.zip` | Dateien vorhanden, ZIP nicht entpackt |
| 0.3 | `Get-PSDrive -PSProvider FileSystem` | notieren, ob es ein Laufwerk **D:** gibt (für 1.4 und 8) |
| 0.4 | `Get-NetFirewallProfile \| Select Name, Enabled`; `netsh interface ipv4 show excludedportrange protocol=tcp` | Profile notieren; reservierte Bereiche notieren (liegt einer bei 21100–21110, schlägt SNAIL einen Port dahinter vor) |
| 0.5 | Prozess-Mitschnitt in einer **zweiten** Admin-PowerShell: `while ($true) { Get-CimInstance Win32_Process \| ForEach-Object { "$(Get-Date -f HH:mm:ss.fff) $($_.ProcessId) $($_.CommandLine)" } \| Add-Content C:\cmdlines.txt; Start-Sleep -Milliseconds 300 }` | läuft im Hintergrund (für 2.9) |

## 1 Start, Auswahl, Angaben, Prüfen

| # | Schritt | Erwartet |
|---|---|---|
| 1.1 | SNAIL starten | UAC, Fenster „SNAIL 7.16“, Kopf „[ 1 Auswahl ] 2 Angaben 3 Prüfen 4 Installation 5 Fertig“; „Auf diesem Server installiert“ **leer**; Katalog: Projektvorlage, werner (Beschreibung „DMS“), Auftragsprogramm (Beschreibung „Aufträge und Baustellen“), ASK Besucher („Besucheranmeldung“), Lotte („Vertrieb und Lager“), Gertrud, Hildegard, Manfred, Movie-Manager3, Norbert, Olaf, Renate (mit Logos, wo vorhanden). Keine rote Meldung |
| 1.2 | `icacls C:\ProgramData\SNAIL` | nur Administratoren und SYSTEM `(OI)(CI)(F)`, keine geerbten Einträge |
| 1.3 | „Projektvorlage“ wählen → „Weiter“ | Seite „Angaben: Projektvorlage neu installieren“; Mandant „(neuer Mandant)“, Schlüssel `standard`, Port **21100** (bzw. erster freier dahinter) mit grünem „frei“, Upload-Grenze 250, Admin `admin`/`Administrator` |
| 1.4 | Ansehen: Datenordner und Kasten rechts unten | Datenordner `D:\AK\projekt` – **ohne D:** `C:\AKDaten\projekt`; Kasten: „Ordner/Site/Pool: projekt (erste Installation des Dienstes)“, Programm `C:\AK\projekt`, Datenbank `projekt` / Rolle `projekt_user`, Aufgabe `\AK\projekt Aufgabenplanung` |
| 1.5 | Schlüssel `muster`, Name `Muster GmbH`; Port auf `80` ändern | rot „gehört zur Website 'Default Web Site'“; zurück auf den Vorschlag → grün |
| 1.6 | Port auf eine Zahl aus einem reservierten Bereich (0.4) ändern, falls vorhanden | rot „von Windows reserviert (5985)“ (vollständig lesbar, auch als Tooltip); zurück |
| 1.7 | Häkchen „Im Netzwerk erreichbar“ setzen und wieder entfernen | Vorschau zeigt „SNAIL projekt (TCP 21100)“, Profile Domäne/Privat, private Bereiche; ohne Häkchen „keine Firewallregel …“ |
| 1.8 | „Details“ öffnen | Data/Cache/Logs/Temp unter dem Datenordner; „Abbrechen“ |
| 1.9 | Admin-Name `Jörg Müller`, E-Mail `admin@muster.test` → „Weiter“ | Seite „Prüfen: Projektvorlage - Muster GmbH“: ZIP vorbelegt (`C:\SNAIL\projektvorlage-main.zip`); ✓ Administrator, IIS, URL Rewrite, WebDAV „nicht installiert“, Firewall „für alle Profile aktiv“ (sonst ⚠ mit Profilnamen); ✓ Port „21100 frei …“, ✓ Firewallregel „keine …“; ✓ ZIP „… (Projektstamm 'projektvorlage-main' erkannt)“ – ohne Ziffern davor, ✓ Vorlage; ℹ Modus „Neuinstallation, Version …“; ✓ php.exe, PHP-Module, psql.exe, PostgreSQL, Superuser „Verbindung ok, PostgreSQL 17.x“ (Passwort automatisch aus WIPP); ✓ Datenbank „projekt (wird angelegt) / Rolle projekt_user (wird angelegt)“; ✓ Datenordner; ✓ services.json „wird angelegt“; ℹ Mandant „neuer Mandant 'muster' (Muster GmbH)“. Abschnitt „Sicherung“ **nicht** sichtbar |
| 1.10 | Radio „Vorhandenen Programmordner nutzen“ → „Erneut prüfen“ | ✗ Programmordner „C:\AK\projekt existiert nicht - ZIP-Datei wählen.“; zurück auf ZIP, „Erneut prüfen“ |

## 2 Erste Installation (A)

| # | Schritt | Erwartet |
|---|---|---|
| 2.1 | „Installieren“ → Bestätigung | nennt Ordner/Site/Pool `projekt`, Programm, Daten, Port 21100, Adresse `http://localhost:21100/`, Datenbank `projekt` (Rolle `projekt_user`) |
| 2.2 | „Ja“, Durchlauf abwarten | alle Schritte ✓ (⚠ bei `check` erlaubt): Programmcode, Datenordner, IIS, Rechte, PostgreSQL, config.php, migrate, user:create, services.json, Windows-Aufgabe, check, windows-pruefung. Kein Schritt „Firewallregel“ |
| 2.3 | Seite „Fertig“ | „Die Anwendung läuft unter http://localhost:21100/ … Selbstprüfung bestanden“; Anmeldung `admin`; Initialpasswort, DB-Passwort und `app.key` maskiert mit „Anzeigen“/„Kopieren“ (siehe 14), Ordner; Hinweise: „Windows-Aufgabe '\AK\projekt Aufgabenplanung' eingerichtet - erster Lauf ohne Fehler“, „windows-pruefung.ps1 **0 Fehler** …“ |
| 2.4 | „Anwendung öffnen“, mit `admin` und Initialpasswort anmelden | Passwortwechsel erzwungen; Benutzer-Menü zeigt **„Jörg Müller“ mit Umlauten** (prüft die Übergabe an `php.exe`); App-Switcher zeigt „Projektvorlage“ |
| 2.5 | `$appcmd list apppool projekt /text:*` | `managedRuntimeVersion:""`, `processModel.identityType:"ApplicationPoolIdentity"` |
| 2.6 | `$appcmd list site projekt`, `$appcmd list vdir "projekt/"` | Binding `http/*:21100:`, `physicalPath:C:\AK\projekt\public` |
| 2.7 | `$appcmd list config projekt -section:system.webServer/security/authentication/anonymousAuthentication` und `… -section:system.webServer/security/requestFiltering` | `userName=""`; `maxAllowedContentLength="263192576"` (= 251 MB) oder ein höherer Serverwert; `C:\AK\projekt\public\web.config` ohne `requestLimits` |
| 2.8 | `icacls C:\AK\projekt`, `icacls D:\AK\projekt` (bzw. `C:\AKDaten\projekt`), `icacls C:\AK`, `icacls C:\AK\projekt\config.php` | Programm: Administratoren F, SYSTEM F, `IIS APPPOOL\projekt:(OI)(CI)(RX)`, nichts geerbt; Daten: … `IIS APPPOOL\projekt:(OI)(CI)(M)`; `C:\AK`: Administratoren F, SYSTEM F, `VORDEFINIERT\Benutzer:(OI)(CI)(RX)`; `config.php`: nur geerbt (I) |
| 2.9 | Prozess-Mitschnitt stoppen; `Select-String C:\cmdlines.txt -SimpleMatch '<DB-Passwort>'`, ebenso Superuser- und Initialpasswort | **keine Treffer** |
| 2.10 | `Get-Content C:\AK\projekt\config.php -Encoding Byte -TotalCount 5`; Datei ansehen | `60 63 112 104 112` (kein BOM); `'service' => 'projekt'`, `'installation' => 'muster'`, `'url' => 'http://localhost:21100/'`, `'data' => 'D:\\AK\\projekt\\Data'`, `'max_mb' => 250`, `'name' => ''` bei `session` |
| 2.11 | `php C:\AK\projekt\bin\console check` | `Ergebnis: Alles in Ordnung.` (oder „OK mit Warnungen“), `$LASTEXITCODE` 0; keine Warnung zu services.json oder Aufgabenplanung |
| 2.12 | `Get-Content C:\AK\services.json`; `C:\ProgramData\SNAIL\zugangsdaten\projekt.txt` + `icacls` darauf; neuestes `snail_*.log` nach dem Initialpasswort durchsuchen | services.json: Dienst `projekt`, `installations` als Liste mit `muster` / „Muster GmbH“ / `http://localhost:21100/`, ohne BOM. Zugangsdaten wie auf „Fertig“ (mit `app_key` und dem Hinweis „mit der config.php sichern …“), nur Administratoren/SYSTEM. Log: „Initiales Passwort: ********“ |
| 2.13 | `Get-NetFirewallRule -Name SNAIL-* -ErrorAction SilentlyContinue` | keine Regel |

## 3 Zweiter Mandant desselben Dienstes (B), gleicher Mandant in zweitem Dienst (C)

| # | Schritt | Erwartet |
|---|---|---|
| 3.1 | „Zur Auswahl“ | oben „Projektvorlage - Muster GmbH“ (Ordner `projekt`, Port 21100, Version); im Katalog „Projektvorlage (1 installiert)“ |
| 3.2 | Katalog „Projektvorlage“ → „Weiter“ | Mandant-Liste enthält „muster - Muster GmbH (in projekt) - schon installiert“; Schlüssel leer; Port-Vorschlag **21101** |
| 3.3 | „muster …“ wählen → „Weiter“ | rote Meldung „… ist für den Mandanten 'muster' schon installiert (projekt) …“; der Port bleibt beim Vorschlag 21101 (springt **nicht** auf 21100) |
| 3.4 | „(neuer Mandant)“ (leert Schlüssel und Name, die rote Meldung verschwindet bei der ersten Änderung), Schlüssel `beispiel`, Name `Beispiel AG`, Häkchen **„Im Netzwerk erreichbar“** → „Weiter“ | Kasten: „projekt-beispiel (weitere Installation ('projekt' ist schon als projekt installiert))“, Datenbank `projekt_beispiel`; Prüfen: ℹ Firewallregel „wird angelegt: SNAIL projekt-beispiel (TCP 21101 …)“; ist das Netzwerk im Profil Öffentlich, zusätzlich ⚠ „Netzwerk im Profil Öffentlich: … - dort greift die Regel nicht …“ |
| 3.5 | „Installieren“ | Schritt „Firewallregel (im Netzwerk erreichbar)“ ✓, alle anderen ✓, windows-pruefung 0 Fehler |
| 3.6 | `Get-NetFirewallRule -Name SNAIL-projekt-beispiel \| Get-NetFirewallPortFilter`; `… \| Get-NetFirewallAddressFilter`; `(Get-NetFirewallRule -Name SNAIL-projekt-beispiel).Profile` | TCP 21101; RemoteAddress mit den privaten Bereichen; `Domain, Private` |
| 3.7 | Von einem anderen Rechner im LAN `http://<Server-IP>:21101/` und `:21100/` | 21101 antwortet (Anmeldeseite), 21100 nicht (keine Regel). Nur im Profil Domäne/Privat – im Profil Öffentlich antwortet auch 21101 nicht (siehe Warnung in 3.4) |
| 3.8 | `C:\AK\services.json` | Dienst `projekt` mit `muster` und `beispiel` in dieser Reihenfolge; eigene Ports in den URLs |
| 3.9 | Beide Anwendungen in zwei Tabs anmelden | Anmeldung gilt nicht über Kreuz; App-Switcher zeigt rechts beide Mandanten |
| 3.10 | Katalog „Renate“ → Mandant „muster - Muster GmbH (in projekt)“ wählen | Schlüssel `muster` fest, Name „Muster GmbH“ übernommen, Port 21102, Kasten `renate` / Datenbank `renate` |
| 3.11 | „Weiter“ → ZIP `C:\SNAIL\projektvorlage-main.zip` per „…“ wählen → „Erneut prüfen“ → „Installieren“ | ✓ Mandant „'muster' gibt es schon in projekt …“, ✓ Logo „png … -> logos/renate.png“, ⚠ ZIP-Datei „Die ZIP ist fuer den Dienst 'projekt' gebaut … gewaehlt ist 'renate' …“ (hier gewollt); alle Schritte ✓ |
| 3.12 | `C:\AK\logos\renate.png` und `C:\AK\services.json` ansehen; in A über den App-Switcher zu Renate wechseln | Logo-Datei da; Dienst `renate` mit `"logo": "logos/renate.png"` und Installation `muster`; beim Wechsel bleibt der Mandant „Muster GmbH“ ausgewählt, das Logo erscheint |

## 4 Einrichtung wiederholen

| # | Schritt | Erwartet |
|---|---|---|
| 4.1 | Auswahl: „Projektvorlage - Muster GmbH“ (oben) → „Weiter“ | direkt „Prüfen“ (keine Angaben-Seite); Radio „Vorhandenen Programmordner nutzen … (= Einrichtung wiederholen; ZIP = Aktualisieren)“; ℹ Modus „Einrichtung wiederholen …“; ✓ Installation „projekt/muster in C:\AK\projekt, Version …“; ✓ Website „… wird angeglichen, Bindings bleiben.“; ✓ config.php „vorhanden - bleibt unverändert“ |
| 4.2 | Vorher: `$appcmd set site projekt /+bindings.[protocol='http',bindingInformation='*:21199:']`; Hash merken: `Get-FileHash C:\AK\projekt\config.php` | – |
| 4.3 | „Installieren“ | alle Schritte ✓ (auch „config.php: app.key nachtragen, falls er fehlt“ – Protokoll „app.key ist gesetzt und gültig - config.php unverändert.“); Protokoll „Website 'projekt' vorhanden - Bindings bleiben unverändert (http/*:21100:,http/*:21199:)“, „1 Benutzerkonto(en) vorhanden - kein neuer Administrator“; „Fertig“: „app.key : vorhanden, unverändert“, „Die vorhandene config.php wurde übernommen.“ |
| 4.4 | `$appcmd list site projekt`; Hash der `config.php`; Anmeldung mit dem Passwort aus 2.4 | Bindings **beide** noch da; Hash unverändert; Anmeldung klappt |
| 4.5 | Zusatzbinding entfernen: `$appcmd set site projekt /-bindings.[protocol='http',bindingInformation='*:21199:']` | – |

## 5 Aktualisieren

| # | Schritt | Erwartet |
|---|---|---|
| 5.1 | Neuen Stand bauen: ZIP nach `C:\neu` entpacken, in `C:\neu\projektvorlage-main\config\app.php` `'version' => '0.1.1'` setzen, `C:\neu\projektvorlage-main\NEU.txt` anlegen, `Compress-Archive C:\neu\projektvorlage-main C:\SNAIL\projektvorlage-neu.zip` | ZIP mit Zwischenordner |
| 5.2 | `New-Item C:\AK\projekt\ALT.txt`; Hash der `config.php` merken | – |
| 5.3 | Auswahl A → ZIP `C:\SNAIL\projektvorlage-neu.zip` → „Erneut prüfen“ | ℹ Modus „Aktualisieren: … -> 0.1.1 …“, ℹ Sicherung „pg_dump + config.php nach D:\AK\projekt\Sicherung\<Zeit> - vorhanden: noch keine …“; Abschnitt „Sicherung vor dem Aktualisieren“ sichtbar; Schaltfläche „Aktualisieren“ |
| 5.4 | „Aktualisieren“ | Schritte: Sicherung, Programmcode aktualisieren (robocopy /MIR), Datenordner, IIS, Rechte, config.php: app.key nachtragen, migrate, services.json, Windows-Aufgabe, check, windows-pruefung – alle ✓; **kein** PostgreSQL-, config.php- oder user:create-Schritt. „Fertig“: Zeile „Sicherung : D:\AK\projekt\Sicherung\<Zeit> (32 KB)“ – Dump und config.php zusammen, wie auf „Prüfen“ (kleine Sicherungen in KB), Hinweis zu neuen Konfigurationsschlüsseln, Schaltfläche „config.php öffnen“ |
| 5.5 | Programmordner prüfen | `NEU.txt` da, `ALT.txt` weg, `src\Support\Config.php` **vorhanden**, `config.php`-Hash unverändert; `icacls C:\AK\projekt\NEU.txt` nur geerbt |
| 5.6 | `icacls D:\AK\projekt\Sicherung`; Inhalt; `& $pg\pg_restore.exe -l <dump>` | nur Administratoren/SYSTEM, keine geerbten Einträge (kein App-Pool); `projekt.dump` und `config.php`; pg_restore listet Tabellen |
| 5.7 | Protokoll | „App-Pool 'projekt' angehalten.“ vor robocopy, „… gestartet.“ danach; robocopy-Exitcode < 8 |
| 5.8 | Anwendung öffnen | Version 0.1.1 auf der Anmeldeseite |
| 5.9 | Erneut aktualisieren (A, gleiche ZIP): Häkchen „Sicherung überspringen“ setzen | „Aktualisieren“ wird **grau** (Hintergrund, nicht nur die Schrift), das zweite Häkchen wird bedienbar |
| 5.10 | „Ich habe eine andere funktionierende Sicherung …“ setzen → „Aktualisieren“ | Bestätigung nennt „Sicherung: ÜBERSPRUNGEN (andere Sicherung bestätigt)“; kein Schritt „Sicherung“; Protokoll „Sicherung übersprungen: Der Anwender hat bestätigt …“; „Fertig“: „Sicherung : übersprungen …“; Prüfen hatte „vorhanden: 1 Sicherung(en), zusammen … MB“ gezeigt |

## 6 Katalog ausgetauscht

| # | Schritt | Erwartet |
|---|---|---|
| 6.1 | SNAIL schließen; `projekte.json` sichern und durch einen Katalog ersetzen, der **nur** `{"format":1,"dienste":[{"key":"olaf","name":"Olaf"}]}` enthält | – |
| 6.2 | SNAIL starten | oben weiterhin A, B, C (Namen aus der `services.json`: „Projektvorlage - Muster GmbH“, „Projektvorlage - Beispiel AG“, „Renate - Muster GmbH“); Katalog nur „Olaf“ |
| 6.3 | B wählen → „Weiter“ → „Installieren“ (wiederholen) | ℹ Katalog „Dienst 'projekt' steht nicht im Katalog - services.json behält Logo, Icon und Beschreibung.“; alle Schritte ✓; `services.json` unverändert bis auf ggf. die url |
| 6.4 | Originale `projekte.json` zurück, „Neu einlesen“ | Katalog wieder vollständig |

## 7 Fehlerfälle und Abbruch

| # | Schritt | Erwartet |
|---|---|---|
| 7.1 | Neuinstallation Projektvorlage, Mandant `abbruch`, Port-Vorschlag; sobald „PostgreSQL: Rolle und Datenbank“ läuft: Fenster schließen (X) → „Nein“ | läuft weiter |
| 7.2 | Erneut X → „Ja“ | laufender Schritt wird fertig, Protokoll „Abbruch angefordert …“, „Abgebrochen auf Wunsch … - beim nächsten Lauf geht es dort weiter“, „=== … abgebrochen ===“ – beide Zeilen als Warnung, nicht Fehler, Fenster schließt; `config.php` gibt es noch nicht |
| 7.3 | SNAIL starten | „projekt-abbruch“ steht **nicht** oben (keine `config.php`); Katalog → Mandant `abbruch` → Kasten `projekt-abbruch`; Prüfen: ✓ Datenbank „(vorhanden) / Rolle (vorhanden) - Fortsetzen nach Abbruch (laut Zugangsdatei dieses Ordners), Passwort der Rolle wird neu gesetzt“ – **kein** Kasten „Vorhandene Datenbank“, kein Häkchen nötig; Port-Vorschlag = Port der schon angelegten Website `projekt-abbruch` mit grünem „frei“; Website „gibt es schon … wird angeglichen, Bindings bleiben“; ✓ Port – **kein** „von Windows reserviert“ (HTTP.sys trägt den Port der laufenden Website in die excludedportrange ein) |
| 7.4 | „Installieren“ (ohne die Website vorher anzuhalten) | alle Schritte ✓, `check` grün |
| 7.4a | – | nach jedem Fehler (z. B. 7.5) steht in der Statuszeile unten „Fehlgeschlagen - Grund siehe oben …“, **nicht** mehr „Läuft …“ |
| 7.5 | Fehler nach der `config.php`: ZIP nach `C:\AK\projekt-fehler` entpacken (Inhalt von `projektvorlage-main` direkt), `database\migrations\9999_kaputt.sql` mit `SELECT kaputt(;` anlegen; Neuinstallation Mandant `fehler` mit „Vorhandenen Programmordner nutzen“ | config.php ✓, `migrate` ✗ rot, Fehlertext nennt die Ursache („… [FEHLER] Migration 9999_kaputt.sql fehlgeschlagen …“, nicht „^“), „Erneut versuchen“ aktiv |
| 7.6 | `9999_kaputt.sql` löschen → „Erneut versuchen“ | Protokoll „Datenbank projekt_fehler, Rolle projekt_fehler_user, Passwort aus der vorhandenen config.php.“; alle Schritte ✓, die Schrittliste links zeigt dabei **alle** Schritte mit Status |
| 7.7 | Datenordner auf `X:\AK\projekt-x` ändern → „Weiter“ | Prüfen: ✗ Datenordner „… Laufwerk von X:\AK\projekt-x\… fehlt oder ist kein Festplattenlaufwerk.“ (kein Absturz) |
| 7.8 | „Details“: Temp auf ein anderes Laufwerk als Data legen bzw. Data in `C:\AK\projekt-x\daten` | ✗ „paths.temp … muss auf demselben Laufwerk liegen …“ bzw. „… liegt im Programmordner …“ |
| 7.8a | Abbruch **nach** der config.php: Neuinstallation Mandant `spaet`, Name „Spät GmbH“, während `user:create` bzw. `services.json` X → „Ja“; SNAIL neu starten | oben „Projektvorlage - Spät GmbH“ (Name aus der Zugangsdatei, nicht der Schlüssel); Wiederholen → `services.json` enthält `"name": "Spät GmbH"` |
| 7.9 | Katalog `projekte.json` im alten Format (Projektliste mit MySQL) neben das Skript legen → „Neu einlesen“ | „Diese projekte.json hat das alte Format …“; Installationen oben werden trotzdem angezeigt. Datei zurück |

## 7a Datenbank-Kollision

Datenbank und Rolle folgen aus dem Ordner (`-` → `_`): Mandant `kol-a` und Mandant `kol_a` ergeben beide `projekt_kol_a` / `projekt_kol_a_user`.

| # | Schritt | Erwartet |
|---|---|---|
| 7a.1 | Neuinstallation Projektvorlage, Mandant `kol-a` → installieren | Ordner `projekt-kol-a`, Datenbank `projekt_kol_a`, alle Schritte ✓ |
| 7a.2 | Neuinstallation Projektvorlage, Mandant `kol_a` → „Weiter“ | Kasten `projekt-kol_a`, Datenbank `projekt_kol_a`; Prüfen: ✗ Datenbank „Datenbank 'projekt_kol_a' und Rolle 'projekt_kol_a_user' gehören zur Installation projekt-kol-a (projekt/kol-a).“, **kein** Kasten „Vorhandene Datenbank“, „Installieren“ grau |
| 7a.3 | `projekt-kol-a` von Hand entfernen: im IIS-Manager Website und App-Pool `projekt-kol-a` löschen, Ordner `C:\AK\projekt-kol-a` und die Aufgabe `\AK\projekt-kol-a Aufgabenplanung` löschen (Datenordner, Datenbank und Zugangsdatei bleiben). SNAIL neu starten, Neuinstallation Mandant `kol_a` | Prüfen: ⚠ Datenbank „… (vorhanden) / Rolle … (vorhanden) - gehört zu keiner erkannten Installation …“; Die lange Meldung geht in Folgezeilen weiter (nicht mit „…“ abgeschnitten). Kasten „Vorhandene Datenbank“ mit Häkchen „Vorhandene Datenbank 'projekt_kol_a' übernehmen (alte Daten bleiben erhalten)“, nicht gesetzt; Hinweis unten nennt das Häkchen; „Installieren“ **grau** |
| 7a.4 | Häkchen setzen, dann „Erneut prüfen“ | mit Häkchen wird „Installieren“ aktiv; nach „Erneut prüfen“ ist das Häkchen wieder leer und „Installieren“ grau |
| 7a.5 | Häkchen setzen → „Installieren“ | Bestätigung nennt „Datenbank: VORHANDENE wird übernommen (alte Daten bleiben erhalten)“; Protokoll ⚠ „Vorhandene Datenbank wird übernommen (projekt_kol_a / Rolle projekt_kol_a_user): vom Anwender bestätigt …“; alle Schritte ✓, Administrator „Benutzer 'admin' war bereits vorhanden“ (Konto aus der alten Datenbank), im Protokoll dazu „Exit-Code 1“ als Info, **keine** Error-Zeile; `check` grün; Fertig-Seite zeigt **kein** neues Initialpasswort |
| 7a.6 | Gleicher Ordner nach Entfernen von Hand: `projekt-kol_a` wie in 7a.3 entfernen (Zugangsdatei `C:\ProgramData\SNAIL\zugangsdaten\projekt-kol_a.txt` **liegen lassen**), Neuinstallation Mandant `kol_a` | ⚠ mit Häkchen wie 7a.3 – **nicht** „Fortsetzen nach Abbruch“ (der Programmordner fehlt bzw. ist neuer als die Zugangsdatei) |
| 7a.7 | Zurück, Mandant `kol-x`; vorher `$appcmd add apppool /name:projekt-kol-x` | Prüfen: ✗ App-Pool „'projekt-kol-x' gibt es schon, ohne Website und Programmordner …“. Danach `$appcmd delete apppool projekt-kol-x` |
| 7a.8 | Aufräumen: `projekt-kol_a` wie in 7a.3 entfernen; `& "$pg\psql.exe" -U postgres -c "DROP DATABASE projekt_kol_a;"`, danach genauso `DROP ROLE projekt_kol_a_user;` (Passwort bei der Abfrage eingeben), Zugangsdateien `projekt-kol-a.txt`/`projekt-kol_a.txt` löschen | – |

## 8 Server ohne D:

| # | Schritt | Erwartet |
|---|---|---|
| 8.1 | Hat die VM **kein** D: (0.3), ist das mit 1.4 und 2.x geprüft: Daten unter `C:\AKDaten\projekt`, `paths.*` in der `config.php` dorthin, `check` „Temp- und Data-Pfad auf demselben Laufwerk“ ✓, Sicherung unter `C:\AKDaten\projekt\Sicherung` | wie beschrieben |
| 8.2 | Hat die VM ein D:: im Katalog `"datenOrdner": "X:\\AK"`, „Neu einlesen“, Katalog Projektvorlage → Mandant `ohned` | Datenordner-Vorschlag `C:\AKDaten\projekt-ohned` |

## 9 Server ohne WIPP-Dateien

| # | Schritt | Erwartet |
|---|---|---|
| 9.1 | SNAIL schließen; `Rename-Item C:\ProgramData\WIPP WIPP.weg` | – |
| 9.2 | SNAIL starten, A wählen | Protokoll „WIPP-Schnittstelle: nicht gefunden …“; Installationen trotzdem erkannt (php.exe über FastCGI/PATH); Prüfen: Passwortfeld leer, „Keine WIPP-Zugangsdaten gefunden …“; ✓ psql.exe „… (gefunden unter C:\Program Files\PostgreSQL)“; ✗ Superuser „Passwort … fehlt“ |
| 9.3 | Passwort eintippen → „Verbindung testen“ | grün, Prüfung läuft neu ohne Fehler; Wiederholen klappt |
| 9.4 | `Rename-Item C:\ProgramData\WIPP.weg WIPP` | wiederhergestellt |

## 10 Prüfskript je Installation und EXE

| # | Schritt | Erwartet |
|---|---|---|
| 10.1 | Je Installation (A, B, C und ggf. abbruch/fehler): `powershell -ExecutionPolicy Bypass -File C:\AK\<Ordner>\tools\windows-pruefung.ps1 -Url http://localhost:<Port>` | jeweils **0 Fehler** (Warnungen notieren) |
| 10.2 | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\SNAIL\Build-Projekt-Installer.ps1` | `C:\SNAIL\Projekt-Installer.exe`; Eigenschaften → Details: Produkt „SNAIL …“, Version 7.16.0.0 |
| 10.3 | EXE per Doppelklick, A wiederholen | UAC, Fenster wie 1.1; Lauf ✓, windows-pruefung läuft unter powershell.exe 5.1 |

## 11 app.key (SNAIL 7.3)

Für einen Computer-Use-Lauf auf **SRV-Test** gedacht: jeden Schritt der Reihe nach ausführen, das Erwartete vergleichen, Abweichungen mit Nummer und Bildschirmfoto festhalten. Den Schlüssel selbst nie in Berichte oder Chats kopieren – vergleichen genügt (z. B. die ersten und letzten 4 Zeichen nennen).

| # | Schritt | Erwartet |
|---|---|---|
| 11.0 | ZIPs bereitlegen: projektvorlage **v0.39** (`main`, Commit `2a90efd`) als `C:\SNAIL\projektvorlage-v0.39.zip` und **v0.37** (Commit `e2a259990063407c66524d71d125e88c4b12e167`, „Code → Download ZIP“ auf dem Commit bzw. `…/archive/e2a259990063407c66524d71d125e88c4b12e167.zip`) als `C:\SNAIL\projektvorlage-v0.37.zip` | beide ZIPs vorhanden; `& $php -v` meldet 8.5 |
| | **A – Neuinstallation v0.39** | |
| 11.1 | SNAIL starten → Katalog „Projektvorlage“ → „(neuer Mandant)“, Schlüssel `schluessel`, Name `Schlüssel-Test` → „Weiter“ → ZIP `projektvorlage-v0.39.zip` → „Erneut prüfen“ → „Installieren“ | Ordner `projekt-schluessel`; alle Schritte ✓ (⚠ bei `check` erlaubt); **kein** Schritt „config.php: app.key nachtragen“ |
| 11.2 | Seite „Fertig“ | Zeile „app.key : ******** … (bei dieser Installation erzeugt - mit der config.php sichern, im Passwortmanager ablegen)“; darunter „app.key“ mit „Anzeigen“ (44 Zeichen, endet auf `=`) und „Kopieren“ |
| 11.3 | `Select-String C:\AK\projekt-schluessel\config.php -Pattern "'key'","'key_previous'","'redirect_to'","'CONFIG_VERSION'"` | `'key' => '<derselbe Wert wie auf „Fertig“>'`, `'key_previous' => ''`, `'redirect_to' => ''`, `'CONFIG_VERSION' => 4` |
| 11.4 | `Select-String C:\ProgramData\SNAIL\zugangsdaten\projekt-schluessel.txt -Pattern 'app_key'` | Kommentar „app_key (= app.key in der config.php): mit der config.php sichern und im Passwortmanager ablegen - ohne ihn sind gespeicherte Passwoerter verloren.“ und `app_key=<derselbe Wert>` |
| 11.5 | `& $php C:\AK\projekt-schluessel\bin\console check; $LASTEXITCODE` | `[OK     ] Schlüssel für Geheimnisse (app.key)`; keine Zeile „In der config.php fehlen …“ oder „CONFIG_VERSION ist …“; Exit 0 |
| 11.6 | `Select-String C:\ProgramData\SNAIL\snail_*.log -SimpleMatch '<Schlüssel>'` (und `C:\cmdlines.txt`, falls der Mitschnitt aus 0.5 läuft) | **keine Treffer** |
| | **B – Update einer v0.37-Installation** | |
| 11.7 | Katalog „Projektvorlage“ → neuer Mandant `alt` / `Alt-Test` → ZIP `projektvorlage-v0.37.zip` → „Installieren“ | Ordner `projekt-alt`, alle Schritte ✓; „Fertig“ **ohne** Zeile „app.key“; `Select-String C:\AK\projekt-alt\config.php -Pattern "'CONFIG_VERSION'","'key'"` → nur `'CONFIG_VERSION' => 3` |
| 11.8 | Vorher-Stand merken: `(Get-FileHash C:\AK\projekt-alt\config.php).Hash` notieren; `& $php -r 'echo json_encode(require $argv[1]);' C:\AK\projekt-alt\config.php \| Set-Content C:\vorher.json` | Hash notiert, `C:\vorher.json` vorhanden |
| 11.9 | Auswahl „Projektvorlage - Alt-Test“ → „Weiter“ → ZIP `projektvorlage-v0.39.zip` → „Erneut prüfen“ | ℹ Modus „Aktualisieren: … (… config.php bleibt, nur ein fehlender app.key wird nachgetragen)“; ✓ config.php „vorhanden - bleibt unverändert, nur fehlende app.key/app.key_previous/mail.redirect_to werden nachgetragen …“ |
| 11.10 | „Aktualisieren“ | Schritt „config.php: app.key nachtragen, falls er fehlt“ ✓; Protokoll „Ergänzt: app.key, app.key_previous, mail.redirect_to, CONFIG_VERSION (php -l und Vergleich ohne Befund, alle anderen Werte unverändert). Vorheriger Stand: D:\AK\projekt-alt\Sicherung\config.php.vor-snail-<Zeit>“ – **ohne** den Schlüssel |
| 11.11 | Seite „Fertig“ | „app.key : ******** … (in die vorhandene config.php nachgetragen - sichern, im Passwortmanager ablegen)“, „Vorher : D:\AK\projekt-alt\Sicherung\config.php.vor-snail-<Zeit> (…)“; Hinweis „… nur für Administratoren lesbar; SNAIL löscht sie nicht automatisch.“ |
| 11.12 | `Select-String C:\AK\projekt-alt\config.php -Pattern 'von SNAIL',"'key'","'key_previous'","'redirect_to'","'CONFIG_VERSION'"` | zwei Kommentarzeilen „// von SNAIL ergaenzt …“ (in `app` und `mail`), `'key' => '<Wert von „Fertig“>'`, `'key_previous' => ''`, `'redirect_to' => ''`, `'CONFIG_VERSION' => 4`; alle anderen Zeilen/Kommentare wie vorher (Datei in Notepad ansehen) |
| 11.13 | Alle anderen Werte gleich: `& $php -r '$a = json_decode(file_get_contents($argv[1]), true); $b = require $argv[2]; unset($b[''app''][''key''], $b[''app''][''key_previous''], $b[''mail''][''redirect_to''], $a[''CONFIG_VERSION''], $b[''CONFIG_VERSION'']); echo $a === $b ? ''gleich'' : ''ABWEICHUNG'';' C:\vorher.json C:\AK\projekt-alt\config.php` | `gleich` |
| 11.14 | `Get-ChildItem D:\AK\projekt-alt\Sicherung -Filter config.php.vor-snail-*`; `(Get-FileHash <diese Datei>).Hash`; `icacls <diese Datei>`; `icacls C:\AK\projekt-alt\config.php` | genau **eine** Datei; Hash = Wert aus 11.8; nur Administratoren/SYSTEM (kein App-Pool, kein „Benutzer“); `config.php` weiterhin nur geerbte Rechte (I) wie in 2.8 |
| 11.15 | `& $php C:\AK\projekt-alt\bin\console check; $LASTEXITCODE`; `Select-String C:\ProgramData\SNAIL\zugangsdaten\projekt-alt.txt -Pattern '^app_key='` | `[OK     ] Schlüssel für Geheimnisse (app.key)`, keine Zeile zu fehlenden Schlüsseln oder `CONFIG_VERSION`, Exit 0; `app_key=` mit dem Wert von „Fertig“ |
| 11.16 | `Select-String C:\ProgramData\SNAIL\snail_*.log -SimpleMatch '<Schlüssel aus 11.11>'` | **keine Treffer** |
| | **C – zweiter Lauf ändert nichts, vorhandener Schlüssel bleibt** | |
| 11.17 | Hash der `config.php` von `projekt-alt` notieren → Auswahl „Alt-Test“ → **ohne** ZIP („Vorhandenen Programmordner nutzen“) → „Installieren“ | Schritt „config.php: app.key nachtragen“ ✓, Protokoll „app.key ist gesetzt und gültig - config.php unverändert.“; „Fertig“: „app.key : vorhanden, unverändert“ (ohne Wert) |
| 11.18 | Hash der `config.php`; `Get-ChildItem D:\AK\projekt-alt\Sicherung -Filter config.php.vor-snail-*` | Hash **unverändert**; weiterhin genau eine Sicherungsdatei |
| 11.19 | Noch einmal **Aktualisieren** mit `projektvorlage-v0.39.zip` (Sicherung nicht abwählen) | wie 11.17/11.18: Hash unverändert, keine neue `config.php.vor-snail-*`, `app.key` derselbe wie in 11.11 |
| | **D – ungültiger Schlüssel und Selbsteintragen** | |
| 11.20 | In `C:\AK\projekt-alt\config.php` (Notepad als Administrator) den Wert von `'key'` durch `'kaputt'` ersetzen, speichern, Hash notieren → „Alt-Test“ ohne ZIP → „Installieren“ | Schritt „config.php: app.key nachtragen“ ⚠, Protokoll „app.key in der config.php ist kein gültiger Schlüssel … SNAIL ändert nichts …“; danach bricht `check` mit `[FEHLER ]` zu app.key ab (erwartet – ein falscher Schlüssel ist für die Vorlage ein Fehler; „Fertig“ erscheint deshalb nicht). Hash **unverändert**; keine neue Sicherungsdatei |
| 11.21 | Den richtigen Schlüssel aus `zugangsdaten\projekt-alt.txt` wieder eintragen; `& $php C:\AK\projekt-alt\bin\console check` | `[OK     ] Schlüssel für Geheimnisse (app.key)` |
| 11.22 | In `C:\AK\projekt-schluessel\config.php` die Zeile `'key' => '…',` durch **zwei** Zeilen `'key' => '',` ersetzen, Hash notieren → „Schlüssel-Test“ ohne ZIP → „Installieren“ | Schritt ⚠; Hinweis „config.php nicht geändert: app.key steht mehrfach in der config.php …“; „Fertig“: „app.key : NICHT eingetragen …“ mit einem Vorschlag (44 Zeichen) und den Zeilen „Gilt erst, wenn er in der config.php … steht. NUR eintragen, wenn app.key dort wirklich fehlt oder leer ist …“; Hash **unverändert**; keine `config.php.vor-snail-*` in `D:\AK\projekt-schluessel\Sicherung` |
| 11.23 | Aufräumen: in `projekt-schluessel\config.php` wieder **eine** Zeile mit dem Schlüssel aus `zugangsdaten\projekt-schluessel.txt`; `Remove-Item C:\vorher.json` | `check` von `projekt-schluessel`: app.key OK; `C:\vorher.json` weg (enthielt das DB-Passwort) |

## 12 Katalog-Eintrag werner

| # | Schritt | Erwartet |
|---|---|---|
| 12.1 | `werner-main.zip` (GitHub „Download ZIP“ von werner) nach `C:\SNAIL`; SNAIL starten | Katalog: Zeile „werner | werner | DMS“ mit Archiv-Symbol (weiß auf blauer Kachel, `tone` primary; seit 7.6, vorher Buchstabe „W“); Projektvorlage mit Würfel-Symbol (`box`), Gertrud/Olaf/… mit Logo bzw. Buchstabe |
| 12.2 | „werner“ → Mandant `muster` → „Weiter“ → ZIP `C:\SNAIL\projektvorlage-main.zip` wählen → „Erneut prüfen“ | ⚠ ZIP-Datei „Die ZIP ist fuer den Dienst 'projekt' gebaut (app.service in der config.example.php), gewaehlt ist 'werner' (werner) - passt die ZIP zum Katalog-Eintrag?“ |
| 12.3 | ZIP `C:\SNAIL\werner-main.zip` (Vorschlag des Katalogs) → „Erneut prüfen“ | ✓ ZIP-Datei „… (Projektstamm 'werner-main' erkannt)“, **keine** ZIP-Warnung (vorausgesetzt, werner hat `'service' => 'werner'` in der `config.example.php`) |
| 12.3a | – | ℹ Modus „Neuinstallation, Version …“ nennt die Version des Projekts aus `config/projekt/app.php` (z. B. 0.12), falls werner die Datei hat, sonst die aus `config/app.php` |
| 12.4 | „Installieren“; danach `Get-Content C:\AK\services.json` | alle Schritte ✓; Dienst `werner` mit `"name": "werner"`, `"description": "DMS"`, `"icon": "archive"`, `"tone": "primary"` |
| 12.5 | Auswahl „werner - Muster GmbH“ → ZIP `projektvorlage-main.zip` (Aktualisieren) → „Erneut prüfen“ | ⚠ ZIP-Datei wie in 12.2 – hier **nicht** aktualisieren, „Zur Auswahl“ |

## 13 Datenbank-Locale und Umlautsuche (SNAIL 7.5)

`$psql` meint `& "$pg\psql.exe" -U postgres -h localhost` (Passwort aus `C:\ProgramData\WIPP\postgres-zugangsdaten.txt`). Zuerst festhalten, was der Server kann – das ist die Windows-Probe für die Entscheidung in der README:

| # | Schritt | Erwartet |
|---|---|---|
| 13.1 | `$psql -d postgres -tAc "SELECT version()"` | enthält „windows“ bzw. „msvc“ (PostgreSQL 18.6: „… on x86_64-windows, compiled by msvc-19.44…“; ältere Builds „Visual C++“) – SNAIL versucht dann `German_Germany.1252`, dann `de-DE`; Version 18 |
| 13.2 | `$psql -d postgres -c "CREATE DATABASE locprobe ENCODING 'UTF8' TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE 'de-DE' LC_COLLATE 'C' LC_CTYPE 'German_Germany.1252'"`, danach `DROP DATABASE locprobe`; dasselbe mit `LC_CTYPE 'de-DE'` | beide `CREATE DATABASE` ohne Fehler (sonst Fehlermeldung wörtlich notieren – dann geht SNAIL zum nächsten Kandidaten) |
| 13.3 | Neuinstallation Projektvorlage, Mandant `suche` / `Suche-Test` | Schritt „Datenbank: Locale fuer Suche und Sortierung pruefen“ ✓; Protokoll „Datenbank 'projekt_suche' angelegt (… ICU de-DE, LC_COLLATE C, LC_CTYPE German_Germany.1252).“ und „Locale passt (Provider i, Locale 'de-DE', LC_CTYPE 'German_Germany.1252', LC_COLLATE 'C', to_tsvector 'mull':1 'strass':2).“ |
| 13.4 | `$psql -d projekt_suche -c "SELECT datlocprovider, datlocale, datctype, datcollate FROM pg_database WHERE datname = current_database()"` (PostgreSQL 18: `datlocale`; `daticulocale` gibt es seit 17 nicht mehr) | `i`, `de-DE`, `German_Germany.1252`, `C` |
| 13.5 | Umlaute in einer UTF-8-Datei prüfen (die Konsole verfälscht sonst Umlaute): `Set-Content C:\probe.sql -Encoding UTF8 -Value "SELECT to_tsvector('german','Müller Straße'), 'Äpfel' < 'Birne', array_to_string(ARRAY(SELECT x FROM unnest(ARRAY['Zander','Äpfel','Birne']) x ORDER BY x), ',');"`; `$psql -d projekt_suche -tA -f C:\probe.sql` | drei Werte, durch senkrechte Striche getrennt: `'mull':1 'strass':2`, `t`, `Äpfel,Birne,Zander` (Ä bei A) |
| 13.6 | Trigramme (falls die Vorlage `pg_trgm` schon per Migration anlegt, sonst vorher `$psql -d projekt_suche -c "CREATE EXTENSION pg_trgm"`): `Set-Content C:\probe2.sql -Encoding UTF8 -Value "SELECT show_trgm('Müller');"`; `$psql -d projekt_suche -tA -f C:\probe2.sql` | Trigramme mit `ü` erscheinen als Hex-Werte (z. B. `0x…`), dazu `"  m"`, `"er "`, `ler`, `lle`; **nicht** `"  l"`/`" ll"`/`" m "` (das wäre „m“ + „ller“ getrennt, also `LC_CTYPE 'C'`) |
| 13.7 | `php C:\AK\projekt-suche\bin\console check` | keine Warnung zur Volltextsuche/Locale (sofern die Vorlage die Prüfung schon hat) |
| 13.8 | Bestehende Datenbank (z. B. `projekt` aus Abschnitt 2, angelegt vor 7.5) **aktualisieren** | Schritt Locale ⚠; „Fertig“: „Locale passt nicht fuer die deutsche Suche: Sortierung: Provider 'c' … LC_CTYPE … Bestehende Datenbanken aendert SNAIL nicht - Umzug per Sicherung und Wiederherstellung …“; `$psql -d projekt -tAc "SELECT datlocprovider, datctype FROM pg_database WHERE datname = 'projekt'"` vorher und nachher **gleich** |
| 13.9 | `Remove-Item C:\probe.sql, C:\probe2.sql` | – |

## 14 Seite „Fertig“: Geheimnisse maskiert (SNAIL 7.6)

| # | Schritt | Erwartet |
|---|---|---|
| 14.1 | Neuinstallation Projektvorlage, Mandant `maske` / `Masken-Test` → Seite „Fertig“ | Im Kasten „Zugangsdaten und Ablage“ stehen bei Passwort, DB-Passwort und app.key nur `********   (unten: Anzeigen / Kopieren)`; darunter je eine Zeile „Initialpasswort“, „DB-Passwort“, „app.key“ mit Punkten im Feld und den Knöpfen „Anzeigen“, „Kopieren“ |
| 14.2 | Bildschirmfoto der Seite (Win+Umschalt+S) | auf dem Bild ist **kein** Geheimnis lesbar |
| 14.3 | Im Feld „DB-Passwort“ markieren, Strg+C, in Notepad einfügen | nichts eingefügt (Passwortfeld) |
| 14.4 | „Kopieren“ bei „DB-Passwort“ → in Notepad einfügen; Statuszeile | Wert = `db_passwort` aus `C:\ProgramData\SNAIL\zugangsdaten\projekt-maske.txt`; Statuszeile „DB-Passwort in die Zwischenablage kopiert.“; im Feld weiter Punkte |
| 14.5 | „Anzeigen“ bei „app.key“, dann „Verbergen“ | Wert sichtbar (44 Zeichen, gleich `app_key` der Zugangsdatei), Knopf heißt „Verbergen“; danach wieder Punkte, Knopf „Anzeigen“ |
| 14.6 | Mit dem Initialpasswort über „Kopieren“ in der Anwendung anmelden | Anmeldung klappt, Passwortwechsel erzwungen |
| 14.7 | Zugangsdatei ansehen | unverändert gegenüber 7.5 (Klartext, nur Administratoren/SYSTEM) |
| 14.8 | Update einer Installation (ohne neues Geheimnis, app.key vorhanden) → „Fertig“ | keine Zeilen mit „Anzeigen“/„Kopieren“; Hinweis „Neue Konfigurationsschluessel ergaenzt SNAIL nicht (Ausnahme: app.key, app.key_previous, mail.redirect_to und uploads.audio_max_mb, falls sie fehlen, dazu CONFIG_VERSION eine Stufe hoeher …)“ |
| 14.9 | „Einrichtung wiederholen“ (ohne ZIP) → „Fertig“ | „DB-Passwort: vorhanden, unveraendert (aus der vorhandenen config.php)“, **keine** Zeile „DB-Passwort“ mit „Anzeigen“/„Kopieren“ |
| 14.10 | „Fertig“ nach einer Installation mit vielen Zeilen (z. B. 18.6: Initialpasswort, DB-Passwort, app.key, Programm-Token und Hinweise) | alle Knöpfe vollständig sichtbar, auch „Zur Auswahl“; reicht der Platz nicht, scrollt die Seite (Rollbalken rechts) statt die letzte Reihe abzuschneiden |

## 15 Upload-Grenze für Audio (SNAIL 7.7, Vorlage mit D5 / `CONFIG_VERSION` 6)

Braucht eine projektvorlage mit `uploads.audio_max_mb` in der `config.example.php` (Standard 300). `$limit` meint `$appcmd list config <Site> -section:system.webServer/security/requestFiltering` (Wert `maxAllowedContentLength`).

| # | Schritt | Erwartet |
|---|---|---|
| 15.1 | Neuinstallation (Mandant `audio`), Upload-Grenze 25 → „Prüfen“ | ℹ Upload-Grenze „uploads.max_mb 25 MB, uploads.audio_max_mb 300 MB -> IIS maxAllowedContentLength 325058560 Bytes …“; php.ini-Warnung, falls `upload_max_filesize`/`post_max_size` unter 300 MB |
| 15.2 | „Installieren“; `Select-String C:\AK\projekt-audio\config.php -Pattern "'audio_max_mb'","'CONFIG_VERSION'"`; `$limit` für `projekt-audio` | `'audio_max_mb' => 300`, `'CONFIG_VERSION' => 6`; `maxAllowedContentLength="325058560"`; Protokoll „Upload-Grenze der Website: 325058560 Bytes (310 MB, uploads.max_mb = 25, uploads.audio_max_mb = 300)“; `public\web.config` ohne `requestLimits` |
| 15.3 | Bestehende Installation mit Vorlage `CONFIG_VERSION` 5 (z. B. aus 13) mit der neuen ZIP **aktualisieren** | Schritt „config.php: app.key nachtragen …“ ✓, Protokoll „Ergänzt: uploads.audio_max_mb, CONFIG_VERSION …“ (ohne Werte); Sicherung `config.php.vor-snail-*`; danach `'audio_max_mb' => 300`, `'CONFIG_VERSION' => 6`, `$limit` 325058560 (bzw. ein vorher größerer Wert bleibt) |
| 15.4 | In der `config.php` `'audio_max_mb' => 120` setzen, erneut aktualisieren | Wert bleibt **120**; `$limit` bleibt 325058560 (ein höherer Wert wird nie gesenkt); „Prüfen“ zeigt 120 MB |
| 15.5 | `$appcmd set config projekt-audio -section:system.webServer/security/requestFiltering /requestLimits.maxAllowedContentLength:2000000000 /commit:apphost` → „Einrichtung wiederholen“ | `maxAllowedContentLength="2000000000"` bleibt; Protokoll „… hoeherer Wert der Website bleibt“ |
| 15.6 | Rückfall: Installation mit einer Vorlage **ohne** `uploads.audio_max_mb` wiederholen | „Prüfen“: „… (Vorlage ohne uploads.audio_max_mb)“, Grenze wie bisher `uploads.max_mb + 1 MB`; `config.php` unverändert (Hash) |
| 15.7 | `php C:\AK\projekt-audio\bin\console info` | `"uploads_audio_max_mb": 300` (bzw. 120 nach 15.4) |

## 16 Server-Werte für KI über das DMS (SNAIL 7.8)

FastCGI-Zeitlimits (960 s) und `memory_limit` (512M) setzt **WIPP** global; SNAIL prüft nur. `$fcgi` meint `$appcmd list config -section:system.webServer/fastCgi`.

| # | Schritt | Erwartet |
|---|---|---|
| 16.1 | `$fcgi` | Werte `activityTimeout`/`requestTimeout` der `php-cgi.exe` notieren (mit aktuellem WIPP 960/960; fehlen sie: IIS-Standard 30/90 s) |
| 16.2 | Neuinstallation werner (Katalog „werner“) → „Prüfen“ | ℹ Upload-Grenze „… -> IIS maxAllowedContentLength …“ und „Mindestwert des Katalogs fuer werner: 48 MB (KI-Routen)“; ✓ FastCGI „…php-cgi.exe: activityTimeout 960 s, requestTimeout 960 s (>= 960 s).“ (darunter ⚠ „… mindestens 960 s (setzt WIPP global …)“); ⚠ PHP „memory_limit … mindestens 512M …“, falls die php.ini weniger hat; ⚠ „max_input_time …“, falls nicht -1 |
| 16.3 | „Installieren“ | **kein** Schritt zu FastCGI; `$fcgi` vorher = nachher (SNAIL ändert nichts Globales) |
| 16.4 | Gegenprobe: `$appcmd set config -section:system.webServer/fastCgi "/[fullPath='<php-cgi.exe>'].requestTimeout:600" /commit:apphost` → werner „Einrichtung wiederholen“ → „Prüfen“, danach Wert zurück auf 960 | ⚠ FastCGI „… requestTimeout 600 s - fuer KI ueber das DMS mindestens 960 s …“; der Lauf ändert den Wert nicht |
| 16.5 | `$appcmd list config werner -section:system.webServer/security/requestFiltering` (werner mit `max_mb` 25, ohne Audio-Schlüssel) | `maxAllowedContentLength` = **max(globaler WIPP-Wert, Berechnung)** – SNAIL senkt nie. Berechnung: 60817408 (= 48 MiB + 10 MiB), mit `audio_max_mb` 300: 325058560. Mit WIPP ab 1.11 (global 545259520 = 520 MB) also **545259520** für werner und projekt; ohne globalen WIPP-Wert die Berechnung |
| 16.6 | Neuinstallation eines Programms (z. B. Projektvorlage, Mandant `ki`) → „Prüfen“ | Upload-Grenze ohne Mindestwert wie bisher; ⚠ memory_limit erst unter 256M |
| 16.7 | `tools\windows-pruefung.ps1` von werner | Zeile „FastCGI: activityTimeout 960 s, requestTimeout 960 s …“, keine Warnung zu den Zeitlimits |

## 17 Meldungen von psql lesbar (SNAIL 7.8.1)

| # | Schritt | Erwartet |
|---|---|---|
| 17.1 | Dienst „postgresql-x64-18“ anhalten → SNAIL, Installation wählen → „Prüfen“ (bzw. „Verbindung testen“) | Meldung mit lesbaren Umlauten und Anführungszeichen: „… Verbindung zum Server auf „127.0.0.1“, Port 5432 fehlgeschlagen … Läuft der Server …“ – **keine** „?“ an ihrer Stelle; danach Dienst wieder starten |
| 17.2 | Neuinstallation mit Umlauten im Admin-Namen (wie 2.4) | Name in der Anwendung weiter richtig („Jörg Müller“) – Daten von psql bleiben UTF-8 |

## 18 Anmeldung über das DMS (A5, SNAIL 7.9)

Braucht werner (Katalog „werner“, `anmeldestelle`) und ein zweites Programm aus der Vorlage (z. B. Katalog „Renate“ mit der projektvorlage-ZIP), beide für den Mandanten `a5` / „A5-Test“. `$sj` meint `Get-Content C:\AK\services.json -Raw | ConvertFrom-Json`.

| # | Schritt | Erwartet |
|---|---|---|
| 18.1 | Katalog „Renate“ → neuer Mandant `a5` → „Prüfen“ (werner für `a5` noch **nicht** installiert) | ℹ Anmeldung „Kein DMS fuer den Mandanten 'a5' auf diesem Server - das Programm meldet sich lokal an (auth.mode local). Fuer die Anmeldung ueber das DMS zuerst werner fuer diesen Mandanten installieren.“ → **nicht** installieren, „Zur Auswahl“ |
| 18.2 | Katalog „werner“ → Mandant `a5` → „Prüfen“ → „Installieren“ | ✓ Anmeldung „Anmeldestelle (DMS) fuer den Mandanten 'a5' …“; alle Schritte ✓; Protokoll „Anmeldestelle: Anmeldestelle eingerichtet: 0 aktive(r) Benutzer …“; `Select-String C:\AK\werner-a5\config.php -Pattern "'mode'"` → `'mode' => 'provider'` (bzw. Ordner `werner`, wenn es das erste werner ist) |
| 18.3 | `$sj.services \| ? key -eq werner \| % installations` | Eintrag `a5` mit `url` und `local_url = http://localhost:<Port von werner>/` |
| 18.4 | Katalog „Renate“ → Mandant `a5` (aus der Liste) → „Prüfen“ | ✓ Anmeldung „Anmeldung ueber das DMS werner - A5-Test (…): auth.mode dms, Programm-Token per api:token im Ordner des DMS, Notfallkonto 'notfall'.“; ℹ Notfallkonto „'notfall' statt 'admin'“ |
| 18.5 | „Installieren“ | Schritte ✓ inklusive „Anmeldung ueber das DMS: Programm-Token“ („in diesem Lauf erzeugt“) und `check`; Protokoll „php bin\console api:token renate a5 im Ordner des DMS …“, „Programm-Token fuer renate/a5 im DMS erzeugt (Wert nur in config.php und Zugangsdatei).“ und die check-Zeile „Anmeldung über das DMS (werner): erreichbar, Programm-Token gültig“ |
| 18.6 | Seite „Fertig“ | „Anmeldung : notfall“ mit Initialpasswort; „Prog.-Token: ******** …“ mit „Anzeigen“/„Kopieren“ (Wert = `program_token` in `zugangsdaten\renate-a5.txt` bzw. `renate.txt`, beginnt mit `pt1_`, 47 Zeichen) |
| 18.6a | Protokoll nach 18.5; in werner unter System → Benutzer den Admin öffnen | „php bin\console dms:programmzugriff renate --installation=a5 --admins …“, Zeile „gegeben: <admin>“, „Programmzugriff im DMS: 1 Admin(s) (1 neu, 0 bestand).“; „Fertig“: „Zugriff DMS: Programmzugriff im DMS: 1 Admin(s)“; beim Admin ist der Haken für Renate gesetzt – 18.8 klappt **ohne** Haken von Hand (kein 403) |
| 18.7 | `Select-String C:\ProgramData\SNAIL\snail_*.log -SimpleMatch '<Token>'`; `Select-String C:\AK\renate*\config.php -Pattern "'mode'","'dms_service'","'dms_url'"` | **keine Treffer** im Protokoll; `'mode' => 'dms'`, `'dms_service' => 'werner'`, `'dms_url' => ''` |
| 18.8 | Renate im Browser öffnen → „Anmelden“ | Weiterleitung zu werner, dort mit einem werner-Benutzer anmelden → zurück in Renate, angemeldet (Name wie in werner); `/login/notfall` mit `notfall` + Initialpasswort geht ebenfalls |
| 18.9 | `& $php C:\AK\werner*\bin\console api:tokens` | Zeile für `renate`/`a5` aktiv; Kennung notieren |
| 18.10 | Renate „Einrichtung wiederholen“ | Schritt Programm-Token: „Programm-Token vorhanden und vom DMS angenommen - bleibt unveraendert.“; „Fertig“: „Prog.-Token: vorhanden, vom DMS angenommen (unveraendert)“ **ohne** Anzeigen/Kopieren; `api:tokens` zeigt dieselbe Kennung (kein neues Token); Anmeldung über werner geht weiter |
| 18.10a | In werner beim Admin den Haken für Renate entfernen → Renate „Einrichtung wiederholen“ | Protokoll „Programmzugriff im DMS: unveraendert (Token behalten …)“, **kein** dms:programmzugriff; der Haken bleibt entfernt (Entscheidung des Admins). Danach Haken wieder setzen |
| 18.11 | `& $php C:\AK\werner*\bin\console api:token-revoke renate a5` → Renate „Einrichtung wiederholen“ | Schritt Programm-Token ⚠/✓: „Programm-Token wird vom DMS abgelehnt - wird neu erzeugt.“, danach „… neu erzeugt … Vorheriger Stand: …\Sicherung\config.php.vor-snail-<Zeit>“; `check` ✓ „erreichbar, Programm-Token gültig“; „Fertig“ zeigt das neue Token maskiert; Zugangsdatei hat das neue Token |
| 18.12 | Programm ohne DMS: Katalog „Renate“ → neuer Mandant `ohnedms` → „Installieren“ | ℹ „Kein DMS …“; **kein** Schritt Programm-Token; `'mode' => 'local'` in der config.php; Anmeldung mit `admin` wie bisher |
| 18.13 | werner stoppen (`$appcmd stop site werner-a5`) → Renate „Einrichtung wiederholen“ → werner wieder starten | `check` meldet ⚠ „DMS nicht erreichbar …“ → Hinweis auf „Fertig“, Lauf endet nicht mit Fehler; Token bleibt (kein api:token im Protokoll) |
| 18.14 | In `C:\AK\services.json` beim werner-Eintrag `a5` die `local_url` auf einen falschen Port setzen (z. B. 21199) → Renate „Einrichtung wiederholen“ → danach Wert zurück | Schritt Programm-Token ⚠ „… check es ablehnt: local_url/Adresse des DMS veraltet …“ bzw. bei unerreichbarem Port ⚠ „DMS nicht erreichbar“; **kein** `api:token` im Protokoll, `api:tokens` unverändert |

## 19 Windows-Aufgaben und App-Pool beim Aktualisieren (SNAIL 7.11)

`$task` meint `Get-ScheduledTask -TaskPath '\AK\' | Select TaskName, State`.

| # | Schritt | Erwartet |
|---|---|---|
| 19.1 | Vorher: `$task` | `projekt Aufgabenplanung` (und ggf. weitere `projekt …`) `Ready` |
| 19.2 | A aktualisieren (ZIP wie in 5); währenddessen in zweiter Konsole `$task` und `$appcmd list apppool projekt` | erster Schritt „Windows-Aufgaben anhalten (laufende abwarten)“ ✓, Protokoll „Windows-Aufgabe '\AK\projekt Aufgabenplanung' deaktiviert …“, „Keine Windows-Aufgabe von projekt laeuft mehr (N s gewartet).“; während Code bis migrate: Aufgabe `Disabled`, App-Pool `Stopped`, Website antwortet 503; andere Installationen (`projekt-beispiel …`) bleiben `Ready` |
| 19.3 | nach dem Lauf: `$task`, App-Pool | Schritt „Windows-Aufgaben wieder aktivieren, App-Pool starten“ ✓ direkt nach migrate; Aufgabe `Ready`, App-Pool `Started`, Anwendung erreichbar |
| 19.4 | Lange laufende Aufgabe: `Start-ScheduledTask -TaskPath '\AK\' -TaskName 'projekt Aufgabenplanung'` direkt vor „Aktualisieren“ (bzw. einen langen Auftrag einstellen) | Protokoll „Warte auf laufende Windows-Aufgabe(n): projekt Aufgabenplanung (… s von hoechstens 300 s)“, danach geht es weiter; SNAIL beendet die Aufgabe nicht |
| 19.5 | Abbruch nach Zeitlimit (nur wenn sich eine Aufgabe > 300 s halten lässt) | ✗ „… laufen nach 300 s noch - abgebrochen, bevor etwas geaendert wurde …“; danach Aufgabe wieder `Ready`, App-Pool läuft, Code und Datenbank unverändert |
| 19.6 | Fehler mitten im Lauf (wie 7.5 mit kaputter Migration, hier beim Aktualisieren) | Protokoll „Windows-Aufgabe '\AK\projekt Aufgabenplanung' wieder aktiviert (nach Fehler bzw. Abbruch).“; App-Pool wieder gestartet |
| 19.7 | Aufgabe vorher von Hand deaktivieren → „Einrichtung wiederholen“ | Protokoll „… ist schon deaktiviert - bleibt so …“; danach weiter `Disabled` (bis der Schritt „Windows-Aufgabe anlegen“ sie neu anlegt – das ist das Verhalten von aufgabe_erstellen.ps1) |
| 19.8 | Neuinstallation | **kein** Schritt „Windows-Aufgaben anhalten“ |

## 20 Kaltstart vermeiden (SNAIL 7.12)

`$pool` meint `& $appcmd list apppool projekt /config:*`, `$init` meint `& $appcmd list config projekt -section:system.webServer/applicationInitialization`.

| # | Schritt | Erwartet |
|---|---|---|
| 20.1 | Vorher (WIPP-Stand): `Get-WindowsFeature Web-AppInit` bzw. `Test-Path $env:windir\System32\inetsrv\warmup.dll` | notieren; fehlt es, erwartet 20.3 eine Warnung |
| 20.2 | „Prüfen“ für A | Zeilen „Kaltstart“: App-Pool-Werte (vor dem ersten 7.12-Lauf Warnung „startMode OnDemand, Leerlauf-Ende nach 00:20:00, Recycling nach Laufzeit 1.05:00:00 …“), Application Initialization vorhanden/fehlt, FastCGI `idleTimeout`/`instanceMaxRequests`/`PHP_FCGI_MAX_REQUESTS` (Warnung, solange WIPP sie nicht gesetzt hat); Zeile „OPcache“ (Warnung „… weicht ab, WIPP (ab 1.11.4) erneut laufen lassen“ mit den abweichenden Werten oder „an, 256 MB, 20000 Dateien, ohne file_cache“) |
| 20.3 | A aktualisieren | Schritt „IIS: Kaltstart vermeiden …“ ✓ direkt nach IIS; Protokoll „App-Pool 'projekt': kein Beenden im Leerlauf, startMode AlwaysRunning, Recycling nur noch taeglich um 03:MM.“ und „Website 'projekt': preloadEnabled, Aufwaermen ueber /aufwaermen …“ (Vorlage vor 1.64: `/login`) (ohne Feature: ⚠ mit Hinweis auf WIPP, Lauf geht weiter) |
| 20.4 | `$pool` | `startMode="AlwaysRunning"`, `idleTimeout="00:00:00"`, `periodicRestart time="00:00:00"`, unter `<schedule>` genau **ein** `<add value="03:MM:00" />` |
| 20.5 | `& $appcmd list site projekt /config:*` und `& $appcmd list app "projekt/" /config:*`; `$init` | `preloadEnabled="true"` an Site-Vorgaben und Anwendung; `doAppInitAfterRestart="true"`, genau ein `initializationPage="/aufwaermen"` (bzw. `/login` bei Vorlage vor 1.64); `Invoke-WebRequest http://localhost:<port>/aufwaermen` → 200, JSON `success:true`, kein Cookie; der Eintrag steht in `C:\Windows\System32\inetsrv\config\applicationHost.config` (`<location path="projekt">`), **nicht** in `public\web.config` |
| 20.6 | Noch einmal „Einrichtung wiederholen“, dann 20.4/20.5 | unverändert, keine doppelten Einträge |
| 20.7 | Von Hand `& $appcmd set apppool projekt /+recycling.periodicRestart.schedule.[value='02:00:00']`, wiederholen | 02:00 wieder entfernt, nur 03:MM bleibt |
| 20.7a | Programm mit Vorlage vor 1.64 erst einrichten, dann auf ≥ 1.64 aktualisieren | erst `/login`, nach dem Aktualisieren genau ein `/aufwaermen` |
| 20.7b | (7.12.1, Befund SRV-Test) Vorher: `& $appcmd list config -section:system.applicationHost/applicationPools` notieren; dann A aktualisieren | kein ✗ mehr bei „Kaltstart vermeiden“; Protokoll höchstens ⚠ „Recycling-Zeitpunkt nicht entfernt …“; danach steht am Pool genau `03:MM:00`. Steht unter `applicationPoolDefaults` ein `<schedule>`, Warnung „recycelt zusaetzlich um … geerbt aus applicationPoolDefaults“ – SNAIL ändert die Vorgaben nicht |
| 20.7c | (7.12.2, Befund SRV-Test 18.11.) „Einrichtung wiederholen“ für werner; danach `$init` und „Prüfen“ | kein ✗ bei „Kaltstart vermeiden“; genau ein `initializationPage="/aufwaermen"`; scheitert es, ⚠ mit Meldung von appcmd und Zeile „Von Hand: appcmd set config werner …“ (Befehl ausführen, Ausgabe zurückmelden). „Prüfen“: FastCGI-Zeile mit `PHP_FCGI_MAX_REQUESTS 10000`, kein „(nicht gesetzt)“ mehr, wenn appcmd die Variable zeigt |
| 20.8 | B einrichten bzw. aktualisieren | anderer Zeitpunkt 03:MM als A (je Ordner versetzt) |
| 20.9 | `iisreset`, dann 30 s warten und **ohne** vorherigen Aufruf im Browser die Startseite öffnen; Zeit im Netzwerk-Tab | `w3wp.exe` für den Pool läuft schon vor dem ersten Aufruf (Task-Manager, Benutzer = App-Pool), erste Seite schnell (kein Kaltstart von ~5 s) |
| 20.10 | Leerlauf > 20 min (bzw. über Nacht), dann erste Seite | schnell; `w3wp.exe` mit derselben PID wie vorher (bis zum Recycling um 03:MM) |
| 20.11 | Ereignisanzeige → Windows-Protokolle → System, Quelle WAS, nach 03:MM | ein Recycling-Eintrag „… geplanter Zeitpunkt“ je Pool, nicht mehr alle 29 h |

## 21 Admins aus werner übernehmen (SNAIL 7.12.4)

Braucht werner und ein Programm im Modus dms (wie in 18), beide mit Vorlage **ab v1.87**; im DMS mindestens zwei aktive Admins.

| # | Schritt | Erwartet |
|---|---|---|
| 21.1 | Programm neu einrichten (wie 18.5) | Protokoll nach „dms:programmzugriff …“: „php bin\console dms:admins-uebernehmen (im Programmordner)“, je Admin „[OK] <login> -> admin“, „Admins aus werner: N uebernommen (N neu admin, 0 bestand).“; „Fertig“: „Admins DMS : N uebernommen …“; im Programm unter System → Benutzer haben die Admins des DMS die Rolle admin |
| 21.2 | „Einrichtung wiederholen“ | erneut aufgerufen, jetzt „[INFO] <login> schon admin“, „… (0 neu admin, N bestand)“; kein ⚠ |
| 21.3 | Aktualisieren | **kein** Aufruf von dms:admins-uebernehmen |
| 21.4 | Im Programm ein lokales Konto mit dem Login eines DMS-Admins anlegen, dann „Einrichtung wiederholen“ | ⚠ „Admins aus werner: Konflikt bei <login> – … unter System -> Benutzer klaeren“; Lauf endet normal |
| 21.5 | werner mit Vorlage < v1.87, Programm ≥ v1.87, „Einrichtung wiederholen“ | ⚠ „… werner zuerst aktualisieren, dann bei diesem Programm Einrichtung wiederholen.“ (im Protokoll „[FEHLER] dms_zu_alt: …“) |
| 21.6 | Programm mit Vorlage < v1.87 | ⚠ „… das Programm kennt dms:admins-uebernehmen noch nicht …“; Lauf endet normal |
| 21.7 | werner beenden (App-Pool stoppen), „Einrichtung wiederholen“ beim Programm | ⚠ „… dms_nicht_erreichbar: Das DMS ist nicht erreichbar …“; danach werner wieder starten |
| 21.8 | (Befund SRV-Test 18.11.) werner und Auftragsprogramm „Einrichtung wiederholen“; danach `$init` je Website | `/login` ersetzt durch genau ein `initializationPage="/aufwaermen"`; auf „Prüfen“ „… Aufwaermen … ueber /aufwaermen (aus config\routes.php des Programms …)“ |
| 21.9 | In der `config.php` eines Programms `app.url` ändern, **ohne** „Neu einlesen“ das Programm wählen → „Erneut prüfen“ | Protokoll „app.url von <Ordner> frisch gelesen: '<neu>' …“; Prüfen und Lauf nutzen die neue Adresse (services.json-Zeile) |
| 21.10 | Knopf auf „Prüfen“ | Neuinstallation „Installieren“, vorhandener Ordner „Wiederholen“, ZIP bei vorhandener Installation „Aktualisieren“ |
| 21.11 | (Befund SRV-Test, Umstellung auf https) werner zuerst auf https umstellen und „Einrichtung wiederholen“, solange ein Programm noch eine http-url in der services.json hat | Schritt check ✗ mit „… Anmeldestelle: Programme nur über https. Reihenfolge beim Umstellen auf https: zuerst die Programme <key> (http://…) umstellen …, danach beim DMS Einrichtung wiederholen.“; nach dieser Reihenfolge grün |
| 21.12 | (7.12.5, Vorlage ≥ v1.90) Programm mit `CONFIG_VERSION` 6 aktualisieren | Protokoll „Ergänzt: auth.allow_lan_http, CONFIG_VERSION …“; in der `config.php` im Bereich `auth` `'allow_lan_http' => false,` und `CONFIG_VERSION` 7, Sicherung `config.php.vor-snail-*`; ein von Hand gesetztes `true` bleibt beim nächsten Lauf |
| 21.13 | Testsystem mit `http://10.x…`-Adressen: werner „Einrichtung wiederholen“, solange `allow_lan_http` aus ist | ✗ check mit Reihenfolge-Hinweis und Zusatz „Nur Testsystem im eigenen Netz: alternativ auth.allow_lan_http => true …“ |
| 21.14 | (7.12.6) Programm mit Vorlage ≥ v2.11 einrichten bzw. aktualisieren; danach eines mit älterer Vorlage | „Fertig“, Text unter den Zugangsdaten beginnt mit „Naechster Schritt: … Ersteinrichtung (Adresse: <url>/system/einrichtung) …“, die Adresse öffnet als Admin die Ersteinrichtung; bei der älteren Vorlage **kein** solcher Satz; nach einem fehlgeschlagenen Lauf ebenfalls keiner |
| 21.15 | (7.12.7, Befund SRV-Test 21.11.) Programm im Modus dms: Datenbank löschen (`DROP DATABASE … WITH (FORCE)`), dann „Vorhandenen Programmordner nutzen“ → Prüfen → „Wiederholen“ | Prüfen: „Datenbank … (wird angelegt)“ und ℹ „Administrator: Datenbank wird neu angelegt - SNAIL legt das lokale Konto 'notfall' an (Notfallkonto …)“; Lauf: user:create **notfall** (nicht admin); danach „Admins DMS : N uebernommen“ ohne Konflikt; Anmeldung über werner mit dem werner-Admin klappt |

## 22 Externe Adresse (SNAIL 7.13, Vorlage mit `extern` in `info`)

Erst prüfbar, wenn die Vorlage `extern.host` in `php bin\console info` liefert. `$sj` wie in 18.

| # | Schritt | Erwartet |
|---|---|---|
| 22.1 | Programm ohne `extern` in `info` (älterer Stand) wiederholen | keine Zeile „Externe Adresse“ auf „Prüfen“; `services.json` ohne `extern_url`, IIS unverändert |
| 22.2 | Im Programm System → Einstellungen → „Externe Adresse“: `ext.auftrag.<domain>` eintragen; SNAIL „Erneut prüfen“ | ℹ „Externe Adresse: ext.auftrag.<domain> (services.json extern_url https://ext.auftrag.<domain>/). IIS: keine zweite Bindung noetig (Bindung ohne Hostnamen). …“ |
| 22.3 | „Wiederholen“; danach `$sj` und `& $appcmd list site <Ordner>` | `installations[].extern_url = "https://ext.auftrag.<domain>/"`; Bindungen unverändert (`http/*:<port>:`) |
| 22.4 | Website von Hand zusätzlich an `auftrag.<domain>` binden (`… /+bindings.[protocol='http',bindingInformation='*:<port>:auftrag.<domain>']`), wiederholen | Protokoll „IIS-Bindung http *:<port>:ext.auftrag.<domain> ergaenzt …“; zweiter Lauf: „Bindung vorhanden“ |
| 22.5 | Host im Programm leeren, wiederholen | `extern_url` aus der `services.json` entfernt; die Bindung aus 22.4 **bleibt** |
| 22.6 | Host gleich dem von `app.url` bzw. ungültig (`ext auftrag`) eintragen, wiederholen | ⚠ „… derselbe Host wie app.url …“ bzw. „… kein gueltiger Hostname …“; `services.json`/IIS unverändert |
| 22.7 | (7.13.1, Vorlage ≥ v2.65) Neu einrichten ohne Haken „Verbindungs-Waechter immer an“ | `config.php`: `'guard' => 'auto'`; mit Haken `true` |
| 22.8 | Programm mit `'guard' => false` **ohne** Cloudflare-Eintrag aktualisieren | Protokoll „Ergänzt: cloudflare.guard …“, danach `'auto'`, Sicherung `config.php.vor-snail-*` |
| 22.9 | Programm mit `'guard' => false` **und** `team_domain`/`aud` aktualisieren | `false` bleibt; ⚠ „cloudflare.guard steht auf false (Verbindungs-Waechter aus) …“ auf „Fertig“ |
| 22.10 | (7.13.2) Vorhandenes Programm ohne Cloudflare wählen → „Prüfen“ | Zeile „Cloudflare Access: nicht eingetragen …“; Knopf „Cloudflare nachtragen …“ sichtbar (bei Neuinstallation nicht) |
| 22.11 | Knopf → Team-Name `firma.cloudflareaccess.com`, AUD-Tag aus Access → Applications → Anwendung → Overview → „Eintragen“ | Meldung „Cloudflare Access eingetragen: cloudflare.team_domain, cloudflare.aud … Vorheriger Stand: …\Sicherung\config.php.vor-snail-…“; in der `config.php` `'team_domain' => 'firma'`, AUD gesetzt, `guard` unverändert; „Prüfen“ läuft neu: „eingetragen (Team firma, AUD gesetzt, Verbindungs-Waechter automatisch)“ |
| 22.12 | Knopf erneut | beide Felder grau (gesetzt), „Nichts einzutragen.“; nur ein Feld ausfüllen bzw. AUD mit Leerzeichen → rote Meldung im Dialog, nichts geschrieben |
| 22.13 | Neuinstallation: Feldbeschriftungen | „Team-Name:“/„AUD-Tag:“, Rahmen „Cloudflare Access (optional): Team-Name z. B. firma, AUD aus Access -> Applications“, Tooltips mit der Erklärung |

## 23 Einrichtungsschritte des Programms (SNAIL 7.14, Vorlage ≥ v2.75)

| # | Schritt | Erwartet |
|---|---|---|
| 23.1 | Programm mit Vorlage < v2.75 wiederholen | Schritt „Einrichtungsschritte des Programms“ ✓, Protokoll „… meldet in info keine (aelterer Stand) - nichts zu tun.“; kein Aufruf von `einrichtung` |
| 23.2 | ASK Besucher (bzw. Programm mit einem Schritt) neu einrichten | nach user:create (dms: nach dms:admins-uebernehmen) „php bin\console einrichtung“, Zeilen `[INFO] Schritt …`, `[OK] Einrichtung: 1 erledigt, 0 schon erledigt`; „Fertig“: „Einrichtung: 1 erledigt, 0 schon erledigt“; das Tablet-Konto gibt es |
| 23.3 | „Einrichtung wiederholen“, danach Aktualisieren | jeweils „Einrichtung: 0 erledigt, 1 schon erledigt“ (bzw. „keine …“), kein zweites Konto |
| 23.4 | Fehler erzwingen (z. B. Datenbankrechte), wiederholen | ⚠ „Einrichtungsschritte: … - fehlgeschlagene Schritte laufen beim naechsten Lauf erneut …“, Lauf endet normal; `php bin\console einrichtung --liste` zeigt „fehlgeschlagen (1×)“ |

## 24 Virenscanner-Ausnahmen und db.host (SNAIL 7.15)

| # | Schritt | Erwartet |
|---|---|---|
| 24.1 | Server mit aktivem Defender, Programm neu installieren (Häkchen an) | „Prüfen“: ℹ „Defender aktiv - Ausnahme fehlt noch für: …“; Schritt „Virenscanner: Ausnahmen …“ ✓; „Fertig“: „Virenscanner: Defender - 3 Ausnahmen (3 neu, 0 vorhanden)“; `Get-MpPreference \| Select -Expand ExclusionPath` enthält `C:\AK\<Ordner>`, `…\Temp`, `…\Cache` – **nicht** `…\Data` |
| 24.2 | dasselbe Programm „Einrichtung wiederholen“ | „Fertig“: „(0 neu, 3 vorhanden)“, keine doppelten Einträge |
| 24.3 | Häkchen „Virenscanner-Ausnahmen setzen“ aus, Aktualisieren | Schritt „Virenscanner: nur pruefen …“; „Fertig“ beginnt mit „abgewaehlt (nichts eingetragen)“; Ausnahmen unverändert |
| 24.4 | Ausnahme von Hand entfernen (`Remove-MpPreference -ExclusionPath …\Cache`), „Leistung prüfen …“ | Stand zeigt ⚠ für Cache, „Ausnahmen setzen“ trägt sie ein, „Prüfen“ danach ✓ |
| 24.5 | Ordner `C:\AK\test` anlegen, als Ausnahme eintragen, Ordner löschen, „Leistung prüfen …“ | „Verwaiste entfernen (1)“, nach Rückfrage entfernt |
| 24.6 | Defender per Gruppenrichtlinie verwaltet (lokale Ausnahmen werden nicht übernommen), falls verfügbar | ⚠ „Defender-Ausnahmen nicht gesetzt (… Gruppenrichtlinie …)“ mit den Pfaden; Lauf endet normal |
| 24.7 | VM mit anderem Virenscanner (z. B. Sophos/ESET) bzw. Defender passiv | ⚠ „<Produkt> erkannt - dort Ausnahmen einrichten (nicht den Datenordner): …“; ℹ „… Defender-Ausnahmen werden trotzdem gesetzt“; `Get-MpPreference` zeigt die drei Ordner (nicht Data) |
| 24.7a | Echtzeitschutz von Hand aus (`Set-MpPreference -DisableRealtimeMonitoring $true`), Programm wiederholen, danach wieder an | Ausnahmen gesetzt („Defender aus \| Defender - 3 Ausnahmen …“); nach dem Einschalten wirksam ohne neuen Lauf |
| 24.7b | Server ohne Defender (Feature `Windows-Defender` entfernt) | ℹ „… (Add-MpPreference nicht verfuegbar) - keine Defender-Ausnahmen …“, Lauf endet normal |
| 24.8 | Neuinstallation | `config.php`: `'host' => '127.0.0.1'`; Anwendung erreicht die Datenbank |
| 24.9 | vorhandene Installation mit `'host' => 'localhost'`: „Prüfen“, dann „Leistung prüfen …“ → Häkchen db.host → „Uebernehmen“ → Ja | „Prüfen“ ⚠ „db.host = localhost - 127.0.0.1 empfohlen …“; danach `config.php` mit `127.0.0.1`, Sicherung `config.php.vor-snail-*`, Anwendung läuft |

## 25 Fähigkeiten vom DMS melden (SNAIL 7.16, Vorlage ≥ v3.19.1)

| # | Schritt | Erwartet |
|---|---|---|
| 25.1 | Programm (Vorlage ≥ v3.19.1) ohne `config\projekt\dms_braucht.json` wiederholen | `C:\AK\services.json`: bei der Installation `"dms_braucht": []`; „Fertig“ ohne Zeile „DMS braucht“ |
| 25.2 | `config\projekt\dms_braucht.json` mit `{"format":1,"braucht":[{"faehigkeit":"kontakte_lesen","grund":"Der Mahnlauf liest nachts die Anschriften."}]}` anlegen, wiederholen | services.json mit dem Eintrag; „Fertig“: „DMS braucht: kontakte_lesen   (im DMS freischalten)“; werner zeigt die Fähigkeit beim Programm |
| 25.3 | Programm mit älterer Vorlage (< v3.19.1) aktualisieren | `dms_braucht` bei dieser Installation entfernt; andere Installationen unverändert |

## Ergebnis festhalten

Bei Abweichungen: Nummer, Bildschirmfoto, neuestes `C:\ProgramData\SNAIL\snail_*.log` und – falls vorhanden – den Prüfbericht aus `C:\ProgramData\SNAIL\pruefberichte\` an die Entwicklung (oder Claude) geben.
