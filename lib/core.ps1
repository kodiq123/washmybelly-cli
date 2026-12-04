# WashMyBelly CLI - base comum
# Port para PowerShell do modulo "Wash My Belly" do OmniGet (https://github.com/tonhowtf/omniget), GPL-3.0.

Set-StrictMode -Off
$ErrorActionPreference = 'Continue'

$script:WMB = [ordered]@{
    Version    = '1.0.0'
    Root       = Split-Path -Parent $PSScriptRoot
    Data       = Join-Path (Split-Path -Parent $PSScriptRoot) 'data'
    State      = if ($env:WMB_STATE) { $env:WMB_STATE } else { Join-Path $env:LOCALAPPDATA 'WashMyBelly' }
    Ephemeral  = [bool]$env:WMB_STATE
    DryRun     = $false
    Yes        = $false
    QuarantineDays = 7
}

foreach ($d in @($WMB.State, (Join-Path $WMB.State 'regbackup'), (Join-Path $WMB.State 'quarantine'), (Join-Path $WMB.State 'logs'))) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

# Sessao temporaria (get.ps1): mantem um arquivo travado enquanto este processo vive. O vigia do
# get.ps1 so apaga a pasta quando nenhum desses arquivos estiver mais travado (fechou/morreu).
if ($WMB.Ephemeral) {
    $lockDir = Join-Path $WMB.State 'locks'
    New-Item -ItemType Directory -Path $lockDir -Force | Out-Null
    try { $script:WmbLock = [IO.File]::Open((Join-Path $lockDir ("$PID.lock")), 'OpenOrCreate', 'ReadWrite', 'None') } catch {}
}

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# ---------------------------------------------------------------- idioma
# O codigo fica em portugues; lang\<id>.json traduz cada texto (chave = texto em portugues).
# Textos montados com variaveis usam modelos com {0}, {1}... na chave e na traducao.
# As funcoes de saida (Write-*, Show-Menu, Select-Items, Confirm-Wmb...) traduzem sozinhas.

$script:WmbI18n = @{ Lang = 'pt'; Exact = $null; Buckets = $null; Lead = @(); Memo = $null }

function New-CaseDict { return (New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)) }

# Le lang\<id>.json diferenciando maiusculas ("Ativo" e "ativo" sao chaves diferentes)
function Read-WmbLangFile([string]$Path) {
    Add-Type -AssemblyName System.Web.Extensions
    $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $js.MaxJsonLength = 64MB
    return $js.DeserializeObject([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8))
}

function Get-WmbLanguages {
    $list = @([pscustomobject]@{ Id = 'pt'; Name = 'Portugues (Brasil)' })
    foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $WMB.Root 'lang') -Filter '*.json' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -ne 'pt' -and $_.BaseName -notmatch '\.' } | Sort-Object Name)) {
        $name = $f.BaseName
        try { $j = Read-WmbLangFile $f.FullName; if ($j.ContainsKey('_name')) { $name = $j['_name'] } } catch {}
        $list += [pscustomobject]@{ Id = $f.BaseName; Name = $name }
    }
    return $list
}

$script:WmbOrigCulture = [Threading.Thread]::CurrentThread.CurrentCulture

function Set-WmbLanguage([string]$Lang) {
    # Numeros e datas no formato do idioma (7,4 GB em portugues; 7.4 GB em ingles)
    try {
        $cul = if (-not $Lang -or $Lang -eq 'pt') { $script:WmbOrigCulture } elseif ($Lang -eq 'en') { [Globalization.CultureInfo]::GetCultureInfo('en-US') } else { [Globalization.CultureInfo]::GetCultureInfo($Lang) }
        [Threading.Thread]::CurrentThread.CurrentCulture = $cul
    } catch {}
    $i = $script:WmbI18n
    $i.Lang = 'pt'; $i.Exact = New-CaseDict; $i.Buckets = New-CaseDict; $i.Lead = @(); $i.Memo = New-CaseDict
    if (-not $Lang) { $Lang = 'pt' }
    # Portugues: o codigo ja esta em portugues; lang\pt.json (se existir) so traduz os catalogos que vem em ingles.
    # Arquivos lang\<id>.<parte>.json (ex.: pt.privacy.json) complementam o principal.
    $dir = Join-Path $WMB.Root 'lang'
    $f = Join-Path $dir ("$Lang.json")
    if (-not (Test-Path -LiteralPath $f)) { $WMB.Lang = 'pt'; return }  # sem arquivo: tudo como esta no codigo
    $files = @($f) + @(Get-ChildItem -LiteralPath $dir -Filter ("$Lang.*.json") -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.FullName })
    $lead = New-Object System.Collections.Generic.List[object]
    foreach ($file in $files) {
    $j = Read-WmbLangFile $file
    foreach ($key in @($j.Keys)) {
        $p = @{ Name = [string]$key; Value = $j[$key] }
        if ($p.Name.StartsWith('_')) { continue }
        $i.Exact[$p.Name] = [string]$p.Value
        if ($p.Name -notmatch '\{\d+[^}]*\}') { continue }
        # modelos com pouco texto fixo (ex.: "{0} de {1}") so valem pela chave exata, via (T '...') -f
        if ((($p.Name -replace '\{\d+[^}]*\}', '') -replace '[^A-Za-z]', '').Length -lt 4) { continue }
        # modelo -> regex: o texto fixo literal, cada {n} vira um grupo
        $parts = [regex]::Split($p.Name, '(\{\d+[^}]*\})')
        $rx = '^'; $order = @()
        foreach ($part in $parts) {
            if ($part -match '^\{(\d+)[^}]*\}$') { $rx += '(.*?)'; $order += [int]$Matches[1] } else { $rx += [regex]::Escape($part) }
        }
        $t = [pscustomobject]@{ Rx = [regex]::new($rx + '$', [Text.RegularExpressions.RegexOptions]::Singleline); Order = $order; Target = [string]$p.Value; Len = ($p.Name -replace '\{\d+[^}]*\}', '').Length }
        if ($parts[0].Length -ge 2) {
            $k = $parts[0].Substring(0, 2)
            if (-not $i.Buckets.ContainsKey($k)) { $i.Buckets[$k] = New-Object System.Collections.Generic.List[object] }
            $i.Buckets[$k].Add($t)
        } else { $lead.Add($t) }
    }
    }
    foreach ($k in @($i.Buckets.Keys)) { $i.Buckets[$k] = @($i.Buckets[$k] | Sort-Object Len -Descending) }
    $i.Lead = @($lead | Sort-Object Len -Descending)
    $i.Lang = $Lang; $WMB.Lang = $Lang
}

function Convert-WmbText([string]$s, [int]$Depth) {
    $i = $script:WmbI18n
    if ($i.Exact.ContainsKey($s)) { return $i.Exact[$s] }
    if ($s -match "`n") {
        $nl = if ($s -match "`r`n") { "`r`n" } else { "`n" }
        return ((($s -split "`r?`n") | ForEach-Object { Convert-WmbText $_ $Depth }) -join $nl)
    }
    $core = $s.Trim()
    if ($core.Length -lt 2) { return $s }
    if ($core.Length -ne $s.Length) {
        $pre = $s.Substring(0, $s.IndexOf($core)); $post = $s.Substring($pre.Length + $core.Length)
        return ($pre + (Convert-WmbText $core $Depth) + $post)
    }
    if ($Depth -gt 2) { return $s }
    $cands = @()
    $k = $core.Substring(0, 2)
    if ($i.Buckets.ContainsKey($k)) { $cands += $i.Buckets[$k] }
    $cands += $i.Lead
    foreach ($t in $cands) {
        $m = $t.Rx.Match($core)
        if (-not $m.Success) { continue }
        $vals = New-Object 'System.Collections.Generic.Dictionary[int,string]'
        for ($g = 0; $g -lt $t.Order.Count; $g++) { $vals[$t.Order[$g]] = Convert-WmbText $m.Groups[$g + 1].Value ($Depth + 1) }
        return ([regex]::Replace($t.Target, '\{(\d+)[^}]*\}', { param($x) $n = [int]$x.Groups[1].Value; if ($vals.ContainsKey($n)) { $vals[$n] } else { $x.Value } }))
    }
    return $s
}

# Traduz um texto da interface para o idioma escolhido (portugues = sem mudanca).
function T([string]$Text) {
    if ($script:WmbI18n.Exact.Count -eq 0 -or [string]::IsNullOrEmpty($Text)) { return $Text }
    $memo = $script:WmbI18n.Memo
    if ($memo.ContainsKey($Text)) { return $memo[$Text] }
    $r = Convert-WmbText $Text 0
    if ($memo.Count -gt 20000) { $memo.Clear() }
    $memo[$Text] = $r
    return $r
}

function Get-WmbSettings {
    $f = Join-Path $WMB.State 'settings.json'
    try { if (Test-Path -LiteralPath $f) { return ([IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) | ConvertFrom-Json) } } catch {}
    return [pscustomobject]@{}
}

function Save-WmbSetting([string]$Name, $Value) {
    $s = Get-WmbSettings
    $s | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
    try { [IO.File]::WriteAllText((Join-Path $WMB.State 'settings.json'), ($s | ConvertTo-Json), (New-Object Text.UTF8Encoding $false)) } catch {}
}

# Idioma inicial: o escolhido antes (settings.json) ou o do Windows (portugues -> pt, outros -> en)
function Initialize-WmbLanguage([string]$Override = '') {
    $lang = $Override
    if (-not $lang) { $lang = (Get-WmbSettings).lang }
    if (-not $lang) {
        $ui = ''; try { $ui = (Get-UICulture).Name } catch {}
        $lang = if ($ui -like 'pt*') { 'pt' } else { 'en' }
    }
    $ok = @(Get-WmbLanguages | Where-Object { $_.Id -eq $lang })
    Set-WmbLanguage $(if ($ok.Count) { $lang } else { 'pt' })
}

function Show-LanguageMenu {
    $langs = @(Get-WmbLanguages)
    $opts = @(); foreach ($l in $langs) { $opts += ,@($l.Id, ($l.Name + $(if ($l.Id -eq $WMB.Lang) { '  *' } else { '' }))) }
    $c = Show-Menu 'Idioma / Language' $opts
    if ($c -eq '0') { return }
    Set-WmbLanguage $c
    Save-WmbSetting 'lang' $c
}

# Write-Progress e Read-Host do PowerShell, com o texto traduzido
function Write-Progress {
    param([Parameter(Position = 0)][string]$Activity = '', [Parameter(Position = 1)][string]$Status = '', [int]$PercentComplete = -1, [switch]$Completed)
    $p = @{ Activity = $(if ($Activity) { T $Activity } else { ' ' }) }
    if ($Status) { $p.Status = T $Status }
    if ($PercentComplete -ge 0) { $p.PercentComplete = [Math]::Min(100, $PercentComplete) }
    if ($Completed) { $p.Completed = $true }
    Microsoft.PowerShell.Utility\Write-Progress @p
}
function Read-Host {
    param([Parameter(Position = 0)][string]$Prompt = '')
    if ($Prompt) { return (Microsoft.PowerShell.Utility\Read-Host (T $Prompt)) }
    return (Microsoft.PowerShell.Utility\Read-Host)
}

# ---------------------------------------------------------------- saida

function Write-Title([string]$Text) {
    $Text = T $Text
    $line = ('=' * [Math]::Min(78, [Math]::Max(20, $Text.Length + 4)))
    Write-Host ''
    Write-Host $line -ForegroundColor DarkCyan
    Write-Host ("  " + $Text) -ForegroundColor Cyan
    Write-Host $line -ForegroundColor DarkCyan
}
function Write-Sub([string]$Text)  { $Text = T $Text; Write-Host ''; Write-Host ("-- " + $Text) -ForegroundColor Cyan }
function Write-Info([string]$Text) { $Text = T $Text; Write-Host ("  " + $Text) }
function Write-Dim([string]$Text)  { $Text = T $Text; Write-Host ("  " + $Text) -ForegroundColor DarkGray }
function Write-Ok([string]$Text)   { $Text = T $Text; Write-Host ("  [ok] " + $Text) -ForegroundColor Green }
function Write-Warn([string]$Text) { $Text = T $Text; Write-Host ("  [!] " + $Text) -ForegroundColor Yellow }
function Write-Err([string]$Text)  { $Text = T $Text; Write-Host ("  [x] " + $Text) -ForegroundColor Red }

function Format-Size([double]$Bytes) {
    if ($Bytes -lt 0) { $Bytes = 0 }
    $u = 'B','KB','MB','GB','TB'
    $i = 0
    while ($Bytes -ge 1024 -and $i -lt $u.Length - 1) { $Bytes /= 1024; $i++ }
    if ($i -eq 0) { return ('{0} {1}' -f [int]$Bytes, $u[$i]) }
    return ('{0:N1} {1}' -f $Bytes, $u[$i])
}

function Limit-Text([string]$Text, [int]$Max) {
    if ($null -eq $Text) { return '' }
    if ($Text.Length -le $Max) { return $Text }
    if ($Max -le 1) { return $Text.Substring(0, $Max) }
    return $Text.Substring(0, $Max - 1) + '~'
}

function Write-WmbLog([string]$Text) {
    $f = Join-Path $WMB.State ('logs\wmb-' + (Get-Date -Format 'yyyy-MM-dd') + '.log')
    try { Add-Content -LiteralPath $f -Value ((Get-Date -Format 's') + ' ' + $Text) -Encoding UTF8 -ErrorAction Stop } catch {}
}

# ---------------------------------------------------------------- entrada

function Wait-Key([string]$Text = 'Pressione Enter para continuar') {
    if ($WMB.Yes) { return }
    [void](Read-Host ("  " + (T $Text)))
}

function Confirm-Wmb([string]$Question, [switch]$DefaultYes) {
    if ($WMB.Yes) { return $true }
    $hint = T $(if ($DefaultYes) { '[S/n]' } else { '[s/N]' })
    $a = Read-Host ("  " + (T $Question) + ' ' + $hint)
    if ([string]::IsNullOrWhiteSpace($a)) { return [bool]$DefaultYes }
    return ($a.Trim().ToLower() -in @('s','sim','y','yes'))
}

function Read-Indices([string]$Text, [int]$Max) {
    # "1,3,5-8" -> inteiros (base 1). "a"/"todos" -> todos.
    $out = New-Object System.Collections.Generic.List[int]
    if ([string]::IsNullOrWhiteSpace($Text)) { return ,$out.ToArray() }
    $t = $Text.Trim().ToLower()
    if ($t -in @('a','all','todos','*')) { return ,(1..$Max) }
    foreach ($part in ($t -split '[,; ]+')) {
        if ($part -match '^(\d+)-(\d+)$') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($a -gt $b) { $c = $a; $a = $b; $b = $c }
            for ($i = $a; $i -le $b; $i++) { if ($i -ge 1 -and $i -le $Max -and -not $out.Contains($i)) { $out.Add($i) } }
        } elseif ($part -match '^\d+$') {
            $i = [int]$part
            if ($i -ge 1 -and $i -le $Max -and -not $out.Contains($i)) { $out.Add($i) }
        }
    }
    return ,$out.ToArray()
}

# Menu simples. $Options: lista de @(chave, rotulo[, descricao]). Retorna a chave ou '0' para voltar.
function Show-Menu([string]$Title, [object[]]$Options, [string]$Back = 'Voltar') {
    while ($true) {
        Write-Title $Title
        $i = 1
        foreach ($o in $Options) {
            $label = T $o[1]
            Write-Host ('  {0,2}) ' -f $i) -NoNewline -ForegroundColor White
            Write-Host $label -NoNewline
            if ($o.Count -gt 2 -and $o[2]) { Write-Host ('  - ' + (T $o[2])) -ForegroundColor DarkGray } else { Write-Host '' }
            $i++
        }
        Write-Host ('   0) ' + (T $Back)) -ForegroundColor DarkGray
        $a = Read-Host '  Escolha'
        if ($a -eq '0' -or $a -eq '' -or $a -eq 'q') { return '0' }
        if ($a -match '^\d+$' -and [int]$a -ge 1 -and [int]$a -le $Options.Count) { return $Options[[int]$a - 1][0] }
        Write-Warn 'Opcao invalida.'
    }
}

# Lista paginada com filtro e selecao multipla.
# $Columns: lista de @(cabecalho, largura, scriptblock que recebe o item).
# Retorna os itens escolhidos (ou @() se o usuario voltar).
function Select-Items {
    param(
        [string]$Title,
        [object[]]$Items,
        [object[]]$Columns,
        [switch]$Single,
        [object[]]$Preselect = @(),
        [string]$Hint = ''
    )
    if (-not $Items -or $Items.Count -eq 0) { Write-Warn 'Nada para mostrar.'; return @() }
    $filter = ''
    $page = 0
    $pageSize = 25
    try { $pageSize = [Math]::Max(10, [Console]::WindowHeight - 12) } catch {}
    $picked = New-Object System.Collections.Generic.HashSet[int]
    for ($k = 0; $k -lt $Items.Count; $k++) { if ($Preselect -contains $Items[$k]) { [void]$picked.Add($k) } }
    while ($true) {
        $view = New-Object System.Collections.Generic.List[int]
        for ($k = 0; $k -lt $Items.Count; $k++) {
            if ($filter) {
                $txt = ($Columns | ForEach-Object { T ([string](& $_[2] $Items[$k])) }) -join ' '
                if ($txt -notlike ('*' + $filter + '*')) { continue }
            }
            $view.Add($k)
        }
        $pages = [Math]::Max(1, [Math]::Ceiling($view.Count / $pageSize))
        if ($page -ge $pages) { $page = $pages - 1 }
        Write-Title ((T $Title) + '  (' + ((T '{0} itens') -f $view.Count) + $(if ($filter) { (T ', filtro ''{0}''') -f $filter } else { '' }) + ')')
        if ($Hint) { Write-Dim $Hint }
        $hdr = '      '
        foreach ($c in $Columns) { $hdr += (Limit-Text (T $c[0]) $c[1]).PadRight($c[1] + 1) }
        Write-Host $hdr -ForegroundColor DarkGray
        $start = $page * $pageSize
        $end = [Math]::Min($view.Count, $start + $pageSize)
        for ($v = $start; $v -lt $end; $v++) {
            $k = $view[$v]
            $mark = if ($picked.Contains($k)) { '*' } else { ' ' }
            $row = ('{0}{1,4} ' -f $mark, ($v + 1))
            foreach ($c in $Columns) { $row += (Limit-Text (T ([string](& $c[2] $Items[$k]))) $c[1]).PadRight($c[1] + 1) }
            if ($picked.Contains($k)) { Write-Host $row -ForegroundColor Green } else { Write-Host $row }
        }
        Write-Host ('  ' + ((T 'pagina {0}/{1}') -f ($page + 1), $pages)) -ForegroundColor DarkGray
        if ($Single) {
            Write-Dim 'Numero = escolher | n/p = proxima/anterior | /texto = filtrar | / = limpar filtro | 0 = voltar'
        } else {
            Write-Dim 'Numeros (1,3,5-9) = marcar/desmarcar | a = marcar todos visiveis | x = limpar | n/p = pagina'
            Write-Dim '/texto = filtrar | / = limpar filtro | ok = confirmar marcados | 0 = voltar'
            if ($picked.Count -gt 0) { Write-Host ('  ' + ((T '{0} marcado(s)') -f $picked.Count)) -ForegroundColor Green }
        }
        $a = Read-Host '  >'
        if ($null -eq $a) { return @() }
        $a = $a.Trim()
        if ($a -eq '0' -or $a -eq 'q') { return @() }
        if ($a -eq 'n') { if ($page -lt $pages - 1) { $page++ }; continue }
        if ($a -eq 'p') { if ($page -gt 0) { $page-- }; continue }
        if ($a.StartsWith('/')) { $filter = $a.Substring(1); $page = 0; continue }
        if ($Single) {
            if ($a -match '^\d+$' -and [int]$a -ge 1 -and [int]$a -le $view.Count) { return ,$Items[$view[[int]$a - 1]] }
            continue
        }
        if ($a -eq 'ok' -or $a -eq '') {
            if ($picked.Count -eq 0) { if ($a -eq 'ok') { Write-Warn 'Nada marcado.' }; continue }
            $res = @(); foreach ($k in ($picked | Sort-Object)) { $res += ,$Items[$k] }
            return $res
        }
        if ($a -eq 'a') { foreach ($k in $view) { [void]$picked.Add($k) }; continue }
        if ($a -eq 'x') { $picked.Clear(); continue }
        foreach ($n in (Read-Indices $a $view.Count)) {
            $k = $view[$n - 1]
            if ($picked.Contains($k)) { [void]$picked.Remove($k) } else { [void]$picked.Add($k) }
        }
    }
}

# ---------------------------------------------------------------- administrador

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Restart-AsAdmin([string[]]$Arguments = @()) {
    $script = Join-Path $WMB.Root 'wmb.ps1'
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $script + '"')) + $Arguments
    # O processo elevado nao herda variaveis de ambiente: repassa a pasta da sessao temporaria
    if ($WMB.Ephemeral) { $argList += @('-StateDir', ('"' + $WMB.State + '"')) }
    if ($WMB.Lang) { $argList += @('-Lang', $WMB.Lang) }
    try {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $argList -Verb RunAs | Out-Null
        return $true
    } catch {
        Write-Err 'O Windows nao concedeu acesso de administrador.'
        return $false
    }
}

function Assert-Admin([string]$What) {
    if (Test-IsAdmin) { return $true }
    Write-Warn ($What + ' precisa de administrador.')
    Write-Dim 'Abra o WashMyBelly com "Executar como administrador" (ou use a opcao no menu principal).'
    return $false
}

# ---------------------------------------------------------------- processos

# Executa um programa com tempo limite, capturando a saida. Nunca usa o shell.
function Invoke-Proc {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments = '',
        [int]$TimeoutSec = 600,
        [switch]$Visible,
        [switch]$NoCapture,
        [hashtable]$Env = @{}
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = -not $Visible
    if (-not $NoCapture) {
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        try { $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8 } catch {}
    }
    foreach ($k in $Env.Keys) { $psi.EnvironmentVariables[$k] = [string]$Env[$k] }
    $r = [pscustomobject]@{ ExitCode = -1; StdOut = ''; StdErr = ''; TimedOut = $false; Error = $null }
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
    } catch {
        $r.Error = $_.Exception.Message
        if ($_.Exception.InnerException -and $_.Exception.InnerException.NativeErrorCode -eq 740) { $r.ExitCode = 740 }
        return $r
    }
    $outTask = $null; $errTask = $null
    if (-not $NoCapture) { $outTask = $p.StandardOutput.ReadToEndAsync(); $errTask = $p.StandardError.ReadToEndAsync() }
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        $r.TimedOut = $true
        try { $p.Kill() } catch {}
        return $r
    }
    $p.WaitForExit()
    $r.ExitCode = $p.ExitCode
    if ($outTask) { $r.StdOut = $outTask.Result; $r.StdErr = $errTask.Result }
    return $r
}

function Get-SysExe([string]$Name) { return (Join-Path $env:SystemRoot ('System32\' + $Name)) }

function Find-Program([string]$Name) {
    $c = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    if ($Name -eq 'winget') {
        $wa = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        if (Test-Path -LiteralPath $wa) { return $wa }
        $pkg = Get-ChildItem -Path (Join-Path $env:ProgramFiles 'WindowsApps') -Filter 'Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe' -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($pkg) { $w = Join-Path $pkg.FullName 'winget.exe'; if (Test-Path -LiteralPath $w) { return $w } }
    }
    return $null
}

# ---------------------------------------------------------------- caminhos e protecao

function Get-NormPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    return ($Path.Trim().Trim('"').Replace('/', '\').TrimEnd('\')).ToLowerInvariant()
}

function Test-PathInside([string]$Child, [string]$Parent) {
    $c = Get-NormPath $Child; $p = Get-NormPath $Parent
    if (-not $p -or -not $c) { return $false }
    return ($c -eq $p -or $c.StartsWith($p + '\'))
}

$script:ProtectionRe = $null
function ConvertTo-GlobRegex([string]$Glob) {
    return ('^' + ([regex]::Escape($Glob) -replace '\\\*', '.*' -replace '\\\?', '.') + '$')
}
# Listas de protecao (data/ours e data/mole): compiladas em duas regex (nome e caminho)
function Get-ProtectionRegex {
    if ($null -ne $script:ProtectionRe) { return $script:ProtectionRe }
    $names = New-Object System.Collections.Generic.List[string]
    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($f in @('ours\protection.txt', 'mole\protection.txt')) {
        $p = Join-Path $WMB.Data $f
        if (-not (Test-Path -LiteralPath $p)) { continue }
        foreach ($line in [IO.File]::ReadAllLines($p)) {
            $l = $line.Trim()
            if (-not $l -or $l.StartsWith('#')) { continue }
            $sp = $l.IndexOf(' ')
            if ($sp -lt 0) { continue }
            $kind = $l.Substring(0, $sp); $glob = $l.Substring($sp + 1).Trim()
            if ($glob.StartsWith('~')) { $glob = $env:USERPROFILE.Replace('\', '/') + $glob.Substring(1) }
            if ($kind -eq 'name') { $names.Add((ConvertTo-GlobRegex $glob)) } else { $paths.Add((ConvertTo-GlobRegex $glob)) }
        }
    }
    $script:ProtectionRe = [pscustomobject]@{
        Name = $(if ($names.Count) { [regex]::new(($names -join '|'), 'Compiled') } else { $null })
        Path = $(if ($paths.Count) { [regex]::new(($paths -join '|'), 'Compiled, IgnoreCase') } else { $null })
    }
    return $script:ProtectionRe
}

function Get-ProtectionMatch([string]$Path) {
    $re = Get-ProtectionRegex
    $leaf = [IO.Path]::GetFileName($Path.TrimEnd('\'))
    if ($re.Name -and $re.Name.IsMatch($leaf)) { return "nome $leaf" }
    if ($re.Path -and $re.Path.IsMatch($Path.Replace('\', '/'))) { return 'lista de protecao' }
    return $null
}

$script:LinkCache = @{}

# Recusa caminhos perigosos. $Rule = $true para limpezas automaticas (regras), que tambem evitam
# Documentos, Desktop, nuvem etc. Retorna $null se ok, ou o motivo.
function Test-Protected([string]$Path, [switch]$Rule, [string]$Root = '') {
    if ([string]::IsNullOrWhiteSpace($Path)) { return 'caminho vazio' }
    if (-not [IO.Path]::IsPathRooted($Path)) { return 'caminho relativo' }
    if ($Path -match '(^|[\\/])\.\.([\\/]|$)') { return 'caminho com ..' }
    if (-not $script:ProtLists) {
        $h = $env:USERPROFILE
        $sd = $env:SystemDrive + '\'
        $roots = @($h) + (@('AppData','AppData\Local','AppData\Roaming','AppData\LocalLow','AppData\Local\Temp','Downloads','Pictures','Music','Videos','Documents','Desktop') | ForEach-Object { Join-Path $h $_ }) +
            @($sd, $env:SystemRoot, (Join-Path $env:SystemRoot 'Temp'), $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, (Join-Path $sd 'Users'), $env:LOCALAPPDATA, $env:APPDATA, $env:TEMP)
        $never = @((Join-Path $env:SystemRoot 'System32'), (Join-Path $env:SystemRoot 'SysWOW64'), (Join-Path $env:SystemRoot 'WinSxS'),
            (Join-Path $env:SystemRoot 'Boot'), (Join-Path $sd 'Boot'), (Join-Path $sd 'Recovery'), (Join-Path $sd 'System Volume Information'),
            (Join-Path $h '.ssh'), (Join-Path $h '.gnupg'), (Join-Path $h '.aws'), (Join-Path $h '.kube'),
            (Join-Path $h 'AppData\Roaming\Microsoft\Credentials'), (Join-Path $h 'AppData\Local\Microsoft\Credentials'), (Join-Path $h 'AppData\Roaming\Microsoft\Protect'))
        $ruleNever = @('Documents','Desktop','Dropbox','OneDrive','Google Drive','iCloud Drive','Pictures','Music','Videos') | ForEach-Object { Join-Path $h $_ }
        $rset = @{}; foreach ($r in $roots) { if ($r) { $rset[(Get-NormPath $r)] = $true } }
        $script:ProtLists = [pscustomobject]@{ Roots = $rset; Never = @($never | ForEach-Object { Get-NormPath $_ }); RuleNever = @($ruleNever | ForEach-Object { Get-NormPath $_ }) }
    }
    $n = Get-NormPath $Path
    if ($script:ProtLists.Roots.ContainsKey($n)) { return "$Path e uma pasta raiz" }
    foreach ($t in $script:ProtLists.Never) { if ($n -eq $t -or $n.StartsWith($t + '\')) { return "$Path esta dentro de $t" } }
    if ($Rule) {
        foreach ($t in $script:ProtLists.RuleNever) { if ($n -eq $t -or $n.StartsWith($t + '\')) { return "$Path esta dentro de $t" } }
        $m = Get-ProtectionMatch $Path
        if ($m) { return "$Path coincide com a protecao ($m)" }
    }
    if ($Root -and -not (Test-PathInside $Path $Root)) { return "$Path esta fora de $Root" }
    # nao atravessar links/juncoes (exceto o proprio alvo); resultado por pasta fica em cache
    $cur = ''
    foreach ($part in ($Path.TrimEnd('\') -split '\\')) {
        if ($cur -eq '') { $cur = $part + '\' } else { $cur = $cur.TrimEnd('\') + '\' + $part }
        $nc = $cur.ToLowerInvariant().TrimEnd('\')
        if ($nc -eq $n) { break }
        $isLink = $script:LinkCache[$nc]
        if ($null -eq $isLink) {
            $isLink = $false
            try {
                $attr = [IO.File]::GetAttributes($cur)
                if ($attr -band [IO.FileAttributes]::ReparsePoint) {
                    $known = @('documents and settings', 'application data', 'local settings', 'my documents')
                    $isLink = ($known -notcontains $part.ToLower())
                }
            } catch {}
            $script:LinkCache[$nc] = $isLink
        }
        if ($isLink) { return "$Path passa por um link ($cur)" }
    }
    return $null
}

# ---------------------------------------------------------------- medir pastas (C# quando possivel)

$script:FastFs = $false
try {
    if (-not ('WmbFs' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.IO;
using System.Collections.Generic;
public static class WmbFs {
    public static long[] Measure(string root, int maxFiles) {
        long bytes = 0, files = 0, dirs = 0;
        var stack = new Stack<string>();
        stack.Push(root);
        while (stack.Count > 0) {
            string d = stack.Pop();
            try {
                var di = new DirectoryInfo(d);
                foreach (var fi in di.EnumerateFileSystemInfos()) {
                    if ((fi.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    if ((fi.Attributes & FileAttributes.Directory) != 0) { dirs++; stack.Push(fi.FullName); }
                    else { files++; try { bytes += ((FileInfo)fi).Length; } catch {} }
                    if (maxFiles > 0 && files >= maxFiles) return new long[] { bytes, files, dirs, 1 };
                }
            } catch {}
        }
        return new long[] { bytes, files, dirs, 0 };
    }
}
'@
    }
    $script:FastFs = $true
} catch { $script:FastFs = $false }

# Retorna @{Bytes; Files; Dirs; Truncated}
function Measure-Dir([string]$Path, [int]$MaxFiles = 0) {
    if (-not (Test-Path -LiteralPath $Path)) { return [pscustomobject]@{ Bytes = 0; Files = 0; Dirs = 0; Truncated = $false } }
    $it = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($it -and -not $it.PSIsContainer) { return [pscustomobject]@{ Bytes = $it.Length; Files = 1; Dirs = 0; Truncated = $false } }
    if ($script:FastFs) {
        $r = [WmbFs]::Measure($Path, $MaxFiles)
        return [pscustomobject]@{ Bytes = $r[0]; Files = $r[1]; Dirs = $r[2]; Truncated = ($r[3] -eq 1) }
    }
    $b = 0; $f = 0; $d = 0
    Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue -Attributes !ReparsePoint | ForEach-Object {
        if ($_.PSIsContainer) { $d++ } else { $f++; $b += $_.Length }
    }
    return [pscustomobject]@{ Bytes = $b; Files = $f; Dirs = $d; Truncated = $false }
}

# ---------------------------------------------------------------- remocao segura

Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue

function Remove-ToRecycleBin([string]$Path) {
    if ($WMB.DryRun) { Write-Dim "[simulacao] lixeira: $Path"; return $true }
    $ui = [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs
    $rb = [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
    try {
        if (Test-Path -LiteralPath $Path -PathType Container) {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Path, $ui, $rb)
        } else {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, $ui, $rb)
        }
        return $true
    } catch {
        Write-Err ("Nao foi possivel mover para a lixeira: $Path ($($_.Exception.Message))")
        return $false
    }
}

# Quarentena: move para %LOCALAPPDATA%\WashMyBelly\quarantine\<id>\ e registra a origem. Retorna o id.
function Move-ToQuarantine([string]$Path) {
    if ($WMB.DryRun) { Write-Dim "[simulacao] quarentena: $Path"; return 'dry' }
    $id = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 6))
    $dir = Join-Path $WMB.State ('quarantine\' + $id)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $dest = Join-Path $dir (Split-Path -Leaf $Path)
    try {
        $sameVol = ([IO.Path]::GetPathRoot($Path)).ToLower() -eq ([IO.Path]::GetPathRoot($dir)).ToLower()
        if ($sameVol) { Move-Item -LiteralPath $Path -Destination $dest -Force -ErrorAction Stop }
        else { Copy-Item -LiteralPath $Path -Destination $dest -Recurse -Force -ErrorAction Stop; Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop }
        [pscustomobject]@{ original = $Path; stored = $dest; at = (Get-Date -Format 's') } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'origin.json') -Encoding UTF8
        return $id
    } catch {
        Write-Err ("Nao foi possivel mover para a quarentena: $Path ($($_.Exception.Message))")
        return $null
    }
}

function Restore-Quarantine([string]$Id) {
    $dir = Join-Path $WMB.State ('quarantine\' + $Id)
    $meta = Join-Path $dir 'origin.json'
    if (-not (Test-Path -LiteralPath $meta)) { throw "a quarentena $Id nao existe mais" }
    $m = Get-Content -LiteralPath $meta -Raw | ConvertFrom-Json
    if (Test-Path -LiteralPath $m.original) { throw "ja existe algo em $($m.original)" }
    $parent = Split-Path -Parent $m.original
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    Move-Item -LiteralPath $m.stored -Destination $m.original -Force
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    return $m.original
}

function Clear-OldQuarantine {
    $q = Join-Path $WMB.State 'quarantine'
    $limit = (Get-Date).AddDays(-$WMB.QuarantineDays)
    Get-ChildItem -LiteralPath $q -Directory -ErrorAction SilentlyContinue | Where-Object { $_.CreationTime -lt $limit } | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Remove arquivos/pastas: 'trash' (lixeira), 'quarantine' ou 'unlink' (apagar de vez).
function Remove-WmbPath([string]$Path, [ValidateSet('trash','quarantine','unlink')][string]$Destination = 'trash', [switch]$Rule, [string]$Root = '', [switch]$ContentsOnly) {
    $why = Test-Protected -Path $Path -Rule:$Rule -Root $Root
    if ($why) { return [pscustomobject]@{ Ok = $false; Bytes = 0; Detail = "PROTEGIDO: $why"; Undo = $null } }
    if (-not (Test-Path -LiteralPath $Path)) { return [pscustomobject]@{ Ok = $true; Bytes = 0; Detail = 'ja nao existia'; Undo = $null } }
    $targets = @($Path)
    if ($ContentsOnly) { $targets = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) }
    $total = 0; $fail = 0; $undo = @()
    foreach ($t in $targets) {
        $size = (Measure-Dir $t).Bytes
        if ($WMB.DryRun) { $total += $size; continue }
        switch ($Destination) {
            'trash' { if (Remove-ToRecycleBin $t) { $total += $size } else { $fail++ } }
            'quarantine' { $id = Move-ToQuarantine $t; if ($id) { $total += $size; $undo += @{ type = 'quarantine'; id = $id } } else { $fail++ } }
            'unlink' {
                try { Remove-Item -LiteralPath $t -Recurse -Force -ErrorAction Stop; $total += $size }
                catch {
                    # arquivos em uso: apaga o que der
                    if (Test-Path -LiteralPath $t -PathType Container) {
                        Get-ChildItem -LiteralPath $t -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object {
                            $len = $_.Length
                            try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $total += $len } catch {}
                        }
                    }
                    $fail++
                }
            }
        }
    }
    $detail = if ($WMB.DryRun) { 'simulacao' } elseif ($fail -gt 0) { "$fail item(ns) em uso ou sem permissao" } else { 'ok' }
    return [pscustomobject]@{ Ok = ($fail -lt $targets.Count -or $targets.Count -eq 0); Bytes = $total; Detail = $detail; Undo = $undo }
}

# ---------------------------------------------------------------- registro

function Convert-RegPath([string]$Key) {
    # HKLM\... -> Registry::HKEY_LOCAL_MACHINE\...
    $k = $Key -replace '^HKLM\\', 'HKEY_LOCAL_MACHINE\' -replace '^HKCU\\', 'HKEY_CURRENT_USER\' -replace '^HKCR\\', 'HKEY_CLASSES_ROOT\' -replace '^HKU\\', 'HKEY_USERS\'
    return ('Registry::' + $k)
}

function Test-RegKey([string]$Key) { return (Test-Path -LiteralPath (Convert-RegPath $Key)) }

function Get-RegValue([string]$Key, [string]$Name) {
    try { return (Get-ItemProperty -LiteralPath (Convert-RegPath $Key) -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}

function Export-RegKey([string]$Key, [string]$File) {
    $dir = Split-Path -Parent $File
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $r = Invoke-Proc -FilePath (Get-SysExe 'reg.exe') -Arguments ('export "{0}" "{1}" /y /reg:64' -f $Key, $File) -TimeoutSec 60
    return ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $File))
}

function Import-RegFile([string]$File) {
    $r = Invoke-Proc -FilePath (Get-SysExe 'reg.exe') -Arguments ('import "{0}" /reg:64' -f $File) -TimeoutSec 60
    if ($r.ExitCode -ne 0) { throw ("reg import falhou: " + $r.StdErr.Trim()) }
}

function Remove-RegKeyBacked([string]$Key, [string]$Tag = 'reg') {
    if (-not (Test-RegKey $Key)) { return [pscustomobject]@{ Ok = $false; Detail = "$Key ja nao existe"; Undo = $null } }
    $file = Join-Path $WMB.State ('regbackup\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $Tag + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) + '.reg')
    if ($WMB.DryRun) { return [pscustomobject]@{ Ok = $true; Detail = "[simulacao] removeria $Key"; Undo = $null } }
    if (-not (Export-RegKey $Key $file)) { return [pscustomobject]@{ Ok = $false; Detail = "nao foi possivel fazer backup de $Key"; Undo = $null } }
    $r = Invoke-Proc -FilePath (Get-SysExe 'reg.exe') -Arguments ('delete "{0}" /f /reg:64' -f $Key) -TimeoutSec 60
    if ($r.ExitCode -ne 0) { return [pscustomobject]@{ Ok = $false; Detail = "nao foi possivel remover ${Key}: $($r.StdErr.Trim())"; Undo = $null } }
    return [pscustomobject]@{ Ok = $true; Detail = "removido $Key (backup em $file)"; Undo = @{ type = 'reg_import'; file = $file; key = $Key } }
}

# ---------------------------------------------------------------- recibos e desfazer

function Add-Receipt([string]$Module, [string]$Action, [string]$Detail, [object]$Undo = $null, [double]$Bytes = 0) {
    if ($WMB.DryRun) { return }
    $rec = [ordered]@{
        id = (Get-Date -Format 'yyyyMMddHHmmssfff') + ([guid]::NewGuid().ToString('N').Substring(0, 4))
        at = (Get-Date -Format 's'); module = $Module; action = $Action; detail = $Detail; bytes = $Bytes; undo = $Undo; undone = $false
    }
    $line = ($rec | ConvertTo-Json -Compress -Depth 6)
    Add-Content -LiteralPath (Join-Path $WMB.State 'receipts.jsonl') -Value $line -Encoding UTF8
    Write-WmbLog ("$Module.$Action $Detail")
}

function Get-Receipts {
    $f = Join-Path $WMB.State 'receipts.jsonl'
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    $list = @()
    foreach ($l in [IO.File]::ReadAllLines($f)) { if ($l.Trim()) { try { $list += ,($l | ConvertFrom-Json) } catch {} } }
    return $list
}

function Save-Receipts([object[]]$List) {
    $f = Join-Path $WMB.State 'receipts.jsonl'
    $lines = $List | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 6 }
    [IO.File]::WriteAllLines($f, [string[]]$lines, (New-Object Text.UTF8Encoding($false)))
}

# Registro de desfazeres por modulo: cada modulo adiciona um scriptblock que recebe o objeto undo.
$script:UndoHandlers = @{}
function Register-UndoHandler([string]$Type, [scriptblock]$Handler) { $script:UndoHandlers[$Type] = $Handler }

Register-UndoHandler 'reg_import' { param($u) Import-RegFile $u.file; "restaurado $($u.key)" }
Register-UndoHandler 'quarantine' { param($u) $p = Restore-Quarantine $u.id; "restaurado $p" }
Register-UndoHandler 'multi' {
    param($u)
    $msgs = @()
    foreach ($x in @($u.items)) {
        $h = $script:UndoHandlers[$x.type]
        if ($h) { $msgs += (& $h $x) }
    }
    $msgs -join '; '
}

function Invoke-Undo($Receipt) {
    if (-not $Receipt.undo) { throw 'esta acao nao pode ser desfeita automaticamente' }
    $h = $script:UndoHandlers[$Receipt.undo.type]
    if (-not $h) { throw "nao sei desfazer '$($Receipt.undo.type)'" }
    return (& $h $Receipt.undo)
}

function Show-Receipts {
    while ($true) {
        $all = @(Get-Receipts)
        [array]::Reverse($all)
        $items = @($all | Select-Object -First 300)
        if ($items.Count -eq 0) { Write-Warn 'Nenhuma acao registrada ainda.'; Wait-Key; return }
        $pick = Select-Items -Title 'Historico (desfazer)' -Items $items -Single -Columns @(
            @('Quando', 19, { param($r) ([string]$r.at).Replace('T', ' ') }),
            @('Modulo', 10, { param($r) $r.module }),
            @('Desfaz?', 8, { param($r) if ($r.undone) { 'feito' } elseif ($r.undo) { 'sim' } else { '-' } }),
            @('Detalhe', 60, { param($r) $r.detail })
        )
        if (-not $pick -or $pick.Count -eq 0) { return }
        $r = $pick[0]
        Write-Sub 'Acao'
        Write-Info ("$($r.module).$($r.action) em $($r.at)")
        Write-Info $r.detail
        if ($r.undone) { Write-Warn 'Ja foi desfeita.'; Wait-Key; continue }
        if (-not $r.undo) { Write-Warn 'Esta acao nao tem desfazer automatico (ex.: desinstalacao; arquivos na lixeira podem ser restaurados pela Lixeira).'; Wait-Key; continue }
        if (Confirm-Wmb 'Desfazer esta acao?') {
            try {
                $msg = Invoke-Undo $r
                Write-Ok $msg
                $list = @(Get-Receipts)
                foreach ($x in $list) { if ($x.id -eq $r.id) { $x.undone = $true } }
                Save-Receipts $list
            } catch { Write-Err $_.Exception.Message }
            Wait-Key
        }
    }
}

# ---------------------------------------------------------------- ponto de restauracao

function New-WmbRestorePoint([string]$Description = 'WashMyBelly') {
    if (-not (Test-IsAdmin)) { Write-Warn 'Ponto de restauracao precisa de administrador; pulando.'; return $false }
    if ($WMB.DryRun) { Write-Dim '[simulacao] criaria ponto de restauracao'; return $true }
    # O Windows limita a 1 ponto por 24h por padrao; desliga essa trava so para esta chamada.
    $key = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $old = Get-RegValue $key 'SystemRestorePointCreationFrequency'
    try {
        Set-ItemProperty -LiteralPath (Convert-RegPath $key) -Name 'SystemRestorePointCreationFrequency' -Value 0 -Type DWord -ErrorAction SilentlyContinue
        Enable-ComputerRestore -Drive ($env:SystemDrive + '\') -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Ok 'Ponto de restauracao criado.'
        return $true
    } catch {
        Write-Warn ('Nao foi possivel criar o ponto de restauracao: ' + $_.Exception.Message)
        return $false
    } finally {
        if ($null -eq $old) { Remove-ItemProperty -LiteralPath (Convert-RegPath $key) -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -LiteralPath (Convert-RegPath $key) -Name 'SystemRestorePointCreationFrequency' -Value $old -Type DWord -ErrorAction SilentlyContinue }
    }
}

function Read-JsonFile([string]$Rel) {
    $p = Join-Path $WMB.Data $Rel
    if (-not (Test-Path -LiteralPath $p)) { throw "arquivo de dados ausente: $Rel" }
    return ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json)
}
