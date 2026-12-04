# WashMyBelly CLI - Limpeza
# Port de omniget-core/src/core/washmybelly/clean (GPL-3.0). Regras: OmniGet (GPL-3.0), Kudu (MIT),
# BleachBit CleanerML (GPL-3.0); artefatos de projeto: kondo (MIT). Ver data/*/LICENSE.

try {
    if (-not ('WmbClean' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Security.Cryptography;
public static class WmbClean {
    // idade em dias do arquivo mais novo dentro de path (0 = algo usado hoje)
    public static double NewestAgeDays(string path) {
        DateTime now = DateTime.Now;
        try {
            if (File.Exists(path)) return (now - File.GetLastWriteTime(path)).TotalDays;
        } catch { return 0; }
        double best = double.MaxValue; bool any = false;
        var stack = new Stack<string>(); stack.Push(path);
        while (stack.Count > 0) {
            string d = stack.Pop();
            try {
                foreach (var fi in new DirectoryInfo(d).EnumerateFileSystemInfos()) {
                    if ((fi.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    if ((fi.Attributes & FileAttributes.Directory) != 0) { stack.Push(fi.FullName); continue; }
                    any = true;
                    double a = (now - fi.LastWriteTime).TotalDays;
                    if (a < best) best = a;
                    if (best < 1) return best;
                }
            } catch { }
        }
        if (!any) { try { return (now - Directory.GetLastWriteTime(path)).TotalDays; } catch { return 0; } }
        return best;
    }
    static byte[] Edge(string p, long len) {
        const int E = 65536;
        using (var f = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
            int n = (int)Math.Min(len, E);
            byte[] buf = new byte[n * 2];
            int r = f.Read(buf, 0, n);
            if (len > E) { f.Seek(Math.Max(len - E, E), SeekOrigin.Begin); r += f.Read(buf, n, n); }
            using (var h = SHA1.Create()) return h.ComputeHash(buf, 0, r);
        }
    }
    public static string PartialHash(string p, long len) { try { return BitConverter.ToString(Edge(p, len)); } catch { return null; } }
    public static string FullHash(string p) {
        try {
            using (var f = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1 << 20))
            using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(f));
        } catch { return null; }
    }
}
'@
    }
} catch {}

# ================================================================ regras

$script:CleanRules = $null
function Get-CleanRules {
    if ($script:CleanRules) { return $script:CleanRules }
    $c = Read-JsonFile 'clean\rules.json'
    $script:CleanRules = @($c.rules)
    return $script:CleanRules
}

$script:CatPt = @{ system = 'Sistema'; logs = 'Logs'; shader_cache = 'Shaders'; browser = 'Navegadores'; privacy = 'Privacidade'; games = 'Jogos'; dev = 'Desenvolvimento'; user_files = 'Seus arquivos'; apps = 'Apps'; database = 'Bancos de dados'; trash = 'Lixeira' }

function Test-RuleNeedsAdmin($Rule) { return [bool](@($Rule.requires) | Where-Object { $_.type -eq 'admin' }) }

function Test-RuleDefault($Rule) {
    if ($Rule.risk -eq 'extreme' -or $Rule.id -in @('ours.incomplete_downloads') -or "$($Rule.description)".Contains('Warning:')) { return $false }
    if ($Rule.category -in @('privacy', 'user_files', 'trash', 'database')) { return $false }
    if ((Test-RuleNeedsAdmin $Rule) -and -not (Test-IsAdmin)) { return $false }
    return $true
}

# Expande %VAR%, $VAR e ${VAR}. Retorna $null se alguma variavel nao existir.
function Expand-WmbVars([string]$Pattern) {
    $eval = {
        param($name)
        $v = [Environment]::GetEnvironmentVariable($name)
        if (-not $v) {
            switch ($name.ToLower()) {
                'windir' { $v = $env:SystemRoot } 'systemroot' { $v = $env:SystemRoot } 'home' { $v = $env:USERPROFILE }
                'localappdata' { $v = $env:LOCALAPPDATA } 'appdata' { $v = $env:APPDATA } 'userprofile' { $v = $env:USERPROFILE }
                'programfiles' { $v = $env:ProgramFiles } 'programfiles(x86)' { $v = ${env:ProgramFiles(x86)} } 'programdata' { $v = $env:ProgramData }
                'allusersprofile' { $v = $env:ProgramData } 'commonprogramfiles' { $v = $env:CommonProgramFiles } 'temp' { $v = $env:TEMP } 'tmp' { $v = $env:TEMP }
                'systemdrive' { $v = $env:SystemDrive } 'publicdesktop' { $v = Join-Path $env:PUBLIC 'Desktop' }
            }
        }
        return $v
    }
    $s = [regex]::Replace($Pattern, '%([A-Za-z0-9_()]+)%', { param($m) $v = & $eval $m.Groups[1].Value; if (-not $v) { $script:__miss = $true; return $m.Value }; $v })
    $s = [regex]::Replace($s, '\$\{([A-Za-z0-9_()]+)\}|\$([A-Za-z_][A-Za-z0-9_]*)', { param($m) $n = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }; $v = & $eval $n; if (-not $v) { $script:__miss = $true; return $m.Value }; $v })
    return $s
}

function Resolve-RuleTarget([string]$Pattern) {
    $script:__miss = $false
    $p = Expand-WmbVars $Pattern
    if ($script:__miss -or -not $p) { return @() }
    $p = $p.Replace('/', '\')
    while ($p.Contains('\\')) { $p = $p.Replace('\\', '\') }
    $p = $p.TrimEnd('\')
    if (-not [IO.Path]::IsPathRooted($p)) { return @() }
    if ($p.IndexOfAny([char[]]@('*', '?')) -lt 0) {
        if ([IO.Directory]::Exists($p) -or [IO.File]::Exists($p)) { return @($p) }
        return @()
    }
    $parts = $p -split '\\'
    $cur = @($parts[0] + '\')
    for ($i = 1; $i -lt $parts.Count; $i++) {
        $seg = $parts[$i]
        if (-not $seg) { continue }
        $next = @()
        foreach ($c in $cur) {
            if ($seg.IndexOfAny([char[]]@('*', '?')) -ge 0) {
                try {
                    foreach ($ch in ([IO.DirectoryInfo]$c).EnumerateFileSystemInfos($seg)) {
                        if ($ch.Name -like $seg -and -not ($ch.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $next += $ch.FullName }
                    }
                } catch {}
            } else {
                $j = $c.TrimEnd('\') + '\' + $seg
                if ([IO.Directory]::Exists($j) -or [IO.File]::Exists($j)) { $next += $j }
            }
        }
        $cur = $next
        if ($cur.Count -eq 0) { return @() }
    }
    return $cur
}

function New-RuleMatcher($Rule) {
    $m = [pscustomobject]@{ Kind = $null; Names = @(); Ex = @() }
    $mk = {
        param($s)
        if ($s.StartsWith('path-re:')) { return @('path', [regex]::new($s.Substring(8), 'IgnoreCase')) }
        if ($s.StartsWith('re:')) { return @('re', [regex]::new($s.Substring(3), 'IgnoreCase')) }
        return @('wild', $s)
    }
    foreach ($i in @($Rule.include)) {
        if (-not $i) { continue }
        if ($i.StartsWith('type:')) { $m.Kind = $i.Substring(5, 1) } else { try { $m.Names += ,(& $mk $i) } catch {} }
    }
    foreach ($e in @($Rule.exclude)) { if ($e -and -not $e.StartsWith('type:')) { try { $m.Ex += ,(& $mk $e) } catch {} } }
    return $m
}

function Test-PatHit($p, [string]$Path, [string]$Name) {
    switch ($p[0]) { 'path' { return $p[1].IsMatch($Path) } 're' { return $p[1].IsMatch($Name) } default { return ($Name -like $p[1]) } }
}
function Test-Excluded($m, [string]$Path, [string]$Name) { foreach ($p in $m.Ex) { if (Test-PatHit $p $Path $Name) { return $true } }; return $false }
function Test-Included($m, [string]$Path, [string]$Name, [bool]$IsDir) {
    if ($m.Kind -eq 'f' -and $IsDir) { return $false }
    if ($m.Kind -eq 'd' -and -not $IsDir) { return $false }
    if ($m.Names.Count -eq 0) { return $true }
    foreach ($p in $m.Names) { if (Test-PatHit $p $Path $Name) { return $true } }
    return $false
}

function Get-NewestAgeDays([string]$Path) {
    if ('WmbClean' -as [type]) { return [WmbClean]::NewestAgeDays($Path) }
    $it = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $it) { return 0 }
    if (-not $it.PSIsContainer) { return ((Get-Date) - $it.LastWriteTime).TotalDays }
    $n = Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($n) { return ((Get-Date) - $n.LastWriteTime).TotalDays }
    return ((Get-Date) - $it.LastWriteTime).TotalDays
}

# Coleta o que uma regra removeria. Retorna lista de itens @{Path; Root; Bytes; Files; Contents}
function Get-RuleFindings($Rule) {
    $out = New-Object System.Collections.Generic.List[object]
    $m = New-RuleMatcher $Rule
    $age = [int]$Rule.min_age_days
    $type = $Rule.action.type
    if ($type -eq 'command') {
        if (Find-Program $Rule.action.program) { $out.Add([pscustomobject]@{ Path = ('cmd:' + $Rule.action.program); Root = ''; Bytes = 0; Files = 0; Contents = $false; Command = $true }) }
        return $out
    }
    $filtered = ($null -ne $m.Kind -or $m.Names.Count -gt 0)
    foreach ($t in @($Rule.targets)) {
        $literal = ($t.IndexOfAny([char[]]@('*', '?')) -lt 0)
        foreach ($p in (Resolve-RuleTarget $t)) {
            $it = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            if (-not $it -or ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            $name = $it.Name
            if ($type -eq 'delete') {
                if ((Test-Excluded $m $p $name) -or -not (Test-Included $m $p $name $it.PSIsContainer)) { continue }
                if ($age -gt 0 -and (Get-NewestAgeDays $p) -lt $age) { continue }
                $root = Split-Path -Parent $p
                if (Test-Protected -Path $p -Rule -Root $root) { continue }
                $ms = Measure-Dir $p
                if ($it.PSIsContainer -and $ms.Files -eq 0) { continue }
                $out.Add([pscustomobject]@{ Path = $p; Root = $root; Bytes = $ms.Bytes; Files = [Math]::Max(1, $ms.Files); Contents = $false; Command = $false })
                continue
            }
            # delete_contents
            if (-not $it.PSIsContainer -or (Test-Excluded $m $p $name)) { continue }
            if ($filtered) {
                $files = New-Object System.Collections.Generic.List[string]; $bytes = 0
                $now = Get-Date
                $stack = New-Object System.Collections.Generic.Stack[string]; $stack.Push($p)
                while ($stack.Count -gt 0 -and $files.Count -lt 20000) {
                    $d = $stack.Pop()
                    $ents = $null
                    try { $ents = ([IO.DirectoryInfo]$d).GetFileSystemInfos() } catch { continue }
                    foreach ($e in $ents) {
                        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                        if ($m.Ex.Count -and (Test-Excluded $m $e.FullName $e.Name)) { continue }
                        if ($e.Attributes -band [IO.FileAttributes]::Directory) {
                            if (Test-Protected -Path $e.FullName -Rule -Root $p) { continue }
                            if ($age -eq 0 -and $m.Kind -ne 'f' -and $m.Names.Count -gt 0 -and (Test-Included $m $e.FullName $e.Name $true)) {
                                $files.Add($e.FullName); $bytes += (Measure-Dir $e.FullName).Bytes; continue
                            }
                            $stack.Push($e.FullName); continue
                        }
                        if (-not (Test-Included $m $e.FullName $e.Name $false)) { continue }
                        if ($age -gt 0 -and ($now - $e.LastWriteTime).TotalDays -lt $age) { continue }
                        if (Get-ProtectionMatch $e.FullName) { continue }
                        $files.Add($e.FullName); $bytes += $e.Length
                    }
                }
                if ($files.Count -gt 0) { $out.Add([pscustomobject]@{ Path = $p; Root = $p; Bytes = $bytes; Files = $files.Count; Contents = $false; Command = $false; List = $files.ToArray() }) }
            } elseif ($age -gt 0 -or $m.Ex.Count -gt 0) {
                $files = @(); $bytes = 0; $count = 0
                foreach ($e in (Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue)) {
                    if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                    if (Test-Excluded $m $e.FullName $e.Name) { continue }
                    if ($age -gt 0 -and (Get-NewestAgeDays $e.FullName) -lt $age) { continue }
                    if (Test-Protected -Path $e.FullName -Rule -Root $p) { continue }
                    $ms = Measure-Dir $e.FullName
                    if ($e.PSIsContainer -and $ms.Files -eq 0) { continue }
                    $files += $e.FullName; $bytes += $ms.Bytes; $count += [Math]::Max(1, $ms.Files)
                }
                if ($files.Count -gt 0) { $out.Add([pscustomobject]@{ Path = $p; Root = $p; Bytes = $bytes; Files = $count; Contents = $false; Command = $false; List = $files }) }
            } else {
                if (Test-Protected -Path $p -Rule -Root $p) {
                    if ($literal) {
                        # pasta raiz protegida (ex.: %TEMP% = AppData\Local\Temp): remove os filhos um a um
                        $files = @(); $bytes = 0
                        foreach ($e in (Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue)) {
                            if (Test-Protected -Path $e.FullName -Rule -Root $p) { continue }
                            $files += $e.FullName; $bytes += (Measure-Dir $e.FullName).Bytes
                        }
                        if ($files.Count -gt 0) { $out.Add([pscustomobject]@{ Path = $p; Root = $p; Bytes = $bytes; Files = $files.Count; Contents = $false; Command = $false; List = $files }) }
                    }
                    continue
                }
                $ms = Measure-Dir $p
                if ($ms.Files -eq 0) { continue }
                $out.Add([pscustomobject]@{ Path = $p; Root = $p; Bytes = $ms.Bytes; Files = $ms.Files; Contents = $true; Command = $false })
            }
        }
    }
    return $out
}

function Get-SteamOrphanRule {
    $dirs = @()
    foreach ($lib in (Get-SteamLibraries)) { $d = Join-Path $lib 'steamapps'; if (Test-Path -LiteralPath $d) { $dirs += $d } }
    if ($dirs.Count -eq 0) { return $null }
    $installed = @{}
    foreach ($d in $dirs) { foreach ($f in (Get-ChildItem -LiteralPath $d -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) { if ($f.Name -match '^appmanifest_(\d+)\.acf$') { $installed[$Matches[1]] = $true } } }
    if ($installed.Count -eq 0) { return $null }
    $orph = @()
    foreach ($d in $dirs) {
        foreach ($s in (Get-ChildItem -LiteralPath (Join-Path $d 'shadercache') -Directory -ErrorAction SilentlyContinue)) {
            if ($s.Name -match '^\d+$' -and -not $installed.ContainsKey($s.Name) -and -not ($s.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $orph += $s.FullName }
        }
    }
    if ($orph.Count -eq 0) { return $null }
    return [pscustomobject]@{ id = 'windows.steam.shadercache_uninstalled'; os = @('windows'); category = 'games'; label = 'Shaders de jogos Steam desinstalados'
        description = 'Jogos removidos deixaram shaders compilados para tras.'; targets = $orph; include = @(); exclude = @(); running = @('steam.exe'); min_age_days = 0
        action = [pscustomobject]@{ type = 'delete' }; destination = 'unlink'; risk = 'destructive'; requires = @(); source = 'OmniGet'; license = 'GPL-3.0' }
}

function Get-RunningRuleBlocker($Rule, $Procs) {
    foreach ($r in @($Rule.running)) {
        if (-not $r) { continue }
        if ($r.Contains('\') -or $r.Contains('/') -or $r.StartsWith('%') -or $r.StartsWith('$')) {
            if ((Resolve-RuleTarget $r).Count -gt 0) { return $r }
        } else {
            $n = $r.ToLower() -replace '\.exe$', ''
            if ($Procs.ContainsKey($n)) { return $r }
        }
    }
    return $null
}

# ================================================================ varredura e execucao

function Invoke-JunkScan([string[]]$Categories = @()) {
    $rules = @(Get-CleanRules)
    $so = Get-SteamOrphanRule
    if ($so) { $rules += $so }
    if ($Categories.Count -gt 0) { $rules = @($rules | Where-Object { $Categories -contains $_.category }) }
    $procs = @{}; foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) { $procs[$p.ProcessName.ToLower()] = $true }
    $admin = Test-IsAdmin
    $results = New-Object System.Collections.Generic.List[object]
    $claimed = New-Object 'System.Collections.Generic.HashSet[string]'
    # um caminho ja pego por outra regra (ele ou uma pasta acima dele) nao conta de novo
    $isClaimed = {
        param($path)
        $x = (Get-NormPath $path)
        while ($x) {
            if ($claimed.Contains($x)) { return $true }
            $i2 = $x.LastIndexOf('\')
            if ($i2 -le 2) { break }
            $x = $x.Substring(0, $i2)
        }
        return $false
    }
    $i = 0
    foreach ($r in $rules) {
        $i++
        if ($i % 10 -eq 0) { Write-Progress -Activity 'Procurando lixo' -Status $r.label -PercentComplete ([int](100 * $i / $rules.Count)) }
        if ((@($r.requires) | Where-Object { $_.type -eq 'program' -and -not (Find-Program $_.name) })) { continue }
        $f = @()
        try { $f = @(Get-RuleFindings $r) } catch { continue }
        $kept = @()
        foreach ($x in $f) {
            if ($x.Command) { $kept += $x; continue }
            if ($x.List) {
                $lst = @($x.List | Where-Object { -not (& $isClaimed $_) })
                if ($lst.Count -eq 0) { continue }
                if ($lst.Count -ne $x.List.Count) {
                    $b = 0; foreach ($q in $lst) { $b += (Measure-Dir $q).Bytes }
                    $x = [pscustomobject]@{ Path = $x.Path; Root = $x.Root; Bytes = $b; Files = $lst.Count; Contents = $false; Command = $false; List = $lst }
                }
                foreach ($q in $x.List) { [void]$claimed.Add((Get-NormPath $q)) }
                $kept += $x
            } else {
                if (& $isClaimed $x.Path) { continue }
                $np = (Get-NormPath $x.Path) + '\'
                $inner = $false
                foreach ($c in $claimed) { if ($c.StartsWith($np)) { $inner = $true; break } }
                if ($inner) {
                    # outra regra ja pegou partes desta pasta: fica so com o resto, item por item
                    $lst = @(); $b = 0
                    foreach ($e in (Get-ChildItem -LiteralPath $x.Path -Force -ErrorAction SilentlyContinue)) {
                        $ne = Get-NormPath $e.FullName
                        if ($claimed.Contains($ne)) { continue }
                        $sub = $false; foreach ($c in $claimed) { if ($c.StartsWith($ne + '\')) { $sub = $true; break } }
                        if ($sub) { continue }
                        $lst += $e.FullName; $b += (Measure-Dir $e.FullName).Bytes
                    }
                    if ($lst.Count -eq 0) { continue }
                    $x = [pscustomobject]@{ Path = $x.Path; Root = $x.Root; Bytes = $b; Files = $lst.Count; Contents = $false; Command = $false; List = $lst }
                    foreach ($q in $lst) { [void]$claimed.Add((Get-NormPath $q)) }
                } else {
                    [void]$claimed.Add((Get-NormPath $x.Path))
                }
                $kept += $x
            }
        }
        $f = $kept
        if ($f.Count -eq 0) { continue }
        $bytes = 0; $files = 0; foreach ($x in $f) { $bytes += $x.Bytes; $files += $x.Files }
        if ($bytes -eq 0 -and -not ($f | Where-Object { $_.Command })) { continue }
        $needAdmin = Test-RuleNeedsAdmin $r
        $results.Add([pscustomobject]@{ Rule = $r; Findings = $f; Bytes = $bytes; Files = $files; NeedsAdmin = $needAdmin; Blocked = (Get-RunningRuleBlocker $r $procs); CanRun = ($admin -or -not $needAdmin) })
    }
    Write-Progress -Activity 'Procurando lixo' -Completed
    return @($results | Sort-Object @{ e = { -$_.Bytes } })
}

function Invoke-Maintenance([string]$Id) {
    switch ($Id) {
        'wu_stop' {
            Write-Dim 'Parando o Windows Update e o BITS...'
            if (-not $WMB.DryRun) { foreach ($s in @('wuauserv', 'bits')) { [void](Invoke-Proc -FilePath (Get-SysExe 'net.exe') -Arguments "stop $s /y" -TimeoutSec 120) } }
        }
        'delivery_optimization' {
            Write-Dim 'Limpando o cache da Otimizacao de Entrega pela ferramenta do Windows...'
            if (-not $WMB.DryRun) { try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop } catch { Write-Warn $_.Exception.Message } }
            return $true
        }
    }
    return $false
}

function Invoke-CleanResults([object[]]$Selected) {
    $total = 0; $fail = 0
    foreach ($s in $Selected) {
        $r = $s.Rule
        if ($s.Blocked) { Write-Warn "$($r.label): pulado, '$($s.Blocked)' esta aberto. Feche e tente de novo."; continue }
        if (-not $s.CanRun) { Write-Warn "$($r.label): precisa de administrador."; continue }
        $dest = switch ($r.destination) { 'trash' { 'trash' } 'quarantine' { 'quarantine' } default { 'unlink' } }
        if ($r.maintenance -eq 'delivery_optimization') { [void](Invoke-Maintenance 'delivery_optimization'); Add-Receipt 'clean' $r.id $r.label $null $s.Bytes; $total += $s.Bytes; continue }
        if ($r.maintenance) { [void](Invoke-Maintenance $r.maintenance) }
        $freed = 0; $undo = @()
        foreach ($f in $s.Findings) {
            if ($f.Command) {
                if ($WMB.DryRun) { Write-Dim "[simulacao] $($r.action.program) $($r.action.args -join ' ')"; continue }
                $res = Invoke-Proc -FilePath (Find-Program $r.action.program) -Arguments ($r.action.args -join ' ') -TimeoutSec 900
                if ($res.ExitCode -ne 0) { Write-Warn "$($r.label): codigo $($res.ExitCode)" }
                continue
            }
            if ($f.List) {
                foreach ($p in $f.List) { $x = Remove-WmbPath -Path $p -Destination $dest -Rule -Root $f.Root; $freed += $x.Bytes; if ($x.Undo) { $undo += $x.Undo } }
            } else {
                $x = Remove-WmbPath -Path $f.Path -Destination $dest -Rule -Root $f.Root -ContentsOnly:$f.Contents
                $freed += $x.Bytes; if ($x.Undo) { $undo += $x.Undo }
                if (-not $x.Ok) { $fail++ }
            }
        }
        $total += $freed
        $u = $null; if ($undo.Count -gt 0) { $u = @{ type = 'multi'; items = $undo } }
        Add-Receipt 'clean' $r.id ("$($r.label): " + (Format-Size $freed)) $u $freed
        Write-Ok ("{0}: {1}" -f $r.label, (Format-Size $freed))
    }
    if ($Selected | Where-Object { $_.Rule.maintenance -eq 'wu_stop' }) {
        if (-not $WMB.DryRun) { [void](Invoke-Proc -FilePath (Get-SysExe 'net.exe') -Arguments 'start wuauserv' -TimeoutSec 120) }
    }
    Write-Sub ((T 'Liberado: {0}') -f ((Format-Size $total) + $(if ($WMB.DryRun) { T ' (simulacao)' } else { '' })))
    Write-Dim 'Arquivos em uso sao pulados; o que foi para a quarentena pode ser restaurado no Historico.'
}

function Show-JunkScan([string[]]$Categories = @()) {
    Write-Info 'Procurando lixo (cerca de 500 regras)...'
    $res = @(Invoke-JunkScan $Categories)
    if ($res.Count -eq 0) { Write-Ok 'Nada para limpar.'; Wait-Key; return }
    $sum = 0; foreach ($r in $res) { $sum += $r.Bytes }
    $pre = @($res | Where-Object { (Test-RuleDefault $_.Rule) -and -not $_.Blocked })
    $sel = Select-Items -Title ('Limpeza - ' + (Format-Size $sum) + ' encontrados') -Items $res -Preselect $pre `
        -Hint 'Pre-marcados = seguros. Privacidade (historico, cookies) e "seus arquivos" ficam desmarcados.' -Columns @(
        @('Tamanho', 9, { param($x) Format-Size $x.Bytes }),
        @('Categoria', 13, { param($x) $script:CatPt[$x.Rule.category] }),
        @('Item', 52, { param($x) $x.Rule.label }),
        @('Obs', 22, { param($x) if ($x.Blocked) { 'aberto: ' + $x.Blocked } elseif (-not $x.CanRun) { 'precisa admin' } elseif ($x.Rule.destination -eq 'quarantine') { 'vai p/ quarentena' } elseif ($x.Rule.destination -eq 'trash') { 'vai p/ lixeira' } else { '' } })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    $tot = 0; foreach ($s in $sel) { $tot += $s.Bytes }
    Write-Sub 'Detalhes'
    foreach ($s in $sel) {
        Write-Info ("{0} - {1}" -f $s.Rule.label, (Format-Size $s.Bytes))
        if ($s.Rule.description) { Write-Dim ("    " + $s.Rule.description) }
        foreach ($f in ($s.Findings | Select-Object -First 3)) { Write-Dim ("    " + $f.Path) }
    }
    if (-not (Confirm-Wmb ("Limpar {0} item(ns), {1}?" -f $sel.Count, (Format-Size $tot)))) { return }
    Invoke-CleanResults $sel
    Wait-Key
}

# ================================================================ duplicados

function Read-Folder([string]$Prompt, [string]$Default) {
    $a = Read-Host ("  " + (T $Prompt) + " [$Default]")
    if ([string]::IsNullOrWhiteSpace($a)) { $a = $Default }
    $a = $a.Trim().Trim('"')
    if (-not (Test-Path -LiteralPath $a -PathType Container)) { Write-Err "Pasta nao encontrada: $a"; return $null }
    return (Resolve-Path -LiteralPath $a).ProviderPath
}

function Test-SkipDir([string]$Dir, [string]$Root) {
    if ((Get-NormPath $Dir) -eq (Get-NormPath $Root)) { return $false }
    $n = Split-Path -Leaf $Dir
    if ($n.StartsWith('.') -or $n -eq 'node_modules') { return $true }
    foreach ($d in @((Join-Path $env:USERPROFILE 'AppData'), $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) { if ($d -and (Get-NormPath $Dir) -eq (Get-NormPath $d)) { return $true } }
    return [bool](Test-Protected -Path (Join-Path $Dir '.wmb-probe'))
}

function Get-FilesUnder([string]$Root, [long]$MinSize = 1) {
    $out = New-Object System.Collections.Generic.List[object]
    $stack = New-Object System.Collections.Generic.Stack[string]; $stack.Push($Root)
    $n = 0
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        try {
            foreach ($e in ([IO.DirectoryInfo]$d).EnumerateFileSystemInfos()) {
                if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($e.Attributes -band [IO.FileAttributes]::Directory) { if (-not (Test-SkipDir $e.FullName $Root)) { $stack.Push($e.FullName) }; continue }
                if ($e.Length -ge $MinSize) { $out.Add($e) }
                $n++
                if ($n % 5000 -eq 0) { Write-Progress -Activity 'Lendo arquivos' -Status ("$n arquivos") }
            }
        } catch {}
    }
    Write-Progress -Activity 'Lendo arquivos' -Completed
    return $out
}

function Find-Duplicates([string]$Root, [long]$MinSize) {
    $files = Get-FilesUnder $Root $MinSize
    $bySize = $files | Group-Object Length | Where-Object { $_.Count -gt 1 }
    $groups = New-Object System.Collections.Generic.List[object]
    $k = 0; $tot = @($bySize).Count
    foreach ($g in $bySize) {
        $k++
        if ($k % 20 -eq 0) { Write-Progress -Activity 'Comparando arquivos' -Status "$k de $tot tamanhos" -PercentComplete ([int](100 * $k / [Math]::Max(1, $tot))) }
        $len = [long]$g.Name
        $byPart = $g.Group | Group-Object { [WmbClean]::PartialHash($_.FullName, $len) } | Where-Object { $_.Count -gt 1 -and $_.Name }
        foreach ($pg in $byPart) {
            $byFull = if ($len -le 131072) { ,$pg } else { $pg.Group | Group-Object { [WmbClean]::FullHash($_.FullName) } | Where-Object { $_.Count -gt 1 -and $_.Name } }
            foreach ($fg in $byFull) {
                # mantem o mais antigo (o "original"); os outros viram candidatos
                $sorted = @($fg.Group | Sort-Object LastWriteTime, @{ e = { $_.FullName.Length } })
                $groups.Add([pscustomobject]@{ Size = $len; Keep = $sorted[0]; Extra = @($sorted | Select-Object -Skip 1); Waste = $len * ($sorted.Count - 1) })
            }
        }
    }
    Write-Progress -Activity 'Comparando arquivos' -Completed
    return @($groups | Sort-Object @{ e = { -$_.Waste } })
}

function Show-Duplicates {
    $root = Read-Folder 'Pasta para procurar duplicados' $env:USERPROFILE
    if (-not $root) { Wait-Key; return }
    $mb = Read-Host '  Tamanho minimo em MB [1]'
    if (-not ($mb -match '^\d+(\.\d+)?$')) { $mb = 1 }
    $groups = Find-Duplicates $root ([long]([double]$mb * 1MB))
    if ($groups.Count -eq 0) { Write-Ok 'Nenhum arquivo duplicado encontrado.'; Wait-Key; return }
    $sum = 0; foreach ($g in $groups) { $sum += $g.Waste }
    $sel = Select-Items -Title ('Duplicados - ' + (Format-Size $sum) + ' repetidos') -Items $groups -Preselect $groups -Hint 'Em cada grupo o arquivo mais antigo fica; as copias vao para a Lixeira.' -Columns @(
        @('Repetido', 9, { param($g) Format-Size $g.Waste }), @('Copias', 6, { param($g) $g.Extra.Count }),
        @('Fica', 50, { param($g) $g.Keep.FullName }), @('Sai (1a copia)', 50, { param($g) $g.Extra[0].FullName })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    $tot = 0; foreach ($g in $sel) { $tot += $g.Waste }
    if (-not (Confirm-Wmb ("Mover as copias de {0} grupo(s) para a Lixeira ({1})?" -f $sel.Count, (Format-Size $tot)))) { return }
    $freed = 0
    foreach ($g in $sel) {
        foreach ($f in $g.Extra) {
            if (-not (Test-Path -LiteralPath $g.Keep.FullName)) { Write-Warn "O original sumiu; mantendo $($f.FullName)"; break }
            $r = Remove-WmbPath -Path $f.FullName -Destination trash -Root $root
            if ($r.Ok) { $freed += $r.Bytes } else { Write-Warn $r.Detail }
        }
    }
    Add-Receipt 'clean' 'duplicates' ("copias duplicadas em $root" + ': ' + (Format-Size $freed)) $null $freed
    Write-Ok ("Movido para a Lixeira: " + (Format-Size $freed))
    Wait-Key
}

# ================================================================ pastas vazias

function Find-EmptyFolders([string]$Root) {
    $found = New-Object System.Collections.Generic.List[string]
    $litter = @('thumbs.db', 'desktop.ini', '.ds_store')
    $visit = $null
    $visit = {
        param($dir)
        $empty = $true
        $entries = @()
        try { $entries = @(([IO.DirectoryInfo]$dir).EnumerateFileSystemInfos()) } catch { return $false }
        foreach ($e in $entries) {
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { $empty = $false; continue }
            if ($e.Attributes -band [IO.FileAttributes]::Directory) {
                if (Test-SkipDir $e.FullName $Root) { $empty = $false; continue }
                if (-not (& $visit $e.FullName)) { $empty = $false }
            } elseif ($litter -notcontains $e.Name.ToLower()) { $empty = $false }
        }
        if ($empty -and (Get-NormPath $dir) -ne (Get-NormPath $Root)) {
            # so registra a pasta vazia mais alta
            for ($i = $found.Count - 1; $i -ge 0; $i--) { if (Test-PathInside $found[$i] $dir) { $found.RemoveAt($i) } }
            $found.Add($dir)
        }
        return $empty
    }
    [void](& $visit $Root)
    return @($found | Where-Object { -not (Test-Protected -Path $_ -Root $Root) })
}

function Show-EmptyFolders {
    $root = Read-Folder 'Pasta para procurar pastas vazias' $env:USERPROFILE
    if (-not $root) { Wait-Key; return }
    Write-Info 'Procurando...'
    $list = @(Find-EmptyFolders $root)
    if ($list.Count -eq 0) { Write-Ok 'Nenhuma pasta vazia.'; Wait-Key; return }
    $sel = Select-Items -Title 'Pastas vazias' -Items $list -Preselect $list -Hint 'Pastas sem nada (ou so com Thumbs.db/desktop.ini). Vao para a Lixeira.' -Columns @(, @('Pasta', 100, { param($p) $p }))
    if (-not $sel -or $sel.Count -eq 0) { return }
    if (-not (Confirm-Wmb ("Mover {0} pasta(s) vazia(s) para a Lixeira?" -f $sel.Count))) { return }
    $n = 0
    foreach ($p in $sel) { $r = Remove-WmbPath -Path $p -Destination trash -Root $root; if ($r.Ok) { $n++ } else { Write-Warn $r.Detail } }
    Add-Receipt 'clean' 'empty_folders' "$n pastas vazias em $root"
    Write-Ok "$n pasta(s) removida(s)."
    Wait-Key
}

# ================================================================ artefatos de projetos (kondo)

$script:ArtifactKinds = [ordered]@{
    cargo = @('Cargo', @('target', '.xwin-cache')); node = @('Node', @('node_modules', '.angular'))
    react_native = @('Node (React Native)', @('node_modules', 'android\build', 'android\.gradle', 'ios\build', 'ios\DerivedData', 'ios\Pods', '.expo', '.metro'))
    unity = @('Unity', @('Library', 'Temp', 'Obj', 'Logs', 'MemoryCaptures', 'Build', 'Builds')); stack = @('Stack', @('.stack-work')); cabal = @('Cabal', @('dist-newstyle'))
    sbt = @('SBT', @('target', 'project\target')); maven = @('Maven', @('target')); gradle = @('Gradle', @('build', '.gradle'))
    cmake = @('CMake', @('build', 'cmake-build-debug', 'cmake-build-release')); unreal = @('Unreal', @('Binaries', 'Build', 'Saved', 'DerivedDataCache', 'Intermediate'))
    jupyter = @('Jupyter', @('.ipynb_checkpoints')); python = @('Python', @('.mypy_cache', '.nox', '.pytest_cache', '.ruff_cache', '.tox', '.hypothesis', '__pycache__', '__pypackages__'))
    pixi = @('Pixi', @('.pixi')); composer = @('Composer', @('vendor')); pub = @('Pub', @('build', '.dart_tool', 'linux\flutter\ephemeral', 'windows\flutter\ephemeral'))
    elixir = @('Elixir', @('_build', '.elixir-tools', '.elixir_ls', '.lexical')); swift = @('Swift', @('.build', '.swiftpm')); zig = @('Zig', @('zig-cache', '.zig-cache', 'zig-out'))
    godot4 = @('Godot 4.x', @('.godot')); dotnet = @('.NET', @('bin', 'obj')); turborepo = @('Turborepo', @('.turbo')); terraform = @('Terraform', @('.terraform')); cocoapods = @('CocoaPods', @('Pods'))
}

function Get-ProjectKinds([string[]]$Files, [string[]]$Subdirs) {
    $has = { param($n) $Files -contains $n }
    $ends = { param($s) [bool]($Files | Where-Object { $_.EndsWith($s) }) }
    $k = @()
    if (& $has 'Cargo.toml') { $k += 'cargo' }
    if (& $has 'package.json') { $k += $(if ($Subdirs -contains 'ios' -or $Subdirs -contains 'android') { 'react_native' } else { 'node' }) }
    if (& $has 'Assembly-CSharp.csproj') { $k += 'unity' }
    if (& $has 'stack.yaml') { $k += 'stack' }
    if (& $has 'cabal.project') { $k += 'cabal' }
    if (& $has 'build.sbt') { $k += 'sbt' }
    if (& $has 'pom.xml') { $k += 'maven' }
    if ((& $has 'build.gradle') -or (& $has 'build.gradle.kts')) { $k += 'gradle' }
    if (& $has 'CMakeLists.txt') { $k += 'cmake' }
    if (& $ends '.uproject') { $k += 'unreal' }
    if (& $ends '.ipynb') { $k += 'jupyter' }
    if ((@('pyproject.toml', 'setup.py', 'setup.cfg', 'Pipfile', 'tox.ini') | Where-Object { & $has $_ }) -or ($Files | Where-Object { $_ -like 'requirements*.txt' })) { $k += 'python' }
    if (& $has 'pixi.toml') { $k += 'pixi' }
    if (& $has 'composer.json') { $k += 'composer' }
    if (& $has 'pubspec.yaml') { $k += 'pub' }
    if (& $has 'mix.exs') { $k += 'elixir' }
    if (& $has 'Package.swift') { $k += 'swift' }
    if (& $has 'build.zig') { $k += 'zig' }
    if (& $has 'project.godot') { $k += 'godot4' }
    if (((& $ends '.csproj') -or (& $ends '.fsproj')) -and -not (& $has 'project.godot') -and -not (& $has 'Assembly-CSharp.csproj')) { $k += 'dotnet' }
    if (& $has 'turbo.json') { $k += 'turborepo' }
    if (& $has '.terraform.lock.hcl') { $k += 'terraform' }
    if (& $has 'Podfile') { $k += 'cocoapods' }
    return $k
}

function Find-ProjectArtifacts([string]$Root) {
    $out = New-Object System.Collections.Generic.List[object]
    $stack = New-Object System.Collections.Generic.Stack[string]; $stack.Push($Root)
    $n = 0
    while ($stack.Count -gt 0) {
        $d = $stack.Pop(); $n++
        if ($n % 200 -eq 0) { Write-Progress -Activity 'Procurando projetos' -Status $d }
        $entries = @(); try { $entries = @(([IO.DirectoryInfo]$d).EnumerateFileSystemInfos()) } catch { continue }
        $files = @($entries | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::Directory) } | ForEach-Object { $_.Name })
        $subs = @($entries | Where-Object { ($_.Attributes -band [IO.FileAttributes]::Directory) -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object { $_.Name })
        $kinds = @(Get-ProjectKinds $files $subs)
        $taken = @{}
        foreach ($k in $kinds) {
            foreach ($a in $script:ArtifactKinds[$k][1]) {
                $p = Join-Path $d $a
                if ($taken.ContainsKey($p.ToLower()) -or -not (Test-Path -LiteralPath $p -PathType Container)) { continue }
                $taken[$p.ToLower()] = $true
                $ms = Measure-Dir $p
                if ($ms.Bytes -le 0) { continue }
                $last = (Get-Item -LiteralPath $d).LastWriteTime
                $out.Add([pscustomobject]@{ Project = $d; Kind = $script:ArtifactKinds[$k][0]; Path = $p; Bytes = $ms.Bytes; LastUsed = $last })
            }
        }
        foreach ($s in $subs) {
            $full = Join-Path $d $s
            if ($taken.ContainsKey($full.ToLower()) -or (Test-SkipDir $full $Root)) { continue }
            $stack.Push($full)
        }
    }
    Write-Progress -Activity 'Procurando projetos' -Completed
    return @($out | Sort-Object @{ e = { -$_.Bytes } })
}

function Show-ProjectArtifacts {
    $root = Read-Folder 'Pasta com seus projetos de programacao' $env:USERPROFILE
    if (-not $root) { Wait-Key; return }
    $list = @(Find-ProjectArtifacts $root)
    if ($list.Count -eq 0) { Write-Ok 'Nenhum artefato de build encontrado.'; Wait-Key; return }
    $old = @($list | Where-Object { $_.LastUsed -lt (Get-Date).AddDays(-30) })
    $sum = 0; foreach ($x in $list) { $sum += $x.Bytes }
    $sel = Select-Items -Title ('Artefatos de projetos - ' + (Format-Size $sum)) -Items $list -Preselect $old -Hint 'Pastas que o build recria (node_modules, target, bin/obj...). Pre-marcados: projetos sem mudanca ha 30 dias.' -Columns @(
        @('Tamanho', 9, { param($x) Format-Size $x.Bytes }), @('Tipo', 12, { param($x) $x.Kind }), @('Projeto mudou', 13, { param($x) $x.LastUsed.ToString('yyyy-MM-dd') }), @('Pasta', 70, { param($x) $x.Path })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    $tot = 0; foreach ($x in $sel) { $tot += $x.Bytes }
    $perm = Confirm-Wmb 'Apagar de vez em vez de mandar para a Lixeira? (mais rapido; o build recria)'
    if (-not (Confirm-Wmb ("Remover {0} pasta(s), {1}?" -f $sel.Count, (Format-Size $tot)))) { return }
    $freed = 0
    foreach ($x in $sel) { $r = Remove-WmbPath -Path $x.Path -Destination $(if ($perm) { 'unlink' } else { 'trash' }) -Root $x.Project; if ($r.Ok) { $freed += $r.Bytes } else { Write-Warn $r.Detail } }
    Add-Receipt 'clean' 'artifacts' ("artefatos de build em $root" + ': ' + (Format-Size $freed)) $null $freed
    Write-Ok ("Liberado: " + (Format-Size $freed))
    Wait-Key
}

# ================================================================ lixeira

function Show-RecycleBin {
    $size = 0; $count = 0
    try {
        $sh = New-Object -ComObject Shell.Application
        foreach ($i in $sh.NameSpace(10).Items()) { $count++; try { $size += [long]$i.ExtendedProperty('Size') } catch {} }
    } catch {}
    Write-Info ("Lixeira: {0} item(ns), {1}" -f $count, (Format-Size $size))
    if ($count -eq 0) { Wait-Key; return }
    if (-not (Confirm-Wmb 'Esvaziar a Lixeira? (nao da para desfazer)')) { return }
    if ($WMB.DryRun) { Write-Dim '[simulacao] Clear-RecycleBin'; Wait-Key; return }
    try { Clear-RecycleBin -Force -ErrorAction Stop; Add-Receipt 'clean' 'recycle_bin' ('Lixeira esvaziada: ' + (Format-Size $size)) $null $size; Write-Ok 'Lixeira esvaziada.' } catch { Write-Err $_.Exception.Message }
    Wait-Key
}

function Show-Quarantine {
    $q = Join-Path $WMB.State 'quarantine'
    $items = @(Get-ChildItem -LiteralPath $q -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $m = $null; try { $m = Get-Content -LiteralPath (Join-Path $_.FullName 'origin.json') -Raw | ConvertFrom-Json } catch {}
        if ($m) { [pscustomobject]@{ Id = $_.Name; Original = $m.original; At = $m.at; Bytes = (Measure-Dir $_.FullName).Bytes } }
    })
    if ($items.Count -eq 0) { Write-Ok "Quarentena vazia. (Itens ficam $($WMB.QuarantineDays) dias.)"; Wait-Key; return }
    $sel = Select-Items -Title 'Quarentena' -Items $items -Hint "Itens ficam $($WMB.QuarantineDays) dias e depois sao apagados. Marque para restaurar." -Columns @(
        @('Quando', 19, { param($x) ([string]$x.At).Replace('T', ' ') }), @('Tamanho', 9, { param($x) Format-Size $x.Bytes }), @('Original', 80, { param($x) $x.Original }))
    foreach ($x in $sel) { try { $p = Restore-Quarantine $x.Id; Write-Ok "Restaurado: $p" } catch { Write-Err $_.Exception.Message } }
    if ($sel.Count -gt 0) { Wait-Key }
}

function Show-CleanMenu {
    while ($true) {
        $c = Show-Menu 'Limpeza' @(
            @('junk', 'Limpeza completa', 'temporarios, caches, logs, navegadores, jogos, dev'),
            @('system', 'So sistema e logs', 'temporarios, Windows Update, relatorios de erro'),
            @('browser', 'So navegadores', 'cache; historico e cookies ficam desmarcados'),
            @('dupes', 'Arquivos duplicados', ''),
            @('empty', 'Pastas vazias', ''),
            @('artifacts', 'Artefatos de projetos', 'node_modules, target, bin/obj...'),
            @('recycle', 'Esvaziar a Lixeira', ''),
            @('quarantine', 'Quarentena', 'restaurar o que foi limpo')
        )
        switch ($c) {
            '0' { return }
            'junk' { Show-JunkScan }
            'system' { Show-JunkScan @('system', 'logs') }
            'browser' { Show-JunkScan @('browser', 'privacy') }
            'dupes' { Show-Duplicates }
            'empty' { Show-EmptyFolders }
            'artifacts' { Show-ProjectArtifacts }
            'recycle' { Show-RecycleBin }
            'quarantine' { Show-Quarantine }
        }
    }
}
