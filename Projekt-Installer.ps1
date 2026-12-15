<#
================================================================================
 SNAIL - Simple New-project Automation & Installation Launcher  -  Version 7.16
================================================================================
 Installiert und aktualisiert Anwendungen auf Basis der "projektvorlage"
 (PHP 8.5+, IIS, PostgreSQL 18, config.php) auf einem Windows Server, der vorher
 mit WIPP eingerichtet wurde (IIS, PHP, PostgreSQL, pgAdmin). Der Vertrag
 steht in der projektvorlage: docs/03-installation-betrieb.md.

 KATALOG UND SERVER
   projekte.json (neben dieser Datei bzw. der EXE) ist der KATALOG: welche
   Programme es gibt (dienste). Sie wird mit SNAIL ausgeliefert und bei jedem
   Update mitkopiert. Was auf DIESEM Server installiert ist, liest SNAIL vom
   Server: C:\AK\*\config.php -> php bin\console info (Dienst, Installation,
   URL, Pfade, Datenbank ohne Passwort, Upload-Grenze), der Port aus dem
   IIS-Binding, der Mandanten-Name aus der services.json.

 ABLAUF (alle Schritte wiederholbar)
   Neu installieren (Katalog -> Angaben -> Pruefen):
     Programmcode aus der GitHub-ZIP (Zwischenordner wird erkannt) oder
     vorhandenem Ordner -> Datenordner -> IIS (App-Pool, Website, Binding
     http *:<port>:, anonyme Anfragen als App-Pool-Benutzer, Upload-Grenze)
     -> Rechte (SIDs) -> optional Firewallregel -> PostgreSQL (Rolle +
     Datenbank) -> config.php -> migrate -> user:create -> services.json ->
     Windows-Aufgabe (einmal anstossen) -> check -> tools\windows-pruefung.ps1
   Vorhandene Installation:
     ohne ZIP = Einrichtung wiederholen (alles angleichen, Code bleibt);
     mit ZIP  = Aktualisieren: Windows-Aufgaben deaktivieren (laufende
     abwarten) -> Sicherung (pg_dump + config.php nach <Datenordner>\Sicherung,
     abwaehlbar nur mit Bestaetigung) -> App-Pool anhalten -> robocopy /MIR
     (config.php mit vollem Pfad ausgenommen) -> IIS/Rechte angleichen ->
     app.key nachtragen (nur wenn er fehlt) -> migrate -> Aufgaben aktivieren,
     App-Pool starten -> services.json -> Aufgabe -> check
   app.key (Schluessel fuer Geheimnisse in der Datenbank): bei der
   Neuinstallation erzeugt; bei Wiederholen/Aktualisieren nur ein fehlender
   oder leerer nachgetragen, ein vorhandener NIE geaendert (Update-
   InstalledConfigKeys: php -l, Vergleich aller Werte, Sicherung, atomar).
   Bindings einer vorhandenen Website fasst SNAIL nie an.
   Anmeldung ueber das DMS (A5): das DMS eines Mandanten (Katalog anmeldestelle)
   bekommt auth.mode provider und local_url; ein neues Programm desselben
   Mandanten auth.mode dms und ein Programm-Token (api:token im Ordner des DMS,
   nie im Protokoll); Wiederholen behaelt ein gueltiges Token.

 NAMEN
   Erste Installation eines Dienstes: <Ordner> = <dienst>, jede weitere
   <dienst>-<installation>. IIS-Site, App-Pool und Windows-Aufgabe
   ("\AK\<Ordner> Aufgabenplanung") heissen wie der Ordner, Datenbank/Rolle
   <ordner>/<ordner>_user (- wird zu _).

 SCHNITTSTELLE ZU WIPP (C:\ProgramData\WIPP, Format 1)
   php-pfad.txt               Pfad zu php.exe
   postgres.json              bin, port, version, host, superuser (ohne Passwort)
   postgres-zugangsdaten.txt  Superuser-Passwort; fehlt die Datei, wird das
                              Passwort auf der Seite "Pruefen" eingegeben
 Passwoerter gehen nie ueber die Kommandozeile: psql/pg_dump bekommen sie
 ueber eine temporaere pgpass-Datei (ACL nur Administratoren/SYSTEM), die
 Datenbankrolle nur als SCRAM-Hash.

 ABLAGE (C:\ProgramData\SNAIL, nur Administratoren und SYSTEM)
   snail_JJJJMMTT_HHMMSS.log  Protokoll je Lauf
   zugangsdaten\<Ordner>.txt   DB-Passwort, app.key und Admin-Initialpasswort
   pruefberichte\...           Berichte von tools\windows-pruefung.ps1
 Sicherungen vor einem Update: <Datenordner>\Sicherung\<Zeit>\ (ebenfalls nur
 Administratoren/SYSTEM; robocopy /MIR wuerde sie im Programmordner loeschen),
 dort auch config.php.vor-snail-<Zeit> vor dem Nachtragen von app.key.

 ALS EXE: Build-Projekt-Installer.ps1 (PS2EXE, -noConsole -requireAdmin -STA)

 HINWEISE
   - Diese Datei ist UTF-8 mit BOM gespeichert (CRLF). Kodierung beim
     Bearbeiten beibehalten, sonst gehen die Umlaute kaputt.
   - Laeuft unter Windows PowerShell 5.1 auf Windows Server 2022/2025.
================================================================================
#>

[CmdletBinding()]
param(
    [switch]$NoRelaunch
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.Windows.Forms.Application]::EnableVisualStyles()

# ==============================================================================
#  0) Administratorrechte und STA-Modus sicherstellen
# ==============================================================================

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Läuft das Ganze als PS2EXE-Exe, ist $PSCommandPath leer. Dann ist die
# eigene Exe der Neustart-Kandidat, sonst powershell.exe mit dem Skript.
$script:IsCompiled = [string]::IsNullOrEmpty($PSCommandPath)
$script:SelfPath   = if ($script:IsCompiled) {
    [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
} else {
    $PSCommandPath
}
$script:SelfDir = Split-Path -Parent $script:SelfPath

if (-not $NoRelaunch) {
    $isAdmin = Test-IsAdmin
    $isSta   = [Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA'
    if (-not $isAdmin -or -not $isSta) {
        try {
            if ($script:IsCompiled) {
                if (-not $isSta) {
                    throw 'Die EXE wurde ohne den Schalter -STA erzeugt. Bitte mit Build-Projekt-Installer.ps1 neu erstellen.'
                }
                Start-Process -FilePath $script:SelfPath -ArgumentList '-NoRelaunch' -Verb RunAs
            } else {
                $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$script:SelfPath`"", '-NoRelaunch')
                if ($isAdmin) {
                    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList
                } else {
                    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs
                }
            }
        } catch {
            [System.Windows.Forms.MessageBox]::Show(
                "SNAIL benötigt Administratorrechte und konnte nicht neu gestartet werden.`r`n`r`n" +
                "$($_.Exception.Message)`r`n`r`n" +
                'Bitte per Rechtsklick "Als Administrator ausführen" starten.',
                'SNAIL', 'OK', 'Warning') | Out-Null
        }
        exit
    }
}

# ==============================================================================
#  1) Konstanten und Zustand
# ==============================================================================

$script:AppTitle   = 'SNAIL'
$script:AppVersion = '7.16'
$script:FormatVersion = 1        # Format des Katalogs, der services.json und der WIPP-Dateien

$script:JsonPath   = Join-Path $script:SelfDir 'projekte.json'
$script:JsonDir    = $script:SelfDir
$script:AppCmd     = Join-Path $env:windir 'system32\inetsrv\appcmd.exe'
$script:PowerShell = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'

# Schnittstelle zu WIPP (schreibt WIPP, liest SNAIL)
$script:WippDir      = Join-Path $env:ProgramData 'WIPP'
$script:WippPhpFile  = Join-Path $script:WippDir 'php-pfad.txt'
$script:WippPgJson   = Join-Path $script:WippDir 'postgres.json'
$script:WippPgCred   = Join-Path $script:WippDir 'postgres-zugangsdaten.txt'
$script:WippAvJson   = Join-Path $script:WippDir 'defender-ausnahmen.json'

# Eigene Ablage
$script:SnailDir   = Join-Path $env:ProgramData 'SNAIL'
$script:LogFile    = Join-Path $script:SnailDir ('snail_{0:yyyyMMdd_HHmmss}.log' -f (Get-Date))
$script:CredDir    = Join-Path $script:SnailDir 'zugangsdaten'
$script:ReportDir  = Join-Path $script:SnailDir 'pruefberichte'
$script:StagingDir = Join-Path $env:TEMP 'SNAIL'

# Bekannte SIDs - damit es auf jeder Sprachversion von Windows passt
$script:SidAdmins = 'S-1-5-32-544'
$script:SidSystem = 'S-1-5-18'
$script:SidUsers  = 'S-1-5-32-545'

# Firewallregel "im Netzwerk erreichbar": wie WIPP "Lokales Netzwerk"
$script:FwProfiles = @('Domain', 'Private')
$script:FwRemote   = @('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', 'fc00::/7', 'fe80::/10')

# Einstellungen (aus projekte.json -> einstellungen)
$script:Settings = [pscustomobject]@{
    ProgRoot  = (Join-Path $env:SystemDrive 'AK')
    DataRoot  = 'D:\AK'
    Zeitzone  = 'Europe/Berlin'
    PhpExe    = ''
    PsqlBin   = ''
    PgPort    = 0
    PortStart = 21100
}

$script:Services      = @{}     # Katalog: dienste, Schluessel = key
$script:ServiceList   = @()     # Katalog in Dateireihenfolge
$script:Instances     = @()     # auf dem Server gefundene Installationen
$script:JsonErrors    = @()     # Meldungen beim Lesen des Katalogs
$script:Target        = $null   # gewaehlte Installation (vorhanden) bzw. Eingaben (neu)
$script:NewService    = $null   # gewaehlter Katalog-Dienst fuer eine Neuinstallation
$script:Plan          = $null   # Ergebnis der Pruefung
$script:CheckOk       = $false
$script:Busy          = $false
$script:AbortRequested = $false
$script:CloseAfterAbort = $false
$script:SuspendedTasks = @()
$script:Result        = @{}
$script:AppIcon       = $null
$script:CurrentPage   = 'select'
$script:Staging       = $null   # entpackte ZIP (Schluessel: Pfad + Zeitstempel)
$script:PathOverride  = $null   # einzeln angepasste Datenpfade (Dialog "Details")

# ==============================================================================
#  2) Protokoll und kleine Helfer
# ==============================================================================

function Invoke-UiPump { [System.Windows.Forms.Application]::DoEvents() }

function Write-Log {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('Info', 'Ok', 'Warn', 'Error', 'Step')][string]$Level = 'Info'
    )
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $line  = '[{0}] {1}' -f $stamp, $Message
    try {
        if (-not (Test-Path -LiteralPath $script:SnailDir)) { Initialize-SnailDir }
        Add-Content -LiteralPath $script:LogFile -Value ('{0} {1}' -f $Level.PadRight(5), $line) -Encoding UTF8
    } catch { }

    if ($script:LogBox) {
        $color = switch ($Level) {
            'Ok'    { [System.Drawing.Color]::FromArgb(126, 211, 133) }
            'Warn'  { [System.Drawing.Color]::FromArgb(240, 180,  90) }
            'Error' { [System.Drawing.Color]::FromArgb(240, 120, 110) }
            'Step'  { [System.Drawing.Color]::FromArgb(120, 190, 240) }
            default { [System.Drawing.Color]::FromArgb(210, 210, 210) }
        }
        $prefix = switch ($Level) {
            'Ok'    { '  OK   ' }
            'Warn'  { '  !    ' }
            'Error' { '  X    ' }
            'Step'  { '  >    ' }
            default { '       ' }
        }
        $script:LogBox.SelectionStart  = $script:LogBox.TextLength
        $script:LogBox.SelectionLength = 0
        $script:LogBox.SelectionColor  = $color
        $script:LogBox.AppendText(($prefix + $line + [Environment]::NewLine))
        $script:LogBox.ScrollToCaret()
    }
    Invoke-UiPump
}

function Set-Status {
    param([string]$Text)
    if ($script:StatusLabel) { $script:StatusLabel.Text = $Text }
    Invoke-UiPump
}

function Set-Busy {
    param([bool]$On)
    $script:Busy = $On
    foreach ($b in @($script:BtnBack, $script:BtnNext, $script:BtnReload, $script:BtnOpenJson, $script:BtnRecheck, $script:BtnTestDb)) {
        if ($b) { $b.Enabled = -not $On }
    }
    if ($script:Form) {
        $script:Form.Cursor = if ($On) { [System.Windows.Forms.Cursors]::AppStarting }
                              else      { [System.Windows.Forms.Cursors]::Default }
    }
    Invoke-UiPump
}

<#
 Ein Argument fuer die Windows-Kommandozeile maskieren (Regeln von
 CommandLineToArgvW/MSVCRT): in Anfuehrungszeichen, wenn Leerzeichen oder "
 vorkommen; Backslashes vor einem " bzw. am Ende verdoppeln. Ohne das wuerde
 ein Pfad wie "D:\" das schliessende Anfuehrungszeichen verschlucken.
#>
function ConvertTo-CmdArg {
    param([AllowEmptyString()][AllowNull()][string]$Value)
    if ($null -eq $Value) { $Value = '' }
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq [char]'\') { $bs++; continue }
        if ($ch -eq [char]'"') {
            [void]$sb.Append([char]'\', (2 * $bs + 1))
            [void]$sb.Append([char]'"')
            $bs = 0
            continue
        }
        if ($bs -gt 0) { [void]$sb.Append([char]'\', $bs); $bs = 0 }
        [void]$sb.Append($ch)
    }
    if ($bs -gt 0) { [void]$sb.Append([char]'\', (2 * $bs)) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function ConvertTo-CmdArgs {
    param([string[]]$Values)
    return @($Values | ForEach-Object { ConvertTo-CmdArg $_ })
}

<#
 Startet ein Konsolenprogramm ohne sichtbares Fenster und liefert Ausgabe und
 Exitcode. In einer -noConsole-Exe würde bei "& exe" sonst jedes Mal kurz ein
 schwarzes Fenster aufblitzen.
   -ArgumentList  bereits maskierte Argumente (ConvertTo-CmdArgs), werden nur
                  mit Leerzeichen verbunden
   -StdIn         geht als UTF-8 ohne BOM an die Standardeingabe (psql). Die
                  Standardeingabe wird immer umgeleitet und geschlossen - so
                  wartet kein Programm auf eine Eingabe, die nie kommt
   -Environment   Umgebungsvariablen nur fuer diesen Kindprozess (PGPASSFILE);
                  $null entfernt eine geerbte Variable
   -Utf8Output    Ausgabe als UTF-8 lesen (php.exe)
   -MixedOutput   zeilenweise UTF-8 oder ANSI-Codepage (psql, pg_dump)
#>
<#
 Ausgabe von psql/pg_dump: Zeilen vom Server (Daten, Meldungen mit
 PGCLIENTENCODING=UTF8) kommen als UTF-8, Meldungen von libpq selbst
 (z. B. "Verbindung zum Server ... fehlgeschlagen") unter Windows in der
 ANSI-Codepage (deutsch 1252) - als UTF-8 gelesen wurden daraus "?".
 $Text: mit Latin-1 gelesene Bytes. Je Zeile: gueltiges UTF-8 -> UTF-8,
 sonst ANSI-Codepage des Systems (Rueckfall Latin-1).
#>
function ConvertFrom-MixedOutput {
    param([AllowEmptyString()][string]$Text, $Fallback = $null)
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $latin1 = [System.Text.Encoding]::GetEncoding(28591)
    $strict = New-Object System.Text.UTF8Encoding($false, $true)
    if ($null -eq $Fallback) {
        try { $Fallback = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage) } catch { $Fallback = $latin1 }
    }
    $parts = $Text -split "`n"
    $outParts = New-Object System.Collections.Generic.List[string]
    foreach ($p in $parts) {
        $bytes = $latin1.GetBytes($p)
        $line = $null
        try { $line = $strict.GetString($bytes) } catch { $line = $Fallback.GetString($bytes) }
        $outParts.Add($line)
    }
    return ($outParts -join "`n")
}

function Invoke-ExeCapture {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$StdIn = '',
        [string]$WorkingDirectory = '',
        [hashtable]$Environment = @{},
        [switch]$Utf8Output,
        [switch]$MixedOutput,
        [int]$TimeoutSec = 600
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = $FilePath
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.RedirectStandardInput  = $true
    if ($ArgumentList.Count -gt 0) { $psi.Arguments = ($ArgumentList -join ' ') }
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    foreach ($k in $Environment.Keys) {
        if ($null -eq $Environment[$k]) { [void]$psi.EnvironmentVariables.Remove([string]$k) }
        else { $psi.EnvironmentVariables[[string]$k] = [string]$Environment[$k] }
    }
    if ($Utf8Output) {
        $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $psi.StandardErrorEncoding  = New-Object System.Text.UTF8Encoding($false)
    }
    if ($MixedOutput) {
        # Bytes unveraendert lesen (Latin-1 bildet jedes Byte auf ein Zeichen ab),
        # danach zeilenweise UTF-8 oder ANSI (ConvertFrom-MixedOutput)
        $psi.StandardOutputEncoding = [System.Text.Encoding]::GetEncoding(28591)
        $psi.StandardErrorEncoding  = [System.Text.Encoding]::GetEncoding(28591)
    }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        [void]$proc.Start()
        # Asynchron lesen, sonst blockieren sich volle Puffer gegenseitig
        $errTask = $proc.StandardError.ReadToEndAsync()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        # UTF-8 ohne BOM direkt in den BaseStream: der StreamWriter kodiert
        # unter Windows PowerShell (.NET Framework) in der ANSI-Codepage,
        # StandardInputEncoding gibt es dort nicht. Beendet sich das Programm
        # vorher (psql bei falschem Passwort), ist die Leitung schon zu - das
        # Ergebnis steht dann im Exitcode.
        try {
            $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($StdIn)
            $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
            $proc.StandardInput.BaseStream.Flush()
            $proc.StandardInput.Close()
        } catch [System.IO.IOException] {
            Write-Verbose "Standardeingabe geschlossen: $($_.Exception.Message)"
        }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $proc.HasExited) {
            Start-Sleep -Milliseconds 100
            Invoke-UiPump
            if ($sw.Elapsed.TotalSeconds -gt $TimeoutSec) {
                try { $proc.Kill() } catch { }
                throw "$([System.IO.Path]::GetFileName($FilePath)) antwortet nicht (Zeitüberschreitung nach $TimeoutSec s)."
            }
        }
        $proc.WaitForExit()
        $out = [string]$outTask.Result
        $err = [string]$errTask.Result
        if ($MixedOutput) { $out = ConvertFrom-MixedOutput $out; $err = ConvertFrom-MixedOutput $err }
        [pscustomobject]@{
            ExitCode = [int]$proc.ExitCode
            Output   = $out
            Error    = $err
            Lines    = @((($out + "`n" + $err) -split "`r?`n") | Where-Object { $_.Trim() -ne '' })
        }
    } finally {
        $proc.Dispose()
    }
}

# appcmd: wie in v5 - nur Argumente mit Leerzeichen in Anfuehrungszeichen.
# Werte wie /userName:"" muessen unveraendert ankommen.
function Invoke-AppCmd {
    param([Parameter(Mandatory)][string[]]$Arguments)
    $quoted = foreach ($a in $Arguments) {
        if ($a -match '\s' -and $a -notmatch '^".*"$') { '"' + $a + '"' } else { $a }
    }
    $r = Invoke-ExeCapture -FilePath $script:AppCmd -ArgumentList @($quoted) -TimeoutSec 120
    return [pscustomobject]@{ ExitCode = $r.ExitCode; Output = ($r.Lines -join ' '); Lines = $r.Lines }
}

function Open-InBrowser {
    param([Parameter(Mandatory)][string]$Url)
    try {
        Start-Process $Url -ErrorAction Stop
        Write-Log "Browser geöffnet: $Url" 'Ok'
    } catch {
        Write-Log 'Kein Standardbrowser registriert - versuche Edge.' 'Warn'
        try { Start-Process 'msedge.exe' -ArgumentList $Url -ErrorAction Stop }
        catch { Write-Log "Adresse konnte nicht geöffnet werden: $Url" 'Error' }
    }
}

function Open-InNotepad {
    param([Parameter(Mandatory)][string]$Path)
    if (Test-Path -LiteralPath $Path) {
        Start-Process notepad.exe -ArgumentList "`"$Path`""
    } else {
        Show-Warn "Datei nicht gefunden:`r`n$Path"
    }
}

function Show-Info  { param([string]$Text, [string]$Title = 'Hinweis')
    [System.Windows.Forms.MessageBox]::Show($script:Form, $Text, $Title, 'OK', 'Information') | Out-Null }
function Show-Warn  { param([string]$Text, [string]$Title = 'Achtung')
    [System.Windows.Forms.MessageBox]::Show($script:Form, $Text, $Title, 'OK', 'Warning') | Out-Null }
function Show-Confirm { param([string]$Text, [string]$Title = 'Bestätigen')
    ([System.Windows.Forms.MessageBox]::Show($script:Form, $Text, $Title, 'YesNo', 'Question') -eq 'Yes') }

# Zufallspasswort aus Buchstaben und Ziffern (ohne Verwechsler), erstes Zeichen
# immer Buchstabe/Ziffer. Der Wert landet in config.php und als SCRAM-Hash in
# PostgreSQL - Sonderzeichen braeuchten dort nichts, machen aber das Abtippen
# schwer. 24 Stellen aus 57 Zeichen (~140 Bit).
function New-RandomPassword {
    param([int]$Length = 24)
    $alphabet = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
    $limit = 256 - (256 % $alphabet.Length)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $chars = New-Object System.Collections.Generic.List[char]
        $b = New-Object byte[] 1
        while ($chars.Count -lt $Length) {
            $rng.GetBytes($b)
            if ($b[0] -lt $limit) { $chars.Add($alphabet[$b[0] % $alphabet.Length]) }
        }
        return (-join $chars)
    } finally {
        $rng.Dispose()
    }
}

# Schluessel fuer app.key (Geheimnisse in der Datenbank, SecretBox der Vorlage):
# Base64 (Standard-Alphabet mit =) von 32 Zufallsbytes = 44 Zeichen. Der Wert
# kommt nie ins Protokoll und nie auf eine Kommandozeile.
function New-AppKey {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes)
}

# Gueltiger app.key? Wie SecretBox::parseKey der Vorlage: 44 Zeichen Base64, 32 Byte.
function Test-AppKey {
    param([AllowNull()][AllowEmptyString()][string]$Key)
    $k = ([string]$Key).Trim()
    if ($k -cnotmatch '^[A-Za-z0-9+/]{43}=$') { return $false }
    try { return ([Convert]::FromBase64String($k).Length -eq 32) } catch { return $false }
}

# ==============================================================================
#  3) Rechte auf Dateien mit Geheimnissen, eigene Ablage
# ==============================================================================

# Zugriff auf eine Datei oder einen Ordner auf Administratoren und SYSTEM
# beschraenken - fuer alles, was Passwoerter im Klartext enthaelt.
function Protect-AdminOnly {
    param([Parameter(Mandatory)][string]$Path)
    $isDir = (Get-Item -LiteralPath $Path -Force) -is [System.IO.DirectoryInfo]
    $acl = if ($isDir) { New-Object System.Security.AccessControl.DirectorySecurity }
           else        { New-Object System.Security.AccessControl.FileSecurity }
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sid in @($script:SidAdmins, $script:SidSystem)) {
        $id = New-Object System.Security.Principal.SecurityIdentifier($sid)
        if ($isDir) {
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
                $id, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
        } else {
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($id, 'FullControl', 'Allow')))
        }
    }
    $acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier($script:SidAdmins)))
    Set-Acl -LiteralPath $Path -AclObject $acl
}

<#
 Schreibt eine Datei mit Geheimnis. Reihenfolge ist Absicht (wie in WIPP):
 erst leere Datei, dann Rechte auf Administratoren/SYSTEM, erst danach der
 Inhalt - so liegt das Passwort nie in einer Datei mit geerbten Rechten.
#>
function Write-SecretFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Text)
    [System.IO.File]::WriteAllText($Path, '', (New-Object System.Text.UTF8Encoding($false)))
    Protect-AdminOnly -Path $Path
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

# C:\ProgramData\SNAIL: Protokolle, Zugangsdaten, Sicherungen - nur fuer
# Administratoren und SYSTEM (ohne das erbt der Ordner "Benutzer: Lesen").
function Initialize-SnailDir {
    if (-not (Test-Path -LiteralPath $script:SnailDir)) {
        New-Item -ItemType Directory -Path $script:SnailDir -Force | Out-Null
    }
    try {
        if (-not (Get-Acl -LiteralPath $script:SnailDir).AreAccessRulesProtected) { Protect-AdminOnly -Path $script:SnailDir }
    } catch { }
}

# ==============================================================================
#  4) Katalog (projekte.json) lesen und prüfen
# ==============================================================================

$script:JsonTemplate = @'
{
  "_doku": "Katalog fuer SNAIL 7 (projektvorlage: PHP, IIS, PostgreSQL, config.php). Liegt neben der EXE, wird mit SNAIL ausgeliefert und bei jedem Update mitkopiert. Er nennt nur die Programme ('dienste'); was auf dem Server installiert ist, liest SNAIL aus C:\\AK\\*\\config.php. Mandant, Port, Adresse usw. werden bei der Neuinstallation eingegeben.",
  "format": 1,

  "einstellungen": {
    "_doku": "programmOrdner: Programme (C:\\AK\\<Ordner>), dort liegen auch services.json und logos. datenOrdner: Vorschlag fuer Data/Cache/Logs/Temp (D:\\AK\\<Ordner>; fehlt das Laufwerk: C:\\AKDaten\\<Ordner>). portStart: ab hier schlaegt SNAIL den naechsten freien Port vor. phpExe/psqlBin/postgresPort nur setzen, um die WIPP-Dateien in C:\\ProgramData\\WIPP zu uebersteuern (leer/0 = automatisch).",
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
      "_doku": "key = app.service (a-z, 0-9, _ und -, max. 64 Zeichen). icon: Lucide-Name aus dem Designsystem (Standard box). tone: info, success, warning, danger, primary, purple, amber, muted, neutral. logo: Bilddatei relativ zur projekte.json, z. B. logos/olaf.svg (svg, png, webp, jpg; max. 1 MB); SNAIL kopiert es nach C:\\AK\\logos\\<key>.<ext>. zip: vorgeschlagene ZIP-Datei (relativ zur projekte.json). uploadsMaxMb: Vorschlag fuer uploads.max_mb. phpModule: zusaetzliche PHP-Module. braucht: z. B. [\"python\"].",
      "key": "projekt",
      "name": "Projektvorlage",
      "icon": "box",
      "tone": "info",
      "logo": "",
      "description": "Testinstallation der Vorlage",
      "zip": "projektvorlage-main.zip",
      "uploadsMaxMb": 25,
      "phpModule": [],
      "braucht": []
    }
  ]
}
'@

# Schluessel fuer services.json, app.service, app.installation und Ordner -
# dieselbe Regel wie ServiceDirectory der Vorlage
function Test-ServiceKey {
    param([string]$Key)
    return ($null -ne $Key -and $Key -cmatch '^[a-z0-9][a-z0-9_-]{0,63}$')
}

# Bezeichner fuer Rolle und Datenbank: so, dass er in PostgreSQL ohne
# Anfuehrungszeichen funktioniert (Kleinbuchstaben, Ziffern, _; max. 63 Byte)
function Test-PgIdentifier {
    param([string]$Name, [string]$What = 'Name')
    if ([string]::IsNullOrWhiteSpace($Name)) { return "$What darf nicht leer sein." }
    if ($Name -cnotmatch '^[a-z_][a-z0-9_]{0,62}$') { return "$What '$Name': erlaubt sind Kleinbuchstaben, Ziffern und _, beginnend mit Buchstabe oder _, höchstens 63 Zeichen." }
    if ($Name -like 'pg_*') { return "$What '$Name': Namen mit pg_ sind für PostgreSQL reserviert." }
    if (@('postgres', 'template0', 'template1', 'public') -contains $Name) { return "$What '$Name' ist reserviert." }
    return $null
}

# Standardnamen aus dem Ordnernamen: "projekt-beispiel" -> projekt_beispiel / projekt_beispiel_user
function Get-DefaultDbNames {
    param([Parameter(Mandatory)][string]$Ordner)
    $base = $Ordner.ToLowerInvariant() -replace '[^a-z0-9_]', '_'
    if ($base -notmatch '^[a-z_]') { $base = 'db_' + $base }
    if ($base.Length -gt 58) { $base = $base.Substring(0, 58) }
    return [pscustomobject]@{ Name = $base; User = ($base + '_user') }
}

<#
 Logo eines Dienstes: Dateipfad (relativ zur projekte.json) oder Base64
 (auch als data:-URL). Liefert Bytes und Endung oder eine Fehlermeldung.
 Die Endung kommt aus dem Inhalt, nicht aus dem Dateinamen.
#>
function Get-LogoData {
    param([string]$Value, [string]$BaseDir)
    $res = [pscustomobject]@{ Bytes = $null; Ext = ''; Error = ''; Source = '' }
    if ([string]::IsNullOrWhiteSpace($Value)) { return $res }
    $v = $Value.Trim()
    try {
        if ($v -match '^data:[a-z/+.-]+;base64,(.*)$') {
            $res.Bytes = [Convert]::FromBase64String(($Matches[1] -replace '\s', ''))
            $res.Source = 'Base64'
        } else {
            $file = if ([System.IO.Path]::IsPathRooted($v)) { $v } else { Join-Path $BaseDir $v }
            if ($v.Length -lt 260 -and (Test-Path -LiteralPath $file -PathType Leaf)) {
                $res.Bytes = [System.IO.File]::ReadAllBytes($file)
                $res.Source = $file
            } elseif ($v.Length -ge 64 -and $v -match '^[A-Za-z0-9+/=\s]+$') {
                $res.Bytes = [Convert]::FromBase64String(($v -replace '\s', ''))
                $res.Source = 'Base64'
            } else {
                $res.Error = "Logo-Datei nicht gefunden: $file"
                return $res
            }
        }
    } catch {
        $res.Error = "Logo nicht lesbar: $($_.Exception.Message)"
        $res.Bytes = $null
        return $res
    }
    $b = $res.Bytes
    if ($b.Length -ge 8 -and $b[0] -eq 0x89 -and $b[1] -eq 0x50 -and $b[2] -eq 0x4E -and $b[3] -eq 0x47) { $res.Ext = 'png' }
    elseif ($b.Length -ge 3 -and $b[0] -eq 0xFF -and $b[1] -eq 0xD8 -and $b[2] -eq 0xFF) { $res.Ext = 'jpg' }
    elseif ($b.Length -ge 12 -and [System.Text.Encoding]::ASCII.GetString($b, 0, 4) -eq 'RIFF' -and
            [System.Text.Encoding]::ASCII.GetString($b, 8, 4) -eq 'WEBP') { $res.Ext = 'webp' }
    else {
        $head = [System.Text.Encoding]::UTF8.GetString($b, 0, [math]::Min($b.Length, 2048))
        if ($head -match '<svg[\s>]') { $res.Ext = 'svg' }
    }
    if ($res.Ext -eq '') { $res.Error = 'Logo: unbekanntes Bildformat (erlaubt: svg, png, webp, jpg).'; $res.Bytes = $null }
    elseif ($b.Length -gt 1048576) { $res.Error = ('Logo: {0:N0} KB - höchstens 1 MB erlaubt.' -f ($b.Length / 1KB)); $res.Bytes = $null }
    return $res
}

# Absoluter Windows-Pfad (C:\... oder \\server\freigabe\...)
function Test-AbsolutePath {
    param([string]$Path)
    return ($Path -match '^[A-Za-z]:\\' -or $Path -match '^\\\\[^\\]+\\[^\\]+')
}

function Get-JsonString {
    param($Value, [string]$Default = '')
    if ($null -eq $Value) { return $Default }
    $s = ([string]$Value).Trim()
    if ($s -eq '') { return $Default }
    return $s
}

$script:KnownNeeds = @('python')

<#
 Prueft den gelesenen Katalog und liefert Einstellungen und Dienste. Fehler
 werden gesammelt, damit die Startseite alle Probleme auf einmal zeigt; ein
 fehlerhafter Dienst wird ausgelassen.
#>
function ConvertFrom-ProjectJson {
    param([Parameter(Mandatory)]$Json, [Parameter(Mandatory)][string]$BaseDir)
    $errors = New-Object System.Collections.Generic.List[string]
    $settings = [pscustomobject]@{
        ProgRoot = $script:Settings.ProgRoot; DataRoot = $script:Settings.DataRoot; Zeitzone = 'Europe/Berlin'
        PhpExe = ''; PsqlBin = ''; PgPort = 0; PortStart = 21100
    }
    $result = [pscustomobject]@{ Settings = $settings; Services = @{}; ServiceList = @(); Errors = $errors }

    if ($null -ne $Json.projekte -and $null -eq $Json.dienste) {
        $errors.Add('Diese projekte.json hat das alte Format (Projektliste mit MySQL und .env). SNAIL 7 braucht den Katalog im Format 1 ("Vorlage anlegen").')
        return $result
    }
    if ([string]$Json.format -ne [string]$script:FormatVersion) {
        $errors.Add("projekte.json: ""format"": $($script:FormatVersion) fehlt oder ist unbekannt ('$($Json.format)').")
        return $result
    }
    if ($null -ne $Json.installationen) {
        $errors.Add('projekte.json: "installationen" wird nicht mehr gelesen - Installationen erkennt SNAIL am Server, Mandant und Port werden bei der Neuinstallation eingegeben.')
    }

    $e = $Json.einstellungen
    if ($e) {
        $settings.ProgRoot = (Get-JsonString $e.programmOrdner $settings.ProgRoot).TrimEnd('\')
        $settings.DataRoot = (Get-JsonString $e.datenOrdner $settings.DataRoot).TrimEnd('\')
        $settings.Zeitzone = Get-JsonString $e.zeitzone $settings.Zeitzone
        $settings.PhpExe   = Get-JsonString $e.phpExe
        $settings.PsqlBin  = Get-JsonString $e.psqlBin
        try { $settings.PgPort = [int]$e.postgresPort } catch { $errors.Add('einstellungen.postgresPort ist keine Zahl.') }
        if ($null -ne $e.portStart -and [string]$e.portStart -ne '') {
            $ps = 0
            try { $ps = [int]$e.portStart } catch { }
            if ($ps -ge 1024 -and $ps -le 65535) { $settings.PortStart = $ps }
            else { $errors.Add('einstellungen.portStart muss zwischen 1024 und 65535 liegen - es gilt 21100.') }
        }
    }
    foreach ($pfad in @($settings.ProgRoot, $settings.DataRoot)) {
        if (-not (Test-AbsolutePath $pfad)) { $errors.Add("einstellungen: '$pfad' ist kein absoluter Pfad.") }
    }

    $services = @{}
    $list = New-Object System.Collections.Generic.List[object]
    $i = 0
    foreach ($d in @($Json.dienste)) {
        $i++
        if ($null -eq $d) { continue }
        $key = Get-JsonString $d.key
        $where = "dienste[$i]" + $(if ($key) { " ('$key')" } else { '' })
        if (-not (Test-ServiceKey $key)) { $errors.Add("${where}: 'key' fehlt oder ist ungültig (a-z, 0-9, _ und -, erstes Zeichen Buchstabe oder Ziffer, max. 64)."); continue }
        if ($services.ContainsKey($key)) { $errors.Add("${where}: Der Dienst '$key' kommt doppelt vor."); continue }
        $name = Get-JsonString $d.name
        if ($name -eq '') { $errors.Add("${where}: 'name' fehlt."); continue }
        $tone = Get-JsonString $d.tone
        if ($tone -ne '' -and @('info', 'success', 'warning', 'danger', 'primary', 'purple', 'amber', 'muted', 'neutral') -cnotcontains $tone) {
            $errors.Add("${where}: tone '$tone' ist ungültig - wird weggelassen.")
            $tone = ''
        }
        $logo = Get-LogoData -Value ([string]$d.logo) -BaseDir $BaseDir
        if ($logo.Error) { $errors.Add("${where}: $($logo.Error) - der App-Switcher zeigt dann das Icon.") }
        $zip = Get-JsonString $d.zip
        if ($zip -and -not [System.IO.Path]::IsPathRooted($zip)) { $zip = Join-Path $BaseDir $zip }
        $upload = 25
        if ($null -ne $d.uploadsMaxMb -and [string]$d.uploadsMaxMb -ne '') {
            try { $upload = [int]$d.uploadsMaxMb } catch { $upload = -1 }
            if ($upload -lt 1 -or $upload -gt 4000) { $errors.Add("${where}: uploadsMaxMb muss zwischen 1 und 4000 liegen - es gilt 25."); $upload = 25 }
        }
        # Server-Mindestwerte (KI ueber das DMS): anfrageMinMb = kleinste Upload-Grenze
        # der Website (werner 48), memoryMinMb = memory_limit, unter dem "Pruefen" warnt
        $reqMin = 0; $memMin = $script:MemoryMinMbDefault
        foreach ($f in @(@{ N = 'anfrageMinMb'; Max = 4000 }, @{ N = 'memoryMinMb'; Max = 65536 })) {
            $raw = $d.($f.N)
            if ($null -eq $raw -or [string]$raw -eq '') { continue }
            $n = 0
            if (-not [int]::TryParse([string]$raw, [ref]$n) -or $n -lt 0 -or $n -gt $f.Max) { $errors.Add(("{0}: {1} muss zwischen 0 und {2} liegen - wird ignoriert." -f $where, $f.N, $f.Max)); continue }
            if ($f.N -eq 'anfrageMinMb') { $reqMin = $n } else { $memMin = $n }
        }
        $mods = @($d.phpModule | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
        $needs = @($d.braucht | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
        foreach ($n in $needs) { if ($script:KnownNeeds -notcontains $n) { $errors.Add("${where}: braucht '$n' ist unbekannt (bekannt: $($script:KnownNeeds -join ', ')) - wird nicht geprüft.") } }
        $svc = [pscustomobject]@{
            Key = $key; Name = $name; Icon = (Get-JsonString $d.icon); Tone = $tone; Description = (Get-JsonString $d.description)
            Logo = $logo; Zip = $zip; UploadsMaxMb = $upload; PhpModules = $mods; Needs = $needs; InCatalog = $true
            RequestMinMb = $reqMin; MemoryMinMb = $memMin; IsDms = ($d.anmeldestelle -eq $true)
        }
        $services[$key] = $svc
        $list.Add($svc)
    }
    if ($list.Count -eq 0 -and $errors.Count -eq 0) { $errors.Add('Der Katalog enthält keine Dienste ("dienste" fehlt oder ist leer).') }
    $result.Services = $services
    $result.ServiceList = $list.ToArray()
    return $result
}

# Ersatz fuer einen Dienst, der installiert ist, aber nicht (mehr) im Katalog
# steht: Name aus services.json bzw. app.name, keine Logo-/Icon-Vorgaben.
function New-PseudoService {
    param([Parameter(Mandatory)][string]$Key, [string]$Name = '')
    return [pscustomobject]@{
        Key = $Key; Name = $(if ($Name) { $Name } else { $Key }); Icon = ''; Tone = ''; Description = ''
        Logo = [pscustomobject]@{ Bytes = $null; Ext = ''; Error = ''; Source = '' }; Zip = ''; UploadsMaxMb = 25
        PhpModules = @(); Needs = @(); InCatalog = $false; RequestMinMb = 0; MemoryMinMb = $script:MemoryMinMbDefault; IsDms = $false
    }
}

function Read-ProjectJson {
    $script:Services = @{}
    $script:ServiceList = @()
    $script:JsonErrors = @()
    if (-not (Test-Path -LiteralPath $script:JsonPath)) {
        $script:JsonErrors = @("Der Katalog wurde nicht gefunden: $script:JsonPath")
        return
    }
    try {
        $json = Get-Content -LiteralPath $script:JsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        $script:JsonErrors = @("projekte.json ist kein gültiges JSON: $($_.Exception.Message)")
        return
    }
    $r = ConvertFrom-ProjectJson -Json $json -BaseDir $script:JsonDir
    $script:Settings    = $r.Settings
    $script:Services    = $r.Services
    $script:ServiceList = $r.ServiceList
    $script:JsonErrors  = @($r.Errors)
}

# Ersatzsymbol: farbiges Quadrat mit dem Anfangsbuchstaben
function New-LetterIcon {
    param([string]$Name, [int]$Index, [int]$Size = 28, [int[]]$Rgb = @())
    $palette = @(
        [System.Drawing.Color]::FromArgb(0, 99, 177),
        [System.Drawing.Color]::FromArgb(16, 124, 65),
        [System.Drawing.Color]::FromArgb(191, 87, 0),
        [System.Drawing.Color]::FromArgb(122, 68, 165),
        [System.Drawing.Color]::FromArgb(170, 51, 61),
        [System.Drawing.Color]::FromArgb(0, 130, 135)
    )
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $col = if ($Rgb.Count -eq 3) { [System.Drawing.Color]::FromArgb($Rgb[0], $Rgb[1], $Rgb[2]) } else { $palette[$Index % $palette.Count] }
        $brush = New-Object System.Drawing.SolidBrush($col)
        $g.FillRectangle($brush, 0, 0, $Size, $Size)
        $brush.Dispose()
        $letter = if ($Name.Length -gt 0) { $Name.Substring(0, 1).ToUpper() } else { '?' }
        $font   = New-Object System.Drawing.Font('Segoe UI', [float]($Size * 0.5), [System.Drawing.FontStyle]::Bold)
        $fmt    = New-Object System.Drawing.StringFormat
        $fmt.Alignment     = 'Center'
        $fmt.LineAlignment = 'Center'
        $rect = New-Object System.Drawing.RectangleF(0, 1, $Size, $Size)
        $g.DrawString($letter, $font, [System.Drawing.Brushes]::White, $rect, $fmt)
        $font.Dispose(); $fmt.Dispose()
    } finally { $g.Dispose() }
    return $bmp
}

# Logo als Bild fuer die Liste (PNG/JPG; SVG und WebP kann System.Drawing nicht)
<#
 Kleine Auswahl der Lucide-Symbole aus dem Designsystem, die SNAIL selbst
 zeichnen kann (Katalog-Feld icon): je Symbol Linienzuege im 24er-Raster der
 Lucide-Vorlage, vereinfacht (ohne Rundungen). Unbekannte Symbole -> Buchstabe.
#>
$script:TileIcons = @{
    'archive' = @(
        , @(2, 3, 22, 3, 22, 8, 2, 8, 2, 3)
        , @(4, 8, 4, 21, 20, 21, 20, 8)
        , @(10, 12, 14, 12)
    )
    'box' = @(
        , @(12, 2, 21, 7, 21, 17, 12, 22, 3, 17, 3, 7, 12, 2)
        , @(3.3, 7, 12, 12, 20.7, 7)
        , @(12, 22, 12, 12)
    )
}

# Farbe der Kachel aus dem Katalog-Feld tone (Designsystem-Toene), sonst nach Position
function Get-ServiceTileColor {
    param([string]$Tone = '', [int]$Index = 0)
    $map = @{
        primary = @(0, 99, 177); info = @(0, 130, 135); success = @(16, 124, 65); warning = @(191, 87, 0)
        amber = @(176, 120, 0); danger = @(170, 51, 61); purple = @(122, 68, 165); muted = @(110, 110, 110); neutral = @(90, 90, 90)
    }
    if ($Tone -and $map.ContainsKey($Tone)) { return $map[$Tone] }
    $palette = @(@(0, 99, 177), @(16, 124, 65), @(191, 87, 0), @(122, 68, 165), @(170, 51, 61), @(0, 130, 135))
    return $palette[$Index % $palette.Count]
}

function New-SymbolIcon {
    param([Parameter(Mandatory)][string]$Icon, [int[]]$Rgb, [int]$Size = 28)
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g   = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($Rgb[0], $Rgb[1], $Rgb[2]))
        $g.FillRectangle($brush, 0, 0, $Size, $Size)
        $brush.Dispose()
        # 24er-Raster auf 70 % der Kachel, mittig
        $scale = ($Size * 0.7) / 24
        $off = ($Size - 24 * $scale) / 2
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, [float][math]::Max(1.5, 2 * $scale))
        $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
        $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round
        foreach ($line in $script:TileIcons[$Icon]) {
            $pts = New-Object System.Collections.Generic.List[System.Drawing.PointF]
            for ($k = 0; $k -lt $line.Count; $k += 2) {
                $pts.Add((New-Object System.Drawing.PointF([float]($off + $line[$k] * $scale), [float]($off + $line[$k + 1] * $scale))))
            }
            $g.DrawLines($pen, $pts.ToArray())
        }
        $pen.Dispose()
    } finally { $g.Dispose() }
    return $bmp
}

function Get-ServiceImage {
    param($Service, [int]$Index)
    if ($Service.Logo.Bytes -and @('png', 'jpg') -contains $Service.Logo.Ext) {
        try {
            $ms = New-Object System.IO.MemoryStream(, $Service.Logo.Bytes)
            return [System.Drawing.Image]::FromStream($ms)
        } catch { }
    }
    $rgb = Get-ServiceTileColor -Tone ([string]$Service.Tone) -Index $Index
    if ($Service.Icon -and $script:TileIcons.ContainsKey([string]$Service.Icon)) {
        try { return (New-SymbolIcon -Icon ([string]$Service.Icon) -Rgb $rgb) } catch { }
    }
    return (New-LetterIcon -Name $Service.Name -Index $Index -Rgb $rgb)
}

# ==============================================================================
#  5) config.php aus der config.example.php
# ==============================================================================

# PHP-Literal fuer einen Wert: Zeichenkette in '...' (nur \ und ' maskieren),
# Zahl, true/false - genau die Literale, die die Vorlage zulaesst.
function ConvertTo-PhpLiteral {
    param($Value)
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [int] -or $Value -is [long]) { return ([string]$Value) }
    $s = [string]$Value
    if ($s -match '[\x00-\x1F]') { throw 'Wert für config.php enthält Steuerzeichen (Zeilenumbruch, Tabulator).' }
    return "'" + $s.Replace('\', '\\').Replace("'", "\'") + "'"
}

<#
 Setzt Werte in den Text der config.example.php ein. Zeile fuer Zeile:
   'bereich' => [            -> Bereich betreten
   ],                        -> Bereich verlassen
   'schluessel' => <Literal>,   // Kommentar  -> Literal ersetzen, Rest bleibt
 Kommentare, Reihenfolge und Einrueckung der Vorlage bleiben erhalten.
 $Values: Schluessel in Punkt-Schreibweise ('db.password'). Liefert den Text
 und die Schluessel, die in der Vorlage nicht gefunden wurden.
#>
function Set-ConfigTemplateValues {
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)]$Values)
    $literal = "(?:'(?:[^'\\]|\\.)*'|-?\d+(?:\.\d+)?|true|false|null)"
    $rxPair  = [regex]("^(\s*'([A-Za-z0-9_]+)'\s*=>\s*)(" + $literal + ")(\s*,?\s*(?://.*|/\*.*)?)$")
    $rxOpen  = [regex]"^\s*'([A-Za-z0-9_]+)'\s*=>\s*\[\s*(?://.*)?$"
    $rxClose = [regex]'^\s*\]\s*[,;]?\s*(?://.*)?$'

    $todo = @{}
    foreach ($k in $Values.Keys) { $todo[[string]$k] = $true }
    $stack = New-Object System.Collections.Generic.List[string]
    $inBlock = $false
    $nl = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = $Text -split "`r?`n"
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        $trim = $line.Trim()
        if ($inBlock) {
            if ($trim.Contains('*/')) { $inBlock = $false }
            $out.Add($line); continue
        }
        if ($trim.StartsWith('/*')) {
            if (-not $trim.Contains('*/')) { $inBlock = $true }
            $out.Add($line); continue
        }
        if ($trim.StartsWith('//') -or $trim.StartsWith('#')) { $out.Add($line); continue }

        $m = $rxOpen.Match($line)
        if ($m.Success) { $stack.Add($m.Groups[1].Value); $out.Add($line); continue }
        if ($rxClose.IsMatch($line)) {
            if ($stack.Count -gt 0) { $stack.RemoveAt($stack.Count - 1) }
            $out.Add($line); continue
        }
        $m = $rxPair.Match($line)
        if ($m.Success) {
            $path = (@($stack) + $m.Groups[2].Value) -join '.'
            if ($todo.ContainsKey($path)) {
                $line = $m.Groups[1].Value + (ConvertTo-PhpLiteral $Values[$path]) + $m.Groups[4].Value
                $todo.Remove($path)
            }
        }
        $out.Add($line)
    }
    return [pscustomobject]@{ Text = ($out -join $nl); Missing = @($todo.Keys | Sort-Object) }
}

<#
 Werte fuer die config.php einer Installation. session.name bleibt leer (die
 Anwendung bildet <app.service>_<app.installation>_session). Der Platzhalter
 "Projekt" in mail.from_name wird immer durch den Dienstnamen ersetzt.
 python.exe gehoert zu den optionalen Schluesseln: Er wird nur gesetzt, wenn
 die config.example.php des Projekts ihn enthaelt.
#>
$script:OptionalConfigKeys = @('python.exe', 'app.key', 'uploads.audio_max_mb', 'auth.mode', 'auth.dms_service', 'auth.program_token', 'auth.dms_url')

function Get-ConfigValues {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][string]$DbPassword, [string]$AppKey = '', [string]$ProgramToken = '')
    $inst = $Plan.Inst
    $v = [ordered]@{
        'app.name'           = $inst.Service.Name
        'app.url'            = $inst.Url
        'app.timezone'       = $inst.Zeitzone
        'app.service'        = $inst.Service.Key
        'app.installation'   = $inst.Key
        'db.host'            = $Plan.Pg.Host
        'db.port'            = [int]$Plan.Pg.Port
        'db.name'            = $Plan.DbName
        'db.user'            = $Plan.DbUser
        'db.password'        = $DbPassword
        'paths.data'         = $Plan.Paths.Data
        'paths.cache'        = $Plan.Paths.Cache
        'paths.logs'         = $Plan.Paths.Logs
        'paths.temp'         = $Plan.Paths.Temp
        'paths.services_json' = $Plan.ServicesJson
        'uploads.max_mb'     = [int]$inst.UploadsMaxMb
        'mail.from_name'     = $inst.Service.Name
    }
    if ($inst.Cloudflare) {
        $v['cloudflare.team_domain'] = $inst.Cloudflare.TeamDomain
        $v['cloudflare.aud']         = $inst.Cloudflare.Aud
        # Verbindungs-Waechter: Haken = immer an (true); sonst gilt der Standard der Vorlage
        # (seit Vorlage v2.65 'auto' = an, sobald team_domain und aud gesetzt sind; aeltere: false)
        if ($inst.Cloudflare.Guard) { $v['cloudflare.guard'] = $true }
    }
    if ($inst.Mail) {
        $v['mail.enabled']    = [bool]$inst.Mail.Enabled
        $v['mail.host']       = $inst.Mail.Host
        $v['mail.port']       = [int]$inst.Mail.Port
        $v['mail.encryption'] = $inst.Mail.Encryption
        $v['mail.username']   = $inst.Mail.Username
        $v['mail.password']   = $inst.Mail.Password
        if ($inst.Mail.From)     { $v['mail.from'] = $inst.Mail.From }
        if ($inst.Mail.FromName) { $v['mail.from_name'] = $inst.Mail.FromName }
    }
    if ($Plan.PythonExe) { $v['python.exe'] = $Plan.PythonExe }
    if ($AppKey) { $v['app.key'] = $AppKey }
    # Audio-Grenze (D5): nur wenn die config.example.php den Schluessel kennt
    if ($null -ne $Plan.TemplateAudioMaxMb) { $v['uploads.audio_max_mb'] = [int]$Plan.TemplateAudioMaxMb }
    # Anmeldung (A5): DMS = provider, Programm mit DMS im Mandanten = dms + Token
    if ($Plan.DmsRole -eq 'provider') { $v['auth.mode'] = 'provider' }
    elseif ($Plan.DmsRole -eq 'dms' -and $Plan.Dms) {
        $v['auth.mode'] = 'dms'
        $v['auth.dms_service'] = [string]$Plan.Dms.ServiceKey
        $v['auth.dms_url'] = ''
        $v['auth.program_token'] = $ProgramToken
    }
    return $v
}

<#
 Schreibt die config.php: erst config.php.neu (UTF-8 OHNE BOM -
 Set-Content -Encoding UTF8 schriebe unter 5.1 ein BOM), mit "php -l"
 pruefen, dann umbenennen. Eine vorhandene config.php wird nie ueberschrieben.
#>
function Write-ProjectConfig {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][string]$DbPassword, [string]$AppKey = '', [string]$ProgramToken = '')
    $target  = Join-Path $Plan.ProgDir 'config.php'
    $example = Join-Path $Plan.ProgDir 'config.example.php'
    if (Test-Path -LiteralPath $target) { throw "config.php existiert bereits: $target" }
    if (-not (Test-Path -LiteralPath $example)) { throw "config.example.php nicht gefunden: $example" }

    $text = [System.IO.File]::ReadAllText($example, [System.Text.Encoding]::UTF8)
    $values = Get-ConfigValues -Plan $Plan -DbPassword $DbPassword -AppKey $AppKey -ProgramToken $ProgramToken
    $r = Set-ConfigTemplateValues -Text $text -Values $values
    $missing = @($r.Missing | Where-Object { $script:OptionalConfigKeys -notcontains $_ })
    if ($missing.Count -gt 0) {
        throw ("In der config.example.php fehlen Schlüssel, die SNAIL setzen muss: {0}. Passen SNAIL und Vorlage zusammen?" -f ($missing -join ', '))
    }
    foreach ($k in @($r.Missing)) { Write-Log "Optionaler Schlüssel $k steht nicht in der config.example.php - nicht gesetzt." }
    $neu = $target + '.neu'
    [System.IO.File]::WriteAllText($neu, $r.Text, (New-Object System.Text.UTF8Encoding($false)))
    $lint = Invoke-ExeCapture -FilePath $Plan.PhpExe -ArgumentList (ConvertTo-CmdArgs @('-l', $neu)) -Utf8Output -TimeoutSec 60
    if ($lint.ExitCode -ne 0) {
        Remove-Item -LiteralPath $neu -Force -ErrorAction SilentlyContinue
        throw "Die erzeugte config.php ist kein gültiges PHP: $($lint.Lines -join ' ')"
    }
    [System.IO.File]::Move($neu, $target)
    return $target
}

# Steht ein Schluessel (Punkt-Schreibweise) in der config.example.php?
function Test-ConfigTemplateKey {
    param([Parameter(Mandatory)][string]$ExampleFile, [Parameter(Mandatory)][string]$Key)
    if (-not (Test-Path -LiteralPath $ExampleFile)) { return $false }
    $r = Set-ConfigTemplateValues -Text ([System.IO.File]::ReadAllText($ExampleFile, [System.Text.Encoding]::UTF8)) -Values ([ordered]@{ $Key = '' })
    return ($r.Missing.Count -eq 0)
}

<#
 Liest eine vorhandene config.php ueber php.exe (die Datei ist PHP, kein
 Textformat). Liefert das Array als Objekt oder $null. Ein BOM vor <?php gibt
 PHP als Text aus - deshalb ab der ersten { lesen.
#>
function Read-InstalledConfig {
    param([Parameter(Mandatory)][string]$ProgDir, [Parameter(Mandatory)][string]$PhpExe)
    $file = Join-Path $ProgDir 'config.php'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $code = 'echo json_encode(require $argv[1], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);'
    $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @('-r', $code, $file)) -Utf8Output -TimeoutSec 60
    $pos = $r.Output.IndexOf('{')
    if ($r.ExitCode -ne 0 -or $pos -lt 0) { throw "config.php ist nicht lesbar: $($r.Lines -join ' ')" }
    return ($r.Output.Substring($pos) | ConvertFrom-Json)
}

<#
 Ergaenzt Schluessel im Text einer VORHANDENEN config.php, ohne sonst etwas
 anzufassen (app.key und die anderen Schluessel von CONFIG_VERSION 4).
 Zeilenweise wie Set-ConfigTemplateValues, aber strenger:
   - Bereiche nur auf oberster Ebene ('app' => [ ... ],), jeder genau einmal
   - steht der Schluessel schon da, wird sein Literal nur ersetzt, wenn es
     ein erlaubter alter Wert ist (Standard '' oder null) - ein vorhandener
     Wert wird nie ueberschrieben
   - fehlt er, kommt er vor das schliessende ] des Bereichs (Einrueckung wie
     die Nachbarn, fehlendes Komma der Vorzeile ergaenzt)
 Alles Unerwartete (Bereich fehlt, doppelt oder in einer Zeile, Schluessel
 doppelt) liefert Error und den unveraenderten Text. Ob das Ergebnis stimmt,
 prueft danach PHP (Test-ConfigEdit) - der Text allein reicht nicht.
 $Values: Punkt-Schreibweise mit hoechstens einer Ebene ('app.key',
 'CONFIG_VERSION'). $Allowed: je Schluessel die erlaubten alten Literale.
 Fehlertexte nennen nur Schluesselnamen, nie Werte.
#>
function Add-ConfigKeys {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)]$Values, [hashtable]$Allowed = @{})
    $literal = "(?:'(?:[^'\\]|\\.)*'|-?\d+(?:\.\d+)?|true|false|null)"
    $rxPair  = [regex]("^(\s*'([A-Za-z0-9_]+)'\s*=>\s*)(" + $literal + ")(\s*,?\s*(?://.*|/\*.*)?)$")
    $rxOpen  = [regex]"^(\s*)'([A-Za-z0-9_]+)'\s*=>\s*\[\s*(?://.*)?$"
    $rxClose = [regex]'^(\s*)\]\s*([,;]?)\s*(?://.*)?$'
    $fail = { param([string]$Msg) [pscustomobject]@{ Text = $Text; Changed = @(); Error = $Msg } }

    $nl = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($Text -split "`r?`n")) { $lines.Add($l) }

    # 1) Aufbau erfassen: Art jeder Zeile, Paare mit Pfad, Bereiche der obersten Ebene
    $kind = New-Object string[] $lines.Count
    $pairs = New-Object System.Collections.Generic.List[object]
    $sections = @{}
    $stack = New-Object System.Collections.Generic.List[object]
    $inBlock = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]; $trim = $line.Trim()
        if ($inBlock) { if ($trim.Contains('*/')) { $inBlock = $false }; $kind[$i] = 'comment'; continue }
        if ($trim -eq '') { $kind[$i] = 'blank'; continue }
        if ($trim.StartsWith('/*')) { if (-not $trim.Contains('*/')) { $inBlock = $true }; $kind[$i] = 'comment'; continue }
        if ($trim.StartsWith('//') -or $trim.StartsWith('#')) { $kind[$i] = 'comment'; continue }
        $m = $rxOpen.Match($line)
        if ($m.Success) {
            $kind[$i] = 'open'
            $name = $m.Groups[2].Value
            $top = ($stack.Count -eq 0)
            $stack.Add(@{ Name = $name; Top = $top })
            if ($top) {
                if ($sections.ContainsKey($name)) { $sections[$name].Count++ }
                else { $sections[$name] = @{ Open = $i; Close = -1; Count = 1; Indent = $m.Groups[1].Value } }
            }
            continue
        }
        $m = $rxClose.Match($line)
        if ($m.Success) {
            $kind[$i] = 'close'
            if ($stack.Count -gt 0) {
                $s = $stack[$stack.Count - 1]
                $stack.RemoveAt($stack.Count - 1)
                if ($s.Top -and $sections[$s.Name].Close -lt 0) { $sections[$s.Name].Close = $i }
            }
            continue
        }
        $m = $rxPair.Match($line)
        if ($m.Success) {
            $kind[$i] = 'pair'
            $path = (@($stack | ForEach-Object { $_.Name }) + $m.Groups[2].Value) -join '.'
            $pairs.Add(@{ Index = $i; Path = $path; Prefix = $m.Groups[1].Value; Literal = $m.Groups[3].Value; Suffix = $m.Groups[4].Value })
            continue
        }
        $kind[$i] = 'other'
    }

    # 2) Ersetzen bzw. zum Einfuegen vormerken
    $insert = @{}
    $changed = New-Object System.Collections.Generic.List[string]
    foreach ($key in $Values.Keys) {
        $path = [string]$key
        $parts = $path.Split('.')
        if ($parts.Count -gt 2) { return (& $fail "$path`: nur eine Ebene wird unterstützt") }
        $hits = @($pairs | Where-Object { $_.Path -ceq $path })
        if ($hits.Count -gt 1) { return (& $fail "$path steht mehrfach in der config.php") }
        if ($hits.Count -eq 1) {
            $h = $hits[0]
            $ok = if ($Allowed.ContainsKey($path)) { @($Allowed[$path]) } else { @("''", 'null') }
            if ($ok -cnotcontains $h.Literal) { return (& $fail "$path hat schon einen Wert - wird nicht geändert") }
            $lines[$h.Index] = $h.Prefix + (ConvertTo-PhpLiteral $Values[$key]) + $h.Suffix
            $changed.Add($path)
            continue
        }
        if ($parts.Count -eq 1) { return (& $fail "$path fehlt auf oberster Ebene - wird nicht ergänzt") }
        $sec = $parts[0]
        if (-not $sections.ContainsKey($sec)) { return (& $fail "Bereich '$sec' => [ ... ] nicht gefunden (oder nicht in der üblichen Schreibweise)") }
        if ($sections[$sec].Count -gt 1) { return (& $fail "Bereich '$sec' steht mehrfach in der config.php") }
        if ($sections[$sec].Close -lt 0) { return (& $fail "Ende des Bereichs '$sec' nicht gefunden") }
        # z. B. "key" in doppelten Anfuehrungszeichen: nicht als Paar erkannt, aber vorhanden
        $rxAny = [regex]("^\s*['""]" + [regex]::Escape($parts[1]) + "['""]\s*=>")
        for ($j = $sections[$sec].Open + 1; $j -lt $sections[$sec].Close; $j++) {
            if ($kind[$j] -eq 'other' -and $rxAny.IsMatch($lines[$j])) { return (& $fail "$path steht in einer Schreibweise da, die SNAIL nicht sicher ändern kann") }
        }
        if (-not $insert.ContainsKey($sec)) { $insert[$sec] = New-Object System.Collections.Generic.List[string] }
        $insert[$sec].Add($path)
    }

    # 3) Einfuegen, von hinten nach vorn (Zeilennummern davor bleiben gueltig)
    foreach ($sec in @($insert.Keys | Sort-Object { $sections[$_].Close } -Descending)) {
        $s = $sections[$sec]
        $last = -1
        for ($j = $s.Close - 1; $j -gt $s.Open; $j--) {
            if ($kind[$j] -ne 'blank' -and $kind[$j] -ne 'comment') { $last = $j; break }
        }
        $indent = $null
        foreach ($p in $pairs) {
            if ($p.Index -gt $s.Open -and $p.Index -lt $s.Close -and $p.Path.Split('.').Count -eq 2) { $indent = ($p.Prefix -replace "^(\s*).*$", '$1'); break }
        }
        if ($null -eq $indent) { $indent = $s.Indent + '    ' }
        if ($last -ge 0) {
            $code = $lines[$last]
            if ($kind[$last] -eq 'pair') {
                $m = $rxPair.Match($code)
                if (-not $m.Groups[4].Value.TrimStart().StartsWith(',')) { $lines[$last] = $m.Groups[1].Value + $m.Groups[3].Value + ',' + $m.Groups[4].Value }
            } elseif ($kind[$last] -eq 'close') {
                $m = $rxClose.Match($code)
                if ($m.Groups[2].Value -eq ';') { return (& $fail "Bereich '$sec' unerwartet aufgebaut") }
                if ($m.Groups[2].Value -eq '') { $lines[$last] = $code.Substring(0, $code.IndexOf(']') + 1) + ',' + $code.Substring($code.IndexOf(']') + 1) }
            } else {
                return (& $fail "Bereich '$sec' enthält Zeilen, die SNAIL nicht sicher lesen kann - bitte von Hand ergänzen")
            }
        }
        $new = New-Object System.Collections.Generic.List[string]
        $new.Add($indent + '// von SNAIL ergaenzt (Erklaerung in der config.example.php)')
        foreach ($path in $insert[$sec]) {
            $new.Add(("{0}'{1}' => {2}," -f $indent, $path.Split('.')[1], (ConvertTo-PhpLiteral $Values[$path])))
            $changed.Add($path)
        }
        $lines.InsertRange($s.Close, $new)
    }
    $order = @($Values.Keys | ForEach-Object { [string]$_ })
    return [pscustomobject]@{ Text = ($lines -join $nl); Changed = @($order | Where-Object { $changed -contains $_ }); Error = '' }
}

# PHP-Hilfen fuer das Ergaenzen. Einzeilig (php -r), ohne //-Kommentare.
# Beide geben nur Schluesselnamen und Zustaende aus, NIE Werte - auch nicht
# im Fehlerfall (die config.php enthaelt das DB-Passwort).
$script:PhpConfigHelpers = @'
function snail_has($a, $p) { foreach (explode('.', $p) as $k) { if (!is_array($a) || !array_key_exists($k, $a)) { return [false, null]; } $a = $a[$k]; } return [true, $a]; }
function snail_unset(&$a, $p) { $k = explode('.', $p); if (count($k) === 1) { unset($a[$k[0]]); } elseif (isset($a[$k[0]]) && is_array($a[$k[0]])) { unset($a[$k[0]][$k[1]]); } }
function snail_keys($a, $p = '') { $o = []; foreach ($a as $k => $v) { if (is_array($v) && $v !== [] && !array_is_list($v)) { $o = array_merge($o, snail_keys($v, $p . $k . '.')); } else { $o[] = $p . $k; } } return $o; }
function snail_diff($a, $b, $p = '') { if (is_array($a) && is_array($b)) { $o = []; foreach (array_unique(array_merge(array_keys($a), array_keys($b))) as $k) { if (!array_key_exists($k, $a) || !array_key_exists($k, $b)) { $o[] = $p . $k; } else { $o = array_merge($o, snail_diff($a[$k], $b[$k], $p . $k . '.')); } } if ($o === [] && $a !== $b) { $o[] = ($p === '' ? '(Reihenfolge)' : rtrim($p, '.')); } return $o; } return $a === $b ? [] : [($p === '' ? '(Datei)' : rtrim($p, '.'))]; }
'@

# Schluessel, die SNAIL in einer vorhandenen config.php nachtraegt, falls sie
# fehlen (dazu CONFIG_VERSION eine Stufe hoeher) - eine Liste fuer die PHP-
# Pruefung und den Hinweis auf "Fertig"
$script:ConfigAutoKeys = @('app.key', 'app.key_previous', 'mail.redirect_to', 'uploads.audio_max_mb', 'auth.allow_lan_http')

$script:PhpConfigState = ($script:PhpConfigHelpers + @'
$c = require $argv[1]; $e = require $argv[2];
if (!is_array($c) || !is_array($e)) { echo json_encode(['error' => 'kein Array']); exit(1); }
$o = ['keys' => [], 'version' => (is_int($c['CONFIG_VERSION'] ?? null) ? $c['CONFIG_VERSION'] : null), 'example_version' => (is_int($e['CONFIG_VERSION'] ?? null) ? $e['CONFIG_VERSION'] : null), 'missing' => array_values(array_diff(snail_keys($e), snail_keys($c)))];
foreach ([__SNAIL_KEYS__] as $k) { [$f, $v] = snail_has($c, $k); [$fe] = snail_has($e, $k); if (!$f) { $s = 'missing'; } elseif ($v === null || $v === '') { $s = 'empty'; } elseif ($k !== 'app.key') { $s = 'set'; } else { $t = is_string($v) ? trim($v) : ''; $r = strlen($t) === 44 ? base64_decode($t, true) : false; $s = ($r !== false && strlen($r) === 32) ? 'valid' : 'invalid'; } $o['keys'][$k] = ['state' => $s, 'example' => $fe]; }
$o['audio_example'] = (is_int($e['uploads']['audio_max_mb'] ?? null) && $e['uploads']['audio_max_mb'] > 0) ? $e['uploads']['audio_max_mb'] : null;
$cf = is_array($c['cloudflare'] ?? null) ? $c['cloudflare'] : []; $ecf = is_array($e['cloudflare'] ?? null) ? $e['cloudflare'] : [];
$o['guard'] = ['present' => array_key_exists('guard', $cf), 'value' => $cf['guard'] ?? null, 'example' => $ecf['guard'] ?? null, 'cf_set' => (trim((string) ($cf['team_domain'] ?? '')) !== '' && trim((string) ($cf['aud'] ?? '')) !== '')];
echo json_encode($o);
'@).Replace('__SNAIL_KEYS__', ((@($script:ConfigAutoKeys) | ForEach-Object { "'" + $_ + "'" }) -join ', '))

$script:PhpConfigVerify = $script:PhpConfigHelpers + @'
$old = require $argv[1]; $new = require $argv[2]; $e = require $argv[3];
$want = json_decode(stream_get_contents(STDIN), true);
if (!is_array($old) || !is_array($new) || !is_array($e) || !is_array($want)) { echo json_encode(['ok' => false, 'error' => 'kein Array']); exit(1); }
$o = ['wrong' => [], 'differs' => [], 'missing' => []];
foreach ($want as $k => $v) { [$f, $nv] = snail_has($new, $k); if (!$f || $nv !== $v) { $o['wrong'][] = $k; } snail_unset($old, $k); snail_unset($new, $k); }
$o['differs'] = snail_diff($old, $new);
$o['missing'] = array_values(array_diff(snail_keys($e), snail_keys(require $argv[2])));
$o['ok'] = ($o['wrong'] === [] && $o['differs'] === []);
echo json_encode($o);
'@

# PHP-Hilfe ausfuehren; liefert das JSON-Ergebnis. Ausgabe und Fehlertext
# kommen nie ins Protokoll oder in die Meldung.
function Invoke-PhpConfigHelper {
    param([Parameter(Mandatory)][string]$PhpExe, [Parameter(Mandatory)][string]$Code, [string[]]$Arguments = @(), [string]$StdIn = '')
    $oneLine = ($Code -replace "\r?\n", ' ')
    $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs (@('-r', $oneLine) + $Arguments)) -StdIn $StdIn -Utf8Output -TimeoutSec 60
    $pos = $r.Output.IndexOf('{')
    if ($pos -lt 0) { throw "PHP konnte die config.php nicht auswerten (Exit-Code $($r.ExitCode))." }
    $j = $null
    try { $j = $r.Output.Substring($pos) | ConvertFrom-Json } catch { }
    if ($null -eq $j -or $r.ExitCode -ne 0) { throw "PHP konnte die config.php nicht auswerten (Exit-Code $($r.ExitCode))." }
    return $j
}

# Kopie der config.php vor einer Aenderung durch SNAIL nach
# <Datenordner>\Sicherung\config.php.vor-snail-<Zeit> (nur Administratoren/
# SYSTEM; im Programmordner wuerde robocopy /MIR sie beim naechsten Update
# loeschen). Enthaelt das DB-Passwort; SNAIL loescht sie nie.
function Backup-ConfigFile {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][byte[]]$Bytes)
    $root = Get-BackupRoot -Plan $Plan
    if (-not (Test-Path -LiteralPath $root)) { New-Item -ItemType Directory -Path $root -Force | Out-Null }
    Protect-AdminOnly -Path $root
    $file = [System.IO.Path]::Combine($root, ('config.php.vor-snail-{0:yyyyMMdd_HHmmss}' -f (Get-Date)))
    [System.IO.File]::WriteAllBytes($file, [byte[]]@())
    Protect-AdminOnly -Path $file
    [System.IO.File]::WriteAllBytes($file, $Bytes)
    return $file
}

<#
 app.key in einer vorhandenen config.php nachtragen (Wiederholen/Aktualisieren),
 dazu app.key_previous und mail.redirect_to als '' - nur was fehlt, nur wenn
 die config.example.php des Programmcodes sie kennt. CONFIG_VERSION 3 -> 4
 nur, wenn danach kein Schluessel der Vorlage mehr fehlt.
   1. Zustand per PHP (nur Zustaende, keine Werte). app.key gueltig -> nur
      die anderen ergaenzen; ungueltig -> gar nichts aendern (Warnung)
   2. Text ergaenzen (Add-ConfigKeys) -> config.php.neu (BOM wie vorher)
   3. php -l, dann PHP-Vergleich: neue Werte wie gewollt, alle anderen
      Werte unveraendert (Typ und Reihenfolge), Original seit dem Lesen gleich
   4. erst dann Sicherung und atomar ersetzen ([IO.File]::Replace behaelt die
      Rechte der config.php)
 Jeder Fehler: .neu weg, config.php unveraendert; fehlte app.key, zeigt
 "Fertig" einen Schluessel zum Selbsteintragen (Status manual).
 Status: none (Vorlage ohne app.key) | present | invalid | added | manual | failed
#>
<#
 Werte in einer VORHANDENEN config.php setzen bzw. ergaenzen (app.key, neue
 Schluessel, Programm-Token): Text aendern (Add-ConfigKeys), config.php.neu,
 php -l, PHP-Vergleich (neue Werte wie gewollt, alle anderen gleich, nur
 Namen in der Ausgabe), Original seit dem Lesen gleich, Sicherung, atomar
 ersetzen. Wirft bei jedem Problem; die config.php bleibt dann unveraendert.
#>
function Edit-InstalledConfig {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][byte[]]$Orig, [Parameter(Mandatory)]$Values, [hashtable]$Allowed = @{})
    $file = Join-Path $Plan.ProgDir 'config.php'
    $example = Join-Path $Plan.ProgDir 'config.example.php'
    $orig = $Orig; $values = $Values; $allowed = $Allowed
    $neu = $file + '.neu'
    try {
        $bom = ($orig.Length -ge 3 -and $orig[0] -eq 0xEF -and $orig[1] -eq 0xBB -and $orig[2] -eq 0xBF)
        $off = if ($bom) { 3 } else { 0 }
        $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
        $text = $utf8.GetString($orig, $off, $orig.Length - $off)
        $edit = Add-ConfigKeys -Text $text -Values $values -Allowed $allowed
        if ($edit.Error) { throw $edit.Error }
        $body = $utf8.GetBytes($edit.Text)
        $bytes = if ($bom) { [byte[]](@(0xEF, 0xBB, 0xBF) + $body) } else { $body }
        [System.IO.File]::WriteAllBytes($neu, $bytes)

        $lint = Invoke-ExeCapture -FilePath $Plan.PhpExe -ArgumentList (ConvertTo-CmdArgs @('-l', $neu)) -Utf8Output -TimeoutSec 60
        if ($lint.ExitCode -ne 0) {
            $zeile = if ($lint.Output -match 'on line (\d+)') { " (Zeile $($Matches[1]))" } else { '' }
            throw "php -l meldet einen Fehler in der geaenderten Datei$zeile."
        }
        $want = New-Object System.Text.StringBuilder
        [void]$want.Append('{')
        $first = $true
        foreach ($k in $values.Keys) {
            if (-not $first) { [void]$want.Append(',') }
            $first = $false
            $v = $values[$k]
            $json = if ($v -is [bool]) { $(if ($v) { 'true' } else { 'false' }) } elseif ($v -is [int]) { [string]$v } else { '"' + ([string]$v).Replace('\', '\\').Replace('"', '\"') + '"' }
            [void]$want.Append('"' + $k + '":' + $json)
        }
        [void]$want.Append('}')
        $chk = Invoke-PhpConfigHelper -PhpExe $Plan.PhpExe -Code $script:PhpConfigVerify -Arguments @($file, $neu, $example) -StdIn $want.ToString()
        if (-not $chk.ok) {
            $why = @()
            if (@($chk.wrong).Count -gt 0) { $why += 'nicht wie gewollt gesetzt: ' + (@($chk.wrong) -join ', ') }
            if (@($chk.differs).Count -gt 0) { $why += 'sonst abweichend: ' + (@($chk.differs) -join ', ') }
            throw ('Pruefung nach dem Aendern fehlgeschlagen (' + ($why -join '; ') + ').')
        }
        if ($values.Contains('CONFIG_VERSION') -and @($chk.missing).Count -gt 0) {
            throw ('Nach dem Aendern fehlen noch Schluessel der Vorlage: ' + (@($chk.missing) -join ', ') + '.')
        }
        if ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file)) -cne [Convert]::ToBase64String($orig)) {
            throw 'Die config.php wurde waehrend des Laufs geaendert.'
        }
        $backup = Backup-ConfigFile -Plan $Plan -Bytes $orig
        [System.IO.File]::Replace($neu, $file, [NullString]::Value)
        return [pscustomobject]@{ Changed = @($edit.Changed); Backup = $backup }
    } catch {
        Remove-Item -LiteralPath $neu -Force -ErrorAction SilentlyContinue
        throw
    }
}

$script:ConfigV4Keys = @('app.key_previous', 'mail.redirect_to')

# cloudflare.guard beim Aktualisieren: Set (auf 'auto'), Old (bisheriges Literal), Hint
function Get-GuardUpdate {
    param($State)
    $r = [pscustomobject]@{ Set = $false; Old = ''; Hint = '' }
    if ($null -eq $State -or [string]$State.example -ne 'auto' -or -not $State.present) { return $r }
    $v = $State.value
    if ($v -is [bool] -and $v) { $r.Set = $true; $r.Old = 'true'; return $r }
    if ($v -is [bool] -and -not $v) {
        if (-not $State.cf_set) { $r.Set = $true; $r.Old = 'false'; return $r }
        $r.Hint = "cloudflare.guard steht auf false (Verbindungs-Waechter aus), Cloudflare Access ist eingetragen. Falls nicht bewusst abgeschaltet: in der config.php 'guard' => 'auto' setzen (Vorlage ab v2.65: an, sobald team_domain und aud gesetzt sind)."
    }
    return $r
}
$script:AudioMaxMbDefault = 300
$script:MemoryMinMbDefault = 256

<#
 Cloudflare Access (7.13.2): cloudflare.team_domain ist der TEAM-NAME (z. B. firma);
 die Vorlage bildet daraus https://firma.cloudflareaccess.com. Eingaben wie
 "firma.cloudflareaccess.com" oder "https://firma.cloudflareaccess.com/" kuerzt SNAIL
 auf den Namen. aud = "Application Audience (AUD) Tag" der Access-Anwendung.
#>
$script:CfTeamHelp = 'Team-Name, z. B. firma (fuer firma.cloudflareaccess.com; Cloudflare Zero Trust -> Settings -> Custom Pages bzw. Team domain)'
$script:CfAudHelp = 'AUD = Application Audience Tag der Access-Anwendung (Cloudflare Zero Trust -> Access -> Applications -> Anwendung -> Overview)'

function ConvertTo-CfTeamName {
    param([string]$Value)
    $v = ([string]$Value).Trim().TrimEnd('/').ToLowerInvariant()
    $v = $v -replace '^https?://', ''
    $v = $v -replace '\.cloudflareaccess\.com$', ''
    return $v
}

# Pruefung der Eingaben; liefert Fehlertexte (leer = ok). Leere Felder sind erlaubt (nichts eintragen).
function Test-CloudflareInput {
    param([string]$Team, [string]$Aud)
    $err = @()
    if ($Team -and $Team -notmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$') { $err += "Team-Name '$Team' ist ungueltig (nur a-z, 0-9 und -, z. B. firma)." }
    if ($Aud -and $Aud -notmatch '^[A-Za-z0-9]{16,128}$') { $err += 'AUD-Tag ist ungueltig (nur Buchstaben und Ziffern, ohne Leerzeichen - in Cloudflare unter Access -> Applications -> Anwendung -> Overview kopieren).' }
    if (($Team -eq '') -ne ($Aud -eq '')) { $err += 'Fuer die Anmeldung ueber Cloudflare Access braucht es Team-Name UND AUD-Tag.' }
    return @($err)
}

# Was in die config.php kommt: nur leere Werte fuellen, nie ueberschreiben.
# Liefert Values (fuer Edit-InstalledConfig) und Hinweise
function Get-CloudflareFill {
    param([string]$CurTeam, [string]$CurAud, [string]$Team, [string]$Aud)
    $values = [ordered]@{}
    $hints = @()
    foreach ($x in @(@('cloudflare.team_domain', $CurTeam, $Team), @('cloudflare.aud', $CurAud, $Aud))) {
        $cur = ([string]$x[1]).Trim(); $new = [string]$x[2]
        if (-not $new) { continue }
        if ($cur -eq '') { $values[$x[0]] = $new }
        elseif ($cur -ne $new) { $hints += "$($x[0]) ist schon gesetzt und bleibt unveraendert (aendern nur von Hand in der config.php)." }
    }
    return [pscustomobject]@{ Values = $values; Hints = $hints }
}

# Schreibt die Cloudflare-Werte in eine vorhandene config.php (Verfahren wie app.key)
function Set-InstalledCloudflare {
    param([Parameter(Mandatory)]$Plan, [string]$Team, [string]$Aud)
    $file = Join-Path $Plan.ProgDir 'config.php'
    $cfg = Read-InstalledConfig -ProgDir $Plan.ProgDir -PhpExe $Plan.PhpExe
    if ($null -eq $cfg) { return [pscustomobject]@{ Ok = $false; Text = 'config.php nicht lesbar - nichts geaendert.'; Changed = @() } }
    $fill = Get-CloudflareFill -CurTeam ([string]$cfg.cloudflare.team_domain) -CurAud ([string]$cfg.cloudflare.aud) -Team $Team -Aud $Aud
    if ($fill.Values.Count -eq 0) { return [pscustomobject]@{ Ok = $true; Text = (@('Nichts einzutragen.') + $fill.Hints) -join ' '; Changed = @() } }
    try {
        $e = Edit-InstalledConfig -Plan $Plan -Orig ([System.IO.File]::ReadAllBytes($file)) -Values $fill.Values
        $t = ('Cloudflare Access eingetragen: {0} (php -l und Vergleich ohne Befund). Vorheriger Stand: {1}' -f (@($e.Changed) -join ', '), $e.Backup)
        Write-Log $t 'Ok'
        return [pscustomobject]@{ Ok = $true; Text = (@($t) + $fill.Hints) -join ' '; Changed = @($e.Changed) }
    } catch {
        $t = 'config.php nicht geaendert: ' + $_.Exception.Message
        Write-Log $t 'Warn'
        return [pscustomobject]@{ Ok = $false; Text = $t; Changed = @() }
    }
}

# Zeile auf "Pruefen" fuer eine vorhandene config.php
function Get-CloudflareStateText {
    param($Config)
    $team = ''; $aud = ''; $guard = $null
    if ($Config -and $Config.cloudflare) { $team = ([string]$Config.cloudflare.team_domain).Trim(); $aud = ([string]$Config.cloudflare.aud).Trim(); $guard = $Config.cloudflare.guard }
    $g = if ($guard -is [bool]) { $(if ($guard) { 'an (true)' } else { 'aus (false)' }) } elseif ($null -eq $guard -or [string]$guard -eq 'auto') { 'automatisch' } else { [string]$guard }
    if ($team -and $aud) { return "eingetragen (Team $team, AUD gesetzt, Verbindungs-Waechter $g)." }
    if ($team -or $aud) { return "unvollstaendig (es fehlt $(if ($team) { 'der AUD-Tag' } else { 'der Team-Name' })) - Anmeldung ueber Cloudflare Access bleibt aus. Nachtragen ueber 'Cloudflare nachtragen ...'." }
    return "nicht eingetragen. Nachtragen ueber 'Cloudflare nachtragen ...' (nur wenn das Programm hinter Cloudflare Access steht)."
}

function Update-InstalledConfigKeys {
    param([Parameter(Mandatory)]$Plan)
    $res = [pscustomobject]@{ Status = 'none'; Key = ''; Changed = @(); Backup = ''; Text = ''; GuardHint = '' }
    $file = Join-Path $Plan.ProgDir 'config.php'
    $example = Join-Path $Plan.ProgDir 'config.example.php'
    if (-not (Test-ConfigTemplateKey -ExampleFile $example -Key 'app.key')) {
        $res.Text = 'Die config.example.php dieses Programmstands kennt app.key nicht - nichts zu ergänzen.'
        return $res
    }
    $orig = [System.IO.File]::ReadAllBytes($file)
    $st = Invoke-PhpConfigHelper -PhpExe $Plan.PhpExe -Code $script:PhpConfigState -Arguments @($file, $example)
    $keyState = [string]$st.keys.'app.key'.state
    if ($keyState -eq 'invalid') {
        $res.Status = 'invalid'
        $res.Text = 'app.key in der config.php ist kein gültiger Schlüssel (Base64 von 32 Byte, 44 Zeichen). SNAIL ändert nichts - ein falscher Schlüssel macht gespeicherte Passwörter unlesbar. Bitte den richtigen Schlüssel aus Sicherung/Passwortmanager eintragen; nur wenn noch nie Passwörter gespeichert wurden, einen neuen (php bin\console app:key).'
        return $res
    }
    $values = [ordered]@{}
    if ($keyState -eq 'missing' -or $keyState -eq 'empty') { $res.Key = New-AppKey; $values['app.key'] = $res.Key }
    foreach ($k in $script:ConfigV4Keys) {
        if ($st.keys.$k.example -and [string]$st.keys.$k.state -eq 'missing') { $values[$k] = '' }
    }
    # uploads.audio_max_mb (CONFIG_VERSION 6, D5): nur wenn er fehlt; ein
    # vorhandener Wert bleibt. Wert aus der config.example.php, sonst 300.
    if ($st.keys.'uploads.audio_max_mb'.example -and [string]$st.keys.'uploads.audio_max_mb'.state -eq 'missing') {
        $values['uploads.audio_max_mb'] = $(if ($st.audio_example) { [int]$st.audio_example } else { $script:AudioMaxMbDefault })
    }
    # auth.allow_lan_http (CONFIG_VERSION 7, Vorlage v1.90): nur wenn er fehlt, immer
    # false (http im eigenen Netz nur zum Testen - das schaltet der Admin von Hand ein)
    if ($st.keys.'auth.allow_lan_http'.example -and [string]$st.keys.'auth.allow_lan_http'.state -eq 'missing') {
        $values['auth.allow_lan_http'] = $false
    }
    $allowed = @{}
    # cloudflare.guard (Vorlage v2.65, Standard 'auto'): true -> 'auto' (gleich, sobald
    # Access eingetragen ist); false -> 'auto' nur ohne Cloudflare-Eintrag (dort ist es
    # ohnehin aus) - mit Cloudflare kann false bewusst abgeschaltet sein: nur Hinweis
    $gp = Get-GuardUpdate -State $st.guard
    if ($gp.Set) { $values['cloudflare.guard'] = 'auto'; $allowed['cloudflare.guard'] = @($gp.Old) }
    $res.GuardHint = $gp.Hint
    # CONFIG_VERSION eine Stufe hoeher (3 -> 4, 5 -> 6), nur wenn danach kein
    # Schluessel der Vorlage mehr fehlt
    $rest = @($st.missing | Where-Object { -not $values.Contains([string]$_) })
    if ($values.Count -gt 0 -and $null -ne $st.version -and $null -ne $st.example_version -and $st.version -eq ($st.example_version - 1) -and $rest.Count -eq 0) {
        $values['CONFIG_VERSION'] = [int]$st.example_version
        $allowed['CONFIG_VERSION'] = @([string]$st.version)
    }
    if ($values.Count -eq 0) {
        $res.Status = 'present'
        $res.Text = 'app.key ist gesetzt und gültig - config.php unverändert.'
        return $res
    }
    $res.Status = if ($res.Key) { 'added' } else { 'present' }

    try {
        $e = Edit-InstalledConfig -Plan $Plan -Orig $orig -Values $values -Allowed $allowed
        $res.Backup = $e.Backup
        $edit = $e
        $res.Changed = @($edit.Changed)
        $res.Text = ('Ergänzt: {0} (php -l und Vergleich ohne Befund, alle anderen Werte unverändert). Vorheriger Stand: {1}' -f ($res.Changed -join ', '), $res.Backup)
    } catch {
        $res.Changed = @()
        $res.Status = if ($res.Key) { 'manual' } else { 'failed' }
        $res.Text = 'config.php nicht geändert: ' + $_.Exception.Message
        if ($res.Text -notmatch '[.!?]$') { $res.Text += '.' }
    }
    return $res
}

# requirements und version aus config/app.php der Vorlage (ZIP oder Ordner).
# Name und Version des Projekts stehen seit der Vorlage mit config/projekt/app.php
# dort (Literal-Array name/version/description, ueberschreibt config/app.php);
# fehlt die Datei, gilt version aus config/app.php wie bisher.
function Get-TemplateInfo {
    param([Parameter(Mandatory)][string]$Root, [string]$PhpExe)
    $info = [pscustomobject]@{ Version = ''; PhpMin = '8.5.0'; PgMin = 18; Extensions = @('pdo_pgsql', 'mbstring', 'openssl', 'json', 'ctype', 'fileinfo', 'session'); ExampleService = ''; Name = '' }
    # app.service der config.example.php: fuer welchen Dienst ist der Programmcode gebaut?
    # (die Vorlage selbst: 'projekt'; nur Literale, deshalb gefahrlos per php -r)
    $example = Join-Path $Root 'config.example.php'
    if ($PhpExe -and (Test-Path -LiteralPath $example)) {
        try {
            $code = '$c = require $argv[1]; echo json_encode(["service" => (is_array($c) ? ($c["app"]["service"] ?? "") : "")]);'
            $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @('-r', $code, $example)) -Utf8Output -TimeoutSec 60
            $pos = $r.Output.IndexOf('{')
            if ($r.ExitCode -eq 0 -and $pos -ge 0) { $info.ExampleService = [string]($r.Output.Substring($pos) | ConvertFrom-Json).service }
        } catch { }
    }
    $file = Join-Path (Join-Path $Root 'config') 'app.php'
    if (-not $PhpExe -or -not (Test-Path -LiteralPath $file)) { return $info }
    $projekt = [System.IO.Path]::Combine($Root, 'config', 'projekt', 'app.php')
    $code = '$a = require $argv[1]; $p = is_file($argv[2]) ? require $argv[2] : []; if (!is_array($p)) { $p = []; } echo json_encode(["version" => (string) ($p["version"] ?? $a["version"] ?? ""), "name" => (string) ($p["name"] ?? $a["name"] ?? ""), "requirements" => $a["requirements"] ?? null]);'
    try {
        $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @('-r', $code, $file, $projekt)) -Utf8Output -TimeoutSec 60
        $pos = $r.Output.IndexOf('{')
        if ($r.ExitCode -eq 0 -and $pos -ge 0) {
            $j = $r.Output.Substring($pos) | ConvertFrom-Json
            $info.Version = [string]$j.version
            $info.Name = [string]$j.name
            if ($j.requirements) {
                if ($j.requirements.php_min) { $info.PhpMin = [string]$j.requirements.php_min }
                if ($j.requirements.postgres_min) { $info.PgMin = [int]$j.requirements.postgres_min }
                if ($j.requirements.extensions) { $info.Extensions = @($j.requirements.extensions | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
            }
        }
    } catch { }
    return $info
}

<#
 Passt die ZIP zum gewaehlten Katalog-Eintrag? Nur Warnungen (z. B. werner
 gewaehlt, aber die ZIP der projektvorlage angegeben - oder umgekehrt):
   1. app.service in der config.example.php der ZIP gegen den Dienst
   2. sonst der Projektstamm (GitHub: <repo>-<branch>) gegen den Namen der
      vorgeschlagenen ZIP im Katalog (zip = werner-main.zip -> werner-main)
#>
function Get-ZipServiceWarnings {
    param([Parameter(Mandatory)]$Service, [string]$ExampleService = '', [string]$Inner = '')
    if ($ExampleService -and $ExampleService -cne $Service.Key) {
        return @("Die ZIP ist fuer den Dienst '$ExampleService' gebaut (app.service in der config.example.php), gewaehlt ist '$($Service.Key)' ($($Service.Name)) - passt die ZIP zum Katalog-Eintrag?")
    }
    $leaf = if ($Inner) { @($Inner -split '[\\/]')[-1] } else { '' }
    $expect = if ($Service.Zip) { [System.IO.Path]::GetFileNameWithoutExtension([string]$Service.Zip) } else { '' }
    if ($leaf -and $expect -and $leaf -ine $expect) {
        return @("Projektstamm '$leaf' passt nicht zur ZIP des Katalog-Eintrags '$($Service.Name)' ($expect.zip) - richtige ZIP gewaehlt?")
    }
    return @()
}

# ==============================================================================
#  6) services.json (Vertrag in docs/03 der Vorlage)
# ==============================================================================

# ConvertFrom-Json liefert PSCustomObjects; fuer das Angleichen in geordnete
# Tabellen umbauen - unbekannte (von Hand ergaenzte) Felder bleiben erhalten.
function ConvertTo-OrderedTree {
    param($Node)
    if ($null -eq $Node) { return $null }
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($prop in $Node.PSObject.Properties) { $h[$prop.Name] = ConvertTo-OrderedTree $prop.Value }
        return $h
    }
    if ($Node -is [System.Collections.IList]) {
        return , @($Node | ForEach-Object { ConvertTo-OrderedTree $_ })
    }
    return $Node
}

<#
 Ergaenzt oder gleicht genau den eigenen Dienst und die eigene Installation an
 (Zuordnung ueber die Schluessel). Alles andere bleibt unveraendert,
 Reihenfolge bleibt, neue Dienste/Installationen kommen ans Ende. Felder, die
 die projekte.json nicht setzt, bleiben wie sie sind.
#>
function Merge-ServicesJson {
    param(
        $Tree,
        [Parameter(Mandatory)]$Service,      # Key, Name, Icon, Tone, Description
        [string]$LogoRel = '',
        [Parameter(Mandatory)]$Installation  # Key, Name, Url
    )
    if ($null -eq $Tree) { $Tree = [ordered]@{ format = $script:FormatVersion; services = @() } }
    if ([string]$Tree['format'] -ne [string]$script:FormatVersion) {
        throw "services.json hat ein unbekanntes Format ('$($Tree['format'])') - wird nicht verändert."
    }
    $services = @($Tree['services'] | Where-Object { $null -ne $_ })
    $svc = $null
    foreach ($s in $services) { if ($s -is [System.Collections.IDictionary] -and [string]$s['key'] -ceq $Service.Key) { $svc = $s; break } }
    if ($null -eq $svc) {
        $svc = [ordered]@{ key = $Service.Key }
        $services += , $svc
    }
    $svc['name'] = $Service.Name
    if ($Service.Icon)        { $svc['icon'] = $Service.Icon }
    if ($Service.Tone)        { $svc['tone'] = $Service.Tone }
    if ($LogoRel)             { $svc['logo'] = $LogoRel }
    if ($Service.Description) { $svc['description'] = $Service.Description }

    $insts = @($svc['installations'] | Where-Object { $null -ne $_ })
    $own = $null
    foreach ($x in $insts) { if ($x -is [System.Collections.IDictionary] -and [string]$x['key'] -ceq $Installation.Key) { $own = $x; break } }
    if ($null -eq $own) {
        $own = [ordered]@{ key = $Installation.Key }
        $insts += , $own
    }
    $own['name'] = $Installation.Name
    $own['url']  = $Installation.Url
    # local_url (seit A5): nur wenn angegeben (DMS); sonst bleibt ein vorhandener Wert
    if ($Installation.PSObject.Properties['LocalUrl'] -and $Installation.LocalUrl) { $own['local_url'] = [string]$Installation.LocalUrl }
    # extern_url (7.13, externe Adresse): $null = unbekannt, nicht anfassen; '' = entfernen
    if ($Installation.PSObject.Properties['ExternUrl'] -and $null -ne $Installation.ExternUrl) {
        if ([string]$Installation.ExternUrl) { $own['extern_url'] = [string]$Installation.ExternUrl }
        elseif ($own.Contains('extern_url')) { $own.Remove('extern_url') }
    }
    # dms_braucht (F2, Vorlage v3.19.1): Liste aus info; $null = nicht anfassen (info nicht lesbar),
    # Action remove = Programm kennt es nicht (aelterer Stand), set = Liste (auch leer) eintragen
    if ($Installation.PSObject.Properties['DmsNeeds'] -and $null -ne $Installation.DmsNeeds) {
        $dn = $Installation.DmsNeeds
        if ($dn.Action -eq 'set') {
            $own['dms_braucht'] = @(foreach ($e in @($dn.List)) { [ordered]@{ faehigkeit = [string]$e.faehigkeit; grund = [string]$e.grund } })
        } elseif ($dn.Action -eq 'remove' -and $own.Contains('dms_braucht')) { $own.Remove('dms_braucht') }
    }
    # "installations" ans Ende des Dienst-Eintrags, wie im Beispiel der Vorlage
    if ($svc.Contains('installations')) { $svc.Remove('installations') }
    $svc['installations'] = $insts
    $Tree['services'] = $services
    return $Tree
}

<#
 Regeln aus docs/03 pruefen, bevor geschrieben wird. Liefert Fehler (dann
 nicht schreiben) und Hinweise (z. B. fehlende Logo-Datei eines anderen Dienstes).
#>
function Test-ServicesJsonRules {
    param([Parameter(Mandatory)]$Tree, [Parameter(Mandatory)][string]$BaseDir)
    $errors = New-Object System.Collections.Generic.List[string]
    $hints  = New-Object System.Collections.Generic.List[string]
    $tones  = @('info', 'success', 'warning', 'danger', 'primary', 'purple', 'amber', 'muted', 'neutral')
    if ([string]$Tree['format'] -ne [string]$script:FormatVersion) { $errors.Add('format muss 1 sein.') }
    $services = @($Tree['services'])
    if ($services.Count -eq 0) { $errors.Add('services ist leer.') }
    $seen = @{}
    $i = 0
    foreach ($s in $services) {
        $w = "services[$i]"; $i++
        if ($s -isnot [System.Collections.IDictionary]) { $errors.Add("$w ist kein Objekt."); continue }
        $key = [string]$s['key']
        if (-not (Test-ServiceKey $key)) { $errors.Add("$w.key '$key' ist ungültig (a-z, 0-9, _ und -, max. 64)."); continue }
        if ($seen.ContainsKey($key)) { $errors.Add("Dienst '$key' kommt doppelt vor.") }
        $seen[$key] = $true
        if ($s['name'] -isnot [string] -or ([string]$s['name']).Trim() -eq '') { $errors.Add("$w ('$key'): name fehlt.") }
        if ($null -ne $s['tone'] -and $tones -cnotcontains [string]$s['tone']) { $errors.Add("$w ('$key'): tone '$($s['tone'])' ist ungültig.") }
        if ($null -ne $s['logo'] -and [string]$s['logo'] -ne '') {
            $logo = ([string]$s['logo']).Replace('\', '/')
            if ($logo -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*\.(svg|png|webp|jpe?g)$') {
                $errors.Add("$w ('$key'): logo '$logo' ist ungültig (svg/png/webp/jpg, relativ, Datei- und Ordnernamen ohne Leerzeichen).")
            } else {
                $file = Join-Path $BaseDir ($logo.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
                if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { $hints.Add("Logo von '$key' fehlt: $file (der App-Switcher zeigt das Icon).") }
                elseif ((Get-Item -LiteralPath $file).Length -gt 1048576) { $errors.Add("Logo von '$key' ist größer als 1 MB.") }
            }
        }
        $insts = @($s['installations'])
        if ($insts.Count -eq 0) { $errors.Add("$w ('$key'): installations ist leer.") }
        $seenInst = @{}
        $j = 0
        foreach ($x in $insts) {
            $wi = "$w.installations[$j]"; $j++
            if ($x -isnot [System.Collections.IDictionary]) { $errors.Add("$wi ist kein Objekt."); continue }
            $ik = [string]$x['key']
            if (-not (Test-ServiceKey $ik)) { $errors.Add("$wi ('$key'): key '$ik' ist ungültig."); continue }
            if ($seenInst.ContainsKey($ik)) { $errors.Add("Installation '$ik' kommt in '$key' doppelt vor.") }
            $seenInst[$ik] = $true
            if ([string]$x['url'] -notmatch '^https?://[^\s/]+[^\s]*$') { $errors.Add("$wi ('$key/$ik'): url muss mit http:// oder https:// beginnen und darf keine Leerzeichen enthalten.") }
        }
    }
    return [pscustomobject]@{ Errors = $errors.ToArray(); Hints = $hints.ToArray() }
}

function Read-ServicesJson {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { $raw = $raw.Substring(1) }
    return (ConvertTo-OrderedTree ($raw | ConvertFrom-Json))
}

# Erst <datei>.neu schreiben, dann ersetzen - die Anwendungen lesen die Datei
# bei jedem Seitenaufbau und sollen nie eine halbe Datei sehen.
function Write-FileAtomic {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][byte[]]$Bytes)
    $neu = $Path + '.neu'
    [System.IO.File]::WriteAllBytes($neu, $Bytes)
    # [NullString]::Value: $null kaeme bei einem .NET-String-Parameter als "" an
    if (Test-Path -LiteralPath $Path) { [System.IO.File]::Replace($neu, $Path, [NullString]::Value) }
    else { [System.IO.File]::Move($neu, $Path) }
}

function ConvertTo-ServicesJsonText {
    param([Parameter(Mandatory)]$Tree)
    # -InputObject statt Pipeline: sonst wuerde eine Liste aufgefaltet
    # Tiefe 8: services -> Dienst -> installations -> Installation -> dms_braucht -> Eintrag (F2)
    return (ConvertTo-Json -InputObject $Tree -Depth 8)
}

<#
 services.json fuer eine Installation ergaenzen/angleichen. Logo nach
 <Ordner der services.json>\logos\<dienst>.<ext>. Bei einem Regelverstoss
 wird nichts geschrieben. Liefert @{ Ok; Text; Hints }.
#>
function Update-ServicesJson {
    param([Parameter(Mandatory)]$Plan)
    $inst = $Plan.Inst
    $path = $Plan.ServicesJson
    $base = Split-Path -Parent $path
    $hints = New-Object System.Collections.Generic.List[string]

    $tree = $null
    try { $tree = Read-ServicesJson -Path $path }
    catch { return [pscustomobject]@{ Ok = $false; Text = "services.json ist kein gültiges JSON und wird nicht verändert: $($_.Exception.Message)"; Hints = @() } }
    $before = Get-ServicesEntry -Tree $tree -ServiceKey $inst.Service.Key -InstKey $inst.Key
    if ($before.Found -and $before.Url -ne $inst.Url) { $hints.Add("url in der services.json war '$($before.Url)' - angeglichen an '$($inst.Url)' (app.url).") }

    $logoRel = ''
    if ($inst.Service.Logo.Bytes) {
        $logoDir = Join-Path $base 'logos'
        if (-not (Test-Path -LiteralPath $logoDir)) { New-Item -ItemType Directory -Path $logoDir -Force | Out-Null }
        $logoRel = 'logos/' + $inst.Service.Key + '.' + $inst.Service.Logo.Ext
        $logoFile = Join-Path $logoDir ($inst.Service.Key + '.' + $inst.Service.Logo.Ext)
        $same = $false
        if (Test-Path -LiteralPath $logoFile) {
            $old = [System.IO.File]::ReadAllBytes($logoFile)
            $same = ([Convert]::ToBase64String($old) -eq [Convert]::ToBase64String($inst.Service.Logo.Bytes))
        }
        if (-not $same) { Write-FileAtomic -Path $logoFile -Bytes $inst.Service.Logo.Bytes; Write-Log "Logo abgelegt: $logoFile" 'Ok' }
        else { Write-Log "Logo unverändert: $logoFile" }
    } elseif ($inst.Service.Logo.Error) {
        $hints.Add($inst.Service.Logo.Error)
    }

    try {
        $localUrl = if ($Plan.DmsRole -eq 'provider' -and $inst.Port -gt 0) { "http://localhost:$($inst.Port)/" } else { '' }
        $ext = Get-ExternState -ExternHost $(if ($inst.Instance) { $inst.Instance.ExternHost } else { $null }) -AppUrl $inst.Url
        if ($ext.Known -and -not $ext.Ok) { $hints.Add($ext.Text) }
        $dmsNeeds = ConvertTo-DmsNeeds -Info (Get-ProgramInfo -Plan $Plan)
        if ($dmsNeeds) {
            foreach ($h in $dmsNeeds.Hints) { $hints.Add($h) }
            if ($dmsNeeds.Action -eq 'set') { Write-Log ('dms_braucht: ' + $(if (@($dmsNeeds.List).Count) { (@($dmsNeeds.List | ForEach-Object { $_.faehigkeit }) -join ', ') } else { 'keine' })) }
            if ($script:Result -is [hashtable]) { $script:Result.DmsNeeds = $dmsNeeds }
        }
        $tree = Merge-ServicesJson -Tree $tree -Service $inst.Service -LogoRel $logoRel `
            -Installation ([pscustomobject]@{ Key = $inst.Key; Name = $inst.Name; Url = $inst.Url; LocalUrl = $localUrl; ExternUrl = $ext.Url; DmsNeeds = $dmsNeeds })
        # Programm mit Anmeldung ueber das DMS: dessen local_url nachtragen, falls sie fehlt
        if ($Plan.DmsRole -eq 'dms' -and $Plan.Dms -and $Plan.Dms.Port -gt 0) {
            if (Set-ServicesLocalUrl -Tree $tree -ServiceKey $Plan.Dms.ServiceKey -InstKey $Plan.Dms.Key -LocalUrl ("http://localhost:{0}/" -f $Plan.Dms.Port)) {
                $hints.Add(("local_url des DMS {0} nachgetragen: http://localhost:{1}/" -f $Plan.Dms.Ordner, $Plan.Dms.Port))
            }
        }
    } catch {
        return [pscustomobject]@{ Ok = $false; Text = $_.Exception.Message; Hints = $hints.ToArray() }
    }
    $rules = Test-ServicesJsonRules -Tree $tree -BaseDir $base
    foreach ($h in $rules.Hints) { $hints.Add($h) }
    if ($rules.Errors.Count -gt 0) {
        return [pscustomobject]@{ Ok = $false; Text = ('services.json wird nicht geschrieben: ' + ($rules.Errors -join ' | ')); Hints = $hints.ToArray() }
    }
    $text = ConvertTo-ServicesJsonText -Tree $tree
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($text)
    Write-FileAtomic -Path $path -Bytes $bytes
    return [pscustomobject]@{ Ok = $true; Text = "services.json: $($inst.Service.Key)/$($inst.Key) eingetragen ($path)"; Hints = $hints.ToArray() }
}

# Vorhandene Mandanten-Schluessel aus der services.json: key -> Namen + Dienste
function Get-KnownTenants {
    param([string]$Path)
    $map = @{}
    try { $tree = Read-ServicesJson -Path $Path } catch { return $map }
    if ($null -eq $tree) { return $map }
    foreach ($s in @($tree['services'])) {
        if ($s -isnot [System.Collections.IDictionary]) { continue }
        foreach ($x in @($s['installations'])) {
            if ($x -isnot [System.Collections.IDictionary]) { continue }
            $k = [string]$x['key']
            if (-not $map.ContainsKey($k)) { $map[$k] = [pscustomobject]@{ Key = $k; Name = [string]$x['name']; Services = @() } }
            $map[$k].Services += [string]$s['key']
        }
    }
    return $map
}

# ==============================================================================
#  7) IIS: Anwendungspool, Website, Upload-Grenze, Portpruefung
# ==============================================================================

<#
 Liest die vorhandenen Websites über "appcmd list site":
   SITE "Default Web Site" (id:1,bindings:http/*:80:,state:Started)
#>
function Get-IisSites {
    if (-not (Test-Path -LiteralPath $script:AppCmd)) { return @() }
    $r = Invoke-AppCmd @('list', 'site')
    $sites = New-Object System.Collections.Generic.List[object]
    foreach ($line in $r.Lines) {
        if ($line -match '^SITE\s+"(.*)"\s+\(id:(\d+),bindings:(.*),state:([^,)]*)\)') {
            $sites.Add([pscustomobject]@{ Name = $Matches[1]; Id = [int]$Matches[2]; Bindings = $Matches[3]; State = $Matches[4] })
        }
    }
    return $sites.ToArray()
}

# Physischer Pfad des Stammverzeichnisses einer Website (oder $null)
function Get-IisSitePath {
    param([Parameter(Mandatory)][string]$Name)
    $r = Invoke-AppCmd @('list', 'vdir', "/app.name:$Name/")
    foreach ($line in $r.Lines) {
        if ($line -match 'physicalPath:(.+?)\)\s*$') { return [System.Environment]::ExpandEnvironmentVariables($Matches[1]).TrimEnd('\') }
    }
    return $null
}

function Test-AppPoolExists {
    param([Parameter(Mandatory)][string]$Name)
    $r = Invoke-AppCmd @('list', 'apppool', "/name:$Name")
    return (@($r.Lines | Where-Object { $_ -match '^APPPOOL\s+"' }).Count -gt 0)
}

# Anwendungen, die einen App-Pool nutzen (z. B. "olaf/", "Default Web Site/")
function Get-AppPoolApps {
    param([Parameter(Mandatory)][string]$Name)
    $r = Invoke-AppCmd @('list', 'app', "/apppool.name:$Name")
    return @($r.Lines | ForEach-Object { if ($_ -match '^APP\s+"([^"]+)"') { $Matches[1] } })
}

function Test-TcpPortInUse {
    param([Parameter(Mandatory)][int]$Port)
    try {
        foreach ($l in [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()) {
            if ($l.Port -eq $Port) { return $true }
        }
    } catch { }
    return $false
}

function Test-UrlRewriteInstalled {
    if (Test-Path -LiteralPath (Join-Path $env:windir 'system32\inetsrv\rewrite.dll')) { return $true }
    $r = Invoke-AppCmd @('list', 'config', '-section:system.webServer/globalModules')
    return ($r.Output -match 'RewriteModule')
}

function Test-WebDavInstalled {
    return (Test-Path -LiteralPath (Join-Path $env:windir 'system32\inetsrv\webdav.dll'))
}

<#
 Upload-Grenze der Website (requestLimits.maxAllowedContentLength, Bytes).
 Ohne Audio-Grenze (Vorlage vor CONFIG_VERSION 6) wie bisher: uploads.max_mb
 + 1 MB fuer den Rahmen einer multipart-Anfrage. Mit uploads.audio_max_mb (D5):
 max(max_mb, audio_max_mb) * 1 MiB + 10 MiB (300 MB -> 325 058 560).
#>
function Get-UploadLimitBytes {
    param([Parameter(Mandatory)][int]$MaxMb, $AudioMaxMb = $null, [int]$MinMb = 0)
    if ($null -eq $AudioMaxMb -and $MinMb -le 0) { return [long](($MaxMb + 1) * 1048576) }
    $mb = [math]::Max($MaxMb, $MinMb)
    if ($null -ne $AudioMaxMb) { $mb = [math]::Max($mb, [int]$AudioMaxMb) }
    return ([long]$mb * 1048576 + 10485760)
}

# Protokollzeile zur Upload-Grenze der Website (eigene Funktion fuer die Tests)
function Format-UploadLimitLog {
    param([long]$Bytes, [int]$MaxMb, $AudioMaxMb = $null, [int]$MinMb = 0, [bool]$KeptHigher = $false)
    $extra = ''
    if ($null -ne $AudioMaxMb) { $extra += ", uploads.audio_max_mb = $AudioMaxMb" }
    if ($MinMb -gt 0) { $extra += ", Mindestwert $MinMb MB" }
    if ($KeptHigher) { $extra += ', hoeherer Wert der Website bleibt' }
    return ("Upload-Grenze der Website: {0} Bytes ({1} MB, uploads.max_mb = {2}{3})" -f $Bytes, [math]::Floor($Bytes / 1MB), $MaxMb, $extra)
}

# Groesste Anfrage, die PHP annehmen muss (MB): max(anfrageMinMb, max_mb, audio_max_mb)
function Get-UploadNeedMb {
    param([Parameter(Mandatory)][int]$MaxMb, $AudioMaxMb = $null, [int]$MinMb = 0)
    $mb = [math]::Max($MaxMb, $MinMb)
    if ($null -ne $AudioMaxMb) { $mb = [math]::Max($mb, [int]$AudioMaxMb) }
    return [int]$mb
}

<#
 FastCGI (KI ueber das DMS): werner und die Programme warten bis 930 s auf
 einen KI-Aufruf, deshalb activityTimeout/requestTimeout >= 960 s. IIS kennt
 die Werte nur je FastCGI-Anwendung (fullPath + arguments), sie gelten fuer
 alle Websites dieser php-cgi.exe - deshalb setzt sie WIPP global, SNAIL
 prueft nur ("Pruefen"). IIS-Standard ohne Eintrag: 30 / 90 s.
#>
$script:FastCgiMinTimeout = 960

# Attribute aller <add .../>-Elemente aus der Ausgabe von "appcmd list config"
function ConvertFrom-AppCmdAdds {
    param([string]$Text)
    $list = New-Object System.Collections.Generic.List[hashtable]
    foreach ($m in [regex]::Matches([string]$Text, '<(?:add|application)\s+([^>]*?)/?>', 'IgnoreCase')) {
        $h = @{}
        foreach ($a in [regex]::Matches($m.Groups[1].Value, '([A-Za-z]+)="([^"]*)"')) { $h[$a.Groups[1].Value] = $a.Groups[2].Value }
        $list.Add($h)
    }
    return $list.ToArray()
}

# Zeitlimits der FastCGI-Anwendung (fehlt das Attribut: IIS-Standard)
function Get-FastCgiTimeouts {
    param([string]$FastCgiText, [Parameter(Mandatory)][string]$FullPath, [string]$Arguments = '')
    foreach ($a in @(ConvertFrom-AppCmdAdds $FastCgiText)) {
        if (-not $a.ContainsKey('fullPath') -or $a['fullPath'] -ine $FullPath) { continue }
        $args0 = if ($a.ContainsKey('arguments')) { $a['arguments'] } else { '' }
        if ($args0 -ne $Arguments) { continue }
        return [pscustomobject]@{
            Activity = $(if ($a.ContainsKey('activityTimeout')) { [int]$a['activityTimeout'] } else { 30 })
            Request  = $(if ($a.ContainsKey('requestTimeout')) { [int]$a['requestTimeout'] } else { 90 })
        }
    }
    return $null
}

# Hinweis fuer "Pruefen": Zeitlimits der FastCGI-Anwendung von php-cgi.exe neben
# php.exe (ohne Argumente, wie WIPP sie anlegt) unter dem Mindestwert?
function Get-FastCgiTimeoutCheck {
    param([string]$FastCgiText, [Parameter(Mandatory)][string]$PhpExe, [int]$Seconds = $script:FastCgiMinTimeout)
    # String statt Split-Path: gleiches Ergebnis unter Windows, und die Tests laufen unter Linux
    $pos = $PhpExe.LastIndexOfAny([char[]]@('\', '/'))
    $cgi = if ($pos -ge 0) { $PhpExe.Substring(0, $pos + 1) + 'php-cgi.exe' } else { 'php-cgi.exe' }
    $t = Get-FastCgiTimeouts -FastCgiText $FastCgiText -FullPath $cgi
    if (-not $t) { return [pscustomobject]@{ Level = 'Info'; Text = "Keine FastCGI-Anwendung fuer $cgi gefunden - Zeitlimits nicht geprueft (WIPP legt sie an)." } }
    $txt = "FastCGI $cgi`: activityTimeout $($t.Activity) s, requestTimeout $($t.Request) s"
    if ($t.Activity -lt $Seconds -or $t.Request -lt $Seconds) {
        return [pscustomobject]@{ Level = 'Warn'; Text = "$txt - fuer KI ueber das DMS mindestens $Seconds s (setzt WIPP global; sonst brechen lange KI-Aufrufe ab)." }
    }
    return [pscustomobject]@{ Level = 'Ok'; Text = "$txt (>= $Seconds s)." }
}

<#
 Audio-Grenze einer Installation in MB oder $null (Rueckfall: die Vorlage
 kennt uploads.audio_max_mb nicht). Kennt sie ihn, gilt der Wert der
 vorhandenen config.php, sonst der aus info, sonst der der config.example.php
 (den SNAIL bei Neuinstallation bzw. Nachtragen schreibt).
#>
function Get-PlanAudioMaxMb {
    param([Parameter(Mandatory)]$Plan)
    if ($null -eq $Plan.TemplateAudioMaxMb) { return $null }
    $cfg = $Plan.ExistingConfig
    if ($cfg -and $cfg.uploads -and $null -ne $cfg.uploads.audio_max_mb) {
        $n = 0
        if ([int]::TryParse([string]$cfg.uploads.audio_max_mb, [ref]$n) -and $n -gt 0) { return $n }
    }
    if ($Plan.Inst -and $Plan.Inst.Instance -and $null -ne $Plan.Inst.Instance.UploadsAudioMaxMb) { return [int]$Plan.Inst.Instance.UploadsAudioMaxMb }
    return [int]$Plan.TemplateAudioMaxMb
}

# uploads.audio_max_mb der config.example.php (MB) oder $null, wenn der Schluessel
# fehlt; ein ungueltiger Wert ergibt den Standard 300
function Get-ExampleAudioMaxMb {
    param([Parameter(Mandatory)][string]$ExampleFile, [string]$PhpExe)
    if (-not (Test-Path -LiteralPath $ExampleFile)) { return $null }
    if (-not (Test-ConfigTemplateKey -ExampleFile $ExampleFile -Key 'uploads.audio_max_mb')) { return $null }
    if ($PhpExe) {
        try {
            $code = '$c = require $argv[1]; $v = is_array($c) ? ($c["uploads"]["audio_max_mb"] ?? null) : null; echo json_encode(["v" => (is_int($v) && $v > 0) ? $v : null]);'
            $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @('-r', $code, $ExampleFile)) -Utf8Output -TimeoutSec 60
            $pos = $r.Output.IndexOf('{')
            if ($r.ExitCode -eq 0 -and $pos -ge 0) { $j = $r.Output.Substring($pos) | ConvertFrom-Json; if ($null -ne $j.v) { return [int]$j.v } }
        } catch { }
    }
    return $script:AudioMaxMbDefault
}

<#
 Kaltstart vermeiden (SNAIL 7.12): nach 20 min Leerlauf beendete IIS bisher den
 Worker (App-Pool idleTimeout), die erste Seite brauchte dann ~5 s. Je Programm:
   - App-Pool: idleTimeout 0, startMode AlwaysRunning, kein periodisches
     Recycling nach Laufzeit, dafuer genau ein fester Zeitpunkt nachts
     (03:MM, MM aus dem Ordnernamen - je Programm versetzt, stabil)
   - Website: preloadEnabled, Application Initialization mit Aufwaerm-URL
     (applicationHost.config per appcmd, nicht public\web.config)
 Global (FastCGI idleTimeout/instanceMaxRequests, OPcache in der php.ini,
 IIS-Feature Application Initialization) setzt WIPP; SNAIL prueft nur.
#>
# Aufwaerm-URL: GET /aufwaermen (Vorlage ab 1.64, NO_SESSION, schreibt nichts, laedt das
# ganze Programm in den OPcache); aeltere Staende kennen sie nicht -> /login
$script:WarmupPath = '/aufwaermen'
$script:WarmupFallback = '/login'
function Get-WarmupPath {
    param([string]$ProgDir)
    $routes = if ($ProgDir) { Join-Path (Join-Path $ProgDir 'config') 'routes.php' } else { '' }
    # Vorlage: 'GET /aufwaermen' => [...] (Methode und Pfad in einem Schluessel; 7.12.3 suchte nur '/aufwaermen')
    if ($routes -and (Test-Path -LiteralPath $routes -PathType Leaf) -and ([System.IO.File]::ReadAllText($routes) -match "['""](?:GET\s+)?/aufwaermen['""]")) { return $script:WarmupPath }
    return $script:WarmupFallback
}
$script:FastCgiWant = @{ IdleTimeout = 3600; InstanceMaxRequests = 10000 }
$script:OpcacheWant = [ordered]@{
    'opcache.enable' = 1; 'opcache.memory_consumption' = 256; 'opcache.max_accelerated_files' = 20000
    'opcache.validate_timestamps' = 1; 'opcache.revalidate_freq' = 60; 'realpath_cache_size' = '4096K'; 'realpath_cache_ttl' = 600
}

# Fester Recycling-Zeitpunkt je Programm: 03:MM:00, MM = Summe der Zeichen des Ordnernamens mod 60
function Get-RecycleTime {
    param([Parameter(Mandatory)][string]$Ordner)
    $sum = 0
    foreach ($c in $Ordner.ToLowerInvariant().ToCharArray()) { $sum += [int]$c }
    return ('03:{0:D2}:00' -f ($sum % 60))
}

# Eintraege recycling.periodicRestart.schedule aus "appcmd list apppool <name> /config:*"
function Get-AppPoolScheduleValues {
    param([string]$Text)
    $m = [regex]::Match([string]$Text, '<schedule>(.*?)</schedule>', 'Singleline')
    if (-not $m.Success) { return @() }
    return @([regex]::Matches($m.Groups[1].Value, '<add\s+value="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
}

# appcmd-Argumente, damit genau der gewuenschte Zeitpunkt im Zeitplan steht
<#
 Zeitplan aus "appcmd list config -section:system.applicationHost/applicationPools"
 (nur ausdruecklich gesetzte Werte, ohne IIS-Vorgaben): Pool = Eintraege direkt am
 App-Pool, Defaults = Eintraege unter applicationPoolDefaults (erbt jeder Pool).
 "/config:*" am Pool zeigt dagegen die wirksame Liste inklusive geerbter
 Eintraege - die lassen sich am Pool nicht entfernen (7.12: "Angefordertes
 Auflistungselement kann nicht gefunden werden").
#>
function Get-PoolScheduleConfig {
    param([string]$Text, [Parameter(Mandatory)][string]$Pool)
    $res = [pscustomobject]@{ Pool = @(); Defaults = @() }
    $x = $null
    try { $x = [xml][string]$Text } catch { return $res }
    $root = $x.SelectSingleNode('//applicationPools')
    if (-not $root) { return $res }
    $res.Defaults = @($root.SelectNodes('applicationPoolDefaults/recycling/periodicRestart/schedule/add') | ForEach-Object { $_.GetAttribute('value') })
    foreach ($a in @($root.SelectNodes('add'))) {
        if ($a.GetAttribute('name') -ieq $Pool) {
            $res.Pool = @($a.SelectNodes('recycling/periodicRestart/schedule/add') | ForEach-Object { $_.GetAttribute('value') })
        }
    }
    return $res
}

# appcmd-Argumente (Abschnitt applicationPools in der applicationHost.config), damit am
# Pool genau der gewuenschte Zeitpunkt steht; entfernt nur, was am Pool selbst steht
function Get-ScheduleEditArgs {
    param([Parameter(Mandatory)][string]$Pool, $Current = @(), [Parameter(Mandatory)][string]$Want)
    $sec = '-section:system.applicationHost/applicationPools'
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($v in @($Current)) {
        if ($v -and $v -ne $Want) { $list.Add(@('set', 'config', $sec, "/-[name='$Pool'].recycling.periodicRestart.schedule.[value='$v']", '/commit:apphost')) }
    }
    if (@($Current) -notcontains $Want) { $list.Add(@('set', 'config', $sec, "/+[name='$Pool'].recycling.periodicRestart.schedule.[value='$Want']", '/commit:apphost')) }
    return $list.ToArray()
}

# Recycling-Zeitplan setzen; liefert Hinweise statt abzubrechen (der Rest des Schritts laeuft weiter)
function Set-PoolSchedule {
    param([Parameter(Mandatory)][string]$Pool, [Parameter(Mandatory)][string]$Want)
    $hints = New-Object System.Collections.Generic.List[string]
    $cfg = Get-PoolScheduleConfig -Text ((Invoke-AppCmd @('list', 'config', '-section:system.applicationHost/applicationPools')).Lines -join "`n") -Pool $Pool
    foreach ($a in @(Get-ScheduleEditArgs -Pool $Pool -Current $cfg.Pool -Want $Want)) {
        $r = Invoke-AppCmd $a
        if ($r.ExitCode -ne 0) {
            if ($a[3] -like '/-*') { Write-Log "Recycling-Zeitpunkt nicht entfernt ($($a[3])): $($r.Output)" 'Warn' }
            else { $hints.Add("Recycling-Zeitplan von App-Pool '$Pool' konnte nicht gesetzt werden: $($r.Output)") }
        }
    }
    $eff = @(Get-AppPoolScheduleValues ((Invoke-AppCmd @('list', 'apppool', $Pool, '/config:*')).Lines -join "`n"))
    if ($eff -notcontains $Want) {
        if ($hints.Count -eq 0) { $hints.Add("Recycling-Zeitplan von App-Pool '$Pool' enthaelt $Want nicht (gelesen: $(if ($eff.Count) { $eff -join ', ' } else { 'leer' })).") }
    } else {
        $other = @($eff | Where-Object { $_ -ne $Want })
        if ($other.Count -gt 0) {
            $src = if (@($cfg.Defaults | Where-Object { $other -contains $_ }).Count -gt 0) { ' - geerbt aus applicationPoolDefaults (gilt fuer alle Pools, SNAIL aendert es nicht)' } else { '' }
            $hints.Add("App-Pool '$Pool' recycelt zusaetzlich um $($other -join ', ')$src.")
        }
    }
    return $hints.ToArray()
}

# Hinweis fuer "Pruefen": stehen die Kaltstart-Werte am App-Pool? ($null = Pool gibt es noch nicht)
function Get-AppPoolWarmCheck {
    param([string]$Text, [Parameter(Mandatory)][string]$Want)
    $head = [regex]::Match([string]$Text, '<add\s+name="[^"]*"([^>]*)>')
    if (-not $head.Success) { return $null }
    $start = [regex]::Match($head.Groups[1].Value, 'startMode="([^"]*)"')
    $start = if ($start.Success) { $start.Groups[1].Value } else { 'OnDemand' }
    $idle = [regex]::Match([string]$Text, '<processModel\b[^>]*\bidleTimeout="([^"]*)"')
    $idle = if ($idle.Success) { $idle.Groups[1].Value } else { '00:20:00' }
    $time = [regex]::Match([string]$Text, '<periodicRestart\b[^>]*\btime="([^"]*)"')
    $time = if ($time.Success) { $time.Groups[1].Value } else { '1.05:00:00' }
    $sched = @(Get-AppPoolScheduleValues $Text)
    $bad = @()
    if ($start -ne 'AlwaysRunning') { $bad += "startMode $start" }
    if ($idle -ne '00:00:00') { $bad += "Leerlauf-Ende nach $idle" }
    if ($time -ne '00:00:00') { $bad += "Recycling nach Laufzeit $time" }
    if ($sched.Count -ne 1 -or $sched[0] -ne $Want) { $bad += "Recycling-Zeitplan $(if ($sched.Count) { $sched -join ', ' } else { '(leer)' })" }
    if ($bad.Count -gt 0) { return [pscustomobject]@{ Level = 'Warn'; Text = "App-Pool: $($bad -join ', ') - Einrichten/Aktualisieren setzt AlwaysRunning, kein Leerlauf-Ende, Recycling taeglich um $($Want.Substring(0, 5))." } }
    return [pscustomobject]@{ Level = 'Ok'; Text = "App-Pool immer an, kein Leerlauf-Ende, Recycling taeglich um $($Want.Substring(0, 5))." }
}

# initializationPage-Eintraege aus "appcmd list config <site> -section:system.webServer/applicationInitialization"
function Get-AppInitPages {
    param([string]$Text)
    return @([regex]::Matches([string]$Text, 'initializationPage="([^"]*)"') | ForEach-Object { $_.Groups[1].Value })
}

<#
 $Current = Seiten, die an der Website selbst stehen (wirksame Liste ohne die vom
 Server geerbten - die lassen sich an der Website nicht entfernen, 7.12.1:
 "Angefordertes Auflistungselement kann nicht gefunden werden"); $Effective = wirksame
 Liste (steht die Seite schon, auch geerbt, wird nichts hinzugefuegt)
#>
function Get-AppInitEditArgs {
    param([Parameter(Mandatory)][string]$Site, $Current = @(), [Parameter(Mandatory)][string]$Want, $Effective = $null)
    $sec = '-section:system.webServer/applicationInitialization'
    $eff = if ($null -ne $Effective) { @($Effective) } else { @($Current) }
    $list = New-Object System.Collections.Generic.List[object]
    $list.Add(@('set', 'config', $Site, $sec, '/doAppInitAfterRestart:true', '/commit:apphost'))
    foreach ($v in @($Current)) {
        if ($v -and $v -ne $Want) { $list.Add(@('set', 'config', $Site, $sec, "/-[initializationPage='$v']", '/commit:apphost')) }
    }
    if ($eff -notcontains $Want) { $list.Add(@('set', 'config', $Site, $sec, "/+[initializationPage='$Want']", '/commit:apphost')) }
    return $list.ToArray()
}

# Application Initialization der Website setzen; Fehler werden zu Hinweisen (nicht fatal)
function Set-SiteAppInit {
    param([Parameter(Mandatory)][string]$Site, [Parameter(Mandatory)][string]$Want)
    $sec = '-section:system.webServer/applicationInitialization'
    $hints = New-Object System.Collections.Generic.List[string]
    $eff = @(Get-AppInitPages ((Invoke-AppCmd @('list', 'config', $Site, $sec)).Lines -join "`n"))
    $srv = @(Get-AppInitPages ((Invoke-AppCmd @('list', 'config', $sec)).Lines -join "`n"))
    $own = @($eff | Where-Object { $srv -notcontains $_ })
    foreach ($a in @(Get-AppInitEditArgs -Site $Site -Current $own -Want $Want -Effective $eff)) {
        $r = Invoke-AppCmd $a
        if ($r.ExitCode -ne 0) {
            $what = $a[4]
            if ($what -like '/-*') { Write-Log "Aufwaerm-Seite nicht entfernt (appcmd set config $Site ... $what): $($r.Output)" 'Warn' }
            else { $hints.Add("Application Initialization der Website '$Site' ($what): $($r.Output)") }
        }
    }
    $after = @(Get-AppInitPages ((Invoke-AppCmd @('list', 'config', $Site, $sec)).Lines -join "`n"))
    if ($after -notcontains $Want) {
        if ($hints.Count -eq 0) { $hints.Add("Aufwaerm-Seite $Want fehlt an der Website '$Site' (gelesen: $(if ($after.Count) { $after -join ', ' } else { 'leer' })).") }
        $hints.Add("Von Hand: appcmd set config $Site $sec /+[initializationPage='$Want'] /commit:apphost")
    } else {
        $other = @($after | Where-Object { $_ -ne $Want })
        if ($other.Count -gt 0) { $hints.Add("Website '$Site' ruft beim Start zusaetzlich $($other -join ', ') auf$(if (@($srv | Where-Object { $other -contains $_ }).Count) { ' (geerbt aus der Serverebene, SNAIL aendert sie nicht)' })).") }
    }
    return $hints.ToArray()
}

# IIS-Feature Application Initialization vorhanden? (Modul warmup.dll)
function Test-AppInitInstalled {
    return (Test-Path -LiteralPath (Join-Path $env:windir 'System32\inetsrv\warmup.dll'))
}

# Schritt "Kaltstart vermeiden" (nicht fatal); liefert Hinweise fuer "Fertig"
function Set-ProjectWarmup {
    param([Parameter(Mandatory)]$Plan)
    $name = $Plan.Ordner
    $hints = New-Object System.Collections.Generic.List[string]
    $want = Get-RecycleTime -Ordner $name
    $r = Invoke-AppCmd @('set', 'apppool', "/apppool.name:$name", '/processModel.idleTimeout:00:00:00', '/startMode:AlwaysRunning', '/recycling.periodicRestart.time:00:00:00')
    if ($r.ExitCode -ne 0) { throw "App-Pool (Leerlauf/Start) konnte nicht eingestellt werden: $($r.Output)" }
    $sh = @(Set-PoolSchedule -Pool $name -Want $want)
    foreach ($h in $sh) { $hints.Add($h) }
    if ($sh.Count -eq 0) { Write-Log ("App-Pool '{0}': kein Beenden im Leerlauf, startMode AlwaysRunning, Recycling nur noch taeglich um {1}." -f $name, $want.Substring(0, 5)) 'Ok' }
    else { Write-Log ("App-Pool '{0}': kein Beenden im Leerlauf, startMode AlwaysRunning, kein Recycling nach Laufzeit." -f $name) 'Ok' }
    $r = Invoke-AppCmd @('set', 'site', "/site.name:$name", '/applicationDefaults.preloadEnabled:true')
    if ($r.ExitCode -ne 0) { throw "preloadEnabled der Website konnte nicht gesetzt werden: $($r.Output)" }
    $r = Invoke-AppCmd @('set', 'app', "$name/", '/preloadEnabled:true')
    if ($r.ExitCode -ne 0) { throw "preloadEnabled der Anwendung konnte nicht gesetzt werden: $($r.Output)" }
    if (-not (Test-AppInitInstalled)) {
        $hints.Add('IIS-Feature Application Initialization fehlt (warmup.dll) - preloadEnabled bleibt ohne Wirkung, die erste Seite nach einem Neustart ist langsam. WIPP (ab 1.11.4) installiert es (Feature IIS-ApplicationInit) - WIPP erneut laufen lassen.')
    } else {
        $warmUrl = Get-WarmupPath -ProgDir $Plan.ProgDir
        $ah = @(Set-SiteAppInit -Site $name -Want $warmUrl)
        foreach ($h in $ah) { $hints.Add($h) }
        if ($ah.Count -eq 0) { Write-Log ("Website '{0}': preloadEnabled, Aufwaermen ueber {1} nach jedem Start." -f $name, $warmUrl) 'Ok' }
    }
    return $hints.ToArray()
}

# FastCGI-Anwendungen mit Attributen und Umgebungsvariablen (appcmd list config -section:system.webServer/fastCgi)
function Get-FastCgiApps {
    param([string]$Text)
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($m in [regex]::Matches([string]$Text, '<application\s+([^>]*?)(/>|>(.*?)</application>)', 'Singleline')) {
        $h = @{}
        foreach ($a in [regex]::Matches($m.Groups[1].Value, '([A-Za-z]+)="([^"]*)"')) { $h[$a.Groups[1].Value] = $a.Groups[2].Value }
        $vars = @{}
        # appcmd zeigt die Eintraege als <environmentVariable name=.. value=..> (7.12.1 suchte <add> und fand nichts)
        foreach ($e in [regex]::Matches([string]$m.Groups[3].Value, '<(?:environmentVariable|add)\s+([^>]*?)/?>')) {
            $n = [regex]::Match($e.Groups[1].Value, '\bname="([^"]*)"'); $v = [regex]::Match($e.Groups[1].Value, '\bvalue="([^"]*)"')
            if ($n.Success) { $vars[$n.Groups[1].Value] = $(if ($v.Success) { $v.Groups[1].Value } else { '' }) }
        }
        $list.Add([pscustomobject]@{ Attr = $h; Env = $vars })
    }
    return $list.ToArray()
}

# Hinweis fuer "Pruefen": FastCGI-Werte gegen Kaltstart (IIS-Standard: idleTimeout 300, instanceMaxRequests 200)
function Get-FastCgiWarmCheck {
    param([string]$FastCgiText, [Parameter(Mandatory)][string]$PhpExe)
    $pos = $PhpExe.LastIndexOfAny([char[]]@('\', '/'))
    $cgi = if ($pos -ge 0) { $PhpExe.Substring(0, $pos + 1) + 'php-cgi.exe' } else { 'php-cgi.exe' }
    $app = @(Get-FastCgiApps $FastCgiText | Where-Object { $_.Attr['fullPath'] -ieq $cgi -and -not $_.Attr['arguments'] }) | Select-Object -First 1
    if (-not $app) { return $null }
    $idle = if ($app.Attr.ContainsKey('idleTimeout')) { [int]$app.Attr['idleTimeout'] } else { 300 }
    $max = if ($app.Attr.ContainsKey('instanceMaxRequests')) { [int]$app.Attr['instanceMaxRequests'] } else { 200 }
    $envMax = if ($app.Env.ContainsKey('PHP_FCGI_MAX_REQUESTS')) { [string]$app.Env['PHP_FCGI_MAX_REQUESTS'] } else { '' }
    $txt = "FastCGI: idleTimeout $idle s, instanceMaxRequests $max, PHP_FCGI_MAX_REQUESTS $(if ($envMax) { $envMax } else { '(nicht gesetzt)' })"
    $bad = @()
    if ($idle -lt $script:FastCgiWant.IdleTimeout) { $bad += "idleTimeout >= $($script:FastCgiWant.IdleTimeout)" }
    if ($max -ne $script:FastCgiWant.InstanceMaxRequests) { $bad += "instanceMaxRequests = $($script:FastCgiWant.InstanceMaxRequests)" }
    if ($envMax -ne [string]$script:FastCgiWant.InstanceMaxRequests) { $bad += "PHP_FCGI_MAX_REQUESTS = $($script:FastCgiWant.InstanceMaxRequests)" }
    if ($bad.Count -gt 0) { return [pscustomobject]@{ Level = 'Warn'; Text = "$txt - weicht ab, gegen Kaltstart: $($bad -join ', ') - WIPP (ab 1.11.4) erneut laufen lassen." } }
    return [pscustomobject]@{ Level = 'Ok'; Text = "$txt." }
}

# OPcache/realpath_cache aus der php.ini (ueber php.exe) bewerten. $Values: Name -> Wert (ini_get), 'loaded' -> 0/1
function Get-OpcacheWarnings {
    param([Parameter(Mandatory)][hashtable]$Values)
    $w = @()
    if ([string]$Values['loaded'] -ne '1') { return @('OPcache ist nicht geladen (zend_extension=opcache in der php.ini) - jede Seite wird neu uebersetzt - WIPP (ab 1.11.4) erneut laufen lassen.') }
    foreach ($k in $script:OpcacheWant.Keys) {
        $want = [string]$script:OpcacheWant[$k]
        $have = [string]$Values[$k]
        if ($k -eq 'realpath_cache_size') {
            if ((ConvertTo-Megabytes $have) -lt (ConvertTo-Megabytes $want)) { $w += "$k $have (empfohlen $want)" }
        } elseif ($k -eq 'opcache.enable' -or $k -eq 'opcache.validate_timestamps') {
            if ($have -ne '1') { $w += "$k $(if ($have) { $have } else { '0' }) (empfohlen 1)" }
        } elseif ($k -eq 'opcache.revalidate_freq') {
            if ($have -ne $want) { $w += "$k $have (empfohlen $want)" }
        } else {
            $n = 0
            if (-not [int]::TryParse($have, [ref]$n) -or $n -lt [int]$want) { $w += "$k $have (empfohlen >= $want)" }
        }
    }
    if ([string]$Values['opcache.file_cache']) { $w += "opcache.file_cache ist gesetzt ($($Values['opcache.file_cache'])) - bitte leer lassen (kein Plattencache nach Abstuerzen)" }
    if ($w.Count -eq 0) { return @() }
    return @('php.ini (OPcache): ' + ($w -join '; ') + ' - weicht ab, WIPP (ab 1.11.4) erneut laufen lassen (Option OPcache).')
}

function Get-PhpOpcacheValues {
    param([Parameter(Mandatory)][string]$PhpExe)
    $keys = @($script:OpcacheWant.Keys) + @('opcache.file_cache')
    $code = '$o = ["loaded" => extension_loaded("Zend OPcache") ? "1" : "0"]; foreach (array_slice($argv, 1) as $k) { $v = ini_get($k); $o[$k] = $v === false ? "" : (string) $v; } echo json_encode($o);'
    $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs (@('-r', $code) + $keys)) -Utf8Output -TimeoutSec 60
    $pos = $r.Output.IndexOf('{')
    if ($r.ExitCode -ne 0 -or $pos -lt 0) { return $null }
    $j = $r.Output.Substring($pos) | ConvertFrom-Json
    $h = @{}
    foreach ($p in $j.PSObject.Properties) { $h[$p.Name] = [string]$p.Value }
    return $h
}

# Gueltiger Wert von maxAllowedContentLength fuer eine Website (Bytes, -1 = unbekannt)
function Get-IisUploadLimit {
    param([Parameter(Mandatory)][string]$Site)
    $r = Invoke-AppCmd @('list', 'config', $Site, '-section:system.webServer/security/requestFiltering')
    if ($r.Output -match 'maxAllowedContentLength="(\d+)"') { return [long]$Matches[1] }
    if ($r.ExitCode -eq 0) { return [long]30000000 }   # IIS-Standard, wenn nichts eingetragen ist
    return [long]-1
}

function Stop-ProjectPool {
    param([Parameter(Mandatory)][string]$Name)
    if (-not (Test-AppPoolExists -Name $Name)) { return $false }
    $r = Invoke-AppCmd @('stop', 'apppool', "/apppool.name:$Name")
    if ($r.ExitCode -eq 0) { Write-Log "App-Pool '$Name' angehalten." 'Ok'; return $true }
    Write-Log "App-Pool '$Name' lief nicht ($($r.Output))."
    return $true
}

function Start-ProjectPool {
    param([Parameter(Mandatory)][string]$Name)
    $r = Invoke-AppCmd @('start', 'apppool', "/apppool.name:$Name")
    if ($r.ExitCode -eq 0) { Write-Log "App-Pool '$Name' gestartet." 'Ok' }
    else { Write-Log "App-Pool '$Name': $($r.Output)" }
}

# Port des ersten http-Bindings ("http/*:21100:,https/*:443:..." -> 21100), sonst 0
<#
 Externe Adresse (Vorlage v2.61, docs/plan-externe-adresse.md): Hostname aus info
 (extern.host) bewerten. Known = info kennt es; Url fuer services.json: $null =
 nicht anfassen, '' = entfernen, sonst https://<host>/.
#>
function Get-ExternState {
    param($ExternHost, [string]$AppUrl = '')
    if ($null -eq $ExternHost) { return [pscustomobject]@{ Known = $false; Ok = $true; Host = ''; Url = $null; Text = '' } }
    $h = ([string]$ExternHost).Trim().ToLowerInvariant()
    if ($h -eq '') { return [pscustomobject]@{ Known = $true; Ok = $true; Host = ''; Url = ''; Text = 'Externe Adresse: aus (extern.host im Programm leer).' } }
    $own = ''
    try { $own = ([Uri]$AppUrl).Host.ToLowerInvariant() } catch { }
    if ($h -notmatch '^(?=.{1,253}$)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$') {
        return [pscustomobject]@{ Known = $true; Ok = $false; Host = $h; Url = $null; Text = "Externe Adresse: '$h' ist kein gueltiger Hostname - services.json und IIS bleiben unveraendert." }
    }
    if ($own -and $h -eq $own) {
        return [pscustomobject]@{ Known = $true; Ok = $false; Host = $h; Url = $null; Text = "Externe Adresse: '$h' ist derselbe Host wie app.url - services.json und IIS bleiben unveraendert." }
    }
    return [pscustomobject]@{ Known = $true; Ok = $true; Host = $h; Url = "https://$h/"; Text = "Externe Adresse: $h (services.json extern_url https://$h/)." }
}

<#
 Faehigkeiten vom DMS (F2, Vorlage v3.19.1, docs/plan-faehigkeiten-meldung.md):
 info liefert "dms_braucht" = [{faehigkeit, grund}] (immer, auch []). SNAIL
 traegt die Liste je Installation als installations[].dms_braucht in die
 services.json ein; werner zeigt sie dem Admin zum Freischalten. Gleiche
 Regeln wie die Vorlage: faehigkeit ^[a-z][a-z_]{1,39}$, grund 10-200 Zeichen
 ohne < > und Steuerzeichen, hoechstens 10, keine Doppel - Ungueltiges faellt
 weg (Hinweis).
 Ergebnis: $null = info nicht lesbar (services.json nicht anfassen),
 Action remove (info ohne Schluessel: aelterer Stand) bzw. set mit List.
#>
function Get-ProgramInfo {
    param([Parameter(Mandatory)]$Plan)
    $console = Join-Path (Join-Path $Plan.ProgDir 'bin') 'console'
    if (-not $Plan.PhpExe -or -not (Test-Path -LiteralPath $console)) { return $null }
    try {
        $r = Invoke-ExeCapture -FilePath $Plan.PhpExe -ArgumentList (ConvertTo-CmdArgs @($console, 'info')) -WorkingDirectory $Plan.ProgDir -Utf8Output -TimeoutSec 60
        $pos = $r.Output.IndexOf('{')
        if ($r.ExitCode -ne 0 -or $pos -lt 0) { return $null }
        return ($r.Output.Substring($pos) | ConvertFrom-Json)
    } catch { return $null }
}

function ConvertTo-DmsNeeds {
    param($Info)
    if ($null -eq $Info) { return $null }
    if (-not $Info.PSObject.Properties['dms_braucht']) { return [pscustomobject]@{ Action = 'remove'; List = @(); Hints = @() } }
    $list = New-Object System.Collections.Generic.List[object]
    $bad = 0
    foreach ($e in @($Info.dms_braucht | Where-Object { $null -ne $_ })) {
        $f = [string]$e.faehigkeit; $g = ([string]$e.grund).Trim()
        $ok = ($f -cmatch '^[a-z][a-z_]{1,39}$') -and $g.Length -ge 10 -and $g.Length -le 200 -and $g -notmatch '[<>\x00-\x1F\x7F]'
        if ($ok -and @($list | Where-Object { $_.faehigkeit -ceq $f }).Count -gt 0) { $ok = $false }
        if ($ok -and $list.Count -ge 10) { $ok = $false }
        if ($ok) { $list.Add([pscustomobject]@{ faehigkeit = $f; grund = $g }) } else { $bad++ }
    }
    $hints = @()
    if ($bad -gt 0) { $hints += "dms_braucht: $bad ungueltige(r) Eintrag/Eintraege aus info nicht uebernommen (faehigkeit a-z und _, grund 10-200 Zeichen, hoechstens 10, keine Doppel)." }
    return [pscustomobject]@{ Action = 'set'; List = $list.ToArray(); Hints = $hints }
}

# Zweite IIS-Bindung fuer den externen Host: nur wenn die Website auf diesem Port schon an
# Hostnamen gebunden ist (sonst nimmt die Bindung ohne Hostnamen jeden Host an).
# Liefert present | add | notneeded
function Get-ExternBindingAction {
    param([string]$Bindings, [int]$Port, [Parameter(Mandatory)][string]$ExternHost)
    $hostBound = $false
    foreach ($b in @(([string]$Bindings) -split ',')) {
        if ($b -notmatch '^https?/[^:]*:(\d+):(.*)$') { continue }
        if ([int]$Matches[1] -ne $Port) { continue }
        $bh = $Matches[2].Trim().ToLowerInvariant()
        if ($bh -eq $ExternHost.ToLowerInvariant()) { return 'present' }
        if ($bh) { $hostBound = $true }
    }
    if ($hostBound) { return 'add' }
    return 'notneeded'
}

# Schritt IIS, nicht fatal: Bindung ergaenzen, wenn noetig. Liefert Text (Hinweis) bzw. ''
function Set-ExternBinding {
    param([Parameter(Mandatory)]$Plan)
    $ext = Get-ExternState -ExternHost $(if ($Plan.Inst.Instance) { $Plan.Inst.Instance.ExternHost } else { $null }) -AppUrl $Plan.Inst.Url
    if (-not $ext.Known -or -not $ext.Ok -or -not $ext.Host) { return '' }
    $site = @(Get-IisSites | Where-Object { $_.Name -ieq $Plan.Ordner }) | Select-Object -First 1
    if (-not $site) { return '' }
    $port = Get-PortFromBindings $site.Bindings
    switch (Get-ExternBindingAction -Bindings $site.Bindings -Port $port -ExternHost $ext.Host) {
        'present'   { Write-Log ("Externe Adresse {0}: IIS-Bindung vorhanden." -f $ext.Host) 'Ok' }
        'notneeded' { Write-Log ("Externe Adresse {0}: keine zweite IIS-Bindung noetig (Bindung ohne Hostnamen auf Port {1})." -f $ext.Host, $port) 'Ok' }
        'add' {
            $r = Invoke-AppCmd @('set', 'site', "/site.name:$($Plan.Ordner)", "/+bindings.[protocol='http',bindingInformation='*:${port}:$($ext.Host)']")
            if ($r.ExitCode -ne 0) { return ("Externe Adresse {0}: IIS-Bindung konnte nicht ergaenzt werden: {1}" -f $ext.Host, $r.Output) }
            Write-Log ("Externe Adresse {0}: IIS-Bindung http *:{1}:{0} ergaenzt (Website ist an Hostnamen gebunden)." -f $ext.Host, $port) 'Ok'
        }
    }
    return ''
}

function Get-PortFromBindings {
    param([string]$Bindings)
    if ($Bindings -match 'http/[^:,]*:(\d+):') { return [int]$Matches[1] }
    return 0
}

# Ausgabe von "netsh interface ipv4 show excludedportrange protocol=tcp" -> Bereiche
function ConvertFrom-ExcludedPortOutput {
    param([string[]]$Lines)
    $ranges = New-Object System.Collections.Generic.List[object]
    foreach ($l in $Lines) {
        if ($l -match '^\s*(\d+)\s+(\d+)\b') { $ranges.Add([pscustomobject]@{ Start = [int]$Matches[1]; End = [int]$Matches[2] }) }
    }
    return $ranges.ToArray()
}

# Von Windows reservierte Ports (Hyper-V, WinNAT ...) - dort kann IIS nicht binden
function Get-ExcludedPortRanges {
    try {
        $netsh = Join-Path $env:windir 'System32\netsh.exe'
        $r = Invoke-ExeCapture -FilePath $netsh -ArgumentList @('interface', 'ipv4', 'show', 'excludedportrange', 'protocol=tcp') -TimeoutSec 30
        return (ConvertFrom-ExcludedPortOutput -Lines $r.Lines)
    } catch {
        Write-Log "Reservierte Ports nicht lesbar: $($_.Exception.Message)" 'Warn'
        return @()
    }
}

<#
 Ist ein Port fuer eine neue Website frei? Liefert $null oder den Grund:
 Binding einer IIS-Website, von Windows reserviert, aktiver TCP-Listener.
 -OwnSite: Bindings dieser Website zaehlen nicht (Wiederholung nach Abbruch).
 HTTP.sys traegt den Port jeder laufenden Website als verwalteten
 Portausschluss in die excludedportrange ein - ein Port, den die eigene
 Website gebunden hat, gilt deshalb weder als reserviert noch als belegt.
#>
function Test-PortFree {
    param([Parameter(Mandatory)][int]$Port, $Sites = @(), $Excluded = @(), [string]$OwnSite = '', [scriptblock]$ListenerTest = $null)
    if ($Port -lt 1 -or $Port -gt 65535) { return 'kein gültiger Port (1-65535)' }
    $site = @($Sites | Where-Object { $_.Name -ine $OwnSite -and $_.Bindings -match (':' + $Port + ':') }) | Select-Object -First 1
    if ($site) { return "gehört zur Website '$($site.Name)'" }
    $ownHas = $OwnSite -and @($Sites | Where-Object { $_.Name -ieq $OwnSite -and $_.Bindings -match (':' + $Port + ':') }).Count -gt 0
    if ($ownHas) { return $null }
    foreach ($x in $Excluded) {
        if ($Port -ge $x.Start -and $Port -le $x.End) { return $(if ($x.Start -eq $x.End) { "von Windows reserviert ($Port)" } else { "von Windows reserviert ($($x.Start)-$($x.End))" }) }
    }
    $inUse = if ($ListenerTest) { & $ListenerTest $Port } else { Test-TcpPortInUse -Port $Port }
    if ($inUse) { return 'von einem anderen Programm belegt (TCP-Listener)' }
    return $null
}

function Get-NextFreePort {
    param([int]$Start = 21100, $Sites = @(), $Excluded = @(), [int[]]$Skip = @(), [scriptblock]$ListenerTest = $null)
    for ($p = $Start; $p -le 65535; $p++) {
        if ($Skip -contains $p) { continue }
        if ($null -eq (Test-PortFree -Port $p -Sites $Sites -Excluded $Excluded -ListenerTest $ListenerTest)) { return $p }
    }
    return 0
}

<#
 App-Pool und Website anlegen bzw. angleichen. Pool, Site und Ordner heissen
 gleich ($Plan.Ordner).
   - Pool: kein verwalteter Code, ApplicationPoolIdentity
   - Website: physischer Pfad <Ordner>\public. Das Binding http/*:<port>:
     (ein Cloudflare Tunnel, falls genutzt, zeigt auf localhost:<port>) wird
     NUR beim Anlegen gesetzt; die Bindings einer vorhandenen Website (auch
     von Hand ergaenzte, z. B. https) fasst SNAIL nie an.
   - Anonyme Anmeldung = App-Pool-Benutzer (userName leer) - Voraussetzung
     fuer die Haertung, sonst 401.3. Gesperrter Abschnitt -> /commit:apphost
   - Upload-Grenze je Website (/commit:apphost, NICHT public\web.config - die
     ueberschreibt jedes Update). Ein hoeherer gueltiger Wert wird nie gesenkt.
 Handler/Module fasst SNAIL nicht an (macht WIPP auf Serverebene).
#>
function Set-ProjectSite {
    param([Parameter(Mandatory)]$Plan, [switch]$KeepPoolStopped)
    $name = $Plan.Ordner
    $docRoot = Join-Path $Plan.ProgDir 'public'
    if (-not (Test-Path -LiteralPath $docRoot)) { throw "Der Website-Pfad existiert nicht: $docRoot" }

    if (Test-AppPoolExists -Name $name) {
        Write-Log "App-Pool '$name' vorhanden - wird angeglichen."
    } else {
        $r = Invoke-AppCmd @('add', 'apppool', "/name:$name")
        if ($r.ExitCode -ne 0) { throw "appcmd add apppool fehlgeschlagen: $($r.Output)" }
        Write-Log "App-Pool '$name' angelegt." 'Ok'
    }
    $r = Invoke-AppCmd @('set', 'apppool', "/apppool.name:$name", '/managedRuntimeVersion:""',
        '/enable32BitAppOnWin64:false', '/processModel.identityType:ApplicationPoolIdentity')
    if ($r.ExitCode -ne 0) { throw "App-Pool konnte nicht eingestellt werden: $($r.Output)" }
    Write-Log 'App-Pool: kein verwalteter Code, Identität ApplicationPoolIdentity.' 'Ok'

    $site = @(Get-IisSites | Where-Object { $_.Name -ieq $name }) | Select-Object -First 1
    if ($null -eq $site) {
        if ($Plan.Inst.Port -lt 1) { throw "Die Website '$name' fehlt und der Port ist unbekannt - Bindings legt SNAIL nur bei einer Neuinstallation an." }
        $binding = "*:$($Plan.Inst.Port):"
        Write-Log ("Lege Website an: {0} -> {1} (http {2})" -f $name, $docRoot, $binding)
        $r = Invoke-AppCmd @('add', 'site', "/name:$name", "/physicalPath:$docRoot", "/bindings:http/$binding")
        if ($r.ExitCode -ne 0) { throw "appcmd add site fehlgeschlagen: $($r.Output)" }
        Write-Log 'Website angelegt.' 'Ok'
    } else {
        Write-Log "Website '$name' vorhanden - Bindings bleiben unverändert ($($site.Bindings))."
    }

    $r = Invoke-AppCmd @('set', 'app', "$name/", "/applicationPool:$name")
    if ($r.ExitCode -ne 0) { throw "App-Pool konnte nicht zugewiesen werden: $($r.Output)" }
    $r = Invoke-AppCmd @('set', 'vdir', "$name/", "/physicalPath:$docRoot")
    if ($r.ExitCode -ne 0) { throw "Physischer Pfad konnte nicht gesetzt werden: $($r.Output)" }
    Write-Log "Website nutzt App-Pool '$name', physischer Pfad $docRoot." 'Ok'

    $r = Invoke-AppCmd @('set', 'config', $name,
        '-section:system.webServer/security/authentication/anonymousAuthentication',
        '/enabled:true', '/userName:""', '/commit:apphost')
    if ($r.ExitCode -ne 0) { throw "Anonyme Anmeldung konnte nicht auf den App-Pool-Benutzer gestellt werden: $($r.Output)" }
    Write-Log "Anonyme Anfragen laufen als IIS AppPool\$name." 'Ok'

    $audio = Get-PlanAudioMaxMb -Plan $Plan
    $reqMin = [int]$Plan.Inst.Service.RequestMinMb
    $want = Get-UploadLimitBytes -MaxMb $Plan.Inst.UploadsMaxMb -AudioMaxMb $audio -MinMb $reqMin
    $have = Get-IisUploadLimit -Site $name
    $bytes = [long][math]::Max($want, $have)
    $r = Invoke-AppCmd @('set', 'config', $name, '-section:system.webServer/security/requestFiltering',
        "/requestLimits.maxAllowedContentLength:$bytes", '/commit:apphost')
    if ($r.ExitCode -ne 0) { throw "Upload-Grenze konnte nicht gesetzt werden: $($r.Output)" }
    Write-Log (Format-UploadLimitLog -Bytes $bytes -MaxMb $Plan.Inst.UploadsMaxMb -AudioMaxMb $audio -MinMb $reqMin -KeptHigher ($have -gt $want)) 'Ok'

    if ($KeepPoolStopped) { Write-Log "App-Pool '$name' bleibt bis nach migrate angehalten." }
    else { Start-ProjectPool -Name $name }
    $r = Invoke-AppCmd @('start', 'site', "/site.name:$name")
    if ($r.ExitCode -eq 0) {
        Write-Log 'Website gestartet.' 'Ok'
    } else {
        $state = @(Get-IisSites | Where-Object { $_.Name -ieq $name }) | Select-Object -First 1
        if ($state -and $state.State -eq 'Started') { Write-Log 'Website läuft bereits.' 'Ok' }
        else { throw "Die Website konnte nicht gestartet werden: $($r.Output)" }
    }
}

# ==============================================================================
#  8) Ordner und Rechte
# ==============================================================================

function Invoke-Icacls {
    param([Parameter(Mandatory)][string[]]$Arguments)
    $exe = Join-Path $env:windir 'System32\icacls.exe'
    $r = Invoke-ExeCapture -FilePath $exe -ArgumentList (ConvertTo-CmdArgs $Arguments) -TimeoutSec 600
    if ($r.ExitCode -ne 0) { throw "icacls $($Arguments[0]): $($r.Lines -join ' ')" }
}

<#
 Rechte wie in docs/03 "Ordner haerten" (SIDs statt Gruppennamen):
   Programmordner  Administratoren/SYSTEM Vollzugriff, App-Pool Lesen/Ausfuehren,
                   Vererbung gekappt
   Datenordner     Administratoren/SYSTEM Vollzugriff, App-Pool Aendern (OI)(CI)
                   - die Windows-Aufgabe legt als SYSTEM Dateien an, die der
                   App-Pool weiter beschreiben muss. Liegen Data/Cache/Logs/Temp
                   nicht unter einem gemeinsamen Ordner, je Pfad einzeln.
   C:\AK           Administratoren/SYSTEM Vollzugriff, Benutzer Lesen (alle
                   App-Pools brauchen services.json und logos) - erst NACH dem
                   Programmordner, der darunter liegt
 Der Ordner Sicherung im Datenordner hat eigene Rechte (nur Administratoren/
 SYSTEM, Vererbung gekappt) und bleibt davon unberuehrt.
#>
function Set-ProjectAcls {
    param([Parameter(Mandatory)]$Plan)
    $pool = "IIS AppPool\$($Plan.Ordner)"
    try { [void](New-Object System.Security.Principal.NTAccount($pool)).Translate([System.Security.Principal.SecurityIdentifier]) }
    catch { throw "Das Konto '$pool' gibt es nicht ($($_.Exception.Message)). Ist der App-Pool angelegt?" }
    $adm = "*$($script:SidAdmins):(OI)(CI)F"
    $sys = "*$($script:SidSystem):(OI)(CI)F"

    Invoke-Icacls @($Plan.ProgDir, '/inheritance:r', '/grant:r', $adm, $sys, "${pool}:(OI)(CI)RX")
    Write-Log "Programmordner gehärtet: $($Plan.ProgDir) (Administratoren/SYSTEM voll, $pool lesen)" 'Ok'

    foreach ($d in @($Plan.AclDataDirs)) {
        Invoke-Icacls @($d, '/inheritance:r', '/grant:r', $adm, $sys, "${pool}:(OI)(CI)M")
        Write-Log "Datenordner gehärtet: $d (Administratoren/SYSTEM voll, $pool ändern)" 'Ok'
    }

    Set-SharedRootAcl -Root $Plan.ProgRoot
}

function New-DataFolders {
    param([Parameter(Mandatory)]$Plan)
    $all = @()
    if ($Plan.DataDir) { $all += $Plan.DataDir }
    $all += @($Plan.Paths.Data, $Plan.Paths.Cache, $Plan.Paths.Logs, $Plan.Paths.Temp)
    foreach ($p in $all) {
        if (Test-Path -LiteralPath $p) { Write-Log "vorhanden: $p" }
        else { New-Item -ItemType Directory -Path $p -Force | Out-Null; Write-Log "angelegt: $p" 'Ok' }
    }
}

# Vorschlag fuer den Datenordner: <datenOrdner>\<Ordner>, ohne Laufwerk C:\AKDaten\<Ordner>
function Get-DefaultDataRoot {
    if (Test-FixedDrive $script:Settings.DataRoot) { return $script:Settings.DataRoot }
    return (Join-Path $env:SystemDrive 'AKDaten')
}

# [IO.Path]::Combine statt Join-Path: Join-Path bricht bei einem nicht
# vorhandenen Laufwerk ab ("X:\AK" soll in der Pruefung gemeldet werden)
function Get-DefaultPaths {
    param([Parameter(Mandatory)][string]$DataDir)
    return [pscustomobject]@{
        Data  = [System.IO.Path]::Combine($DataDir, 'Data')
        Cache = [System.IO.Path]::Combine($DataDir, 'Cache')
        Logs  = [System.IO.Path]::Combine($DataDir, 'Logs')
        Temp  = [System.IO.Path]::Combine($DataDir, 'Temp')
    }
}

# Laufwerk bzw. Freigabe eines Pfades ("c:" oder "\\server\freigabe")
function Get-PathVolume {
    param([string]$Path)
    if ($Path -match '^([A-Za-z]:)') { return $Matches[1].ToLowerInvariant() }
    if ($Path -match '^(\\\\[^\\]+\\[^\\]+)') { return $Matches[1].ToLowerInvariant() }
    return ''
}

function Test-PathUnder {
    param([string]$Path, [string]$Parent)
    $p = $Path.TrimEnd('\'); $q = $Parent.TrimEnd('\')
    return ($p -ieq $q -or $p.StartsWith($q + '\', [StringComparison]::OrdinalIgnoreCase) -or $p.StartsWith($q + '/', [StringComparison]::OrdinalIgnoreCase))
}

<#
 Regeln der Vorlage fuer Data/Cache/Logs/Temp: absolut, nicht im
 Programmordner oder public\, Temp auf demselben Laufwerk wie Data (Umbenennen
 nach dem Upload ist nur dann atomar). Liefert Fehler und Hinweise.
#>
function Test-DataPaths {
    param([Parameter(Mandatory)]$Paths, [Parameter(Mandatory)][string]$ProgDir, [scriptblock]$DriveTest = $null)
    $errors = New-Object System.Collections.Generic.List[string]
    $hints = New-Object System.Collections.Generic.List[string]
    foreach ($n in @('Data', 'Cache', 'Logs', 'Temp')) {
        $p = [string]$Paths.$n
        if (-not (Test-AbsolutePath $p)) { $errors.Add("paths.$($n.ToLowerInvariant()): '$p' ist kein absoluter Pfad."); continue }
        if (Test-PathUnder $p $ProgDir) { $errors.Add("paths.$($n.ToLowerInvariant()): $p liegt im Programmordner - nicht erlaubt."); continue }
        if ($p.StartsWith('\\')) { $hints.Add("paths.$($n.ToLowerInvariant()): $p ist eine Netzwerkfreigabe - der App-Pool-Benutzer braucht dort Rechte (Computerkonto).") }
        else {
            $ok = if ($DriveTest) { & $DriveTest $p } else { Test-FixedDrive $p }
            if (-not $ok) { $errors.Add("paths.$($n.ToLowerInvariant()): Laufwerk von $p fehlt oder ist kein Festplattenlaufwerk.") }
        }
    }
    if ((Get-PathVolume $Paths.Data) -ne (Get-PathVolume $Paths.Temp)) {
        $errors.Add("paths.temp ($($Paths.Temp)) muss auf demselben Laufwerk liegen wie paths.data ($($Paths.Data)).")
    }
    return [pscustomobject]@{ Errors = $errors.ToArray(); Hints = $hints.ToArray() }
}

# Elternordner eines Windows-Pfades (reine Zeichenkette, auch unter Linux testbar)
function Get-ParentPath {
    param([string]$Path)
    $p = $Path.TrimEnd('\', '/')
    $i = $p.LastIndexOfAny([char[]]@('\', '/'))
    if ($i -lt 0) { return '' }
    return $p.Substring(0, $i)
}

# Gemeinsamer Datenordner einer vorhandenen Installation: Liegen Data, Cache,
# Logs und Temp direkt im selben Ordner (und der ist kein Laufwerk), ist es
# dieser - sonst $null.
function Get-CommonDataDir {
    param([Parameter(Mandatory)]$Paths)
    $parents = @(@($Paths.Data, $Paths.Cache, $Paths.Logs, $Paths.Temp) | ForEach-Object { Get-ParentPath ([string]$_) } | Sort-Object -Unique)
    if ($parents.Count -eq 1 -and $parents[0] -and (Get-ParentPath $parents[0]) -ne '' -and $parents[0] -notmatch '^\\\\[^\\]+\\[^\\]+$') { return $parents[0] }
    return $null
}

<#
 Welche Ordner bekommen die Datenrechte? Der Datenordner und jeder Pfad, der
 nicht darunter liegt; ohne Datenordner (vorhandene Installation mit
 verstreuten Pfaden) jeder Pfad einzeln.
#>
function Get-AclDataDirs {
    param([string]$DataDir, [Parameter(Mandatory)]$Paths)
    $list = @(@($Paths.Data, $Paths.Cache, $Paths.Logs, $Paths.Temp) | ForEach-Object { ([string]$_).TrimEnd('\') })
    $dirs = @()
    if ($DataDir) { $dirs += $DataDir.TrimEnd('\') }
    foreach ($p in $list) {
        if ($DataDir -and (Test-PathUnder $p $DataDir)) { continue }
        if ($dirs -notcontains $p) { $dirs += $p }
    }
    return $dirs
}

# ------------------------------------------------------------------------------
#  Firewall
# ------------------------------------------------------------------------------

# Sind alle Profile der Windows-Firewall aktiv? Liefert die inaktiven (leer = alles gut) oder $null (unbekannt)
function Get-DisabledFirewallProfiles {
    # Enabled ist ein GpoBoolean (True/False/NotConfigured; NotConfigured = Standard = an).
    # Komma vor dem Array: sonst wird eine leere Liste beim return zu $null ("nicht lesbar")
    try { return , @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { [string]$_.Enabled -eq 'False' } | ForEach-Object { [string]$_.Name }) }
    catch { return $null }
}

function Get-FirewallRuleName { param([string]$Ordner) return "SNAIL-$Ordner" }

# Netzwerke im Profil "Oeffentlich" - dort greift die SNAIL-Regel (Domaene/Privat) nicht
function Get-PublicNetworks {
    try { return , @(Get-NetConnectionProfile -ErrorAction Stop | Where-Object { [string]$_.NetworkCategory -eq 'Public' } | ForEach-Object { '{0} ({1})' -f $_.Name, $_.InterfaceAlias }) }
    catch { return , @() }
}

function Get-FirewallPreview {
    param([Parameter(Mandatory)][string]$Ordner, [Parameter(Mandatory)][int]$Port)
    return @"
Name           : SNAIL $Ordner (TCP $Port)
Richtung/Aktion: eingehend, zulassen, TCP, lokaler Port $Port
Profile        : Domäne, Privat
Remote-Adressen: private Bereiche (10/8, 172.16/12, 192.168/16, fc00::/7, fe80::/10)
"@
}

<#
 Firewallregel "im Netzwerk erreichbar" (nur auf Wunsch, nur bei einer
 Neuinstallation). Ohne Regel ist der Port nur lokal erreichbar - das reicht,
 wenn ein Cloudflare Tunnel auf localhost:<port> zeigt.
#>
function Set-ProjectFirewallRule {
    param([Parameter(Mandatory)]$Plan)
    $id = Get-FirewallRuleName $Plan.Ordner
    $old = Get-NetFirewallRule -Name $id -ErrorAction SilentlyContinue
    if ($old) { $old | Remove-NetFirewallRule; Write-Log "Vorhandene Firewallregel $id ersetzt." }
    New-NetFirewallRule -Name $id -DisplayName "SNAIL $($Plan.Ordner) (TCP $($Plan.Inst.Port))" -Description 'Von SNAIL angelegt (Website im Netzwerk erreichbar)' `
        -Direction Inbound -Action Allow -Protocol TCP -LocalPort $Plan.Inst.Port -Profile $script:FwProfiles -RemoteAddress $script:FwRemote | Out-Null
    Write-Log "Firewallregel angelegt: SNAIL $($Plan.Ordner) (TCP $($Plan.Inst.Port), Domäne/Privat, private Adressbereiche)" 'Ok'
}

function Set-SharedRootAcl {
    param([Parameter(Mandatory)][string]$Root)
    # Unterordner, die noch von C:\AK erben (nicht gehaertete Programme), nennen -
    # sie bekommen danach nur noch Administratoren/SYSTEM/Benutzer-Lesen
    $offen = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        try { if (-not (Get-Acl -LiteralPath $d.FullName).AreAccessRulesProtected -and $d.Name -ne 'logos') { $offen += $d.Name } } catch { }
    }
    if ($offen.Count -gt 0) {
        Write-Log ("Diese Ordner unter $Root erben noch Rechte (nicht gehärtet): {0}" -f ($offen -join ', ')) 'Warn'
    }
    Invoke-Icacls @($Root, '/inheritance:r', '/grant:r', "*$($script:SidAdmins):(OI)(CI)F", "*$($script:SidSystem):(OI)(CI)F", "*$($script:SidUsers):(OI)(CI)RX")
    Write-Log "Gemeinsamer Ordner gehärtet: $Root (Administratoren/SYSTEM voll, Benutzer lesen)" 'Ok'
}

# Laufwerk vorhanden und Festplatte? (fuer den Vorschlag des Datenordners)
function Test-FixedDrive {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $root = [System.IO.Path]::GetPathRoot($Path)
        if (-not $root -or $root.StartsWith('\\')) { return $false }
        $d = New-Object System.IO.DriveInfo($root)
        return ($d.IsReady -and $d.DriveType -eq [System.IO.DriveType]::Fixed)
    } catch { return $false }
}

# ==============================================================================
#  9) Programmcode: ZIP entpacken, Vorlage erkennen, robocopy
# ==============================================================================

# Ordner mit bin\console und public\index.php suchen (GitHub-ZIPs haben einen
# Zwischenordner "<repo>-<branch>"), hoechstens zwei Ebenen tief
# Liefert @{ Path; Rel } oder $null. Rel wird aus den Ordnernamen gebildet,
# nicht per Substring: %TEMP% kann in 8.3-Kurzform (ADMINI~1) vorliegen,
# Get-ChildItem liefert aber die lange Form.
function Find-TemplateRoot {
    param([Parameter(Mandatory)][string]$Dir)
    $kandidaten = @([pscustomobject]@{ Path = (Get-Item -LiteralPath $Dir).FullName; Rel = '' })
    foreach ($a in @(Get-ChildItem -LiteralPath $Dir -Directory -ErrorAction SilentlyContinue)) {
        $kandidaten += [pscustomobject]@{ Path = $a.FullName; Rel = $a.Name }
        foreach ($b in @(Get-ChildItem -LiteralPath $a.FullName -Directory -ErrorAction SilentlyContinue)) {
            $kandidaten += [pscustomobject]@{ Path = $b.FullName; Rel = ($a.Name + '\' + $b.Name) }
        }
    }
    foreach ($k in $kandidaten) {
        $console = Join-Path (Join-Path $k.Path 'bin') 'console'
        $index = Join-Path (Join-Path $k.Path 'public') 'index.php'
        if ((Test-Path -LiteralPath $console) -and (Test-Path -LiteralPath $index)) { return $k }
    }
    return $null
}

<#
 Entpackt die ZIP in einen eigenen Ordner unter %TEMP%\SNAIL und merkt sich
 das Ergebnis (gleiche Datei, gleicher Zeitstempel -> nicht noch einmal).
#>
function Expand-TemplateZip {
    param([Parameter(Mandatory)][string]$Zip)
    $item = Get-Item -LiteralPath $Zip
    $tag = $item.FullName + '|' + $item.LastWriteTimeUtc.Ticks
    if ($script:Staging -and $script:Staging.Tag -eq $tag -and (Test-Path -LiteralPath $script:Staging.Root)) { return $script:Staging }
    Remove-Staging
    $dir = Join-Path $script:StagingDir ('zip-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Write-Log "Entpacke $($item.FullName) ..."
    [System.IO.Compression.ZipFile]::ExtractToDirectory($item.FullName, $dir)
    $found = Find-TemplateRoot -Dir $dir
    $script:Staging = [pscustomobject]@{
        Tag = $tag; Dir = $dir; Root = $(if ($found) { $found.Path } else { $null }); Inner = $(if ($found) { $found.Rel } else { '' }); Zip = $item.FullName
    }
    return $script:Staging
}

function Remove-Staging {
    if ($script:Staging -and $script:Staging.Dir -and (Test-Path -LiteralPath $script:Staging.Dir)) {
        Remove-Item -LiteralPath $script:Staging.Dir -Recurse -Force -ErrorAction SilentlyContinue
    }
    $script:Staging = $null
}

# Aufbau nach Vorlage (Pflicht) - liefert fehlende Teile
function Test-TemplateStructure {
    param([Parameter(Mandatory)][string]$Root)
    $fehlt = @()
    foreach ($f in @('public\index.php', 'public\web.config', 'bin\console', 'config.example.php')) {
        $p = $Root
        foreach ($teil in $f.Split('\')) { $p = Join-Path $p $teil }
        if (-not (Test-Path -LiteralPath $p)) { $fehlt += $f }
    }
    $mig = Join-Path (Join-Path $Root 'database') 'migrations'
    if (-not (Test-Path -LiteralPath $mig) -or @(Get-ChildItem -LiteralPath $mig -Filter '*.sql' -File -ErrorAction SilentlyContinue).Count -eq 0) {
        $fehlt += 'database\migrations\*.sql'
    }
    return $fehlt
}

<#
 Programmcode nach C:\AK\<Ordner> spiegeln. robocopy /MIR - die config.php mit
 VOLLEM Pfad ausnehmen: /XF config.php traefe auch src\Support\Config.php
 (Windows unterscheidet keine Gross-/Kleinschreibung). Neue Dateien erben die
 Rechte des Zielordners. Exitcode ab 8 = Fehler.
#>
function Copy-ProgramCode {
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Target)
    if (-not (Test-Path -LiteralPath $Target)) { New-Item -ItemType Directory -Path $Target -Force | Out-Null }
    $exe = Join-Path $env:windir 'System32\robocopy.exe'
    $cfg = Join-Path $Target 'config.php'
    $rcArgs = ConvertTo-CmdArgs @($Source, $Target, '/MIR', '/XF', $cfg, '/R:2', '/W:2', '/NP', '/NFL', '/NDL')
    Write-Log "robocopy $Source -> $Target /MIR /XF $cfg"
    $r = Invoke-ExeCapture -FilePath $exe -ArgumentList $rcArgs -TimeoutSec 1800
    foreach ($l in @($r.Lines | Where-Object { $_ -match '\S' } | Select-Object -Last 8)) { Write-Log ('  ' + $l.Trim()) }
    if ($r.ExitCode -ge 8) { throw "robocopy meldet Fehler (Exitcode $($r.ExitCode)) - Einzelheiten im Protokoll." }
    Write-Log "Programmcode kopiert (robocopy Exitcode $($r.ExitCode))." 'Ok'
}

# ==============================================================================
# 10) PostgreSQL
# ==============================================================================

<#
 Wo liegt psql.exe, welcher Port? Reihenfolge: einstellungen (psqlBin,
 postgresPort) -> C:\ProgramData\WIPP\postgres.json -> Suche unter
 C:\Program Files\PostgreSQL\<Version>\bin, Port 5432.
#>
function Get-PgSettings {
    $pg = [pscustomobject]@{ Bin = ''; Port = 5432; Host = 'localhost'; Superuser = 'postgres'; Version = ''; Source = '' }
    $json = $null
    if (Test-Path -LiteralPath $script:WippPgJson) {
        try { $json = Get-Content -LiteralPath $script:WippPgJson -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $json = $null }
    }
    if ($json -and [string]$json.format -eq [string]$script:FormatVersion) {
        $pg.Bin = [string]$json.bin
        if ($json.port) { $pg.Port = [int]$json.port }
        if ($json.host) { $pg.Host = [string]$json.host }
        if ($json.superuser) { $pg.Superuser = [string]$json.superuser }
        $pg.Version = [string]$json.version
        $pg.Source = $script:WippPgJson
    }
    if ($script:Settings.PsqlBin) { $pg.Bin = $script:Settings.PsqlBin; $pg.Source = 'projekte.json (einstellungen.psqlBin)' }
    if ($script:Settings.PgPort -gt 0) { $pg.Port = [int]$script:Settings.PgPort }
    if (-not $pg.Bin) {
        $pf = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'PostgreSQL'
        $best = @(Get-ChildItem -LiteralPath $pf -Directory -ErrorAction SilentlyContinue |
                  Where-Object { $_.Name -match '^\d+$' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'bin\psql.exe')) } |
                  Sort-Object { [int]$_.Name } -Descending) | Select-Object -First 1
        if ($best) { $pg.Bin = Join-Path $best.FullName 'bin'; $pg.Source = 'gefunden unter ' + $pf }
    }
    $pg.Bin = $pg.Bin.TrimEnd('\')
    return $pg
}

# WIPP-Format: #-Zeilen und Zeilen ohne = ueberspringen; Schluessel bis zum
# ersten = (getrimmt), Wert ist ALLES danach (nicht getrimmt).
function Read-KeyValueFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $h = @{}
    foreach ($l in [System.IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8)) {
        if ($l -match '^\s*#' -or $l.IndexOf('=') -lt 0) { continue }
        $i = $l.IndexOf('=')
        $h[$l.Substring(0, $i).Trim()] = $l.Substring($i + 1)
    }
    return $h
}

function Get-SavedSuperuserPassword {
    $h = $null
    try { $h = Read-KeyValueFile -Path $script:WippPgCred } catch { }
    if ($h -and $h['passwort']) { return [string]$h['passwort'] }
    return $null
}

<#
 SCRAM-SHA-256-Verifier (RFC 5802/7677) im Format von PostgreSQL - wie WIPP.
 CREATE/ALTER ROLE ... PASSWORD '<Verifier>' uebernimmt den fertigen Hash;
 das Klartextpasswort erreicht weder Server noch dessen Protokoll.
#>
function ConvertTo-ScramVerifier {
    param([Parameter(Mandatory)][string]$Password, [int]$Iterations = 4096, [byte[]]$Salt = $null)
    if (-not $Salt) {
        $Salt = New-Object byte[] 16
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($Salt)
        $rng.Dispose()
    }
    $pw  = [System.Text.Encoding]::UTF8.GetBytes($Password)
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($pw, $Salt, $Iterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $salted = $kdf.GetBytes(32)
    $kdf.Dispose()
    $hmac = New-Object System.Security.Cryptography.HMACSHA256(, $salted)
    $clientKey = $hmac.ComputeHash([System.Text.Encoding]::ASCII.GetBytes('Client Key'))
    $serverKey = $hmac.ComputeHash([System.Text.Encoding]::ASCII.GetBytes('Server Key'))
    $hmac.Dispose()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $storedKey = $sha.ComputeHash($clientKey)
    $sha.Dispose()
    return ('SCRAM-SHA-256${0}:{1}${2}:{3}' -f $Iterations, [Convert]::ToBase64String($Salt),
        [Convert]::ToBase64String($storedKey), [Convert]::ToBase64String($serverKey))
}

<#
 Fuehrt ein PostgreSQL-Programm (psql, pg_dump) als Superuser aus, ohne dass
 das Passwort in einer Kommandozeile landet: Es steht nur in einer
 temporaeren pgpass-Datei (ACL nur Administratoren/SYSTEM), deren Pfad das
 Programm ueber PGPASSFILE erhaelt; die Datei wird sofort geloescht.
#>
function Invoke-PgTool {
    param(
        [Parameter(Mandatory)][string]$Tool,
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$Password,
        [Parameter(Mandatory)]$Pg,
        [string]$StdIn = '',
        [int]$TimeoutSec = 120
    )
    $exe = Join-Path $Pg.Bin $Tool
    if (-not (Test-Path -LiteralPath $exe)) { throw "$Tool nicht gefunden: $exe" }
    if (-not (Test-Path -LiteralPath $script:StagingDir)) { New-Item -ItemType Directory -Path $script:StagingDir -Force | Out-Null }
    $pass = Join-Path $script:StagingDir ('snail_{0}.pgpass' -f [guid]::NewGuid().ToString('N'))
    try {
        # pgpass: Doppelpunkt und Backslash im Passwort maskieren
        $esc = $Password.Replace('\', '\\').Replace(':', '\:')
        Write-SecretFile -Path $pass -Text ("*:{0}:*:{1}:{2}`n" -f $Pg.Port, $Pg.Superuser, $esc)
        $all = @('-h', '127.0.0.1', '-p', [string]$Pg.Port, '-U', $Pg.Superuser, '-w') + $Arguments
        return (Invoke-ExeCapture -FilePath $exe -ArgumentList (ConvertTo-CmdArgs $all) -StdIn $StdIn -MixedOutput -TimeoutSec $TimeoutSec -Environment @{
            PGPASSFILE        = $pass
            PGPASSWORD        = $null     # eine geerbte Variable haette Vorrang
            PGCONNECT_TIMEOUT = '10'
            PGCLIENTENCODING  = 'UTF8'
        })
    } finally {
        if (Test-Path -LiteralPath $pass) { Remove-Item -LiteralPath $pass -Force -ErrorAction SilentlyContinue }
    }
}

# SQL ueber die Standardeingabe an psql (-f -), Ausgabe ohne Kopf (-t -A)
function Invoke-Psql {
    param(
        [Parameter(Mandatory)][string]$Sql,
        [Parameter(Mandatory)][string]$Password,
        [Parameter(Mandatory)]$Pg,
        [string]$Database = 'postgres',
        [switch]$NoThrow
    )
    $r = Invoke-PgTool -Tool 'psql.exe' -Pg $Pg -Password $Password -StdIn $Sql `
        -Arguments @('-X', '-q', '-t', '-A', '-v', 'ON_ERROR_STOP=1', '-d', $Database, '-f', '-')
    if ($r.ExitCode -ne 0 -and -not $NoThrow) { throw "psql meldet Fehler: $($r.Error.Trim() -replace '\s+', ' ')" }
    return $r
}

function Test-PgSuperuser {
    param([Parameter(Mandatory)]$Pg, [string]$Password)
    if ([string]::IsNullOrEmpty($Password)) { return [pscustomobject]@{ Ok = $false; Major = 0; Version = ''; Message = 'Kein Passwort.' } }
    try {
        $r = Invoke-Psql -Pg $Pg -Password $Password -NoThrow -Sql "SELECT current_setting('server_version_num') || '|' || current_setting('server_version');"
    } catch {
        return [pscustomobject]@{ Ok = $false; Major = 0; Version = ''; Message = $_.Exception.Message }
    }
    $line = @($r.Output -split "`r?`n" | Where-Object { $_ -match '^\d+\|' }) | Select-Object -First 1
    if ($r.ExitCode -eq 0 -and $line) {
        $num, $ver = $line -split '\|', 2
        $ver = ($ver -replace '\s.*$', '')
        return [pscustomobject]@{ Ok = $true; Major = [int]([math]::Floor([int]$num / 10000)); Version = $ver; Message = "Verbindung ok, PostgreSQL $ver" }
    }
    $msg = ($r.Error.Trim() -split "`r?`n" | Select-Object -First 1)
    return [pscustomobject]@{ Ok = $false; Major = 0; Version = ''; Message = $(if ($msg) { $msg } else { "psql Exitcode $($r.ExitCode)" }) }
}

# Gibt es Rolle und Datenbank schon, und wem gehoert die Datenbank?
function Get-PgObjectState {
    param([Parameter(Mandatory)]$Pg, [Parameter(Mandatory)][string]$Password, [Parameter(Mandatory)][string]$DbName, [Parameter(Mandatory)][string]$Role)
    foreach ($n in @($DbName, $Role)) { $m = Test-PgIdentifier $n; if ($m) { throw $m } }
    $sql = "SELECT (SELECT count(*) FROM pg_roles WHERE rolname = '$Role') || '|' || coalesce((SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = '$DbName'), '');"
    $r = Invoke-Psql -Pg $Pg -Password $Password -Sql $sql
    $line = @($r.Output -split "`r?`n" | Where-Object { $_ -match '^\d+\|' }) | Select-Object -First 1
    if (-not $line) { throw "Unerwartete Antwort von psql: $($r.Output.Trim())" }
    $cnt, $owner = $line -split '\|', 2
    return [pscustomobject]@{ RoleExists = ([int]$cnt -gt 0); DbExists = ($owner -ne ''); DbOwner = $owner }
}

<#
 Locale neuer Datenbanken (deutsche Volltextsuche, Sortierung, Trigramme;
 Plan D3 der Vorlage): Sortierung ICU de-DE, LC_COLLATE 'C', LC_CTYPE eine
 Locale mit UTF-8-Zeichenklassen - unter Linux C.UTF-8, unter Windows eine
 Windows-Locale (dort ist ENCODING 'UTF8' mit jeder Locale erlaubt, siehe
 PostgreSQL-Doku "Character Set Support"). Die Kandidaten werden der Reihe
 nach versucht; eine unbekannte Locale laesst CREATE DATABASE ohne Folgen
 scheitern.
#>
$script:DbIcuLocale = 'de-DE'

function Get-DbCtypeCandidates {
    param([string]$ServerVersion = '')
    # version(): "PostgreSQL 18.6 on x86_64-windows, compiled by msvc-19.44..., 64-bit"
    # (EDB/WIPP; aeltere: "Visual C++ build 1938") bzw. mingw
    if ($ServerVersion -match 'Visual C\+\+|msvc|mingw|windows') { return @('German_Germany.1252', 'de-DE') }
    return @('C.UTF-8', 'de_DE.UTF-8', 'en_US.UTF-8')
}

function Get-CreateDatabaseSql {
    param([Parameter(Mandatory)][string]$DbName, [Parameter(Mandatory)][string]$Role, [Parameter(Mandatory)][string]$Ctype)
    foreach ($n in @($DbName, $Role)) { $m = Test-PgIdentifier $n; if ($m) { throw $m } }
    if ($Ctype -notmatch '^[A-Za-z0-9_.@ -]{1,64}$') { throw "Ungueltige Locale fuer LC_CTYPE: '$Ctype'" }
    return ("CREATE DATABASE ""{0}"" OWNER ""{1}"" ENCODING 'UTF8' TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE '{2}' LC_COLLATE 'C' LC_CTYPE '{3}';" -f $DbName, $Role, $script:DbIcuLocale, $Ctype)
}

<#
 Locale einer Datenbank pruefen (nach dem Anlegen und bei jedem Lauf, auch
 Update): pg_database (Provider, ICU-Locale - ab PostgreSQL 17 datlocale,
 vorher daticulocale -, LC_CTYPE, LC_COLLATE), Probe to_tsvector('german',
 'Mueller Strasse' mit Umlaut/sz) = 'mull' + 'strass' und Sortierung Ae vor B.
 Umlaute als U&-Escapes (Skript nur ASCII). Aendert nichts.
#>
function Get-DbLocaleState {
    param([Parameter(Mandatory)]$Pg, [Parameter(Mandatory)][string]$Password, [Parameter(Mandatory)][string]$DbName)
    $m = Test-PgIdentifier $DbName; if ($m) { throw $m }
    $sql = "SELECT 'snail|' || d.datlocprovider::text || '|' || coalesce(to_jsonb(d)->>'datlocale', to_jsonb(d)->>'daticulocale', '') || '|' || d.datctype || '|' || d.datcollate || '|' || to_tsvector('german', U&'M\00FCller Stra\00DFe')::text || '|' || ((U&'\00C4pfel' COLLATE ""default"") < 'Birne')::text FROM pg_database d WHERE d.datname = current_database();"
    $r = Invoke-Psql -Pg $Pg -Password $Password -Database $DbName -Sql $sql
    $line = @($r.Output -split "`r?`n" | Where-Object { $_.StartsWith('snail|') }) | Select-Object -First 1
    if (-not $line) { throw "Unerwartete Antwort von psql: $($r.Output.Trim())" }
    return (ConvertFrom-DbLocaleLine $line)
}

# Antwortzeile von Get-DbLocaleState bewerten (eigene Funktion fuer die Tests)
function ConvertFrom-DbLocaleLine {
    param([Parameter(Mandatory)][string]$Line)
    $p = $Line -split '\|'
    $res = [pscustomobject]@{ Provider = $p[1]; IcuLocale = $p[2]; Ctype = $p[3]; Collate = $p[4]; TsVector = $p[5]; SortOk = ($p[6] -eq 'true'); Ok = $false; Problems = @(); Text = '' }
    $probs = @()
    if ($res.Provider -ne 'i' -or $res.IcuLocale -notmatch '^de([-_]|$)') { $probs += ("Sortierung: Provider '{0}', Locale '{1}' statt ICU {2}" -f $res.Provider, $res.IcuLocale, $script:DbIcuLocale) }
    if (@('C', 'POSIX', '') -contains $res.Ctype) { $probs += "LC_CTYPE '$($res.Ctype)' (Trigramme mit Umlauten falsch)" }
    if ($res.TsVector -notmatch "'mull'" -or $res.TsVector -notmatch "'strass'") { $probs += "Volltext: to_tsvector liefert $($res.TsVector) statt 'mull' 'strass'" }
    if (-not $res.SortOk) { $probs += 'Sortierung nach Codepunkten (Ae hinter Z)' }
    $res.Problems = $probs
    $res.Ok = ($probs.Count -eq 0)
    $desc = "Provider $($res.Provider), Locale '$($res.IcuLocale)', LC_CTYPE '$($res.Ctype)', LC_COLLATE '$($res.Collate)', to_tsvector $($res.TsVector)"
    $res.Text = if ($res.Ok) { "Locale passt ($desc)." } else { "Locale passt nicht fuer die deutsche Suche: $($probs -join '; '). ($desc) Bestehende Datenbanken aendert SNAIL nicht - Umzug per Sicherung und Wiederherstellung in eine neu angelegte Datenbank (Vorlage, docs/02-datenbank.md, Backup und Serverumzug)." }
    return $res
}

<#
 Rolle und Datenbank wie in docs/03:
   CREATE ROLE <user> LOGIN PASSWORD '...';
   CREATE DATABASE <db> OWNER <user> ENCODING 'UTF8' TEMPLATE template0
       LOCALE_PROVIDER icu ICU_LOCALE 'de-DE' LC_COLLATE 'C' LC_CTYPE '<Locale>';
 Wiederholbar: Rolle vorhanden -> ALTER ROLE mit dem Passwort, das in der
 config.php steht bzw. stehen wird. Datenbank vorhanden und gehoert der Rolle
 -> nichts zu tun; gehoert sie jemand anderem -> Fehler.
#>
function New-ProjectDatabase {
    param([Parameter(Mandatory)]$Pg, [Parameter(Mandatory)][string]$Password,
          [Parameter(Mandatory)][string]$DbName, [Parameter(Mandatory)][string]$Role, [Parameter(Mandatory)][string]$DbPassword,
          [string[]]$CtypeCandidates = @())
    $state = Get-PgObjectState -Pg $Pg -Password $Password -DbName $DbName -Role $Role
    $verifier = ConvertTo-ScramVerifier -Password $DbPassword
    if ($state.RoleExists) {
        Invoke-Psql -Pg $Pg -Password $Password -Sql "ALTER ROLE ""$Role"" WITH LOGIN PASSWORD '$verifier';" | Out-Null
        Write-Log "Rolle '$Role' vorhanden - Passwort angeglichen (als SCRAM-Hash übertragen)." 'Ok'
    } else {
        Invoke-Psql -Pg $Pg -Password $Password -Sql "CREATE ROLE ""$Role"" LOGIN PASSWORD '$verifier';" | Out-Null
        Write-Log "Rolle '$Role' angelegt (Passwort als SCRAM-Hash übertragen)." 'Ok'
    }
    if ($state.DbExists) {
        if ($state.DbOwner -ne $Role) { throw "Die Datenbank '$DbName' gibt es schon, sie gehört aber '$($state.DbOwner)' statt '$Role'." }
        Write-Log "Datenbank '$DbName' vorhanden (Eigentümer $Role)." 'Ok'
    } else {
        # CREATE DATABASE darf nicht in einer Transaktion laufen - eigener Aufruf
        if ($CtypeCandidates.Count -eq 0) {
            $ver = (Invoke-Psql -Pg $Pg -Password $Password -Sql 'SELECT version();').Output.Trim()
            $CtypeCandidates = @(Get-DbCtypeCandidates -ServerVersion $ver)
        }
        $done = $null; $last = ''
        foreach ($ct in $CtypeCandidates) {
            $r = Invoke-Psql -Pg $Pg -Password $Password -Sql (Get-CreateDatabaseSql -DbName $DbName -Role $Role -Ctype $ct) -NoThrow
            if ($r.ExitCode -eq 0) { $done = $ct; break }
            $last = ($r.Error.Trim() -replace '\s+', ' ')
            if ($last -notmatch 'locale') { break }
            Write-Log "LC_CTYPE '$ct' gibt es auf diesem Server nicht - naechster Versuch."
        }
        # ohne ICU im Server: "ICU is not supported in this build" - steht dann in $last
        if (-not $done) { throw ("CREATE DATABASE fehlgeschlagen (ICU {0}, LC_CTYPE versucht: {1}): {2}" -f $script:DbIcuLocale, ($CtypeCandidates -join ', '), $last) }
        Write-Log "Datenbank '$DbName' angelegt (Eigentuemer $Role, UTF8, template0, ICU $($script:DbIcuLocale), LC_COLLATE C, LC_CTYPE $done)." 'Ok'
    }
}

<#
 Sperre im Schritt "Datenbank" einer Neuinstallation: Gibt es Datenbank oder
 Rolle schon, wird sie nur uebernommen, wenn die Pruefung das als Fortsetzen
 desselben Ordners erkannt oder der Anwender das Uebernehmen bestaetigt hat.
#>
function Assert-DbNotExisting {
    param([Parameter(Mandatory)]$Pg, [Parameter(Mandatory)][string]$Password, [Parameter(Mandatory)][string]$DbName, [Parameter(Mandatory)][string]$Role)
    $s = Get-PgObjectState -Pg $Pg -Password $Password -DbName $DbName -Role $Role
    if ($s.DbExists -or $s.RoleExists) {
        $what = @()
        if ($s.DbExists) { $what += "Datenbank '$DbName'" }
        if ($s.RoleExists) { $what += "Rolle '$Role'" }
        throw ("{0} gibt es schon - übernommen wird nur nach Bestätigung auf der Seite ""Prüfen"" (Zurück, erneut prüfen)." -f ($what -join ' und '))
    }
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f [math]::Ceiling($Bytes / 1KB))
}

# Ordner fuer Sicherungen einer Installation: <Datenordner>\Sicherung
# (nicht im Programmordner - robocopy /MIR wuerde sie loeschen)
function Get-BackupRoot {
    param([Parameter(Mandatory)]$Plan)
    $base = if ($Plan.DataDir) { $Plan.DataDir } else { Get-ParentPath $Plan.Paths.Data }
    return [System.IO.Path]::Combine($base, 'Sicherung')
}

# Anzahl und Groesse vorhandener Sicherungen (fuer die Anzeige; SNAIL raeumt nie auf)
function Get-BackupInfo {
    param([Parameter(Mandatory)][string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) { return [pscustomobject]@{ Count = 0; Bytes = [long]0; Text = "noch keine ($Root)" } }
    $dirs = @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)
    $bytes = [long](@(Get-ChildItem -LiteralPath $Root -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum)
    return [pscustomobject]@{ Count = $dirs.Count; Bytes = $bytes; Text = ('{0} Sicherung(en), zusammen {1} in {2} - SNAIL löscht nie automatisch' -f $dirs.Count, (Format-Size $bytes), $Root) }
}

<#
 Sicherung vor einem Update: pg_dump (Custom-Format) und config.php nach
 <Datenordner>\Sicherung\<Zeit>\. Der Ordner Sicherung bekommt eigene Rechte
 (nur Administratoren/SYSTEM, Vererbung gekappt) - der App-Pool darf im
 Datenordner sonst aendern.
#>
function Backup-Installation {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][string]$Password)
    $root = Get-BackupRoot -Plan $Plan
    if (-not (Test-Path -LiteralPath $root)) { New-Item -ItemType Directory -Path $root -Force | Out-Null }
    Protect-AdminOnly -Path $root
    $dir = Join-Path $root ('{0:yyyyMMdd_HHmmss}' -f (Get-Date))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $Plan.ProgDir 'config.php') -Destination (Join-Path $dir 'config.php')
    $dump = Join-Path $dir ($Plan.DbName + '.dump')
    $r = Invoke-PgTool -Tool 'pg_dump.exe' -Pg $Plan.Pg -Password $Password -TimeoutSec 3600 -Arguments @('-Fc', '-f', $dump, '-d', $Plan.DbName)
    if ($r.ExitCode -ne 0) { throw "pg_dump fehlgeschlagen: $($r.Error.Trim() -replace '\s+', ' ')" }
    # Groesse wie auf "Pruefen": ganze Sicherung (Dump + config.php)
    $size = [long](@(Get-ChildItem -LiteralPath $dir -File | Measure-Object -Property Length -Sum).Sum)
    Write-Log ("Sicherung: {0} und config.php in {1} (zusammen {2})" -f (Split-Path -Leaf $dump), $dir, (Format-Size $size)) 'Ok'
    Write-Log 'Der Data-Ordner gehört in die reguläre Sicherung - SNAIL kopiert ihn nicht.'
    return [pscustomobject]@{ Dir = $dir; Bytes = [long]$size; Text = ('{0} ({1})' -f $dir, (Format-Size $size)) }
}

# Wie viele Benutzerkonten hat die Anwendung? (-1 = Tabelle fehlt / nicht lesbar)
function Get-UserCount {
    param([Parameter(Mandatory)]$Pg, [Parameter(Mandatory)][string]$Password, [Parameter(Mandatory)][string]$DbName)
    $r = Invoke-Psql -Pg $Pg -Password $Password -Database $DbName -NoThrow -Sql "SELECT 'n=' || count(*) FROM users;"
    if ($r.ExitCode -eq 0 -and $r.Output -match 'n=(\d+)') { return [int]$Matches[1] }
    return -1
}

# ==============================================================================
# 11) PHP: php.exe finden, Module pruefen, Projekt-Konsole aufrufen
# ==============================================================================

<#
 Sucht php.exe: einstellungen.phpExe -> C:\ProgramData\WIPP\php-pfad.txt ->
 die in IIS registrierte FastCGI-Anwendung (php-cgi.exe -> php.exe daneben) ->
 PATH (auch der maschinenweite) -> C:\Program Files\PHP.
#>
function Find-PhpExe {
    $cands = New-Object System.Collections.Generic.List[string]
    $add = {
        param([string]$p)
        if ([string]::IsNullOrWhiteSpace($p)) { return }
        $p = $p.Trim().Trim('"')
        if ($p -match '\.exe$') { $cands.Add($p) } else { $cands.Add((Join-Path $p 'php.exe')) }
    }
    & $add $script:Settings.PhpExe
    if (Test-Path -LiteralPath $script:WippPhpFile) {
        # ReadAllText entfernt ein BOM selbst
        try { & $add ([System.IO.File]::ReadAllText($script:WippPhpFile, [System.Text.Encoding]::UTF8).Trim()) } catch { }
    }
    if (Test-Path -LiteralPath $script:AppCmd) {
        try {
            $r = Invoke-AppCmd @('list', 'config', '-section:system.webServer/fastCgi')
            foreach ($m in [regex]::Matches(($r.Lines -join "`n"), 'fullPath="([^"]+?php-cgi\.exe)"', 'IgnoreCase')) {
                $cands.Add((Join-Path (Split-Path -Parent $m.Groups[1].Value) 'php.exe'))
            }
        } catch { }
    }
    $cmd = Get-Command php.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands.Add($cmd.Source) }
    try {
        foreach ($d in ([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';')) { if ($d.Trim()) { $cands.Add((Join-Path $d.Trim() 'php.exe')) } }
    } catch { }
    $cands.Add((Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'PHP\php.exe'))
    foreach ($c in $cands) {
        try { if (Test-Path -LiteralPath $c) { return (Resolve-Path -LiteralPath $c).Path } } catch { }
    }
    return $null
}

<#
 Server-Werte fuer KI ueber das DMS (Vorlage docs/03): memory_limit >= Mindestwert
 des Katalogs (werner 512, sonst 256; -1 = unbegrenzt), max_input_time -1.
 Gelesen mit php.exe - dieselbe php.ini wie php-cgi.exe, wenn beide im selben
 Ordner liegen (windows-pruefung.ps1 vergleicht das). Nur Hinweise.
#>
function Get-PhpServerWarnings {
    param([string]$Memory = '', [string]$MaxInputTime = '', [int]$MemoryMinMb = 0)
    $w = @()
    if ($Memory -and $MemoryMinMb -gt 0 -and $Memory.Trim() -ne '-1') {
        $mb = ConvertTo-Megabytes $Memory
        if ($mb -ge 0 -and $mb -lt $MemoryMinMb) { $w += ("php.ini: memory_limit {0} - fuer KI ueber das DMS mindestens {1}M (die Anwendung hebt es per ini_set selbst an, wenn das erlaubt ist)." -f $Memory, $MemoryMinMb) }
    }
    if ($MaxInputTime -and $MaxInputTime.Trim() -ne '-1') { $w += ("php.ini: max_input_time {0} - empfohlen -1 (grosse Uploads und KI-Anfragen brechen sonst ab)." -f $MaxInputTime) }
    return $w
}

# Version, Module und Upload-Grenzen von php.exe
function Get-PhpInfo {
    param([Parameter(Mandatory)][string]$Exe)
    $code = 'echo PHP_VERSION, "|", ini_get("upload_max_filesize"), "|", ini_get("post_max_size"), "|", implode(",", array_map("strtolower", get_loaded_extensions())), "|", ini_get("memory_limit"), "|", ini_get("max_input_time");'
    $r = Invoke-ExeCapture -FilePath $Exe -ArgumentList (ConvertTo-CmdArgs @('-r', $code)) -Utf8Output -TimeoutSec 60
    $line = @($r.Output -split "`r?`n" | Where-Object { $_ -match '^\d+\.\d+\.\d+.*\|' }) | Select-Object -First 1
    $info = [pscustomobject]@{ Version = $null; Text = ''; Upload = ''; Post = ''; Modules = @(); LoadErrors = @(); Memory = ''; MaxInputTime = '' }
    if ($line) {
        $parts = $line -split '\|'
        if ($parts[0] -match '^(\d+\.\d+\.\d+)') { $info.Version = [version]$Matches[1] }
        $info.Text = $parts[0]
        $info.Upload = $parts[1]; $info.Post = $parts[2]
        $info.Modules = @($parts[3] -split ',')
        if ($parts.Count -gt 5) { $info.Memory = $parts[4]; $info.MaxInputTime = $parts[5] }
    } else {
        $info.Text = ($r.Lines | Select-Object -First 1)
    }
    $info.LoadErrors = @($r.Lines | Where-Object { $_ -match 'Warning|Unable to load|Fatal' })
    return $info
}

# "250M" -> MB
function ConvertTo-Megabytes {
    param([string]$Value)
    if ($Value -match '^\s*(\d+)\s*([KMG]?)\s*$') {
        $n = [double]$Matches[1]
        switch ($Matches[2].ToUpperInvariant()) { 'K' { return $n / 1024 } 'G' { return $n * 1024 } 'M' { return $n } default { return $n / 1048576 } }
    }
    return -1
}

<#
 "php bin\console <Befehl>" im Programmordner. Zeilen mit einem Passwort
 (user:create: "Initiales Passwort: ...") kommen nicht ins Protokoll.
#>
# -ExitCodeChecked: einen Exit-Code ungleich 0 wertet der Aufrufer aus (z. B.
# user:create bei vorhandenem Benutzer) - dann keine Error-Zeile im Protokoll
# Protokoll-Stufe einer Konsolenzeile: Zeilen mit [OK]/[WARNUNG]/[FEHLER] nach ihrem
# Praefix (check), sonst nach dem Exit-Code des Befehls
function Get-ConsoleLineLevel {
    param([AllowEmptyString()][string]$Line, [int]$ExitCode, [switch]$ExitCodeChecked)
    if ($Line -match '^\s*\[\s*OK\s*\]') { return 'Ok' }
    if ($Line -match '^\s*\[\s*WARNUNG\s*\]') { return 'Warn' }
    if ($Line -match '^\s*\[\s*FEHLER\s*\]') { return 'Error' }
    if ($Line -match '^\s*\[\s*INFO\s*\]') { return 'Info' }
    if ($ExitCode -eq 0 -or $ExitCodeChecked) { return 'Info' }
    return 'Warn'
}

function Invoke-Console {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][string[]]$Arguments, [int]$TimeoutSec = 600, [switch]$ExitCodeChecked)
    $console = Join-Path (Join-Path $Plan.ProgDir 'bin') 'console'
    if (-not (Test-Path -LiteralPath $console)) { throw "Projekt-Konsole nicht gefunden: $console" }
    Write-Log ("php bin\console {0}" -f ($Arguments -join ' '))
    $r = Invoke-ExeCapture -FilePath $Plan.PhpExe -ArgumentList (ConvertTo-CmdArgs (@($console) + $Arguments)) -WorkingDirectory $Plan.ProgDir -Utf8Output -TimeoutSec $TimeoutSec
    foreach ($l in $r.Lines) {
        $shown = if ($l -match 'Passwort:\s*\S') { ($l -replace '(Passwort:\s*).*$', '$1********') } else { $l }
        Write-Log ('  ' + $shown) (Get-ConsoleLineLevel -Line $l -ExitCode $r.ExitCode -ExitCodeChecked:$ExitCodeChecked)
    }
    Write-Log ("Exit-Code {0}" -f $r.ExitCode) $(if ($r.ExitCode -eq 0) { 'Ok' } elseif ($ExitCodeChecked) { 'Info' } else { 'Error' })
    return $r
}

function Invoke-ConsoleMigrate {
    param([Parameter(Mandatory)]$Plan)
    $r = Invoke-Console -Plan $Plan -Arguments @('migrate')
    if ($r.ExitCode -ne 0) { throw "Migrationen fehlgeschlagen (php bin\console migrate): $(Get-ErrorLine -Lines $r.Lines)" }
    $count = @($r.Lines | Where-Object { $_ -match '^\s*\[OK\]' }).Count
    # DMS (A5): "Anmeldestelle eingerichtet: N aktive(r) Benutzer ..." (einmalig)
    $provider = @($r.Lines | Where-Object { $_ -match 'Anmeldestelle eingerichtet' }) | Select-Object -First 1
    if ($provider) { Write-Log ('Anmeldestelle: ' + $provider.Trim()) 'Ok' }
    return [pscustomobject]@{ Count = $count; UpToDate = (($r.Lines -join ' ') -match 'Keine offenen Migrationen'); Provider = [string]$provider }
}

# Aussagekraeftige Fehlerzeile aus einer Ausgabe: die erste mit [FEHLER]/Fehler,
# sonst die letzte, die nicht nur aus Zeichen wie ^ oder ~ besteht (PostgreSQL markiert so die Stelle)
function Get-ErrorLine {
    param([string[]]$Lines)
    $hit = @($Lines | Where-Object { $_ -match '\[FEHLER\]|FEHLER|Fehler|Error|Exception' }) | Select-Object -First 1
    if (-not $hit) { $hit = @($Lines | Where-Object { $_ -match '[\p{L}\d]' }) | Select-Object -Last 1 }
    return ([string]$hit).Trim()
}

<#
 Erster Administrator. Die Konsole gibt das Initialpasswort aus (Wechsel beim
 ersten Login erzwungen). Gibt es den Benutzer schon, ist das kein Fehler -
 das Passwort bleibt dann unveraendert.
#>
function Invoke-ConsoleUserCreate {
    param([Parameter(Mandatory)]$Plan, [string]$Email = '')
    $a = $Plan.Inst.Admin
    $cmdArgs = @('user:create', $a.Login, $a.Name, 'admin')
    if ($Email) { $cmdArgs += $Email }
    $r = Invoke-Console -Plan $Plan -Arguments $cmdArgs -TimeoutSec 120 -ExitCodeChecked
    $all = $r.Lines -join "`n"
    if ($r.ExitCode -eq 0) {
        if ($all -match 'Initiales Passwort:\s*(\S+)') {
            return [pscustomobject]@{ Existed = $false; Passwort = $Matches[1]; Text = "Benutzer '$($a.Login)' angelegt" }
        }
        throw 'user:create meldet Erfolg, aber kein Initialpasswort in der Ausgabe - bitte Protokoll prüfen.'
    }
    if ($all -match 'existiert bereits') {
        Write-Log "Benutzer '$($a.Login)' existiert bereits - Passwort bleibt unverändert (Notfall: php bin\console user:password $($a.Login))."
        return [pscustomobject]@{ Existed = $true; Passwort = $null; Text = "Benutzer '$($a.Login)' war bereits vorhanden" }
    }
    throw "Administrator konnte nicht angelegt werden (php bin\console user:create): $(Get-ErrorLine -Lines $r.Lines)"
}

<#
 "check": Selbstpruefung der Anwendung. Exit 0 = startklar (Warnungen
 erlaubt), 1 = mindestens ein Fehler. Ausgabezeilen:
   [WARNUNG] services.json
             Hinweis ...              <- eingerueckt
             Detail: ...
#>
function ConvertFrom-CheckOutput {
    param([string[]]$Lines)
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($l in $Lines) {
        if ($l -match '^\[\s*(OK|WARNUNG|FEHLER|INFO)\s*\]\s*(.*)$') {
            $items.Add([pscustomobject]@{ Status = $Matches[1]; Label = $Matches[2].Trim(); Hint = '' })
        } elseif ($l -match '^\s{4,}(\S.*)$' -and $items.Count -gt 0) {
            $last = $items[$items.Count - 1]
            $last.Hint = ($last.Hint + ' ' + ($Matches[1].Trim() -replace '^\|\s*', '')).Trim()
        }
    }
    return $items.ToArray()
}

function Invoke-ConsoleCheck {
    param([Parameter(Mandatory)]$Plan)
    $r = Invoke-Console -Plan $Plan -Arguments @('check') -TimeoutSec 180
    [pscustomobject]@{
        Ok       = ($r.ExitCode -eq 0)
        ExitCode = $r.ExitCode
        Items    = (ConvertFrom-CheckOutput -Lines $r.Lines)
        Summary  = ($r.Lines | Where-Object { $_ -match '^Ergebnis:' } | Select-Object -Last 1)
    }
}

<#
 Python fuer Dienste mit "braucht": ["python"]. Gesucht wird im PATH (ohne
 den Platzhalter aus dem Microsoft Store unter WindowsApps), im
 maschinenweiten PATH und in der Registry (PythonCore, so installiert es WIPP
 systemweit). Die Skripte selbst startet die Anwendung ueber tasks:run.
#>
function Find-PythonExe {
    $cands = New-Object System.Collections.Generic.List[string]
    foreach ($c in @(Get-Command python.exe -All -ErrorAction SilentlyContinue)) { $cands.Add([string]$c.Source) }
    try {
        foreach ($d in ([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';')) { if ($d.Trim()) { $cands.Add((Join-Path $d.Trim() 'python.exe')) } }
    } catch { }
    foreach ($hive in @('HKLM:\SOFTWARE\Python\PythonCore', 'HKLM:\SOFTWARE\WOW6432Node\Python\PythonCore', 'HKCU:\SOFTWARE\Python\PythonCore')) {
        foreach ($k in @(Get-ChildItem -LiteralPath $hive -ErrorAction SilentlyContinue | Sort-Object { try { [version]($_.PSChildName -replace '[^\d.]', '') } catch { [version]'0.0' } } -Descending)) {
            try {
                $ip = Get-ItemProperty -LiteralPath (Join-Path $k.PSPath 'InstallPath') -ErrorAction Stop
                if ($ip.ExecutablePath) { $cands.Add([string]$ip.ExecutablePath) }
                elseif ($ip.'(default)') { $cands.Add((Join-Path ([string]$ip.'(default)') 'python.exe')) }
            } catch { }
        }
    }
    foreach ($c in $cands) {
        if ($c -match '\\WindowsApps\\') { continue }
        try { if (Test-Path -LiteralPath $c -PathType Leaf) { return (Resolve-Path -LiteralPath $c).Path } } catch { }
    }
    return $null
}

# ==============================================================================
# 12) Skripte der Vorlage: Windows-Aufgabe, Pruefskript
# ==============================================================================

<#
 setup\Aufgabenplanung\aufgabe_erstellen.ps1 -ProjektPfad -PhpExe -Unbeaufsichtigt
 Rueckgabe: 0 = eingerichtet, 1 = Fehler, 2 = Rechte fehlen, 3 = Programmordner unklar
#>
function Invoke-TaskScript {
    param([Parameter(Mandatory)]$Plan)
    $file = Join-Path $Plan.ProgDir 'setup\Aufgabenplanung\aufgabe_erstellen.ps1'
    if (-not (Test-Path -LiteralPath $file)) {
        return [pscustomobject]@{ Ok = $false; Text = "Skript fehlt: $file" }
    }
    $a = ConvertTo-CmdArgs @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $file,
        '-ProjektPfad', $Plan.ProgDir, '-PhpExe', $Plan.PhpExe, '-Unbeaufsichtigt')
    $r = Invoke-ExeCapture -FilePath $script:PowerShell -ArgumentList $a -TimeoutSec 300
    foreach ($l in $r.Lines) { Write-Log ('  ' + $l) }
    $text = switch ($r.ExitCode) {
        0 { "Windows-Aufgabe '\AK\$($Plan.Ordner) Aufgabenplanung' eingerichtet" }
        1 { 'Fehler beim Anlegen der Aufgabe' }
        2 { 'keine Administratorrechte' }
        3 { 'Programmordner unklar (bin\console nicht gefunden)' }
        default { "unerwarteter Exitcode $($r.ExitCode)" }
    }
    if ($r.ExitCode -ne 0) {
        $last = @($r.Lines) | Select-Object -Last 1
        if ($last) { $text += ': ' + $last.Trim() }
    }
    Write-Log ("aufgabe_erstellen.ps1: Exitcode {0} - {1}" -f $r.ExitCode, $text) $(if ($r.ExitCode -eq 0) { 'Ok' } else { 'Error' })
    $first = ''
    if ($r.ExitCode -eq 0) { $first = Start-TaskOnce -Name "$($Plan.Ordner) Aufgabenplanung" }
    return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0); Text = $text; FirstRun = $first }
}

<#
 Die neue Windows-Aufgabe einmal anstossen: zeigt, dass sie als SYSTEM laeuft,
 und check/windows-pruefung melden danach nicht "tasks:run noch nie
 aufgerufen". tasks:run darf jederzeit laufen (die Anwendung entscheidet, was
 faellig ist). Wartet hoechstens 2 Minuten.
#>
<#
 Windows-Aufgaben einer Installation waehrend Aktualisieren/Wiederholen
 anhalten (SNAIL 7.11): sonst kann ein jobs:work-Lauf im Minutentakt mit halb
 kopiertem Code bzw. waehrend der Migration laufen. Gemeint sind die Aufgaben
 unter \AK\ mit dem Namen "<Ordner> Aufgabenplanung" bzw. "<Ordner> <...>"
 (Leerzeichen nach dem Ordner: "projekt-beispiel ..." gehoert nicht zu "projekt").
 Nur Aufgaben, die SNAIL selbst deaktiviert hat, werden wieder aktiviert - eine
 vom Admin deaktivierte bleibt aus. Ein laufendes Exemplar wird nicht beendet,
 SNAIL wartet hoechstens $script:TaskWaitSeconds und bricht dann ab, bevor
 etwas geaendert ist (die Aufgaben werden dabei wieder aktiviert).
#>
$script:TaskWaitSeconds = 300

function Select-ProjectTaskNames {
    param($Names = @(), [Parameter(Mandatory)][string]$Ordner)
    $own = "$Ordner Aufgabenplanung"
    return @(@($Names) | Where-Object { $_ -and ($_ -ieq $own -or ([string]$_).StartsWith("$Ordner ", [System.StringComparison]::OrdinalIgnoreCase)) })
}

# Warten, bis keine der Aufgaben mehr laeuft. $GetState: { param($name) 'Running'|'Ready'|... }
function Wait-ProjectTasksIdle {
    param([Parameter(Mandatory)][string[]]$Names, [Parameter(Mandatory)][scriptblock]$GetState, [int]$TimeoutSec = $script:TaskWaitSeconds, [int]$PollMs = 1000)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $lastLog = -15   # erste Zeile sofort, dann alle 15 s
    while ($true) {
        $running = @($Names | Where-Object { [string](& $GetState $_) -eq 'Running' })
        if ($running.Count -eq 0) { return [pscustomobject]@{ Idle = $true; Running = @(); Seconds = [int]$sw.Elapsed.TotalSeconds } }
        if ($sw.Elapsed.TotalSeconds -ge $TimeoutSec) { return [pscustomobject]@{ Idle = $false; Running = $running; Seconds = [int]$sw.Elapsed.TotalSeconds } }
        $sec = [int]$sw.Elapsed.TotalSeconds
        if ($sec -ge $lastLog + 15) {
            Write-Log ("Warte auf laufende Windows-Aufgabe(n): {0} ({1} s von hoechstens {2} s)" -f ($running -join ', '), $sec, $TimeoutSec)
            $lastLog = $sec
        }
        if ($script:AbortRequested) { return [pscustomobject]@{ Idle = $false; Running = $running; Seconds = $sec } }
        $steps = [math]::Max(1, [int]($PollMs / 100))
        for ($k = 0; $k -lt $steps; $k++) { Start-Sleep -Milliseconds 100; Invoke-UiPump }
    }
}

# Aufgaben der Installation deaktivieren und laufende abwarten; liefert die Namen, die SNAIL deaktiviert hat
function Suspend-ProjectTasks {
    param([Parameter(Mandatory)][string]$Ordner)
    $all = @()
    try { $all = @(Get-ScheduledTask -TaskPath '\AK\' -ErrorAction SilentlyContinue | ForEach-Object { $_.TaskName }) } catch { $all = @() }
    $names = @(Select-ProjectTaskNames -Names $all -Ordner $Ordner)
    if ($names.Count -eq 0) { Write-Log "Keine Windows-Aufgabe unter \AK\ fuer $Ordner - nichts anzuhalten."; return @() }
    $disabled = New-Object System.Collections.Generic.List[string]
    foreach ($n in $names) {
        $t = Get-ScheduledTask -TaskPath '\AK\' -TaskName $n
        if ([string]$t.State -eq 'Disabled') { Write-Log "Windows-Aufgabe '\AK\$n' ist schon deaktiviert - bleibt so (wird danach nicht aktiviert)."; continue }
        Disable-ScheduledTask -TaskPath '\AK\' -TaskName $n | Out-Null
        $disabled.Add($n)
        Write-Log "Windows-Aufgabe '\AK\$n' deaktiviert (fuer die Dauer der Aktualisierung)." 'Ok'
    }
    $script:SuspendedTasks = $disabled.ToArray()
    $w = Wait-ProjectTasksIdle -Names $names -GetState { param($n) (Get-ScheduledTask -TaskPath '\AK\' -TaskName $n).State }
    if (-not $w.Idle) {
        throw ("Windows-Aufgabe(n) {0} laufen nach {1} s noch - abgebrochen, bevor etwas geaendert wurde (die Aufgaben werden wieder aktiviert). Spaeter erneut versuchen oder den laufenden Auftrag abwarten (php bin\console jobs:status)." -f ($w.Running -join ', '), $w.Seconds)
    }
    Write-Log ("Keine Windows-Aufgabe von {0} laeuft mehr ({1} s gewartet)." -f $Ordner, $w.Seconds) 'Ok'
    return $disabled.ToArray()
}

function Resume-ProjectTasks {
    param([string[]]$Names = @(), [string]$Why = '')
    foreach ($n in @($Names)) {
        try {
            Enable-ScheduledTask -TaskPath '\AK\' -TaskName $n | Out-Null
            Write-Log ("Windows-Aufgabe '\AK\{0}' wieder aktiviert{1}." -f $n, $(if ($Why) { " ($Why)" } else { '' })) 'Ok'
        } catch {
            Write-Log ("Windows-Aufgabe '\AK\{0}' konnte nicht aktiviert werden: {1} - bitte in der Aufgabenplanung von Hand aktivieren." -f $n, $_.Exception.Message) 'Error'
        }
    }
    $script:SuspendedTasks = @()
}

function Start-TaskOnce {
    param([Parameter(Mandatory)][string]$Name)
    try {
        Start-ScheduledTask -TaskPath '\AK\' -TaskName $Name
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        do {
            for ($k = 0; $k -lt 10; $k++) { Start-Sleep -Milliseconds 100; Invoke-UiPump }
            $state = [string](Get-ScheduledTask -TaskPath '\AK\' -TaskName $Name).State
        } while ($state -eq 'Running' -and $sw.Elapsed.TotalSeconds -lt 120)
        $info = Get-ScheduledTaskInfo -TaskPath '\AK\' -TaskName $Name
        $res = [int64]$info.LastTaskResult
        $text = switch ($res) {
            0       { 'erster Lauf ohne Fehler' }
            1       { 'erster Lauf: eine Aufgabe ist fehlgeschlagen (php bin\console tasks:status)' }
            267009  { 'erster Lauf läuft noch' }
            267011  { 'noch nicht gelaufen' }
            default { 'erster Lauf: Ergebnis 0x{0:X}' -f $res }
        }
        Write-Log "Windows-Aufgabe '\AK\$Name' angestoßen: $text" $(if ($res -eq 0) { 'Ok' } else { 'Warn' })
        return $text
    } catch {
        Write-Log "Windows-Aufgabe konnte nicht angestoßen werden: $($_.Exception.Message)" 'Warn'
        return 'nicht angestoßen'
    }
}

<#
 tools\windows-pruefung.ps1 unter Windows PowerShell 5.1 (das IIS-Modul laeuft
 nicht unter PowerShell 7). Aendert nichts, schreibt einen Bericht.
#>
function Invoke-WindowsCheck {
    param([Parameter(Mandatory)]$Plan)
    $file = Join-Path $Plan.ProgDir 'tools\windows-pruefung.ps1'
    if (-not (Test-Path -LiteralPath $file)) {
        return [pscustomobject]@{ Ok = $false; Ran = $false; Errors = 0; Warnings = 0; Items = @(); Report = ''; Text = "Prüfskript fehlt: $file" }
    }
    Initialize-SnailDir
    if (-not (Test-Path -LiteralPath $script:ReportDir)) { New-Item -ItemType Directory -Path $script:ReportDir -Force | Out-Null }
    $report = Join-Path $script:ReportDir ('{0}_{1:yyyyMMdd_HHmmss}.txt' -f $Plan.Ordner, (Get-Date))
    # Ohne bekannten Port (Website ohne http-Binding) laeuft das Skript ohne HTTP-Pruefungen
    $url = if ($Plan.Inst.Port -gt 0) { "http://localhost:$($Plan.Inst.Port)" } else { '' }
    $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $file, '-ProjektPfad', $Plan.ProgDir, '-PhpExe', $Plan.PhpExe, '-Bericht', $report)
    if ($url) { $list += @('-Url', $url) }
    $a = ConvertTo-CmdArgs $list
    $r = Invoke-ExeCapture -FilePath $script:PowerShell -ArgumentList $a -WorkingDirectory $Plan.ProgDir -TimeoutSec 900
    $items = New-Object System.Collections.Generic.List[object]
    $fehler = 0; $warn = 0
    foreach ($l in $r.Lines) {
        Write-Log ('  ' + $l)
        if ($l -match '^\[(FEHLER|WARNUNG)\s*\]\s*(.*)$') {
            $items.Add([pscustomobject]@{ Status = $Matches[1]; Label = $Matches[2].Trim(); Hint = '' })
            if ($Matches[1] -eq 'FEHLER') { $fehler++ } else { $warn++ }
        } elseif ($l -match '^\s{6,}(\S.*)$' -and $items.Count -gt 0 -and $items[$items.Count - 1].Hint -eq '') {
            $items[$items.Count - 1].Hint = $Matches[1].Trim()
        }
    }
    $text = "$fehler Fehler, $warn Warnung(en) - Bericht: $report"
    Write-Log ("windows-pruefung.ps1 -Url {0}: {1}" -f $url, $text) $(if ($fehler -eq 0) { 'Ok' } else { 'Warn' })
    return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0); Ran = $true; Errors = $fehler; Warnings = $warn; Items = $items.ToArray(); Report = $report; Text = $text }
}

# ==============================================================================
# 13) Zugangsdaten ablegen
# ==============================================================================

<#
 C:\ProgramData\SNAIL\zugangsdaten\<Ordner>.txt (nur Administratoren/SYSTEM).
 Vorhandene Werte bleiben erhalten (z. B. das Initialpasswort eines frueheren
 Laufs), neue ueberschreiben sie. Fehler brechen die Installation nicht ab.
#>
function Save-InstallCredentials {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][hashtable]$Values)
    $file = Join-Path $script:CredDir ($Plan.Ordner + '.txt')
    try {
        Initialize-SnailDir
        if (-not (Test-Path -LiteralPath $script:CredDir)) { New-Item -ItemType Directory -Path $script:CredDir -Force | Out-Null }
        $map = [ordered]@{}
        $old = Read-KeyValueFile -Path $file
        $order = @('format', 'dienst', 'installation', 'mandant_name', 'ordner', 'url', 'lokal', 'db_host', 'db_port', 'db_name', 'db_benutzer', 'db_passwort', 'app_key', 'program_token', 'admin_login', 'admin_initialpasswort')
        foreach ($k in $order) { if ($old -and $old.ContainsKey($k)) { $map[$k] = $old[$k] } }
        if ($old) { foreach ($k in $old.Keys) { if (-not $map.Contains($k)) { $map[$k] = $old[$k] } } }
        $map['format'] = [string]$script:FormatVersion
        $map['dienst'] = $Plan.Inst.Service.Key
        $map['installation'] = $Plan.Inst.Key
        $map['mandant_name'] = $Plan.Inst.Name
        $map['ordner'] = $Plan.ProgDir
        $map['url'] = $Plan.Inst.Url
        $map['lokal'] = "http://localhost:$($Plan.Inst.Port)/"
        foreach ($k in $Values.Keys) { if ($null -ne $Values[$k] -and [string]$Values[$k] -ne '') { $map[$k] = [string]$Values[$k] } }
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine("# SNAIL - Zugangsdaten $($Plan.Inst.Display)")
        [void]$sb.AppendLine(('# Stand: {0:yyyy-MM-dd HH:mm} auf {1}' -f (Get-Date), $env:COMPUTERNAME))
        [void]$sb.AppendLine('# Diese Datei enthaelt Klartextpasswoerter. Nach dem Uebertragen in den')
        [void]$sb.AppendLine('# Passwortmanager bitte loeschen. Das DB-Passwort steht auch in der config.php,')
        [void]$sb.AppendLine('# das Initialpasswort gilt nur bis zum ersten Login (Wechsel erzwungen).')
        if ($map.Contains('program_token')) {
            [void]$sb.AppendLine('# program_token (= auth.program_token): Anmeldung dieses Programms am DMS. Ein neues')
            [void]$sb.AppendLine('# erzeugt nur "php bin\console api:token" im Ordner des DMS (das alte wird dabei ungueltig).')
        }
        if ($map.Contains('app_key')) {
            [void]$sb.AppendLine('# app_key (= app.key in der config.php): mit der config.php sichern und im')
            [void]$sb.AppendLine('# Passwortmanager ablegen - ohne ihn sind gespeicherte Passwoerter verloren.')
        }
        foreach ($k in $map.Keys) { [void]$sb.AppendLine(('{0}={1}' -f $k, $map[$k])) }
        Write-SecretFile -Path $file -Text ($sb.ToString() -replace "`r?`n", "`r`n")
        Write-Log "Zugangsdaten abgelegt: $file (nur Administratoren/SYSTEM)" 'Ok'
    } catch {
        Write-Log "Zugangsdaten konnten nicht abgelegt werden ($file): $($_.Exception.Message)" 'Warn'
    }
    return $file
}

# ==============================================================================
# 13a) Anmeldung ueber das DMS (A5, Vertrag in docs/03 der Vorlage)
# ==============================================================================

<#
 Je Mandant ist das DMS (werner, auth.mode provider) die Anmeldestelle; die
 anderen Programme desselben Mandanten melden sich darueber an (auth.mode dms,
 Programm-Token aus "php bin\console api:token" im Ordner des DMS). SNAIL
 installiert immer genau eine Installation je Lauf - "DMS zuerst" heisst: ein
 Programm wird nur angebunden, wenn das DMS des Mandanten schon am Server ist,
 sonst bleibt es lokal (Hinweis auf "Pruefen"). Vorhandene lokale Programme
 stellt SNAIL nicht um (Vorlage docs/03, Punkt 7: bewusster Schritt).
#>
$script:ProgramTokenPattern = '^pt1_[A-Za-z0-9_-]{43}$'

# Rolle einer Installation: provider (DMS), dms (Programm mit DMS) oder local.
# $Instances: am Server erkannte Installationen (Get-InstalledInstances).
function Get-DmsPlan {
    param([Parameter(Mandatory)]$Target, $Instances = @(), [bool]$TemplateKnowsAuth = $true, $Catalog = @())
    $res = [pscustomobject]@{ Role = 'local'; Dms = $null; Hints = @() }
    $hints = New-Object System.Collections.Generic.List[object]
    $svc = $Target.Service
    $own = if ($Target.Kind -ne 'new') { $Target.Instance } else { $null }
    if ($svc.IsDms -or ($own -and $own.AuthMode -eq 'provider')) {
        $res.Role = 'provider'
        if (-not $TemplateKnowsAuth) {
            $hints.Add(@{ Level = 'Warn'; Text = 'Die Vorlage dieses Programmcodes kennt den Bereich auth nicht (CONFIG_VERSION < 5) - keine Anmeldestelle.' })
            $res.Role = 'local'
        } elseif ($own -and $own.AuthMode -ne 'provider') {
            $hints.Add(@{ Level = 'Warn'; Text = ("auth.mode der vorhandenen config.php ist '{0}' statt provider - SNAIL stellt eine vorhandene Installation nicht um (von Hand: 'mode' => 'provider', danach migrate)." -f $own.AuthMode) })
        } else {
            $hints.Add(@{ Level = 'Ok'; Text = ("Anmeldestelle (DMS) fuer den Mandanten '{0}': auth.mode provider, local_url in der services.json, migrate richtet sie ein." -f $Target.Key) })
        }
        $res.Hints = $hints.ToArray()
        return $res
    }
    # DMS des Mandanten: Dienste mit anmeldestelle im Katalog zuerst
    $catDms = @($Catalog | Where-Object { $_.IsDms } | ForEach-Object { [string]$_.Key })
    $found = @($Instances | Where-Object { -not $_.Error -and $_.AuthMode -eq 'provider' -and $_.Key -ceq $Target.Key -and $_.Ordner -ne $Target.Ordner })
    $dmsList = @(@($found | Where-Object { $catDms -contains $_.ServiceKey }) + @($found | Where-Object { $catDms -notcontains $_.ServiceKey }))
    # nicht lesbare Installation, die nach dem DMS dieses Mandanten aussieht (Ordner <dms> bzw. <dms>-<mandant>)
    foreach ($b in @($Instances | Where-Object { $_.Error -and $_.Ordner -ne $Target.Ordner })) {
        foreach ($k in $catDms) {
            if ($b.Ordner -ieq $k -or $b.Ordner -ieq ("{0}-{1}" -f $k, $Target.Key)) {
                $hints.Add(@{ Level = 'Warn'; Text = ("Installation {0} ist nicht lesbar ({1}) - ist es das DMS dieses Mandanten, erst dort den Fehler beheben, sonst bleibt die Anmeldung ueber das DMS aus." -f $b.Ordner, $b.Error) })
            }
        }
    }
    if ($own) {
        if ($own.AuthMode -eq 'dms') {
            $res.Role = 'dms'
            # nur das eingetragene DMS (auth.dms_service), kein Rueckfall auf ein anderes
            $res.Dms = if ($own.AuthDmsService) { @($dmsList | Where-Object { $_.ServiceKey -ceq $own.AuthDmsService }) | Select-Object -First 1 } else { $null }
            if (-not $own.AuthDmsService) {
                $hints.Add(@{ Level = 'Warn'; Text = "auth.mode ist dms, auth.dms_service aber leer - SNAIL waehlt kein DMS (in der config.php den Dienst des DMS eintragen, z. B. 'werner'); check wird scheitern." })
            } elseif ($res.Dms) {
                $hints.Add(@{ Level = 'Ok'; Text = ("Anmeldung ueber das DMS {0} ({1}): Programm-Token bleibt, wenn check es annimmt; sonst neu im Ordner des DMS." -f $res.Dms.Display, $res.Dms.Ordner) })
            } else {
                $hints.Add(@{ Level = 'Warn'; Text = ("Das Programm meldet sich ueber das DMS '{0}' an, dieses DMS ist fuer den Mandanten auf diesem Server aber nicht zu finden (ein anderes DMS wird nicht verwendet) - check wird scheitern." -f $own.AuthDmsService) })
            }
        } elseif ($dmsList.Count -gt 0) {
            $hints.Add(@{ Level = 'Info'; Text = ("Das Programm meldet sich lokal an; das DMS {0} ist da. Umstellen auf das DMS ist ein bewusster Schritt - SNAIL stellt vorhandene Programme nicht um." -f $dmsList[0].Display) })
        }
        $res.Hints = $hints.ToArray()
        return $res
    }
    if ($dmsList.Count -eq 0) {
        $cat = @($Catalog | Where-Object { $_.IsDms }) | Select-Object -First 1
        $tip = if ($cat) { " Fuer die Anmeldung ueber das DMS zuerst {0} fuer diesen Mandanten installieren." -f $cat.Name } else { '' }
        $hints.Add(@{ Level = 'Info'; Text = ("Kein DMS fuer den Mandanten '{0}' auf diesem Server - das Programm meldet sich lokal an (auth.mode local).{1}" -f $Target.Key, $tip) })
    } elseif (-not $TemplateKnowsAuth) {
        $hints.Add(@{ Level = 'Warn'; Text = 'Das DMS ist da, die Vorlage dieses Programmcodes kennt den Bereich auth aber nicht (CONFIG_VERSION < 5) - das Programm bleibt lokal.' })
    } else {
        $res.Role = 'dms'
        $res.Dms = $dmsList[0]
        if ($dmsList.Count -gt 1) {
            $hints.Add(@{ Level = 'Warn'; Text = ("Mehrere DMS fuer den Mandanten '{0}': {1} - verwendet wird {2}." -f $Target.Key, (($dmsList | ForEach-Object { $_.Ordner }) -join ', '), $res.Dms.Ordner) })
        }
        $hints.Add(@{ Level = 'Ok'; Text = ("Anmeldung ueber das DMS {0} ({1}): auth.mode dms, Programm-Token per api:token im Ordner des DMS, Notfallkonto 'notfall'." -f $res.Dms.Display, $res.Dms.Ordner) })
    }
    $res.Hints = $hints.ToArray()
    return $res
}

# Programm-Token im Ordner des DMS erzeugen. stdout = genau das Token (nie ins
# Protokoll), stderr = Hinweise (ins Protokoll). Jeder Aufruf entwertet ein
# vorhandenes Token dieses Programms.
function New-DmsProgramToken {
    param([Parameter(Mandatory)]$Dms, [Parameter(Mandatory)][string]$PhpExe, [Parameter(Mandatory)][string]$Service,
          [Parameter(Mandatory)][string]$Installation, [string]$Name = '')
    $console = Join-Path (Join-Path $Dms.ProgDir 'bin') 'console'
    if (-not (Test-Path -LiteralPath $console)) { throw "Konsole des DMS nicht gefunden: $console" }
    $a = @($console, 'api:token', $Service, $Installation)
    if ($Name) { $a += "--name=$Name" }
    Write-Log ("php bin\console api:token {0} {1} im Ordner des DMS {2}" -f $Service, $Installation, $Dms.ProgDir)
    $maybe = ' Im DMS kann trotzdem ein neues Token ausgestellt und das bisherige damit ungueltig sein (php bin\console api:tokens im DMS); "Einrichtung wiederholen" erzeugt dann ein neues.'
    try {
        $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs $a) -WorkingDirectory $Dms.ProgDir -Utf8Output -TimeoutSec 120
    } catch {
        throw ("api:token im DMS: {0}{1}" -f $_.Exception.Message, $maybe)
    }
    $errLines = @(([string]$r.Error) -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    foreach ($l in $errLines) { Write-Log ('  ' + (Hide-ProgramToken $l.Trim())) }
    if ($r.ExitCode -ne 0) {
        throw ("api:token im DMS fehlgeschlagen (Exit-Code {0}): {1}" -f $r.ExitCode, $(if ($errLines.Count -gt 0) { Hide-ProgramToken $errLines[-1].Trim() } else { 'siehe Protokoll' }))
    }
    $sel = Select-ProgramTokenLine -Output ([string]$r.Output)
    foreach ($l in $sel.Others) { Write-Log ('  api:token, weitere Ausgabe auf stdout: ' + $l) 'Warn' }
    if (-not $sel.Token) {
        throw ("api:token lieferte {0} - nichts uebernommen.{1}" -f $(if ($sel.Count -gt 1) { 'mehrere Zeilen im Format pt1_...' } else { 'keine Zeile im Format pt1_... (47 Zeichen)' }), $maybe)
    }
    Write-Log ("Programm-Token fuer {0}/{1} im DMS erzeugt (Wert nur in config.php und Zugangsdatei)." -f $Service, $Installation) 'Ok'
    return $sel.Token
}

<#
 Programmzugriff im DMS (Vorlage v1.24, docs/03 Schritt 3a): allen aktiven
 Admins des DMS Zugriff auf das Programm geben -
   php bin\console dms:programmzugriff <dienst> --installation=<mandant> --admins
 im Ordner des DMS. stdout je Benutzer "gegeben: <login>" | "bestand: <login>" |
 "unbekannt: <login>" (ins Protokoll, keine Geheimnisse), Hinweise auf stderr,
 Exit 0/1. Nur nach einem neu ausgestellten Token (Neuinstallation bzw.
 erneuert); beim Wiederholen mit behaltenem Token nicht - ein von Hand
 entfernter Zugriff bleibt die Entscheidung des Admins. Nicht fatal.
#>
function Grant-DmsProgramAccess {
    param([Parameter(Mandatory)]$Dms, [Parameter(Mandatory)][string]$PhpExe, [Parameter(Mandatory)][string]$Service, [Parameter(Mandatory)][string]$Installation)
    $console = Join-Path (Join-Path $Dms.ProgDir 'bin') 'console'
    $res = [pscustomobject]@{ Ok = $false; Given = @(); Existing = @(); Unknown = @(); Text = '' }
    if (-not (Test-Path -LiteralPath $console)) { $res.Text = "Konsole des DMS nicht gefunden: $console"; return $res }
    Write-Log ("php bin\console dms:programmzugriff {0} --installation={1} --admins im Ordner des DMS {2}" -f $Service, $Installation, $Dms.ProgDir)
    try {
        $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @($console, 'dms:programmzugriff', $Service, "--installation=$Installation", '--admins')) -WorkingDirectory $Dms.ProgDir -Utf8Output -TimeoutSec 120
    } catch {
        $res.Text = 'dms:programmzugriff: ' + $_.Exception.Message
        return $res
    }
    $p = ConvertFrom-DmsAccessOutput -Output ([string]$r.Output)
    $res.Given = $p.Given; $res.Existing = $p.Existing; $res.Unknown = $p.Unknown
    foreach ($l in $p.Lines) { Write-Log ('  ' + $l) }
    $errLines = @(([string]$r.Error) -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    foreach ($l in $errLines) { Write-Log ('  ' + $l.Trim()) $(if ($r.ExitCode -eq 0) { 'Info' } else { 'Warn' }) }
    $n = $p.Given.Count + $p.Existing.Count
    if ($r.ExitCode -eq 0) {
        $res.Ok = $true
        $res.Text = ("Programmzugriff im DMS: {0} Admin(s) ({1} neu, {2} bestand)." -f $n, $p.Given.Count, $p.Existing.Count)
    } else {
        $why = if ($errLines.Count -gt 0) { $errLines[-1].Trim() } else { "Exit-Code $($r.ExitCode)" }
        $res.Text = ("Programmzugriff im DMS nicht vollstaendig: {0} - in werner unter System -> Benutzer von Hand setzen (sonst ergibt die Anmeldung ueber das DMS 403)." -f $why)
    }
    return $res
}

# stdout von dms:programmzugriff zerlegen (eigene Funktion fuer die Tests)
function ConvertFrom-DmsAccessOutput {
    param([AllowEmptyString()][string]$Output)
    $given = @(); $existing = @(); $unknown = @(); $lines = @()
    foreach ($l in @(([string]$Output) -split "`r?`n")) {
        $t = $l.TrimStart([char]0xFEFF).Trim()
        if ($t -eq '') { continue }
        $lines += $t
        if ($t -match '^gegeben:\s*(.+)$') { $given += $Matches[1].Trim() }
        elseif ($t -match '^bestand:\s*(.+)$') { $existing += $Matches[1].Trim() }
        elseif ($t -match '^unbekannt:\s*(.+)$') { $unknown += $Matches[1].Trim() }
    }
    return [pscustomobject]@{ Given = $given; Existing = $existing; Unknown = $unknown; Lines = $lines }
}

<#
 Admins des DMS im Programm zur Rolle admin hochstufen (Vorlage v1.87, docs/03
 Schritt 3b): php bin\console dms:admins-uebernehmen im Ordner des PROGRAMMS,
 bei Neuinstallation und "Einrichtung wiederholen" nach dms:programmzugriff.
 stdout je Zeile mit festem Praefix:
   [OK] <login> -> admin | [INFO] <login> schon admin |
   [WARNUNG] <login>: <Grund> (lokales Konto mit dem Namen) |
   [INFO] nicht im Modus dms ... | [FEHLER] <code>: <Text>
   (Codes: dms_zu_alt, dms_nicht_erreichbar, niemand_uebernommen, dms_fehler)
 Exit 0 = erledigt (auch nichts zu tun), 1 = mindestens ein [FEHLER]/[WARNUNG].
 Programm aelter als v1.87: "Unbekannter Befehl: ..." auf stderr. Nie fatal.
#>
function ConvertFrom-DmsAdminsOutput {
    param([AllowEmptyString()][string]$Output)
    $admin = @(); $existing = @(); $conflict = @(); $errors = @(); $lines = @(); $notDms = $false
    foreach ($l in @(([string]$Output) -split "`r?`n")) {
        $t = $l.TrimStart([char]0xFEFF).Trim()
        if ($t -eq '') { continue }
        $lines += $t
        if ($t -match '^\[OK\]\s+(\S+)\s+->\s+admin\s*$') { $admin += $Matches[1] }
        elseif ($t -match '^\[INFO\]\s+nicht im Modus dms') { $notDms = $true }
        elseif ($t -match '^\[INFO\]\s+(\S+)\s+schon admin\s*$') { $existing += $Matches[1] }
        elseif ($t -match '^\[WARNUNG\]\s+([^:\s]+):\s*(.*)$') { $conflict += [pscustomobject]@{ Login = $Matches[1]; Reason = $Matches[2].Trim() } }
        elseif ($t -match '^\[FEHLER\]\s+([a-z_]+):\s*(.*)$') { $errors += [pscustomobject]@{ Code = $Matches[1]; Text = $Matches[2].Trim() } }
        elseif ($t -match '^\[FEHLER\]\s*(.*)$') { $errors += [pscustomobject]@{ Code = ''; Text = $Matches[1].Trim() } }
    }
    return [pscustomobject]@{ Admin = $admin; Existing = $existing; Conflict = $conflict; Errors = $errors; NotDms = $notDms; Lines = $lines }
}

# Ergebnis von dms:admins-uebernehmen bewerten (ohne Aufruf, fuer die Tests).
# Kind: ok | notdms | conflict | unknown (Programm kennt den Befehl nicht) | tooold (werner aelter als v1.87) | error
function Get-DmsAdminsResult {
    param([int]$ExitCode, [AllowEmptyString()][string]$Output = '', [AllowEmptyString()][string]$ErrorText = '')
    $p = ConvertFrom-DmsAdminsOutput -Output $Output
    $err = @(([string]$ErrorText) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    $n = $p.Admin.Count + $p.Existing.Count
    $sum = ("{0} uebernommen ({1} neu admin, {2} bestand)" -f $n, $p.Admin.Count, $p.Existing.Count)
    $res = [pscustomobject]@{ Ok = $false; Kind = 'error'; Admin = $p.Admin; Existing = $p.Existing; Conflict = $p.Conflict; Errors = $p.Errors; Lines = $p.Lines; Text = '' }
    if (@($err | Where-Object { $_ -match '^Unbekannter Befehl:' }).Count -gt 0) {
        $res.Kind = 'unknown'
        $res.Text = 'Admins aus werner nicht uebernommen: das Programm kennt dms:admins-uebernehmen noch nicht (Vorlage aelter als v1.87) - Programm aktualisieren, dann Einrichtung wiederholen; bis dahin die Rolle admin im Programm von Hand setzen.'
    } elseif (@($p.Errors | Where-Object { $_.Code -eq 'dms_zu_alt' }).Count -gt 0) {
        $res.Kind = 'tooold'
        $res.Text = 'Admins aus werner nicht uebernommen: werner ist aelter als Vorlage v1.87 (liefert die Angabe admin nicht) - werner zuerst aktualisieren, dann bei diesem Programm Einrichtung wiederholen.'
    } elseif ($p.Errors.Count -gt 0) {
        $e = $p.Errors[0]
        $res.Text = ("Admins aus werner nicht uebernommen: {0}{1} - Rolle admin im Programm von Hand setzen oder nach Behebung Einrichtung wiederholen ({2})." -f $(if ($e.Code) { $e.Code + ': ' } else { '' }), $e.Text, $sum)
    } elseif ($p.Conflict.Count -gt 0) {
        $res.Kind = 'conflict'
        $res.Text = ("Admins aus werner: Konflikt bei {0} - im Programm gibt es ein lokales Konto mit diesem Namen, nicht mit werner verknuepft; dort unter System -> Benutzer klaeren ({1})." -f (($p.Conflict | ForEach-Object { $_.Login }) -join ', '), $sum)
    } elseif ($ExitCode -eq 0 -and $p.NotDms) {
        $res.Ok = $true; $res.Kind = 'notdms'
        $res.Text = 'Admins aus werner: Programm nicht im Modus dms - nichts zu tun.'
    } elseif ($ExitCode -eq 0) {
        $res.Ok = $true; $res.Kind = 'ok'
        $res.Text = "Admins aus werner: $sum."
    } else {
        $last = if ($err.Count -gt 0) { $err[-1] } else { "Exit-Code $ExitCode" }
        $res.Text = ("Admins aus werner nicht uebernommen: {0} - Rolle admin im Programm von Hand setzen oder nach Behebung Einrichtung wiederholen." -f $last)
    }
    $res.Text = Hide-ProgramToken -Text $res.Text
    return $res
}

function Invoke-DmsAdminsAdopt {
    param([Parameter(Mandatory)]$Plan)
    $console = Join-Path (Join-Path $Plan.ProgDir 'bin') 'console'
    if (-not (Test-Path -LiteralPath $console)) { return (Get-DmsAdminsResult -ExitCode 1 -ErrorText "Konsole des Programms nicht gefunden: $console") }
    Write-Log 'php bin\console dms:admins-uebernehmen (im Programmordner)'
    try {
        $r = Invoke-ExeCapture -FilePath $Plan.PhpExe -ArgumentList (ConvertTo-CmdArgs @($console, 'dms:admins-uebernehmen')) -WorkingDirectory $Plan.ProgDir -Utf8Output -TimeoutSec 120
    } catch {
        return (Get-DmsAdminsResult -ExitCode 1 -ErrorText ('dms:admins-uebernehmen: ' + $_.Exception.Message))
    }
    $res = Get-DmsAdminsResult -ExitCode $r.ExitCode -Output ([string]$r.Output) -ErrorText ([string]$r.Error)
    if ($res.Kind -ne 'unknown') { foreach ($l in $res.Lines) { Write-Log ('  ' + (Hide-ProgramToken -Text $l)) } }
    foreach ($l in @(([string]$r.Error) -split "`r?`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 5)) { Write-Log ('  ' + (Hide-ProgramToken -Text $l.Trim())) $(if ($r.ExitCode -eq 0) { 'Info' } else { 'Warn' }) }
    Write-Log $res.Text $(if ($res.Ok) { 'Ok' } else { 'Warn' })
    return $res
}

<#
 Einrichtungsschritte des Programms (7.14, Vorlage v2.75, docs/03 "Einrichtung mit
 SNAIL", Einrichtungsschritte): kennt das Programm den Befehl (info: "einrichtung":
 true), ruft SNAIL bei jedem Lauf genau "php bin\console einrichtung" auf - nach
 migrate und user:create bzw. dms:admins-uebernehmen bzw. services.json, vor check.
 Das Programm fuehrt seine offenen Schritte je Installation genau einmal aus und
 vermerkt das selbst; SNAIL haelt keinen Stand. Ausgabe nur [OK]/[INFO]/[WARNUNG]/
 [FEHLER]; Exit 0 gut, 1 Schritt fehlgeschlagen, 2 nicht ausfuehrbar - nie fatal.
#>
function Get-ProgramSetupResult {
    param([int]$ExitCode, [string[]]$Lines = @())
    $ls = @($Lines | ForEach-Object { ([string]$_).TrimStart([char]0xFEFF).Trim() } | Where-Object { $_ -ne '' })
    $summary = @($ls | Where-Object { $_ -match '^\[(OK|INFO|WARNUNG|FEHLER)\]\s+Einrichtung:' }) | Select-Object -Last 1
    $bad = @($ls | Where-Object { $_ -match '^\[(FEHLER|WARNUNG)\]' }) | Select-Object -Last 1
    $sum = if ($summary) { ($summary -replace '^\[[A-Z]+\]\s+Einrichtung:\s*', '').Trim() } else { '' }
    $res = [pscustomobject]@{ Ran = $true; Ok = $false; ExitCode = $ExitCode; Summary = ''; Text = '' }
    if (@($ls | Where-Object { $_ -match '^Unbekannter Befehl:' }).Count -gt 0) {
        $res.Summary = 'Befehl einrichtung unbekannt'
        $res.Text = 'Einrichtungsschritte: das Programm kennt php bin\console einrichtung nicht, meldet es aber in info - Programmstand pruefen.'
    } elseif ($ExitCode -eq 0) {
        $res.Ok = $true
        $res.Summary = if ($sum) { $sum } else { 'ohne Befund' }
        $res.Text = "Einrichtungsschritte: $($res.Summary)"
    } elseif ($ExitCode -eq 2) {
        $res.Summary = 'nicht ausfuehrbar'
        $res.Text = 'Einrichtungsschritte nicht ausfuehrbar' + $(if ($bad) { ': ' + ($bad -replace '^\[[A-Z]+\]\s+', '') } else { " (Exit-Code 2)" }) + ' - beim naechsten Lauf erneut (php bin\console einrichtung --liste zeigt den Stand).'
    } else {
        $res.Summary = if ($sum) { $sum } else { "Exit-Code $ExitCode" }
        $res.Text = 'Einrichtungsschritte: ' + $(if ($bad) { ($bad -replace '^\[[A-Z]+\]\s+', '') } else { "Exit-Code $ExitCode" }) + ' - fehlgeschlagene Schritte laufen beim naechsten Lauf erneut (php bin\console einrichtung --liste).'
    }
    $res.Text = Hide-ProgramToken -Text $res.Text
    $res.Summary = Hide-ProgramToken -Text $res.Summary
    return $res
}

# info des Programms (frisch, nach dem Kopieren des Codes): kennt es "einrichtung"?
function Test-ProgramSetupSupport {
    param([Parameter(Mandatory)]$Plan)
    $console = Join-Path (Join-Path $Plan.ProgDir 'bin') 'console'
    if (-not (Test-Path -LiteralPath $console)) { return $false }
    try {
        $r = Invoke-ExeCapture -FilePath $Plan.PhpExe -ArgumentList (ConvertTo-CmdArgs @($console, 'info')) -WorkingDirectory $Plan.ProgDir -Utf8Output -TimeoutSec 60
        $pos = $r.Output.IndexOf('{')
        if ($r.ExitCode -ne 0 -or $pos -lt 0) { return $false }
        $j = $r.Output.Substring($pos) | ConvertFrom-Json
        return ($j.PSObject.Properties['einrichtung'] -and $j.einrichtung -is [bool] -and $j.einrichtung)
    } catch { return $false }
}

function Invoke-ProgramSetup {
    param([Parameter(Mandatory)]$Plan)
    if (-not (Test-ProgramSetupSupport -Plan $Plan)) {
        Write-Log 'Einrichtungsschritte: das Programm meldet in info keine (aelterer Stand) - nichts zu tun.'
        return [pscustomobject]@{ Ran = $false; Ok = $true; ExitCode = $null; Summary = ''; Text = '' }
    }
    try {
        $r = Invoke-Console -Plan $Plan -Arguments @('einrichtung') -ExitCodeChecked -TimeoutSec 600
    } catch {
        return [pscustomobject]@{ Ran = $true; Ok = $false; ExitCode = $null; Summary = 'nicht ausgefuehrt'; Text = 'Einrichtungsschritte: ' + $_.Exception.Message }
    }
    $res = Get-ProgramSetupResult -ExitCode $r.ExitCode -Lines $r.Lines
    Write-Log $res.Text $(if ($res.Ok) { 'Ok' } else { 'Warn' })
    return $res
}

# Token-artige Teile einer Zeile unkenntlich machen (fuer Protokoll und Meldungen)
function Hide-ProgramToken {
    param([AllowEmptyString()][string]$Text)
    return ([string]$Text -creplace 'pt1_[A-Za-z0-9_-]+', 'pt1_***')
}

<#
 stdout von api:token: genau eine Zeile soll das Token sein. Eine Zeile mit BOM
 oder Leerraum zaehlt (TrimStart BOM, Trim). Andere Zeilen (z. B. eine PHP-
 Deprecation auf STDOUT) gehen als Warnung ins Protokoll - token-artige Teile
 darin unkenntlich. Token nur, wenn genau eine Zeile passt.
#>
function Select-ProgramTokenLine {
    param([AllowEmptyString()][string]$Output)
    $hits = @(); $others = @()
    foreach ($l in @(([string]$Output) -split "`r?`n")) {
        $t = $l.TrimStart([char]0xFEFF).Trim()
        if ($t -eq '') { continue }
        if ($t -cmatch $script:ProgramTokenPattern) { $hits += $t } else { $others += (Hide-ProgramToken $t) }
    }
    return [pscustomobject]@{ Token = $(if ($hits.Count -eq 1) { $hits[0] } else { '' }); Count = $hits.Count; Others = $others }
}

# Zeile "Anmeldung ueber das DMS (...)" aus der Ausgabe von check bewerten
<#
 check des DMS (auth.mode provider) prueft die url aller Programme des Mandanten
 in der services.json: ohne https -> [FEHLER] "Anmeldestelle: Programme nur
 ueber https". Beim Umstellen auf https zuerst die Programme, dann das DMS.
 Liefert den Hinweis fuer die Fehlermeldung oder ''.
#>
function Get-ProviderHttpsHint {
    param($Items = @())
    $it = @($Items | Where-Object { $_.Status -eq 'FEHLER' -and $_.Label -match '^Anmeldestelle: Programme nur' }) | Select-Object -First 1
    if (-not $it) { return '' }
    $progs = @([regex]::Matches([string]$it.Hint, '([a-z0-9_-]+) \((http://[^)\s]+)\)') | ForEach-Object { '{0} ({1})' -f $_.Groups[1].Value, $_.Groups[2].Value })
    $which = if ($progs.Count -gt 0) { $progs -join ', ' } else { 'des Mandanten' }
    $txt = ("Reihenfolge beim Umstellen auf https: zuerst die Programme {0} umstellen (app.url auf https, dort Einrichtung wiederholen - das traegt die url in die services.json ein), danach beim DMS Einrichtung wiederholen." -f $which)
    # Vorlage v1.90: http an private IP-Adressen (nie Hostnamen) nur mit auth.allow_lan_http - fuer Testsysteme
    $lan = @([regex]::Matches([string]$it.Hint, 'http://(10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+)[:/]')).Count -gt 0
    if ($lan) { $txt += ' Nur Testsystem im eigenen Netz: alternativ auth.allow_lan_http => true in der config.php des DMS und der Programme (Vorlage ab v1.90; unverschluesselt, check warnt).' }
    return $txt
}

function Get-DmsCheckState {
    param($Items = @())
    $it = @($Items | Where-Object { $_.Label -match '^Anmeldung .ber das DMS' }) | Select-Object -First 1
    if (-not $it) { return [pscustomobject]@{ Found = $false; Ok = $false; Status = ''; TokenProblem = $false; Text = '' } }
    $tokenProblem = ($it.Status -eq 'FEHLER' -and ($it.Hint -match 'program_token fehlt|lehnt das Programm-Token ab'))
    return [pscustomobject]@{
        Found = $true; Ok = ($it.Status -eq 'OK' -and $it.Label -match 'erreichbar, Programm-Token g'); Status = $it.Status
        TokenProblem = $tokenProblem; Text = (($it.Label + ' ' + $it.Hint).Trim())
    }
}

<#
 Programm-Token eines vorhandenen Programms (Wiederholen/Aktualisieren,
 Fortsetzen): ein gueltiges bleibt - geprueft mit check des Programms. Nur wenn
 es fehlt bzw. das Format nicht stimmt oder das DMS es ablehnt, ein neues
 erzeugen und mit dem Verfahren von Edit-InstalledConfig eintragen. Scheitert
 das Eintragen, ist das alte Token schon ungueltig: Status manual, das neue
 steht dann in der Zugangsdatei und auf "Fertig".
 Status: kept | new | manual
#>
function Update-DmsProgramToken {
    param([Parameter(Mandatory)]$Plan)
    $res = [pscustomobject]@{ Status = 'kept'; Value = ''; Generated = $false; Backup = ''; Text = '' }
    $file = Join-Path $Plan.ProgDir 'config.php'
    $cfg = Read-InstalledConfig -ProgDir $Plan.ProgDir -PhpExe $Plan.PhpExe
    $old = if ($cfg.auth) { [string]$cfg.auth.program_token } else { '' }
    $why = ''
    if ($old -cnotmatch $script:ProgramTokenPattern) { $why = 'fehlt oder hat ein ungueltiges Format' }
    else {
        $c = Invoke-ConsoleCheck -Plan $Plan
        $st = Get-DmsCheckState -Items $c.Items
        if ($st.TokenProblem) {
            # Bevor ein (vielleicht gueltiges) Token entwertet wird: fragt das Programm
            # wirklich dieses DMS, und kennt das DMS das Token als widerrufen/ersetzt?
            $guard = Test-DmsTokenRenewal -Plan $Plan -Config $cfg -Token $old
            if (-not $guard.Renew) {
                $res.Status = 'kept'
                $res.Text = 'Programm-Token bleibt unveraendert, obwohl check es ablehnt: ' + $guard.Text
                $res | Add-Member -NotePropertyName Warn -NotePropertyValue $true -Force
                return $res
            }
            $why = 'wird vom DMS abgelehnt (' + $guard.Text + ')'
        }
        else {
            $res.Text = 'Programm-Token vorhanden und vom DMS angenommen - bleibt unveraendert.'
            if ($st.Found -and -not $st.Ok) { $res.Text = 'Programm-Token vorhanden - bleibt unveraendert (check: ' + $st.Text + ').' }
            return $res
        }
    }
    Write-Log ("Programm-Token {0} - wird neu erzeugt." -f $why) 'Warn'
    $new = New-DmsProgramToken -Dms $Plan.Dms -PhpExe $Plan.PhpExe -Service $Plan.Inst.Service.Key -Installation $Plan.Inst.Key -Name $Plan.Inst.Service.Name
    $res.Value = $new; $res.Generated = $true
    $allowed = @("''", 'null')
    try { if ($old) { $allowed += (ConvertTo-PhpLiteral $old) } } catch { }
    try {
        $e = Edit-InstalledConfig -Plan $Plan -Orig ([System.IO.File]::ReadAllBytes($file)) -Values ([ordered]@{ 'auth.program_token' = $new }) -Allowed @{ 'auth.program_token' = $allowed }
        $res.Status = 'new'; $res.Backup = $e.Backup
        $res.Text = "Programm-Token neu erzeugt ($why) und in die config.php eingetragen. Vorheriger Stand: $($e.Backup)"
    } catch {
        $res.Status = 'manual'
        $res.Text = "Neues Programm-Token erzeugt ($why), aber nicht in die config.php eingetragen: $($_.Exception.Message) Das alte ist ungueltig - das neue steht in der Zugangsdatei (program_token); als auth.program_token von Hand in die config.php eintragen, dann Einrichtung wiederholen."
    }
    return $res
}

<#
 Lehnt check das Token ab (401), kann die Antwort auch von einer anderen
 Anwendung kommen (local_url des DMS veraltet, Port inzwischen vergeben) -
 ein neues Token wuerde dann bei jedem Lauf ein gueltiges entwerten. Deshalb
 nur erneuern, wenn
   1. das Programm das DMS unter http://localhost:<Port des DMS>/ anspricht
      (auth.dms_url, sonst local_url bzw. url aus der services.json) und
   2. "api:tokens" im DMS kein aktives Token mit derselben Kennung (erste 8
      Zeichen, kein Geheimnis) fuer dieses Programm fuehrt.
#>
function Test-DmsTokenRenewal {
    param([Parameter(Mandatory)]$Plan, $Config, [string]$Token = '')
    $base = Get-ProgramDmsBase -Config $Config -ServicesJson $Plan.ServicesJson -DmsService ([string]$Plan.Dms.ServiceKey) -InstKey ([string]$Plan.Inst.Key)
    $expect = if ($Plan.Dms.Port -gt 0) { "http://localhost:$($Plan.Dms.Port)/" } else { '' }
    $fromDmsUrl = [bool]($Config -and $Config.auth -and [string]$Config.auth.dms_url)
    $v = Compare-DmsBase -Base $base -Expected $expect -FromDmsUrl $fromDmsUrl
    if (-not $v.Same) { return [pscustomobject]@{ Renew = $false; Text = $v.Text } }
    $list = Get-DmsTokenList -Dms $Plan.Dms -PhpExe $Plan.PhpExe
    $d = Get-DmsTokenDecision -List $list -Service ([string]$Plan.Inst.Service.Key) -InstKey ([string]$Plan.Inst.Key) -Token $Token
    return [pscustomobject]@{ Renew = $d.Renew; Text = $d.Text }
}

# Adresse, unter der das Programm das DMS anspricht (wie CoreClient der Vorlage):
# auth.dms_url, sonst local_url, sonst url des DMS-Eintrags der services.json
function Get-ProgramDmsBase {
    param($Config, [string]$ServicesJson, [string]$DmsService, [string]$InstKey)
    if ($Config -and $Config.auth -and [string]$Config.auth.dms_url) { return [string]$Config.auth.dms_url }
    $tree = $null
    try { $tree = Read-ServicesJson -Path $ServicesJson } catch { return '' }
    foreach ($sv in @($tree['services'])) {
        if ($sv -isnot [System.Collections.IDictionary] -or [string]$sv['key'] -cne $DmsService) { continue }
        foreach ($x in @($sv['installations'])) {
            if ($x -is [System.Collections.IDictionary] -and [string]$x['key'] -ceq $InstKey) {
                if ([string]$x['local_url']) { return [string]$x['local_url'] }
                return [string]$x['url']
            }
        }
    }
    return ''
}

function Compare-DmsBase {
    param([string]$Base = '', [string]$Expected = '', [bool]$FromDmsUrl = $false)
    if (-not $Expected) { return [pscustomobject]@{ Same = $false; Text = 'Port des DMS unbekannt (IIS-Binding) - Ablehnung nicht pruefbar, kein neues Token.' } }
    if (-not $Base) { return [pscustomobject]@{ Same = $false; Text = 'DMS nicht in der services.json - kein neues Token (erst das DMS einrichten bzw. wiederholen).' } }
    $n = { param($u) ([string]$u).Trim().TrimEnd('/').ToLowerInvariant() -replace '^http://127\.0\.0\.1:', 'http://localhost:' }
    if ((& $n $Base) -ne (& $n $Expected)) {
        $fix = if ($FromDmsUrl) { 'In der config.php des Programms auth.dms_url korrigieren oder leeren' } else { 'In der services.json local_url des DMS korrigieren' }
        return [pscustomobject]@{ Same = $false; Text = ("Adresse des DMS veraltet: das Programm fragt {0}{1}, das DMS laeuft unter {2} - kein neues Token (die Ablehnung kommt vermutlich nicht vom DMS). {3}, dann wiederholen." -f $Base, $(if ($FromDmsUrl) { ' (auth.dms_url)' } else { ' (local_url/url der services.json)' }), $Expected, $fix) }
    }
    return [pscustomobject]@{ Same = $true; Text = '' }
}

# api:tokens im DMS (ohne Geheimnisse); $null, wenn nicht lesbar
function Get-DmsTokenList {
    param([Parameter(Mandatory)]$Dms, [Parameter(Mandatory)][string]$PhpExe)
    $console = Join-Path (Join-Path $Dms.ProgDir 'bin') 'console'
    try {
        $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @($console, 'api:tokens')) -WorkingDirectory $Dms.ProgDir -Utf8Output -TimeoutSec 60
        if ($r.ExitCode -ne 0) { return $null }
        return @(([string]$r.Output) -split "`r?`n")
    } catch { return $null }
}

<#
 Ausgabe von api:tokens: "[aktiv]      <dienst> <installation> <kennung> erzeugt ..."
 (Kennung = erste 8 Zeichen + Auslassungszeichen). Erneuern, wenn fuer dieses
 Programm kein aktives Token oder ein aktives mit anderer Kennung gefuehrt wird.
 Liste nicht lesbar: erneuern (die Adresse ist dann schon geprueft).
#>
function Get-DmsTokenDecision {
    param($List, [Parameter(Mandatory)][string]$Service, [Parameter(Mandatory)][string]$InstKey, [string]$Token = '')
    if ($null -eq $List) { return [pscustomobject]@{ Renew = $true; Text = 'api:tokens im DMS nicht lesbar' } }
    $mine = $(if ($Token.Length -ge 8) { $Token.Substring(0, 8) } else { '' })
    $active = @()
    foreach ($l in @($List)) {
        if ($l -match '^\[(aktiv|widerrufen)\]\s+(\S+)\s+(\S+)\s+(\S+)') {
            if ($Matches[1] -eq 'aktiv' -and $Matches[2] -ceq $Service -and $Matches[3] -ceq $InstKey) { $active += $Matches[4] }
        }
    }
    if ($active.Count -eq 0) { return [pscustomobject]@{ Renew = $true; Text = 'im DMS kein aktives Token fuer dieses Programm' } }
    # ordinal: StartsWith ohne Angabe vergleicht unter Windows PowerShell nach Kultur
    if ($mine -and @($active | Where-Object { $_.StartsWith($mine, [System.StringComparison]::Ordinal) }).Count -gt 0) {
        return [pscustomobject]@{ Renew = $false; Text = 'das DMS fuehrt dieses Token als aktiv - die Ablehnung kommt vermutlich nicht vom DMS (local_url, Proxy?), oder das Token in der config.php ist unvollstaendig bzw. falsch abgeschrieben: dann im DMS php bin\console api:token-revoke <dienst> und Einrichtung wiederholen. Kein neues Token.' }
    }
    return [pscustomobject]@{ Renew = $true; Text = 'im DMS ist ein anderes Token aktiv' }
}

# local_url (Vertrag services.json, seit A5) fuer eine vorhandene Installation setzen, falls sie fehlt
function Set-ServicesLocalUrl {
    param($Tree, [Parameter(Mandatory)][string]$ServiceKey, [Parameter(Mandatory)][string]$InstKey, [Parameter(Mandatory)][string]$LocalUrl)
    if ($null -eq $Tree) { return $false }
    foreach ($s in @($Tree['services'])) {
        if ($s -isnot [System.Collections.IDictionary] -or [string]$s['key'] -cne $ServiceKey) { continue }
        foreach ($x in @($s['installations'])) {
            if ($x -is [System.Collections.IDictionary] -and [string]$x['key'] -ceq $InstKey) {
                if ([string]$x['local_url']) { return $false }
                $x['local_url'] = $LocalUrl
                return $true
            }
        }
    }
    return $false
}

# ==============================================================================
# 14) Installationen am Server erkennen, Eingaben prüfen, Prüfung (Seite 3)
# ==============================================================================

# Eintrag eines Dienstes/einer Installation in der services.json (Namen, url)
function Get-ServicesEntry {
    param($Tree, [string]$ServiceKey, [string]$InstKey)
    $res = [pscustomobject]@{ ServiceName = ''; InstName = ''; Url = ''; Found = $false; Logo = '' }
    if ($null -eq $Tree) { return $res }
    foreach ($s in @($Tree['services'])) {
        if ($s -isnot [System.Collections.IDictionary] -or [string]$s['key'] -cne $ServiceKey) { continue }
        $res.ServiceName = [string]$s['name']
        $res.Logo = [string]$s['logo']
        foreach ($x in @($s['installations'])) {
            if ($x -is [System.Collections.IDictionary] -and [string]$x['key'] -ceq $InstKey) {
                $res.InstName = [string]$x['name']; $res.Url = [string]$x['url']; $res.Found = $true
            }
        }
    }
    return $res
}

<#
 Installationen auf diesem Server: jeder Ordner unter C:\AK mit config.php
 UND bin\console (C:\AK\logos u. a. werden uebersprungen). Die Daten kommen
 aus "php bin\console info" (JSON, Datenbank ohne Passwort) - SNAIL liest die
 config.php nicht selbst. Aeltere Staende ohne db in info: Datenbankname und
 Rolle per php -r aus der config.php. Port aus dem IIS-Binding der
 gleichnamigen Website, Mandanten-Name aus der services.json, Dienst aus dem
 Katalog (fehlt er dort, gilt der Name aus services.json bzw. app.name).
#>
function Get-InstalledInstances {
    param([Parameter(Mandatory)][string]$ProgRoot, [string]$PhpExe, $Catalog = @{}, $Sites = @(), [string]$ServicesJson = '', [string]$CredDir = '', [string]$Only = '')
    $list = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $ProgRoot)) { return @() }
    $tree = $null
    if ($ServicesJson) { try { $tree = Read-ServicesJson -Path $ServicesJson } catch { $tree = $null } }
    foreach ($d in @(Get-ChildItem -LiteralPath $ProgRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($Only -and $d.Name -ne $Only) { continue }
        $console = Join-Path (Join-Path $d.FullName 'bin') 'console'
        if (-not (Test-Path -LiteralPath (Join-Path $d.FullName 'config.php')) -or -not (Test-Path -LiteralPath $console)) { continue }
        $inst = [pscustomobject]@{
            Ordner = $d.Name; ProgDir = $d.FullName; ServiceKey = ''; Key = ''; Name = ''; Url = ''; AppName = ''; Version = ''; AuthMode = 'local'; AuthDmsService = ''; ExternHost = $null
            Port = 0; Bindings = ''; Paths = $null; Db = $null; UploadsMaxMb = 25; UploadsAudioMaxMb = $null; Service = $null; InServicesJson = $false
            ServicesUrl = ''; Error = ''; Display = $d.Name
        }
        try {
            if (-not $PhpExe) { throw 'php.exe nicht gefunden' }
            $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @($console, 'info')) -WorkingDirectory $d.FullName -Utf8Output -TimeoutSec 60
            $pos = $r.Output.IndexOf('{')
            if ($r.ExitCode -ne 0 -or $pos -lt 0) { throw ("php bin\console info: " + (@($r.Lines) | Select-Object -Last 1)) }
            $j = $r.Output.Substring($pos) | ConvertFrom-Json
            $inst.ServiceKey = [string]$j.app.service
            $inst.Key = [string]$j.app.installation
            $inst.Url = [string]$j.app.url
            $inst.AppName = [string]$j.app.name
            # Anmeldung (A5): local | provider (DMS) | dms; aeltere Staende ohne auth = local
            if ($j.auth -and $j.auth.mode) { $inst.AuthMode = ([string]$j.auth.mode).ToLowerInvariant() }
            if ($j.auth -and $j.auth.dms_service) { $inst.AuthDmsService = [string]$j.auth.dms_service }
            # Externe Adresse (Vorlage v2.61; info liefert "extern": {"host": ...} erst nach
            # Freigabe): $null = info kennt es nicht (SNAIL aendert nichts), '' = aus
            if ($j.PSObject.Properties['extern'] -and $null -ne $j.extern) { $inst.ExternHost = ([string]$j.extern.host).Trim().ToLowerInvariant() }
            $inst.Version = [string]$j.app.version
            $inst.Paths = [pscustomobject]@{
                Data = [string]$j.paths.data; Cache = [string]$j.paths.cache; Logs = [string]$j.paths.logs
                Temp = [string]$j.paths.temp; ServicesJson = [string]$j.paths.services_json
            }
            if ($null -ne $j.uploads_max_mb) { $inst.UploadsMaxMb = [int]$j.uploads_max_mb }
            if ($null -ne $j.uploads_audio_max_mb) { $inst.UploadsAudioMaxMb = [int]$j.uploads_audio_max_mb }
            $db = $j.db
            if ($null -eq $db) { $db = (Read-InstalledConfig -ProgDir $d.FullName -PhpExe $PhpExe).db }
            $inst.Db = [pscustomobject]@{ Host = [string]$db.host; Port = [int]$db.port; Name = [string]$db.name; User = [string]$db.user }
            if (-not (Test-ServiceKey $inst.ServiceKey) -or -not (Test-ServiceKey $inst.Key)) { throw "app.service/app.installation fehlen oder sind ungültig ('$($inst.ServiceKey)'/'$($inst.Key)')" }
        } catch {
            $inst.Error = $_.Exception.Message
        }
        $site = @($Sites | Where-Object { $_.Name -ieq $d.Name }) | Select-Object -First 1
        if ($site) { $inst.Bindings = $site.Bindings; $inst.Port = Get-PortFromBindings $site.Bindings }
        $entry = Get-ServicesEntry -Tree $tree -ServiceKey $inst.ServiceKey -InstKey $inst.Key
        $inst.InServicesJson = $entry.Found
        $inst.ServicesUrl = $entry.Url
        # Mandanten-Name: services.json, sonst die Zugangsdatei (Abbruch vor dem
        # services.json-Schritt), sonst der Schluessel
        $credName = ''
        if (-not $entry.InstName -and $CredDir) {
            try { $kv = Read-KeyValueFile -Path (Join-Path $CredDir ($d.Name + '.txt')); if ($kv -and $kv['mandant_name']) { $credName = [string]$kv['mandant_name'] } } catch { }
        }
        $inst.Name = if ($entry.InstName) { $entry.InstName } elseif ($credName) { $credName } elseif ($inst.Key) { $inst.Key } else { '?' }
        if ($inst.ServiceKey -and $Catalog.ContainsKey($inst.ServiceKey)) { $inst.Service = $Catalog[$inst.ServiceKey] }
        else {
            $n = if ($entry.ServiceName) { $entry.ServiceName } elseif ($inst.AppName) { $inst.AppName } else { $d.Name }
            $inst.Service = New-PseudoService -Key $(if ($inst.ServiceKey) { $inst.ServiceKey } else { $d.Name }) -Name $n
            # nur fuer die Anzeige in SNAIL - die services.json behaelt ihren Eintrag
            if ($entry.Logo -and $ServicesJson) { $inst.Service.Logo = Get-LogoData -Value $entry.Logo -BaseDir (Split-Path -Parent $ServicesJson) }
        }
        $inst.Display = if ($inst.Error) { "$($d.Name) (nicht lesbar)" } else { '{0} - {1}' -f $inst.Service.Name, $inst.Name }
        $list.Add($inst)
    }
    return $list.ToArray()
}

# Kurzbezeichnung einer erkannten Installation fuer Meldungen: Ordner (dienst/mandant)
function Format-InstanceRef {
    param([Parameter(Mandatory)]$Instance)
    if ($Instance.Error) { return "$($Instance.Ordner) (nicht lesbar)" }
    return '{0} ({1}/{2})' -f $Instance.Ordner, $Instance.ServiceKey, $Instance.Key
}

<#
 Fortsetzen eines abgebrochenen Laufs DESSELBEN Ordners: Der Programmordner
 existiert (ohne config.php - sonst waere es eine erkannte Installation), die
 Zugangsdatei <Ordner>.txt nennt dieselbe Datenbank und Rolle und ist nicht
 aelter als der Programmordner. Die Datei schreibt der Schritt "Datenbank"
 nach dem Anlegen; eine alte Datei einer von Hand entfernten Installation ist
 aelter als der neu angelegte Programmordner und zaehlt deshalb nicht.
#>
function Test-ResumeRun {
    param([Parameter(Mandatory)][string]$CredFile, [Parameter(Mandatory)][string]$ProgDir, [string]$DbName, [string]$Role)
    if (-not (Test-Path -LiteralPath $ProgDir -PathType Container)) { return $false }
    $kv = $null
    try { $kv = Read-KeyValueFile -Path $CredFile } catch { $kv = $null }
    if (-not $kv -or [string]$kv['db_name'] -cne $DbName -or [string]$kv['db_benutzer'] -cne $Role) { return $false }
    return ((Get-Item -LiteralPath $CredFile).LastWriteTimeUtc -ge (Get-Item -LiteralPath $ProgDir).CreationTimeUtc)
}

<#
 Datenbank und Rolle einer Neuinstallation gegen den Bestand abgleichen
 (-State aus Get-PgObjectState, -Instances = erkannte Installationen mit
 db.name/db.user aus "php bin\console info"):
   Error        gehoert einer anderen Installation oder fremdem Eigentuemer
   Ok           wird angelegt, oder Fortsetzen nach Abbruch (-Resume)
   Warn + Adopt vorhanden, aber keiner erkannten Installation zugeordnet -
                uebernommen wird nur mit Haekchen (Confirm = Text dafuer)
#>
function Get-DbCollision {
    param([Parameter(Mandatory)]$State, [Parameter(Mandatory)][string]$DbName, [Parameter(Mandatory)][string]$Role, $Instances = @(), [bool]$Resume = $false)
    $res = [pscustomobject]@{ Level = 'Ok'; Text = ''; Adopt = $false; Resume = $false; Confirm = '' }
    foreach ($i in @($Instances)) {
        if ($null -eq $i -or $null -eq $i.Db) { continue }
        $hit = @()
        if ($i.Db.Name -and $i.Db.Name -ieq $DbName) { $hit += "Datenbank '$DbName'" }
        if ($i.Db.User -and $i.Db.User -ieq $Role) { $hit += "Rolle '$Role'" }
        if ($hit.Count -gt 0) {
            $res.Level = 'Error'
            $res.Text = '{0} {1} zur Installation {2}.' -f ($hit -join ' und '), $(if ($hit.Count -gt 1) { 'gehören' } else { 'gehört' }), (Format-InstanceRef $i)
            return $res
        }
    }
    if ($State.DbExists -and $State.DbOwner -ne $Role) {
        $res.Level = 'Error'
        $res.Text = "'$DbName' gibt es schon, Eigentümer ist '$($State.DbOwner)' statt '$Role'."
        return $res
    }
    $desc = "{0} ({1}) / Rolle {2} ({3})" -f $DbName, $(if ($State.DbExists) { 'vorhanden' } else { 'wird angelegt' }), $Role, $(if ($State.RoleExists) { 'vorhanden' } else { 'wird angelegt' })
    if (-not $State.DbExists -and -not $State.RoleExists) { $res.Text = $desc; return $res }
    if ($Resume) {
        $res.Resume = $true
        $res.Text = "$desc - Fortsetzen nach Abbruch (laut Zugangsdatei dieses Ordners), Passwort der Rolle wird neu gesetzt"
        return $res
    }
    $res.Level = 'Warn'
    $res.Adopt = $true
    $unread = @($Instances | Where-Object { $_ -and $_.Error } | ForEach-Object { $_.Ordner })
    $res.Text = "$desc - gehört zu keiner erkannten Installation (Rest einer entfernten Installation?). Übernehmen nur mit Häkchen unten: alte Daten bleiben erhalten, das Passwort der Rolle wird neu gesetzt." +
        $(if ($unread.Count -gt 0) { " Nicht lesbar: $($unread -join ', ') - vorher prüfen, ob diese Installation die Datenbank nutzt." } else { '' })
    $res.Confirm = if ($State.DbExists) { "Vorhandene Datenbank '$DbName' übernehmen (alte Daten bleiben erhalten)" } else { "Vorhandene Rolle '$Role' übernehmen (ihr Passwort wird neu gesetzt)" }
    return $res
}

<#
 Gehoeren eine vorhandene IIS-Website bzw. ein App-Pool namens <Ordner> zu
 dieser Neuinstallation? Die Website muss auf <Programmordner>\public zeigen,
 den App-Pool darf hoechstens diese Website nutzen; ein unbenutzter App-Pool
 zaehlt nur, wenn Website oder Programmordner schon da sind (abgebrochener
 Lauf). Liefert die Fehler als Liste (leer = in Ordnung).
#>
function Get-IisNameConflicts {
    param([Parameter(Mandatory)][string]$Ordner, [Parameter(Mandatory)][string]$ProgDir, [bool]$SiteExists = $false, [string]$SitePath = '',
          [bool]$PoolExists = $false, [string[]]$PoolApps = @(), [bool]$ProgDirExists = $false)
    $res = @()
    $docRoot = Join-Path $ProgDir 'public'
    if ($SiteExists -and $SitePath -and $SitePath -ine $docRoot) {
        $res += [pscustomobject]@{ Name = 'Website'; Text = "'$Ordner' gibt es schon und sie zeigt auf $SitePath - gehört nicht zu dieser Installation." }
    }
    if ($PoolExists) {
        $foreign = @($PoolApps | ForEach-Object { ($_ -split '/', 2)[0] } | Where-Object { $_ -and $_ -ine $Ordner } | Sort-Object -Unique)
        if ($foreign.Count -gt 0) {
            $res += [pscustomobject]@{ Name = 'App-Pool'; Text = "'$Ordner' gibt es schon und wird von $($foreign -join ', ') genutzt - gehört nicht zu dieser Installation." }
        } elseif (-not $SiteExists -and -not $ProgDirExists) {
            $res += [pscustomobject]@{ Name = 'App-Pool'; Text = "'$Ordner' gibt es schon, ohne Website und Programmordner (Rest einer entfernten Installation?) - im IIS-Manager entfernen oder einen anderen Mandanten-Schlüssel wählen." }
        }
    }
    return $res
}

<#
 Ist <dienst> als Ordnername frei? Nicht frei, wenn dort eine config.php
 liegt (eine Installation, die nicht zu diesem Dienst gehoert oder nicht
 lesbar ist) oder eine IIS-Website dieses Namens woandershin zeigt (z. B. eine
 alte MySQL-Site "Olaf" in C:\inetpub).
#>
function Test-FirstOrdnerFree {
    param([Parameter(Mandatory)][string]$ServiceKey, [Parameter(Mandatory)][string]$ProgRoot, $Sites = @())
    $dir = Join-Path $ProgRoot $ServiceKey
    if (Test-Path -LiteralPath (Join-Path $dir 'config.php')) {
        return [pscustomobject]@{ Free = $false; Reason = "$dir enthält die config.php einer anderen Installation" }
    }
    $site = @($Sites | Where-Object { $_.Name -ieq $ServiceKey }) | Select-Object -First 1
    if ($site) {
        $path = Get-IisSitePath -Name $site.Name
        if ($path -and $path -ine (Join-Path $dir 'public')) {
            return [pscustomobject]@{ Free = $false; Reason = "IIS-Website '$($site.Name)' zeigt auf $path" }
        }
    }
    return [pscustomobject]@{ Free = $true; Reason = '' }
}

<#
 Ordnername: erste Installation eines Dienstes = <dienst>, jede weitere
 <dienst>-<installation>. Ob es die erste ist, entscheiden die gefundenen
 Installationen (nicht eine Liste in der JSON).
#>
function Resolve-Ordner {
    param([Parameter(Mandatory)][string]$ServiceKey, [Parameter(Mandatory)][string]$InstKey, $Instances = @(), [bool]$FirstFree = $true, [string]$FirstReason = '')
    $mine = @($Instances | Where-Object { $_.ServiceKey -ceq $ServiceKey -and $_.Key -ceq $InstKey }) | Select-Object -First 1
    if ($mine) { return [pscustomobject]@{ Name = $mine.Ordner; Reason = 'bereits installiert'; Existing = $mine } }
    $same = @($Instances | Where-Object { $_.ServiceKey -ceq $ServiceKey })
    $other = "$ServiceKey-$InstKey"
    if ($same.Count -gt 0) {
        $wo = if ($same.Count -eq 1) { "als $($same[0].Ordner)" } else { "$($same.Count)-mal" }
        return [pscustomobject]@{ Name = $other; Reason = ("weitere Installation ('{0}' ist schon {1} installiert)" -f $ServiceKey, $wo); Existing = $null }
    }
    if (-not $FirstFree) { return [pscustomobject]@{ Name = $other; Reason = "weitere Installation ($FirstReason)"; Existing = $null } }
    return [pscustomobject]@{ Name = $ServiceKey; Reason = 'erste Installation des Dienstes'; Existing = $null }
}

<#
 Eingaben der Seite "Angaben" (Neuinstallation) pruefen und in das
 Installationsobjekt umsetzen. $Values: Key, Name, Url, Port, UploadsMaxMb,
 AdminLogin, AdminName, AdminEmail, DataDir, Paths ($null = aus DataDir),
 Firewall, CfTeam, CfAud, CfGuard, MailEnabled, MailHost, MailPort, MailEnc,
 MailUser, MailPass, MailFrom, MailFromName. Ordner, Site, Pool und
 Datenbank folgen aus Dienst + Mandanten-Schluessel und sind nicht editierbar.
#>
function New-InstanceInput {
    param([Parameter(Mandatory)]$Service, [Parameter(Mandatory)][hashtable]$Values, $Instances = @(), [bool]$FirstFree = $true, [string]$FirstReason = '')
    $errors = New-Object System.Collections.Generic.List[string]
    $hints  = New-Object System.Collections.Generic.List[string]
    $v = @{}
    foreach ($k in $Values.Keys) { $v[$k] = $(if ($Values[$k] -is [string]) { $Values[$k].Trim() } else { $Values[$k] }) }

    $key = [string]$v['Key']
    if (-not (Test-ServiceKey $key)) { $errors.Add("Mandanten-Schlüssel '$key': a-z, 0-9, _ und -, erstes Zeichen Buchstabe oder Ziffer, max. 64.") }
    $ord = $null
    if (Test-ServiceKey $key) {
        $ord = Resolve-Ordner -ServiceKey $Service.Key -InstKey $key -Instances $Instances -FirstFree $FirstFree -FirstReason $FirstReason
        if ($ord.Existing) { $errors.Add("$($Service.Name) ist für den Mandanten '$key' schon installiert ($($ord.Name)) - oben unter ""Auf diesem Server installiert"" wählen.") }
        elseif ($ord.Name.Length -gt 64) { $errors.Add("Ordnername '$($ord.Name)' ist länger als 64 Zeichen - kürzeren Schlüssel wählen.") }
    }
    $name = [string]$v['Name']
    if ($name -eq '') { $name = $key }

    $port = 0
    if (-not [int]::TryParse([string]$v['Port'], [ref]$port) -or $port -lt 1 -or $port -gt 65535) { $errors.Add("Port '$($v['Port'])' ist ungültig (1-65535)."); $port = 0 }

    $url = [string]$v['Url']
    if ($url -eq '') { $url = "http://localhost:$port/" }
    if ($url -notmatch '^https?://[^\s/]+[^\s]*$') { $errors.Add('Die Adresse muss mit http:// oder https:// beginnen und darf keine Leerzeichen enthalten.') }

    $upload = 0
    if (-not [int]::TryParse([string]$v['UploadsMaxMb'], [ref]$upload) -or $upload -lt 1 -or $upload -gt 4000) { $errors.Add('Upload-Grenze: 1 bis 4000 MB.'); $upload = 25 }

    $admin = [pscustomobject]@{
        Login = $(if ($v['AdminLogin']) { [string]$v['AdminLogin'] } else { 'admin' })
        Name  = $(if ($v['AdminName']) { [string]$v['AdminName'] } else { 'Administrator' })
        Email = [string]$v['AdminEmail']
    }
    if ($admin.Login -notmatch '^[\w.@-]{1,50}$') { $errors.Add('Admin-Login: 1-50 Zeichen, Buchstaben, Ziffern, . _ @ -.') }
    if ($admin.Name.Length -gt 100) { $errors.Add('Admin-Name: höchstens 100 Zeichen.') }
    if ($admin.Email -and $admin.Email -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { $errors.Add("Admin-E-Mail '$($admin.Email)' ist keine E-Mail-Adresse.") }

    $cf = $null
    if ($v['CfTeam'] -or $v['CfAud'] -or $v['CfGuard']) {
        $cf = [pscustomobject]@{ TeamDomain = (ConvertTo-CfTeamName ([string]$v['CfTeam'])); Aud = ([string]$v['CfAud']).Trim(); Guard = [bool]$v['CfGuard'] }
        foreach ($e in @(Test-CloudflareInput -Team $cf.TeamDomain -Aud $cf.Aud)) { $hints.Add('Cloudflare: ' + $e) }
    }

    $mail = $null
    if ($v['MailEnabled'] -or $v['MailHost'] -or $v['MailUser'] -or $v['MailPass'] -or $v['MailFrom']) {
        $mp = 587
        if ([string]$v['MailPort'] -ne '' -and (-not [int]::TryParse([string]$v['MailPort'], [ref]$mp) -or $mp -lt 1 -or $mp -gt 65535)) { $errors.Add('Mail-Port ist ungültig.'); $mp = 587 }
        $enc = if ($v['MailEnc']) { [string]$v['MailEnc'] } else { 'tls' }
        if (@('tls', 'ssl', 'none') -notcontains $enc) { $errors.Add('Mail-Verschlüsselung: tls, ssl oder none.') }
        $mail = [pscustomobject]@{
            Enabled = [bool]$v['MailEnabled']; Host = [string]$v['MailHost']; Port = $mp; Encryption = $enc
            Username = [string]$v['MailUser']; Password = [string]$Values['MailPass']; From = [string]$v['MailFrom']; FromName = [string]$v['MailFromName']
        }
        if ($mail.Enabled -and ($mail.Host -eq '' -or $mail.From -eq '')) { $errors.Add('Mail-Versand eingeschaltet: Server und Absender sind Pflicht.') }
    }

    $dataDir = ([string]$v['DataDir']).TrimEnd('\')
    if (-not (Test-AbsolutePath $dataDir)) { $errors.Add("Datenordner '$dataDir' ist kein absoluter Pfad.") }
    $paths = if ($Values['Paths']) { $Values['Paths'] } else { Get-DefaultPaths -DataDir $dataDir }

    $ordner = if ($ord) { $ord.Name } else { '' }
    $db = if ($ordner) { Get-DefaultDbNames -Ordner $ordner } else { [pscustomobject]@{ Name = ''; User = '' } }
    $inst = [pscustomobject]@{
        Kind = 'new'; Service = $Service; Key = $key; Name = $name; Display = ('{0} - {1}' -f $Service.Name, $name)
        Port = $port; Url = $url; UploadsMaxMb = $upload; Admin = $admin; Zeitzone = $script:Settings.Zeitzone
        Cloudflare = $cf; Mail = $mail; Ordner = $ordner; OrdnerReason = $(if ($ord) { $ord.Reason } else { '' })
        DataDir = $dataDir; Paths = $paths; Firewall = [bool]$v['Firewall']; DbName = $db.Name; DbUser = $db.User; Instance = $null
    }
    return [pscustomobject]@{ Errors = $errors.ToArray(); Hints = $hints.ToArray(); Inst = $inst }
}

# Gefundene Installation -> Installationsobjekt fuer Pruefung und Ablauf
function ConvertTo-InstallTarget {
    param([Parameter(Mandatory)]$Instance)
    $p = $Instance.Paths
    $paths = if ($p) { [pscustomobject]@{ Data = $p.Data; Cache = $p.Cache; Logs = $p.Logs; Temp = $p.Temp } } else { $null }
    return [pscustomobject]@{
        Kind = 'installed'; Service = $Instance.Service; Key = $Instance.Key; Name = $Instance.Name; Display = $Instance.Display
        Port = $Instance.Port; Url = $Instance.Url; UploadsMaxMb = $Instance.UploadsMaxMb
        Admin = [pscustomobject]@{ Login = 'admin'; Name = 'Administrator'; Email = '' }; Zeitzone = $script:Settings.Zeitzone
        Cloudflare = $null; Mail = $null; Ordner = $Instance.Ordner; OrdnerReason = 'vorhandene Installation'
        DataDir = $(if ($paths) { Get-CommonDataDir -Paths $paths } else { $null }); Paths = $paths; Firewall = $false
        DbName = $(if ($Instance.Db) { $Instance.Db.Name } else { '' }); DbUser = $(if ($Instance.Db) { $Instance.Db.User } else { '' })
        Instance = $Instance
    }
}

<#
 Liefert die Pruefpunkte (Level Ok/Warn/Error/Info, Name, Text) und den Plan.
 Fehler blockieren. Geprueft wird alles, was vorher feststellbar ist - so
 scheitert nichts an einem fehlenden PHP-Modul, nachdem Website und
 Datenbank schon angelegt sind.
#>
function Test-Installation {
    param(
        [Parameter(Mandatory)]$Target,
        [string]$ZipPath = '',
        [bool]$UseZip = $false,
        [string]$Password = ''
    )
    $items = New-Object System.Collections.Generic.List[object]
    $add = {
        param($Level, $Name, $Text)
        $items.Add([pscustomobject]@{ Level = $Level; Name = $Name; Text = $Text })
        Write-Log ("{0,-16}: {1}" -f $Name, $Text) $Level
    }
    $inst = $Target
    $isNew = ($inst.Kind -eq 'new')
    Write-Log ("Prüfung: {0}" -f $inst.Display) 'Step'
    $progRoot = $script:Settings.ProgRoot
    $sj = if (-not $isNew -and $inst.Instance.Paths -and $inst.Instance.Paths.ServicesJson) { $inst.Instance.Paths.ServicesJson } else { Join-Path $progRoot 'services.json' }
    $plan = [pscustomobject]@{
        Inst = $inst; Kind = $inst.Kind; Mode = $(if ($isNew) { 'install' } else { 'repeat' }); Ordner = $inst.Ordner; ProgRoot = $progRoot
        ProgDir = (Join-Path $progRoot $inst.Ordner); DataDir = $inst.DataDir; Paths = $inst.Paths; AclDataDirs = @()
        ServicesJson = $sj; Source = $null; PhpExe = $null; Pg = $null; DbName = $inst.DbName; DbUser = $inst.DbUser
        ExistingConfig = $null; Template = $null; TemplateAudioMaxMb = $null; InstalledVersion = ''; SkipBackup = $false; PythonExe = $null; BackupInfo = $null
        DbResume = $false; DbAdoptNeeded = $false; DbAdoptText = ''; AdoptDb = $false; AvExcl = $true
        DmsRole = 'local'; Dms = $null
    }
    if (-not $isNew) { $plan.ProgDir = $inst.Instance.ProgDir }

    # --- Server ---------------------------------------------------------------
    if (Test-IsAdmin) { & $add 'Ok' 'Administrator' 'SNAIL läuft mit Administratorrechten.' }
    else { & $add 'Error' 'Administrator' 'Keine Administratorrechte.' }
    $iis = Test-Path -LiteralPath $script:AppCmd
    if ($iis) { & $add 'Ok' 'IIS' 'appcmd.exe gefunden.' } else { & $add 'Error' 'IIS' 'appcmd.exe fehlt - IIS ist nicht installiert (WIPP ausführen).' }
    if ($iis) {
        if (Test-UrlRewriteInstalled) { & $add 'Ok' 'URL Rewrite' 'installiert.' }
        else { & $add 'Error' 'URL Rewrite' 'URL Rewrite Module 2 fehlt - ohne Rewrite enden alle Seiten außer / mit 404.' }
        if (Test-WebDavInstalled) { & $add 'Warn' 'WebDAV' 'installiert - beantwortet PUT/DELETE mit 405 (Löschen in der Dateiablage). Entfernen: Disable-WindowsOptionalFeature -Online -FeatureName IIS-WebDAV' }
        else { & $add 'Ok' 'WebDAV' 'nicht installiert.' }
    }
    $fwOff = Get-DisabledFirewallProfiles
    if ($null -eq $fwOff) { & $add 'Info' 'Firewall' 'Zustand der Windows-Firewall nicht lesbar.' }
    elseif ($fwOff.Count -gt 0) { & $add 'Warn' 'Firewall' ("Windows-Firewall ist für {0} ausgeschaltet - die Ports der Websites sind dann aus dem Netz erreichbar." -f ($fwOff -join ', ')) }
    else { & $add 'Ok' 'Firewall' 'Windows-Firewall ist für alle Profile aktiv.' }

    $php = Find-PhpExe
    $plan.PhpExe = $php
    if (-not $php) { & $add 'Error' 'php.exe' 'nicht gefunden - WIPP-Datei php-pfad.txt fehlt; Pfad im Katalog unter einstellungen.phpExe eintragen.' }

    # --- Installation, Website, Port ----------------------------------------
    $sites = if ($iis) { @(Get-IisSites) } else { @() }
    $own = @($sites | Where-Object { $_.Name -ieq $plan.Ordner }) | Select-Object -First 1
    & $add 'Info' 'Name' ("{0}  ({1}) - Ordner, IIS-Site, App-Pool, Aufgabe '\AK\{0} Aufgabenplanung'" -f $plan.Ordner, $inst.OrdnerReason)
    if ($isNew) {
        $owner = @($script:Instances | Where-Object { $_ -and $_.Ordner -ieq $plan.Ordner }) | Select-Object -First 1
        if ($owner) {
            & $add 'Error' 'Name' "Ordner '$($plan.Ordner)' gehört zur Installation $(Format-InstanceRef $owner)."
        } elseif (Test-Path -LiteralPath (Join-Path $plan.ProgDir 'config.php')) {
            & $add 'Error' 'Programmordner' "$($plan.ProgDir) enthält schon eine config.php (andere oder nicht lesbare Installation)."
        }
        $ownPort = 0
        $ownPath = ''
        if ($own) { $ownPath = Get-IisSitePath -Name $own.Name; $ownPort = Get-PortFromBindings $own.Bindings }
        $poolExists = $iis -and (Test-AppPoolExists -Name $plan.Ordner)
        $poolApps = if ($poolExists) { @(Get-AppPoolApps -Name $plan.Ordner) } else { @() }
        $conflicts = @(Get-IisNameConflicts -Ordner $plan.Ordner -ProgDir $plan.ProgDir -SiteExists ([bool]$own) -SitePath ([string]$ownPath) `
            -PoolExists $poolExists -PoolApps $poolApps -ProgDirExists (Test-Path -LiteralPath $plan.ProgDir -PathType Container))
        foreach ($c in $conflicts) { & $add 'Error' $c.Name $c.Text }
        if ($own -and @($conflicts | Where-Object { $_.Name -eq 'Website' }).Count -eq 0) {
            if ($ownPort -ne $inst.Port) {
                & $add 'Error' 'Website' "'$($own.Name)' gibt es schon (Bindings $($own.Bindings)); SNAIL ändert keine Bindings - Port $ownPort eingeben oder die Website entfernen."
            } else {
                & $add 'Warn' 'Website' "'$($own.Name)' gibt es schon (z. B. von einem abgebrochenen Lauf) - wird angeglichen, Bindings bleiben."
            }
        }
        $why = Test-PortFree -Port $inst.Port -Sites $sites -Excluded (Get-ExcludedPortRanges) -OwnSite $(if ($own) { $own.Name } else { '' })
        if ($why) { & $add 'Error' 'Port' "$($inst.Port) $why." }
        else { & $add 'Ok' 'Port' ("{0} frei (http://localhost:{0}/; falls ein Cloudflare Tunnel genutzt wird, zeigt er hierhin)" -f $inst.Port) }
        if ($inst.Firewall) {
            & $add 'Info' 'Firewallregel' ("wird angelegt: SNAIL {0} (TCP {1}, Domäne/Privat, private Adressbereiche)" -f $plan.Ordner, $inst.Port)
            $pub = Get-PublicNetworks   # liefert immer eine Liste (ohne @(), das wuerde sie einpacken)
            if ($pub.Count -gt 0) { & $add 'Warn' 'Firewallregel' ("Netzwerk im Profil Öffentlich: {0} - dort greift die Regel nicht (nur Domäne/Privat). Netzwerkprofil prüfen." -f ($pub -join ', ')) }
        }
        else { & $add 'Ok' 'Firewallregel' 'keine - der Port ist nur auf diesem Server erreichbar.' }
    } else {
        $i0 = $inst.Instance
        if ($i0.Error) { & $add 'Error' 'Installation' "$($i0.ProgDir): $($i0.Error)" }
        else { & $add 'Ok' 'Installation' ("{0}/{1} in {2}, Version {3}" -f $i0.ServiceKey, $i0.Key, $i0.ProgDir, $i0.Version) }
        if (-not $inst.Service.InCatalog) { & $add 'Info' 'Katalog' "Dienst '$($inst.Service.Key)' steht nicht im Katalog - services.json behält Logo, Icon und Beschreibung." }
        if ($own) { & $add 'Ok' 'Website' "'$($own.Name)' ($($own.Bindings), $($own.State)) - wird angeglichen, Bindings bleiben." }
        else { & $add 'Error' 'Website' "IIS-Website '$($plan.Ordner)' fehlt - SNAIL legt Bindings nur bei einer Neuinstallation an. Website von Hand anlegen (physischer Pfad $($plan.ProgDir)\public)." }
        $fwRule = $null
        try { $fwRule = Get-NetFirewallRule -Name (Get-FirewallRuleName $plan.Ordner) -ErrorAction SilentlyContinue } catch { }
        if ($fwRule) { & $add 'Info' 'Firewallregel' "$($fwRule.DisplayName) vorhanden - bleibt unverändert." }
    }

    # --- Programmcode und Modus ---------------------------------------------
    $srcRoot = $null
    if ($UseZip) {
        if ([string]::IsNullOrWhiteSpace($ZipPath) -or -not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) {
            & $add 'Error' 'ZIP-Datei' "nicht gefunden: $ZipPath"
        } else {
            try {
                $st = Expand-TemplateZip -Zip $ZipPath
                if (-not $st.Root) { & $add 'Error' 'ZIP-Datei' 'enthält keinen Programmordner nach Vorlage (bin\console und public\index.php fehlen).' }
                else {
                    $srcRoot = $st.Root
                    $plan.Source = $st
                    & $add 'Ok' 'ZIP-Datei' ("{0}{1}" -f $st.Zip, $(if ($st.Inner) { " (Projektstamm '$($st.Inner)' erkannt)" } else { '' }))
                }
            } catch {
                & $add 'Error' 'ZIP-Datei' "lässt sich nicht entpacken: $($_.Exception.Message)"
            }
        }
    } else {
        if (Test-Path -LiteralPath $plan.ProgDir) { $srcRoot = $plan.ProgDir; & $add 'Ok' 'Programmordner' "$($plan.ProgDir) (vorhanden, wird genutzt)" }
        else { & $add 'Error' 'Programmordner' "$($plan.ProgDir) existiert nicht - ZIP-Datei wählen." }
    }
    if ($srcRoot) {
        $fehlt = @(Test-TemplateStructure -Root $srcRoot)
        if ($fehlt.Count -eq 0) { & $add 'Ok' 'Vorlage' 'Aufbau nach Vorlage (public\index.php, public\web.config, bin\console, config.example.php, database\migrations).' }
        else { & $add 'Error' 'Vorlage' ("fehlt: {0} - entspricht nicht der projektvorlage." -f ($fehlt -join ', ')) }
        foreach ($f in @('setup\Aufgabenplanung\aufgabe_erstellen.ps1', 'tools\windows-pruefung.ps1')) {
            if (-not (Test-Path -LiteralPath (Join-Path $srcRoot $f))) { & $add 'Warn' 'Vorlage' "$f fehlt - dieser Schritt wird übersprungen." }
        }
        $plan.Template = Get-TemplateInfo -Root $srcRoot -PhpExe $php
        if ($plan.Source) {
            foreach ($w in @(Get-ZipServiceWarnings -Service $inst.Service -ExampleService $plan.Template.ExampleService -Inner $plan.Source.Inner)) { & $add 'Warn' 'ZIP-Datei' $w }
        }
    } else {
        $plan.Template = Get-TemplateInfo -Root $plan.ProgDir -PhpExe $null
    }
    $exRoot = if ($srcRoot) { $srcRoot } else { $plan.ProgDir }
    $plan.TemplateAudioMaxMb = Get-ExampleAudioMaxMb -ExampleFile ([System.IO.Path]::Combine($exRoot, 'config.example.php')) -PhpExe $php
    # Anmeldung ueber das DMS (A5): Rolle dieser Installation im Mandanten
    $knowsAuth = Test-ConfigTemplateKey -ExampleFile ([System.IO.Path]::Combine($exRoot, 'config.example.php')) -Key 'auth.mode'
    $dp = Get-DmsPlan -Target $inst -Instances @($script:Instances) -TemplateKnowsAuth $knowsAuth -Catalog @($script:ServiceList)
    $plan.DmsRole = $dp.Role; $plan.Dms = $dp.Dms
    foreach ($h in $dp.Hints) { & $add $h.Level 'Anmeldung' $h.Text }
    if ($inst.Admin) {
        # Notfallkonto nicht wie ein DMS-Benutzer nennen (Vertrag A5, Punkt 5) - fuer
        # JEDES Konto, das SNAIL im Modus dms neu anlegt: Neuinstallation und auch
        # Wiederholen mit neu angelegter bzw. leerer Datenbank (7.12.7; vorher nur
        # bei Neuinstallation -> Konto "admin", Konflikt mit dem werner-Admin).
        # Vorhandene Konten benennt SNAIL nie um (Schritt admin legt nur bei 0 Konten an).
        $login = Get-AdminLogin -Role $dp.Role -Login $inst.Admin.Login
        if ($isNew -and $login -ne $inst.Admin.Login) { & $add 'Info' 'Notfallkonto' ("Lokales Notfallkonto 'notfall' statt '{0}' (Anmeldung unter /login/notfall)." -f $inst.Admin.Login) }
        $inst.Admin.Login = $login
    }
    $audioMb = Get-PlanAudioMaxMb -Plan $plan
    $reqMin = [int]$inst.Service.RequestMinMb
    $limit = Get-UploadLimitBytes -MaxMb $inst.UploadsMaxMb -AudioMaxMb $audioMb -MinMb $reqMin
    if ($reqMin -gt 0) { & $add 'Info' 'Upload-Grenze' ("Mindestwert des Katalogs fuer {0}: {1} MB (KI-Routen)" -f $inst.Service.Name, $reqMin) }
    if ($php -and (Test-Path -LiteralPath $script:AppCmd)) {
        try {
            $fcText = ((Invoke-AppCmd @('list', 'config', '-section:system.webServer/fastCgi')).Lines -join "`n")
            $fc = Get-FastCgiTimeoutCheck -FastCgiText $fcText -PhpExe $php
            & $add $fc.Level 'FastCGI' $fc.Text
            $fw = Get-FastCgiWarmCheck -FastCgiText $fcText -PhpExe $php
            if ($fw) { & $add $fw.Level 'Kaltstart' $fw.Text }
        } catch { }
        if ($inst.Instance) {
            $ext = Get-ExternState -ExternHost $inst.Instance.ExternHost -AppUrl $inst.Url
            if ($ext.Known) {
                $txt = $ext.Text
                if ($ext.Ok -and $ext.Host) {
                    $site = @(Get-IisSites | Where-Object { $_.Name -ieq $plan.Ordner }) | Select-Object -First 1
                    if ($site) {
                        $txt += ' IIS: ' + $(switch (Get-ExternBindingAction -Bindings $site.Bindings -Port (Get-PortFromBindings $site.Bindings) -ExternHost $ext.Host) {
                            'present' { 'Bindung vorhanden.' } 'add' { 'Bindung wird ergaenzt (Website ist an Hostnamen gebunden).' } default { 'keine zweite Bindung noetig (Bindung ohne Hostnamen).' } })
                    }
                    $txt += ' Tunnel-Hostname, keine Access-Anwendung und Rate-Limit in Cloudflare richtet der Admin von Hand ein (Vorlage docs/03, Externe Adresse).'
                }
                & $add $(if ($ext.Ok) { 'Info' } else { 'Warn' }) 'Externe Adresse' $txt
            }
        }
        if ($inst.Instance) {
            try { & $add 'Info' 'Cloudflare Access' (Get-CloudflareStateText -Config (Read-InstalledConfig -ProgDir $plan.ProgDir -PhpExe $php)) } catch { }
        }
        try {
            $pw = Get-AppPoolWarmCheck -Text ((Invoke-AppCmd @('list', 'apppool', $plan.Ordner, '/config:*')).Lines -join "`n") -Want (Get-RecycleTime -Ordner $plan.Ordner)
            if ($pw) { & $add $pw.Level 'Kaltstart' $pw.Text }
        } catch { }
        if (-not (Test-AppInitInstalled)) { & $add 'Warn' 'Kaltstart' 'IIS-Feature Application Initialization fehlt - die erste Seite nach einem Neustart bleibt langsam (Feature IIS-ApplicationInit) - WIPP (ab 1.11.4) erneut laufen lassen.' }
        else {
            $wp = if ($plan.ProgDir -and (Test-Path -LiteralPath (Join-Path (Join-Path $plan.ProgDir 'bin') 'console'))) { Get-WarmupPath -ProgDir $plan.ProgDir } else { '' }
            $txt = if ($wp) { "Application Initialization vorhanden - Aufwaermen nach jedem Start des App-Pools ueber $wp (aus config\routes.php des Programms; ein neuer Programmstand kann das beim Aktualisieren aendern)." }
                   else { "Application Initialization vorhanden - Aufwaermen nach jedem Start des App-Pools ueber $($script:WarmupPath) (Vorlage ab 1.64, sonst $($script:WarmupFallback))." }
            & $add 'Ok' 'Kaltstart' $txt
        }
    }
    if ($php) {
        try {
            $oc = Get-PhpOpcacheValues -PhpExe $php
            if ($oc) {
                $ow = @(Get-OpcacheWarnings -Values $oc)
                if ($ow.Count -gt 0) { foreach ($w in $ow) { & $add 'Warn' 'OPcache' $w } }
                else { & $add 'Ok' 'OPcache' ("an, {0} MB, {1} Dateien, ohne file_cache." -f $oc['opcache.memory_consumption'], $oc['opcache.max_accelerated_files']) }
            }
        } catch { }
    }
    if ($null -ne $audioMb) {
        & $add 'Info' 'Upload-Grenze' ("uploads.max_mb {0} MB, uploads.audio_max_mb {1} MB -> IIS maxAllowedContentLength {2} Bytes (ein hoeherer Wert der Website bleibt)" -f $inst.UploadsMaxMb, $audioMb, $limit)
    } else {
        & $add 'Info' 'Upload-Grenze' ("uploads.max_mb {0} MB -> IIS maxAllowedContentLength {1} Bytes (Vorlage ohne uploads.audio_max_mb)" -f $inst.UploadsMaxMb, $limit)
    }
    if (-not $isNew) {
        $plan.InstalledVersion = $inst.Instance.Version
        if ($UseZip) {
            $plan.Mode = 'update'
            & $add 'Info' 'Modus' ("Aktualisieren: {0} -> {1} (Sicherung, robocopy, migrate; config.php bleibt, nur fehlende Schluessel wie app.key werden nachgetragen)" -f $(if ($plan.InstalledVersion) { $plan.InstalledVersion } else { '?' }), $(if ($plan.Template.Version) { $plan.Template.Version } else { '?' }))
            if ($plan.Paths) {
                $plan.BackupInfo = Get-BackupInfo -Root (Get-BackupRoot -Plan $plan)
                & $add 'Info' 'Sicherung' ("pg_dump + config.php nach {0}\<Zeit> - vorhanden: {1}" -f (Get-BackupRoot -Plan $plan), $plan.BackupInfo.Text)
            }
        } else {
            & $add 'Info' 'Modus' "Einrichtung wiederholen (Programmcode bleibt, Version $($plan.InstalledVersion))"
        }
        & $add 'Ok' 'config.php' ("vorhanden - bleibt unveraendert, nur fehlende {0} werden nachgetragen ({1})" -f ($script:ConfigAutoKeys -join '/'), (Join-Path $plan.ProgDir 'config.php'))
        if ($inst.Instance.InServicesJson -and $inst.Instance.ServicesUrl -ne $inst.Url) {
            & $add 'Info' 'services.json' ("url '{0}' wird an app.url der config.php angeglichen: '{1}'" -f $inst.Instance.ServicesUrl, $inst.Url)
        }
    } else {
        & $add 'Info' 'Modus' ("Neuinstallation{0}" -f $(if ($plan.Template.Version) { ", Version $($plan.Template.Version)" } else { '' }))
    }

    # --- PHP-Version und Module (nach requirements der Vorlage) -------------
    if ($php) {
        try {
            $pi = Get-PhpInfo -Exe $php
            $min = [version]$plan.Template.PhpMin
            if ($pi.Version -and $pi.Version -ge $min) { & $add 'Ok' 'php.exe' "$php (PHP $($pi.Text))" }
            elseif ($pi.Version) { & $add 'Error' 'php.exe' "PHP $($pi.Version) ist zu alt - die Vorlage braucht mindestens $min." }
            else { & $add 'Error' 'php.exe' "$php antwortet nicht: $($pi.Text)" }
            foreach ($le in $pi.LoadErrors) { & $add 'Warn' 'PHP' $le }
            $need = @(@($plan.Template.Extensions) + @($inst.Service.PhpModules) | Select-Object -Unique)
            $missing = @($need | Where-Object { $pi.Modules -notcontains $_ })
            if ($missing.Count -eq 0) { & $add 'Ok' 'PHP-Module' ("alle {0} geladen ({1})" -f $need.Count, ($need -join ', ')) }
            else { & $add 'Error' 'PHP-Module' ("fehlen: {0} - in der php.ini aktivieren und IIS neu starten." -f ($missing -join ', ')) }
            if ($pi.Modules -notcontains 'gd') { & $add 'Warn' 'PHP-Module' 'gd fehlt - keine Vorschaubilder.' }
            $up = ConvertTo-Megabytes $pi.Upload; $post = ConvertTo-Megabytes $pi.Post
            $maxUp = Get-UploadNeedMb -MaxMb $inst.UploadsMaxMb -AudioMaxMb $audioMb -MinMb $reqMin
            foreach ($w in @(Get-PhpServerWarnings -Memory $pi.Memory -MaxInputTime $pi.MaxInputTime -MemoryMinMb ([int]$inst.Service.MemoryMinMb))) { & $add 'Warn' 'PHP' $w }
            if (($up -ge 0 -and $up -lt $maxUp) -or ($post -ge 0 -and $post -lt $maxUp)) {
                & $add 'Warn' 'Upload' ("php.ini: upload_max_filesize {0}, post_max_size {1} - kleiner als die Upload-Grenze ({2} MB)." -f $pi.Upload, $pi.Post, $maxUp)
            }
        } catch {
            & $add 'Error' 'php.exe' "$php konnte nicht ausgeführt werden: $($_.Exception.Message)"
        }
    }

    # --- Python (Katalog: "braucht": ["python"]) ------------------------------
    if (@($inst.Service.Needs) -contains 'python') {
        $py = Find-PythonExe
        if (-not $py) { & $add 'Error' 'Python' 'Der Dienst braucht Python - python.exe nicht gefunden (WIPP installiert es optional).' }
        else {
            $example = if ($srcRoot) { Join-Path $srcRoot 'config.example.php' } else { '' }
            if ($isNew -and $example -and (Test-ConfigTemplateKey -ExampleFile $example -Key 'python.exe')) {
                $plan.PythonExe = $py
                & $add 'Ok' 'Python' "$py - wird als python.exe in die config.php eingetragen."
            } else {
                & $add 'Ok' 'Python' "$py$(if ($isNew) { ' (config.example.php hat keinen Schlüssel python.exe - nur geprüft)' } else { '' })"
            }
        }
    }

    # --- PostgreSQL -----------------------------------------------------------
    $pg = Get-PgSettings
    $plan.Pg = $pg
    $psql = if ($pg.Bin) { Join-Path $pg.Bin 'psql.exe' } else { '' }
    if ($psql -and (Test-Path -LiteralPath $psql)) { & $add 'Ok' 'psql.exe' "$psql ($($pg.Source))" }
    else { & $add 'Error' 'psql.exe' 'nicht gefunden - WIPP-Datei postgres.json fehlt; Ordner im Katalog unter einstellungen.psqlBin eintragen.' }
    $tcp = $false
    try { $t = New-Object System.Net.Sockets.TcpClient; $t.Connect('127.0.0.1', [int]$pg.Port); $t.Close(); $tcp = $true } catch { }
    if ($tcp) { & $add 'Ok' 'PostgreSQL' "Port $($pg.Port) antwortet." }
    else { & $add 'Error' 'PostgreSQL' "Port $($pg.Port) antwortet nicht - Dienst gestartet?" }
    if (-not $isNew -and $inst.Instance.Db -and $inst.Instance.Db.Port -and $inst.Instance.Db.Port -ne $pg.Port) {
        & $add 'Warn' 'PostgreSQL' "config.php nutzt Port $($inst.Instance.Db.Port), WIPP meldet $($pg.Port)."
    }
    # 7.15: neue config.php mit 127.0.0.1 statt localhost (nur wenn PostgreSQL dort antwortet)
    $dbHost = Get-ConfigDbHost -PgHost $pg.Host -Ipv4Ok $tcp
    if ($dbHost -ne $pg.Host) {
        $pg.Host = $dbHost
        if ($isNew) { & $add 'Ok' 'DB-Adresse' 'db.host = 127.0.0.1 (statt localhost: Windows versucht bei localhost zuerst IPv6).' }
    }
    if (-not $isNew -and $inst.Instance.Db) {
        $hh = Get-DbHostHint ([string]$inst.Instance.Db.Host)
        if ($hh) { & $add 'Warn' 'DB-Adresse' $hh }
    }
    $pgOk = $false
    if ($tcp -and $psql -and (Test-Path -LiteralPath $psql)) {
        if ([string]::IsNullOrEmpty($Password)) {
            & $add 'Error' 'Superuser' 'Passwort für postgres fehlt (postgres-zugangsdaten.txt gelöscht?) - unten eingeben und "Verbindung testen".'
        } else {
            $t = Test-PgSuperuser -Pg $pg -Password $Password
            if (-not $t.Ok) { & $add 'Error' 'Superuser' "Anmeldung als $($pg.Superuser) fehlgeschlagen: $($t.Message)" }
            elseif ($t.Major -lt $plan.Template.PgMin) { & $add 'Error' 'PostgreSQL' "Version $($t.Version) - die Vorlage braucht mindestens $($plan.Template.PgMin)." }
            else { & $add 'Ok' 'Superuser' $t.Message; $pgOk = $true }
        }
    }
    $bad = @((Test-PgIdentifier $plan.DbName 'Datenbank'), (Test-PgIdentifier $plan.DbUser 'Benutzer') | Where-Object { $_ })
    if ($bad.Count -gt 0) { foreach ($b in $bad) { & $add 'Error' 'Datenbank' $b } }
    elseif ($pgOk) {
        try {
            $s = Get-PgObjectState -Pg $pg -Password $Password -DbName $plan.DbName -Role $plan.DbUser
            if ($isNew) {
                # Neuinstallation: vorhandene Datenbank/Rolle nie stillschweigend uebernehmen
                $resume = Test-ResumeRun -CredFile (Join-Path $script:CredDir ($plan.Ordner + '.txt')) -ProgDir $plan.ProgDir -DbName $plan.DbName -Role $plan.DbUser
                $c = Get-DbCollision -State $s -DbName $plan.DbName -Role $plan.DbUser -Instances $script:Instances -Resume $resume
                $plan.DbResume = $c.Resume
                $plan.DbAdoptNeeded = $c.Adopt
                $plan.DbAdoptText = $c.Confirm
                & $add $c.Level 'Datenbank' $c.Text
            }
            elseif ($s.DbExists -and $s.DbOwner -ne $plan.DbUser) { & $add 'Error' 'Datenbank' "'$($plan.DbName)' gibt es schon, Eigentümer ist '$($s.DbOwner)' statt '$($plan.DbUser)'." }
            elseif ($plan.Mode -eq 'update' -and -not $s.DbExists) { & $add 'Error' 'Datenbank' "'$($plan.DbName)' fehlt - Aktualisieren setzt die bestehende Datenbank voraus." }
            else {
                $txt = "{0} ({1}) / Rolle {2} ({3})" -f $plan.DbName, $(if ($s.DbExists) { 'vorhanden' } else { 'wird angelegt' }), $plan.DbUser, $(if ($s.RoleExists) { 'vorhanden' } else { 'wird angelegt' })
                & $add 'Ok' 'Datenbank' $txt
                if (-not $isNew -and -not $s.DbExists) {
                    & $add 'Info' 'Administrator' ("Datenbank wird neu angelegt - SNAIL legt das lokale Konto '{0}' an{1}." -f $inst.Admin.Login, $(if ($plan.DmsRole -eq 'dms') { ' (Notfallkonto, Anmeldung unter /login/notfall; die Admins aus werner uebernimmt dms:admins-uebernehmen)' } else { '' }))
                }
            }
        } catch { & $add 'Error' 'Datenbank' $_.Exception.Message }
    } else {
        & $add 'Info' 'Datenbank' "$($plan.DbName) / $($plan.DbUser)"
    }

    # --- Datenordner ----------------------------------------------------------
    if (-not $plan.Paths) {
        & $add 'Error' 'Datenordner' 'Pfade unbekannt (php bin\console info nicht lesbar).'
    } else {
        if ($isNew) {
            $dp = Test-DataPaths -Paths $plan.Paths -ProgDir $plan.ProgDir
            foreach ($e in $dp.Errors) { & $add 'Error' 'Datenordner' $e }
            foreach ($h in $dp.Hints) { & $add 'Warn' 'Datenordner' $h }
            if ($dp.Errors.Count -eq 0) {
                $std = Get-DefaultPaths -DataDir $plan.DataDir
                $eigen = @('Data', 'Cache', 'Logs', 'Temp' | Where-Object { $plan.Paths.$_ -ine $std.$_ })
                & $add 'Ok' 'Datenordner' ("{0}\{{Data,Cache,Logs,Temp}}{1}{2}" -f $plan.DataDir, $(if (Test-Path -LiteralPath $plan.DataDir) { ' (vorhanden)' } else { '' }), $(if ($eigen.Count -gt 0) { " - angepasst: $($eigen -join ', ')" } else { '' }))
            }
        } else {
            $fehltP = @('Data', 'Cache', 'Logs', 'Temp' | Where-Object { -not (Test-Path -LiteralPath $plan.Paths.$_) })
            & $add $(if ($fehltP.Count -gt 0) { 'Warn' } else { 'Ok' }) 'Datenordner' ("aus der config.php: Data {0}, Cache {1}, Logs {2}, Temp {3}{4}" -f $plan.Paths.Data, $plan.Paths.Cache, $plan.Paths.Logs, $plan.Paths.Temp, $(if ($fehltP.Count -gt 0) { " - fehlt: $($fehltP -join ', ') (wird angelegt)" } else { '' }))
        }
        $plan.AclDataDirs = @(Get-AclDataDirs -DataDir $plan.DataDir -Paths $plan.Paths)
    }

    # --- services.json, Mandant, Logo ----------------------------------------
    if (Test-Path -LiteralPath $plan.ServicesJson) {
        try { [void](Read-ServicesJson -Path $plan.ServicesJson); & $add 'Ok' 'services.json' "$($plan.ServicesJson) - $($inst.Service.Key)/$($inst.Key) wird ergänzt bzw. angeglichen." }
        catch { & $add 'Warn' 'services.json' "ungültiges JSON - wird nicht verändert: $($_.Exception.Message)" }
    } else {
        & $add 'Ok' 'services.json' "wird angelegt: $($plan.ServicesJson)"
    }
    if ($isNew) {
        $known = Get-KnownTenants -Path $plan.ServicesJson
        $sameName = @($known.Values | Where-Object { $_.Name -eq $inst.Name -and $_.Key -cne $inst.Key })
        if ($sameName.Count -gt 0) {
            & $add 'Warn' 'Mandant' ("'{0}' heißt in {1} '{2}' - gleicher Kunde = gleicher Mandanten-Schlüssel, sonst verliert der App-Switcher den Mandanten." -f $inst.Name, ($sameName[0].Services -join ', '), $sameName[0].Key)
        } elseif ($known.ContainsKey($inst.Key)) {
            & $add 'Ok' 'Mandant' ("'{0}' gibt es schon in {1} - der App-Switcher behält ihn beim Programmwechsel." -f $inst.Key, ($known[$inst.Key].Services -join ', '))
        } else {
            & $add 'Info' 'Mandant' "neuer Mandant '$($inst.Key)' ($($inst.Name))"
        }
    }
    if ($inst.Service.Logo.Error) { & $add 'Warn' 'Logo' $inst.Service.Logo.Error }
    elseif ($inst.Service.Logo.Bytes) { & $add 'Ok' 'Logo' ("{0}, {1:N0} KB -> logos/{2}.{0}" -f $inst.Service.Logo.Ext, ($inst.Service.Logo.Bytes.Length / 1KB), $inst.Service.Key) }

    # 7.15: Virenscanner - nur lesen; gesetzt wird im Schritt 'avexcl'
    try {
        $avDir = if (Test-Path -LiteralPath $plan.ProgDir) { $plan.ProgDir } else { '' }
        $av = Invoke-AvExclusions -List (Get-AvList -ProgDir $avDir) -ProgDir $plan.ProgDir -Paths $plan.Paths -CheckOnly -BeforeRun
        foreach ($r in $av.Rows) { & $add $r.Level 'Virenscanner' $r.Text }
    } catch {
        & $add 'Warn' 'Virenscanner' ('Status nicht lesbar: ' + $_.Exception.Message)
    }

    $blocked = (@($items | Where-Object { $_.Level -eq 'Error' }).Count -gt 0)
    return [pscustomobject]@{ Ok = (-not $blocked); Items = $items.ToArray(); Plan = $plan }
}

# ==============================================================================
# 14b) Virenscanner-Ausnahmen und Datenbank-Adresse (7.15)
# ==============================================================================

<#
 Echtzeitschutz prueft jede Datei beim Lesen - ohne Ausnahme fuer den
 Programmordner kostet das bei jeder Anfrage Zeit (Rubenbauer: ~130 ms). SNAIL
 nimmt die Ordner aus tools\virenscanner.json der Vorlage aus (programm,
 paths.temp, paths.cache), NIE paths.data (Dokumente von aussen bleiben
 geprueft). Gemeinsame Liste mit WIPP und tools\windows-pruefung.ps1: gelesen
 aus dem Programmordner der Installation, sonst die eingebaute Kopie unten.
 Erkennung wie windows-pruefung.ps1 (v3.16): Defender aktiv = AntivirusEnabled
 und AMRunningMode weder Passive noch EDR; andere Virenscanner = laufender
 Dienst aus der Liste (root\SecurityCenter2 gibt es auf Server nicht).
 Ausnahmen setzt SNAIL immer, wenn Add-MpPreference da ist - auch bei
 passivem oder abgeschaltetem Defender (Entscheidung 15.12.: wird er spaeter
 wieder aktiv, fehlen sie sonst); bei anderen Virenscannern warnt es
 zusaetzlich mit Produkt und Pfadliste.
 Herkunft der eingebauten Kopie: projektvorlage tools/virenscanner.json,
 v3.16 (318c5668) - bei Aenderungen der Vorlage mitziehen (Test vergleicht).
#>
$script:AvListOrigin = 'Vorlage v3.16, 318c5668'
$script:AvListFallback = @'
{
  "format": 1,
  "beschreibung": "Gemeinsame Liste fuer tools/windows-pruefung.ps1, WIPP und SNAIL (die Vorlage pflegt sie, WIPP und SNAIL ziehen nach): Dienste bekannter Virenscanner und welche Ordner der Anwendung vom Echtzeitschutz ausgenommen werden sollen. dienst ist der Dienstname (Get-Service -Name, nie der Anzeigename mit Leerzeichen) und darf * enthalten (z. B. AVP* fuer Kaspersky AVP21.3). art: fremd = anderer Virenscanner (WARNUNG mit Ordnern), info = nur Hinweis, nie als anderer Virenscanner melden (Microsoft Defender for Endpoint, Dienst Sense, gehoert zu Defender). Nur ASCII.",
  "ausnahmen": {
    "ordner": [
      "programm",
      "paths.temp",
      "paths.cache"
    ],
    "nicht": [
      "paths.data"
    ],
    "hinweis": "Programmordner (PHP-Dateien, Lesen bei jeder Anfrage), Temp und Cache (viele kurze Dateien). Der Datenordner (Dokumente von aussen) bleibt geprueft.",
    "prozesse": "keine - eine Prozessausnahme fuer php-cgi.exe wuerde auch den Datenordner ausnehmen"
  },
  "dienste": [
    {
      "dienst": "SentinelAgent",
      "produkt": "SentinelOne",
      "art": "fremd"
    },
    {
      "dienst": "CSFalconService",
      "produkt": "CrowdStrike Falcon",
      "art": "fremd"
    },
    {
      "dienst": "ekrn",
      "produkt": "ESET",
      "art": "fremd"
    },
    {
      "dienst": "AVP*",
      "produkt": "Kaspersky",
      "art": "fremd"
    },
    {
      "dienst": "klnagent",
      "produkt": "Kaspersky Security Center Agent",
      "art": "fremd"
    },
    {
      "dienst": "SAVService",
      "produkt": "Sophos",
      "art": "fremd"
    },
    {
      "dienst": "SEDService",
      "produkt": "Sophos",
      "art": "fremd"
    },
    {
      "dienst": "SepMasterService",
      "produkt": "Symantec Endpoint Protection",
      "art": "fremd"
    },
    {
      "dienst": "mfemms",
      "produkt": "Trellix / McAfee",
      "art": "fremd"
    },
    {
      "dienst": "masvc",
      "produkt": "Trellix / McAfee Agent",
      "art": "fremd"
    },
    {
      "dienst": "TmCCSF",
      "produkt": "Trend Micro",
      "art": "fremd"
    },
    {
      "dienst": "ds_agent",
      "produkt": "Trend Micro Deep Security",
      "art": "fremd"
    },
    {
      "dienst": "WRSVC",
      "produkt": "Webroot",
      "art": "fremd"
    },
    {
      "dienst": "bdservicehost",
      "produkt": "Bitdefender",
      "art": "fremd"
    },
    {
      "dienst": "EPSecurityService",
      "produkt": "Bitdefender GravityZone",
      "art": "fremd"
    },
    {
      "dienst": "CylanceSvc",
      "produkt": "Cylance",
      "art": "fremd"
    },
    {
      "dienst": "CbDefense",
      "produkt": "VMware Carbon Black",
      "art": "fremd"
    },
    {
      "dienst": "cyserver",
      "produkt": "Palo Alto Cortex XDR",
      "art": "fremd"
    },
    {
      "dienst": "fshoster",
      "produkt": "WithSecure / F-Secure",
      "art": "fremd"
    },
    {
      "dienst": "AVKService",
      "produkt": "G DATA",
      "art": "fremd"
    },
    {
      "dienst": "AvastSvc",
      "produkt": "Avast",
      "art": "fremd"
    },
    {
      "dienst": "AVGSvc",
      "produkt": "AVG",
      "art": "fremd"
    },
    {
      "dienst": "MBAMService",
      "produkt": "Malwarebytes",
      "art": "fremd"
    },
    {
      "dienst": "PSUAService",
      "produkt": "Panda / WatchGuard",
      "art": "fremd"
    },
    {
      "dienst": "mfefire",
      "produkt": "Trellix / McAfee (Firewall)",
      "art": "fremd"
    },
    {
      "dienst": "McShield",
      "produkt": "Trellix / McAfee",
      "art": "fremd"
    },
    {
      "dienst": "ntrtscan",
      "produkt": "Trend Micro Apex One",
      "art": "fremd"
    },
    {
      "dienst": "TMBMServer",
      "produkt": "Trend Micro Apex One",
      "art": "fremd"
    },
    {
      "dienst": "kavfs",
      "produkt": "Kaspersky fuer Windows Server",
      "art": "fremd"
    },
    {
      "dienst": "bdredline",
      "produkt": "Bitdefender",
      "art": "fremd"
    },
    {
      "dienst": "hmpalertsvc",
      "produkt": "Sophos HitmanPro.Alert",
      "art": "fremd"
    },
    {
      "dienst": "AVKWCtl",
      "produkt": "G DATA",
      "art": "fremd"
    },
    {
      "dienst": "GDScan",
      "produkt": "G DATA",
      "art": "fremd"
    },
    {
      "dienst": "VSSERV",
      "produkt": "Bitdefender",
      "art": "fremd"
    },
    {
      "dienst": "xagt",
      "produkt": "Trellix Endpoint Security (HX, ehem. FireEye)",
      "art": "fremd"
    },
    {
      "dienst": "SophosHealth",
      "produkt": "Sophos",
      "art": "fremd"
    },
    {
      "dienst": "Sense",
      "produkt": "Microsoft Defender for Endpoint",
      "art": "info"
    }
  ]
}
'@

function Get-AvList {
    param([string]$ProgDir)
    $j = $null
    $src = "eingebaute Kopie (SNAIL, Stand $($script:AvListOrigin))"
    if ($ProgDir) {
        $f = Join-Path (Join-Path $ProgDir 'tools') 'virenscanner.json'
        if (Test-Path -LiteralPath $f) {
            try { $j = [System.IO.File]::ReadAllText($f, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $j = $null }
            if ($j -and [string]$j.format -eq '1' -and $j.ausnahmen -and $j.dienste) { $src = $f }
            else { $j = $null; $src = "eingebaute Kopie (SNAIL, Stand $($script:AvListOrigin); $f nicht lesbar oder unbekanntes Format)" }
        }
    }
    if (-not $j) { $j = $script:AvListFallback | ConvertFrom-Json }
    return [pscustomobject]@{
        Source   = $src
        Folders  = @($j.ausnahmen.ordner | ForEach-Object { [string]$_ })
        Never    = @($j.ausnahmen.nicht | ForEach-Object { [string]$_ })
        Services = @($j.dienste)
    }
}

# Pfad fuer den Vergleich: ohne Backslash am Ende ('' bei leer oder Laufwerk allein)
function ConvertTo-AvPath {
    param([string]$Path)
    $p = ([string]$Path).Trim().TrimEnd('\')
    if ($p -match '^[A-Za-z]:$') { return '' }
    return $p
}

# Eintrag der Liste -> Pfad dieser Installation ('programm', 'paths.<x>')
function Resolve-AvFolder {
    param([string]$Name, [string]$ProgDir, $Paths)
    if ($Name -eq 'programm') { return $ProgDir }
    if ($Name -match '^paths\.([a-z_]+)$' -and $Paths) { return [string]$Paths.($Matches[1]) }
    return ''
}

function Get-AvFolderLabel {
    param([string]$Name)
    switch ($Name) {
        'programm'    { return 'Programmordner' }
        'paths.temp'  { return 'Temp' }
        'paths.cache' { return 'Cache' }
        'paths.data'  { return 'Data' }
        default       { return $Name }
    }
}

<#
 Auszunehmende Ordner einer Installation: Name, Path. Nie ein Ordner aus
 "nicht" (paths.data) und nie einer, der ihn enthaelt (sonst waere Data mit
 ausgenommen) - das meldet Skipped.
#>
function Get-AvTargets {
    param([Parameter(Mandatory)]$List, [string]$ProgDir, $Paths)
    $never = @(foreach ($n in $List.Never) { $p = ConvertTo-AvPath (Resolve-AvFolder -Name $n -ProgDir $ProgDir -Paths $Paths); if ($p) { $p } })
    $out = New-Object System.Collections.Generic.List[object]
    $skipped = New-Object System.Collections.Generic.List[string]
    foreach ($n in $List.Folders) {
        $p = ConvertTo-AvPath (Resolve-AvFolder -Name $n -ProgDir $ProgDir -Paths $Paths)
        if (-not $p) { continue }
        $hit = @($never | Where-Object { $_ -ieq $p -or $_.StartsWith($p + '\', [StringComparison]::OrdinalIgnoreCase) })
        if ($hit.Count -gt 0) { $skipped.Add("$(Get-AvFolderLabel $n) ($p) enthaelt den Datenordner - nicht ausgenommen."); continue }
        if (@($out | Where-Object { $_.Path -ieq $p }).Count -gt 0) { continue }
        $out.Add([pscustomobject]@{ Name = (Get-AvFolderLabel $n); Path = $p })
    }
    return [pscustomobject]@{ Targets = $out.ToArray(); Skipped = $skipped.ToArray() }
}

<#
 Zustand des Rechners. Defender: aktiv | passiv | aus | fehlt (kein
 Get-MpComputerStatus, Feature entfernt) | unbekannt (Abfrage scheitert).
 Exclusions: Liste der Ausnahmepfade, $null = nicht lesbar (Rechte, oder per
 Richtlinie verborgen: "N/A: Must be an administrator ...").
#>
function Get-AvStatus {
    param([Parameter(Mandatory)]$List)
    $r = [pscustomobject]@{ Defender = 'fehlt'; Active = $false; CanSet = $false; Text = 'Microsoft Defender nicht installiert'; Others = @(); Infos = @(); Exclusions = $null }
    if (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue) {
        try {
            $s = Get-MpComputerStatus -ErrorAction Stop
            $mode = [string]$s.AMRunningMode
            $r.Active = [bool]$s.AntivirusEnabled -and $mode -notmatch 'Passive' -and $mode -notmatch 'EDR'
            $r.Defender = if ($r.Active) { 'aktiv' } elseif ($mode -match 'Passive|EDR') { 'passiv' } else { 'aus' }
            $r.Text = 'Microsoft Defender: Modus ' + $(if ($mode) { $mode } else { '?' }) + ', Virenschutz ' + $(if ($s.AntivirusEnabled) { 'an' } else { 'aus' }) + ', Echtzeitschutz ' + $(if ($s.RealTimeProtectionEnabled) { 'an' } else { 'aus' })
        } catch {
            $r.Defender = 'unbekannt'
            $r.Text = 'Microsoft Defender: Status nicht lesbar (' + $_.Exception.Message + ')'
        }
    }
    # Entscheidung Andreas (15.12.): Ausnahmen IMMER setzen, wenn es technisch geht - auch
    # bei passivem oder abgeschaltetem Defender (wird er spaeter wieder aktiv, fehlen sie sonst)
    $r.CanSet = [bool](Get-Command Add-MpPreference -ErrorAction SilentlyContinue)
    if ($r.CanSet) {
        try {
            $mp = Get-MpPreference -ErrorAction Stop
            $ex = @($mp.ExclusionPath | Where-Object { $_ } | ForEach-Object { [string]$_ })
            if (@($ex | Where-Object { $_ -like 'N/A*' }).Count -eq 0) { $r.Exclusions = $ex }
        } catch { $r.Exclusions = $null }
    }
    # art: fremd (Standard) = anderer Virenscanner; info = nur Hinweis (z. B. Sense)
    $others = @(); $infos = @()
    foreach ($d in $List.Services) {
        $svc = $null
        try { $svc = @(Get-Service -Name ([string]$d.dienst) -ErrorAction SilentlyContinue | Where-Object { [string]$_.Status -eq 'Running' }) } catch { $svc = $null }
        if (@($svc).Count -gt 0) {
            if ([string]$d.art -eq 'info') { $infos += [string]$d.produkt } else { $others += [string]$d.produkt }
        }
    }
    $r.Others = @($others | Select-Object -Unique)
    $r.Infos = @($infos | Select-Object -Unique)
    return $r
}

# Gleicher Ordner oder ein Elternordner steht in den Ausnahmen
function Test-AvCovered {
    param([string]$Path, [string[]]$Exclusions)
    $p = ConvertTo-AvPath $Path
    foreach ($e in @($Exclusions)) {
        $a = ConvertTo-AvPath $e
        if (-not $a) { continue }
        if ($p -ieq $a -or $p.StartsWith($a + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

<#
 Ausnahmen pruefen und (ohne -CheckOnly) setzen - idempotent: nur Fehlendes,
 danach frisch lesen. Liefert Level (Ok/Warn/Info), Summary (eine Zeile fuer
 "Fertig"), Rows (Level/Name/Text) und Added/Present/Missing (Pfade).
#>
function Invoke-AvExclusions {
    param([Parameter(Mandatory)]$List, [string]$ProgDir, $Paths, [switch]$CheckOnly, [switch]$BeforeRun, $Status = $null)
    $res = [pscustomobject]@{ Level = 'Ok'; Summary = ''; Rows = @(); Added = @(); Present = @(); Missing = @(); Status = $null; Targets = @() }
    $rows = New-Object System.Collections.Generic.List[object]
    $add = { param($l, $t) $rows.Add([pscustomobject]@{ Level = $l; Name = 'Virenscanner'; Text = $t }) }
    $tg = Get-AvTargets -List $List -ProgDir $ProgDir -Paths $Paths
    $res.Targets = @($tg.Targets)
    foreach ($s in $tg.Skipped) { & $add 'Warn' $s }
    $pathText = (@($tg.Targets | ForEach-Object { $_.Path }) -join '; ')
    $st = if ($Status) { $Status } else { Get-AvStatus -List $List }
    $res.Status = $st
    $parts = @()

    foreach ($p in @($st.Infos)) { & $add 'Info' ("$p laeuft - kein anderer Virenscanner, die Ausnahmen gelten ueber Defender.") }
    foreach ($p in $st.Others) {
        & $add 'Warn' ("$p erkannt - dort Ausnahmen einrichten (nicht den Datenordner): $pathText")
        $parts += "$p erkannt - dort ausnehmen: $pathText"
    }

    if ($st.CanSet) {
        if (-not $st.Active) {
            & $add 'Info' ($st.Text + ' - Defender-Ausnahmen werden trotzdem gesetzt (gelten, sobald Defender wieder aktiv ist).')
            $parts += "Defender $($st.Defender)"
            if ($st.Others.Count -eq 0 -and $st.Defender -eq 'passiv') { & $add 'Warn' ('Defender passiv, aber kein bekannter anderer Virenscanner erkannt - beim aktiven Virenscanner ausnehmen: ' + $pathText) }
        }
        $ex = $st.Exclusions
        $readable = ($null -ne $ex)
        if (-not $readable) { $ex = @() }
        $res.Present = @($tg.Targets | Where-Object { Test-AvCovered -Path $_.Path -Exclusions $ex } | ForEach-Object { $_.Path })
        $missing = @($tg.Targets | Where-Object { -not (Test-AvCovered -Path $_.Path -Exclusions $ex) } | ForEach-Object { $_.Path })
        if ($CheckOnly) {
            $res.Missing = $missing
            if (-not $readable) { & $add 'Info' ('Defender: Ausnahmen nicht lesbar (per Richtlinie verborgen?). Auszunehmen: ' + $pathText); $parts += 'Defender - Ausnahmen nicht lesbar' }
            elseif ($missing.Count -eq 0) { & $add 'Ok' ('Defender-Ausnahmen vorhanden: ' + $pathText); $parts += "Defender - $($res.Present.Count) Ausnahmen vorhanden" }
            elseif ($BeforeRun) { & $add 'Info' ('Defender: Ausnahme fehlt noch fuer: ' + ($missing -join '; ') + ' (traegt der Lauf ein, ausser das Haekchen unten ist aus).'); $parts += 'Defender - es fehlen ' + $missing.Count + ' Ausnahmen' }
            else { & $add 'Warn' ('Keine Defender-Ausnahme fuer: ' + ($missing -join '; ') + " - setzen ueber 'Leistung pruefen ...' oder beim naechsten Lauf."); $parts += 'Defender - es fehlen ' + $missing.Count + ' Ausnahmen' }
        } else {
            $err = ''
            if ($missing.Count -gt 0) {
                try { Add-MpPreference -ExclusionPath $missing -ErrorAction Stop; Write-Log ('Defender-Ausnahmen eingetragen: ' + ($missing -join '; ')) 'Ok' }
                catch { $err = $_.Exception.Message }
            }
            $after = $null
            try { $after = @((Get-MpPreference -ErrorAction Stop).ExclusionPath | Where-Object { $_ } | ForEach-Object { [string]$_ }) } catch { $after = $null }
            if ($after -and @($after | Where-Object { $_ -like 'N/A*' }).Count -gt 0) { $after = $null }
            if ($null -eq $after) {
                $res.Added = $missing
                if ($err) { $res.Missing = $missing }
            } else {
                $res.Missing = @($missing | Where-Object { -not (Test-AvCovered -Path $_ -Exclusions $after) })
                $res.Added = @($missing | Where-Object { Test-AvCovered -Path $_ -Exclusions $after })
            }
            if ($res.Missing.Count -gt 0) {
                $why = if ($err) { "Fehler: $err - Defender-Dienst fehlt oder ist deinstalliert?" } else { 'nach dem Eintragen nicht wirksam - Ausnahmen per Gruppenrichtlinie/Intune verwaltet oder Manipulationsschutz?' }
                & $add 'Warn' ('Defender-Ausnahmen nicht gesetzt (' + $why + '). Dort bzw. von Hand eintragen: ' + ($res.Missing -join '; '))
                $parts += 'Defender - Ausnahmen NICHT gesetzt: ' + ($res.Missing -join '; ')
            } else {
                $n = @($tg.Targets).Count
                $how = if ($null -eq $after) { ' (eingetragen, Ausnahmen per Richtlinie verborgen - nicht nachpruefbar)' } else { '' }
                & $add 'Ok' ("Defender-Ausnahmen: $($res.Added.Count) neu, $($res.Present.Count) vorhanden$how - " + $pathText)
                $parts += "Defender - $n Ausnahmen ($($res.Added.Count) neu, $($res.Present.Count) vorhanden)$how"
            }
        }
    } else {
        & $add 'Info' ($st.Text + ' (Add-MpPreference nicht verfuegbar) - keine Defender-Ausnahmen' + $(if ($st.Others.Count -eq 0) { ', kein bekannter anderer Virenscanner - falls doch einer laeuft, dort ausnehmen: ' + $pathText } else { '' }))
        if ($st.Others.Count -eq 0) { $parts += "kein Virenscanner erkannt ($($st.Text))" } else { $parts += 'Defender nicht verfuegbar - keine Defender-Ausnahmen' }
    }

    $res.Rows = $rows.ToArray()
    $res.Level = if (@($res.Rows | Where-Object { $_.Level -eq 'Warn' }).Count -gt 0) { 'Warn' } elseif (@($res.Rows | Where-Object { $_.Level -eq 'Ok' }).Count -gt 0) { 'Ok' } else { 'Info' }
    $res.Summary = $parts -join ' | '
    return $res
}

<#
 Verwaiste Ausnahmen: Eintraege unterhalb der Wurzeln (Programmstamm C:\AK,
 Datenstamm), deren Ordner es nicht mehr gibt - Rest einer von Hand
 entfernten Installation. Die Wurzel selbst zaehlt nie.
#>
function Get-AvOrphans {
    param([string[]]$Exclusions, [string[]]$Roots, [string[]]$Keep = @())
    $roots = @($Roots | ForEach-Object { ConvertTo-AvPath $_ } | Where-Object { $_ } | Select-Object -Unique)
    $keep = @($Keep | ForEach-Object { ConvertTo-AvPath $_ } | Where-Object { $_ })
    $out = @()
    foreach ($e in @($Exclusions)) {
        $p = ConvertTo-AvPath $e
        if (-not $p -or $p -match '[*?%]') { continue }
        if (@($keep | Where-Object { $_ -ieq $p }).Count -gt 0) { continue }
        $under = @($roots | Where-Object { $p.StartsWith($_ + '\', [StringComparison]::OrdinalIgnoreCase) })
        if ($under.Count -eq 0) { continue }
        if (-not (Test-Path -LiteralPath $p)) { $out += [string]$e }
    }
    return @($out)
}

function Remove-AvOrphans {
    param([string[]]$Paths)
    if (@($Paths).Count -eq 0) { return '' }
    try {
        Remove-MpPreference -ExclusionPath $Paths -ErrorAction Stop
        $t = 'Verwaiste Defender-Ausnahmen entfernt: ' + ($Paths -join '; ')
        Write-Log $t 'Ok'
        return $t
    } catch {
        $t = 'Verwaiste Defender-Ausnahmen nicht entfernt: ' + $_.Exception.Message
        Write-Log $t 'Warn'
        return $t
    }
}

# Ausnahmen, die WIPP gesetzt hat (C:\ProgramData\WIPP\defender-ausnahmen.json,
# WIPP ab 1.13) bzw. die vor WIPP bestanden - SNAIL fasst sie nie an
function Get-WippAvPaths {
    param([string]$Path = $script:WippAvJson)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    try {
        $j = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ([string]$j.format -ne '1') { return @() }
        return @(@($j.gesetzt_von_wipp) + @($j.vorhanden) | Where-Object { $_ } | ForEach-Object { [string]$_ })
    } catch { return @() }
}

# Wurzeln fuer verwaiste Ausnahmen: Programmstamm, Datenstamm, Datenordner der Installationen
function Get-AvOrphanRoots {
    $roots = @($script:Settings.ProgRoot, $script:Settings.DataRoot, (Join-Path $env:SystemDrive 'AKDaten'))
    foreach ($i in @($script:Instances)) {
        if ($i.Paths -and $i.Paths.Data) { $roots += (Get-ParentPath ([string]$i.Paths.Data)) }
    }
    return @($roots | Where-Object { $_ })
}

<#
 db.host (7.15): Windows loest "localhost" zuerst als ::1 auf; PostgreSQL von
 WIPP hoert auf 127.0.0.1 und ::1 (listen_addresses = 'localhost' bzw. '*',
 pg_hba 127.0.0.1/32). 127.0.0.1 spart den Umweg - aber nur, wenn PostgreSQL
 dort auch antwortet (TCP-Test), sonst bleibt localhost.
#>
function Test-Loopback4 {
    param([int]$Port)
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $a = $c.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (-not $a.AsyncWaitHandle.WaitOne(2000)) { return $false }
        $c.EndConnect($a)
        return $true
    } catch { return $false } finally { $c.Close() }
}

function Get-ConfigDbHost {
    param([string]$PgHost, [bool]$Ipv4Ok)
    if ($PgHost -ieq 'localhost' -and $Ipv4Ok) { return '127.0.0.1' }
    return $PgHost
}

# Zeile auf "Pruefen" fuer eine vorhandene config.php ('' = nichts zu melden)
function Get-DbHostHint {
    param([string]$DbHost)
    if ($DbHost -ieq 'localhost') { return "db.host = localhost - 127.0.0.1 empfohlen (Windows versucht bei localhost zuerst IPv6). Umstellen ueber 'Leistung pruefen ...'." }
    return ''
}

function Set-InstalledDbHost {
    param([Parameter(Mandatory)]$Plan, [int]$Port)
    $file = Join-Path $Plan.ProgDir 'config.php'
    $cfg = Read-InstalledConfig -ProgDir $Plan.ProgDir -PhpExe $Plan.PhpExe
    if ($null -eq $cfg) { return [pscustomobject]@{ Ok = $false; Text = 'config.php nicht lesbar - nichts geaendert.' } }
    $cur = [string]$cfg.db.host
    if ($cur -ine 'localhost') { return [pscustomobject]@{ Ok = $true; Text = "db.host ist '$cur' - nichts zu aendern." } }
    $p = if ($cfg.db.port) { [int]$cfg.db.port } else { $Port }
    if (-not (Test-Loopback4 -Port $p)) { return [pscustomobject]@{ Ok = $false; Text = "PostgreSQL antwortet nicht auf 127.0.0.1:$p - db.host bleibt localhost (listen_addresses pruefen)." } }
    $allowed = @("'localhost'")
    try { $allowed += (ConvertTo-PhpLiteral $cur) } catch { }
    try {
        $e = Edit-InstalledConfig -Plan $Plan -Orig ([System.IO.File]::ReadAllBytes($file)) -Values ([ordered]@{ 'db.host' = '127.0.0.1' }) -Allowed @{ 'db.host' = $allowed }
        $t = "db.host auf 127.0.0.1 umgestellt (php -l und Vergleich ohne Befund). Vorheriger Stand: $($e.Backup)"
        Write-Log $t 'Ok'
        return [pscustomobject]@{ Ok = $true; Text = $t }
    } catch {
        $t = 'config.php nicht geaendert: ' + $_.Exception.Message
        Write-Log $t 'Warn'
        return [pscustomobject]@{ Ok = $false; Text = $t }
    }
}

# ==============================================================================
# 15) Installationsablauf (Seite 4)
# ==============================================================================

<#
 Schrittplan. Fatal = Abbruch bei Fehler; nicht fatale Schritte (services.json,
 Windows-Aufgabe, Pruefskript) laufen weiter und erscheinen auf "Fertig".
 Die Windows-Aufgabe wird erst nach Ordnern und Rechten angelegt und einmal
 angestossen, danach kommt check.
#>
function Get-StepPlan {
    param([Parameter(Mandatory)]$Plan)
    $s = New-Object System.Collections.Generic.List[object]
    $paused = ($Plan.Mode -eq 'update' -or $Plan.Mode -eq 'repeat')
    if ($paused) {
        $s.Add(@{ Key = 'pause'; Title = 'Windows-Aufgaben anhalten (laufende abwarten)'; Fatal = $true })
    }
    if ($Plan.Mode -eq 'update' -and -not $Plan.SkipBackup) {
        $s.Add(@{ Key = 'backup';  Title = 'Sicherung: pg_dump und config.php'; Fatal = $true })
    }
    $codeTitle = if ($Plan.Mode -eq 'update') { 'Programmcode aktualisieren (robocopy /MIR)' }
                 elseif ($Plan.Source) { 'Programmcode: ZIP -> ' + $Plan.ProgDir }
                 else { 'Programmcode: vorhandener Ordner' }
    $s.Add(@{ Key = 'code';     Title = $codeTitle; Fatal = $true })
    $s.Add(@{ Key = 'folders';  Title = 'Datenordner Data, Cache, Logs, Temp'; Fatal = $true })
    $avTitle = if ($Plan.AvExcl) { 'Virenscanner: Ausnahmen fuer Programm, Cache, Temp (nicht Data)' } else { 'Virenscanner: nur pruefen (Ausnahmen abgewaehlt)' }
    $s.Add(@{ Key = 'avexcl';   Title = $avTitle; Fatal = $false })
    $s.Add(@{ Key = 'iis';      Title = 'IIS: App-Pool, Website, Upload-Grenze'; Fatal = $true })
    $s.Add(@{ Key = 'warmup';   Title = 'IIS: Kaltstart vermeiden (immer an, Aufwaermen, Recycling nachts)'; Fatal = $false })
    $s.Add(@{ Key = 'acl';      Title = 'Rechte: Programm-, Daten-, Gemeinsamer Ordner'; Fatal = $true })
    if ($Plan.Kind -eq 'new' -and $Plan.Inst.Firewall) {
        $s.Add(@{ Key = 'firewall'; Title = 'Firewallregel (im Netzwerk erreichbar)'; Fatal = $true })
    }
    if ($Plan.Mode -ne 'update') {
        $s.Add(@{ Key = 'db';     Title = 'PostgreSQL: Rolle und Datenbank'; Fatal = $true })
        $s.Add(@{ Key = 'config'; Title = 'config.php aus config.example.php'; Fatal = $true })
    }
    if ($Plan.Mode -ne 'install') {
        $s.Add(@{ Key = 'appkey'; Title = 'config.php: app.key nachtragen, falls er fehlt'; Fatal = $false })
    }
    $s.Add(@{ Key = 'migrate';  Title = 'php bin\console migrate'; Fatal = $true })
    if ($paused) {
        $s.Add(@{ Key = 'resume'; Title = 'Windows-Aufgaben wieder aktivieren, App-Pool starten'; Fatal = $false })
    }
    $s.Add(@{ Key = 'dblocale'; Title = 'Datenbank: Locale fuer Suche und Sortierung pruefen'; Fatal = $false })
    if ($Plan.Mode -ne 'update') {
        $s.Add(@{ Key = 'admin';  Title = 'php bin\console user:create (Administrator)'; Fatal = $true })
    }
    $s.Add(@{ Key = 'services'; Title = 'services.json und Logo'; Fatal = $false })
    if ($Plan.DmsRole -eq 'dms') {
        $s.Add(@{ Key = 'dmstoken'; Title = 'Anmeldung ueber das DMS: Programm-Token'; Fatal = $false })
    }
    $s.Add(@{ Key = 'setup';    Title = 'Einrichtungsschritte des Programms (php bin\console einrichtung)'; Fatal = $false })
    $s.Add(@{ Key = 'task';     Title = 'Windows-Aufgabe anlegen und anstoßen'; Fatal = $false })
    $s.Add(@{ Key = 'check';    Title = 'php bin\console check'; Fatal = $true })
    $s.Add(@{ Key = 'verify';   Title = 'tools\windows-pruefung.ps1'; Fatal = $false })
    return $s.ToArray()
}

function Set-StepState {
    param([int]$Index, [ValidateSet('Pending', 'Running', 'Done', 'Failed', 'Warn')][string]$State)
    if (-not $script:LvSteps -or $Index -lt 0 -or $Index -ge $script:LvSteps.Items.Count) { return }
    $item = $script:LvSteps.Items[$Index]
    switch ($State) {
        'Pending' { $item.Text = [string][char]0x25CB; $item.ForeColor = [System.Drawing.Color]::Gray }
        'Running' { $item.Text = [string][char]0x25B6; $item.ForeColor = $script:ColAccent }
        'Done'    { $item.Text = [string][char]0x2713; $item.ForeColor = $script:ColOk }
        'Warn'    { $item.Text = [string][char]0x26A0; $item.ForeColor = $script:ColWarn }
        'Failed'  { $item.Text = [string][char]0x2717; $item.ForeColor = $script:ColErr }
    }
    $item.EnsureVisible()
    $script:LvSteps.Invalidate()
    Invoke-UiPump
}

<#
 Fuehrt den Schrittplan aus. Zugangsdaten werden abgelegt, sobald sie
 feststehen (DB-Passwort nach dem DB-Schritt, Initialpasswort direkt nach
 user:create) - ein spaeterer Fehler darf sie nicht verlieren.
#>
function Invoke-Installation {
    param([Parameter(Mandatory)]$Plan, [Parameter(Mandatory)][string]$Password)
    $inst = $Plan.Inst
    $script:Result = @{
        Success = $false; Error = $null; Plan = $Plan; Display = $inst.Display; Url = $inst.Url
        Local = $(if ($inst.Port -gt 0) { "http://localhost:$($inst.Port)/" } else { $inst.Url })
        ConfigFile = (Join-Path $Plan.ProgDir 'config.php'); ConfigNew = $false
        Db = @{ Name = $Plan.DbName; User = $Plan.DbUser; Password = $null; Source = ''; Generated = $false }
        Admin = $null; Migrations = $null; Check = $null; Rows = @(); CredFile = $null; Backup = $null; BackupSkipped = $false; Verify = $null
        AppKey = [pscustomobject]@{ Status = ''; Key = ''; Changed = @(); Backup = ''; Text = '' }
        DmsToken = [pscustomobject]@{ Status = ''; Value = ''; Generated = $false; Backup = ''; Text = '' }
        DmsAccess = $null
        DmsAdmins = $null
        Setup = $null
        Av = $null
        DmsNeeds = $null
    }
    $rows = New-Object System.Collections.Generic.List[object]
    $steps = Get-StepPlan -Plan $Plan
    $i = -1
    $poolStopped = $false
    try {
        Set-Busy $true
        Write-Log ("=== {0}: {1} ===" -f $(switch ($Plan.Mode) { 'update' { 'Aktualisieren' } 'repeat' { 'Einrichtung wiederholen' } default { 'Neu installieren' } }), $inst.Display) 'Step'
        if ($Plan.Mode -eq 'update' -and $Plan.SkipBackup) {
            $script:Result.BackupSkipped = $true
            Write-Log 'Sicherung übersprungen: Der Anwender hat bestätigt, dass eine andere funktionierende Sicherung besteht (z. B. Veeam/VM-Sicherung).' 'Warn'
        }
        if ($Plan.Kind -eq 'new' -and $Plan.AdoptDb) {
            Write-Log ("Vorhandene Datenbank wird übernommen ({0} / Rolle {1}): vom Anwender bestätigt, alte Daten bleiben erhalten." -f $Plan.DbName, $Plan.DbUser) 'Warn'
        }

        # DB-Passwort: vorhandene config.php hat Vorrang, sonst neu. Bei jedem
        # Lauf frisch lesen (php -r, nie per Regex) - nach einem Abbruch hinter
        # dem config-Schritt muss die Rolle das Passwort der config.php bekommen.
        if (Test-Path -LiteralPath $script:Result.ConfigFile) {
            $Plan.ExistingConfig = Read-InstalledConfig -ProgDir $Plan.ProgDir -PhpExe $Plan.PhpExe
            $Plan.DbName = [string]$Plan.ExistingConfig.db.name
            $Plan.DbUser = [string]$Plan.ExistingConfig.db.user
            $script:Result.Db.Name = $Plan.DbName
            $script:Result.Db.User = $Plan.DbUser
        }
        if ($Plan.ExistingConfig -and [string]$Plan.ExistingConfig.db.password) {
            $script:Result.Db.Password = [string]$Plan.ExistingConfig.db.password
            $script:Result.Db.Source = 'aus der vorhandenen config.php'
        } elseif ($Plan.Mode -ne 'update') {
            $script:Result.Db.Password = New-RandomPassword
            $script:Result.Db.Source = 'bei dieser Installation erzeugt'
            $script:Result.Db.Generated = $true
        }
        Write-Log ("Datenbank {0}, Rolle {1}, Passwort {2}." -f $Plan.DbName, $Plan.DbUser, $script:Result.Db.Source)
        # app.key: nur fuer eine neue config.php; eine vorhandene behaelt ihren
        # (Wiederholen/Aktualisieren: Schritt appkey traegt nur einen fehlenden nach)
        if ($Plan.Mode -eq 'install' -and -not $Plan.ExistingConfig) { $script:Result.AppKey.Key = New-AppKey }

        for ($i = 0; $i -lt $steps.Count; $i++) {
            if ($script:AbortRequested) { throw 'Abgebrochen auf Wunsch des Anwenders (nach dem letzten abgeschlossenen Schritt) - beim nächsten Lauf geht es dort weiter.' }
            $step = $steps[$i]
            Set-StepState $i 'Running'
            Write-Log $step.Title 'Step'
            try {
                $state = 'Done'
                switch ($step.Key) {
                    'backup' {
                        $script:Result.Backup = Backup-Installation -Plan $Plan -Password $Password
                    }
                    'code' {
                        if (-not (Test-Path -LiteralPath $Plan.ProgRoot)) { New-Item -ItemType Directory -Path $Plan.ProgRoot -Force | Out-Null }
                        if ($Plan.Source) {
                            # Aktualisieren: App-Pool bleibt bis nach migrate aus (IIS antwortet 503),
                            # damit keine Anfrage halb kopierten Code oder eine halb migrierte Datenbank sieht
                            if ($Plan.Mode -eq 'update') { $poolStopped = Stop-ProjectPool -Name $Plan.Ordner }
                            Copy-ProgramCode -Source $Plan.Source.Root -Target $Plan.ProgDir
                        } else {
                            Write-Log "Programmordner bleibt unverändert: $($Plan.ProgDir)" 'Ok'
                        }
                    }
                    'folders'  { New-DataFolders -Plan $Plan }
                    'iis'      {
                        Set-ProjectSite -Plan $Plan -KeepPoolStopped:$poolStopped
                        $eb = ''
                        try { $eb = Set-ExternBinding -Plan $Plan } catch { $eb = 'Externe Adresse: ' + $_.Exception.Message }
                        if ($eb) { Write-Log $eb 'Warn'; $rows.Add(@{ Level = 'Warn'; Name = 'Externe Adresse'; Text = $eb }); $state = 'Warn' }
                    }
                    'pause'    { Suspend-ProjectTasks -Ordner $Plan.Ordner | Out-Null }
                    'warmup' {
                        foreach ($h in @(Set-ProjectWarmup -Plan $Plan)) { Write-Log $h 'Warn'; $rows.Add(@{ Level = 'Warn'; Name = 'Kaltstart'; Text = $h }); $state = 'Warn' }
                    }
                    'resume' {
                        Resume-ProjectTasks -Names @($script:SuspendedTasks)
                        if ($poolStopped) { Start-ProjectPool -Name $Plan.Ordner; $poolStopped = $false }
                    }
                    'acl'      { Set-ProjectAcls -Plan $Plan }
                    'firewall' { Set-ProjectFirewallRule -Plan $Plan }
                    'db' {
                        if ($Plan.Kind -eq 'new' -and -not $Plan.DbResume -and -not $Plan.AdoptDb) {
                            Assert-DbNotExisting -Pg $Plan.Pg -Password $Password -DbName $Plan.DbName -Role $Plan.DbUser
                        }
                        # ab hier gehoeren Datenbank und Rolle zu diesem Lauf ("Erneut versuchen")
                        $Plan.DbResume = $true
                        New-ProjectDatabase -Pg $Plan.Pg -Password $Password -DbName $Plan.DbName -Role $Plan.DbUser -DbPassword $script:Result.Db.Password
                        $script:Result.CredFile = Save-InstallCredentials -Plan $Plan -Values @{
                            db_host = $Plan.Pg.Host; db_port = [string]$Plan.Pg.Port; db_name = $Plan.DbName
                            db_benutzer = $Plan.DbUser; db_passwort = $script:Result.Db.Password
                        }
                    }
                    'config' {
                        if (Test-Path -LiteralPath $script:Result.ConfigFile) {
                            Write-Log "config.php vorhanden - wird nicht angetastet: $($script:Result.ConfigFile)"
                        } else {
                            $tok = ''
                            if ($Plan.DmsRole -eq 'dms' -and $Plan.Dms) {
                                # vor dem Schreiben: das Token kommt gleich mit in die neue config.php
                                $tok = New-DmsProgramToken -Dms $Plan.Dms -PhpExe $Plan.PhpExe -Service $Plan.Inst.Service.Key -Installation $Plan.Inst.Key -Name $Plan.Inst.Service.Name
                                $script:Result.DmsToken.Value = $tok; $script:Result.DmsToken.Generated = $true; $script:Result.DmsToken.Status = 'new'
                                $script:Result.DmsToken.Text = 'Programm-Token im DMS erzeugt und in die neue config.php geschrieben.'
                            }
                            $f = Write-ProjectConfig -Plan $Plan -DbPassword $script:Result.Db.Password -AppKey $script:Result.AppKey.Key -ProgramToken $tok
                            if ($tok) { $script:Result.CredFile = Save-InstallCredentials -Plan $Plan -Values @{ program_token = $tok } }
                            $script:Result.ConfigNew = $true
                            Write-Log "Erzeugt: $f (UTF-8 ohne BOM, php -l ohne Fehler)" 'Ok'
                            if ($script:Result.AppKey.Key -and (Test-ConfigTemplateKey -ExampleFile (Join-Path $Plan.ProgDir 'config.example.php') -Key 'app.key')) {
                                $script:Result.AppKey.Status = 'new'
                                Write-Log 'app.key (Schlüssel für Geheimnisse) erzeugt und in die config.php geschrieben.' 'Ok'
                                $script:Result.CredFile = Save-InstallCredentials -Plan $Plan -Values @{ app_key = $script:Result.AppKey.Key }
                            } else {
                                $script:Result.AppKey.Key = ''
                            }
                        }
                    }
                    'appkey' {
                        $k = Update-InstalledConfigKeys -Plan $Plan
                        $script:Result.AppKey = $k
                        if ($k.GuardHint) { Write-Log $k.GuardHint 'Warn'; $rows.Add(@{ Level = 'Warn'; Name = 'Verbindungs-Waechter'; Text = $k.GuardHint }); $state = 'Warn' }
                        switch ($k.Status) {
                            'added' {
                                Write-Log $k.Text 'Ok'
                                $script:Result.CredFile = Save-InstallCredentials -Plan $Plan -Values @{ app_key = $k.Key }
                            }
                            'manual' {
                                Write-Log ($k.Text + ' Ein Schlüssel zum Selbsteintragen steht auf "Fertig".') 'Warn'
                                $rows.Add(@{ Level = 'Warn'; Name = 'app.key'; Text = ($k.Text + ' Schlüssel zum Selbsteintragen: oben unter Zugangsdaten.') })
                                $state = 'Warn'
                            }
                            { $_ -eq 'invalid' -or $_ -eq 'failed' } {
                                Write-Log $k.Text 'Warn'
                                $rows.Add(@{ Level = 'Warn'; Name = 'app.key'; Text = $k.Text })
                                $state = 'Warn'
                            }
                            default { Write-Log $k.Text 'Ok' }
                        }
                    }
                    'dblocale' {
                        $loc = Get-DbLocaleState -Pg $Plan.Pg -Password $Password -DbName $Plan.DbName
                        if ($loc.Ok) { Write-Log $loc.Text 'Ok' }
                        else {
                            Write-Log $loc.Text 'Warn'
                            $rows.Add(@{ Level = 'Warn'; Name = 'Datenbank-Locale'; Text = $loc.Text })
                            $state = 'Warn'
                        }
                    }
                    'dmstoken' {
                        if ($script:Result.DmsToken.Generated) {
                            Write-Log 'Programm-Token in diesem Lauf erzeugt - Kontrolle mit check (letzter Schritt).' 'Ok'
                        } elseif (-not $Plan.Dms) {
                            throw 'Das DMS dieses Mandanten ist auf diesem Server nicht zu finden - kein Programm-Token.'
                        } else {
                            $t = Update-DmsProgramToken -Plan $Plan
                            $script:Result.DmsToken = $t
                            if ($t.Generated) { $script:Result.CredFile = Save-InstallCredentials -Plan $Plan -Values @{ program_token = $t.Value } }
                            $isWarn = ($t.PSObject.Properties['Warn'] -and $t.Warn)
                            Write-Log $t.Text $(if ($t.Status -eq 'manual' -or $isWarn) { 'Warn' } else { 'Ok' })
                            if ($t.Status -eq 'manual') { $rows.Add(@{ Level = 'Error'; Name = 'Programm-Token'; Text = $t.Text }); $state = 'Failed' }
                            elseif ($isWarn) { $rows.Add(@{ Level = 'Warn'; Name = 'Programm-Token'; Text = $t.Text }); $state = 'Warn' }
                        }
                        # Programmzugriff fuer die Admins des DMS - nur nach einem neu ausgestellten Token
                        if ($script:Result.DmsToken.Generated -and $Plan.Dms) {
                            $g = Grant-DmsProgramAccess -Dms $Plan.Dms -PhpExe $Plan.PhpExe -Service $Plan.Inst.Service.Key -Installation $Plan.Inst.Key
                            $script:Result.DmsAccess = $g
                            Write-Log $g.Text $(if ($g.Ok) { 'Ok' } else { 'Warn' })
                            if (-not $g.Ok) {
                                $rows.Add(@{ Level = 'Warn'; Name = 'Programmzugriff im DMS'; Text = $g.Text })
                                if ($state -eq 'Done') { $state = 'Warn' }
                            }
                        } else {
                            Write-Log 'Programmzugriff im DMS: unveraendert (Token behalten - die Zugriffe verwaltet der Admin im DMS).'
                        }
                        # Admins des DMS im Programm zur Rolle admin hochstufen (Neuinstallation und Wiederholen, 7.12.4)
                        if ($Plan.Mode -ne 'update') {
                            $ad = Invoke-DmsAdminsAdopt -Plan $Plan
                            $script:Result.DmsAdmins = $ad
                            if (-not $ad.Ok) {
                                $rows.Add(@{ Level = 'Warn'; Name = 'Admins aus werner'; Text = $ad.Text })
                                if ($state -eq 'Done') { $state = 'Warn' }
                            }
                        }
                    }
                    'migrate' {
                        $m = Invoke-ConsoleMigrate -Plan $Plan
                        $script:Result.Migrations = $m
                        Write-Log $(if ($m.UpToDate) { 'Datenbank war bereits aktuell.' } else { "$($m.Count) Migration(en) ausgeführt." }) 'Ok'
                    }
                    'admin' {
                        # Beim Wiederholen nur, wenn es noch gar kein Konto gibt (z. B.
                        # Abbruch vor user:create) - der Login der ersten Installation
                        # ist SNAIL dann nicht mehr bekannt.
                        $count = if ($Plan.Mode -eq 'repeat') { Get-UserCount -Pg $Plan.Pg -Password $Password -DbName $Plan.DbName } else { 0 }
                        if ($count -gt 0) {
                            Write-Log "$count Benutzerkonto(en) vorhanden - kein neuer Administrator." 'Ok'
                            $script:Result.Admin = @{ Login = ''; Passwort = $null; Existed = $true; Count = $count }
                        } else {
                            $u = Invoke-ConsoleUserCreate -Plan $Plan -Email $inst.Admin.Email
                            $script:Result.Admin = @{ Login = $inst.Admin.Login; Passwort = $u.Passwort; Existed = $u.Existed; Count = 0 }
                            if ($u.Passwort) {
                                $script:Result.CredFile = Save-InstallCredentials -Plan $Plan -Values @{ admin_login = $inst.Admin.Login; admin_initialpasswort = $u.Passwort }
                            }
                            Write-Log $u.Text 'Ok'
                        }
                    }
                    'services' {
                        $sr = Update-ServicesJson -Plan $Plan
                        Write-Log $sr.Text $(if ($sr.Ok) { 'Ok' } else { 'Error' })
                        foreach ($h in $sr.Hints) { Write-Log $h 'Warn'; $rows.Add(@{ Level = 'Warn'; Name = 'services.json'; Text = $h }) }
                        if (-not $sr.Ok) { throw $sr.Text }
                        if ($sr.Hints.Count -gt 0) { $state = 'Warn' }
                    }
                    'avexcl' {
                        $av = Invoke-AvExclusions -List (Get-AvList -ProgDir $Plan.ProgDir) -ProgDir $Plan.ProgDir -Paths $Plan.Paths -CheckOnly:(-not $Plan.AvExcl)
                        if (-not $Plan.AvExcl) { $av.Summary = 'abgewaehlt (nichts eingetragen) - ' + $av.Summary }
                        $script:Result.Av = $av
                        foreach ($r in $av.Rows) {
                            Write-Log $r.Text $r.Level
                            if ($r.Level -eq 'Warn') { $rows.Add(@{ Level = 'Warn'; Name = 'Virenscanner'; Text = $r.Text }); $state = 'Warn' }
                        }
                    }
                    'setup' {
                        $su = Invoke-ProgramSetup -Plan $Plan
                        $script:Result.Setup = $su
                        if ($su.Ran -and -not $su.Ok) {
                            $rows.Add(@{ Level = 'Warn'; Name = 'Einrichtungsschritte'; Text = $su.Text })
                            if ($state -eq 'Done') { $state = 'Warn' }
                        }
                    }
                    'task' {
                        $tr = Invoke-TaskScript -Plan $Plan
                        if (-not $tr.Ok) { throw $tr.Text }
                        $firstOk = ($tr.FirstRun -eq 'erster Lauf ohne Fehler')
                        $rows.Add(@{ Level = $(if ($firstOk) { 'Ok' } else { 'Warn' }); Name = 'Windows-Aufgabe'; Text = ($tr.Text + ' - ' + $tr.FirstRun) })
                        if (-not $firstOk) { $state = 'Warn' }
                    }
                    'check' {
                        $c = Invoke-ConsoleCheck -Plan $Plan
                        $script:Result.Check = $c
                        $dmsState = if ($Plan.DmsRole -eq 'dms') { Get-DmsCheckState -Items $c.Items } else { $null }
                        if ($dmsState -and $dmsState.Status -eq 'FEHLER') {
                            throw ("Anmeldung ueber das DMS: {0} (php bin\console check, Exit-Code {1})" -f $dmsState.Text, $c.ExitCode)
                        }
                        if (-not $c.Ok) {
                            $fehler = @($c.Items | Where-Object { $_.Status -eq 'FEHLER' } | ForEach-Object { $_.Label })
                            $httpsHint = Get-ProviderHttpsHint -Items $c.Items
                            throw ("Die Selbstpruefung meldet Fehler (Exit-Code {0}): {1}. {2}Erneut pruefen: php bin\console check" -f $c.ExitCode, $(if ($fehler.Count -gt 0) { $fehler -join '; ' } else { 'siehe Protokoll' }), $(if ($httpsHint) { $httpsHint + ' ' } else { '' }))
                        }
                        Write-Log $(if ($c.Summary) { $c.Summary } else { 'Selbstprüfung ohne Fehler.' }) 'Ok'
                        if ($dmsState) {
                            if (-not $dmsState.Found) { throw 'check meldet keine Zeile "Anmeldung ueber das DMS" - ist auth.mode in der config.php dms?' }
                            if ($dmsState.Ok) { Write-Log $dmsState.Text 'Ok' }
                            else { $rows.Add(@{ Level = 'Warn'; Name = 'Anmeldung ueber das DMS'; Text = $dmsState.Text }); $state = 'Warn' }
                        }
                        if (@($c.Items | Where-Object { $_.Status -eq 'WARNUNG' }).Count -gt 0) { $state = 'Warn' }
                    }
                    'verify' {
                        $v = Invoke-WindowsCheck -Plan $Plan
                        $script:Result.Verify = $v
                        if (-not $v.Ran) { throw $v.Text }
                        # Ergebnis erscheint auf "Fertig" (Zusammenfassung und je Punkt)
                        if ($v.Errors -gt 0) { $state = 'Failed' } elseif ($v.Warnings -gt 0) { $state = 'Warn' }
                    }
                }
                Set-StepState $i $state
            } catch {
                if ($step.Fatal) { throw }
                $msg = $_.Exception.Message
                Write-Log $msg 'Error'
                $rows.Add(@{ Level = 'Error'; Name = $step.Title; Text = $msg })
                Set-StepState $i 'Failed'
            }
        }
        $script:Result.Rows = $rows.ToArray()
        $script:Result.Success = $true
        Write-Log ("=== {0} abgeschlossen ===" -f $inst.Display) 'Ok'
        Remove-Staging
        return $true
    } catch {
        if (-not $script:AbortRequested) { Set-StepState $i 'Failed' }
        $script:Result.Rows = $rows.ToArray()
        $script:Result.Error = $_.Exception.Message
        Write-Log $_.Exception.Message $(if ($script:AbortRequested) { 'Warn' } else { 'Error' })
        Write-Log ("=== {0} {1} ===" -f $inst.Display, $(if ($script:AbortRequested) { 'abgebrochen' } else { 'fehlgeschlagen' })) $(if ($script:AbortRequested) { 'Warn' } else { 'Error' })
        return $false
    } finally {
        if (@($script:SuspendedTasks).Count -gt 0) { Resume-ProjectTasks -Names @($script:SuspendedTasks) -Why 'nach Fehler bzw. Abbruch' }
        if ($poolStopped) { try { Start-ProjectPool -Name $Plan.Ordner } catch { } }
        Set-Busy $false
    }
}

# ==============================================================================
# 16) Oberfläche: Grundgerüst
# ==============================================================================

# Alles ab hier läuft in einem Schutzblock: ein unerwarteter Fehler wird mit
# Zeilennummer angezeigt und protokolliert (in der EXE sonst kaum zu finden).
try {

$script:ColDark   = [System.Drawing.Color]::FromArgb(28, 42, 58)
$script:ColAccent = [System.Drawing.Color]::FromArgb(0, 99, 177)
$script:ColGray   = [System.Drawing.Color]::FromArgb(110, 110, 110)
$script:ColOk     = [System.Drawing.Color]::FromArgb(16, 124, 65)
$script:ColWarn   = [System.Drawing.Color]::FromArgb(177, 116, 0)
$script:ColErr    = [System.Drawing.Color]::FromArgb(196, 43, 28)
$script:ColBox    = [System.Drawing.Color]::FromArgb(246, 248, 250)

$fontUi    = New-Object System.Drawing.Font('Segoe UI', 9)
$fontBold  = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$fontBig   = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)
$fontHead  = New-Object System.Drawing.Font('Segoe UI Semibold', 15)
$fontMono  = New-Object System.Drawing.Font('Consolas', 9)
$fontSym   = New-Object System.Drawing.Font('Segoe UI Symbol', 9.5)

# Kopf (64) + Fußleiste (56) + Statuszeile (24) = 144, dazu die Innenabstände
# des Inhaltsbereichs (18 oben, 10 unten).
$script:FormW = 980
$script:FormH = 760
$pw = $script:FormW - 48
$ph = $script:FormH - 144 - 28

function New-Ctl {
    param([string]$Type, $Parent, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text = '')
    $c = New-Object $Type
    $c.Location = New-Object System.Drawing.Point($X, $Y)
    if ($W -gt 0 -and $H -gt 0) { $c.Size = New-Object System.Drawing.Size($W, $H) }
    if ($Text) { $c.Text = $Text }
    $Parent.Controls.Add($c)
    return $c
}

function New-Label {
    param($Parent, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text, $Color = $null, $Font = $null)
    $l = New-Ctl System.Windows.Forms.Label $Parent $X $Y $W $H $Text
    if ($Color) { $l.ForeColor = $Color }
    if ($Font)  { $l.Font = $Font }
    return $l
}

function New-ResultList {
    param($Parent, [int]$Y, [int]$H, [int]$NameWidth = 150)
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location      = New-Object System.Drawing.Point(0, $Y)
    $lv.Size          = New-Object System.Drawing.Size($pw, $H)
    $lv.Anchor        = 'Top,Left,Right'
    $lv.View          = 'Details'
    $lv.FullRowSelect = $true
    $lv.HeaderStyle   = 'None'
    $lv.Font          = $fontSym
    $lv.ShowItemToolTips = $true
    [void]$lv.Columns.Add(' ', 30)
    [void]$lv.Columns.Add('Punkt', $NameWidth)
    [void]$lv.Columns.Add('Ergebnis', $pw - 30 - $NameWidth - 24)
    $Parent.Controls.Add($lv)
    return $lv
}

function New-ListBox {
    param($Parent, [int]$Y, [int]$H, [object[]]$Columns)
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location      = New-Object System.Drawing.Point(0, $Y)
    $lv.Size          = New-Object System.Drawing.Size($pw, $H)
    $lv.Anchor        = 'Top,Left,Right'
    $lv.View          = 'Details'
    $lv.FullRowSelect = $true
    $lv.MultiSelect   = $false
    $lv.HideSelection = $false
    $lv.HeaderStyle   = 'Nonclickable'
    $rest = $pw - 24
    for ($k = 0; $k -lt $Columns.Count; $k += 2) {
        $w = if ($Columns[$k + 1] -gt 0) { $Columns[$k + 1] } else { $rest }
        [void]$lv.Columns.Add($Columns[$k], $w)
        $rest -= $w
    }
    $Parent.Controls.Add($lv)
    return $lv
}

# Text in Zeilen aufteilen, die hoechstens MaxWidth breit sind (Umbruch an
# Leerzeichen; ein zu langes Wort bleibt ganz). -Measure liefert die Breite.
function Split-TextToWidth {
    param([string]$Text, [int]$MaxWidth, [Parameter(Mandatory)][scriptblock]$Measure)
    $lines = New-Object System.Collections.Generic.List[string]
    $cur = ''
    foreach ($w in ($Text -split ' ')) {
        $try = if ($cur) { "$cur $w" } else { $w }
        if ($cur -and (& $Measure $try) -gt $MaxWidth) { $lines.Add($cur); $cur = $w } else { $cur = $try }
    }
    $lines.Add($cur)
    return , $lines.ToArray()
}

# Ergebniszeile; ein langer Text geht in Folgezeilen weiter (die Liste kann
# nicht umbrechen, und der Tooltip ragt bei langen Texten aus dem Fenster)
function Add-ResultRow {
    param($List, [string]$Level, [string]$Name, [string]$Text)
    $sym = switch ($Level) { 'Ok' { [char]0x2713 } 'Warn' { [char]0x26A0 } 'Error' { [char]0x2717 } default { [char]0x2139 } }
    $col = switch ($Level) { 'Ok' { $script:ColOk } 'Warn' { $script:ColWarn } 'Error' { $script:ColErr } default { $script:ColGray } }
    $font = $List.Font
    $measure = { param($s) [System.Windows.Forms.TextRenderer]::MeasureText($s, $font).Width }.GetNewClosure()
    $parts = Split-TextToWidth -Text $Text -MaxWidth ($List.Columns[2].Width - 12) -Measure $measure
    for ($k = 0; $k -lt $parts.Count; $k++) {
        $item = New-Object System.Windows.Forms.ListViewItem($(if ($k -eq 0) { [string]$sym } else { '' }))
        [void]$item.SubItems.Add($(if ($k -eq 0) { $Name } else { '' }))
        [void]$item.SubItems.Add($parts[$k])
        $item.ToolTipText = $(if ($parts.Count -eq 1) { $Text } else { '' })   # umbrochen: alles sichtbar
        $item.ForeColor = $col
        $item.UseItemStyleForSubItems = $true
        [void]$List.Items.Add($item)
    }
}

# Beschriftung + Textfeld in einer Zeile
function New-Field {
    param($Parent, [int]$X, [int]$Y, [string]$Caption, [int]$W, [int]$LabelW = 150)
    New-Label $Parent $X ($Y + 3) $LabelW 20 $Caption | Out-Null
    return (New-Ctl System.Windows.Forms.TextBox $Parent ($X + $LabelW + 6) $Y $W 24)
}

$script:Form = New-Object System.Windows.Forms.Form
$script:Form.Text            = "$script:AppTitle $script:AppVersion"
$script:Form.ClientSize      = New-Object System.Drawing.Size($script:FormW, $script:FormH)
$script:Form.StartPosition   = 'CenterScreen'
$script:Form.Font            = $fontUi
$script:Form.BackColor       = [System.Drawing.Color]::White
$script:Form.KeyPreview      = $true
$script:Form.AutoScaleMode       = [System.Windows.Forms.AutoScaleMode]::Dpi
$script:Form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)

try {
    if ($script:IsCompiled) {
        $script:AppIcon = [System.Drawing.Icon]::ExtractAssociatedIcon($script:SelfPath)
    } else {
        $icoPath = Join-Path $script:SelfDir 'setup.ico'
        if (Test-Path -LiteralPath $icoPath) { $script:AppIcon = New-Object System.Drawing.Icon($icoPath) }
    }
    if ($script:AppIcon) { $script:Form.Icon = $script:AppIcon }
} catch { }

# --- Kopfzeile (Größe VOR dem Befüllen setzen: Anker rechnen gegen die
#     aktuelle Elterngröße) ------------------------------------------------
$header = New-Object System.Windows.Forms.Panel
$header.Size      = New-Object System.Drawing.Size($script:FormW, 64)
$header.Dock      = 'Top'
$header.BackColor = $script:ColDark
New-Label $header 24 10 300 26 'SNAIL' ([System.Drawing.Color]::White) $fontHead | Out-Null
New-Label $header 26 38 520 18 'Installieren und Aktualisieren von Anwendungen der projektvorlage (IIS, PostgreSQL)' ([System.Drawing.Color]::FromArgb(170, 190, 210)) | Out-Null
$script:LblSteps = New-Label $header ($script:FormW - 450) 24 430 20 '' ([System.Drawing.Color]::FromArgb(170, 190, 210))
$script:LblSteps.TextAlign = 'MiddleRight'
$script:LblSteps.Anchor    = 'Top,Right'

$content = New-Object System.Windows.Forms.Panel
$content.Size      = New-Object System.Drawing.Size($script:FormW, ($script:FormH - 144))
$content.Dock      = 'Fill'
$content.Padding   = New-Object System.Windows.Forms.Padding(24, 18, 24, 10)
$content.BackColor = [System.Drawing.Color]::White

function New-Page {
    $p = New-Object System.Windows.Forms.Panel
    $p.Size    = New-Object System.Drawing.Size($pw, $ph)
    $p.Dock    = 'Fill'
    $p.Visible = $false
    $p.BackColor = [System.Drawing.Color]::White
    $content.Controls.Add($p)
    return $p
}

$footer = New-Object System.Windows.Forms.Panel
$footer.Size      = New-Object System.Drawing.Size($script:FormW, 56)
$footer.Dock      = 'Bottom'
$footer.BackColor = [System.Drawing.Color]::FromArgb(243, 243, 243)
$script:BtnOpenJson = New-Ctl System.Windows.Forms.Button $footer 24 13 170 30 'Katalog öffnen'
$script:BtnOpenLog  = New-Ctl System.Windows.Forms.Button $footer 202 13 150 30 'Protokoll öffnen'
$script:BtnBack     = New-Ctl System.Windows.Forms.Button $footer ($script:FormW - 20 - 110 - 8 - 170) 13 110 30 '< Zurück'
$script:BtnBack.Anchor = 'Top,Right'
$script:BtnNext     = New-Ctl System.Windows.Forms.Button $footer ($script:FormW - 20 - 170) 13 170 30 'Weiter >'
$script:BtnNext.Anchor    = 'Top,Right'
$script:BtnNext.Font      = $fontBold
$script:BtnNext.BackColor = $script:ColAccent
$script:BtnNext.ForeColor = [System.Drawing.Color]::White
$script:BtnNext.FlatStyle = 'Flat'
$script:BtnNext.Add_EnabledChanged({
    $script:BtnNext.BackColor = if ($script:BtnNext.Enabled) { $script:ColAccent } else { [System.Drawing.Color]::FromArgb(200, 205, 210) }
    $script:BtnNext.ForeColor = if ($script:BtnNext.Enabled) { [System.Drawing.Color]::White } else { [System.Drawing.Color]::FromArgb(120, 120, 120) }
})

$statusBar = New-Object System.Windows.Forms.Panel
$statusBar.Size      = New-Object System.Drawing.Size($script:FormW, 24)
$statusBar.Dock      = 'Bottom'
$statusBar.BackColor = $script:ColDark
$script:StatusLabel = New-Label $statusBar 12 4 ($script:FormW - 40) 18 'Bereit.' ([System.Drawing.Color]::FromArgb(190, 205, 220))

# ==============================================================================
# 17) Seite 1: Auswahl (installiert / Katalog)
# ==============================================================================

$script:PnlSelect = New-Page
New-Label $script:PnlSelect 0 0 $pw 30 'Auswahl' $script:ColDark $fontHead | Out-Null
$script:LblJsonPath = New-Label $script:PnlSelect 0 34 $pw 18 '' $script:ColGray
$script:LblJsonPath.Anchor = 'Top,Left,Right'
New-Label $script:PnlSelect 0 58 $pw 20 'Auf diesem Server installiert - Einrichtung wiederholen oder aktualisieren' $script:ColDark $fontBold | Out-Null
$script:LvInstalled = New-ListBox $script:PnlSelect 80 196 @('Dienst - Mandant', 270, 'Ordner', 170, 'Port', 60, 'Adresse', 270, 'Version', 0)
New-Label $script:PnlSelect 0 284 $pw 20 'Katalog - neu installieren' $script:ColDark $fontBold | Out-Null
$script:LvCatalog = New-ListBox $script:PnlSelect 306 180 @('Dienst', 260, 'Schlüssel', 160, 'Beschreibung', 0)

$script:BtnReload   = New-Ctl System.Windows.Forms.Button $script:PnlSelect 0 ($ph - 96) 160 30 'Neu einlesen'
$script:BtnTemplate = New-Ctl System.Windows.Forms.Button $script:PnlSelect 168 ($ph - 96) 160 30 'Katalog-Vorlage anlegen'
$script:LblSelErr = New-Label $script:PnlSelect 0 ($ph - 60) $pw 60 '' $script:ColErr
$script:LblSelErr.Anchor = 'Left,Right,Bottom'
$script:SelKind = ''
$script:SelItem = $null

function Update-ProjectList {
    Set-Status 'Lese Katalog und Server ...'
    Read-ProjectJson
    $script:LblJsonPath.Text = "Katalog: $script:JsonPath   |   Programme: $($script:Settings.ProgRoot)"
    $php = Find-PhpExe
    $sites = if (Test-Path -LiteralPath $script:AppCmd) { @(Get-IisSites) } else { @() }
    $script:Instances = @(Get-InstalledInstances -ProgRoot $script:Settings.ProgRoot -PhpExe $php -Catalog $script:Services `
        -Sites $sites -ServicesJson (Join-Path $script:Settings.ProgRoot 'services.json') -CredDir $script:CredDir)
    foreach ($x in $script:Instances) { Write-Log ("Gefunden: {0} ({1}, {2}/{3}, Port {4}){5}" -f $x.Ordner, $x.Display, $x.ServiceKey, $x.Key, $x.Port, $(if ($x.Error) { " - $($x.Error)" } else { '' })) }

    foreach ($lv in @($script:LvInstalled, $script:LvCatalog)) {
        $lv.BeginUpdate(); $lv.Items.Clear()
        if ($lv.SmallImageList) { $lv.SmallImageList.Dispose() }
        $il = New-Object System.Windows.Forms.ImageList
        $il.ColorDepth = 'Depth32Bit'
        $il.ImageSize  = New-Object System.Drawing.Size(24, 24)
        $lv.SmallImageList = $il
    }
    $i = 0
    foreach ($x in $script:Instances) {
        $script:LvInstalled.SmallImageList.Images.Add((Get-ServiceImage -Service $x.Service -Index $i))
        $item = New-Object System.Windows.Forms.ListViewItem($x.Display, $i)
        [void]$item.SubItems.Add($x.Ordner)
        [void]$item.SubItems.Add($(if ($x.Port -gt 0) { [string]$x.Port } else { '-' }))
        [void]$item.SubItems.Add($(if ($x.Error) { $x.Error } else { $x.Url }))
        [void]$item.SubItems.Add($x.Version)
        if ($x.Error) { $item.ForeColor = $script:ColErr }
        $item.Tag = $x
        [void]$script:LvInstalled.Items.Add($item)
        $i++
    }
    $i = 0
    foreach ($s in $script:ServiceList) {
        $script:LvCatalog.SmallImageList.Images.Add((Get-ServiceImage -Service $s -Index $i))
        $n = @($script:Instances | Where-Object { $_.ServiceKey -ceq $s.Key }).Count
        $item = New-Object System.Windows.Forms.ListViewItem($(if ($n -gt 0) { "$($s.Name)  ($n installiert)" } else { $s.Name }), $i)
        [void]$item.SubItems.Add($s.Key)
        [void]$item.SubItems.Add($s.Description)
        $item.Tag = $s
        [void]$script:LvCatalog.Items.Add($item)
        $i++
    }
    $script:LvInstalled.EndUpdate(); $script:LvCatalog.EndUpdate()
    $script:BtnTemplate.Visible = -not (Test-Path -LiteralPath $script:JsonPath)
    $msgs = @($script:JsonErrors)
    if (-not $php) { $msgs = @('php.exe nicht gefunden - vorhandene Installationen lassen sich nicht lesen.') + $msgs }
    $script:LblSelErr.Text = ($msgs | Select-Object -First 4) -join "`r`n"
    foreach ($e in $msgs) { Write-Log $e 'Warn' }
    Set-Status ("{0} Installation(en) auf dem Server, {1} Dienst(e) im Katalog." -f $script:Instances.Count, $script:ServiceList.Count)
    Update-Selection
}

function Update-Selection {
    if ($script:LvInstalled.SelectedItems.Count -gt 0) { $script:SelKind = 'installed'; $script:SelItem = $script:LvInstalled.SelectedItems[0].Tag }
    elseif ($script:LvCatalog.SelectedItems.Count -gt 0) { $script:SelKind = 'catalog'; $script:SelItem = $script:LvCatalog.SelectedItems[0].Tag }
    else { $script:SelKind = ''; $script:SelItem = $null }
    Update-NextState
}

# Weiter von Seite 1: vorhandene Installation -> Pruefen, Katalog -> Angaben
function Open-Selection {
    if ($script:SelKind -eq 'installed') {
        $x = $script:SelItem
        if ($x.Error) { Show-Warn "Diese Installation ist nicht lesbar:`r`n$($x.Error)"; return }
        $script:Target = ConvertTo-InstallTarget -Instance $x
        $script:NewService = $null
        Initialize-CheckInputs
        Show-Page 'check'
    } elseif ($script:SelKind -eq 'catalog') {
        $script:NewService = $script:SelItem
        Initialize-InputPage
        Show-Page 'input'
    }
}

# ==============================================================================
# 18) Seite 2: Angaben für eine Neuinstallation
# ==============================================================================

$script:PnlInput = New-Page
$script:PnlInput.AutoScroll = $true
$script:LblInputHead = New-Label $script:PnlInput 0 0 $pw 30 'Angaben' $script:ColDark $fontHead
New-Label $script:PnlInput 0 43 150 20 'Mandant:' | Out-Null
$script:CmbTenant = New-Ctl System.Windows.Forms.ComboBox $script:PnlInput 156 40 300 24
$script:CmbTenant.DropDownStyle = 'DropDownList'
$script:TxtKey        = New-Field $script:PnlInput 0 70 'Mandanten-Schlüssel:' 180
$script:LblKeyHint    = New-Label $script:PnlInput 342 73 120 20 'a-z, 0-9, _ -' $script:ColGray
$script:TxtTenantName = New-Field $script:PnlInput 0 100 'Mandanten-Name:' 300
$script:TxtUrl        = New-Field $script:PnlInput 0 130 'Öffentliche URL:' 300
New-Label $script:PnlInput 156 156 304 30 'leer = http://localhost:<Port>/. Falls ein Cloudflare Tunnel genutzt wird: die https-Adresse.' $script:ColGray | Out-Null
$script:TxtPort       = New-Field $script:PnlInput 0 190 'Port:' 80
$script:LblPortState  = New-Label $script:PnlInput 244 193 216 20 ''
$script:Tip = New-Object System.Windows.Forms.ToolTip
$script:TxtUpload     = New-Field $script:PnlInput 0 220 'Upload-Grenze (MB):' 80
$script:TxtAdminLogin = New-Field $script:PnlInput 0 250 'Admin-Login:' 180
$script:TxtAdminName  = New-Field $script:PnlInput 0 280 'Admin-Name:' 300
$script:TxtAdminMailN = New-Field $script:PnlInput 0 310 'Admin-E-Mail:' 300
$script:TxtDataDir    = New-Field $script:PnlInput 0 340 'Datenordner:' 210
$script:BtnDataDir    = New-Ctl System.Windows.Forms.Button $script:PnlInput 370 339 30 25 '...'
$script:BtnDetails    = New-Ctl System.Windows.Forms.Button $script:PnlInput 402 339 58 25 'Details'
$script:LblPathsInfo  = New-Label $script:PnlInput 156 366 304 18 '' $script:ColGray
$script:ChkFirewall   = New-Ctl System.Windows.Forms.CheckBox $script:PnlInput 0 390 460 22 'Im Netzwerk erreichbar (Firewallregel anlegen)'
$script:LblFwPreview  = New-Label $script:PnlInput 18 414 444 72 '' $script:ColGray $fontMono

$grpCf = New-Object System.Windows.Forms.GroupBox
$grpCf.Text = ' Cloudflare Access (optional, falls genutzt) '
$grpCf.Location = New-Object System.Drawing.Point(480, 36)
$grpCf.Size = New-Object System.Drawing.Size(($pw - 480), 110)
$script:PnlInput.Controls.Add($grpCf)
$script:TxtCfTeam = New-Field $grpCf 12 22 'Team-Name:' 260 110
$script:TxtCfAud  = New-Field $grpCf 12 52 'AUD-Tag:' 260 110
$script:ChkCfGuard = New-Ctl System.Windows.Forms.CheckBox $grpCf 128 80 300 22 'Verbindungs-Waechter immer an (sonst automatisch)'
$tipCf = New-Object System.Windows.Forms.ToolTip
$tipCf.SetToolTip($script:TxtCfTeam, $script:CfTeamHelp)
$tipCf.SetToolTip($script:TxtCfAud, $script:CfAudHelp)
$grpCf.Text = ' Cloudflare Access (optional): Team-Name z. B. firma, AUD aus Access -> Applications '

$grpMail = New-Object System.Windows.Forms.GroupBox
$grpMail.Text = ' E-Mail-Versand (optional) '
$grpMail.Location = New-Object System.Drawing.Point(480, 152)
$grpMail.Size = New-Object System.Drawing.Size(($pw - 480), 236)
$script:PnlInput.Controls.Add($grpMail)
$script:ChkMail       = New-Ctl System.Windows.Forms.CheckBox $grpMail 128 18 300 22 'Mails wirklich senden (mail.enabled)'
$script:TxtMailHost   = New-Field $grpMail 12 44 'SMTP-Server:' 260 110
$script:TxtMailPort   = New-Field $grpMail 12 74 'Port:' 60 110
$script:CmbMailEnc    = New-Ctl System.Windows.Forms.ComboBox $grpMail 264 74 70 24
$script:CmbMailEnc.DropDownStyle = 'DropDownList'
foreach ($e in @('tls', 'ssl', 'none')) { [void]$script:CmbMailEnc.Items.Add($e) }
$script:TxtMailUser   = New-Field $grpMail 12 104 'Benutzer:' 260 110
$script:TxtMailPass   = New-Field $grpMail 12 134 'Passwort:' 260 110
$script:TxtMailPass.UseSystemPasswordChar = $true
$script:TxtMailFrom   = New-Field $grpMail 12 164 'Absender:' 260 110
$script:TxtMailName   = New-Field $grpMail 12 194 'Absendername:' 260 110

$script:TxtDerived = New-Object System.Windows.Forms.TextBox
$script:TxtDerived.Location  = New-Object System.Drawing.Point(480, 396)
$script:TxtDerived.Size      = New-Object System.Drawing.Size(($pw - 480), 90)
$script:TxtDerived.Multiline = $true
$script:TxtDerived.ReadOnly  = $true
$script:TxtDerived.BorderStyle = 'None'
$script:TxtDerived.BackColor = $script:ColBox
$script:TxtDerived.Font      = $fontMono
$script:PnlInput.Controls.Add($script:TxtDerived)
$script:LblInputErr = New-Label $script:PnlInput 0 492 $pw 90 '' $script:ColErr

$script:InputInit = $false
$script:DataDirAuto = $true
$script:PortAuto = $true
$script:InputPortSuggestion = 0

# Eingabeseite fuer den gewaehlten Katalog-Dienst vorbelegen
function Initialize-InputPage {
    $s = $script:NewService
    $script:InputInit = $true
    try {
        $script:LblInputHead.Text = "Angaben: $($s.Name) neu installieren"
        $script:InputSites = if (Test-Path -LiteralPath $script:AppCmd) { @(Get-IisSites) } else { @() }
        $script:InputExcluded = @(Get-ExcludedPortRanges)
        $script:InputFirst = Test-FirstOrdnerFree -ServiceKey $s.Key -ProgRoot $script:Settings.ProgRoot -Sites $script:InputSites
        $script:InputTenants = Get-KnownTenants -Path (Join-Path $script:Settings.ProgRoot 'services.json')
        $script:CmbTenant.Items.Clear()
        [void]$script:CmbTenant.Items.Add('(neuer Mandant)')
        $script:TenantKeys = @('')
        foreach ($t in @($script:InputTenants.Values | Sort-Object Key)) {
            $da = @($script:Instances | Where-Object { $_.ServiceKey -ceq $s.Key -and $_.Key -ceq $t.Key }).Count -gt 0
            [void]$script:CmbTenant.Items.Add(("{0} - {1} (in {2}){3}" -f $t.Key, $t.Name, ($t.Services -join ', '), $(if ($da) { ' - schon installiert' } else { '' })))
            $script:TenantKeys += $t.Key
        }
        $script:CmbTenant.SelectedIndex = 0
        $script:TxtKey.ReadOnly = $false
        $script:TxtKey.Text = $(if (@($script:Instances | Where-Object { $_.ServiceKey -ceq $s.Key }).Count -eq 0 -and $script:InputTenants.Count -eq 0) { 'standard' } else { '' })
        $script:TxtTenantName.Text = ''
        $script:TxtUrl.Text = ''
        $script:InputPortSuggestion = Get-NextFreePort -Start $script:Settings.PortStart -Sites $script:InputSites -Excluded $script:InputExcluded
        $script:TxtPort.Text = $(if ($script:InputPortSuggestion -gt 0) { [string]$script:InputPortSuggestion } else { '' })
        $script:PortAuto = $true
        $script:TxtUpload.Text = [string]$s.UploadsMaxMb
        $script:TxtAdminLogin.Text = 'admin'
        $script:TxtAdminName.Text = 'Administrator'
        $script:TxtAdminMailN.Text = ''
        $script:PathOverride = $null
        $script:DataDirAuto = $true
        $script:ChkFirewall.Checked = $false
        foreach ($c in @($script:TxtCfTeam, $script:TxtCfAud, $script:TxtMailHost, $script:TxtMailUser, $script:TxtMailPass, $script:TxtMailFrom, $script:TxtMailName)) { $c.Text = '' }
        $script:ChkCfGuard.Checked = $false
        $script:ChkMail.Checked = $false
        $script:TxtMailPort.Text = '587'
        $script:CmbMailEnc.SelectedItem = 'tls'
        $script:LblInputErr.Text = ''
    } finally {
        $script:InputInit = $false
    }
    Update-InputDerived
}

# Abgeleitete Namen, Datenordner-Vorschlag, Port-Zustand, Firewall-Vorschau
function Update-InputDerived {
    if ($script:InputInit -or -not $script:NewService) { return }
    $s = $script:NewService
    $key = $script:TxtKey.Text.Trim()
    $ordner = ''
    $o = $null
    # Eine Meldung von "Weiter" gilt nur fuer die Eingaben von damals
    $script:LblInputErr.Text = ''
    if (Test-ServiceKey $key) {
        $o = Resolve-Ordner -ServiceKey $s.Key -InstKey $key -Instances $script:Instances -FirstFree $script:InputFirst.Free -FirstReason $script:InputFirst.Reason
        $ordner = $o.Name
        $db = Get-DefaultDbNames -Ordner $ordner
        $script:TxtDerived.Text = ("Ordner/Site/Pool: {0}`r`n                  ({1})`r`nProgramm : {2}`r`nDatenbank: {3} / Rolle {4}`r`nAufgabe  : \AK\{0} Aufgabenplanung" -f `
            $ordner, $o.Reason, (Join-Path $script:Settings.ProgRoot $ordner), $db.Name, $db.User)
        if ($o.Existing) { $script:TxtDerived.Text = "Schon installiert als $($o.Name) - oben unter 'Auf diesem Server installiert' wählen." }
    } else {
        $script:TxtDerived.Text = 'Mandanten-Schlüssel eingeben (a-z, 0-9, _ und -).'
    }
    if ($script:DataDirAuto) {
        $script:InputInit = $true
        $script:TxtDataDir.Text = $(if ($ordner) { [System.IO.Path]::Combine((Get-DefaultDataRoot), $ordner) } else { '' })
        $script:InputInit = $false
    }
    # Gibt es die Website schon (Abbruch eines frueheren Laufs), gilt ihr Port -
    # SNAIL aendert keine Bindings. Sonst der Vorschlag, solange nicht von Hand geaendert.
    if ($script:PortAuto -and -not ($o -and $o.Existing)) {
        $own = @($script:InputSites | Where-Object { $ordner -and $_.Name -ieq $ordner }) | Select-Object -First 1
        $want = if ($own -and (Get-PortFromBindings $own.Bindings) -gt 0) { Get-PortFromBindings $own.Bindings } else { $script:InputPortSuggestion }
        if ($want -gt 0 -and $script:TxtPort.Text -ne [string]$want) {
            $script:InputInit = $true
            $script:TxtPort.Text = [string]$want
            $script:InputInit = $false
        }
    }
    $script:LblPathsInfo.Text = if ($script:PathOverride) { 'Data/Cache/Logs/Temp einzeln angepasst ("Details")' } else { 'darin Data, Cache, Logs, Temp' }
    $p = 0
    if ([int]::TryParse($script:TxtPort.Text.Trim(), [ref]$p)) {
        $why = Test-PortFree -Port $p -Sites $script:InputSites -Excluded $script:InputExcluded -OwnSite $ordner
        $script:LblPortState.Text = if ($why) { $why } else { 'frei' }
        $script:LblPortState.ForeColor = if ($why) { $script:ColErr } else { $script:ColOk }
        $script:Tip.SetToolTip($script:LblPortState, $script:LblPortState.Text)
    } else {
        $script:LblPortState.Text = 'Zahl 1-65535'
        $script:LblPortState.ForeColor = $script:ColErr
    }
    $script:LblFwPreview.Text = if ($script:ChkFirewall.Checked -and $ordner -and $p -gt 0) { Get-FirewallPreview -Ordner $ordner -Port $p }
        else { "Ohne Häkchen: keine Firewallregel - der Port ist nur auf diesem Server`r`nerreichbar (reicht, falls ein Cloudflare Tunnel auf localhost zeigt)." }
}

function Get-InputValues {
    return @{
        Key = $script:TxtKey.Text; Name = $script:TxtTenantName.Text; Url = $script:TxtUrl.Text; Port = $script:TxtPort.Text
        UploadsMaxMb = $script:TxtUpload.Text; AdminLogin = $script:TxtAdminLogin.Text; AdminName = $script:TxtAdminName.Text
        AdminEmail = $script:TxtAdminMailN.Text; DataDir = $script:TxtDataDir.Text; Paths = $script:PathOverride
        Firewall = $script:ChkFirewall.Checked; CfTeam = $script:TxtCfTeam.Text; CfAud = $script:TxtCfAud.Text; CfGuard = $script:ChkCfGuard.Checked
        MailEnabled = $script:ChkMail.Checked; MailHost = $script:TxtMailHost.Text; MailPort = $script:TxtMailPort.Text
        MailEnc = [string]$script:CmbMailEnc.SelectedItem; MailUser = $script:TxtMailUser.Text; MailPass = $script:TxtMailPass.Text
        MailFrom = $script:TxtMailFrom.Text; MailFromName = $script:TxtMailName.Text
    }
}

# Weiter von "Angaben": Eingaben pruefen, dann Seite "Pruefen"
function Confirm-InputPage {
    $r = New-InstanceInput -Service $script:NewService -Values (Get-InputValues) -Instances $script:Instances `
        -FirstFree $script:InputFirst.Free -FirstReason $script:InputFirst.Reason
    if ($r.Errors.Count -gt 0) {
        $script:LblInputErr.Text = ($r.Errors -join "`r`n")
        return
    }
    $script:LblInputErr.Text = ($r.Hints -join "`r`n")
    $script:Target = $r.Inst
    Initialize-CheckInputs
    Show-Page 'check'
}

# Dialog "Details": Data, Cache, Logs, Temp einzeln
function Show-PathDetails {
    $base = $script:TxtDataDir.Text.Trim()
    $cur = if ($script:PathOverride) { $script:PathOverride } else { Get-DefaultPaths -DataDir $base }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Datenpfade einzeln'
    $dlg.ClientSize = New-Object System.Drawing.Size(620, 220)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.Font = $fontUi
    New-Label $dlg 12 10 596 34 'Pfade absolut, nicht im Programmordner; Temp auf demselben Laufwerk wie Data. Data gehört ins Backup, Cache darf jederzeit gelöscht werden.' $script:ColGray | Out-Null
    $boxes = @{}
    $y = 50
    foreach ($n in @('Data', 'Cache', 'Logs', 'Temp')) {
        $boxes[$n] = New-Field $dlg 12 $y ("paths." + $n.ToLowerInvariant() + ':') 470 100
        $boxes[$n].Text = [string]$cur.$n
        $y += 30
    }
    $ok = New-Ctl System.Windows.Forms.Button $dlg 340 180 80 28 'OK'
    $reset = New-Ctl System.Windows.Forms.Button $dlg 426 180 100 28 'Zurücksetzen'
    $cancel = New-Ctl System.Windows.Forms.Button $dlg 532 180 80 28 'Abbrechen'
    $ok.DialogResult = 'OK'; $cancel.DialogResult = 'Cancel'; $reset.DialogResult = 'Retry'
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $res = $dlg.ShowDialog($script:Form)
    if ($res -eq 'OK') {
        $p = [pscustomobject]@{ Data = $boxes['Data'].Text.Trim(); Cache = $boxes['Cache'].Text.Trim(); Logs = $boxes['Logs'].Text.Trim(); Temp = $boxes['Temp'].Text.Trim() }
        $std = Get-DefaultPaths -DataDir $base
        $diff = @('Data', 'Cache', 'Logs', 'Temp' | Where-Object { $p.$_ -ine $std.$_ }).Count -gt 0
        $script:PathOverride = if ($diff) { $p } else { $null }
    } elseif ($res -eq 'Retry') {
        $script:PathOverride = $null
    }
    $dlg.Dispose()
    Update-InputDerived
}

# ==============================================================================
# 19) Seite 3: Prüfen
# ==============================================================================

$script:PnlCheck = New-Page
$script:LblCheckHead = New-Label $script:PnlCheck 0 0 $pw 30 'Prüfen' $script:ColDark $fontHead
$script:LvCheck = New-ResultList $script:PnlCheck 36 206 140

$grpCode = New-Object System.Windows.Forms.GroupBox
$grpCode.Text     = ' Programmcode '
$grpCode.Location = New-Object System.Drawing.Point(0, 250)
$grpCode.Size     = New-Object System.Drawing.Size($pw, 108)
$grpCode.Anchor   = 'Top,Left,Right'
$script:PnlCheck.Controls.Add($grpCode)
$script:RbZip      = New-Ctl System.Windows.Forms.RadioButton $grpCode 12 22 110 22 'ZIP-Datei:'
$script:TxtZip     = New-Ctl System.Windows.Forms.TextBox $grpCode 126 22 560 24
$script:BtnZip     = New-Ctl System.Windows.Forms.Button $grpCode 692 21 40 25 '...'
$script:RbExisting = New-Ctl System.Windows.Forms.RadioButton $grpCode 12 50 674 22 'Vorhandenen Programmordner nutzen'
$script:BtnRecheck = New-Ctl System.Windows.Forms.Button $grpCode ($pw - 170) 20 156 30 'Erneut prüfen'
$script:BtnRecheck.Anchor = 'Top,Right'
$script:BtnCfAdd = New-Ctl System.Windows.Forms.Button $grpCode ($pw - 170) 50 156 26 'Cloudflare nachtragen ...'
$script:BtnCfAdd.Anchor = 'Top,Right'
$script:BtnCfAdd.Visible = $false
# 7.15: Virenscanner-Ausnahmen (Standard an) und Dialog fuer vorhandene Installationen
$script:ChkAvExcl = New-Ctl System.Windows.Forms.CheckBox $grpCode 12 78 674 22 'Virenscanner-Ausnahmen setzen (Programm, Cache, Temp - nicht Data)'
$script:ChkAvExcl.Checked = $true
$script:BtnPerf = New-Ctl System.Windows.Forms.Button $grpCode ($pw - 170) 78 156 26 'Leistung pruefen ...'
$script:BtnPerf.Anchor = 'Top,Right'
$script:BtnPerf.Visible = $false

$script:GrpBackup = New-Object System.Windows.Forms.GroupBox
$script:GrpBackup.Text     = ' Sicherung vor dem Aktualisieren '
$script:GrpBackup.Location = New-Object System.Drawing.Point(0, 364)
$script:GrpBackup.Size     = New-Object System.Drawing.Size($pw, 72)
$script:GrpBackup.Anchor   = 'Top,Left,Right'
$script:PnlCheck.Controls.Add($script:GrpBackup)
$script:ChkSkipBackup = New-Ctl System.Windows.Forms.CheckBox $script:GrpBackup 12 20 ($pw - 30) 22 'Sicherung überspringen (pg_dump und config.php)'
$script:ChkBackupOk   = New-Ctl System.Windows.Forms.CheckBox $script:GrpBackup 30 44 ($pw - 50) 22 'Ich habe eine andere funktionierende Sicherung (z. B. Veeam/VM-Sicherung).'

# gleicher Platz wie die Sicherung: die gibt es nur beim Aktualisieren, das
# Uebernehmen einer vorhandenen Datenbank nur bei einer Neuinstallation
$script:GrpAdopt = New-Object System.Windows.Forms.GroupBox
$script:GrpAdopt.Text     = ' Vorhandene Datenbank '
$script:GrpAdopt.Location = New-Object System.Drawing.Point(0, 364)
$script:GrpAdopt.Size     = New-Object System.Drawing.Size($pw, 72)
$script:GrpAdopt.Anchor   = 'Top,Left,Right'
$script:GrpAdopt.Visible  = $false
$script:PnlCheck.Controls.Add($script:GrpAdopt)
$script:ChkAdoptDb = New-Ctl System.Windows.Forms.CheckBox $script:GrpAdopt 12 20 ($pw - 30) 22 'Vorhandene Datenbank übernehmen (alte Daten bleiben erhalten)'
New-Label $script:GrpAdopt 30 46 ($pw - 50) 18 'Ohne Häkchen keine Installation. Sonst Datenbank und Rolle in PostgreSQL entfernen oder einen anderen Mandanten-Schlüssel wählen.' $script:ColGray | Out-Null

$grpDb = New-Object System.Windows.Forms.GroupBox
$grpDb.Text     = ' PostgreSQL (Superuser) '
$grpDb.Location = New-Object System.Drawing.Point(0, 442)
$grpDb.Size     = New-Object System.Drawing.Size($pw, 78)
$grpDb.Anchor   = 'Top,Left,Right'
$script:PnlCheck.Controls.Add($grpDb)
New-Label $grpDb 12 27 140 20 'Passwort postgres:' | Out-Null
$script:TxtPgPw    = New-Ctl System.Windows.Forms.TextBox $grpDb 156 24 280 24
$script:TxtPgPw.UseSystemPasswordChar = $true
$script:ChkShowPw  = New-Ctl System.Windows.Forms.CheckBox $grpDb 446 25 90 22 'anzeigen'
$script:BtnTestDb  = New-Ctl System.Windows.Forms.Button $grpDb 540 22 170 28 'Verbindung testen'
$script:LblPwSource = New-Label $grpDb 156 52 ($pw - 170) 18 '' $script:ColGray

$script:LblCheckHint = New-Label $script:PnlCheck 0 ($ph - 62) $pw 60 '' $script:ColGray
$script:LblCheckHint.Anchor = 'Left,Right,Bottom'

# Eingaben auf der Seite "Pruefen" fuer die gewaehlte Installation vorbelegen
function Initialize-CheckInputs {
    $t = $script:Target
    $zip = [string]$t.Service.Zip
    $hasZip = ($zip -and (Test-Path -LiteralPath $zip))
    $script:TxtZip.Text = $zip
    # Neu: ZIP, falls vorhanden - ausser der Programmordner ist schon befuellt.
    # Vorhanden: ohne ZIP = Wiederholen, ZIP = Aktualisieren
    $filled = ($t.Kind -eq 'new' -and (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $script:Settings.ProgRoot $t.Ordner) 'bin') 'console')))
    $script:RbZip.Checked = ($t.Kind -eq 'new' -and [bool]$hasZip -and -not $filled)
    $script:RbExisting.Checked = -not $script:RbZip.Checked
    $script:ChkSkipBackup.Checked = $false
    $script:ChkAvExcl.Checked = $true
    $script:ChkBackupOk.Checked = $false
    $script:ChkBackupOk.Enabled = $false
    $script:ChkAdoptDb.Checked = $false
    if ([string]::IsNullOrEmpty($script:TxtPgPw.Text)) {
        $saved = Get-SavedSuperuserPassword
        if ($saved) {
            $script:TxtPgPw.Text = $saved
            $script:LblPwSource.Text = "Automatisch gelesen aus: $script:WippPgCred"
        } else {
            $script:LblPwSource.Text = 'Keine WIPP-Zugangsdaten gefunden - Passwort eingeben und "Verbindung testen".'
        }
    }
}

# Dialog "Cloudflare nachtragen" (7.13.2): nur leere Werte fuellen, danach neu pruefen
function Show-CloudflareDialog {
    $plan = $script:Plan
    if (-not $plan) { return }
    $cfg = Read-InstalledConfig -ProgDir $plan.ProgDir -PhpExe $plan.PhpExe
    $d = New-Object System.Windows.Forms.Form
    $d.Text = 'Cloudflare Access nachtragen'; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.StartPosition = 'CenterParent'; $d.ClientSize = New-Object System.Drawing.Size(640, 300); $d.Font = $script:Form.Font
    New-Label $d 16 12 608 54 ("Nur leere Werte werden in die config.php eingetragen; ein gesetzter Wert bleibt (aendern nur von Hand). Vorher legt SNAIL eine Sicherung an. Der Verbindungs-Waechter bleibt wie er ist ('auto' = an, sobald beide Werte gesetzt sind).") $script:ColGray | Out-Null
    $tTeam = New-Field $d 16 74 'Team-Name:' 300 120
    New-Label $d 142 100 480 36 $script:CfTeamHelp $script:ColGray | Out-Null
    $tAud = New-Field $d 16 142 'AUD-Tag:' 470 120
    New-Label $d 142 168 480 36 $script:CfAudHelp $script:ColGray | Out-Null
    if ($cfg -and $cfg.cloudflare) {
        $tTeam.Text = [string]$cfg.cloudflare.team_domain; $tAud.Text = [string]$cfg.cloudflare.aud
        if ($tTeam.Text) { $tTeam.ReadOnly = $true }
        if ($tAud.Text) { $tAud.ReadOnly = $true }
    }
    $lErr = New-Label $d 16 210 608 36 '' $script:ColErr
    $bOk = New-Ctl System.Windows.Forms.Button $d 404 254 110 30 'Eintragen'
    $bNo = New-Ctl System.Windows.Forms.Button $d 520 254 104 30 'Abbrechen'
    $bNo.DialogResult = 'Cancel'; $d.CancelButton = $bNo
    $bOk.Add_Click({
        $team = ConvertTo-CfTeamName $tTeam.Text; $aud = $tAud.Text.Trim()
        $err = @(Test-CloudflareInput -Team $team -Aud $aud)
        if ($err.Count -gt 0) { $lErr.Text = $err -join ' '; return }
        $r = Set-InstalledCloudflare -Plan $plan -Team $team -Aud $aud
        if ($r.Ok) { Show-Info $r.Text 'Cloudflare Access' } else { Show-Warn $r.Text 'Cloudflare Access' }
        $d.DialogResult = 'OK'; $d.Close()
    })
    [void]$d.ShowDialog($script:Form)
    $d.Dispose()
    if ($d.DialogResult -eq 'OK') { Invoke-CheckPage }
}

# Dialog "Leistung pruefen" (7.15): Virenscanner-Ausnahmen setzen, verwaiste
# Ausnahmen entfernen, db.host auf 127.0.0.1 umstellen (nur nach Bestaetigung)
function Show-PerfDialog {
    $plan = $script:Plan
    if (-not $plan) { return }
    Set-Busy $true
    try {
        $list = Get-AvList -ProgDir $plan.ProgDir
        $st = Get-AvStatus -List $list
        $av = Invoke-AvExclusions -List $list -ProgDir $plan.ProgDir -Paths $plan.Paths -CheckOnly -Status $st
        $orphans = @()
        if ($st.CanSet -and $null -ne $st.Exclusions) { $orphans = @(Get-AvOrphans -Exclusions $st.Exclusions -Roots (Get-AvOrphanRoots) -Keep (Get-WippAvPaths)) }
        $cfg = Read-InstalledConfig -ProgDir $plan.ProgDir -PhpExe $plan.PhpExe
    } finally { Set-Busy $false }
    $dbHost = if ($cfg -and $cfg.db) { [string]$cfg.db.host } else { '' }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('VIRENSCANNER (Liste: ' + $list.Source + ')')
    $lines.Add('  ' + $st.Text)
    foreach ($r in $av.Rows) { $lines.Add(('  [{0}] {1}' -f $r.Level.ToUpperInvariant(), $r.Text)) }
    if ($orphans.Count -gt 0) {
        $lines.Add('  Verwaiste Defender-Ausnahmen (Ordner gibt es nicht mehr):')
        foreach ($o in $orphans) { $lines.Add('    ' + $o) }
    }
    $lines.Add('')
    $lines.Add('DATENBANK-ADRESSE')
    $lines.Add('  db.host = ' + $(if ($dbHost) { $dbHost } else { '(nicht lesbar)' }) + $(if ($dbHost -ieq 'localhost') { ' - 127.0.0.1 empfohlen (Windows versucht bei localhost zuerst IPv6)' } else { '' }))

    $d = New-Object System.Windows.Forms.Form
    $d.Text = 'Leistung pruefen - ' + $plan.Ordner; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.StartPosition = 'CenterParent'; $d.ClientSize = New-Object System.Drawing.Size(760, 440); $d.Font = $script:Form.Font
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = 'Vertical'; $tb.WordWrap = $true
    $tb.Location = New-Object System.Drawing.Point(16, 12); $tb.Size = New-Object System.Drawing.Size(728, 270)
    $tb.Text = $lines -join "`r`n"
    $d.Controls.Add($tb)
    $missing = @($av.Missing)
    $bSet = New-Ctl System.Windows.Forms.Button $d 16 292 230 30 'Ausnahmen setzen'
    $bSet.Enabled = ($st.CanSet -and ($missing.Count -gt 0 -or $null -eq $st.Exclusions))
    $bOrph = New-Ctl System.Windows.Forms.Button $d 254 292 230 30 ('Verwaiste entfernen (' + $orphans.Count + ')')
    $bOrph.Enabled = ($orphans.Count -gt 0)
    $chkHost = New-Ctl System.Windows.Forms.CheckBox $d 16 336 560 22 'db.host in der config.php auf 127.0.0.1 umstellen (vorher Sicherung)'
    $chkHost.Enabled = ($dbHost -ieq 'localhost')
    $bHost = New-Ctl System.Windows.Forms.Button $d 584 332 160 30 'Uebernehmen'
    $bHost.Enabled = $false
    $chkHost.Add_CheckedChanged({ $bHost.Enabled = $chkHost.Checked })
    $bNo = New-Ctl System.Windows.Forms.Button $d 640 396 104 30 'Schliessen'
    $bNo.DialogResult = 'Cancel'; $d.CancelButton = $bNo
    $bSet.Add_Click({
        $r = Invoke-AvExclusions -List $list -ProgDir $plan.ProgDir -Paths $plan.Paths
        $txt = (@($r.Rows | ForEach-Object { $_.Text }) -join "`r`n`r`n")
        if ($r.Level -eq 'Warn') { Show-Warn $txt 'Virenscanner' } else { Show-Info $txt 'Virenscanner' }
        $d.DialogResult = 'OK'; $d.Close()
    })
    $bOrph.Add_Click({
        if (-not (Show-Confirm ("Diese Defender-Ausnahmen entfernen?`r`n`r`n" + ($orphans -join "`r`n")) 'Verwaiste Ausnahmen')) { return }
        Show-Info (Remove-AvOrphans -Paths $orphans) 'Virenscanner'
        $d.DialogResult = 'OK'; $d.Close()
    })
    $bHost.Add_Click({
        if (-not (Show-Confirm "db.host in der config.php von localhost auf 127.0.0.1 umstellen? Vorher legt SNAIL eine Sicherung an; die Aenderung gilt ab der naechsten Anfrage." 'Datenbank-Adresse')) { return }
        $r = Set-InstalledDbHost -Plan $plan -Port ([int]$plan.Pg.Port)
        if ($r.Ok) { Show-Info $r.Text 'Datenbank-Adresse' } else { Show-Warn $r.Text 'Datenbank-Adresse' }
        $d.DialogResult = 'OK'; $d.Close()
    })
    [void]$d.ShowDialog($script:Form)
    $d.Dispose()
    if ($d.DialogResult -eq 'OK') { Invoke-CheckPage }
}

# Vorhandene Installation vor dem Pruefen frisch lesen (info, Binding, services.json) -
# eine seit "Neu einlesen" geaenderte app.url o. Ae. gilt sonst erst nach dem naechsten Einlesen
function Update-InstalledTarget {
    $t = $script:Target
    if (-not $t -or $t.Kind -ne 'installed') { return }
    try {
        $sites = if (Test-Path -LiteralPath $script:AppCmd) { @(Get-IisSites) } else { @() }
        $x = @(Get-InstalledInstances -ProgRoot $script:Settings.ProgRoot -PhpExe (Find-PhpExe) -Catalog $script:Services `
            -Sites $sites -ServicesJson (Join-Path $script:Settings.ProgRoot 'services.json') -CredDir $script:CredDir -Only $t.Ordner) | Select-Object -First 1
        if (-not $x -or $x.Error) { return }
        if ($x.Url -ne $t.Url) { Write-Log ("app.url von {0} frisch gelesen: '{1}' (vorher '{2}')." -f $x.Ordner, $x.Url, $t.Url) }
        $script:Instances = @($script:Instances | ForEach-Object { if ($_.Ordner -eq $x.Ordner) { $x } else { $_ } })
        $script:Target = ConvertTo-InstallTarget -Instance $x
    } catch {
        Write-Log ("Installation {0} nicht frisch gelesen: {1}" -f $t.Ordner, $_.Exception.Message) 'Warn'
    }
}

# Beschriftung des Ausfuehren-Knopfs je Modus
function Get-RunVerb {
    param([string]$Mode)
    switch ($Mode) { 'update' { return 'Aktualisieren' } 'repeat' { return 'Wiederholen' } default { return 'Installieren' } }
}

function Invoke-CheckPage {
    Update-InstalledTarget
    $t = $script:Target
    $script:LblCheckHead.Text = "Prüfen: $($t.Display)"
    $script:LvCheck.BeginUpdate()
    $script:LvCheck.Items.Clear()
    $script:LvCheck.EndUpdate()
    Set-Busy $true
    try {
        Set-Status 'Prüfe ...'
        $res = Test-Installation -Target $t -ZipPath $script:TxtZip.Text.Trim() -UseZip $script:RbZip.Checked -Password $script:TxtPgPw.Text
    } catch {
        $res = [pscustomobject]@{ Ok = $false; Plan = $null; Items = @([pscustomobject]@{ Level = 'Error'; Name = 'Prüfung'; Text = $_.Exception.Message }) }
        Write-Log $_.Exception.Message 'Error'
    } finally {
        Set-Busy $false
    }
    if ($script:CloseAfterAbort) { $script:Form.Close(); return }
    $script:LvCheck.BeginUpdate()
    foreach ($it in $res.Items) { Add-ResultRow $script:LvCheck $it.Level $it.Name $it.Text }
    $script:LvCheck.EndUpdate()
    $script:Plan = $res.Plan
    $script:CheckOk = $res.Ok
    $isUpdate = ($res.Plan -and $res.Plan.Mode -eq 'update')
    $script:GrpBackup.Visible = $isUpdate
    if ($isUpdate -and $res.Plan.BackupInfo) { $script:GrpBackup.Text = " Sicherung vor dem Aktualisieren - $($res.Plan.BackupInfo.Text) " }
    # das Haekchen gilt nur fuer genau dieses Pruefergebnis
    $adopt = [bool]($res.Plan -and $res.Plan.DbAdoptNeeded)
    $script:ChkAdoptDb.Checked = $false
    if ($adopt) { $script:ChkAdoptDb.Text = $res.Plan.DbAdoptText }
    $script:GrpAdopt.Visible = $adopt
    if ($res.Plan) { $script:RbExisting.Text = "Vorhandenen Programmordner nutzen: $($res.Plan.ProgDir)" + $(if ($t.Kind -eq 'installed') { ' (= Einrichtung wiederholen; ZIP = Aktualisieren)' } else { '' }) }
    $script:BtnCfAdd.Visible = [bool]($res.Plan -and $t.Kind -eq 'installed' -and $res.Plan.PhpExe)
    $script:BtnPerf.Visible = $script:BtnCfAdd.Visible
    $verb = Get-RunVerb -Mode $(if ($res.Plan) { $res.Plan.Mode } else { '' })
    $script:LblCheckHint.Text = if ($res.Ok -and $adopt) {
        'Datenbank bzw. Rolle gibt es schon (gelb markiert). "Installieren" erst nach dem Häkchen "übernehmen" - die alten Daten bleiben dann erhalten.'
    } elseif ($res.Ok) {
        "Bereit. ""$verb"" führt die Schritte der Reihe nach aus; jeder Schritt ist wiederholbar. Eingaben geändert? Dann ""Erneut prüfen""."
    } else {
        'Rot markierte Punkte verhindern die Installation. Ursache beheben (Angaben mit "Zurück", Katalog mit "Neu einlesen") und "Erneut prüfen".'
    }
    Set-Status $(if ($res.Ok) { 'Prüfung ohne Fehler.' } else { 'Prüfung mit Fehlern.' })
    Update-NextState
}

# Geaenderte Eingaben machen das Pruefergebnis ungueltig
function Set-CheckDirty {
    if ($script:CurrentPage -ne 'check' -or $script:Busy) { return }
    if ($script:CheckOk) {
        $script:CheckOk = $false
        $script:LblCheckHint.Text = 'Eingaben geändert - bitte "Erneut prüfen".'
        Update-NextState
    }
}

# ==============================================================================
# 20) Seite 4: Installation
# ==============================================================================

$script:PnlInstall = New-Page
$script:LblInstHead = New-Label $script:PnlInstall 0 0 $pw 30 'Installation' $script:ColDark $fontHead

$script:LvSteps = New-Object System.Windows.Forms.ListView
$script:LvSteps.Location      = New-Object System.Drawing.Point(0, 40)
$script:LvSteps.Size          = New-Object System.Drawing.Size(350, ($ph - 40 - 76))
$script:LvSteps.View          = 'Details'
$script:LvSteps.HeaderStyle   = 'None'
$script:LvSteps.Font          = $fontSym
$script:LvSteps.FullRowSelect = $true
[void]$script:LvSteps.Columns.Add(' ', 28)
[void]$script:LvSteps.Columns.Add('Schritt', 316)
$script:PnlInstall.Controls.Add($script:LvSteps)

$script:LogBox = New-Object System.Windows.Forms.RichTextBox
$script:LogBox.Location   = New-Object System.Drawing.Point(362, 40)
$script:LogBox.Size       = New-Object System.Drawing.Size(($pw - 362), ($ph - 40 - 76))
$script:LogBox.Anchor     = 'Top,Left,Right,Bottom'
$script:LogBox.ReadOnly   = $true
$script:LogBox.BackColor  = [System.Drawing.Color]::FromArgb(24, 30, 38)
$script:LogBox.ForeColor  = [System.Drawing.Color]::FromArgb(210, 210, 210)
$script:LogBox.Font       = $fontMono
$script:LogBox.BorderStyle = 'None'
$script:LogBox.WordWrap   = $false
$script:LogBox.ScrollBars = 'Both'
$script:PnlInstall.Controls.Add($script:LogBox)

$script:LblInstallError = New-Label $script:PnlInstall 0 ($ph - 68) $pw 60 '' $script:ColErr $fontBold
$script:LblInstallError.Anchor = 'Left,Right,Bottom'

function Initialize-InstallPage {
    $script:LblInstHead.Text = "{0}: {1}" -f $(switch ($script:Plan.Mode) { 'update' { 'Aktualisieren' } 'repeat' { 'Einrichtung wiederholen' } default { 'Neu installieren' } }), $script:Target.Display
    $script:LblInstallError.Text = ''
    $script:LvSteps.BeginUpdate()
    $script:LvSteps.SelectedItems.Clear()
    $script:LvSteps.Items.Clear()
    foreach ($s in (Get-StepPlan -Plan $script:Plan)) {
        $item = New-Object System.Windows.Forms.ListViewItem([string][char]0x25CB)
        [void]$item.SubItems.Add($s.Title)
        $item.ForeColor = [System.Drawing.Color]::Gray
        [void]$script:LvSteps.Items.Add($item)
    }
    $script:LvSteps.EndUpdate()
    $script:LvSteps.Refresh()
}

# ==============================================================================
# 21) Seite 5: Fertig
# ==============================================================================

$script:PnlFinish = New-Page
$script:LblFinHead = New-Label $script:PnlFinish 0 0 $pw 30 'Fertig' $script:ColDark $fontHead
$script:LblFinText = New-Label $script:PnlFinish 0 36 $pw 36 '' $script:ColGray
$script:LblFinText.Anchor = 'Top,Left,Right'
$script:LblAccHead = New-Label $script:PnlFinish 0 76 $pw 22 'Zugangsdaten und Ablage' $script:ColDark $fontBig
$script:TxtAcc = New-Object System.Windows.Forms.TextBox
$script:TxtAcc.Location  = New-Object System.Drawing.Point(0, 100)
$script:TxtAcc.Size      = New-Object System.Drawing.Size($pw, 80)
$script:TxtAcc.Anchor    = 'Top,Left,Right'
$script:TxtAcc.Multiline = $true
$script:TxtAcc.ReadOnly  = $true
$script:TxtAcc.BorderStyle = 'None'
$script:TxtAcc.BackColor = $script:ColBox
$script:TxtAcc.Font      = New-Object System.Drawing.Font('Consolas', 9.5)
$script:PnlFinish.Controls.Add($script:TxtAcc)
$script:PnlSecrets = New-Object System.Windows.Forms.Panel
$script:PnlSecrets.Location = New-Object System.Drawing.Point(0, 184)
$script:PnlSecrets.Size     = New-Object System.Drawing.Size($pw, 30)
$script:PnlSecrets.Anchor   = 'Top,Left,Right'
$script:PnlSecrets.Visible  = $false
$script:PnlFinish.Controls.Add($script:PnlSecrets)
$script:LblAccNote = New-Label $script:PnlFinish 0 184 $pw 34 '' $script:ColGray
$script:LblResHead = New-Label $script:PnlFinish 0 220 $pw 22 'Hinweise' $script:ColDark $fontBig
$script:LvRes = New-ResultList $script:PnlFinish 244 140 260
$script:LblNextSteps = New-Label $script:PnlFinish 0 392 $pw 22 'Nächste Schritte' $script:ColDark $fontBig

$script:FlowFinish = New-Object System.Windows.Forms.FlowLayoutPanel
$script:FlowFinish.Location      = New-Object System.Drawing.Point(0, 418)
$script:FlowFinish.Size          = New-Object System.Drawing.Size($pw, ($ph - 418))
$script:FlowFinish.Anchor        = 'Top,Left,Right'
$script:FlowFinish.FlowDirection = 'LeftToRight'
$script:FlowFinish.WrapContents  = $true
$script:FlowFinish.AutoScroll    = $true
$script:PnlFinish.Controls.Add($script:FlowFinish)
# Viele Zeilen (Geheimnisse, Hinweise) schieben die Knoepfe nach unten: die Seite scrollt dann
$script:PnlFinish.AutoScroll = $true

function Add-FinishButton {
    param([string]$Text, [scriptblock]$OnClick, [switch]$Accent)
    $b = New-Object System.Windows.Forms.Button
    $b.Size   = New-Object System.Drawing.Size(300, 32)
    $b.Text   = $Text
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 8)
    if ($Accent) {
        $b.BackColor = $script:ColAccent
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatStyle = 'Flat'
        $b.Font      = $fontBold
    }
    $b.Tag = $OnClick
    $b.Add_Click({ & $this.Tag })
    $script:FlowFinish.Controls.Add($b)
}

<#
 Inhalt des Kastens "Zugangsdaten und Ablage" auf "Fertig". Geheimnisse
 (Initialpasswort, DB-Passwort, app.key) stehen dort nur maskiert; ihre Werte
 kommen getrennt in Secrets und erscheinen darunter als Zeilen mit "Anzeigen"
 und "Kopieren" - so landen sie nicht in Bildschirmfotos. Die Zugangsdatei
 bleibt unveraendert.
#>
$script:SecretMask = '********'

# Hinweis auf "Fertig" nach einem Update, aus $script:ConfigAutoKeys erzeugt
function Get-ConfigAutoKeysNote {
    $k = @($script:ConfigAutoKeys)
    $list = if ($k.Count -gt 1) { (($k[0..($k.Count - 2)]) -join ', ') + ' und ' + $k[-1] } else { $k -join '' }
    return ('Neue Konfigurationsschluessel ergaenzt SNAIL nicht (Ausnahme: {0}, falls sie fehlen, dazu CONFIG_VERSION eine Stufe hoeher, wenn danach keiner fehlt) - die Anwendung laeuft mit Standardwerten weiter; Hinweise von check stehen unten ("config.php oeffnen").' -f $list)
}

<#
 Hinweis auf "Fertig": Ersteinrichtung im Programm (Vorlage ab v2.11, Route
 'GET /system/einrichtung', Recht settings.manage). Nur wenn die Route in
 config\routes.php des Programms steht - aeltere Staende: ''. Adresse aus der
 url des Programms (app.url = url in der services.json).
#>
function Get-SetupHint {
    param([string]$ProgDir, [string]$Url)
    if (-not $ProgDir -or -not $Url) { return '' }
    $routes = Join-Path (Join-Path $ProgDir 'config') 'routes.php'
    if (-not (Test-Path -LiteralPath $routes -PathType Leaf)) { return '' }
    if ([System.IO.File]::ReadAllText($routes) -notmatch "['""]GET\s+/system/einrichtung['""]") { return '' }
    $addr = $Url.TrimEnd('/') + '/system/einrichtung'
    return ("Naechster Schritt: Melden Sie sich als Administrator an und oeffnen Sie System -> Einstellungen -> Ersteinrichtung (Adresse: {0}) - dort richten Sie Firma, Logo, KI und Mail Schritt fuer Schritt ein." -f $addr)
}

# Login des Administrators, den SNAIL neu anlegt: im Modus dms immer das Notfallkonto
function Get-AdminLogin {
    param([string]$Role, [string]$Login)
    if ($Role -eq 'dms') { return 'notfall' }
    return $Login
}

function Get-FinishAccess {
    param([Parameter(Mandatory)]$Result)
    $r = $Result
    $plan = $r.Plan
    $mask = $script:SecretMask + '   (unten: Anzeigen / Kopieren)'
    $secrets = New-Object System.Collections.Generic.List[object]
    $lines = New-Object System.Collections.Generic.List[string]
    if ($r.Admin) {
        if ($r.Admin.Count -gt 0) { $lines.Add(("Anmeldung  : {0} Benutzerkonto(en) vorhanden - kein neuer Administrator" -f $r.Admin.Count)) }
        else {
            $lines.Add(("Anmeldung  : {0}" -f $r.Admin.Login))
            if ($r.Admin.Passwort) {
                $lines.Add(("Passwort   : {0}   (Initialpasswort - Wechsel beim ersten Login)" -f $mask))
                $secrets.Add([pscustomobject]@{ Label = 'Initialpasswort'; Value = [string]$r.Admin.Passwort })
            }
            else { $lines.Add("Passwort   : unverändert (Benutzer existierte bereits; Notfall: php bin\console user:password $($r.Admin.Login))") }
        }
    }
    $lines.Add(("Datenbank  : {0}   Rolle: {1}   ({2}:{3})" -f $r.Db.Name, $r.Db.User, $plan.Pg.Host, $plan.Pg.Port))
    if ($plan.Mode -ne 'update' -and $r.Db.Password) {
        # nur ein neu erzeugtes Passwort ist ein neues Geheimnis; eines aus der
        # vorhandenen config.php bleibt wie es ist (kein Anzeigen/Kopieren)
        if ($r.Db.Generated) {
            $lines.Add(("DB-Passwort: {0}   ({1})" -f $mask, $r.Db.Source))
            $secrets.Add([pscustomobject]@{ Label = 'DB-Passwort'; Value = [string]$r.Db.Password })
        } else {
            $lines.Add(("DB-Passwort: vorhanden, unveraendert ({0})" -f $r.Db.Source))
        }
    }
    $ak = $r.AppKey
    switch ($ak.Status) {
        'new'     { $lines.Add(("app.key    : {0}   (bei dieser Installation erzeugt - mit der config.php sichern, im Passwortmanager ablegen)" -f $mask)) }
        'added'   { $lines.Add(("app.key    : {0}   (in die vorhandene config.php nachgetragen - sichern, im Passwortmanager ablegen)" -f $mask)) }
        'present' { $lines.Add('app.key    : vorhanden, unverändert') }
        'invalid' { $lines.Add('app.key    : UNGÜLTIG in der config.php - nicht geändert, siehe Hinweise unten') }
        'failed'  { $lines.Add('app.key    : vorhanden, unverändert (weitere Schlüssel nicht ergänzt, siehe Hinweise unten)') }
        'manual'  {
            $lines.Add('app.key    : NICHT eingetragen - automatisch ging es nicht (siehe Hinweise unten). Vorschlag zum Selbsteintragen:')
            $lines.Add(("             {0}" -f $mask))
            $lines.Add("             Gilt erst, wenn er in der config.php unter 'app' => [ 'key' => '...' ] steht. NUR eintragen, wenn")
            $lines.Add('             app.key dort wirklich fehlt oder leer ist - einen vorhandenen Schlüssel nie ersetzen (Passwörter verloren).')
        }
    }
    $dt = $r.DmsToken
    if ($dt -and $dt.Status) {
        if ($dt.Generated -and $dt.Value) {
            $lines.Add(("Prog.-Token: {0}   ({1})" -f $mask, $(if ($dt.Status -eq 'manual') { 'NICHT eingetragen - von Hand als auth.program_token eintragen' } else { 'im DMS erzeugt, in config.php und Zugangsdatei' })))
            $secrets.Add([pscustomobject]@{ Label = 'Programm-Token'; Value = [string]$dt.Value })
        } else {
            $lines.Add($(if ($dt.PSObject.Properties['Warn'] -and $dt.Warn) { 'Prog.-Token: vorhanden, unveraendert (check lehnt es ab - siehe Hinweise unten)' } else { 'Prog.-Token: vorhanden, vom DMS angenommen (unveraendert)' }))
        }
        if ($dt.Backup) { $lines.Add(("Vorher     : {0}   (config.php vor dem neuen Programm-Token, enthaelt das DB-Passwort)" -f $dt.Backup)) }
    }
    if ($r.DmsAccess) {
        $da = $r.DmsAccess
        $lines.Add($(if ($da.Ok) { ("Zugriff DMS: Programmzugriff im DMS: {0} Admin(s)" -f (@($da.Given).Count + @($da.Existing).Count)) } else { 'Zugriff DMS: nicht vollstaendig gesetzt - siehe Hinweise unten' }))
    }
    if ($r.Setup -and $r.Setup.Ran) {
        $lines.Add(("Einrichtung: {0}" -f $r.Setup.Summary))
    }
    if ($r.DmsNeeds -and $r.DmsNeeds.Action -eq 'set' -and @($r.DmsNeeds.List).Count -gt 0) {
        $lines.Add(("DMS braucht: {0}   (im DMS freischalten)" -f (@($r.DmsNeeds.List | ForEach-Object { $_.faehigkeit }) -join ', ')))
    }
    if ($r.Av -and $r.Av.Summary) {
        $lines.Add(("Virenscanner: {0}" -f $r.Av.Summary))
    }
    if ($r.DmsAdmins) {
        $dd = $r.DmsAdmins
        $lines.Add($(if ($dd.Kind -eq 'notdms') { 'Admins DMS : nicht im Modus dms - nichts zu tun' } elseif ($dd.Ok) { ("Admins DMS : {0} uebernommen ({1} neu admin, {2} bestand)" -f (@($dd.Admin).Count + @($dd.Existing).Count), @($dd.Admin).Count, @($dd.Existing).Count) } else { 'Admins DMS : nicht (vollstaendig) uebernommen - siehe Hinweise unten' }))
    }
    if ($ak.Key -and @('new', 'added', 'manual') -contains $ak.Status) {
        $secrets.Add([pscustomobject]@{ Label = $(if ($ak.Status -eq 'manual') { 'app.key (Vorschlag)' } else { 'app.key' }); Value = [string]$ak.Key })
    }
    if ($ak.Backup) { $lines.Add(("Vorher     : {0}   (config.php vor der Änderung, enthält das DB-Passwort)" -f $ak.Backup)) }
    $lines.Add(("Ordner     : {0}   Daten: {1}" -f $plan.ProgDir, $(if ($plan.DataDir) { $plan.DataDir } else { $plan.Paths.Data })))
    if ($r.Backup) { $lines.Add(("Sicherung  : {0}" -f $r.Backup.Text)) }
    elseif ($r.BackupSkipped) { $lines.Add('Sicherung  : übersprungen (andere Sicherung bestätigt, im Protokoll vermerkt)') }
    return [pscustomobject]@{ Lines = $lines.ToArray(); Secrets = $secrets.ToArray() }
}

# Je Geheimnis eine Zeile: Name, maskiertes Feld, "Anzeigen"/"Verbergen",
# "Kopieren" (kopiert ohne anzuzeigen). Liefert die naechste freie Hoehe.
function Show-FinishSecrets {
    param($Secrets = @(), [int]$Top)
    $script:PnlSecrets.Controls.Clear()
    $script:PnlSecrets.Top = $Top
    $script:PnlSecrets.Visible = (@($Secrets).Count -gt 0)
    if (-not $script:PnlSecrets.Visible) { return $Top }
    $row = 0
    foreach ($sec in @($Secrets)) {
        $yy = $row * 30
        [void](New-Label $script:PnlSecrets 0 ($yy + 5) 150 20 $sec.Label $script:ColDark)
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Location = New-Object System.Drawing.Point(150, ($yy + 2))
        $tb.Size     = New-Object System.Drawing.Size(420, 24)
        $tb.ReadOnly = $true
        $tb.Font     = New-Object System.Drawing.Font('Consolas', 9.5)
        # Passwortfeld: zeigt Punkte, Strg+C kopiert nichts
        $tb.UseSystemPasswordChar = $true
        $tb.Text     = $sec.Value
        $script:PnlSecrets.Controls.Add($tb)
        $show = New-Object System.Windows.Forms.Button
        $show.Text     = 'Anzeigen'
        $show.Location = New-Object System.Drawing.Point(580, $yy)
        $show.Size     = New-Object System.Drawing.Size(90, 26)
        $show.Tag      = $tb
        $show.Add_Click({
            $t = $this.Tag
            $t.UseSystemPasswordChar = -not $t.UseSystemPasswordChar
            $this.Text = if ($t.UseSystemPasswordChar) { 'Anzeigen' } else { 'Verbergen' }
        })
        $script:PnlSecrets.Controls.Add($show)
        $copy = New-Object System.Windows.Forms.Button
        $copy.Text     = 'Kopieren'
        $copy.Location = New-Object System.Drawing.Point(676, $yy)
        $copy.Size     = New-Object System.Drawing.Size(90, 26)
        $copy.Tag      = [pscustomobject]@{ Value = $sec.Value; Label = $sec.Label }
        $copy.Add_Click({
            try {
                [System.Windows.Forms.Clipboard]::SetText([string]$this.Tag.Value)
                Set-Status ("{0} in die Zwischenablage kopiert." -f $this.Tag.Label)
            } catch { Show-Warn ("Kopieren fehlgeschlagen: {0}" -f $_.Exception.Message) }
        })
        $script:PnlSecrets.Controls.Add($copy)
        $row++
    }
    $script:PnlSecrets.Height = $row * 30
    return ($Top + $script:PnlSecrets.Height + 4)
}

function Initialize-FinishPage {
    $r = $script:Result
    $plan = $r.Plan
    $script:LblFinHead.Text = "Fertig: $($r.Display)"
    $warnCount = 0
    if ($r.Check) { $warnCount += @($r.Check.Items | Where-Object { $_.Status -eq 'WARNUNG' }).Count }
    $errRows = @($r.Rows | Where-Object { $_.Level -eq 'Error' }).Count
    $script:LblFinText.Text = ("{0} unter {1} (lokal {2}). Selbstprüfung bestanden{3}." -f `
        $(if ($plan.Mode -eq 'update') { 'Aktualisiert' } else { 'Die Anwendung läuft' }), $r.Url, $r.Local,
        $(if ($errRows -gt 0) { " - $errRows Schritt(e) mit Fehlern, siehe unten" } elseif ($warnCount -gt 0) { ' mit Hinweisen, siehe unten' } else { '' }))

    # --- Zugangsdaten (Geheimnisse maskiert, darunter Anzeigen/Kopieren) -------
    $acc = Get-FinishAccess -Result $r
    $lines = $acc.Lines
    $ak = $r.AppKey
    $script:TxtAcc.Text = ($lines -join "`r`n")
    $script:TxtAcc.Height = ($lines.Count * 17) + 8
    $y = $script:TxtAcc.Top + $script:TxtAcc.Height + 4
    $y = Show-FinishSecrets -Secrets $acc.Secrets -Top $y

    $notiz = New-Object System.Collections.Generic.List[string]
    if ($r.Success) {
        $setup = Get-SetupHint -ProgDir $plan.ProgDir -Url $(if ($r.Url) { [string]$r.Url } else { [string]$r.Local })
        if ($setup) { $notiz.Add($setup) }
    }
    if ($plan.Mode -ne 'update') { $notiz.Add($(if ($r.ConfigNew) { 'config.php wurde erzeugt.' } else { 'Die vorhandene config.php wurde übernommen.' })) }
    if ($plan.Mode -eq 'update') { $notiz.Add((Get-ConfigAutoKeysNote)) }
    if ($ak.Backup) { $notiz.Add('Die Kopie der vorherigen config.php ist nur für Administratoren lesbar; SNAIL löscht sie nicht automatisch.') }
    if ($r.CredFile) { $notiz.Add("Zugangsdaten liegen in $($r.CredFile) - nach dem Übertragen in den Passwortmanager löschen.") }
    if ($r.Backup) { $notiz.Add('SNAIL löscht Sicherungen nie automatisch.') }
    $txt = ($notiz -join ' ')
    $size = [System.Windows.Forms.TextRenderer]::MeasureText($txt, $script:LblAccNote.Font, (New-Object System.Drawing.Size($pw, 0)), [System.Windows.Forms.TextFormatFlags]::WordBreak)
    $script:LblAccNote.Top = $y
    $script:LblAccNote.Text = $txt
    $script:LblAccNote.Height = $size.Height + 4
    $y = $script:LblAccNote.Top + $script:LblAccNote.Height + 10

    # --- Hinweise: Schritte, check, windows-pruefung -------------------------
    $script:LvRes.BeginUpdate()
    $script:LvRes.Items.Clear()
    foreach ($row in $r.Rows) { Add-ResultRow $script:LvRes $row.Level $row.Name $row.Text }
    if ($r.Check) {
        foreach ($it in @($r.Check.Items | Where-Object { $_.Status -eq 'WARNUNG' -or $_.Status -eq 'FEHLER' })) {
            Add-ResultRow $script:LvRes $(if ($it.Status -eq 'FEHLER') { 'Error' } else { 'Warn' }) ('check: ' + $it.Label) $it.Hint
        }
    }
    if ($r.Verify -and $r.Verify.Ran) {
        Add-ResultRow $script:LvRes $(if ($r.Verify.Errors -gt 0) { 'Error' } elseif ($r.Verify.Warnings -gt 0) { 'Warn' } else { 'Ok' }) 'windows-pruefung.ps1' $r.Verify.Text
        foreach ($it in $r.Verify.Items) {
            Add-ResultRow $script:LvRes $(if ($it.Status -eq 'FEHLER') { 'Error' } else { 'Warn' }) ('  ' + $it.Label) $it.Hint
        }
    }
    $script:LvRes.EndUpdate()
    $script:LblResHead.Top = $y
    $script:LvRes.Top = $y + 24
    $script:LvRes.Height = [math]::Max(44, [math]::Min(180, ($script:LvRes.Items.Count * 21) + 8))
    $script:LblResHead.Visible = ($script:LvRes.Items.Count -gt 0)
    $script:LvRes.Visible = ($script:LvRes.Items.Count -gt 0)
    if ($script:LvRes.Visible) { $y = $script:LvRes.Top + $script:LvRes.Height + 10 }

    $script:LblNextSteps.Top = $y
    $script:FlowFinish.Top = $y + 26
    $script:FlowFinish.Controls.Clear()
    Add-FinishButton -Accent -Text "Anwendung öffnen: $($r.Url)" -OnClick { Open-InBrowser $script:Result.Url }
    if ($r.Url -ne $r.Local) { Add-FinishButton -Text "Lokal öffnen: $($r.Local)" -OnClick { Open-InBrowser $script:Result.Local } }
    Add-FinishButton -Text 'config.php öffnen' -OnClick { Open-InNotepad $script:Result.ConfigFile }
    if ($r.Verify -and $r.Verify.Report) { Add-FinishButton -Text 'Prüfbericht öffnen' -OnClick { Open-InNotepad $script:Result.Verify.Report } }
    if ($r.CredFile) { Add-FinishButton -Text 'Zugangsdaten-Datei öffnen' -OnClick { Open-InNotepad $script:Result.CredFile } }
    Add-FinishButton -Text 'Zur Auswahl' -OnClick {
        Show-Page 'select'
        Update-ProjectList
    }
    # Hoehe nach der Zahl der Knoepfe statt bis zum Seitenende - sonst schnitt
    # die Seite die letzte Reihe ("Zur Auswahl") ab, wenn oben viel stand
    $script:FlowFinish.Height = Get-FinishButtonsHeight -Count $script:FlowFinish.Controls.Count -Width $script:FlowFinish.ClientSize.Width
    $script:PnlFinish.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
}

# Hoehe der Knopfleiste auf "Fertig": Knoepfe 300 x 32 mit Rand 10 rechts / 8 unten
function Get-FinishButtonsHeight {
    param([int]$Count, [int]$Width)
    if ($Count -le 0) { return 0 }
    $perRow = [math]::Max(1, [math]::Floor(([math]::Max($Width, 1) + 10) / 310))
    $rows = [math]::Ceiling($Count / $perRow)
    return [int]($rows * 40 + 4)
}

# ==============================================================================
# 22) Seitensteuerung
# ==============================================================================

$script:Pages = @{ select = $script:PnlSelect; input = $script:PnlInput; check = $script:PnlCheck; install = $script:PnlInstall; finish = $script:PnlFinish }

function Update-StepHeader {
    param([string]$Page)
    $names = @('Auswahl', 'Angaben', 'Prüfen', 'Installation', 'Fertig')
    $order = @('select', 'input', 'check', 'install', 'finish')
    $parts = @()
    for ($i = 0; $i -lt $order.Count; $i++) {
        $n = '{0} {1}' -f ($i + 1), $names[$i]
        if ($order[$i] -eq $Page) { $n = "[ $n ]" }
        $parts += $n
    }
    $script:LblSteps.Text = $parts -join '   '
}

function Update-NextState {
    switch ($script:CurrentPage) {
        'select' {
            $script:BtnNext.Text    = 'Weiter >'
            $script:BtnNext.Enabled = [bool]$script:SelItem -and -not $script:Busy
            $script:BtnBack.Enabled = $false
        }
        'input' {
            $script:BtnNext.Text    = 'Weiter >'
            $script:BtnNext.Enabled = -not $script:Busy
            $script:BtnBack.Enabled = -not $script:Busy
        }
        'check' {
            $isUpdate = ($script:Plan -and $script:Plan.Mode -eq 'update')
            $backupOk = (-not $isUpdate) -or (-not $script:ChkSkipBackup.Checked) -or $script:ChkBackupOk.Checked
            $adoptOk = (-not ($script:Plan -and $script:Plan.DbAdoptNeeded)) -or $script:ChkAdoptDb.Checked
            $script:BtnNext.Text    = Get-RunVerb -Mode $(if ($script:Plan) { $script:Plan.Mode } else { '' })
            $script:BtnNext.Enabled = [bool]$script:CheckOk -and $backupOk -and $adoptOk -and -not $script:Busy
            $script:BtnBack.Enabled = -not $script:Busy
        }
        'install' {
            $script:BtnNext.Text    = 'Erneut versuchen'
            $script:BtnNext.Enabled = -not $script:Busy
            $script:BtnBack.Enabled = -not $script:Busy
        }
        'finish' {
            $script:BtnNext.Text    = 'Schliessen'
            $script:BtnNext.Enabled = $true
            $script:BtnBack.Enabled = $false
        }
    }
}

function Show-Page {
    param([string]$Page)
    $script:CurrentPage = $Page
    foreach ($k in $script:Pages.Keys) { $script:Pages[$k].Visible = ($k -eq $Page) }
    Update-StepHeader $Page
    switch ($Page) {
        'select'  { Set-Status 'Installation oder Katalog-Dienst auswählen und auf "Weiter" klicken.' }
        'input'   { Set-Status 'Angaben für die Neuinstallation eintragen.' }
        'check'   { Invoke-CheckPage }
        'install' { Set-Status 'Läuft ...' }
        'finish'  { Initialize-FinishPage; Set-Status 'Fertig.' }
    }
    Update-NextState
}

function Start-Install {
    $t = $script:Target
    $plan = $script:Plan
    if (-not $plan) { return }
    if ($script:CurrentPage -eq 'check') {
        $plan.SkipBackup = ($plan.Mode -eq 'update' -and $script:ChkSkipBackup.Checked)
        $plan.AvExcl = [bool]$script:ChkAvExcl.Checked
        if ($plan.SkipBackup -and -not $script:ChkBackupOk.Checked) { Show-Warn 'Sicherung überspringen nur mit Bestätigung einer anderen Sicherung.'; return }
        $plan.AdoptDb = ($plan.DbAdoptNeeded -and $script:ChkAdoptDb.Checked)
        if ($plan.DbAdoptNeeded -and -not $plan.AdoptDb) { Show-Warn 'Datenbank bzw. Rolle gibt es schon - installiert wird nur mit dem Häkchen "übernehmen".'; return }
        $was = switch ($plan.Mode) { 'update' { 'aktualisiert' } 'repeat' { 'erneut eingerichtet' } default { 'neu installiert' } }
        $sich = if ($plan.Mode -ne 'update') { '' } elseif ($plan.SkipBackup) { "`nSicherung: ÜBERSPRUNGEN (andere Sicherung bestätigt)" } else { "`nSicherung: $(Get-BackupRoot -Plan $plan)\<Zeit>" }
        if ($plan.AdoptDb) { $sich += "`nDatenbank: VORHANDENE wird übernommen (alte Daten bleiben erhalten)" }
        $text = ("{0} wird {1}:`n`nOrdner/Site/Pool:  {2}`nProgramm:  {3}`nDaten:     {4}`nPort:      {5}   Adresse: {6}`nDatenbank: {7} (Rolle {8}){9}`n`nJetzt starten?" -f `
            $t.Display, $was, $plan.Ordner, $plan.ProgDir, $(if ($plan.DataDir) { $plan.DataDir } else { $plan.Paths.Data }), $(if ($t.Port -gt 0) { $t.Port } else { '?' }), $t.Url, $plan.DbName, $plan.DbUser, $sich)
        if (-not (Show-Confirm $text 'Starten')) { return }
    }
    $script:AbortRequested = $false
    Show-Page 'install'
    Initialize-InstallPage
    $ok = Invoke-Installation -Plan $plan -Password $script:TxtPgPw.Text
    if ($script:CloseAfterAbort) { $script:Form.Close(); return }
    if ($ok) { Show-Page 'finish' }
    else {
        $script:LblInstallError.Text = $script:Result.Error
        Set-Status 'Fehlgeschlagen - Grund siehe oben und im Protokoll; "Erneut versuchen" macht beim fehlgeschlagenen Schritt weiter.'
        Update-NextState
    }
}

# ==============================================================================
# 23) Ereignisse
# ==============================================================================

$script:LvInstalled.Add_SelectedIndexChanged({
    if ($script:LvInstalled.SelectedItems.Count -gt 0 -and $script:LvCatalog.SelectedItems.Count -gt 0) { $script:LvCatalog.SelectedItems.Clear() }
    Update-Selection
})
$script:LvCatalog.Add_SelectedIndexChanged({
    if ($script:LvCatalog.SelectedItems.Count -gt 0 -and $script:LvInstalled.SelectedItems.Count -gt 0) { $script:LvInstalled.SelectedItems.Clear() }
    Update-Selection
})
$script:LvInstalled.Add_DoubleClick({ Update-Selection; Open-Selection })
$script:LvCatalog.Add_DoubleClick({ Update-Selection; Open-Selection })

$script:BtnReload.Add_Click({ Update-ProjectList })
$script:BtnTemplate.Add_Click({
    if (Test-Path -LiteralPath $script:JsonPath) { Show-Info 'Die Datei existiert bereits.'; return }
    [System.IO.File]::WriteAllText($script:JsonPath, $script:JsonTemplate, (New-Object System.Text.UTF8Encoding($false)))
    Write-Log "Vorlage angelegt: $script:JsonPath" 'Ok'
    Open-InNotepad $script:JsonPath
    Update-ProjectList
})
$script:BtnOpenJson.Add_Click({
    if (Test-Path -LiteralPath $script:JsonPath) { Open-InNotepad $script:JsonPath }
    else { Show-Info "Die Datei existiert noch nicht:`r`n$script:JsonPath`r`n`r`nAuf der Startseite kann eine Vorlage angelegt werden." }
})
$script:BtnOpenLog.Add_Click({ Open-InNotepad $script:LogFile })

# Seite "Angaben"
$script:CmbTenant.Add_SelectedIndexChanged({
    if ($script:InputInit) { return }
    $k = $script:CmbTenant.SelectedIndex
    if ($k -le 0) {
        $script:TxtKey.ReadOnly = $false
        $script:TxtKey.Text = ''
        $script:TxtTenantName.Text = ''
    } else {
        $t = $script:InputTenants[$script:TenantKeys[$k]]
        $script:TxtKey.Text = $t.Key
        $script:TxtKey.ReadOnly = $true
        $script:TxtTenantName.Text = $t.Name
    }
    Update-InputDerived
})
$script:TxtKey.Add_TextChanged({ Update-InputDerived })
$script:TxtPort.Add_TextChanged({
    if ($script:InputInit) { return }
    $script:PortAuto = $false
    Update-InputDerived
})
$script:ChkFirewall.Add_CheckedChanged({ Update-InputDerived })
$script:TxtDataDir.Add_TextChanged({
    if ($script:InputInit) { return }
    $script:DataDirAuto = $false
    Update-InputDerived
})
$script:BtnDataDir.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Datenordner dieser Installation (darin entstehen Data, Cache, Logs, Temp)'
    if ($dlg.ShowDialog($script:Form) -eq 'OK') { $script:TxtDataDir.Text = $dlg.SelectedPath }
})
$script:BtnDetails.Add_Click({ Show-PathDetails })

# Seite "Pruefen"
$script:BtnZip.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'ZIP-Dateien (*.zip)|*.zip|Alle Dateien (*.*)|*.*'
    $dir = if ($script:TxtZip.Text) { Split-Path -Parent $script:TxtZip.Text } else { $script:JsonDir }
    if ($dir -and (Test-Path -LiteralPath $dir)) { $dlg.InitialDirectory = $dir }
    if ($dlg.ShowDialog($script:Form) -eq 'OK') { $script:TxtZip.Text = $dlg.FileName; $script:RbZip.Checked = $true }
})
$script:TxtZip.Add_TextChanged({ Set-CheckDirty })
foreach ($c in @($script:RbZip, $script:RbExisting)) { $c.Add_CheckedChanged({ Set-CheckDirty }) }
$script:BtnRecheck.Add_Click({ Invoke-CheckPage })
$script:BtnCfAdd.Add_Click({ Show-CloudflareDialog })
$script:BtnPerf.Add_Click({ Show-PerfDialog })
$script:ChkSkipBackup.Add_CheckedChanged({
    $script:ChkBackupOk.Enabled = $script:ChkSkipBackup.Checked
    if (-not $script:ChkSkipBackup.Checked) { $script:ChkBackupOk.Checked = $false }
    Update-NextState
})
$script:ChkBackupOk.Add_CheckedChanged({ Update-NextState })
$script:ChkAdoptDb.Add_CheckedChanged({ Update-NextState })

$script:ChkShowPw.Add_CheckedChanged({ $script:TxtPgPw.UseSystemPasswordChar = -not $script:ChkShowPw.Checked })
$script:BtnTestDb.Add_Click({
    if ([string]::IsNullOrEmpty($script:TxtPgPw.Text)) { $script:LblPwSource.Text = 'Bitte zuerst ein Passwort eingeben.'; return }
    $t = Test-PgSuperuser -Pg (Get-PgSettings) -Password $script:TxtPgPw.Text
    $script:LblPwSource.Text = $t.Message
    $script:LblPwSource.ForeColor = if ($t.Ok) { $script:ColOk } else { $script:ColErr }
    Write-Log ("Verbindungstest: {0}" -f $t.Message) $(if ($t.Ok) { 'Ok' } else { 'Warn' })
    if ($t.Ok) { Invoke-CheckPage }
})

$script:BtnBack.Add_Click({
    switch ($script:CurrentPage) {
        'input'   { Show-Page 'select' }
        'check'   { if ($script:Target -and $script:Target.Kind -eq 'new') { Show-Page 'input' } else { Show-Page 'select' } }
        'install' { Show-Page 'check' }
    }
})
$script:BtnNext.Add_Click({
    switch ($script:CurrentPage) {
        'select'  { Open-Selection }
        'input'   { Confirm-InputPage }
        'check'   { Start-Install }
        'install' { Start-Install }   # Erneut versuchen - alle Schritte sind wiederholbar
        'finish'  { $script:Form.Close() }
    }
})

# Abbrechen waehrend der Installation: nach dem laufenden Schritt anhalten,
# dann schliessen. Ein laufendes Programm (robocopy, psql ...) wird nicht hart beendet.
$script:Form.Add_FormClosing({
    if ($script:Busy -and -not $script:CloseAfterAbort) {
        if (Show-Confirm 'Es läuft noch ein Schritt. Nach diesem Schritt anhalten und schließen?' 'Abbrechen') {
            $script:AbortRequested = $true
            $script:CloseAfterAbort = $true
            Write-Log 'Abbruch angefordert - halte nach dem laufenden Schritt an.' 'Warn'
        }
        $_.Cancel = $true
        return
    }
    Remove-Staging
})

$script:Form.Controls.Add($content)
$script:Form.Controls.Add($footer)
$script:Form.Controls.Add($statusBar)
$script:Form.Controls.Add($header)

$script:Form.MinimumSize = New-Object System.Drawing.Size(900, 680)
try {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $w  = [math]::Min($script:Form.Width,  [int]($wa.Width  * 0.98))
    $h  = [math]::Min($script:Form.Height, [int]($wa.Height * 0.98))
    if ($w -lt $script:Form.Width -or $h -lt $script:Form.Height) {
        $script:Form.Size = New-Object System.Drawing.Size([math]::Max(900, $w), [math]::Max(680, $h))
    }
} catch { }

# ==============================================================================
# 24) Start
# ==============================================================================

$script:Form.Add_Shown({
    Initialize-SnailDir
    Write-Log "$script:AppTitle $script:AppVersion gestartet." 'Step'
    Write-Log "Protokoll: $script:LogFile"
    Write-Log ("Ausführung: {0}" -f $(if ($script:IsCompiled) { "EXE ($script:SelfPath)" } else { "Skript ($script:SelfPath)" }))
    Write-Log ("WIPP-Schnittstelle: {0}" -f $(if (Test-Path -LiteralPath $script:WippPgJson) { $script:WippDir } else { "nicht gefunden ($script:WippDir) - Suche wie ohne WIPP" }))
    # Reste abgebrochener Laeufe (entpackte ZIPs, pgpass) entfernen
    foreach ($old in @(Get-ChildItem -LiteralPath $script:StagingDir -ErrorAction SilentlyContinue)) {
        Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    Show-Page 'select'
    Update-ProjectList
    if (-not (Test-Path -LiteralPath $script:JsonPath)) {
        Set-Status 'Kein Katalog (projekte.json) gefunden - mit "Katalog-Vorlage anlegen" starten.'
    }
})

[void]$script:Form.ShowDialog()
$script:Form.Dispose()

} catch {
    $inv  = $_.InvocationInfo
    $text = "Unerwarteter Fehler:`r`n`r`n$($_.Exception.Message)"
    if ($inv -and $inv.ScriptLineNumber) {
        $text += "`r`n`r`nZeile $($inv.ScriptLineNumber): $(([string]$inv.Line).Trim())"
    }
    if ($_.ScriptStackTrace) { $text += "`r`n`r`n$($_.ScriptStackTrace)" }
    try { Write-Log $text 'Error' } catch { }
    [System.Windows.Forms.MessageBox]::Show($text, "$script:AppTitle - Fehler", 'OK', 'Error') | Out-Null
}
