# WashMyBelly CLI - Disco
# Port de omniget-core/src/core/washmybelly/disk (GPL-3.0): volumes, arvore de pastas, arquivos grandes e
# saude dos discos (contadores de confiabilidade do Windows).

function Get-WmbVolumes {
    $out = @()
    foreach ($d in (Get-CimInstance Win32_LogicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.DriveType -in 2, 3 })) {
        $out += [pscustomobject]@{ Drive = $d.DeviceID; Label = $d.VolumeName; FS = $d.FileSystem; Size = [double]$d.Size; Free = [double]$d.FreeSpace
            Used = [double]$d.Size - [double]$d.FreeSpace; Pct = $(if ($d.Size) { [int](100 * ([double]$d.Size - [double]$d.FreeSpace) / [double]$d.Size) } else { 0 }) }
    }
    return $out
}

function Show-Volumes {
    Write-Title 'Unidades'
    foreach ($v in (Get-WmbVolumes)) {
        $bar = ('#' * [int]($v.Pct / 5)).PadRight(20, '.')
        $color = if ($v.Pct -ge 90) { 'Red' } elseif ($v.Pct -ge 75) { 'Yellow' } else { 'Green' }
        Write-Host ((T "  {0}  [{1}] {2,3}%  livre {3} de {4}  {5} {6}") -f $v.Drive, $bar, $v.Pct, (Format-Size $v.Free), (Format-Size $v.Size), $v.FS, $v.Label) -ForegroundColor $color
    }
    Wait-Key
}

function Get-ChildSizes([string]$Dir) {
    $out = @()
    $ents = @(); try { $ents = @(([IO.DirectoryInfo]$Dir).GetFileSystemInfos()) } catch { return @() }
    $loose = 0; $looseN = 0
    $k = 0
    foreach ($e in $ents) {
        $k++
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($e.Attributes -band [IO.FileAttributes]::Directory) {
            Write-Progress -Activity 'Medindo pastas' -Status $e.Name -PercentComplete ([int](100 * $k / [Math]::Max(1, $ents.Count)))
            $m = Measure-Dir $e.FullName
            $out += [pscustomobject]@{ Name = $e.Name + '\'; Path = $e.FullName; Bytes = $m.Bytes; Files = $m.Files; Dir = $true }
        } else { $loose += $e.Length; $looseN++ }
    }
    Write-Progress -Activity 'Medindo pastas' -Completed
    if ($looseN) { $out += [pscustomobject]@{ Name = "($looseN arquivos soltos)"; Path = $Dir; Bytes = $loose; Files = $looseN; Dir = $false } }
    return @($out | Sort-Object @{ e = { -$_.Bytes } })
}

function Show-DiskTree {
    $dir = Read-Folder 'Pasta para analisar' ($env:SystemDrive + '\')
    if (-not $dir) { Wait-Key; return }
    while ($dir) {
        $kids = @(Get-ChildSizes $dir)
        $total = 0; foreach ($k in $kids) { $total += $k.Bytes }
        $pick = Select-Items -Title ("$dir  ($(Format-Size $total))") -Single -Items $kids -Hint 'Escolha uma pasta para entrar. 0 = subir/sair.' -Columns @(
            @('Tamanho', 9, { param($x) Format-Size $x.Bytes }),
            @('%', 4, { param($x) if ($total) { [int](100 * $x.Bytes / $total) } else { 0 } }),
            @('Grafico', 20, { param($x) if ($total) { '#' * [int](20 * $x.Bytes / $total) } else { '' } }),
            @('Nome', 60, { param($x) $x.Name })
        )
        if (-not $pick -or $pick.Count -eq 0) {
            $parent = Split-Path -Parent $dir
            if (-not $parent -or -not (Confirm-Wmb 'Subir um nivel?' -DefaultYes)) { return }
            $dir = $parent; continue
        }
        if ($pick[0].Dir) { $dir = $pick[0].Path } else { Start-Process explorer.exe -ArgumentList ('"' + $dir + '"') }
    }
}

function Show-LargeFiles {
    $dir = Read-Folder 'Pasta para procurar arquivos grandes' $env:USERPROFILE
    if (-not $dir) { Wait-Key; return }
    $mb = Read-Host '  Tamanho minimo em MB [500]'
    if ($mb -notmatch '^\d+$') { $mb = 500 }
    $files = @(Get-FilesUnder $dir ([long]$mb * 1MB) | Sort-Object Length -Descending | Select-Object -First 300)
    if ($files.Count -eq 0) { Write-Ok 'Nenhum arquivo desse tamanho.'; Wait-Key; return }
    $sel = Select-Items -Title 'Arquivos grandes' -Items $files -Hint 'Marque para mandar para a Lixeira.' -Columns @(
        @('Tamanho', 9, { param($f) Format-Size $f.Length }), @('Modificado', 10, { param($f) $f.LastWriteTime.ToString('yyyy-MM-dd') }), @('Arquivo', 90, { param($f) $f.FullName }))
    if (-not $sel -or $sel.Count -eq 0) { return }
    $tot = 0; foreach ($f in $sel) { $tot += $f.Length }
    if (-not (Confirm-Wmb ("Mover {0} arquivo(s) ({1}) para a Lixeira?" -f $sel.Count, (Format-Size $tot)))) { return }
    $freed = 0
    foreach ($f in $sel) { $r = Remove-WmbPath -Path $f.FullName -Destination trash; if ($r.Ok) { $freed += $r.Bytes } else { Write-Warn $r.Detail } }
    Add-Receipt 'disk' 'large_files' ("arquivos grandes: " + (Format-Size $freed)) $null $freed
    Write-Ok ("Movido para a Lixeira: " + (Format-Size $freed))
    Wait-Key
}

function Show-DiskHealth {
    Write-Title 'Saude dos discos'
    $disks = @(); try { $disks = @(Get-PhysicalDisk -ErrorAction Stop) } catch {}
    if ($disks.Count -eq 0) { Write-Warn 'O Windows nao informou os discos fisicos.'; Wait-Key; return }
    foreach ($d in $disks) {
        $c = $null
        try { $c = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch {}
        $color = if ($d.HealthStatus -eq 'Healthy') { 'Green' } else { 'Red' }
        Write-Host ("  {0}  ({1}, {2}, {3})" -f $d.FriendlyName, $d.MediaType, $d.BusType, (Format-Size ([double]$d.Size))) -ForegroundColor White
        Write-Host ((T "     Estado: {0}   Operacional: {1}") -f $d.HealthStatus, ($d.OperationalStatus -join ', ')) -ForegroundColor $color
        if ($c) {
            if ($null -ne $c.Temperature -and $c.Temperature -gt 0) { Write-Info ("   Temperatura: {0} C (maxima registrada {1} C)" -f $c.Temperature, $c.TemperatureMax) }
            if ($null -ne $c.Wear) { Write-Info ("   Desgaste (SSD): {0}%" -f $c.Wear) }
            if ($c.PowerOnHours) { Write-Info ("   Horas ligado: {0}" -f $c.PowerOnHours) }
            $errs = [long]$c.ReadErrorsUncorrected + [long]$c.WriteErrorsUncorrected
            if ($errs -gt 0) { Write-Warn ("   Erros nao corrigidos: {0} - faca backup!" -f $errs) }
        } else { Write-Dim '   Contadores detalhados precisam de administrador.' }
    }
    Wait-Key
}

function Invoke-Optimize {
    if (-not (Assert-Admin 'Otimizar unidades')) { Wait-Key; return }
    foreach ($v in (Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' })) {
        Write-Info ("Otimizando {0}: (TRIM em SSD, desfragmentacao em HD)..." -f $v.DriveLetter)
        if ($WMB.DryRun) { continue }
        try { Optimize-Volume -DriveLetter $v.DriveLetter -ErrorAction Stop; Write-Ok "$($v.DriveLetter): ok" } catch { Write-Warn $_.Exception.Message }
    }
    Add-Receipt 'disk' 'optimize' 'Optimize-Volume em todas as unidades fixas'
    Wait-Key
}

function Show-DiskMenu {
    while ($true) {
        $c = Show-Menu 'Disco' @(
            @('vol', 'Espaco nas unidades', ''),
            @('tree', 'O que ocupa espaco', 'navegar pelas pastas maiores'),
            @('large', 'Arquivos grandes', ''),
            @('health', 'Saude dos discos', 'SMART / confiabilidade'),
            @('opt', 'Otimizar unidades', 'TRIM / desfragmentar (admin)')
        )
        switch ($c) { '0' { return } 'vol' { Show-Volumes } 'tree' { Show-DiskTree } 'large' { Show-LargeFiles } 'health' { Show-DiskHealth } 'opt' { Invoke-Optimize } }
    }
}
