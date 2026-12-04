# WashMyBelly CLI - Ajustes do Windows
# Port de omniget-core/src/core/washmybelly/tweaks (GPL-3.0). Catalogos: ajustes do OmniGet (GPL-3.0),
# Win11Debloat (MIT), WinUtil (MIT), Sophia Script (MIT). Cada aplicacao guarda os valores anteriores
# do registro, entao o desfazer volta exatamente ao estado de antes (e nao a um "padrao" generico).

$script:HiveMap = @{ HKLM = 'HKEY_LOCAL_MACHINE'; HKCU = 'HKEY_CURRENT_USER'; HKCR = 'HKEY_CLASSES_ROOT'; HKU = 'HKEY_USERS' }
$script:PowerSchemes = @{ balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'; high = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; ultimate = 'e9a42b02-d5df-448d-aa00-03f14749eb61'; power_saver = 'a1841308-3541-4fab-bc81-f71556f20b4a' }

# ---------------------------------------------------------------- .reg -> operacoes

function ConvertFrom-RegFile([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $text = if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { [Text.Encoding]::Unicode.GetString($bytes) } else { [Text.Encoding]::UTF8.GetString($bytes) }
    $ops = @()
    $hive = $null; $key = $null
    $lines = $text -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $l = $lines[$i].Trim()
        while ($l.EndsWith('\') -and $i + 1 -lt $lines.Count) { $i++; $l = $l.Substring(0, $l.Length - 1) + $lines[$i].Trim() }
        if (-not $l -or $l.StartsWith(';') -or $l.StartsWith('Windows Registry')) { continue }
        if ($l -match '^\[(-?)([A-Z_]+)\\(.+)\]$') {
            $del = $Matches[1] -eq '-'
            $h = ($script:HiveMap.GetEnumerator() | Where-Object { $_.Value -eq $Matches[2] } | Select-Object -First 1).Key
            $hive = $h; $key = $Matches[3]
            if ($del) { $ops += [pscustomobject]@{ op = 'reg_delete'; hive = $hive; key = $key; name = $null }; $hive = $null }
            continue
        }
        if (-not $hive) { continue }
        if ($l -match '^(?:"((?:[^"\\]|\\.)*)"|@)=(.*)$') {
            $name = if ($l.StartsWith('@')) { '' } else { $Matches[1] -replace '\\(.)', '$1' }
            $v = $Matches[2]
            if ($v -eq '-') { $ops += [pscustomobject]@{ op = 'reg_delete'; hive = $hive; key = $key; name = $name }; continue }
            if ($v -match '^dword:([0-9a-fA-F]{1,8})$') { $ops += [pscustomobject]@{ op = 'reg_set'; hive = $hive; key = $key; name = $name; kind = 'REG_DWORD'; data = [string][Convert]::ToUInt32($Matches[1], 16) }; continue }
            if ($v -match '^"((?:[^"\\]|\\.)*)"$') { $ops += [pscustomobject]@{ op = 'reg_set'; hive = $hive; key = $key; name = $name; kind = 'REG_SZ'; data = ($Matches[1] -replace '\\(.)', '$1') }; continue }
            if ($v -match '^hex\(b\):(.*)$') {
                $b = @($Matches[1] -split ',' | Where-Object { $_ } | ForEach-Object { [Convert]::ToByte($_.Trim(), 16) })
                $ops += [pscustomobject]@{ op = 'reg_set'; hive = $hive; key = $key; name = $name; kind = 'REG_QWORD'; data = [string][BitConverter]::ToUInt64([byte[]]($b + @(0) * 8)[0..7], 0) }; continue
            }
            if ($v -match '^hex(\((\d)\))?:(.*)$') {
                $b = [byte[]]@($Matches[3] -split ',' | Where-Object { $_.Trim() } | ForEach-Object { [Convert]::ToByte($_.Trim(), 16) })
                $kind = switch ($Matches[2]) { '2' { 'REG_EXPAND_SZ_HEX' } '7' { 'REG_MULTI_SZ_HEX' } default { 'REG_BINARY' } }
                $ops += [pscustomobject]@{ op = 'reg_set'; hive = $hive; key = $key; name = $name; kind = $kind; bytes = $b }; continue
            }
        }
    }
    return $ops
}

# ---------------------------------------------------------------- catalogo

$script:TweakCatalog = $null
function Get-TweakCatalog {
    if ($script:TweakCatalog) { return $script:TweakCatalog }
    $items = New-Object System.Collections.Generic.List[object]
    $groups = @{}
    $regDir = Join-Path $WMB.Data 'win11debloat-features\Regfiles'
    foreach ($f in @('tweaks\ours.json', 'win11debloat-features\features.json', 'winutil-tweaks\tweaks.json', 'sophia-tweaks\tweaks.json')) {
        $j = Read-JsonFile $f
        foreach ($g in @($j.groups)) { if ($g) { $groups[$g.id] = $g } }
        foreach ($t in @($j.items)) {
            $ops = @($t.ops)
            if ($t.ops_reg) { try { $ops = @(ConvertFrom-RegFile (Join-Path $regDir $t.ops_reg)) } catch { continue } }
            $ops = @($ops | Where-Object { $_ })
            if ($ops.Count -eq 0) { continue }
            $grp = $t.group
            if (-not $grp) { foreach ($g in $groups.Values) { if (@($g.members) -contains $t.id) { $grp = $g.id } } }
            $items.Add([pscustomobject]@{
                Id = $t.id; Label = $t.label; Description = $t.description; Category = $t.category; Risk = $t.risk; Restart = [bool]$t.needs_restart
                Warning = $t.warning; Source = $t.source; Ops = $ops; MinBuild = $t.applies.min_build; MaxBuild = $t.applies.max_build
                Editions = @($t.applies.editions); Requires = @($t.requires); Group = $grp
            })
        }
    }
    foreach ($it in $items) { if (-not $it.Group) { foreach ($g in $groups.Values) { if (@($g.members) -contains $it.Id) { $it.Group = $g.id } } } }
    $script:TweakCatalog = [pscustomobject]@{ Items = $items.ToArray(); Groups = $groups }
    return $script:TweakCatalog
}

function Get-WinBuild { try { return [int](Get-RegValue 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber') } catch { return 0 } }
function Get-WinEdition { return [string](Get-RegValue 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID') }

function Test-TweakApplies($T) {
    $b = Get-WinBuild
    if ($T.MinBuild -and $b -lt $T.MinBuild) { return "precisa do build $($T.MinBuild) ou mais novo" }
    if ($T.MaxBuild -and $b -gt $T.MaxBuild) { return "so ate o build $($T.MaxBuild)" }
    $ed = @($T.Editions | Where-Object { $_ })
    if ($ed.Count -gt 0) { $cur = Get-WinEdition; if (-not ($ed | Where-Object { $cur -like "*$_*" })) { return ('so nas edicoes ' + ($ed -join ', ')) } }
    if ($T.Requires -contains 'hags') {
        $ok = $false
        try { $ok = ($null -ne (Get-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode')) -or ([Environment]::OSVersion.Version.Build -ge 19041) } catch {}
        if (-not $ok) { return 'a placa de video nao suporta' }
    }
    return $null
}

function Test-TweakNeedsAdmin($T) { foreach ($o in $T.Ops) { if ($o.op -ne 'reg_set' -and $o.op -ne 'reg_delete') { return $true }; if ($o.hive -ne 'HKCU') { return $true } }; return $false }

# ---------------------------------------------------------------- leitura/escrita do registro

function Get-RegRaw([string]$Hive, [string]$Key, [string]$Name) {
    $root = switch ($Hive) { 'HKLM' { [Microsoft.Win32.Registry]::LocalMachine } 'HKCU' { [Microsoft.Win32.Registry]::CurrentUser } 'HKCR' { [Microsoft.Win32.Registry]::ClassesRoot } 'HKU' { [Microsoft.Win32.Registry]::Users } }
    try {
        $k = $root.OpenSubKey($Key)
        if (-not $k) { return [pscustomobject]@{ KeyExists = $false; Exists = $false; Kind = $null; Value = $null } }
        try {
            if ($null -eq $Name) { return [pscustomobject]@{ KeyExists = $true; Exists = $true; Kind = $null; Value = $null } }
            if (-not ($k.GetValueNames() -contains $Name)) { return [pscustomobject]@{ KeyExists = $true; Exists = $false; Kind = $null; Value = $null } }
            return [pscustomobject]@{ KeyExists = $true; Exists = $true; Kind = [string]$k.GetValueKind($Name); Value = $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames') }
        } finally { $k.Close() }
    } catch { return [pscustomobject]@{ KeyExists = $false; Exists = $false; Kind = $null; Value = $null } }
}

function ConvertTo-RegKindValue($Op) {
    switch ($Op.kind) {
        'REG_DWORD' { return @('DWord', [int][uint32]$Op.data) }
        'REG_QWORD' { return @('QWord', [long][uint64]$Op.data) }
        'REG_SZ' { return @('String', [string]$Op.data) }
        'REG_EXPAND_SZ' { return @('ExpandString', [string]$Op.data) }
        'REG_BINARY' { return @('Binary', [byte[]]$Op.bytes) }
        'REG_EXPAND_SZ_HEX' { return @('ExpandString', ([Text.Encoding]::Unicode.GetString([byte[]]$Op.bytes).TrimEnd([char]0))) }
        'REG_MULTI_SZ_HEX' { return @('MultiString', [string[]]([Text.Encoding]::Unicode.GetString([byte[]]$Op.bytes).TrimEnd([char]0) -split [char]0)) }
    }
    return @('String', [string]$Op.data)
}

function Test-OpState($Op) {
    switch ($Op.op) {
        'reg_set' {
            $cur = Get-RegRaw $Op.hive $Op.key $Op.name
            if (-not $cur.Exists) { return $false }
            $kv = ConvertTo-RegKindValue $Op
            if ($kv[1] -is [array]) { return ((@($cur.Value) -join '|') -eq (@($kv[1]) -join '|')) }
            if ($kv[0] -eq 'DWord') { return ([uint32]([int64]$cur.Value -band 0xFFFFFFFF) -eq [uint32]$Op.data) }
            return ("$($cur.Value)" -eq "$($kv[1])")
        }
        'reg_delete' { $cur = Get-RegRaw $Op.hive $Op.key $Op.name; return (-not $cur.Exists) }
        'power_setting' { $g = Get-ActiveSchemeGuid; return ($g -eq $script:PowerSchemes[$Op.scheme]) }
        'optional_feature' {
            try { $f = Get-WindowsOptionalFeature -Online -FeatureName $Op.name -ErrorAction Stop; return (($f.State -eq 'Enabled') -eq [bool]$Op.enabled) } catch { return $false }
        }
    }
    return $false
}

function Get-TweakState($T) {
    $on = 0; $n = 0
    foreach ($o in $T.Ops) { if ($o.op -eq 'optional_feature') { continue }; $n++; if (Test-OpState $o) { $on++ } }
    if ($n -eq 0) { return 'desconhecido' }
    if ($on -eq $n) { return 'aplicado' }
    if ($on -gt 0) { return 'parcial' }
    return 'nao'
}

function Get-ActiveSchemeGuid {
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments '/getactivescheme' -TimeoutSec 20
    if ($r.StdOut -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { return $Matches[1].ToLower() }
    return $null
}

function Set-RegOp($Op) {
    $path = 'Registry::' + $script:HiveMap[$Op.hive] + '\' + $Op.key
    if ($Op.op -eq 'reg_delete') {
        if ($null -eq $Op.name) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop } }
        else { Remove-ItemProperty -LiteralPath $path -Name $Op.name -ErrorAction SilentlyContinue }
        return
    }
    if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
    $kv = ConvertTo-RegKindValue $Op
    $name = if ($Op.name) { $Op.name } else { '(default)' }
    New-ItemProperty -LiteralPath $path -Name $name -PropertyType $kv[0] -Value $kv[1] -Force -ErrorAction Stop | Out-Null
}

# Desfazer: volta cada valor ao que era antes. Chaves inteiras apagadas voltam pelo .reg de backup.
Register-UndoHandler 'tweak_restore' {
    param($u)
    foreach ($p in @($u.prev)) {
        $path = 'Registry::' + $script:HiveMap[$p.hive] + '\' + $p.key
        switch ($p.state) {
            'absent_key' { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue } }
            'absent' { Remove-ItemProperty -LiteralPath $path -Name $p.name -ErrorAction SilentlyContinue }
            'value' {
                if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force | Out-Null }
                $val = $p.value
                if ($p.kind -eq 'Binary') { $val = [byte[]]@($p.value) } elseif ($p.kind -eq 'MultiString') { $val = [string[]]@($p.value) }
                $nm = if ($p.name) { $p.name } else { '(default)' }
                New-ItemProperty -LiteralPath $path -Name $nm -PropertyType $p.kind -Value $val -Force | Out-Null
            }
            'regfile' { if (Test-Path -LiteralPath $p.file) { Import-RegFile $p.file } }
            'power' { [void](Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments ('/setactive ' + $p.guid) -TimeoutSec 20) }
            'feature' {
                if ($p.enabled) { Enable-WindowsOptionalFeature -Online -FeatureName $p.name -NoRestart -All -ErrorAction SilentlyContinue | Out-Null }
                else { Disable-WindowsOptionalFeature -Online -FeatureName $p.name -NoRestart -ErrorAction SilentlyContinue | Out-Null }
            }
        }
    }
    "ajuste '$($u.label)' desfeito"
}

function Invoke-Tweak($T) {
    $why = Test-TweakApplies $T
    if ($why) { return @($false, "nao se aplica: $why") }
    if ((Test-TweakNeedsAdmin $T) -and -not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
    if ($WMB.DryRun) { return @($true, 'simulacao') }
    $prev = @()
    $seen = @{}
    foreach ($o in $T.Ops) {
        switch ($o.op) {
            { $_ -in @('reg_set', 'reg_delete') } {
                $k = "$($o.hive)\$($o.key)|$($o.name)"
                if ($seen.ContainsKey($k)) { continue }
                $seen[$k] = $true
                if ($o.op -eq 'reg_delete' -and $null -eq $o.name) {
                    $full = "$($o.hive)\$($o.key)"
                    if (Test-RegKey $full) {
                        $file = Join-Path $WMB.State ('regbackup\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-tweak-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) + '.reg')
                        if (Export-RegKey $full $file) { $prev += @{ state = 'regfile'; file = $file } }
                    }
                    continue
                }
                $cur = Get-RegRaw $o.hive $o.key $o.name
                if (-not $cur.KeyExists) { $prev += @{ state = 'absent_key'; hive = $o.hive; key = $o.key } }
                elseif (-not $cur.Exists) { $prev += @{ state = 'absent'; hive = $o.hive; key = $o.key; name = $o.name } }
                else { $prev += @{ state = 'value'; hive = $o.hive; key = $o.key; name = $o.name; kind = $cur.Kind; value = $cur.Value } }
            }
            'power_setting' { $g = Get-ActiveSchemeGuid; if ($g) { $prev += @{ state = 'power'; guid = $g } } }
            'optional_feature' {
                try { $f = Get-WindowsOptionalFeature -Online -FeatureName $o.name -ErrorAction Stop; $prev += @{ state = 'feature'; name = $o.name; enabled = ($f.State -eq 'Enabled') } } catch {}
            }
        }
    }
    # chaves que nao existiam: desfazer apaga so a chave mais alta criada
    $errors = @()
    foreach ($o in $T.Ops) {
        try {
            switch ($o.op) {
                { $_ -in @('reg_set', 'reg_delete') } { Set-RegOp $o }
                'power_setting' {
                    $guid = $script:PowerSchemes[$o.scheme]
                    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments "/setactive $guid" -TimeoutSec 20
                    if ($r.ExitCode -ne 0 -and $o.scheme -eq 'ultimate') {
                        [void](Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments "-duplicatescheme $guid $guid" -TimeoutSec 20)
                        $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments "/setactive $guid" -TimeoutSec 20
                    }
                    if ($r.ExitCode -ne 0) { throw "powercfg falhou: $($r.StdOut.Trim())" }
                }
                'optional_feature' {
                    if ($o.enabled) { Enable-WindowsOptionalFeature -Online -FeatureName $o.name -NoRestart -All -ErrorAction Stop | Out-Null }
                    else { Disable-WindowsOptionalFeature -Online -FeatureName $o.name -NoRestart -ErrorAction Stop | Out-Null }
                }
            }
        } catch { $errors += $_.Exception.Message }
    }
    Add-Receipt 'tweaks' 'apply' $T.Label @{ type = 'tweak_restore'; label = $T.Label; prev = $prev }
    if ($errors.Count -gt 0) { return @($false, ('aplicado em parte: ' + ($errors | Select-Object -First 2) -join '; ')) }
    return @($true, $(if ($T.Restart) { 'aplicado (reinicie para valer)' } else { 'aplicado' }))
}

function Invoke-TweakDefault($T) {
    # "voltar ao padrao" pelo catalogo, para quem aplicou fora do WashMyBelly
    $src = @((Read-JsonFile 'tweaks\ours.json').items) + @((Read-JsonFile 'winutil-tweaks\tweaks.json').items) + @((Read-JsonFile 'sophia-tweaks\tweaks.json').items) + @((Read-JsonFile 'win11debloat-features\features.json').items)
    $raw = $src | Where-Object { $_.id -eq $T.Id } | Select-Object -First 1
    $ops = @()
    if ($raw.default_reg) { $ops = @(ConvertFrom-RegFile (Join-Path $WMB.Data ('win11debloat-features\Regfiles\' + $raw.default_reg))) }
    elseif ($raw.default_ops) { $ops = @($raw.default_ops) }
    if ($ops.Count -eq 0) { return @($false, 'o catalogo nao tem o padrao deste ajuste; use o Historico para desfazer') }
    $d = [pscustomobject]@{ Id = $T.Id + '.default'; Label = ($T.Label + ' (padrao)'); Ops = $ops; Restart = $T.Restart; MinBuild = $null; MaxBuild = $null; Editions = @(); Requires = @() }
    return (Invoke-Tweak $d)
}

$script:TweakCatPt = @{ gaming = 'Jogos'; updates = 'Atualizacoes'; taskbar_start = 'Barra/Iniciar'; hardening = 'Seguranca'; bloat = 'Bloatware'; system = 'Sistema'; network = 'Rede'; performance = 'Desempenho'; appearance = 'Aparencia'; explorer = 'Explorador'; ai = 'IA/Copilot'; features = 'Recursos' }

function Show-TweaksList([string]$Category = '') {
    $cat = Get-TweakCatalog
    $items = @($cat.Items | Where-Object { (-not $Category -or $_.Category -eq $Category) -and -not (Test-TweakApplies $_) })
    Write-Info 'Lendo o estado atual de cada ajuste...'
    $states = @{}; foreach ($t in $items) { $states[$t.Id] = Get-TweakState $t }
    $sel = Select-Items -Title ('Ajustes' + $(if ($Category) { ' - ' + (T $script:TweakCatPt[$Category]) } else { '' })) -Items $items `
        -Hint 'Marque e confirme com ok. Ajustes do mesmo grupo sao alternativas (escolha um). Tudo pode ser desfeito no Historico.' -Columns @(
        @('Estado', 9, { param($t) $states[$t.Id] }),
        @('Risco', 9, { param($t) switch ($t.Risk) { 'extreme' { 'EXTREMO' } 'destructive' { 'alto' } default { 'baixo' } } }),
        @('Ajuste', 58, { param($t) $t.Label }),
        @('Fonte', 12, { param($t) $t.Source }),
        @('Admin', 5, { param($t) if (Test-TweakNeedsAdmin $t) { 'sim' } else { '' } })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    $a = Show-Menu ("{0} ajuste(s)" -f $sel.Count) @(@('apply', 'Aplicar'), @('default', 'Voltar ao padrao do Windows'), @('info', 'Ver detalhes'))
    if ($a -eq '0') { return }
    if ($a -eq 'info') {
        foreach ($t in $sel) {
            Write-Sub $t.Label
            Write-Info $t.Description
            if ($t.Warning) { Write-Warn $t.Warning }
            foreach ($o in ($t.Ops | Select-Object -First 8)) { Write-Dim ("  {0} {1}\{2} {3} = {4}" -f $o.op, $o.hive, $o.key, $o.name, $(if ($o.data) { $o.data } elseif ($o.scheme) { $o.scheme } elseif ($o.op -eq 'optional_feature') { "$($o.name) -> $($o.enabled)" } else { '' })) }
        }
        Wait-Key; return
    }
    $groups = $sel | Where-Object { $_.Group } | Group-Object Group | Where-Object { $_.Count -gt 1 }
    if ($groups -and $a -eq 'apply') { Write-Warn ('Mais de um ajuste do mesmo grupo marcado (' + (($groups | ForEach-Object { $_.Name }) -join ', ') + '); o ultimo vence.') }
    $ext = @($sel | Where-Object { $_.Risk -eq 'extreme' -or $_.Warning })
    foreach ($t in $ext) { Write-Warn ("$($t.Label): " + $(if ($t.Warning) { $t.Warning } else { 'risco extremo' })) }
    if (-not (Confirm-Wmb ("Continuar com {0} ajuste(s)?" -f $sel.Count))) { return }
    if ((Test-IsAdmin) -and (Confirm-Wmb 'Criar um ponto de restauracao antes?' -DefaultYes)) { [void](New-WmbRestorePoint 'WashMyBelly - ajustes') }
    $restart = $false
    foreach ($t in $sel) {
        $r = if ($a -eq 'apply') { Invoke-Tweak $t } else { Invoke-TweakDefault $t }
        if ($r[0]) { Write-Ok ("$($t.Label): $($r[1])"); if ($t.Restart) { $restart = $true } } else { Write-Warn ("$($t.Label): $($r[1])") }
    }
    if ($restart) { Write-Warn 'Alguns ajustes so valem depois de reiniciar o PC.' }
    elseif (Confirm-Wmb 'Reiniciar o Explorador agora para ver as mudancas da barra/menu?') {
        if (-not $WMB.DryRun) { Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1; if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe } }
    }
    Wait-Key
}

function Show-TweaksMenu {
    while ($true) {
        $cat = Get-TweakCatalog
        # a virgula impede o PowerShell de "achatar" um array de um elemento so
        $opts = @(, @('*', 'Todos os ajustes', ("{0} no catalogo" -f $cat.Items.Count)))
        foreach ($c in ($cat.Items | Group-Object Category | Sort-Object Name)) { $opts += , @($c.Name, $script:TweakCatPt[$c.Name], ("{0} ajustes" -f $c.Count)) }
        $c = Show-Menu 'Ajustes do Windows' $opts
        if ($c -eq '0') { return }
        if ($c -eq '*') { Show-TweaksList } else { Show-TweaksList $c }
    }
}
