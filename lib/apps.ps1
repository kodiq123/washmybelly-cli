# WashMyBelly CLI - Apps (desinstalador)
# Port do omniget-core/src/core/washmybelly/apps/windows (GPL-3.0), que por sua vez segue o desenho do
# Bulk Crap Uninstaller (Copyright (c) 2017 Marcin Szeniak, Apache-2.0; ver data/bcu/NOTICE).
# Catalogos: Win11Debloat (MIT), Sophia Script (MIT), WinUtil (MIT).

# ================================================================ nomes

$script:NameNoise = @('x64','x86','amd64','arm64','64-bit','32-bit','64bit','32bit','win64','win32')

function ConvertTo-NormName([string]$s) {
    if (-not $s) { return '' }
    $sb = New-Object System.Text.StringBuilder
    $depth = 0
    foreach ($c in $s.ToLowerInvariant().ToCharArray()) {
        if ($c -eq '(' -or $c -eq '[') { $depth++; continue }
        if ($c -eq ')' -or $c -eq ']') { $depth = [Math]::Max(0, $depth - 1); continue }
        if ($depth -gt 0) { continue }
        if ($c -eq '_') { [void]$sb.Append(' ') } else { [void]$sb.Append($c) }
    }
    $words = @()
    foreach ($w in ($sb.ToString() -split '\s+')) {
        $t = $w.Trim(',', '-')
        if (-not $t) { continue }
        if ($script:NameNoise -contains $t) { continue }
        if ($t -match '^\d[\d.]*$') { continue }
        if ($t -match '^v[\d.]+$') { continue }
        $words += $w
    }
    return (($words -join ' ').Trim('-', ' ', ','))
}

function Get-Compact([string]$s) { return ($s -replace '[^\p{L}\p{N}]', '') }

function Get-Levenshtein([string]$a, [string]$b) {
    $n = $a.Length; $m = $b.Length
    if ($n -eq 0) { return $m }; if ($m -eq 0) { return $n }
    $prev = New-Object int[] ($m + 1); $cur = New-Object int[] ($m + 1)
    for ($j = 0; $j -le $m; $j++) { $prev[$j] = $j }
    for ($i = 1; $i -le $n; $i++) {
        $cur[0] = $i
        for ($j = 1; $j -le $m; $j++) {
            $cost = if ($a[$i - 1] -eq $b[$j - 1]) { 0 } else { 1 }
            $cur[$j] = [Math]::Min([Math]::Min($cur[$j - 1] + 1, $prev[$j] + 1), $prev[$j - 1] + $cost)
        }
        $tmp = $prev; $prev = $cur; $cur = $tmp
    }
    return $prev[$m]
}

# Retorna 'perfect', 'partial' ou 'none'
function Get-NameMatch([string]$Candidate, [string]$Product, [string]$Publisher) {
    $c = ConvertTo-NormName $Candidate; $p = ConvertTo-NormName $Product
    if ($c.Length -lt 2 -or $p.Length -lt 2) { return 'none' }
    if ($c -eq $p -or ((Get-Compact $c) -eq (Get-Compact $p) -and (Get-Compact $c).Length -ge 3)) { return 'perfect' }
    if ($Publisher) {
        $publ = ConvertTo-NormName $Publisher
        if ($publ) {
            $first = ($publ -split ' ')[0]
            foreach ($prefix in @($publ, $first)) {
                if ($prefix -and $p.StartsWith($prefix)) {
                    $rest = $p.Substring($prefix.Length).Trim()
                    if ($rest.Length -ge 3 -and ($rest -eq $c -or (Get-Compact $rest) -eq (Get-Compact $c))) { return 'perfect' }
                }
            }
        }
    }
    if ($c.Length -le 4 -or $p.Length -le 4) { return 'none' }
    $d = Get-Levenshtein $c $p
    if ($d -le 1) { return 'perfect' }
    if ($p.Contains($c) -or $c.Contains($p)) { return 'partial' }
    if ($d -lt [int]([Math]::Floor([Math]::Min($c.Length, $p.Length) / 3))) { return 'partial' }
    return 'none'
}

# ================================================================ linhas de comando

function Split-CommandLine([string]$Line) {
    $t = if ($Line) { $Line.Trim() } else { '' }
    if (-not $t) { return $null }
    if ($t.StartsWith('"')) {
        $end = $t.IndexOf('"', 1)
        if ($end -lt 0) { return $null }
        $prog = $t.Substring(1, $end - 1); $rest = $t.Substring($end + 1)
    } else {
        $lower = $t.ToLowerInvariant()
        $first = -1; $chosen = -1; $idx = 0
        while (($i = $lower.IndexOf('.exe', $idx)) -ge 0) {
            $end = $i + 4
            $atEnd = ($end -eq $t.Length) -or ($t[$end] -eq ' ') -or ($t[$end] -eq "`t")
            if ($atEnd) {
                if ($first -lt 0) { $first = $end }
                if (Test-Path -LiteralPath $t.Substring(0, $end) -PathType Leaf) { $chosen = $end; break }
            }
            $idx = $end
        }
        $end = if ($chosen -ge 0) { $chosen } elseif ($first -ge 0) { $first } else { $sp = $t.IndexOfAny(@(' ', "`t")); if ($sp -ge 0) { $sp } else { $t.Length } }
        $prog = $t.Substring(0, $end); $rest = $t.Substring($end)
    }
    $prog = $prog.Trim()
    if (-not $prog) { return $null }
    return [pscustomobject]@{ Program = $prog; RawArgs = $rest.Trim() }
}

function Get-GuidIn([string]$s) {
    if ($s -match '\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}') { return $Matches[0].ToUpperInvariant() }
    return $null
}
function Test-IsGuid([string]$s) { return ($s -match '^\{[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}$') }
function Test-WingetId([string]$s) { return ($s -and $s.Length -le 128 -and $s -match '^[A-Za-z0-9][A-Za-z0-9._+\-]*$' -and $s -notmatch '\.\.') }
function Test-IsInnoUninstaller([string]$file) { return ($file.ToLower() -match '^unins\d{3}\.exe$') }

function Test-Nullsoft([string]$Path) {
    try {
        $fs = [IO.File]::OpenRead($Path)
        try {
            $len = [int][Math]::Min($fs.Length, 4MB)
            $buf = New-Object byte[] $len
            [void]$fs.Read($buf, 0, $len)
        } finally { $fs.Close() }
        $txt = [Text.Encoding]::ASCII.GetString($buf)
        return ($txt.Contains('Nullsoft') -or $txt.Contains('NullsoftInst'))
    } catch { return $false }
}

function Get-RefusedReason([string]$Program) {
    $name = [IO.Path]::GetFileName($Program).ToLower() -replace '\.exe$', ''
    if (@('cmd','powershell','pwsh','wscript','cscript','mshta','bash','wsl','conhost','explorer') -contains $name) {
        return 'a entrada de desinstalacao roda um shell ou script, que o WashMyBelly nao executa'
    }
    if (-not $Program.ToLower().EndsWith('.exe') -and $name -ne 'msiexec') { return 'a entrada de desinstalacao nao aponta para um .exe' }
    return $null
}

# ================================================================ inventario

$script:RegRoots = @(
    @{ Id = 'hklm';   Hive = 'HKLM'; Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Machine = $true;  X86 = $false },
    @{ Id = 'hklm32'; Hive = 'HKLM'; Path = 'HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Machine = $true;  X86 = $true },
    @{ Id = 'hkcu';   Hive = 'HKCU'; Path = 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'; Machine = $false; X86 = $false },
    @{ Id = 'hkcu32'; Hive = 'HKCU'; Path = 'HKCU\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'; Machine = $false; X86 = $true }
)

function Get-RegEntryValues([Microsoft.Win32.RegistryKey]$k) {
    $h = @{}
    foreach ($n in $k.GetValueNames()) { try { $h[$n] = [string]$k.GetValue($n, $null, 'DoNotExpandEnvironmentNames') } catch {} }
    return $h
}

function Get-EntryValue($e, [string]$Name) {
    $v = $e.Values[$Name]
    if ($null -ne $v -and "$v".Trim() -ne '') { return "$v".Trim() }
    return $null
}

function Get-EntryPrefixed($e, [string]$Name) {
    $v = Get-EntryValue $e $Name
    if ($v) { return $v }
    foreach ($k in $e.Values.Keys) { if ($k.ToLower().StartsWith($Name.ToLower()) -and "$($e.Values[$k])".Trim()) { return "$($e.Values[$k])".Trim() } }
    return $null
}

function Test-EntryFlag($e, [string]$Name) { $v = Get-EntryValue $e $Name; return ($v -and $v -ne '0') }

function Read-RegEntries($root) {
    $out = @()
    $hive = if ($root.Hive -eq 'HKLM') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    $sub = $root.Path.Substring(5)
    $base = $null
    try { $base = $hive.OpenSubKey($sub) } catch {}
    if (-not $base) { return @() }
    try {
        foreach ($name in $base.GetSubKeyNames()) {
            try {
                $k = $base.OpenSubKey($name)
                if (-not $k) { continue }
                $out += [pscustomobject]@{ Root = $root; KeyName = $name; Values = (Get-RegEntryValues $k) }
                $k.Close()
            } catch {}
        }
    } finally { $base.Close() }
    return $out
}

function Read-RegEntry([string]$RootId, [string]$KeyName) {
    $root = $script:RegRoots | Where-Object { $_.Id -eq $RootId } | Select-Object -First 1
    if (-not $root) { return $null }
    $hive = if ($root.Hive -eq 'HKLM') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    try {
        $k = $hive.OpenSubKey($root.Path.Substring(5) + '\' + $KeyName)
        if (-not $k) { return $null }
        $e = [pscustomobject]@{ Root = $root; KeyName = $KeyName; Values = (Get-RegEntryValues $k) }
        $k.Close()
        return $e
    } catch { return $null }
}

function Get-InstallerKind($e, [switch]$Deep) {
    if (Test-EntryFlag $e 'WindowsInstaller') { return 'msi' }
    foreach ($k in $e.Values.Keys) { if ($k.ToLower().StartsWith('inno setup:')) { return 'inno' } }
    $us = Get-EntryPrefixed $e 'UninstallString'
    if (-not $us) { $us = '' }
    $lower = $us.ToLower()
    if ($lower.Contains('msiexec')) { return 'msi' }
    if ($lower.Contains('\package cache\{') -or (Get-EntryValue $e 'BundleProviderKey') -or (Get-EntryValue $e 'BundleCachePath')) { return 'wix' }
    $cmd = Split-CommandLine $us
    if (-not $cmd) { return 'other' }
    $file = [IO.Path]::GetFileName($cmd.Program).ToLower()
    if ((Test-IsInnoUninstaller $file) -and $cmd.Program.Length -gt 4) {
        if (Test-Path -LiteralPath ($cmd.Program.Substring(0, $cmd.Program.Length - 4) + '.dat')) { return 'inno' }
    }
    if ($file -eq 'update.exe' -and $lower.Contains('--uninstall')) { return 'squirrel' }
    if ($Deep -and $file.EndsWith('.exe') -and (Test-Path -LiteralPath $cmd.Program -PathType Leaf) -and (Test-Nullsoft $cmd.Program)) { return 'nsis' }
    return 'other'
}

function Get-EntryProductCode($e) {
    $g = Get-GuidIn (Get-EntryValue $e 'BundleProviderKey')
    if ($g) { return $g }
    if (Test-IsGuid $e.KeyName) { return $e.KeyName.ToUpperInvariant() }
    return (Get-GuidIn (Get-EntryPrefixed $e 'UninstallString'))
}

function Test-EntryIsUpdate($e) {
    if (Get-EntryValue $e 'ParentKeyName') { return $true }
    $rt = Get-EntryValue $e 'ReleaseType'
    if ($rt -and ($rt.ToLower().Contains('update') -or $rt.ToLower().Contains('hotfix'))) { return $true }
    if ($e.KeyName -match '^KB\d{5,}' ) { return $true }
    return $false
}

# ---------- catalogos de apps da Store

$script:AppCatalog = $null
function Get-AppCatalog {
    if ($script:AppCatalog) { return $script:AppCatalog }
    $wd = Read-JsonFile 'win11debloat\apps.json'
    $so = Read-JsonFile 'sophia\excluded_appx.json'
    $wu = Read-JsonFile 'winutil\appx.json'
    $store = @{}
    foreach ($p in $wu.store_ids.PSObject.Properties) { $store[$p.Name.ToLower()] = $p.Value }
    $script:AppCatalog = [pscustomobject]@{ Apps = @($wd.apps); Never = @($so.never); StoreIds = $store }
    return $script:AppCatalog
}

$script:OursNever = @('Microsoft.SecHealthUI','Microsoft.AAD.BrokerPlugin','Microsoft.AccountsControl','Microsoft.LockApp','Microsoft.Win32WebViewHost',
    'Microsoft.Windows.ShellExperienceHost','Microsoft.Windows.StartMenuExperienceHost','Microsoft.Windows.Search','Microsoft.Windows.CloudExperienceHost',
    'Microsoft.Windows.ContentDeliveryManager','Microsoft.Windows.OOBENetworkCaptivePortal','Microsoft.Windows.OOBENetworkConnectionFlow',
    'Microsoft.Windows.PeopleExperienceHost','Microsoft.Windows.PinningConfirmationDialog','Microsoft.Windows.XGpuEjectDialog','Microsoft.Windows.Apprep.ChxApp',
    'Microsoft.Windows.AssignedAccessLockApp','Microsoft.Windows.CapturePicker','Microsoft.Windows.ParentalControls','Microsoft.Windows.PrintQueueActionCenter',
    'Microsoft.Windows.CallingShellApp','Microsoft.Windows.NarratorQuickStart','Microsoft.ECApp','Microsoft.CredDialogHost','Microsoft.BioEnrollment',
    'Microsoft.MicrosoftEdge','Microsoft.MicrosoftEdge.Stable','Microsoft.MicrosoftEdgeDevToolsClient','Microsoft.XboxGameCallableUI',
    'Microsoft.Services.Store.Engagement','MicrosoftWindows.Client.CBS','MicrosoftWindows.Client.Core','MicrosoftWindows.Client.FileExp',
    'MicrosoftWindows.UndockedDevKit','NcsiUwpApp','windows.immersivecontrolpanel','Windows.PrintDialog')
$script:OursNeverPrefix = @('Microsoft.WindowsAppRuntime','Microsoft.VCLibs','Microsoft.UI.Xaml','Microsoft.NET.','MicrosoftWindows.Client.CBS')

function Find-WdApp([string]$Name) {
    $c = Get-AppCatalog
    $appx = @($c.Apps | Where-Object { $_.removal -eq 'appx' })
    foreach ($a in $appx) { foreach ($id in $a.ids) { if ($id -ieq $Name) { return $a } } }
    $lower = $Name.ToLower()
    foreach ($a in $appx) { foreach ($id in $a.ids) { if (-not $id.Contains('.') -and $id.Length -ge 5 -and $lower.Contains($id.ToLower())) { return $a } } }
    return $null
}

function Get-AppxClass([string]$Name, [string]$Signature, [bool]$NonRemovable) {
    $c = Get-AppCatalog
    $wd = Find-WdApp $Name
    $r = [ordered]@{ classification = 'optional'; source = 'default'; friendly = $null; description = $null; store_id = $c.StoreIds[$Name.ToLower()]; suggested = $false; reason = $null }
    if ($wd) { $r.friendly = $wd.name; if ($wd.description) { $r.description = $wd.description } }
    $never = { param($src, $why) $r.classification = 'never'; $r.source = $src; $r.reason = $why; [pscustomobject]$r }
    if ($c.Never | Where-Object { $_ -ieq $Name }) { return (& $never 'sophia' 'o Windows ou um driver precisa dele (codecs, Store, winget, paineis)') }
    if (($script:OursNever | Where-Object { $_ -ieq $Name }) -or ($script:OursNeverPrefix | Where-Object { $Name.ToLower().StartsWith($_.ToLower()) })) {
        return (& $never 'omniget' 'faz parte do Windows')
    }
    if ($NonRemovable) { return (& $never 'signature' 'o Windows marca como nao removivel') }
    if ($Signature -ieq 'System' -and -not $wd) { return (& $never 'signature' 'faz parte do Windows') }
    if ($wd) {
        $r.classification = switch ($wd.recommendation) { 'safe' { 'safe' } 'dangerous' { 'dangerous' } default { 'optional' } }
        $r.source = 'win11debloat'
        $r.suggested = ([bool]$wd.default -and $wd.recommendation -ne 'dangerous')
    }
    return [pscustomobject]$r
}

function Get-RegistryNever([string]$Name, [string]$Publisher, [string]$WingetId) {
    if ($WingetId -and (@('Microsoft.Edge','Microsoft.EdgeWebView2Runtime','Microsoft.AppInstaller','Microsoft.EdgeWebView2') | Where-Object { $_ -ieq $WingetId })) {
        return 'faz parte do Windows: outros apps precisam dele'
    }
    $ms = $Publisher -and $Publisher.ToLower().StartsWith('microsoft')
    $n = if ($Name) { $Name.ToLower() } else { '' }
    if ($ms -and ($n -eq 'microsoft edge' -or $n.StartsWith('microsoft edge webview2') -or $n -eq 'microsoft edge update')) { return 'faz parte do Windows: outros apps precisam dele' }
    if ($WingetId) {
        foreach ($a in (Get-AppCatalog).Apps) {
            if ($a.removal -eq 'winget' -and $a.recommendation -eq 'dangerous' -and ($a.ids | Where-Object { $_ -ieq $WingetId })) { return 'remover quebra partes do Windows' }
        }
    }
    return $null
}

# ---------- objetos App

function New-App {
    param([string]$Id, [string]$Name, [string]$Source)
    return [pscustomobject]@{
        Id = $Id; Name = $Name; Version = $null; Publisher = $null; Source = $Source; Path = $null; Bytes = $null
        Installed = $null; Removable = $true; Reason = $null; NeedsAdmin = $false; Extra = @{ sources = @($Source) }
    }
}

function X($a, [string]$k) { $v = $a.Extra[$k]; if ($null -ne $v -and "$v" -ne '') { return $v }; return $null }

function Expand-EnvText([string]$s) { if (-not $s) { return $s }; return [Environment]::ExpandEnvironmentVariables($s) }

function Clear-Location([string]$s) {
    if (-not $s) { return $null }
    $s = (Expand-EnvText $s.Trim().Trim('"')).Trim().TrimEnd('\', '/')
    if ($s.Length -gt 3) { return $s }
    return $null
}

function ConvertFrom-RegEntry($e) {
    $name = Get-EntryValue $e 'DisplayName'
    if (-not $name) { return $null }
    $us = Get-EntryPrefixed $e 'UninstallString'
    $quiet = Get-EntryValue $e 'QuietUninstallString'
    $kind = Get-InstallerKind $e
    $steam = $null
    if ($e.KeyName -match '^Steam App (\d+)$') { $steam = $Matches[1] }
    $pc = if ($kind -eq 'msi' -or $kind -eq 'wix') { Get-EntryProductCode $e } else { $null }
    $id = if ($kind -eq 'msi' -and (Test-IsGuid $e.KeyName)) { 'msi:' + $e.KeyName.ToUpperInvariant() } else { 'reg:' + $e.Root.Id + ':' + $e.KeyName }
    $a = New-App -Id $id -Name $name -Source ($(if ($kind -eq 'msi') { 'msi' } else { 'registry' }))
    $a.Version = Get-EntryValue $e 'DisplayVersion'
    $a.Publisher = Get-EntryValue $e 'Publisher'
    $loc = Get-EntryValue $e 'InstallLocation'
    if (-not $loc) { $loc = Get-EntryValue $e 'Inno Setup: App Path' }
    $a.Path = Clear-Location $loc
    $sz = Get-EntryValue $e 'EstimatedSize'
    if ($sz -and $sz -match '^\d+$' -and [long]$sz -gt 0) { $a.Bytes = [long]$sz * 1024 }
    $idate = Get-EntryValue $e 'InstallDate'
    if ($idate -match '^(\d{4})(\d{2})(\d{2})$') { try { $a.Installed = Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3] } catch {} }
    $a.Removable = [bool]($us -or $quiet)
    if (-not $a.Removable) { $a.Reason = 'nenhum desinstalador registrado' }
    if (Test-EntryFlag $e 'NoRemove') { $a.Removable = $false; $a.Reason = 'o fabricante marcou como nao removivel' }
    $nv = Get-RegistryNever $name $a.Publisher $null
    if ($nv) { $a.Removable = $false; $a.Reason = $nv }
    $a.NeedsAdmin = ($e.Root.Machine -and -not $steam)
    $a.Extra = @{
        uninstall_string = $us; quiet_uninstall_string = $quiet; installer_kind = $kind; product_code = $pc; winget_id = $null
        system_component = (Test-EntryFlag $e 'SystemComponent'); is_update = (Test-EntryIsUpdate $e)
        reg_root = $e.Root.Id; reg_key = $e.KeyName; arch = $(if ($e.Root.X86) { 'x86' } else { 'x64' }); steam_appid = $steam; sources = @('registry')
    }
    return $a
}

function Get-MsiProducts {
    $out = @()
    try {
        $inst = New-Object -ComObject WindowsInstaller.Installer
        $prods = $inst.GetType().InvokeMember('ProductsEx', 'GetProperty', $null, $inst, @('', '', 7))
        foreach ($p in $prods) {
            try {
                $code = $p.GetType().InvokeMember('ProductCode', 'GetProperty', $null, $p, $null)
                $ctx = $p.GetType().InvokeMember('Context', 'GetProperty', $null, $p, $null)
                $get = { param($n) try { $p.GetType().InvokeMember('InstallProperty', 'GetProperty', $null, $p, @($n)) } catch { $null } }
                $name = & $get 'InstalledProductName'
                if (-not $name) { continue }
                $out += [pscustomobject]@{ Code = $code.ToUpperInvariant(); Name = $name; Version = (& $get 'VersionString'); Publisher = (& $get 'Publisher'); Location = (& $get 'InstallLocation'); Machine = ($ctx -eq 4) }
            } catch {}
        }
    } catch {}
    return $out
}

function ConvertFrom-MsiProduct($p) {
    $a = New-App -Id ('msi:' + $p.Code) -Name $p.Name -Source 'msi'
    $a.Version = $p.Version; $a.Publisher = $p.Publisher
    if ($p.Location -and $p.Location.Trim().Length -gt 3) { $a.Path = $p.Location.TrimEnd('\') }
    $a.NeedsAdmin = $p.Machine
    $a.Extra = @{ installer_kind = 'msi'; product_code = $p.Code; winget_id = $null; system_component = $false; is_update = $false
        reg_root = $(if ($p.Machine) { 'hklm' } else { 'hkcu' }); reg_key = $p.Code; sources = @('msi') }
    return $a
}

function Get-AppRelated($a, $b) {
    foreach ($k in @('product_code', 'steam_appid')) {
        $p = X $a $k; $q = X $b $k
        if ($p -and $q -and "$p" -ieq "$q") { return 100 }
    }
    if ($a.Path -and $b.Path -and (Get-NormPath $a.Path) -eq (Get-NormPath $b.Path)) { return 100 }
    $pu = X $a 'uninstall_string'; $qu = X $b 'uninstall_string'
    if ($pu -and $qu -and $pu -ieq $qu) { return 100 }
    $s = 0
    $na = ConvertTo-NormName $a.Name; $nb = ConvertTo-NormName $b.Name
    if ($na -and $nb) { if ($na -eq $nb) { $s += 8 } else { $s -= 5 } }
    if ($a.Publisher -and $b.Publisher) { if ((ConvertTo-NormName $a.Publisher) -eq (ConvertTo-NormName $b.Publisher)) { $s += 5 } else { $s -= 5 } }
    if ($a.Version -and $b.Version) { if ($a.Version -eq $b.Version) { $s += 5 } else { $s -= 2 } }
    $ra = X $a 'arch'; $rb = X $b 'arch'
    if ($ra -and $rb) { if ($ra -eq $rb) { $s += 3 } else { $s -= 5 } }
    if ($a.Path -and $b.Path) { if ((Test-PathInside $a.Path $b.Path) -or (Test-PathInside $b.Path $a.Path)) { $s += 5 } else { $s -= 3 } }
    return $s
}

function Merge-App([System.Collections.Generic.List[object]]$List, $New) {
    $best = -1; $bestScore = 12
    for ($i = 0; $i -lt $List.Count; $i++) {
        $s = Get-AppRelated $List[$i] $New
        if ($s -gt $bestScore) { $bestScore = $s; $best = $i }
    }
    if ($best -lt 0) { $List.Add($New); return }
    $d = $List[$best]
    if (-not $d.Version) { $d.Version = $New.Version }
    if (-not $d.Publisher) { $d.Publisher = $New.Publisher }
    if (-not $d.Path) { $d.Path = $New.Path }
    if (-not $d.Bytes) { $d.Bytes = $New.Bytes }
    if (-not $d.Installed) { $d.Installed = $New.Installed }
    foreach ($k in @($New.Extra.Keys)) {
        if ($k -eq 'sources') { continue }
        $cur = $d.Extra[$k]
        if (($null -eq $cur -or "$cur" -eq '' -or $cur -eq $false) -and $null -ne $New.Extra[$k]) { $d.Extra[$k] = $New.Extra[$k] }
    }
    $d.Extra['sources'] = @(@($d.Extra['sources']) + @($New.Extra['sources']) | Select-Object -Unique)
}

# ---------- winget

function Get-CellText([string]$Line, [int]$From, [int]$To) {
    if ($From -ge $Line.Length) { return '' }
    if ($To -lt 0 -or $To -gt $Line.Length) { $To = $Line.Length }
    return $Line.Substring($From, $To - $From).Trim()
}

function ConvertFrom-WingetList([string]$Text) {
    $lines = @($Text -split "`n" | ForEach-Object { $l = $_.TrimEnd("`r"); $parts = $l -split "`r"; $parts[-1] })
    $sep = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { $t = $lines[$i].Trim(); if ($t.Length -ge 10 -and $t -match '^-+$') { $sep = $i; break } }
    if ($sep -le 0) { return @() }
    $header = $lines[$sep - 1]
    $starts = @(); $prevSpace = $true
    for ($c = 0; $c -lt $header.Length; $c++) {
        $space = ($header[$c] -eq ' ')
        if (-not $space -and $prevSpace) { $starts += ,@($c, '') }
        if (-not $space) { $starts[-1][1] += $header[$c] }
        $prevSpace = $space
    }
    if ($starts.Count -lt 3) { return @() }
    $idC = $starts[1][0]; $verC = $starts[2][0]; $avC = -1; $srcC = -1
    if ($starts.Count -eq 4) {
        $w = $starts[3][1].ToLower()
        if (@('source','origem','quelle','origen','origine') -contains $w) { $srcC = $starts[3][0] }
        elseif (@('available','disponível','disponivel','verfügbar','disponible','disponibile') -contains $w) { $avC = $starts[3][0] }
        else {
            $vals = @($lines[($sep + 1)..($lines.Count - 1)] | ForEach-Object { Get-CellText $_ $starts[3][0] -1 } | Where-Object { $_ })
            if ($vals.Count -gt 0 -and -not ($vals | Where-Object { $_ -ne 'winget' -and $_ -ne 'msstore' })) { $srcC = $starts[3][0] } else { $avC = $starts[3][0] }
        }
    } elseif ($starts.Count -ge 5) { $avC = $starts[3][0]; $srcC = $starts[4][0] }
    $verEnd = if ($avC -ge 0) { $avC } elseif ($srcC -ge 0) { $srcC } else { -1 }
    $out = @()
    for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if (-not $l.Trim() -or $l.Length -le $verC) { continue }
        $name = Get-CellText $l 0 $idC
        $id = Get-CellText $l $idC $verC
        $ver = Get-CellText $l $verC $verEnd
        if (-not $id -or -not $name -or ($id.Contains(' ') -and -not $id.StartsWith('ARP\'))) { continue }
        $av = if ($avC -ge 0) { Get-CellText $l $avC $srcC } else { '' }
        $src = if ($srcC -ge 0) { Get-CellText $l $srcC -1 } else { '' }
        $out += [pscustomobject]@{ Name = $name; Id = $id; Version = $ver; Available = $av; Source = $src; Truncated = ($name.EndsWith([string][char]0x2026) -or $id.EndsWith([string][char]0x2026)) }
    }
    return $out
}

function Get-WingetRows {
    $w = Find-Program 'winget'
    if (-not $w) { return @() }
    $r = Invoke-Proc -FilePath $w -Arguments 'list --accept-source-agreements --disable-interactivity' -TimeoutSec 120
    if ($r.TimedOut -or -not $r.StdOut) { return @() }
    return (ConvertFrom-WingetList $r.StdOut)
}

function Add-WingetInfo([System.Collections.Generic.List[object]]$List, [object[]]$Rows) {
    foreach ($row in $Rows) {
        if ($row.Id.StartsWith('ARP\')) {
            $parts = $row.Id.Substring(4) -split '\\', 3
            if ($parts.Count -lt 3) { continue }
            $rootId = switch ("$($parts[0].ToLower())/$($parts[1].ToLower())") { 'machine/x86' { 'hklm32' } 'user/x86' { 'hkcu32' } default { if ($parts[0] -ieq 'machine') { 'hklm' } else { 'hkcu' } } }
            foreach ($a in $List) { if ((X $a 'reg_root') -eq $rootId -and (X $a 'reg_key') -ieq $parts[2]) { $a.Extra['winget_arp'] = $row.Id } }
            continue
        }
        if (-not $row.Source -or -not (Test-WingetId $row.Id)) { continue }
        $rn = ConvertTo-NormName ($row.Name.TrimEnd([char]0x2026))
        if (-not $rn) { continue }
        $cands = @()
        for ($i = 0; $i -lt $List.Count; $i++) {
            $a = $List[$i]
            if (($a.Source -eq 'registry' -or $a.Source -eq 'msi') -and -not (X $a 'winget_id')) {
                $an = ConvertTo-NormName $a.Name
                if ($an -eq $rn -or ($row.Truncated -and $an.StartsWith($rn))) { $cands += $i }
            }
        }
        $pick = -1
        if ($cands.Count -eq 1) { $pick = $cands[0] }
        elseif ($cands.Count -gt 1) { $pick = $cands[0]; foreach ($i in $cands) { if ($List[$i].Version -eq $row.Version) { $pick = $i; break } } }
        if ($pick -ge 0) {
            $a = $List[$pick]
            $a.Extra['winget_id'] = $row.Id; $a.Extra['winget_source'] = $row.Source
            if ($row.Available) { $a.Extra['winget_available'] = $row.Available }
            $nv = Get-RegistryNever $a.Name $a.Publisher $row.Id
            if ($nv) { $a.Removable = $false; $a.Reason = $nv }
        } elseif ($row.Source -eq 'winget') {
            $a = New-App -Id ('winget:' + $row.Id) -Name $row.Name -Source 'winget'
            if ($row.Version -and $row.Version -ne 'Unknown') { $a.Version = $row.Version }
            $nv = Get-RegistryNever $row.Name $null $row.Id
            if ($nv) { $a.Removable = $false; $a.Reason = $nv }
            $a.Extra = @{ installer_kind = 'other'; winget_id = $row.Id; winget_source = $row.Source; winget_available = $row.Available; system_component = $false; sources = @('winget') }
            $List.Add($a)
        }
    }
}

# ---------- Store (Appx)

function Get-AppxApps {
    $out = @()
    $pk = @()
    try { $pk = @(Get-AppxPackage -ErrorAction Stop) } catch { return @() }
    foreach ($p in $pk) {
        if ($p.IsFramework -or $p.IsResourcePackage) { continue }
        $sig = "$($p.SignatureKind)"
        $cls = Get-AppxClass $p.Name $sig ([bool]$p.NonRemovable)
        if ($sig -eq 'System' -and $cls.source -ne 'win11debloat' -and $cls.source -ne 'sophia' -and $cls.source -ne 'omniget') { continue }
        $a = New-App -Id ('appx:' + $p.Name) -Name ($(if ($cls.friendly) { $cls.friendly } else { $p.Name })) -Source 'appx'
        $a.Version = "$($p.Version)"
        $a.Publisher = if ($p.Publisher -match 'CN=([^,]+)') { $Matches[1] } else { $p.Publisher }
        $a.Path = $p.InstallLocation
        $a.Removable = ($cls.classification -ne 'never')
        $a.Reason = $cls.reason
        $a.Extra = @{ installer_kind = 'other'; winget_id = $null; system_component = $false; sources = @('appx')
            appx = @{ name = $p.Name; family = $p.PackageFamilyName; full_name = $p.PackageFullName; classification = $cls.classification; classified_by = $cls.source
                store_id = $cls.store_id; suggested = $cls.suggested; description = $cls.description; signature = $sig } }
        $out += $a
    }
    return $out
}

# ---------- Steam e Scoop

function Get-SteamLibraries {
    $root = Get-RegValue 'HKCU\Software\Valve\Steam' 'SteamPath'
    if (-not $root) { return @() }
    $root = $root.Replace('/', '\')
    $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
    $libs = @()
    if (Test-Path -LiteralPath $vdf) {
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"')) {
            $p = $m.Groups[1].Value.Replace('\\', '\')
            if (-not ($libs | Where-Object { (Get-NormPath $_) -eq (Get-NormPath $p) })) { $libs += $p }
        }
    }
    if ($libs.Count -eq 0) { $libs = @($root) }
    return $libs
}

function Get-VdfValue([string]$Text, [string]$Key) {
    $m = [regex]::Match($Text, '"' + [regex]::Escape($Key) + '"\s+"([^"]*)"', 'IgnoreCase')
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Get-SteamApps {
    $out = @()
    foreach ($lib in (Get-SteamLibraries)) {
        $dir = Join-Path $lib 'steamapps'
        foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
            $t = [IO.File]::ReadAllText($f.FullName)
            $appid = Get-VdfValue $t 'appid'
            if (-not $appid -or $appid -notmatch '^\d+$' -or $appid -eq '228980') { continue }
            $name = Get-VdfValue $t 'name'; if (-not $name) { $name = $appid }
            $a = New-App -Id ('steam:' + $appid) -Name $name -Source 'steam'
            $inst = Get-VdfValue $t 'installdir'
            if ($inst) { $a.Path = Join-Path $lib ('steamapps\common\' + $inst) }
            $sz = Get-VdfValue $t 'SizeOnDisk'; if ($sz -match '^\d+$') { $a.Bytes = [long]$sz }
            $a.Extra = @{ installer_kind = 'other'; steam_appid = $appid; winget_id = $null; system_component = $false; sources = @('steam') }
            $out += $a
        }
    }
    return $out
}

function Get-ScoopRoots {
    $v = @()
    $u = if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
    $v += ,@($u, $false)
    $g = if ($env:SCOOP_GLOBAL) { $env:SCOOP_GLOBAL } else { Join-Path $env:ProgramData 'scoop' }
    $v += ,@($g, $true)
    return $v
}

function Get-ScoopApps {
    $out = @()
    foreach ($r in (Get-ScoopRoots)) {
        $apps = Join-Path $r[0] 'apps'
        foreach ($d in (Get-ChildItem -LiteralPath $apps -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -ieq 'scoop' -or $d.Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._\-]*$') { continue }
            $a = New-App -Id ('scoop:' + $d.Name) -Name $d.Name -Source 'scoop'
            $a.Path = $d.FullName; $a.NeedsAdmin = $r[1]
            try { $a.Version = (Get-Content -LiteralPath (Join-Path $d.FullName 'current\manifest.json') -Raw | ConvertFrom-Json).version } catch {}
            $a.Extra = @{ installer_kind = 'other'; scoop_name = $d.Name; scoop_global = $r[1]; winget_id = $null; system_component = $false; sources = @('scoop') }
            $out += $a
        }
    }
    return $out
}

# ---------- pastas orfas

$script:DirBlacklist = @('microsoft','microsoft games','temp','tmp','programs','common','common files','clients','downloads','desktop','documents',
    'internet explorer','windows','windows nt','windows photo viewer','windows mail','windows defender','windows defender advanced threat protection',
    'windows media player','windows security','windows sidebar','windowspowershell','uninstall information','reference assemblies',
    'installshield installation information','installer','winsxs','windowsapps','directx','directxredist','packages','package cache',
    'modifiablewindowsapps','msbuild','microsoft.net','dotnet','crashdumps','d3dscache','connecteddevicesplatform','comms','history','virtualstore',
    'publishers','application data','start menu','startup','ssh','nvidia corporation','intel','amd','realtek','ssl','usoshared','usoprivate',
    'regid.1991-06.com.microsoft','package','cache','logs','log','google','mozilla','apple','adobe')
$script:KeyBlacklist = @('microsoft','classes','clients','policies','registeredapplications','wow6432node','odbc','windows','intel','amd',
    'nvidia corporation','realtek','google','mozilla','apple inc.','apple computer, inc.','adobe','partner','defaultusereenvironment','appdatalow',
    'system','setup','wow64','khronos','valve')
$script:Questionable = @('install','settings','config','configuration','users','data','bin','app','update','updater')

function Test-Blacklisted([string]$Name, [string[]]$List) {
    $n = $Name.Trim().ToLower()
    return (-not $n -or $n.StartsWith('.') -or $n.StartsWith('{') -or ($List -contains $n))
}

function Get-OrphanDirs([object[]]$Apps) {
    $out = @()
    $bases = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } | Select-Object -Unique
    foreach ($b in $bases) {
        foreach ($d in (Get-ChildItem -LiteralPath $b -Directory -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $ln = $d.Name.ToLower()
            if ($script:DirBlacklist -contains $ln -or $ln.StartsWith('windows') -or $ln.StartsWith('microsoft')) { continue }
            $ds = $d.FullName
            $claimed = $false
            foreach ($a in $Apps) {
                if ($a.Path -and ((Test-PathInside $a.Path $ds) -or (Test-PathInside $ds $a.Path))) { $claimed = $true; break }
                $u = X $a 'uninstall_string'
                if ($u -and (Get-NormPath ($u.TrimStart('"'))).StartsWith((Get-NormPath $ds) + '\')) { $claimed = $true; break }
                if ((Get-NameMatch $d.Name $a.Name $a.Publisher) -ne 'none') { $claimed = $true; break }
                if ($a.Publisher -and (Get-NameMatch $d.Name $a.Publisher $null) -eq 'perfect') { $claimed = $true; break }
            }
            if ($claimed) { continue }
            $exes = @(Get-ChildItem -LiteralPath $ds -Filter '*.exe' -File -Recurse -Depth 1 -ErrorAction SilentlyContinue | Select-Object -First 41).Count
            if ($exes -eq 0 -or $exes -gt 40) { continue }
            $a = New-App -Id ('dir:' + $ds) -Name $d.Name -Source 'orphan_dir'
            $a.Path = $ds; $a.NeedsAdmin = $true
            $a.Extra = @{ installer_kind = 'other'; confidence = 'low'; orphan = $true; winget_id = $null; system_component = $false; sources = @('orphan_dir') }
            $out += $a
        }
    }
    return $out
}

# ---------- lista completa

$script:AppsCache = $null
$script:AppsCacheAt = [datetime]::MinValue

function Get-WmbApps([switch]$Quick, [switch]$Refresh) {
    if (-not $Refresh -and $script:AppsCache -and ((Get-Date) - $script:AppsCacheAt).TotalSeconds -lt 90) { return $script:AppsCache }
    $list = New-Object System.Collections.Generic.List[object]
    Write-Progress -Activity 'Apps' -Status 'lendo programas instalados (registro)' -PercentComplete 5
    foreach ($root in $script:RegRoots) { foreach ($e in (Read-RegEntries $root)) { $a = ConvertFrom-RegEntry $e; if ($a) { Merge-App $list $a } } }
    Write-Progress -Activity 'Apps' -Status 'lendo produtos do Windows Installer' -PercentComplete 20
    foreach ($p in (Get-MsiProducts)) { Merge-App $list (ConvertFrom-MsiProduct $p) }
    if (-not $Quick) {
        Write-Progress -Activity 'Apps' -Status 'consultando o winget (pode demorar)' -PercentComplete 35
        Add-WingetInfo $list (Get-WingetRows)
    }
    Write-Progress -Activity 'Apps' -Status 'lendo Steam e Scoop' -PercentComplete 60
    foreach ($a in (Get-SteamApps)) { Merge-App $list $a }
    foreach ($a in (Get-ScoopApps)) { Merge-App $list $a }
    if (-not $Quick) {
        Write-Progress -Activity 'Apps' -Status 'lendo apps da Microsoft Store' -PercentComplete 70
        foreach ($a in (Get-AppxApps)) { $list.Add($a) }
        Write-Progress -Activity 'Apps' -Status 'procurando pastas de programas sem dono' -PercentComplete 85
        foreach ($a in (Get-OrphanDirs $list.ToArray())) { $list.Add($a) }
    }
    Write-Progress -Activity 'Apps' -Completed
    $final = @($list | Where-Object { -not $_.Extra['system_component'] -and -not $_.Extra['is_update'] } | Sort-Object @{ e = { $_.Name.ToLower() } }, Id)
    Save-SeenApps $final
    $script:AppsCache = $final; $script:AppsCacheAt = Get-Date
    return $final
}

function Get-SeenFile { return (Join-Path $WMB.State 'apps-seen.json') }

function Save-SeenApps([object[]]$Apps) {
    $f = Get-SeenFile
    $m = @{}
    if (Test-Path -LiteralPath $f) { try { (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $m[$_.Name] = $_.Value } } catch {} }
    if ($m.Count -gt 4000) { $m = @{} }
    foreach ($a in $Apps) {
        if ($a.Source -eq 'appx' -or $a.Source -eq 'orphan_dir') { continue }
        $m[$a.Id] = [pscustomobject]@{ name = $a.Name; publisher = $a.Publisher; path = $a.Path; reg_root = (X $a 'reg_root'); reg_key = (X $a 'reg_key'); uninstall_string = (X $a 'uninstall_string'); seen = (Get-Date -Format 's') }
    }
    try { [IO.File]::WriteAllText($f, ($m | ConvertTo-Json -Depth 4 -Compress), (New-Object Text.UTF8Encoding($false))) } catch {}
}

function Get-SeenApps {
    $f = Get-SeenFile
    if (-not (Test-Path -LiteralPath $f)) { return @() }
    try {
        $o = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        return @($o.PSObject.Properties | ForEach-Object { $v = $_.Value; $a = New-App -Id $_.Name -Name $v.name -Source 'removed'; $a.Publisher = $v.publisher; $a.Path = $v.path
            $a.Extra = @{ reg_root = $v.reg_root; reg_key = $v.reg_key; uninstall_string = $v.uninstall_string; seen = $v.seen; sources = @('removed') }; $a.Removable = $false; $a.Reason = 'nao esta mais instalado'; $a })
    } catch { return @() }
}

# ================================================================ desinstalar

function Get-RunningIn([string]$Dir) {
    if (-not $Dir -or $Dir.Trim().Length -lt 4) { return @() }
    $names = @()
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        $path = $null
        try { $path = $p.Path } catch {}
        if ($path -and (Test-PathInside $path $Dir)) { $names += $p.ProcessName }
    }
    return @($names | Sort-Object -Unique)
}

# Monta o comando de desinstalacao (equivalente a run::for_entry / Planned)
function Get-UninstallPlan($App) {
    $sysroot = $env:SystemRoot
    $msiexec = Join-Path $sysroot 'System32\msiexec.exe'
    $mk = { param($method, $kind, $prog, $arguments, $silent) [pscustomobject]@{ Method = $method; Kind = $kind; Program = $prog; Args = $arguments; Silent = $silent; NsisCopy = $false } }
    switch ($App.Source) {
        'winget' { return (& $mk 'winget' 'other' 'winget' ('uninstall --id "{0}" --exact --silent --accept-source-agreements --disable-interactivity' -f (X $App 'winget_id')) $true) }
        'steam' {
            $exe = Get-RegValue 'HKCU\Software\Valve\Steam' 'SteamExe'
            if (-not $exe) { throw 'Steam nao encontrado' }
            return (& $mk 'steam' 'other' ($exe.Replace('/', '\')) ('steam://uninstall/' + (X $App 'steam_appid')) $false)
        }
        'scoop' {
            $g = if ($App.Extra['scoop_global']) { ' --global' } else { '' }
            return (& $mk 'scoop' 'other' (Join-Path $sysroot 'System32\WindowsPowerShell\v1.0\powershell.exe') ('-NoProfile -ExecutionPolicy RemoteSigned -Command "scoop uninstall ' + (X $App 'scoop_name') + $g + '; exit $LASTEXITCODE"') $true)
        }
    }
    $e = Read-RegEntry (X $App 'reg_root') (X $App 'reg_key')
    if (-not $e) {
        if ($App.Source -eq 'msi' -and (X $App 'product_code')) { return (& $mk 'msi' 'msi' $msiexec ('/qb /X{0} REBOOT=ReallySuppress /norestart' -f (X $App 'product_code')) $true) }
        throw 'a entrada de desinstalacao nao existe mais'
    }
    $kind = Get-InstallerKind $e -Deep
    $us = Get-EntryPrefixed $e 'UninstallString'
    $quiet = Get-EntryValue $e 'QuietUninstallString'
    if ($kind -eq 'msi') {
        $code = Get-EntryProductCode $e
        if (-not $code) { throw 'sem codigo de produto MSI' }
        return (& $mk 'msi' 'msi' $msiexec ('/qb /X{0} REBOOT=ReallySuppress /norestart' -f $code) $true)
    }
    $check = {
        param($cmd)
        $why = Get-RefusedReason $cmd.Program
        if ($why) { throw $why }
        if (-not ($cmd.Program.Contains('\')) -or -not (Test-Path -LiteralPath $cmd.Program -PathType Leaf)) { throw ("o desinstalador nao existe: " + $cmd.Program) }
    }
    switch ($kind) {
        'inno' {
            $src = if ($us) { $us } else { $quiet }
            $cmd = Split-CommandLine $src
            if (-not $cmd) { throw 'comando de desinstalacao ilegivel' }
            & $check $cmd
            if (-not (Test-IsInnoUninstaller ([IO.Path]::GetFileName($cmd.Program)))) { return (& $mk 'loud' $kind $cmd.Program $cmd.RawArgs $false) }
            return (& $mk 'inno' $kind $cmd.Program '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' $true)
        }
        'nsis' {
            $cmd = Split-CommandLine $us
            if (-not $cmd) { throw 'comando de desinstalacao ilegivel' }
            & $check $cmd
            $file = [IO.Path]::GetFileName($cmd.Program).ToLower()
            if ($file.Contains('uninst') -and -not $cmd.RawArgs) {
                $p = & $mk 'nsis' $kind $cmd.Program ('/S _?=' + (Split-Path -Parent $cmd.Program)) $true
                $p.NsisCopy = $true
                return $p
            }
            return (& $mk 'nsis' $kind $cmd.Program (($cmd.RawArgs + ' /S').Trim()) $true)
        }
        default {
            if ($quiet) {
                $q = Split-CommandLine $quiet
                if ($q) { try { & $check $q; return (& $mk 'quiet' $kind $q.Program $q.RawArgs $true) } catch {} }
            }
            $cmd = Split-CommandLine $us
            if (-not $cmd) { throw 'comando de desinstalacao ilegivel' }
            if (([IO.Path]::GetFileName($cmd.Program).ToLower() -replace '\.exe$', '') -eq 'msiexec') {
                $code = Get-GuidIn $cmd.RawArgs
                if (-not $code) { throw 'msiexec sem codigo de produto' }
                return (& $mk 'msi' 'msi' $msiexec ('/qb /X{0} REBOOT=ReallySuppress /norestart' -f $code) $true)
            }
            & $check $cmd
            return (& $mk 'loud' $kind $cmd.Program $cmd.RawArgs $false)
        }
    }
}

function Get-InstallerExitText([string]$Kind, [int]$Code) {
    switch ($Code) {
        0 { return @($true, 'desinstalado') }
        3010 { return @($true, 'desinstalado; reinicie para concluir') }
        1641 { return @($true, 'desinstalado; o desinstalador iniciou uma reinicializacao') }
        1605 { if ($Kind -eq 'msi') { return @($false, 'este produto nao esta mais instalado') } }
        1602 { return @($false, 'cancelado no desinstalador') }
        1618 { return @($false, 'outra instalacao esta em andamento; tente de novo quando terminar') }
        1603 { return @($false, 'o desinstalador teve um erro fatal (1603)') }
        740 { return @($false, 'o desinstalador precisa de administrador') }
        5 { return @($false, 'acesso negado: o desinstalador precisa de administrador') }
        9009 { return @($false, 'o desinstalador nao foi encontrado') }
    }
    if (($Code -eq 1 -or $Code -eq 2) -and $Kind -eq 'nsis') { return @($false, 'cancelado no desinstalador') }
    return @($false, "o desinstalador falhou com codigo $Code")
}

function Get-WingetExitText([int]$Code) {
    switch ($Code) {
        0 { return @($true, 'desinstalado') }
        3010 { return @($true, 'desinstalado; reinicie para concluir') }
        -1978334967 { return @($true, 'desinstalado; reinicie para concluir') }
        1641 { return @($true, 'desinstalado; reinicializacao iniciada') }
        -1978334965 { return @($true, 'desinstalado; reinicializacao iniciada') }
        -1978334966 { return @($false, 'o Windows precisa reiniciar antes') }
        -1978335107 { return @($false, 'o winget nao mexe em app instalado so para um usuario rodando como administrador') }
        -1978335212 { return @($false, 'o winget nao achou pacote instalado com esse id') }
    }
    return @($false, ('o winget falhou (0x{0:X8})' -f $Code))
}

function Wait-MsiFree {
    for ($i = 0; $i -lt 300; $i++) {
        $busy = $false
        try { $m = [Threading.Mutex]::OpenExisting('Global\_MSIExecute'); $m.Dispose(); $busy = $true } catch {}
        if (-not $busy) { return }
        if ($i -eq 0) { Write-Dim 'Aguardando outra instalacao do Windows Installer terminar...' }
        Start-Sleep -Seconds 2
    }
}

function Invoke-UninstallPlan($Plan, [string]$Label) {
    if ($WMB.DryRun) { Write-Dim ("[simulacao] " + $Plan.Program + ' ' + $Plan.Args); return 0 }
    $program = $Plan.Program
    $tmp = $null
    if ($Plan.Method -eq 'winget') { $program = Find-Program 'winget'; if (-not $program) { throw 'winget nao encontrado' } }
    if ($Plan.Kind -eq 'msi') { Wait-MsiFree }
    if ($Plan.NsisCopy) {
        # NSIS: copia o desinstalador para %TEMP% e usa _?= para ele nao se auto-copiar e sair na hora
        $tmp = Join-Path $env:TEMP ('wmb-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $dst = Join-Path $tmp ([IO.Path]::GetFileName($Plan.Program))
        Copy-Item -LiteralPath $Plan.Program -Destination $dst -Force
        $program = $dst
    }
    Write-Info ("Executando: " + $program + ' ' + $Plan.Args)
    try {
        $limit = if ($Plan.Silent) { 1800 } else { 3600 }
        $r = Invoke-Proc -FilePath $program -Arguments $Plan.Args -TimeoutSec $limit -Visible:(-not $Plan.Silent) -NoCapture
        if ($r.Error) { if ($r.ExitCode -eq 740) { throw 'o desinstalador precisa de administrador' }; throw $r.Error }
        if ($r.TimedOut) { throw "$Label`: o desinstalador demorou demais" }
        return $r.ExitCode
    } finally {
        if ($tmp) { for ($i = 0; $i -lt 10; $i++) { try { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction Stop; break } catch { Start-Sleep -Milliseconds 500 } } }
    }
}

function Invoke-AppxRemove($App) {
    $name = $App.Extra['appx'].name
    if ($WMB.DryRun) { Write-Dim "[simulacao] Remove-AppxPackage $name"; return @($true, 'simulacao') }
    $p = Get-AppxPackage -Name $name -ErrorAction SilentlyContinue
    if (-not $p) { return @($false, 'nao esta mais instalado') }
    try { $p | Remove-AppxPackage -ErrorAction Stop } catch { return @($false, $_.Exception.Message) }
    if (Get-AppxPackage -Name $name -ErrorAction SilentlyContinue) { return @($false, 'o Windows manteve o pacote') }
    return @($true, 'removido para esta conta')
}

Register-UndoHandler 'appx_reinstall' {
    param($u)
    $w = Find-Program 'winget'
    if (-not $w) { throw 'winget nao encontrado para reinstalar da Store' }
    $r = Invoke-Proc -FilePath $w -Arguments ('install --id {0} --source msstore --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity' -f $u.store_id) -TimeoutSec 1800
    $m = Get-WingetExitText $r.ExitCode
    if ($m[0] -or $r.ExitCode -eq -1978335135) { return "reinstalado da Microsoft Store ($($u.store_id))" }
    throw $m[1]
}

# Desinstala um app. Retorna $true se o programa saiu.
function Invoke-AppUninstall($App) {
    $label = $App.Name
    if (-not $App.Removable) { Write-Warn "$label nao pode ser removido aqui: $($App.Reason)"; return $false }
    $running = Get-RunningIn $App.Path
    if ($running.Count -gt 0) {
        Write-Warn ("$label esta aberto (" + ($running -join ', ') + ').')
        if (-not (Confirm-Wmb 'Fechar esses processos agora?')) { return $false }
        foreach ($n in $running) { Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 1
    }
    if ($App.NeedsAdmin -and -not (Test-IsAdmin) -and $App.Source -ne 'appx') {
        Write-Warn "$label foi instalado para todas as contas e precisa de administrador."
        Write-Dim 'Reabra o WashMyBelly como administrador para desinstalar este programa.'
        return $false
    }
    $before = if ($App.Path) { (Measure-Dir $App.Path).Bytes } else { 0 }
    switch ($App.Source) {
        'appx' {
            $cls = $App.Extra['appx'].classification
            if ($cls -eq 'dangerous') { Write-Warn 'Remover este app quebra partes do Windows.'; if (-not (Confirm-Wmb 'Tem certeza?')) { return $false } }
            $r = Invoke-AppxRemove $App
            if ($r[0]) {
                Write-Ok "${label}: $($r[1])"
                $undo = $null
                $sid = $App.Extra['appx'].store_id
                if ($sid) { $undo = @{ type = 'appx_reinstall'; store_id = $sid; name = $App.Extra['appx'].name } }
                Add-Receipt 'apps' 'appx_remove' "$label ($($App.Extra['appx'].name))" $undo
                return $true
            }
            Write-Err "${label}: $($r[1])"; return $false
        }
        'orphan_dir' {
            Write-Warn 'Nenhum programa instalado reivindica esta pasta, mas nada prova que ela nao e usada.'
            if (-not (Confirm-Wmb "Mover $($App.Path) para a Lixeira?")) { return $false }
            $r = Remove-WmbPath -Path $App.Path -Destination trash -Root (Split-Path -Parent $App.Path)
            if ($r.Ok) { Write-Ok "${label}: movido para a Lixeira ($(Format-Size $r.Bytes))"; Add-Receipt 'apps' 'orphan_remove' $App.Path $null $r.Bytes; return $true }
            Write-Err $r.Detail; return $false
        }
    }
    # winget primeiro quando o app tem id do winget (como o original), depois o desinstalador do registro
    $wid = X $App 'winget_id'
    if ($wid -and $App.Source -ne 'winget' -and (Find-Program 'winget')) {
        $plan = [pscustomobject]@{ Method = 'winget'; Kind = 'other'; Program = 'winget'; Args = ('uninstall --id "{0}" --exact --silent --accept-source-agreements --disable-interactivity' -f $wid); Silent = $true; NsisCopy = $false }
        try {
            $code = Invoke-UninstallPlan $plan $label
            $m = Get-WingetExitText $code
            $still = Read-RegEntry (X $App 'reg_root') (X $App 'reg_key')
            if ($m[0] -and -not $still) {
                Write-Ok "${label}: $($m[1])"
                Add-Receipt 'apps' 'uninstall' "$label (winget $wid)" $null ([Math]::Max(0, $before - $(if ($App.Path) { (Measure-Dir $App.Path).Bytes } else { 0 })))
                $script:AppsCache = $null
                return $true
            }
            Write-Dim ("winget: " + $m[1] + '; tentando o desinstalador do proprio programa.')
        } catch { Write-Dim ("winget: " + $_.Exception.Message) }
    }
    try { $plan = Get-UninstallPlan $App } catch { Write-Err "${label}: $($_.Exception.Message)"; return $false }
    if (-not $plan.Silent) { Write-Info "O desinstalador de $label vai abrir uma janela; siga os passos nela." }
    try { $code = Invoke-UninstallPlan $plan $label } catch { Write-Err "${label}: $($_.Exception.Message)"; return $false }
    $m = if ($plan.Method -eq 'winget') { Get-WingetExitText $code } else { Get-InstallerExitText $plan.Kind $code }
    $script:AppsCache = $null
    if ($plan.Method -eq 'steam') { Write-Ok "${label}: o Steam vai pedir confirmacao da remocao."; Add-Receipt 'apps' 'uninstall' "$label (Steam)"; return $true }
    if ($m[0] -and $App.Extra['reg_key'] -and (Read-RegEntry (X $App 'reg_root') (X $App 'reg_key'))) {
        if (-not $WMB.DryRun) { Write-Warn "${label}: o desinstalador terminou mas o app continua instalado (talvez tenha sido cancelado)."; return $false }
    }
    if (-not $m[0]) { Write-Err "${label}: $($m[1])"; return $false }
    $after = if ($App.Path) { (Measure-Dir $App.Path).Bytes } else { 0 }
    Write-Ok "${label}: $($m[1])"
    Add-Receipt 'apps' 'uninstall' "$label ($($plan.Method))" $null ([Math]::Max(0, $before - $after))
    return $true
}

# ================================================================ restos (leftovers)

function Get-LeftoverScore($f) {
    $r = @()
    if ($f.uninstall_key) { $r += ,@(20, 'e a propria entrada de desinstalacao do app') }
    if ($f.explicit) { $r += ,@(4, 'o app aponta para ca') }
    if ($f.name -eq 'perfect') { $r += ,@(2, 'o nome bate com o app') }
    if ($f.name -eq 'none') { $r += ,@(-2, 'o nome so lembra o app') }
    if ($f.publisher_parent) { $r += ,@(4, 'fica na pasta do fabricante') }
    if ($f.is_publisher_name) { $r += ,@(-2, 'o nome e da empresa, nao do app') }
    if ($f.depth -gt 1) { $r += ,@((-2 * ($f.depth - 1)), 'esta fundo na arvore de pastas') }
    if ($f.empty) { $r += ,@(4, 'a pasta esta vazia') }
    if ($f.no_subdirs -and -not $f.empty) { $r += ,@(2, 'a pasta nao tem subpastas') }
    if ($f.many_files) { $r += ,@(-2, 'a pasta tem muitos arquivos') }
    if ($f.questionable_name) { $r += ,@(-3, 'o nome e generico') }
    if ($f.has_exe) { $r += ,@(-4, 'ainda ha programas dentro') }
    if ($f.name_used_by_other) { $r += ,@(-4, 'outro app instalado tem esse nome') }
    if ($f.publisher_used_by_other) { $r += ,@(-4, 'outro app desse fabricante esta instalado') }
    if ($f.used_by_other_program) { $r += ,@(-7, 'outro programa instalado ainda usa esta pasta') }
    if ($f.extra) { $r += ,$f.extra }
    $total = 0; foreach ($x in $r) { $total += $x[0] }
    return @($total, (($r | ForEach-Object { '{0} ({1:+0;-0})' -f $_[1], $_[0] }) -join '; '))
}

function Get-ConfidenceWord([int]$Score) { if ($Score -ge 5) { 'muito alta' } elseif ($Score -ge 2) { 'alta' } elseif ($Score -ge 0) { 'media' } else { 'baixa' } }

function New-Facts { return @{ uninstall_key = $false; explicit = $false; name = $null; publisher_parent = $false; is_publisher_name = $false; depth = 0; empty = $false; no_subdirs = $false; many_files = $false; questionable_name = $false; has_exe = $false; name_used_by_other = $false; publisher_used_by_other = $false; used_by_other_program = $false; extra = $null } }

function New-Found([string]$Kind, [string]$Path, $Facts, [bool]$Admin) {
    $s = Get-LeftoverScore $Facts
    return [pscustomobject]@{ Kind = $Kind; Path = $Path; Bytes = 0; Score = $s[0]; Evidence = $s[1]; Admin = $Admin; Service = $null; Base = $null }
}

function Test-IsPublisherName([string]$Name, $T) {
    if (-not $T.Publisher) { return $false }
    if ((Get-NameMatch $Name $T.Publisher $null) -eq 'perfect') { return $true }
    $first = ((ConvertTo-NormName $T.Publisher) -split ' ')[0]
    return ($first.Length -ge 4 -and (ConvertTo-NormName $Name) -eq $first)
}

function Test-NameUsedByOther([string]$Name, $T, $Others) {
    $tn = ConvertTo-NormName $T.Name
    foreach ($o in $Others) { if ((ConvertTo-NormName $o.Name) -ne $tn -and (Get-NameMatch $Name $o.Name $o.Publisher) -eq 'perfect') { return $true } }
    return $false
}

function Test-UsedByOtherProgram([string]$Path, $Others) {
    foreach ($o in $Others) { if ($o.Path -and $o.Path.Trim() -and ((Test-PathInside $o.Path $Path) -or (Test-PathInside $Path $o.Path))) { return $true } }
    return $false
}

function Test-Explicit([string]$Path, $T) {
    $p = Get-NormPath $Path
    if ($T.Location -and (Get-NormPath $T.Location) -eq $p) { return $true }
    foreach ($d in $T.ExtraDirs) { if ((Get-NormPath $d) -eq $p) { return $true } }
    return $false
}

function Set-FolderFacts([string]$Dir, $f) {
    $files = 0; $subdirs = 0
    foreach ($e in (Get-ChildItem -LiteralPath $Dir -Recurse -Depth 3 -Force -ErrorAction SilentlyContinue)) {
        if ($e.PSIsContainer) { if ((Split-Path -Parent $e.FullName) -eq $Dir) { $subdirs++ }; continue }
        $files++
        if ($e.Extension -ieq '.exe') { $f.has_exe = $true }
        if ($files -gt 100) { $f.many_files = $true; break }
    }
    $f.empty = ($files -eq 0 -and $subdirs -eq 0)
    $f.no_subdirs = ($subdirs -eq 0)
}

function Find-Leftovers($App) {
    $T = [pscustomobject]@{ Name = $App.Name; Publisher = $App.Publisher; Location = $App.Path; ExtraDirs = @() }
    $us = X $App 'uninstall_string'
    if ($us) { $c = Split-CommandLine $us; if ($c) { $d = Split-Path -Parent $c.Program; if ($d -and $d.Length -gt 3 -and -not (Get-NormPath $d).EndsWith('\system32')) { $T.ExtraDirs += $d } } }
    $tn = ConvertTo-NormName $App.Name
    $others = @()
    foreach ($root in $script:RegRoots) {
        foreach ($e in (Read-RegEntries $root)) {
            $a = ConvertFrom-RegEntry $e
            if ($a -and $a.Id -ne $App.Id -and (ConvertTo-NormName $a.Name) -ne $tn -and -not $a.Extra['system_component']) { $others += $a }
        }
    }
    $pubUsed = $false
    if ($T.Publisher) { $np = ConvertTo-NormName $T.Publisher; foreach ($o in $others) { if ($o.Publisher -and (ConvertTo-NormName $o.Publisher) -eq $np) { $pubUsed = $true; break } } }
    $out = New-Object System.Collections.Generic.List[object]
    $seen = @{}

    # -- pastas
    $bases = @(@($env:ProgramFiles, $true), @(${env:ProgramFiles(x86)}, $true), @($env:ProgramData, $true), @($env:APPDATA, $false), @($env:LOCALAPPDATA, $false),
        @((Join-Path $env:LOCALAPPDATA 'Programs'), $false), @((Join-Path $env:USERPROFILE 'AppData\LocalLow'), $false))
    $pushDir = {
        param($path, $base, $depth, $pubParent, $admin)
        $n = Get-NormPath $path
        if ($seen.ContainsKey($n)) { return }
        $name = Split-Path -Leaf $path
        $m = Get-NameMatch $name $T.Name $T.Publisher
        $f = New-Facts
        $f.explicit = Test-Explicit $path $T; $f.name = $m; $f.publisher_parent = $pubParent; $f.depth = $depth
        $f.is_publisher_name = ($m -ne 'perfect' -and (Test-IsPublisherName $name $T))
        $f.questionable_name = ($script:Questionable -contains $name.ToLower())
        $f.name_used_by_other = Test-NameUsedByOther $name $T $others
        $f.used_by_other_program = Test-UsedByOtherProgram $path $others
        Set-FolderFacts $path $f
        if (-not $f.explicit -and $m -eq 'none' -and -not $pubParent) { return }
        $fd = New-Found 'folder' $path $f $admin
        $fd.Base = $base; $fd.Bytes = (Measure-Dir $path).Bytes
        $seen[$n] = $true
        $out.Add($fd)
    }
    foreach ($b in $bases) {
        if (-not $b[0] -or -not (Test-Path -LiteralPath $b[0])) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $b[0] -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })) {
            if ((Test-Blacklisted $d.Name $script:DirBlacklist) -and -not (Test-Explicit $d.FullName $T)) { continue }
            $m = Get-NameMatch $d.Name $T.Name $T.Publisher
            if ((Test-Explicit $d.FullName $T) -or $m -ne 'none') { & $pushDir $d.FullName $b[0] 1 $false $b[1]; continue }
            if (Test-IsPublisherName $d.Name $T) {
                foreach ($c in (Get-ChildItem -LiteralPath $d.FullName -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })) {
                    if ((Test-Explicit $c.FullName $T) -or (Get-NameMatch $c.Name $T.Name $T.Publisher) -ne 'none') { & $pushDir $c.FullName $b[0] 2 $true $b[1] }
                }
            }
        }
    }
    if ($T.Location -and (Test-Path -LiteralPath $T.Location -PathType Container)) {
        $admin = $false
        foreach ($b in $bases) { if ($b[0] -and (Test-PathInside $T.Location $b[0])) { $admin = $b[1]; break } }
        & $pushDir $T.Location (Split-Path -Parent $T.Location) 1 $false $admin
    }

    # -- registro
    $keyBases = @(@('HKCU\Software', $false), @('HKLM\SOFTWARE', $true), @('HKLM\SOFTWARE\WOW6432Node', $true))
    foreach ($kb in $keyBases) {
        $kids = @(Get-ChildItem -LiteralPath (Convert-RegPath $kb[0]) -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName })
        foreach ($name in $kids) {
            if (Test-Blacklisted $name $script:KeyBlacklist) { continue }
            $key = $kb[0] + '\' + $name
            $m = Get-NameMatch $name $T.Name $T.Publisher
            if ($m -ne 'none') {
                $f = New-Facts; $f.name = $m; $f.depth = 1
                $f.is_publisher_name = ($m -ne 'perfect' -and (Test-IsPublisherName $name $T))
                $f.name_used_by_other = Test-NameUsedByOther $name $T $others
                $out.Add((New-Found 'registry' $key $f $kb[1])); continue
            }
            if (-not (Test-IsPublisherName $name $T)) { continue }
            $sub = @(Get-ChildItem -LiteralPath (Convert-RegPath $key) -ErrorAction SilentlyContinue | ForEach-Object { $_.PSChildName })
            $allMine = $sub.Count -gt 0
            foreach ($child in $sub) {
                $m2 = Get-NameMatch $child $T.Name $T.Publisher
                if ($m2 -eq 'none') { $allMine = $false; continue }
                $f = New-Facts; $f.name = $m2; $f.publisher_parent = $true; $f.depth = 2
                $f.name_used_by_other = Test-NameUsedByOther $child $T $others
                $out.Add((New-Found 'registry' ($key + '\' + $child) $f $kb[1]))
            }
            if (-not $pubUsed -and $allMine) {
                $f = New-Facts; $f.name = 'partial'; $f.is_publisher_name = $true; $f.depth = 1; $f.extra = @(4, 'tudo dentro pertence ao app')
                $out.Add((New-Found 'registry' $key $f $kb[1]))
            }
        }
    }

    # -- atalhos do Menu Iniciar
    $shell = $null
    try { $shell = New-Object -ComObject WScript.Shell } catch {}
    $menus = @(@((Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'), $false), @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), $true))
    foreach ($mn in $menus) {
        if (-not (Test-Path -LiteralPath $mn[0])) { continue }
        foreach ($e in (Get-ChildItem -LiteralPath $mn[0] -Recurse -Depth 2 -Force -ErrorAction SilentlyContinue)) {
            $name = [IO.Path]::GetFileNameWithoutExtension($e.Name)
            if ($e.PSIsContainer) {
                if (Test-Blacklisted $e.Name $script:DirBlacklist) { continue }
                $m = Get-NameMatch $e.Name $T.Name $T.Publisher
                if ($m -eq 'perfect' -or ($m -eq 'partial' -and (Test-IsPublisherName $e.Name $T))) {
                    $f = New-Facts; $f.name = $m; $f.depth = ($e.FullName.Substring($mn[0].Length).Trim('\') -split '\\').Count
                    $f.name_used_by_other = Test-NameUsedByOther $e.Name $T $others
                    Set-FolderFacts $e.FullName $f; $f.has_exe = $false
                    $fd = New-Found 'folder' $e.FullName $f $mn[1]; $fd.Base = $mn[0]; $fd.Bytes = (Measure-Dir $e.FullName).Bytes
                    $out.Add($fd)
                }
                continue
            }
            if ($e.Extension -ine '.lnk') { continue }
            if ($out | Where-Object { $_.Kind -eq 'folder' -and (Test-PathInside $e.FullName $_.Path) }) { continue }
            $target = ''
            if ($shell) { try { $target = $shell.CreateShortcut($e.FullName).TargetPath } catch {} }
            $points = ($T.Location -and $target -and (Test-PathInside $target $T.Location))
            $other = $false
            if ($target) { foreach ($o in $others) { if ($o.Path -and (Test-PathInside $target $o.Path)) { $other = $true; break } } }
            $m = Get-NameMatch $name $T.Name $T.Publisher
            if (-not $points -and $m -ne 'perfect') { continue }
            # atalho para programa que ainda existe e nao e do app: ignorar
            if (-not $points -and $target -and (Test-Path -LiteralPath $target) -and $other) { continue }
            $f = New-Facts; $f.explicit = [bool]$points; $f.name = $m; $f.used_by_other_program = ($other -and -not $points)
            $f.name_used_by_other = Test-NameUsedByOther $name $T $others
            $fd = New-Found 'file' $e.FullName $f $mn[1]; $fd.Base = $mn[0]; $fd.Bytes = $e.Length
            $out.Add($fd)
        }
    }

    # -- servicos e tarefas agendadas que rodam de dentro da pasta do app
    if ($T.Location -and $T.Location.Trim().Length -gt 3) {
        $nloc = Get-NormPath $T.Location
        try {
            foreach ($s in (Get-CimInstance Win32_Service -ErrorAction Stop)) {
                $img = "$($s.PathName)".Trim().TrimStart('"')
                if ((Get-NormPath $img).StartsWith($nloc + '\')) {
                    $m = Get-NameMatch $s.Name $T.Name $T.Publisher
                    $f = New-Facts; $f.explicit = $true; $f.name = $(if ($m -eq 'none') { 'partial' } else { $m })
                    $fd = New-Found 'service' ('HKLM\SYSTEM\CurrentControlSet\Services\' + $s.Name) $f $true
                    $fd.Service = $s.Name
                    $out.Add($fd)
                }
            }
        } catch {}
        try {
            foreach ($t in (Get-ScheduledTask -ErrorAction Stop)) {
                if ($t.TaskPath.ToLower().StartsWith('\microsoft\')) { continue }
                foreach ($ac in @($t.Actions)) {
                    $ex = "$($ac.Execute)".Trim().Trim('"')
                    if ($ex -and (Get-NormPath (Expand-EnvText $ex)).StartsWith($nloc + '\')) {
                        $m = Get-NameMatch $t.TaskName $T.Name $T.Publisher
                        $f = New-Facts; $f.explicit = $true; $f.name = $(if ($m -eq 'none') { 'partial' } else { $m })
                        $out.Add((New-Found 'task' ($t.TaskPath + $t.TaskName) $f $true))
                        break
                    }
                }
            }
        } catch {}
    }

    # -- a propria entrada de desinstalacao, se sobrou
    $rr = X $App 'reg_root'; $rk = X $App 'reg_key'
    if ($rr -and $rk) {
        $root = $script:RegRoots | Where-Object { $_.Id -eq $rr } | Select-Object -First 1
        if ($root) {
            $full = $root.Path + '\' + $rk
            if (Test-RegKey $full) { $f = New-Facts; $f.uninstall_key = $true; $out.Add((New-Found 'registry' $full $f $root.Machine)) }
        }
    }
    return @($out | Sort-Object @{ e = { -$_.Score } }, Path)
}

function Test-RegKeyRemovable([string]$Key) {
    $k = $Key.Trim()
    if ($k -match '["\x00/]' -or $k.EndsWith('\') -or $k.Contains('\\')) { return $false }
    $parts = $k -split '\\'
    if ($parts[0] -ne 'HKCU' -and $parts[0] -ne 'HKLM') { return $false }
    if ($parts.Count -lt 3 -or $parts[1] -ine 'software') { return $false }
    $rest = @($parts[2..($parts.Count - 1)])
    if ($rest[0] -ieq 'wow6432node') { $rest = @($rest | Select-Object -Skip 1) }
    $lower = @($rest | ForEach-Object { $_.ToLower() })
    if ($lower.Count -eq 5 -and ($lower[0..3] -join '\') -eq 'microsoft\windows\currentversion\uninstall') { return $true }
    if ($lower.Count -eq 0 -or ($script:KeyBlacklist -contains $lower[0])) { return $false }
    return $true
}

Register-UndoHandler 'service_startup' {
    param($u)
    Set-Service -Name $u.name -StartupType $u.mode -ErrorAction Stop
    "servico $($u.name) voltou para $($u.mode)"
}
Register-UndoHandler 'task_enable' {
    param($u)
    $tp = $u.path.Substring(0, $u.path.LastIndexOf('\') + 1); $tn = $u.path.Substring($u.path.LastIndexOf('\') + 1)
    Enable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null
    "tarefa $($u.path) reativada"
}

function Remove-Leftover($F) {
    switch ($F.Kind) {
        { $_ -in @('folder', 'file') } {
            if ($F.Admin -and -not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
            $r = Remove-WmbPath -Path $F.Path -Destination trash -Root $F.Base
            if ($r.Ok) { Add-Receipt 'apps' 'leftover_remove' $F.Path $null $r.Bytes; return @($true, ('Lixeira (' + (Format-Size $r.Bytes) + ')')) }
            return @($false, $r.Detail)
        }
        'registry' {
            if (-not (Test-RegKeyRemovable $F.Path)) { return @($false, 'chave compartilhada; protegida') }
            if ($F.Path.StartsWith('HKLM') -and -not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
            $r = Remove-RegKeyBacked $F.Path 'leftover'
            if ($r.Ok) { Add-Receipt 'apps' 'reg_delete' $r.Detail $r.Undo; return @($true, 'removida (com backup)') }
            return @($false, $r.Detail)
        }
        'service' {
            if (-not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
            $svc = Get-Service -Name $F.Service -ErrorAction SilentlyContinue
            if (-not $svc) { return @($false, 'o servico nao existe mais') }
            $mode = "$($svc.StartType)"
            if ($WMB.DryRun) { return @($true, 'simulacao') }
            try { Stop-Service -Name $F.Service -Force -ErrorAction SilentlyContinue; Set-Service -Name $F.Service -StartupType Disabled -ErrorAction Stop } catch { return @($false, $_.Exception.Message) }
            Add-Receipt 'apps' 'service_disable' "servico $($F.Service) desativado" @{ type = 'service_startup'; name = $F.Service; mode = $mode }
            return @($true, 'desativado')
        }
        'task' {
            if (-not (Test-IsAdmin)) { return @($false, 'precisa de administrador') }
            if ($F.Path.ToLower().StartsWith('\microsoft\')) { return @($false, 'protegida') }
            if ($WMB.DryRun) { return @($true, 'simulacao') }
            $tp = $F.Path.Substring(0, $F.Path.LastIndexOf('\') + 1); $tn = $F.Path.Substring($F.Path.LastIndexOf('\') + 1)
            try { Disable-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction Stop | Out-Null } catch { return @($false, $_.Exception.Message) }
            Add-Receipt 'apps' 'task_disable' "tarefa $($F.Path) desativada" @{ type = 'task_enable'; path = $F.Path }
            return @($true, 'desativada')
        }
    }
    return @($false, 'tipo desconhecido')
}

function Invoke-LeftoverReview($App) {
    Write-Info "Procurando restos de $($App.Name)..."
    $found = @(Find-Leftovers $App)
    if ($found.Count -eq 0) { Write-Ok 'Nenhum resto encontrado.'; return }
    $kindPt = @{ folder = 'pasta'; file = 'atalho'; registry = 'registro'; service = 'servico'; task = 'tarefa' }
    $pre = @($found | Where-Object { $_.Score -ge 2 })
    $sel = Select-Items -Title "Restos de $($App.Name)" -Items $found -Preselect $pre -Hint 'Marcados = confianca alta. Pastas vao para a Lixeira; chaves do registro ganham backup.' -Columns @(
        @('Tipo', 9, { param($f) $kindPt[$f.Kind] }),
        @('Confianca', 10, { param($f) Get-ConfidenceWord $f.Score }),
        @('Tamanho', 9, { param($f) if ($f.Bytes) { Format-Size $f.Bytes } else { '' } }),
        @('Caminho', 70, { param($f) $f.Path })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    foreach ($f in $sel) {
        Write-Dim ("  motivo: " + $f.Evidence)
        $r = Remove-Leftover $f
        if ($r[0]) { Write-Ok ("$($f.Path): $($r[1])") } else { Write-Warn ("$($f.Path): $($r[1])") }
    }
}

# ================================================================ telas

$script:SourcePt = @{ registry = 'programa'; msi = 'MSI'; winget = 'winget'; appx = 'Store'; steam = 'Steam'; scoop = 'Scoop'; orphan_dir = 'pasta orfa'; removed = 'removido' }

function Show-AppDetail($App) {
    Write-Sub $App.Name
    Write-Info ("Origem: " + $script:SourcePt[$App.Source] + '   Versao: ' + $App.Version + '   Fabricante: ' + $App.Publisher)
    if ($App.Path) { Write-Info ("Pasta: " + $App.Path) }
    if ($App.Bytes) { Write-Info ("Tamanho: " + (Format-Size $App.Bytes)) }
    if (X $App 'winget_id') { Write-Info ("winget: " + (X $App 'winget_id')) }
    if ($App.Source -eq 'appx') { $ax = $App.Extra['appx']; Write-Info ("Pacote: " + $ax.name + '  (' + $ax.classification + ')'); if ($ax.description) { Write-Dim $ax.description } }
    if (-not $App.Removable) { Write-Warn ("Nao removivel: " + $App.Reason) }
    elseif ($App.NeedsAdmin) { Write-Dim 'Instalado para todas as contas (precisa de administrador).' }
}

function Invoke-AppsUninstallFlow([object[]]$Selected) {
    Write-Sub 'Plano'
    foreach ($a in $Selected) {
        $cmd = ''
        if ($a.Source -eq 'appx') { $cmd = 'Remove-AppxPackage ' + $a.Extra['appx'].name }
        elseif ($a.Removable -and $a.Source -ne 'orphan_dir') { try { $p = Get-UninstallPlan $a; $cmd = $p.Program + ' ' + $p.Args } catch { $cmd = $_.Exception.Message } }
        Write-Info ("- " + $a.Name + $(if (-not $a.Removable) { "  [NAO REMOVIVEL: $($a.Reason)]" } else { '' }))
        if ($cmd) { Write-Dim ("    " + $cmd) }
    }
    if (-not (Confirm-Wmb ("Desinstalar {0} app(s)?" -f $Selected.Count))) { return }
    $scan = Confirm-Wmb 'Procurar restos (pastas, registro, atalhos) depois de cada desinstalacao?' -DefaultYes
    foreach ($a in $Selected) {
        Write-Sub $a.Name
        $ok = Invoke-AppUninstall $a
        if ($ok -and $scan -and $a.Source -notin @('appx', 'steam', 'scoop', 'orphan_dir')) { Invoke-LeftoverReview $a }
    }
    $script:AppsCache = $null
    Wait-Key
}

function Show-AppsList([switch]$Quick, [string]$SourceFilter = '') {
    $apps = @(Get-WmbApps -Quick:$Quick)
    if ($SourceFilter) { $apps = @($apps | Where-Object { $_.Source -eq $SourceFilter }) }
    $sel = Select-Items -Title 'Programas instalados' -Items $apps -Hint 'Marque os programas para desinstalar. Use /nome para filtrar.' -Columns @(
        @('Nome', 40, { param($a) $a.Name }),
        @('Origem', 10, { param($a) $script:SourcePt[$a.Source] }),
        @('Versao', 14, { param($a) $a.Version }),
        @('Tamanho', 9, { param($a) if ($a.Bytes) { Format-Size $a.Bytes } else { '' } }),
        @('Obs', 22, { param($a) if (-not $a.Removable) { 'nao removivel' } elseif ($a.NeedsAdmin) { 'admin' } elseif (X $a 'winget_available') { 'atualizacao: ' + (X $a 'winget_available') } else { '' } })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    foreach ($a in $sel) { Show-AppDetail $a }
    Invoke-AppsUninstallFlow $sel
}

function Show-StoreApps {
    Write-Info 'Lendo apps da Microsoft Store...'
    $apps = @(Get-AppxApps | Where-Object { $_.Removable } | Sort-Object @{ e = { switch ($_.Extra['appx'].classification) { 'safe' { 0 } 'optional' { 1 } default { 2 } } } }, Name)
    $pre = @($apps | Where-Object { $_.Extra['appx'].suggested })
    $clsPt = @{ safe = 'seguro'; optional = 'opcional'; dangerous = 'PERIGOSO' }
    $sel = Select-Items -Title 'Apps da Store / bloatware' -Items $apps -Preselect $pre -Hint 'Pre-marcados = sugeridos pelo Win11Debloat. Remocao vale para esta conta; os da Store podem ser reinstalados pelo Historico.' -Columns @(
        @('Nome', 34, { param($a) $a.Name }),
        @('Classe', 9, { param($a) $clsPt[$a.Extra['appx'].classification] }),
        @('Pacote', 38, { param($a) $a.Extra['appx'].name }),
        @('Descricao', 40, { param($a) $a.Extra['appx'].description })
    )
    if (-not $sel -or $sel.Count -eq 0) { return }
    if (-not (Confirm-Wmb ("Remover {0} app(s) da Store?" -f $sel.Count))) { return }
    foreach ($a in $sel) { [void](Invoke-AppUninstall $a) }
    Wait-Key
}

function Show-RemovedLeftovers {
    $installed = @(Get-WmbApps -Quick)
    $ids = @{}; foreach ($a in $installed) { $ids[$a.Id] = $true }
    $names = @{}; foreach ($a in $installed) { $names[(ConvertTo-NormName $a.Name)] = $true }
    $gone = @(Get-SeenApps | Where-Object { -not $ids.ContainsKey($_.Id) -and -not $names.ContainsKey((ConvertTo-NormName $_.Name)) } | Sort-Object Name)
    if ($gone.Count -eq 0) { Write-Ok 'Nenhum programa removido recentemente foi registrado (o historico comeca na primeira vez que a lista e lida).'; Wait-Key; return }
    $pick = Select-Items -Title 'Programas que ja foram removidos' -Single -Items $gone -Columns @(
        @('Nome', 45, { param($a) $a.Name }), @('Fabricante', 25, { param($a) $a.Publisher }), @('Visto em', 19, { param($a) ([string]$a.Extra['seen']).Replace('T', ' ') })
    )
    if (-not $pick -or $pick.Count -eq 0) { return }
    Invoke-LeftoverReview $pick[0]
    Wait-Key
}

function Show-AppsMenu {
    while ($true) {
        $c = Show-Menu 'Apps - desinstalador' @(
            @('list', 'Listar e desinstalar programas', 'registro, MSI, winget, Store, Steam, Scoop e pastas orfas'),
            @('quick', 'Lista rapida', 'sem winget/Store; abre em segundos'),
            @('store', 'Remover apps da Store / bloatware', 'catalogo Win11Debloat + Sophia + WinUtil'),
            @('removed', 'Limpar restos de programas ja removidos', ''),
            @('refresh', 'Recarregar a lista', '')
        )
        switch ($c) {
            '0' { return }
            'list' { Show-AppsList }
            'quick' { Show-AppsList -Quick }
            'store' { Show-StoreApps }
            'removed' { Show-RemovedLeftovers }
            'refresh' { $script:AppsCache = $null; [void](Get-WmbApps -Refresh); Write-Ok 'Lista recarregada.' }
        }
    }
}
