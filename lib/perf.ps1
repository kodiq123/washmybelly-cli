# WashMyBelly CLI - Desempenho em jogos (FPS)
# Port de omniget-core/src/core/washmybelly/perf (GPL-3.0). Usa o PresentMon 2.6.0 da Intel (MIT), o mesmo
# binario do original, conferido por SHA-256. Ele nao vem junto: e baixado uma vez, com sua permissao,
# para %LOCALAPPDATA%\WashMyBelly\tools (ou voce coloca o .exe la / em tools\ ao lado do WashMyBelly).

$script:PmUrl = 'https://github.com/GameTechDev/PresentMon/releases/download/v2.6.0/PresentMon-2.6.0-x64.exe'
$script:PmSha = 'b2a706bc6ad475749e3b7e3409263aa1e6906d45bdcf993f6dbc0f660188f1af'

function Get-PresentMonPath {
    foreach ($p in @((Join-Path $WMB.Root 'tools\PresentMon-2.6.0-x64.exe'), (Join-Path $WMB.State 'tools\PresentMon-2.6.0-x64.exe'))) {
        if (Test-Path -LiteralPath $p) {
            if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ieq $script:PmSha) { return $p }
            Write-Warn "O arquivo $p nao confere com o SHA-256 esperado; ignorando."
        }
    }
    return $null
}

function Install-PresentMon {
    Write-Info 'O PresentMon (Intel, licenca MIT) mede o FPS. Ele sera baixado do GitHub oficial e conferido por SHA-256.'
    if (-not (Confirm-Wmb 'Baixar agora (cerca de 5 MB)?' -DefaultYes)) { return $null }
    $dir = Join-Path $WMB.State 'tools'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $dst = Join-Path $dir 'PresentMon-2.6.0-x64.exe'
    $tmp = $dst + '.part'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        (New-Object Net.WebClient).DownloadFile($script:PmUrl, $tmp)
        if ((Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -ine $script:PmSha) { Remove-Item -LiteralPath $tmp -Force; Write-Err 'O download nao confere com o SHA-256 esperado; apagado.'; return $null }
        Move-Item -LiteralPath $tmp -Destination $dst -Force
        Write-Ok 'PresentMon pronto.'
        return $dst
    } catch { Write-Err ('Falha no download: ' + $_.Exception.Message); Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue; return $null }
}

function Get-Quantile([double[]]$Sorted, [double]$Q) {
    if ($Sorted.Count -eq 0) { return 0 }
    $i = [Math]::Min($Sorted.Count - 1, [Math]::Max(0, [int][Math]::Floor($Q * ($Sorted.Count - 1))))
    return $Sorted[$i]
}

function Get-FrameStats([string]$Csv) {
    $rows = Import-Csv -LiteralPath $Csv
    if (-not $rows) { return $null }
    $col = @('FrameTime', 'MsBetweenPresents', 'msBetweenPresents') | Where-Object { $rows[0].PSObject.Properties.Name -contains $_ } | Select-Object -First 1
    if (-not $col) { return $null }
    $ft = @($rows | ForEach-Object { $v = 0.0; if ([double]::TryParse($_.$col, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v) -and $v -gt 0 -and $v -lt 1000) { $v } })
    if ($ft.Count -lt 10) { return $null }
    $sorted = [double[]]($ft | Sort-Object)
    $avg = ($ft | Measure-Object -Average).Average
    $p99 = Get-Quantile $sorted 0.99; $p999 = Get-Quantile $sorted 0.999
    $app = $rows[0].Application
    return [pscustomobject]@{ App = $app; Frames = $ft.Count; AvgFps = [Math]::Round(1000 / $avg, 1); Low1 = [Math]::Round(1000 / $p99, 1); Low01 = [Math]::Round(1000 / $p999, 1)
        AvgMs = [Math]::Round($avg, 2); P99Ms = [Math]::Round($p99, 2); Stutters = @($ft | Where-Object { $_ -gt 2.5 * $avg }).Count }
}

function Invoke-PerfCapture {
    if (-not (Test-IsAdmin)) {
        Write-Warn 'Medir FPS precisa de administrador (ou de estar no grupo "Performance Log Users" e ter saido/entrado na conta).'
        Wait-Key; return
    }
    $pm = Get-PresentMonPath
    if (-not $pm) { $pm = Install-PresentMon }
    if (-not $pm) { Wait-Key; return }
    $procs = @(Get-Process | Where-Object { $_.MainWindowTitle -and $_.Id -ne $PID } | Sort-Object WorkingSet64 -Descending)
    $pick = Select-Items -Title 'Jogo para medir' -Single -Items $procs -Columns @(@('Processo', 28, { param($p) $p.ProcessName }), @('Janela', 60, { param($p) $p.MainWindowTitle }))
    if (-not $pick -or $pick.Count -eq 0) { return }
    $secs = Read-Host '  Quantos segundos medir [60]'
    if ($secs -notmatch '^\d+$') { $secs = 60 }
    $csv = Join-Path $WMB.State ('logs\fps-' + $pick[0].ProcessName + '-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.csv')
    $cmdArgs = ('--session_name WashMyBelly --stop_existing_session --no_console_stats --no_track_input --track_frame_type --output_file "{0}" --timed {1} --terminate_after_timed --terminate_on_proc_exit --process_id {2}' -f $csv, $secs, $pick[0].Id)
    Write-Info "Jogue normalmente. Medindo por $secs segundos..."
    $r = Invoke-Proc -FilePath $pm -Arguments $cmdArgs -TimeoutSec ([int]$secs + 60)
    if (-not (Test-Path -LiteralPath $csv)) { Write-Err ('O PresentMon nao gravou dados. ' + $r.StdErr.Trim()); Wait-Key; return }
    $s = Get-FrameStats $csv
    if (-not $s) { Write-Warn 'Poucos quadros capturados (o jogo estava em primeiro plano?).'; Wait-Key; return }
    Write-Title ("FPS - {0}" -f $s.App)
    Write-Info ("Media: {0} FPS ({1} ms por quadro)" -f $s.AvgFps, $s.AvgMs)
    Write-Info ("1% low: {0} FPS   0.1% low: {1} FPS" -f $s.Low1, $s.Low01)
    Write-Info ("Engasgos (quadros > 2.5x a media): {0} de {1}" -f $s.Stutters, $s.Frames)
    Write-Dim ("Dados brutos: $csv")
    Add-Receipt 'perf' 'capture' ("{0}: media {1} FPS, 1% low {2}" -f $s.App, $s.AvgFps, $s.Low1)
    Wait-Key
}

function Show-PerfHistory {
    $files = @(Get-ChildItem -LiteralPath (Join-Path $WMB.State 'logs') -Filter 'fps-*.csv' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if ($files.Count -eq 0) { Write-Ok 'Nenhuma medicao ainda.'; Wait-Key; return }
    Write-Title 'Medicoes anteriores'
    foreach ($f in ($files | Select-Object -First 20)) {
        $s = Get-FrameStats $f.FullName
        if ($s) { Write-Info ("{0}  {1,-24} media {2,6} FPS  1% {3,6}  0.1% {4,6}" -f $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), (Limit-Text $s.App 24), $s.AvgFps, $s.Low1, $s.Low01) }
    }
    Wait-Key
}

function Show-PerfMenu {
    while ($true) {
        $c = Show-Menu 'Desempenho em jogos (PresentMon)' @(@('cap', 'Medir FPS de um jogo', 'admin'), @('hist', 'Medicoes anteriores', ''))
        switch ($c) { '0' { return } 'cap' { Invoke-PerfCapture } 'hist' { Show-PerfHistory } }
    }
}
