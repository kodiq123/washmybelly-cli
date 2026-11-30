# WashMyBelly CLI - Manutencao
# Port de omniget-core/src/core/washmybelly/maintenance (GPL-3.0), parte do Windows: limpar cache de DNS,
# sfc /scannow e DISM /RestoreHealth. Extras do port: limpeza do repositorio de componentes (sem /ResetBase),
# reset da Microsoft Store, reconstrucao do cache de icones e reset da pilha de rede.

$script:MaintTasks = @(
    [pscustomobject]@{ Id = 'dns_flush'; Label = 'Limpar cache de DNS'; Desc = 'Resolve sites que nao abrem depois de mudar DNS/hosts.'; Admin = $false; Exe = 'ipconfig.exe'; Args = '/flushdns'; Visible = $false }
    [pscustomobject]@{ Id = 'sfc_scan'; Label = 'Verificar arquivos do sistema (sfc)'; Desc = 'Confere e repara arquivos do Windows. Leva de 10 a 30 minutos.'; Admin = $true; Exe = 'sfc.exe'; Args = '/scannow'; Visible = $true }
    [pscustomobject]@{ Id = 'dism_restore_health'; Label = 'Reparar a imagem do Windows (DISM)'; Desc = 'DISM /RestoreHealth conserta a base que o sfc usa, baixando partes pelo Windows Update. Rode o sfc de novo depois. Atualizacoes antigas ficam.'; Admin = $true; Exe = 'dism.exe'; Args = '/Online /Cleanup-Image /RestoreHealth'; Visible = $true }
    [pscustomobject]@{ Id = 'dism_component_cleanup'; Label = 'Limpar componentes antigos (DISM)'; Desc = 'Remove versoes substituidas de componentes do WinSxS. Sem /ResetBase: atualizacoes continuam desinstalaveis.'; Admin = $true; Exe = 'dism.exe'; Args = '/Online /Cleanup-Image /StartComponentCleanup'; Visible = $true }
    [pscustomobject]@{ Id = 'wsreset'; Label = 'Resetar o cache da Microsoft Store'; Desc = 'Quando a Store nao abre ou nao baixa.'; Admin = $false; Exe = 'wsreset.exe'; Args = ''; Visible = $true }
    [pscustomobject]@{ Id = 'icon_cache'; Label = 'Reconstruir o cache de icones'; Desc = 'Quando icones aparecem errados ou em branco. Reinicia o Explorador.'; Admin = $false; Exe = $null; Args = ''; Visible = $false }
    [pscustomobject]@{ Id = 'net_reset'; Label = 'Resetar a rede (winsock/IP)'; Desc = 'Ultimo recurso para internet que nao funciona. Precisa reiniciar o PC; VPNs podem precisar ser reconfiguradas.'; Admin = $true; Exe = $null; Args = ''; Visible = $false }
    [pscustomobject]@{ Id = 'chkdsk_scan'; Label = 'Verificar o disco do sistema (chkdsk online)'; Desc = 'Procura erros no sistema de arquivos sem desmontar o disco.'; Admin = $true; Exe = 'chkdsk.exe'; Args = ($env:SystemDrive + ' /scan'); Visible = $true }
)

function Invoke-MaintTask($T) {
    if ($T.Admin -and -not (Assert-Admin $T.Label)) { return }
    Write-Sub $T.Label
    Write-Dim $T.Desc
    if ($WMB.DryRun) { Write-Dim '[simulacao]'; return }
    switch ($T.Id) {
        'icon_cache' {
            Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force
            Start-Sleep -Seconds 1
            Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer') -Filter 'iconcache_*.db' -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'IconCache.db') -Force -ErrorAction SilentlyContinue
            Start-Process explorer.exe
            Write-Ok 'Cache de icones refeito.'
        }
        'net_reset' {
            foreach ($a in @('winsock reset', 'int ip reset')) { $r = Invoke-Proc -FilePath (Get-SysExe 'netsh.exe') -Arguments $a -TimeoutSec 120; Write-Info $r.StdOut.Trim() }
            [void](Invoke-Proc -FilePath (Get-SysExe 'ipconfig.exe') -Arguments '/flushdns' -TimeoutSec 30)
            Write-Warn 'Reinicie o PC para concluir.'
        }
        default {
            $exe = Get-SysExe $T.Exe
            if ($T.Visible) {
                # mostra o progresso do proprio programa no console
                & $exe ($T.Args -split ' ' | Where-Object { $_ })
                Write-Info ("Codigo de saida: {0}" -f $LASTEXITCODE)
            } else {
                $r = Invoke-Proc -FilePath $exe -Arguments $T.Args -TimeoutSec 600
                Write-Info $r.StdOut.Trim()
            }
        }
    }
    Add-Receipt 'maintenance' $T.Id $T.Label
}

function Show-MaintenanceMenu {
    while ($true) {
        $opts = @(); foreach ($t in $script:MaintTasks) { $opts += ,@($t.Id, $t.Label, $(if ($t.Admin) { 'admin' } else { '' })) }
        $opts += ,@('repair', 'Reparo completo', 'DISM RestoreHealth e depois sfc (admin, demorado)')
        $c = Show-Menu 'Manutencao' $opts
        if ($c -eq '0') { return }
        if ($c -eq 'repair') {
            if (Confirm-Wmb 'Rodar DISM /RestoreHealth e depois sfc /scannow? Pode levar uma hora.') {
                Invoke-MaintTask ($script:MaintTasks | Where-Object Id -eq 'dism_restore_health')
                Invoke-MaintTask ($script:MaintTasks | Where-Object Id -eq 'sfc_scan')
            }
            Wait-Key; continue
        }
        $t = $script:MaintTasks | Where-Object Id -eq $c
        if (Confirm-Wmb ("Executar '$($t.Label)'?") -DefaultYes) { Invoke-MaintTask $t }
        Wait-Key
    }
}
