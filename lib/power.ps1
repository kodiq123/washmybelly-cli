# WashMyBelly CLI - Energia
# Port de omniget-core/src/core/washmybelly/power (GPL-3.0), parte do Windows: planos de energia (powercfg),
# plano Desempenho Maximo, o que impede o PC de dormir, hibernacao e relatorio de bateria.

function Get-PowerSchemes {
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments '/list' -TimeoutSec 20
    $out = @()
    foreach ($l in ($r.StdOut -split "`r?`n")) {
        if ($l -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+?)\)(\s*\*)?') {
            $out += [pscustomobject]@{ Guid = $Matches[1].ToLower(); Name = $Matches[2]; Active = [bool]$Matches[3] }
        }
    }
    return $out
}

Register-UndoHandler 'power_scheme' {
    param($u)
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments ('/setactive ' + $u.guid) -TimeoutSec 20
    if ($r.ExitCode -ne 0) { throw 'powercfg falhou' }
    "plano de energia voltou para $($u.name)"
}

function Set-PowerScheme($S) {
    $cur = Get-PowerSchemes | Where-Object { $_.Active } | Select-Object -First 1
    if ($WMB.DryRun) { Write-Dim "[simulacao] powercfg /setactive $($S.Guid)"; return }
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments ('/setactive ' + $S.Guid) -TimeoutSec 20
    if ($r.ExitCode -ne 0) { Write-Err ('powercfg: ' + $r.StdOut.Trim()); return }
    Add-Receipt 'power' 'set_scheme' "plano: $($S.Name)" $(if ($cur) { @{ type = 'power_scheme'; guid = $cur.Guid; name = $cur.Name } } else { $null })
    Write-Ok "Plano ativo: $($S.Name)"
}

function Show-PowerSchemes {
    $list = @(Get-PowerSchemes)
    $pick = Select-Items -Title 'Planos de energia' -Single -Items $list -Columns @(@('Ativo', 6, { param($s) if ($s.Active) { '*' } else { '' } }), @('Plano', 40, { param($s) $s.Name }), @('GUID', 36, { param($s) $s.Guid }))
    if ($pick -and $pick.Count) { Set-PowerScheme $pick[0]; Wait-Key }
}

function Add-UltimateScheme {
    $tpl = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
    $have = Get-PowerSchemes | Where-Object { $_.Name -match 'Ultimate|M.ximo|Desempenho M' } | Select-Object -First 1
    if ($have) { Write-Info "Ja existe: $($have.Name)"; if (Confirm-Wmb 'Ativar?' -DefaultYes) { Set-PowerScheme $have }; Wait-Key; return }
    if (-not (Assert-Admin 'Criar o plano Desempenho Maximo')) { Wait-Key; return }
    Write-Warn 'O plano Desempenho Maximo gasta mais energia e esquenta mais; em notebook use so na tomada.'
    if (-not (Confirm-Wmb 'Criar e ativar?')) { return }
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments "-duplicatescheme $tpl" -TimeoutSec 20
    if ($r.StdOut -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        Set-PowerScheme ([pscustomobject]@{ Guid = $Matches[1]; Name = 'Desempenho Maximo' })
    } else { Write-Err 'O Windows nao criou o plano (edicao sem suporte?).' }
    Wait-Key
}

function Show-SleepBlockers {
    if (-not (Assert-Admin 'Ver o que impede o PC de dormir')) { Wait-Key; return }
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments '/requests' -TimeoutSec 30
    Write-Title 'O que esta impedindo o PC de dormir'
    Write-Host $r.StdOut
    Wait-Key
}

function Set-Hibernation {
    $on = Test-Path -LiteralPath (Join-Path $env:SystemDrive 'hiberfil.sys')
    $size = 0; try { $size = (Get-Item -LiteralPath (Join-Path $env:SystemDrive 'hiberfil.sys') -Force -ErrorAction Stop).Length } catch {}
    Write-Info ((T "Hibernacao: {0}{1}") -f (T $(if ($on) { 'ligada' } else { 'desligada' })), $(if ($size) { ' ' + ((T '(hiberfil.sys ocupa {0})') -f (Format-Size $size)) } else { '' }))
    Write-Dim 'Desligar libera o hiberfil.sys, mas tambem desliga a Inicializacao Rapida.'
    if (-not (Assert-Admin 'Mudar a hibernacao')) { Wait-Key; return }
    if (-not (Confirm-Wmb $(if ($on) { 'Desligar a hibernacao?' } else { 'Ligar a hibernacao?' }))) { return }
    if (-not $WMB.DryRun) {
        [void](Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments $(if ($on) { '/hibernate off' } else { '/hibernate on' }) -TimeoutSec 30)
        Add-Receipt 'power' 'hibernate' $(if ($on) { 'hibernacao desligada' } else { 'hibernacao ligada' })
    }
    Write-Ok 'Feito.'
    Wait-Key
}

function Show-BatteryReport {
    $f = Join-Path $WMB.State 'battery-report.html'
    $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments ('/batteryreport /output "' + $f + '"') -TimeoutSec 60
    if (Test-Path -LiteralPath $f) { Write-Ok "Relatorio em $f"; Start-Process $f } else { Write-Warn 'Sem bateria ou o Windows nao gerou o relatorio.' }
    try {
        $b = Get-CimInstance Win32_Battery -ErrorAction Stop
        foreach ($x in $b) { Write-Info ("Bateria: {0}% ({1})" -f $x.EstimatedChargeRemaining, $(switch ($x.BatteryStatus) { 1 { 'descarregando' } 2 { 'na tomada' } default { "estado $($x.BatteryStatus)" } })) }
        $full = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue | Select-Object -First 1
        $design = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($full -and $design -and $design.DesignedCapacity) { Write-Info ("Saude: {0}% da capacidade original" -f [int](100 * $full.FullChargedCapacity / $design.DesignedCapacity)) }
    } catch {}
    Wait-Key
}

function Show-PowerMenu {
    while ($true) {
        $cur = Get-PowerSchemes | Where-Object { $_.Active } | Select-Object -First 1
        $c = Show-Menu ("Energia - plano atual: " + $(if ($cur) { $cur.Name } else { '?' })) @(
            @('scheme', 'Trocar plano de energia', ''),
            @('ultimate', 'Plano Desempenho Maximo', 'cria se nao existir (admin)'),
            @('requests', 'O que impede o PC de dormir', 'admin'),
            @('hib', 'Hibernacao', 'ligar/desligar (admin)'),
            @('battery', 'Bateria', 'saude e relatorio')
        )
        switch ($c) { '0' { return } 'scheme' { Show-PowerSchemes } 'ultimate' { Add-UltimateScheme } 'requests' { Show-SleepBlockers } 'hib' { Set-Hibernation } 'battery' { Show-BatteryReport } }
    }
}
