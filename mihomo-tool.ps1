# Mihomo 住宅组合工具 · 素材库、端口与运行管理
param([switch]$Detached)
$ErrorActionPreference = 'Stop'
# ---- 无头隐藏(第一段, 必须是脚本最先执行的代码) ----
# 不管用右键运行 / bat / 命令行哪种方式启动本 ps1, 先把当前控制台窗口藏掉并脱离控制台,
# 黑窗不会一直挂在 GUI 后面; 旧版是等窗口组件加载完才藏, 所以黑窗还会留着。
try {
    Add-Type -Name ConsoleHeadless -Namespace Native -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow); [DllImport("kernel32.dll")] public static extern bool FreeConsole();'
    $hwndSelf = [Native.ConsoleHeadless]::GetConsoleWindow()
    if ($hwndSelf -ne [IntPtr]::Zero) {
        [void][Native.ConsoleHeadless]::ShowWindow($hwndSelf, 0)
        [void][Native.ConsoleHeadless]::FreeConsole()
    }
} catch {}
# ---- 无头重拉(第二段): 第一次启动只做中转, 本体在后台无控制台进程里跑 ----
# 用 ProcessStartInfo.CreateNoWindow=$true 拉起带 -Detached 的新进程: 新进程根本不分配控制台,
# 不是把黑窗藏起来, 而是压根没有黑窗; 当前进程随即退出。带 -Detached 的进程不再重拉, 直接进 GUI。
# 注意: 这里重拉的只是工具自己的 GUI, 不会顺带启动 Mihomo; Mihomo 只在第 4 页手动点「启动 Mihomo」才跑。
if (-not $Detached) {
    try {
        if ([string]::IsNullOrEmpty($PSCommandPath)) { throw '取不到脚本路径 $PSCommandPath, 无法无头重拉' }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -File "' + $PSCommandPath + '" -Detached'
        $psi.WorkingDirectory = Split-Path -Parent $PSCommandPath
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        [void][System.Diagnostics.Process]::Start($psi)
    } catch {
        try { Add-Content -LiteralPath (Join-Path (Split-Path -Parent $PSCommandPath) 'mihomo-tool-error.log') -Value ("[{0}] 无头重拉失败: {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $_.Exception.Message) -Encoding UTF8 } catch {}
        try { $wsPopup2 = New-Object -ComObject WScript.Shell; [void]$wsPopup2.Popup("无头启动失败: $($_.Exception.Message)`r`n详情看同文件夹 mihomo-tool-error.log", 0, 'Mihomo 工具', 16) } catch {}
    }
    exit
}
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
} catch {
    try { Add-Content -LiteralPath (Join-Path (Split-Path -Parent $PSCommandPath) 'mihomo-tool-error.log') -Value ("[{0}] 加载窗口组件失败: {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $_.Exception.Message) -Encoding UTF8 } catch {}
    try { $wsPopup = New-Object -ComObject WScript.Shell; [void]$wsPopup.Popup("加载窗口组件失败: $($_.Exception.Message)`r`n详情看同文件夹 mihomo-tool-error.log", 0, 'Mihomo 工具', 16) } catch {}
    exit 1
}
$script:BaseDir    = Split-Path -Parent $PSCommandPath
$script:DataFile   = Join-Path $script:BaseDir 'tool-data.json'
$script:ErrorLog   = Join-Path $script:BaseDir 'mihomo-tool-error.log'
$script:ToolLog    = Join-Path $script:BaseDir 'tool-log.txt'
$script:RunLog     = Join-Path $script:BaseDir 'mihomo-run.log'
$script:ConfigName = 'config.yaml'
$script:ConfigFile = Join-Path $script:BaseDir 'config.yaml'
$script:FastNodes  = New-Object System.Collections.ArrayList
$script:ResProxies = New-Object System.Collections.ArrayList
$script:Combos     = New-Object System.Collections.ArrayList
$script:MihomoProc = $null
$script:LogBox     = $null
$script:ExitLogged = $false
$directoryBytes = [Text.Encoding]::UTF8.GetBytes($script:BaseDir.ToUpperInvariant())
$directoryId = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($directoryBytes)).Replace('-','')
$guiLock = New-Object Threading.Mutex($false, ("Local\MihomoTool-" + $directoryId))
try { $entered = $guiLock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $entered = $true }
if (-not $entered) { [void][Windows.Forms.MessageBox]::Show('此目录的工具窗口已打开。','Mihomo'); return }
$script:OwnerFile = Join-Path $script:BaseDir 'tool-process.json'
function Write-ErrLog([string]$msg) {
    try { Add-Content -LiteralPath $script:ErrorLog -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch {}
}
function Add-Log([string]$level, [string]$msg) {
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $level, $msg
    try { Add-Content -LiteralPath $script:ToolLog -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), "[$level] $msg") -Encoding UTF8 } catch {}
    if ($level -eq 'ERROR') { Write-ErrLog $msg }
    if ($lblLatest) { $lblLatest.Text = "$line" }
    if ($null -ne $script:LogBox) {
        try {
            $color = [System.Drawing.Color]::Gainsboro
            if ($level -eq 'OK')    { $color = [System.Drawing.Color]::LightGreen }
            if ($level -eq 'WARN')  { $color = [System.Drawing.Color]::Khaki }
            if ($level -eq 'ERROR') { $color = [System.Drawing.Color]::Salmon }
            $box = $script:LogBox
            $box.SelectionStart = $box.TextLength
            $box.SelectionLength = 0
            $box.SelectionColor = $color
            $box.AppendText($line + "`r`n")
            $box.SelectionColor = $box.ForeColor
            $box.ScrollToCaret()
        } catch {}
    }
}
function Log-Info([string]$m)  { Add-Log 'INFO'  $m }
function Log-Ok([string]$m)    { Add-Log 'OK'    $m }
function Log-Warn([string]$m)  { Add-Log 'WARN'  $m }
function Log-Error([string]$m) { Add-Log 'ERROR' $m }
function QY([string]$v) {
    if ($null -eq $v) { return '""' }
    if ($v -match '^[A-Za-z0-9._\-/]+$') { return $v }
    $e = $v.Replace('\', '\\').Replace('"', '\"')
    return '"' + $e + '"'
}
function Fix-B64([string]$s) {
    $t = $s.Trim() -replace '\s', ''
    $t = $t.Replace('-', '+').Replace('_', '/')
    while (($t.Length % 4) -ne 0) { $t += '=' }
    $bytes = [Convert]::FromBase64String($t)
    return [System.Text.Encoding]::UTF8.GetString($bytes)
}
function UrlDec([string]$s) {
    if ($null -eq $s) { return '' }
    return [System.Uri]::UnescapeDataString($s)
}
function Get-QP([string]$query) {
    $h = @{}
    if ([string]::IsNullOrEmpty($query)) { return $h }
    $q = $query.TrimStart('?')
    foreach ($pair in $q.Split('&')) {
        if ($pair -eq '') { continue }
        $i = $pair.IndexOf('=')
        if ($i -ge 0) { $h[$pair.Substring(0, $i).ToLower()] = UrlDec $pair.Substring($i + 1) }
        else { $h[$pair.ToLower()] = '' }
    }
    return $h
}
function Ensure-UniqueName([string]$name, $list) {
    $base = $name
    if ([string]::IsNullOrWhiteSpace($base)) { $base = 'node' }
    $n = $base; $k = 2
    while ($true) {
        $dup = $false
        foreach ($it in $list) { if ($it.Name -eq $n) { $dup = $true; break } }
        if (-not $dup) { return $n }
        $n = "$base-$k"; $k++
    }
}
function New-ProxyObj([string]$name, [string]$proto, [string]$addr, [string]$yaml) {
    return [PSCustomObject]@{ Name = $name; Proto = $proto; Addr = $addr; Yaml = $yaml }
}
function Rename-YamlName([string]$yaml, [string]$newName) {
    $lines = $yaml -split "`r`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*-\s*name:') { $lines[$i] = "  - name: $(QY $newName)"; break }
    }
    return ($lines -join "`r`n")
}
function Get-CustomDesiredName([string]$custom, [int]$total, [int]$idx, [string]$parsedName) {
    $c = ''
    if ($null -ne $custom) { $c = $custom.Trim() }
    if ([string]::IsNullOrWhiteSpace($c)) { return $parsedName }
    if ($total -le 1) { return $c }
    return "$c-$idx"
}
function Ensure-UniqueNameAnywhere([string]$name, $selfObj) {
    $base = $name
    if ([string]::IsNullOrWhiteSpace($base)) { $base = 'node' }
    $n = $base; $k = 2
    while ($true) {
        $dup = $false
        foreach ($it in $script:FastNodes) { if ($null -ne $selfObj -and [object]::ReferenceEquals($it, $selfObj)) { continue }; if ($it.Name -eq $n) { $dup = $true; break } }
        if (-not $dup) { foreach ($it in $script:ResProxies) { if ($null -ne $selfObj -and [object]::ReferenceEquals($it, $selfObj)) { continue }; if ($it.Name -eq $n) { $dup = $true; break } } }
        if (-not $dup) { return $n }
        $n = "$base-$k"; $k++
    }
}
function Is-ProxyNameTaken([string]$name, $selfCombo, [string]$allowName) {
    # 出口代理名就是 config.yaml 里 proxies 条目的名字, 不能和高速节点名 / 住宅 IP 名 / 其它端口的出口名撞名
    # 例外: 单独模式下出口名等于它自己源代理的名字是正常的 (监听直接指向那条源代理), 由 $allowName 放行
    if ($allowName -ne '' -and $name -eq $allowName) { return $false }
    foreach ($it in $script:FastNodes) { if ($it.Name -eq $name) { return $true } }
    foreach ($it in $script:ResProxies) { if ($it.Name -eq $name) { return $true } }
    foreach ($o in $script:Combos) {
        if ($null -ne $selfCombo -and [object]::ReferenceEquals($o, $selfCombo)) { continue }
        if ($o.ProxyName -eq $name) { return $true }
    }
    return $false
}
function Make-UniqueProxyName([string]$name, $selfCombo, [string]$allowName) {
    $n = $name; $k = 2
    while (Is-ProxyNameTaken $n $selfCombo $allowName) { $n = "$name-$k"; $k++ }
    return $n
}
function Show-RenameDialog([string]$title, [string]$oldName) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $title; $dlg.Size = New-Object System.Drawing.Size(440, 168)
    $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.Font = $script:FontNormal
    $lb = New-Object System.Windows.Forms.Label
    $lb.Text = '输入新名称（留空或取消则不改）：'; $lb.Location = New-Object System.Drawing.Point(12, 12)
    $lb.Size = New-Object System.Drawing.Size(400, 22); [void]$dlg.Controls.Add($lb)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = $oldName; $tb.Location = New-Object System.Drawing.Point(12, 40)
    $tb.Size = New-Object System.Drawing.Size(400, 26); $tb.SelectAll(); [void]$dlg.Controls.Add($tb)
    $bok = New-Object System.Windows.Forms.Button
    $bok.Text = '确定'; $bok.Location = New-Object System.Drawing.Point(216, 82)
    $bok.Size = New-Object System.Drawing.Size(90, 30); $bok.DialogResult = 'OK'; [void]$dlg.Controls.Add($bok)
    $bcancel = New-Object System.Windows.Forms.Button
    $bcancel.Text = '取消'; $bcancel.Location = New-Object System.Drawing.Point(322, 82)
    $bcancel.Size = New-Object System.Drawing.Size(90, 30); $bcancel.DialogResult = 'Cancel'; [void]$dlg.Controls.Add($bcancel)
    $dlg.AcceptButton = $bok; $dlg.CancelButton = $bcancel
    if ($dlg.ShowDialog() -ne 'OK') { return $null }
    $v = $tb.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($v)) { return $null }
    return $v
}
function Show-ComboEditDialog($combo) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = '修改端口（组合 / 单独都可改）'; $dlg.Size = New-Object System.Drawing.Size(540, 404)
    $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.Font = $script:FontNormal
    $kind0 = 'combo'; if ($combo.PSObject.Properties['Kind'] -and $combo.Kind) { $kind0 = [string]$combo.Kind }
    [void](New-Lbl $dlg '端口类型：' 12 12 90 $true)
    $cmbKind = New-Object System.Windows.Forms.ComboBox
    $cmbKind.Location = New-Object System.Drawing.Point(102, 10); $cmbKind.Size = New-Object System.Drawing.Size(410, 26)
    $cmbKind.DropDownStyle = 'DropDownList'
    [void]$cmbKind.Items.Add('组合：高速节点 + 住宅 IP')
    [void]$cmbKind.Items.Add('单独：仅高速节点')
    [void]$cmbKind.Items.Add('单独：仅住宅 IP')
    $cmbKind.SelectedIndex = 0; if ($kind0 -eq 'fast-solo') { $cmbKind.SelectedIndex = 1 }; if ($kind0 -eq 'res-solo') { $cmbKind.SelectedIndex = 2 }
    [void]$dlg.Controls.Add($cmbKind)
    [void](New-Lbl $dlg '高速节点（入口）：' 12 52 150 $true)
    $cmbF = New-Object System.Windows.Forms.ComboBox
    $cmbF.Location = New-Object System.Drawing.Point(12, 78); $cmbF.Size = New-Object System.Drawing.Size(500, 26)
    $cmbF.DropDownStyle = 'DropDownList'
    foreach ($n in $script:FastNodes) { [void]$cmbF.Items.Add($n.Name) }
    if ($combo.FastName -and $cmbF.Items.Contains([string]$combo.FastName)) { $cmbF.SelectedItem = [string]$combo.FastName } elseif ($cmbF.Items.Count -gt 0) { $cmbF.SelectedIndex = 0 }
    [void]$dlg.Controls.Add($cmbF)
    [void](New-Lbl $dlg '住宅 IP（出口）：' 12 114 150 $true)
    $cmbR = New-Object System.Windows.Forms.ComboBox
    $cmbR.Location = New-Object System.Drawing.Point(12, 140); $cmbR.Size = New-Object System.Drawing.Size(500, 26)
    $cmbR.DropDownStyle = 'DropDownList'
    foreach ($n in $script:ResProxies) { [void]$cmbR.Items.Add($n.Name) }
    if ($combo.ResName -and $cmbR.Items.Contains([string]$combo.ResName)) { $cmbR.SelectedItem = [string]$combo.ResName } elseif ($cmbR.Items.Count -gt 0) { $cmbR.SelectedIndex = 0 }
    [void]$dlg.Controls.Add($cmbR)
    [void](New-Lbl $dlg '监听端口：' 12 176 90 $true)
    $tbPort = New-Object System.Windows.Forms.TextBox
    $tbPort.Text = [string]$combo.Port; $tbPort.Location = New-Object System.Drawing.Point(102, 174); $tbPort.Size = New-Object System.Drawing.Size(120, 26)
    [void]$dlg.Controls.Add($tbPort)
    [void](New-Lbl $dlg '出口代理名（自定义）：' 12 208 170 $true)
    $tbProxy = New-Object System.Windows.Forms.TextBox
    $tbProxy.Text = [string]$combo.ProxyName; $tbProxy.Location = New-Object System.Drawing.Point(12, 234); $tbProxy.Size = New-Object System.Drawing.Size(500, 26)
    [void]$dlg.Controls.Add($tbProxy)
    [void](New-Lbl $dlg '这个名字会同步写进 config.yaml 的 proxies 条目、listeners 的 proxy 和 proxy-groups；留空则按规则自动生成。单独模式填别的名会自动生成一份同配置的改名副本。' 12 266 500 $false 36)
    [void](New-Lbl $dlg '被淘汰的节点 / 住宅 IP 直接在这里换成新的就行，不用删掉重加；监听器名不变。' 12 304 500 $false 22)
    $updateMode = {
        $mi = 0; if ($null -ne $cmbKind.SelectedIndex) { $mi = $cmbKind.SelectedIndex }
        if ($mi -eq 1) { $cmbF.Enabled = $true; $cmbR.Enabled = $false }
        elseif ($mi -eq 2) { $cmbF.Enabled = $false; $cmbR.Enabled = $true }
        else { $cmbF.Enabled = $true; $cmbR.Enabled = $true }
    }
    $cmbKind.Add_SelectedIndexChanged($updateMode)
    & $updateMode
    $bok = New-Object System.Windows.Forms.Button
    $bok.Text = '保存修改'; $bok.Location = New-Object System.Drawing.Point(316, 330); $bok.Size = New-Object System.Drawing.Size(90, 30)
    [void]$dlg.Controls.Add($bok)
    $bcancel = New-Object System.Windows.Forms.Button
    $bcancel.Text = '取消'; $bcancel.Location = New-Object System.Drawing.Point(422, 330); $bcancel.Size = New-Object System.Drawing.Size(90, 30)
    $bcancel.DialogResult = 'Cancel'; [void]$dlg.Controls.Add($bcancel)
    $dlg.CancelButton = $bcancel
    $bok.Add_Click({
        $mi = 0; if ($null -ne $cmbKind.SelectedIndex) { $mi = $cmbKind.SelectedIndex }
        $kind = 'combo'; if ($mi -eq 1) { $kind = 'fast-solo' }; if ($mi -eq 2) { $kind = 'res-solo' }
        $port = 0
        if (-not [int]::TryParse($tbPort.Text, [ref]$port) -or $port -lt 1024 -or $port -gt 65535) {
            [System.Windows.Forms.MessageBox]::Show('端口不对，填 1024-65535 的数字', '修改端口', 'OK', 'Warning') | Out-Null; return
        }
        foreach ($o in $script:Combos) {
            if ([object]::ReferenceEquals($o, $combo)) { continue }
            if ([int]$o.Port -eq $port) { [System.Windows.Forms.MessageBox]::Show("端口 $port 已被另一个端口占用，换一个空闲端口再保存", '修改端口', 'OK', 'Warning') | Out-Null; return }
        }
        $fastName = ''; $resName = ''
        if ($kind -eq 'combo' -or $kind -eq 'fast-solo') {
            if ($null -eq $cmbF.SelectedItem) { [System.Windows.Forms.MessageBox]::Show('还没选高速节点（列表为空时先去第 1 页转换）', '修改端口', 'OK', 'Warning') | Out-Null; return }
            $fastName = $cmbF.SelectedItem.ToString()
        }
        if ($kind -eq 'combo' -or $kind -eq 'res-solo') {
            if ($null -eq $cmbR.SelectedItem) { [System.Windows.Forms.MessageBox]::Show('还没选住宅 IP（列表为空时先去第 2 页转换）', '修改端口', 'OK', 'Warning') | Out-Null; return }
            $resName = $cmbR.SelectedItem.ToString()
        }
        $proxyName = $tbProxy.Text.Trim()
        if ($proxyName -ne '') {
            $allowName = ''; if ($kind -eq 'fast-solo') { $allowName = $fastName }; if ($kind -eq 'res-solo') { $allowName = $resName }
            if (Is-ProxyNameTaken $proxyName $combo $allowName) { [System.Windows.Forms.MessageBox]::Show("出口代理名「$proxyName」已被其它节点 / 住宅 IP / 端口占用，换一个名字再保存", '修改端口', 'OK', 'Warning') | Out-Null; return }
        }
        $dlg.Tag = [PSCustomObject]@{ Kind = $kind; FastName = $fastName; ResName = $resName; Port = $port; ProxyName = $proxyName }
        $dlg.DialogResult = 'OK'; $dlg.Close()
    })
    if ($dlg.ShowDialog() -ne 'OK') { return $null }
    return $dlg.Tag
}
function Split-InputLinks([string]$text, [bool]$nodeMode) {
    # 粘贴时被硬换行拆断的长链接: 不像新一条开头的行拼回上一条
    $out = New-Object System.Collections.ArrayList
    foreach ($raw in ($text -split "`r?`n")) {
        $line = $raw.Trim()
        if ($line -eq '') { continue }
        $isStart = $false
        if ($nodeMode) {
            if ($line -match '^(vmess|vless|trojan|ss|hysteria2|hy2|tuic|socks5|socks|https?)://') { $isStart = $true }
        } else {
            if ($line -match '^(vmess|vless|trojan|ss|socks5|socks|https?)://') { $isStart = $true }
            elseif ($line -match '^[^:\s]+:\d+') { $isStart = $true }
            elseif ($line -match '^[^@\s]+@[^@\s]+:\d+') { $isStart = $true }
        }
        if ($isStart -or $out.Count -eq 0) { [void]$out.Add($line) }
        else { $out[$out.Count - 1] = $out[$out.Count - 1] + $line }
    }
    return $out
}
# ---------------- 节点链接解析 (注意: 不能用 $host, 那是只读自动变量 $Host) ----------------
function Parse-Vless([string]$link) {
    $u = [Uri]$link
    $name = UrlDec $u.Fragment.TrimStart('#')
    $srv = $u.Host; $port = $u.Port
    if ($port -le 0) { $port = 443 }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "vless-$srv-$port" }
    $q = Get-QP $u.Query
    $net = 'tcp'; if ($q.ContainsKey('type')) { $net = $q['type'] }
    $sec = ''; if ($q.ContainsKey('security')) { $sec = $q['security'] }
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: vless")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    [void]$L.Add("    uuid: $($u.UserInfo)")
    [void]$L.Add("    udp: true")
    [void]$L.Add("    network: $net")
    if ($sec -eq 'tls' -or $sec -eq 'reality') { [void]$L.Add("    tls: true") }
    $sni = ''; if ($q.ContainsKey('sni')) { $sni = $q['sni'] } elseif ($q.ContainsKey('servername')) { $sni = $q['servername'] }
    if ($sni -ne '') { [void]$L.Add("    servername: $(QY $sni)") }
    if ($q.ContainsKey('flow') -and $q['flow'] -ne '') { [void]$L.Add("    flow: $($q['flow'])") }
    if ($q.ContainsKey('fp') -and $q['fp'] -ne '') { [void]$L.Add("    client-fingerprint: $($q['fp'])") }
    if ($q.ContainsKey('allowinsecure') -and ($q['allowinsecure'] -eq '1' -or $q['allowinsecure'] -eq 'true')) { [void]$L.Add("    skip-cert-verify: true") }
    if ($q.ContainsKey('encryption') -and $q['encryption'] -ne '' -and $q['encryption'] -ne 'none') { [void]$L.Add("    encryption: $($q['encryption'])") }
    if ($sec -eq 'reality') {
        [void]$L.Add("    reality-opts:")
        if ($q.ContainsKey('pbk')) { [void]$L.Add("      public-key: $($q['pbk'])") }
        if ($q.ContainsKey('sid')) { [void]$L.Add("      short-id: $(QY $q['sid'])") }
    }
    if ($net -eq 'ws') {
        [void]$L.Add("    ws-opts:")
        $p = '/'; if ($q.ContainsKey('path')) { $p = $q['path'] }
        [void]$L.Add("      path: $(QY $p)")
        if ($q.ContainsKey('host') -and $q['host'] -ne '') {
            [void]$L.Add("      headers:")
            [void]$L.Add("        Host: $(QY $q['host'])")
        }
    }
    if ($net -eq 'grpc' -and $q.ContainsKey('servicename')) {
        [void]$L.Add("    grpc-opts:")
        [void]$L.Add("      grpc-service-name: $(QY $q['servicename'])")
    }
    return New-ProxyObj $name 'vless' "$srv`:$port" ($L -join "`r`n")
}
function Parse-Vmess([string]$link) {
    $raw = $link.Substring(8).Trim()
    $hash = $raw.IndexOf('#'); if ($hash -ge 0) { $raw = $raw.Substring(0, $hash) }
    $j = Fix-B64 $raw | ConvertFrom-Json
    $name = $j.ps; $srv = $j.add; $port = [int]$j.port
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "vmess-$srv-$port" }
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: vmess")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    [void]$L.Add("    uuid: $($j.id)")
    $aid = 0; if ($j.aid) { $aid = [int]$j.aid }
    [void]$L.Add("    alterId: $aid")
    $cipher = 'auto'; if ($j.scy) { $cipher = $j.scy }
    [void]$L.Add("    cipher: $cipher")
    [void]$L.Add("    udp: true")
    $net = 'tcp'; if ($j.net) { $net = $j.net }
    [void]$L.Add("    network: $net")
    if ($j.tls -eq 'tls') { [void]$L.Add("    tls: true") }
    if ($j.sni) { [void]$L.Add("    servername: $(QY $j.sni)") }
    if ($net -eq 'ws') {
        [void]$L.Add("    ws-opts:")
        $p = '/'; if ($j.path) { $p = $j.path }
        [void]$L.Add("      path: $(QY $p)")
        $wsHost = $j.host
        if ($wsHost) {
            [void]$L.Add("      headers:")
            [void]$L.Add("        Host: $(QY $wsHost)")
        }
    }
    return New-ProxyObj $name 'vmess' "$srv`:$port" ($L -join "`r`n")
}
function Parse-Trojan([string]$link) {
    $u = [Uri]$link
    $name = UrlDec $u.Fragment.TrimStart('#')
    $srv = $u.Host; $port = $u.Port; if ($port -le 0) { $port = 443 }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "trojan-$srv-$port" }
    $q = Get-QP $u.Query
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: trojan")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    [void]$L.Add("    password: $(QY (UrlDec $u.UserInfo))")
    [void]$L.Add("    udp: true")
    if ($q.ContainsKey('sni') -and $q['sni'] -ne '') { [void]$L.Add("    sni: $(QY $q['sni'])") }
    if ($q.ContainsKey('allowinsecure') -and $q['allowinsecure'] -eq '1') { [void]$L.Add("    skip-cert-verify: true") }
    return New-ProxyObj $name 'trojan' "$srv`:$port" ($L -join "`r`n")
}
function Parse-SS([string]$link) {
    $body = $link.Substring(5).Trim()
    $name = ''
    $hi = $body.IndexOf('#')
    if ($hi -ge 0) { $name = UrlDec $body.Substring($hi + 1); $body = $body.Substring(0, $hi) }
    $qi = $body.IndexOf('?'); if ($qi -ge 0) { $body = $body.Substring(0, $qi) }
    $method = ''; $pass = ''; $srv = ''; $port = 0
    if ($body.Contains('@')) {
        $at = $body.LastIndexOf('@')
        $ui = $body.Substring(0, $at); $hp = $body.Substring($at + 1)
        if ($ui.Contains(':')) {
            $ci = $ui.IndexOf(':'); $method = UrlDec $ui.Substring(0, $ci); $pass = UrlDec $ui.Substring($ci + 1)
        } else {
            $dec = Fix-B64 $ui
            $ci = $dec.IndexOf(':'); $method = $dec.Substring(0, $ci); $pass = $dec.Substring($ci + 1)
        }
        $ci2 = $hp.LastIndexOf(':'); $srv = $hp.Substring(0, $ci2); $port = [int]$hp.Substring($ci2 + 1)
    } else {
        $dec = Fix-B64 $body
        $at = $dec.LastIndexOf('@')
        $ui = $dec.Substring(0, $at); $hp = $dec.Substring($at + 1)
        $ci = $ui.IndexOf(':'); $method = $ui.Substring(0, $ci); $pass = $ui.Substring($ci + 1)
        $ci2 = $hp.LastIndexOf(':'); $srv = $hp.Substring(0, $ci2); $port = [int]$hp.Substring($ci2 + 1)
    }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "ss-$srv-$port" }
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: ss")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    [void]$L.Add("    cipher: $method")
    [void]$L.Add("    password: $(QY $pass)")
    [void]$L.Add("    udp: true")
    return New-ProxyObj $name 'ss' "$srv`:$port" ($L -join "`r`n")
}
function Parse-Hysteria2([string]$link) {
    $u = [Uri]$link
    $name = UrlDec $u.Fragment.TrimStart('#')
    $srv = $u.Host; $port = $u.Port; if ($port -le 0) { $port = 443 }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "hy2-$srv-$port" }
    $q = Get-QP $u.Query
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: hysteria2")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    [void]$L.Add("    password: $(QY (UrlDec $u.UserInfo))")
    if ($q.ContainsKey('sni') -and $q['sni'] -ne '') { [void]$L.Add("    sni: $(QY $q['sni'])") }
    if ($q.ContainsKey('insecure') -and $q['insecure'] -eq '1') { [void]$L.Add("    skip-cert-verify: true") }
    if ($q.ContainsKey('alpn') -and $q['alpn'] -ne '') { [void]$L.Add("    alpn:"); [void]$L.Add("      - $($q['alpn'])") }
    return New-ProxyObj $name 'hysteria2' "$srv`:$port" ($L -join "`r`n")
}
function Parse-Tuic([string]$link) {
    $u = [Uri]$link
    $name = UrlDec $u.Fragment.TrimStart('#')
    $srv = $u.Host; $port = $u.Port; if ($port -le 0) { $port = 443 }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "tuic-$srv-$port" }
    $q = Get-QP $u.Query
    $ui = UrlDec $u.UserInfo
    $uuid = $ui; $pass = ''
    $ci = $ui.IndexOf(':'); if ($ci -ge 0) { $uuid = $ui.Substring(0, $ci); $pass = $ui.Substring($ci + 1) }
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: tuic")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    [void]$L.Add("    uuid: $uuid")
    [void]$L.Add("    password: $(QY $pass)")
    if ($q.ContainsKey('sni') -and $q['sni'] -ne '') { [void]$L.Add("    sni: $(QY $q['sni'])") }
    if ($q.ContainsKey('alpn') -and $q['alpn'] -ne '') { [void]$L.Add("    alpn:"); [void]$L.Add("      - $($q['alpn'])") }
    if ($q.ContainsKey('congestion_control') -and $q['congestion_control'] -ne '') { [void]$L.Add("    congestion-controller: $($q['congestion_control'])") }
    return New-ProxyObj $name 'tuic' "$srv`:$port" ($L -join "`r`n")
}
function Parse-NodeLink([string]$link) {
    $t = $link.Trim()
    $low = $t.ToLower()
    if ($low.StartsWith('vless://')) { return Parse-Vless $t }
    if ($low.StartsWith('vmess://')) { return Parse-Vmess $t }
    if ($low.StartsWith('trojan://')) { return Parse-Trojan $t }
    if ($low.StartsWith('ss://')) { return Parse-SS $t }
    if ($low.StartsWith('hysteria2://') -or $low.StartsWith('hy2://')) {
        if ($low.StartsWith('hy2://')) { $t = 'hysteria2://' + $t.Substring(6) }
        return Parse-Hysteria2 $t
    }
    if ($low.StartsWith('tuic://')) { return Parse-Tuic $t }
    if ($low.StartsWith('socks5://') -or $low.StartsWith('http://') -or $low.StartsWith('https://')) {
        throw '这是代理链接, 请到第二个页签「代理链接转换器」里转'
    }
    throw '认不出这个协议, 节点转换器只认 vmess/vless/trojan/ss/hysteria2/tuic 链接'
}
# ---------------- 代理链接解析 ----------------
function Build-ResYaml([string]$name, [string]$type, [string]$srv, [int]$port, [string]$user, [string]$pass) {
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add("  - name: $(QY $name)")
    [void]$L.Add("    type: $type")
    [void]$L.Add("    server: $srv")
    [void]$L.Add("    port: $port")
    if ($user -ne '') { [void]$L.Add("    username: $(QY $user)") }
    if ($pass -ne '') { [void]$L.Add("    password: $(QY $pass)") }
    [void]$L.Add("    udp: true")
    return ($L -join "`r`n")
}
function Parse-ProxyLink([string]$link, [string]$defaultType) {
    $t = $link.Trim()
    $name = ''
    $hi = $t.IndexOf('#')
    if ($hi -ge 0) { $name = UrlDec $t.Substring($hi + 1); $t = $t.Substring(0, $hi) }
    $low = $t.ToLower()
    if ($low.StartsWith('vmess://') -or $low.StartsWith('vless://') -or $low.StartsWith('trojan://') -or $low.StartsWith('ss://')) {
        throw '这是节点链接, 请到第一个页签「节点转换器」里转'
    }
    $type = $defaultType; $srv = ''; $port = 0; $user = ''; $pass = ''
    if ($low.StartsWith('socks5://') -or $low.StartsWith('socks://') -or $low.StartsWith('http://') -or $low.StartsWith('https://')) {
        $u = [Uri]$t
        if ($low.StartsWith('socks')) { $type = 'socks5' } else { $type = 'http' }
        $srv = $u.Host; $port = $u.Port
        if ($port -le 0) { if ($type -eq 'socks5') { $port = 1080 } else { $port = 80 } }
        $ui = UrlDec $u.UserInfo
        if ($ui -ne '') {
            $ci = $ui.IndexOf(':')
            if ($ci -ge 0) { $user = $ui.Substring(0, $ci); $pass = $ui.Substring($ci + 1) } else { $user = $ui }
        }
    } elseif ($t.Contains('@')) {
        $at = $t.LastIndexOf('@')
        $ui = $t.Substring(0, $at); $hp = $t.Substring($at + 1)
        $ci = $ui.IndexOf(':')
        if ($ci -ge 0) { $user = $ui.Substring(0, $ci); $pass = $ui.Substring($ci + 1) } else { $user = $ui }
        $ci2 = $hp.LastIndexOf(':'); $srv = $hp.Substring(0, $ci2); $port = [int]$hp.Substring($ci2 + 1)
    } else {
        $parts = $t.Split(':')
        if ($parts.Count -eq 2) {
            $srv = $parts[0]; $port = [int]$parts[1]
        } elseif ($parts.Count -ge 4) {
            $srv = $parts[0]; $port = [int]$parts[1]; $user = $parts[2]
            $pass = ($parts[3..($parts.Count - 1)] -join ':')
        } else {
            throw '格式不对: 要 host:port 或 host:port:用户名:密码'
        }
    }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "住宅-$srv-$port" }
    $yaml = Build-ResYaml $name $type $srv $port $user $pass
    return New-ProxyObj $name $type "$srv`:$port" $yaml
}
# ---------------- 加载 config.yaml: 轻量 YAML 解析 ----------------
function Get-YamlVal([string]$s) {
    if ($null -eq $s) { return '' }
    $t = $s.Trim()
    if ($t.Length -ge 2) {
        if (($t.StartsWith('"') -and $t.EndsWith('"')) -or ($t.StartsWith("'") -and $t.EndsWith("'"))) { $t = $t.Substring(1, $t.Length - 2) }
    }
    $ci = $t.IndexOf(' #'); if ($ci -ge 0) { $t = $t.Substring(0, $ci).Trim() }
    return $t
}
function Get-DialerOfYaml([string]$yaml) {
    if ([string]::IsNullOrEmpty($yaml)) { return '' }
    foreach ($ln in ($yaml -split "`r`n")) {
        if ($ln -match '^\s*dialer-proxy:\s*(.+?)\s*$') { return (Get-YamlVal $Matches[1]) }
    }
    return ''
}
function Find-ProxyByName($list, [string]$name) {
    foreach ($it in $list) { if ($it.Name -eq $name) { return $it } }
    return $null
}
function Name-ExistsAnywhere([string]$name) {
    if ($null -ne (Find-ProxyByName $script:FastNodes $name)) { return $true }
    if ($null -ne (Find-ProxyByName $script:ResProxies $name)) { return $true }
    return $false
}
function Finish-ProxyEntry($cur) {
    if ($null -eq $cur -or $cur.Lines.Count -eq 0) { return $null }
    $first = [string]$cur.Lines[0]
    $baseIndent = $first.Length - $first.TrimStart().Length
    $name = $cur.Name; $type = ''; $srv = ''; $port = 0; $dialer = ''; $yaml = ''
    if ($first.IndexOf([char]123) -ge 0) {
        if ($first -match 'type:\s*([^,\s]+)') { $type = (Get-YamlVal $Matches[1]).TrimEnd([char]125) }
        if ($first -match 'server:\s*([^,\s]+)') { $srv = (Get-YamlVal $Matches[1]).TrimEnd([char]125) }
        if ($first -match 'port:\s*(\d+)') { $port = [int]$Matches[1] }
        if ($first -match 'dialer-proxy:\s*([^,\s]+)') { $dialer = (Get-YamlVal $Matches[1]).TrimEnd([char]125) }
        $content = $first.TrimStart()
        if ($content.StartsWith('-')) { $content = $content.Substring(1).TrimStart() }
        $yaml = '  - ' + $content
    } else {
        foreach ($ln in $cur.Lines) {
            if ($type -eq '' -and $ln -match '^\s*-?\s*type:\s*(.+?)\s*$') { $type = Get-YamlVal $Matches[1] }
            if ($srv -eq '' -and $ln -match '^\s*-?\s*server:\s*(.+?)\s*$') { $srv = Get-YamlVal $Matches[1] }
            if ($port -eq 0 -and $ln -match '^\s*-?\s*port:\s*(\d+)') { $port = [int]$Matches[1] }
            if ($dialer -eq '' -and $ln -match '^\s*-?\s*dialer-proxy:\s*(.+?)\s*$') { $dialer = Get-YamlVal $Matches[1] }
        }
        $out = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $cur.Lines.Count; $i++) {
            $ln = [string]$cur.Lines[$i]
            if ($ln.Trim() -eq '') { continue }
            $ind = $ln.Length - $ln.TrimStart().Length
            $content = $ln.TrimStart()
            if ($i -eq 0) {
                if ($content.StartsWith('-')) { $content = $content.Substring(1).TrimStart() }
                [void]$out.Add('  - ' + $content)
            } else {
                $rel = $ind - ($baseIndent + 2); if ($rel -lt 0) { $rel = 0 }
                [void]$out.Add(('    ' + (' ' * $rel) + $content))
            }
        }
        $yaml = ($out -join "`r`n")
    }
    if ([string]::IsNullOrWhiteSpace($name)) { return $null }
    $addr = ''; if ($srv -ne '') { $addr = "$srv`:$port" }
    return [PSCustomObject]@{ Name = $name; Proto = $type; Addr = $addr; Yaml = $yaml; Dialer = $dialer }
}
function Finish-ListenerEntry($cur) {
    if ($null -eq $cur -or $cur.Lines.Count -eq 0) { return $null }
    $port = 0; $proxy = ''
    foreach ($ln in $cur.Lines) {
        if ($port -eq 0 -and $ln -match '^\s*-?\s*port:\s*(\d+)') { $port = [int]$Matches[1] }
        if ($proxy -eq '' -and $ln -match '^\s*-?\s*proxy:\s*(.+?)\s*$') { $proxy = Get-YamlVal $Matches[1] }
    }
    if ([string]::IsNullOrWhiteSpace($cur.Name)) { return $null }
    return [PSCustomObject]@{ Name = $cur.Name; Port = $port; Proxy = $proxy }
}
function Parse-MihomoConfig([string]$path) {
    $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    if ($null -eq $raw) { $raw = '' }
    $proxies = New-Object System.Collections.ArrayList
    $listeners = New-Object System.Collections.ArrayList
    $section = ''; $cur = $null; $curKind = ''
    foreach ($line in ($raw -split "`r?`n")) {
        if ($line -match '^([A-Za-z][A-Za-z0-9\-]*)\s*:') {
            $key = $Matches[1]
            if ($null -ne $cur) {
                if ($curKind -eq 'proxy') { $o = Finish-ProxyEntry $cur; if ($null -ne $o) { [void]$proxies.Add($o) } }
                else { $o = Finish-ListenerEntry $cur; if ($null -ne $o) { [void]$listeners.Add($o) } }
                $cur = $null
            }
            $section = $key
            continue
        }
        if ($section -ne 'proxies' -and $section -ne 'listeners') { continue }
        $trim = $line.TrimStart()
        $isEntry = $false; $entryName = ''
        if ($trim -match '^-\s+name:\s*(.+?)\s*$') { $isEntry = $true; $entryName = Get-YamlVal $Matches[1] }
        elseif ($trim -match '^-\s' -and $trim.IndexOf([char]123) -ge 0) {
            $isEntry = $true
            if ($trim -match 'name:\s*([^,\s]+)') { $entryName = (Get-YamlVal $Matches[1]).TrimEnd([char]125) }
        }
        if ($isEntry) {
            if ($null -ne $cur) {
                if ($curKind -eq 'proxy') { $o = Finish-ProxyEntry $cur; if ($null -ne $o) { [void]$proxies.Add($o) } }
                else { $o = Finish-ListenerEntry $cur; if ($null -ne $o) { [void]$listeners.Add($o) } }
            }
            $curKind = 'proxy'; if ($section -eq 'listeners') { $curKind = 'listener' }
            $cur = [PSCustomObject]@{ Name = $entryName; Lines = (New-Object System.Collections.ArrayList) }
            [void]$cur.Lines.Add($line)
        } elseif ($null -ne $cur -and $trim -ne '') {
            [void]$cur.Lines.Add($line)
        }
    }
    if ($null -ne $cur) {
        if ($curKind -eq 'proxy') { $o = Finish-ProxyEntry $cur; if ($null -ne $o) { [void]$proxies.Add($o) } }
        else { $o = Finish-ListenerEntry $cur; if ($null -ne $o) { [void]$listeners.Add($o) } }
    }
    return [PSCustomObject]@{ Proxies = $proxies; Listeners = $listeners; Raw = $raw }
}
# ---------------- 组合与配置生成 ----------------
function Get-NextPort() {
    $usedPorts = @{}
    foreach ($c in $script:Combos) { try { $usedPorts[[int]$c.Port] = $true } catch {} }
    $p = 11801
    while ($usedPorts.ContainsKey($p)) { $p++ }
    return $p
}
function Get-NextListenerName() {
    $usedNames = @{}
    $maxN = 0
    foreach ($c in $script:Combos) {
        if ($c.Listener) { $usedNames[[string]$c.Listener] = $true }
        if ([string]$c.Listener -match '^p(\d+)$') { $n = [int]$Matches[1]; if ($n -gt $maxN) { $maxN = $n } }
    }
    $k = $maxN + 1
    while ($usedNames.ContainsKey("p$k")) { $k++ }
    return "p$k"
}
function Repair-ComboPorts([string]$where) {
    $usedPorts = @{}
    $usedNames = @{}
    $fixed = 0
    foreach ($c in $script:Combos) {
        $cp = 0; try { $cp = [int]$c.Port } catch { $cp = 0 }
        if ($cp -lt 1024 -or $cp -gt 65535 -or $usedPorts.ContainsKey($cp)) {
            $np = 11801; while ($usedPorts.ContainsKey($np)) { $np++ }
            Log-Warn "端口修复（$where）：$($c.Listener) / $($c.ProxyName) 的端口 $cp 重复或无效，已自动改到 $np"
            $c.Port = $np; $cp = $np; $fixed++
        }
        $usedPorts[$cp] = $true
        $ln = [string]$c.Listener
        if ([string]::IsNullOrWhiteSpace($ln) -or $usedNames.ContainsKey($ln)) {
            $k = 1; while ($usedNames.ContainsKey("p$k")) { $k++ }
            $nn = "p$k"
            Log-Warn "端口修复（$where）：监听器名 $ln 重复或为空，已自动改名为 $nn"
            $c.Listener = $nn; $ln = $nn; $fixed++
        }
        $usedNames[$ln] = $true
    }
    if ($fixed -gt 0) { Log-Warn "端口修复（$where）：共修复 $fixed 处，保证每个监听端口和监听器名都不重复" }
    return $fixed
}
function Make-ViaYaml($resObj, [string]$viaName, [string]$fastName) {
    $lines = $resObj.Yaml -split "`r`n"
    $out = New-Object System.Collections.ArrayList
    foreach ($ln in $lines) {
        if ($ln -match '^\s*dialer-proxy:') { continue }
        if ($ln -match '^\s*-\s*name:') { [void]$out.Add("  - name: $(QY $viaName)") }
        else { [void]$out.Add($ln) }
    }
    [void]$out.Add("    dialer-proxy: $(QY $fastName)")
    return ($out -join "`r`n")
}
function Build-Config() {
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add('# 由 Mihomo 住宅组合工具生成')
    [void]$L.Add('mode: rule')
    [void]$L.Add('log-level: info')
    [void]$L.Add('allow-lan: false')
    [void]$L.Add('ipv6: false')
    [void]$L.Add('')
    [void]$L.Add('dns:')
    [void]$L.Add('  enable: true')
    [void]$L.Add('  nameserver:')
    [void]$L.Add('    - 8.8.8.8')
    [void]$L.Add('    - 1.1.1.1')
    [void]$L.Add('')
    [void]$L.Add('proxies:')
    foreach ($n in $script:FastNodes) { [void]$L.Add($n.Yaml) }
    $addedSoloCopy = @{}
    foreach ($c in $script:Combos) {
        $kind = 'combo'; if ($c.PSObject.Properties['Kind'] -and $c.Kind) { $kind = [string]$c.Kind }
        if ($kind -eq 'fast-solo') {
            # 单独高速端口用了自定义出口名时, 再补一份改了名的同配置副本, 监听的 proxy 才指得到
            if ($c.ProxyName -and $c.ProxyName -ne $c.FastName -and -not $addedSoloCopy.ContainsKey([string]$c.ProxyName)) {
                $fastObj = $null
                foreach ($n in $script:FastNodes) { if ($n.Name -eq $c.FastName) { $fastObj = $n; break } }
                if ($null -ne $fastObj) { $addedSoloCopy[[string]$c.ProxyName] = $true; [void]$L.Add((Rename-YamlName $fastObj.Yaml $c.ProxyName)) }
            }
            continue
        }
        $resObj = $null
        foreach ($r in $script:ResProxies) { if ($r.Name -eq $c.ResName) { $resObj = $r; break } }
        if ($null -eq $resObj) { continue }
        if ($kind -eq 'res-solo') {
            if (-not $addedSoloCopy.ContainsKey([string]$c.ProxyName)) {
                $addedSoloCopy[[string]$c.ProxyName] = $true
                if ($c.ProxyName -and $c.ProxyName -ne $resObj.Name) { [void]$L.Add((Rename-YamlName $resObj.Yaml $c.ProxyName)) }
                else { [void]$L.Add($resObj.Yaml) }
            }
        } else {
            [void]$L.Add((Make-ViaYaml $resObj $c.ProxyName $c.FastName))
        }
    }
    [void]$L.Add('')
    [void]$L.Add('proxy-groups:')
    [void]$L.Add('  - name: PROXY')
    [void]$L.Add('    type: select')
    [void]$L.Add('    proxies:')
    $groupSeen = @{}
    foreach ($c in $script:Combos) {
        if ($c.ProxyName -and -not $groupSeen.ContainsKey([string]$c.ProxyName)) { $groupSeen[[string]$c.ProxyName] = $true; [void]$L.Add("      - $(QY $c.ProxyName)") }
    }
    foreach ($n in $script:FastNodes) {
        if (-not $groupSeen.ContainsKey([string]$n.Name)) { $groupSeen[[string]$n.Name] = $true; [void]$L.Add("      - $(QY $n.Name)") }
    }
    foreach ($r in $script:ResProxies) {
        $isSolo = $false
        foreach ($c in $script:Combos) { $k2 = 'combo'; if ($c.PSObject.Properties['Kind'] -and $c.Kind) { $k2 = [string]$c.Kind }; if ($k2 -eq 'res-solo' -and $c.ResName -eq $r.Name -and $c.ProxyName -eq $r.Name) { $isSolo = $true; break } }
        if ($isSolo -and -not $groupSeen.ContainsKey([string]$r.Name)) { $groupSeen[[string]$r.Name] = $true; [void]$L.Add("      - $(QY $r.Name)") }
    }
    if ($groupSeen.Count -eq 0) { [void]$L.Add('      - DIRECT') }
    [void]$L.Add('')
    [void]$L.Add('listeners:')
    foreach ($c in $script:Combos) {
        [void]$L.Add("  - name: $($c.Listener)")
        [void]$L.Add('    type: mixed')
        [void]$L.Add("    port: $($c.Port)")
        [void]$L.Add("    proxy: $(QY $c.ProxyName)")
    }
    [void]$L.Add('')
    [void]$L.Add('rules:')
    [void]$L.Add('  - MATCH,PROXY')
    return ($L -join "`r`n")
}
function Write-AtomicText([string]$path, [string]$value, [switch]$CreateOnly) {
    $tmp = "$path.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($tmp, $value, (New-Object Text.UTF8Encoding($false)))
        if (-not $CreateOnly -and [IO.File]::Exists($path)) { [IO.File]::Replace($tmp, $path, [System.Management.Automation.Language.NullString]::Value, $true) }
        else { [IO.File]::Move($tmp, $path) }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}
function Get-LibraryJson {
    return ([ordered]@{ fast=@($script:FastNodes); res=@($script:ResProxies); combos=@($script:Combos) } | ConvertTo-Json -Depth 6)
}
function Set-LibraryJson([string]$json) {
    $data = $json | ConvertFrom-Json
    foreach ($key in @('fast','res','combos')) {
        if ($null -eq $data.PSObject.Properties[$key]) { throw "素材库缺少字段 $key" }
    }
    $script:FastNodes.Clear(); $script:ResProxies.Clear(); $script:Combos.Clear()
    foreach ($n in $data.fast) { if ($n) { [void]$script:FastNodes.Add($n) } }
    foreach ($r in $data.res) { if ($r) { [void]$script:ResProxies.Add($r) } }
    foreach ($c in $data.combos) {
        if (-not $c.PSObject.Properties['Kind']) { $c | Add-Member NoteProperty Kind 'combo' }
        [void]$script:Combos.Add($c)
    }
}
function Get-FileDigest([string]$path) {
    if ([IO.File]::Exists($path)) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($path))).Replace('-','') }
        finally { $sha.Dispose() }
    }
    return ''
}
function Get-TextDigest([string]$value) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($value))).Replace('-','') }
    finally { $sha.Dispose() }
}
function Restore-PendingSave {
    if (-not [IO.File]::Exists($script:PendingFile)) { return }
    $pending = [IO.File]::ReadAllText($script:PendingFile) | ConvertFrom-Json
    $allowed = @((Join-Path $script:BaseDir 'config.yaml'),(Join-Path $script:BaseDir 'tool-config.yaml'))
    if ($pending.target -notin $allowed) { throw '待恢复记录的配置路径无效' }
    $diskData = Get-FileDigest $script:DataFile; $diskConfig = Get-FileDigest $pending.target
    if ($diskData -eq $pending.after -and $diskConfig -eq $pending.afterConfig) {
        Write-AtomicText $script:UndoFile ($pending | ConvertTo-Json -Depth 4)
    } elseif ($diskData -eq $pending.before -and $diskConfig -eq $pending.afterConfig) {
        if ($pending.existed) { Write-AtomicText $pending.target $pending.config }
        elseif ([IO.File]::Exists($pending.target)) { [IO.File]::Delete($pending.target) }
    } elseif ($diskData -ne $pending.before -or $diskConfig -ne $pending.beforeConfig) {
        throw '上次保存中断后文件另有改动。请核对 tool-pending.json 与当前文件。'
    }
    [IO.File]::Delete($script:PendingFile)
    Log-Info '已恢复上次中断的保存'
}
function Get-ConfigBlock([string]$content, [string]$key) {
    return [regex]::Match($content, "(?m)^" + [regex]::Escape($key) + ":[^\r\n]*(?:\r?\n(?:[ \t][^\r\n]*|(?=\r?$)))*")
}
function New-ConfigText {
    $generated = Build-Config
    if (-not [IO.File]::Exists($script:ConfigFile)) { return $generated }
    $content = [IO.File]::ReadAllText($script:ConfigFile)
    if (-not $content.StartsWith('# 由 Mihomo 住宅组合工具生成')) {
        throw [NotSupportedException]::new('当前 YAML 来自外部。')
    }
    # 只替换工具生成的代理、监听器及默认选择组。其余顶层设置原样保留。
    foreach ($key in @('proxies','listeners','proxy-groups')) {
        $block = Get-ConfigBlock $content $key
        if (-not $block.Success) { throw [NotSupportedException]::new("当前 YAML 缺少 $key 区段。") }
        if ($key -eq 'proxy-groups' -and $block.Value.TrimEnd() -notmatch '(?s)^proxy-groups:\s*- name: PROXY\s+type: select\s+proxies:(?:\r?\n      - [^\r\n]+)*$') {
            throw [NotSupportedException]::new('当前 YAML 包含自定义策略组。')
        }
        $replacement = (Get-ConfigBlock $generated $key).Value.TrimEnd()
        $content = $content.Remove($block.Index,$block.Length).Insert($block.Index,$replacement + "`r`n")
    }
    return $content
}
function Test-ConfigFile([string]$path) {
    $exe = $txtRunExe.Text
    if (-not [IO.File]::Exists($exe)) { throw '找不到 Mihomo，请在运行页选择程序。' }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $exe
    $info.Arguments = '-t -d "' + $script:BaseDir + '" -f "' + $path + '"'
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardError = $true; $info.RedirectStandardOutput = $true
    $proc = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $proc.StandardOutput.ReadToEndAsync(); $stderr = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(8000)) { $proc.Kill(); throw '内核校验超时' }
        $message = ($stdout.Result + $stderr.Result).Trim()
        if ($proc.ExitCode -ne 0) { throw "内核校验失败：$message" }
        return $message
    } finally { $proc.Dispose() }
}
function Confirm-SeparateConfig([string]$detail) {
    $prompt = "$detail`r`n`r`n是否将本次修改另存为 tool-config.yaml，并用它作为工具的运行配置？原文件将保留。"
    return [Windows.Forms.MessageBox]::Show($form,$prompt,'另存为工具配置','YesNo','Question') -eq 'Yes'
}
function Save-Change([string]$reason, [string]$restoreConfig, [switch]$Restore, [switch]$RemoveConfig, [switch]$Deletion) {
    $candidate = Join-Path $script:BaseDir ("check-" + [Guid]::NewGuid().ToString('N') + '.yaml')
    $wasWritten = $false
    $prepared = $false
    $previousPath = $script:ConfigFile; $previousDigest = $script:ConfigDigest
    $hadConfig = [IO.File]::Exists($script:ConfigFile)
    try {
        if ((Get-FileDigest $script:DataFile) -ne $script:DataDigest -or (Get-FileDigest $script:ConfigFile) -ne $script:ConfigDigest) {
            throw '磁盘文件已被其他程序修改，请重新打开工具核对后再保存。'
        }
        $oldConfig = ''; if ($hadConfig) { $oldConfig = [IO.File]::ReadAllText($script:ConfigFile) }
        if ($Restore) { $next = $restoreConfig }
        else {
            try { $next = New-ConfigText }
            catch [NotSupportedException] {
                $sidecar = Join-Path $script:BaseDir 'tool-config.yaml'
                if ([IO.File]::Exists($sidecar)) { throw "$($_.Exception.Message) tool-config.yaml 已存在，请先核对该文件。" }
                if (-not (Confirm-SeparateConfig $_.Exception.Message)) { throw '已取消另存' }
                if ([IO.File]::Exists($sidecar)) { throw 'tool-config.yaml 已存在，请重新核对文件。' }
                $script:ConfigFile = $sidecar; $script:ConfigDigest = ''
                $oldConfig = ''; $hadConfig = $false
                $next = Build-Config
            }
        }
        $updateConfig = $Restore -or $previousPath -ne $script:ConfigFile -or $hadConfig -or $script:Combos.Count -gt 0 -or $script:FastNodes.Count -gt 0
        if (-not $RemoveConfig -and $updateConfig -and $next -cne $oldConfig) {
            [IO.File]::WriteAllText($candidate,$next,(New-Object Text.UTF8Encoding($false)))
            [void](Test-ConfigFile $candidate)
        }
        $library = Get-LibraryJson
        $nextDigest = if ($RemoveConfig) { '' } elseif ($updateConfig -and $next -cne $oldConfig) { Get-TextDigest $next } else { $script:ConfigDigest }
        $history = [ordered]@{ library=$script:CommittedLibrary; config=$oldConfig; existed=$hadConfig; target=$script:ConfigFile
            before=$script:DataDigest; beforeConfig=$script:ConfigDigest; after=(Get-TextDigest $library); afterConfig=$nextDigest }
        $historyText = $history | ConvertTo-Json -Depth 4
        if ([IO.File]::Exists($script:PendingFile)) { throw '上次保存的恢复记录仍在，请重开工具完成恢复' }
        Write-AtomicText $script:PendingFile $historyText
        $prepared = $true
        if ($RemoveConfig -and $hadConfig) { [IO.File]::Delete($script:ConfigFile); $wasWritten = $true }
        elseif ($updateConfig -and $next -cne $oldConfig) {
            Write-AtomicText $script:ConfigFile $next -CreateOnly:(-not $hadConfig)
            $wasWritten = $true
        }
        Write-AtomicText $script:DataFile $library
        $script:CommittedLibrary = $library
        $script:DataDigest = $history.after
        $script:ConfigDigest = $history.afterConfig
        $script:TestResults.Clear()
        try {
            $undoDelete.Visible = $false
            Write-AtomicText $script:UndoFile $historyText
            $undoDelete.Visible = [bool]$Deletion
            [IO.File]::Delete($script:PendingFile)
        } catch { Log-Warn '修改已保存，撤销快照将在下次打开时恢复' }
        if ($RemoveConfig -and $script:ConfigFile -eq (Join-Path $script:BaseDir 'tool-config.yaml')) {
            $script:ConfigFile = Join-Path $script:BaseDir 'config.yaml'
            $script:ConfigDigest = Get-FileDigest $script:ConfigFile
        }
        $lblCfgPath.Text = "当前配置  $script:ConfigFile"
        Log-Ok "$reason，素材库已保存"
        return $true
    } catch {
        $msg = $_.Exception.Message
        if ($wasWritten) {
            if ($hadConfig) { Write-AtomicText $script:ConfigFile $oldConfig } else { [IO.File]::Delete($script:ConfigFile) }
        }
        if ($prepared -and [IO.File]::Exists($script:PendingFile)) { [IO.File]::Delete($script:PendingFile) }
        $script:ConfigFile = $previousPath; $script:ConfigDigest = $previousDigest
        Set-LibraryJson $script:CommittedLibrary
        Log-Error "$reason 未保存：$msg"
        return $false
    } finally {
        Update-RunActions
        Stop-ExitTests
        if ([IO.File]::Exists($candidate)) { [IO.File]::Delete($candidate) }
        Fill-ListView $lvFast $script:FastNodes
        Fill-ListView $lvRes $script:ResProxies
        Refresh-ComboBoxes
    }
}
function Initialize-Library {
    $script:UndoFile = Join-Path $script:BaseDir 'tool-undo.json'
    $script:PendingFile = Join-Path $script:BaseDir 'tool-pending.json'
    Restore-PendingSave
    $sidecar = Join-Path $script:BaseDir 'tool-config.yaml'
    if ([IO.File]::Exists($sidecar) -and [IO.File]::ReadAllText($sidecar).StartsWith('# 由 Mihomo 住宅组合工具生成')) { $script:ConfigFile = $sidecar }
    if ([IO.File]::Exists($script:DataFile)) {
        Set-LibraryJson ([IO.File]::ReadAllText($script:DataFile))
    } elseif ([IO.File]::Exists($script:ConfigFile)) {
        [void](Load-ConfigYamlOnStart)
    }
    $script:CommittedLibrary = Get-LibraryJson
    $script:DataDigest = Get-FileDigest $script:DataFile
    $script:ConfigDigest = Get-FileDigest $script:ConfigFile
    Fill-ListView $lvFast $script:FastNodes; Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    $lblCfgPath.Text = "当前配置  $script:ConfigFile"
}


# ---------------- 界面样式与控件工厂 ----------------
$script:ClrPrimary = [System.Drawing.Color]::FromArgb(37, 99, 235)
$script:ClrDanger  = [System.Drawing.Color]::FromArgb(220, 38, 38)
$script:ClrDark    = [System.Drawing.Color]::FromArgb(31, 41, 55)
$script:FontNormal = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$script:FontBold   = New-Object System.Drawing.Font('Microsoft YaHei UI', 9, [System.Drawing.FontStyle]::Bold)
$script:FontTitle  = New-Object System.Drawing.Font('Microsoft YaHei UI', 13, [System.Drawing.FontStyle]::Bold)
$script:FontMono   = New-Object System.Drawing.Font('Consolas', 9)
function New-Lbl($parent, [string]$text, [int]$x, [int]$y, [int]$w, [bool]$bold = $false, [int]$h = 22) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.Size = New-Object System.Drawing.Size($w, $h)
    if ($bold) { $l.Font = $script:FontBold }
    [void]$parent.Controls.Add($l)
    return $l
}
function New-Btn($parent, [string]$text, [int]$x, [int]$y, [int]$w, [string]$style = 'normal') {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Location = New-Object System.Drawing.Point($x, $y)
    $b.Size = New-Object System.Drawing.Size($w, 30)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(209, 213, 219)
    if ($style -eq 'primary') {
        $b.BackColor = $script:ClrPrimary; $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderColor = $script:ClrPrimary; $b.Font = $script:FontBold
    } elseif ($style -eq 'danger') {
        $b.BackColor = [System.Drawing.Color]::White; $b.ForeColor = $script:ClrDanger
        $b.FlatAppearance.BorderColor = $script:ClrDanger
    } else {
        $b.BackColor = [System.Drawing.Color]::FromArgb(243, 244, 246)
    }
    [void]$parent.Controls.Add($b)
    return $b
}
function New-Txt($parent, [int]$x, [int]$y, [int]$w, [int]$h, [bool]$multi) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($x, $y)
    $t.Multiline = $multi
    $t.Size = New-Object System.Drawing.Size($w, $h)
    $t.BorderStyle = 'FixedSingle'
    if ($multi) { $t.ScrollBars = 'Vertical' }
    [void]$parent.Controls.Add($t)
    return $t
}
function New-ListView($parent, [int]$x, [int]$y, [int]$w, [int]$h) {
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location = New-Object System.Drawing.Point($x, $y)
    $lv.Size = New-Object System.Drawing.Size($w, $h)
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $false
    $lv.GridLines = $true; $lv.BorderStyle = 'FixedSingle'
    [void]$lv.Columns.Add('协议', 90)
    [void]$lv.Columns.Add('名称', 470)
    [void]$lv.Columns.Add('地址', 462)
    $lv.Anchor = 'Top,Left,Right'
    [void]$parent.Controls.Add($lv)
    return ,$lv
}
function Fill-ListView($lv, $list) {
    $lv.Items.Clear()
    foreach ($it in $list) {
        $row = New-Object System.Windows.Forms.ListViewItem($it.Proto)
        [void]$row.SubItems.Add($it.Name)
        [void]$row.SubItems.Add($it.Addr)
        $row.Tag = $it
        [void]$lv.Items.Add($row)
    }
}
# ---------------- 主窗口: 顶栏 + 页签 + 底部日志 ----------------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Mihomo 住宅组合工具'
$form.Size = New-Object System.Drawing.Size(1120, 920)
$form.MinimumSize = New-Object System.Drawing.Size(1000, 780)
$form.StartPosition = 'CenterScreen'
$form.Font = $script:FontNormal
$header = New-Object System.Windows.Forms.Panel
$header.Dock = 'Top'; $header.Height = 52; $header.BackColor = $script:ClrDark
[void]$form.Controls.Add($header)
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'Mihomo 住宅组合工具'
$lblTitle.Font = $script:FontTitle; $lblTitle.ForeColor = [System.Drawing.Color]::White
$lblTitle.Location = New-Object System.Drawing.Point(14, 6); $lblTitle.Size = New-Object System.Drawing.Size(340, 26)
[void]$header.Controls.Add($lblTitle)
$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = '高速节点（入口） → 住宅 IP（出口） · 配置只保存在本机'
$lblSub.ForeColor = [System.Drawing.Color]::FromArgb(209, 213, 219)
$lblSub.Location = New-Object System.Drawing.Point(16, 32); $lblSub.Size = New-Object System.Drawing.Size(520, 18)
[void]$header.Controls.Add($lblSub)
$lblHeadStatus = New-Object System.Windows.Forms.Label
$lblHeadStatus.Text = '● Mihomo 未启动'
$lblHeadStatus.ForeColor = [System.Drawing.Color]::FromArgb(252, 211, 77)
$lblHeadStatus.TextAlign = 'MiddleRight'
$lblHeadStatus.Location = New-Object System.Drawing.Point(760, 14); $lblHeadStatus.Size = New-Object System.Drawing.Size(330, 24)
$lblHeadStatus.Anchor = 'Top,Right'
[void]$header.Controls.Add($lblHeadStatus)
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(10, 60)
$tabs.Size = New-Object System.Drawing.Size(1084, 600)
$tabs.Anchor = 'Top,Bottom,Left,Right'
[void]$form.Controls.Add($tabs)
function New-Tab([string]$title) {
    $p = New-Object System.Windows.Forms.TabPage
    $p.Text = $title; $p.Padding = New-Object System.Windows.Forms.Padding(6)
    [void]$tabs.TabPages.Add($p)
    return $p
}
$tabNode  = New-Tab '  高速节点  '
$tabProxy = New-Tab '  住宅 IP  '
$tabCombo = New-Tab '  端口管理  '
$tabRun   = New-Tab '  运行管理  '
$logGroup = New-Object System.Windows.Forms.GroupBox
$logGroup.Text = '运行日志（同时保存到同文件夹 tool-log.txt）'
$logGroup.Location = New-Object System.Drawing.Point(10, 668)
$logGroup.Size = New-Object System.Drawing.Size(1084, 196)
$logGroup.Anchor = 'Bottom,Left,Right'
$logGroup.Font = $script:FontBold
[void]$form.Controls.Add($logGroup)
$rtbLog = New-Object System.Windows.Forms.RichTextBox
$rtbLog.Location = New-Object System.Drawing.Point(10, 22)
$rtbLog.Size = New-Object System.Drawing.Size(896, 164)
$rtbLog.Anchor = 'Top,Bottom,Left,Right'
$rtbLog.ReadOnly = $true; $rtbLog.BorderStyle = 'FixedSingle'
$rtbLog.BackColor = [System.Drawing.Color]::FromArgb(17, 24, 39)
$rtbLog.ForeColor = [System.Drawing.Color]::Gainsboro
$rtbLog.Font = New-Object System.Drawing.Font('Consolas', 9)
$rtbLog.WordWrap = $false
[void]$logGroup.Controls.Add($rtbLog)
$script:LogBox = $rtbLog
$btnLogCopy  = New-Btn $logGroup '复制日志' 918 22 150
$btnLogClear = New-Btn $logGroup '清空日志显示' 918 60 150
$btnLogOpen  = New-Btn $logGroup '打开日志文件' 918 98 150
$btnLogDir   = New-Btn $logGroup '打开所在文件夹' 918 136 150
foreach ($b in @($btnLogCopy, $btnLogClear, $btnLogOpen, $btnLogDir)) { $b.Anchor = 'Top,Right'; $b.Font = $script:FontNormal }
$btnLogCopy.Add_Click({
    if ($rtbLog.Text -ne '') { [System.Windows.Forms.Clipboard]::SetText($rtbLog.Text); Log-Info '日志已复制到剪贴板' }
})
$btnLogClear.Add_Click({ $rtbLog.Clear(); Log-Info '日志显示已清空（文件 tool-log.txt 不受影响）' })
$btnLogOpen.Add_Click({
    if (Test-Path -LiteralPath $script:ToolLog) { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $script:ToolLog + '"') }
    else { Log-Warn '日志文件还不存在' }
})
$btnLogDir.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $script:BaseDir + '"') })
# ---- 页签1: 节点转换器 ----
[void](New-Lbl $tabNode '节点链接 · 每行一条（VMess / VLESS / Trojan / SS / Hysteria2 / TUIC）' 12 10 1040 $true)
$txtNodeIn = New-Txt $tabNode 12 34 1040 62 $true
$txtNodeIn.Anchor = 'Top,Left,Right'
[void](New-Lbl $tabNode '自定义名称（可选）：' 12 104 150 $true)
$txtNodeCustomName = New-Txt $tabNode 162 102 890 26 $false
$txtNodeCustomName.Anchor = 'Top,Left,Right'
[void](New-Lbl $tabNode '填了就用这个名；一次粘多条时自动加 -1、-2…；不填就用链接自带的名字' 162 128 890 $false 18)
$btnNodeAdd = New-Btn $tabNode '转换并加入列表' 12 152 160 'primary'
$btnNodeDemo = New-Btn $tabNode '填入示例' 182 152 100
$btnNodeClear = New-Btn $tabNode '清空输入' 292 152 100
$lblNodeMsg = New-Lbl $tabNode '就绪' 408 150 644 $false 36
[void](New-Lbl $tabNode '高速节点' 12 190 1040 $true)
$lvFast = New-ListView $tabNode 12 214 1040 126
$btnFastDel = New-Btn $tabNode '删除选中' 12 348 110 'danger'
$btnFastCopy = New-Btn $tabNode '复制这条 YAML' 132 348 140
$btnFastRename = New-Btn $tabNode '重命名选中' 282 348 110

$txtFastYaml = New-Txt $tabNode 12 384 1040 172 $true
$txtFastYaml.ReadOnly = $true; $txtFastYaml.Font = $script:FontMono
$txtFastYaml.Anchor = 'Top,Bottom,Left,Right'
$txtFastYaml.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
$lvFast.Add_SelectedIndexChanged({
    if ($lvFast.SelectedItems.Count -gt 0) { $txtFastYaml.Text = $lvFast.SelectedItems[0].Tag.Yaml }
})
$btnFastCopy.Add_Click({
    if ($txtFastYaml.Text -ne '') { [System.Windows.Forms.Clipboard]::SetText($txtFastYaml.Text); Log-Info '已复制选中节点的 YAML' }
})
$btnFastRename.Add_Click({
    if ($lvFast.SelectedItems.Count -eq 0) { Log-Warn '重命名节点：还没选中任何一行'; return }
    $obj = $lvFast.SelectedItems[0].Tag
    $oldName = $obj.Name
    $inputName = Show-RenameDialog '重命名高速节点' $oldName
    if ($null -eq $inputName -or $inputName -eq $oldName) { Log-Info '节点重命名已取消或名字没变'; return }
    $newName = Ensure-UniqueNameAnywhere $inputName $obj
    $obj.Name = $newName
    $obj.Yaml = Rename-YamlName $obj.Yaml $newName
    $txtFastYaml.Text = $obj.Yaml
    foreach ($c in $script:Combos) {
        if ($c.FastName -ne $oldName) { continue }
        $oldViaBase = "$($c.ResName)-via-$oldName"
        $wasAutoVia = ($c.ProxyName -eq $oldViaBase -or $c.ProxyName -match ('^' + [regex]::Escape($oldViaBase) + '-\d+$'))
        $c.FastName = $newName
        $kind = 'combo'; if ($c.PSObject.Properties['Kind'] -and $c.Kind) { $kind = [string]$c.Kind }
        if ($kind -eq 'fast-solo' -and $c.ProxyName -eq $oldName) { $c.ProxyName = $newName }
        if ($kind -eq 'combo' -and $wasAutoVia) {
            $viaBase = "$($c.ResName)-via-$newName"; $via = $viaBase; $k = 2
            while ($true) {
                $dup = $false
                foreach ($o in $script:Combos) { if (-not [object]::ReferenceEquals($o, $c) -and $o.ProxyName -eq $via) { $dup = $true; break } }
                if (-not $dup) { break }
                $via = "$viaBase-$k"; $k++
            }
            $c.ProxyName = $via
        }
    }
    Fill-ListView $lvFast $script:FastNodes
    Refresh-ComboBoxes
    if (-not (Save-Change '重命名高速节点后')) { return }
    Log-Ok "高速节点已重命名：$oldName -> $newName（组合引用已同步）"
})
$btnNodeClear.Add_Click({ $txtNodeIn.Text = ''; Log-Info '节点输入框已清空' })
$btnNodeDemo.Add_Click({
    $txtNodeIn.Text = "vless://8d3cd487-0000-4000-8000-000000000000@104.18.187.49:443?security=tls&sni=example.com&type=ws&host=example.com&path=%2Fws#示例-LAX-443-WS-TLS"
    Log-Info '已填入一条 vless 示例（假节点，只用来试转换）'
})
$btnNodeAdd.Add_Click({ Import-Links $true })
$btnFastDel.Add_Click({
    if ($lvFast.SelectedItems.Count -eq 0) { Log-Warn '删除节点：还没选中任何一行'; return }
    $obj = $lvFast.SelectedItems[0].Tag
    $used = @($script:Combos | Where-Object { $_.FastName -eq $obj.Name } | ForEach-Object { $_.Port })
    if ($used.Count) { Log-Warn ("该素材被端口 " + ($used -join '、') + " 使用，请先更换或删除相关端口"); return }
    [void]$script:FastNodes.Remove($obj)
    $txtFastYaml.Text = ''
    Fill-ListView $lvFast $script:FastNodes
    Refresh-ComboBoxes
    if (-not (Save-Change '删除高速节点后' -Deletion)) { return }
    Log-Warn "已删除高速节点：$($obj.Name)"
})
# ---- 页签2: 代理链接转换器 ----
[void](New-Lbl $tabProxy '粘贴住宅代理链接，一行一条。支持 socks5://用户:密码@host:port、用户:密码@host:port、host:port:用户名:密码、host:port：' 12 10 1040 $true)
[void](New-Lbl $tabProxy '没协议头的裸格式，默认按右边选的协议转：' 12 40 300)
$cmbBareType = New-Object System.Windows.Forms.ComboBox
$cmbBareType.Location = New-Object System.Drawing.Point(316, 38)
$cmbBareType.Size = New-Object System.Drawing.Size(120, 26)
$cmbBareType.DropDownStyle = 'DropDownList'
[void]$cmbBareType.Items.Add('socks5')
[void]$cmbBareType.Items.Add('http')
$cmbBareType.SelectedIndex = 0
[void]$tabProxy.Controls.Add($cmbBareType)
$txtProxyIn = New-Txt $tabProxy 12 70 1040 58 $true
$txtProxyIn.Anchor = 'Top,Left,Right'
[void](New-Lbl $tabProxy '自定义名称（可选）：' 12 136 150 $true)
$txtProxyCustomName = New-Txt $tabProxy 162 134 890 26 $false
$txtProxyCustomName.Anchor = 'Top,Left,Right'
[void](New-Lbl $tabProxy '填了就用这个名；一次粘多条时自动加 -1、-2…；不填就用自动生成的名字（住宅-host-端口）' 162 160 890 $false 18)
$btnProxyAdd = New-Btn $tabProxy '转换并加入列表' 12 184 160 'primary'
$btnProxyDemo = New-Btn $tabProxy '填入示例' 182 184 100
$btnProxyClear = New-Btn $tabProxy '清空输入' 292 184 100
$lblProxyMsg = New-Lbl $tabProxy '就绪' 408 182 644 $false 36
[void](New-Lbl $tabProxy '住宅 IP' 12 222 1040 $true)
$lvRes = New-ListView $tabProxy 12 246 1040 118
$btnResDel = New-Btn $tabProxy '删除选中' 12 372 110 'danger'
$btnResCopy = New-Btn $tabProxy '复制这条 YAML' 132 372 140
$btnResRename = New-Btn $tabProxy '重命名选中' 282 372 110

$txtResYaml = New-Txt $tabProxy 12 408 1040 148 $true
$txtResYaml.ReadOnly = $true; $txtResYaml.Font = $script:FontMono
$txtResYaml.Anchor = 'Top,Bottom,Left,Right'
$txtResYaml.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
$lvRes.Add_SelectedIndexChanged({
    if ($lvRes.SelectedItems.Count -gt 0) { $txtResYaml.Text = $lvRes.SelectedItems[0].Tag.Yaml }
})
$btnResCopy.Add_Click({
    if ($txtResYaml.Text -ne '') { [System.Windows.Forms.Clipboard]::SetText($txtResYaml.Text); Log-Info '已复制选中住宅 IP 的 YAML' }
})
$btnResRename.Add_Click({
    if ($lvRes.SelectedItems.Count -eq 0) { Log-Warn '重命名住宅 IP：还没选中任何一行'; return }
    $obj = $lvRes.SelectedItems[0].Tag
    $oldName = $obj.Name
    $inputName = Show-RenameDialog '重命名住宅 IP' $oldName
    if ($null -eq $inputName -or $inputName -eq $oldName) { Log-Info '住宅 IP 重命名已取消或名字没变'; return }
    $newName = Ensure-UniqueNameAnywhere $inputName $obj
    $obj.Name = $newName
    $obj.Yaml = Rename-YamlName $obj.Yaml $newName
    $txtResYaml.Text = $obj.Yaml
    foreach ($c in $script:Combos) {
        if ($c.ResName -ne $oldName) { continue }
        $oldViaBase = "$oldName-via-$($c.FastName)"
        $wasAutoVia = ($c.ProxyName -eq $oldViaBase -or $c.ProxyName -match ('^' + [regex]::Escape($oldViaBase) + '-\d+$'))
        $c.ResName = $newName
        $kind = 'combo'; if ($c.PSObject.Properties['Kind'] -and $c.Kind) { $kind = [string]$c.Kind }
        if ($kind -eq 'res-solo' -and $c.ProxyName -eq $oldName) { $c.ProxyName = $newName }
        if ($kind -eq 'combo' -and $wasAutoVia) {
            $viaBase = "$newName-via-$($c.FastName)"; $via = $viaBase; $k = 2
            while ($true) {
                $dup = $false
                foreach ($o in $script:Combos) { if (-not [object]::ReferenceEquals($o, $c) -and $o.ProxyName -eq $via) { $dup = $true; break } }
                if (-not $dup) { break }
                $via = "$viaBase-$k"; $k++
            }
            $c.ProxyName = $via
        }
    }
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    if (-not (Save-Change '重命名住宅 IP 后')) { return }
    Log-Ok "住宅 IP 已重命名：$oldName -> $newName（组合引用已同步）"
})
$btnProxyClear.Add_Click({ $txtProxyIn.Text = ''; Log-Info '代理输入框已清空' })
$btnProxyDemo.Add_Click({
    $txtProxyIn.Text = "global.crp.apexae.top:25000:你的用户名:你的密码`r`nsocks5://user:pass@1.2.3.4:1080#示例住宅"
    Log-Info '已填入代理示例（假账号，只用来试转换）'
})
$btnProxyAdd.Add_Click({ Import-Links $false })
$btnResDel.Add_Click({
    if ($lvRes.SelectedItems.Count -eq 0) { Log-Warn '删除住宅 IP：还没选中任何一行'; return }
    $obj = $lvRes.SelectedItems[0].Tag
    $used = @($script:Combos | Where-Object { $_.ResName -eq $obj.Name } | ForEach-Object { $_.Port })
    if ($used.Count) { Log-Warn ("该素材被端口 " + ($used -join '、') + " 使用，请先更换或删除相关端口"); return }
    [void]$script:ResProxies.Remove($obj)
    $txtResYaml.Text = ''
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    if (-not (Save-Change '删除住宅 IP 后' -Deletion)) { return }
    Log-Warn "已删除住宅 IP：$($obj.Name)"
})
# ---- 页签3: 组合与配置 ----
[void](New-Lbl $tabCombo '端口类型：' 12 10 90 $true)
$cmbMode = New-Object System.Windows.Forms.ComboBox
$cmbMode.Location = New-Object System.Drawing.Point(102, 8)
$cmbMode.Size = New-Object System.Drawing.Size(360, 26)
$cmbMode.DropDownStyle = 'DropDownList'
[void]$cmbMode.Items.Add('组合：高速节点 + 住宅 IP')
[void]$cmbMode.Items.Add('单独：仅高速节点')
[void]$cmbMode.Items.Add('单独：仅住宅 IP')
$cmbMode.SelectedIndex = 0
[void]$tabCombo.Controls.Add($cmbMode)
[void](New-Lbl $tabCombo '单独模式只用一个代理开一个端口，不走链式组合' 472 10 580)
[void](New-Lbl $tabCombo '高速节点（入口）' 12 40 320 $true)
$cmbFast = New-Object System.Windows.Forms.ComboBox
$cmbFast.Location = New-Object System.Drawing.Point(12, 66)
$cmbFast.Size = New-Object System.Drawing.Size(330, 26)
$cmbFast.DropDownStyle = 'DropDownList'
[void]$tabCombo.Controls.Add($cmbFast)
$labRes = New-Lbl $tabCombo '住宅 IP（出口）' 362 40 330 $true
$cmbRes = New-Object System.Windows.Forms.ComboBox
$cmbRes.Location = New-Object System.Drawing.Point(362, 66)
$cmbRes.Size = New-Object System.Drawing.Size(330, 26)
$cmbRes.DropDownStyle = 'DropDownList'
[void]$tabCombo.Controls.Add($cmbRes)
$labPort = New-Lbl $tabCombo '监听端口' 712 40 120 $true
$txtPort = New-Txt $tabCombo 712 66 110 26 $false
$btnComboAdd = New-Btn $tabCombo '＋ 添加端口' 838 62 140 'primary'
[void](New-Lbl $tabCombo '出口代理名（可选，自定义）：' 12 102 190 $true)
$txtProxyCustom = New-Txt $tabCombo 202 100 430 26 $false

$lblComboMsg = New-Lbl $tabCombo '组合要先转好节点和住宅 IP；单独模式只选其中一个就行。' 12 132 1040 $false 30
[void](New-Lbl $tabCombo '监听端口 · Ctrl / Shift 多选' 12 164 1040 $true)
$lvCombo = New-Object System.Windows.Forms.ListView
$lvCombo.Location = New-Object System.Drawing.Point(12, 188)
$lvCombo.Size = New-Object System.Drawing.Size(1040, 328)
$lvCombo.View = 'Details'; $lvCombo.FullRowSelect = $true; $lvCombo.MultiSelect = $true; $lvCombo.GridLines = $true
$lvCombo.BorderStyle = 'FixedSingle'; $lvCombo.Anchor = 'Top,Bottom,Left,Right'
[void]$lvCombo.Columns.Add('监听端口', 90)
[void]$lvCombo.Columns.Add('类型', 110)
[void]$lvCombo.Columns.Add('出口代理名', 300)
[void]$lvCombo.Columns.Add('高速节点（入口）', 260)
[void]$lvCombo.Columns.Add('住宅 IP（出口）', 262)
[void]$tabCombo.Controls.Add($lvCombo)
$btnComboDel = New-Btn $tabCombo '删除选中端口' 12 524 140 'danger'
$btnComboDel.Anchor = 'Bottom,Left'
$btnComboEdit = New-Btn $tabCombo '修改选中端口' 162 524 140 'primary'
$btnComboEdit.Anchor = 'Bottom,Left'
$btnComboRename = New-Btn $tabCombo '重命名出口代理名' 312 524 160
$btnComboRename.Anchor = 'Bottom,Left'

function Update-ModeUI() {
    $mi = 0; if ($null -ne $cmbMode.SelectedIndex) { $mi = $cmbMode.SelectedIndex }
    if ($mi -eq 1) { $cmbFast.Enabled = $true; $cmbRes.Enabled = $false; $btnComboAdd.Text = '＋ 添加单节点端口' }
    elseif ($mi -eq 2) { $cmbFast.Enabled = $false; $cmbRes.Enabled = $true; $btnComboAdd.Text = '＋ 添加单住宅端口' }
    else { $cmbFast.Enabled = $true; $cmbRes.Enabled = $true; $btnComboAdd.Text = '＋ 添加组合端口' }
}
$cmbMode.Add_SelectedIndexChanged({ Update-ModeUI })
function Refresh-ComboBoxes() {
    $sf = $null; if ($null -ne $cmbFast.SelectedItem) { $sf = $cmbFast.SelectedItem.ToString() }
    $cmbFast.Items.Clear()
    foreach ($n in $script:FastNodes) { [void]$cmbFast.Items.Add($n.Name) }
    if ($sf -ne $null -and $cmbFast.Items.Contains($sf)) { $cmbFast.SelectedItem = $sf }
    elseif ($cmbFast.Items.Count -gt 0) { $cmbFast.SelectedIndex = 0 }
    $sr = $null; if ($null -ne $cmbRes.SelectedItem) { $sr = $cmbRes.SelectedItem.ToString() }
    $cmbRes.Items.Clear()
    foreach ($n in $script:ResProxies) { [void]$cmbRes.Items.Add($n.Name) }
    if ($sr -ne $null -and $cmbRes.Items.Contains($sr)) { $cmbRes.SelectedItem = $sr }
    elseif ($cmbRes.Items.Count -gt 0) { $cmbRes.SelectedIndex = 0 }
    $txtPort.Text = [string](Get-NextPort)
    Fill-ComboList
}
function Fill-ComboList() {
    $lvCombo.Items.Clear()
    foreach ($c in $script:Combos) {
        $kind = 'combo'; if ($c.PSObject.Properties['Kind'] -and $c.Kind) { $kind = [string]$c.Kind }
        $typeText = '组合'; if ($kind -eq 'fast-solo') { $typeText = '仅高速节点' }; if ($kind -eq 'res-solo') { $typeText = '仅住宅 IP' }
        $fastText = $c.FastName; if ([string]::IsNullOrWhiteSpace([string]$fastText)) { $fastText = '—' }
        $resText = $c.ResName; if ([string]::IsNullOrWhiteSpace([string]$resText)) { $resText = '—' }
        $row = New-Object System.Windows.Forms.ListViewItem([string]$c.Port)
        [void]$row.SubItems.Add($typeText)
        [void]$row.SubItems.Add($c.ProxyName)
        [void]$row.SubItems.Add([string]$fastText)
        [void]$row.SubItems.Add([string]$resText)
        $result = $script:TestResults[$c.Listener]
        if (-not $result) { $result = '未检测' }
        [void]$row.SubItems.Add($result)
        $row.Tag = $c
        [void]$lvCombo.Items.Add($row)
    }
}
$btnComboAdd.Add_Click({
    $modeIdx = 0; if ($null -ne $cmbMode.SelectedIndex) { $modeIdx = $cmbMode.SelectedIndex }
    $kind = 'combo'; if ($modeIdx -eq 1) { $kind = 'fast-solo' }; if ($modeIdx -eq 2) { $kind = 'res-solo' }
    $fastName = ''; $resName = ''; $proxyName = ''
    if ($kind -eq 'combo') {
        if ($cmbFast.SelectedItem -eq $null -or $cmbRes.SelectedItem -eq $null) {
            $lblComboMsg.Text = '组合模式要先在前两个页签转好节点和住宅 IP，两个都要选'
            Log-Warn '添加失败：组合模式下高速节点或住宅 IP 还没选（列表为空时先去转换）'
            return
        }
        $fastName = $cmbFast.SelectedItem.ToString()
        $resName = $cmbRes.SelectedItem.ToString()
    } elseif ($kind -eq 'fast-solo') {
        if ($cmbFast.SelectedItem -eq $null) {
            $lblComboMsg.Text = '单独节点模式：先在第 1 页转好高速节点，再回来选一个'
            Log-Warn '添加失败：仅高速节点模式下还没选高速节点'
            return
        }
        $fastName = $cmbFast.SelectedItem.ToString()
        $proxyName = $fastName
    } else {
        if ($cmbRes.SelectedItem -eq $null) {
            $lblComboMsg.Text = '单独住宅模式：先在第 2 页转好住宅 IP，再回来选一个'
            Log-Warn '添加失败：仅住宅 IP 模式下还没选住宅 IP'
            return
        }
        $resName = $cmbRes.SelectedItem.ToString()
        $proxyName = $resName
    }
    $port = 0
    if (-not [int]::TryParse($txtPort.Text, [ref]$port) -or $port -lt 1024 -or $port -gt 65535) {
        $lblComboMsg.Text = '端口不对，填 1024-65535 的数字'
        Log-Error "添加失败：端口「$($txtPort.Text)」不对，要 1024-65535"
        return
    }
    $portUsed = $false
    foreach ($c in $script:Combos) { if ([int]$c.Port -eq $port) { $portUsed = $true; break } }
    if ($portUsed) {
        $autoPort = Get-NextPort
        Log-Warn "端口 $port 已被占用，已自动改到 $autoPort，不会再重复绑定"
        $lblComboMsg.Text = "端口 $port 已被占用，已自动改到 $autoPort"
        $port = $autoPort
    }
    $customProxy = $txtProxyCustom.Text.Trim()
    if ($kind -eq 'combo') {
        if ($customProxy -ne '') {
            $proxyName = Make-UniqueProxyName $customProxy $null ''
            if ($proxyName -ne $customProxy) { Log-Warn "出口代理名「$customProxy」已被占用，已自动改到 $proxyName" }
        } else {
            $proxyName = Make-UniqueProxyName "$resName-via-$fastName" $null ''

        }
    }
    if ($kind -ne 'combo' -and $customProxy -ne '') {
        $allowName = $fastName; if ($kind -eq 'res-solo') { $allowName = $resName }
        $proxyName = Make-UniqueProxyName $customProxy $null $allowName
        if ($proxyName -ne $customProxy) { Log-Warn "出口代理名「$customProxy」已被占用，已自动改到 $proxyName" }
    }
    $combo = [PSCustomObject]@{
        Kind = $kind; FastName = $fastName; ResName = $resName; ProxyName = $proxyName
        Listener = (Get-NextListenerName); Port = $port
    }
    [void]$script:Combos.Add($combo)
    if (-not (Save-Change '添加端口')) { $lblComboMsg.Text = '添加未保存，详情见日志'; return }
    Fill-ComboList
    $txtPort.Text = [string](Get-NextPort)
    $txtProxyCustom.Text = ''
    if ($kind -eq 'combo') {
        $lblComboMsg.Text = "已组合：127.0.0.1:$port → $fastName → $resName（出口）"
        Log-Ok "已组合：127.0.0.1:$port → $fastName → $resName（出口），代理名 $proxyName"
    } elseif ($kind -eq 'fast-solo') {
        $lblComboMsg.Text = "已添加单节点端口：127.0.0.1:$port → $fastName（直连，不走住宅）"
        Log-Ok "已添加单节点端口：127.0.0.1:$port → $fastName（仅高速节点单独出口），出口代理名 $proxyName"
    } else {
        $lblComboMsg.Text = "已添加单住宅端口：127.0.0.1:$port → $resName（直连，不走高速节点）"
        Log-Ok "已添加单住宅端口：127.0.0.1:$port → $resName（仅住宅 IP 单独出口），出口代理名 $proxyName"
    }
})
$btnComboDel.Add_Click({
    if ($lvCombo.SelectedItems.Count -eq 0) { Log-Warn '删除端口：还没选中任何一行（可用 Ctrl/Shift 多选）'; return }
    $targets = New-Object System.Collections.ArrayList
    foreach ($item in $lvCombo.SelectedItems) { if ($null -ne $item.Tag) { [void]$targets.Add($item.Tag) } }
    if ($targets.Count -eq 0) { Log-Warn '删除端口：选中的行没有可删的数据'; return }
    $descs = New-Object System.Collections.ArrayList
    foreach ($c in $targets) {
        [void]$script:Combos.Remove($c)
        [void]$descs.Add("127.0.0.1:$($c.Port)（$($c.ProxyName)）")
    }
    Fill-ComboList
    $txtPort.Text = [string](Get-NextPort)
    if (-not (Save-Change '删除端口后' -Deletion)) { return }
    if ($targets.Count -eq 1) {
        $lblComboMsg.Text = "已删除端口：$($descs[0])"
        Log-Warn "已删除端口：$($descs[0])"
    } else {
        $lblComboMsg.Text = "已批量删除 $($targets.Count) 个端口"
        Log-Warn "已批量删除 $($targets.Count) 个端口：$($descs -join '、')"
    }
})
function Edit-SelectedCombo() {
    if ($lvCombo.SelectedItems.Count -eq 0) { Log-Warn '修改端口：还没选中任何一行'; return }
    $c = $lvCombo.SelectedItems[0].Tag
    $oldDesc = "127.0.0.1:$($c.Port)（$($c.ProxyName)）"
    $res = Show-ComboEditDialog $c
    if ($null -eq $res) { Log-Info '修改端口已取消'; return }
    $proxyName = ''
    if ($res.PSObject.Properties['ProxyName'] -and -not [string]::IsNullOrWhiteSpace([string]$res.ProxyName)) {
        $proxyName = [string]$res.ProxyName
    } elseif ($res.Kind -eq 'combo') {
        $viaBase = "$($res.ResName)-via-$($res.FastName)"; $via = $viaBase; $k = 2
        while ($true) {
            $dup = $false
            foreach ($o in $script:Combos) { if (-not [object]::ReferenceEquals($o, $c) -and $o.ProxyName -eq $via) { $dup = $true; break } }
            if (-not $dup) { break }
            $via = "$viaBase-$k"; $k++
        }
        $proxyName = $via
    } elseif ($res.Kind -eq 'fast-solo') { $proxyName = $res.FastName } else { $proxyName = $res.ResName }
    $c.Kind = $res.Kind; $c.FastName = $res.FastName; $c.ResName = $res.ResName; $c.Port = $res.Port; $c.ProxyName = $proxyName
    Fill-ComboList
    $txtPort.Text = [string](Get-NextPort)
    if (-not (Save-Change '修改端口后')) { return }
    $lblComboMsg.Text = "已修改端口：127.0.0.1:$($c.Port) → $($c.ProxyName)"
    Log-Ok "已修改端口：$oldDesc -> 127.0.0.1:$($c.Port)（$($c.ProxyName)），监听器 $($c.Listener) 不变"
}
$btnComboEdit.Add_Click({ Edit-SelectedCombo })
function Rename-SelectedComboProxy() {
    if ($lvCombo.SelectedItems.Count -eq 0) { Log-Warn '重命名出口代理名：还没选中任何一行'; return }
    $c = $lvCombo.SelectedItems[0].Tag
    $oldName = [string]$c.ProxyName
    $inputName = Show-RenameDialog '重命名出口代理名' $oldName
    if ($null -eq $inputName -or $inputName -eq $oldName) { Log-Info '出口代理名重命名已取消或名字没变'; return }
    $kind = 'combo'; if ($c.PSObject.Properties['Kind'] -and $c.Kind) { $kind = [string]$c.Kind }
    $allowName = ''; if ($kind -eq 'fast-solo') { $allowName = [string]$c.FastName }; if ($kind -eq 'res-solo') { $allowName = [string]$c.ResName }
    $newName = Make-UniqueProxyName $inputName $c $allowName
    if ($newName -ne $inputName) { Log-Warn "出口代理名「$inputName」已被占用，已自动改到 $newName" }
    $c.ProxyName = $newName
    Fill-ComboList
    if (-not (Save-Change '重命名出口代理名后')) { return }
    $lblComboMsg.Text = "已重命名出口代理名：$oldName → $newName（端口 $($c.Port)）"
    Log-Ok "出口代理名已重命名：$oldName -> $newName（端口 127.0.0.1:$($c.Port)，监听器 $($c.Listener)）；config.yaml 里 proxies 条目名、listeners 的 proxy 和 proxy-groups 已同步更新"
}
$btnComboRename.Add_Click({ Rename-SelectedComboProxy })
$lvCombo.Add_DoubleClick({ Edit-SelectedCombo })
$lvCombo.Add_KeyDown({ param($sender, $ev) if ($ev.KeyCode -eq 'Delete') { $btnComboDel.PerformClick() } })
# ---- 页签4: 启动 Mihomo ----
[void](New-Lbl $tabRun 'mihomo.exe 路径：' 12 10 200 $true)
$txtRunExe = New-Txt $tabRun 12 36 830 26 $false
$txtRunExe.Text = Join-Path $script:BaseDir 'mihomo.exe'
$txtRunExe.Anchor = 'Top,Left,Right'
$btnExePick = New-Btn $tabRun '选择...' 852 34 110
$btnExePick.Anchor = 'Top,Right'
$lblCfgPath = New-Lbl $tabRun '当前配置' 12 72 940 $true
$btnCheck = New-Btn $tabRun '检查配置 (-t)' 12 102 150
$btnStart = New-Btn $tabRun '▶ 启动 Mihomo' 172 102 150 'primary'
$btnStop = New-Btn $tabRun '■ 停止 Mihomo' 172 102 150 'danger'
$btnApply = New-Btn $tabRun '重启并应用' 332 102 150 'primary'
$btnStop.Visible = $false; $btnApply.Visible = $false
$lblRunStatus = New-Lbl $tabRun '状态：未启动' 12 142 1040 $true 24
[void](New-Lbl $tabRun '内核输出' 12 176 300 $true)
$txtLog = New-Txt $tabRun 12 204 1040 312 $true
$txtLog.ReadOnly = $true; $txtLog.Font = $script:FontMono
$txtLog.WordWrap = $false; $txtLog.ScrollBars = 'Both'
$txtLog.Anchor = 'Top,Bottom,Left,Right'
$txtLog.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
$btnTail = New-Btn $tabRun '刷新输出' 12 524 110
function Show-RunLog() {
    $parts = New-Object System.Collections.ArrayList
    foreach ($f in @($script:RunLog, ($script:RunLog + '.err'))) {
        if (Test-Path -LiteralPath $f) {
            $c = Get-Content -LiteralPath $f -Raw -ErrorAction SilentlyContinue
            if ($c) { [void]$parts.Add($c) }
        }
    }
    if ($parts.Count -eq 0) { $txtLog.Text = '（暂无输出：Mihomo 还没启动过，或日志已被清理）' }
    else { $txtLog.Text = ($parts -join "`r`n"); $txtLog.SelectionStart = $txtLog.TextLength; $txtLog.ScrollToCaret() }
}
$btnTail.Add_Click({ Show-RunLog; Log-Info '已刷新 Mihomo 输出' })
function Pick-File($txtBox, [string]$filter) {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = $filter
    if ($dlg.ShowDialog() -eq 'OK') { $txtBox.Text = $dlg.FileName; Log-Info "已选择文件：$($dlg.FileName)" }
}
$btnExePick.Add_Click({ Pick-File $txtRunExe 'mihomo.exe|mihomo.exe|所有文件|*.*' })
$btnCheck.Add_Click({
    try { $txtLog.Text = Test-ConfigFile $script:ConfigFile; Log-Ok '配置检查通过' }
    catch { $txtLog.Text = $_.Exception.Message; Log-Error $txtLog.Text }
})
# Mihomo 只在这里被手动点击时才启动, 工具启动时不自动拉起 Mihomo
function Start-ManagedMihomo {
    if ($script:MihomoProc -ne $null -and -not $script:MihomoProc.HasExited) { Log-Warn 'Mihomo 已经在跑了，不重复启动'; return }
    if (-not (Test-Path -LiteralPath $txtRunExe.Text)) { Log-Error '启动失败：找不到 mihomo.exe，先确认路径'; return }
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { Log-Error '启动失败：找不到同文件夹的 config.yaml，先在前 3 页转好节点并添加至少一个端口，它会自动生成'; return }
    try {
        Remove-Item -LiteralPath $script:RunLog -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath ($script:RunLog + '.err') -Force -ErrorAction SilentlyContinue
    } catch {}
    try {
        $active = @([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object { $_.Port })
        $blocked = @($script:Combos | Where-Object { $active -contains [int]$_.Port } | ForEach-Object { $_.Port })
        if ($blocked.Count) { Log-Error ("监听端口已被占用：" + ($blocked -join '、')); return }
        $script:MihomoProc = Start-Process -FilePath $txtRunExe.Text -ArgumentList ('-d "' + $script:BaseDir + '" -f "' + $script:ConfigFile + '"') -WorkingDirectory $script:BaseDir -WindowStyle Hidden -PassThru -RedirectStandardOutput $script:RunLog -RedirectStandardError ($script:RunLog + '.err')
        $script:ExitLogged = $false
        $script:RunningDigest = Get-FileDigest $script:ConfigFile
        $script:RunningConfig = $script:ConfigFile
        $owner = @{ pid=$script:MihomoProc.Id; started=$script:MihomoProc.StartTime.ToUniversalTime().Ticks.ToString()
            exe=$script:MihomoProc.Path; config=$script:ConfigFile; digest=$script:RunningDigest }
        try { Write-AtomicText $script:OwnerFile ($owner | ConvertTo-Json) } catch { Log-Warn '进程信息暂时无法保存，重开窗口后需要手动核对' }
        Log-Ok "Mihomo 已启动，PID $($script:MihomoProc.Id)，配置：$($script:ConfigFile)"
    } catch { Log-Error "启动失败：$($_.Exception.Message)" }
}
function Stop-ManagedMihomo {
    $proc = $script:MihomoProc
    if (-not $proc -or $proc.HasExited) { return $false }
    try {
        $proc.Kill()
        if (-not $proc.WaitForExit(3000)) { Log-Warn '内核仍在退出，请稍后查看状态'; return $false }
        $proc.Dispose(); $script:MihomoProc = $null
        Log-Info 'Mihomo 已停止'
        Show-RunLog
        return $true
    } catch { Log-Error "停止失败：$($_.Exception.Message)"; return $false }
}
function Update-RunActions {
    $running = $script:MihomoProc -and -not $script:MihomoProc.HasExited
    $pending = $running -and ($script:RunningDigest -ne $script:ConfigDigest -or $script:RunningConfig -ne $script:ConfigFile)
    $btnStart.Visible = -not $running
    $btnStop.Visible = $running
    $btnApply.Visible = $pending
    if ($running) {
        $state = if ($pending) { '已保存，待应用' } else { '配置已应用' }
        $lblRunStatus.Text = "运行中 · $state · PID $($script:MihomoProc.Id)"
        $lblHeadStatus.Text = "● Mihomo 运行中（PID $($script:MihomoProc.Id)）"
        $lblHeadStatus.ForeColor = [Drawing.Color]::FromArgb(110,231,183)
    } elseif ($script:MihomoProc) {
        $lblRunStatus.Text = "状态：已退出（代码 $($script:MihomoProc.ExitCode)）"
        $lblHeadStatus.Text = '● Mihomo 已退出'
        $lblHeadStatus.ForeColor = [Drawing.Color]::FromArgb(252,165,165)
    } else {
        $lblRunStatus.Text = '状态：未启动'
        $lblHeadStatus.Text = '● Mihomo 未启动'
        $lblHeadStatus.ForeColor = [Drawing.Color]::FromArgb(252,211,77)
    }
}
$btnStart.Add_Click({ Start-ManagedMihomo; Update-RunActions })
$btnStop.Add_Click({ [void](Stop-ManagedMihomo); Update-RunActions })
$btnApply.Add_Click({
    if (-not $script:MihomoProc -or $script:MihomoProc.HasExited) { Update-RunActions; return }
    if ($script:RunningDigest -eq $script:ConfigDigest -and $script:RunningConfig -eq $script:ConfigFile) { Update-RunActions; return }
    try { [void](Test-ConfigFile $script:ConfigFile) } catch { Log-Error $_.Exception.Message; return }
    if (Stop-ManagedMihomo) { Start-ManagedMihomo }
    Update-RunActions
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1500
$timer.Add_Tick({
    Update-RunActions
    if ($script:MihomoProc -and $script:MihomoProc.HasExited -and -not $script:ExitLogged) {
        $script:ExitLogged = $true
        Log-Warn "Mihomo 已退出（代码 $($script:MihomoProc.ExitCode)），可在运行管理中刷新输出。"
    }
})
$timer.Start()
$form.Add_FormClosing({
    if ($script:MihomoProc -ne $null -and -not $script:MihomoProc.HasExited) {
        $r = [System.Windows.Forms.MessageBox]::Show('Mihomo 还在跑，关窗口时要一起停掉吗？', '提示', 'YesNo')
        if ($r -eq 'Yes') { try { Stop-Process -Id $script:MihomoProc.Id -Force; Log-Warn '关窗口时已一并停止 Mihomo' } catch {} }
    }
    Log-Info '关闭工具'
})
# ---------------- 启动时默认读取同文件夹 config.yaml ----------------
function Load-ConfigYamlOnStart() {
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { Log-Info '同文件夹没有 config.yaml，从空白开始；添加端口后会自动生成 config.yaml'; return $false }
    $parsed = $null
    try { $parsed = Parse-MihomoConfig $script:ConfigFile } catch { Log-Error "自动读取 config.yaml 失败：$($_.Exception.Message)"; return $false }
    if ($parsed.Proxies.Count -eq 0 -and $parsed.Listeners.Count -eq 0) {
        Log-Warn 'config.yaml 里没解析到 proxies / listeners（可能是 proxy-providers 写法），保留工具上次保存的列表；第 4 页仍直接用这个 config.yaml 检查 / 启动'
        return $false
    }
    $script:FastNodes.Clear(); $script:ResProxies.Clear(); $script:Combos.Clear()
    $txtFastYaml.Text = ''; $txtResYaml.Text = ''
    $nameMap = @{}; $addFast = 0; $addRes = 0
    foreach ($p in $parsed.Proxies) {
        $toRes = $false
        if ($p.Dialer -ne '') { $toRes = $true }
        elseif (@('socks5', 'socks', 'http', 'https') -contains $p.Proto.ToLower()) { $toRes = $true }
        $newName = $p.Name; $k = 2
        while (Name-ExistsAnywhere $newName) { $newName = "$($p.Name)-$k"; $k++ }
        $yaml = $p.Yaml
        if ($newName -ne $p.Name) {
            if ($yaml.IndexOf([char]123) -ge 0) { $yaml = $yaml -replace ('name:\s*' + [regex]::Escape($p.Name)), ('name: ' + $newName) }
            else { $yaml = Rename-YamlName $yaml $newName }
        }
        $nameMap[$p.Name] = $newName
        $obj = [PSCustomObject]@{ Name = $newName; Proto = $p.Proto; Addr = $p.Addr; Yaml = $yaml }
        if ($toRes) { [void]$script:ResProxies.Add($obj); $addRes++ } else { [void]$script:FastNodes.Add($obj); $addFast++ }
    }
    $addPorts = 0; $skipPorts = 0
    foreach ($li in $parsed.Listeners) {
        if ($li.Port -le 0 -or [string]::IsNullOrWhiteSpace($li.Proxy)) { $skipPorts++; continue }
        $target = $li.Proxy; if ($nameMap.ContainsKey($target)) { $target = $nameMap[$target] }
        $fastObj = Find-ProxyByName $script:FastNodes $target
        $resObj = Find-ProxyByName $script:ResProxies $target
        $kind = ''; $fastName = ''; $resName = ''; $proxyName = ''
        if ($null -ne $resObj) {
            $d = Get-DialerOfYaml $resObj.Yaml
            if ($d -ne '' -and $nameMap.ContainsKey($d)) { $d = $nameMap[$d] }
            $dialerObj = $null; if ($d -ne '') { $dialerObj = Find-ProxyByName $script:FastNodes $d }
            if ($null -ne $dialerObj) { $kind = 'combo'; $fastName = $dialerObj.Name; $resName = $resObj.Name }
            else { $kind = 'res-solo'; $resName = $resObj.Name; $proxyName = $resObj.Name }
        } elseif ($null -ne $fastObj) {
            $kind = 'fast-solo'; $fastName = $fastObj.Name; $proxyName = $fastObj.Name
        } else { $skipPorts++; continue }
        if ($kind -eq 'combo') {
            # 出口名以 config.yaml 里监听器实际指向的名字为准, 自定义名读回来不丢; 只有重名时才加后缀
            $via = $target; $k = 2
            while ($true) {
                $dup = $false
                foreach ($c in $script:Combos) { if ($c.ProxyName -eq $via) { $dup = $true; break } }
                if (-not $dup) { break }
                $via = "$target-$k"; $k++
            }
            $proxyName = $via
        }
        $port = $li.Port
        $conflict = $false; foreach ($c in $script:Combos) { if ([int]$c.Port -eq $port) { $conflict = $true; break } }
        if ($conflict) { $newPort = Get-NextPort; Log-Warn "读取 config.yaml：监听器 $($li.Name) 的端口 $port 与前面重复，已自动改到 $newPort"; $port = $newPort }
        $combo = [PSCustomObject]@{ Kind = $kind; FastName = $fastName; ResName = $resName; ProxyName = $proxyName; Listener = $li.Name; Port = $port }
        [void]$script:Combos.Add($combo); $addPorts++
    }
    [void](Repair-ComboPorts '读取 config.yaml 时')
    Fill-ListView $lvFast $script:FastNodes
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    Log-Ok "已自动读取同文件夹 config.yaml：高速节点 $addFast 条、住宅 IP $addRes 条、端口 $addPorts 条（跳过 $skipPorts 条）"
    return $true
}
function Show-BatchDialog([bool]$replace) {
    $targets = @($lvCombo.SelectedItems | ForEach-Object { $_.Tag })
    if ($replace -and ($targets.Count -eq 0 -or @($targets | Where-Object Kind -ne 'combo').Count)) {
        Log-Warn '请选择一个或多个组合端口再更换入口'; return
    }
    if ($script:FastNodes.Count -eq 0 -or $script:ResProxies.Count -eq 0) { Log-Warn '请先导入高速节点和住宅 IP'; return }
    $dlg = New-Object Windows.Forms.Form
    try {
        $dlg.Font = $script:FontNormal; $dlg.StartPosition = 'CenterParent'; $dlg.FormBorderStyle = 'FixedDialog'
        $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
        $dlg.Text = if ($replace) { '批量更换入口' } else { '批量创建组合端口' }
        $height = if ($replace) { 155 } else { 350 }
        $dlg.ClientSize = New-Object Drawing.Size(455,$height)
        [void](New-Lbl $dlg '高速节点（入口）' 16 12 420 $true)
        $fast = New-Object Windows.Forms.ComboBox
        $fast.SetBounds(16,37,423,26); $fast.DropDownStyle = 'DropDownList'
        foreach ($n in $script:FastNodes) { [void]$fast.Items.Add($n.Name) }
        $fast.SelectedIndex = 0; $dlg.Controls.Add($fast)
        if ($cmbFast.SelectedIndex -ge 0) { $fast.SelectedIndex = $cmbFast.SelectedIndex }
        if ($replace) { [void](New-Lbl $dlg "将更换 $($targets.Count) 个组合的入口，保留监听端口和出口代理名。" 16 75 425) }
        else {
            [void](New-Lbl $dlg '住宅 IP（每个选项创建一个端口）' 16 75 425)
            $resList = New-Object Windows.Forms.CheckedListBox
            $resList.SetBounds(16,100,423,190); $resList.CheckOnClick = $true
            foreach ($r in $script:ResProxies) { [void]$resList.Items.Add($r.Name) }
            $dlg.Controls.Add($resList)
        }
        $ok = New-Btn $dlg '确定' 238 ($height-43) 96 'primary'
        $ok.DialogResult = 'OK'; $dlg.AcceptButton = $ok
        $cancel = New-Btn $dlg '取消' 343 ($height-43) 96
        $cancel.DialogResult = 'Cancel'; $dlg.CancelButton = $cancel
        if ($dlg.ShowDialog($form) -ne 'OK') { return }
        $entry = [string]$fast.SelectedItem
        if ($replace) {
            foreach ($c in $targets) { $c.FastName = $entry }
            [void](Save-Change "已更换 $($targets.Count) 个组合入口")
        } else {
            if ($resList.CheckedItems.Count -eq 0) { Log-Warn '没有选择住宅 IP'; return }
            foreach ($res in $resList.CheckedItems) {
                $port = Get-NextPort
                if ($port -gt 65535) { Set-LibraryJson $script:CommittedLibrary; Log-Warn '可用端口不足'; return }
                $c = [pscustomobject]@{ Kind='combo'; FastName=$entry; ResName=[string]$res; Port=$port
                    Listener=(Get-NextListenerName); ProxyName=(Make-UniqueProxyName "$res-via-$entry" $null '') }
                [void]$script:Combos.Add($c)
            }
            [void](Save-Change "已创建 $($resList.CheckedItems.Count) 个组合端口")
        }
    } finally { $dlg.Dispose() }
}
function Start-ExitTests {
    if ($script:MihomoProc -and -not $script:MihomoProc.HasExited -and
        ($script:RunningConfig -ne $script:ConfigFile -or $script:RunningDigest -ne $script:ConfigDigest)) {
        Log-Warn '请先在运行管理中应用修改，再检测这批端口'; return
    }
    if ($script:Jobs.Count -or $script:Queue.Count) { Log-Warn '上一批测试仍在进行'; return }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { Log-Error '系统找不到 curl.exe'; return }
    if ($lvCombo.SelectedItems.Count -eq 0) { Log-Warn '请先选择要测试的端口'; return }
    foreach ($row in $lvCombo.SelectedItems) { $script:Queue.Enqueue($row.Tag); $row.SubItems[5].Text = '等待测试' }
    Log-Info "已排队测试 $($script:Queue.Count) 个端口"
    $probeTimer.Start()
}
function Set-ProbeResult($combo, [string]$message) {
    if (-not $script:Combos.Contains($combo)) { return }
    $script:TestResults[$combo.Listener] = $message
    foreach ($row in $lvCombo.Items) { if ([object]::ReferenceEquals($row.Tag,$combo)) { $row.SubItems[5].Text = $message; break } }
}
function Update-ExitTests {
    foreach ($task in @($script:Jobs.ToArray())) {
        if (-not $task.Process.HasExited) { continue }
        try {
            $code = $task.Process.ExitCode
            $raw = $task.Output.Result
            if ($code -eq 28) { $result = '请求超时' }
            elseif ($code -eq 7) { $result = '本地端口连接失败' }
            elseif ($code -eq 22) { $result = '检测服务 HTTP 错误' }
            elseif ($code -ne 0) { $result = "连接失败 ($code)" }
            else {
                $validIp = $null; $address = ''
                try { $address = [string](ConvertFrom-Json $raw -ErrorAction Stop).ip } catch {}
                if ([Net.IPAddress]::TryParse($address,[ref]$validIp)) { $result = "$address · $($task.Watch.ElapsedMilliseconds) ms" }
                else { $result = '检测服务返回无效 IP' }
            }
            Set-ProbeResult $task.Combo ("$result · " + (Get-Date -Format 'HH:mm:ss'))
        } finally { $task.Process.Dispose(); [void]$script:Jobs.Remove($task) }
    }
    while ($script:Queue.Count -and $script:Jobs.Count -lt 3) {
        $combo = $script:Queue.Dequeue()
        if (-not $script:Combos.Contains($combo)) { continue }
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = 'curl.exe'; $info.UseShellExecute = $false; $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
        $info.Arguments = '-q -fsS --noproxy "" --max-time 15 --proxy socks5h://127.0.0.1:' + [int]$combo.Port + ' https://ipinfo.io/json'
        try {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $proc = [Diagnostics.Process]::Start($info)
            [void]$script:Jobs.Add([pscustomobject]@{ Process=$proc; Output=$proc.StandardOutput.ReadToEndAsync()
                Error=$proc.StandardError.ReadToEndAsync(); Combo=$combo; Watch=$watch })
            Set-ProbeResult $combo '检测中…'
        } catch { Set-ProbeResult $combo '无法启动检测' }
    }
    if (-not $script:Jobs.Count -and -not $script:Queue.Count) { $probeTimer.Stop(); Log-Info '出口检测完成' }
}
function Stop-ExitTests {
    $probeTimer.Stop(); $script:Queue.Clear()
    foreach ($task in $script:Jobs) {
        try { if (-not $task.Process.HasExited) { $task.Process.Kill() } } catch {}
        $task.Process.Dispose()
    }
    $script:Jobs.Clear()
}
function Restore-PreviousChange {
    if (-not [IO.File]::Exists($script:UndoFile)) { Log-Warn '尚无可撤销的修改'; return }
    try {
        $undo = [IO.File]::ReadAllText($script:UndoFile) | ConvertFrom-Json
        if ($undo.target -ne $script:ConfigFile -or $undo.after -ne $script:DataDigest -or $undo.afterConfig -ne $script:ConfigDigest) { throw '快照和当前文件版本不一致' }
        Set-LibraryJson $undo.library
        if ($undo.existed) { [void](Save-Change '撤销修改' $undo.config -Restore) }
        else { [void](Save-Change '撤销修改' '' -Restore -RemoveConfig) }
    } catch { Log-Error "撤销失败：$($_.Exception.Message)" }
}

function Import-Links([bool]$nodeMode) {
    if ($nodeMode) { $inputBox=$txtNodeIn; $custom=$txtNodeCustomName; $status=$lblNodeMsg; $list=$script:FastNodes }
    else { $inputBox=$txtProxyIn; $custom=$txtProxyCustomName; $status=$lblProxyMsg; $list=$script:ResProxies }
    $lines = @(Split-InputLinks $inputBox.Text $nodeMode)
    if (-not $lines.Count) { $status.Text = '请先粘贴链接'; return }
    $seen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($item in $list) { [void]$seen.Add((Rename-YamlName $item.Yaml '_')) }
    $newItems = @(); $retry = @(); $notes = @(); $duplicates=0
    for ($i=0; $i -lt $lines.Count; $i++) {
        try {
            $item = if ($nodeMode) { Parse-NodeLink $lines[$i] } else { Parse-ProxyLink $lines[$i] ([string]$cmbBareType.SelectedItem) }
            if (-not $seen.Add((Rename-YamlName $item.Yaml '_'))) { $duplicates++; $notes += "第 $($i+1) 条 · 已有相同配置"; continue }
            $name = Get-CustomDesiredName $custom.Text.Trim() $lines.Count ($i+1) $item.Name
            $newItems += [pscustomobject]@{ Item=$item; Name=$name }
            $notes += "第 $($i+1) 条 · 新增 $name"
        } catch { $retry += $lines[$i]; $notes += "第 $($i+1) 条 · 解析失败，请检查链接格式" }
    }
    $summary = "新增 $($newItems.Count) 条，重复 $duplicates 条，失败 $($retry.Count) 条"
    if ($lines.Count -gt 1) {
        $dlg = New-Object Windows.Forms.Form
        try {
            $dlg.Text = '导入预览'; $dlg.StartPosition = 'CenterParent'; $dlg.Font = $script:FontNormal
            $dlg.ClientSize = New-Object Drawing.Size(490,310); $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false
            [void](New-Lbl $dlg $summary 12 10 466 $true)
            $detail = New-Txt $dlg 12 40 466 212 $true; $detail.ReadOnly = $true; $detail.Lines = [string[]]$notes
            $ok = New-Btn $dlg '确认导入' 263 263 100 'primary'; $ok.DialogResult = 'OK'; $dlg.AcceptButton = $ok
            $cancel = New-Btn $dlg '取消' 374 263 100; $cancel.DialogResult = 'Cancel'; $dlg.CancelButton = $cancel
            if ($dlg.ShowDialog($form) -ne 'OK') { return }
        } finally { $dlg.Dispose() }
    }
    foreach ($entry in $newItems) {
        $item = $entry.Item
        $newName = Ensure-UniqueNameAnywhere $entry.Name $null
        $item.Yaml = Rename-YamlName $item.Yaml $newName; $item.Name = $newName
        [void]$list.Add($item)
    }
    if ($newItems.Count -and -not (Save-Change '导入素材')) { $status.Text = '保存失败，详情见日志'; return }
    $inputBox.Text = $retry -join "`r`n"
    if (-not $retry.Count) { $custom.Clear() }
    $status.Text = $summary
    if ($retry.Count) { Log-Warn "$summary，输入框已保留失败项" } else { Log-Info $summary }
}

$script:TestResults = @{}
$script:Queue = New-Object Collections.Queue
$script:Jobs = New-Object Collections.ArrayList
$probeTimer = New-Object Windows.Forms.Timer
$probeTimer.Interval = 200
$probeTimer.Add_Tick({ Update-ExitTests })
$script:ShowLogs = $false
$footer = New-Object Windows.Forms.Panel
$footer.Height = 36; $footer.Dock = 'Bottom'; $form.Controls.Add($footer)
$lblLatest = New-Lbl $footer '就绪' 12 7 720
$lblLatest.AutoEllipsis = $true
$undoDelete = New-Object Windows.Forms.LinkLabel
$undoDelete.Text = '撤销删除'; $undoDelete.TextAlign = 'MiddleCenter'
$undoDelete.SetBounds(0,2,76,30); $undoDelete.Visible = $false
$footer.Controls.Add($undoDelete)
$undoDelete.Add_LinkClicked({ Restore-PreviousChange })
$btnLogToggle = New-Btn $footer '展开日志' 0 2 96
$btnLogToggle.Add_Click({ $script:ShowLogs = -not $script:ShowLogs; Resize-Workspace })
$tabs.Anchor = 'Top,Left'; $logGroup.Anchor = 'Top,Left'
function Resize-Workspace {
    $w = $form.ClientSize.Width; $h = $form.ClientSize.Height
    $btnLogToggle.Left = $w - 108; $undoDelete.Left = $w - 190
    $lblLatest.Width = [Math]::Max(20,$w-205)
    $logGroup.Visible = $script:ShowLogs
    $logHeight = 0
    if ($script:ShowLogs) {
        $logHeight = [Math]::Min(165,[Math]::Max(78,$h-505)); $btnLogToggle.Text = '收起日志'
        $logGroup.SetBounds(10,$h-36-$logHeight,$w-20,$logHeight)
        $rtbLog.SetBounds(10,21,$w-40,$logHeight-61)
        $buttons = @($btnLogCopy,$btnLogClear,$btnLogOpen,$btnLogDir)
        for ($i=0;$i -lt 4;$i++) { $buttons[$i].SetBounds(10+138*$i,$logHeight-35,132,28) }
    } else { $btnLogToggle.Text = '展开日志' }
    $tabs.SetBounds(10,60,$w-20,[Math]::Max(100,$h-101-$logHeight))
}
function Resize-ImportPage($page,$list,$preview,$copy,$rename,$delete,$toggle) {
    $w = $page.ClientSize.Width; $h = $page.ClientSize.Height
    if ($w -lt 300) { return }
    $size = if ($toggle.Checked) { [Math]::Max(0,[Math]::Min(155,[int](($h-$list.Top-85)*0.6))) } else { 0 }
    $y = [Math]::Max($list.Top+24,$h-46-$size)
    if ($page -eq $tabNode) { $txtNodeIn.Width=$w-24; $txtNodeCustomName.Width=$w-174 }
    else { $txtProxyIn.Width=$w-24; $txtProxyCustomName.Width=$w-174 }
    $list.SetBounds(12,$list.Top,[Math]::Max(150,$w-24),$y-$list.Top-8)
    $rename.SetBounds(12,$y,100,30); $copy.SetBounds(122,$y,120,30)
    $delete.SetBounds(252,$y,98,30); $toggle.SetBounds(365,$y,130,30)
    $preview.Visible = $toggle.Checked
    if ($toggle.Checked) { $preview.SetBounds(12,$y+36,$w-24,[Math]::Max(10,$size-2)) }
    $area = [Math]::Max(100,$list.ClientSize.Width-24)
    $list.Columns[0].Width = 82; $list.Columns[1].Width = [int](($area-82)*0.53)
    $list.Columns[2].Width = [Math]::Max(45,$area-$list.Columns[1].Width-82)
    $selected = $list.SelectedItems.Count -eq 1
    foreach ($b in @($copy,$rename,$delete)) { $b.Enabled = $selected }
}
function Resize-Node { Resize-ImportPage $tabNode $lvFast $txtFastYaml $btnFastCopy $btnFastRename $btnFastDel $showNode }
function Resize-Proxy { Resize-ImportPage $tabProxy $lvRes $txtResYaml $btnResCopy $btnResRename $btnResDel $showProxy }
$showNode = New-Object Windows.Forms.CheckBox; $showNode.Text = '显示 YAML 详情'; $tabNode.Controls.Add($showNode)
$showProxy = New-Object Windows.Forms.CheckBox; $showProxy.Text = '显示 YAML 详情'; $tabProxy.Controls.Add($showProxy)
foreach ($ctl in @($lvFast,$lvRes,$txtFastYaml,$txtResYaml,$lvCombo,$btnComboEdit,$btnComboDel,$btnComboRename)) { $ctl.Anchor = 'Top,Left' }
$showNode.Add_CheckedChanged({ Resize-Node }); $showProxy.Add_CheckedChanged({ Resize-Proxy })
$tabNode.Add_SizeChanged({ Resize-Node }); $tabProxy.Add_SizeChanged({ Resize-Proxy })
$lvFast.Add_SelectedIndexChanged({ Resize-Node; if (-not $lvFast.SelectedItems.Count) { $txtFastYaml.Clear() } })
$lvRes.Add_SelectedIndexChanged({ Resize-Proxy; if (-not $lvRes.SelectedItems.Count) { $txtResYaml.Clear() } })
$btnBatch = New-Btn $tabCombo '批量创建…' 0 0 110
$btnSwitch = New-Btn $tabCombo '换入口…' 0 0 105
$btnProbe = New-Btn $tabCombo '测试出口' 0 0 105
$btnAddress = New-Btn $tabCombo '复制地址' 0 0 100
$btnBatch.Add_Click({ Show-BatchDialog $false }); $btnSwitch.Add_Click({ Show-BatchDialog $true })
$btnProbe.Add_Click({ Start-ExitTests })
$btnAddress.Add_Click({
    $lines = @($lvCombo.SelectedItems | ForEach-Object { "127.0.0.1:$($_.Tag.Port)" })
    if ($lines.Count) { [Windows.Forms.Clipboard]::SetText(($lines -join "`r`n")); Log-Ok "已复制 $($lines.Count) 个地址" }
})
$btnComboEdit.Text = '修改'; $btnComboRename.Text = '改出口名'; $btnComboDel.Text = '删除'
$btnFastRename.Text = '重命名'; $btnResRename.Text = '重命名'
$btnFastCopy.Text = '复制 YAML'; $btnResCopy.Text = '复制 YAML'
$lvCombo.HideSelection = $false
[void]$lvCombo.Columns.Add('出口检测',235)
function Update-PortActions {
    $count = $lvCombo.SelectedItems.Count
    $btnComboEdit.Enabled = $count -eq 1; $btnComboRename.Enabled = $count -eq 1
    foreach ($b in @($btnAddress,$btnProbe,$btnComboDel)) { $b.Enabled = $count -gt 0 }
    $btnSwitch.Enabled = $count -gt 0 -and @($lvCombo.SelectedItems | Where-Object { $_.Tag.Kind -ne 'combo' }).Count -eq 0
    $btnComboDel.Text = if ($count -gt 1) { "删除 ($count)" } else { '删除' }
}
function Resize-PortPage {
    $w = $tabCombo.ClientSize.Width; $h = $tabCombo.ClientSize.Height
    if ($w -lt 300) { return }
    $col = [int](($w-190)/2)
    $cmbFast.SetBounds(12,66,$col,26); $cmbRes.SetBounds(24+$col,66,$col,26)
    $labRes.Left = $cmbRes.Left; $labPort.Left = 36+2*$col; $txtPort.Left = $labPort.Left
    $btnBatch.SetBounds($w-134,98,122,30); $btnComboAdd.SetBounds($w-290,98,146,30)
    $txtProxyCustom.Width = [Math]::Max(80,$w-511)
    $bottom = [Math]::Max(230,$h-40)
    $lvCombo.SetBounds(12,179,$w-24,$bottom-187)
    $btnComboEdit.SetBounds(12,$bottom,72,30); $btnComboRename.SetBounds(92,$bottom,92,30)
    $btnSwitch.SetBounds(192,$bottom,100,30); $btnProbe.SetBounds(300,$bottom,100,30)
    $btnAddress.SetBounds(408,$bottom,98,30); $btnComboDel.SetBounds($w-115,$bottom,103,30)
    $flex = [Math]::Max(210,$lvCombo.ClientSize.Width-398)
    $widths = @(76,94,[int]($flex*0.36),[int]($flex*0.32),[int]($flex*0.32),201)
    for ($i=0;$i -lt $widths.Count;$i++) { $lvCombo.Columns[$i].Width = $widths[$i] }
}
$tabCombo.Add_SizeChanged({ Resize-PortPage }); $lvCombo.Add_SelectedIndexChanged({ Update-PortActions })

function Resize-RunPage {
    $w=$tabRun.ClientSize.Width; $h=$tabRun.ClientSize.Height
    if ($w -lt 300) { return }
    $txtRunExe.SetBounds(12,36,$w-144,26); $btnExePick.SetBounds($w-122,33,110,30)
    $btnTail.SetBounds(12,$h-40,110,30); $txtLog.SetBounds(12,202,$w-24,[Math]::Max(28,$h-252))
    $lblCfgPath.Width=$w-24
}
foreach ($ctl in @($btnTail,$txtLog,$txtRunExe,$btnExePick)) { $ctl.Anchor = 'Top,Left' }
$tabRun.Add_SizeChanged({ Resize-RunPage })
$lblCfgPath.AutoEllipsis = $true; $lblRunStatus.AutoSize = $false
$lblRunStatus.SetBounds(12,141,800,25)
$form.Add_ClientSizeChanged({ Resize-Workspace })
$tabs.Add_SelectedIndexChanged({ Resize-Node; Resize-Proxy; Resize-PortPage; Resize-RunPage })
$form.Add_Shown({ Resize-Workspace; Resize-Node; Resize-Proxy; Resize-PortPage; Resize-RunPage; Update-PortActions })
$form.Add_FormClosed({ Stop-ExitTests })
$area = [Windows.Forms.Screen]::FromControl($form).WorkingArea
$form.MinimumSize = New-Object Drawing.Size(985,590)
$form.Size = New-Object Drawing.Size([Math]::Min(1120,$area.Width),[Math]::Min(840,$area.Height))
Resize-Workspace

try {
    Initialize-Library
    Update-ModeUI
    if ([IO.File]::Exists($script:OwnerFile)) {
        try {
            $owner = [IO.File]::ReadAllText($script:OwnerFile) | ConvertFrom-Json
            $prior = Get-Process -Id $owner.pid -ErrorAction Stop
            if ($prior.Path -eq $owner.exe -and $prior.StartTime.ToUniversalTime().Ticks.ToString() -eq $owner.started -and
                [IO.Path]::GetDirectoryName([string]$owner.config) -eq $script:BaseDir) {
                $script:MihomoProc = $prior; $script:RunningDigest = $owner.digest; $script:RunningConfig = $owner.config
                $txtRunExe.Text = $prior.Path
                $lblHeadStatus.Text = "● Mihomo 运行中（PID $($prior.Id)）"
                $lblHeadStatus.ForeColor = [Drawing.Color]::LightGreen
            }
        } catch { Log-Info '上次启动的内核已退出' }
    }
    Log-Info "已载入 $($script:FastNodes.Count) 个节点、$($script:ResProxies.Count) 个住宅 IP、$($script:Combos.Count) 个端口"
    Update-RunActions
    [void]$form.ShowDialog()
} catch {
    Write-ErrLog "窗口运行失败: $($_.Exception.Message)`r`n$($_.ScriptStackTrace)"
    try { Log-Error "窗口运行失败：$($_.Exception.Message)" } catch {}
    [System.Windows.Forms.MessageBox]::Show("出错了: $($_.Exception.Message)`r`n详情看同文件夹 mihomo-tool-error.log", 'Mihomo 工具') | Out-Null
    exit 1
}

finally { $guiLock.ReleaseMutex(); $guiLock.Dispose() }
