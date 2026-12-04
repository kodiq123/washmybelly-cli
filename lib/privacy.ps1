# WashMyBelly CLI - Privacidade
# Scripts do privacy.sexy 0.13.8 (AGPL-3.0; ver data/privacy-sexy/SOURCE.md e LICENSE), compilados por
# tools/build-privacy-catalog.mjs (port do compiler.rs do OmniGet). Cada script roda isolado; o desfazer
# usa o "revertCode" do proprio privacy.sexy.

$script:PrivacyScripts = $null
# Categoria do privacy.sexy e um caminho 'A > B > C': traduz cada parte
function Convert-PrivacyPath([string]$Path) { return (($Path -split ' > ') | ForEach-Object { T $_ }) -join ' > ' }

function Get-PrivacyScripts {
    if ($script:PrivacyScripts) { return $script:PrivacyScripts }
    $script:PrivacyScripts = @((Read-JsonFile 'privacy\scripts.json').scripts)
    return $script:PrivacyScripts
}

function Get-PrivacyStateFile { return (Join-Path $WMB.State 'privacy-applied.json') }
function Get-PrivacyApplied {
    $f = Get-PrivacyStateFile
    $h = @{}
    if (Test-Path -LiteralPath $f) { try { foreach ($p in (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json).PSObject.Properties) { $h[$p.Name] = $p.Value } } catch {} }
    return $h
}
function Save-PrivacyApplied($H) { [IO.File]::WriteAllText((Get-PrivacyStateFile), ($H | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false))) }

function Invoke-BatchCode([string]$Code, [string]$Label) {
    $tmp = Join-Path $env:TEMP ('wmb-privacy-' + [guid]::NewGuid().ToString('N') + '.bat')
    $body = "@echo off`r`nchcp 65001 >nul`r`nsetlocal EnableExtensions DisableDelayedExpansion`r`n" + ($Code -replace "`r?`n", "`r`n") + "`r`nendlocal`r`nexit /b 0`r`n"
    [IO.File]::WriteAllText($tmp, $body, (New-Object Text.UTF8Encoding($false)))
    try {
        $r = Invoke-Proc -FilePath (Get-SysExe 'cmd.exe') -Arguments ('/d /c "' + $tmp + '"') -TimeoutSec 900
        $log = Join-Path $WMB.State ('logs\privacy-' + (Get-Date -Format 'yyyy-MM-dd') + '.log')
        try { Add-Content -LiteralPath $log -Value ("==== $Label`r`n" + $r.StdOut + $r.StdErr) -Encoding UTF8 -ErrorAction Stop } catch {}
        return $r
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

Register-UndoHandler 'privacy_revert' {
    param($u)
    $s = Get-PrivacyScripts | Where-Object { $_.id -eq $u.id } | Select-Object -First 1
    if (-not $s -or -not $s.revert) { throw 'este script nao tem desfazer' }
    if (-not (Test-IsAdmin)) { throw 'precisa de administrador' }
    $r = Invoke-BatchCode $s.revert ("REVERT " + $s.id)
    if ($r.TimedOut) { throw 'demorou demais' }
    $h = Get-PrivacyApplied; $h.Remove($s.id); Save-PrivacyApplied $h
    "desfeito: $($s.name)"
}

function Invoke-PrivacyScripts([object[]]$List, [switch]$Revert) {
    if (-not (Assert-Admin 'Os scripts de privacidade')) { return }
    if (-not $Revert -and (Confirm-Wmb 'Criar um ponto de restauracao antes?' -DefaultYes)) { [void](New-WmbRestorePoint 'WashMyBelly - privacidade') }
    $applied = Get-PrivacyApplied
    $n = 0; $k = 0
    foreach ($s in $List) {
        $k++
        Write-Progress -Activity $(if ($Revert) { 'Desfazendo' } else { 'Aplicando' }) -Status $s.name -PercentComplete ([int](100 * $k / $List.Count))
        $code = if ($Revert) { $s.revert } else { $s.code }
        if (-not $code) { Write-Warn "$($s.name): sem $(if ($Revert) { 'desfazer' } else { 'codigo' })"; continue }
        if ($WMB.DryRun) { Write-Dim "[simulacao] $($s.name)"; continue }
        $r = Invoke-BatchCode $code $s.id
        if ($r.TimedOut) { Write-Warn "$($s.name): demorou demais"; continue }
        $n++
        if ($Revert) { $applied.Remove($s.id); Add-Receipt 'privacy' 'revert' $s.name }
        else {
            $applied[$s.id] = (Get-Date -Format 's')
            Add-Receipt 'privacy' 'apply' $s.name $(if ($s.revert) { @{ type = 'privacy_revert'; id = $s.id } } else { $null })
        }
    }
    Write-Progress -Activity 'Privacidade' -Completed
    if (-not $WMB.DryRun) { Save-PrivacyApplied $applied }
    Write-Ok ("{0} script(s) executado(s). Saida completa em {1}" -f $n, (Join-Path $WMB.State 'logs'))
    Write-Warn 'Reinicie o PC para que todas as mudancas valham.'
}

$script:RecPt = @{ standard = 'padrao'; strict = 'rigido' }

function Show-PrivacyPick([object[]]$Scripts, [string]$Title, [object[]]$Pre = @()) {
    $applied = Get-PrivacyApplied
    $sel = Select-Items -Title $Title -Items $Scripts -Preselect $Pre -Hint 'padrao = seguro para a maioria; rigido = pode quebrar recursos. Use /texto para buscar.' -Columns @(
        @('Feito', 5, { param($s) if ($applied.ContainsKey($s.id)) { 'sim' } else { '' } }),
        @('Nivel', 7, { param($s) $script:RecPt[[string]$s.recommend] }),
        @('Script', 60, { param($s) $s.name }),
        @('Categoria', 45, { param($s) Convert-PrivacyPath $s.category })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    $a = Show-Menu ("{0} script(s)" -f $sel.Count) @(@('apply', 'Aplicar'), @('revert', 'Desfazer (voltar ao padrao do Windows)'), @('info', 'Ver o que cada um faz'))
    switch ($a) {
        'apply' {
            $strict = @($sel | Where-Object { $_.recommend -ne 'standard' })
            if ($strict.Count -gt 0) { Write-Warn ("{0} script(s) fora do nivel padrao: podem desligar recursos que voce usa." -f $strict.Count) }
            if (Confirm-Wmb ("Aplicar {0} script(s)?" -f $sel.Count)) { Invoke-PrivacyScripts $sel; Wait-Key }
        }
        'revert' { if (Confirm-Wmb ("Desfazer {0} script(s)?" -f $sel.Count)) { Invoke-PrivacyScripts $sel -Revert; Wait-Key } }
        'info' {
            foreach ($s in $sel) { Write-Sub $s.name; Write-Dim (Convert-PrivacyPath $s.category); Write-Info $s.about; if (-not $s.revert) { Write-Warn 'Sem desfazer automatico.' } }
            Wait-Key
        }
    }
}

function Show-PrivacyMenu {
    while ($true) {
        $all = Get-PrivacyScripts
        $std = @($all | Where-Object { $_.recommend -eq 'standard' })
        $strict = @($all | Where-Object { $_.recommend -eq 'standard' -or $_.recommend -eq 'strict' })
        $opts = @(
            @('std', 'Perfil padrao (recomendado)', ("{0} scripts seguros para a maioria" -f $std.Count)),
            @('strict', 'Perfil rigido', ("{0} scripts; pode desligar recursos" -f $strict.Count))
        )
        foreach ($g in ($all | Group-Object top)) { $opts += ,@(('cat:' + $g.Name), $g.Name, ("{0} scripts" -f $g.Count)) }
        $opts += ,@('applied', 'Aplicados pelo WashMyBelly', 'para desfazer')
        $c = Show-Menu 'Privacidade (privacy.sexy)' $opts
        if ($c -eq '0') { return }
        switch -Wildcard ($c) {
            'std' { Show-PrivacyPick $std 'Perfil padrao' $std }
            'strict' { Show-PrivacyPick $strict 'Perfil rigido' $strict }
            'applied' { $h = Get-PrivacyApplied; Show-PrivacyPick @($all | Where-Object { $h.ContainsKey($_.id) }) 'Aplicados' }
            'cat:*' { $t = $c.Substring(4); $list = @($all | Where-Object { $_.top -eq $t }); Show-PrivacyPick $list $t @($list | Where-Object { $_.recommend -eq 'standard' }) }
        }
    }
}
