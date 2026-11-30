# WashMyBelly CLI - Bloqueio de telemetria pelo arquivo hosts
# Port de omniget-core/src/core/washmybelly/hosts.rs (GPL-3.0). Lista: WindowsSpyBlocker (MIT).
# O WashMyBelly so mexe dentro do proprio bloco marcado; o resto do arquivo hosts fica intacto.

$script:HostsBegin = '# >>> WashMyBelly block list >>>'
$script:HostsEnd = '# <<< WashMyBelly block list <<<'
$script:HostsMarkers = @(
    , @('# >>> WashMyBelly block list >>>', '# <<< WashMyBelly block list <<<')
    , @('# >>> OmniGet block list >>>', '# <<< OmniGet block list <<<')
)
$script:Reserved = @('localhost', 'localhost.localdomain', 'local', 'broadcasthost', 'ip6-localhost', 'ip6-loopback', 'ip6-localnet', 'ip6-mcastprefix', 'ip6-allnodes', 'ip6-allrouters', 'ip6-allhosts', '0.0.0.0')

function Get-HostsPath { return (Join-Path $env:SystemRoot 'System32\drivers\etc\hosts') }

function Test-LooksLikeIp([string]$t) { return ($t.Contains(':') -or $t -match '^\d+\.\d+\.\d+\.\d+$') }

function ConvertTo-HostDomain([string]$Raw) {
    $d = $Raw.Trim().TrimEnd('.').ToLowerInvariant()
    if ($d.Length -lt 4 -or $d.Length -gt 253 -or -not $d.Contains('.')) { return $null }
    if ($d.StartsWith('.') -or $d.StartsWith('-') -or $d.EndsWith('-')) { return $null }
    if ($d -notmatch '^[a-z0-9.\-_]+$') { return $null }
    foreach ($l in ($d -split '\.')) { if (-not $l -or $l.Length -gt 63) { return $null } }
    if ((Test-LooksLikeIp $d) -or ($script:Reserved -contains $d)) { return $null }
    return $d
}

function Read-HostList([string]$Path) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        $l = ($line -split '#')[0].Trim()
        if (-not $l) { continue }
        $tok = $l -split '\s+'
        if (Test-LooksLikeIp $tok[0]) { foreach ($t in ($tok | Select-Object -Skip 1)) { $d = ConvertTo-HostDomain $t; if ($d) { $out.Add($d) } } }
        else { $d = ConvertTo-HostDomain $tok[0]; if ($d) { $out.Add($d) } }
    }
    return $out
}

function Get-HostLists {
    $lists = @()
    $base = Join-Path $WMB.Data 'hosts'
    foreach ($d in (Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue)) {
        $f = Get-ChildItem -LiteralPath $d.FullName -File | Where-Object { $_.Extension -eq '.txt' } | Select-Object -First 1
        if ($f) { $lists += [pscustomobject]@{ Id = $d.Name; File = $f.FullName; Domains = (Read-HostList $f.FullName) } }
    }
    return $lists
}

function Get-HostsWhitelistFile { return (Join-Path $WMB.State 'hosts-whitelist.txt') }
function Get-HostsWhitelist {
    $f = Get-HostsWhitelistFile
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    return @([IO.File]::ReadAllLines($f) | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Test-Whitelisted([string]$Domain, [string[]]$Wl) {
    foreach ($w in $Wl) { if ($Domain -eq $w -or $Domain.EndsWith('.' + $w)) { return $true } }
    return $false
}

function Read-HostsText {
    $p = Get-HostsPath
    if (-not (Test-Path -LiteralPath $p)) { return '' }
    return [IO.File]::ReadAllText($p)
}

function Get-HostsBlockSpan([string]$Text) {
    foreach ($pair in $script:HostsMarkers) {
        $b = $Text.IndexOf($pair[0]); $e = $Text.IndexOf($pair[1])
        if ($b -ge 0 -and $e -gt $b) {
            $end = $e + $pair[1].Length
            while ($end -lt $Text.Length -and ($Text[$end] -eq "`r" -or $Text[$end] -eq "`n")) { $end++ }
            return @($b, $end)
        }
    }
    return $null
}

function Remove-HostsBlock([string]$Text) {
    $s = Get-HostsBlockSpan $Text
    if (-not $s) { return $Text }
    return ($Text.Substring(0, $s[0]) + $Text.Substring($s[1]))
}

function Get-HostsStatus {
    $t = Read-HostsText
    $s = Get-HostsBlockSpan $t
    $n = 0; $upd = ''
    if ($s) {
        $body = $t.Substring($s[0], $s[1] - $s[0])
        $n = ([regex]::Matches($body, '(?m)^0\.0\.0\.0 ')).Count
        if ($body -match '# atualizado (.+)') { $upd = $Matches[1].Trim() } elseif ($body -match '# updated (.+)') { $upd = $Matches[1].Trim() }
    }
    return [pscustomobject]@{ Active = [bool]$s; Count = $n; Updated = $upd; Foreign = $t.Contains('managed by privacy.sexy'); Size = $t.Length }
}

Register-UndoHandler 'hosts_restore' {
    param($u)
    if (-not (Test-IsAdmin)) { throw 'precisa de administrador' }
    Copy-Item -LiteralPath $u.file -Destination (Get-HostsPath) -Force
    [void](Invoke-Proc -FilePath (Get-SysExe 'ipconfig.exe') -Arguments '/flushdns' -TimeoutSec 30)
    'arquivo hosts restaurado'
}

function Write-HostsText([string]$Text, [string]$What) {
    $p = Get-HostsPath
    $bak = Join-Path $WMB.State ('hosts-backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination $bak -Force } else { '' | Set-Content -LiteralPath $bak }
    # escreve num temporario e troca, para nunca deixar o hosts pela metade
    $tmp = $p + '.wmb-tmp'
    [IO.File]::WriteAllText($tmp, $Text, (New-Object Text.UTF8Encoding($false)))
    try { Move-Item -LiteralPath $tmp -Destination $p -Force -ErrorAction Stop }
    catch { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue; throw }
    [void](Invoke-Proc -FilePath (Get-SysExe 'ipconfig.exe') -Arguments '/flushdns' -TimeoutSec 30)
    Add-Receipt 'hosts' 'write' $What @{ type = 'hosts_restore'; file = $bak }
}

function Invoke-HostsApply {
    if (-not (Assert-Admin 'Alterar o arquivo hosts')) { return }
    $lists = @(Get-HostLists)
    if ($lists.Count -eq 0) { Write-Err 'Nenhuma lista encontrada em data\hosts.'; return }
    $wl = Get-HostsWhitelist
    $set = New-Object 'System.Collections.Generic.SortedSet[string]'
    $skipped = 0
    foreach ($l in $lists) { foreach ($d in $l.Domains) { if (Test-Whitelisted $d $wl) { $skipped++ } else { [void]$set.Add($d) } } }
    $text = Read-HostsText
    $nl = if ($text.Contains("`r`n") -or -not $text) { "`r`n" } else { "`n" }
    $base = Remove-HostsBlock $text
    if ($base -and -not $base.EndsWith("`n")) { $base += $nl }
    $sb = New-Object System.Text.StringBuilder
    foreach ($line in @($script:HostsBegin, '# escrito pelo WashMyBelly; nao edite dentro deste bloco', ('# atualizado ' + (Get-Date -Format 's')), ('# listas: ' + (($lists | ForEach-Object { $_.Id }) -join ', ')), ("# {0} dominios" -f $set.Count))) { [void]$sb.Append($line + $nl) }
    foreach ($d in $set) { [void]$sb.Append('0.0.0.0 ' + $d + $nl) }
    [void]$sb.Append($script:HostsEnd + $nl)
    $next = $base + $sb.ToString()
    Write-Info ("Vai bloquear {0} dominios de telemetria ({1} liberados pela sua lista de excecoes)." -f $set.Count, $skipped)
    Write-Warn 'O Windows Defender pode avisar que o arquivo hosts foi alterado (HostsFileHijack). Isso e esperado.'
    Write-Warn 'Alguns recursos (Bing, MSN, anuncios, parte do Xbox/Store) podem parar de carregar.'
    if (-not (Confirm-Wmb 'Aplicar o bloqueio?')) { return }
    if ($WMB.DryRun) { Write-Dim '[simulacao] hosts nao foi alterado'; return }
    try { Write-HostsText $next ("bloqueio de {0} dominios" -f $set.Count); Write-Ok 'Bloqueio aplicado e cache de DNS limpo.' } catch { Write-Err ('Nao foi possivel gravar o hosts: ' + $_.Exception.Message + ' (antivirus bloqueando?)') }
}

function Invoke-HostsRemove {
    if (-not (Assert-Admin 'Alterar o arquivo hosts')) { return }
    $t = Read-HostsText
    if (-not (Get-HostsBlockSpan $t)) { Write-Ok 'Nao ha bloqueio do WashMyBelly no hosts.'; return }
    if (-not (Confirm-Wmb 'Remover o bloqueio (o resto do hosts fica igual)?')) { return }
    if ($WMB.DryRun) { Write-Dim '[simulacao]'; return }
    try { Write-HostsText (Remove-HostsBlock $t) 'bloqueio removido'; Write-Ok 'Bloqueio removido.' } catch { Write-Err $_.Exception.Message }
}

function Edit-HostsWhitelist {
    $f = Get-HostsWhitelistFile
    if (-not (Test-Path -LiteralPath $f)) { "# Um dominio por linha. Ele e seus subdominios nao serao bloqueados.`r`n# Exemplo:`r`n# settings-win.data.microsoft.com" | Set-Content -LiteralPath $f -Encoding UTF8 }
    Write-Info "Abrindo $f no Bloco de Notas. Salve e feche para continuar."
    Start-Process -FilePath (Get-SysExe 'notepad.exe') -ArgumentList ('"' + $f + '"') -Wait
    Write-Ok ("{0} excecao(oes) salvas. Aplique o bloqueio de novo para valer." -f (Get-HostsWhitelist).Count)
}

function Show-HostsMenu {
    while ($true) {
        $s = Get-HostsStatus
        $st = if ($s.Active) { "ATIVO - $($s.Count) dominios bloqueados (atualizado $($s.Updated))" } else { 'desligado' }
        $c = Show-Menu ("Bloqueio de telemetria (hosts): $st") @(
            @('apply', $(if ($s.Active) { 'Atualizar o bloqueio' } else { 'Ativar o bloqueio' }), 'WindowsSpyBlocker'),
            @('remove', 'Remover o bloqueio', ''),
            @('wl', 'Editar excecoes', ("{0} dominio(s) liberado(s)" -f (Get-HostsWhitelist).Count)),
            @('view', 'Ver o arquivo hosts', '')
        )
        switch ($c) {
            '0' { return }
            'apply' { Invoke-HostsApply; Wait-Key }
            'remove' { Invoke-HostsRemove; Wait-Key }
            'wl' { Edit-HostsWhitelist; Wait-Key }
            'view' { Start-Process -FilePath (Get-SysExe 'notepad.exe') -ArgumentList ('"' + (Get-HostsPath) + '"') }
        }
        if ($s.Foreign) { Write-Dim 'Obs.: o hosts tambem tem entradas do privacy.sexy; o WashMyBelly nao mexe nelas.' }
    }
}
