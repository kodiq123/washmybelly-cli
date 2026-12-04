# Lista os textos da interface (em portugues) que podem ser traduzidos, a partir do codigo.
# Gera tools\i18n-keys.json: [{ key, where }]. Textos montados com variaveis viram modelos com {0}, {1}...
# Uso: powershell -NoProfile -File tools\i18n-extract.ps1 [-Lang en]   (com -Lang, mostra o que falta em lang\<lang>.json)

param([string]$Lang = '')

$root = Split-Path -Parent $PSScriptRoot
$files = @(Get-Item (Join-Path $root 'wmb.ps1')) + @(Get-ChildItem (Join-Path $root 'lib') -Filter '*.ps1')
$found = [ordered]@{}

function Test-Human([string]$s) {
    if ($s.Length -lt 2) { return $false }
    $lit = $s -replace '\{\d+[^}]*\}', ''
    if (($lit -replace '[^A-Za-z]', '').Length -lt 3) { return $false }
    if ($s -match '^(HK(LM|CU|CR|U)|Registry::|\\\\|[A-Za-z]:\\|https?://)') { return $false }
    if ($s -match '^[\w\.\-\\/:\*\?]+$' -and $s -notmatch '^[A-Z][a-z]') { return $false }   # identificadores, caminhos, chaves
    if ($s -match '^\$|^-[A-Za-z]+$|^\*\.|\.(exe|dll|json|ps1|reg|txt|log|xml|sys|db|lnk)$') { return $false }
    if ($s -match '^\(\?|\\[dswbDSWB]|\[\^') { return $false }   # regex
    if ($lit -match '[;{}]\s*$|^\s*(public|static|if \(|return |\[DllImport|using )') { return $false }   # C# embutido
    if ($s -cmatch '^[a-z]+[A-Z]\w*$|^[A-Z][a-z]+[A-Z]\w*$|^[A-Z0-9_]+$') { return $false }   # camelCase, PascalCase, CONSTANTES
    if ($s -notmatch ' ' -and $s -cmatch '^[a-z0-9_\.\-]+$' -and $s -notmatch '^(nao|sim|ligad[oa]s?|desligad[oa]s?|ativ[oa]s?|desativad[oa]s?|ausente|nenhum|nenhuma|todos|desconhecido|ok|erro|falhou|feito|pendente|removido|instalad[oa]|padrao|protegido|bloqueado|aplicad[oa]|ignorado|parado|rodando|habilitad[oa]|desabilitad[oa]|automatico|manual|usuario|sistema|maquina|programa|servico|tarefa|pasta|arquivo|alto|baixo|medio|alta|baixa|media|seguro|risco|cuidado|opcional|recomendado|livre|usado|total|nunca|sempre|hoje|ontem|minutos?|horas?|dias?|segundos?|agora|atualizado|desatualizado)$') { return $false }
    return $true
}

function Get-Template($ast) {
    # Converte uma expressao (string, concatenacao, string expansivel) em modelo; $null se nao for texto.
    if ($ast -is [Management.Automation.Language.StringConstantExpressionAst]) {
        if ($ast.StringConstantType -eq 'BareWord') { return $null }
        return $ast.Value
    }
    if ($ast -is [Management.Automation.Language.ExpandableStringExpressionAst]) {
        if ($ast.NestedExpressions.Count -eq 0) { return $ast.Value }
        $t = $ast.Extent.Text
        if ($t.StartsWith('@"')) { return $null }
        $t = $t.Substring(1, $t.Length - 2)
        $n = 0
        foreach ($e in ($ast.NestedExpressions | Sort-Object { $_.Extent.StartOffset } -Descending)) {
            $rel = $e.Extent.StartOffset - $ast.Extent.StartOffset - 1
            $t = $t.Remove($rel, $e.Extent.Text.Length).Insert($rel, '{#}')
        }
        $out = ''; $parts = $t -split '\{#\}'
        for ($k = 0; $k -lt $parts.Count; $k++) { if ($k -gt 0) { $out += '{' + ($k - 1) + '}' }; $out += $parts[$k] }
        return ($out -replace '`n', "`n" -replace '`t', "`t" -replace '`"', '"' -replace '``', '`')
    }
    if ($ast -is [Management.Automation.Language.ParenExpressionAst]) { return (Get-Template $ast.Pipeline.PipelineElements[0].Expression) }
    if ($ast -is [Management.Automation.Language.BinaryExpressionAst] -and $ast.Operator -eq 'Plus') {
        $flat = New-Object System.Collections.Generic.List[object]
        function Flatten($a) {
            if ($a -is [Management.Automation.Language.BinaryExpressionAst] -and $a.Operator -eq 'Plus') { Flatten $a.Left; Flatten $a.Right }
            elseif ($a -is [Management.Automation.Language.ParenExpressionAst] -and $a.Pipeline.PipelineElements.Count -eq 1 -and $a.Pipeline.PipelineElements[0].Expression -is [Management.Automation.Language.BinaryExpressionAst] -and $a.Pipeline.PipelineElements[0].Expression.Operator -eq 'Plus') { Flatten $a.Pipeline.PipelineElements[0].Expression }
            else { $flat.Add($a) }
        }
        Flatten $ast
        $hasStr = $false; foreach ($f in $flat) { if ($f -is [Management.Automation.Language.StringConstantExpressionAst] -and $f.StringConstantType -ne 'BareWord') { $hasStr = $true } }
        if (-not $hasStr) { return $null }
        $out = ''; $n = 0
        foreach ($f in $flat) {
            if ($f -is [Management.Automation.Language.StringConstantExpressionAst] -and $f.StringConstantType -ne 'BareWord') { $out += $f.Value }
            elseif ($f -is [Management.Automation.Language.ExpandableStringExpressionAst] -and $f.NestedExpressions.Count -eq 0) { $out += $f.Value }
            else { $out += '{' + $n + '}'; $n++ }
        }
        return $out
    }
    return $null
}

foreach ($file in $files) {
    $tokens = $null; $errs = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errs)
    $rel = $file.FullName.Substring($root.Length + 1)
    $nodes = $ast.FindAll({ param($a)
        $a -is [Management.Automation.Language.StringConstantExpressionAst] -or
        $a -is [Management.Automation.Language.ExpandableStringExpressionAst] -or
        ($a -is [Management.Automation.Language.BinaryExpressionAst] -and $a.Operator -eq 'Plus') }, $true)
    foreach ($n in $nodes) {
        $t = Get-Template $n
        if ($null -eq $t) { continue }
        foreach ($s in @($t) + @($t -split "`r?`n" | ForEach-Object { $_.Trim() })) {
            if (-not (Test-Human $s)) { continue }
            if (-not $found.Contains($s)) { $found[$s] = "$rel`:$($n.Extent.StartLineNumber)" }
        }
    }
}

$list = foreach ($k in $found.Keys) { [pscustomobject]@{ key = $k; where = $found[$k] } }
$out = Join-Path $PSScriptRoot 'i18n-keys.json'
[IO.File]::WriteAllText($out, ($list | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding $false))
Write-Host "$($list.Count) textos em $out"

if ($Lang) {
    $dictFile = Join-Path $root "lang\$Lang.json"
    $dict = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    if (Test-Path $dictFile) { Add-Type -AssemblyName System.Web.Extensions; $dict = (New-Object System.Web.Script.Serialization.JavaScriptSerializer).DeserializeObject([IO.File]::ReadAllText($dictFile, [Text.Encoding]::UTF8)) }
    $missing = @($list | Where-Object { -not $dict.ContainsKey($_.key) -and -not $dict.ContainsKey($_.key.Trim()) })
    Write-Host "$($missing.Count) sem traducao em lang\$Lang.json"
    $mf = Join-Path $PSScriptRoot "i18n-missing-$Lang.json"
    [IO.File]::WriteAllText($mf, ($missing | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding $false))
}
