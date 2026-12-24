param(
    [string]$ConfigFile = ''
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:launcherSelf = $MyInvocation.MyCommand.Path
if (-not $ConfigFile) { $ConfigFile = Join-Path $scriptDir 'server-config.ini' }

$launcherVersion = '2.4'
$gameBuildLabel  = 'Build 42.23.0'

function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }

# ---------- config ----------
if (-not (Test-Path $ConfigFile)) {
    Say "Config file not found: $ConfigFile" 'Red'
    exit 1
}

# Личные настройки пользователя хранятся вне папки лаунчера (%APPDATA%\PZServerLauncher),
# чтобы обновление лаунчера со своим server-config.ini их не затирало.
$userConfigDir  = Join-Path $env:APPDATA 'PZServerLauncher'
$userConfigFile = Join-Path $userConfigDir 'server-config.user.ini'
$shippedFile    = Join-Path $userConfigDir 'server-config.shipped.ini'
$appliedFile    = Join-Path $userConfigDir 'server-config.applied.ini'
$stateFile      = Join-Path $userConfigDir 'state.ini'

function Read-IniLines([string[]]$lines) {
    $map = @{}
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#') -or $t.StartsWith(';')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        $map[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
    }
    return $map
}

function Read-IniMap([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return @{} }
    return Read-IniLines @(Get-Content -LiteralPath $path -Encoding UTF8)
}

function Save-ConfigMap([string]$path, $map) {
    try {
        if (-not (Test-Path -LiteralPath $userConfigDir)) {
            New-Item -ItemType Directory -Force -Path $userConfigDir | Out-Null
        }
        $out = New-Object System.Collections.Generic.List[string]
        foreach ($k in ($map.Keys | Sort-Object)) {
            $out.Add(('{0}={1}' -f $k, $map[$k]))
        }
        [System.IO.File]::WriteAllLines($path, $out.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

function Set-UserConfigValue([string]$key, [string]$value) {
    $uc = Read-IniMap $userConfigFile
    $uc[$key] = $value
    Save-ConfigMap $userConfigFile $uc
}

function Write-ConfigFileValues([string]$path, [string[]]$lines, $map) {
    try {
        $out = New-Object System.Collections.Generic.List[string]
        foreach ($l in $lines) { $out.Add($l) }
        $seen = @{}
        for ($i = 0; $i -lt $out.Count; $i++) {
            $t = $out[$i].Trim()
            if ($t -eq '' -or $t.StartsWith('#') -or $t.StartsWith(';')) { continue }
            $p = $t.IndexOf('=')
            if ($p -lt 1) { continue }
            $k = $t.Substring(0, $p).Trim()
            if ($map.ContainsKey($k) -and -not $seen.ContainsKey($k)) {
                $out[$i] = ('{0}={1}' -f $k, $map[$k])
                $seen[$k] = $true
            }
        }
        foreach ($k in ($map.Keys | Sort-Object)) {
            if (-not $seen.ContainsKey($k)) { $out.Add(('{0}={1}' -f $k, $map[$k])) }
        }
        [System.IO.File]::WriteAllLines($path, $out.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

$configLines = @(Get-Content -LiteralPath $ConfigFile -Encoding UTF8)
$fileCfg  = Read-IniLines $configLines
$fileRev  = 0
foreach ($cl in $configLines) {
    if ($cl -match '^\s*#\s*config-rev\s*=\s*(\d+)') { $fileRev = [int]$matches[1]; break }
}
$stateCfg  = Read-IniMap $stateFile
$prevRev   = 0
if ($stateCfg.ContainsKey('rev')) { [void][int]::TryParse([string]$stateCfg['rev'], [ref]$prevRev) }
$shippedCfg = Read-IniMap $shippedFile
$appliedCfg = Read-IniMap $appliedFile
$userCfg    = Read-IniMap $userConfigFile
$userEdited = $false

$isNewPatchConfig = ($prevRev -ne $fileRev) -or (-not (Test-Path -LiteralPath $shippedFile))
if ($isNewPatchConfig) {
    # Пришло обновление: server-config.ini — это новые стандарты.
    $shippedCfg = @{}
    foreach ($k in $fileCfg.Keys) { $shippedCfg[$k] = $fileCfg[$k] }
    Save-ConfigMap $shippedFile $shippedCfg
} else {
    # Та же версия: всё, что в файле отличается от прошлого запуска — правки пользователя.
    foreach ($k in $fileCfg.Keys) {
        $v = [string]$fileCfg[$k]
        $prev = if ($appliedCfg.ContainsKey($k)) { [string]$appliedCfg[$k] } else { $null }
        if ($null -ne $prev -and $prev -ne $v) {
            $def = if ($shippedCfg.ContainsKey($k)) { [string]$shippedCfg[$k] } else { $null }
            if ($null -ne $def -and $v -eq $def) {
                if ($userCfg.ContainsKey($k)) { $userCfg.Remove($k); $userEdited = $true }
            } else {
                if (-not $userCfg.ContainsKey($k) -or [string]$userCfg[$k] -ne $v) {
                    $userCfg[$k] = $v
                    $userEdited = $true
                }
            }
        }
    }
}
if ($userEdited) { Save-ConfigMap $userConfigFile $userCfg }

# Итоговый конфиг: стандарты из комплекта + личные правки (личные важнее).
$cfg = @{}
foreach ($k in $shippedCfg.Keys) { $cfg[$k] = $shippedCfg[$k] }
foreach ($k in $userCfg.Keys) { $cfg[$k] = $userCfg[$k] }
function Cfg($name, $default) { if ($cfg.ContainsKey($name) -and $cfg[$name] -ne '') { return $cfg[$name] } else { return $default } }

# Пишем итог обратно в server-config.ini, чтобы файл всегда показывал реальные значения.
Write-ConfigFileValues $ConfigFile $configLines $cfg
Save-ConfigMap $appliedFile $cfg
Save-ConfigMap $stateFile @{ rev = [string]$fileRev }

$serverName    = Cfg 'serverName' 'servertest'
$adminPassword = Cfg 'adminPassword' 'changeme'
$adminUser     = Cfg 'adminUser' 'admin'
$maxPlayers    = Cfg 'maxPlayers' '4'
$port          = Cfg 'port' '16261'
$isPublic      = Cfg 'public' 'false'
$isOpen        = Cfg 'open' 'true'
$serverPassword = Cfg 'password' ''
$publicName    = Cfg 'publicName' $serverName
$publicDesc    = Cfg 'publicDescription' ''
$memoryMb      = [int](Cfg 'memory' '3072')
$useSteam      = Cfg 'steam' '1'
$extraMods     = Cfg 'extraMods' ''
$skipList      = Cfg 'clientOnly' 'ZombieBuddy,Viewpoint,PZVoxelStudioViewpoint,Tempo_PerfKit,ETO_P,ETO_B,Lugli_Optimizations,MrZolotoCheatMenu,MPOptimizer,BritaGunworksViewpointCompatibility'
$autoPort      = Cfg 'autoPort' 'true'
$openPorts     = Cfg 'openPorts' 'true'
$backupsPeriod = [int](Cfg 'backupsPeriod' '20')
$backupsCount  = [int](Cfg 'backupsCount' '10')
if ($backupsPeriod -lt 0) { $backupsPeriod = 0 }
if ($backupsCount -lt 1) { $backupsCount = 10 }
$stopSound     = Cfg 'stopSound' '1'
$stopSoundVolume = [double](Cfg 'stopSoundVolume' '1.0')
if ($stopSoundVolume -lt 0) { $stopSoundVolume = 0 }
if ($stopSoundVolume -gt 1) { $stopSoundVolume = 1 }
# Автосохранение каждые N минут (0 — выключить): команда save сохраняет и мир, и игроков
# (в т.ч. их позиции в players.db) — защита от отката при переподключении.
$autoSavePeriod = [int](Cfg 'autoSavePeriod' '5')
if ($autoSavePeriod -lt 0) { $autoSavePeriod = 0 }
# Эффекты оформления (окно «Эффекты» в меню): 1 — включено, 0 — выключено.
$script:effectOuroboros = ((Cfg 'effectOuroboros' '1') -ne '0')
$script:effectTabSlide  = ((Cfg 'effectTabSlide' '1') -ne '0')

# ---------- find game ----------
function Find-GameDir {
    $roots = @()
    try {
        $reg = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
        if ($reg.InstallPath) { $roots += $reg.InstallPath }
    } catch { }
    $roots += "${env:ProgramFiles(x86)}\Steam"
    $roots += "$env:ProgramFiles\Steam"
    $roots += 'C:\Steam', 'D:\Steam', 'E:\Steam'
    $libraries = @()
    foreach ($r in ($roots | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique)) {
        $libraries += $r
        $vdf = Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            $text = Get-Content $vdf -Raw
            foreach ($m in [regex]::Matches($text, '"path"\s+"([^"]+)"')) {
                $libraries += ($m.Groups[1].Value -replace '\\\\', '\')
            }
        }
    }
    foreach ($lib in ($libraries | Select-Object -Unique)) {
        $cand = Join-Path $lib 'steamapps\common\ProjectZomboid'
        if (Test-Path (Join-Path $cand 'projectzomboid.jar')) {
            return @{ Game = $cand; Workshop = (Join-Path $lib 'steamapps\workshop\content\108600') }
        }
    }
    return $null
}

$found = Find-GameDir
if (-not $found) { Say 'Project Zomboid not found on this PC.' 'Red'; exit 1 }
$game = $found.Game
$workshopDir = $found.Workshop
Say "Game: $game"

$java = Join-Path $game 'jre64\bin\java.exe'
if (-not (Test-Path $java)) { Say "jre64 not found in game folder." 'Red'; exit 1 }

# ---------- warn if client game is running ----------
$client = Get-Process -Name 'ProjectZomboid64' -ErrorAction SilentlyContinue
if ($client) {
    Say ''
    Say 'Project Zomboid (client) is running right now.' 'Yellow'
    Say 'On an 8 GB machine the server + client together may run out of memory.' 'Yellow'
    Say 'Close the game if you host on the same PC. Continuing in 5 seconds...' 'Yellow'
    Start-Sleep -Seconds 5
}

# ---------- collect mods ----------
function Read-ModInfoId($modInfoPath) {
    foreach ($line in Get-Content -LiteralPath $modInfoPath -ErrorAction SilentlyContinue) {
        if ($line -match '^\s*id\s*=\s*(.+?)\s*$') { return $matches[1] }
    }
    return $null
}
function Get-ModRootFromInfo($modInfoPath) {
    $dir = Split-Path -Parent $modInfoPath
    $leaf = Split-Path -Leaf $dir
    if ($leaf -match '^(common|\d+(\.\d+)*)$') { return (Split-Path -Parent $dir) }
    return $dir
}
function Test-ZombieBuddyJavaMod($modRoot) {
    # Мод нельзя поставить на сервер, если он требует ZombieBuddy или несёт
    # Java-джар, который грузится не из папки client/server (нужен агенту).
    $infos = Get-ChildItem -LiteralPath $modRoot -Filter 'mod.info' -File -Recurse -Depth 1 -ErrorAction SilentlyContinue
    foreach ($mi in $infos) {
        $jar = $null
        foreach ($line in (Get-Content -LiteralPath $mi.FullName -ErrorAction SilentlyContinue)) {
            if ($line -match '^\s*javaJarFile\s*=\s*(.+?)\s*$') { $jar = $matches[1] }
            if ($line -match '^\s*ZBVersionMin\s*=') { return $true }
            if ($line -match '^\s*require\s*=' -and $line -match 'ZombieBuddy') { return $true }
        }
        if ($jar) {
            $j = ($jar -replace '\\', '/')
            if ($j -match '(^|/)client(/|$)') { continue }
            if ($j -match '(^|/)server(/|$)') { continue }
            return $true
        }
    }
    return $false
}

# id -> @{ Root = <папка мода>; WorkshopId = <id или $null> }
$modMap = @{}
$localModsDir = Join-Path $env:USERPROFILE 'Zomboid\mods'
if (Test-Path $localModsDir) {
    foreach ($mi in (Get-ChildItem -LiteralPath $localModsDir -Filter 'mod.info' -File -Recurse -Depth 4 -ErrorAction SilentlyContinue)) {
        $id = Read-ModInfoId $mi.FullName
        if ($id -and -not $modMap.ContainsKey($id)) {
            $modMap[$id] = @{ Root = (Get-ModRootFromInfo $mi.FullName); WorkshopId = $null }
        }
    }
}
if (Test-Path $workshopDir) {
    foreach ($wd in (Get-ChildItem -LiteralPath $workshopDir -Directory)) {
        $infos = Get-ChildItem -LiteralPath $wd.FullName -Filter 'mod.info' -File -Recurse -Depth 4 -ErrorAction SilentlyContinue
        foreach ($mi in $infos) {
            $id = Read-ModInfoId $mi.FullName
            if ($id -and -not $modMap.ContainsKey($id)) {
                $modMap[$id] = @{ Root = (Get-ModRootFromInfo $mi.FullName); WorkshopId = $wd.Name }
            }
        }
    }
}

function Get-EnabledIds {
    $listFile = Join-Path $localModsDir 'default.txt'
    $ids = @()
    if (Test-Path $listFile) {
        foreach ($line in Get-Content $listFile) {
            if ($line -match '^\s*mod\s*=\s*([^,\s]+)') { $ids += $matches[1] }
        }
    }
    return $ids
}

$skip = @($skipList -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$requested = @(Get-EnabledIds)
foreach ($e in ($extraMods -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    if ($requested -notcontains $e) { $requested += $e }
}

$serverMods = @()
$workshopIds = @()
$skipped = @()
foreach ($id in $requested) {
    if ($skip -contains $id) { $skipped += "$id (client-only)"; continue }
    if (-not $modMap.ContainsKey($id)) { $skipped += "$id (not installed)"; continue }
    $info = $modMap[$id]
    if (Test-ZombieBuddyJavaMod $info.Root) { $skipped += "$id (ZombieBuddy/Java mod, client-only)"; continue }
    $serverMods += $id
    if ($info.WorkshopId -and ($workshopIds -notcontains $info.WorkshopId)) { $workshopIds += $info.WorkshopId }
}

Say ''
Say 'Mods for the server:' 'Cyan'
if ($serverMods.Count -eq 0) { Say '  (none)' }
foreach ($m in $serverMods) { Say "  + $m" 'Green' }
if ($skipped.Count -gt 0) {
    Say 'Skipped (client-side / not installed, clients keep them locally):' 'DarkGray'
    foreach ($s in $skipped) { Say "  - $s" 'DarkGray' }
}
Say ("WorkshopItems: " + ($(if ($workshopIds.Count) { $workshopIds -join ';' } else { '(none)' })))

# ---------- write server ini ----------
$serverDir = Join-Path $env:USERPROFILE 'Zomboid\Server'
if (-not (Test-Path $serverDir)) { New-Item -ItemType Directory -Force -Path $serverDir | Out-Null }
$iniPath = Join-Path $serverDir "$serverName.ini"

function Set-IniKey($path, $key, $value) {
    $lines = @(Get-Content $path)
    $pattern = '^\s*' + [regex]::Escape($key) + '\s*='
    $done = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match $pattern) { $lines[$i] = "$key=$value"; $done = $true; break }
    }
    if (-not $done) { $lines += "$key=$value" }
    Set-Content -Path $path -Value $lines -Encoding ASCII
}

$modsLine = $serverMods -join ';'
$wsLine = $workshopIds -join ';'
# Встроенное автосохранение сервера (SaveWorldEveryMinutes): каждые N минут
# сохраняет мир и игроков (ServerMap.QueueSaveAll -> SaveAll + ServerPlayerDB.save).
# 0 — выключено (ходит и наш ручной автосейв-команда ниже).
$nativeSave = if ($autoSavePeriod -gt 0) { $autoSavePeriod } else { 0 }
if (-not (Test-Path $iniPath)) {
    @(
        "Public=$isPublic",
        "PublicName=$publicName",
        "PublicDescription=$publicDesc",
        "Open=$isOpen",
        "Password=$serverPassword",
        "MaxPlayers=$maxPlayers",
        "Map=Muldraugh, KY",
        "DefaultPort=$port",
        "UDPPort=$([int]$port + 1)",
        "BackupsPeriod=$backupsPeriod",
        "BackupsCount=$backupsCount",
        "SaveWorldEveryMinutes=$nativeSave",
        "Mods=$modsLine",
        "WorkshopItems=$wsLine"
    ) | Set-Content -Path $iniPath -Encoding ASCII
    Say ''
    Say "Created server config: $iniPath" 'Green'
} else {
    Set-IniKey $iniPath 'Public' $isPublic
    Set-IniKey $iniPath 'PublicName' $publicName
    Set-IniKey $iniPath 'PublicDescription' $publicDesc
    Set-IniKey $iniPath 'Open' $isOpen
    Set-IniKey $iniPath 'Password' $serverPassword
    Set-IniKey $iniPath 'MaxPlayers' $maxPlayers
    Set-IniKey $iniPath 'DefaultPort' $port
    Set-IniKey $iniPath 'UDPPort' ([int]$port + 1)
    Set-IniKey $iniPath 'BackupsPeriod' $backupsPeriod
    Set-IniKey $iniPath 'BackupsCount' $backupsCount
    Set-IniKey $iniPath 'SaveWorldEveryMinutes' $nativeSave
    Set-IniKey $iniPath 'Mods' $modsLine
    Set-IniKey $iniPath 'WorkshopItems' $wsLine
    Say ''
    Say "Updated server config: $iniPath" 'Green'
}

# ---------- port check ----------
function Test-UdpPortFree([int]$p) {
    $sock = $null
    try {
        $sock = New-Object System.Net.Sockets.Socket([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Dgram, [System.Net.Sockets.ProtocolType]::Udp)
        $sock.Bind((New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, $p)))
        return $true
    } catch {
        return $false
    } finally {
        if ($sock) { $sock.Close() }
    }
}

$staleJava = @(Get-Process -Name 'java' -ErrorAction SilentlyContinue)
if ($staleJava.Count -gt 0) {
    Say ''
    Say ('WARNING: java.exe is already running (pid: ' + (($staleJava | ForEach-Object { $_.Id }) -join ', ') + ').') 'Yellow'
    Say 'A previous server may still hold the port. Close it or kill java.exe if it is left over.' 'Yellow'
}

$wantPort = [int]$port
function Test-PortPairFree([int]$p) { return ((Test-UdpPortFree $p) -and (Test-UdpPortFree ($p + 1))) }

if (-not (Test-PortPairFree $wantPort)) {
    if ($autoPort -eq 'true') {
        $picked = 0
        for ($cand = $wantPort + 2; $cand -le $wantPort + 100; $cand += 2) {
            if (Test-PortPairFree $cand) { $picked = $cand; break }
        }
        if ($picked -gt 0) {
            Say ''
            Say "Port $wantPort is busy - using free port $picked instead." 'Yellow'
            Say 'Tell your friends the new port!' 'Yellow'
            $port = "$picked"
            Set-IniKey $iniPath 'DefaultPort' $port
            Set-IniKey $iniPath 'UDPPort' ([int]$port + 1)
        } else {
            Say "Port $wantPort is busy and no free port was found nearby." 'Red'
            exit 1
        }
    } else {
        Say ''
        Say "Port $wantPort is busy (already used by another program or a stale server)." 'Red'
        Say 'Close the old server / change port in server-config.ini and run again.' 'Red'
        exit 1
    }
}

# ---------- firewall (UDP/TCP port, port+1, port+2) ----------
function Test-IsAdmin {
    try { return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { return $false }
}
function Get-FirewallPortRules([int]$base) {
    $want = @($base, $base + 1, $base + 2 | ForEach-Object { "$_" })
    $ok = $true
    foreach ($proto in 'UDP', 'TCP') {
        $rule = Get-NetFirewallRule -DisplayName "Project Zomboid Server $proto" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $rule -or $rule.Enabled -ne 'True' -or $rule.Action -ne 'Allow') { $ok = $false; continue }
        $pf = $rule | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
        if (-not $pf) { $ok = $false; continue }
        $rp = @($pf.LocalPort -split ',' | ForEach-Object { $_.Trim() })
        foreach ($w in $want) { if ($rp -notcontains $w) { $ok = $false } }
        if ($pf.Protocol -and ($pf.Protocol -ne $proto)) { $ok = $false }
    }
    return $ok
}

if ($openPorts -eq 'true') {
    $fwBase = [int]$port
    if (Get-Command Get-NetFirewallRule -ErrorAction SilentlyContinue) {
        if (-not (Get-FirewallPortRules $fwBase)) {
            Say ''
            Say ("Порты UDP/TCP $fwBase-$($fwBase + 2) не открыты в брандмауэре Windows.") 'Yellow'
            if (Test-IsAdmin) {
                foreach ($proto in 'UDP', 'TCP') {
                    try {
                        Get-NetFirewallRule -DisplayName "Project Zomboid Server $proto" -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
                        New-NetFirewallRule -DisplayName "Project Zomboid Server $proto" -Direction Inbound -Action Allow -Protocol $proto -LocalPort @("$fwBase", "$($fwBase + 1)", "$($fwBase + 2)") -Profile Any -Enabled True -ErrorAction Stop | Out-Null
                    } catch { Say ("Не удалось открыть $proto $fwBase-$($fwBase + 2): " + $_.Exception.Message) 'Red' }
                }
                Say ("Открыто в брандмауэре: UDP/TCP $fwBase-$($fwBase + 2)") 'Green'
            } else {
                Say 'Нужны права администратора — сейчас появится окно UAC, нажми «Да».' 'Yellow'
                $openScript = Join-Path $scriptDir 'Open-Ports.ps1'
                if (Test-Path -LiteralPath $openScript) {
                    try {
                        $arg = '-NoProfile -ExecutionPolicy Bypass -File "' + $openScript + '" -BasePort ' + $fwBase
                        Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -Verb RunAs -Wait | Out-Null
                    } catch {
                        Say 'Права администратора не выданы — порты не открыты.' 'Red'
                        Say 'Запусти «Открыть порты.bat» от имени администратора.' 'Yellow'
                    }
                } else {
                    Say 'Запусти «Открыть порты.bat» от имени администратора.' 'Yellow'
                }
            }
        } else {
            Say ("Брандмауэр: UDP/TCP $fwBase-$($fwBase + 2) уже открыты.") 'DarkGray'
        }
    }
}

# ---------- launch ----------
$steamFlag = if ($useSteam -eq '1') { '-Dzomboid.steam=1' } else { '-Dzomboid.steam=0' }
$cdsPath = Join-Path $serverDir 'server-cds.jsa'
$jvm = @(
    '--enable-native-access=ALL-UNNAMED',
    '--add-exports=java.base/jdk.internal.misc=ALL-UNNAMED',
    '-XX:+UseG1GC',
    '-XX:+AutoCreateSharedArchive',
    "-XX:SharedArchiveFile=$cdsPath",
    '-XX:-CreateCoredumpOnCrash',
    '-XX:-OmitStackTraceInFastThrow',
    "-Xms512m",
    "-Xmx${memoryMb}m",
    $steamFlag,
    '-Djava.library.path=./natives/;./natives/win64/;./',
    '-cp', './;projectzomboid.jar',
    'zombie.network.GameServer',
    '-servername', $serverName,
    '-adminusername', $adminUser,
    '-adminpassword', $adminPassword
)

Say ''
Say ('Starting dedicated server...  [launcher v' + $launcherVersion + ', ' + $gameBuildLabel + ']') 'Cyan'
Say ("  Server name : $serverName")
Say ("  Port        : $port UDP")
Say ("  Memory      : ${memoryMb} MB")
Say ("  Admin login : $adminUser / $adminPassword")
Say ("  Public      : $isPublic" + $(if ($isPublic -ne 'true') { '  (в публичном списке не виден)' } else { "  (имя в списке: $publicName)" }))
if ($serverPassword) { Say "  Password    : yes" } else { Say "  Password    : no" }
Say ("  Steam       : " + $(if ($useSteam -eq '1') { 'on (нужен запущенный Steam у хоста)' } else { 'off' }))
if ($backupsPeriod -gt 0) {
    Say ("  Бэкапы      : каждые $backupsPeriod мин, храним $backupsCount (Zomboid\backups\period)")
} else {
    Say '  Бэкапы      : выключены (backupsPeriod=0)'
}
Say ''
Say 'Close the progress window to stop the server.' 'DarkGray'
Say ''

$stdoutLog = Join-Path $serverDir ("server-stdout-{0}.log" -f $serverName)
$stderrLog = Join-Path $serverDir ("server-stderr-{0}.log" -f $serverName)
Remove-Item -LiteralPath $stdoutLog, $stderrLog -Force -ErrorAction SilentlyContinue

$argLine = ($jvm | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $java
$psi.Arguments = $argLine
$psi.WorkingDirectory = $game
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [System.Text.Encoding]::Default
$psi.StandardErrorEncoding = [System.Text.Encoding]::Default
$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
[void]$proc.Start()

# ---------- progress window ----------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:proc        = $proc
$script:stdoutLog   = $stdoutLog
$script:totalMods   = $serverMods.Count
$script:modsLoaded  = New-Object 'System.Collections.Generic.HashSet[string]'
$script:stageRank   = 0
$script:stageName   = 'Запуск Java…'
$script:progress    = 1.0
$script:assetsStart = $null
$script:started     = $false
$script:exitShown   = $false
$script:lastLine    = ''
$script:steamWarn   = $false
$script:stopping    = $false
$script:stopStart   = $null
$script:quitSent    = $false
$script:closeOnExit = $false
$script:startTime   = Get-Date
$script:lastBackupAt = $null
$script:soundEnabled = ($stopSound -ne '0')
$script:stopPlayer   = $null
$script:soundTimer   = $null
$script:stopSoundFile = $null
$script:playersParsed = $null
$script:collectingPlayers = $false
$script:playersQueryAt = $null
$script:playersPending = $false
$script:playersDirty = $false
$script:playersLastLineAt = $null
$script:playersSignature = ''
$script:playersLogNext = $false
$script:playersExpected = -1
$script:lastPlayersRefresh = [DateTime]::MinValue
$script:notify = $null
$script:lastCmdAt = $null
$script:cmdLogLines = New-Object 'System.Collections.Generic.Queue[string]'
$script:outWriter   = New-Object System.IO.StreamWriter($stdoutLog, $false, [System.Text.Encoding]::UTF8)
$script:outWriter.AutoFlush = $true
$script:errWriter   = New-Object System.IO.StreamWriter($stderrLog, $false, [System.Text.Encoding]::UTF8)
$script:errWriter.AutoFlush = $true
$script:stdOutTask  = $proc.StandardOutput.ReadLineAsync()
$script:stdErrTask  = $proc.StandardError.ReadLineAsync()

function Send-ServerCommand([string]$cmd) {
    try {
        if ($script:proc -and -not $script:proc.HasExited) {
            # Пишем команду в stdin сервера без BOM. Java читает stdin как UTF-8
            # (file.encoding=UTF-8), поэтому русские тексты servermsg/kick тоже доходят.
            $clean = ([string]$cmd) -replace '^\uFEFF', ''
            $enc = New-Object System.Text.UTF8Encoding($false)
            $bytes = $enc.GetBytes($clean + "`n")
            $stream = $script:proc.StandardInput.BaseStream
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush()
            return $true
        }
    } catch { }
    return $false
}

function Update-ConfigValue([string]$path, [string]$key, [string]$value) {
    try {
        if (-not (Test-Path $path)) { return }
        $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
        $found = $false
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match ('^\s*' + [regex]::Escape($key) + '\s*=')) {
                $lines[$i] = "$key=$value"; $found = $true; break
            }
        }
        if (-not $found) { $lines += "$key=$value" }
        Set-Content -LiteralPath $path -Value $lines -Encoding UTF8
    } catch { }
}

function Stop-StopSound {
    try { if ($script:soundTimer) { $script:soundTimer.Stop() } } catch { }
    if ($script:stopPlayer) {
        try { $script:stopPlayer.Stop(); $script:stopPlayer.Close() } catch { }
        $script:stopPlayer = $null
    }
    $script:stopSoundFile = $null
}

function Play-StopSound {
    if (-not $script:soundEnabled) { return }
    try {
        $soundsDir = Join-Path $scriptDir 'sounds'
        $ext = '^\.(mp3|wav|ogg)$'
        $files = @()
        if (Test-Path -LiteralPath $soundsDir) {
            $files = @(Get-ChildItem -LiteralPath $soundsDir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -match $ext })
        }
        if ($files.Count -eq 0) {
            $files = @(Get-ChildItem -LiteralPath $scriptDir -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -match $ext })
        }
        if ($files.Count -eq 0) { return }
        $pick = $files | Get-Random
        Stop-StopSound
        Add-Type -AssemblyName PresentationCore -ErrorAction SilentlyContinue
        Add-Type -AssemblyName WindowsBase -ErrorAction SilentlyContinue
        $mp = New-Object System.Windows.Media.MediaPlayer
        $mp.Volume = $stopSoundVolume
        $mp.Open((New-Object System.Uri($pick.FullName)))
        $mp.Play()
        $script:stopPlayer = $mp
        $script:stopSoundFile = $pick.Name
        if (-not $script:soundTimer) {
            $script:soundTimer = New-Object System.Windows.Forms.Timer
            $script:soundTimer.Interval = 150
            $script:soundTimer.Add_Tick({
                if (-not $script:stopPlayer) { $script:soundTimer.Stop(); return }
                try {
                    $mp = $script:stopPlayer
                    if ($mp.NaturalDuration.HasTimeSpan) {
                        $dur = $mp.NaturalDuration.TimeSpan
                        if ($dur.TotalMilliseconds -gt 200 -and $mp.Position -ge ($dur - [TimeSpan]::FromMilliseconds(120))) {
                            $mp.Stop()
                            $mp.Position = [TimeSpan]::Zero
                            $mp.Play()
                        }
                    }
                } catch { }
            })
        }
        $script:soundTimer.Start()
    } catch { }
}

function Read-Prompt([string]$title, [string]$prompt, [string]$default = '') {
    try {
        Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
        $r = [Microsoft.VisualBasic.Interaction]::InputBox($prompt, $title, $default)
        if ([string]::IsNullOrWhiteSpace($r)) { return $null }
        return $r.Trim()
    } catch { return $null }
}

function Add-CmdLog([string]$text) {
    if (-not $script:txtCmdLog) { return }
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $script:cmdLogLines.Enqueue("[$stamp] $text")
    while ($script:cmdLogLines.Count -gt 200) { [void]$script:cmdLogLines.Dequeue() }
    try {
        $script:txtCmdLog.Lines = [string[]]$script:cmdLogLines.ToArray()
        $script:txtCmdLog.SelectionStart = $script:txtCmdLog.TextLength
        $script:txtCmdLog.ScrollToCaret()
    } catch { }
}

function Show-CmdInfo([string]$message) {
    [System.Windows.Forms.MessageBox]::Show($script:form, $message, 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
}

function Get-SelectedPlayer($combo, [string]$what = 'игрока') {
    if (-not $combo) {
        Show-CmdInfo "Сначала нажми «Обновить игроков» и выбери $what в списке."
        return $null
    }
    $name = ''
    try { $name = ([string]$combo.Text).Trim() } catch { }
    if (-not $name -and $combo.SelectedItem) { $name = ([string]$combo.SelectedItem).Trim() }
    if (-not $name) {
        Show-CmdInfo "Сначала нажми «Обновить игроков» и выбери $what в списке (или впиши ник вручную)."
        return $null
    }
    return $name
}

function Request-PlayersList([bool]$silent = $false) {
    if ($script:proc.HasExited -or $script:stopping) { return $false }
    if (-not $script:started) { return $false }
    if ($silent -and ($script:playersPending -or $script:collectingPlayers)) { return $false }
    $script:playersParsed = New-Object 'System.Collections.Generic.List[string]'
    $script:collectingPlayers = $false
    $script:playersPending = $true
    $script:playersDirty = $false
    $script:playersLastLineAt = $null
    $script:playersQueryAt = Get-Date
    $script:lastPlayersRefresh = Get-Date
    $ok = Send-ServerCommand 'players'
    if ($ok) {
        if (-not $silent) {
            $script:playersLogNext = $true
            Add-CmdLog '→ players'
            $script:lastCmdAt = Get-Date
            try { $script:lblPlayersInfo.Text = 'Запрашиваю список игроков...' } catch { }
        }
    } else {
        $script:playersPending = $false
    }
    return $ok
}

function Send-AdminCommand([string]$cmd) {
    if ($script:proc.HasExited -or $script:stopping) {
        Show-CmdInfo 'Сервер уже не работает.'
        return $false
    }
    if ($cmd -match '^players\b') {
        $script:playersParsed = New-Object 'System.Collections.Generic.List[string]'
        $script:collectingPlayers = $false
        $script:playersPending = $true
        $script:playersDirty = $false
        $script:playersLastLineAt = $null
        $script:playersQueryAt = Get-Date
        $script:lastPlayersRefresh = Get-Date
    }
    if (Send-ServerCommand $cmd) {
        Add-CmdLog ("→ " + $cmd)
        $script:lastCmdAt = Get-Date
        return $true
    }
    Add-CmdLog 'Не удалось отправить команду серверу.'
    return $false
}

function Apply-PlayersList([string]$reason = '') {
    $list = @()
    if ($script:playersParsed) { $list = @($script:playersParsed | Where-Object { $_ }) }
    $sig = ($list -join '|').ToLowerInvariant()
    $sel1 = ''; $sel2 = ''
    try { $sel1 = ([string]$script:cbPlayer.Text).Trim() } catch { }
    try { $sel2 = ([string]$script:cbPlayer2.Text).Trim() } catch { }
    try {
        $script:cbPlayer.Items.Clear(); $script:cbPlayer2.Items.Clear()
        foreach ($n in $list) { [void]$script:cbPlayer.Items.Add($n); [void]$script:cbPlayer2.Items.Add($n) }
        if ($sel1 -and ($list -contains $sel1)) { $script:cbPlayer.Text = $sel1 }
        elseif ($sel1) { $script:cbPlayer.Text = $sel1 }
        elseif ($list.Count -gt 0) { $script:cbPlayer.SelectedIndex = 0 }
        if ($sel2 -and ($list -contains $sel2)) { $script:cbPlayer2.Text = $sel2 }
        elseif ($sel2) { $script:cbPlayer2.Text = $sel2 }
        elseif ($list.Count -gt 0) { $script:cbPlayer2.SelectedIndex = 0 }
        if ($list.Count -gt 0) {
            $script:lblPlayersInfo.Text = ("На сервере ({0}): {1}  [{2}]" -f $list.Count, (Get-Date).ToString('HH:mm:ss'), ($list -join ', '))
        } else {
            $script:lblPlayersInfo.Text = ("На сервере никого нет. [{0}]" -f (Get-Date).ToString('HH:mm:ss'))
        }
    } catch { }
    if ($sig -ne $script:playersSignature -or $script:playersLogNext) {
        $script:playersSignature = $sig
        Add-CmdLog ("Игроки: " + $(if ($list.Count) { $list -join ', ' } else { 'никого' }))
    }
    $script:playersLogNext = $false
    $script:playersDirty = $false
}

function Receive-CommandPanelLine([string]$t) {
    if ([string]::IsNullOrWhiteSpace($t)) { return }
    $norm = $t -replace ' <LINE> ', "`n"
    foreach ($raw in @($norm -split "`r?`n")) {
        $p = $raw.Trim()
        if ($p -eq '') { continue }
        $mPlayers = [regex]::Match($p, '^Players connected \((\d+)\):\s*(.*)$')
        if ($mPlayers.Success) {
            $script:playersPending = $false
            $script:collectingPlayers = $true
            $script:playersQueryAt = Get-Date
            $script:playersLastLineAt = Get-Date
            $script:playersParsed = New-Object 'System.Collections.Generic.List[string]'
            $script:playersDirty = $true
            $rest = $mPlayers.Groups[2].Value.Trim()
            if ($rest -match '^-\s*(.+)$') {
                $name = $matches[1].Trim()
                if ($name -and -not $script:playersParsed.Contains($name)) { $script:playersParsed.Add($name) }
            }
            $expected = -1
            [void][int]::TryParse($mPlayers.Groups[1].Value, [ref]$expected)
            $script:playersExpected = $expected
            if ($expected -ge 0 -and $script:playersParsed.Count -ge $expected) {
                $script:collectingPlayers = $false
                Apply-PlayersList 'server'
            }
            continue
        }
        if ($script:collectingPlayers) {
            if ($p -match '^-\s*(.+)$') {
                $name = $matches[1].Trim()
                if ($name -and -not $script:playersParsed.Contains($name)) { $script:playersParsed.Add($name) }
                $script:playersLastLineAt = Get-Date
                if ($script:playersExpected -ge 0 -and $script:playersParsed.Count -ge $script:playersExpected) {
                    $script:collectingPlayers = $false
                    Apply-PlayersList 'server'
                }
                continue
            } else {
                $script:collectingPlayers = $false
                Apply-PlayersList 'server'
            }
        }
        if ($script:playersDirty -and -not $script:collectingPlayers) { Apply-PlayersList 'server' }
        if ($script:lastCmdAt -and ((Get-Date) - $script:lastCmdAt).TotalSeconds -lt 8 -and $t -notmatch 'command entered via server console') {
            if ($p -match '^(Unknown command|No such user|Wrong arguments!|Pass username|Pass a username|Cannot spawn|User .*|Item .*|.*added .* inventory|.*added .* xp.*|Can.t find player.*|.*teleported.*|.*kicked.*|Weather stopped|.*started rain.*|Message sent.*|.*enabled godmode.*|.*disabled godmode.*|.*enabled invisibility.*|.*disabled invisibility.*|.*enabled noclip.*|.*disabled noclip.*|.*not found.*|.*doesn.t exist.*|Players connected.*|.*inventory.*|.*vehicle.*|.*help.*)') {
                Add-CmdLog ("сервер: " + $p)
            }
        }
    }
}

function Apply-PlayersFromQuery {
    if (-not $script:playersQueryAt) { return }
    if ($script:collectingPlayers) {
        if (-not $script:playersLastLineAt) { $script:playersLastLineAt = Get-Date }
        if (((Get-Date) - $script:playersLastLineAt).TotalSeconds -ge 0.35) {
            $script:collectingPlayers = $false
            Apply-PlayersList 'server'
        }
        return
    }
    if ($script:playersDirty) { Apply-PlayersList 'server' }
    if ($script:playersPending -and $script:playersQueryAt -and (((Get-Date) - $script:playersQueryAt).TotalSeconds -ge 8)) {
        $script:playersPending = $false
        $script:playersQueryAt = $null
        try { if ($script:lblPlayersInfo.Text -eq 'Запрашиваю список игроков...') { $script:lblPlayersInfo.Text = 'Сервер не ответил — нажми «Обновить игроков» ещё раз.' } } catch { }
        return
    }
    if (-not $script:playersPending -and -not $script:collectingPlayers -and -not $script:playersDirty) {
        $script:playersQueryAt = $null
    }
}

function Show-ServerNotification([string]$title, [string]$text) {
    try {
        if (-not $script:notify) {
            $script:notify = New-Object System.Windows.Forms.NotifyIcon
            $script:notify.Icon = [System.Drawing.SystemIcons]::Information
            $script:notify.Text = 'Project Zomboid server'
            $script:notify.Visible = $true
        }
        $script:notify.BalloonTipTitle = $title
        $script:notify.BalloonTipText = $text
        $script:notify.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
        $script:notify.ShowBalloonTip(8000)
    } catch { }
}

function Start-GracefulStop {
    if ($script:stopping) { return }
    if ($script:proc.HasExited) { $script:form.Close(); return }
    $script:stopping = $true
    $script:stopStart = Get-Date
    $script:quitSent = $false
    $script:closeOnExit = $false
    try { $script:btnSave.Enabled = $false } catch { }
    try { $script:btnStop.Enabled = $false; $script:btnStop.Text = 'Остановка...' } catch { }
    $script:stageName = 'Сохранение мира...'
    $script:progress = 100
    $script:lastLine = 'Отправляю серверу команду save...'
    [void](Send-ServerCommand 'save')
}

function Get-NewLogLines {
    $lines = @()
    if ($script:stdOutTask) {
        while ($script:stdOutTask -and $script:stdOutTask.IsCompleted) {
            try { $line = $script:stdOutTask.Result } catch { $line = $null }
            if ($null -eq $line) { $script:stdOutTask = $null; break }
            try { $script:outWriter.WriteLine($line) } catch { }
            $lines += $line
            try { $script:stdOutTask = $script:proc.StandardOutput.ReadLineAsync() } catch { $script:stdOutTask = $null }
        }
    }
    if ($script:stdErrTask) {
        while ($script:stdErrTask -and $script:stdErrTask.IsCompleted) {
            try { $eline = $script:stdErrTask.Result } catch { $eline = $null }
            if ($null -eq $eline) { $script:stdErrTask = $null; break }
            try { $script:errWriter.WriteLine($eline) } catch { }
            try { $script:stdErrTask = $script:proc.StandardError.ReadLineAsync() } catch { $script:stdErrTask = $null }
        }
    }
    return $lines
}

function Set-Stage([int]$rank, [double]$pct, [string]$name) {
    if ($rank -lt $script:stageRank) { return }
    $script:stageRank = $rank
    if ($pct -gt $script:progress) { $script:progress = $pct }
    if ($name) { $script:stageName = $name }
}

function Update-ProgressFromLine([string]$line) {
    if ([string]::IsNullOrWhiteSpace($line)) { return }
    $t = $line.Trim()
    $script:lastLine = $t

    if ($useSteam -eq '1' -and $t -match 'SteamUtils started without Steam') { $script:steamWarn = $true }
    if ($t -match 'World saved') { $script:saveSeen = $true }
    if ($t -match 'Backup made in') { $script:lastBackupAt = Get-Date }
    if (Get-Command Receive-CommandPanelLine -ErrorAction SilentlyContinue) { Receive-CommandPanelLine $t }

    if ($t -match 'Loading networking libraries') { Set-Stage 1 5 'Инициализация сети' }
    elseif ($t -match 'Loading RakNet64') { Set-Stage 2 6 'Инициализация RakNet' }
    elseif ($t -match 'SteamUtils started') { Set-Stage 3 8 'Запуск сетевого движка' }
    elseif ($t -match 'LightingFPS set') { Set-Stage 4 10 'Подготовка конфигурации' }
    elseif ($t -match 'Backup made') { Set-Stage 5 12 'Проверка мира' }
    elseif ($t -match 'Administrator account|admin password changed') { Set-Stage 6 14 'Аккаунт администратора' }
    elseif ($t -match ':\s+Mod\s+.*?>\s+loading\s+(\S+)') {
        $modName = $matches[1].TrimEnd('.')
        if ($script:modsLoaded.Add($modName)) {
            $total = [Math]::Max($script:totalMods, $script:modsLoaded.Count)
            $p = 14.0 + 16.0 * $script:modsLoaded.Count / [Math]::Max(1, $total)
            Set-Stage 7 ([Math]::Min(30.0, $p)) ("Загрузка модов: {0} / {1}" -f $script:modsLoaded.Count, $total)
        }
    }
    elseif ($t -match 'LOADING ASSETS: START') {
        if (-not $script:assetsStart) { $script:assetsStart = Get-Date }
        Set-Stage 8 30 'Загрузка ассетов (точный прогресс сервер не пишет)'
    }
    elseif ($t -match 'Loading world') { Set-Stage 9 90 'Загрузка мира' }
    elseif ($t -match '\*\*\* SERVER STARTED') {
        Set-Stage 10 100 'Сервер запущен — можно подключаться'
        $script:started = $true
        $script:lastAutoSaveAt = Get-Date
    }
}

# ---------- Frutiger Aero helpers: стекло, градиенты, блики, пузыри ----------
Add-Type -AssemblyName System.Drawing

function New-RoundedRectPath([System.Drawing.RectangleF]$r, [float]$radius) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $radius * 2.0
    if ($d -gt $r.Width) { $d = $r.Width }
    if ($d -gt $r.Height) { $d = $r.Height }
    $path.AddArc($r.X, $r.Y, $d, $d, 180, 90)
    $path.AddArc($r.Right - $d, $r.Y, $d, $d, 270, 90)
    $path.AddArc($r.Right - $d, $r.Bottom - $d, $d, $d, 0, 90)
    $path.AddArc($r.X, $r.Bottom - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

# Скруглённые «стеклянные» кнопки и список рисуются на C# с антиалиасингом:
# старые варианты резали углы Region'ом и картинкой, из-за чего в углах
# оставались тёмные треугольники. Теперь контур гладкий и полностью
# прозрачный по краям, кнопки — вытянутые овалы (pill).
if (-not ('PzUI.AeroButton' -as [type])) {
Add-Type -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing') -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Windows.Forms;

namespace PzUI {
  internal static class UiGfx {
    public static Color Mix(Color a, Color b, float t) {
      if (t < 0f) t = 0f;
      if (t > 1f) t = 1f;
      return Color.FromArgb(a.A,
        (int)Math.Round(a.R + (b.R - a.R) * t),
        (int)Math.Round(a.G + (b.G - a.G) * t),
        (int)Math.Round(a.B + (b.B - a.B) * t));
    }
    public static GraphicsPath RoundRect(RectangleF r, float radius) {
      GraphicsPath p = new GraphicsPath();
      float d = radius * 2f;
      if (d > r.Width) d = r.Width;
      if (d > r.Height) d = r.Height;
      if (d <= 0.01f) { p.AddRectangle(r); return p; }
      p.AddArc(r.X, r.Y, d, d, 180, 90);
      p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
      p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
      p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
      p.CloseFigure();
      return p;
    }
  }

  public class AeroButton : Button {
    private Color baseColor = Color.FromArgb(44, 126, 186);
    private int cornerRadius = 0;
    private string iconKind = "";
    private bool iconOn = false;
    private bool interactive = true;
    private bool hover = false;
    private bool pressed = false;

    public Color BaseColor { get { return baseColor; } set { baseColor = value; Invalidate(); } }
    public int CornerRadius { get { return cornerRadius; } set { if (value < 0) value = 0; cornerRadius = value; Invalidate(); } }
    public string IconKind { get { return iconKind; } set { iconKind = value ?? ""; Invalidate(); } }
    public bool IconOn { get { return iconOn; } set { iconOn = value; Invalidate(); } }
    public bool Interactive { get { return interactive; } set { interactive = value; Invalidate(); } }

    public AeroButton() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.SupportsTransparentBackColor | ControlStyles.ResizeRedraw, true);
      BackColor = Color.Transparent;
      FlatStyle = FlatStyle.Flat;
      FlatAppearance.BorderSize = 0;
      ForeColor = Color.White;
      Font = new Font("Segoe UI", 9F, FontStyle.Bold);
      Cursor = Cursors.Hand;
      UseVisualStyleBackColor = false;
    }

    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      Control c = Parent;
      Control child = this;
      int ox = 0, oy = 0;
      bool drawn = false;
      while (c != null) {
        ox += child.Left; oy += child.Top;
        if (c.BackgroundImage != null) {
          GraphicsState st = g.Save();
          g.InterpolationMode = InterpolationMode.HighQualityBicubic;
          g.PixelOffsetMode = PixelOffsetMode.HighQuality;
          g.TranslateTransform(-ox, -oy);
          if (c.BackgroundImageLayout == ImageLayout.Stretch) {
            g.DrawImage(c.BackgroundImage, new Rectangle(0, 0, c.ClientSize.Width, c.ClientSize.Height));
          } else if (c.BackgroundImageLayout == ImageLayout.Center) {
            g.DrawImage(c.BackgroundImage, (c.ClientSize.Width - c.BackgroundImage.Width) / 2, (c.ClientSize.Height - c.BackgroundImage.Height) / 2);
          } else if (c.BackgroundImageLayout == ImageLayout.Zoom) {
            float sx = (float)c.ClientSize.Width / c.BackgroundImage.Width;
            float sy = (float)c.ClientSize.Height / c.BackgroundImage.Height;
            float s = Math.Min(sx, sy);
            int w = (int)(c.BackgroundImage.Width * s);
            int h = (int)(c.BackgroundImage.Height * s);
            g.DrawImage(c.BackgroundImage, (c.ClientSize.Width - w) / 2, (c.ClientSize.Height - h) / 2, w, h);
          } else {
            g.DrawImage(c.BackgroundImage, 0, 0);
          }
          g.Restore(st);
          drawn = true;
          break;
        }
        if (c.BackColor != Color.Transparent) break;
        child = c;
        c = c.Parent;
      }
      if (drawn) return;
      if (Parent != null) {
        GraphicsState st = g.Save();
        g.TranslateTransform(-Left, -Top);
        using (PaintEventArgs pe = new PaintEventArgs(g, Parent.ClientRectangle)) {
          InvokePaintBackground(Parent, pe);
          InvokePaint(Parent, pe);
        }
        g.Restore(st);
      } else {
        base.OnPaintBackground(e);
      }
    }

    protected override void OnPaint(PaintEventArgs e) {
      Graphics g = e.Graphics;
      OnPaintBackground(e);
      g.SmoothingMode = SmoothingMode.AntiAlias;
      g.PixelOffsetMode = PixelOffsetMode.HighQuality;
      RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
      if (r.Width <= 1f || r.Height <= 1f) return;
      float rad = cornerRadius > 0 ? Math.Min((float)cornerRadius, r.Height / 2f) : r.Height / 2f;
      Color b = baseColor;
      bool en = Enabled;
      if (!en) b = UiGfx.Mix(b, Color.FromArgb(92, 112, 132), 0.68f);
      float lift = 0f;
      if (en && interactive) {
        if (pressed) lift = -0.10f;
        else if (hover) lift = 0.10f;
      }
      Color top = UiGfx.Mix(b, Color.White, 0.34f + lift);
      Color bottom = UiGfx.Mix(b, Color.Black, 0.26f + (pressed ? 0.08f : 0f));
      using (GraphicsPath path = UiGfx.RoundRect(r, rad)) {
        using (LinearGradientBrush lg = new LinearGradientBrush(r, top, bottom, 90f)) {
          g.FillPath(lg, path);
        }
        g.SetClip(path);
        RectangleF glossR = new RectangleF(1.5f, 1.5f, r.Width - 3f, Math.Max(3f, r.Height * 0.48f));
        using (GraphicsPath gp = UiGfx.RoundRect(glossR, Math.Max(1f, rad - 1f))) {
          using (LinearGradientBrush gl = new LinearGradientBrush(glossR, Color.FromArgb(125, 255, 255, 255), Color.FromArgb(10, 255, 255, 255), 90f)) {
            g.FillPath(gl, gp);
          }
        }
        g.ResetClip();
        using (Pen bp = new Pen(Color.FromArgb(en ? 185 : 110, UiGfx.Mix(top, Color.White, 0.40f)), 1.15f)) {
          g.DrawPath(bp, path);
        }
      }
      Color textColor = en ? ForeColor : Color.FromArgb(155, 225, 238, 248);
      RectangleF content = new RectangleF(0f, (pressed && en) ? 1f : 0f, Width, Height);
      if (!string.IsNullOrEmpty(iconKind)) {
        DrawIcon(g, content, textColor);
      } else if (!string.IsNullOrEmpty(Text)) {
        DrawLabel(g, Text, content, textColor);
      }
    }

    private void DrawLabel(Graphics g, string text, RectangleF r, Color color) {
      g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
      using (StringFormat sf = new StringFormat()) {
        sf.Alignment = StringAlignment.Center;
        sf.LineAlignment = StringAlignment.Center;
        sf.Trimming = StringTrimming.EllipsisCharacter;
        sf.FormatFlags = StringFormatFlags.NoWrap;
        RectangleF tr = new RectangleF(r.X + 8f, r.Y, Math.Max(0f, r.Width - 16f), r.Height);
        using (SolidBrush sh = new SolidBrush(Color.FromArgb(color.A > 170 ? 80 : 40, 0, 0, 0))) {
          g.DrawString(text, Font, sh, new RectangleF(tr.X, tr.Y + 1f, tr.Width, tr.Height), sf);
        }
        using (SolidBrush br = new SolidBrush(color)) {
          g.DrawString(text, Font, br, tr, sf);
        }
      }
    }

    private void DrawIcon(Graphics g, RectangleF r, Color color) {
      if (iconKind != "sound") return;
      float cx = r.X + r.Width / 2f;
      float cy = r.Y + r.Height / 2f;
      using (SolidBrush br = new SolidBrush(color)) {
        using (Pen pen = new Pen(color, 1.8f)) {
          pen.LineJoin = LineJoin.Round;
          PointF[] pts = new PointF[] {
            new PointF(cx - 7.5f, cy - 2.6f),
            new PointF(cx - 4.2f, cy - 2.6f),
            new PointF(cx + 0.6f, cy - 7.2f),
            new PointF(cx + 0.6f, cy + 7.2f),
            new PointF(cx - 4.2f, cy + 2.6f),
            new PointF(cx - 7.5f, cy + 2.6f)
          };
          using (GraphicsPath sp = new GraphicsPath()) {
            sp.AddPolygon(pts);
            g.FillPath(br, sp);
            g.DrawPath(pen, sp);
          }
        }
        if (iconOn) {
          using (Pen wp = new Pen(color, 1.7f)) {
            wp.StartCap = LineCap.Round;
            wp.EndCap = LineCap.Round;
            g.DrawArc(wp, cx + 1.2f, cy - 4.4f, 5.2f, 8.8f, -55f, 110f);
            g.DrawArc(wp, cx + 0.4f, cy - 7.2f, 9.2f, 14.4f, -50f, 100f);
          }
        } else {
          using (Pen xp = new Pen(Color.FromArgb(255, 236, 110, 110), 1.9f)) {
            xp.StartCap = LineCap.Round;
            xp.EndCap = LineCap.Round;
            g.DrawLine(xp, cx + 3.4f, cy - 3.4f, cx + 8.6f, cy + 3.4f);
            g.DrawLine(xp, cx + 8.6f, cy - 3.4f, cx + 3.4f, cy + 3.4f);
          }
        }
      }
    }

    protected override void OnMouseEnter(EventArgs e) { if (interactive) { hover = true; Invalidate(); } base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hover = false; pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { if (e.Button == MouseButtons.Left) { pressed = true; Invalidate(); } base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnEnabledChanged(EventArgs e) { if (!Enabled) { hover = false; pressed = false; } Invalidate(); base.OnEnabledChanged(e); }
  }

  public class AeroList : Control {
    private class Row { public string Title; public string Meta; public Color Accent; }
    private List<Row> rows = new List<Row>();
    private int selected = -1;
    private int hover = -1;
    private int top = 0;
    private int rowHeight = 34;
    public string EmptyText { get; set; }
    public event EventHandler SelectionChanged;

    public AeroList() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor | ControlStyles.Selectable, true);
      BackColor = Color.Transparent;
      Font = new Font("Segoe UI", 9F);
      EmptyText = "Бэкапов пока нет";
      TabStop = true;
    }

    public int Count { get { return rows.Count; } }
    public int SelectedIndex {
      get { return selected; }
      set {
        int v = value;
        if (v >= rows.Count) v = rows.Count - 1;
        if (v < -1) v = -1;
        if (v != selected) {
          selected = v;
          EnsureVisible();
          Invalidate();
          EventHandler h = SelectionChanged;
          if (h != null) h(this, EventArgs.Empty);
        }
      }
    }
    public void Clear() { rows.Clear(); selected = -1; hover = -1; top = 0; Invalidate(); }
    public void Add(string title, string meta, Color accent) { rows.Add(new Row { Title = title, Meta = meta, Accent = accent }); Invalidate(); }

    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      Control c = Parent;
      Control child = this;
      int ox = 0, oy = 0;
      bool drawn = false;
      while (c != null) {
        ox += child.Left; oy += child.Top;
        if (c.BackgroundImage != null) {
          GraphicsState st = g.Save();
          g.InterpolationMode = InterpolationMode.HighQualityBicubic;
          g.PixelOffsetMode = PixelOffsetMode.HighQuality;
          g.TranslateTransform(-ox, -oy);
          if (c.BackgroundImageLayout == ImageLayout.Stretch) {
            g.DrawImage(c.BackgroundImage, new Rectangle(0, 0, c.ClientSize.Width, c.ClientSize.Height));
          } else if (c.BackgroundImageLayout == ImageLayout.Center) {
            g.DrawImage(c.BackgroundImage, (c.ClientSize.Width - c.BackgroundImage.Width) / 2, (c.ClientSize.Height - c.BackgroundImage.Height) / 2);
          } else if (c.BackgroundImageLayout == ImageLayout.Zoom) {
            float sx = (float)c.ClientSize.Width / c.BackgroundImage.Width;
            float sy = (float)c.ClientSize.Height / c.BackgroundImage.Height;
            float s = Math.Min(sx, sy);
            int w = (int)(c.BackgroundImage.Width * s);
            int h = (int)(c.BackgroundImage.Height * s);
            g.DrawImage(c.BackgroundImage, (c.ClientSize.Width - w) / 2, (c.ClientSize.Height - h) / 2, w, h);
          } else {
            g.DrawImage(c.BackgroundImage, 0, 0);
          }
          g.Restore(st);
          drawn = true;
          break;
        }
        if (c.BackColor != Color.Transparent) break;
        child = c;
        c = c.Parent;
      }
      if (drawn) return;
      if (Parent != null) {
        GraphicsState st = g.Save();
        g.TranslateTransform(-Left, -Top);
        using (PaintEventArgs pe = new PaintEventArgs(g, Parent.ClientRectangle)) {
          InvokePaintBackground(Parent, pe);
          InvokePaint(Parent, pe);
        }
        g.Restore(st);
      } else {
        base.OnPaintBackground(e);
      }
    }

    private int VisibleRows { get { return Math.Max(1, (Height - 20) / rowHeight); } }

    private void EnsureVisible() {
      if (selected < 0) return;
      int vis = VisibleRows;
      if (selected < top) top = selected;
      if (selected >= top + vis) top = selected - vis + 1;
      if (top < 0) top = 0;
      if (top > Math.Max(0, rows.Count - vis)) top = Math.Max(0, rows.Count - vis);
    }

    protected override void OnPaint(PaintEventArgs e) {
      Graphics g = e.Graphics;
      OnPaintBackground(e);
      g.SmoothingMode = SmoothingMode.AntiAlias;
      g.PixelOffsetMode = PixelOffsetMode.HighQuality;
      RectangleF card = new RectangleF(0.5f, 0.5f, Width - 1f, Height - 1f);
      if (card.Width > 1f && card.Height > 1f) {
        using (GraphicsPath path = UiGfx.RoundRect(card, 14f)) {
          using (LinearGradientBrush lg = new LinearGradientBrush(card, Color.FromArgb(228, 10, 36, 62), Color.FromArgb(236, 5, 22, 42), 90f)) g.FillPath(lg, path);
          g.SetClip(path);
          RectangleF gl = new RectangleF(1f, 1f, card.Width - 2f, Math.Max(4f, card.Height * 0.16f));
          using (LinearGradientBrush b = new LinearGradientBrush(gl, Color.FromArgb(26, 255, 255, 255), Color.FromArgb(0, 255, 255, 255), 90f))
          using (GraphicsPath gp = UiGfx.RoundRect(gl, 12f)) g.FillPath(b, gp);
          g.ResetClip();
          using (Pen bp = new Pen(Color.FromArgb(105, 145, 210, 250), 1.1f)) g.DrawPath(bp, path);
        }
      }
      int pad = 10;
      int innerW = Width - pad * 2;
      if (rows.Count == 0) {
        using (StringFormat sf = new StringFormat()) {
          sf.Alignment = StringAlignment.Center;
          sf.LineAlignment = StringAlignment.Center;
          using (SolidBrush br = new SolidBrush(Color.FromArgb(160, 200, 225, 245))) {
            g.DrawString(EmptyText, Font, br, new RectangleF(pad, pad, innerW, Height - pad * 2), sf);
          }
        }
        return;
      }
      int vis = VisibleRows;
      bool needScroll = rows.Count > vis;
      int scrollW = needScroll ? 12 : 0;
      if (top < 0) top = 0;
      if (top > Math.Max(0, rows.Count - vis)) top = Math.Max(0, rows.Count - vis);
      g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
      for (int i = top; i < rows.Count && i < top + vis; i++) {
        RectangleF rr = new RectangleF(pad, pad + (i - top) * rowHeight + 2f, innerW - scrollW, rowHeight - 4f);
        bool sel = (i == selected);
        bool hov = (i == hover) && !sel;
        if (sel || hov) {
          using (GraphicsPath rp = UiGfx.RoundRect(rr, rr.Height / 2f)) {
            Color t = UiGfx.Mix(rows[i].Accent, Color.White, 0.12f);
            using (LinearGradientBrush sb = new LinearGradientBrush(rr,
              sel ? Color.FromArgb(175, t) : Color.FromArgb(28, 255, 255, 255),
              sel ? Color.FromArgb(110, rows[i].Accent) : Color.FromArgb(16, 255, 255, 255), 90f)) g.FillPath(sb, rp);
            using (Pen bp2 = new Pen(sel ? Color.FromArgb(210, UiGfx.Mix(rows[i].Accent, Color.White, 0.50f)) : Color.FromArgb(40, 255, 255, 255), 1f)) g.DrawPath(bp2, rp);
          }
        }
        RectangleF bar = new RectangleF(rr.X + 9f, rr.Y + rr.Height / 2f - 7f, 4f, 14f);
        using (GraphicsPath bp = UiGfx.RoundRect(bar, 2f))
        using (SolidBrush b = new SolidBrush(rows[i].Accent)) g.FillPath(b, bp);
        RectangleF tr = new RectangleF(rr.X + 22f, rr.Y, rr.Width * 0.58f, rr.Height);
        RectangleF mr = new RectangleF(rr.X + rr.Width * 0.58f, rr.Y, rr.Width * 0.42f - 12f, rr.Height);
        using (StringFormat sl = new StringFormat()) {
          sl.Alignment = StringAlignment.Near; sl.LineAlignment = StringAlignment.Center;
          sl.Trimming = StringTrimming.EllipsisCharacter; sl.FormatFlags = StringFormatFlags.NoWrap;
          using (SolidBrush tb = new SolidBrush(sel ? Color.White : Color.FromArgb(232, 240, 252))) g.DrawString(rows[i].Title, Font, tb, tr, sl);
        }
        using (StringFormat sr = new StringFormat()) {
          sr.Alignment = StringAlignment.Far; sr.LineAlignment = StringAlignment.Center;
          sr.Trimming = StringTrimming.EllipsisCharacter; sr.FormatFlags = StringFormatFlags.NoWrap;
          using (SolidBrush mb = new SolidBrush(Color.FromArgb(sel ? 235 : 175, 205, 230, 248))) g.DrawString(rows[i].Meta, Font, mb, mr, sr);
        }
      }
      if (needScroll) {
        int trackH = Height - pad * 2;
        float thumbH = Math.Max(30f, trackH * (float)vis / rows.Count);
        float maxTop = Math.Max(1, rows.Count - vis);
        float thumbY = pad + (trackH - thumbH) * ((float)top / maxTop);
        RectangleF track = new RectangleF(Width - pad - 4f, pad, 4f, trackH);
        using (SolidBrush tb = new SolidBrush(Color.FromArgb(40, 255, 255, 255)))
        using (GraphicsPath tp = UiGfx.RoundRect(track, 2f)) g.FillPath(tb, tp);
        RectangleF thumb = new RectangleF(Width - pad - 4f, thumbY, 4f, thumbH);
        using (SolidBrush tb = new SolidBrush(Color.FromArgb(160, 185, 225, 250)))
        using (GraphicsPath tp = UiGfx.RoundRect(thumb, 2f)) g.FillPath(tb, tp);
      }
    }

    private int IndexAt(Point p) {
      int pad = 10;
      if (p.X < 6 || p.X > Width - 6) return -1;
      int y = p.Y - pad;
      if (y < 0 || y >= Height - pad * 2) return -1;
      int i = top + y / rowHeight;
      if (i >= 0 && i < rows.Count) return i;
      return -1;
    }

    protected override void OnMouseDown(MouseEventArgs e) {
      Focus();
      int i = IndexAt(e.Location);
      if (i >= 0) SelectedIndex = i;
      base.OnMouseDown(e);
    }
    protected override void OnMouseMove(MouseEventArgs e) {
      int i = IndexAt(e.Location);
      if (i != hover) { hover = i; Invalidate(); }
      base.OnMouseMove(e);
    }
    protected override void OnMouseLeave(EventArgs e) { if (hover != -1) { hover = -1; Invalidate(); } base.OnMouseLeave(e); }
    protected override void OnMouseWheel(MouseEventArgs e) {
      int vis = VisibleRows;
      top -= Math.Sign(e.Delta) * 2;
      if (top < 0) top = 0;
      int maxTop = Math.Max(0, rows.Count - vis);
      if (top > maxTop) top = maxTop;
      Invalidate();
      base.OnMouseWheel(e);
    }
    protected override bool IsInputKey(Keys keyData) {
      if (keyData == Keys.Up || keyData == Keys.Down || keyData == Keys.PageUp || keyData == Keys.PageDown || keyData == Keys.Home || keyData == Keys.End) return true;
      return base.IsInputKey(keyData);
    }
    protected override void OnKeyDown(KeyEventArgs e) {
      if (rows.Count > 0) {
        int ni = selected;
        int vis = VisibleRows;
        if (e.KeyCode == Keys.Down) ni = Math.Min(rows.Count - 1, selected + 1);
        else if (e.KeyCode == Keys.Up) ni = Math.Max(0, selected - 1);
        else if (e.KeyCode == Keys.PageDown) ni = Math.Min(rows.Count - 1, selected + vis);
        else if (e.KeyCode == Keys.PageUp) ni = Math.Max(0, selected - vis);
        else if (e.KeyCode == Keys.Home) ni = 0;
        else if (e.KeyCode == Keys.End) ni = rows.Count - 1;
        if (ni != selected) SelectedIndex = ni;
      }
      base.OnKeyDown(e);
    }
    protected override void OnResize(EventArgs e) { EnsureVisible(); Invalidate(); base.OnResize(e); }
  }

  // Уроборос: чёрно-белый змей, пожирающий свой хвост. Кольцо растёт от 0%
  // (впритык к центру) до 100% (впритык к краям панели), в центре — проценты.
  public static class Ouro {
    static readonly Color Ink = Color.FromArgb(255, 10, 12, 16);
    static readonly Color Skin = Color.FromArgb(255, 247, 249, 252);
    static readonly Color Mouth = Color.FromArgb(255, 14, 16, 22);

    public static void Draw(Graphics g, float w, float h, float percent, float phase, bool showPercent) {
      if (percent < 0f) percent = 0f;
      if (percent > 100f) percent = 100f;
      float cx = w / 2f, cy = h / 2f;
      float maxOuter = Math.Min(w, h) / 2f - 8f;
      float minOuter = maxOuter * 0.42f;
      float outerR = minOuter + (maxOuter - minOuter) * (percent / 100f);
      DrawSnake(g, cx, cy, outerR, phase);
      if (showPercent) DrawPercent(g, cx, cy, percent);
    }

    public static void DrawPercent(Graphics g, float cx, float cy, float percent) {
      string txt = ((int)Math.Round(percent)) + "%";
      g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
      using (Font f = new Font("Segoe UI", 12f, FontStyle.Bold, GraphicsUnit.Point)) {
        using (StringFormat sf = new StringFormat()) {
          sf.Alignment = StringAlignment.Center; sf.LineAlignment = StringAlignment.Center;
          RectangleF r = new RectangleF(cx - 90f, cy - 24f, 240f, 48f);
          using (SolidBrush sh = new SolidBrush(Color.FromArgb(150, 0, 0, 0))) g.DrawString(txt, f, sh, new RectangleF(r.X + 1f, r.Y + 1f, r.Width, r.Height), sf);
          using (SolidBrush wh = new SolidBrush(Color.FromArgb(242, 250, 251, 255))) g.DrawString(txt, f, wh, r, sf);
        }
      }
    }

    static float Thick(float s) {
      if (s < 0.90f) return 1f;
      float k = (s - 0.90f) / 0.10f;
      return 1f - 0.80f * (float)Math.Pow(k, 1.25);
    }

    static void DrawSnake(Graphics g, float cx, float cy, float outerR, float phase) {
      float Wb = outerR * 0.185f;
      float hw = Wb * 0.5f;
      float Rc = outerR - hw;
      float gap = 0.16f;
      float headAngle = phase * 0.42f;
      float sweep = (float)(Math.PI * 2.0) - gap;
      int N = 260;

      PointF[] outer = new PointF[N + 1];
      PointF[] inner = new PointF[N + 1];
      for (int i = 0; i <= N; i++) {
        float s = (float)i / N;
        float th = headAngle - sweep * s;
        float k = Thick(s);
        float cs = (float)Math.Cos(th), sn = (float)Math.Sin(th);
        outer[i] = new PointF(cx + cs * (Rc + hw * k), cy + sn * (Rc + hw * k));
        inner[i] = new PointF(cx + cs * (Rc - hw * k), cy + sn * (Rc - hw * k));
      }

      using (GraphicsPath band = new GraphicsPath()) {
        band.AddLines(outer);
        PointF[] rev = new PointF[N + 1];
        for (int i = 0; i <= N; i++) rev[i] = inner[N - i];
        band.AddLines(rev);
        band.CloseFigure();
        using (SolidBrush bf = new SolidBrush(Skin)) g.FillPath(bf, band);
        using (Pen op = new Pen(Ink, Math.Max(1.3f, Wb * 0.058f))) { op.LineJoin = LineJoin.Round; g.DrawPath(op, band); }

        int Nu = 120, Nv = 3;
        using (Pen sp = new Pen(Color.FromArgb(200, 10, 12, 16), Math.Max(0.9f, Wb * 0.033f))) {
          sp.StartCap = LineCap.Round; sp.EndCap = LineCap.Round; sp.LineJoin = LineJoin.Round;
          g.SetClip(band);
          for (int fam = 0; fam < 2; fam++) {
            for (int c = -Nv - 1; c <= Nu + Nv + 1; c++) {
              float s0 = (float)(c - Nv) / Nu;
              float s1 = (float)(c + Nv) / Nu;
              if (s1 < 0f || s0 > 1f) continue;
              if (s0 < 0f) s0 = 0f;
              if (s1 > 1f) s1 = 1f;
              int steps = 6;
              PointF[] pts = new PointF[steps + 1];
              int cnt = 0;
              for (int j = 0; j <= steps; j++) {
                float s = s0 + (s1 - s0) * j / steps;
                float t = (fam == 0) ? ((float)c - s * Nu) / Nv : (s * Nu - (float)c) / Nv;
                float k = Thick(s);
                if (t > k || t < -k) continue;
                float th = headAngle - sweep * s;
                float cs = (float)Math.Cos(th), sn = (float)Math.Sin(th);
                float r = Rc + t * hw * k;
                pts[cnt++] = new PointF(cx + cs * r, cy + sn * r);
              }
              if (cnt >= 2) {
                float shim = 0.5f + 0.5f * (float)Math.Sin(phase * 1.7f + c * 0.6f);
                sp.Color = Color.FromArgb(185 + (int)(50 * shim), 10, 12, 16);
                PointF[] use = new PointF[cnt];
                for (int q = 0; q < cnt; q++) use[q] = pts[q];
                g.DrawLines(sp, use);
              }
            }
          }
          g.ResetClip();
        }
      }

      // head anchored on the body centerline at headAngle; +x along travel, +y inward.
      float hx = cx + (float)Math.Cos(headAngle) * Rc;
      float hy = cy + (float)Math.Sin(headAngle) * Rc;
      float u = Wb;
      float open = JawOpen(phase);

      GraphicsState hst = g.Save();
      g.TranslateTransform(hx, hy);
      g.RotateTransform((float)(headAngle * 180.0 / Math.PI) + 90f);
      DrawHeadAt(g, 0f, 0f, u, phase, open, Blink(phase), Flick(phase));
      g.Restore(hst);
    }
    public static float JawOpen(float phase) {
      float period = 3.2f;
      float t = phase % period; if (t < 0f) t += period;
      float u;
      if (t < 0.45f) u = 0.35f + 0.65f * (t / 0.45f);
      else if (t < 1.30f) u = 1f;
      else if (t < 1.44f) u = 1f - (t - 1.30f) / 0.14f;
      else if (t < 2.10f) u = 0f;
      else u = (t - 2.10f) / (period - 2.10f) * 0.35f;
      u = u * u * (3f - 2f * u);
      float tremble = 1f + 0.03f * (float)Math.Sin(phase * 12.0f) * u;
      return u * tremble;
    }

    public static float Flick(float phase) {
      float period = 2.6f;
      float t = phase % period; if (t < 0f) t += period;
      if (t < 1.1f) { float a = t / 1.1f; return (float)Math.Pow(Math.Sin(Math.PI * a), 0.65f); }
      return 0f;
    }

    public static float Blink(float phase) {
      float period = 4.0f;
      float t = phase % period; if (t < 0f) t += period;
      float dur = 0.16f;
      if (t > dur) return 0f;
      return (float)Math.Sin(Math.PI * t / dur);
    }

    static PointF Pt(float x, float y, float u, PointF o) { return new PointF(o.X + x * u, o.Y + y * u); }

    static PointF Rot(PointF p, PointF c, float a) {
      float cs = (float)Math.Cos(a), sn = (float)Math.Sin(a);
      float dx = p.X - c.X, dy = p.Y - c.Y;
      return new PointF(c.X + dx * cs - dy * sn, c.Y + dx * sn + dy * cs);
    }

    public static void DrawHeadAt(Graphics g, float ox, float oy, float u, float phase, float open, float blink, float ext) {
      PointF O = new PointF(ox, oy);
      float outW = Math.Max(1.4f, u * 0.058f);
      float ja = (14f + 46f * open) * (float)Math.PI / 180f;
      PointF hinge = Pt(0.28f, 0.22f, u, O);

      // --------- polygons ---------
      // skull
      PointF S0 = Pt(-0.30f, -0.50f, u, O);
      PointF S1 = Pt( 0.25f, -0.66f, u, O);
      PointF S2 = Pt( 0.60f, -0.56f, u, O);
      PointF S3 = Pt( 1.05f, -0.30f, u, O);
      PointF S4 = Pt( 1.42f, -0.06f, u, O);
      PointF S5 = Pt( 1.50f,  0.12f, u, O);
      PointF S6 = Pt( 1.36f,  0.16f, u, O);
      PointF S7 = Pt( 1.00f,  0.16f, u, O);
      PointF S8 = Pt( 0.62f,  0.18f, u, O);
      PointF S9 = Pt( 0.28f,  0.22f, u, O);
      PointF S10 = Pt(0.15f,  0.48f, u, O);
      PointF S11 = Pt(-0.02f, 0.60f, u, O);
      PointF S12 = Pt(-0.30f, 0.55f, u, O);
      PointF[] sk = new PointF[] { S0, S1, S2, S3, S4, S5, S6, S7, S8, S9, S10, S11, S12 };

      // jaw (relative to hinge, closed pose)
      PointF[] jawRel = new PointF[] {
        new PointF(0.00f * u,  0.02f * u),
        new PointF(0.35f * u,  0.00f * u),
        new PointF(0.72f * u, -0.02f * u),
        new PointF(1.02f * u, -0.02f * u),   // jaw tip
        new PointF(1.06f * u,  0.04f * u),
        new PointF(0.86f * u,  0.15f * u),
        new PointF(0.58f * u,  0.24f * u),
        new PointF(0.28f * u,  0.23f * u),
        new PointF(0.06f * u,  0.14f * u)
      };

      // --------- 1. mouth cavity ---------
      PointF jTip = Rot(new PointF(hinge.X + 1.02f * u, hinge.Y - 0.02f * u), hinge, ja);
      PointF jMid = Rot(new PointF(hinge.X + 0.50f * u, hinge.Y - 0.01f * u), hinge, ja);
      PointF jBack = Rot(new PointF(hinge.X + 0.05f * u, hinge.Y + 0.01f * u), hinge, ja);
      using (GraphicsPath mp = new GraphicsPath()) {
        mp.AddPolygon(new PointF[] { S7, S8, S9, jBack, jMid, jTip, S6, S5 });
        using (SolidBrush mb = new SolidBrush(Mouth)) g.FillPath(mb, mp);
      }

      // --------- 1b. tail tip inside the mouth ---------
      {
        int TS = 8;
        PointF[] tOut = new PointF[TS + 1];
        PointF[] tIn = new PointF[TS + 1];
        for (int i = 0; i <= TS; i++) {
          float tt = (float)i / TS;
          float x = 1.02f - 0.42f * tt;
          float y = 0.06f + 0.07f * tt;
          float hw = 0.16f - 0.11f * tt;
          tOut[i] = Pt(x, y - hw, u, O);
          tIn[i] = Pt(x, y + hw, u, O);
        }
        using (GraphicsPath tp = new GraphicsPath()) {
          PointF[] poly = new PointF[(TS + 1) * 2];
          for (int i = 0; i <= TS; i++) poly[i] = tOut[i];
          for (int i = 0; i <= TS; i++) poly[TS + 1 + i] = tIn[TS - i];
          tp.AddLines(poly);
          tp.CloseFigure();
          using (SolidBrush tb = new SolidBrush(Skin)) g.FillPath(tb, tp);
          using (Pen tpen = new Pen(Ink, Math.Max(1.2f, u * 0.045f))) { tpen.LineJoin = LineJoin.Round; g.DrawPath(tpen, tp); }
        }
      }

      // --------- 2. lower jaw (rotated) ---------
      GraphicsState jst = g.Save();
      g.TranslateTransform(hinge.X, hinge.Y);
      g.RotateTransform(ja * 180f / (float)Math.PI);
      using (GraphicsPath jp = new GraphicsPath()) {
        jp.AddClosedCurve(jawRel, 0.12f);
        using (SolidBrush jb = new SolidBrush(Skin)) g.FillPath(jb, jp);
        using (Pen jh = new Pen(Color.FromArgb(110, 10, 12, 16), Math.Max(0.65f, u * 0.022f))) {
          jh.StartCap = LineCap.Round; jh.EndCap = LineCap.Round;
          GraphicsState js2 = g.Save();
          g.SetClip(jp, CombineMode.Intersect);
          for (int i = 0; i < 3; i++) {
            float y0 = 0.06f * u + i * 0.07f * u;
            g.DrawLine(jh, 0.05f * u, y0, 1.00f * u, (y0 + 0.05f * u));
          }
          g.Restore(js2);
        }
        using (Pen jpen = new Pen(Ink, outW)) { jpen.LineJoin = LineJoin.Round; g.DrawPath(jpen, jp); }
        // lower teeth
        using (Pen tp = new Pen(Ink, outW * 0.45f)) {
          tp.LineJoin = LineJoin.Round;
          float[] fx = new float[] { 0.34f, 0.56f, 0.76f };
          float[] fh = new float[] { 0.075f, 0.09f, 0.08f };
          for (int i = 0; i < fx.Length; i++) {
            float x = fx[i] * u;
            float yb = -0.01f * u;
            PointF[] tri = new PointF[] {
              new PointF(x - 0.038f * u, yb),
              new PointF(x + 0.038f * u, yb),
              new PointF(x + 0.005f * u, yb - fh[i] * u)
            };
            using (SolidBrush tb = new SolidBrush(Skin)) g.FillPolygon(tb, tri);
            g.DrawPolygon(tp, tri);
          }
        }
      }
      g.Restore(jst);

      // --------- 3. tongue ---------
      {
        float tExt = 0.2f + 0.8f * ext;
        float tlen = u * (0.55f + 0.55f * tExt);
        PointF baseP = Pt(0.90f, 0.20f, u, O);
        int TN = 24;
        PointF[] pp = new PointF[TN + 1];
        for (int i = 0; i <= TN; i++) {
          float t = (float)i / TN;
          float x = baseP.X - 0.42f * u * t * t + (float)Math.Sin(t * 5.0f - phase * 8.5f) * 0.05f * u * t;
          float y = baseP.Y + tlen * t;
          pp[i] = new PointF(x, y);
        }
        PointF[] tl = new PointF[TN + 1];
        PointF[] tr = new PointF[TN + 1];
        for (int i = 0; i <= TN; i++) {
          float t = (float)i / TN;
          float dx, dy;
          if (i == 0) { dx = pp[1].X - pp[0].X; dy = pp[1].Y - pp[0].Y; }
          else if (i == TN) { dx = pp[TN].X - pp[TN - 1].X; dy = pp[TN].Y - pp[TN - 1].Y; }
          else { dx = pp[i + 1].X - pp[i - 1].X; dy = pp[i + 1].Y - pp[i - 1].Y; }
          float dl = (float)Math.Sqrt(dx * dx + dy * dy);
          if (dl < 0.0001f) { dx = 1f; dy = 0f; dl = 1f; }
          dx /= dl; dy /= dl;
          float w = u * (0.030f * (1f - t) + 0.012f);
          tl[i] = new PointF(pp[i].X - dy * w, pp[i].Y + dx * w);
          tr[i] = new PointF(pp[i].X + dy * w, pp[i].Y - dx * w);
        }
        using (GraphicsPath tpath = new GraphicsPath()) {
          PointF[] poly = new PointF[(TN + 1) * 2];
          for (int i = 0; i <= TN; i++) poly[i] = tl[i];
          for (int i = 0; i <= TN; i++) poly[TN + 1 + i] = tr[TN - i];
          tpath.AddLines(poly);
          tpath.CloseFigure();
          using (SolidBrush tb = new SolidBrush(Ink)) g.FillPath(tb, tpath);
        }
        PointF fb = pp[TN], fb2 = pp[TN - 1];
        float fdx = fb.X - fb2.X, fdy = fb.Y - fb2.Y;
        float fdl = (float)Math.Sqrt(fdx * fdx + fdy * fdy);
        if (fdl < 0.0001f) { fdx = 1f; fdy = 0f; fdl = 1f; }
        fdx /= fdl; fdy /= fdl;
        float fpx = -fdy, fpy = fdx;
        float flen = u * (0.14f + 0.12f * tExt);
        using (Pen fp = new Pen(Ink, Math.Max(0.9f, u * 0.030f))) {
          fp.StartCap = LineCap.Round; fp.EndCap = LineCap.Round; fp.LineJoin = LineJoin.Round;
          for (int dir = -1; dir <= 1; dir += 2) {
            PointF[] pr = new PointF[7];
            for (int i = 0; i <= 6; i++) {
              float t = i / 6f;
              float bend = 0.40f * t * t * dir;
              pr[i] = new PointF(fb.X + fdx * flen * t + fpx * flen * bend, fb.Y + fdy * flen * t + fpy * flen * bend);
            }
            g.DrawCurve(fp, pr, 0.5f);
          }
        }
      }

      // --------- 4. skull ---------
      using (GraphicsPath skp = new GraphicsPath()) {
        skp.AddClosedCurve(sk, 0.10f);
        using (SolidBrush sb = new SolidBrush(Skin)) g.FillPath(sb, skp);

        // lattice scales
        using (Pen sp = new Pen(Color.FromArgb(170, 10, 12, 16), Math.Max(0.7f, u * 0.028f))) {
          sp.StartCap = LineCap.Round; sp.EndCap = LineCap.Round; sp.LineJoin = LineJoin.Round;
          GraphicsState sst = g.Save();
          g.SetClip(skp, CombineMode.Intersect);
          g.TranslateTransform(O.X, O.Y);
          g.RotateTransform(-18f);
          float span = 2.6f * u;
          float cell = 0.185f * u;
          for (int fam = 0; fam < 2; fam++) {
            float sgn = fam == 0 ? 1f : -1f;
            for (float o = -span; o <= span; o += cell) {
              g.DrawLine(sp, -span, o, span, o + sgn * span);
            }
          }
          g.Restore(sst);
        }

        // outline only along the front/outer contour (back merges into body)
        using (GraphicsPath skl = new GraphicsPath()) {
          PointF[] line = new PointF[sk.Length - 2];
          for (int i = 0; i < line.Length; i++) line[i] = sk[i];
          skl.AddCurve(line, 0.10f);
          using (Pen spen = new Pen(Ink, outW)) { spen.LineJoin = LineJoin.Round; g.DrawPath(spen, skl); }
        }

        // upper fangs
        float[] fx = new float[] { 1.22f, 1.00f, 0.82f };
        float[] fy = new float[] { 0.150f, 0.162f, 0.170f };
        float[] fh = new float[] { 0.16f, 0.085f, 0.07f };
        using (Pen tp = new Pen(Ink, outW * 0.45f)) {
          tp.LineJoin = LineJoin.Round;
          for (int i = 0; i < fx.Length; i++) {
            float x = fx[i] * u;
            float yb = fy[i] * u;
            PointF[] tri = new PointF[] {
              new PointF(O.X + x - 0.038f * u, O.Y + yb),
              new PointF(O.X + x + 0.038f * u, O.Y + yb),
              new PointF(O.X + x + 0.005f * u, O.Y + yb + fh[i] * u)
            };
            using (SolidBrush tb = new SolidBrush(Skin)) g.FillPolygon(tb, tri);
            g.DrawPolygon(tp, tri);
          }
        }

        // brow wedge above the eye
        using (GraphicsPath brp = new GraphicsPath()) {
          brp.AddPolygon(new PointF[] {
            Pt(0.20f, -0.44f, u, O),
            Pt(0.46f, -0.58f, u, O),
            Pt(0.84f, -0.50f, u, O),
            Pt(0.62f, -0.42f, u, O)
          });
          using (SolidBrush brb = new SolidBrush(Ink)) g.FillPath(brb, brp);
        }

        // nostril
        using (Pen np = new Pen(Ink, Math.Max(0.9f, outW * 0.45f))) {
          np.StartCap = LineCap.Round; np.EndCap = LineCap.Round;
          g.DrawLine(np, Pt(1.24f, -0.12f, u, O), Pt(1.30f, -0.05f, u, O));
        }

        // eye
        PointF eye = Pt(0.58f, -0.40f, u, O);
        DrawEye(g, eye, 0.24f * u, 0.105f * u, phase, blink, outW);
      }
    }

    static void DrawEye(Graphics g, PointF c, float w, float h, float phase, float blink, float outW) {
      GraphicsState eg = g.Save();
      g.TranslateTransform(c.X, c.Y);
      g.RotateTransform(-12f);
      if (blink > 0.86f) {
        using (Pen lid = new Pen(Ink, outW * 0.9f)) {
          lid.StartCap = LineCap.Round; lid.EndCap = LineCap.Round;
          g.DrawArc(lid, -w * 0.5f, -h * 0.25f, w, h * 0.5f, 10f, 160f);
        }
        g.Restore(eg);
        return;
      }
      float hh = h * (0.16f + 0.84f * (1f - blink));
      RectangleF er = new RectangleF(-w * 0.5f, -hh * 0.5f, w, hh);
      using (GraphicsPath ep = new GraphicsPath()) {
        ep.AddEllipse(er);
        using (SolidBrush wb = new SolidBrush(Color.FromArgb(255, 252, 252, 252))) g.FillPath(wb, ep);
        using (Pen ol = new Pen(Ink, outW * 0.62f)) g.DrawPath(ol, ep);
      }
      float pw = w * 0.30f;
      float ph = hh * 0.86f;
      float pdx = (float)Math.Sin(phase * 0.6f) * w * 0.05f;
      using (SolidBrush pb = new SolidBrush(Ink)) g.FillEllipse(pb, pdx - pw * 0.5f, -ph * 0.5f, pw, ph);
      using (SolidBrush hb = new SolidBrush(Color.FromArgb(235, 255, 255, 255))) g.FillEllipse(hb, pdx - pw * 0.05f, -ph * 0.30f, pw * 0.34f, ph * 0.14f);
      g.Restore(eg);
    }
  }

  // Панель-фон, которая сама рисует картинку и уроборос поверх неё.
  public class OuroPanel : Panel {
    private Bitmap baseBitmap;
    private float percent = 1f;
    private float phase = 0f;
    private bool ouroOn = true;
    private bool showPercent = true;

    public Bitmap BaseBitmap { get { return baseBitmap; } set { baseBitmap = value; Invalidate(); } }
    public float Percent { get { return percent; } set { percent = value; Invalidate(); } }
    public float Phase { get { return phase; } set { phase = value; Invalidate(); } }
    public bool OuroOn { get { return ouroOn; } set { ouroOn = value; Invalidate(); } }
    public bool ShowPercent { get { return showPercent; } set { showPercent = value; Invalidate(); } }

    public OuroPanel() {
      SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
      BackColor = Color.FromArgb(12, 42, 72);
    }

    protected override void OnPaintBackground(PaintEventArgs e) {
      Graphics g = e.Graphics;
      int w = Math.Max(1, Width), h = Math.Max(1, Height);
      if (baseBitmap != null) {
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.DrawImage(baseBitmap, 0, 0, w, h);
      } else {
        using (LinearGradientBrush lg = new LinearGradientBrush(new Rectangle(0, 0, w, h), Color.FromArgb(28, 98, 152), Color.FromArgb(8, 30, 54), 90f)) {
          g.FillRectangle(lg, 0, 0, w, h);
        }
      }
      if (ouroOn) {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.CompositingQuality = CompositingQuality.HighQuality;
        Ouro.Draw(g, w, h, percent, phase, showPercent);
      }
    }
    protected override void OnPaint(PaintEventArgs e) { }
  }
}
'@
}

function Set-AeroButton($btn, [System.Drawing.Color]$base, [int]$radius = 0) {
    $btn.BaseColor = $base
    $btn.CornerRadius = 0
    $btn.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
}

function New-AeroBackdrop([int]$w, [int]$h) {
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $rect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
    $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, [System.Drawing.Color]::FromArgb(28, 98, 152), [System.Drawing.Color]::FromArgb(8, 30, 54), 90.0)
    $g.FillRectangle($lg, $rect)
    $b1 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(34, 210, 240, 255))
    $g.FillEllipse($b1, [int]($w * 0.12), [int]($h * 0.06), [int]($w * 1.05), [int]($h * 0.42))
    $b1.Dispose()
    $rnd = New-Object System.Random(7)
    for ($i = 0; $i -lt 22; $i++) {
        $d = $rnd.Next(24, 130)
        $x = $rnd.Next(-10, [Math]::Max(1, ($w - 10)))
        $y = $rnd.Next(-10, [Math]::Max(1, ($h - 10)))
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(40, 220, 242, 255), 1.2)
        $g.DrawEllipse($pen, $x, $y, $d, $d)
        $pen.Dispose()
        $hl = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(55, 255, 255, 255))
        $g.FillEllipse($hl, [int]($x + $d * 0.22), [int]($y + $d * 0.16), [int]($d * 0.22), [int]($d * 0.16))
        $hl.Dispose()
    }
    $lg.Dispose(); $g.Dispose()
    return $bmp
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "Project Zomboid — сервер (v$launcherVersion, $gameBuildLabel)"
$form.ClientSize = New-Object System.Drawing.Size(700, 600)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'Sizable'
$form.MaximizeBox = $true
$form.MinimizeBox = $true
$form.MinimumSize = New-Object System.Drawing.Size(720, 660)
$form.TopMost = $false
$form.BackColor = [System.Drawing.Color]::FromArgb(12, 42, 72)
$form.ForeColor = [System.Drawing.Color]::White
$form.BackgroundImage = New-AeroBackdrop 700 600
$form.BackgroundImageLayout = 'Stretch'

# ---------- верхние вкладки ----------
$tabBar = New-Object System.Windows.Forms.Panel
$tabBar.Location = New-Object System.Drawing.Point(0, 0)
$tabBar.Size = New-Object System.Drawing.Size(700, 48)
$tabBar.BackColor = [System.Drawing.Color]::FromArgb(10, 34, 60)
$tabBar.Anchor = 'Top,Left,Right'
$tabBar.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $r = New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)
    $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, [System.Drawing.Color]::FromArgb(34, 104, 162), [System.Drawing.Color]::FromArgb(8, 30, 54), 90.0)
    $g.FillRectangle($lg, $r)
    $gl = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(36, 255, 255, 255))
    $g.FillRectangle($gl, 0, 0, $s.Width, [int]($s.Height * 0.45))
    $gl.Dispose(); $lg.Dispose()
})
$form.Controls.Add($tabBar)

$script:tabColorIdle   = [System.Drawing.Color]::FromArgb(30, 86, 136)
$script:tabColorHover  = [System.Drawing.Color]::FromArgb(52, 128, 190)
$script:tabColorActive = [System.Drawing.Color]::FromArgb(46, 150, 78)
$script:tabTextIdle = [System.Drawing.Color]::FromArgb(220, 236, 250)
$script:tabTextActive = [System.Drawing.Color]::White

function New-TabButton([int]$x, [string]$text) {
    $b = New-Object PzUI.AeroButton
    $b.Location = New-Object System.Drawing.Point($x, 7)
    $b.Size = New-Object System.Drawing.Size(146, 34)
    $b.Text = $text
    $b.BaseColor = $script:tabColorIdle
    $b.ForeColor = $script:tabTextIdle
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 9.5, [System.Drawing.FontStyle]::Bold)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.TabStop = $false
    $tabBar.Controls.Add($b)
    return $b
}
$tabBtnLaunch  = New-TabButton 16  'Сервер'
$tabBtnCmd     = New-TabButton 170 'Команды'
$tabBtnWorld   = New-TabButton 324 'Мир'
$tabBtnBackups = New-TabButton 478 'Бэкапы'

# Подчёркивание активной вкладки — такая же овальная «капсула».
$tabIndicator = New-Object PzUI.AeroButton
$tabIndicator.Location = New-Object System.Drawing.Point(16, 43)
$tabIndicator.Size = New-Object System.Drawing.Size(146, 3)
$tabIndicator.BaseColor = [System.Drawing.Color]::FromArgb(130, 235, 255)
$tabIndicator.Interactive = $false
$tabIndicator.TabStop = $false
$tabIndicator.Cursor = [System.Windows.Forms.Cursors]::Default
$tabBar.Controls.Add($tabIndicator)

# Круглая кнопка звука (вкл/выкл звук при остановке сервера)
$btnSound = New-Object PzUI.AeroButton
$btnSound.Size = New-Object System.Drawing.Size(30, 30)
$btnSound.Location = New-Object System.Drawing.Point(654, 9)
$btnSound.Anchor = 'Top,Right'
$btnSound.BaseColor = [System.Drawing.Color]::FromArgb(22, 64, 100)
$btnSound.Text = ''
$btnSound.IconKind = 'sound'
$btnSound.IconOn = [bool]$script:soundEnabled
$btnSound.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnSound.TabStop = $false
$tipSound = New-Object System.Windows.Forms.ToolTip
$tipSound.SetToolTip($btnSound, 'Звук при выключении сервера')
$btnSound.Add_Click({
    $script:soundEnabled = -not $script:soundEnabled
    if (-not $script:soundEnabled) {
        Stop-StopSound
    } elseif ($script:exitShown -and $script:started -and $script:stopping) {
        Play-StopSound
    }
    Update-ConfigValue $ConfigFile 'stopSound' $(if ($script:soundEnabled) { '1' } else { '0' })
    Set-UserConfigValue 'stopSound' $(if ($script:soundEnabled) { '1' } else { '0' })
    $btnSound.IconOn = [bool]$script:soundEnabled
    $btnSound.Invalidate()
})
$tabBar.Controls.Add($btnSound)

$pageHost = New-Object System.Windows.Forms.Panel
$pageHost.Location = New-Object System.Drawing.Point(0, 48)
$pageHost.Size = New-Object System.Drawing.Size(700, 552)
$pageHost.Anchor = 'Top,Bottom,Left,Right'
$pageHost.BackColor = [System.Drawing.Color]::FromArgb(10, 34, 60)
$form.Controls.Add($pageHost)

# Страница «Сервер» — панель с уроборосом на фоне (если эффект включён).
$pageLaunch = New-Object PzUI.OuroPanel
$pageLaunch.Location = New-Object System.Drawing.Point(0, 0)
$pageLaunch.Size = $pageHost.ClientSize
$pageLaunch.Anchor = 'Top,Bottom,Left,Right'
$pageLaunch.BackColor = [System.Drawing.Color]::FromArgb(12, 42, 72)
$pageLaunch.BaseBitmap = $form.BackgroundImage
$pageLaunch.OuroOn = [bool]$script:effectOuroboros
$pageLaunch.ShowPercent = [bool]$script:effectOuroboros
$pageLaunch.Percent = 1
$pageLaunch.Phase = 0
$pageLaunch.Visible = $true
$pageHost.Controls.Add($pageLaunch)

$pageCommands = New-Object System.Windows.Forms.Panel
$pageCommands.Location = New-Object System.Drawing.Point(0, 0)
$pageCommands.Size = $pageHost.ClientSize
$pageCommands.Anchor = 'Top,Bottom,Left,Right'
$pageCommands.BackColor = [System.Drawing.Color]::FromArgb(12, 42, 72)
$pageCommands.BackgroundImage = $form.BackgroundImage
$pageCommands.BackgroundImageLayout = 'Stretch'
$pageCommands.Visible = $false
$pageHost.Controls.Add($pageCommands)

$pageWorld = New-Object System.Windows.Forms.Panel
$pageWorld.Location = New-Object System.Drawing.Point(0, 0)
$pageWorld.Size = $pageHost.ClientSize
$pageWorld.Anchor = 'Top,Bottom,Left,Right'
$pageWorld.BackColor = [System.Drawing.Color]::FromArgb(12, 42, 72)
$pageWorld.BackgroundImage = $form.BackgroundImage
$pageWorld.BackgroundImageLayout = 'Stretch'
$pageWorld.Visible = $false
$pageHost.Controls.Add($pageWorld)

$pageBackups = New-Object System.Windows.Forms.Panel
$pageBackups.Location = New-Object System.Drawing.Point(0, 0)
$pageBackups.Size = $pageHost.ClientSize
$pageBackups.Anchor = 'Top,Bottom,Left,Right'
$pageBackups.BackColor = [System.Drawing.Color]::FromArgb(12, 42, 72)
$pageBackups.BackgroundImage = $form.BackgroundImage
$pageBackups.BackgroundImageLayout = 'Stretch'
$pageBackups.Visible = $false
$pageHost.Controls.Add($pageBackups)

$lblStage = New-Object System.Windows.Forms.Label
$lblStage.Location = New-Object System.Drawing.Point(20, 18)
$lblStage.Size = New-Object System.Drawing.Size(640, 32)
$lblStage.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$lblStage.BackColor = [System.Drawing.Color]::Transparent
$lblStage.Text = '1%  Запуск Java…'
$pageLaunch.Controls.Add($lblStage)

$bar = New-Object System.Windows.Forms.Panel
$bar.Location = New-Object System.Drawing.Point(20, 58)
$bar.Size = New-Object System.Drawing.Size(640, 26)
$script:barPct = 1
$bar.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = $s.Width; $h = $s.Height
    $rect = New-Object System.Drawing.RectangleF(0.5, 0.5, ($w - 1.0), ($h - 1.0))
    $path = New-RoundedRectPath $rect 9
    $track = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, [System.Drawing.Color]::FromArgb(12, 38, 66), [System.Drawing.Color]::FromArgb(6, 22, 40), 90.0)
    $g.FillPath($track, $path)
    $g.SetClip($path)
    $pct = [double]$script:barPct
    if ($pct -lt 0) { $pct = 0 }
    if ($pct -gt 100) { $pct = 100 }
    $fillW = [Math]::Max(0.0, ($w - 3.0) * $pct / 100.0)
    if ($fillW -gt 2.0) {
        $fr = New-Object System.Drawing.RectangleF(1.5, 1.5, $fillW, ($h - 3.0))
        $fill = New-Object System.Drawing.Drawing2D.LinearGradientBrush($fr, [System.Drawing.Color]::FromArgb(120, 240, 170), [System.Drawing.Color]::FromArgb(24, 120, 210), 90.0)
        $g.FillRectangle($fill, $fr)
        $fill.Dispose()
        $gl = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(90, 255, 255, 255))
        $g.FillRectangle($gl, 1.5, 1.5, $fillW, ($h * 0.42))
        $gl.Dispose()
    }
    $g.ResetClip()
    $track.Dispose()
    $border = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(160, 170, 225, 255), 1.3)
    $g.DrawPath($border, $path)
    $border.Dispose(); $path.Dispose()
})
$pageLaunch.Controls.Add($bar)

$lblDetail = New-Object System.Windows.Forms.Label
$lblDetail.Location = New-Object System.Drawing.Point(20, 96)
$lblDetail.Size = New-Object System.Drawing.Size(640, 44)
$lblDetail.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$lblDetail.BackColor = [System.Drawing.Color]::Transparent
$lblDetail.Text = 'Прошло: 00:00:00    Моды: 0 / 0    Память Java: 0 МБ'
$pageLaunch.Controls.Add($lblDetail)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Location = New-Object System.Drawing.Point(20, 142)
$lblHint.Size = New-Object System.Drawing.Size(640, 20)
$lblHint.Font = New-Object System.Drawing.Font('Segoe UI', 8)
$lblHint.ForeColor = [System.Drawing.Color]::FromArgb(200, 225, 245)
$lblHint.BackColor = [System.Drawing.Color]::Transparent
$lblHint.Text = 'Загрузка ассетов — самый долгий этап: сервер пишет в лог только её начало и конец.'
$pageLaunch.Controls.Add($lblHint)

$lblLast = New-Object System.Windows.Forms.Label
$lblLast.Location = New-Object System.Drawing.Point(20, 170)
$lblLast.Size = New-Object System.Drawing.Size(640, 52)
$lblLast.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$lblLast.ForeColor = [System.Drawing.Color]::FromArgb(210, 228, 245)
$lblLast.BackColor = [System.Drawing.Color]::Transparent
$lblLast.AutoEllipsis = $true
$lblLast.Text = ''
$pageLaunch.Controls.Add($lblLast)

$lblPort = New-Object System.Windows.Forms.Label
$lblPort.Location = New-Object System.Drawing.Point(20, 452)
$lblPort.Size = New-Object System.Drawing.Size(660, 24)
$lblPort.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblPort.ForeColor = [System.Drawing.Color]::FromArgb(220, 238, 250)
$lblPort.BackColor = [System.Drawing.Color]::Transparent
$lblPort.Text = "Порт: UDP $port   (сервер: $serverName)"
$pageLaunch.Controls.Add($lblPort)

$btnSave = New-Object PzUI.AeroButton
$btnSave.Location = New-Object System.Drawing.Point(352, 482)
$btnSave.Size = New-Object System.Drawing.Size(148, 34)
$btnSave.Anchor = 'Top,Right'
$btnSave.Text = 'Сохранить'
Set-AeroButton $btnSave ([System.Drawing.Color]::FromArgb(38, 140, 78))
$pageLaunch.Controls.Add($btnSave)

$btnStop = New-Object PzUI.AeroButton
$btnStop.Location = New-Object System.Drawing.Point(512, 482)
$btnStop.Size = New-Object System.Drawing.Size(168, 34)
$btnStop.Anchor = 'Top,Right'
$btnStop.Text = 'Сохранить и остановить'
Set-AeroButton $btnStop ([System.Drawing.Color]::FromArgb(150, 55, 55))
$pageLaunch.Controls.Add($btnStop)

# ---------- вкладка «Команды»: панель админа для игроков ----------
# Единая сетка: поля 20..680 (ширина 660), 3 колонки по 212 с зазором 12.
$lblAdminTitle = New-Object System.Windows.Forms.Label
$lblAdminTitle.Location = New-Object System.Drawing.Point(20, 12)
$lblAdminTitle.Size = New-Object System.Drawing.Size(660, 24)
$lblAdminTitle.Font = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)
$lblAdminTitle.BackColor = [System.Drawing.Color]::Transparent
$lblAdminTitle.Text = 'Панель админа — команды для игроков'
$pageCommands.Controls.Add($lblAdminTitle)

$lblPlayersInfo = New-Object System.Windows.Forms.Label
$lblPlayersInfo.Location = New-Object System.Drawing.Point(20, 42)
$lblPlayersInfo.Size = New-Object System.Drawing.Size(476, 20)
$lblPlayersInfo.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblPlayersInfo.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblPlayersInfo.BackColor = [System.Drawing.Color]::Transparent
$lblPlayersInfo.AutoEllipsis = $true
$lblPlayersInfo.Text = 'На сервере: нажми «Обновить игроков»'
$pageCommands.Controls.Add($lblPlayersInfo)

$btnRefresh = New-Object PzUI.AeroButton
$btnRefresh.Location = New-Object System.Drawing.Point(508, 36)
$btnRefresh.Size = New-Object System.Drawing.Size(172, 28)
$btnRefresh.Text = 'Обновить игроков'
$btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(16, 56, 92)
$btnRefresh.ForeColor = [System.Drawing.Color]::White
Set-AeroButton $btnRefresh ([System.Drawing.Color]::FromArgb(44, 126, 186)) 10
$btnRefresh.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
$pageCommands.Controls.Add($btnRefresh)

function New-AdminSection([int]$y, [string]$text) {
    $h = New-Object System.Windows.Forms.Label
    $h.Location = New-Object System.Drawing.Point(20, $y)
    $h.Size = New-Object System.Drawing.Size(660, 16)
    $h.Font = New-Object System.Drawing.Font('Segoe UI', 8, [System.Drawing.FontStyle]::Bold)
    $h.ForeColor = [System.Drawing.Color]::FromArgb(150, 224, 248)
    $h.BackColor = [System.Drawing.Color]::Transparent
    $h.Text = $text
    $pageCommands.Controls.Add($h)
    $ln = New-Object System.Windows.Forms.Panel
    $ln.Location = New-Object System.Drawing.Point(20, ($y + 17))
    $ln.Size = New-Object System.Drawing.Size(660, 1)
    $ln.BackColor = [System.Drawing.Color]::FromArgb(52, 128, 186)
    $pageCommands.Controls.Add($ln)
    return $h
}

[void](New-AdminSection 68 'ИГРОК И ЦЕЛЬ ТЕЛЕПОРТА')

$lblP1 = New-Object System.Windows.Forms.Label
$lblP1.Location = New-Object System.Drawing.Point(20, 92)
$lblP1.Size = New-Object System.Drawing.Size(112, 20)
$lblP1.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblP1.BackColor = [System.Drawing.Color]::Transparent
$lblP1.Text = 'Игрок (ник):'
$pageCommands.Controls.Add($lblP1)
$cbPlayer = New-Object System.Windows.Forms.ComboBox
$cbPlayer.Location = New-Object System.Drawing.Point(136, 88)
$cbPlayer.Size = New-Object System.Drawing.Size(208, 24)
$cbPlayer.DropDownStyle = 'DropDown'
$cbPlayer.BackColor = [System.Drawing.Color]::FromArgb(22, 68, 108)
$cbPlayer.ForeColor = [System.Drawing.Color]::White
$cbPlayer.FlatStyle = 'Flat'
$pageCommands.Controls.Add($cbPlayer)

$lblP2 = New-Object System.Windows.Forms.Label
$lblP2.Location = New-Object System.Drawing.Point(356, 92)
$lblP2.Size = New-Object System.Drawing.Size(128, 20)
$lblP2.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblP2.BackColor = [System.Drawing.Color]::Transparent
$lblP2.Text = 'Куда (телепорт):'
$pageCommands.Controls.Add($lblP2)
$cbPlayer2 = New-Object System.Windows.Forms.ComboBox
$cbPlayer2.Location = New-Object System.Drawing.Point(488, 88)
$cbPlayer2.Size = New-Object System.Drawing.Size(192, 24)
$cbPlayer2.DropDownStyle = 'DropDown'
$cbPlayer2.BackColor = [System.Drawing.Color]::FromArgb(22, 68, 108)
$cbPlayer2.ForeColor = [System.Drawing.Color]::White
$cbPlayer2.FlatStyle = 'Flat'
$pageCommands.Controls.Add($cbPlayer2)

function New-AdminButton([int]$x, [int]$y, [string]$text, [System.Drawing.Color]$color, [int]$w = 212, [int]$h = 30) {
    $b = New-Object PzUI.AeroButton
    $b.Location = New-Object System.Drawing.Point($x, $y)
    $b.Size = New-Object System.Drawing.Size($w, $h)
    $b.Text = $text
    Set-AeroButton $b $color 10
    $b.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $pageCommands.Controls.Add($b)
    return $b
}
$cBtn = [System.Drawing.Color]::FromArgb(38, 118, 172)
$cOn  = [System.Drawing.Color]::FromArgb(34, 136, 78)
$cOff = [System.Drawing.Color]::FromArgb(152, 58, 58)

[void](New-AdminSection 124 'ДЕЙСТВИЯ С ИГРОКОМ')

$bGiveItem   = New-AdminButton 20  148 'Дать предмет' $cBtn
$bGiveXp     = New-AdminButton 244 148 'Выдать опыт' $cBtn
$bSpawnCar   = New-AdminButton 468 148 'Заспавнить машину' $cBtn
$bTpPlayer   = New-AdminButton 20  184 'Телепорт: игрок → игроку' $cBtn
$bKick       = New-AdminButton 244 184 'Кикнуть игрока' $cOff
$bMsgAll     = New-AdminButton 468 184 'Сообщение всем' $cBtn

[void](New-AdminSection 224 'РЕЖИМЫ ВЫБРАННОГО ИГРОКА')

function New-ModeLabel([int]$x, [int]$y, [string]$text) {
    $l = New-Object System.Windows.Forms.Label
    $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.Size = New-Object System.Drawing.Size(212, 16)
    $l.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
    $l.ForeColor = [System.Drawing.Color]::FromArgb(224, 240, 252)
    $l.BackColor = [System.Drawing.Color]::Transparent
    $l.Text = $text
    $pageCommands.Controls.Add($l)
    return $l
}
[void](New-ModeLabel 20  248 'Godmode (бессмертие)')
[void](New-ModeLabel 244 248 'Сквозь стены (noclip)')
[void](New-ModeLabel 468 248 'Невидимость (invisible)')

$bGodOn      = New-AdminButton 20  266 'Вкл'  $cOn  100 28
$bGodOff     = New-AdminButton 132 266 'Выкл' $cOff 100 28
$bNoclipOn   = New-AdminButton 244 266 'Вкл'  $cOn  100 28
$bNoclipOff  = New-AdminButton 356 266 'Выкл' $cOff 100 28
$bInvisOn    = New-AdminButton 468 266 'Вкл'  $cOn  100 28
$bInvisOff   = New-AdminButton 580 266 'Выкл' $cOff 100 28

[void](New-AdminSection 304 'СВОЯ КОМАНДА')

$lblCmd = New-Object System.Windows.Forms.Label
$lblCmd.Location = New-Object System.Drawing.Point(20, 326)
$lblCmd.Size = New-Object System.Drawing.Size(130, 20)
$lblCmd.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$lblCmd.BackColor = [System.Drawing.Color]::Transparent
$lblCmd.Text = 'Команда (без /):'
$pageCommands.Controls.Add($lblCmd)
$txtCmd = New-Object System.Windows.Forms.TextBox
$txtCmd.Location = New-Object System.Drawing.Point(156, 322)
$txtCmd.Size = New-Object System.Drawing.Size(428, 24)
$txtCmd.BackColor = [System.Drawing.Color]::FromArgb(10, 40, 70)
$txtCmd.ForeColor = [System.Drawing.Color]::White
$txtCmd.BorderStyle = 'FixedSingle'
$pageCommands.Controls.Add($txtCmd)
$btnSendCmd = New-Object PzUI.AeroButton
$btnSendCmd.Location = New-Object System.Drawing.Point(596, 320)
$btnSendCmd.Size = New-Object System.Drawing.Size(84, 28)
$btnSendCmd.Text = 'Отправить'
$btnSendCmd.BackColor = [System.Drawing.Color]::FromArgb(16, 56, 92)
$btnSendCmd.ForeColor = [System.Drawing.Color]::White
Set-AeroButton $btnSendCmd ([System.Drawing.Color]::FromArgb(44, 126, 186)) 10
$pageCommands.Controls.Add($btnSendCmd)

$txtCmdLog = New-Object System.Windows.Forms.TextBox
$txtCmdLog.Location = New-Object System.Drawing.Point(20, 356)
$txtCmdLog.Size = New-Object System.Drawing.Size(660, 180)
$txtCmdLog.Multiline = $true
$txtCmdLog.ReadOnly = $true
$txtCmdLog.ScrollBars = 'Vertical'
$txtCmdLog.BackColor = [System.Drawing.Color]::FromArgb(6, 26, 48)
$txtCmdLog.ForeColor = [System.Drawing.Color]::FromArgb(190, 235, 250)
$txtCmdLog.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$txtCmdLog.Anchor = 'Top,Bottom,Left,Right'
$pageCommands.Controls.Add($txtCmdLog)

$script:txtCmdLog      = $txtCmdLog
$script:cbPlayer       = $cbPlayer
$script:cbPlayer2      = $cbPlayer2
$script:lblPlayersInfo = $lblPlayersInfo
$script:lblPort        = $lblPort

$btnRefresh.Add_Click({
    if (-not $script:started) { Show-CmdInfo 'Сервер ещё запускается — подожди до 100%.'; return }
    [void](Request-PlayersList $false)
})

$bGiveItem.Add_Click({
    $player = Get-SelectedPlayer $script:cbPlayer
    if (-not $player) { return }
    $inp = Read-Prompt 'Дать предмет' "ID предмета и количество через пробел (например: Base.Axe 1):" 'Base.Axe 1'
    if (-not $inp) { return }
    if ($inp -match '^(.+?)\s+(\d+)$') { $item = $matches[1].Trim(); $cnt = [int]$matches[2] } else { $item = $inp.Trim(); $cnt = 1 }
    if ($cnt -lt 1) { $cnt = 1 }
    if ($cnt -gt 100) { $cnt = 100 }
    if ($item -notmatch '^[A-Za-z0-9_.]+$') { Show-CmdInfo 'Неверный ID предмета. Пример: Base.Axe'; return }
    [void](Send-AdminCommand ('additem "{0}" "{1}" {2}' -f $player, $item, $cnt))
})

$bGiveXp.Add_Click({
    $player = Get-SelectedPlayer $script:cbPlayer
    if (-not $player) { return }
    $inp = Read-Prompt 'Выдать опыт' "Перк=опыт (например: Woodwork=5). Перки: Woodwork, Cooking, Farming, Fishing, Mechanics, Tailoring, Aiming, Reloading, Axe, Blunt, Spear, Sprinting, Fitness, Strength..." 'Woodwork=5'
    if (-not $inp) { return }
    $inp = $inp -replace '\s', ''
    if ($inp -notmatch '^[A-Za-z]+=\d+(?:\.\d+)?$') { Show-CmdInfo 'Формат: Перк=опыт, например Woodwork=5'; return }
    [void](Send-AdminCommand ('addxp "{0}" {1} -true' -f $player, $inp))
})

$bTpPlayer.Add_Click({
    $p1 = Get-SelectedPlayer $script:cbPlayer 'кого телепортировать'
    if (-not $p1) { return }
    $p2 = Get-SelectedPlayer $script:cbPlayer2 'куда (второй игрок)'
    if (-not $p2) { return }
    if ($p1 -eq $p2) { Show-CmdInfo 'Выбери двух разных игроков.'; return }
    [void](Send-AdminCommand ('teleportplayer "{0}" "{1}"' -f $p1, $p2))
})

$bSpawnCar.Add_Click({
    $player = Get-SelectedPlayer $script:cbPlayer
    if (-not $player) { return }
    $inp = Read-Prompt 'Заспавнить машину' "Скрипт машины (например Base.CarNormal, Base.VanAmbulance, Base.PickUpTruck):" 'Base.CarNormal'
    if (-not $inp) { return }
    if ($inp -notmatch '^[A-Za-z0-9_.]+$') { Show-CmdInfo 'Неверный скрипт. Пример: Base.CarNormal'; return }
    if ($inp -notmatch '^Base\.') { $inp = 'Base.' + $inp }
    [void](Send-AdminCommand ('addvehicle "{0}" "{1}"' -f $inp, $player))
})

$bGodOn.Add_Click({ $p = Get-SelectedPlayer $script:cbPlayer; if ($p) { [void](Send-AdminCommand ('godmodplayer "{0}" -true' -f $p)) } })
$bGodOff.Add_Click({ $p = Get-SelectedPlayer $script:cbPlayer; if ($p) { [void](Send-AdminCommand ('godmodplayer "{0}" -false' -f $p)) } })
$bNoclipOn.Add_Click({ $p = Get-SelectedPlayer $script:cbPlayer; if ($p) { [void](Send-AdminCommand ('noclipplayer "{0}" -true' -f $p)) } })
$bNoclipOff.Add_Click({ $p = Get-SelectedPlayer $script:cbPlayer; if ($p) { [void](Send-AdminCommand ('noclipplayer "{0}" -false' -f $p)) } })
$bInvisOn.Add_Click({ $p = Get-SelectedPlayer $script:cbPlayer; if ($p) { [void](Send-AdminCommand ('invisibleplayer "{0}" -true' -f $p)) } })
$bInvisOff.Add_Click({ $p = Get-SelectedPlayer $script:cbPlayer; if ($p) { [void](Send-AdminCommand ('invisibleplayer "{0}" -false' -f $p)) } })

$bKick.Add_Click({
    $player = Get-SelectedPlayer $script:cbPlayer
    if (-not $player) { return }
    $reason = Read-Prompt 'Кикнуть игрока' "Причина кика (можно оставить пустым):" ''
    if ($reason) {
        $reason = ($reason -replace '"', "'" -replace '[\r\n]+', ' ').Trim()
        [void](Send-AdminCommand ('kickuser "{0}" -r "{1}"' -f $player, $reason))
    } else {
        [void](Send-AdminCommand ('kickuser "{0}"' -f $player))
    }
})

$bMsgAll.Add_Click({
    $msg = Read-Prompt 'Сообщение всем игрокам' 'Текст сообщения:' ''
    if (-not $msg) { return }
    $msg = ($msg -replace '"', "'").Trim()
    [void](Send-AdminCommand ('servermsg "{0}"' -f $msg))
})

$btnSendCmd.Add_Click({
    $c = $txtCmd.Text.Trim()
    if (-not $c) { return }
    $c = $c -replace '^/', ''
    if (Send-AdminCommand $c) { $txtCmd.Text = '' }
})
$txtCmd.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { $e.SuppressKeyPress = $true; $btnSendCmd.PerformClick() } })

# ---------- вкладка «Мир»: настройки мира (SandboxVars) ----------
$script:worldFile = Join-Path $env:USERPROFILE ("Zomboid\Server\{0}_SandboxVars.lua" -f $serverName)

$script:worldDefs = @(
    @{ Path='MinutesPerPage'; Label='Скорость чтения книг (мин на страницу)'; Type='num'; Def='2.0'; Min=0.05; Max=60; Hint='Сколько игровых минут на одну страницу книги навыков. Меньше = быстрее (2.0 — стандарт; 0.2 — в 10 раз быстрее).' },
    @{ Path='LiteratureCooldown'; Label='Повторное чтение литературы (дней)'; Type='int'; Def='45'; Min=1; Max=365; Hint='Через сколько дней можно перечитать ту же литературу.' },
    @{ Path='MultiplierConfig.GlobalToggle'; Label='Использовать глобальный множитель опыта'; Type='bool'; Def='true'; Hint='Если включено, ко всем навыкам применяется глобальный множитель.' },
    @{ Path='MultiplierConfig.Global'; Label='Глобальный множитель опыта'; Type='num'; Def='1.0'; Min=0; Max=1000; Hint='Скорость прокачки всех навыков (1.0 — стандарт).' },
    @{ Path='FarmingSpeedNew'; Label='Скорость роста растений'; Type='num'; Def='1.0'; Min=0.1; Max=100; Hint='Множитель скорости фермерства (1.0 — стандарт).' },
    @{ Path='FarmingAmountNew'; Label='Обилие урожая'; Type='num'; Def='1.0'; Min=0.1; Max=10; Hint='Множитель количества урожая (1.0 — стандарт).' },
    @{ Path='LevelForMediaXPCutoff'; Label='Макс. уровень опыта от ТВ/книг'; Type='int'; Def='3'; Min=0; Max=10; Hint='До какого уровня мультимедиа даёт опыт.' },
    @{ Path='MuscleStrainFactor'; Label='Множитель мышечного напряжения'; Type='num'; Def='0.7'; Min=0; Max=10; Hint='Меньше — меньше устают мышцы (0.7 — стандарт).' },
    @{ Path='DiscomfortFactor'; Label='Множитель дискомфорта'; Type='num'; Def='0.8'; Min=0; Max=10; Hint='Меньше — меньше дискомфорт (0.8 — стандарт).' },
    @{ Path='Zombies'; Label='Количество зомби'; Type='enum'; Def='4'; Options=@('Безумно много','Очень много','Много','Нормально','Мало','Отсутствуют') },
    @{ Path='ZombieRespawn'; Label='Частота появления новых зомби'; Type='enum'; Def='4'; Options=@('Высокая','Нормальная','Низкая','Нет') },
    @{ Path='DayLength'; Label='Продолжительность игрового дня'; Type='enum'; Def='4'; Options=@('15 минут','30 минут','1 час','1 час 30 минут','2 часа','3 часа','4 часа','5 часов','6 часов','7 часов','8 часов','9 часов','10 часов','11 часов','12 часов','13 часов','14 часов','15 часов','16 часов','17 часов','18 часов','19 часов','20 часов','21 час','22 часа','23 часа','Реальное время') },
    @{ Path='StartMonth'; Label='Начальный месяц'; Type='enum'; Def='7'; Options=@('январь','февраль','март','апрель','май','июнь','июль','август','сентябрь','октябрь','ноябрь','декабрь') },
    @{ Path='WaterShut'; Label='Отключение воды'; Type='enum'; Def='2'; Options=@('Моментально','14-30 дней','14 дней - 2 мес.','14 дней - 6 мес.','14 дней - 1 год','14 дней - 5 лет','2-6 мес.','6-12 мес.','Не отключать') },
    @{ Path='ElecShut'; Label='Отключение электричества'; Type='enum'; Def='2'; Options=@('Моментально','14-30 дней','14 дней - 2 мес.','14 дней - 6 мес.','14 дней - 1 год','14 дней - 5 лет','2-6 мес.','6-12 мес.','Не отключать') },
    @{ Path='ZombieLore.Speed'; Label='Скорость зомби'; Type='enum'; Def='4'; Options=@('Бегают','Ходят','Медленно ходят','Случайно') },
    @{ Path='ZombieLore.Strength'; Label='Сила зомби'; Type='enum'; Def='2'; Options=@('Сверхчеловеческая','Нормальная','Низкая','Случайная') },
    @{ Path='ZombieLore.Toughness'; Label='Прочность зомби'; Type='enum'; Def='4'; Options=@('Прочные','Нормальные','Хрупкие','Случайные') },
    @{ Path='ZombieLore.Transmission'; Label='Передача вируса'; Type='enum'; Def='1'; Options=@('Кровь и слюна','Только слюна','Все заражены','Не передаётся') },
    @{ Path='ZombieLore.Cognition'; Label='Разум зомби'; Type='enum'; Def='3'; Options=@('Навигация и открытие дверей','Навигация','Базовая навигация','Случайно') },
    @{ Path='ZombieLore.Memory'; Label='Память зомби'; Type='enum'; Def='2'; Options=@('Долгая','Нормальная','Короткая','Нулевая','Случайная','Случайная между нормальной и нулевой') },
    @{ Path='ZombieLore.Sight'; Label='Зрение зомби'; Type='enum'; Def='5'; Options=@('Орлиное','Нормальное','Плохое','Случайное','Случайное между нормальным и плохим') },
    @{ Path='ZombieLore.Hearing'; Label='Слух зомби'; Type='enum'; Def='5'; Options=@('Точный','Нормальный','Плохой','Случайный','Случайный между нормальным и плохим') },
    @{ Path='ZombieConfig.PopulationMultiplier'; Label='Множитель популяции зомби'; Type='num'; Def='0.65'; Min=0; Max=4; Hint='0.65 — стандарт (соответствует «Нормально»).' },
    @{ Path='ZombieConfig.PopulationStartMultiplier'; Label='Множитель стартовой популяции'; Type='num'; Def='1.0'; Min=0; Max=4; Hint='1.0 — стандарт.' },
    @{ Path='ZombieConfig.PopulationPeakMultiplier'; Label='Множитель пиковой популяции'; Type='num'; Def='1.5'; Min=0; Max=4; Hint='1.5 — стандарт.' },
    @{ Path='ZombieConfig.PopulationPeakDay'; Label='День пика популяции'; Type='int'; Def='28'; Min=1; Max=365; Hint='28 — стандарт.' },
    @{ Path='FoodLootNew'; Label='Скоропортящаяся еда (лут)'; Type='num'; Def='0.8'; Min=0; Max=4; Hint='0 — нет, 1 — обычный, 2 — много.' },
    @{ Path='WeaponLootNew'; Label='Оружие ближнего боя (лут)'; Type='num'; Def='0.6'; Min=0; Max=4; Hint='0.6 — стандарт.' },
    @{ Path='LiteratureLootNew'; Label='Литература (лут)'; Type='num'; Def='0.6'; Min=0; Max=4; Hint='0.6 — стандарт.' },
    @{ Path='SkillBookLoot'; Label='Обучающие книги (лут)'; Type='num'; Def='0.6'; Min=0; Max=4; Hint='0.6 — стандарт.' },
    @{ Path='MultiHitZombies'; Label='Мультиудар оружия'; Type='bool'; Def='false'; Hint='Одно оружие бьёт несколько зомби за удар.' },
    @{ Path='StarterKit'; Label='Стартовый набор'; Type='bool'; Def='false'; Hint='Выдавать стартовый набор при спавне.' },
    @{ Path='Nutrition'; Label='Система питания'; Type='bool'; Def='true'; Hint='Включена ли система питания.' },
    @{ Path='BoneFracture'; Label='Переломы костей'; Type='bool'; Def='true'; Hint='Можно ли ломать кости.' },
    @{ Path='FireSpread'; Label='Распространение огня'; Type='bool'; Def='true'; Hint='Может ли огонь распространяться.' },
    @{ Path='EnableVehicles'; Label='Транспорт'; Type='bool'; Def='true'; Hint='Включены ли машины.' }
)

$lblWorldTitle = New-Object System.Windows.Forms.Label
$lblWorldTitle.Location = New-Object System.Drawing.Point(20, 14)
$lblWorldTitle.Size = New-Object System.Drawing.Size(660, 24)
$lblWorldTitle.Font = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)
$lblWorldTitle.BackColor = [System.Drawing.Color]::Transparent
$lblWorldTitle.Text = 'Настройки мира — то же самое, что «Песочница» при создании мира'
$pageWorld.Controls.Add($lblWorldTitle)

$lblWorldSub = New-Object System.Windows.Forms.Label
$lblWorldSub.Location = New-Object System.Drawing.Point(20, 40)
$lblWorldSub.Size = New-Object System.Drawing.Size(660, 20)
$lblWorldSub.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblWorldSub.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblWorldSub.BackColor = [System.Drawing.Color]::Transparent
$lblWorldSub.Text = 'Файл: Zomboid\Server\' + $serverName + '_SandboxVars.lua. Изменения применяются после перезапуска сервера.'
$pageWorld.Controls.Add($lblWorldSub)

$worldScroll = New-Object System.Windows.Forms.Panel
$worldScroll.Location = New-Object System.Drawing.Point(20, 66)
$worldScroll.Size = New-Object System.Drawing.Size(660, 344)
$worldScroll.Anchor = 'Top,Bottom,Left,Right'
$worldScroll.AutoScroll = $true
$worldScroll.BackColor = [System.Drawing.Color]::FromArgb(10, 38, 66)
$pageWorld.Controls.Add($worldScroll)

$script:worldPanel = $worldScroll
$script:worldControls = @{}
$worldTip = New-Object System.Windows.Forms.ToolTip
$worldTip.AutoPopDelay = 12000
$worldTip.InitialDelay = 300
$worldTip.ReshowDelay = 100

for ($wi = 0; $wi -lt $script:worldDefs.Count; $wi++) {
    $wd = $script:worldDefs[$wi]
    $rowY = 8 + $wi * 32
    $wl = New-Object System.Windows.Forms.Label
    $wl.Location = New-Object System.Drawing.Point(10, [int]($rowY + 3))
    $wl.Size = New-Object System.Drawing.Size(318, 22)
    $wl.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $wl.ForeColor = [System.Drawing.Color]::FromArgb(224, 240, 252)
    $wl.BackColor = [System.Drawing.Color]::FromArgb(10, 38, 66)
    $wl.Text = $wd.Label
    $worldScroll.Controls.Add($wl)
    if ($wd.Hint) { $worldTip.SetToolTip($wl, $wd.Hint) }
    if ($wd.Type -eq 'bool') {
        $wc = New-Object System.Windows.Forms.CheckBox
        $wc.Location = New-Object System.Drawing.Point(336, [int]($rowY + 2))
        $wc.Size = New-Object System.Drawing.Size(40, 22)
        $wc.BackColor = [System.Drawing.Color]::FromArgb(10, 38, 66)
        $wc.ForeColor = [System.Drawing.Color]::White
        $wc.FlatStyle = 'Flat'
    } elseif ($wd.Type -eq 'enum') {
        $wc = New-Object System.Windows.Forms.ComboBox
        $wc.Location = New-Object System.Drawing.Point(336, [int]($rowY - 1))
        $wc.Size = New-Object System.Drawing.Size(292, 24)
        $wc.DropDownStyle = 'DropDownList'
        $wc.BackColor = [System.Drawing.Color]::FromArgb(22, 68, 108)
        $wc.ForeColor = [System.Drawing.Color]::White
        $wc.FlatStyle = 'Flat'
        for ($oi = 0; $oi -lt $wd.Options.Count; $oi++) {
            [void]$wc.Items.Add(('{0} — {1}' -f ($oi + 1), $wd.Options[$oi]))
        }
    } else {
        $wc = New-Object System.Windows.Forms.TextBox
        $wc.Location = New-Object System.Drawing.Point(336, [int]($rowY + 1))
        $wc.Size = New-Object System.Drawing.Size(120, 24)
        $wc.BackColor = [System.Drawing.Color]::FromArgb(10, 40, 70)
        $wc.ForeColor = [System.Drawing.Color]::White
        $wc.BorderStyle = 'FixedSingle'
    }
    $worldScroll.Controls.Add($wc)
    if ($wd.Hint) { $worldTip.SetToolTip($wc, $wd.Hint) }
    $script:worldControls[$wd.Path] = $wc
}

$lblServerWorld = New-Object System.Windows.Forms.Label
$lblServerWorld.Location = New-Object System.Drawing.Point(20, 414)
$lblServerWorld.Size = New-Object System.Drawing.Size(660, 18)
$lblServerWorld.Anchor = 'Bottom,Left,Right'
$lblServerWorld.Font = New-Object System.Drawing.Font('Segoe UI', 8)
$lblServerWorld.ForeColor = [System.Drawing.Color]::FromArgb(200, 232, 250)
$lblServerWorld.BackColor = [System.Drawing.Color]::Transparent
$lblServerWorld.AutoEllipsis = $true
$lblServerWorld.Text = ''
$pageWorld.Controls.Add($lblServerWorld)

$btnWorldBackup = New-Object PzUI.AeroButton
$btnWorldBackup.Location = New-Object System.Drawing.Point(20, 436)
$btnWorldBackup.Size = New-Object System.Drawing.Size(170, 30)
$btnWorldBackup.Anchor = 'Bottom,Left'
$btnWorldBackup.Text = 'Бэкап мира (zip)'
Set-AeroButton $btnWorldBackup ([System.Drawing.Color]::FromArgb(44, 126, 186))
$btnWorldBackup.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
$pageWorld.Controls.Add($btnWorldBackup)

$btnWorldDelete = New-Object PzUI.AeroButton
$btnWorldDelete.Location = New-Object System.Drawing.Point(200, 436)
$btnWorldDelete.Size = New-Object System.Drawing.Size(170, 30)
$btnWorldDelete.Anchor = 'Bottom,Left'
$btnWorldDelete.Text = 'Удалить мир'
Set-AeroButton $btnWorldDelete ([System.Drawing.Color]::FromArgb(152, 58, 58))
$btnWorldDelete.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
$pageWorld.Controls.Add($btnWorldDelete)

$btnWorldNew = New-Object PzUI.AeroButton
$btnWorldNew.Location = New-Object System.Drawing.Point(380, 436)
$btnWorldNew.Size = New-Object System.Drawing.Size(300, 30)
$btnWorldNew.Anchor = 'Bottom,Left'
$btnWorldNew.Text = 'Новый мир (бэкап, удалить и перезапустить)'
Set-AeroButton $btnWorldNew ([System.Drawing.Color]::FromArgb(150, 92, 42))
$btnWorldNew.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Bold)
$pageWorld.Controls.Add($btnWorldNew)

$btnWorldSave = New-Object PzUI.AeroButton
$btnWorldSave.Location = New-Object System.Drawing.Point(20, 474)
$btnWorldSave.Size = New-Object System.Drawing.Size(170, 30)
$btnWorldSave.Anchor = 'Bottom,Left'
$btnWorldSave.Text = 'Сохранить в файл'
Set-AeroButton $btnWorldSave ([System.Drawing.Color]::FromArgb(38, 140, 78))
$pageWorld.Controls.Add($btnWorldSave)

$btnWorldReload = New-Object PzUI.AeroButton
$btnWorldReload.Location = New-Object System.Drawing.Point(200, 474)
$btnWorldReload.Size = New-Object System.Drawing.Size(170, 30)
$btnWorldReload.Anchor = 'Bottom,Left'
$btnWorldReload.Text = 'Перечитать из файла'
Set-AeroButton $btnWorldReload ([System.Drawing.Color]::FromArgb(44, 126, 186))
$pageWorld.Controls.Add($btnWorldReload)

$btnWorldDefaults = New-Object PzUI.AeroButton
$btnWorldDefaults.Location = New-Object System.Drawing.Point(380, 474)
$btnWorldDefaults.Size = New-Object System.Drawing.Size(170, 30)
$btnWorldDefaults.Anchor = 'Bottom,Left'
$btnWorldDefaults.Text = 'Вернуть стандарт'
Set-AeroButton $btnWorldDefaults ([System.Drawing.Color]::FromArgb(152, 58, 58))
$pageWorld.Controls.Add($btnWorldDefaults)

$lblWorldStatus = New-Object System.Windows.Forms.Label
$lblWorldStatus.Location = New-Object System.Drawing.Point(20, 514)
$lblWorldStatus.Size = New-Object System.Drawing.Size(660, 18)
$lblWorldStatus.Anchor = 'Bottom,Left,Right'
$lblWorldStatus.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblWorldStatus.BackColor = [System.Drawing.Color]::Transparent
$lblWorldStatus.Text = ''
$pageWorld.Controls.Add($lblWorldStatus)

function Get-WorldLuaLiteral($wd, $val) {
    if ($wd.Type -eq 'bool') {
        if ($val) { return 'true' } else { return 'false' }
    }
    if ($wd.Type -eq 'enum' -or $wd.Type -eq 'int') { return ([string][int]$val) }
    $d = [double]$val
    return $d.ToString('0.################', [System.Globalization.CultureInfo]::InvariantCulture)
}

function ConvertFrom-WorldLuaLiteral([string]$text) {
    if ($null -eq $text) { return $null }
    $t = $text.Trim().TrimEnd(',').Trim()
    if ($t -eq 'true') { return $true }
    if ($t -eq 'false') { return $false }
    $d = 0.0
    if ([double]::TryParse($t, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return $null
}

function Parse-WorldFile([string[]]$lines) {
    $map = @{}
    $tables = @{}
    $stack = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $raw = $lines[$i]
        $comment = ''
        if ($raw -match '--(.*)$') { $comment = '  --' + $matches[1] }
        $clean = ($raw -replace '--.*$', '').Trim()
        if ($clean -eq '') { continue }
        if ($clean -match '^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*\{\s*$') {
            $tname = $matches[1]
            $eff = @($stack | Where-Object { $_ -ne 'SandboxVars' })
            if ($tname -eq 'SandboxVars' -and $stack.Count -eq 0) {
                $path = ''
            } elseif ($eff.Count -gt 0) {
                $path = ($eff -join '.') + '.' + $tname
            } else {
                $path = $tname
            }
            $tables[$path] = @{ Open = $i; Close = -1 }
            $stack.Add($tname)
            continue
        }
        if ($clean -match '^\}\s*,?\s*$') {
            if ($stack.Count -gt 0) {
                $eff = @($stack | Where-Object { $_ -ne 'SandboxVars' })
                $path = $eff -join '.'
                if ($tables.ContainsKey($path)) { $tables[$path].Close = $i }
                $stack.RemoveAt($stack.Count - 1)
            }
            continue
        }
        if ($clean -match '^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$') {
            $name = $matches[1]
            $val = $matches[2].Trim()
            if ($val.EndsWith(',')) { $val = $val.Substring(0, $val.Length - 1).Trim() }
            $eff = @($stack | Where-Object { $_ -ne 'SandboxVars' })
            $path = if ($eff.Count -gt 0) { ($eff -join '.') + '.' + $name } else { $name }
            $map[$path] = @{ Line = $i; Value = $val; Comment = $comment }
        }
    }
    return @{ Map = $map; Tables = $tables }
}

function Set-WorldUiFromValues($values) {
    foreach ($wd in $script:worldDefs) {
        $wc = $script:worldControls[$wd.Path]
        if (-not $wc) { continue }
        $v = $null
        if ($values.ContainsKey($wd.Path)) { $v = $values[$wd.Path] }
        if ($null -eq $v) {
            if ($wd.Type -eq 'bool') { $v = ($wd.Def -eq 'true') }
            elseif ($wd.Type -eq 'enum' -or $wd.Type -eq 'int') { $v = [int]$wd.Def }
            else { $v = [double]::Parse($wd.Def, [System.Globalization.CultureInfo]::InvariantCulture) }
        }
        if ($wd.Type -eq 'bool') {
            $wc.Checked = [bool]$v
        } elseif ($wd.Type -eq 'enum') {
            $idx = [int]$v - 1
            if ($idx -lt 0) { $idx = 0 }
            if ($idx -ge $wc.Items.Count) { $idx = $wc.Items.Count - 1 }
            $wc.SelectedIndex = $idx
        } else {
            if ($v -is [double]) { $wc.Text = ([double]$v).ToString('0.################', [System.Globalization.CultureInfo]::InvariantCulture) }
            else { $wc.Text = [string]$v }
        }
    }
}

function Get-WorldUiValues {
    $vals = @{}
    foreach ($wd in $script:worldDefs) {
        $wc = $script:worldControls[$wd.Path]
        if (-not $wc) { continue }
        if ($wd.Type -eq 'bool') {
            $vals[$wd.Path] = [bool]$wc.Checked
        } elseif ($wd.Type -eq 'enum') {
            $sel = [int]$wc.SelectedIndex
            if ($sel -lt 0) { $sel = [int]$wd.Def - 1 }
            $vals[$wd.Path] = $sel + 1
        } else {
            $raw = ([string]$wc.Text).Trim().Replace(',', '.')
            $d = 0.0
            if (-not [double]::TryParse($raw, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) {
                Show-CmdInfo ("Не число: '{0}' у настройки «{1}»." -f $wc.Text, $wd.Label)
                return $null
            }
            if ($wd.Min -ne $null -and $d -lt [double]$wd.Min) {
                Show-CmdInfo ("«{0}»: минимум {1}, введено {2}." -f $wd.Label, $wd.Min, $d)
                return $null
            }
            if ($wd.Max -ne $null -and $d -gt [double]$wd.Max) {
                Show-CmdInfo ("«{0}»: максимум {1}, введено {2}." -f $wd.Label, $wd.Max, $d)
                return $null
            }
            if ($wd.Type -eq 'int') {
                if ($d -ne [Math]::Floor($d)) {
                    Show-CmdInfo ("«{0}»: нужно целое число." -f $wd.Label)
                    return $null
                }
                $vals[$wd.Path] = [int]$d
            } else {
                $vals[$wd.Path] = $d
            }
        }
    }
    return $vals
}

function Load-WorldFileToUi {
    if (-not (Test-Path -LiteralPath $script:worldFile)) {
        Set-WorldUiFromValues @{}
        $lblWorldStatus.Text = 'Файл ещё не создан — показаны стандартные значения. Нажми «Сохранить в файл», чтобы создать.'
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
        return
    }
    try {
        $lines = @(Get-Content -LiteralPath $script:worldFile -Encoding UTF8)
        $parsed = Parse-WorldFile $lines
        $vals = @{}
        foreach ($kv in $parsed.Map.GetEnumerator()) {
            $conv = ConvertFrom-WorldLuaLiteral $kv.Value.Value
            if ($null -ne $conv) { $vals[$kv.Key] = $conv }
        }
        Set-WorldUiFromValues $vals
        $lblWorldStatus.Text = 'Загружено из файла: ' + (Get-Date).ToString('HH:mm:ss')
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(170, 200, 230)
    } catch {
        $lblWorldStatus.Text = 'Не удалось прочитать файл: ' + $_.Exception.Message
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 100)
    }
}

function Save-WorldFileFromUi {
    $vals = Get-WorldUiValues
    if ($null -eq $vals) { return }
    $lines = @()
    $exists = Test-Path -LiteralPath $script:worldFile
    if ($exists) {
        $lines = @(Get-Content -LiteralPath $script:worldFile -Encoding UTF8)
    } else {
        $preset = $null
        try {
            if ($game) {
                $presetPath = Join-Path $game 'media\lua\shared\Sandbox\Apocalypse.lua'
                if (Test-Path -LiteralPath $presetPath) { $preset = @(Get-Content -LiteralPath $presetPath -Encoding UTF8) }
            }
        } catch { $preset = $null }
        if ($preset -and $preset.Count -gt 0) {
            $preset[0] = 'SandboxVars = {'
            for ($pi = 0; $pi -lt $preset.Count; $pi++) {
                if ($preset[$pi] -match '^\s*Version\s*=\s*6\s*,') { $preset[$pi] = '    VERSION = 6,'; break }
            }
            $lines = $preset
        } else {
            $lines = @('SandboxVars = {', '    VERSION = 6,', '}')
        }
    }
    $parsed = Parse-WorldFile $lines
    $map = $parsed.Map
    $tables = $parsed.Tables
    $newLines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $lines) { $newLines.Add($l) }
    $missing = @()
    foreach ($wd in $script:worldDefs) {
        $formatted = Get-WorldLuaLiteral $wd $vals[$wd.Path]
        if ($map.ContainsKey($wd.Path)) {
            $li = $map[$wd.Path].Line
            $orig = $newLines[$li]
            $indent = ''
            if ($orig -match '^(\s*)') { $indent = $matches[1] }
            if (-not $indent) {
                $depth = ([regex]::Matches($wd.Path, '\.')).Count
                $indent = (' ' * (4 + 4 * $depth))
            }
            $leaf = ($wd.Path -split '\.')[-1]
            $newLines[$li] = ('{0}{1} = {2},{3}' -f $indent, $leaf, $formatted, $map[$wd.Path].Comment)
        } else {
            $missing += @{ Def = $wd; Formatted = $formatted }
        }
    }
    if ($missing.Count -gt 0) {
        $byTable = @{}
        foreach ($m in $missing) {
            $parts = $m.Def.Path -split '\.'
            $leaf = $parts[-1]
            $parent = if ($parts.Count -gt 1) { ($parts[0..($parts.Count - 2)] -join '.') } else { '' }
            if (-not $byTable.ContainsKey($parent)) { $byTable[$parent] = New-Object System.Collections.ArrayList }
            [void]$byTable[$parent].Add(@{ Leaf = $leaf; Formatted = $m.Formatted })
        }
        $topClose = -1
        for ($i = $newLines.Count - 1; $i -ge 0; $i--) {
            if ($newLines[$i].Trim() -eq '}') { $topClose = $i; break }
        }
        if ($topClose -lt 0) {
            $newLines.Add('}')
            $topClose = $newLines.Count - 1
        }
        $inserts = @()
        foreach ($parent in $byTable.Keys) {
            if ($parent -eq '') {
                $blockLines = @()
                foreach ($it in $byTable[$parent]) { $blockLines += ('    {0} = {1},' -f $it.Leaf, $it.Formatted) }
                $at = $topClose
                $inserts += @{ Index = $at; Lines = $blockLines }
            } elseif ($tables.ContainsKey($parent) -and $tables[$parent].Close -ge 0) {
                $closeIdx = $tables[$parent].Close
                $indent = '        '
                if ($closeIdx -ge 0 -and $newLines[$closeIdx] -match '^(\s*)') {
                    $cl = $matches[1]
                    if ($cl -ne '') { $indent = $cl + '    ' }
                }
                $blockLines = @()
                foreach ($it in $byTable[$parent]) { $blockLines += ('{0}{1} = {2},' -f $indent, $it.Leaf, $it.Formatted) }
                $inserts += @{ Index = $closeIdx; Lines = $blockLines }
            } else {
                $tblName = ($parent -split '\.')[-1]
                $blockLines = @('', ('    {0} = {{' -f $tblName))
                foreach ($it in $byTable[$parent]) { $blockLines += ('        {0} = {1},' -f $it.Leaf, $it.Formatted) }
                $blockLines += '    },'
                $inserts += @{ Index = $topClose; Lines = $blockLines }
            }
        }
        $inserts = @($inserts | Sort-Object { $_.Index } -Descending)
        foreach ($ins in $inserts) {
            $idx = [Math]::Min([Math]::Max(0, $ins.Index), $newLines.Count)
            $newLines.InsertRange($idx, [string[]]$ins.Lines)
        }
    }
    try {
        $dir = Split-Path -Parent $script:worldFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:worldFile, (($newLines -join "`r`n") + "`r`n"), $utf8NoBom)
        $lblWorldStatus.Text = 'Сохранено: ' + (Get-Date).ToString('HH:mm:ss') + '  (' + $script:worldFile + ')'
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
        if ($script:started -and -not $script:stopping) {
            Show-CmdInfo 'Файл сохранён. Чтобы настройки мира применились, сохрани и останови сервер («Сохранить и остановить»), затем запусти его заново.'
        }
    } catch {
        $lblWorldStatus.Text = 'Ошибка сохранения: ' + $_.Exception.Message
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 100)
    }
}

$btnWorldSave.Add_Click({ Save-WorldFileFromUi })
$btnWorldReload.Add_Click({ Load-WorldFileToUi })
$btnWorldDefaults.Add_Click({
    Set-WorldUiFromValues @{}
    $lblWorldStatus.Text = 'Показаны стандартные значения (ещё не сохранены).'
    $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
})

# ---------- мир сервера: бэкап / удалить / новый мир ----------
# Сервер хранит мир здесь (подтверждено логом сервера:
# WorldDictionary: Zomboid\Saves\Multiplayer\<serverName>\...).
# Там же players.db — персонажи игроков.
$script:serverWorldDir = Join-Path $env:USERPROFILE ("Zomboid\Saves\Multiplayer\{0}" -f $serverName)
$script:manualBackupDir = Join-Path $env:USERPROFILE 'Zomboid\backups\manual'

function Get-WorldDirSizeMb {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) { return -1 }
    $sum = (Get-ChildItem -LiteralPath $script:serverWorldDir -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($null -eq $sum) { $sum = 0 }
    return [Math]::Round($sum / 1MB, 1)
}

function Update-WorldServerInfo {
    if (-not $lblServerWorld) { return }
    if (Test-Path -LiteralPath $script:serverWorldDir) {
        $mb = Get-WorldDirSizeMb
        $lblServerWorld.Text = "Мир сервера: $($script:serverWorldDir)  ($mb МБ, вместе с персонажами)"
    } else {
        $lblServerWorld.Text = "Мира сервера ещё нет: $($script:serverWorldDir)"
    }
}

function Assert-ServerStoppedForWorld([string]$action) {
    if (-not $script:proc.HasExited -and -not $script:stopping) {
        Show-CmdInfo ("Сервер ещё работает. Сначала нажми «Сохранить и остановить» на вкладке «Сервер», потом уже {0}." -f $action)
        return $false
    }
    if ($script:stopping -and -not $script:proc.HasExited) {
        Show-CmdInfo 'Сервер ещё сохраняется и останавливается — подожди пару секунд и попробуй снова.'
        return $false
    }
    return $true
}

function Backup-ServerWorld {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) {
        Show-CmdInfo "Мира сервера нет — бэкапить нечего:`r`n$($script:serverWorldDir)"
        return $null
    }
    try {
        if (-not (Test-Path -LiteralPath $script:manualBackupDir)) { New-Item -ItemType Directory -Force -Path $script:manualBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $zip = Join-Path $script:manualBackupDir ("{0}_world_{1}.zip" -f $serverName, $stamp)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($script:serverWorldDir, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        return $zip
    } catch {
        Show-CmdInfo ('Не удалось сделать бэкап мира: ' + $_.Exception.Message)
        return $null
    }
}

function Remove-ServerWorldFiles {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) { return $true }
    try {
        Remove-Item -LiteralPath $script:serverWorldDir -Recurse -Force -ErrorAction Stop
        return $true
    } catch {
        Show-CmdInfo ('Не удалось удалить мир: ' + $_.Exception.Message + "`r`nПроверь, что сервер остановлен и файлы не открыты в другой программе.")
        return $false
    }
}

function Start-LauncherRestart {
    $psArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $script:launcherSelf)
    if ($ConfigFile) { $psArgs += @('-ConfigFile', $ConfigFile) }
    $argStr = ($psArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argStr -WorkingDirectory $scriptDir | Out-Null
}

$btnWorldBackup.Add_Click({
    if (-not (Assert-ServerStoppedForWorld 'делать бэкап')) { return }
    $zip = Backup-ServerWorld
    if ($zip) {
        $lblWorldStatus.Text = 'Бэкап мира: ' + $zip
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
        Update-WorldServerInfo
    }
})

$btnWorldDelete.Add_Click({
    if (-not (Assert-ServerStoppedForWorld 'удалять мир')) { return }
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) {
        Show-CmdInfo "Мира сервера и так нет:`r`n$($script:serverWorldDir)"
        Update-WorldServerInfo
        return
    }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "Удалить мир сервера вместе с персонажами?`r`n$($script:serverWorldDir)`r`n`r`nЭто НЕОБРАТИМО (бэкап можно сделать кнопкой «Бэкап мира»).", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    if (Remove-ServerWorldFiles) {
        $lblWorldStatus.Text = 'Мир сервера удалён: ' + (Get-Date).ToString('HH:mm:ss') + '. При следующем запуске сервер создаст новый мир.'
        $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
        Update-WorldServerInfo
    }
})

$btnWorldNew.Add_Click({
    if (-not (Assert-ServerStoppedForWorld 'создавать новый мир')) { return }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "Создать новый мир?`r`n`r`nСначала сделаю бэкап старого мира в Zomboid\backups\manual, потом удалю мир и перезапущу лаунчер — сервер создаст новый мир с текущими настройками.", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    if (Test-Path -LiteralPath $script:serverWorldDir) {
        $zip = Backup-ServerWorld
        if (-not $zip) { return }
        if (-not (Remove-ServerWorldFiles)) { return }
        $lblWorldStatus.Text = 'Старый мир в бэкапе: ' + $zip
    }
    $lblWorldStatus.Text = 'Перезапускаю лаунчер для нового мира...'
    $lblWorldStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
    try { Start-LauncherRestart } catch { Show-CmdInfo ('Не удалось перезапустить лаунчер: ' + $_.Exception.Message); return }
    $form.Close()
})

Update-WorldServerInfo

# ---------- вкладка «Бэкапы»: восстановление и вечные копии ----------
# Автобэкапы сервера лежат в Zomboid\backups\period (их ротирует сам сервер),
# ручные из лаунчера — в Zomboid\backups\manual,
# вечные — в Zomboid\backups\keep (система их не удаляет).
$script:autoBackupDir   = Join-Path $env:USERPROFILE 'Zomboid\backups\period'
$script:keepBackupDir   = Join-Path $env:USERPROFILE 'Zomboid\backups\keep'
$script:backupsRootDir  = Join-Path $env:USERPROFILE 'Zomboid\backups'
$script:backupItems     = @()

$lblBkTitle = New-Object System.Windows.Forms.Label
$lblBkTitle.Location = New-Object System.Drawing.Point(20, 12)
$lblBkTitle.Size = New-Object System.Drawing.Size(660, 24)
$lblBkTitle.Anchor = 'Top,Left,Right'
$lblBkTitle.Font = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)
$lblBkTitle.ForeColor = [System.Drawing.Color]::White
$lblBkTitle.BackColor = [System.Drawing.Color]::Transparent
$lblBkTitle.Text = 'Бэкапы мира — восстановление и вечные копии'
$pageBackups.Controls.Add($lblBkTitle)

$lblBkSub = New-Object System.Windows.Forms.Label
$lblBkSub.Location = New-Object System.Drawing.Point(20, 38)
$lblBkSub.Size = New-Object System.Drawing.Size(660, 20)
$lblBkSub.Anchor = 'Top,Left,Right'
$lblBkSub.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblBkSub.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblBkSub.BackColor = [System.Drawing.Color]::Transparent
$lblBkSub.AutoEllipsis = $true
$lblBkSub.Text = 'Авто — сервер ротирует сам; ручные и вечные — твои, система их не удаляет. Восстановление — при остановленном сервере.'
$pageBackups.Controls.Add($lblBkSub)

$bkList = New-Object PzUI.AeroList
$bkList.Location = New-Object System.Drawing.Point(20, 64)
$bkList.Size = New-Object System.Drawing.Size(660, 366)
$bkList.Anchor = 'Top,Bottom,Left,Right'
$bkList.EmptyText = 'Бэкапов пока нет. Нажми «Бэкап сейчас (навсегда)» или запусти сервер — появятся автобэкапы.'
$pageBackups.Controls.Add($bkList)
$script:bkList = $bkList

$btnBkRestore = New-Object PzUI.AeroButton
$btnBkRestore.Location = New-Object System.Drawing.Point(20, 440)
$btnBkRestore.Size = New-Object System.Drawing.Size(212, 36)
$btnBkRestore.Anchor = 'Bottom,Left'
$btnBkRestore.Text = 'Восстановить из бэкапа'
Set-AeroButton $btnBkRestore ([System.Drawing.Color]::FromArgb(44, 126, 186))
$pageBackups.Controls.Add($btnBkRestore)

$btnBkKeep = New-Object PzUI.AeroButton
$btnBkKeep.Location = New-Object System.Drawing.Point(244, 440)
$btnBkKeep.Size = New-Object System.Drawing.Size(212, 36)
$btnBkKeep.Anchor = 'Bottom,Left'
$btnBkKeep.Text = 'Закрепить навсегда'
Set-AeroButton $btnBkKeep ([System.Drawing.Color]::FromArgb(38, 140, 78))
$pageBackups.Controls.Add($btnBkKeep)

$btnBkNow = New-Object PzUI.AeroButton
$btnBkNow.Location = New-Object System.Drawing.Point(468, 440)
$btnBkNow.Size = New-Object System.Drawing.Size(212, 36)
$btnBkNow.Anchor = 'Bottom,Left'
$btnBkNow.Text = 'Бэкап сейчас (навсегда)'
Set-AeroButton $btnBkNow ([System.Drawing.Color]::FromArgb(38, 140, 78))
$pageBackups.Controls.Add($btnBkNow)

$btnBkRefresh = New-Object PzUI.AeroButton
$btnBkRefresh.Location = New-Object System.Drawing.Point(20, 484)
$btnBkRefresh.Size = New-Object System.Drawing.Size(212, 34)
$btnBkRefresh.Anchor = 'Bottom,Left'
$btnBkRefresh.Text = 'Обновить список'
Set-AeroButton $btnBkRefresh ([System.Drawing.Color]::FromArgb(44, 126, 186))
$pageBackups.Controls.Add($btnBkRefresh)

$btnBkFolder = New-Object PzUI.AeroButton
$btnBkFolder.Location = New-Object System.Drawing.Point(244, 484)
$btnBkFolder.Size = New-Object System.Drawing.Size(212, 34)
$btnBkFolder.Anchor = 'Bottom,Left'
$btnBkFolder.Text = 'Открыть папку бэкапов'
Set-AeroButton $btnBkFolder ([System.Drawing.Color]::FromArgb(44, 126, 186))
$pageBackups.Controls.Add($btnBkFolder)

$btnBkDelete = New-Object PzUI.AeroButton
$btnBkDelete.Location = New-Object System.Drawing.Point(468, 484)
$btnBkDelete.Size = New-Object System.Drawing.Size(212, 34)
$btnBkDelete.Anchor = 'Bottom,Left'
$btnBkDelete.Text = 'Удалить выбранный'
Set-AeroButton $btnBkDelete ([System.Drawing.Color]::FromArgb(152, 58, 58))
$pageBackups.Controls.Add($btnBkDelete)

$lblBkStatus = New-Object System.Windows.Forms.Label
$lblBkStatus.Location = New-Object System.Drawing.Point(20, 524)
$lblBkStatus.Size = New-Object System.Drawing.Size(660, 20)
$lblBkStatus.Anchor = 'Bottom,Left,Right'
$lblBkStatus.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
$lblBkStatus.BackColor = [System.Drawing.Color]::Transparent
$lblBkStatus.AutoEllipsis = $true
$lblBkStatus.Text = ''
$pageBackups.Controls.Add($lblBkStatus)

function Get-SelectedBackupItem {
    if (-not $script:bkList) { return $null }
    $i = $script:bkList.SelectedIndex
    if ($i -lt 0 -or $i -ge $script:backupItems.Count) { return $null }
    return $script:backupItems[$i]
}

function Update-BackupSelectedInfo {
    if (-not $lblBkStatus) { return }
    $it = Get-SelectedBackupItem
    if (-not $it) {
        if ($script:backupItems.Count -eq 0) {
            $lblBkStatus.Text = 'Бэкапов пока нет. Нажми «Бэкап сейчас (навсегда)» — или запусти сервер, и появятся автобэкапы.'
        } else {
            $lblBkStatus.Text = 'Выбери бэкап в списке.'
        }
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
        return
    }
    switch ($it.Kind) {
        'auto'   { $lblBkStatus.Text = "Автобэкап сервера (Zomboid\backups\period). Сервер хранит последние $backupsCount шт. и сам удаляет старые." }
        'manual' { $lblBkStatus.Text = 'Ручной бэкап (Zomboid\backups\manual). Сам не удаляется, но его можно стереть кнопкой «Удалить выбранный».' }
        'keep'   { $lblBkStatus.Text = 'ВЕЧНЫЙ бэкап (Zomboid\backups\keep). Хранится, пока сам не удалишь.' }
    }
    $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
}

function Update-BackupsList {
    if (-not $script:bkList) { return }
    $items = New-Object System.Collections.ArrayList
    $sources = @(
        @{ Dir = $script:autoBackupDir;   Kind = 'auto';   Accent = [System.Drawing.Color]::FromArgb(74, 170, 240) },
        @{ Dir = $script:manualBackupDir; Kind = 'manual'; Accent = [System.Drawing.Color]::FromArgb(84, 205, 150) },
        @{ Dir = $script:keepBackupDir;   Kind = 'keep';   Accent = [System.Drawing.Color]::FromArgb(250, 205, 92) }
    )
    foreach ($src in $sources) {
        if (-not (Test-Path -LiteralPath $src.Dir)) { continue }
        $files = @(Get-ChildItem -LiteralPath $src.Dir -File -Filter '*.zip' -ErrorAction SilentlyContinue)
        foreach ($f in $files) {
            [void]$items.Add([pscustomobject]@{
                Path = $f.FullName; Name = $f.Name; Kind = $src.Kind; Accent = $src.Accent
                Time = $f.LastWriteTime; Size = $f.Length
            })
        }
    }
    $sorted = @($items | Sort-Object Time -Descending)
    $script:backupItems = $sorted
    $script:bkList.Clear()
    foreach ($it in $sorted) {
        $mb = [Math]::Round($it.Size / 1MB, 1)
        $kindTxt = switch ($it.Kind) { 'auto' { 'авто' } 'manual' { 'ручной' } 'keep' { 'ВЕЧНЫЙ' } }
        $meta = ('{0}  ·  {1} МБ  ·  {2}' -f $it.Time.ToString('dd.MM.yyyy HH:mm'), $mb, $kindTxt)
        $script:bkList.Add($it.Name, $meta, $it.Accent)
    }
    if ($sorted.Count -gt 0) { $script:bkList.SelectedIndex = 0 } else { Update-BackupSelectedInfo }
}

function Backup-ServerWorldKeep([string]$label) {
    if (-not (Test-Path -LiteralPath $script:serverWorldDir)) {
        Show-CmdInfo "Мира сервера нет — бэкапить нечего:`r`n$($script:serverWorldDir)"
        return $null
    }
    try {
        if (-not (Test-Path -LiteralPath $script:keepBackupDir)) { New-Item -ItemType Directory -Force -Path $script:keepBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $base = ''
        if ($label) { $base = ($label -replace '[^\p{L}\p{Nd}_\-]+', '_').Trim('_') }
        if (-not $base) { $base = "{0}_keep_{1}" -f $serverName, $stamp }
        if ($base -notmatch '\.zip$') { $base = $base + '.zip' }
        $zip = Join-Path $script:keepBackupDir $base
        $n = 1
        while (Test-Path -LiteralPath $zip) {
            $zip = Join-Path $script:keepBackupDir (([IO.Path]::GetFileNameWithoutExtension($base)) + "_$n.zip")
            $n++
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($script:serverWorldDir, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        return $zip
    } catch {
        Show-CmdInfo ('Не удалось сделать вечный бэкап: ' + $_.Exception.Message)
        return $null
    }
}

function Restore-ServerWorldFromZip([string]$zipPath) {
    $tmp = $null
    $old = $null
    $staged = $null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
        $tmp = Join-Path $env:TEMP ("pz_restore_{0}_{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $tmp)
        $src = $null
        $c1 = Join-Path $tmp ("Saves\Multiplayer\{0}" -f $serverName)
        $c2 = Join-Path $tmp ("Multiplayer\{0}" -f $serverName)
        if (Test-Path -LiteralPath $c1) { $src = $c1 }
        elseif (Test-Path -LiteralPath $c2) { $src = $c2 }
        else {
            $found = Get-ChildItem -LiteralPath $tmp -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $serverName } | Select-Object -First 1
            if ($found) { $src = $found.FullName }
            elseif (Test-Path -LiteralPath (Join-Path $tmp 'map')) { $src = $tmp }
        }
        if (-not $src) {
            Show-CmdInfo ("В архиве не найден мир сервера «{0}». Восстановление отменено." -f $serverName)
            return $false
        }
        $parent = Split-Path -Parent $script:serverWorldDir
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        $staged = Join-Path $parent (".restore_{0}_{1}" -f $stamp, ([guid]::NewGuid().ToString('N').Substring(0, 6)))
        Copy-Item -LiteralPath $src -Destination $staged -Recurse -Force
        if (Test-Path -LiteralPath $script:serverWorldDir) {
            $old = $script:serverWorldDir + ".old_$stamp"
            Move-Item -LiteralPath $script:serverWorldDir -Destination $old -Force
        }
        try {
            Move-Item -LiteralPath $staged -Destination $script:serverWorldDir -Force
        } catch {
            if ($old -and -not (Test-Path -LiteralPath $script:serverWorldDir)) {
                try { Move-Item -LiteralPath $old -Destination $script:serverWorldDir -Force } catch { }
            }
            throw
        }
        $staged = $null
        if ($old) { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
        return $true
    } catch {
        Show-CmdInfo ('Не удалось восстановить мир из бэкапа: ' + $_.Exception.Message + "`r`nПроверь, что сервер остановлен и архив не повреждён.")
        return $false
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
        if ($staged -and (Test-Path -LiteralPath $staged)) { Remove-Item -LiteralPath $staged -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

$script:bkList.Add_SelectionChanged({ Update-BackupSelectedInfo })

$btnBkRestore.Add_Click({
    if (-not (Assert-ServerStoppedForWorld 'восстанавливать мир из бэкапа')) { return }
    $it = Get-SelectedBackupItem
    if (-not $it) { Show-CmdInfo 'Выбери бэкап в списке.'; return }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "Восстановить мир из бэкапа?`r`n`r`n$($it.Name)`r`n$($it.Path)`r`n`r`nТекущий мир сначала сохранится в Zomboid\backups\manual, затем будет заменён содержимым архива (вместе с персонажами players.db).", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    if (Test-Path -LiteralPath $script:serverWorldDir) {
        $safety = Backup-ServerWorld
        if (-not $safety) { return }
    }
    if (Restore-ServerWorldFromZip $it.Path) {
        Update-BackupsList
        Update-WorldServerInfo
        $lblBkStatus.Text = "Мир восстановлен из «$($it.Name)» ($(Get-Date -Format HH:mm:ss)). Запусти сервер заново."
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
    }
})

$btnBkKeep.Add_Click({
    $it = Get-SelectedBackupItem
    if (-not $it) { Show-CmdInfo 'Выбери бэкап в списке.'; return }
    if ($it.Kind -eq 'keep') {
        $lblBkStatus.Text = 'Этот бэкап уже вечный — он лежит в Zomboid\backups\keep и не удаляется системой.'
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $script:keepBackupDir)) { New-Item -ItemType Directory -Force -Path $script:keepBackupDir | Out-Null }
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
        $base = [IO.Path]::GetFileNameWithoutExtension($it.Name)
        $dest = Join-Path $script:keepBackupDir ("{0}_keep_{1}.zip" -f $base, $stamp)
        Copy-Item -LiteralPath $it.Path -Destination $dest -Force
        Update-BackupsList
        for ($i = 0; $i -lt $script:backupItems.Count; $i++) {
            if ($script:backupItems[$i].Path -eq $dest) { $script:bkList.SelectedIndex = $i; break }
        }
        $lblBkStatus.Text = 'Закреплено навсегда: ' + $dest
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
    } catch {
        Show-CmdInfo ('Не удалось закрепить бэкап: ' + $_.Exception.Message)
    }
})

$btnBkNow.Add_Click({
    if (-not (Assert-ServerStoppedForWorld 'делать вечный бэкап')) { return }
    $stamp = (Get-Date).ToString('yyyy-MM-dd_HH-mm-ss')
    $defName = "{0}_keep_{1}" -f $serverName, $stamp
    $inp = Read-Prompt 'Вечный бэкап' "Название бэкапа (можно оставить как есть). Он сохранится в Zomboid\backups\keep и не будет удалён автоматически.`r`n`r`nСервер должен быть остановлен." $defName
    if (-not $inp) { return }
    $zip = Backup-ServerWorldKeep $inp
    if ($zip) {
        Update-BackupsList
        for ($i = 0; $i -lt $script:backupItems.Count; $i++) {
            if ($script:backupItems[$i].Path -eq $zip) { $script:bkList.SelectedIndex = $i; break }
        }
        $lblBkStatus.Text = 'Вечный бэкап создан: ' + $zip
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
    }
})

$btnBkRefresh.Add_Click({
    Update-BackupsList
    $lblBkStatus.Text = 'Список обновлён: ' + (Get-Date).ToString('HH:mm:ss') + "  (бэкапов: $($script:backupItems.Count))"
    $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(210, 232, 250)
})

$btnBkFolder.Add_Click({
    try {
        if (-not (Test-Path -LiteralPath $script:backupsRootDir)) { New-Item -ItemType Directory -Force -Path $script:backupsRootDir | Out-Null }
        Start-Process -FilePath 'explorer.exe' -ArgumentList $script:backupsRootDir | Out-Null
    } catch { Show-CmdInfo ('Не удалось открыть папку: ' + $_.Exception.Message) }
})

$btnBkDelete.Add_Click({
    $it = Get-SelectedBackupItem
    if (-not $it) { Show-CmdInfo 'Выбери бэкап в списке.'; return }
    if ($it.Kind -eq 'auto') {
        Show-CmdInfo ("Автобэкапы сервер хранит сам (последние $backupsCount шт.) и сам удаляет старые. Если этот нужен — нажми «Закрепить навсегда».")
        return
    }
    $r = [System.Windows.Forms.MessageBox]::Show($form, "Удалить бэкап?`r`n$($it.Path)`r`n`r`nЭто НЕОБРАТИМО.", 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    try {
        Remove-Item -LiteralPath $it.Path -Force -ErrorAction Stop
        Update-BackupsList
        $lblBkStatus.Text = 'Бэкап удалён: ' + $it.Name
        $lblBkStatus.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
    } catch {
        Show-CmdInfo ('Не удалось удалить бэкап: ' + $_.Exception.Message)
    }
})

Update-BackupsList

# ---------- переключение вкладок с анимацией ----------
$script:activeTab  = 'launch'
$script:tabOffset  = 56
$script:tabDuration = 340
$tabBtnLaunch.Tag = 'launch'
$tabBtnCmd.Tag    = 'commands'
$tabBtnWorld.Tag  = 'world'
$tabBtnBackups.Tag = 'backups'
$script:tabButtons = @{ launch = $tabBtnLaunch; commands = $tabBtnCmd; world = $tabBtnWorld; backups = $tabBtnBackups }
$script:tabPanels  = @{ launch = $pageLaunch; commands = $pageCommands; world = $pageWorld; backups = $pageBackups }
$script:tabX       = @{ launch = 16; commands = 170; world = 324; backups = 478 }

function Set-TabLook([string]$current) {
    foreach ($k in $script:tabButtons.Keys) {
        $b = $script:tabButtons[$k]
        if ($k -eq $current) {
            $b.BaseColor = $script:tabColorActive
            $b.ForeColor = $script:tabTextActive
        } else {
            $b.BaseColor = $script:tabColorIdle
            $b.ForeColor = $script:tabTextIdle
        }
    }
}

$script:tabAnim = $null
$script:tabAnimTimer = New-Object System.Windows.Forms.Timer
$script:tabAnimTimer.Interval = 15
$script:tabAnimTimer.Add_Tick({
    if (-not $script:tabAnim) { $script:tabAnimTimer.Stop(); return }
    $a = $script:tabAnim
    $p = [Math]::Min(1.0, $a.Sw.ElapsedMilliseconds / [double]$script:tabDuration)
    $eased = 1.0 - [Math]::Pow(1.0 - $p, 3.0)
    $a.Old.Left = [int][Math]::Round(-$script:tabOffset * $a.Dir * $eased)
    $a.New.Left = [int][Math]::Round($script:tabOffset * $a.Dir * (1.0 - $eased))
    $tabIndicator.Left = [int][Math]::Round($a.FromX + ($a.ToX - $a.FromX) * $eased)
    if ($p -ge 1.0) {
        $script:tabAnimTimer.Stop()
        $a.Old.Left = 0
        $a.Old.Visible = $false
        $a.New.Left = 0
        $a.New.Visible = $true
        $script:tabAnim = $null
        $tabBtnLaunch.Enabled = $true
        $tabBtnCmd.Enabled = $true
        $tabBtnWorld.Enabled = $true
        $tabBtnBackups.Enabled = $true
        Set-TabLook $script:activeTab
    }
})

function Switch-Tab([string]$name) {
    if ($name -eq $script:activeTab -or $script:tabAnimTimer.Enabled) { return }
    $old = $script:tabPanels[$script:activeTab]
    $new = $script:tabPanels[$name]
    $fromX = $script:tabX[$script:activeTab]
    $toX = $script:tabX[$name]
    $dir = if ($toX -gt $fromX) { 1 } else { -1 }
    $script:activeTab = $name
    Set-TabLook $name
    if ($name -eq 'world') { try { Load-WorldFileToUi } catch { }; try { Update-WorldServerInfo } catch { } }
    if ($name -eq 'backups') { try { Update-BackupsList } catch { } }
    if (-not $script:effectTabSlide) {
        $old.Visible = $false
        $old.Left = 0
        $new.Left = 0
        $new.Visible = $true
        $new.BringToFront()
        $tabIndicator.Left = $toX
        return
    }
    $tabBtnLaunch.Enabled = $false
    $tabBtnCmd.Enabled = $false
    $tabBtnWorld.Enabled = $false
    $tabBtnBackups.Enabled = $false
    $old.Visible = $true
    $new.Left = $script:tabOffset * $dir
    $new.Visible = $true
    $new.BringToFront()
    $script:tabAnim = @{
        Old = $old; New = $new; Dir = $dir; FromX = $fromX; ToX = $toX
        Sw = [System.Diagnostics.Stopwatch]::StartNew()
    }
    $script:tabAnimTimer.Start()
}

$tabBtnLaunch.Add_Click({ Switch-Tab 'launch' })
$tabBtnCmd.Add_Click({ Switch-Tab 'commands' })
$tabBtnWorld.Add_Click({ Switch-Tab 'world' })
$tabBtnBackups.Add_Click({ Switch-Tab 'backups' })
foreach ($k in @('launch', 'commands', 'world', 'backups')) {
    $tb = $script:tabButtons[$k]
    $tb.Add_MouseEnter({
        param($s, $e)
        if ($s.Tag -ne $script:activeTab) {
            $s.BaseColor = $script:tabColorHover
            $s.ForeColor = [System.Drawing.Color]::FromArgb(240, 248, 255)
        }
    })
    $tb.Add_MouseLeave({ param($s, $e) Set-TabLook $script:activeTab })
}
$form.KeyPreview = $true
$form.Add_KeyDown({
    param($s, $e)
    if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::Tab) {
        $e.SuppressKeyPress = $true
        $next = switch ($script:activeTab) {
            'launch'  { 'commands' }
            'commands' { 'world' }
            'world' { 'backups' }
            default   { 'launch' }
        }
        Switch-Tab $next
    }
})
Set-TabLook 'launch'
$tabIndicator.Left = $script:tabX.launch

$script:form     = $form
$script:btnSave  = $btnSave
$script:btnStop  = $btnStop
$script:timer    = $null
$script:saveSeen = $false
$script:quitAt   = $null
$script:lastAutoSaveAt = Get-Date

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 400
$timer.Add_Tick({
    try {
        foreach ($line in @(Get-NewLogLines)) { Update-ProgressFromLine $line }
        try { Apply-PlayersFromQuery } catch { }
        if ($script:started -and -not $script:stopping -and $script:activeTab -eq 'commands' -and -not $script:playersPending -and -not $script:collectingPlayers -and ((Get-Date) - $script:lastPlayersRefresh).TotalSeconds -ge 5) {
            [void](Request-PlayersList $true)
        }
        # Автосохранение: при autoSavePeriod > 0 включён встроенный
        # SaveWorldEveryMinutes в server.ini (сохраняет и мир, и игроков).
        # Дублирующую команду save не шлём.
        try {
            $bp = if ($backupsPeriod -gt 0) { "каждые $backupsPeriod мин" } else { 'выкл' }
            $lastB = if ($script:lastBackupAt) { $script:lastBackupAt.ToString('HH:mm:ss') } else { '—' }
            $autoTxt = if ($autoSavePeriod -gt 0) { "Автосейв (встроенный): $autoSavePeriod мин" } else { 'Автосейв: выкл' }
            $lblPort.Text = "Порт: UDP $port   (сервер: $serverName)    Бэкапы: $bp, посл.: $lastB    $autoTxt"
        } catch { }
        if ($script:stopping -and -not $script:quitSent -and -not $script:proc.HasExited) {
            $sinceSave = ((Get-Date) - $script:stopStart).TotalSeconds
            if ($script:saveSeen -or $sinceSave -ge 8) {
                $script:quitSent = $true
                $script:quitAt = Get-Date
                [void](Send-ServerCommand 'quit')
                $script:stageName = 'Остановка сервера...'
                $script:lastLine = 'Мир сохранён, отправляю команду quit...'
            }
        }
        if ($script:stopping -and $script:quitSent -and -not $script:proc.HasExited) {
            $wait = if ($script:started) { 60 } else { 15 }
            if (((Get-Date) - $script:quitAt).TotalSeconds -ge $wait) {
                $script:lastLine = 'Сервер не завершился сам — принудительное завершение.'
                try { $script:proc.Kill() } catch { }
            }
        }
        if ($script:proc.HasExited) {
            foreach ($line in @(Get-NewLogLines)) { Update-ProgressFromLine $line }
            if (-not $script:exitShown) {
                $script:exitShown = $true
                $timer.Stop()
                $code = $script:proc.ExitCode
                if ($script:started) {
                    if ($script:stopping) { $script:stageName = "Сервер сохранён и остановлен (код выхода $code)" }
                    else { $script:stageName = "Сервер остановлен (код выхода $code)" }
                    $script:progress = 100
                } else {
                    $script:stageName = "Сервер завершился с ошибкой (код выхода $code)"
                    $script:lastLine = "Лог запуска: $($script:stdoutLog)"
                }
                $btnSave.Enabled = $false
                $btnStop.Text = 'Закрыть'
                $btnStop.Enabled = $true
                if ($script:started -and $script:stopping) {
                    Show-ServerNotification 'Project Zomboid' 'Сервер сохранён и остановлен.'
                    Play-StopSound
                } elseif ($script:started) {
                    Show-ServerNotification 'Project Zomboid' 'Сервер остановлен.'
                }
                if ($script:closeOnExit) {
                    $script:closeOnExit = $false
                    $form.Close()
                }
            }
        }
        if ($script:stageRank -eq 8 -and $script:assetsStart -and -not $script:started) {
            $sec = ((Get-Date) - $script:assetsStart).TotalSeconds
            $est = 30 + 50 * (1 - [Math]::Exp(-$sec / 180.0))
            if ($est -gt $script:progress) { $script:progress = $est }
        }
        $pct = [int][Math]::Min(100, [Math]::Max(1, [Math]::Round($script:progress)))
        $barPct = $pct
        $script:barPct = $pct
        try {
            $pageLaunch.Percent = [float]$pct
            $pageLaunch.OuroOn = [bool]$script:effectOuroboros
            $pageLaunch.ShowPercent = [bool]$script:effectOuroboros
        } catch { }
        $bar.Invalidate()
        $suffix = if ($script:stageRank -eq 8) { ' ≈' } else { '' }
        $lblStage.Text = "$pct%$suffix  $($script:stageName)"
        $elapsed = (Get-Date) - $script:startTime
        $mem = 0
        try { $mem = [math]::Round((Get-Process -Id $script:proc.Id -ErrorAction Stop).WorkingSet64 / 1MB) } catch { }
        $total = [Math]::Max($script:totalMods, $script:modsLoaded.Count)
        $lblDetail.Text = ("Прошло: {0}    Моды: {1} / {2}    Память Java: {3} МБ" -f $elapsed.ToString('hh\:mm\:ss'), $script:modsLoaded.Count, $total, $mem)
        if ($script:stopping) {
            if ($script:proc.HasExited) {
                $lblHint.Text = 'Сервер сохранён и остановлен. Звук играет, пока не закроешь окно.'
                $lblHint.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
            } else {
                $lblHint.Text = 'Сохраняю мир и останавливаю сервер — не закрывай окно.'
                $lblHint.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
            }
        } elseif ($script:steamWarn -and -not $script:started) {
            $lblHint.Text = 'Steam из сервера НЕ запущен! Запусти Steam у хоста и перезапусти сервер.'
            $lblHint.ForeColor = [System.Drawing.Color]::FromArgb(255, 120, 100)
        } elseif ($script:started) {
            if ($serverPassword) {
                $lblHint.Text = "Сервер запаролен. Пароль для входа: $serverPassword"
            } else {
                $lblHint.Text = 'Сервер без пароля. Подключаться: порт из строки ниже.'
            }
            $lblHint.ForeColor = [System.Drawing.Color]::FromArgb(160, 220, 150)
        }
        if ($script:lastLine) {
            $lineShow = $script:lastLine
            if ($lineShow.Length -gt 120) { $lineShow = $lineShow.Substring($lineShow.Length - 120) }
            $lblLast.Text = "Последняя строка лога:`r`n$lineShow"
        }
    } catch { }
})
$script:timer = $timer
$timer.Start()

# ---------- анимация уробороса (вращение змея на экране загрузки) ----------
$script:ouroTimer = New-Object System.Windows.Forms.Timer
$script:ouroTimer.Interval = 33
$script:ouroSw = [System.Diagnostics.Stopwatch]::StartNew()
$script:ouroTimer.Add_Tick({
    try {
        if (-not $script:effectOuroboros) { return }
        if (-not $pageLaunch.Visible) { return }
        $dt = [float]$script:ouroSw.Elapsed.TotalSeconds
        $script:ouroSw.Restart()
        $pageLaunch.Phase = [float]($pageLaunch.Phase + $dt)
    } catch { }
})
$form.Add_Shown({
    $script:ouroSw.Restart()
    $script:ouroTimer.Start()
})
$form.Add_FormClosed({
    try { $script:ouroTimer.Stop() } catch { }
})

$btnSave.Add_Click({
    if ($script:proc.HasExited -or $script:stopping) { return }
    if (Send-ServerCommand 'save') {
        $script:saveSeen = $false
        $script:lastLine = 'Команда save отправлена серверу...'
        $btnSave.Text = 'Сохранено'
        $script:btnStop.Refresh()
        $script:saveBtnTimer = New-Object System.Windows.Forms.Timer
        $script:saveBtnTimer.Interval = 1000
        $script:saveBtnTimer.Add_Tick({
            $script:saveBtnTimer.Stop()
            $script:saveBtnTimer.Dispose()
            try { $script:btnSave.Text = 'Сохранить' } catch { }
        })
        $script:saveBtnTimer.Start()
    } else {
        [System.Windows.Forms.MessageBox]::Show($form, 'Не удалось отправить команду сохранения — сервер уже не работает.', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
})

$btnStop.Add_Click({
    if ($script:proc.HasExited) { $form.Close(); return }
    if ($script:stopping) { return }
    $r = [System.Windows.Forms.MessageBox]::Show($form, 'Сохранить мир и остановить сервер?', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($r -eq [System.Windows.Forms.DialogResult]::Yes) { Start-GracefulStop }
})

$form.Add_FormClosing({
    param($sender, $e)
    if (-not $script:proc.HasExited -and -not $script:stopping) {
        $r = [System.Windows.Forms.MessageBox]::Show($sender, 'Сервер ещё работает. Сохранить мир и остановить сервер?', 'Project Zomboid', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
            $e.Cancel = $true
            Start-GracefulStop
        } else {
            $e.Cancel = $true
        }
    } elseif ($script:stopping -and -not $script:proc.HasExited) {
        $e.Cancel = $true
    }
})

[void]$form.ShowDialog()
$timer.Stop()
$timer.Dispose()
if (-not $proc.HasExited) { try { $proc.Kill() } catch { } }
try { $script:outWriter.Flush(); $script:outWriter.Dispose() } catch { }
try { $script:errWriter.Flush(); $script:errWriter.Dispose() } catch { }

try { $proc.WaitForExit(5000) | Out-Null } catch { }
Stop-StopSound
if ($script:notify) { try { $script:notify.Visible = $false; $script:notify.Dispose() } catch { } }

Say ''
if ($script:started) {
    Say 'Server was stopped.' 'Yellow'
} else {
    Say "Server exited before start (code $($script:proc.ExitCode))." 'Red'
    Say "Startup log: $stdoutLog" 'DarkGray'
}
