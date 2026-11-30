# WashMyBelly CLI - Modo jogo
# Port de omniget-core/src/core/washmybelly/game (GPL-3.0), parte do Windows: enquanto o jogo roda, troca
# para o plano Alto Desempenho, sobe a prioridade do processo e tira o limitador de energia (EcoQoS);
# quando o jogo fecha (ou voce aperta Q), tudo volta como estava.

try {
    if (-not ('WmbGame' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WmbGame {
    [StructLayout(LayoutKind.Sequential)] public struct PPT { public uint Version; public uint ControlMask; public uint StateMask; }
    [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(uint a, bool i, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetProcessInformation(IntPtr h, int cls, ref PPT info, int size);
    // ProcessPowerThrottling = 4; ControlMask EXECUTION_SPEED = 1; StateMask 0 = sem limitador
    public static bool NoThrottle(int pid, bool on) {
        IntPtr h = OpenProcess(0x0200, false, pid);
        if (h == IntPtr.Zero) return false;
        try { PPT p = new PPT(); p.Version = 1; p.ControlMask = on ? 1u : 0u; p.StateMask = 0; return SetProcessInformation(h, 4, ref p, Marshal.SizeOf(p)); }
        finally { CloseHandle(h); }
    }
}
'@
    }
} catch {}

function Get-GameStatus {
    return [pscustomobject]@{
        GameMode = (Get-RegValue 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled')
        GameBar = (Get-RegValue 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled')
        Hags = (Get-RegValue 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode')
        Vrr = (Get-RegValue 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings')
    }
}

function Invoke-GameBoost {
    $procs = @(Get-Process | Where-Object { $_.MainWindowTitle -and $_.Id -ne $PID } | Sort-Object WorkingSet64 -Descending)
    $pick = Select-Items -Title 'Escolha o jogo (janelas abertas)' -Single -Items $procs -Columns @(
        @('Processo', 28, { param($p) $p.ProcessName }), @('Memoria', 9, { param($p) Format-Size $p.WorkingSet64 }), @('Janela', 60, { param($p) $p.MainWindowTitle }))
    if (-not $pick -or $pick.Count -eq 0) { return }
    $p = $pick[0]
    if ($WMB.DryRun) { Write-Dim "[simulacao] modo jogo para $($p.ProcessName)"; Wait-Key; return }
    $undo = @()
    $prevScheme = Get-ActiveSchemeGuid
    $high = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $ult = Get-PowerSchemes | Where-Object { $_.Name -match 'Ultimate|M.ximo' } | Select-Object -First 1
    $target = if ($ult) { $ult.Guid } else { $high }
    if ($prevScheme -and $prevScheme -ne $target) {
        $r = Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments "/setactive $target" -TimeoutSec 20
        if ($r.ExitCode -eq 0) { $undo += 'power'; Write-Ok 'Plano de energia: alto desempenho' }
    }
    $prevPrio = $null
    try { $prevPrio = $p.PriorityClass; $p.PriorityClass = 'AboveNormal'; $undo += 'prio'; Write-Ok 'Prioridade do jogo: acima do normal' } catch { Write-Warn 'Nao deu para mudar a prioridade (jogo como administrador?).' }
    if (('WmbGame' -as [type]) -and [WmbGame]::NoThrottle($p.Id, $true)) { $undo += 'eco'; Write-Ok 'Limitador de energia (EcoQoS) desligado para o jogo' }
    Write-Info "Modo jogo ativo para $($p.ProcessName). Ele desliga sozinho quando o jogo fechar. Aperte Q para desligar antes."
    try {
        while (-not $p.HasExited) {
            if ([Console]::KeyAvailable) { $k = [Console]::ReadKey($true); if ($k.Key -eq 'Q') { break } }
            Start-Sleep -Milliseconds 500
            $p.Refresh()
        }
    } finally {
        if ($undo -contains 'power' -and $prevScheme) { [void](Invoke-Proc -FilePath (Get-SysExe 'powercfg.exe') -Arguments "/setactive $prevScheme" -TimeoutSec 20) }
        if (-not $p.HasExited) {
            if ($undo -contains 'prio' -and $prevPrio) { try { $p.PriorityClass = $prevPrio } catch {} }
            if ($undo -contains 'eco') { [void][WmbGame]::NoThrottle($p.Id, $false) }
        }
        Write-Ok 'Modo jogo desligado; tudo voltou como estava.'
    }
    Wait-Key
}

function Set-GameRegistry([string]$Key, [string]$Name, [int]$Value, [string]$Label) {
    if ($Key.StartsWith('HKLM') -and -not (Assert-Admin $Label)) { return }
    $t = [pscustomobject]@{ Id = "game.$Name"; Label = $Label; Restart = $Key.StartsWith('HKLM'); MinBuild = $null; MaxBuild = $null; Editions = @(); Requires = @()
        Ops = @([pscustomobject]@{ op = 'reg_set'; hive = $Key.Substring(0, 4); key = $Key.Substring(5); name = $Name; kind = 'REG_DWORD'; data = [string]$Value }) }
    $r = Invoke-Tweak $t
    if ($r[0]) { Write-Ok "${Label}: $($r[1])" } else { Write-Warn "${Label}: $($r[1])" }
}

function Show-GameMenu {
    while ($true) {
        $s = Get-GameStatus
        $gm = if ($s.GameMode -eq 0) { 'desligado' } else { 'ligado' }
        $gb = if ($s.GameBar -eq 1) { 'ligada' } else { 'desligada' }
        $hg = switch ($s.Hags) { 2 { 'ligado' } 1 { 'desligado' } default { 'nao suportado/padrao' } }
        $c = Show-Menu 'Modo jogo' @(
            @('boost', 'Turbinar um jogo aberto', 'plano de energia, prioridade e EcoQoS; volta sozinho'),
            @('gm', ("Game Mode do Windows: $gm"), 'alternar'),
            @('gb', ("Gravacao em segundo plano (Game Bar/DVR): $gb"), 'alternar; desligada ganha desempenho'),
            @('hags', ("Agendamento de GPU por hardware: $hg"), 'alternar (admin, reiniciar)')
        )
        switch ($c) {
            '0' { return }
            'boost' { Invoke-GameBoost }
            'gm' { Set-GameRegistry 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled' $(if ($s.GameMode -eq 0) { 1 } else { 0 }) 'Game Mode'; Wait-Key }
            'gb' {
                Set-GameRegistry 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' $(if ($s.GameBar -eq 1) { 0 } else { 1 }) 'Gravacao em segundo plano'
                Set-GameRegistry 'HKCU\System\GameConfigStore' 'GameDVR_Enabled' $(if ($s.GameBar -eq 1) { 0 } else { 1 }) 'Game DVR'
                Wait-Key
            }
            'hags' { Set-GameRegistry 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' $(if ($s.Hags -eq 2) { 1 } else { 2 }) 'Agendamento de GPU por hardware'; Wait-Key }
        }
    }
}
