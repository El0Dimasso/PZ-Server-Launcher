param(
    [int]$BasePort = 0,
    [string]$ConfigFile = '',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not $BasePort) {
    if (-not $ConfigFile) { $ConfigFile = Join-Path $scriptDir 'server-config.ini' }
    $BasePort = 16261
    if (Test-Path -LiteralPath $ConfigFile) {
        foreach ($line in (Get-Content -LiteralPath $ConfigFile -ErrorAction SilentlyContinue)) {
            if ($line -match '^\s*port\s*=\s*(\d+)') { $BasePort = [int]$matches[1] }
        }
    }
}

$ports = @($BasePort, ([int]$BasePort + 1), ([int]$BasePort + 2))
$portStrings = @($ports | ForEach-Object { "$_" })
$portList = $portStrings -join ','

function Test-Admin {
    try {
        return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

if (-not (Test-Admin) -and -not $DryRun) {
    Write-Host 'Нужны права администратора — сейчас появится окно UAC, нажми «Да».' -ForegroundColor Yellow
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -BasePort ' + $BasePort
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -Verb RunAs -PassThru -Wait
        exit $p.ExitCode
    } catch {
        Write-Host 'Не удалось получить права администратора.' -ForegroundColor Red
        Write-Host 'Нажми правой кнопкой по «Открыть порты.bat» -> «Запуск от имени администратора».' -ForegroundColor Yellow
        exit 1
    }
}

$rules = @(
    @{ Name = 'Project Zomboid Server UDP'; Proto = 'UDP' },
    @{ Name = 'Project Zomboid Server TCP'; Proto = 'TCP' }
)

foreach ($r in $rules) {
    if ($DryRun) {
        Write-Host ("[DryRun] удалить правило: " + $r.Name)
        Write-Host ("[DryRun] создать правило: " + $r.Name + " | " + $r.Proto + " | " + $portList + " | Any profile | Allow")
        continue
    }
    try {
        Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
        New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Action Allow -Protocol $r.Proto -LocalPort $portStrings -Profile Any -Enabled True -ErrorAction Stop | Out-Null
        Write-Host ("Открыто в брандмауэре: " + $r.Proto + " " + $portList) -ForegroundColor Green
    } catch {
        Write-Host ("Не удалось добавить правило " + $r.Proto + " " + $portList + ": " + $_.Exception.Message) -ForegroundColor Red
        exit 1
    }
}

Write-Host ''
Write-Host ("Готово. Порты: UDP и TCP " + $portList) -ForegroundColor Cyan
Write-Host 'Если сервер доступен через интернет (не через Radmin/VPN), пробрось эти же порты на роутере на IP компа-хоста.' -ForegroundColor Gray
exit 0
