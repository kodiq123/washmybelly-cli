# WashMyBelly CLI - instalador/execucao direta pelo PowerShell.
#
#   irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1 | iex
#
# Com argumentos (ex.: modo simulacao):
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/kodiq123/washmybelly-cli/main/get.ps1))) -DryRun
#
# Baixa a versao mais recente do GitHub para %LOCALAPPDATA%\WashMyBelly\app\<commit>,
# reaproveita o que ja foi baixado e abre o wmb.ps1 numa sessao separada do PowerShell
# (assim nada fica carregado na sua sessao atual).

& {
    $WmbArgs = @($args)

    $repo = 'kodiq123/washmybelly-cli'
    $branch = 'main'
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

    $base = Join-Path $env:LOCALAPPDATA 'WashMyBelly\app'
    New-Item -ItemType Directory -Path $base -Force | Out-Null

    # Descobre o commit mais recente; se a API falhar (sem internet, limite), usa o que ja esta baixado.
    $sha = $null
    try {
        $c = Invoke-RestMethod -UseBasicParsing -Headers @{ 'User-Agent' = 'washmybelly-cli' } -Uri "https://api.github.com/repos/$repo/commits/$branch"
        $sha = ([string]$c.sha).Substring(0, 12)
    } catch {}

    $app = $null
    if ($sha) {
        $app = Join-Path $base $sha
    } else {
        $last = Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'wmb.ps1') } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($last) { $app = $last.FullName; Write-Host 'Sem acesso ao GitHub; usando a versao ja baixada.' -ForegroundColor Yellow }
    }

    if (-not $app -or -not (Test-Path -LiteralPath (Join-Path $app 'wmb.ps1'))) {
        Write-Host 'Baixando o WashMyBelly CLI...' -ForegroundColor Cyan
        $ref = if ($sha) { $c.sha } else { $branch }
        $tmp = Join-Path $env:TEMP ('wmb-get-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            $zip = Join-Path $tmp 'src.zip'
            (New-Object Net.WebClient).DownloadFile("https://codeload.github.com/$repo/zip/$ref", $zip)
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
            $src = Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1
            if (-not $src -or -not (Test-Path -LiteralPath (Join-Path $src.FullName 'wmb.ps1'))) { throw 'pacote baixado nao contem o wmb.ps1' }
            if (-not $app) { $app = Join-Path $base 'latest' }
            if (Test-Path -LiteralPath $app) { Remove-Item -LiteralPath $app -Recurse -Force }
            Move-Item -LiteralPath $src.FullName -Destination $app
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
        # Apaga versoes antigas
        Get-ChildItem -LiteralPath $base -Directory | Where-Object { $_.FullName -ne $app } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }

    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $app 'wmb.ps1') @WmbArgs
} @args
