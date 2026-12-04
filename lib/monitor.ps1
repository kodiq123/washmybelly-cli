# WashMyBelly CLI - Monitor
# Port de omniget-core/src/core/washmybelly/monitor (GPL-3.0), parte do Windows: CPU, memoria, GPU (contadores
# "GPU Engine"), disco, rede, bateria, temperatura (ACPI) e processos que mais consomem, com uma nota geral.

function Get-MonitorSnapshot {
    $os = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $load = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
    $memTotal = [double]$os.TotalVisibleMemorySize * 1KB; $memFree = [double]$os.FreePhysicalMemory * 1KB
    # classes CIM de desempenho tem nome fixo em ingles (Get-Counter usa nomes traduzidos)
    $gpu = $null
    try {
        $s = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop | Where-Object { $_.Name -like '*engtype_3D' })
        if ($s.Count) { $gpu = [int][Math]::Min(100, ($s | Measure-Object -Property UtilizationPercentage -Sum).Sum) }
    } catch {}
    $temp = $null
    try {
        $t = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1
        if ($t) { $temp = [int](($t.CurrentTemperature / 10) - 273.15) }
    } catch {}
    $disk = $null
    try { $disk = [int]((Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction Stop).PercentDiskTime) } catch {}
    $bat = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    $uptime = (Get-Date) - $os.LastBootUpTime
    return [pscustomobject]@{
        Cpu = [int]$load; CpuName = $cpu.Name.Trim(); Cores = $cpu.NumberOfLogicalProcessors
        MemUsed = $memTotal - $memFree; MemTotal = $memTotal; MemPct = [int](100 * ($memTotal - $memFree) / $memTotal)
        Gpu = $gpu; Temp = $temp; Disk = $disk; Battery = $(if ($bat) { $bat.EstimatedChargeRemaining } else { $null }); Uptime = $uptime
        Commit = [int](100 * ([double]$os.TotalVirtualMemorySize - [double]$os.FreeVirtualMemory) / [double]$os.TotalVirtualMemorySize)
    }
}

function Get-HealthScore($S) {
    $score = 100; $notes = @()
    if ($S.Cpu -ge 90) { $score -= 25; $notes += 'CPU no limite' } elseif ($S.Cpu -ge 70) { $score -= 10; $notes += 'CPU alta' }
    if ($S.MemPct -ge 90) { $score -= 25; $notes += 'memoria quase cheia' } elseif ($S.MemPct -ge 80) { $score -= 10; $notes += 'memoria alta' }
    if ($null -ne $S.Temp -and $S.Temp -ge 90) { $score -= 25; $notes += 'temperatura muito alta' } elseif ($null -ne $S.Temp -and $S.Temp -ge 80) { $score -= 10; $notes += 'temperatura alta' }
    if ($null -ne $S.Disk -and $S.Disk -ge 90) { $score -= 10; $notes += 'disco ocupado' }
    if ($S.Uptime.TotalDays -ge 14) { $score -= 5; $notes += ("ligado ha {0} dias sem reiniciar" -f [int]$S.Uptime.TotalDays) }
    foreach ($v in (Get-WmbVolumes)) { if ($v.Pct -ge 95) { $score -= 15; $notes += "$($v.Drive) quase cheio" } elseif ($v.Pct -ge 90) { $score -= 5; $notes += "$($v.Drive) com pouco espaco" } }
    return @([Math]::Max(0, $score), $notes)
}

function Write-Bar([string]$Label, [int]$Pct, [string]$Extra = '') {
    $c = if ($Pct -ge 90) { 'Red' } elseif ($Pct -ge 70) { 'Yellow' } else { 'Green' }
    Write-Host ("  {0,-9} [{1}] {2,3}% {3}" -f (T $Label), (('#' * [int]($Pct / 5)).PadRight(20, '.')), $Pct, (T $Extra)) -ForegroundColor $c
}

function Show-MonitorNow {
    $s = Get-MonitorSnapshot
    $h = Get-HealthScore $s
    Write-Title ("Estado do PC - nota {0}/100" -f $h[0])
    Write-Bar 'CPU' $s.Cpu ("$($s.CpuName), $($s.Cores) threads")
    Write-Bar 'Memoria' $s.MemPct ((T "{0} de {1}") -f (Format-Size $s.MemUsed), (Format-Size $s.MemTotal))
    if ($null -ne $s.Gpu) { Write-Bar 'GPU' $s.Gpu }
    if ($null -ne $s.Disk) { Write-Bar 'Disco' ([Math]::Min(100, $s.Disk)) }
    if ($null -ne $s.Temp) { Write-Info ("Temperatura (ACPI): {0} C" -f $s.Temp) } else { Write-Dim 'Temperatura: indisponivel (precisa de admin ou o PC nao informa)' }
    if ($null -ne $s.Battery) { Write-Info ("Bateria: {0}%" -f $s.Battery) }
    Write-Info ("Ligado ha: {0}d {1}h {2}m" -f $s.Uptime.Days, $s.Uptime.Hours, $s.Uptime.Minutes)
    if ($h[1].Count) { Write-Sub 'Atencao'; foreach ($n in $h[1]) { Write-Warn $n } }
    Write-Sub 'Processos que mais usam memoria'
    Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 8 | ForEach-Object { Write-Info ("{0,-30} {1,10}" -f (Limit-Text $_.ProcessName 30), (Format-Size $_.WorkingSet64)) }
    Wait-Key
}

function Show-TopProcesses {
    Write-Info 'Medindo CPU por 2 segundos...'
    $a = @{}; foreach ($p in (Get-Process)) { try { $a[$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } catch {} }
    Start-Sleep -Seconds 2
    $cores = [Environment]::ProcessorCount
    $rows = foreach ($p in (Get-Process)) {
        $t0 = $a[$p.Id]; $t1 = $null; try { $t1 = $p.TotalProcessorTime.TotalMilliseconds } catch {}
        $cpu = if ($null -ne $t0 -and $null -ne $t1) { [Math]::Round(($t1 - $t0) / 2000 / $cores * 100, 1) } else { 0 }
        [pscustomobject]@{ Name = $p.ProcessName; Id = $p.Id; Cpu = $cpu; Mem = $p.WorkingSet64 }
    }
    $rows = @($rows | Sort-Object Cpu, Mem -Descending | Select-Object -First 60)
    $sel = Select-Items -Title 'Processos (CPU nos ultimos 2s)' -Items $rows -Hint 'Marque e confirme com ok para encerrar processos.' -Columns @(
        @('CPU%', 6, { param($r) $r.Cpu }), @('Memoria', 9, { param($r) Format-Size $r.Mem }), @('PID', 7, { param($r) $r.Id }), @('Processo', 40, { param($r) $r.Name }))
    if (-not $sel -or $sel.Count -eq 0) { return }
    if (-not (Confirm-Wmb ("Encerrar {0} processo(s)? Trabalho nao salvo sera perdido." -f $sel.Count))) { return }
    foreach ($r in $sel) { try { Stop-Process -Id $r.Id -Force -ErrorAction Stop; Write-Ok "$($r.Name) encerrado" } catch { Write-Warn "$($r.Name): $($_.Exception.Message)" } }
    Wait-Key
}

function Show-MonitorLive {
    Write-Info 'Atualizando a cada 2 segundos. Ctrl+C para sair.'
    try {
        while ($true) {
            $s = Get-MonitorSnapshot
            Clear-Host
            Write-Title ("Monitor ao vivo - " + (Get-Date -Format 'HH:mm:ss'))
            Write-Bar 'CPU' $s.Cpu
            Write-Bar 'Memoria' $s.MemPct ((T "{0} de {1}") -f (Format-Size $s.MemUsed), (Format-Size $s.MemTotal))
            if ($null -ne $s.Gpu) { Write-Bar 'GPU' $s.Gpu }
            if ($null -ne $s.Disk) { Write-Bar 'Disco' ([Math]::Min(100, $s.Disk)) }
            if ($null -ne $s.Temp) { Write-Info ("Temperatura: {0} C" -f $s.Temp) }
            Write-Dim 'Ctrl+C para sair'
            Start-Sleep -Seconds 1
        }
    } catch {}
}

function Show-MonitorMenu {
    while ($true) {
        $c = Show-Menu 'Monitor' @(@('now', 'Estado agora', 'nota geral, CPU, memoria, GPU, temperatura'), @('live', 'Ao vivo', ''), @('top', 'Processos', 'ver e encerrar'))
        switch ($c) { '0' { return } 'now' { Show-MonitorNow } 'live' { Show-MonitorLive } 'top' { Show-TopProcesses } }
    }
}
