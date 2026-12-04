# WashMyBelly CLI
# Port em PowerShell (linha de comando) do modulo "Wash My Belly" do OmniGet.
# Original: https://github.com/tonhowtf/omniget (GPL-3.0). Este port tambem e GPL-3.0.
#
# Uso:  WashMyBelly.cmd                 (menu interativo)
#       WashMyBelly.cmd -DryRun         (simula, nao altera nada)
#       WashMyBelly.cmd <comando>       (ver -Help)

[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Command = '',
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest = @(),
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$Help,
    [string]$StateDir = '',
    [string]$Lang = ''
)

# -StateDir: usado pelo get.ps1 (sessao temporaria, apagada ao fechar)
if ($StateDir) { $env:WMB_STATE = $StateDir }

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'lib\core.ps1')
foreach ($m in @('apps','clean','startup','tweaks','privacy','hosts','disk','power','monitor','security','packages','maintenance','game','perf')) {
    $f = Join-Path $here ("lib\$m.ps1")
    if (Test-Path -LiteralPath $f) { . $f }
}

Initialize-WmbLanguage $Lang
$WMB.DryRun = [bool]$DryRun
$WMB.Yes = [bool]$Yes
$host.UI.RawUI.WindowTitle = 'WashMyBelly CLI'

function Show-Help {
    Write-Host (T @'
WashMyBelly CLI - manutencao do Windows pela linha de comando

  WashMyBelly.cmd                    abre o menu
  WashMyBelly.cmd -DryRun            simula tudo (nao altera nada)
  WashMyBelly.cmd -Yes <comando>     responde "sim" a todas as confirmacoes

Comandos diretos:
  apps            desinstalador          clean        limpeza de arquivos
  startup         inicializacao          tweaks       ajustes do Windows
  privacy         privacidade            hosts        bloqueio de telemetria (hosts)
  disk            disco e espaco         power        energia
  monitor         estado do PC           security     verificacao de seguranca
  packages        atualizar programas    maintenance  reparos (SFC, DISM...)
  game            modo jogo              perf         FPS / desempenho
  history         historico e desfazer   info         sobre este PC
'@)
}

function Show-SystemInfo {
    Write-Title 'Este PC'
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $cs = Get-CimInstance Win32_ComputerSystem
        Write-Info ("Sistema: {0} ({1}) build {2}" -f $os.Caption, $os.OSArchitecture, $os.BuildNumber)
        Write-Info ("Computador: {0} {1}" -f $cs.Manufacturer, $cs.Model)
        Write-Info ("Memoria: {0}" -f (Format-Size ([double]$cs.TotalPhysicalMemory)))
    } catch {}
    Write-Info ("Administrador: " + $(if (Test-IsAdmin) { 'sim' } else { 'nao' }))
    $pm = @()
    foreach ($n in @('winget', 'scoop', 'choco')) { if (Find-Program $n) { $pm += $n } }
    Write-Info ("Gerenciadores de pacote: " + $(if ($pm) { $pm -join ', ' } else { 'nenhum' }))
    Write-Info ("Dados do WashMyBelly: " + $WMB.State)
    if ($WMB.DryRun) { Write-Warn 'Modo simulacao ligado.' }
    Wait-Key
}

function Invoke-WmbCommand([string]$Name) {
    $map = @{
        apps = 'Show-AppsMenu'; clean = 'Show-CleanMenu'; startup = 'Show-StartupMenu'; tweaks = 'Show-TweaksMenu'
        privacy = 'Show-PrivacyMenu'; hosts = 'Show-HostsMenu'; disk = 'Show-DiskMenu'; power = 'Show-PowerMenu'
        monitor = 'Show-MonitorMenu'; security = 'Show-SecurityMenu'; packages = 'Show-PackagesMenu'
        maintenance = 'Show-MaintenanceMenu'; game = 'Show-GameMenu'; perf = 'Show-PerfMenu'
        history = 'Show-Receipts'; info = 'Show-SystemInfo'; lang = 'Show-LanguageMenu'
    }
    $fn = $map[$Name.ToLower()]
    if (-not $fn) { Write-Err "Comando desconhecido: $Name"; Show-Help; return }
    if (-not (Get-Command $fn -ErrorAction SilentlyContinue)) { Write-Warn "O modulo '$Name' nao esta disponivel nesta copia."; return }
    & $fn
}

if ($Help) { Show-Help; return }

Clear-OldQuarantine

if ($Command) { Invoke-WmbCommand $Command; return }

while ($true) {
    $admin = Test-IsAdmin
    $title = 'WashMyBelly CLI ' + $WMB.Version + $(if ($admin) { '  ' + (T '[administrador]') } else { '' }) + $(if ($WMB.DryRun) { '  ' + (T '[SIMULACAO]') } else { '' }) + $(if ($WMB.Ephemeral) { '  ' + (T '[sessao temporaria]') } else { '' })
    $opts = @(
        @('apps', 'Apps', 'desinstalar programas, apps da Store e restos'),
        @('clean', 'Limpeza', 'arquivos temporarios, caches, duplicados, pastas vazias'),
        @('startup', 'Inicializacao', 'programas, servicos e tarefas que iniciam com o Windows'),
        @('tweaks', 'Ajustes', 'ajustes do Windows (Win11Debloat, WinUtil, Sophia)'),
        @('privacy', 'Privacidade', 'scripts do privacy.sexy'),
        @('hosts', 'Bloqueio de telemetria', 'arquivo hosts (WindowsSpyBlocker)'),
        @('disk', 'Disco', 'espaco, maiores pastas/arquivos, saude dos discos'),
        @('power', 'Energia', 'planos de energia, hibernacao, bateria'),
        @('monitor', 'Monitor', 'CPU, memoria, temperatura, processos'),
        @('security', 'Seguranca', 'Defender, firewall, UAC, BitLocker, atualizacoes'),
        @('packages', 'Atualizar programas', 'winget upgrade'),
        @('maintenance', 'Manutencao', 'SFC, DISM, DNS, cache de icones, Windows Update'),
        @('game', 'Modo jogo', 'Game Mode, Game Bar, GPU, prioridade'),
        @('perf', 'Desempenho em jogos', 'FPS com PresentMon'),
        @('history', 'Historico / desfazer', 'tudo que foi feito, com desfazer'),
        @('info', 'Sobre este PC', ''),
        @('lang', 'Idioma / Language', ((Get-WmbLanguages | Where-Object { $_.Id -eq $WMB.Lang }).Name))
    )
    if (-not $admin) { $opts += ,@('elevate', 'Reabrir como administrador', 'necessario para varias acoes') }
    $c = Show-Menu $title $opts 'Sair'
    if ($c -eq '0') { break }
    if ($c -eq 'elevate') {
        $a = @(); if ($WMB.DryRun) { $a += '-DryRun' }
        if (Restart-AsAdmin $a) { break }
        continue
    }
    try { Invoke-WmbCommand $c } catch { Write-Err ("Erro: " + $_.Exception.Message); Write-WmbLog ("ERRO " + $_.ScriptStackTrace); Wait-Key }
}
