# WashMyBelly CLI - execucao direta pelo PowerShell, sem deixar rastro.
#
#   irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1 | iex
#
# Com argumentos (ex.: modo simulacao):
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1))) -DryRun
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1))) -Lang en
#
# Baixa a versao mais recente do GitHub para uma pasta temporaria da sessao (%TEMP%\WashMyBelly-<id>),
# com o programa, o historico, os logs e os backups. Um processo oculto espera o WashMyBelly fechar
# (inclusive fechando a janela no X, e tambem a janela de administrador, se reabrir como admin) e
# entao apaga essa pasta inteira.
# Atencao: com isso o "Historico / desfazer" e a quarentena so valem enquanto a janela estiver aberta.

& {
    $WmbArgs = @($args)
    $repo = 'kodiq123/washmybelly-cli'
    $branch = 'main'
    $ErrorActionPreference = 'Stop'
    # Mensagens no idioma do Windows (o programa em si tem a opcao Idioma / Language e o parametro -Lang)
    $pt = $false; try { $pt = (Get-UICulture).Name -like 'pt*' } catch {}
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $session = Join-Path $env:TEMP ('WashMyBelly-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    $app = Join-Path $session 'app'
    $state = Join-Path $session 'state'
    $lockDir = Join-Path $state 'locks'
    New-Item -ItemType Directory -Path $lockDir -Force | Out-Null
    # Lock deste processo: impede o vigia de apagar a pasta durante o download
    $myLock = [IO.File]::Open((Join-Path $lockDir 'get.lock'), 'OpenOrCreate', 'ReadWrite', 'None')

    # Vigia oculto: espera todas as instancias soltarem seus locks e apaga a sessao.
    # Fica fora desta janela, entao roda mesmo se ela for fechada no X.
    $watch = @"
`$s = '$($session -replace "'", "''")'
`$l = Join-Path `$s 'state\locks'
Start-Sleep -Seconds 3
`$idle = 0
while (`$idle -lt 5) {
    `$busy = `$false
    foreach (`$f in @(Get-ChildItem -LiteralPath `$l -File -ErrorAction SilentlyContinue)) {
        try { Remove-Item -LiteralPath `$f.FullName -Force -ErrorAction Stop } catch { `$busy = `$true }
    }
    if (`$busy) { `$idle = 0 } else { `$idle++ }
    Start-Sleep -Seconds 2
}
for (`$i = 0; `$i -lt 10 -and (Test-Path -LiteralPath `$s); `$i++) {
    Remove-Item -LiteralPath `$s -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath `$s) { Start-Sleep -Seconds 3 }
}
"@
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($watch))
    # Criado via WMI: assim o vigia nao e filho desta janela e nao morre junto com ela
    # (alguns terminais encerram a arvore inteira de processos ao fechar).
    $watchCmd = '"' + $ps + '" -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand ' + $enc
    $started = $false
    try {
        $si = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{ ShowWindow = [uint16]0 }
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $watchCmd; ProcessStartupInformation = $si }
        $started = ($r.ReturnValue -eq 0)
    } catch {}
    if (-not $started) {
        Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc) -WindowStyle Hidden | Out-Null
    }

    try {
        Write-Host $(if ($pt) { 'Baixando o WashMyBelly CLI...' } else { 'Downloading WashMyBelly CLI...' }) -ForegroundColor Cyan
        $zip = Join-Path $session 'src.zip'
        (New-Object Net.WebClient).DownloadFile("https://codeload.github.com/$repo/zip/refs/heads/$branch", $zip)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $unz = Join-Path $session 'unz'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $unz)
        $src = Get-ChildItem -LiteralPath $unz -Directory | Select-Object -First 1
        if (-not $src -or -not (Test-Path -LiteralPath (Join-Path $src.FullName 'wmb.ps1'))) { throw 'pacote baixado nao contem o wmb.ps1' }
        Move-Item -LiteralPath $src.FullName -Destination $app
        Remove-Item -LiteralPath $zip, $unz -Recurse -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Host ($(if ($pt) { 'Falha ao baixar o WashMyBelly: ' } else { 'Failed to download WashMyBelly: ' }) + $_.Exception.Message) -ForegroundColor Red
        $myLock.Dispose()
        return
    }

    # Restos da versao antiga do get.ps1, que guardava o programa em %LOCALAPPDATA%\WashMyBelly\app
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'WashMyBelly\app') -Recurse -Force -ErrorAction SilentlyContinue

    try { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $app 'wmb.ps1') -StateDir $state @WmbArgs } finally { $myLock.Dispose() }
    Write-Host $(if ($pt) { 'WashMyBelly fechado. Os arquivos temporarios serao apagados em alguns segundos.' } else { 'WashMyBelly closed. Its temporary files will be deleted in a few seconds.' }) -ForegroundColor DarkGray
} @args
