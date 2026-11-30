# WashMyBelly CLI - Atualizar programas
# Port de omniget-core/src/core/washmybelly/packages (GPL-3.0), parte do Windows: winget upgrade
# (mais Scoop e Chocolatey quando estiverem instalados).

function Get-WingetUpgrades {
    $w = Find-Program 'winget'
    if (-not $w) { return $null }
    $r = Invoke-Proc -FilePath $w -Arguments 'upgrade --include-unknown --accept-source-agreements --disable-interactivity' -TimeoutSec 180
    $rows = @(ConvertFrom-WingetList $r.StdOut | Where-Object { $_.Available -and (Test-WingetId $_.Id) })
    return $rows
}

function Invoke-WingetUpgrade($Row) {
    $w = Find-Program 'winget'
    $cmdArgs = ('upgrade --id "{0}" --exact --silent --include-unknown --accept-package-agreements --accept-source-agreements --disable-interactivity' -f $Row.Id)
    if ($WMB.DryRun) { Write-Dim "[simulacao] winget $cmdArgs"; return $true }
    Write-Info "Atualizando $($Row.Name) ($($Row.Version) -> $($Row.Available))..."
    $r = Invoke-Proc -FilePath $w -Arguments $cmdArgs -TimeoutSec 1800
    $m = Get-WingetExitText $r.ExitCode
    if ($r.ExitCode -eq 0 -or $m[0]) { Write-Ok "$($Row.Name): atualizado"; Add-Receipt 'packages' 'upgrade' "$($Row.Name) $($Row.Version) -> $($Row.Available)"; return $true }
    $txt = switch ($r.ExitCode) { -1978335189 { 'nenhuma atualizacao aplicavel' } -1978335135 { 'ja esta na versao mais nova' } default { $m[1] } }
    Write-Warn "$($Row.Name): $txt"
    return $false
}

function Show-PackagesMenu {
    while ($true) {
        $have = @(); foreach ($n in 'winget', 'scoop', 'choco') { if (Find-Program $n) { $have += $n } }
        $c = Show-Menu ('Atualizar programas (' + $(if ($have) { $have -join ', ' } else { 'nenhum gerenciador encontrado' }) + ')') @(
            @('winget', 'Ver e instalar atualizacoes (winget)', ''),
            @('scoop', 'Atualizar tudo do Scoop', ''),
            @('choco', 'Atualizar tudo do Chocolatey', 'admin')
        )
        switch ($c) {
            '0' { return }
            'winget' {
                if (-not (Find-Program 'winget')) { Write-Warn 'winget nao encontrado. Ele vem no "Instalador de Aplicativo" da Microsoft Store.'; Wait-Key; continue }
                Write-Info 'Consultando o winget...'
                $rows = @(Get-WingetUpgrades)
                if ($rows.Count -eq 0) { Write-Ok 'Tudo atualizado.'; Wait-Key; continue }
                $sel = Select-Items -Title ("{0} atualizacao(oes) disponivel(is)" -f $rows.Count) -Items $rows -Preselect $rows -Columns @(
                    @('Programa', 40, { param($r) $r.Name }), @('Atual', 16, { param($r) $r.Version }), @('Nova', 16, { param($r) $r.Available }), @('Id', 34, { param($r) $r.Id }))
                if (-not $sel -or $sel.Count -eq 0) { continue }
                if (-not (Confirm-Wmb ("Atualizar {0} programa(s)? Feche-os antes." -f $sel.Count))) { continue }
                $ok = 0; foreach ($r in $sel) { if (Invoke-WingetUpgrade $r) { $ok++ } }
                Write-Ok "$ok de $($sel.Count) atualizado(s)."
                Wait-Key
            }
            'scoop' {
                if (-not (Find-Program 'scoop')) { Write-Warn 'Scoop nao instalado.'; Wait-Key; continue }
                if (Confirm-Wmb 'Rodar "scoop update *"?') { if (-not $WMB.DryRun) { & (Find-Program 'scoop') update; & (Find-Program 'scoop') update '*'; Add-Receipt 'packages' 'scoop' 'scoop update *' } }
                Wait-Key
            }
            'choco' {
                if (-not (Find-Program 'choco')) { Write-Warn 'Chocolatey nao instalado.'; Wait-Key; continue }
                if (-not (Assert-Admin 'O Chocolatey')) { Wait-Key; continue }
                if (Confirm-Wmb 'Rodar "choco upgrade all -y"?') { if (-not $WMB.DryRun) { & (Find-Program 'choco') upgrade all -y; Add-Receipt 'packages' 'choco' 'choco upgrade all' } }
                Wait-Key
            }
        }
    }
}
