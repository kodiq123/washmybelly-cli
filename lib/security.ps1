# WashMyBelly CLI - Seguranca
# O modulo "security" do OmniGet lista itens de persistencia no macOS (launchd, kexts, perfis). No Windows o
# equivalente pratico e esta verificacao: Defender, firewall, UAC, BitLocker, Secure Boot, TPM, SmartScreen,
# atualizacoes pendentes e itens de inicializacao sem assinatura.

function Get-SecurityChecks {
    $c = New-Object System.Collections.Generic.List[object]
    $add = { param($name, $ok, $detail, $fix) $c.Add([pscustomobject]@{ Name = $name; Ok = $ok; Detail = $detail; Fix = $fix }) }
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        & $add 'Antivirus (Defender)' ([bool]$mp.AntivirusEnabled) $(if ($mp.AntivirusEnabled) { 'ligado' } else { 'desligado (ou outro antivirus no lugar)' }) $null
        & $add 'Protecao em tempo real' ([bool]$mp.RealTimeProtectionEnabled) $(if ($mp.RealTimeProtectionEnabled) { 'ligada' } else { 'DESLIGADA' }) 'defender_rt'
        $age = [int]$mp.AntivirusSignatureAge
        & $add 'Assinaturas do antivirus' ($age -le 3) ("atualizadas ha $age dia(s)") 'defender_update'
        $scan = $mp.QuickScanAge
        & $add 'Ultima verificacao rapida' ($scan -le 7) $(if ($scan -ge 0 -and $scan -lt 1000) { "ha $scan dia(s)" } else { 'nunca' }) 'defender_scan'
        & $add 'Protecao contra adulteracao' ([bool]$mp.IsTamperProtected) $(if ($mp.IsTamperProtected) { 'ligada' } else { 'desligada' }) $null
    } catch {
        $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
        & $add 'Antivirus' ($av.Count -gt 0) $(if ($av.Count) { ($av | ForEach-Object { $_.displayName }) -join ', ' } else { 'nenhum encontrado' }) $null
    }
    try {
        $fw = @(Get-NetFirewallProfile -ErrorAction Stop)
        $off = @($fw | Where-Object { -not $_.Enabled } | ForEach-Object { $_.Name })
        & $add 'Firewall' ($off.Count -eq 0) $(if ($off.Count) { 'desligado em: ' + ($off -join ', ') } else { 'ligado em todos os perfis' }) 'firewall_on'
    } catch {}
    $uac = Get-RegValue 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'
    $cpb = Get-RegValue 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'ConsentPromptBehaviorAdmin'
    & $add 'Controle de Conta de Usuario (UAC)' ($uac -ne 0) $(if ($uac -eq 0) { 'DESLIGADO' } elseif ($cpb -eq 0) { 'ligado, mas sem avisar' } else { 'ligado' }) $null
    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop
        & $add 'Secure Boot' $sb $(if ($sb) { 'ligado' } else { 'desligado' }) $null
    } catch { & $add 'Secure Boot' $null 'nao informado (BIOS legado ou precisa de admin)' $null }
    if (-not (Test-IsAdmin)) { & $add 'TPM' $null 'precisa de administrador' $null }
    else { try {
        $tpm = Get-Tpm -ErrorAction Stop
        & $add 'TPM' ([bool]$tpm.TpmReady) $(if ($tpm.TpmPresent) { if ($tpm.TpmReady) { 'presente e pronto' } else { 'presente, nao pronto' } } else { 'ausente' }) $null
    } catch { & $add 'TPM' $null 'precisa de administrador' $null } }
    try {
        $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
        & $add "BitLocker ($env:SystemDrive)" ($bl.ProtectionStatus -eq 'On') ("$($bl.VolumeStatus), protecao $($bl.ProtectionStatus)") $null
    } catch { & $add 'BitLocker' $null 'nao informado (edicao Home ou precisa de admin)' $null }
    $ss = Get-RegValue 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen'
    & $add 'SmartScreen' ($ss -ne 0) $(if ($ss -eq 0) { 'desligado por politica' } else { 'ligado (padrao)' }) $null
    $rdp = Get-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
    & $add 'Area de Trabalho Remota' ($rdp -ne 0) $(if ($rdp -eq 0) { 'ACEITANDO conexoes' } else { 'desligada' }) $null
    $smb1 = $null; try { $smb1 = (Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol } catch {}
    if ($null -ne $smb1) { & $add 'SMBv1 (protocolo antigo)' (-not $smb1) $(if ($smb1) { 'LIGADO (vulneravel)' } else { 'desligado' }) 'smb1_off' }
    $au = Get-RegValue 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' 'AutoAdminLogon'
    & $add 'Login automatico' ($au -ne '1') $(if ($au -eq '1') { 'LIGADO (senha guardada no registro)' } else { 'desligado' }) $null
    $reboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    & $add 'Reinicializacao pendente' (-not $reboot) $(if ($reboot) { 'atualizacoes esperando reiniciar' } else { 'nenhuma' }) $null
    return $c
}

function Invoke-SecurityFix([string]$Fix) {
    if (-not (Assert-Admin 'Esta correcao')) { return }
    if ($WMB.DryRun) { Write-Dim "[simulacao] $Fix"; return }
    try {
        switch ($Fix) {
            'defender_rt' { Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop }
            'defender_update' { Update-MpSignature -ErrorAction Stop }
            'defender_scan' { Write-Info 'Verificacao rapida em andamento (alguns minutos)...'; Start-MpScan -ScanType QuickScan -ErrorAction Stop }
            'firewall_on' { Set-NetFirewallProfile -Profile Domain, Public, Private -Enabled True -ErrorAction Stop }
            'smb1_off' { Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction Stop }
        }
        Add-Receipt 'security' $Fix "correcao: $Fix"
        Write-Ok 'Feito.'
    } catch { Write-Err $_.Exception.Message }
}

function Show-UnsignedStartup {
    Write-Info 'Verificando assinaturas dos programas de inicializacao...'
    $items = @(Get-StartupItems | Where-Object { $_.Exe -and [IO.File]::Exists($_.Exe) })
    $rows = foreach ($i in $items) {
        $sig = Get-AuthenticodeSignature -LiteralPath $i.Exe -ErrorAction SilentlyContinue
        [pscustomobject]@{ Item = $i; Status = "$($sig.Status)"; Signer = $(if ($sig.SignerCertificate) { ($sig.SignerCertificate.Subject -replace '^CN=("?)([^,"]+).*$', '$2') } else { '' }) }
    }
    $bad = @($rows | Where-Object { $_.Status -ne 'Valid' })
    Write-Title ("Inicializacao: {0} item(ns) sem assinatura valida de {1}" -f $bad.Count, @($rows).Count)
    foreach ($r in $bad) { Write-Warn ("{0,-28} {1,-12} {2}" -f (Limit-Text $r.Item.Name 28), $r.Status, $r.Item.Exe) }
    if ($bad.Count) { Write-Dim 'Sem assinatura nao quer dizer virus, mas vale conferir. Desative em Inicializacao se nao reconhecer.' }
    Wait-Key
}

function Show-SecurityMenu {
    while ($true) {
        Write-Info 'Verificando...'
        $checks = @(Get-SecurityChecks)
        Write-Title 'Seguranca do Windows'
        $i = 0
        foreach ($c in $checks) {
            $i++
            $mark = if ($c.Ok -eq $true) { '[ok]' } elseif ($c.Ok -eq $false) { '[!!]' } else { '[ ?]' }
            $color = if ($c.Ok -eq $true) { 'Green' } elseif ($c.Ok -eq $false) { 'Red' } else { 'DarkGray' }
            Write-Host ("  {0,2} {1} {2,-36} {3}" -f $i, $mark, (T $c.Name), (T $c.Detail)) -ForegroundColor $color
        }
        $fixable = @($checks | Where-Object { $_.Ok -eq $false -and $_.Fix })
        $opts = @()
        foreach ($f in $fixable) { $opts += ,@($f.Fix, ('Corrigir: ' + $f.Name), '') }
        $opts += ,@('defender_scan', 'Verificacao rapida do Defender agora', '')
        $opts += ,@('unsigned', 'Programas de inicializacao sem assinatura', '')
        $opts += ,@('refresh', 'Verificar de novo', '')
        $c = Show-Menu 'Acoes' $opts
        switch ($c) { '0' { return } 'refresh' { } 'unsigned' { Show-UnsignedStartup } default { Invoke-SecurityFix $c; Wait-Key } }
    }
}
