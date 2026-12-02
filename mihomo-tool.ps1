# ============================================================
# Mihomo 住宅组合工具 (Windows 本地版) v15 无头版 + 单独端口 + 默认读 config.yaml + 自动写回 + 添加时可自定义名称 + 列表可重命名 + 组合/端口可修改 + 组合出口代理名可自定义/可重命名 + 组合列表可多选批量删除
# 功能: 节点链接转换 / 代理链接转换 / 组合或单独生成配置 / 启动停止
# 配置文件固定就叫 config.yaml, 不用加载、不用填文件名、没有预览/保存/复制按钮: 工具启动时默认自动读取同文件夹的 config.yaml 装入列表; 列表有任何改动(转换/删除/添加端口/删除端口)都会自动写回同文件夹的 config.yaml; 第 4 页检查/启动也直接用这个 config.yaml
# 第 3 页三种端口: 组合(高速节点->住宅IP) / 仅高速节点单独一个端口 / 仅住宅IP单独一个端口, 不用组合也行
# 日志: 窗口底部全局日志面板 + 同文件夹 tool-log.txt 落盘
# 用法: 本文件与 mihomo.exe 放同一文件夹, 直接启动本 ps1 即可, 全程无头:
#       启动瞬间先藏掉并脱离控制台, 再以 CreateNoWindow(不分配控制台)方式
#       在后台重拉一个只跑 GUI 的进程, 不留 cmd / PowerShell 黑窗, 不用再靠 vbs 中转。
# 注意: 启动本工具不会顺带启动 Mihomo, Mihomo 只在第 4 页手动点「启动 Mihomo」才跑。
# 数据: 列表自动存同文件夹 tool-data.json
# ============================================================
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
function Write-ErrLog([string]$msg) {
    try { Add-Content -LiteralPath $script:ErrorLog -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch {}
}
function Add-Log([string]$level, [string]$msg) {
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format 'HH:mm:ss'), $level, $msg
    try { Add-Content -LiteralPath $script:ToolLog -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), "[$level] $msg") -Encoding UTF8 } catch {}
    if ($level -eq 'ERROR') { Write-ErrLog $msg }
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
function Write-ConfigAuto([string]$reason) {
    try {
        if ((Repair-ComboPorts '写入 config.yaml 前') -gt 0) { Save-State }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($script:ConfigFile, (Build-Config), $utf8NoBom)
        Log-Ok "已自动写入 config.yaml（$reason）：$($script:ConfigFile)"
    } catch { Log-Error "自动写入 config.yaml 失败：$($_.Exception.Message)" }
}
function Save-State() {
    try {
        $data = [ordered]@{ fast = @($script:FastNodes); res = @($script:ResProxies); combos = @($script:Combos) }
        ($data | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $script:DataFile -Encoding UTF8
    } catch { Log-Error "保存数据失败: $($_.Exception.Message)" }
}
function Load-State() {
    if (-not (Test-Path -LiteralPath $script:DataFile)) { return }
    try {
        $data = Get-Content -LiteralPath $script:DataFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($x in @($data.fast))   { if ($x) { [void]$script:FastNodes.Add([PSCustomObject]@{ Name = $x.Name; Proto = $x.Proto; Addr = $x.Addr; Yaml = $x.Yaml }) } }
        foreach ($x in @($data.res))    { if ($x) { [void]$script:ResProxies.Add([PSCustomObject]@{ Name = $x.Name; Proto = $x.Proto; Addr = $x.Addr; Yaml = $x.Yaml }) } }
        foreach ($x in @($data.combos)) { if ($x) { $kind = 'combo'; if ($x.PSObject.Properties['Kind'] -and $x.Kind) { $kind = [string]$x.Kind }; $fn = ''; if ($x.FastName) { $fn = [string]$x.FastName }; $rn = ''; if ($x.ResName) { $rn = [string]$x.ResName }; [void]$script:Combos.Add([PSCustomObject]@{ Kind = $kind; FastName = $fn; ResName = $rn; ProxyName = $x.ProxyName; Listener = $x.Listener; Port = [int]$x.Port }) } }
    } catch { Write-ErrLog "读取数据失败: $($_.Exception.Message)" }
    [void](Repair-ComboPorts '读取上次保存的数据时')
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
    $t.Size = New-Object System.Drawing.Size($w, $h)
    $t.Multiline = $multi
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
    return $lv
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
$tabNode  = New-Tab '  1. 节点转换器  '
$tabProxy = New-Tab '  2. 代理链接转换器  '
$tabCombo = New-Tab '  3. 组合与配置  '
$tabRun   = New-Tab '  4. 启动 Mihomo  '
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
[void](New-Lbl $tabNode '粘贴 v2rayN 节点链接，一行一条（vmess / vless / trojan / ss / hysteria2 / tuic），长链接被换行拆断会自动拼回：' 12 10 1040 $true)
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
[void](New-Lbl $tabNode '高速节点列表（点一行，下面看这条的 YAML）：' 12 190 1040 $true)
$lvFast = New-ListView $tabNode 12 214 1040 126
$btnFastDel = New-Btn $tabNode '删除选中' 12 348 110 'danger'
$btnFastCopy = New-Btn $tabNode '复制这条 YAML' 132 348 140
$btnFastRename = New-Btn $tabNode '重命名选中' 282 348 110
[void](New-Lbl $tabNode '选中节点的 YAML 预览：' 402 352 300 $true)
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
    Save-State
    Write-ConfigAuto '重命名高速节点后'
    Log-Ok "高速节点已重命名：$oldName -> $newName（组合引用已同步）"
})
$btnNodeClear.Add_Click({ $txtNodeIn.Text = ''; Log-Info '节点输入框已清空' })
$btnNodeDemo.Add_Click({
    $txtNodeIn.Text = "vless://8d3cd487-0000-4000-8000-000000000000@104.18.187.49:443?security=tls&sni=example.com&type=ws&host=example.com&path=%2Fws#示例-LAX-443-WS-TLS"
    Log-Info '已填入一条 vless 示例（假节点，只用来试转换）'
})
$btnNodeAdd.Add_Click({
    $lines = Split-InputLinks $txtNodeIn.Text $true
    if ($lines.Count -eq 0) { $lblNodeMsg.Text = '输入是空的'; Log-Warn '节点转换：输入为空'; return }
    $customName = $txtNodeCustomName.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($customName)) { Log-Info "节点转换开始：共 $($lines.Count) 条（用链接自带名字）" }
    else { Log-Info "节点转换开始：共 $($lines.Count) 条，自定义名称：$customName" }
    $ok = 0; $idx = 0
    foreach ($line in $lines) {
        $idx++
        try {
            $obj = Parse-NodeLink $line
            $parsedName = $obj.Name
            $want = Get-CustomDesiredName $customName $lines.Count $idx $parsedName
            $obj.Name = Ensure-UniqueNameAnywhere $want $null
            if ($obj.Name -ne $parsedName) { $obj.Yaml = Rename-YamlName $obj.Yaml $obj.Name }
            [void]$script:FastNodes.Add($obj); $ok++
            Log-Ok "节点 + $($obj.Proto)  $($obj.Name)  $($obj.Addr)"
        } catch { Log-Error "节点转换失败：$($_.Exception.Message)" }
    }
    Fill-ListView $lvFast $script:FastNodes
    Refresh-ComboBoxes
    Save-State
    if ($ok -gt 0) { Write-ConfigAuto '新增高速节点后'; $txtNodeCustomName.Text = '' }
    $lblNodeMsg.Text = "本次新增 $ok 条，失败 $($lines.Count - $ok) 条（详情看底部日志）"
    if ($ok -gt 0) { Log-Ok "节点转换完成：新增 $ok 条，高速节点共 $($script:FastNodes.Count) 条" }
})
$btnFastDel.Add_Click({
    if ($lvFast.SelectedItems.Count -eq 0) { Log-Warn '删除节点：还没选中任何一行'; return }
    $obj = $lvFast.SelectedItems[0].Tag
    [void]$script:FastNodes.Remove($obj)
    $txtFastYaml.Text = ''
    Fill-ListView $lvFast $script:FastNodes
    Refresh-ComboBoxes
    Save-State
    Write-ConfigAuto '删除高速节点后'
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
[void](New-Lbl $tabProxy '住宅 IP 列表（点一行，下面看这条的 YAML）：' 12 222 1040 $true)
$lvRes = New-ListView $tabProxy 12 246 1040 118
$btnResDel = New-Btn $tabProxy '删除选中' 12 372 110 'danger'
$btnResCopy = New-Btn $tabProxy '复制这条 YAML' 132 372 140
$btnResRename = New-Btn $tabProxy '重命名选中' 282 372 110
[void](New-Lbl $tabProxy '选中住宅 IP 的 YAML 预览：' 402 376 300 $true)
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
    Save-State
    Write-ConfigAuto '重命名住宅 IP 后'
    Log-Ok "住宅 IP 已重命名：$oldName -> $newName（组合引用已同步）"
})
$btnProxyClear.Add_Click({ $txtProxyIn.Text = ''; Log-Info '代理输入框已清空' })
$btnProxyDemo.Add_Click({
    $txtProxyIn.Text = "global.crp.apexae.top:25000:你的用户名:你的密码`r`nsocks5://user:pass@1.2.3.4:1080#示例住宅"
    Log-Info '已填入代理示例（假账号，只用来试转换）'
})
$btnProxyAdd.Add_Click({
    $lines = Split-InputLinks $txtProxyIn.Text $false
    if ($lines.Count -eq 0) { $lblProxyMsg.Text = '输入是空的'; Log-Warn '代理转换：输入为空'; return }
    $bare = 'socks5'; if ($null -ne $cmbBareType.SelectedItem) { $bare = $cmbBareType.SelectedItem.ToString() }
    $customName = $txtProxyCustomName.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($customName)) { Log-Info "代理转换开始：共 $($lines.Count) 条，裸格式按 $bare 转（用自动生成的名字）" }
    else { Log-Info "代理转换开始：共 $($lines.Count) 条，裸格式按 $bare 转，自定义名称：$customName" }
    $ok = 0; $idx = 0
    foreach ($line in $lines) {
        $idx++
        try {
            $obj = Parse-ProxyLink $line $bare
            $parsedName = $obj.Name
            $want = Get-CustomDesiredName $customName $lines.Count $idx $parsedName
            $obj.Name = Ensure-UniqueNameAnywhere $want $null
            if ($obj.Name -ne $parsedName) { $obj.Yaml = Rename-YamlName $obj.Yaml $obj.Name }
            [void]$script:ResProxies.Add($obj); $ok++
            Log-Ok "住宅IP + $($obj.Proto)  $($obj.Name)  $($obj.Addr)"
        } catch { Log-Error "代理转换失败：$($_.Exception.Message)" }
    }
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    Save-State
    if ($ok -gt 0) { Write-ConfigAuto '新增住宅 IP 后'; $txtProxyCustomName.Text = '' }
    $lblProxyMsg.Text = "本次新增 $ok 条，失败 $($lines.Count - $ok) 条（详情看底部日志）"
    if ($ok -gt 0) { Log-Ok "代理转换完成：新增 $ok 条，住宅 IP 共 $($script:ResProxies.Count) 条" }
})
$btnResDel.Add_Click({
    if ($lvRes.SelectedItems.Count -eq 0) { Log-Warn '删除住宅 IP：还没选中任何一行'; return }
    $obj = $lvRes.SelectedItems[0].Tag
    [void]$script:ResProxies.Remove($obj)
    $txtResYaml.Text = ''
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    Save-State
    Write-ConfigAuto '删除住宅 IP 后'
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
[void](New-Lbl $tabCombo '第一步：选高速节点（入口）' 12 40 320 $true)
$cmbFast = New-Object System.Windows.Forms.ComboBox
$cmbFast.Location = New-Object System.Drawing.Point(12, 66)
$cmbFast.Size = New-Object System.Drawing.Size(330, 26)
$cmbFast.DropDownStyle = 'DropDownList'
[void]$tabCombo.Controls.Add($cmbFast)
[void](New-Lbl $tabCombo '第二步：选住宅 IP（出口）' 362 40 330 $true)
$cmbRes = New-Object System.Windows.Forms.ComboBox
$cmbRes.Location = New-Object System.Drawing.Point(362, 66)
$cmbRes.Size = New-Object System.Drawing.Size(330, 26)
$cmbRes.DropDownStyle = 'DropDownList'
[void]$tabCombo.Controls.Add($cmbRes)
[void](New-Lbl $tabCombo '监听端口（自动排，可改）' 712 40 170 $true)
$txtPort = New-Txt $tabCombo 712 66 110 26 $false
$btnComboAdd = New-Btn $tabCombo '＋ 添加端口' 838 62 140 'primary'
[void](New-Lbl $tabCombo '出口代理名（可选，自定义）：' 12 102 190 $true)
$txtProxyCustom = New-Txt $tabCombo 202 100 430 26 $false
[void](New-Lbl $tabCombo '不填自动生成（组合：住宅-via-高速；单独：源代理名）；和已有名字重了自动加 -2' 642 102 410 $false 26)
$lblComboMsg = New-Lbl $tabCombo '组合要先转好节点和住宅 IP；单独模式只选其中一个就行。' 12 132 1040 $false 30
[void](New-Lbl $tabCombo '端口列表（组合 / 单独都在这里，AliasMode 里填 127.0.0.1 + 对应端口；Ctrl/Shift 可多选删除）：' 12 164 1040 $true)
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
$lblComboNote = New-Lbl $tabCombo '选中一行可修改（也可双击）或重命名出口代理名；Ctrl/Shift 可多选，点「删除选中端口」或按 Delete 批量删除；config.yaml 改动后自动写回' 482 528 570
$lblComboNote.Anchor = 'Bottom,Left'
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
            $viaBase = "$resName-via-$fastName"
            $via = $viaBase; $k = 2
            while ($true) {
                $dup = $false
                foreach ($c in $script:Combos) { if ($c.ProxyName -eq $via) { $dup = $true; break } }
                if (-not $dup) { break }
                $via = "$viaBase-$k"; $k++
            }
            $proxyName = $via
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
    Fill-ComboList
    Save-State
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
    Write-ConfigAuto '添加端口后'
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
    Save-State
    $txtPort.Text = [string](Get-NextPort)
    Write-ConfigAuto '删除端口后'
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
    Save-State
    $txtPort.Text = [string](Get-NextPort)
    Write-ConfigAuto '修改端口后'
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
    Save-State
    Write-ConfigAuto '重命名出口代理名后'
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
[void](New-Lbl $tabRun '配置文件：同文件夹 config.yaml（打开工具时自动读取，改动后自动写回，这里直接用它检查 / 启动，不用选文件）' 12 72 1040 $true)
$btnCheck = New-Btn $tabRun '检查配置 (-t)' 12 102 150
$btnStart = New-Btn $tabRun '▶ 启动 Mihomo' 172 102 150 'primary'
$btnStop = New-Btn $tabRun '■ 停止 Mihomo' 332 102 150 'danger'
$btnTest = New-Btn $tabRun '测试选中端口出口' 492 102 180
$btnBat = New-Btn $tabRun '生成隐藏启动入口' 682 102 180
$lblRunStatus = New-Lbl $tabRun '状态：未启动' 12 142 1040 $true 24
[void](New-Lbl $tabRun 'Mihomo 输出（启动后点「刷新输出」看 mihomo-run.log；测试出口前先在第 3 页端口列表里选中一行，测试会卡几秒属正常）：' 12 172 1040 $true 30)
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
    if (-not (Test-Path -LiteralPath $txtRunExe.Text)) { Log-Error '检查配置失败：找不到 mihomo.exe，先确认路径'; return }
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { Log-Error '检查配置失败：找不到同文件夹的 config.yaml，先在前 3 页转好节点并添加至少一个端口，它会自动生成'; return }
    Log-Info "正在检查配置：$($script:ConfigFile)"
    try {
        $oldEAP = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $out = & $txtRunExe.Text -t -f $script:ConfigFile 2>&1 | Out-String
        $ErrorActionPreference = $oldEAP
        $txtLog.Text = $out.Trim()
        if ($out -match 'fatal|error') { Log-Error '配置检查发现报错，详情看上方 Mihomo 输出框' }
        else { Log-Ok '配置检查通过（输出里没有 fatal/error）' }
    } catch { Log-Error "检查失败：$($_.Exception.Message)" }
})
# Mihomo 只在这里被手动点击时才启动, 工具启动时不自动拉起 Mihomo
$btnStart.Add_Click({
    if ($script:MihomoProc -ne $null -and -not $script:MihomoProc.HasExited) { Log-Warn 'Mihomo 已经在跑了，不重复启动'; return }
    if (-not (Test-Path -LiteralPath $txtRunExe.Text)) { Log-Error '启动失败：找不到 mihomo.exe，先确认路径'; return }
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { Log-Error '启动失败：找不到同文件夹的 config.yaml，先在前 3 页转好节点并添加至少一个端口，它会自动生成'; return }
    try {
        Remove-Item -LiteralPath $script:RunLog -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath ($script:RunLog + '.err') -Force -ErrorAction SilentlyContinue
    } catch {}
    try {
        $script:MihomoProc = Start-Process -FilePath $txtRunExe.Text -ArgumentList ('-f "' + $script:ConfigFile + '"') -WorkingDirectory $script:BaseDir -WindowStyle Hidden -PassThru -RedirectStandardOutput $script:RunLog -RedirectStandardError ($script:RunLog + '.err')
        $script:ExitLogged = $false
        $lblRunStatus.Text = "状态：运行中（PID $($script:MihomoProc.Id)）"
        $lblHeadStatus.Text = "● Mihomo 运行中（PID $($script:MihomoProc.Id)）"
        $lblHeadStatus.ForeColor = [System.Drawing.Color]::FromArgb(110, 231, 183)
        Log-Ok "Mihomo 已启动，PID $($script:MihomoProc.Id)，配置：$($script:ConfigFile)"
    } catch { Log-Error "启动失败：$($_.Exception.Message)" }
})
$btnStop.Add_Click({
    if ($script:MihomoProc -ne $null -and -not $script:MihomoProc.HasExited) {
        Stop-Process -Id $script:MihomoProc.Id -Force
        Log-Warn 'Mihomo 已停止'
    } else { Log-Warn 'Mihomo 没在跑，无需停止' }
    $lblRunStatus.Text = '状态：未启动'
    $lblHeadStatus.Text = '● Mihomo 未启动'
    $lblHeadStatus.ForeColor = [System.Drawing.Color]::FromArgb(252, 211, 77)
    Show-RunLog
})
$btnTest.Add_Click({
    if ($lvCombo.SelectedItems.Count -eq 0) { Log-Warn '测试出口：先到第 3 页端口列表里选中一行，再回来测试'; return }
    $c = $lvCombo.SelectedItems[0].Tag
    Log-Info "正在测 127.0.0.1:$($c.Port) 的出口（$($c.ProxyName)，最长等 15 秒）..."
    $form.Cursor = 'WaitCursor'
    try {
        $oldEAP = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $out = & curl.exe -s -m 15 -x "socks5h://127.0.0.1:$($c.Port)" 'https://ipinfo.io/json' 2>&1 | Out-String
        $ErrorActionPreference = $oldEAP
        if ([string]::IsNullOrWhiteSpace($out)) { Log-Error "端口 $($c.Port) 没测到结果：Mihomo 没启动，或这条链不通" }
        else {
            $txtLog.Text = $out.Trim()
            $ipLine = ''
            try { $ipLine = ($out | ConvertFrom-Json).ip } catch {}
            if ($ipLine) { Log-Ok "端口 $($c.Port) 出口 IP：$ipLine（完整结果看上方输出框）" }
            else { Log-Ok "端口 $($c.Port) 测试有返回，完整结果看上方输出框" }
        }
    } catch { Log-Error "测试失败：$($_.Exception.Message)" }
    finally { $form.Cursor = 'Default' }
})
$btnBat.Add_Click({
    $psName = Split-Path -Leaf $PSCommandPath
    $vbsPath = Join-Path $script:BaseDir 'Mihomo-Tool.vbs'
    $batPath = Join-Path $script:BaseDir 'Mihomo-Tool.bat'
    # 备用入口: 本 ps1 直接启动已是无头模式, 一般不用 vbs; 留着它只是多一个备用双击入口
    # VBS 原理: wscript 以窗口样式 0 (隐藏) 拉起 PowerShell, 同样没有 cmd 黑窗
    $vbsLines = @(
        'Set sh = CreateObject("WScript.Shell")'
        'Set fso = CreateObject("Scripting.FileSystemObject")'
        'sh.CurrentDirectory = fso.GetParentFolderName(WScript.ScriptFullName)'
        ('cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File " & Chr(34) & sh.CurrentDirectory & "\' + $psName + '" & Chr(34)')
        'sh.Run cmd, 0, False'
    )
    [System.IO.File]::WriteAllText($vbsPath, ($vbsLines -join "`r`n") + "`r`n", [System.Text.Encoding]::ASCII)
    Log-Ok "已生成备用隐藏启动器：$vbsPath —— 双击 vbs 也可打开；直接启动 ps1 本身已是无头模式，不用 vbs 也没有黑窗"
    # bat 只作备用: 它转手调 vbs, 自己会闪一下就关; 日常用 vbs 或 lnk, 不要用 bat
    $bat = "@echo off`r`ncd /d %~dp0`r`nwscript.exe `"%~dp0Mihomo-Tool.vbs`"`r`n"
    [System.IO.File]::WriteAllText($batPath, $bat, [System.Text.Encoding]::ASCII)
    Log-Info "已同步更新备用 $batPath（双击 bat 仍会闪一下，要完全无黑窗请用 vbs）"
    # 再建一个快捷方式: 目标是 wscript + vbs, 双击同样无黑窗, 图标更好认
    try {
        $lnkPath = Join-Path $script:BaseDir 'Mihomo-Tool.lnk'
        $ws = New-Object -ComObject WScript.Shell
        $lnk = $ws.CreateShortcut($lnkPath)
        $lnk.TargetPath = 'wscript.exe'
        $lnk.Arguments = '"' + $vbsPath + '"'
        $lnk.WorkingDirectory = $script:BaseDir
        $lnk.Description = 'Mihomo 住宅组合工具 (隐藏启动, 无 cmd 窗口)'
        $lnk.Save()
        Log-Ok "已生成快捷方式：$lnkPath —— 也可以双击它打开，同样没有 cmd 窗口"
    } catch { Log-Warn "快捷方式生成失败（不影响用 vbs）：$($_.Exception.Message)" }
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1500
$timer.Add_Tick({
    if ($script:MihomoProc -ne $null) {
        if ($script:MihomoProc.HasExited) {
            $lblRunStatus.Text = "状态：已退出（代码 $($script:MihomoProc.ExitCode)）"
            $lblHeadStatus.Text = '● Mihomo 已退出'
            $lblHeadStatus.ForeColor = [System.Drawing.Color]::FromArgb(252, 165, 165)
            if (-not $script:ExitLogged) {
                $script:ExitLogged = $true
                Log-Warn "Mihomo 进程已退出（代码 $($script:MihomoProc.ExitCode)），输出看第 4 页「刷新输出」"
            }
        } else {
            $lblRunStatus.Text = "状态：运行中（PID $($script:MihomoProc.Id)）"
        }
    }
})
$timer.Start()
$form.Add_FormClosing({
    if ($script:MihomoProc -ne $null -and -not $script:MihomoProc.HasExited) {
        $r = [System.Windows.Forms.MessageBox]::Show('Mihomo 还在跑，关窗口时要一起停掉吗？', '提示', 'YesNo')
        if ($r -eq 'Yes') { try { Stop-Process -Id $script:MihomoProc.Id -Force; Log-Warn '关窗口时已一并停止 Mihomo' } catch {} }
    }
    Log-Info '工具关闭，数据已保存'
    Save-State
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
        $combo = [PSCustomObject]@{ Kind = $kind; FastName = $fastName; ResName = $resName; ProxyName = $proxyName; Listener = (Get-NextListenerName); Port = $port }
        [void]$script:Combos.Add($combo); $addPorts++
    }
    [void](Repair-ComboPorts '读取 config.yaml 时')
    Fill-ListView $lvFast $script:FastNodes
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    Save-State
    Log-Ok "已自动读取同文件夹 config.yaml：高速节点 $addFast 条、住宅 IP $addRes 条、端口 $addPorts 条（跳过 $skipPorts 条）"
    return $true
}
# ---------------- 初始化并显示 ----------------
try {
    Load-State
    Fill-ListView $lvFast $script:FastNodes
    Fill-ListView $lvRes $script:ResProxies
    Refresh-ComboBoxes
    Update-ModeUI
    Log-Info "工具已启动，目录：$($script:BaseDir)"
    Log-Info '无头模式：工具在后台无控制台进程里运行；Mihomo 未自动启动，需要时到第 4 页手动点「启动 Mihomo」'
    Log-Info "已载入：高速节点 $($script:FastNodes.Count) 条、住宅 IP $($script:ResProxies.Count) 条、端口 $($script:Combos.Count) 条（含组合与单独）"
    Log-Info '配置文件不用加载、不用填名、不用保存：打开工具时已默认读同文件夹 config.yaml，之后改动列表会自动写回 config.yaml，第 4 页直接用它检查 / 启动'
    $loadedCfg = Load-ConfigYamlOnStart
    if (-not $loadedCfg) { Log-Info "未从 config.yaml 装入：当前列表为上次保存的 高速节点 $($script:FastNodes.Count) 条、住宅 IP $($script:ResProxies.Count) 条、端口 $($script:Combos.Count) 条" }
    if (Test-Path -LiteralPath (Join-Path $script:BaseDir 'mihomo.exe')) { Log-Info '已找到同文件夹的 mihomo.exe' }
    else { Log-Warn '同文件夹没找到 mihomo.exe，启动前请在第 4 页确认 exe 路径' }
    [void]$form.ShowDialog()
} catch {
    Write-ErrLog "窗口运行失败: $($_.Exception.Message)`r`n$($_.ScriptStackTrace)"
    try { Log-Error "窗口运行失败：$($_.Exception.Message)" } catch {}
    [System.Windows.Forms.MessageBox]::Show("出错了: $($_.Exception.Message)`r`n详情看同文件夹 mihomo-tool-error.log", 'Mihomo 工具') | Out-Null
    exit 1
}
