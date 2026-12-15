<#
 tests/SNAIL.Tests.ps1  -  FUNKTIONSTESTS FUER SNAIL (Linux oder Windows, PowerShell 7)

 Laedt die Funktionen aus Projekt-Installer.ps1 ueber den Parser (die
 Oberflaeche startet dabei nicht) und prueft sie gegen die echte
 projektvorlage, PHP und PostgreSQL:
   - Kommandozeilen-Maskierung (Rundreise ueber php)
   - config.php aus der echten config.example.php: Escaping, ohne BOM,
     php -l, Ladeversuch, keine fehlenden Schluessel, optional python.exe
   - app.key (7.3): Format gegen SecretBox::parseKey, Neuinstallation,
     Ergaenzen in einer vorhandenen config.php (Text und Datei, Sicherung,
     zweiter Lauf, vorhanden/leer/ungueltig, Fallback, keine Werte in Ausgaben)
   - Katalog (projekte.json im Repository, Vorlage, Fehlerfaelle)
   - Eingaben einer Neuinstallation, Ordnernamen, Datenpfade, Ports
   - Installationen am Server erkennen (php bin\console info, auch mit
     ausgetauschtem Katalog, config.php mit BOM, aelterer Stand ohne db)
   - services.json: Angleichen, Reihenfolge, fremde Felder, Regeln, Lesen mit
     ServiceDirectory::parse() der Vorlage
   - Logos, WIPP-Zugangsdaten, check-Ausgabe
   - PostgreSQL: Superuser per pgpass, Rolle + Datenbank anlegen und
     wiederholen, Anmeldung mit dem SCRAM-Hash, pg_dump nach <Daten>\Sicherung
   - Durchlauf mit der Vorlage aus einer GitHub-ZIP: config.php ->
     migrate -> user:create -> services.json -> check -> Erkennung am Server

 Aufruf:
   pwsh tests/SNAIL.Tests.ps1 -Vorlage ../projektvorlage -PgPassword '<Passwort postgres>' -PgBin /usr/lib/postgresql/18/bin
 Ohne -PgPassword (bzw. $env:SNAIL_PG_PASSWORD) entfallen die PostgreSQL-Tests.
#>
param(
    [string]$Vorlage = (Join-Path $PSScriptRoot '../../projektvorlage'),
    [string]$PgPassword = $env:SNAIL_PG_PASSWORD,
    [string]$PgBin = '/usr/lib/postgresql/16/bin',
    [int]$PgPort = 5432,
    [string]$Php = 'php'
)

$ErrorActionPreference = 'Stop'
$Vorlage = (Resolve-Path $Vorlage).Path
$PhpExe = (Get-Command $Php).Source
$skript = Join-Path $PSScriptRoot '../Projekt-Installer.ps1'

# --- Funktionen laden ----------------------------------------------------------
$tok = $null; $err = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $skript).Path, [ref]$tok, [ref]$err)
if ($err.Count -gt 0) { throw "Parserfehler: $($err[0].Message)" }
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    . ([scriptblock]::Create($f.Extent.Text))
}
foreach ($v in @('$script:KnownNeeds', '$script:OptionalConfigKeys', '$script:PhpConfigHelpers', '$script:ConfigAutoKeys', '$script:PhpConfigState', '$script:PhpConfigVerify', '$script:ConfigV4Keys', '$script:DbIcuLocale', '$script:SecretMask', '$script:TileIcons', '$script:AudioMaxMbDefault', '$script:MemoryMinMbDefault', '$script:FastCgiMinTimeout', '$script:ProgramTokenPattern', '$script:TaskWaitSeconds', '$script:WarmupPath', '$script:CfTeamHelp', '$script:CfAudHelp', '$script:WarmupFallback', '$script:FastCgiWant', '$script:OpcacheWant', '$script:AvListFallback', '$script:AvListOrigin')) {
    $a = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $v }, $true)
    . ([scriptblock]::Create($a.Extent.Text))
}
# Stubs fuer alles, was Windows oder die Oberflaeche braucht
$script:LogLines = New-Object System.Collections.Generic.List[string]
function Write-Log { param([string]$Message, [string]$Level = 'Info') $script:LogLines.Add($Message); if ($env:SNAIL_TEST_VERBOSE) { Write-Host "    [$Level] $Message" } }
function Invoke-UiPump { }
# Unter Windows schuetzt die ACL die pgpass-Datei, unter Linux verlangt libpq 0600
function Protect-AdminOnly { param([string]$Path) if (-not $IsWindows -and (Test-Path -LiteralPath $Path -PathType Leaf)) { [System.IO.File]::SetUnixFileMode($Path, [System.IO.UnixFileMode]'UserRead, UserWrite') } }
function Initialize-SnailDir { if (-not (Test-Path $script:SnailDir)) { New-Item -ItemType Directory -Path $script:SnailDir | Out-Null } }
$script:TestSitePaths = @{}
function Get-IisSitePath { param([string]$Name) return $script:TestSitePaths[$Name] }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('snail-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$script:FormatVersion = 1
$script:SnailDir   = Join-Path $tmp 'ProgramData/SNAIL'
$script:CredDir    = Join-Path $script:SnailDir 'zugangsdaten'
$script:StagingDir = Join-Path $tmp 'staging'
$script:Settings = [pscustomobject]@{ ProgRoot = 'C:\AK'; DataRoot = 'D:\AK'; Zeitzone = 'Europe/Berlin'; PhpExe = ''; PsqlBin = ''; PgPort = 0; PortStart = 21100 }

# --- Mini-Testrahmen -------------------------------------------------------------
$script:ok = 0; $script:fail = 0
function Test-Case([string]$Name, [scriptblock]$Body) {
    try { & $Body; $script:ok++; Write-Host "  OK    $Name" }
    catch { $script:fail++; Write-Host "  FEHLER $Name`n         $($_.Exception.Message)`n         $($_.InvocationInfo.PositionMessage -replace "`n", "`n         ")" -ForegroundColor Red }
}
function Assert([bool]$Cond, [string]$Msg = 'Bedingung nicht erfuellt') { if (-not $Cond) { throw $Msg } }
function Assert-Equal($Expected, $Actual, [string]$Msg = '') {
    if ($Expected -is [array] -or $Actual -is [array]) {
        $e = ($Expected | ConvertTo-Json -Compress -Depth 5); $a = ($Actual | ConvertTo-Json -Compress -Depth 5)
        if ($e -ne $a) { throw "$Msg erwartet $e, ist $a" }
    } elseif ($Expected -cne $Actual) { throw "$Msg erwartet '$Expected', ist '$Actual'" }
}
function Invoke-Php([string]$Code, [string[]]$Arguments = @()) {
    $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs (@('-r', $Code) + $Arguments)) -Utf8Output -TimeoutSec 60
    if ($r.ExitCode -ne 0) { throw "php: $($r.Lines -join ' ')" }
    return $r.Output
}

Write-Host "SNAIL-Tests (Vorlage: $Vorlage, PHP: $PhpExe)"

# Katalog aus dem Repository und eine Eingabe fuer eine Neuinstallation
$json = Get-Content (Join-Path $PSScriptRoot '../projekte.json') -Raw | ConvertFrom-Json
$catalog = ConvertFrom-ProjectJson -Json $json -BaseDir (Join-Path $PSScriptRoot '..')
$svc = $catalog.Services['projekt']
function New-TestValues([hashtable]$Over = @{}) {
    $v = @{ Key = 'muster'; Name = 'Muster GmbH'; Url = ''; Port = '21100'; UploadsMaxMb = '250'; AdminLogin = 'admin'; AdminName = 'Administrator'
            AdminEmail = ''; DataDir = 'D:\AK\projekt'; Paths = $null; Firewall = $false; CfTeam = ''; CfAud = ''; CfGuard = $false
            MailEnabled = $false; MailHost = ''; MailPort = '587'; MailEnc = 'tls'; MailUser = ''; MailPass = ''; MailFrom = ''; MailFromName = '' }
    foreach ($k in $Over.Keys) { $v[$k] = $Over[$k] }
    return $v
}
function New-TestPlan([string]$ProgDir, [string]$DataDir, $Inst) {
    [pscustomobject]@{
        Inst = $Inst; Kind = 'new'; Mode = 'install'; Ordner = (Split-Path -Leaf $ProgDir); ProgRoot = (Split-Path -Parent $ProgDir); ProgDir = $ProgDir
        DataDir = $DataDir; Paths = (Get-DefaultPaths -DataDir $DataDir); AclDataDirs = @($DataDir)
        ServicesJson = (Join-Path (Split-Path -Parent $ProgDir) 'services.json'); Source = $null; PhpExe = $PhpExe
        Pg = [pscustomobject]@{ Bin = $PgBin; Port = $PgPort; Host = 'localhost'; Superuser = 'postgres' }
        DbName = ''; DbUser = ''; ExistingConfig = $null; Template = $null; SkipBackup = $false; PythonExe = $null
    }
}

# =============================================================================
Write-Host "`n== Kommandozeile"
Test-Case 'ConvertTo-CmdArg: Rundreise ueber php (Leerzeichen, ", Backslash am Ende, leer)' {
    $werte = @('einfach', 'mit Leerzeichen', 'C:\Program Files\PHP\', 'D:\', 'a"b', 'x\"y', '', 'ü ä ß', 'SELECT "x" | y', 'C:\AK\x')
    $out = Invoke-Php 'echo json_encode(array_slice($argv, 1), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);' $werte
    Assert-Equal $werte @($out | ConvertFrom-Json)
}

Test-Case 'ConvertFrom-MixedOutput: UTF-8 bleibt, ANSI-Zeilen von libpq (1252) lesbar, gemischt, leer' {
    $latin1 = [System.Text.Encoding]::GetEncoding(28591)
    $u = [string][char]0x00FC; $a = [string][char]0x00E4; $q1 = [string][char]0x201E; $q2 = [string][char]0x201C
    $msgDe = 'Verbindung zum Server auf ' + $q1 + '127.0.0.1' + $q2 + ', Port 5432 fehlgeschlagen: L' + $a + 'uft der Server?'
    $data = 'J' + [char]0x00F6 + 'rg M' + $u + 'ller'
    # Bytes wie psql sie schreibt: Daten UTF-8, libpq-Meldung in Codepage 1252 (hier als Rueckfall uebergeben)
    $cp = $null
    try { $cp = [System.Text.Encoding]::GetEncoding(1252) } catch { }
    if ($null -eq $cp) {
        # ohne Codepage 1252 (Linux ohne Provider): Latin-1 als Stellvertreter, ohne die typografischen Anfuehrungszeichen
        $cp = $latin1; $msgDe = $msgDe.Replace($q1, '"').Replace($q2, '"')
    }
    $bytes = [byte[]](@([System.Text.Encoding]::UTF8.GetBytes($data + "`r`n")) + @($cp.GetBytes($msgDe + "`n")))
    $r = ConvertFrom-MixedOutput -Text $latin1.GetString($bytes) -Fallback $cp
    $lines = $r -split "`r?`n"
    Assert-Equal $data $lines[0] 'UTF-8-Zeile'
    Assert-Equal $msgDe $lines[1] 'ANSI-Zeile'
    Assert ($r.IndexOf([char]0xFFFD) -lt 0) 'kein Ersatzzeichen'
    Assert-Equal 'nur ASCII' (ConvertFrom-MixedOutput -Text 'nur ASCII')
    Assert-Equal '' (ConvertFrom-MixedOutput -Text '')
    # Gegenprobe: so sah es vorher aus (ANSI als UTF-8 gelesen)
    $vorher = (New-Object System.Text.UTF8Encoding($false)).GetString($cp.GetBytes($msgDe))
    Assert ($vorher.IndexOf([char]0xFFFD) -ge 0) 'Gegenprobe: UTF-8 allein liefert Ersatzzeichen'
}

# =============================================================================
Write-Host "`n== Katalog (projekte.json)"
Test-Case 'Katalog im Repository: ohne Fehler, Logos als Dateien, keine Installationen' {
    Assert-Equal 0 $catalog.Errors.Count ($catalog.Errors -join ' | ')
    Assert-Equal 'projekt' $catalog.ServiceList[0].Key
    Assert-Equal 250 $svc.UploadsMaxMb
    $olaf = $catalog.Services['olaf']
    Assert-Equal 'png' $olaf.Logo.Ext 'Logo olaf'
    Assert ($olaf.Logo.Source -like '*logos*olaf.png') "Quelle $($olaf.Logo.Source)"
    Assert ($null -eq $json.installationen) 'keine installationen im Katalog'
    Assert-Equal 21100 $catalog.Settings.PortStart
}
Test-Case 'Katalog: werner (DMS) mit eigener ZIP, Icon archive gibt es im Designsystem der Vorlage' {
    $w = $catalog.Services['werner']
    Assert ($null -ne $w) 'werner im Katalog'
    Assert-Equal 'werner' $w.Name; Assert-Equal 'DMS' $w.Description; Assert-Equal 'archive' $w.Icon; Assert-Equal 'primary' $w.Tone
    Assert-Equal 250 $w.UploadsMaxMb; Assert-Equal 0 @($w.PhpModules).Count
    Assert-Equal 'werner-main.zip' ([System.IO.Path]::GetFileName($w.Zip))
    Assert-Equal 'werner' $catalog.ServiceList[1].Key 'gleich nach der Vorlage'
    $icons = [System.IO.File]::ReadAllText((Join-Path $Vorlage 'public/assets/ds/icons.svg'))
    Assert ($icons.Contains('id="i-archive"')) 'Icon archive im Designsystem'
}
Test-Case 'Katalog: Auftragsprogramm (7.12.3) wie auf SRV-Test eingetragen, ohne anmeldestelle' {
    $a = $catalog.Services['auftragsprogramm']
    Assert ($null -ne $a) 'im Katalog'
    Assert-Equal 'Auftragsprogramm' $a.Name; Assert-Equal 'box' $a.Icon; Assert-Equal 'amber' $a.Tone
    Assert-Equal ('Auftr' + [char]0xE4 + 'ge und Baustellen') $a.Description
    Assert-Equal 50 $a.UploadsMaxMb; Assert-Equal 0 @($a.PhpModules).Count
    Assert-Equal 'auftragsprogramm-main.zip' ([System.IO.Path]::GetFileName($a.Zip))
    $raw = @($json.dienste | Where-Object { $_.key -eq 'auftragsprogramm' })[0]
    Assert ($null -eq $raw.anmeldestelle) 'kein anmeldestelle (Anmeldung ueber werner)'
    Assert $script:TileIcons.ContainsKey($a.Icon) 'Symbol zeichenbar'
}
Test-Case 'Katalog (7.13.3): ASK Besucher und Lotte - Werte, Projektstamm passt zur ZIP, ohne DMS lokal' {
    foreach ($e in @(@('besucher', 'ASK Besucher', 'Besucheranmeldung', 'ask-besucher-main.zip', 'info'), @('lotte', 'Lotte', 'Vertrieb und Lager', 'ask-vertrieb-main.zip', 'success'))) {
        $s = $catalog.Services[$e[0]]
        Assert ($null -ne $s) "$($e[0]) im Katalog"
        Assert-Equal $e[1] $s.Name; Assert-Equal $e[2] $s.Description; Assert-Equal $e[4] $s.Tone
        Assert-Equal 'box' $s.Icon; Assert $script:TileIcons.ContainsKey($s.Icon) 'Kachel zeichenbar'
        Assert-Equal 50 $s.UploadsMaxMb
        Assert-Equal $e[3] ([System.IO.Path]::GetFileName($s.Zip))
        $raw = @($json.dienste | Where-Object { $_.key -eq $e[0] })[0]
        Assert ($null -eq $raw.anmeldestelle) "$($e[0]) ohne anmeldestelle"
        $stamm = [System.IO.Path]::GetFileNameWithoutExtension($e[3])
        Assert-Equal 0 @(Get-ZipServiceWarnings -Service $s -ExampleService $e[0] -Inner $stamm).Count "ZIP $stamm ohne Warnung"
        # ohne DMS im Mandanten: lokal (auth.mode local, Admin admin), nur Info auf Pruefen
        $p = Get-DmsPlan -Target ([pscustomobject]@{ Kind = 'new'; Service = $s; Key = 'ask'; Ordner = "$($e[0])-ask"; Instance = $null }) -Instances @() -Catalog $catalog.ServiceList
        Assert-Equal 'local' $p.Role "$($e[0]) ohne werner: lokal"
        Assert (@($p.Hints | Where-Object { $_.Level -eq 'Error' -or $_.Level -eq 'Warn' }).Count -eq 0) "$($e[0]): kein Fehler/Warnung ($(($p.Hints | ForEach-Object { $_.Level + ':' + $_.Text }) -join ' | '))"
        Assert-Equal 'admin' (Get-AdminLogin -Role $p.Role -Login 'admin') 'lokaler admin'
    }
    Assert-Equal 0 $catalog.Errors.Count ($catalog.Errors -join ' | ')
}
Test-Case 'Vorlage aus dem Skript ("Katalog-Vorlage anlegen") ist gueltig' {
    $t = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:JsonTemplate' }, $true)
    $text = $t.Right.Extent.Text -replace "^@'\r?\n", '' -replace "\r?\n'@$", ''
    $r = ConvertFrom-ProjectJson -Json ($text | ConvertFrom-Json) -BaseDir $tmp
    Assert-Equal 0 $r.Errors.Count ($r.Errors -join ' | ')
    Assert-Equal 'C:\AK' $r.Settings.ProgRoot
    Assert-Equal 1 $r.ServiceList.Count
}
Test-Case 'Fehlerfaelle: altes Format, installationen, doppelter key, ungueltige Werte, unbekanntes braucht' {
    $alt = '{"einstellungen":{},"projekte":[{"name":"Manfred","ordner":"manfred","port":1011}]}' | ConvertFrom-Json
    $r = ConvertFrom-ProjectJson -Json $alt -BaseDir $tmp
    Assert ($r.Errors[0] -match 'alte Format') 'altes Format erkannt'
    $j = @'
{ "format": 1, "einstellungen": { "portStart": 80 },
  "dienste": [ { "key": "olaf", "name": "Olaf", "braucht": ["python", "java"], "uploadsMaxMb": 9000 }, { "key": "olaf", "name": "x" }, { "key": "Renate", "name": "R" }, { "key": "x" } ],
  "installationen": [ { "dienst": "olaf", "port": 8081 } ] }
'@ | ConvertFrom-Json
    $r = ConvertFrom-ProjectJson -Json $j -BaseDir $tmp
    Assert-Equal 1 $r.ServiceList.Count 'nur olaf ist gueltig'
    Assert-Equal 25 $r.ServiceList[0].UploadsMaxMb 'ungueltiges uploadsMaxMb -> 25'
    Assert-Equal 'python,java' ($r.ServiceList[0].Needs -join ',')
    Assert-Equal 21100 $r.Settings.PortStart 'portStart 80 abgelehnt'
    Assert-Equal 7 $r.Errors.Count ($r.Errors -join ' | ')
}

# =============================================================================
Write-Host "`n== Eingaben einer Neuinstallation"
Test-Case 'New-InstanceInput: Standardwerte, Ordner = Dienst, Datenbank, URL' {
    $r = New-InstanceInput -Service $svc -Values (New-TestValues)
    Assert-Equal 0 $r.Errors.Count ($r.Errors -join ' | ')
    $i = $r.Inst
    Assert-Equal 'projekt' $i.Ordner; Assert-Equal 'projekt' $i.DbName; Assert-Equal 'projekt_user' $i.DbUser
    Assert-Equal 'http://localhost:21100/' $i.Url
    Assert-Equal 'D:\AK\projekt\Temp' ($i.Paths.Temp -replace '/', '\')
    Assert-Equal 'Projektvorlage - Muster GmbH' $i.Display
    Assert ($null -eq $i.Mail -and $null -eq $i.Cloudflare) 'ohne Mail/Cloudflare'
}
Test-Case 'New-InstanceInput: Fehler (Schluessel, Port, URL, Upload, E-Mail, Mail unvollstaendig, Datenordner)' {
    $r = New-InstanceInput -Service $svc -Values (New-TestValues @{ Key = 'Muster'; Port = '70000'; Url = 'ftp://x'; UploadsMaxMb = '0'; AdminEmail = 'kein'; MailEnabled = $true; DataDir = 'relativ' })
    Assert-Equal 7 $r.Errors.Count ($r.Errors -join ' | ')
}
Test-Case 'New-InstanceInput: Cloudflare, Mail, angepasste Pfade, Hinweis bei halber Cloudflare-Angabe' {
    $p = [pscustomobject]@{ Data = 'E:\Daten\Data'; Cache = 'D:\Cache\projekt'; Logs = 'D:\AK\projekt\Logs'; Temp = 'E:\Daten\Temp' }
    $r = New-InstanceInput -Service $svc -Values (New-TestValues @{ CfTeam = 'muster'; Url = 'https://projekt.muster.de/'; MailHost = 'smtp.x.de'; MailFrom = 'a@x.de'; MailEnabled = $true; MailPass = " p'w "; Paths = $p })
    Assert-Equal 0 $r.Errors.Count ($r.Errors -join ' | ')
    Assert-Equal 1 $r.Hints.Count
    Assert-Equal " p'w " $r.Inst.Mail.Password 'Passwort ungetrimmt'
    Assert-Equal 'E:\Daten\Data' $r.Inst.Paths.Data
    Assert-Equal 'https://projekt.muster.de/' $r.Inst.Url
}
Test-Case 'Resolve-Ordner / New-InstanceInput: zweiter Mandant, schon installiert, Name belegt' {
    $inst = @([pscustomobject]@{ ServiceKey = 'projekt'; Key = 'muster'; Ordner = 'projekt' })
    $r = New-InstanceInput -Service $svc -Values (New-TestValues @{ Key = 'beispiel' }) -Instances $inst
    Assert-Equal 'projekt-beispiel' $r.Inst.Ordner; Assert-Equal 'projekt_beispiel' $r.Inst.DbName
    $r = New-InstanceInput -Service $svc -Values (New-TestValues) -Instances $inst
    Assert ($r.Errors[0] -match 'schon installiert') ($r.Errors -join ' | ')
    Assert-Equal 'projekt-muster' (Resolve-Ordner -ServiceKey 'projekt' -InstKey 'muster' -FirstFree $false -FirstReason 'x').Name
    Assert-Equal 'projekt' (Resolve-Ordner -ServiceKey 'projekt' -InstKey 'muster' -Instances $inst).Name
}
Test-Case 'Test-FirstOrdnerFree: config.php oder fremde Website belegen <dienst>' {
    $root = Join-Path $tmp 'first'
    New-Item -ItemType Directory -Path (Join-Path $root 'olaf') -Force | Out-Null
    Assert (Test-FirstOrdnerFree -ServiceKey 'olaf' -ProgRoot $root).Free 'Ordner ohne config.php ist frei'
    $script:TestSitePaths = @{ 'Olaf' = 'C:\inetpub\olaf\public' }
    $f = Test-FirstOrdnerFree -ServiceKey 'olaf' -ProgRoot $root -Sites @([pscustomobject]@{ Name = 'Olaf'; Bindings = 'http/*:1002:' })
    Assert (-not $f.Free) 'alte MySQL-Site Olaf'; Assert ($f.Reason -match 'inetpub')
    [System.IO.File]::WriteAllText((Join-Path $root 'olaf/config.php'), '<?php return [];')
    Assert (-not (Test-FirstOrdnerFree -ServiceKey 'olaf' -ProgRoot $root).Free) 'config.php'
}
Test-Case 'Get-DbCollision: Namensgleichheit olaf/muster gegen olaf_muster, Rest, Fortsetzen, fremder Eigentuemer' {
    # "-" -> "_": Ordner olaf-muster und olaf_muster ergeben dieselben Namen
    $a = Get-DefaultDbNames 'olaf-muster'; $b = Get-DefaultDbNames 'olaf_muster'
    Assert-Equal $b.Name $a.Name; Assert-Equal $b.User $a.User
    $inst = @([pscustomobject]@{ Ordner = 'olaf_muster'; ServiceKey = 'olaf_muster'; Key = 'standard'; Error = ''
                                 Db = [pscustomobject]@{ Name = 'olaf_muster'; User = 'olaf_muster_user' } })
    $beide = [pscustomobject]@{ RoleExists = $true; DbExists = $true; DbOwner = 'olaf_muster_user' }
    $nichts = [pscustomobject]@{ RoleExists = $false; DbExists = $false; DbOwner = '' }
    $c = Get-DbCollision -State $beide -DbName $a.Name -Role $a.User -Instances $inst
    Assert-Equal 'Error' $c.Level
    Assert-Equal "Datenbank 'olaf_muster' und Rolle 'olaf_muster_user' gehören zur Installation olaf_muster (olaf_muster/standard)." $c.Text
    Assert (-not $c.Adopt) 'kein Uebernehmen bei fremder Installation'
    # auch wenn es die Datenbank (noch) nicht gibt: die andere Installation ist darauf eingerichtet
    Assert-Equal 'Error' (Get-DbCollision -State $nichts -DbName $a.Name -Role $a.User -Instances $inst).Level
    # nur die Rolle gehoert einer anderen Installation; Fortsetzen hilft dagegen nicht
    $c = Get-DbCollision -State $beide -DbName 'olaf_x' -Role 'olaf_muster_user' -Instances $inst -Resume $true
    Assert-Equal 'Error' $c.Level; Assert ($c.Text -like "Rolle 'olaf_muster_user' gehört zur Installation olaf_muster *") $c.Text
    # frei
    $c = Get-DbCollision -State $nichts -DbName 'olaf_neu' -Role 'olaf_neu_user' -Instances $inst
    Assert-Equal 'Ok' $c.Level; Assert (-not $c.Adopt); Assert ($c.Text -match 'wird angelegt') $c.Text
    # Rest einer entfernten Installation: Warnung mit Pflicht-Haekchen
    $rest = [pscustomobject]@{ RoleExists = $true; DbExists = $true; DbOwner = 'olaf_alt_user' }
    $c = Get-DbCollision -State $rest -DbName 'olaf_alt' -Role 'olaf_alt_user' -Instances $inst
    Assert-Equal 'Warn' $c.Level; Assert $c.Adopt; Assert (-not $c.Resume)
    Assert-Equal "Vorhandene Datenbank 'olaf_alt' übernehmen (alte Daten bleiben erhalten)" $c.Confirm
    $c = Get-DbCollision -State ([pscustomobject]@{ RoleExists = $true; DbExists = $false; DbOwner = '' }) -DbName 'olaf_alt' -Role 'olaf_alt_user'
    Assert $c.Adopt 'nur Rolle vorhanden'; Assert ($c.Confirm -match "Rolle 'olaf_alt_user'") $c.Confirm
    $kaputt = @($inst[0], [pscustomobject]@{ Ordner = 'olaf-kaputt'; Error = 'php bin\console info: x'; Db = $null })
    $c = Get-DbCollision -State $rest -DbName 'olaf_alt' -Role 'olaf_alt_user' -Instances $kaputt
    Assert ($c.Adopt -and $c.Text -match 'Nicht lesbar: olaf-kaputt') $c.Text
    # Fortsetzen nach Abbruch desselben Ordners: ohne Haekchen
    $c = Get-DbCollision -State $rest -DbName 'olaf_alt' -Role 'olaf_alt_user' -Instances $inst -Resume $true
    Assert-Equal 'Ok' $c.Level; Assert ($c.Resume -and -not $c.Adopt)
    # Datenbank gehoert einer anderen Rolle
    $c = Get-DbCollision -State ([pscustomobject]@{ RoleExists = $false; DbExists = $true; DbOwner = 'fremd' }) -DbName 'olaf_alt' -Role 'olaf_alt_user' -Resume $true
    Assert-Equal 'Error' $c.Level; Assert ($c.Text -match "Eigentümer ist 'fremd'") $c.Text
}
Test-Case 'Test-ResumeRun: Zugangsdatei desselben Ordners - passend, aelter als der Programmordner, anderer Name, ohne Ordner' {
    $cred = Join-Path $tmp 'resume/zugangsdaten'
    $prog = Join-Path $tmp 'resume/AK/olaf-muster'
    New-Item -ItemType Directory -Path $cred, $prog -Force | Out-Null
    $f = Join-Path $cred 'olaf-muster.txt'
    Assert (-not (Test-ResumeRun -CredFile $f -ProgDir $prog -DbName 'olaf_muster' -Role 'olaf_muster_user')) 'ohne Zugangsdatei'
    [System.IO.File]::WriteAllText($f, "# x`r`ndb_name=olaf_muster`r`ndb_benutzer=olaf_muster_user`r`ndb_passwort=a=b`r`n")
    Assert (Test-ResumeRun -CredFile $f -ProgDir $prog -DbName 'olaf_muster' -Role 'olaf_muster_user') 'Abbruch nach dem Schritt Datenbank'
    Assert (-not (Test-ResumeRun -CredFile $f -ProgDir $prog -DbName 'olaf_muster' -Role 'andere_user')) 'andere Rolle'
    Assert (-not (Test-ResumeRun -CredFile $f -ProgDir $prog -DbName 'olaf' -Role 'olaf_muster_user')) 'anderer DB-Name'
    Assert (-not (Test-ResumeRun -CredFile $f -ProgDir (Join-Path $tmp 'resume/AK/fehlt') -DbName 'olaf_muster' -Role 'olaf_muster_user')) 'ohne Programmordner (von Hand entfernt)'
    # Zugangsdatei einer frueher von Hand entfernten Installation: aelter als der neue Programmordner
    (Get-Item $f).LastWriteTimeUtc = (Get-Item $prog).CreationTimeUtc.AddDays(-30)
    Assert (-not (Test-ResumeRun -CredFile $f -ProgDir $prog -DbName 'olaf_muster' -Role 'olaf_muster_user')) 'alte Zugangsdatei'
}
Test-Case 'Ordnername: olaf + a-b gegen olaf-a + b; Get-IisNameConflicts (fremde Site, fremder/verwaister Pool, Fortsetzen)' {
    $inst = @([pscustomobject]@{ ServiceKey = 'olaf'; Key = 'x'; Ordner = 'olaf' }, [pscustomobject]@{ ServiceKey = 'olaf-a'; Key = 'y'; Ordner = 'olaf-a' })
    $o1 = (Resolve-Ordner -ServiceKey 'olaf' -InstKey 'a-b' -Instances $inst).Name
    $o2 = (Resolve-Ordner -ServiceKey 'olaf-a' -InstKey 'b' -Instances $inst).Name
    Assert-Equal 'olaf-a-b' $o1; Assert-Equal $o1 $o2 'gleicher Ordner'
    Assert-Equal 'olaf-a-b (olaf/a-b)' (Format-InstanceRef ([pscustomobject]@{ Ordner = 'olaf-a-b'; ServiceKey = 'olaf'; Key = 'a-b'; Error = '' }))
    Assert-Equal 'olaf-a-b (nicht lesbar)' (Format-InstanceRef ([pscustomobject]@{ Ordner = 'olaf-a-b'; Error = 'x' }))
    $prog = Join-Path $tmp 'AKn/olaf-a-b'
    $pub = Join-Path $prog 'public'
    Assert-Equal 0 @(Get-IisNameConflicts -Ordner 'olaf-a-b' -ProgDir $prog).Count 'nichts vorhanden'
    $r = @(Get-IisNameConflicts -Ordner 'olaf-a-b' -ProgDir $prog -SiteExists $true -SitePath 'C:\inetpub\olaf' -PoolExists $true -PoolApps @('olaf-a-b/'))
    Assert-Equal 'Website' (($r | ForEach-Object Name) -join ','); Assert ($r[0].Text -match 'inetpub') $r[0].Text
    $r = @(Get-IisNameConflicts -Ordner 'olaf-a-b' -ProgDir $prog -PoolExists $true -PoolApps @('Default Web Site/', 'Default Web Site/x', 'OLAF-A-B/'))
    Assert-Equal 1 $r.Count; Assert-Equal 'App-Pool' $r[0].Name; Assert ($r[0].Text -match 'von Default Web Site genutzt') $r[0].Text
    $r = @(Get-IisNameConflicts -Ordner 'olaf-a-b' -ProgDir $prog -PoolExists $true)
    Assert ($r.Count -eq 1 -and $r[0].Text -match 'ohne Website und Programmordner') 'verwaister Pool'
    # abgebrochener Lauf: Programmordner bzw. eigene Website da, Pool leer oder nur von ihr genutzt
    Assert-Equal 0 @(Get-IisNameConflicts -Ordner 'olaf-a-b' -ProgDir $prog -PoolExists $true -ProgDirExists $true).Count
    Assert-Equal 0 @(Get-IisNameConflicts -Ordner 'olaf-a-b' -ProgDir $prog -SiteExists $true -SitePath $pub.ToUpper() -PoolExists $true -PoolApps @('olaf-a-b/')).Count
}
Test-Case 'Test-DataPaths: absolut, nicht im Programmordner, Temp und Data auf einem Laufwerk' {
    $ja = { param($p) $null -ne $p }
    $ok = Test-DataPaths -Paths (Get-DefaultPaths 'D:\AK\projekt') -ProgDir 'C:\AK\projekt' -DriveTest $ja
    Assert-Equal 0 $ok.Errors.Count ($ok.Errors -join ' | ')
    $bad = Test-DataPaths -Paths ([pscustomobject]@{ Data = 'D:\x\Data'; Cache = 'C:\AK\projekt\cache'; Logs = 'logs'; Temp = 'E:\x\Temp' }) -ProgDir 'C:\AK\projekt' -DriveTest $ja
    Assert-Equal 3 $bad.Errors.Count ($bad.Errors -join ' | ')
    $unc = Test-DataPaths -Paths (Get-DefaultPaths '\\srv\daten\projekt') -ProgDir 'C:\AK\projekt' -DriveTest $ja
    Assert-Equal 0 $unc.Errors.Count; Assert-Equal 4 $unc.Hints.Count
    $nein = Test-DataPaths -Paths (Get-DefaultPaths 'X:\AK\projekt') -ProgDir 'C:\AK\projekt' -DriveTest { param($p) $null -eq $p }
    Assert ($nein.Errors[0] -match 'Laufwerk')
}
Test-Case 'Get-CommonDataDir / Get-AclDataDirs' {
    Assert-Equal 'D:\AK\projekt' (Get-CommonDataDir (Get-DefaultPaths 'D:\AK\projekt'))
    Assert ($null -eq (Get-CommonDataDir (Get-DefaultPaths 'D:'))) 'Laufwerk ist kein Datenordner'
    Assert ($null -eq (Get-CommonDataDir ([pscustomobject]@{ Data = 'D:\a\Data'; Cache = 'E:\c'; Logs = 'D:\a\Logs'; Temp = 'D:\a\Temp' })))
    Assert-Equal 'D:\AK\projekt' ((Get-AclDataDirs -DataDir 'D:\AK\projekt' -Paths (Get-DefaultPaths 'D:\AK\projekt')) -join '|')
    $p = [pscustomobject]@{ Data = 'D:\AK\projekt\Data'; Cache = 'E:\Cache\projekt'; Logs = 'D:\AK\projekt\Logs'; Temp = 'D:\AK\projekt\Temp' }
    Assert-Equal 'D:\AK\projekt|E:\Cache\projekt' ((Get-AclDataDirs -DataDir 'D:\AK\projekt' -Paths $p) -join '|')
    Assert-Equal 4 @(Get-AclDataDirs -DataDir '' -Paths $p).Count
}

# =============================================================================
Write-Host "`n== Ports und Firewall"
$netsh = @('', 'Protokoll tcp Portausschlussbereiche', '', 'Startport    Endport', '----------    --------', '     21105       21204', '     50000       50059     *', '', '* - Verwaltete Portausschlüsse.')
$excluded = ConvertFrom-ExcludedPortOutput $netsh
$sites = @([pscustomobject]@{ Name = 'projekt'; Bindings = 'http/*:21100:,https/*:443:' }, [pscustomobject]@{ Name = 'Default Web Site'; Bindings = 'http/*:80:' })
$listener = { param($p) $p -eq 21101 }
Test-Case 'excludedportrange lesen, Port-Pruefung (IIS, Listener, reserviert, eigene Site)' {
    Assert-Equal 2 $excluded.Count; Assert-Equal 21105 $excluded[0].Start; Assert-Equal 50059 $excluded[1].End
    Assert ((Test-PortFree -Port 21100 -Sites $sites -Excluded $excluded -ListenerTest $listener) -match "Website 'projekt'")
    Assert ((Test-PortFree -Port 21101 -Sites $sites -Excluded $excluded -ListenerTest $listener) -match 'TCP-Listener')
    Assert ((Test-PortFree -Port 21150 -Sites $sites -Excluded $excluded -ListenerTest $listener) -match 'reserviert')
    Assert ($null -eq (Test-PortFree -Port 21102 -Sites $sites -Excluded $excluded -ListenerTest $listener))
    Assert ($null -eq (Test-PortFree -Port 21100 -Sites $sites -Excluded $excluded -OwnSite 'projekt' -ListenerTest { $true })) 'eigene Website zaehlt nicht'
    # HTTP.sys traegt den Port jeder laufenden Website in die excludedportrange ein (Windows-Test 7.3)
    $mitIis = @($excluded) + [pscustomobject]@{ Start = 21100; End = 21100 }
    Assert ($null -eq (Test-PortFree -Port 21100 -Sites $sites -Excluded $mitIis -OwnSite 'projekt' -ListenerTest { $true })) 'eigener Port trotz excludedportrange frei'
    Assert ((Test-PortFree -Port 21100 -Sites $sites -Excluded $mitIis -ListenerTest $listener) -match "Website 'projekt'") 'fremd: Website genannt, nicht reserviert'
    Assert-Equal 'von Windows reserviert (21150)' (Test-PortFree -Port 21150 -Excluded @([pscustomobject]@{ Start = 21150; End = 21150 }) -ListenerTest $listener)
    Assert ($null -ne (Test-PortFree -Port 0 -Sites $sites))
}
Test-Case 'Get-NextFreePort ueberspringt belegte und reservierte Ports' {
    Assert-Equal 21102 (Get-NextFreePort -Start 21100 -Sites $sites -Excluded $excluded -ListenerTest $listener)
    Assert-Equal 21205 (Get-NextFreePort -Start 21105 -Sites $sites -Excluded $excluded -ListenerTest $listener)
    Assert-Equal 21104 (Get-NextFreePort -Start 21100 -Sites $sites -Excluded $excluded -ListenerTest $listener -Skip @(21102, 21103))
}
Test-Case 'Get-DisabledFirewallProfiles: alle aktiv = leere Liste (nicht $null), eines aus, nicht lesbar' {
    function Get-NetFirewallProfile { @([pscustomobject]@{ Name = 'Domain'; Enabled = 'True' }, [pscustomobject]@{ Name = 'Public'; Enabled = 'NotConfigured' }) }
    $r = Get-DisabledFirewallProfiles
    Assert ($null -ne $r) 'leere Liste darf nicht $null werden'; Assert-Equal 0 @($r).Count
    function Get-NetFirewallProfile { @([pscustomobject]@{ Name = 'Domain'; Enabled = 'True' }, [pscustomobject]@{ Name = 'Public'; Enabled = 'False' }) }
    Assert-Equal 'Public' ((Get-DisabledFirewallProfiles) -join ',')
    function Get-NetFirewallProfile { throw 'kein Modul' }
    Assert ($null -eq (Get-DisabledFirewallProfiles)) 'nicht lesbar'
    function Get-NetConnectionProfile { @([pscustomobject]@{ Name = 'Netzwerk'; InterfaceAlias = 'Ethernet'; NetworkCategory = 'Public' }) }
    Assert-Equal 'Netzwerk (Ethernet)' ((Get-PublicNetworks) -join ',')
    function Get-NetConnectionProfile { @([pscustomobject]@{ Name = 'LAN'; InterfaceAlias = 'Ethernet'; NetworkCategory = 'Private' }) }
    $pn = Get-PublicNetworks
    Assert-Equal 0 $pn.Count
}
Test-Case 'Get-PortFromBindings, Firewall-Vorschau' {
    Assert-Equal 21100 (Get-PortFromBindings 'http/*:21100:,https/*:443:')
    Assert-Equal 8080 (Get-PortFromBindings 'https/*:443:,http/10.0.0.1:8080:')
    Assert-Equal 0 (Get-PortFromBindings 'https/*:443:')
    $t = Get-FirewallPreview -Ordner 'projekt' -Port 21100
    Assert ($t -match 'SNAIL projekt \(TCP 21100\)' -and $t -match 'Domäne, Privat')
}

# =============================================================================
Write-Host "`n== config.php"
$example = [System.IO.File]::ReadAllText((Join-Path $Vorlage 'config.example.php'))
Test-Case 'Set-ConfigTemplateValues: alle Schluessel gefunden, nur Literale ersetzt, Kommentare bleiben' {
    $v = [ordered]@{ 'app.name' = "O'Neil & Söhne"; 'db.password' = "it's\geheim'\"; 'paths.data' = 'D:\AK\projekt\Data'; 'db.port' = 6543; 'cloudflare.guard' = $true; 'app.url' = 'https://x.example/' }
    $r = Set-ConfigTemplateValues -Text $example -Values $v
    Assert-Equal 0 $r.Missing.Count 'fehlende Schluessel'
    Assert ($r.Text -match "'password' => 'it\\'s\\\\geheim\\'\\\\',") 'Escaping db.password'
    Assert ($r.Text -match "'data' => 'D:\\\\AK\\\\projekt\\\\Data',") 'Escaping paths.data'
    Assert ($r.Text -match "'guard' => true,") 'bool'
    Assert ($r.Text -match "'port' => 6543,") 'int'
    Assert ($r.Text -match "// Dokumente \(Content-addressed Storage\)") 'Kommentar erhalten'
    Assert ($r.Text -match "'CONFIG_VERSION' => \d+,") 'CONFIG_VERSION unveraendert'
    Assert-Equal (($example -split "`n").Count) (($r.Text -split "`n").Count) 'Zeilenzahl'
}
Test-Case 'Set-ConfigTemplateValues: unbekannter Schluessel wird gemeldet; Steuerzeichen abgelehnt' {
    $r = Set-ConfigTemplateValues -Text $example -Values ([ordered]@{ 'app.gibtsnicht' = 'x'; 'app.name' = 'y' })
    Assert-Equal 'app.gibtsnicht' ($r.Missing -join ',')
    $threw = $false
    try { ConvertTo-PhpLiteral "a`nb" | Out-Null } catch { $threw = $true }
    Assert $threw
}
Test-Case 'Write-ProjectConfig: echte config.example.php -> ohne BOM, php -l, Werte, Abgleich; python.exe optional' {
    $prog = Join-Path $tmp 'cfgtest/projekt'
    New-Item -ItemType Directory -Path $prog -Force | Out-Null
    Copy-Item (Join-Path $Vorlage 'config.example.php') $prog
    $in = (New-InstanceInput -Service $svc -Values (New-TestValues @{ MailHost = 'smtp.muster.de'; MailPort = '465'; MailEnc = 'ssl'; MailUser = 'u'; MailPass = "p'w\x"; MailFrom = 'no@muster.de'; MailEnabled = $true; CfTeam = 't'; CfAud = 'a'; CfGuard = $true })).Inst
    $plan = New-TestPlan $prog (Join-Path $tmp 'cfgdaten/projekt') $in
    $plan.DbName = 'projekt'; $plan.DbUser = 'projekt_user'; $plan.PythonExe = 'C:\Python312\python.exe'
    $file = Write-ProjectConfig -Plan $plan -DbPassword "Ab'c\d"
    Assert ([System.IO.File]::ReadAllBytes($file)[0] -eq [byte][char]'<') 'kein BOM'
    Assert (-not (Test-Path "$file.neu")) 'config.php.neu aufgeraeumt'
    $cfg = Read-InstalledConfig -ProgDir $prog -PhpExe $PhpExe
    Assert-Equal "Ab'c\d" $cfg.db.password
    Assert-Equal "p'w\x" $cfg.mail.password
    Assert-Equal 465 ([int]$cfg.mail.port); Assert-Equal $true $cfg.mail.enabled; Assert-Equal $true $cfg.cloudflare.guard
    Assert-Equal 'Projektvorlage' $cfg.mail.from_name 'mail.from_name = Dienstname'
    Assert-Equal 'Projektvorlage' $cfg.app.name 'app.name = Dienstname ohne Mandant'
    Assert-Equal 'muster' $cfg.app.installation
    Assert-Equal '' $cfg.session.name
    Assert-Equal $plan.Paths.Temp $cfg.paths.temp
    Assert-Equal 250 ([int]$cfg.uploads.max_mb)
    Assert ($null -eq $cfg.python) 'python.exe nicht in der Vorlage -> nicht gesetzt'
    $cmp = Invoke-Php @'
function keys($a, $p = '') { $o = []; foreach ($a as $k => $v) { $o[] = $p . $k; if (is_array($v)) { $o = array_merge($o, keys($v, $p . $k . '.')); } } return $o; }
$e = keys(require $argv[1]); $c = keys(require $argv[2]);
echo json_encode(['fehlt' => array_values(array_diff($e, $c)), 'zuviel' => array_values(array_diff($c, $e))]);
'@ @((Join-Path $prog 'config.example.php'), $file) | ConvertFrom-Json
    Assert-Equal 0 @($cmp.fehlt).Count "fehlende Schluessel: $($cmp.fehlt -join ',')"
    Assert-Equal 0 @($cmp.zuviel).Count "zusaetzliche Schluessel: $($cmp.zuviel -join ',')"
    $threw = $false
    try { Write-ProjectConfig -Plan $plan -DbPassword 'x' | Out-Null } catch { $threw = $_.Exception.Message -match 'existiert bereits' }
    Assert $threw 'vorhandene config.php wird nie ueberschrieben'
    # Vorlage mit python-Abschnitt
    $prog2 = Join-Path $tmp 'cfgtest/py'
    New-Item -ItemType Directory -Path $prog2 -Force | Out-Null
    $ex2 = $example -replace "(?m)^\];\s*$", "    'python' => [`n        'exe' => '',`n    ],`n];"
    [System.IO.File]::WriteAllText((Join-Path $prog2 'config.example.php'), $ex2)
    Assert (Test-ConfigTemplateKey -ExampleFile (Join-Path $prog2 'config.example.php') -Key 'python.exe') 'Schluessel erkannt'
    Assert (-not (Test-ConfigTemplateKey -ExampleFile (Join-Path $Vorlage 'config.example.php') -Key 'python.exe')) 'Vorlage ohne python'
    $plan.ProgDir = $prog2
    Write-ProjectConfig -Plan $plan -DbPassword 'x' | Out-Null
    Assert-Equal 'C:\Python312\python.exe' (Read-InstalledConfig -ProgDir $prog2 -PhpExe $PhpExe).python.exe
}

# =============================================================================
Write-Host "`n== app.key (7.3): erzeugen, nachtragen, nie ueberschreiben"
# Stand v0.39 (CONFIG_VERSION 4) und v0.37 (3, ohne app.key, app.key_previous, mail.redirect_to),
# gebaut aus der aktuellen config.example.php - neuere Vorlagen haben eine hoehere Version
$exampleV4 = $example -replace "'CONFIG_VERSION' => \d+,", "'CONFIG_VERSION' => 4,"
$exampleV3 = (($exampleV4 -split "`n") | Where-Object { $_ -notmatch "^\s*'(key|key_previous|redirect_to)' =>" }) -join "`n"
$exampleV3 = $exampleV3 -replace "'CONFIG_VERSION' => 4,", "'CONFIG_VERSION' => 3,"
function Test-SecretBoxKey([string]$Key) {
    $code = 'require $argv[1]; require $argv[2]; echo App\Support\SecretBox::parseKey(trim(fgets(STDIN))) === null ? "nein" : "ja";'
    $r = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @('-r', $code, (Join-Path $Vorlage 'src/Support/SecretBoxException.php'), (Join-Path $Vorlage 'src/Support/SecretBox.php'))) -StdIn ($Key + "`n") -Utf8Output -TimeoutSec 60
    return ($r.Output.Trim() -eq 'ja')
}
function New-OldInstall([string]$Name, [string]$ExampleNow = $exampleV4, [string]$ExampleThen = $exampleV3) {
    $prog = Join-Path $tmp "appkey/$Name"
    New-Item -ItemType Directory -Path $prog -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prog 'config.example.php'), $ExampleThen)
    $in = (New-InstanceInput -Service $svc -Values (New-TestValues @{ MailHost = 'smtp.muster.de'; MailPass = "p'w\x"; MailEnabled = $true })).Inst
    $plan = New-TestPlan $prog (Join-Path $tmp "appkeydaten/$Name") $in
    $plan.DbName = 'projekt'; $plan.DbUser = 'projekt_user'; $plan.Mode = 'update'; $plan.Kind = 'installed'
    Write-ProjectConfig -Plan $plan -DbPassword 'GEHEIM-db-123' | Out-Null
    # Update: neuer Programmcode bringt die neue config.example.php
    [System.IO.File]::WriteAllText((Join-Path $prog 'config.example.php'), $ExampleNow)
    return $plan
}
function Get-ConfigJson($Plan) { Invoke-Php 'echo json_encode(require $argv[1], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);' @((Join-Path $Plan.ProgDir 'config.php')) | ConvertFrom-Json }
function Get-Backups($Plan) { @(Get-ChildItem -LiteralPath (Get-BackupRoot -Plan $Plan) -Filter 'config.php.vor-snail-*' -ErrorAction SilentlyContinue) }

Test-Case 'New-AppKey / Test-AppKey: 44 Zeichen Base64 von 32 Byte, SecretBox::parseKey der Vorlage nimmt ihn' {
    $a = New-AppKey; $b = New-AppKey
    Assert-Equal 44 $a.Length; Assert ($a -ne $b) 'zufaellig'
    Assert-Equal 32 ([Convert]::FromBase64String($a)).Length
    Assert (Test-AppKey $a) 'gueltig'
    Assert (Test-SecretBoxKey $a) 'SecretBox::parseKey'
    foreach ($bad in @('', '   ', 'abc', ($a.Substring(0, 43) + 'x'), ([Convert]::ToBase64String((New-Object byte[] 31))), ([Convert]::ToBase64String((New-Object byte[] 33))), ($a.Substring(0, 40) + '!!!='))) {
        Assert (-not (Test-AppKey $bad)) "ungueltig: '$bad'"
    }
    Assert (Test-AppKey (" $a ")) 'Leerzeichen am Rand wie SecretBox (trim)'
}
Test-Case 'Neuinstallation: Write-ProjectConfig setzt app.key; app.key_previous und mail.redirect_to leer; Vorlage ohne app.key weiter installierbar' {
    $prog = Join-Path $tmp 'appkey/neu'
    New-Item -ItemType Directory -Path $prog -Force | Out-Null
    Copy-Item (Join-Path $Vorlage 'config.example.php') $prog
    $in = (New-InstanceInput -Service $svc -Values (New-TestValues)).Inst
    $plan = New-TestPlan $prog (Join-Path $tmp 'appkeydaten/neu') $in
    $plan.DbName = 'projekt'; $plan.DbUser = 'projekt_user'
    $key = New-AppKey
    Write-ProjectConfig -Plan $plan -DbPassword 'x' -AppKey $key | Out-Null
    $cfg = Get-ConfigJson $plan
    Assert-Equal $key $cfg.app.key; Assert-Equal '' $cfg.app.key_previous; Assert-Equal '' $cfg.mail.redirect_to
    Assert-Equal 'present' (Update-InstalledConfigKeys -Plan $plan).Status 'danach: vorhanden, nichts zu tun'
    $prog2 = Join-Path $tmp 'appkey/neu-alt'
    New-Item -ItemType Directory -Path $prog2 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prog2 'config.example.php'), $exampleV3)
    $plan.ProgDir = $prog2
    Write-ProjectConfig -Plan $plan -DbPassword 'x' -AppKey $key | Out-Null
    Assert ($null -eq (Get-ConfigJson $plan).app.key) 'Vorlage ohne app.key: nicht gesetzt'
    Assert-Equal 'none' (Update-InstalledConfigKeys -Plan $plan).Status 'Vorlage ohne app.key: nichts zu ergaenzen'
}

Write-Host "  -- Add-ConfigKeys (Text)"
$v4 = [ordered]@{ 'app.key' = 'K' * 43 + '='; 'app.key_previous' = ''; 'mail.redirect_to' = '' }
Test-Case 'Add-ConfigKeys: Schluessel fehlen -> vor dem ] des Bereichs eingefuegt, Einrueckung, Kommentare und alle Zeilen bleiben' {
    $r = Add-ConfigKeys -Text $exampleV3 -Values $v4
    Assert-Equal '' $r.Error
    Assert-Equal 'app.key,app.key_previous,mail.redirect_to' ($r.Changed -join ',')
    $old = $exampleV3 -split "`n"; $new = $r.Text -split "`n"
    Assert-Equal ($old.Count + 5) $new.Count 'je Bereich Kommentar + Schluessel'
    $j = 0
    foreach ($l in $new) { if ($j -lt $old.Count -and $l -ceq $old[$j]) { $j++ } }
    Assert-Equal $old.Count $j 'alle alten Zeilen unveraendert und in Reihenfolge'
    Assert ($r.Text -match "(?m)^        'key' => 'K{43}=',$") 'app.key mit Einrueckung der Nachbarn'
    Assert ($r.Text -match "(?m)^        'redirect_to' => '',\r?\n    \],") 'mail.redirect_to am Ende von mail'
    Assert ($r.Text -match "(?s)'app' => \[.*'key' => 'K.*?\],\s*//.*?'db' => \[") 'app.key im Bereich app'
}
Test-Case "Add-ConfigKeys: 'key' => '' vorhanden -> Literal ersetzt, Kommentar dahinter bleibt, Zeilenzahl gleich" {
    $t = $example -replace "'key' => '',", "'key' => '',   // Schluessel"
    $r = Add-ConfigKeys -Text $t -Values ([ordered]@{ 'app.key' = 'K' * 43 + '=' })
    Assert-Equal '' $r.Error
    Assert-Equal (($t -split "`n").Count) (($r.Text -split "`n").Count)
    Assert ($r.Text -match "'key' => 'K{43}=',   // Schluessel") $r.Text
    Assert ($r.Text -match "'key_previous' => ''") 'key_previous unberuehrt'
}
Test-Case 'Add-ConfigKeys: vorhandener Wert wird nie ersetzt; doppelt, inline, doppelte Anfuehrungszeichen, fehlender Bereich -> Fehler, Text gleich' {
    $t = $example -replace "'key' => '',", "'key' => 'abc',"
    $r = Add-ConfigKeys -Text $t -Values ([ordered]@{ 'app.key' = 'NEU' })
    Assert ($r.Error -match 'schon einen Wert') $r.Error; Assert ($r.Text -ceq $t) 'unveraendert'; Assert ($r.Error -notmatch 'abc|NEU') 'kein Wert in der Meldung'
    $faelle = @{
        doppelt = ($exampleV3 -replace "'name' => 'Projekt',", "'name' => 'Projekt',`n        'key' => '',`n        'key' => '',")
        inline  = "<?php`nreturn [`n    'CONFIG_VERSION' => 3,`n    'app' => ['name' => 'x', 'url' => 'y'],`n];`n"
        dquote  = ($exampleV3 -replace "'name' => 'Projekt',", "'name' => 'Projekt',`n        ""key"" => """",")
        zweimal = ($exampleV3 -replace "(?m)^\];", "    'app' => [`n        'x' => 1,`n    ],`n];")
        ohne    = "<?php`nreturn [`n    'db' => [`n        'host' => 'x',`n    ],`n];`n"
    }
    foreach ($n in $faelle.Keys) {
        $r = Add-ConfigKeys -Text $faelle[$n] -Values ([ordered]@{ 'app.key' = 'NEU' })
        Assert ($r.Error -ne '') "$n`: Fehler erwartet"
        Assert ($r.Text -ceq $faelle[$n]) "$n`: Text unveraendert"
        Assert-Equal 0 @($r.Changed).Count "$n`: nichts geaendert"
    }
}
Test-Case 'Add-ConfigKeys: letzte Zeile ohne Komma, verschachtelter Bereich mit eigenem key, CRLF, leerer Bereich' {
    $t = "<?php`r`nreturn [`r`n    'CONFIG_VERSION' => 3,`r`n    'app' => [`r`n        'name' => 'x',`r`n        'sub' => [`r`n            'key' => '',`r`n        ]`r`n    ],`r`n    'mail' => [`r`n        'host' => 'h' // ohne Komma`r`n    ],`r`n    'leer' => [`r`n    ],`r`n];`r`n"
    $r = Add-ConfigKeys -Text $t -Values ([ordered]@{ 'app.key' = 'A'; 'mail.redirect_to' = ''; 'leer.x' = 1 })
    Assert-Equal '' $r.Error
    Assert (-not ($r.Text -match "(?<!\r)\n")) 'nur CRLF'
    Assert ($r.Text.Contains("            'key' => '',`r`n        ],`r`n")) 'app.sub.key unberuehrt, Komma nach ] ergaenzt'
    Assert ($r.Text.Contains("        'key' => 'A',`r`n    ],")) 'app.key eingefuegt'
    Assert ($r.Text.Contains("'host' => 'h', // ohne Komma")) 'Komma vor dem Kommentar ergaenzt'
    Assert ($r.Text.Contains("    'leer' => [`r`n        // von SNAIL")) 'leerer Bereich: Einrueckung + 4'
    $lint = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @('-r', 'echo json_encode(eval(substr(stream_get_contents(STDIN), 5)));')) -StdIn $r.Text -Utf8Output
    $j = $lint.Output | ConvertFrom-Json
    Assert-Equal 'A' $j.app.key; Assert-Equal '' $j.app.sub.key; Assert-Equal '' $j.mail.redirect_to; Assert-Equal 1 $j.leer.x; Assert-Equal 'h' $j.mail.host
}
Test-Case 'Add-ConfigKeys: CONFIG_VERSION nur von erlaubtem Wert, oberste Ebene wird nie eingefuegt' {
    $r = Add-ConfigKeys -Text $exampleV3 -Values ([ordered]@{ 'CONFIG_VERSION' = 4 }) -Allowed @{ 'CONFIG_VERSION' = @('3') }
    Assert ($r.Text -match "'CONFIG_VERSION' => 4,") 'angehoben'
    $r = Add-ConfigKeys -Text $exampleV4 -Values ([ordered]@{ 'CONFIG_VERSION' = 4 }) -Allowed @{ 'CONFIG_VERSION' = @('3') }
    Assert ($r.Error -ne '') 'Version 4 ist kein erlaubter alter Wert'
    $r = Add-ConfigKeys -Text "<?php`nreturn [`n    'app' => [`n    ],`n];" -Values ([ordered]@{ 'CONFIG_VERSION' = 4 })
    Assert ($r.Error -match 'oberster Ebene') $r.Error
}

Write-Host "  -- Update-InstalledConfigKeys (Datei, php)"
Test-Case 'Update v0.37 -> v0.39: app.key nachgetragen, Sicherung, CONFIG_VERSION 4, alle anderen Werte gleich; zweiter Lauf aendert nichts' {
    $plan = New-OldInstall 'update'
    $file = Join-Path $plan.ProgDir 'config.php'
    $before = Get-ConfigJson $plan
    $bytes0 = [System.IO.File]::ReadAllBytes($file)
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'added' $r.Status $r.Text
    Assert-Equal 'app.key,app.key_previous,mail.redirect_to,CONFIG_VERSION' ($r.Changed -join ',')
    Assert (Test-SecretBoxKey $r.Key) 'gueltiger Schluessel'
    Assert ($r.Text -notmatch [regex]::Escape($r.Key)) 'Schluessel nicht in der Meldung'
    Assert (-not (Test-Path "$file.neu")) '.neu aufgeraeumt'
    $after = Get-ConfigJson $plan
    Assert-Equal $r.Key $after.app.key; Assert-Equal '' $after.app.key_previous; Assert-Equal '' $after.mail.redirect_to; Assert-Equal 4 $after.CONFIG_VERSION
    foreach ($o in @($before, $after)) { $o.app.PSObject.Properties.Remove('key'); $o.app.PSObject.Properties.Remove('key_previous'); $o.mail.PSObject.Properties.Remove('redirect_to'); $o.PSObject.Properties.Remove('CONFIG_VERSION') }
    Assert-Equal ($before | ConvertTo-Json -Depth 5 -Compress) ($after | ConvertTo-Json -Depth 5 -Compress) 'alle anderen Werte gleich'
    $bk = Get-Backups $plan
    Assert-Equal 1 $bk.Count 'Sicherung'
    Assert ($bk[0].DirectoryName -eq (Get-BackupRoot -Plan $plan)) 'in <Datenordner>\Sicherung'
    Assert-Equal ([Convert]::ToBase64String($bytes0)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($bk[0].FullName))) 'Sicherung = vorheriger Stand'
    Assert-Equal $bk[0].FullName $r.Backup
    # check der Vorlage: keine fehlenden Schluessel, keine Versionswarnung
    $cmp = Invoke-Php 'require $argv[1]; [$c] = App\Support\Config::tryLoad($argv[2]); echo json_encode(App\Support\Config::comparisonMessages($c, $argv[3]));' @((Join-Path $Vorlage 'src/Support/Config.php'), $file, (Join-Path $plan.ProgDir 'config.example.php'))
    Assert-Equal '[]' $cmp.Trim() "Abgleich mit der Vorlage: $cmp"
    # zweiter Lauf
    $bytes1 = [System.IO.File]::ReadAllBytes($file)
    $r2 = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'present' $r2.Status; Assert-Equal '' $r2.Key; Assert-Equal 0 @($r2.Changed).Count
    Assert-Equal ([Convert]::ToBase64String($bytes1)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file))) 'zweiter Lauf: Bytes gleich'
    Assert-Equal 1 (Get-Backups $plan).Count 'keine weitere Sicherung'
}
Test-Case 'Vorhandener gueltiger Schluessel bleibt; nur fehlende Nachbarn ergaenzt' {
    $plan = New-OldInstall 'vorhanden'
    $file = Join-Path $plan.ProgDir 'config.php'
    $key = New-AppKey
    $t = [System.IO.File]::ReadAllText($file) -replace "('installation' => '[^']*',)", "`$1`n        'key' => '$key',"
    [System.IO.File]::WriteAllText($file, $t)
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'present' $r.Status $r.Text; Assert-Equal '' $r.Key
    Assert-Equal 'app.key_previous,mail.redirect_to,CONFIG_VERSION' ($r.Changed -join ',')
    Assert-Equal $key (Get-ConfigJson $plan).app.key 'Schluessel unveraendert'
}
Test-Case 'Leerer app.key in einer v4-config.php wird gefuellt; CONFIG_VERSION bleibt 4' {
    $plan = New-OldInstall 'leer' $exampleV4 $exampleV4
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'added' $r.Status $r.Text
    Assert-Equal 'app.key' ($r.Changed -join ',')
    $c = Get-ConfigJson $plan
    Assert-Equal $r.Key $c.app.key; Assert-Equal 4 $c.CONFIG_VERSION
}
Test-Case 'Ungueltiger app.key: nichts geaendert, Warnung, keine Sicherung' {
    $plan = New-OldInstall 'ungueltig' $exampleV4 $exampleV4
    $file = Join-Path $plan.ProgDir 'config.php'
    $t = ([System.IO.File]::ReadAllText($file) -replace "'key' => '',", "'key' => 'kaputt',") -replace "(?m)^\s*'redirect_to' => '',\r?\n", ''
    [System.IO.File]::WriteAllText($file, $t)
    $bytes0 = [System.IO.File]::ReadAllBytes($file)
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'invalid' $r.Status; Assert-Equal '' $r.Key; Assert ($r.Text -match 'ändert nichts') $r.Text
    Assert-Equal ([Convert]::ToBase64String($bytes0)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file))) 'unveraendert (auch redirect_to nicht ergaenzt)'
    Assert-Equal 0 (Get-Backups $plan).Count
}
Test-Case 'Nicht automatisch moeglich (app in einer Zeile): Status manual mit Schluessel zum Selbsteintragen, Datei unveraendert' {
    $plan = New-OldInstall 'manuell'
    $file = Join-Path $plan.ProgDir 'config.php'
    [System.IO.File]::WriteAllText($file, "<?php`nreturn [`n    'CONFIG_VERSION' => 3,`n    'app' => ['name' => 'x', 'service' => 'projekt'],`n    'db' => ['password' => 'GEHEIM'],`n];`n")
    $bytes0 = [System.IO.File]::ReadAllBytes($file)
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'manual' $r.Status $r.Text
    Assert ($r.Text -match '\.$') "Satzende mit Punkt: $($r.Text)"
    Assert (Test-AppKey $r.Key) 'Vorschlag gueltig'
    Assert ($r.Text -notmatch 'GEHEIM') 'kein Wert in der Meldung'
    Assert-Equal ([Convert]::ToBase64String($bytes0)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file))) 'unveraendert'
    Assert (-not (Test-Path "$file.neu")); Assert-Equal 0 (Get-Backups $plan).Count
}
Test-Case 'config.php mit BOM bleibt mit BOM; CONFIG_VERSION bleibt 3, wenn noch andere Schluessel fehlen' {
    $exV2 = $exampleV3 -replace "(?s)\s*// -+\s*// HTTP-Client.*?'http' => \[.*?\],", ''
    Assert ($exV2 -notmatch "'http' =>") 'Testvorlage ohne http'
    $plan = New-OldInstall 'bom' $exampleV4 $exV2
    $file = Join-Path $plan.ProgDir 'config.php'
    [System.IO.File]::WriteAllBytes($file, [byte[]](@(0xEF, 0xBB, 0xBF) + [System.IO.File]::ReadAllBytes($file)))
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'added' $r.Status $r.Text
    Assert-Equal 'app.key,app.key_previous,mail.redirect_to' ($r.Changed -join ',') 'ohne CONFIG_VERSION'
    $b = [System.IO.File]::ReadAllBytes($file)
    Assert ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF -and $b[3] -eq [byte][char]'<') 'BOM erhalten'
    Assert-Equal 3 (Read-InstalledConfig -ProgDir $plan.ProgDir -PhpExe $PhpExe).CONFIG_VERSION
}
Test-Case 'PHP-Vergleich nennt nur Schluesselnamen, nie Werte (auch bei Abweichung)' {
    $plan = New-OldInstall 'vergleich'
    $file = Join-Path $plan.ProgDir 'config.php'
    $neu = Join-Path $plan.ProgDir 'anders.php'
    [System.IO.File]::WriteAllText($neu, ([System.IO.File]::ReadAllText($file) -replace 'GEHEIM-db-123', 'ANDERS-db-456'))
    $want = '{"app.key":"' + ('W' * 43) + '="}'
    $j = Invoke-PhpConfigHelper -PhpExe $PhpExe -Code $script:PhpConfigVerify -Arguments @($file, $neu, (Join-Path $plan.ProgDir 'config.example.php')) -StdIn $want
    $txt = $j | ConvertTo-Json -Compress -Depth 5
    Assert (-not $j.ok) 'abweichend'
    Assert (@($j.differs) -contains 'db.password') $txt
    Assert (@($j.wrong) -contains 'app.key') $txt
    Assert ($txt -notmatch 'GEHEIM|ANDERS|WWWW') "keine Werte: $txt"
    $s = Invoke-PhpConfigHelper -PhpExe $PhpExe -Code $script:PhpConfigState -Arguments @($file, (Join-Path $plan.ProgDir 'config.example.php'))
    Assert (($s | ConvertTo-Json -Compress -Depth 5) -notmatch 'GEHEIM|smtp\.muster') 'Zustand ohne Werte'
    Assert-Equal 'missing' $s.keys.'app.key'.state
}
Test-Case 'Zugangsdatei: app_key mit Hinweis' {
    $plan = New-OldInstall 'zugang'
    $k = New-AppKey
    $f = Save-InstallCredentials -Plan $plan -Values @{ app_key = $k }
    Assert-Equal $k (Read-KeyValueFile $f)['app_key']
    Assert (([System.IO.File]::ReadAllText($f)) -match 'Passwortmanager ablegen - ohne ihn sind gespeicherte Passwoerter verloren') 'Hinweis'
}

# =============================================================================
Write-Host "`n== Audio-Grenze uploads.audio_max_mb (D5, CONFIG_VERSION 6)"
# Stand 5 (ohne Audio) und 6 (mit), gebaut aus der aktuellen config.example.php
$exampleV5 = ((($example -split "`n") | Where-Object { $_ -notmatch "^\s*'(audio_max_mb|allow_lan_http)' =>" }) -join "`n") -replace "'CONFIG_VERSION' => \d+,", "'CONFIG_VERSION' => 5,"
$exampleV6 = ($exampleV5 -replace "'CONFIG_VERSION' => 5,", "'CONFIG_VERSION' => 6,") -replace "(?m)^(\s*)'max_mb' => (\d+),", "`$1'max_mb' => `$2,`n`$1// Grenze fuer Audiodateien (Transkription)`n`$1'audio_max_mb' => 300,"
function New-AudioInstall([string]$Name, [string]$Then = $exampleV5, [string]$Now = $exampleV6) {
    $prog = Join-Path $tmp "audio/$Name"
    New-Item -ItemType Directory -Path $prog -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prog 'config.example.php'), $Then)
    $in = (New-InstanceInput -Service $svc -Values (New-TestValues)).Inst
    $plan = New-TestPlan $prog (Join-Path $tmp "audiodaten/$Name") $in
    $plan.DbName = 'projekt'; $plan.DbUser = 'projekt_user'; $plan.Mode = 'update'; $plan.Kind = 'installed'
    Write-ProjectConfig -Plan $plan -DbPassword 'GEHEIM-db-123' -AppKey (New-AppKey) | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prog 'config.example.php'), $Now)
    return $plan
}
# --- 7.15: Virenscanner-Ausnahmen und db.host -------------------------------------
# Defender und Dienste als Attrappen (Funktionen haben Vorrang vor Cmdlets)
$script:Mp = $null
function Set-MpFake([bool]$Installed = $true, [bool]$AvOn = $true, [string]$Mode = 'Normal', [string[]]$Ex = @(), [bool]$Sticky = $true, [string[]]$Running = @(), [bool]$Throw = $false) {
    $script:Mp = [pscustomobject]@{ Installed = $Installed; AvOn = $AvOn; Mode = $Mode; Ex = [System.Collections.Generic.List[string]]::new([string[]]@($Ex)); Sticky = $Sticky; Running = @($Running); Throw = $Throw; Added = @(); Removed = @() }
    if ($Installed) {
        Set-Item function:script:Get-MpComputerStatus {
            [CmdletBinding()] param()
            if ($script:Mp.Throw) { throw 'Dienst WinDefend gestoppt' }
            [pscustomobject]@{ AMRunningMode = $script:Mp.Mode; AntivirusEnabled = $script:Mp.AvOn; RealTimeProtectionEnabled = $script:Mp.AvOn }
        }
    } else { Remove-Item -LiteralPath function:Get-MpComputerStatus -ErrorAction SilentlyContinue }
    # ohne Defender gibt es auch Add-MpPreference nicht
    if ($Installed) { Set-Item function:script:Add-MpPreference ${function:Add-MpPreferenceFake} }
    else { Remove-Item -LiteralPath function:Add-MpPreference -ErrorAction SilentlyContinue }
}
function Get-MpPreference { [CmdletBinding()] param() [pscustomobject]@{ ExclusionPath = @($script:Mp.Ex) } }
function Add-MpPreferenceFake { [CmdletBinding()] param([string[]]$ExclusionPath) $script:Mp.Added += $ExclusionPath; if ($script:Mp.Sticky) { foreach ($p in $ExclusionPath) { if (-not $script:Mp.Ex.Contains($p)) { $script:Mp.Ex.Add($p) } } } }
function Remove-MpPreference { [CmdletBinding()] param([string[]]$ExclusionPath) $script:Mp.Removed += $ExclusionPath; foreach ($p in $ExclusionPath) { [void]$script:Mp.Ex.Remove($p) } }
function Get-Service { [CmdletBinding()] param([string]$Name) foreach ($r in $script:Mp.Running) { if ($r -like $Name) { [pscustomobject]@{ Name = $r; Status = 'Running' } } } }
$avPaths = [pscustomobject]@{ Data = 'D:\AK\projekt\Data'; Cache = 'D:\AK\projekt\Cache'; Logs = 'D:\AK\projekt\Logs'; Temp = 'D:\AK\projekt\Temp' }
$avList = Get-AvList -ProgDir ''

Test-Case 'Virenscanner: eingebaute Liste = tools/virenscanner.json der Vorlage (format 1, ASCII), Liste aus dem Programmordner hat Vorrang' {
    Assert ($script:AvListFallback -cmatch '^[\x00-\x7E]+$') 'nur ASCII'
    Assert-Equal 'programm,paths.temp,paths.cache' ($avList.Folders -join ',')
    Assert-Equal 'paths.data' ($avList.Never -join ',')
    Assert (@($avList.Services | Where-Object { $_.dienst -eq 'SentinelAgent' }).Count -eq 1) 'Dienste'
    $vf = Join-Path $Vorlage 'tools/virenscanner.json'
    if (Test-Path -LiteralPath $vf) {
        $a = Get-Content -LiteralPath $vf -Raw | ConvertFrom-Json; $b = $script:AvListFallback | ConvertFrom-Json
        Assert-Equal ($a.dienste | ConvertTo-Json -Compress) ($b.dienste | ConvertTo-Json -Compress) 'Dienste wie in der Vorlage'
        Assert-Equal ($a.ausnahmen | ConvertTo-Json -Compress) ($b.ausnahmen | ConvertTo-Json -Compress) 'Ausnahmen wie in der Vorlage'
    } else { Write-Host '         (Vorlage ohne tools/virenscanner.json - Abgleich entfaellt)' }
    $pd = Join-Path $tmp 'av/prog'; New-Item -ItemType Directory -Path (Join-Path $pd 'tools') -Force | Out-Null
    $own = '{"format":1,"ausnahmen":{"ordner":["programm"],"nicht":["paths.data"]},"dienste":[{"dienst":"x","produkt":"X-Scan"}]}'
    [System.IO.File]::WriteAllText((Join-Path $pd 'tools/virenscanner.json'), $own)
    $l = Get-AvList -ProgDir $pd
    Assert ($l.Source -like '*virenscanner.json' -and ($l.Folders -join ',') -eq 'programm') $l.Source
    [System.IO.File]::WriteAllText((Join-Path $pd 'tools/virenscanner.json'), '{"format":2}')
    $l = Get-AvList -ProgDir $pd
    Assert ($l.Source -match 'eingebaute Kopie' -and $l.Source -match 'Vorlage v3\.16' -and $l.Folders.Count -eq 3) "Format 2 -> Kopie mit Herkunft: $($l.Source)"
}
Test-Case 'Virenscanner: Ordner = Programm, Temp, Cache; nie Data und nie ein Ordner, der Data enthaelt' {
    $t = Get-AvTargets -List $avList -ProgDir 'C:\AK\projekt\' -Paths $avPaths
    Assert-Equal 'C:\AK\projekt|D:\AK\projekt\Temp|D:\AK\projekt\Cache' (@($t.Targets | ForEach-Object { $_.Path }) -join '|')
    Assert-Equal 'Programmordner,Temp,Cache' (@($t.Targets | ForEach-Object { $_.Name }) -join ',')
    $bad = [pscustomobject]@{ Data = 'D:\AK\projekt\Data'; Cache = 'D:\AK\projekt'; Temp = 'd:\ak\projekt\data' }
    $t = Get-AvTargets -List $avList -ProgDir 'C:\AK\projekt' -Paths $bad
    Assert-Equal 'C:\AK\projekt' (@($t.Targets | ForEach-Object { $_.Path }) -join '|') 'Temp = Data und Cache = Elternordner von Data fallen weg'
    Assert-Equal 2 @($t.Skipped).Count ($t.Skipped -join ' | ')
    $t = Get-AvTargets -List $avList -ProgDir 'C:\AK\projekt' -Paths $null
    Assert-Equal 'C:\AK\projekt' (@($t.Targets | ForEach-Object { $_.Path }) -join '|') 'ohne Pfade nur der Programmordner'
    Assert (Test-AvCovered 'D:\AK\projekt\Temp' @('d:\ak\projekt\')) 'Elternordner deckt ab'
    Assert (-not (Test-AvCovered 'D:\AK\projekt2' @('D:\AK\projekt'))) 'Praefix ohne \ deckt nicht ab'
    Assert (-not (Test-AvCovered 'D:\AK\projekt' @('D:\'))) 'Laufwerk allein zaehlt nicht'
}
Test-Case 'Virenscanner: Erkennung - aktiv, passiv, aus, fehlt, Fehler, andere Dienste' {
    Set-MpFake; $s = Get-AvStatus -List $avList; Assert ($s.Active -and $s.Defender -eq 'aktiv' -and $null -ne $s.Exclusions) $s.Text
    Set-MpFake -Mode 'Passive Mode'; Assert-Equal 'passiv' (Get-AvStatus -List $avList).Defender
    Set-MpFake -Mode 'SxS Passive Mode'; Assert-Equal 'passiv' (Get-AvStatus -List $avList).Defender
    Set-MpFake -Mode 'EDR Block Mode'; Assert-Equal 'passiv' (Get-AvStatus -List $avList).Defender
    Set-MpFake -AvOn $false; Assert-Equal 'aus' (Get-AvStatus -List $avList).Defender
    Set-MpFake -Throw $true; Assert-Equal 'unbekannt' (Get-AvStatus -List $avList).Defender
    Set-MpFake -Installed $false; $s = Get-AvStatus -List $avList; Assert ($s.Defender -eq 'fehlt' -and -not $s.Active) $s.Text
    Set-MpFake -Running @('ekrn', 'SAVService', 'SEDService', 'Sense'); $s = Get-AvStatus -List $avList
    Assert-Equal 'ESET,Sophos' ($s.Others -join ',') 'je Produkt einmal, Sense (MDE) zaehlt nicht'
    Assert-Equal 1 @($s.Infos).Count ('Sense als Hinweis: ' + ($s.Infos -join ','))
    Set-MpFake -Running @('AVP21.3', 'SEDService'); $s = Get-AvStatus -List $avList
    Assert-Equal 'Kaspersky,Sophos' (($s.Others | Sort-Object) -join ',') 'Platzhalter AVP*, Dienstname SEDService'
    foreach ($d in $avList.Services) { Assert ([string]$d.dienst -notmatch ' ') "Dienstname ohne Leerzeichen: $($d.dienst)"; Assert (@('fremd', 'info') -contains [string]$d.art) "art: $($d.dienst)" }
    Set-MpFake -Ex @('N/A: Must be an administrator to view exclusions'); Assert ($null -eq (Get-AvStatus -List $avList).Exclusions) 'verborgen = nicht lesbar'
}
Test-Case 'Virenscanner: Defender aktiv - setzt nur Fehlendes, zweiter Lauf nichts, Data nie' {
    Set-MpFake -Ex @('C:\AK\projekt\')
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert-Equal 'D:\AK\projekt\Temp|D:\AK\projekt\Cache' ($script:Mp.Added -join '|') 'nur die fehlenden'
    Assert ($r.Level -eq 'Ok' -and $r.Summary -match '3 Ausnahmen \(2 neu, 1 vorhanden\)') $r.Summary
    Assert (@($script:Mp.Ex | Where-Object { $_ -match 'Data' }).Count -eq 0) 'Data nie'
    $script:Mp.Added = @()
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert-Equal 0 @($script:Mp.Added).Count 'zweiter Lauf: nichts'
    Assert ($r.Summary -match '\(0 neu, 3 vorhanden\)') $r.Summary
    # nur pruefen (abgewaehlt bzw. Seite Pruefen)
    Set-MpFake
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths -CheckOnly
    Assert ($script:Mp.Added.Count -eq 0 -and $r.Level -eq 'Warn' -and $r.Missing.Count -eq 3) $r.Summary
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths -CheckOnly -BeforeRun
    Assert ($r.Level -eq 'Info' -and $r.Rows[0].Text -match 'traegt der Lauf ein') $r.Rows[0].Text
}
Test-Case 'Virenscanner: Gruppenrichtlinie (Eintrag wirkt nicht) und Fehler beim Eintragen -> Warnung mit Pfaden' {
    Set-MpFake -Sticky $false
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($r.Level -eq 'Warn' -and $r.Missing.Count -eq 3 -and $r.Rows[-1].Text -match 'Gruppenrichtlinie') $r.Rows[-1].Text
    Assert ($r.Summary -match 'NICHT gesetzt' -and $r.Summary -match 'D:\\AK\\projekt\\Cache') $r.Summary
    Set-MpFake
    Set-Item function:script:Add-MpPreference { [CmdletBinding()] param([string[]]$ExclusionPath) throw 'Zugriff verweigert' }
    try {
        $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
        Assert ($r.Level -eq 'Warn' -and $r.Rows[-1].Text -match 'Zugriff verweigert') $r.Rows[-1].Text
    } finally {
        Set-Item function:script:Add-MpPreference ${function:Add-MpPreferenceFake}
    }
}
Test-Case 'Virenscanner: Ausnahmen IMMER setzen, wenn Defender da ist (auch passiv/aus); anderer Scanner zusaetzlich Warnung; ohne Defender nur Hinweis' {
    Set-MpFake -Mode 'Passive Mode' -Running @('SentinelAgent')
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert-Equal 3 @($script:Mp.Added).Count 'Defender passiv: trotzdem setzen'
    Assert ($r.Level -eq 'Warn' -and $r.Summary -match 'SentinelOne erkannt - dort ausnehmen: C:\\AK\\projekt; D:\\AK\\projekt\\Temp; D:\\AK\\projekt\\Cache' -and $r.Summary -match 'Defender passiv' -and $r.Summary -match '3 Ausnahmen \(3 neu') $r.Summary
    Assert (@($r.Rows | Where-Object { $_.Text -match 'trotzdem gesetzt' }).Count -eq 1) 'Hinweis passiv'
    Assert ($r.Summary -notmatch 'Data') 'Data nicht in der Liste'
    Set-MpFake -Mode 'Passive Mode'
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($script:Mp.Added.Count -eq 3 -and $r.Level -eq 'Warn' -and @($r.Rows | Where-Object { $_.Text -match 'kein bekannter anderer Virenscanner' }).Count -eq 1) $r.Summary
    Set-MpFake -AvOn $false
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($script:Mp.Added.Count -eq 3 -and $r.Level -eq 'Ok' -and $r.Summary -match '^Defender aus \| Defender - 3 Ausnahmen') $r.Summary
    Set-MpFake -Throw $true
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($script:Mp.Added.Count -eq 3) ('Status nicht lesbar: trotzdem setzen - ' + $r.Summary)
    Set-MpFake -Installed $false
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($r.Level -eq 'Info' -and $r.Summary -match '^kein Virenscanner erkannt' -and $r.Rows[0].Text -match 'Add-MpPreference nicht verfuegbar') $r.Summary
    Set-MpFake -Installed $false -Running @('ekrn')
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($r.Level -eq 'Warn' -and $r.Summary -match 'ESET erkannt' -and $r.Summary -match 'keine Defender-Ausnahmen') $r.Summary
    # Defender aktiv UND anderer Scanner: beides
    Set-MpFake -Running @('CSFalconService')
    $r = Invoke-AvExclusions -List $avList -ProgDir 'C:\AK\projekt' -Paths $avPaths
    Assert ($script:Mp.Added.Count -eq 3 -and $r.Summary -match 'CrowdStrike Falcon erkannt' -and $r.Summary -match 'Defender - 3 Ausnahmen') $r.Summary
    foreach ($x in $r.Rows) { Assert ($x.Text -cmatch '^[\x20-\x7E]+$') "nur ASCII: $($x.Text)" }
}
Test-Case 'Virenscanner: verwaiste Ausnahmen nur unter C:\AK bzw. dem Datenstamm, deren Ordner fehlt' {
    $root = Join-Path $tmp 'avroot'; New-Item -ItemType Directory -Path (Join-Path $root 'da') -Force | Out-Null
    $ex = @((Join-Path $root 'da'), (Join-Path $root 'weg'), (Join-Path $root 'weg\Cache'), $root, '/anderswo/weg', (Join-Path $root '*.tmp'))
    if (-not $IsWindows) { $ex = $ex | ForEach-Object { $_.Replace('/', '\') } }
    # unter Linux gibt es keine Laufwerkspfade - Test-Path mit / pruefen
    $o = @(Get-AvOrphans -Exclusions $ex -Roots @($root.Replace('/', '\')))
    if ($IsWindows) { Assert-Equal 2 $o.Count ($o -join ' | ') }
    Assert (@($o | Where-Object { $_ -match 'weg$' }).Count -eq 1 -and @($o | Where-Object { $_ -match '\\da$' }).Count -eq 0 -or -not $IsWindows) ($o -join ' | ')
    Assert (@($o | Where-Object { $_ -eq $root.Replace('/', '\') -or $_ -like '*anderswo*' -or $_ -like '*`**' }).Count -eq 0) 'Wurzel, fremde Pfade und Platzhalter nie'
    Set-MpFake -Ex @('C:\AK\alt', 'C:\AK\projekt')
    $t = Remove-AvOrphans -Paths @('C:\AK\alt')
    Assert ($t -match 'entfernt' -and ($script:Mp.Ex -join ',') -eq 'C:\AK\projekt') $t
    Assert-Equal '' (Remove-AvOrphans -Paths @()) 'leer: nichts'
    # Pfade von WIPP (defender-ausnahmen.json) nie als verwaist
    $wj = Join-Path $tmp 'av/defender-ausnahmen.json'
    [System.IO.File]::WriteAllText($wj, '{"format":1,"gesetzt_von_wipp":["C:\\Program Files\\PHP"],"vorhanden":["D:\\AK\\alt"],"defender_aktiv":true,"fremd_virenscanner":[]}')
    Assert-Equal 'C:\Program Files\PHP|D:\AK\alt' ((Get-WippAvPaths -Path $wj) -join '|')
    Assert-Equal 0 @(Get-WippAvPaths -Path (Join-Path $tmp 'av/fehlt.json')).Count 'ohne Datei'
    if ($IsWindows) { Assert-Equal 0 @(Get-AvOrphans -Exclusions @('D:\AK\alt') -Roots @('D:\AK') -Keep (Get-WippAvPaths -Path $wj)).Count 'WIPP-Pfad bleibt' }
    Assert-Equal 0 @(Get-AvOrphans -Exclusions @('Q:\AK\alt') -Roots @('Q:\AK') -Keep @('q:\ak\alt\')).Count 'Keep schlaegt verwaist'
}
Test-Case 'Virenscanner: Schritt avexcl nach folders, nie fatal, Titel je Haekchen; Fertig-Zeile; Knopf und Haekchen' {
    $p = [pscustomobject]@{ Mode = 'install'; Kind = 'new'; Inst = [pscustomobject]@{ Firewall = $false }; DmsRole = 'local'; AvExcl = $true; Source = $null; ProgDir = 'C:\AK\x'; SkipBackup = $false }
    $keys = @(Get-StepPlan -Plan $p | ForEach-Object { $_.Key })
    Assert-Equal ([array]::IndexOf($keys, 'folders') + 1) ([array]::IndexOf($keys, 'avexcl')) ($keys -join ',')
    $st = @(Get-StepPlan -Plan $p | Where-Object { $_.Key -eq 'avexcl' })[0]
    Assert (-not $st.Fatal -and $st.Title -match 'nicht Data') $st.Title
    $p.AvExcl = $false
    Assert ((@(Get-StepPlan -Plan $p | Where-Object { $_.Key -eq 'avexcl' })[0]).Title -match 'nur pruefen') 'abgewaehlt'
    foreach ($m in @('update', 'repeat')) { $p.Mode = $m; Assert (@(Get-StepPlan -Plan $p | Where-Object { $_.Key -eq 'avexcl' }).Count -eq 1) $m }
    $src = Get-Content -Raw -LiteralPath $skript
    Assert ($src -match '"Virenscanner: \{0\}" -f \$r\.Av\.Summary') 'Fertig-Zeile'
    Assert ($src -match '\$plan\.AvExcl = \[bool\]\$script:ChkAvExcl\.Checked') 'Haekchen -> Plan'
    Assert ($src -match '\$script:BtnPerf\.Add_Click\(\{ Show-PerfDialog \}\)') 'Knopf'
    Assert ($src -match "abgewaehlt \(nichts eingetragen\)") 'abgewaehlt im Bericht'
}
Test-Case 'db.host: 127.0.0.1 statt localhost nur, wenn PostgreSQL dort antwortet; Hinweis bei vorhandener config.php' {
    Assert-Equal '127.0.0.1' (Get-ConfigDbHost -PgHost 'localhost' -Ipv4Ok $true)
    Assert-Equal '127.0.0.1' (Get-ConfigDbHost -PgHost 'LocalHost' -Ipv4Ok $true)
    Assert-Equal 'localhost' (Get-ConfigDbHost -PgHost 'localhost' -Ipv4Ok $false) 'antwortet nicht: bleibt'
    Assert-Equal 'db.intern' (Get-ConfigDbHost -PgHost 'db.intern' -Ipv4Ok $true) 'andere Hosts bleiben'
    Assert ((Get-DbHostHint 'localhost') -match '127\.0\.0\.1 empfohlen') 'Hinweis'
    Assert-Equal '' (Get-DbHostHint '127.0.0.1')
    $l = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0); $l.Start(); $port = $l.LocalEndpoint.Port
    try { Assert (Test-Loopback4 -Port $port) 'offener Port' } finally { $l.Stop() }
    Assert (-not (Test-Loopback4 -Port $port)) 'geschlossener Port'
    $src = Get-Content -Raw -LiteralPath $skript
    Assert ($src -match '\$dbHost = Get-ConfigDbHost -PgHost \$pg\.Host -Ipv4Ok \$tcp') 'Pruefen setzt Pg.Host fuer die neue config.php'
}
Test-Case 'db.host: vorhandene config.php von localhost auf 127.0.0.1 (Sicherung, alle anderen Werte gleich), zweiter Lauf nichts' {
    $plan = New-AudioInstall 'dbhost' $example $example
    $before = Get-ConfigJson $plan
    Assert-Equal 'localhost' $before.db.host 'Ausgang'
    $l = $null
    try { $l = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, [int]$before.db.port); $l.Start() } catch { $l = $null }   # sonst laeuft PostgreSQL dort
    try {
        $r = Set-InstalledDbHost -Plan $plan -Port 5432
        Assert $r.Ok $r.Text
        $after = Get-ConfigJson $plan
        Assert-Equal '127.0.0.1' $after.db.host
        $before.db.host = '127.0.0.1'
        Assert-Equal ($before | ConvertTo-Json -Depth 5 -Compress) ($after | ConvertTo-Json -Depth 5 -Compress) 'alle anderen Werte gleich'
        Assert ((Get-Backups $plan).Count -ge 1) 'Sicherung'
        $r2 = Set-InstalledDbHost -Plan $plan -Port 5432
        Assert ($r2.Ok -and $r2.Text -match 'nichts zu aendern') $r2.Text
    } finally { if ($l) { $l.Stop() } }
    # PostgreSQL antwortet nicht auf 127.0.0.1 -> unveraendert
    $plan2 = New-AudioInstall 'dbhost2' $example $example
    $cf = Join-Path $plan2.ProgDir 'config.php'
    $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0); $probe.Start(); $free = $probe.LocalEndpoint.Port; $probe.Stop()
    [System.IO.File]::WriteAllText($cf, ([System.IO.File]::ReadAllText($cf) -replace "('port'\s*=>\s*)$([int]$before.db.port)", "`${1}$free"))
    $bytes = [System.IO.File]::ReadAllBytes($cf)
    $r3 = Set-InstalledDbHost -Plan $plan2 -Port $free
    Assert (-not $r3.Ok -and $r3.Text -match 'antwortet nicht') $r3.Text
    Assert-Equal ([Convert]::ToBase64String($bytes)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($cf))) 'config.php unveraendert'
}
Test-Case 'Get-UploadLimitBytes: ohne Audio wie bisher, mit Audio max * 1 MiB + 10 MiB' {
    Assert-Equal ([long](26 * 1048576)) (Get-UploadLimitBytes -MaxMb 25) 'Rueckfall +1 MB'
    Assert-Equal ([long]325058560) (Get-UploadLimitBytes -MaxMb 25 -AudioMaxMb 300) '300 MB'
    Assert-Equal ([long](500 * 1048576 + 10485760)) (Get-UploadLimitBytes -MaxMb 500 -AudioMaxMb 300) 'max_mb groesser'
    Assert-Equal ([long](250 * 1048576 + 10485760)) (Get-UploadLimitBytes -MaxMb 250 -AudioMaxMb 100)
}
Test-Case 'Get-ExampleAudioMaxMb: fehlt -> $null, Wert aus der Vorlage, ungueltig -> 300' {
    $d = Join-Path $tmp 'audio/ex'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    $f = Join-Path $d 'config.example.php'
    [System.IO.File]::WriteAllText($f, $exampleV5); Assert ($null -eq (Get-ExampleAudioMaxMb -ExampleFile $f -PhpExe $PhpExe)) 'Stand 5: Rueckfall'
    [System.IO.File]::WriteAllText($f, $exampleV6); Assert-Equal 300 (Get-ExampleAudioMaxMb -ExampleFile $f -PhpExe $PhpExe)
    [System.IO.File]::WriteAllText($f, ($exampleV6 -replace "'audio_max_mb' => 300,", "'audio_max_mb' => 450,")); Assert-Equal 450 (Get-ExampleAudioMaxMb -ExampleFile $f -PhpExe $PhpExe)
    [System.IO.File]::WriteAllText($f, ($exampleV6 -replace "'audio_max_mb' => 300,", "'audio_max_mb' => '',")); Assert-Equal 300 (Get-ExampleAudioMaxMb -ExampleFile $f -PhpExe $PhpExe) 'ungueltig -> Standard'
    Assert ($null -eq (Get-ExampleAudioMaxMb -ExampleFile (Join-Path $d 'fehlt.php') -PhpExe $PhpExe)) 'ohne Datei'
}
Test-Case 'Get-PlanAudioMaxMb: Rueckfall ohne Vorlagen-Schluessel, sonst config.php vor info vor Vorlage' {
    $p = [pscustomobject]@{ TemplateAudioMaxMb = $null; ExistingConfig = [pscustomobject]@{ uploads = [pscustomobject]@{ audio_max_mb = 120 } }; Inst = $null }
    Assert ($null -eq (Get-PlanAudioMaxMb -Plan $p)) 'Vorlage ohne Schluessel: wie bisher, auch wenn die config.php ihn hat'
    $p.TemplateAudioMaxMb = 300
    Assert-Equal 120 (Get-PlanAudioMaxMb -Plan $p) 'Wert der config.php'
    $p.ExistingConfig = [pscustomobject]@{ uploads = [pscustomobject]@{ max_mb = 25 } }
    $p.Inst = [pscustomobject]@{ Instance = [pscustomobject]@{ UploadsAudioMaxMb = 200 } }
    Assert-Equal 200 (Get-PlanAudioMaxMb -Plan $p) 'aus info'
    $p.Inst = [pscustomobject]@{ Instance = [pscustomobject]@{ UploadsAudioMaxMb = $null } }
    Assert-Equal 300 (Get-PlanAudioMaxMb -Plan $p) 'Wert, den SNAIL schreibt'
}
Test-Case 'Neuinstallation: Write-ProjectConfig schreibt uploads.audio_max_mb nur mit Vorlage 6' {
    $prog = Join-Path $tmp 'audio/neu'; New-Item -ItemType Directory -Path $prog -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prog 'config.example.php'), ($exampleV6 -replace "'audio_max_mb' => 300,", "'audio_max_mb' => 450,"))
    $plan = New-TestPlan $prog (Join-Path $tmp 'audiodaten/neu') (New-InstanceInput -Service $svc -Values (New-TestValues)).Inst
    $plan | Add-Member -NotePropertyName TemplateAudioMaxMb -NotePropertyValue (Get-ExampleAudioMaxMb -ExampleFile (Join-Path $prog 'config.example.php') -PhpExe $PhpExe)
    $plan.DbName = 'projekt'; $plan.DbUser = 'projekt_user'
    Write-ProjectConfig -Plan $plan -DbPassword 'x' -AppKey (New-AppKey) | Out-Null
    $c = Get-ConfigJson $plan
    Assert-Equal 450 $c.uploads.audio_max_mb 'Wert der Vorlage'
    Assert-Equal 6 $c.CONFIG_VERSION
    Assert-Equal 'present' (Update-InstalledConfigKeys -Plan $plan).Status 'danach nichts nachzutragen'
}
Test-Case 'Update 5 -> 6: uploads.audio_max_mb ergaenzt (300), CONFIG_VERSION 6, Sicherung, andere Werte gleich, zweiter Lauf aendert nichts' {
    $plan = New-AudioInstall 'update'
    $file = Join-Path $plan.ProgDir 'config.php'
    $before = Get-ConfigJson $plan
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'present' $r.Status $r.Text
    Assert-Equal 'uploads.audio_max_mb,CONFIG_VERSION' ($r.Changed -join ',')
    Assert ($r.Text -notmatch 'GEHEIM') 'keine Werte in der Meldung'
    $after = Get-ConfigJson $plan
    Assert-Equal 300 $after.uploads.audio_max_mb; Assert-Equal 6 $after.CONFIG_VERSION
    Assert-Equal 1 (Get-Backups $plan).Count 'Sicherung'
    foreach ($o in @($before, $after)) { $o.uploads.PSObject.Properties.Remove('audio_max_mb'); $o.PSObject.Properties.Remove('CONFIG_VERSION') }
    Assert-Equal ($before | ConvertTo-Json -Depth 5 -Compress) ($after | ConvertTo-Json -Depth 5 -Compress) 'alle anderen Werte gleich'
    $cmp = Invoke-Php 'require $argv[1]; [$c] = App\Support\Config::tryLoad($argv[2]); echo json_encode(App\Support\Config::comparisonMessages($c, $argv[3]));' @((Join-Path $Vorlage 'src/Support/Config.php'), $file, (Join-Path $plan.ProgDir 'config.example.php'))
    Assert-Equal '[]' $cmp.Trim() "Abgleich mit der Vorlage: $cmp"
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $r2 = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 0 @($r2.Changed).Count 'zweiter Lauf'
    Assert-Equal ([Convert]::ToBase64String($bytes)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($file))) 'Bytes gleich'
    Assert-Equal 1 (Get-Backups $plan).Count 'keine weitere Sicherung'
}
Test-Case 'Update: vorhandener Wert bleibt; Wert aus der Vorlage; Rueckfall Vorlage 5 aendert nichts' {
    $plan = New-AudioInstall 'behalten'
    $file = Join-Path $plan.ProgDir 'config.php'
    [System.IO.File]::WriteAllText($file, ([System.IO.File]::ReadAllText($file) -replace "(?m)^(\s*)'max_mb' => (\d+),", "`$1'max_mb' => `$2,`n`$1'audio_max_mb' => 120,"))
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 120 (Get-ConfigJson $plan).uploads.audio_max_mb 'vorhandener Wert bleibt'
    Assert (@($r.Changed) -notcontains 'uploads.audio_max_mb') ($r.Changed -join ',')
    $plan2 = New-AudioInstall 'vorlage450' $exampleV5 ($exampleV6 -replace "'audio_max_mb' => 300,", "'audio_max_mb' => 450,")
    Update-InstalledConfigKeys -Plan $plan2 | Out-Null
    Assert-Equal 450 (Get-ConfigJson $plan2).uploads.audio_max_mb 'Wert der neuen Vorlage'
    $plan3 = New-AudioInstall 'rueckfall' $exampleV5 $exampleV5
    $b3 = [System.IO.File]::ReadAllBytes((Join-Path $plan3.ProgDir 'config.php'))
    $r3 = Update-InstalledConfigKeys -Plan $plan3
    Assert-Equal 0 @($r3.Changed).Count 'Vorlage 5: nichts ergaenzt'
    Assert-Equal ([Convert]::ToBase64String($b3)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $plan3.ProgDir 'config.php')))) 'unveraendert'
    Assert ($null -eq (Get-ConfigJson $plan3).uploads.audio_max_mb)
}

Test-Case 'cloudflare.guard (7.13.1, Vorlage v2.65): Einrichten nimmt den Standard der Vorlage, Update setzt true bzw. unbedenkliches false auf auto' {
    $ex = [pscustomobject]@{ present = $true; value = $true; example = 'auto'; cf_set = $true }
    $g = Get-GuardUpdate -State $ex; Assert ($g.Set -and $g.Old -eq 'true') 'true -> auto'
    $ex.value = $false; $ex.cf_set = $false
    $g = Get-GuardUpdate -State $ex; Assert ($g.Set -and $g.Old -eq 'false' -and -not $g.Hint) 'false ohne Cloudflare -> auto'
    $ex.cf_set = $true
    $g = Get-GuardUpdate -State $ex; Assert (-not $g.Set -and $g.Hint -match "'guard' => 'auto'") 'false mit Cloudflare: nur Hinweis'
    Assert ($g.Hint -cmatch '^[\x20-\x7E]+$') "nur ASCII: $($g.Hint)"
    $ex.value = 'auto'; Assert (-not (Get-GuardUpdate -State $ex).Set) 'auto bleibt'
    $ex.value = $true; $ex.example = $false; Assert (-not (Get-GuardUpdate -State $ex).Set) 'Vorlage vor v2.65: nichts'
    $ex.example = 'auto'; $ex.present = $false; Assert (-not (Get-GuardUpdate -State $ex).Set) 'Zeile fehlt: gilt als auto, nichts'
    # echte Dateien: Vorlage mit 'auto'
    $exAuto = $example -replace "'guard' => (false|true|'auto'),", "'guard' => 'auto',"
    $exFalse = $example -replace "'guard' => (false|true|'auto'),", "'guard' => false,"
    Assert ($exAuto -match "'guard' => 'auto',") 'Testvorlage mit auto'
    # Neuinstallation: Vorlage mit auto, Haken aus -> 'auto' bleibt; Haken an -> true
    $plan = New-AudioInstall 'guard-neu' $exAuto $exAuto
    Assert-Equal 'auto' (Get-ConfigJson $plan).cloudflare.guard 'Neuinstallation ohne Haken: Standard der Vorlage'
    $f = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ConfigValues' }, $true).Extent.Text
    Assert ($f.Contains("if (`$inst.Cloudflare.Guard) { `$v['cloudflare.guard'] = `$true }")) 'Haken = immer an (true), sonst nicht schreiben'
    # Update: false ohne Cloudflare -> auto
    $plan = New-AudioInstall 'guard-upd' $exFalse $exAuto
    $before = Get-ConfigJson $plan
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert (@($r.Changed) -contains 'cloudflare.guard') ($r.Changed -join ',') 
    $after = Get-ConfigJson $plan
    Assert-Equal 'auto' $after.cloudflare.guard
    foreach ($o in @($before, $after)) { $o.cloudflare.PSObject.Properties.Remove('guard') }
    Assert-Equal ($before | ConvertTo-Json -Depth 5 -Compress) ($after | ConvertTo-Json -Depth 5 -Compress) 'alle anderen Werte gleich'
    Assert-Equal 0 @((Update-InstalledConfigKeys -Plan $plan).Changed).Count 'zweiter Lauf'
    # Update: false MIT Cloudflare -> bleibt, Hinweis
    $plan = New-AudioInstall 'guard-cf' $exFalse $exAuto
    $cfg = Join-Path $plan.ProgDir 'config.php'
    [System.IO.File]::WriteAllText($cfg, ([System.IO.File]::ReadAllText($cfg) -replace "'team_domain' => ''", "'team_domain' => 'firma'" -replace "'aud' => ''", "'aud' => 'abc123'"))
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert ($false -eq (Get-ConfigJson $plan).cloudflare.guard) 'false bleibt'
    Assert ($r.GuardHint -match 'Verbindungs-Waechter aus') $r.GuardHint
    # Update: true -> auto (auch mit Cloudflare)
    $plan = New-AudioInstall 'guard-true' ($example -replace "'guard' => (false|true|'auto'),", "'guard' => true,") $exAuto
    Update-InstalledConfigKeys -Plan $plan | Out-Null
    Assert-Equal 'auto' (Get-ConfigJson $plan).cloudflare.guard 'true -> auto'
}
Test-Case 'Update 6 -> 7: auth.allow_lan_http ergaenzt (false), CONFIG_VERSION 7; vorhandenes true bleibt' {
    $exampleV7 = ($exampleV6 -replace "'CONFIG_VERSION' => 6,", "'CONFIG_VERSION' => 7,") -replace "(?m)^(\s*)'dms_url' => '',", "`$1'dms_url' => '',`n`$1'allow_lan_http' => false,"
    Assert ($exampleV7 -match "'allow_lan_http' => false,") 'Testvorlage 7'
    if ($example -match "'CONFIG_VERSION' => (\d+),") { Assert ([int]$Matches[1] -ge 7 -or $example -notmatch 'allow_lan_http') "Vorlage im Test: CONFIG_VERSION $($Matches[1])" }
    $plan = New-AudioInstall 'lan' $exampleV6 $exampleV7
    $before = Get-ConfigJson $plan
    $r = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 'auth.allow_lan_http,CONFIG_VERSION' ($r.Changed -join ',') $r.Text
    $after = Get-ConfigJson $plan
    Assert ($after.auth.allow_lan_http -is [bool] -and -not $after.auth.allow_lan_http) 'false als Literal'
    Assert-Equal 7 $after.CONFIG_VERSION
    foreach ($o in @($before, $after)) { $o.auth.PSObject.Properties.Remove('allow_lan_http'); $o.PSObject.Properties.Remove('CONFIG_VERSION') }
    Assert-Equal ($before | ConvertTo-Json -Depth 5 -Compress) ($after | ConvertTo-Json -Depth 5 -Compress) 'alle anderen Werte gleich'
    $r2 = Update-InstalledConfigKeys -Plan $plan
    Assert-Equal 0 @($r2.Changed).Count 'zweiter Lauf'
    # Testsystem: von Hand true gesetzt (Schluessel vorhanden) -> bleibt
    $plan2 = New-AudioInstall 'lan-true' $exampleV7 $exampleV7
    $f2 = Join-Path $plan2.ProgDir 'config.php'
    [System.IO.File]::WriteAllText($f2, ([System.IO.File]::ReadAllText($f2) -replace "'allow_lan_http' => false,", "'allow_lan_http' => true,"))
    $r3 = Update-InstalledConfigKeys -Plan $plan2
    Assert (@($r3.Changed) -notcontains 'auth.allow_lan_http') ($r3.Changed -join ',')
    Assert ((Get-ConfigJson $plan2).auth.allow_lan_http -eq $true) 'true bleibt'
    # Sprung 5 -> 7 in einem Update: beide Schluessel, CONFIG_VERSION bleibt (nur eine Stufe)
    $plan3 = New-AudioInstall 'lan-5-7' $exampleV5 $exampleV7
    $r4 = Update-InstalledConfigKeys -Plan $plan3
    Assert ((@($r4.Changed) -contains 'uploads.audio_max_mb') -and (@($r4.Changed) -contains 'auth.allow_lan_http')) ($r4.Changed -join ',')
}

# =============================================================================
Write-Host "`n== Logos, WIPP-Dateien, check"
Test-Case 'Get-LogoData: PNG-Datei, SVG, Base64, data-URL, zu gross, unbekannt' {
    $png = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) + [byte[]](1..100)
    [System.IO.File]::WriteAllBytes((Join-Path $tmp 'logo.png'), $png)
    $l = Get-LogoData 'logo.png' $tmp; Assert-Equal 'png' $l.Ext; Assert-Equal '' $l.Error
    [System.IO.File]::WriteAllText((Join-Path $tmp 'l.svg'), '<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg"></svg>')
    Assert-Equal 'svg' (Get-LogoData 'l.svg' $tmp).Ext
    Assert-Equal 'png' (Get-LogoData ([Convert]::ToBase64String($png)) $tmp).Ext
    Assert-Equal 'png' (Get-LogoData ('data:image/png;base64,' + [Convert]::ToBase64String($png)) $tmp).Ext
    [System.IO.File]::WriteAllBytes((Join-Path $tmp 'gross.png'), ($png + (New-Object byte[] 1100000)))
    Assert ((Get-LogoData 'gross.png' $tmp).Error -match '1 MB')
    Assert ((Get-LogoData 'fehlt.svg' $tmp).Error -match 'nicht gefunden')
    [System.IO.File]::WriteAllText((Join-Path $tmp 'x.gif'), 'GIF89a....')
    Assert ((Get-LogoData 'x.gif' $tmp).Error -match 'unbekanntes')
}
Test-Case 'Read-KeyValueFile: WIPP-Format (Wert ungetrimmt, = und # im Passwort)' {
    $f = Join-Path $tmp 'postgres-zugangsdaten.txt'
    [System.IO.File]::WriteAllText($f, "# WIPP`r`nformat=1`r`nhost=localhost`r`nport=5432`r`nbenutzer=postgres`r`npasswort=a=b#c d `r`n")
    $h = Read-KeyValueFile $f
    Assert-Equal 'a=b#c d ' $h['passwort']; Assert-Equal '5432' $h['port']
}
Test-Case 'Split-TextToWidth: Umbruch an Leerzeichen, zu langes Wort bleibt ganz, leerer Text' {
    $len = { param($s) $s.Length }
    Assert-Equal @('aaa bbb', 'ccc') (Split-TextToWidth -Text 'aaa bbb ccc' -MaxWidth 7 -Measure $len)
    Assert-Equal @('kurz', 'sehrlangeswort', 'x') (Split-TextToWidth -Text 'kurz sehrlangeswort x' -MaxWidth 6 -Measure $len)
    Assert-Equal @('passt genau') (Split-TextToWidth -Text 'passt genau' -MaxWidth 11 -Measure $len)
    Assert-Equal 1 (Split-TextToWidth -Text '' -MaxWidth 5 -Measure $len).Count
}
Test-Case 'Get-ErrorLine (Migrationsfehler mit ^), Format-Size' {
    $l = @('Führe 1 Migration(en) aus', '  [FEHLER] Migration 9999_kaputt.sql fehlgeschlagen: SQLSTATE[42601]', 'LINE 1: SELECT kaputt(;', '                      ^')
    Assert ((Get-ErrorLine $l) -match '9999_kaputt') (Get-ErrorLine $l)
    Assert-Equal 'Datenbankverbindung weg' (Get-ErrorLine @('Datenbankverbindung weg', '   ^  '))
    Assert-Equal '26 KB' ((Format-Size 25952) -replace '\s', ' ')
    Assert ((Format-Size 5MB) -match '^5[,.]0 MB$') (Format-Size 5MB)
}
Test-Case 'ConvertFrom-CheckOutput: Hinweise und Details werden zugeordnet' {
    $i = ConvertFrom-CheckOutput @('[OK     ] PHP 8.3', '[WARNUNG] services.json', '          Datei fehlt', '          Detail: C:\AK\services.json', '[FEHLER ] Datenbank', 'Ergebnis: FEHLER')
    Assert-Equal 3 $i.Count; Assert-Equal 'WARNUNG' $i[1].Status; Assert-Equal 'Datei fehlt Detail: C:\AK\services.json' $i[1].Hint
}
Test-Case 'Get-DefaultDbNames / Test-PgIdentifier / Test-ServiceKey' {
    $d = Get-DefaultDbNames 'projekt-beispiel'
    Assert-Equal 'projekt_beispiel' $d.Name; Assert-Equal 'projekt_beispiel_user' $d.User
    Assert-Equal 'db_3d' (Get-DefaultDbNames '3d').Name
    Assert ($null -eq (Test-PgIdentifier 'olaf_user'))
    Assert ($null -ne (Test-PgIdentifier 'Olaf')); Assert ($null -ne (Test-PgIdentifier 'pg_x')); Assert ($null -ne (Test-PgIdentifier 'postgres'))
    Assert (Test-ServiceKey 'olaf-2_x'); Assert (-not (Test-ServiceKey '-olaf')); Assert (-not (Test-ServiceKey 'Olaf'))
}

# =============================================================================
Write-Host "`n== services.json"
$sd = Join-Path $Vorlage 'src/Support/ServiceDirectory.php'
function Test-WithVorlage([string]$Path) {
    # ab v3.19.1 braucht ServiceDirectory die Klasse DmsNeeds (daneben)
    $code = '$n = dirname($argv[1]) . "/DmsNeeds.php"; if (is_file($n)) { require $n; } require $argv[1]; $d = json_decode(preg_replace("/^\xEF\xBB\xBF/", "", file_get_contents($argv[2])), true); echo json_encode(App\Support\ServiceDirectory::parse($d), JSON_UNESCAPED_UNICODE);'
    return (Invoke-Php $code @($sd, $Path) | ConvertFrom-Json)
}
$svcA = [pscustomobject]@{ Key = 'olaf'; Name = 'Olaf'; Icon = 'package'; Tone = 'info'; Description = 'Warenwirtschaft' }
Test-Case 'dms_braucht (F2): Liste aus info pruefen - fehlt = entfernen, info nicht lesbar = nicht anfassen, Ungueltiges faellt weg' {
    Assert ($null -eq (ConvertTo-DmsNeeds -Info $null)) 'info nicht lesbar'
    Assert-Equal 'remove' (ConvertTo-DmsNeeds -Info ([pscustomobject]@{ service = 'x' })).Action 'aelterer Stand'
    $r = ConvertTo-DmsNeeds -Info ('{"dms_braucht":[]}' | ConvertFrom-Json)
    Assert ($r.Action -eq 'set' -and @($r.List).Count -eq 0 -and @($r.Hints).Count -eq 0) 'leer'
    $j = '{"dms_braucht":[{"faehigkeit":"kontakte_lesen","grund":"Der Mahnlauf liest nachts die Anschriften."},{"faehigkeit":"kontakte_lesen","grund":"doppelt doppelt doppelt"},{"faehigkeit":"Gross","grund":"zehn Zeichen und mehr"},{"faehigkeit":"akten_lesen","grund":"kurz"},{"faehigkeit":"x_y","grund":"mit <b>Tag</b> darin"},{"faehigkeit":"akten_lesen","grund":"Ablage der Rechnungen als Akte."}]}'
    $r = ConvertTo-DmsNeeds -Info ($j | ConvertFrom-Json)
    Assert-Equal 'kontakte_lesen,akten_lesen' (@($r.List | ForEach-Object { $_.faehigkeit }) -join ',')
    Assert ($r.Hints[0] -match '^dms_braucht: 4 ungueltige') ($r.Hints -join ' | ')
    $many = '{"dms_braucht":[' + ((1..12 | ForEach-Object { '{"faehigkeit":"f' + [char](96 + $_) + 'x","grund":"Grund fuer Nummer ' + $_ + '"}' }) -join ',') + ']}'
    Assert-Equal 10 @((ConvertTo-DmsNeeds -Info ($many | ConvertFrom-Json)).List).Count 'hoechstens 10'
}
Test-Case 'dms_braucht (F2): Merge-ServicesJson setzt Liste bzw. [], entfernt bei aelterem Stand, laesst bei unbekannt; Vorlage liest es' {
    $need = ConvertTo-DmsNeeds -Info ('{"dms_braucht":[{"faehigkeit":"kontakte_lesen","grund":"Der Mahnlauf liest nachts die Anschriften."}]}' | ConvertFrom-Json)
    $t = Merge-ServicesJson -Tree $null -Service $svcA -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://olaf.muster.de/'; DmsNeeds = $need })
    $t = Merge-ServicesJson -Tree $t -Service $svcA -Installation ([pscustomobject]@{ Key = 'leer'; Name = 'Leer AG'; Url = 'https://olaf.leer.de/'; DmsNeeds = (ConvertTo-DmsNeeds -Info ('{"dms_braucht":[]}' | ConvertFrom-Json)) })
    $f = Join-Path $tmp 'services-dmsneeds.json'
    $text = ConvertTo-ServicesJsonText -Tree $t
    [System.IO.File]::WriteAllText($f, $text)
    $raw = Get-Content -Raw $f | ConvertFrom-Json
    Assert-Equal 'kontakte_lesen' $raw.services[0].installations[0].dms_braucht[0].faehigkeit 'Eintrag (nicht abgeschnitten)'
    Assert ($text -match '"dms_braucht":\s*\[\s*\]') 'leere Liste als []'
    # zweiter Lauf: Datei lesen, unbekannt -> bleibt; aelterer Stand -> entfernt
    $t2 = Merge-ServicesJson -Tree (Read-ServicesJson $f) -Service $svcA -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://olaf.muster.de/'; DmsNeeds = $null })
    Assert-Equal $text (ConvertTo-ServicesJsonText $t2) 'info nicht lesbar: unveraendert'
    $t3 = Merge-ServicesJson -Tree (Read-ServicesJson $f) -Service $svcA -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://olaf.muster.de/'; DmsNeeds = (ConvertTo-DmsNeeds -Info ([pscustomobject]@{ a = 1 })) })
    Assert (-not ((ConvertTo-ServicesJsonText $t3) -match 'kontakte_lesen')) 'aelterer Stand: entfernt'
    $p = Test-WithVorlage $f
    Assert ($null -eq $p.error) "Vorlage: $($p.error)"
    if ((Get-Content -Raw $sd) -match 'dms_braucht') {
        Assert-Equal 'kontakte_lesen' $p.services[0].installations[0].dms_braucht[0].faehigkeit 'Vorlage liest die Liste'
        Assert-Equal 0 @($p.services[0].installations[1].dms_braucht).Count 'Vorlage: [] = braucht nichts'
    } else { Write-Host '         (Vorlage ohne dms_braucht - nur Lesbarkeit geprueft)' }
}
Test-Case 'Merge-ServicesJson: werner aus dem Katalog -> name werner, description DMS, Vorlage liest es' {
    $t = Merge-ServicesJson -Tree $null -Service $catalog.Services['werner'] -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'http://localhost:21100/' })
    $f = Join-Path $tmp 'services-werner.json'
    [System.IO.File]::WriteAllText($f, (ConvertTo-ServicesJsonText -Tree $t))
    $p = Test-WithVorlage $f
    Assert ($null -eq $p.error) "Vorlage: $($p.error)"
    Assert-Equal 'werner' $p.services[0].key; Assert-Equal 'werner' $p.services[0].name; Assert-Equal 'DMS' $p.services[0].description
}
Test-Case 'Merge-ServicesJson: neue Datei, zweite Installation, idempotent, Vorlage liest sie' {
    $t = Merge-ServicesJson -Tree $null -Service $svcA -LogoRel 'logos/olaf.svg' -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://olaf.muster.de/' })
    $t = Merge-ServicesJson -Tree $t -Service $svcA -Installation ([pscustomobject]@{ Key = 'beispiel'; Name = 'Beispiel AG'; Url = 'https://olaf.beispiel.de/' })
    $text1 = ConvertTo-ServicesJsonText $t
    $f = Join-Path $tmp 'services1.json'
    [System.IO.File]::WriteAllText($f, $text1)
    $t2 = Merge-ServicesJson -Tree (Read-ServicesJson $f) -Service $svcA -Installation ([pscustomobject]@{ Key = 'beispiel'; Name = 'Beispiel AG'; Url = 'https://olaf.beispiel.de/' })
    Assert-Equal $text1 (ConvertTo-ServicesJsonText $t2) 'zweiter Lauf aendert nichts'
    $p = Test-WithVorlage $f
    Assert ($null -eq $p.error) "Vorlage: $($p.error)"
    Assert-Equal 2 @($p.services[0].installations).Count
    $e = Get-ServicesEntry -Tree (Read-ServicesJson $f) -ServiceKey 'olaf' -InstKey 'beispiel'
    Assert ($e.Found -and $e.InstName -eq 'Beispiel AG' -and $e.ServiceName -eq 'Olaf') 'Get-ServicesEntry'
}
Test-Case 'Merge-ServicesJson: fremde Eintraege, Felder und Reihenfolge bleiben; Ein-Element-Liste und BOM' {
    $f = Join-Path $tmp 'services2.json'
    $orig = '{"format":1,"kommentar":"von Hand","services":{"key":"renate","name":"Renate","tone":"purple","extra":{"a":1},"installations":{"key":"muster","name":"Muster GmbH","url":"https://renate.muster.de/"}}}'
    [System.IO.File]::WriteAllText($f, $orig, (New-Object System.Text.UTF8Encoding($true)))
    $t = Merge-ServicesJson -Tree (Read-ServicesJson $f) -Service $svcA -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://olaf.muster.de/' })
    $rules = Test-ServicesJsonRules -Tree $t -BaseDir $tmp
    Assert-Equal 0 $rules.Errors.Count ($rules.Errors -join ' | ')
    $neu = Join-Path $tmp 'services2-neu.json'
    Write-FileAtomic -Path $neu -Bytes ((New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-ServicesJsonText $t)))
    Write-FileAtomic -Path $neu -Bytes ((New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-ServicesJsonText $t)))
    $j = Get-Content $neu -Raw | ConvertFrom-Json
    Assert-Equal 'von Hand' $j.kommentar
    Assert-Equal 'renate,olaf' (($j.services | ForEach-Object key) -join ',') 'Reihenfolge, neuer Dienst hinten'
    Assert-Equal 1 $j.services[0].extra.a 'fremdes Feld'
    Assert ((Get-Content $neu -Raw) -match '"installations":\s*\[') 'Liste bleibt Liste'
    Assert ([System.IO.File]::ReadAllBytes($neu)[0] -eq [byte][char]'{') 'ohne BOM'
    $p = Test-WithVorlage $neu
    Assert ($null -eq $p.error) "Vorlage: $($p.error)"
}
Test-Case 'Merge-ServicesJson: eigene Installation angleichen; Dienst ohne Katalog (nur Name) behaelt Felder' {
    $t = Merge-ServicesJson -Tree $null -Service $svcA -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Alt'; Url = 'http://localhost:8081/' })
    $t = Merge-ServicesJson -Tree $t -Service $svcA -Installation ([pscustomobject]@{ Key = 'zweit'; Name = 'Z'; Url = 'http://localhost:8082/' })
    $t = Merge-ServicesJson -Tree $t -Service (New-PseudoService -Key 'olaf' -Name 'Olaf') -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://olaf.muster.de/' })
    $s = $t['services'][0]
    Assert-Equal 'package' $s['icon'] 'Icon bleibt'; Assert-Equal 'Warenwirtschaft' $s['description']
    Assert-Equal 'muster,zweit' (($s['installations'] | ForEach-Object { $_['key'] }) -join ',')
    Assert-Equal 'https://olaf.muster.de/' $s['installations'][0]['url']
}
Test-Case 'Test-ServicesJsonRules: Verstoesse werden gemeldet; unbekanntes Format bleibt unberuehrt' {
    $bad = ConvertTo-OrderedTree ('{"format":1,"services":[{"key":"Olaf","name":"x","installations":[{"key":"a","url":"x"}]},{"key":"b","name":"","tone":"rot","logo":"logos/mein logo.png","installations":[]}]}' | ConvertFrom-Json)
    Assert-Equal 5 (Test-ServicesJsonRules -Tree $bad -BaseDir $tmp).Errors.Count
    $threw = $false
    try { Merge-ServicesJson -Tree (ConvertTo-OrderedTree ('{"format":2,"services":[]}' | ConvertFrom-Json)) -Service $svcA -Installation ([pscustomobject]@{ Key = 'm'; Name = 'm'; Url = 'http://x/' }) | Out-Null } catch { $threw = $true }
    Assert $threw
}

# =============================================================================
Write-Host "`n== ZIP"
$zip = Join-Path $tmp 'projektvorlage-main.zip'
& git -C $Vorlage archive --format=zip --prefix=projektvorlage-main/ -o $zip HEAD
$zip2 = Join-Path $tmp 'doppelt.zip'
& git -C $Vorlage archive --format=zip --prefix=projektvorlage-main/projektvorlage-main/ -o $zip2 HEAD
Test-Case 'Expand-TemplateZip: Zwischenordner (auch doppelt) erkannt, Aufbau, Wiederverwendung, Aufraeumen' {
    $st = Expand-TemplateZip -Zip $zip2
    Assert-Equal 'projektvorlage-main\projektvorlage-main' $st.Inner 'aus den Ordnernamen, nicht per Substring (8.3-Pfade)'
    $d2 = $st.Dir
    $st = Expand-TemplateZip -Zip $zip
    Assert (-not (Test-Path $d2)) 'alter Temp-Ordner geloescht'
    Assert-Equal 'projektvorlage-main' $st.Inner
    Assert-Equal 0 @(Test-TemplateStructure $st.Root).Count
    Assert-Equal $st.Dir (Expand-TemplateZip -Zip $zip).Dir 'gleiche Datei -> nicht erneut entpacken'
    $info = Get-TemplateInfo -Root $st.Root -PhpExe $PhpExe
    Assert-Equal 'projekt' $info.ExampleService 'app.service der config.example.php'
    Assert-Equal '' (Get-TemplateInfo -Root $st.Root -PhpExe $null).ExampleService 'ohne php: leer'
    # ohne config/projekt/app.php: version aus config/app.php
    $app = Invoke-Php 'echo (require $argv[1])["version"];' @((Join-Path $st.Root 'config/app.php'))
    Assert-Equal $app $info.Version 'Version aus config/app.php'
    # mit config/projekt/app.php: Name und Version des Projekts haben Vorrang, requirements bleiben
    $pr = Join-Path $tmp 'projektinfo'
    New-Item -ItemType Directory -Path (Join-Path $pr 'config/projekt') -Force | Out-Null
    Copy-Item (Join-Path $st.Root 'config/app.php') (Join-Path $pr 'config/app.php')
    [System.IO.File]::WriteAllText((Join-Path $pr 'config/projekt/app.php'), "<?php`nreturn [`n    'name' => 'werner',`n    'version' => '0.12',`n    'description' => 'DMS',`n];`n")
    $i2 = Get-TemplateInfo -Root $pr -PhpExe $PhpExe
    Assert-Equal '0.12' $i2.Version 'Version aus config/projekt/app.php'
    Assert-Equal 'werner' $i2.Name
    Assert-Equal $info.PhpMin $i2.PhpMin 'requirements weiter aus config/app.php'
    Assert-Equal ($info.Extensions -join ',') ($i2.Extensions -join ',')
    # projekt/app.php ohne version: Rueckfall auf config/app.php
    [System.IO.File]::WriteAllText((Join-Path $pr 'config/projekt/app.php'), "<?php`nreturn ['name' => 'werner'];`n")
    Assert-Equal $app (Get-TemplateInfo -Root $pr -PhpExe $PhpExe).Version 'ohne version: aus config/app.php'
    Assert-Equal '8.5.0' $info.PhpMin; Assert-Equal 18 $info.PgMin; Assert ($info.Extensions -contains 'pdo_pgsql'); Assert ($info.Version -ne '')
}

Test-Case 'Get-ZipServiceWarnings: Vorlage-ZIP fuer werner, werner-ZIP fuer die Vorlage, passend, ohne Angaben' {
    $w = $catalog.Services['werner']
    $r = @(Get-ZipServiceWarnings -Service $w -ExampleService 'projekt' -Inner 'projektvorlage-main')
    Assert-Equal 1 $r.Count 'eine Warnung, nicht zwei'
    Assert ($r[0] -match "'projekt'" -and $r[0] -match "'werner'") $r[0]
    Assert-Equal 0 @(Get-ZipServiceWarnings -Service $w -ExampleService 'werner' -Inner 'werner-main').Count 'passt'
    $r = @(Get-ZipServiceWarnings -Service $svc -ExampleService 'werner' -Inner 'werner-main')
    Assert ($r[0] -match "'werner'") 'werner-ZIP bei der Vorlage'
    # app.service unbekannt (aelterer Stand / ohne php): Projektstamm gegen die ZIP des Katalogs
    $r = @(Get-ZipServiceWarnings -Service $w -Inner 'projektvorlage-main')
    Assert ($r[0] -match 'projektvorlage-main' -and $r[0] -match 'werner-main\.zip') $r[0]
    Assert-Equal 0 @(Get-ZipServiceWarnings -Service $w -Inner 'x\WERNER-MAIN').Count 'verschachtelt, Gross/Klein egal'
    Assert-Equal 0 @(Get-ZipServiceWarnings -Service $catalog.Services['olaf'] -Inner 'olaf-main').Count 'Katalog ohne zip: kein Vergleich'
    Assert-Equal 0 @(Get-ZipServiceWarnings -Service $w).Count 'ohne Angaben'
    foreach ($t in @(Get-ZipServiceWarnings -Service $w -ExampleService 'projekt') + @(Get-ZipServiceWarnings -Service $w -Inner 'a')) {
        Assert ($t -cmatch '^[\x20-\x7E]+$') "nur ASCII: $t"
    }
}

# =============================================================================
Write-Host "`n== Installationen am Server erkennen"
$st = Expand-TemplateZip -Zip $zip
$ak = Join-Path $tmp 'AK'
function New-FakeInstall([string]$Ordner, [string]$Key, [switch]$Bom) {
    $prog = Join-Path $ak $Ordner
    Copy-Item -Path $st.Root -Destination $prog -Recurse
    $in = (New-InstanceInput -Service $svc -Values (New-TestValues @{ Key = $Key; Name = "Name $Key"; Url = "https://$Key.test/" })).Inst
    $plan = New-TestPlan $prog (Join-Path $tmp "daten/$Ordner") $in
    $plan.DbName = ($Ordner -replace '-', '_'); $plan.DbUser = $plan.DbName + '_user'
    $f = Write-ProjectConfig -Plan $plan -DbPassword 'geheim'
    if ($Bom) { [System.IO.File]::WriteAllBytes($f, ([byte[]](0xEF, 0xBB, 0xBF) + [System.IO.File]::ReadAllBytes($f))) }
    return $plan
}
Test-Case 'Get-InstalledInstances: zwei Mandanten, BOM, ohne config.php / bin\console uebersprungen, aelterer Stand ohne db' {
    New-FakeInstall 'projekt' 'muster' | Out-Null
    New-FakeInstall 'projekt-beispiel' 'beispiel' -Bom | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $ak 'logos') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $ak 'nur-config') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $ak 'nur-config/config.php'), '<?php return [];')
    # aelterer Stand: info ohne db -> Datenbank per php -r aus der config.php
    $alt = Join-Path $ak 'alt'
    New-Item -ItemType Directory -Path (Join-Path $alt 'bin') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $alt 'bin/console'), '<?php echo json_encode(["app" => ["service" => "erwin", "installation" => "muster", "url" => "https://erwin.test/", "name" => "Erwin", "version" => "0.0.9"], "paths" => ["data" => "D:\\AK\\alt\\Data", "cache" => "D:\\AK\\alt\\Cache", "logs" => "D:\\AK\\alt\\Logs", "temp" => "D:\\AK\\alt\\Temp", "services_json" => "C:\\AK\\services.json"], "uploads_max_mb" => 25]);')
    [System.IO.File]::WriteAllText((Join-Path $alt 'config.php'), "<?php return ['db' => ['host' => 'localhost', 'port' => 5432, 'name' => 'olaf', 'user' => 'olaf_user', 'password' => 'x']];")
    $sjf = Join-Path $ak 'services.json'
    [System.IO.File]::WriteAllText($sjf, '{"format":1,"services":[{"key":"projekt","name":"Projektvorlage","installations":[{"key":"muster","name":"Muster GmbH","url":"http://alt/"}]},{"key":"erwin","name":"Erwin (services.json)","installations":[{"key":"muster","name":"Muster GmbH","url":"https://erwin.test/"}]}]}')
    $sites = @([pscustomobject]@{ Name = 'projekt'; Bindings = 'http/*:21100:' }, [pscustomobject]@{ Name = 'PROJEKT-BEISPIEL'; Bindings = 'http/*:21101:,https/*:443:' })
    $found = @(Get-InstalledInstances -ProgRoot $ak -PhpExe $PhpExe -Catalog $catalog.Services -Sites $sites -ServicesJson $sjf)
    Assert-Equal 'alt,projekt,projekt-beispiel' (($found | ForEach-Object Ordner) -join ',') 'gefundene Ordner'
    $a = $found[1]; $b = $found[2]; $o = $found[0]
    Assert-Equal '' $a.Error; Assert-Equal '' $b.Error $b.Error
    Assert-Equal 'muster' $a.Key; Assert-Equal 'Muster GmbH' $a.Name 'Name aus services.json'; Assert-Equal 21100 $a.Port
    Assert-Equal 'projekt' $a.Db.Name 'db aus info'; Assert-Equal 'https://muster.test/' $a.Url
    Assert-Equal 'http://alt/' $a.ServicesUrl
    Assert ($null -eq $o.ExternHost -and $null -eq $a.ExternHost) 'info ohne extern: ExternHost $null (SNAIL aendert nichts)'
    # info mit extern (Vorschlag A, Vorlage nach Freigabe)
    $ext = Join-Path $ak 'mitextern'
    New-Item -ItemType Directory -Path (Join-Path $ext 'bin') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $ext 'bin/console'), '<?php echo json_encode(["app" => ["service" => "auftragsprogramm", "installation" => "w3", "url" => "https://auftrag.muster.de/", "name" => "Auftrag", "version" => "1.0"], "paths" => ["data" => "D:\\AK\\x\\Data", "cache" => "D:\\AK\\x\\Cache", "logs" => "D:\\AK\\x\\Logs", "temp" => "D:\\AK\\x\\Temp", "services_json" => "C:\\AK\\services.json"], "db" => ["host" => "localhost", "port" => 5432, "name" => "a", "user" => "a_user"], "extern" => ["host" => " Ext.Auftrag.Muster.de "]]);')
    [System.IO.File]::WriteAllText((Join-Path $ext 'config.php'), '<?php return [];')
    $one = @(Get-InstalledInstances -ProgRoot $ak -PhpExe $PhpExe -Catalog $catalog.Services -Sites $sites -ServicesJson $sjf -Only 'mitextern')
    Assert-Equal 'ext.auftrag.muster.de' $one[0].ExternHost 'aus info, getrimmt, klein'
    Remove-Item -LiteralPath $ext -Recurse -Force
    $one = @(Get-InstalledInstances -ProgRoot $ak -PhpExe $PhpExe -Catalog $catalog.Services -Sites $sites -ServicesJson $sjf -Only 'projekt')
    Assert-Equal 'projekt' (($one | ForEach-Object Ordner) -join ',') '-Only: nur dieser Ordner (Erneut pruefen liest frisch)'
    Assert-Equal 'https://muster.test/' $one[0].Url
    Assert-Equal 'beispiel' $b.Key; Assert-Equal 'beispiel' $b.Name 'nicht in services.json -> Schluessel'; Assert-Equal 21101 $b.Port 'Site-Name ohne Gross/Klein'
    Assert-Equal 'Projektvorlage - Muster GmbH' $a.Display
    Assert-Equal 'olaf' $o.Db.Name 'Fallback ohne db in info'
    Assert-Equal 'Erwin (services.json)' $o.Service.Name 'nicht im Katalog: Name aus services.json'
    Assert (-not $o.Service.InCatalog)
    # Mandanten-Name aus der Zugangsdatei, wenn er in der services.json fehlt (Abbruch vor dem services.json-Schritt)
    $cred = Join-Path $tmp 'cred'
    New-Item -ItemType Directory -Path $cred -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cred 'projekt-beispiel.txt'), "# x`r`nmandant_name=Beispiel AG`r`n")
    $mitCred = @(Get-InstalledInstances -ProgRoot $ak -PhpExe $PhpExe -Catalog $catalog.Services -Sites $sites -ServicesJson $sjf -CredDir $cred)
    Assert-Equal 'Beispiel AG' $mitCred[2].Name 'Name aus der Zugangsdatei'
    Assert-Equal 'Muster GmbH' $mitCred[1].Name 'services.json hat Vorrang'
    # Katalog ausgetauscht: Installationen werden trotzdem erkannt
    $leer = @(Get-InstalledInstances -ProgRoot $ak -PhpExe $PhpExe -Catalog @{} -Sites $sites -ServicesJson $sjf)
    Assert-Equal 3 $leer.Count
    Assert-Equal 'Projektvorlage' $leer[1].Service.Name 'Name aus services.json'
    New-Item -ItemType Directory -Path (Join-Path $ak 'logos') -Force | Out-Null
    Copy-Item (Join-Path $PSScriptRoot '../logos/renate.png') (Join-Path $ak 'logos/erwin.png')
    $tree = Read-ServicesJson $sjf; $tree['services'][1]['logo'] = 'logos/erwin.png'
    [System.IO.File]::WriteAllText($sjf, (ConvertTo-ServicesJsonText $tree))
    $mitLogo = @(Get-InstalledInstances -ProgRoot $ak -PhpExe $PhpExe -Catalog @{} -Sites $sites -ServicesJson $sjf)
    Assert-Equal 'png' $mitLogo[0].Service.Logo.Ext 'Logo aus der services.json fuer die Anzeige'
    $t = ConvertTo-InstallTarget -Instance $a
    Assert-Equal 'installed' $t.Kind; Assert-Equal (Join-Path $tmp 'daten/projekt') $t.DataDir.Replace('\', '/') 'gemeinsamer Datenordner'
    # zweiter Mandant mit diesen Installationen
    $n = New-InstanceInput -Service $svc -Values (New-TestValues @{ Key = 'dritte' }) -Instances $found
    Assert-Equal 'projekt-dritte' $n.Inst.Ordner
    Assert ($n.Inst.OrdnerReason -match '2-mal') $n.Inst.OrdnerReason
}

# =============================================================================
Write-Host "`n== Datenbank-Locale (SQL-Text, Bewertung)"
Test-Case 'Get-CreateDatabaseSql: ICU de-DE, LC_COLLATE C, LC_CTYPE, UTF8, template0; ungueltige Werte abgelehnt' {
    Assert-Equal "CREATE DATABASE ""olaf"" OWNER ""olaf_user"" ENCODING 'UTF8' TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE 'de-DE' LC_COLLATE 'C' LC_CTYPE 'German_Germany.1252';" (Get-CreateDatabaseSql -DbName 'olaf' -Role 'olaf_user' -Ctype 'German_Germany.1252')
    Assert ((Get-CreateDatabaseSql -DbName 'olaf' -Role 'olaf_user' -Ctype 'C.UTF-8') -match "LC_CTYPE 'C\.UTF-8';$") 'Linux'
    foreach ($bad in @("x'; DROP DATABASE y; --", 'a"b', '')) {
        $threw = $false
        try { Get-CreateDatabaseSql -DbName 'olaf' -Role 'olaf_user' -Ctype $bad | Out-Null } catch { $threw = $true }
        Assert $threw "LC_CTYPE abgelehnt: '$bad'"
    }
    $threw = $false
    try { Get-CreateDatabaseSql -DbName 'Olaf"x' -Role 'olaf_user' -Ctype 'C.UTF-8' | Out-Null } catch { $threw = $true }
    Assert $threw 'Datenbankname geprueft'
}
Test-Case 'Get-DbCtypeCandidates: Windows (Visual C++/mingw) -> Windows-Locale, sonst C.UTF-8' {
    Assert-Equal 'German_Germany.1252,de-DE' ((Get-DbCtypeCandidates -ServerVersion 'PostgreSQL 18.0, compiled by Visual C++ build 1944, 64-bit') -join ',')
    Assert-Equal 'German_Germany.1252' @(Get-DbCtypeCandidates -ServerVersion 'PostgreSQL 18.0 on x86_64-w64-mingw32, compiled by gcc')[0]
    Assert-Equal 'C.UTF-8' @(Get-DbCtypeCandidates -ServerVersion 'PostgreSQL 18.6 on x86_64-pc-linux-gnu, compiled by gcc 13.3.0, 64-bit')[0]
}
Test-Case 'ConvertFrom-DbLocaleLine: passend (Linux, Windows), alte Datenbank, builtin, Hinweistext nur ASCII' {
    $ok = ConvertFrom-DbLocaleLine "snail|i|de-DE|German_Germany.1252|C|'mull':1 'strass':2|true"
    Assert $ok.Ok ($ok.Problems -join ' | ')
    Assert ($ok.Text -match '^Locale passt') $ok.Text
    Assert (ConvertFrom-DbLocaleLine "snail|i|de-DE|C.UTF-8|C|'mull':1 'strass':2|true").Ok 'Linux'
    $alt = ConvertFrom-DbLocaleLine "snail|c||C|C|'mull':1 'strass':2|false"
    Assert (-not $alt.Ok); Assert-Equal 3 $alt.Problems.Count ($alt.Problems -join ' | ')
    $b = ConvertFrom-DbLocaleLine "snail|b|C.UTF-8|C.UTF-8|C.UTF-8|'mull':1 'strass':2|false"
    Assert (-not $b.Ok) 'builtin: Sortierung falsch'
    $ts = ConvertFrom-DbLocaleLine "snail|i|de-DE|C|C|'m':1 'ller':2 'strass':3|true"
    Assert (@($ts.Problems | Where-Object { $_ -match 'Volltext' }).Count -eq 1) ($ts.Problems -join ' | ')
    foreach ($t in @($ok.Text, $alt.Text, $ts.Text)) { Assert ($t -cmatch '^[\x20-\x7E]+$') "nur ASCII: $t" }
}

# =============================================================================
Write-Host "`n== Seite Fertig: Geheimnisse maskiert (7.6)"
function New-TestResult($Mode = 'install', $AppKey = $null, $Admin = $null) {
    $plan = [pscustomobject]@{ Mode = $Mode; Pg = [pscustomobject]@{ Host = 'localhost'; Port = 5432 }; ProgDir = 'C:\AK\projekt'; DataDir = 'D:\AK\projekt'; Paths = $null }
    if ($null -eq $AppKey) { $AppKey = [pscustomobject]@{ Status = 'new'; Key = 'K' * 43 + '='; Changed = @(); Backup = ''; Text = '' } }
    if ($null -eq $Admin) { $Admin = @{ Login = 'admin'; Passwort = 'Init-Geheim-123'; Existed = $false; Count = 0 } }
    return @{ Plan = $plan; Admin = $Admin; Db = @{ Name = 'projekt'; User = 'projekt_user'; Password = 'DB-Geheim-456'; Source = 'bei dieser Installation erzeugt'; Generated = $true }; AppKey = $AppKey; Backup = $null; BackupSkipped = $false }
}
Test-Case 'Get-FinishAccess: Initialpasswort, DB-Passwort, app.key nur maskiert im Text, Werte getrennt' {
    $a = Get-FinishAccess -Result (New-TestResult)
    $text = $a.Lines -join "`n"
    foreach ($v in @('Init-Geheim-123', 'DB-Geheim-456', ('K' * 43 + '='))) { Assert (-not $text.Contains($v)) "Wert im Text: $v" }
    Assert-Equal 3 @($text | Select-String -Pattern ([regex]::Escape($script:SecretMask)) -AllMatches).Matches.Count 'drei Masken'
    Assert-Equal 'Initialpasswort,DB-Passwort,app.key' ((@($a.Secrets) | ForEach-Object { $_.Label }) -join ',')
    Assert-Equal 'Init-Geheim-123' $a.Secrets[0].Value; Assert-Equal 'DB-Geheim-456' $a.Secrets[1].Value; Assert-Equal ('K' * 43 + '=') $a.Secrets[2].Value
    Assert ($text -match 'Anmeldung  : admin') 'Login sichtbar'
    Assert ($text -match 'Datenbank  : projekt   Rolle: projekt_user') 'Datenbank sichtbar'
}
Test-Case 'Get-FinishAccess: Update ohne DB-Passwort, app.key vorhanden/Vorschlag, kein neuer Admin' {
    $a = Get-FinishAccess -Result (New-TestResult -Mode 'update' -AppKey ([pscustomobject]@{ Status = 'present'; Key = ''; Backup = '' }) -Admin @{ Count = 2 })
    Assert-Equal 0 @($a.Secrets).Count 'nichts Geheimes'
    Assert (-not (($a.Lines -join "`n").Contains('DB-Geheim-456'))) 'DB-Passwort beim Update nicht gezeigt'
    $m = Get-FinishAccess -Result (New-TestResult -Mode 'repeat' -AppKey ([pscustomobject]@{ Status = 'manual'; Key = 'V' * 43 + '='; Backup = 'D:\AK\projekt\Sicherung\config.php.vor-snail-1' }) -Admin @{ Count = 1 })
    Assert-Equal 'DB-Passwort,app.key (Vorschlag)' ((@($m.Secrets) | ForEach-Object { $_.Label }) -join ',')
    $mt = $m.Lines -join "`n"
    Assert (-not $mt.Contains('V' * 43)) 'Vorschlag maskiert'
    Assert ($mt -match 'NUR eintragen') 'Hinweis zum Selbsteintragen bleibt'
    Assert ($mt -match 'vor-snail-1') 'Sicherung sichtbar'
}
Test-Case 'Get-FinishAccess: Wiederholen mit DB-Passwort aus der vorhandenen config.php -> vorhanden, unveraendert, kein Anzeigen/Kopieren' {
    $res = New-TestResult -Mode 'repeat' -AppKey ([pscustomobject]@{ Status = 'present'; Key = ''; Backup = '' }) -Admin @{ Count = 1 }
    $res.Db = @{ Name = 'projekt'; User = 'projekt_user'; Password = 'DB-Geheim-456'; Source = 'aus der vorhandenen config.php'; Generated = $false }
    $a = Get-FinishAccess -Result $res
    Assert-Equal 0 @($a.Secrets).Count 'kein Geheimnis zum Anzeigen'
    $t = $a.Lines -join "`n"
    Assert ($t -match 'DB-Passwort: vorhanden, unveraendert \(aus der vorhandenen config.php\)') $t
    Assert (-not $t.Contains('DB-Geheim-456')) 'Wert nicht im Text'
}
Test-Case 'Hinweis nach Update: aus der Liste ConfigAutoKeys, nennt alle Schluessel und CONFIG_VERSION, nur ASCII; PHP-Pruefung nutzt dieselbe Liste' {
    $n = Get-ConfigAutoKeysNote
    foreach ($k in @('app.key', 'app.key_previous', 'mail.redirect_to', 'uploads.audio_max_mb', 'auth.allow_lan_http', 'CONFIG_VERSION')) { Assert ($n.Contains($k)) "fehlt: $k" }
    Assert ($n -match 'uploads.audio_max_mb und auth.allow_lan_http') $n
    Assert ($n -cmatch '^[\x20-\x7E]+$') "nur ASCII: $n"
    Assert (-not $script:PhpConfigState.Contains('__SNAIL_KEYS__')) 'Platzhalter ersetzt'
    Assert ($script:PhpConfigState.Contains("['app.key', 'app.key_previous', 'mail.redirect_to', 'uploads.audio_max_mb', 'auth.allow_lan_http']")) 'Liste im PHP-Code'
}
Test-Case 'Windows-Aufgaben (7.11): Auswahl nach Ordner, Warten mit Zeitlimit, Schritte nur bei Aktualisieren/Wiederholen' {
    $names = @('projekt Aufgabenplanung', 'projekt-beispiel Aufgabenplanung', 'projekt Sicherung', 'olaf Aufgabenplanung', 'PROJEKT Nachtlauf', 'projektx Aufgabenplanung')
    Assert-Equal 'projekt Aufgabenplanung,projekt Sicherung,PROJEKT Nachtlauf' ((Select-ProjectTaskNames -Names $names -Ordner 'projekt') -join ',')
    Assert-Equal 'projekt-beispiel Aufgabenplanung' ((Select-ProjectTaskNames -Names $names -Ordner 'projekt-beispiel') -join ',')
    Assert-Equal 0 @(Select-ProjectTaskNames -Names @() -Ordner 'projekt').Count
    # laeuft zweimal, dann Ready
    $script:cnt = 0
    $w = Wait-ProjectTasksIdle -Names @('a') -GetState { param($n) $script:cnt++; if ($n -and $script:cnt -le 2) { 'Running' } else { 'Ready' } } -TimeoutSec 10 -PollMs 100
    Assert $w.Idle 'wird frei'; Assert-Equal 3 $script:cnt
    $w = Wait-ProjectTasksIdle -Names @('a', 'b') -GetState { param($n) if ($n -eq 'b') { 'Running' } else { 'Disabled' } } -TimeoutSec 1 -PollMs 100
    Assert (-not $w.Idle) 'Zeitlimit'; Assert-Equal 'b' ($w.Running -join ',')
    Assert ((@($script:LogLines) -join ' ') -match 'Warte auf laufende Windows-Aufgabe') 'Protokoll'
    $mk = { param($m) [pscustomobject]@{ Mode = $m; SkipBackup = $false; Source = $(if ($m -ne 'repeat') { 'zip' } else { $null }); Kind = $(if ($m -eq 'install') { 'new' } else { 'installed' }); Inst = [pscustomobject]@{ Firewall = $false }; DmsRole = 'local' } }
    $keys = { param($p) (@(Get-StepPlan -Plan $p) | ForEach-Object { $_.Key }) -join ',' }
    $u = & $keys (& $mk 'update')
    Assert ($u -match '^pause,backup,code,') "Aktualisieren: zuerst pause, dann Sicherung und Code: $u"
    Assert ($u -match 'migrate,resume,') "resume direkt nach migrate: $u"
    $r = & $keys (& $mk 'repeat')
    Assert ($r -match '^pause,code,' -and $r -match 'migrate,resume,') "Wiederholen: $r"
    $i = & $keys (& $mk 'install')
    Assert ($i -notmatch 'pause|resume') "Neuinstallation ohne pause/resume: $i"
    $steps = @(Get-StepPlan -Plan (& $mk 'update'))
    Assert (-not [bool]($steps | Where-Object { $_['Key'] -eq 'resume' } | Select-Object -First 1)['Fatal']) 'resume nicht fatal'
    Assert ([bool]($steps | Where-Object { $_['Key'] -eq 'pause' } | Select-Object -First 1)['Fatal']) 'pause fatal (Abbruch vor jeder Aenderung)'
    foreach ($m in @('install', 'update', 'repeat')) { Assert ((& $keys (& $mk $m)) -match 'iis,warmup,') "$m`: warmup direkt nach iis" }
    Assert (-not [bool]($steps | Where-Object { $_['Key'] -eq 'warmup' } | Select-Object -First 1)['Fatal']) 'warmup nicht fatal'
}
Test-Case 'Skript: Aufgaben auch nach Fehler wieder aktiv, App-Pool beim Aktualisieren bis nach migrate aus' {
    $inv = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Installation' }, $true)
    $try = $inv.Find({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] -and $n.Finally }, $true)
    Assert ($try.Finally.Extent.Text -match 'Resume-ProjectTasks') 'finally aktiviert die Aufgaben wieder'
    $site = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ProjectSite' }, $true)
    Assert ($site.Extent.Text -match 'KeepPoolStopped') 'Set-ProjectSite kann den Pool aus lassen'
    Assert ($inv.Extent.Text -notmatch 'Copy-ProgramCode[^\r\n]*\r?\n\s*if \(\$poolStopped\) \{ Start-ProjectPool') 'kein Start direkt nach robocopy'
}
Test-Case 'Fertig: Hoehe der Knopfleiste nach der Zahl der Knoepfe (keine abgeschnittene Reihe)' {
    Assert-Equal 44 (Get-FinishButtonsHeight -Count 3 -Width 932) 'drei passen in eine Reihe'
    Assert-Equal 84 (Get-FinishButtonsHeight -Count 6 -Width 932) 'sechs Knoepfe: zwei Reihen'
    Assert-Equal 124 (Get-FinishButtonsHeight -Count 6 -Width 620) 'zwei je Reihe: drei Reihen'
    Assert-Equal 244 (Get-FinishButtonsHeight -Count 6 -Width 100) 'schmal: einer je Reihe'
    Assert-Equal 0 (Get-FinishButtonsHeight -Count 0 -Width 932)
}
Test-Case 'Symbole: archive/box im 24er-Raster, Katalog-Icons gezeichnet oder Buchstabe, Farbe aus tone' {
    foreach ($n in @('archive', 'box')) {
        Assert $script:TileIcons.ContainsKey($n) $n
        foreach ($line in $script:TileIcons[$n]) {
            Assert (@($line).Count -ge 4 -and @($line).Count % 2 -eq 0) "$n`: Linienzug mit Punktpaaren"
            foreach ($c in $line) { Assert ($c -ge 0 -and $c -le 24) "$n`: $c im Raster" }
        }
    }
    Assert-Equal 3 @($script:TileIcons['archive']).Count 'archive: drei Linienzuege'
    Assert $script:TileIcons.ContainsKey($catalog.Services['werner'].Icon) 'werner-Symbol zeichenbar'
    Assert-Equal '0,99,177' ((Get-ServiceTileColor -Tone 'primary') -join ',')
    Assert-Equal ((Get-ServiceTileColor -Index 1) -join ',') ((Get-ServiceTileColor -Tone 'gibtsnicht' -Index 1) -join ',') 'unbekannter Ton -> Palette'
}
Test-Case 'Get-DbCtypeCandidates: Ausgabe von PostgreSQL 18.6 unter Windows (msvc)' {
    Assert-Equal 'German_Germany.1252' @(Get-DbCtypeCandidates -ServerVersion 'PostgreSQL 18.6 on x86_64-windows, compiled by msvc-19.44.35217, 64-bit')[0]
    Assert-Equal 'German_Germany.1252' @(Get-DbCtypeCandidates -ServerVersion 'PostgreSQL 18.6, compiled by msvc-19.44.35217, 64-bit')[0] 'auch ohne windows im Text'
}

# =============================================================================
Write-Host "`n== Server-Werte fuer KI ueber das DMS (FastCGI, Upload-Grenze, php.ini)"
$fastCgiOut = @'
<system.webServer>
  <fastCgi>
    <application fullPath="C:\Program Files\PHP\php-cgi.exe" arguments="-d memory_limit=512M" activityTimeout="1200" requestTimeout="1200" />
    <application fullPath="C:\Program Files\PHP\php-cgi.exe" activityTimeout="600" requestTimeout="900" instanceMaxRequests="10000">
      <environmentVariables>
        <environmentVariable name="PHP_FCGI_MAX_REQUESTS" value="10000" />
      </environmentVariables>
    </application>
    <application fullPath="D:\PHP84\php-cgi.exe" />
  </fastCgi>
</system.webServer>
'@
Test-Case 'FastCGI: Zeitlimits aus der appcmd-Ausgabe, Argumente unterscheiden, IIS-Standard' {
    $t = Get-FastCgiTimeouts -FastCgiText $fastCgiOut -FullPath 'C:\Program Files\PHP\php-cgi.exe'
    Assert-Equal 600 $t.Activity; Assert-Equal 900 $t.Request
    $t2 = Get-FastCgiTimeouts -FastCgiText $fastCgiOut -FullPath 'C:\Program Files\PHP\php-cgi.exe' -Arguments '-d memory_limit=512M'
    Assert-Equal 1200 $t2.Request 'Anwendung mit Argumenten'
    $t3 = Get-FastCgiTimeouts -FastCgiText $fastCgiOut -FullPath 'd:\php84\PHP-CGI.EXE'
    Assert-Equal 30 $t3.Activity 'IIS-Standard activityTimeout'; Assert-Equal 90 $t3.Request 'IIS-Standard requestTimeout'
    Assert ($null -eq (Get-FastCgiTimeouts -FastCgiText $fastCgiOut -FullPath 'C:\gibts\php-cgi.exe')) 'unbekannt'
}
Test-Case 'FastCGI-Hinweis auf Pruefen: unter 960 s Warnung, sonst OK, fehlt -> Info; SNAIL setzt nichts (WIPP)' {
    $w = Get-FastCgiTimeoutCheck -FastCgiText $fastCgiOut -PhpExe 'C:\Program Files\PHP\php.exe'
    Assert-Equal 'Warn' $w.Level; Assert ($w.Text -match 'activityTimeout 600 s, requestTimeout 900 s' -and $w.Text -match '960') $w.Text
    $ok = Get-FastCgiTimeoutCheck -FastCgiText ($fastCgiOut -replace 'activityTimeout="600" requestTimeout="900"', 'activityTimeout="960" requestTimeout="3600"') -PhpExe 'C:\Program Files\PHP\php.exe'
    Assert-Equal 'Ok' $ok.Level $ok.Text
    Assert-Equal 'Warn' (Get-FastCgiTimeoutCheck -FastCgiText $fastCgiOut -PhpExe 'D:\PHP84\php.exe').Level 'IIS-Standard 30/90'
    Assert-Equal 'Info' (Get-FastCgiTimeoutCheck -FastCgiText $fastCgiOut -PhpExe 'E:\x\php.exe').Level 'keine Anwendung'
    foreach ($x in @($w.Text, $ok.Text)) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
    Assert (-not (Get-Command Set-FastCgiTimeouts -ErrorAction SilentlyContinue)) 'kein Schritt, der FastCGI setzt'
}
Test-Case 'Kaltstart: FastCGI idleTimeout/instanceMaxRequests/PHP_FCGI_MAX_REQUESTS nur pruefen (WIPP setzt global)' {
    $apps = @(Get-FastCgiApps $fastCgiOut)
    Assert-Equal 3 $apps.Count 'drei Anwendungen'
    Assert-Equal '10000' $apps[1].Env['PHP_FCGI_MAX_REQUESTS'] 'Umgebungsvariable gelesen (<environmentVariable>, so zeigt es appcmd; 7.12.1 fand sie nicht)'
    Assert-Equal '7' (@(Get-FastCgiApps '<fastCgi><application fullPath="x"><environmentVariables><environmentVariable value="7" name="A" /></environmentVariables></application></fastCgi>')[0].Env['A']) 'Reihenfolge der Attribute egal'
    $w = Get-FastCgiWarmCheck -FastCgiText $fastCgiOut -PhpExe 'C:\Program Files\PHP\php.exe'
    Assert-Equal 'Warn' $w.Level $w.Text
    Assert ($w.Text -match 'idleTimeout 300 s' -and $w.Text -match 'idleTimeout >= 3600' -and $w.Text -notmatch 'instanceMaxRequests =' -and $w.Text -match 'WIPP \(ab 1\.11\.4\) erneut') $w.Text
    $good = $fastCgiOut -replace 'instanceMaxRequests="10000"', 'instanceMaxRequests="10000" idleTimeout="3600"'
    Assert-Equal 'Ok' (Get-FastCgiWarmCheck -FastCgiText $good -PhpExe 'C:\Program Files\PHP\php.exe').Level
    $mismatch = $good -replace 'value="10000"', 'value="500"'
    Assert ((Get-FastCgiWarmCheck -FastCgiText $mismatch -PhpExe 'C:\Program Files\PHP\php.exe').Text -match 'PHP_FCGI_MAX_REQUESTS = 10000') 'Abweichung erkannt'
    Assert-Equal 'Ok' (Get-FastCgiWarmCheck -FastCgiText ($good -replace 'idleTimeout="3600"', 'idleTimeout="7200"') -PhpExe 'C:\Program Files\PHP\php.exe').Level 'idleTimeout hoeher bleibt ok (>=)'
    $more = ($good -replace 'instanceMaxRequests="10000"', 'instanceMaxRequests="20000"') -replace 'value="10000"', 'value="20000"'
    Assert-Equal 'Warn' (Get-FastCgiWarmCheck -FastCgiText $more -PhpExe 'C:\Program Files\PHP\php.exe').Level 'instanceMaxRequests und PHP_FCGI_MAX_REQUESTS genau 10000 (wie WIPP)'
    $d = Get-FastCgiWarmCheck -FastCgiText $fastCgiOut -PhpExe 'D:\PHP84\php.exe'
    Assert ($d.Text -match 'instanceMaxRequests 200' -and $d.Text -match 'nicht gesetzt') "IIS-Standard: $($d.Text)"
    Assert ($null -eq (Get-FastCgiWarmCheck -FastCgiText $fastCgiOut -PhpExe 'E:\x\php.exe')) 'keine Anwendung'
    foreach ($x in @($w.Text, $d.Text)) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
}
Test-Case 'Kaltstart: Recycling-Zeitpunkt je Programm stabil 03:MM, Zeitplan und Aufwaerm-URL idempotent' {
    $a = Get-RecycleTime -Ordner 'werner'
    Assert ($a -match '^03:[0-5]\d:00$') $a
    Assert-Equal $a (Get-RecycleTime -Ordner 'WERNER') 'Gross/klein egal'
    Assert-Equal $a (Get-RecycleTime -Ordner 'werner') 'stabil'
    $mins = @('werner', 'dms', 'archiv', 'zeiten', 'akten') | ForEach-Object { Get-RecycleTime -Ordner $_ } | Select-Object -Unique
    Assert ($mins.Count -ge 4) "versetzt: $($mins -join ',')"
    $pool = @'
<add name="werner" managedRuntimeVersion="" startMode="OnDemand">
  <processModel identityType="ApplicationPoolIdentity" idleTimeout="00:20:00" />
  <recycling>
    <periodicRestart time="1.05:00:00">
      <schedule>
        <add value="02:00:00" />
        <add value="VALUE" />
      </schedule>
    </periodicRestart>
  </recycling>
</add>
'@.Replace('VALUE', $a)
    Assert-Equal ("02:00:00,$a") ((Get-AppPoolScheduleValues $pool) -join ',')
    $ed = @(Get-ScheduleEditArgs -Pool 'werner' -Current @('02:00:00', $a) -Want $a)
    Assert-Equal 1 $ed.Count 'nur den fremden Zeitpunkt entfernen'
    Assert-Equal "/-[name='werner'].recycling.periodicRestart.schedule.[value='02:00:00']" $ed[0][3]
    Assert ($ed[0] -contains '-section:system.applicationHost/applicationPools' -and $ed[0] -contains '/commit:apphost') 'Abschnitt applicationPools'
    Assert-Equal 0 @(Get-ScheduleEditArgs -Pool 'werner' -Current @($a) -Want $a).Count 'schon richtig: nichts tun'
    $ed = @(Get-ScheduleEditArgs -Pool 'werner' -Current @() -Want $a)
    Assert-Equal "/+[name='werner'].recycling.periodicRestart.schedule.[value='$a']" $ed[0][3] 'leer: hinzufuegen'
    Assert-Equal 0 @(Get-AppPoolScheduleValues '<add name="x"><recycling><periodicRestart time="00:00:00"><schedule /></periodicRestart></recycling></add>').Count 'leerer Zeitplan'
    $c = Get-AppPoolWarmCheck -Text $pool -Want $a
    Assert ($c.Level -eq 'Warn' -and $c.Text -match 'startMode OnDemand' -and $c.Text -match '00:20:00' -and $c.Text -match '1.05:00:00' -and $c.Text -match '02:00:00') $c.Text
    $fixed = $pool.Replace('OnDemand', 'AlwaysRunning').Replace('idleTimeout="00:20:00"', 'idleTimeout="00:00:00"').Replace('time="1.05:00:00"', 'time="00:00:00"').Replace("<add value=""02:00:00"" />", '')
    Assert-Equal 'Ok' (Get-AppPoolWarmCheck -Text $fixed -Want $a).Level (Get-AppPoolWarmCheck -Text $fixed -Want $a).Text
    Assert ($null -eq (Get-AppPoolWarmCheck -Text 'ERROR ( message:Cannot find APPPOOL object with identifier "x". )' -Want $a)) 'Pool fehlt noch'
    $init = '<system.webServer><applicationInitialization doAppInitAfterRestart="true"><add initializationPage="/alt" /></applicationInitialization></system.webServer>'
    Assert-Equal '/alt' ((Get-AppInitPages $init) -join ',')
    $ia = @(Get-AppInitEditArgs -Site 'werner' -Current @(Get-AppInitPages $init) -Want '/login')
    Assert-Equal 3 $ia.Count 'doAppInitAfterRestart, alt weg, neu dazu'
    Assert ($ia[0] -contains '/doAppInitAfterRestart:true' -and $ia[0] -contains '/commit:apphost') 'in der applicationHost.config'
    Assert-Equal "/-[initializationPage='/alt']" $ia[1][4]; Assert-Equal "/+[initializationPage='/login']" $ia[2][4]
    Assert-Equal 1 @(Get-AppInitEditArgs -Site 'werner' -Current @('/login') -Want '/login').Count 'schon richtig: nur doAppInitAfterRestart'
    $wp = Join-Path $tmp 'warm'; New-Item -ItemType Directory -Path (Join-Path $wp 'config') -Force | Out-Null
    Assert-Equal '/login' (Get-WarmupPath -ProgDir $wp) 'ohne routes.php: Rueckfall'
    [System.IO.File]::WriteAllText((Join-Path $wp 'config/routes.php'), "<?php`nreturn [`n    'GET /login' => [AuthController::class, 'showLogin', Router::PUBLIC],`n    'GET /aufwaermen-alt' => [X::class, 'y', Router::PUBLIC],`n];")
    Assert-Equal '/login' (Get-WarmupPath -ProgDir $wp) 'Vorlage vor 1.64'
    # echtes Format der Vorlage (Befund SRV-Test 18.11.: 7.12.3 fand es nicht)
    [System.IO.File]::WriteAllText((Join-Path $wp 'config/routes.php'), "<?php`nreturn [`n    'GET /aufwaermen' => [ConnectionController::class, 'warmUp', Router::NO_SESSION],`n];")
    Assert-Equal '/aufwaermen' (Get-WarmupPath -ProgDir $wp) "'GET /aufwaermen' => ..."
    if (Test-Path -LiteralPath (Join-Path $Vorlage 'config/routes.php')) {
        $hasRoute = ([System.IO.File]::ReadAllText((Join-Path $Vorlage 'config/routes.php'))).Contains("'GET /aufwaermen'")
        Assert-Equal $(if ($hasRoute) { '/aufwaermen' } else { '/login' }) (Get-WarmupPath -ProgDir $Vorlage) 'routes.php der Vorlage'
    }
    [System.IO.File]::WriteAllText((Join-Path $wp 'config/routes.php'), "<?php`n`$r->get('/aufwaermen', [WarmUpController::class, 'show'], Router::NO_SESSION);")
    Assert-Equal '/aufwaermen' (Get-WarmupPath -ProgDir $wp) 'Vorlage ab 1.64'
    Assert-Equal '/login' (Get-WarmupPath -ProgDir '') 'kein Programmordner'
}
Test-Case 'Kaltstart 7.12.1: Zeitplan nur am Pool aendern, geerbte Eintraege (applicationPoolDefaults) nicht entfernen' {
    $want = Get-RecycleTime -Ordner 'werner'
    # appcmd list config -section:system.applicationHost/applicationPools (nur gesetzte Werte)
    $sect = @'
<system.applicationHost>
  <applicationPools>
    <add name="DefaultAppPool" />
    <add name="werner" managedRuntimeVersion="" startMode="AlwaysRunning">
      <processModel identityType="ApplicationPoolIdentity" idleTimeout="00:00:00" />
      <recycling>
        <periodicRestart time="00:00:00">
          <schedule>
            <add value="04:00:00" />
          </schedule>
        </periodicRestart>
      </recycling>
    </add>
    <add name="dms" managedRuntimeVersion="" />
    <applicationPoolDefaults managedRuntimeVersion="v4.0">
      <processModel identityType="ApplicationPoolIdentity" />
      <recycling>
        <periodicRestart>
          <schedule>
            <add value="01:30:00" />
          </schedule>
        </periodicRestart>
      </recycling>
    </applicationPoolDefaults>
  </applicationPools>
</system.applicationHost>
'@
    $c = Get-PoolScheduleConfig -Text $sect -Pool 'WERNER'
    Assert-Equal '04:00:00' ($c.Pool -join ',') 'am Pool'
    Assert-Equal '01:30:00' ($c.Defaults -join ',') 'Vorgaben'
    Assert-Equal 0 @((Get-PoolScheduleConfig -Text $sect -Pool 'dms').Pool).Count 'dms: nichts am Pool'
    Assert-Equal 0 @((Get-PoolScheduleConfig -Text 'ERROR ( message:kaputt )' -Pool 'x').Pool).Count 'keine XML-Ausgabe'
    $ed = @(Get-ScheduleEditArgs -Pool 'werner' -Current $c.Pool -Want $want)
    Assert-Equal 2 $ed.Count 'eigenen alten Zeitpunkt weg, neuen dazu - 01:30 (geerbt) nicht anfassen'
    Assert (@(@($ed | ForEach-Object { $_[3] }) -match '01:30').Count -eq 0) 'geerbter Eintrag bleibt'
    # Ablauf mit nachgebildetem appcmd: Entfernen scheitert (wie auf SRV-Test), Hinzufuegen klappt
    $script:calls = New-Object System.Collections.Generic.List[string]
    $script:effective = @('01:30:00', '04:00:00')
    function Invoke-AppCmd {
        param([string[]]$Arguments)
        $script:calls.Add(($Arguments -join ' '))
        if ($Arguments[0] -eq 'list' -and $Arguments[1] -eq 'config') { return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @($sect -split "`n") } }
        if ($Arguments[0] -eq 'list' -and $Arguments[1] -eq 'apppool') {
            $adds = ($script:effective | ForEach-Object { "<add value=""$_"" />" }) -join ''
            return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @("<add name=""werner""><recycling><periodicRestart time=""00:00:00""><schedule>$adds</schedule></periodicRestart></recycling></add>") }
        }
        if ($Arguments[3] -like '/-*') { return [pscustomobject]@{ ExitCode = 1168; Output = 'ERROR ( message:Angefordertes Auflistungselement kann nicht gefunden werden. )'; Lines = @() } }
        if ($Arguments[3] -like '/+*') { $script:effective += $want; return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @() } }
        return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @() }
    }
    $script:LogLines.Clear()
    $h = @(Set-PoolSchedule -Pool 'werner' -Want $want)
    Assert ((@($script:LogLines) -join ' ') -match 'nicht entfernt') 'Fehler beim Entfernen nur protokolliert'
    Assert-Equal 1 $h.Count ($h -join ' | ')
    Assert ($h[0] -match '01:30:00' -and $h[0] -match 'applicationPoolDefaults' -and $h[0] -match '04:00:00') $h[0]
    $script:effective = @($want)
    $sect2 = $sect -replace '<add value="04:00:00" />', "<add value=""$want"" />" -replace '<add value="01:30:00" />', ''
    $sect = $sect2
    $script:calls.Clear()
    Assert-Equal 0 @(Set-PoolSchedule -Pool 'werner' -Want $want).Count 'schon richtig: keine Hinweise'
    Assert (@(@($script:calls) -match '^set ').Count -eq 0) 'schon richtig: nichts geschrieben'
    $script:effective = @()
    $sect = $sect2 -replace "<add value=""$want"" />", ''
    function Invoke-AppCmd { param([string[]]$Arguments) if ($Arguments[0] -eq 'list' -and $Arguments[1] -eq 'config') { return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @($sect -split "`n") } }; if ($Arguments[0] -eq 'list') { return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @('<add name="werner"><recycling><periodicRestart><schedule /></periodicRestart></recycling></add>') } }; return [pscustomobject]@{ ExitCode = 13; Output = 'ERROR ( message:gesperrt )'; Lines = @() } }
    $h = @(Set-PoolSchedule -Pool 'werner' -Want $want)
    Assert ($h.Count -eq 1 -and $h[0] -match 'konnte nicht gesetzt werden' -and $h[0] -match 'gesperrt') "Hinzufuegen scheitert -> Hinweis statt Abbruch: $($h -join ' | ')"
    Remove-Item Function:\Invoke-AppCmd
    foreach ($x in $h) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ProjectWarmup' }, $true)
    Assert ($fn.Extent.Text -match 'Set-PoolSchedule' -and $fn.Extent.Text -notmatch 'Recycling-Zeitplan konnte nicht gesetzt werden: \$\(\$r\.Output\)" \}') 'Zeitplan bricht den Schritt nicht ab'
}
Test-Case 'Kaltstart 7.12.2: Aufwaerm-Seite nur an der Website aendern, geerbte nicht entfernen, Fehler nicht fatal' {
    $ia = @(Get-AppInitEditArgs -Site 'werner' -Current @() -Want '/aufwaermen' -Effective @('/'))
    Assert-Equal 2 $ia.Count 'geerbte Seite / nicht entfernen, /aufwaermen dazu'
    Assert-Equal "/+[initializationPage='/aufwaermen']" $ia[1][4]
    Assert-Equal 1 @(Get-AppInitEditArgs -Site 'werner' -Current @() -Want '/aufwaermen' -Effective @('/aufwaermen')).Count 'geerbt schon da: nichts hinzufuegen'
    # nachgebildetes appcmd: Serverebene hat '/', die Website erbt es; Entfernen scheitert
    $script:site = @('/')
    $script:server = @('/')
    $script:calls = New-Object System.Collections.Generic.List[string]
    $script:addFails = $false
    $mkOut = { param($pages) '<system.webServer><applicationInitialization doAppInitAfterRestart="true">' + (($pages | ForEach-Object { "<add initializationPage=""$_"" />" }) -join '') + '</applicationInitialization></system.webServer>' }
    function Invoke-AppCmd {
        param([string[]]$Arguments)
        $script:calls.Add(($Arguments -join ' '))
        if ($Arguments[0] -eq 'list') {
            $pages = if ($Arguments.Count -eq 4) { $script:site } else { $script:server }
            if ($Arguments[2] -like '-section:*') { $pages = $script:server }
            return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @(& $mkOut $pages) }
        }
        $what = $Arguments[4]
        if ($what -like '/-*') { return [pscustomobject]@{ ExitCode = 1168; Output = 'ERROR ( message:Angefordertes Auflistungselement kann nicht gefunden werden. )'; Lines = @() } }
        if ($what -like '/+*') {
            if ($script:addFails) { return [pscustomobject]@{ ExitCode = 1168; Output = 'ERROR ( message:Angefordertes Auflistungselement kann nicht gefunden werden. )'; Lines = @() } }
            $script:site += ($what -replace "^/\+\[initializationPage='(.*)'\]$", '$1')
        }
        return [pscustomobject]@{ ExitCode = 0; Output = ''; Lines = @() }
    }
    $h = @(Set-SiteAppInit -Site 'werner' -Want '/aufwaermen')
    Assert (@(@($script:calls) -match '^list config werner ').Count -gt 0) 'Website gelesen'
    Assert (@(@($script:calls) -match '^list config -section:').Count -gt 0) 'Serverebene gelesen'
    Assert (@(@($script:calls) -match "/-\[initializationPage='/'\]").Count -eq 0) 'geerbte Seite / nicht entfernt'
    Assert (@(@($script:calls) -match "/\+\[initializationPage='/aufwaermen'\]").Count -gt 0) '/aufwaermen hinzugefuegt'
    Assert ($h.Count -eq 1 -and $h[0] -match 'zusaetzlich /' -and $h[0] -match 'Serverebene') ($h -join ' | ')
    # alte eigene Seite /login: Entfernen scheitert -> nur Protokoll, /aufwaermen trotzdem gesetzt
    $script:site = @('/login'); $script:server = @(); $script:calls.Clear(); $script:LogLines.Clear()
    $h = @(Set-SiteAppInit -Site 'werner' -Want '/aufwaermen')
    Assert ((@($script:LogLines) -join ' ') -match 'nicht entfernt') 'Entfernen: nur Warnung im Protokoll'
    Assert (@(@($script:calls) -match "/\+\[initializationPage='/aufwaermen'\]").Count -gt 0) 'trotzdem hinzugefuegt'
    Assert ($h.Count -eq 1 -and $h[0] -match 'zusaetzlich /login') ($h -join ' | ')
    # Hinzufuegen scheitert (Befund SRV-Test 18.11.) -> Hinweise statt Abbruch, mit Befehl fuer Hand
    $script:site = @(); $script:server = @(); $script:addFails = $true
    $h = @(Set-SiteAppInit -Site 'werner' -Want '/aufwaermen')
    Assert ($h.Count -eq 2 -and $h[0] -match 'Auflistungselement' -and $h[1] -match '^Von Hand: appcmd set config werner') ($h -join ' | ')
    # schon richtig: nur doAppInitAfterRestart, keine Hinweise
    $script:site = @('/aufwaermen'); $script:addFails = $false; $script:calls.Clear()
    Assert-Equal 0 @(Set-SiteAppInit -Site 'werner' -Want '/aufwaermen').Count 'schon richtig'
    Assert-Equal 1 @(@($script:calls) -match '^set ').Count 'nur doAppInitAfterRestart geschrieben'
    Remove-Item Function:\Invoke-AppCmd
    foreach ($x in $h) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ProjectWarmup' }, $true)
    Assert ($fn.Extent.Text -match 'Set-SiteAppInit' -and $fn.Extent.Text -notmatch 'Application Initialization konnte nicht eingestellt werden') 'Aufwaerm-Seite bricht den Schritt nicht ab'
}
Test-Case 'check des DMS (7.12.4): Programme ohne https -> Hinweis auf die Reihenfolge' {
    $ue = [string][char]0xFC
    $lines = @(
        ('[  OK  ] Anmeldung: eigene Benutzer, Anmeldestelle f' + $ue + 'r die Programme (DMS) (auth.mode = provider)'),
        ('[FEHLER] Anmeldestelle: Programme nur ' + $ue + 'ber https'),
        ('         Einmal-Codes und Sitzungen gingen unverschl' + $ue + 'sselt ' + $ue + 'ber das Netz: auftragsprogramm (http://srv-test:21110/), renate (http://srv-test:21120/). In der services.json https-Adressen eintragen (Cloudflare Tunnel oder Zertifikat).')
    )
    $items = ConvertFrom-CheckOutput -Lines $lines
    $h = Get-ProviderHttpsHint -Items $items
    Assert ($h -match 'zuerst die Programme auftragsprogramm \(http://srv-test:21110/\), renate \(http://srv-test:21120/\)' -and $h -match 'danach beim DMS Einrichtung wiederholen') $h
    Assert ($h -cmatch '^[\x20-\x7E]+$') "nur ASCII: $h"
    Assert ($h -notmatch 'allow_lan_http') 'Hostnamen: kein Hinweis auf allow_lan_http'
    $lanItems = ConvertFrom-CheckOutput -Lines @(('[FEHLER] Anmeldestelle: Programme nur ' + $ue + 'ber https'), '         Netz: auftragsprogramm (http://10.0.0.126:21110/). In der services.json')
    $hl = Get-ProviderHttpsHint -Items $lanItems
    Assert ($hl -match 'auth.allow_lan_http => true' -and $hl -match 'Testsystem') $hl
    Assert ($hl -cmatch '^[\x20-\x7E]+$') "nur ASCII: $hl"
    Assert-Equal '' (Get-ProviderHttpsHint -Items (ConvertFrom-CheckOutput -Lines @('[FEHLER] Datenbank', ('[  OK  ] Anmeldestelle: Programme nur ' + $ue + 'ber https')))) 'nur bei diesem FEHLER'
    $inv = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Installation' }, $true).Extent.Text
    Assert ($inv -match 'Get-ProviderHttpsHint') 'in der Meldung des Schritts check'
}
Test-Case 'Protokoll (7.12.4): Stufe je Konsolenzeile nach Praefix, sonst nach Exit-Code' {
    Assert-Equal 'Ok' (Get-ConsoleLineLevel -Line '[  OK  ] Datenbank' -ExitCode 1)
    Assert-Equal 'Warn' (Get-ConsoleLineLevel -Line '[WARNUNG] Mail' -ExitCode 0)
    Assert-Equal 'Error' (Get-ConsoleLineLevel -Line '[FEHLER] Anmeldestelle' -ExitCode 1)
    Assert-Equal 'Info' (Get-ConsoleLineLevel -Line '[ INFO ] x' -ExitCode 1)
    Assert-Equal 'Warn' (Get-ConsoleLineLevel -Line '         Hinweiszeile' -ExitCode 1)
    Assert-Equal 'Info' (Get-ConsoleLineLevel -Line 'Ergebnis: 1 Fehler' -ExitCode 1 -ExitCodeChecked)
    Assert-Equal 'Info' (Get-ConsoleLineLevel -Line 'alles gut' -ExitCode 0)
}
Test-Case 'Fertig (7.12.6): Hinweis auf die Ersteinrichtung nur mit Route GET /system/einrichtung (Vorlage ab v2.11)' {
    $pd = Join-Path $tmp 'setup-hint'; New-Item -ItemType Directory -Path (Join-Path $pd 'config') -Force | Out-Null
    Assert-Equal '' (Get-SetupHint -ProgDir $pd -Url 'https://auftrag.example.de/') 'ohne routes.php'
    [System.IO.File]::WriteAllText((Join-Path $pd 'config/routes.php'), "<?php`nreturn [`n    'GET /system/einstellungen' => [X::class, 'y', 'settings.manage'],`n];")
    Assert-Equal '' (Get-SetupHint -ProgDir $pd -Url 'https://auftrag.example.de/') 'Vorlage vor v2.11'
    [System.IO.File]::WriteAllText((Join-Path $pd 'config/routes.php'), "<?php`nreturn [`n    'GET /system/einrichtung' => [App\Controller\SetupController::class, 'index', 'settings.manage'],`n];")
    $h = Get-SetupHint -ProgDir $pd -Url 'https://auftrag.example.de/'
    Assert ($h -match '^Naechster Schritt: ' -and $h.Contains('System -> Einstellungen -> Ersteinrichtung') -and $h.Contains('(Adresse: https://auftrag.example.de/system/einrichtung)')) $h
    Assert ((Get-SetupHint -ProgDir $pd -Url 'http://localhost:21110').Contains('http://localhost:21110/system/einrichtung')) 'ohne Schraegstrich'
    Assert-Equal '' (Get-SetupHint -ProgDir $pd -Url '') 'ohne Adresse'
    Assert ($h -cmatch '^[\x20-\x7E]+$') "nur ASCII: $h"
    if (Test-Path -LiteralPath (Join-Path $Vorlage 'config/routes.php')) {
        $has = ([System.IO.File]::ReadAllText((Join-Path $Vorlage 'config/routes.php'))).Contains("'GET /system/einrichtung'")
        Assert-Equal $has ([bool](Get-SetupHint -ProgDir $Vorlage -Url 'https://x.test/')) 'routes.php der Vorlage'
    }
    $sf = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Initialize-FinishPage' }, $true)
    Assert ($sf -and $sf.Extent.Text -match 'if \(\$r\.Success\)[\s\S]{0,200}Get-SetupHint') 'nur nach erfolgreichem Lauf'
}
Test-Case 'Externe Adresse (7.13): Hostname bewerten, extern_url in services.json, zweite IIS-Bindung nur bei Hostbindung' {
    $u = Get-ExternState -ExternHost $null -AppUrl 'https://auftrag.muster.de/'
    Assert (-not $u.Known -and $null -eq $u.Url) 'info ohne extern: nicht anfassen'
    $off = Get-ExternState -ExternHost '' -AppUrl 'https://auftrag.muster.de/'
    Assert ($off.Known -and $off.Ok -and $off.Url -eq '') 'leer: extern_url entfernen'
    $ok = Get-ExternState -ExternHost 'Ext.Auftrag.Muster.de' -AppUrl 'https://auftrag.muster.de/'
    Assert ($ok.Ok -and $ok.Host -eq 'ext.auftrag.muster.de' -and $ok.Url -eq 'https://ext.auftrag.muster.de/') $ok.Text
    $same = Get-ExternState -ExternHost 'auftrag.muster.de' -AppUrl 'https://auftrag.muster.de/'
    Assert (-not $same.Ok -and $null -eq $same.Url -and $same.Text -match 'derselbe Host') $same.Text
    foreach ($bad in @('ext auftrag.de', 'https://ext.x.de', 'ext.x.de/pfad', 'localhost', '-ext.x.de', 'ext..x.de')) {
        $b = Get-ExternState -ExternHost $bad -AppUrl 'https://a.de/'
        Assert (-not $b.Ok -and $null -eq $b.Url) "ungueltig: $bad"
    }
    foreach ($x in @($ok, $same, $off)) { Assert ($x.Text -cmatch '^[\x20-\x7E]+$') "nur ASCII: $($x.Text)" }
    # Bindungen
    Assert-Equal 'notneeded' (Get-ExternBindingAction -Bindings 'http/*:21110:' -Port 21110 -ExternHost 'ext.a.de') 'SNAIL-Standard: nur Port'
    Assert-Equal 'add' (Get-ExternBindingAction -Bindings 'http/*:21110:auftrag.a.de' -Port 21110 -ExternHost 'ext.a.de') 'hostgebunden'
    Assert-Equal 'present' (Get-ExternBindingAction -Bindings 'http/*:21110:auftrag.a.de,http/*:21110:EXT.a.de' -Port 21110 -ExternHost 'ext.a.de')
    Assert-Equal 'notneeded' (Get-ExternBindingAction -Bindings 'http/*:21110:,http/*:80:intern.a.de' -Port 21110 -ExternHost 'ext.a.de') 'Hostbindung auf anderem Port zaehlt nicht'
    $f = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ExternBinding' }, $true).Extent.Text
    Assert ($f -notmatch '/-bindings') 'nie Bindungen entfernen'
    Assert ($f -match "/\+bindings\.\[protocol='http',bindingInformation='\*:\$\{port\}:") 'appcmd +bindings'
    # services.json
    $svcA = [pscustomobject]@{ Key = 'auftragsprogramm'; Name = 'Auftragsprogramm'; Icon = 'box'; Tone = 'amber'; Description = '' }
    $t = Merge-ServicesJson -Tree $null -Service $svcA -Installation ([pscustomobject]@{ Key = 'w3'; Name = 'W3'; Url = 'https://auftrag.a.de/'; ExternUrl = 'https://ext.a.de/' })
    Assert-Equal 'https://ext.a.de/' $t['services'][0]['installations'][0]['extern_url']
    $t = Merge-ServicesJson -Tree $t -Service $svcA -Installation ([pscustomobject]@{ Key = 'w3'; Name = 'W3'; Url = 'https://auftrag.a.de/'; ExternUrl = $null })
    Assert-Equal 'https://ext.a.de/' $t['services'][0]['installations'][0]['extern_url'] 'unbekannt: bleibt'
    $t = Merge-ServicesJson -Tree $t -Service $svcA -Installation ([pscustomobject]@{ Key = 'w3'; Name = 'W3'; Url = 'https://auftrag.a.de/' })
    Assert-Equal 'https://ext.a.de/' $t['services'][0]['installations'][0]['extern_url'] 'ohne Feld: bleibt'
    $sjx = Join-Path $tmp 'services-extern.json'
    [System.IO.File]::WriteAllText($sjx, (ConvertTo-ServicesJsonText -Tree $t))
    if (Test-Path -LiteralPath (Join-Path $Vorlage 'src/Support/ServiceDirectory.php')) {
        $r = Invoke-Php 'require $argv[1]; $d = new App\Support\ServiceDirectory($argv[2]); $l = $d->load(); $i = $d->installation("auftragsprogramm", "w3"); echo json_encode(["error" => $l["error"] ?? null, "url" => $i["url"] ?? null]);' @((Join-Path $Vorlage 'src/Support/ServiceDirectory.php'), $sjx)
        Assert ($r.Contains('auftrag.a.de') -and $r.Contains('"error":null')) "ServiceDirectory der Vorlage liest die Datei mit extern_url: $r"
    }
    $t = Merge-ServicesJson -Tree $t -Service $svcA -Installation ([pscustomobject]@{ Key = 'w3'; Name = 'W3'; Url = 'https://auftrag.a.de/'; ExternUrl = '' })
    Assert (-not $t['services'][0]['installations'][0].Contains('extern_url')) 'leer: entfernt'
}
Test-Case 'Cloudflare nachtragen (7.13.2): Team-Name kuerzen, Eingaben pruefen, nur leere Werte fuellen, sicher schreiben' {
    Assert-Equal 'firma' (ConvertTo-CfTeamName 'firma')
    Assert-Equal 'firma' (ConvertTo-CfTeamName ' Firma.cloudflareaccess.com ')
    Assert-Equal 'firma' (ConvertTo-CfTeamName 'https://firma.cloudflareaccess.com/')
    $aud = 'a' * 64
    Assert-Equal 0 @(Test-CloudflareInput -Team 'firma' -Aud $aud).Count 'ok'
    Assert-Equal 0 @(Test-CloudflareInput -Team '' -Aud '').Count 'beides leer = nichts'
    Assert (@(@(Test-CloudflareInput -Team 'firma' -Aud '') -match 'UND').Count -gt 0) 'nur eins'
    Assert (@(@(Test-CloudflareInput -Team 'fir ma' -Aud $aud) -match 'Team-Name').Count -gt 0) 'Leerzeichen'
    Assert (@(@(Test-CloudflareInput -Team 'firma' -Aud 'abc def') -match 'AUD').Count -gt 0) 'AUD ungueltig'
    $f = Get-CloudflareFill -CurTeam '' -CurAud '' -Team 'firma' -Aud $aud
    Assert-Equal 'cloudflare.team_domain,cloudflare.aud' (@($f.Values.Keys) -join ',')
    $f = Get-CloudflareFill -CurTeam 'alt' -CurAud '' -Team 'firma' -Aud $aud
    Assert-Equal 'cloudflare.aud' (@($f.Values.Keys) -join ',') 'gesetzter Team-Name bleibt'
    Assert ($f.Hints[0] -match 'team_domain ist schon gesetzt') ($f.Hints -join ' | ')
    Assert-Equal 0 (Get-CloudflareFill -CurTeam 'firma' -CurAud $aud -Team 'firma' -Aud $aud).Values.Count 'gleich: nichts'
    foreach ($x in @($script:CfTeamHelp, $script:CfAudHelp, (Get-CloudflareStateText -Config $null))) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
    Assert ($script:CfAudHelp -match 'Application Audience' -and $script:CfAudHelp -match 'Access -> Applications') $script:CfAudHelp
    Assert ($script:CfTeamHelp -match 'firma\.cloudflareaccess\.com') $script:CfTeamHelp
    # Zeile auf Pruefen
    Assert ((Get-CloudflareStateText -Config ([pscustomobject]@{ cloudflare = [pscustomobject]@{ team_domain = 'firma'; aud = $aud; guard = 'auto' } })) -match '^eingetragen \(Team firma, AUD gesetzt, Verbindungs-Waechter automatisch\)')
    Assert ((Get-CloudflareStateText -Config ([pscustomobject]@{ cloudflare = [pscustomobject]@{ team_domain = 'firma'; aud = ''; guard = $false } })) -match '^unvollstaendig \(es fehlt der AUD-Tag\)')
    Assert ((Get-CloudflareStateText -Config ([pscustomobject]@{ cloudflare = [pscustomobject]@{ team_domain = ''; aud = ''; guard = $false } })) -match '^nicht eingetragen')
    # echte config.php: leer -> eintragen, Sicherung, Waechter unveraendert, zweiter Lauf nichts
    $plan = New-AudioInstall 'cf-nach' $example $example
    $before = Get-ConfigJson $plan
    $r = Set-InstalledCloudflare -Plan $plan -Team 'firma' -Aud $aud
    Assert ($r.Ok -and @($r.Changed).Count -eq 2) $r.Text
    $after = Get-ConfigJson $plan
    Assert-Equal 'firma' $after.cloudflare.team_domain; Assert-Equal $aud $after.cloudflare.aud
    Assert-Equal ([string]$before.cloudflare.guard) ([string]$after.cloudflare.guard) 'Waechter unveraendert'
    foreach ($o in @($before, $after)) { $o.cloudflare.PSObject.Properties.Remove('team_domain'); $o.cloudflare.PSObject.Properties.Remove('aud') }
    Assert-Equal ($before | ConvertTo-Json -Depth 5 -Compress) ($after | ConvertTo-Json -Depth 5 -Compress) 'alle anderen Werte gleich'
    Assert ((Get-Backups $plan).Count -ge 1) 'Sicherung'
    Assert ($r.Text -notmatch [regex]::Escape($aud)) 'AUD nicht in der Meldung'
    $r2 = Set-InstalledCloudflare -Plan $plan -Team 'anders' -Aud ('b' * 64)
    Assert ($r2.Ok -and @($r2.Changed).Count -eq 0 -and $r2.Text -match 'schon gesetzt') $r2.Text
    Assert-Equal 'firma' (Get-ConfigJson $plan).cloudflare.team_domain 'nie ueberschreiben'
    $src = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-InstalledCloudflare' }, $true).Extent.Text
    Assert ($src -match 'Edit-InstalledConfig' -and $src -notmatch 'cloudflare\.guard') 'sicheres Verfahren, Waechter nicht anfassen'
}
Test-Case 'Einrichtungsschritte (7.14, Vorlage v2.75): php bin\console einrichtung nach info, nie fatal' {
    $ok = Get-ProgramSetupResult -ExitCode 0 -Lines @('[INFO] Schritt besucher.tablet-konto: Konto fuer das Empfangs-Tablet anlegen', '[OK] Konto angelegt', '[OK] Einrichtung: 1 erledigt, 0 schon erledigt')
    Assert ($ok.Ok -and $ok.Summary -eq '1 erledigt, 0 schon erledigt') $ok.Text
    $none = Get-ProgramSetupResult -ExitCode 0 -Lines @('[INFO] Einrichtung: keine Schritte')
    Assert ($none.Ok -and $none.Summary -eq 'keine Schritte') $none.Text
    $f1 = Get-ProgramSetupResult -ExitCode 1 -Lines @('[INFO] Schritt a.b: x', '[FEHLER] Konto konnte nicht angelegt werden', ([string][char]0x5B + 'WARNUNG] Einrichtung: 1 Schritt(e) fehlgeschlagen ' + [char]0x2014 + ' beim naechsten Lauf erneut'))
    Assert (-not $f1.Ok -and $f1.Text -match 'naechsten Lauf erneut' -and $f1.Summary -match 'fehlgeschlagen') $f1.Text
    $f2 = Get-ProgramSetupResult -ExitCode 2 -Lines @('[FEHLER] Offene Migrationen - zuerst migrate')
    Assert (-not $f2.Ok -and $f2.Summary -eq 'nicht ausfuehrbar' -and $f2.Text -match 'Offene Migrationen') $f2.Text
    $u = Get-ProgramSetupResult -ExitCode 1 -Lines @('Unbekannter Befehl: einrichtung')
    Assert ($u.Text -match 'kennt php bin\\console einrichtung nicht') $u.Text
    $t = Get-ProgramSetupResult -ExitCode 1 -Lines @('[FEHLER] pt1_' + ('A' * 40))
    Assert ($t.Text -notmatch 'pt1_A') 'Token unkenntlich'
    foreach ($x in @($ok.Text, $f2.Text, $u.Text)) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
    # nachgebildete Konsole
    $pd = Join-Path $tmp 'setup-prog'; New-Item -ItemType Directory -Path (Join-Path $pd 'bin') -Force | Out-Null
    $plan = [pscustomobject]@{ ProgDir = $pd; PhpExe = $PhpExe }
    $con = @'
<?php
$c = $argv[1] ?? '';
if ($c === 'info') { echo json_encode(['app' => ['service' => 'x'], 'einrichtung' => EINR]); exit(0); }
if ($c === 'einrichtung') { echo "[INFO] Schritt besucher.tablet-konto: Konto\n[INFO] Konto schon vorhanden\n[OK] Einrichtung: 0 erledigt, 1 schon erledigt\n"; exit(ECODE); }
fwrite(STDERR, "Unbekannter Befehl: $c\n"); exit(1);
'@
    [System.IO.File]::WriteAllText((Join-Path $pd 'bin/console'), $con.Replace('EINR', 'true').Replace('ECODE', '0'))
    $r = Invoke-ProgramSetup -Plan $plan
    Assert ($r.Ran -and $r.Ok -and $r.Summary -eq '0 erledigt, 1 schon erledigt') $r.Text
    [System.IO.File]::WriteAllText((Join-Path $pd 'bin/console'), $con.Replace('EINR', 'true').Replace('ECODE', '2'))
    $r = Invoke-ProgramSetup -Plan $plan
    Assert ($r.Ran -and -not $r.Ok -and $r.Summary -eq 'nicht ausfuehrbar') $r.Text
    [System.IO.File]::WriteAllText((Join-Path $pd 'bin/console'), $con.Replace("'einrichtung' => EINR", "'x' => 1").Replace('ECODE', '0'))
    $r = Invoke-ProgramSetup -Plan $plan
    Assert (-not $r.Ran -and $r.Ok) 'info ohne einrichtung: nichts aufrufen'
    [System.IO.File]::WriteAllText((Join-Path $pd 'bin/console'), $con.Replace('EINR', '"ja"').Replace('ECODE', '0'))
    Assert (-not (Invoke-ProgramSetup -Plan $plan).Ran) 'nur true (bool) zaehlt'
    # Schritt in jedem Modus, nach migrate/admin/services/dmstoken, vor task und check, nicht fatal
    $mk = { param($m, $role) [pscustomobject]@{ Mode = $m; SkipBackup = $false; Source = $(if ($m -ne 'repeat') { 'zip' } else { $null }); Kind = $(if ($m -eq 'install') { 'new' } else { 'installed' }); Inst = [pscustomobject]@{ Firewall = $false }; DmsRole = $role } }
    foreach ($m in @('install', 'repeat', 'update')) {
        foreach ($role in @('local', 'dms')) {
            $keys = @(Get-StepPlan -Plan (& $mk $m $role) | ForEach-Object { $_['Key'] })
            $i = [array]::IndexOf($keys, 'setup')
            Assert ($i -gt [array]::IndexOf($keys, 'migrate') -and $i -gt [array]::IndexOf($keys, 'services')) "$m/$role nach migrate und services: $($keys -join ',')"
            if ($role -eq 'dms') { Assert ($i -gt [array]::IndexOf($keys, 'dmstoken')) "$m nach dmstoken" }
            if ($m -ne 'update') { Assert ($i -gt [array]::IndexOf($keys, 'admin')) "$m nach admin" }
            $ic = [array]::IndexOf($keys, 'check')
            Assert ($ic -lt 0 -or $i -lt $ic) "$m vor check"
        }
    }
    $st = @(Get-StepPlan -Plan (& $mk 'update' 'local')) | Where-Object { $_['Key'] -eq 'setup' } | Select-Object -First 1
    Assert (-not [bool]$st['Fatal']) 'nicht fatal'
    $res = New-TestResult
    $res.Setup = $ok
    Assert (((Get-FinishAccess -Result $res).Lines -join "`n") -match 'Einrichtung: 1 erledigt, 0 schon erledigt') 'Fertig'
}
Test-Case 'Pruefen (7.12.4): Knopf je Modus, vorhandene Installation vor dem Pruefen frisch lesen' {
    Assert-Equal 'Installieren' (Get-RunVerb -Mode 'install')
    Assert-Equal 'Wiederholen' (Get-RunVerb -Mode 'repeat')
    Assert-Equal 'Aktualisieren' (Get-RunVerb -Mode 'update')
    Assert-Equal 'Installieren' (Get-RunVerb -Mode '')
    $cp = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-CheckPage' }, $true).Extent.Text
    Assert ($cp.IndexOf('Update-InstalledTarget') -ge 0 -and $cp.IndexOf('Update-InstalledTarget') -lt $cp.IndexOf('Test-Installation')) 'frisch lesen vor Test-Installation'
}
Test-Case 'Kaltstart: OPcache/realpath_cache bewerten, opcache.file_cache muss leer sein' {
    $good = @{ loaded = '1'; 'opcache.enable' = '1'; 'opcache.memory_consumption' = '256'; 'opcache.max_accelerated_files' = '20000'; 'opcache.validate_timestamps' = '1'; 'opcache.revalidate_freq' = '60'; realpath_cache_size = '4096K'; realpath_cache_ttl = '600'; 'opcache.file_cache' = '' }
    Assert-Equal 0 @(Get-OpcacheWarnings -Values $good).Count 'alles wie gewuenscht'
    $more = $good.Clone(); $more['opcache.memory_consumption'] = '512'; $more['realpath_cache_size'] = '8M'
    Assert-Equal 0 @(Get-OpcacheWarnings -Values $more).Count 'mehr ist auch gut'
    $bad = $good.Clone(); $bad['opcache.enable'] = ''; $bad['opcache.memory_consumption'] = '128'; $bad['realpath_cache_size'] = '16K'; $bad['realpath_cache_ttl'] = '120'; $bad['opcache.file_cache'] = 'C:\tmp\oc'; $bad['opcache.revalidate_freq'] = '2'
    $w = @(Get-OpcacheWarnings -Values $bad)
    Assert-Equal 1 $w.Count 'eine Zeile'
    foreach ($x in @('opcache.enable 0', 'memory_consumption 128', 'realpath_cache_size 16K', 'realpath_cache_ttl 120', 'file_cache ist gesetzt', 'revalidate_freq 2')) { Assert ($w[0].Contains($x)) "$x in: $($w[0])" }
    Assert ($w[0] -notmatch 'max_accelerated_files') 'nur Abweichungen'
    $off = $good.Clone(); $off['loaded'] = '0'
    Assert (@(Get-OpcacheWarnings -Values $off)[0] -match 'nicht geladen') 'OPcache fehlt'
    foreach ($x in @($w[0])) { Assert ($x -cmatch '^[\x20-\x7E]+$') "nur ASCII: $x" }
    Assert (-not (Get-Command Set-PhpOpcache -ErrorAction SilentlyContinue)) 'SNAIL schreibt die php.ini nicht'
    $live = Get-PhpOpcacheValues -PhpExe $PhpExe
    Assert ($live -and $live.ContainsKey('loaded') -and $live.ContainsKey('opcache.file_cache') -and $live.ContainsKey('realpath_cache_size')) 'Werte ueber php.exe gelesen'
    Assert (@(Get-OpcacheWarnings -Values $live).Count -le 1) 'hoechstens eine Zeile'
}
Test-Case 'Upload-Grenze mit Mindestwert des Katalogs (werner 48 MB), Bedarf fuer php.ini' {
    Assert-Equal ([long](26 * 1048576)) (Get-UploadLimitBytes -MaxMb 25) 'ohne Mindestwert und Audio wie bisher'
    Assert-Equal ([long](48 * 1048576 + 10485760)) (Get-UploadLimitBytes -MaxMb 25 -MinMb 48) 'werner ohne Audio'
    Assert-Equal ([long]325058560) (Get-UploadLimitBytes -MaxMb 25 -AudioMaxMb 300 -MinMb 48) 'Audio groesser'
    Assert-Equal ([long](250 * 1048576 + 10485760)) (Get-UploadLimitBytes -MaxMb 250 -MinMb 48)
    Assert-Equal 48 (Get-UploadNeedMb -MaxMb 25 -MinMb 48); Assert-Equal 300 (Get-UploadNeedMb -MaxMb 25 -AudioMaxMb 300 -MinMb 48); Assert-Equal 25 (Get-UploadNeedMb -MaxMb 25)
}
Test-Case 'Format-UploadLimitLog: alle vier Faelle (mit/ohne Audio, mit/ohne Mindestwert) und hoeherer Wert' {
    Assert-Equal 'Upload-Grenze der Website: 27262976 Bytes (26 MB, uploads.max_mb = 25)' (Format-UploadLimitLog -Bytes 27262976 -MaxMb 25)
    Assert-Equal 'Upload-Grenze der Website: 325058560 Bytes (310 MB, uploads.max_mb = 25, uploads.audio_max_mb = 300)' (Format-UploadLimitLog -Bytes 325058560 -MaxMb 25 -AudioMaxMb 300)
    Assert-Equal 'Upload-Grenze der Website: 60817408 Bytes (58 MB, uploads.max_mb = 25, Mindestwert 48 MB)' (Format-UploadLimitLog -Bytes 60817408 -MaxMb 25 -MinMb 48)
    Assert-Equal 'Upload-Grenze der Website: 325058560 Bytes (310 MB, uploads.max_mb = 25, uploads.audio_max_mb = 300, Mindestwert 48 MB)' (Format-UploadLimitLog -Bytes 325058560 -MaxMb 25 -AudioMaxMb 300 -MinMb 48)
    Assert-Equal 'Upload-Grenze der Website: 2000000000 Bytes (1907 MB, uploads.max_mb = 25, Mindestwert 48 MB, hoeherer Wert der Website bleibt)' (Format-UploadLimitLog -Bytes 2000000000 -MaxMb 25 -MinMb 48 -KeptHigher $true)
}
Test-Case 'Skript: kein "-f ... + ..." ohne Klammern (Komma bindet staerker als +, -f wirft dann)' {
    $hits = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.BinaryExpressionAst] -and @('Plus', 'Minus') -contains [string]$n.Operator -and $n.Left -is [System.Management.Automation.Language.BinaryExpressionAst] -and [string]$n.Left.Operator -eq 'Format' }, $true))
    Assert-Equal 0 $hits.Count (($hits | ForEach-Object { "Zeile $($_.Extent.StartLineNumber)" }) -join ', ')
}
Test-Case 'php.ini-Hinweise: memory_limit gegen Mindestwert, -1 unbegrenzt, max_input_time -1; nur ASCII' {
    Assert-Equal 0 @(Get-PhpServerWarnings -Memory '512M' -MaxInputTime '-1' -MemoryMinMb 512).Count
    Assert-Equal 0 @(Get-PhpServerWarnings -Memory '-1' -MaxInputTime '-1' -MemoryMinMb 512).Count 'unbegrenzt'
    Assert-Equal 0 @(Get-PhpServerWarnings -Memory '1G' -MaxInputTime '-1' -MemoryMinMb 512).Count
    $w = @(Get-PhpServerWarnings -Memory '256M' -MaxInputTime '60' -MemoryMinMb 512)
    Assert-Equal 2 $w.Count ($w -join ' | ')
    Assert ($w[0] -match '512M') $w[0]
    foreach ($t in $w) { Assert ($t -cmatch '^[\x20-\x7E]+$') "nur ASCII: $t" }
    Assert-Equal 0 @(Get-PhpServerWarnings -Memory '128M' -MaxInputTime '' -MemoryMinMb 0).Count 'ohne Mindestwert'
}
Test-Case 'Katalog: werner anfrageMinMb 48 / memoryMinMb 512, sonst 0 / 256; ungueltige Werte gemeldet' {
    $w = $catalog.Services['werner']
    Assert-Equal 48 $w.RequestMinMb; Assert-Equal 512 $w.MemoryMinMb
    Assert-Equal 0 $catalog.Services['projekt'].RequestMinMb; Assert-Equal 256 $catalog.Services['projekt'].MemoryMinMb
    $j = '{ "format": 1, "einstellungen": {}, "dienste": [ { "key": "x", "name": "X", "anfrageMinMb": -5, "memoryMinMb": "viel" } ] }' | ConvertFrom-Json
    $r = ConvertFrom-ProjectJson -Json $j -BaseDir $tmp
    Assert-Equal 2 @($r.Errors | Where-Object { $_ -match 'anfrageMinMb|memoryMinMb' }).Count ($r.Errors -join ' | ')
    Assert-Equal 0 $r.Services['x'].RequestMinMb; Assert-Equal 256 $r.Services['x'].MemoryMinMb
    $p = New-PseudoService -Key 'alt'
    Assert-Equal 0 $p.RequestMinMb; Assert-Equal 256 $p.MemoryMinMb
}

# =============================================================================
Write-Host "`n== Anmeldung ueber das DMS (A5): Rolle, check, services.json"
function New-A5Instance([string]$Ordner, [string]$Svc, [string]$Key, [string]$Mode, [string]$DmsSvc = '', [string]$Err = '') {
    [pscustomobject]@{ Ordner = $Ordner; ProgDir = "C:\AK\$Ordner"; ServiceKey = $Svc; Key = $Key; AuthMode = $Mode; AuthDmsService = $DmsSvc; Error = $Err; Port = 21100; Display = "$Svc - $Key" }
}
$a5Inst = @(
    (New-A5Instance 'werner' 'werner' 'muster' 'provider'),
    (New-A5Instance 'werner-beispiel' 'werner' 'beispiel' 'provider' '' 'nicht lesbar'),
    (New-A5Instance 'renate' 'renate' 'muster' 'dms' 'werner'),
    (New-A5Instance 'olaf' 'olaf' 'muster' 'local')
)
function New-A5Target([string]$SvcKey, [string]$Key, $Instance = $null) {
    $s = if ($catalog.Services.ContainsKey($SvcKey)) { $catalog.Services[$SvcKey] } else { New-PseudoService -Key $SvcKey }
    [pscustomobject]@{ Kind = $(if ($Instance) { 'installed' } else { 'new' }); Service = $s; Key = $Key; Ordner = $(if ($Instance) { $Instance.Ordner } else { "$SvcKey-$Key" }); Instance = $Instance }
}
Test-Case 'Notfallkonto (7.12.7): im Modus dms legt SNAIL immer notfall an - auch beim Wiederholen mit neuer Datenbank' {
    Assert-Equal 'notfall' (Get-AdminLogin -Role 'dms' -Login 'admin') 'dms, Wiederholen (Login aus ConvertTo-InstallTarget = admin)'
    Assert-Equal 'notfall' (Get-AdminLogin -Role 'dms' -Login 'notfall')
    Assert-Equal 'admin' (Get-AdminLogin -Role 'local' -Login 'admin') 'lokal unveraendert'
    Assert-Equal 'chef' (Get-AdminLogin -Role 'provider' -Login 'chef') 'DMS selbst: Eingabe bleibt'
    $t = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-Installation' }, $true).Extent.Text
    $i = $t.IndexOf('Get-AdminLogin')
    Assert ($i -gt 0) 'Test-Installation nutzt Get-AdminLogin'
    $guard = $t.Substring(0, $i).Substring([Math]::Max(0, $i - 700))
    Assert ($guard -notmatch "if \(\`$dp\.Role -eq 'dms' -and \`$isNew") 'nicht mehr nur bei Neuinstallation'
    Assert ($t -match "Datenbank wird neu angelegt - SNAIL legt das lokale Konto") 'Hinweis auf Pruefen beim Wiederholen mit neuer Datenbank'
    $tgt = ConvertTo-InstallTarget -Instance ([pscustomobject]@{ Service = $null; Key = 'w3'; Name = 'W3'; Display = 'x'; Port = 21110; Url = 'http://x/'; UploadsMaxMb = 25; Ordner = 'auftragsprogramm'; Paths = $null; Db = $null })
    Assert-Equal 'admin' $tgt.Admin.Login 'vorhandener Ordner startet mit admin - wird im Modus dms zu notfall'
    # Schritt admin legt nur bei 0 Konten an (vorhandene Konten werden nie umbenannt)
    $inv = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Installation' }, $true).Extent.Text
    Assert ($inv -match "if \(\`$count -gt 0\) \{\s*Write-Log `"\`$count Benutzerkonto") 'kein neues Konto, wenn es Konten gibt'
}
Test-Case 'Get-DmsPlan: DMS = provider; Programm mit DMS im Mandanten = dms; ohne DMS lokal mit Hinweis; Wiederholen behaelt die Rolle' {
    $p = Get-DmsPlan -Target (New-A5Target 'werner' 'neu') -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'provider' $p.Role 'DMS aus dem Katalog'
    $p = Get-DmsPlan -Target (New-A5Target 'hildegard' 'muster') -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'dms' $p.Role; Assert-Equal 'werner' $p.Dms.Ordner
    Assert ($p.Hints[0].Text -match "notfall") $p.Hints[0].Text
    $p = Get-DmsPlan -Target (New-A5Target 'hildegard' 'beispiel') -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'local' $p.Role 'DMS des Mandanten nicht lesbar -> nicht verwendet'
    $p = Get-DmsPlan -Target (New-A5Target 'hildegard' 'anders') -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'local' $p.Role; Assert-Equal 'Info' $p.Hints[0].Level
    Assert ($p.Hints[0].Text -match 'lokal' -and $p.Hints[0].Text -match 'zuerst werner') $p.Hints[0].Text
    $p = Get-DmsPlan -Target (New-A5Target 'hildegard' 'muster') -Instances $a5Inst -TemplateKnowsAuth $false -Catalog $catalog.ServiceList
    Assert-Equal 'local' $p.Role 'Vorlage ohne auth'
    $p = Get-DmsPlan -Target (New-A5Target 'renate' 'muster' $a5Inst[2]) -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'dms' $p.Role 'Wiederholen eines angebundenen Programms'; Assert-Equal 'werner' $p.Dms.Ordner
    $p = Get-DmsPlan -Target (New-A5Target 'olaf' 'muster' $a5Inst[3]) -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'local' $p.Role 'lokales Programm wird nicht umgestellt'; Assert ($p.Hints[0].Text -match 'bewusster Schritt') $p.Hints[0].Text
    $p = Get-DmsPlan -Target (New-A5Target 'renate' 'muster' (New-A5Instance 'renate' 'renate' 'muster' 'dms' 'werner')) -Instances @() -Catalog $catalog.ServiceList
    Assert-Equal 'dms' $p.Role; Assert ($null -eq $p.Dms) 'DMS fehlt'; Assert-Equal 'Warn' $p.Hints[0].Level
    $p = Get-DmsPlan -Target (New-A5Target 'werner' 'muster' (New-A5Instance 'werner' 'werner' 'muster' 'local')) -Instances @() -Catalog $catalog.ServiceList
    Assert-Equal 'Warn' $p.Hints[0].Level 'DMS mit auth.mode local: nur Hinweis, keine Umstellung'
    foreach ($h in @($p.Hints)) { Assert ($h.Text -cmatch '^[\x20-\x7E]+$') "nur ASCII: $($h.Text)" }
    Assert $catalog.Services['werner'].IsDms 'Katalog: werner ist die Anmeldestelle'
    Assert (-not $catalog.Services['projekt'].IsDms)
}
Test-Case 'Get-DmsPlan: kein Rueckfall auf ein anderes DMS, mehrere DMS -> Katalog-DMS mit Warnung, unlesbares DMS -> Warnung' {
    $p = Get-DmsPlan -Target (New-A5Target 'renate' 'muster' (New-A5Instance 'renate' 'renate' 'muster' 'dms' 'altdms')) -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert-Equal 'dms' $p.Role; Assert ($null -eq $p.Dms) 'werner wird nicht ersatzweise genommen'
    Assert (@($p.Hints | Where-Object { $_.Level -eq 'Warn' -and $_.Text -match 'anderes DMS wird nicht verwendet' }).Count -eq 1) (($p.Hints | ForEach-Object { $_.Text }) -join ' | ')
    $two = @((New-A5Instance 'zweit' 'zweit' 'muster' 'provider'), (New-A5Instance 'werner' 'werner' 'muster' 'provider'))
    $p = Get-DmsPlan -Target (New-A5Target 'hildegard' 'muster') -Instances $two -Catalog $catalog.ServiceList
    Assert-Equal 'werner' $p.Dms.Ordner 'Katalog-DMS bevorzugt'
    Assert (@($p.Hints | Where-Object { $_.Text -match 'Mehrere DMS' }).Count -eq 1) 'Warnung bei mehreren'
    $p = Get-DmsPlan -Target (New-A5Target 'renate' 'muster' (New-A5Instance 'renate' 'renate' 'muster' 'dms' '')) -Instances $a5Inst -Catalog $catalog.ServiceList
    Assert ($null -eq $p.Dms) 'dms_service leer: kein Rueckfall'
    Assert (@($p.Hints | Where-Object { $_.Level -eq 'Warn' -and $_.Text -match 'dms_service aber leer' }).Count -eq 1) (($p.Hints | ForEach-Object { $_.Text }) -join ' | ')
    $broken = @((New-A5Instance 'werner-x' '' '' 'local' '' 'php bin\console info: kaputt'))
    $p = Get-DmsPlan -Target (New-A5Target 'hildegard' 'x') -Instances $broken -Catalog $catalog.ServiceList
    Assert-Equal 'local' $p.Role
    Assert (@($p.Hints | Where-Object { $_.Level -eq 'Warn' -and $_.Text -match 'werner-x ist nicht lesbar' }).Count -eq 1) (($p.Hints | ForEach-Object { $_.Text }) -join ' | ')
}
Test-Case 'dms:programmzugriff: Ausgabe zerlegen (gegeben, bestand, unbekannt, BOM, Hinweise ignoriert)' {
    $p = ConvertFrom-DmsAccessOutput -Output ([string][char]0xFEFF + "gegeben: admin`r`nbestand: chefin`nunbekannt: gibtsnicht`n`nirgendwas`n")
    Assert-Equal 'admin' ($p.Given -join ','); Assert-Equal 'chefin' ($p.Existing -join ','); Assert-Equal 'gibtsnicht' ($p.Unknown -join ',')
    Assert-Equal 4 @($p.Lines).Count
    Assert-Equal 0 @((ConvertFrom-DmsAccessOutput -Output '').Given).Count
    $res = New-TestResult
    $res.DmsAccess = [pscustomobject]@{ Ok = $true; Given = @('admin'); Existing = @('chefin'); Unknown = @(); Text = '' }
    Assert (((Get-FinishAccess -Result $res).Lines -join "`n") -match 'Programmzugriff im DMS: 2 Admin\(s\)') 'Fertig'
    $res.DmsAccess = [pscustomobject]@{ Ok = $false; Given = @(); Existing = @(); Unknown = @(); Text = 'x' }
    Assert (((Get-FinishAccess -Result $res).Lines -join "`n") -match 'nicht vollstaendig') 'Fertig bei Fehler'
}
Test-Case 'dms:admins-uebernehmen (7.12.4): Ausgabe zerlegen und bewerten (Codes, nicht Texte), nie fatal' {
    $ae = [string][char]0xE4
    $p = ConvertFrom-DmsAdminsOutput -Output ([string][char]0xFEFF + "[OK] chefin -> admin`r`n[INFO] admin schon admin`n[WARNUNG] max: lokales Konto tr${ae}gt den Namen`n[FEHLER] dms_fehler: kaputt`n`n")
    Assert-Equal 'chefin' ($p.Admin -join ','); Assert-Equal 'admin' ($p.Existing -join ','); Assert-Equal 'max' (($p.Conflict | ForEach-Object { $_.Login }) -join ',')
    Assert-Equal 'dms_fehler' $p.Errors[0].Code; Assert (-not $p.NotDms) 'dms'
    $ok = Get-DmsAdminsResult -ExitCode 0 -Output "[OK] chefin -> admin`n[INFO] admin schon admin`n"
    Assert ($ok.Ok -and $ok.Kind -eq 'ok' -and $ok.Text -match '2 uebernommen \(1 neu admin, 1 bestand\)') $ok.Text
    $nd = Get-DmsAdminsResult -ExitCode 0 -Output ("[INFO] nicht im Modus dms " + [char]0x2014 + " nichts zu tun`n")
    Assert ($nd.Ok -and $nd.Kind -eq 'notdms') $nd.Text
    $c = Get-DmsAdminsResult -ExitCode 1 -Output "[OK] chefin -> admin`n[WARNUNG] max: lokales Konto tr${ae}gt den Namen`n"
    Assert (-not $c.Ok -and $c.Kind -eq 'conflict' -and $c.Text -match 'Konflikt bei max' -and $c.Text -match '1 uebernommen') $c.Text
    $u = Get-DmsAdminsResult -ExitCode 1 -Output "Verf${ae}gbare Befehle:`n  check  ..." -ErrorText "Unbekannter Befehl: dms:admins-uebernehmen`n"
    Assert ($u.Kind -eq 'unknown' -and $u.Text -match 'aelter als v1\.87' -and $u.Text -match 'Programm aktualisieren') $u.Text
    $o = Get-DmsAdminsResult -ExitCode 1 -Output "[FEHLER] dms_zu_alt: Das DMS liefert keine Angabe admin`n"
    Assert ($o.Kind -eq 'tooold' -and $o.Text -match 'werner zuerst aktualisieren, dann bei diesem Programm Einrichtung wiederholen') $o.Text
    $e = Get-DmsAdminsResult -ExitCode 1 -Output "[FEHLER] dms_nicht_erreichbar: Das DMS ist nicht erreichbar: Zeitueberschreitung`n"
    Assert ($e.Kind -eq 'error' -and $e.Text -match 'dms_nicht_erreichbar: Das DMS ist nicht erreichbar' -and $e.Text -match 'von Hand') $e.Text
    $nn = Get-DmsAdminsResult -ExitCode 1 -Output "[FEHLER] niemand_uebernommen: Niemand uebernommen: keine aktiven Admins`n"
    Assert ($nn.Kind -eq 'error' -and $nn.Text -match 'niemand_uebernommen') $nn.Text
    $s2 = Get-DmsAdminsResult -ExitCode 255 -ErrorText "PHP Fatal error: x`nletzte Zeile"
    Assert ($s2.Kind -eq 'error' -and $s2.Text -match 'letzte Zeile') "ohne [FEHLER]: letzte stderr-Zeile: $($s2.Text)"
    $t = Get-DmsAdminsResult -ExitCode 1 -Output ('[FEHLER] dms_fehler: pt1_' + ('A' * 40))
    Assert ($t.Text -notmatch 'pt1_A') 'kein Token in der Meldung'
    foreach ($x in @($ok, $nd, $c, $u, $o)) { Assert ($x.Text -cmatch '^[\x20-\x7E]+$') "nur ASCII: $($x.Text)" }
    # Aufruf mit nachgebildeter Konsole (echtes php)
    $pd = Join-Path $tmp 'admins-prog'; New-Item -ItemType Directory -Path (Join-Path $pd 'bin') -Force | Out-Null
    $plan = [pscustomobject]@{ ProgDir = $pd; PhpExe = $PhpExe }
    [System.IO.File]::WriteAllText((Join-Path $pd 'bin/console'), "<?php`nif ((`$argv[1] ?? '') !== 'dms:admins-uebernehmen') { fwrite(STDERR, 'falsch'); exit(2); }`necho `"[OK] chefin -> admin\n[INFO] admin schon admin\n`"; exit(0);`n")
    $r = Invoke-DmsAdminsAdopt -Plan $plan
    Assert ($r.Ok -and @($r.Admin).Count -eq 1 -and @($r.Existing).Count -eq 1) $r.Text
    [System.IO.File]::WriteAllText((Join-Path $pd 'bin/console'), "<?php`nfwrite(STDERR, `"Unbekannter Befehl: {`$argv[1]}\n\n`"); echo `"Verfuegbare Befehle:\n`"; exit(1);`n")
    $r = Invoke-DmsAdminsAdopt -Plan $plan
    Assert ($r.Kind -eq 'unknown') $r.Text
    $r = Invoke-DmsAdminsAdopt -Plan ([pscustomobject]@{ ProgDir = (Join-Path $tmp 'gibtsnicht'); PhpExe = $PhpExe })
    Assert (-not $r.Ok -and $r.Text -match 'Konsole des Programms nicht gefunden') $r.Text
    # Fertig
    $res = New-TestResult
    $res.DmsAdmins = $ok
    Assert (((Get-FinishAccess -Result $res).Lines -join "`n") -match 'Admins DMS : 2 uebernommen \(1 neu admin, 1 bestand\)') 'Fertig'
    $res.DmsAdmins = $o
    Assert (((Get-FinishAccess -Result $res).Lines -join "`n") -match 'Admins DMS : nicht') 'Fertig bei Hinweis'
    # Skript: nur bei Neuinstallation/Wiederholen, im Schritt dmstoken, nach dms:programmzugriff, nicht fatal
    $inv = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Installation' }, $true).Extent.Text
    $iG = $inv.IndexOf('Grant-DmsProgramAccess'); $iA = $inv.IndexOf('Invoke-DmsAdminsAdopt')
    Assert ($iG -gt 0 -and $iA -gt $iG) 'nach dms:programmzugriff'
    Assert ($inv.Substring([Math]::Max(0, $iA - 200), 200) -match "Mode -ne 'update'") 'nicht beim Aktualisieren'
    Assert ($inv.Substring($iA, 400) -notmatch 'throw') 'kein Abbruch'
}
Test-Case 'Skript: dms:programmzugriff nur nach einem neu ausgestellten Token (nicht beim behaltenen)' {
    $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Grant-DmsProgramAccess' }, $true))
    Assert-Equal 1 $calls.Count 'genau ein Aufruf'
    $p = $calls[0].Parent
    while ($p -and $p -isnot [System.Management.Automation.Language.IfStatementAst]) { $p = $p.Parent }
    Assert ($p -and $p.Clauses[0].Item1.Extent.Text -match 'DmsToken\.Generated') ('Bedingung: ' + $(if ($p) { $p.Clauses[0].Item1.Extent.Text } else { 'keine' }))
}
Test-Case 'api:token-Ausgabe: Token mit BOM/Leerraum, weitere stdout-Zeilen als Warnung (unkenntlich), keine oder mehrere -> kein Token' {
    $tok = 'pt1_' + ('a' * 21) + '-_' + ('B' * 20)
    Assert-Equal 47 $tok.Length
    $r = Select-ProgramTokenLine -Output ([string][char]0xFEFF + $tok + "`r`n")
    Assert-Equal $tok $r.Token 'BOM vor der Zeile'
    $r = Select-ProgramTokenLine -Output ("PHP Deprecated:  something in x.php on line 3`n  $tok  `n")
    Assert-Equal $tok $r.Token 'Deprecation-Zeile davor'
    Assert-Equal 1 @($r.Others).Count; Assert ($r.Others[0] -match 'Deprecated') $r.Others[0]
    $r = Select-ProgramTokenLine -Output ("Hinweis $tok`n")
    Assert-Equal '' $r.Token 'Token nur als ganze Zeile'
    Assert (-not ($r.Others -join ' ').Contains($tok)) 'unkenntlich in den weiteren Zeilen'
    $r = Select-ProgramTokenLine -Output ("$tok`n" + 'pt1_' + ('c' * 43) + "`n")
    Assert-Equal '' $r.Token; Assert-Equal 2 $r.Count 'mehrere -> keines'
    Assert-Equal '' (Select-ProgramTokenLine -Output '').Token
    Assert-Equal 'x pt1_*** y' (Hide-ProgramToken "x $tok y")
}
Test-Case 'Vor dem Erneuern: Adresse des DMS und api:tokens (Kennung) pruefen' {
    Assert (Compare-DmsBase -Base 'http://localhost:21100/' -Expected 'http://localhost:21100/').Same
    Assert (Compare-DmsBase -Base 'http://127.0.0.1:21100' -Expected 'http://localhost:21100/').Same '127.0.0.1 und ohne Schraegstrich'
    $v = Compare-DmsBase -Base 'http://localhost:21099/' -Expected 'http://localhost:21100/'
    Assert (-not $v.Same -and $v.Text -match 'veraltet' -and $v.Text -match 'services.json local_url') $v.Text
    $v2 = Compare-DmsBase -Base 'http://localhost:21099/' -Expected 'http://localhost:21100/' -FromDmsUrl $true
    Assert ($v2.Text -match 'auth.dms_url korrigieren' -and $v2.Text -notmatch 'services.json local_url') $v2.Text
    Assert (-not (Compare-DmsBase -Base '' -Expected 'http://localhost:1/').Same) 'nicht in services.json'
    Assert (-not (Compare-DmsBase -Base 'http://localhost:1/' -Expected '').Same) 'Port unbekannt'
    $tok = 'pt1_AbCdefghijklmnopqrstuvwxyz0123456789ABCDEFG'
    $list = @('[aktiv]     renate               muster               pt1_AbCd' + [char]0x2026 + '    erzeugt 06.11.2026 09:00, zuletzt genutzt nie',
              '[widerrufen] olaf                muster               pt1_Zzzz' + [char]0x2026 + '    erzeugt 01.11.2026 09:00, zuletzt genutzt nie')
    $dk = Get-DmsTokenDecision -List $list -Service 'renate' -InstKey 'muster' -Token $tok
    Assert (-not $dk.Renew) 'DMS fuehrt das Token als aktiv -> nicht erneuern'
    Assert ($dk.Text -match 'falsch abgeschrieben' -and $dk.Text -match 'api:token-revoke') $dk.Text
    # Kennung nur ordinal vergleichen: andere Gross/Kleinschreibung = anderes Token
    Assert (Get-DmsTokenDecision -List $list -Service 'renate' -InstKey 'muster' -Token ('pt1_abcd' + ('q' * 39))).Renew 'Gross/Klein zaehlt'
    Assert (Get-DmsTokenDecision -List $list -Service 'renate' -InstKey 'muster' -Token ('pt1_XyZw' + ('q' * 39))).Renew 'anderes aktiv -> erneuern'
    Assert (Get-DmsTokenDecision -List $list -Service 'olaf' -InstKey 'muster' -Token $tok).Renew 'nur widerrufen -> erneuern'
    Assert (Get-DmsTokenDecision -List @('Keine Programm-Tokens.') -Service 'renate' -InstKey 'muster' -Token $tok).Renew 'keins'
    Assert (Get-DmsTokenDecision -List $null -Service 'renate' -InstKey 'muster' -Token $tok).Renew 'nicht lesbar'
    $sjt = Join-Path $tmp 'a5-base.json'
    [System.IO.File]::WriteAllText($sjt, '{"format":1,"services":[{"key":"werner","name":"werner","installations":[{"key":"muster","name":"M","url":"https://w.example/","local_url":"http://localhost:21100/"},{"key":"x","name":"X","url":"https://x.example/"}]}]}')
    Assert-Equal 'http://localhost:21100/' (Get-ProgramDmsBase -Config $null -ServicesJson $sjt -DmsService 'werner' -InstKey 'muster')
    Assert-Equal 'https://x.example/' (Get-ProgramDmsBase -Config $null -ServicesJson $sjt -DmsService 'werner' -InstKey 'x') 'ohne local_url: url'
    Assert-Equal 'http://localhost:9/' (Get-ProgramDmsBase -Config ([pscustomobject]@{ auth = [pscustomobject]@{ dms_url = 'http://localhost:9/' } }) -ServicesJson $sjt -DmsService 'werner' -InstKey 'muster') 'dms_url zuerst'
    Assert-Equal '' (Get-ProgramDmsBase -Config $null -ServicesJson $sjt -DmsService 'gibts' -InstKey 'muster')
}
Test-Case 'Get-DmsCheckState: echte check-Zeilen (OK, Token abgelehnt, Token fehlt, DMS fehlt in services.json, nicht erreichbar)' {
    $u = [string][char]0x00FC
    $ok = ConvertFrom-CheckOutput @("[OK     ] Anmeldung $($u)ber das DMS (werner): erreichbar, Programm-Token g$($u)ltig")
    Assert (Get-DmsCheckState $ok).Ok 'OK'
    $rej = ConvertFrom-CheckOutput @("[FEHLER ] Anmeldung $($u)ber das DMS (werner)", "          Das DMS lehnt das Programm-Token ab (widerrufen oder falsch eingetragen).")
    $s1 = Get-DmsCheckState $rej; Assert ($s1.TokenProblem -and -not $s1.Ok) 'abgelehnt'
    $miss = ConvertFrom-CheckOutput @("[FEHLER ] Anmeldung $($u)ber das DMS (werner)", "          auth.program_token fehlt oder hat ein ungueltiges Format (pt1_...). Token erzeugen ...")
    Assert (Get-DmsCheckState $miss).TokenProblem 'fehlt'
    $sj = ConvertFrom-CheckOutput @("[FEHLER ] Anmeldung $($u)ber das DMS (werner)", '          Das DMS (Dienst "werner", Installation "muster") steht nicht in der services.json.')
    $s3 = Get-DmsCheckState $sj; Assert ($s3.Status -eq 'FEHLER' -and -not $s3.TokenProblem) 'services.json: kein neues Token'
    $w = Get-DmsCheckState (ConvertFrom-CheckOutput @("[WARNUNG] Anmeldung $($u)ber das DMS (werner)", '          DMS nicht erreichbar'))
    Assert ($w.Found -and -not $w.Ok -and -not $w.TokenProblem) 'Warnung'
    Assert (-not (Get-DmsCheckState (ConvertFrom-CheckOutput @('[OK     ] Datenbank'))).Found) 'ohne Zeile'
}
Test-Case 'services.json: local_url fuer das DMS, nachtragen beim Programm, vorhandener Wert bleibt' {
    $t = Merge-ServicesJson -Tree $null -Service $catalog.Services['werner'] -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://werner.muster.de/'; LocalUrl = 'http://localhost:21100/' })
    Assert-Equal 'http://localhost:21100/' $t['services'][0]['installations'][0]['local_url']
    $t = Merge-ServicesJson -Tree $t -Service $catalog.Services['werner'] -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'Muster GmbH'; Url = 'https://werner.muster.de/' })
    Assert-Equal 'http://localhost:21100/' $t['services'][0]['installations'][0]['local_url'] 'ohne LocalUrl bleibt der Wert'
    $t2 = Merge-ServicesJson -Tree $null -Service $catalog.Services['werner'] -Installation ([pscustomobject]@{ Key = 'muster'; Name = 'M'; Url = 'https://w/' })
    Assert (Set-ServicesLocalUrl -Tree $t2 -ServiceKey 'werner' -InstKey 'muster' -LocalUrl 'http://localhost:21105/') 'nachgetragen'
    Assert (-not (Set-ServicesLocalUrl -Tree $t2 -ServiceKey 'werner' -InstKey 'muster' -LocalUrl 'http://localhost:1/')) 'vorhanden -> bleibt'
    Assert-Equal 'http://localhost:21105/' $t2['services'][0]['installations'][0]['local_url']
    Assert (-not (Set-ServicesLocalUrl -Tree $t2 -ServiceKey 'gibts' -InstKey 'muster' -LocalUrl 'x')) 'unbekannt'
}
Test-Case 'config.php: Rolle provider bzw. dms aus der echten config.example.php; Fertig zeigt das Token nur maskiert' {
    $d = Join-Path $tmp 'a5cfg'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    Copy-Item (Join-Path $Vorlage 'config.example.php') $d
    $pl = New-TestPlan $d (Join-Path $tmp 'a5cfgdaten') (New-InstanceInput -Service $svc -Values (New-TestValues)).Inst
    $pl.DbName = 'x'; $pl.DbUser = 'x_user'
    $pl | Add-Member -NotePropertyName DmsRole -NotePropertyValue 'dms'
    $pl | Add-Member -NotePropertyName Dms -NotePropertyValue ([pscustomobject]@{ ServiceKey = 'werner'; Key = 'muster' })
    $tok = 'pt1_' + ('A' * 43)
    $v = Get-ConfigValues -Plan $pl -DbPassword 'x' -ProgramToken $tok
    Assert-Equal 'dms' $v['auth.mode']; Assert-Equal 'werner' $v['auth.dms_service']; Assert-Equal '' $v['auth.dms_url']; Assert-Equal $tok $v['auth.program_token']
    Assert-Equal 0 (Set-ConfigTemplateValues -Text ([System.IO.File]::ReadAllText((Join-Path $d 'config.example.php'))) -Values $v).Missing.Count 'alle auth-Schluessel in der Vorlage'
    $pl.DmsRole = 'provider'
    $v2 = Get-ConfigValues -Plan $pl -DbPassword 'x'
    Assert-Equal 'provider' $v2['auth.mode']; Assert (-not $v2.Contains('auth.program_token'))
    $pl.DmsRole = 'local'
    Assert (-not (Get-ConfigValues -Plan $pl -DbPassword 'x').Contains('auth.mode')) 'lokal: Vorlage bleibt (local)'
    $res = New-TestResult
    $res.DmsToken = [pscustomobject]@{ Status = 'new'; Value = $tok; Generated = $true }
    $a = Get-FinishAccess -Result $res
    Assert (-not (($a.Lines -join "`n").Contains($tok))) 'Token nicht im Text'
    Assert-Equal $tok (@($a.Secrets | Where-Object { $_.Label -eq 'Programm-Token' })[0].Value)
    $res.DmsToken = [pscustomobject]@{ Status = 'kept'; Value = ''; Generated = $false }
    $a = Get-FinishAccess -Result $res
    Assert (@($a.Secrets | Where-Object { $_.Label -eq 'Programm-Token' }).Count -eq 0) 'behaltenes Token: kein Anzeigen/Kopieren'
    Assert (($a.Lines -join "`n") -match 'Prog.-Token: vorhanden') 'Hinweis'
}
Test-Case 'Skript: Token nie ins Protokoll - api:token nicht ueber Invoke-Console, keine Write-Log-Zeile mit Token-Variable' {
    $calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Invoke-Console' -and $n.Extent.Text -match 'api:token' }, $true))
    Assert-Equal 0 $calls.Count 'api:token nur ueber New-DmsProgramToken'
    $logs = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Write-Log' -and $n.Extent.Text -match '\$tok\b|\.Value\b|program_token =|\$new\b|\$out\[' }, $true))
    Assert-Equal 0 $logs.Count (($logs | ForEach-Object { "Zeile $($_.Extent.StartLineNumber)" }) -join ', ')
}

# =============================================================================
if (-not $PgPassword) {
    Write-Host "`n== PostgreSQL: uebersprungen (ohne -PgPassword)"
} else {
    Write-Host "`n== PostgreSQL ($PgBin, Port $PgPort)"
    $bin = Join-Path $tmp 'pgbin'
    New-Item -ItemType Directory -Path $bin | Out-Null
    foreach ($t in @('psql', 'pg_dump')) { New-Item -ItemType SymbolicLink -Path (Join-Path $bin "$t.exe") -Target (Join-Path $PgBin $t) | Out-Null }
    $pg = [pscustomobject]@{ Bin = $bin; Port = $PgPort; Host = 'localhost'; Superuser = 'postgres' }
    $suffix = [guid]::NewGuid().ToString('N').Substring(0, 6)
    $db = "snailtest_$suffix"; $role = "snailtest_${suffix}_user"

    Test-Case 'Test-PgSuperuser: richtiges und falsches Passwort (pgpass mit : und \)' {
        $t = Test-PgSuperuser -Pg $pg -Password $PgPassword
        Assert $t.Ok $t.Message
        Assert ($t.Major -ge 14) "Major $($t.Major)"
        Assert (-not (Test-PgSuperuser -Pg $pg -Password 'falsch:\x').Ok) 'falsches Passwort muss scheitern'
        Assert (@(Get-ChildItem $script:StagingDir -Filter '*.pgpass').Count -eq 0) 'pgpass-Dateien geloescht'
    }
    Test-Case 'New-ProjectDatabase: anlegen, wiederholen (ALTER ROLE), Anmeldung mit SCRAM-Hash, Eigentuemer' {
        $pw1 = New-RandomPassword
        New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $db -Role $role -DbPassword $pw1
        $s = Get-PgObjectState -Pg $pg -Password $PgPassword -DbName $db -Role $role
        Assert ($s.RoleExists -and $s.DbExists -and $s.DbOwner -eq $role) ($s | ConvertTo-Json -Compress)
        $pw2 = New-RandomPassword
        New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $db -Role $role -DbPassword $pw2
        foreach ($case in @(@{ Pw = $pw2; Ok = $true }, @{ Pw = $pw1; Ok = $false })) {
            $env:PGPASSWORD = $case.Pw
            & (Join-Path $PgBin 'psql') -X -w -h 127.0.0.1 -p $PgPort -U $role -d $db -tAc "CREATE TABLE t (x int); DROP TABLE t;" 2>&1 | Out-Null
            $code = $LASTEXITCODE
            Remove-Item Env:PGPASSWORD
            Assert ($case.Ok -eq ($code -eq 0)) "Anmeldung mit Passwort ($($case.Ok)): Exitcode $code"
        }
        Assert-Equal 'UTF8' (Invoke-Psql -Pg $pg -Password $PgPassword -Sql "SELECT pg_encoding_to_char(encoding) FROM pg_database WHERE datname = '$db';").Output.Trim()
        $threw = $false
        try { New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $db -Role 'postgres_x' -DbPassword 'x' } catch { $threw = $_.Exception.Message -match 'gehört aber' }
        Assert $threw 'fremder Eigentuemer -> Fehler'
        Invoke-Psql -Pg $pg -Password $PgPassword -Sql 'DROP ROLE IF EXISTS postgres_x;' | Out-Null
        Assert-Equal -1 (Get-UserCount -Pg $pg -Password $PgPassword -DbName $db) 'ohne Tabelle users'
    }
    Test-Case 'Datenbank-Locale: neu mit ICU de-DE / C.UTF-8, Probe Umlaute und Sortierung; alte Datenbank (C) -> Hinweis, unveraendert' {
        $loc = Get-DbLocaleState -Pg $pg -Password $PgPassword -DbName $db
        Assert $loc.Ok $loc.Text
        Assert-Equal 'i' $loc.Provider; Assert-Equal 'de-DE' $loc.IcuLocale; Assert-Equal 'C.UTF-8' $loc.Ctype; Assert-Equal 'C' $loc.Collate
        Assert ($loc.TsVector -match "'mull':1" -and $loc.TsVector -match "'strass':2") $loc.TsVector
        Assert $loc.SortOk 'Ae vor B'
        # Datenbank wie vor 7.5 bzw. auf einem Cluster mit C: Hinweis, nichts geaendert
        $old = "snailtest_${suffix}_alt"
        try {
            Invoke-Psql -Pg $pg -Password $PgPassword -Sql "CREATE DATABASE ""$old"" ENCODING 'UTF8' TEMPLATE template0 LOCALE 'C';" | Out-Null
            $l2 = Get-DbLocaleState -Pg $pg -Password $PgPassword -DbName $old
            Assert (-not $l2.Ok) 'alte Locale erkannt'
            Assert ($l2.Text -match 'aendert SNAIL nicht' -and $l2.Text -match 'Sicherung und Wiederherstellung') $l2.Text
            Assert (@($l2.Problems | Where-Object { $_ -match 'LC_CTYPE' }).Count -eq 1) ($l2.Problems -join ' | ')
            Assert-Equal 'C' (Get-DbLocaleState -Pg $pg -Password $PgPassword -DbName $old).Ctype 'Pruefung aendert nichts'
        } finally {
            Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP DATABASE IF EXISTS ""$old"";" -NoThrow | Out-Null
        }
    }
    Test-Case 'New-ProjectDatabase: unbekannte LC_CTYPE (Windows-Name unter Linux) -> naechster Kandidat' {
        $db3 = "snailtest_${suffix}_kand"; $role3 = "snailtest_${suffix}_kand_user"
        try {
            New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $db3 -Role $role3 -DbPassword (New-RandomPassword) -CtypeCandidates @('German_Germany.1252', 'C.UTF-8')
            $l3 = Get-DbLocaleState -Pg $pg -Password $PgPassword -DbName $db3
            Assert-Equal 'C.UTF-8' $l3.Ctype; Assert $l3.Ok $l3.Text
            $threw = $false
            try { New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName ($db3 + 'x') -Role $role3 -DbPassword 'x' -CtypeCandidates @('Gibts_Nicht.1252') } catch { $threw = $_.Exception.Message -match 'CREATE DATABASE fehlgeschlagen' }
            Assert $threw 'keine gueltige Locale -> Fehler'
        } finally {
            Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP DATABASE IF EXISTS ""$db3"";" -NoThrow | Out-Null
            Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP ROLE IF EXISTS ""$role3"";" -NoThrow | Out-Null
        }
    }
    Test-Case 'Rest-Datenbank: Pruefung verlangt Haekchen, Sperre ohne, Uebernahme mit (Daten bleiben), Fortsetzen ohne' {
        $rdb = "snailtest_${suffix}_rest"; $rrole = "snailtest_${suffix}_rest_user"
        try {
            Assert-DbNotExisting -Pg $pg -Password $PgPassword -DbName $rdb -Role $rrole   # nichts da: kein Fehler
            # Rest einer von Hand entfernten Installation, mit Daten
            $alt = New-RandomPassword
            New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $rdb -Role $rrole -DbPassword $alt
            Invoke-Psql -Pg $pg -Password $PgPassword -Database $rdb -Sql "CREATE TABLE alt (x int); INSERT INTO alt VALUES (42); ALTER TABLE alt OWNER TO ""$rrole"";" | Out-Null
            $s = Get-PgObjectState -Pg $pg -Password $PgPassword -DbName $rdb -Role $rrole
            $c = Get-DbCollision -State $s -DbName $rdb -Role $rrole -Instances @()
            Assert ($c.Level -eq 'Warn' -and $c.Adopt) 'ohne Haekchen keine Installation'
            # ohne Haekchen: der Schritt Datenbank bricht ab, bevor etwas geaendert wird
            $threw = $false
            try { Assert-DbNotExisting -Pg $pg -Password $PgPassword -DbName $rdb -Role $rrole } catch { $threw = $_.Exception.Message -match "Datenbank '$rdb' und Rolle '$rrole' gibt es schon" }
            Assert $threw 'Sperre ohne Haekchen'
            # mit Haekchen: ALTER ROLE, Datenbank bleibt mit ihren Daten
            $neu = New-RandomPassword
            New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $rdb -Role $rrole -DbPassword $neu
            $env:PGPASSWORD = $neu
            $wert = & (Join-Path $PgBin 'psql') -X -w -h 127.0.0.1 -p $PgPort -U $rrole -d $rdb -tAc 'SELECT x FROM alt;' 2>&1
            $code = $LASTEXITCODE
            Remove-Item Env:PGPASSWORD
            Assert ($code -eq 0 -and "$wert".Trim() -eq '42') "alte Daten mit neuem Passwort lesbar: $code $wert"
            # Fortsetzen nach Abbruch desselben Ordners: Zugangsdatei nach dem Programmordner geschrieben
            $prog = Join-Path $tmp 'rest/AK/rest'
            New-Item -ItemType Directory -Path $prog -Force | Out-Null
            $cf = Join-Path $tmp 'rest/rest.txt'
            [System.IO.File]::WriteAllText($cf, "db_name=$rdb`r`ndb_benutzer=$rrole`r`n")
            $res = Test-ResumeRun -CredFile $cf -ProgDir $prog -DbName $rdb -Role $rrole
            $c = Get-DbCollision -State $s -DbName $rdb -Role $rrole -Instances @() -Resume $res
            Assert ($c.Level -eq 'Ok' -and $c.Resume -and -not $c.Adopt) ($c | ConvertTo-Json -Compress)
        } finally {
            Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP DATABASE IF EXISTS ""$rdb"";" -NoThrow | Out-Null
            Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP ROLE IF EXISTS ""$rrole"";" -NoThrow | Out-Null
        }
    }

    Write-Host "`n== Durchlauf mit der Vorlage (ZIP -> config.php -> migrate -> user:create -> services.json -> check)"
    $root = Join-Path $tmp 'AK2'
    $prog = Join-Path $root 'projekt'
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    Copy-Item -Path $st.Root -Destination $prog -Recurse
    $in = (New-InstanceInput -Service $svc -Values (New-TestValues @{ AdminEmail = 'admin@muster.de'; AdminName = 'Jörg Müller' })).Inst
    $plan = New-TestPlan $prog (Join-Path $tmp 'daten2/projekt') $in
    $plan.DbName = $db; $plan.DbUser = $role; $plan.Pg = $pg
    $dbPw = New-RandomPassword
    Test-Case 'Rolle/Datenbank, Datenordner, config.php' {
        New-ProjectDatabase -Pg $pg -Password $PgPassword -DbName $db -Role $role -DbPassword $dbPw
        New-DataFolders -Plan $plan
        foreach ($p in @($plan.DataDir, $plan.Paths.Temp)) { Assert (Test-Path $p) $p }
        $script:DurchlaufKey = New-AppKey
        Write-ProjectConfig -Plan $plan -DbPassword $dbPw -AppKey $script:DurchlaufKey | Out-Null
        Assert-Equal $script:DurchlaufKey (Read-InstalledConfig -ProgDir $prog -PhpExe $PhpExe).app.key 'app.key'
    }
    Test-Case 'migrate (zweimal), user:create (zweimal, Umlaute im Namen), Benutzerzahl' {
        $m = Invoke-ConsoleMigrate -Plan $plan
        Assert ($m.Count -ge 3) "Migrationen: $($m.Count)"
        Assert (Invoke-ConsoleMigrate -Plan $plan).UpToDate 'zweiter Lauf: aktuell'
        Assert-Equal 0 (Get-UserCount -Pg $pg -Password $PgPassword -DbName $db)
        $u = Invoke-ConsoleUserCreate -Plan $plan -Email 'admin@muster.de'
        Assert ($u.Passwort.Length -ge 12) 'Initialpasswort'
        Assert (Invoke-ConsoleUserCreate -Plan $plan).Existed 'zweiter Lauf: vorhanden'
        Assert-Equal 1 (Get-UserCount -Pg $pg -Password $PgPassword -DbName $db)
        Assert-Equal 'Jörg Müller' (Invoke-Psql -Pg $pg -Password $PgPassword -Database $db -Sql 'SELECT display_name FROM users;').Output.Trim() 'Umlaute (unter Linux; Windows: Test 3.9)'
        $script:InitPw = $u.Passwort
    }
    Test-Case 'Zugangsdaten-Datei: Werte, Zusammenfuehren' {
        $f = Save-InstallCredentials -Plan $plan -Values @{ db_name = $db; db_passwort = $dbPw }
        Save-InstallCredentials -Plan $plan -Values @{ admin_login = 'admin'; admin_initialpasswort = $script:InitPw } | Out-Null
        $h = Read-KeyValueFile $f
        Assert-Equal $dbPw $h['db_passwort']; Assert-Equal $script:InitPw $h['admin_initialpasswort']; Assert-Equal 'muster' $h['installation']
    }
    Test-Case 'services.json schreiben, url angleichen, Vorlage liest sie' {
        [System.IO.File]::WriteAllText($plan.ServicesJson, '{"format":1,"services":[{"key":"projekt","name":"Projektvorlage","installations":[{"key":"muster","name":"Muster GmbH","url":"http://falsch/"}]}]}')
        $r = Update-ServicesJson -Plan $plan
        Assert $r.Ok $r.Text
        Assert (@($r.Hints -match 'angeglichen').Count -eq 1) 'Hinweis url'
        $p = Test-WithVorlage $plan.ServicesJson
        Assert ($null -eq $p.error) "Vorlage: $($p.error)"
        Assert-Equal 'http://localhost:21100/' $p.services[0].installations[0].url
    }
    Test-Case 'dms_braucht (F2) gegen die echte Konsole: info -> services.json, Vorlage liest es' {
        $info = Get-ProgramInfo -Plan $plan
        Assert ($null -ne $info) 'info lesbar'
        if (-not $info.PSObject.Properties['dms_braucht']) {
            Assert-Equal 'remove' (ConvertTo-DmsNeeds -Info $info).Action 'aelterer Stand: Feld entfernen'
            Write-Host '         (Vorlage ohne dms_braucht in info)'
            return
        }
        $f = Join-Path (Join-Path $plan.ProgDir 'config/projekt') 'dms_braucht.json'
        New-Item -ItemType Directory -Path (Split-Path -Parent $f) -Force | Out-Null
        try {
            [System.IO.File]::WriteAllText($f, '{"format":1,"braucht":[{"faehigkeit":"kontakte_lesen","grund":"Der Mahnlauf liest nachts die Anschriften."}]}')
            $r = Update-ServicesJson -Plan $plan
            Assert $r.Ok $r.Text
            $p = Test-WithVorlage $plan.ServicesJson
            Assert-Equal 'kontakte_lesen' $p.services[0].installations[0].dms_braucht[0].faehigkeit 'aus info'
            Remove-Item -LiteralPath $f
            $r = Update-ServicesJson -Plan $plan
            $p = Test-WithVorlage $plan.ServicesJson
            Assert ($r.Ok -and $null -ne $p.services[0].installations[0].dms_braucht -and @($p.services[0].installations[0].dms_braucht).Count -eq 0) 'ohne Datei: []'
        } finally { Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue }
    }
    Test-Case 'Einrichtungsschritte gegen die echte Konsole (Vorlage ab v2.75): einmal ausfuehren, Fehler wiederholen, nie fatal' {
        if (-not (Test-ProgramSetupSupport -Plan $plan)) {
            $r = Invoke-ProgramSetup -Plan $plan
            Assert (-not $r.Ran -and $r.Ok) 'Vorlage ohne einrichtung: nichts aufgerufen'
            return
        }
        $r = Invoke-ProgramSetup -Plan $plan
        Assert ($r.Ran -and $r.Ok -and $r.Summary -eq 'keine Schritte') "Vorlage ohne Projektschritte: $($r.Text)"
        # Projektschritte wie in ASK Besucher (config/projekt/einrichtungsschritte.php)
        $flag = Join-Path $tmp 'setup-fehler.flag'
        [System.IO.File]::WriteAllText($flag, 'x')
        $pdir = Join-Path $prog 'config/projekt'
        New-Item -ItemType Directory -Path $pdir -Force | Out-Null
        $stepsFile = Join-Path $pdir 'einrichtungsschritte.php'
        $flagPhp = $flag.Replace('\', '\\').Replace("'", "\'")
        [System.IO.File]::WriteAllText($stepsFile, @"
<?php
return [
    'snailtest.konto' => ['beschreibung' => 'Testkonto anlegen', 'reihenfolge' => 10,
        'handler' => function (`$c, `$out): bool { `$out->ok('Testkonto angelegt'); return true; }],
    'snailtest.wackelig' => ['beschreibung' => 'Schritt, der erst beim zweiten Mal klappt', 'reihenfolge' => 20,
        'handler' => function (`$c, `$out): bool { if (is_file('$flagPhp')) { `$out->fehler('Testfehler'); return false; } `$out->ok('jetzt geklappt'); return true; }],
];
"@)
        try {
            $r1 = Invoke-ProgramSetup -Plan $plan
            Assert ($r1.Ran -and -not $r1.Ok -and $r1.ExitCode -eq 1) "erster Lauf: Exit 1 erwartet: $($r1.Text)"
            Assert ($r1.Text -match 'naechsten Lauf erneut' -and $r1.Summary -match '1 Schritt\(e\) fehlgeschlagen') $r1.Text
            Remove-Item -LiteralPath $flag -Force
            $r2 = Invoke-ProgramSetup -Plan $plan
            Assert ($r2.Ok -and $r2.Summary -eq '1 erledigt, 1 schon erledigt') "zweiter Lauf: $($r2.Text)"
            $r3 = Invoke-ProgramSetup -Plan $plan
            Assert ($r3.Ok -and $r3.Summary -eq '0 erledigt, 2 schon erledigt') "dritter Lauf: $($r3.Text)"
            $n = (Invoke-Psql -Pg $pg -Password $PgPassword -Database $db -Sql "SELECT count(*) FROM setup_steps WHERE key LIKE 'snailtest.%' AND done_at IS NOT NULL;" -NoThrow).Output.Trim()
            if ($n -match '^\d+$') { Assert-Equal '2' $n 'in setup_steps vermerkt' }
        } finally {
            Remove-Item -LiteralPath $stepsFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
        }
    }
    Test-Case 'php bin/console check: Exit 0, services.json ohne Warnung; Erkennung am Server' {
        $c = Invoke-ConsoleCheck -Plan $plan
        $fehler = @($c.Items | Where-Object Status -eq 'FEHLER' | ForEach-Object { "$($_.Label): $($_.Hint)" })
        Assert $c.Ok ("Exit $($c.ExitCode): " + ($fehler -join ' | '))
        $sj = @($c.Items | Where-Object { $_.Label -match 'services\.json|App-Switcher|Dienste' -and $_.Status -ne 'OK' })
        Assert-Equal 0 $sj.Count (($sj | ForEach-Object { "$($_.Label): $($_.Hint)" }) -join ' | ')
        $ak = @($c.Items | Where-Object { $_.Label -match 'app\.key' })
        Assert-Equal 1 $ak.Count 'Zeile app.key in check'
        Assert-Equal 'OK' $ak[0].Status "app.key: $($ak[0].Hint)"
        $cfgw = @($c.Items | Where-Object { $_.Status -ne 'OK' -and $_.Hint -match 'fehlen|CONFIG_VERSION' })
        Assert-Equal 0 $cfgw.Count (($cfgw | ForEach-Object { "$($_.Label): $($_.Hint)" }) -join ' | ')
        $x = @(Get-InstalledInstances -ProgRoot $root -PhpExe $PhpExe -Catalog $catalog.Services -Sites @([pscustomobject]@{ Name = 'projekt'; Bindings = 'http/*:21100:' }) -ServicesJson $plan.ServicesJson)
        Assert-Equal 1 $x.Count
        Assert-Equal $db $x[0].Db.Name 'db aus php bin\console info'
        Assert-Equal $role $x[0].Db.User
        Assert-Equal 'Muster GmbH' $x[0].Name
    }
    Test-Case 'Sicherung nach <Datenordner>\Sicherung (pg_dump + config.php), Anzeige' {
        $b = Backup-Installation -Plan $plan -Password $PgPassword
        Assert ($b.Dir.StartsWith((Join-Path $plan.DataDir 'Sicherung'))) $b.Dir
        Assert ((Get-Item (Join-Path $b.Dir "$db.dump")).Length -gt 1000) 'Dump nicht leer'
        Assert (Test-Path (Join-Path $b.Dir 'config.php')) 'config.php'
        $i = Get-BackupInfo -Root (Get-BackupRoot -Plan $plan)
        Assert-Equal 1 $i.Count; Assert ($i.Bytes -gt 1000)
        $plan2 = [pscustomobject]@{ DataDir = $null; Paths = $plan.Paths }
        Assert-Equal (Get-BackupRoot -Plan $plan) (Get-BackupRoot -Plan $plan2) 'ohne Datenordner: neben Data'
    }
    Write-Host "`n== Anmeldung ueber das DMS (A5): DMS mit php -S, Programm, Token"
    $dmsProg = Join-Path $root 'werner'
    $appProg = Join-Path $root 'renate'
    Copy-Item -Path $st.Root -Destination $dmsProg -Recurse
    Copy-Item -Path $st.Root -Destination $appProg -Recurse
    $dmsPort = Get-Random -Minimum 28100 -Maximum 28900
    $sjA5 = Join-Path $root 'services-a5.json'
    $dmsInst = (New-InstanceInput -Service $svc -Values (New-TestValues @{ Port = [string]$dmsPort })).Inst
    $dmsPlan = New-TestPlan $dmsProg (Join-Path $tmp 'daten-a5/werner') $dmsInst
    $dmsPlan.DbName = $db; $dmsPlan.DbUser = $role; $dmsPlan.Pg = $pg; $dmsPlan.ServicesJson = $sjA5
    $dmsPlan | Add-Member -NotePropertyName DmsRole -NotePropertyValue 'provider'
    $dmsPlan | Add-Member -NotePropertyName Dms -NotePropertyValue $null
    $renate = $catalog.Services['renate']
    $appInst = (New-InstanceInput -Service $renate -Values (New-TestValues @{ Port = '28999' })).Inst
    $appPlan = New-TestPlan $appProg (Join-Path $tmp 'daten-a5/renate') $appInst
    $appPlan.DbName = $db; $appPlan.DbUser = $role; $appPlan.Pg = $pg; $appPlan.ServicesJson = $sjA5; $appPlan.Mode = 'repeat'; $appPlan.Kind = 'installed'
    $dmsRef = [pscustomobject]@{ ServiceKey = 'projekt'; Key = $dmsInst.Key; Ordner = 'werner'; ProgDir = $dmsProg; Port = $dmsPort; Display = 'DMS - Test' }
    $appPlan | Add-Member -NotePropertyName DmsRole -NotePropertyValue 'dms'
    $appPlan | Add-Member -NotePropertyName Dms -NotePropertyValue $dmsRef
    $server = $null
    $script:LogLines.Clear()
    try {
        Test-Case 'DMS: config.php mit auth.mode provider, migrate richtet die Anmeldestelle ein, services.json mit local_url' {
            New-DataFolders -Plan $dmsPlan
            Write-ProjectConfig -Plan $dmsPlan -DbPassword $dbPw -AppKey (New-AppKey) | Out-Null
            Assert-Equal 'provider' (Read-InstalledConfig -ProgDir $dmsProg -PhpExe $PhpExe).auth.mode
            $m = Invoke-ConsoleMigrate -Plan $dmsPlan
            Assert ($m.Provider -match 'Anmeldestelle eingerichtet') "Zeile Anmeldestelle: '$($m.Provider)'"
            Assert (@($script:LogLines | Where-Object { $_ -match '^Anmeldestelle: ' }).Count -eq 1) 'im Protokoll'
            $r = Update-ServicesJson -Plan $dmsPlan
            Assert $r.Ok $r.Text
            $j = Get-Content $sjA5 -Raw | ConvertFrom-Json
            Assert-Equal "http://localhost:$dmsPort/" $j.services[0].installations[0].local_url 'local_url des DMS'
            $p = Test-WithVorlage $sjA5
            Assert ($null -eq $p.error) "Vorlage liest services.json: $($p.error)"
        }
        $server = Start-Process -FilePath $PhpExe -ArgumentList @('-S', "localhost:$dmsPort", '-t', (Join-Path $dmsProg 'public'), (Join-Path $dmsProg 'public/index.php')) -PassThru -RedirectStandardOutput (Join-Path $tmp 'phps.out') -RedirectStandardError (Join-Path $tmp 'phps.err')
        Start-Sleep -Seconds 2
        Test-Case 'Programm: Token per api:token im DMS (nie im Protokoll), config.php mit auth.mode dms, check: erreichbar, Token gueltig' {
            $tok = New-DmsProgramToken -Dms $dmsRef -PhpExe $PhpExe -Service 'renate' -Installation $appInst.Key -Name 'Renate'
            Assert ($tok -cmatch $script:ProgramTokenPattern) 'Format pt1_ + 43'
            Assert-Equal 47 $tok.Length
            New-DataFolders -Plan $appPlan
            Write-ProjectConfig -Plan $appPlan -DbPassword $dbPw -AppKey (New-AppKey) -ProgramToken $tok | Out-Null
            $c = Read-InstalledConfig -ProgDir $appProg -PhpExe $PhpExe
            Assert-Equal 'dms' $c.auth.mode; Assert-Equal 'projekt' $c.auth.dms_service; Assert-Equal '' $c.auth.dms_url; Assert-Equal $tok $c.auth.program_token
            Assert-Equal 'renate' $c.app.service
            $r = Update-ServicesJson -Plan $appPlan
            Assert $r.Ok $r.Text
            $chk = Invoke-ConsoleCheck -Plan $appPlan
            $stt = Get-DmsCheckState -Items $chk.Items
            Assert $stt.Ok ("check: " + $stt.Text)
            $script:A5Token = $tok
            Assert (-not (($script:LogLines -join "`n").Contains($tok))) 'Token nicht im Protokoll'
            $cf = Save-InstallCredentials -Plan $appPlan -Values @{ program_token = $tok }
            Assert-Equal $tok (Read-KeyValueFile $cf)['program_token'] 'Zugangsdatei'
        }
        Test-Case 'dms:programmzugriff (echt): Admin des DMS bekommt Zugriff, zweiter Lauf bestand, fremde Installation -> Warnung' {
            $g = Grant-DmsProgramAccess -Dms $dmsRef -PhpExe $PhpExe -Service 'renate' -Installation $appInst.Key
            Assert $g.Ok $g.Text
            Assert (@($g.Given).Count -ge 1) ('gegeben: ' + ($g.Given -join ',') + ' | ' + $g.Text)
            Assert ($g.Text -match 'Programmzugriff im DMS: \d+ Admin') $g.Text
            $g2 = Grant-DmsProgramAccess -Dms $dmsRef -PhpExe $PhpExe -Service 'renate' -Installation $appInst.Key
            Assert ($g2.Ok -and @($g2.Given).Count -eq 0 -and @($g2.Existing).Count -eq @($g.Given).Count) ('idempotent: ' + $g2.Text)
            $g3 = Grant-DmsProgramAccess -Dms $dmsRef -PhpExe $PhpExe -Service 'renate' -Installation 'fremd'
            Assert (-not $g3.Ok -and $g3.Text -match 'nicht vollstaendig') $g3.Text
            $g4 = Grant-DmsProgramAccess -Dms $dmsRef -PhpExe $PhpExe -Service 'gibtsnicht' -Installation $appInst.Key
            Assert (-not $g4.Ok) 'unbekanntes Programm'
        }
        Test-Case 'Wiederholen: gueltiges Token bleibt (kein api:token), abgelehntes wird ersetzt (Sicherung, check wieder ok)' {
            $before = [System.IO.File]::ReadAllBytes((Join-Path $appProg 'config.php'))
            $t = Update-DmsProgramToken -Plan $appPlan
            Assert-Equal 'kept' $t.Status $t.Text
            Assert (-not $t.Generated) 'nichts erzeugt'
            Assert-Equal ([Convert]::ToBase64String($before)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $appProg 'config.php')))) 'config.php unveraendert'
            # Token im DMS widerrufen -> check lehnt ab -> neues Token
            $rv = Invoke-ExeCapture -FilePath $PhpExe -ArgumentList (ConvertTo-CmdArgs @((Join-Path $dmsProg 'bin/console'), 'api:token-revoke', 'renate', $appInst.Key)) -WorkingDirectory $dmsProg -Utf8Output
            Assert-Equal 0 $rv.ExitCode ($rv.Lines -join ' ')
            $t2 = Update-DmsProgramToken -Plan $appPlan
            Assert-Equal 'new' $t2.Status $t2.Text
            Assert ($t2.Value -cne $script:A5Token -and $t2.Value -cmatch $script:ProgramTokenPattern) 'neues Token'
            Assert-Equal $t2.Value (Read-InstalledConfig -ProgDir $appProg -PhpExe $PhpExe).auth.program_token 'eingetragen'
            Assert (Test-Path $t2.Backup) 'Sicherung'
            Assert (Get-DmsCheckState -Items (Invoke-ConsoleCheck -Plan $appPlan).Items).Ok 'check wieder ok'
            $log = $script:LogLines -join "`n"
            Assert (-not $log.Contains($t2.Value) -and -not $log.Contains($script:A5Token)) 'kein Token im Protokoll'
            Assert ($t2.Text -notmatch 'pt1_') 'kein Token in der Meldung'
            Assert ($t2.Text -match 'kein aktives Token') "Grund aus api:tokens: $($t2.Text)"
        }
        Test-Case 'Wiederholen: check lehnt ab, das DMS fuehrt das Token aber als aktiv (gleiche Kennung) -> kein neues Token, Warnung' {
            $cfgFile = Join-Path $appProg 'config.php'
            $good = (Read-InstalledConfig -ProgDir $appProg -PhpExe $PhpExe).auth.program_token
            $fake = $good.Substring(0, 8) + ('Z' * 39)
            [System.IO.File]::WriteAllText($cfgFile, ([System.IO.File]::ReadAllText($cfgFile)).Replace($good, $fake))
            $before = [System.IO.File]::ReadAllBytes($cfgFile)
            $t3 = Update-DmsProgramToken -Plan $appPlan
            Assert-Equal 'kept' $t3.Status $t3.Text
            Assert ($t3.Warn -and $t3.Text -match 'als aktiv') $t3.Text
            Assert-Equal ([Convert]::ToBase64String($before)) ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($cfgFile))) 'config.php unveraendert'
            [System.IO.File]::WriteAllText($cfgFile, ([System.IO.File]::ReadAllText($cfgFile)).Replace($fake, $good))
            Assert (Get-DmsCheckState -Items (Invoke-ConsoleCheck -Plan $appPlan).Items).Ok 'gueltiges Token weiter gueltig'
        }
    } finally {
        if ($server) { try { Stop-Process -Id $server.Id -Force } catch { } }
    }
    try {
        Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP DATABASE IF EXISTS ""$db"";" | Out-Null
        Invoke-Psql -Pg $pg -Password $PgPassword -Sql "DROP ROLE IF EXISTS ""$role"";" | Out-Null
    } catch { Write-Host "  Aufraeumen: $($_.Exception.Message)" }
}

Remove-Staging
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ("`n{0} bestanden, {1} fehlgeschlagen" -f $script:ok, $script:fail)
if ($script:fail -gt 0) { exit 1 }
exit 0
