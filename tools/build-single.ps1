# Gera dist\WashMyBelly.cmd: um arquivo unico que leva wmb.ps1, lib\ e data\ embutidos.
# Na primeira execucao ele extrai o conteudo para %LOCALAPPDATA%\WashMyBelly\app\<hash>
# e depois so roda de la. Basta copiar esse .cmd para outro PC e abrir.
#
# Uso:  powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-single.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$stage = Join-Path $env:TEMP ('wmb-build-' + [guid]::NewGuid().ToString('N'))
$zip = $stage + '.zip'

try {
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    foreach ($f in @('wmb.ps1', 'LICENSE', 'README.md')) { Copy-Item -LiteralPath (Join-Path $root $f) -Destination $stage }
    foreach ($d in @('lib', 'data', 'lang')) { Copy-Item -LiteralPath (Join-Path $root $d) -Destination $stage -Recurse }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)
    $bytes = [IO.File]::ReadAllBytes($zip)

    $sha = [Security.Cryptography.SHA256]::Create()
    $hash = (-join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') })).Substring(0, 12)

    $b64 = [Convert]::ToBase64String($bytes, [Base64FormattingOptions]::InsertLineBreaks)

    # Trecho PowerShell que extrai o payload (fica numa linha so dentro do .cmd; sem % nem aspas duplas)
    $extract = @(
        "`$ErrorActionPreference='Stop'"
        "`$t=[IO.File]::ReadAllText(`$env:WMB_SELF)"
        "`$m='::WMB'+'-PAYLOAD::'"
        "`$i=`$t.LastIndexOf(`$m)"
        "if(`$i -lt 0){throw 'payload nao encontrado'}"
        "`$b=[Convert]::FromBase64String((`$t.Substring(`$i+`$m.Length) -replace '\s',''))"
        "`$app=`$env:WMB_APP"
        "`$tmp=`$app+'.tmp'+`$PID"
        "New-Item -ItemType Directory -Path `$tmp -Force | Out-Null"
        "`$z=Join-Path `$tmp 'payload.zip'"
        "[IO.File]::WriteAllBytes(`$z,`$b)"
        "Add-Type -AssemblyName System.IO.Compression.FileSystem"
        "[IO.Compression.ZipFile]::ExtractToDirectory(`$z,`$tmp)"
        "Remove-Item -LiteralPath `$z -Force"
        "if(Test-Path -LiteralPath `$app){Remove-Item -LiteralPath `$tmp -Recurse -Force}else{Rename-Item -LiteralPath `$tmp -NewName (Split-Path -Leaf `$app)}"
        "Get-ChildItem -LiteralPath (Split-Path -Parent `$app) -Directory | Where-Object { `$_.FullName -ne `$app } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue"
    ) -join '; '
    if ($extract -match '[%"]') { throw 'o trecho de extracao nao pode conter % nem aspas duplas' }

    $cmd = @"
@echo off
rem WashMyBelly CLI - arquivo unico. Port do Wash My Belly do OmniGet (https://github.com/tonhowtf/omniget), GPL-3.0.
rem Na primeira vez extrai os arquivos para %LOCALAPPDATA%\WashMyBelly\app e depois roda de la.
setlocal
chcp 65001 >nul
set "WMB_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "WMB_SELF=%~f0"
set "WMB_APP=%LOCALAPPDATA%\WashMyBelly\app\$hash"
if exist "%WMB_APP%\wmb.ps1" goto run
echo Preparando o WashMyBelly (so na primeira vez)...
"%WMB_PS%" -NoProfile -ExecutionPolicy Bypass -Command "$extract"
if not exist "%WMB_APP%\wmb.ps1" (
  echo Falha ao extrair os arquivos do WashMyBelly.
  pause
  exit /b 1
)
:run
"%WMB_PS%" -NoProfile -ExecutionPolicy Bypass -File "%WMB_APP%\wmb.ps1" %*
exit /b %errorlevel%

::WMB-PAYLOAD::
$b64
"@

    New-Item -ItemType Directory -Path $dist -Force | Out-Null
    $out = Join-Path $dist 'WashMyBelly.cmd'
    [IO.File]::WriteAllText($out, ($cmd -replace "`r?`n", "`r`n"), (New-Object Text.ASCIIEncoding))
    $kb = [math]::Round((Get-Item -LiteralPath $out).Length / 1KB)
    Write-Host "Gerado: $out ($kb KB, versao $hash)"
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
}
