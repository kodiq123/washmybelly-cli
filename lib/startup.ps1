# WashMyBelly CLI - Inicializacao
# Port de omniget-core/src/core/washmybelly/startup (GPL-3.0): chaves Run/RunOnce, pasta Inicializar,
# tarefas agendadas no logon/boot e servicos automaticos de terceiros. Desativar usa StartupApproved,
# o mesmo mecanismo do Gerenciador de Tarefas, entao da para reativar por la tambem.

$script:ApprovedBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'

function Get-ApprovedMap([string]$Hive, [string]$Sub) {
    $m = @{}
    $k = Convert-RegPath ("$Hive\$($script:ApprovedBase)\$Sub")
    $p = Get-Item -LiteralPath $k -ErrorAction SilentlyContinue
    if (-not $p) { return $m }
    foreach ($n in $p.GetValueNames()) {
        $v = $p.GetValue($n)
        if ($v -is [byte[]] -and $v.Length -gt 0) { $m[$n.ToLower()] = (($v[0] -band 1) -eq 0) }
    }
    return $m
}

function Get-ExePath([string]$Command) {
    $c = Expand-EnvText $Command
    if (-not $c) { return '' }
    $c = $c.Trim()
    if ($c.StartsWith('"')) { $e = $c.IndexOf('"', 1); if ($e -gt 0) { return $c.Substring(1, $e - 1) } }
    $m = [regex]::Match($c, '^(.+?\.(exe|com|bat|cmd|lnk))(\s|$)', 'IgnoreCase')
    if ($m.Success) { return $m.Groups[1].Value }
    return ($c -split '\s+')[0]
}

function Test-SystemPath([string]$Path) {
    $p = Get-NormPath $Path
    if (-not $p) { return $false }
    return ($p.StartsWith((Get-NormPath $env:SystemRoot) + '\'))
}

function Get-FileCompany([string]$Path) {
    try { if ($Path -and [IO.File]::Exists($Path)) { return (Get-Item -LiteralPath $Path).VersionInfo.CompanyName } } catch {}
    return $null
}

function Get-StartupItems([switch]$IncludeSystem) {
    $items = New-Object System.Collections.Generic.List[object]
    $keys = @(
        @('HKCU', 'Software\Microsoft\Windows\CurrentVersion\Run', 'Run', 'run'),
        @('HKCU', 'Software\Microsoft\Windows\CurrentVersion\RunOnce', 'Run', 'run_once'),
        @('HKLM', 'Software\Microsoft\Windows\CurrentVersion\Run', 'Run', 'run'),
        @('HKLM', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'Run32', 'run'),
        @('HKLM', 'Software\Microsoft\Windows\CurrentVersion\RunOnce', 'Run', 'run_once'),
        @('HKLM', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce', 'Run32', 'run_once')
    )
    $amaps = @{}
    foreach ($k in $keys) {
        $full = $k[0] + '\' + $k[1]
        $key = Get-Item -LiteralPath (Convert-RegPath $full) -ErrorAction SilentlyContinue
        if (-not $key) { continue }
        $mk = $k[0] + '|' + $k[2]
        if (-not $amaps.ContainsKey($mk)) { $amaps[$mk] = Get-ApprovedMap $k[0] $k[2] }
        foreach ($n in $key.GetValueNames()) {
            if (-not $n) { continue }
            $data = [string]$key.GetValue($n, '', 'DoNotExpandEnvironmentNames')
            $exe = Get-ExePath $data
            $sys = Test-SystemPath $exe
            if ($sys -and -not $IncludeSystem) { continue }
            $en = $amaps[$mk][$n.ToLower()]; if ($null -eq $en) { $en = $true }
            $items.Add([pscustomobject]@{
                Kind = $k[3]; Name = $n; Scope = $(if ($k[0] -eq 'HKCU') { 'usuario' } else { 'sistema' }); Location = $full; Command = $data
                Enabled = $en; NeedsAdmin = ($k[0] -eq 'HKLM'); Hive = $k[0]; Sub = $k[2]; ValueName = $n; Exe = $exe; Company = (Get-FileCompany $exe)
                CanToggle = ($k[3] -eq 'run' -and -not $sys); Missing = ($exe -and $exe.Contains('\') -and -not [IO.File]::Exists($exe))
            })
        }
    }
    foreach ($f in @(@((Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'), 'HKCU'), @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\StartUp'), 'HKLM'))) {
        if (-not (Test-Path -LiteralPath $f[0])) { continue }
        $map = Get-ApprovedMap $f[1] 'StartupFolder'
        foreach ($e in (Get-ChildItem -LiteralPath $f[0] -File -Force -ErrorAction SilentlyContinue)) {
            if ($e.Name -ieq 'desktop.ini') { continue }
            $en = $map[$e.Name.ToLower()]; if ($null -eq $en) { $en = $true }
            $target = $e.FullName
            if ($e.Extension -ieq '.lnk') { try { $target = (New-Object -ComObject WScript.Shell).CreateShortcut($e.FullName).TargetPath } catch {} }
            $items.Add([pscustomobject]@{
                Kind = 'startup_folder'; Name = $e.BaseName; Scope = $(if ($f[1] -eq 'HKCU') { 'usuario' } else { 'sistema' }); Location = $e.FullName; Command = $target
                Enabled = $en; NeedsAdmin = ($f[1] -eq 'HKLM'); Hive = $f[1]; Sub = 'StartupFolder'; ValueName = $e.Name; Exe = $target; Company = (Get-FileCompany $target)
                CanToggle = $true; Missing = ($target -and -not (Test-Path -LiteralPath $target))
            })
        }
    }
    try {
        foreach ($t in (Get-ScheduledTask -ErrorAction Stop)) {
            if ($t.TaskPath -like '\Microsoft\*' -and -not $IncludeSystem) { continue }
            $trig = @($t.Triggers | ForEach-Object { $_.CimClass.CimClassName })
            $logon = $trig -contains 'MSFT_TaskLogonTrigger'
            $boot = $trig -contains 'MSFT_TaskBootTrigger'
            if (-not ($logon -or $boot)) { continue }
            $ex = ''; foreach ($a in @($t.Actions)) { if ($a.Execute) { $ex = (Expand-EnvText ("$($a.Execute)".Trim('"'))); break } }
            $items.Add([pscustomobject]@{
                Kind = 'task'; Name = $t.TaskName; Scope = $(if ($boot) { 'sistema' } else { 'usuario' }); Location = ($t.TaskPath + $t.TaskName); Command = $ex
                Enabled = ($t.State -ne 'Disabled'); NeedsAdmin = $true; Hive = ''; Sub = ''; ValueName = ''; Exe = $ex; Company = (Get-FileCompany $ex)
                CanToggle = ($t.TaskPath -notlike '\Microsoft\*'); Missing = $false; TaskPath = $t.TaskPath
            })
        }
    } catch {}
    try {
        foreach ($s in (Get-CimInstance Win32_Service -ErrorAction Stop)) {
            if ($s.StartMode -ne 'Auto') { continue }
            $exe = Get-ExePath $s.PathName
            $company = Get-FileCompany $exe
            $ms = ($company -and $company -like 'Microsoft*') -or (Test-SystemPath $exe -and -not $company)
            if ($ms -and -not $IncludeSystem) { continue }
            if (Test-SystemPath $exe -and -not $IncludeSystem) { continue }
            $items.Add([pscustomobject]@{
                Kind = 'service'; Name = $s.DisplayName; Scope = 'sistema'; Location = $s.Name; Command = $s.PathName
                Enabled = $true; NeedsAdmin = $true; Hive = ''; Sub = ''; ValueName = $s.Name; Exe = $exe; Company = $company
                CanToggle = -not $ms; Missing = $false; Running = ($s.State -eq 'Running')
            })
        }
    } catch {}
    return @($items | Sort-Object @{ e = { -not $_.Enabled } }, Kind, @{ e = { $_.Name.ToLower() } })
}

# StartupApproved: 02 = ativo, 03 = desativado, seguido do horario (FILETIME)
function Set-StartupApproved($Item, [bool]$Enable) {
    $key = Convert-RegPath ("$($Item.Hive)\$($script:ApprovedBase)\$($Item.Sub)")
    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
    $bytes = New-Object byte[] 12
    $bytes[0] = $(if ($Enable) { 2 } else { 3 })
    if (-not $Enable) { [BitConverter]::GetBytes([DateTime]::Now.ToFileTime()).CopyTo($bytes, 4) }
    Set-ItemProperty -LiteralPath $key -Name $Item.ValueName -Value $bytes -Type Binary -ErrorAction Stop
}

Register-UndoHandler 'startup_approved' {
    param($u)
    Set-StartupApproved ([pscustomobject]@{ Hive = $u.hive; Sub = $u.sub; ValueName = $u.name }) ([bool]$u.enable)
    "inicializacao de $($u.name) " + $(if ($u.enable) { 'reativada' } else { 'desativada' })
}
Register-UndoHandler 'task_state' {
    param($u)
    $tp = $u.path.Substring(0, $u.path.LastIndexOf('\') + 1); $tn = $u.path.Substring($u.path.LastIndexOf('\') + 1)
    if ($u.enable) { Enable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null } else { Disable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null }
    "tarefa $($u.path) " + $(if ($u.enable) { 'reativada' } else { 'desativada' })
}

function Set-StartupItemState($Item, [bool]$Enable) {
    if (-not $Item.CanToggle) { return @($false, 'item do Windows; nao mexemos') }
    if ($Item.NeedsAdmin -and -not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
    if ($WMB.DryRun) { return @($true, 'simulacao') }
    try {
        switch ($Item.Kind) {
            { $_ -in @('run', 'startup_folder') } {
                Set-StartupApproved $Item $Enable
                Add-Receipt 'startup' $(if ($Enable) { 'enable' } else { 'disable' }) $Item.Name @{ type = 'startup_approved'; hive = $Item.Hive; sub = $Item.Sub; name = $Item.ValueName; enable = (-not $Enable) }
            }
            'task' {
                if ($Enable) { Enable-ScheduledTask -TaskPath $Item.TaskPath -TaskName $Item.Name -ErrorAction Stop | Out-Null }
                else { Disable-ScheduledTask -TaskPath $Item.TaskPath -TaskName $Item.Name -ErrorAction Stop | Out-Null }
                Add-Receipt 'startup' $(if ($Enable) { 'task_enable' } else { 'task_disable' }) $Item.Location @{ type = 'task_state'; path = $Item.Location; enable = (-not $Enable) }
            }
            'service' {
                $svc = Get-Service -Name $Item.ValueName -ErrorAction Stop
                $old = "$($svc.StartType)"
                $new = $(if ($Enable) { 'Automatic' } else { 'Manual' })
                Set-Service -Name $Item.ValueName -StartupType $new -ErrorAction Stop
                Add-Receipt 'startup' 'service' "$($Item.Name): $old -> $new" @{ type = 'service_startup'; name = $Item.ValueName; mode = $old }
            }
        }
        return @($true, $(if ($Enable) { 'ativado' } else { 'desativado' }))
    } catch { return @($false, $_.Exception.Message) }
}

function Remove-StartupEntry($Item) {
    if ($Item.Kind -notin @('run', 'run_once', 'startup_folder')) { return @($false, 'so entradas do registro ou da pasta Inicializar podem ser apagadas') }
    if ($Item.NeedsAdmin -and -not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
    if ($WMB.DryRun) { return @($true, 'simulacao') }
    if ($Item.Kind -eq 'startup_folder') {
        $r = Remove-WmbPath -Path $Item.Location -Destination quarantine -Root (Split-Path -Parent $Item.Location)
        if ($r.Ok) { Add-Receipt 'startup' 'delete' $Item.Location @{ type = 'multi'; items = $r.Undo }; return @($true, 'movido para a quarentena') }
        return @($false, $r.Detail)
    }
    $file = Join-Path $WMB.State ('regbackup\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-startup-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) + '.reg')
    if (-not (Export-RegKey $Item.Location $file)) { return @($false, 'nao foi possivel fazer backup') }
    try { Remove-ItemProperty -LiteralPath (Convert-RegPath $Item.Location) -Name $Item.ValueName -ErrorAction Stop } catch { return @($false, $_.Exception.Message) }
    Add-Receipt 'startup' 'delete' "$($Item.Location)\$($Item.ValueName)" @{ type = 'reg_import'; file = $file; key = $Item.Location }
    return @($true, 'apagado (com backup)')
}

$script:KindPt = @{ run = 'Registro'; run_once = 'Uma vez'; startup_folder = 'Pasta'; task = 'Tarefa'; service = 'Servico' }

function Show-StartupMenu {
    $all = $false
    while ($true) {
        Write-Info 'Lendo itens de inicializacao...'
        $items = @(Get-StartupItems -IncludeSystem:$all)
        $sel = Select-Items -Title ('Inicializacao' + $(if ($all) { ' (incluindo Windows)' } else { '' })) -Items $items `
            -Hint 'Marque itens e confirme com ok para escolher a acao (desativar, ativar, apagar). Digite 0 para voltar.' -Columns @(
            @('Estado', 9, { param($i) if ($i.Enabled) { 'ativo' } else { 'desligado' } }),
            @('Tipo', 9, { param($i) $script:KindPt[$i.Kind] }),
            @('Nome', 30, { param($i) $i.Name }),
            @('Fabricante', 22, { param($i) $i.Company }),
            @('Comando', 60, { param($i) $(if ($i.Missing) { '[ARQUIVO NAO EXISTE] ' } else { '' }) + $i.Command })
        )
        if (-not $sel -or $sel.Count -eq 0) {
            if (-not $all -and (Confirm-Wmb 'Mostrar tambem itens do Windows (somente leitura)?')) { $all = $true; continue }
            return
        }
        $a = Show-Menu ("{0} item(ns) marcado(s)" -f $sel.Count) @(
            @('off', 'Desativar', 'nao inicia mais com o Windows; da para reativar'),
            @('on', 'Ativar', ''),
            @('del', 'Apagar a entrada', 'so para registro/pasta; vai com backup')
        )
        if ($a -eq '0') { continue }
        foreach ($i in $sel) {
            $r = switch ($a) { 'off' { Set-StartupItemState $i $false } 'on' { Set-StartupItemState $i $true } 'del' { Remove-StartupEntry $i } }
            if ($r[0]) { Write-Ok ("$($i.Name): $($r[1])") } else { Write-Warn ("$($i.Name): $($r[1])") }
        }
        Wait-Key
    }
}
