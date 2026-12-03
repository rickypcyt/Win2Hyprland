<#
  Win2Hyprland - try it, keep it or remove it.

    irm https://raw.githubusercontent.com/rickypcyt/Win2Hyprland/main/try.ps1 | iex

  What it does:
    1. Installs what's missing with winget: GlazeWM (+ Zebar), AutoHotkey v2,
       JetBrainsMono Nerd Font. Remembers what it installed.
    2. Downloads this repo to %LOCALAPPDATA%\Win2Hyprland and adapts the config
       to your PC (paths, Windows Terminal instead of my Alacritty+Arch setup).
    3. Points ~\.glzr at it (your old ~\.glzr is kept aside and restored later).
    4. Starts GlazeWM and opens a small tour window that ticks off each
       shortcut as you try it.

  Nothing starts with Windows unless you press K (keep) in the tour.
  Uninstall restores everything:
    Start menu > Win2Hyprland > Uninstall
    or: & ([scriptblock]::Create((irm https://raw.githubusercontent.com/rickypcyt/Win2Hyprland/main/try.ps1))) -Uninstall

  Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without BOM.
#>
param(
    [switch]$Uninstall,
    [switch]$Tutorial,
    [switch]$Keep,
    [switch]$SelfTest,
    [string]$Source,          # use a local copy of the repo instead of downloading (testing)
    [string]$Branch = 'main'
)

$ErrorActionPreference = 'Stop'
$Repo      = 'rickypcyt/Win2Hyprland'
$Dir       = Join-Path $env:LOCALAPPDATA 'Win2Hyprland'
$StateFile = Join-Path $Dir '.try-state.json'
$GlzrLink  = Join-Path $env:USERPROFILE '.glzr'
$GlzrBak   = Join-Path $env:USERPROFILE '.glzr.before-win2hyprland'
$GlazeExe  = Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\glazewm.exe'
$GlazeCli  = Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\cli\glazewm.exe'
$ZebarExe  = Join-Path $env:ProgramFiles 'glzr.io\Zebar\zebar.exe'
$MenuDir   = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Win2Hyprland'
$RunKey    = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$RunName   = 'Win2Hyprland'

# ------------------------------------------------------------------ helpers
function Say([string]$t, [string]$c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Step([string]$t) { Write-Host ''; Write-Host "==> $t" -ForegroundColor Cyan }

function Read-State {
    if (Test-Path $StateFile) { try { return (Get-Content $StateFile -Raw | ConvertFrom-Json) } catch {} }
    return $null
}
function Save-State($s) {
    New-Item -ItemType Directory -Force $Dir | Out-Null
    [IO.File]::WriteAllText($StateFile, ($s | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
}

function Update-PathEnv {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
                [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Get-ShortPath([string]$p) {
    try {
        $fso = New-Object -ComObject Scripting.FileSystemObject
        if (Test-Path $p -PathType Container) { return $fso.GetFolder($p).ShortPath }
        return $fso.GetFile($p).ShortPath
    } catch { return $p }
}
function To-Slash([string]$p) { $p -replace '\\', '/' }

function Test-GlazeRunning { [bool](Get-Process glazewm -ErrorAction SilentlyContinue) }

function Get-JunctionTarget([string]$p) {
    if (-not (Test-Path $p)) { return $null }
    $i = Get-Item $p -Force
    if (-not ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
    $t = @($i.Target)[0]
    if ($t) { return $t.TrimEnd('\') }
    return ''
}
function Test-OurLink {
    $t = Get-JunctionTarget $GlzrLink
    return ($t -and ($t -ieq (Join-Path $Dir 'glzr')))
}
# Remove a junction without touching what it points to.
function Remove-Junction([string]$p) {
    if ($null -ne (Get-JunctionTarget $p)) { cmd /c rmdir "$p" | Out-Null }
}

function Test-Font {
    foreach ($k in 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts',
                   'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts') {
        $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
        if ($p -and ($p.PSObject.Properties.Name | Where-Object { $_ -like 'JetBrainsMono*N*F*' })) { return $true }
    }
    return $false
}
function Test-Ahk {
    (Test-Path (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe')) -or
    (Test-Path (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe'))
}

$Packages = @(
    @{ Id = 'glzr-io.glazewm';            Name = 'GlazeWM (tiling window manager)';   Test = { Test-Path $GlazeExe } }
    @{ Id = 'glzr-io.zebar';              Name = 'Zebar (top bar)';                   Test = { Test-Path $ZebarExe } }
    @{ Id = 'AutoHotkey.AutoHotkey';      Name = 'AutoHotkey v2 (extra shortcuts)';   Test = { Test-Ahk } }
    @{ Id = 'DEVCOM.JetBrainsMonoNerdFont'; Name = 'JetBrainsMono Nerd Font (bar icons)'; Test = { Test-Font } }
)

function Wait-Glaze([int]$seconds = 20) {
    for ($i = 0; $i -lt ($seconds * 4); $i++) {
        try {
            $c = New-Object Net.Sockets.TcpClient
            $c.Connect('127.0.0.1', 6123); $c.Close(); return $true
        } catch { Start-Sleep -Milliseconds 250 }
    }
    return $false
}

# Never kill GlazeWM: windows on hidden workspaces would stay invisible.
function Stop-Glaze {
    if (-not (Test-GlazeRunning)) { return }
    if (Test-Path $GlazeCli) { & $GlazeCli command wm-exit 2>$null | Out-Null }
    for ($i = 0; $i -lt 40 -and (Test-GlazeRunning); $i++) { Start-Sleep -Milliseconds 250 }
}

function Start-Glaze {
    Update-PathEnv        # so the bar and the helpers find glazewm/zebar
    Start-Process $GlazeExe -ArgumentList 'start'
    if (-not (Wait-Glaze)) { throw 'GlazeWM did not start. Look at ~\.glzr\glazewm\errors.log' }
}

function Start-Tour {
    Start-Process conhost.exe -ArgumentList "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$Dir\try.ps1`" -Tutorial"
}

function New-Shortcut([string]$path, [string]$target, [string]$arguments, [string]$desc) {
    $sh = New-Object -ComObject WScript.Shell
    $l = $sh.CreateShortcut($path)
    $l.TargetPath = $target; $l.Arguments = $arguments; $l.Description = $desc
    $l.WorkingDirectory = $env:USERPROFILE
    $l.Save()
}

# ------------------------------------------------------------------ adapt config
# The repo is my own setup. Make it work on any PC.
function Set-LocalConfig {
    $short = To-Slash (Get-ShortPath $Dir)
    $home8 = To-Slash (Get-ShortPath $env:USERPROFILE)
    $utf8  = New-Object Text.UTF8Encoding $false

    $cfgPath = Join-Path $Dir 'glzr\glazewm\config.yaml'
    $cfg = [IO.File]::ReadAllText($cfgPath)
    # Terminal: my Alacritty opens zsh inside WSL Arch. Use Windows Terminal instead.
    $cfg = $cfg -replace "shell-exec C:/PROGRA~1/ALACRI~1/ALACRI~1\.EXE --working-directory \S+ -e nvim'", "shell-exec wt.exe nvim'"
    $cfg = $cfg -replace "shell-exec C:/PROGRA~1/ALACRI~1/ALACRI~1\.EXE'", "shell-exec wt.exe'"
    $cfg = $cfg -replace "shell-exec C:/PROGRA~1/WezTerm/WEZTER~1\.EXE'", "shell-exec wt.exe'"
    # Paths with my username
    $cfg = $cfg.Replace('C:/Users/ricar/Win2Hyprland', $short)
    $cfg = $cfg.Replace('C:/Users/ricar', $home8)
    # Bar: absolute path (PATH may not be updated yet right after installing)
    if (Test-Path $ZebarExe) { $cfg = $cfg.Replace("'shell-exec zebar'", "'shell-exec $(To-Slash (Get-ShortPath $ZebarExe))'") }
    # Launcher: Win+Space only if Flow Launcher is installed
    if (-not (Test-Path (Join-Path $env:LOCALAPPDATA 'FlowLauncher\Flow.Launcher.exe'))) {
        $cfg = $cfg -replace "(?m)^  - commands: \['shell-exec [^']*Flow\.Launcher\.exe'\]\r?\n    bindings: \['lwin\+space'\]\r?\n", ''
    }
    [IO.File]::WriteAllText($cfgPath, $cfg, $utf8)

    # AutoHotkey: drop the keep-alive for my WSL Arch distro
    $ahkPath = Join-Path $Dir 'ahk\hotkeys.ahk'
    $ahk = [IO.File]::ReadAllText($ahkPath)
    $ahk = $ahk -replace "(?m)^Run 'wsl\.exe [^\r\n]*w2h-keepalive[^\r\n]*\r?\n", ''
    [IO.File]::WriteAllText($ahkPath, $ahk, $utf8)
}

# ------------------------------------------------------------------ install
function Invoke-Install {
    Clear-Host
    Say ''
    Say '  Win2Hyprland - try a Hyprland-style desktop on Windows' White
    Say '  ------------------------------------------------------' DarkGray
    $missing = @($Packages | Where-Object { -not (& $_.Test) })
    Say '  This will:'
    if ($missing) {
        Say '   - install with winget:'
        foreach ($p in $missing) { Say "       $($p.Name)" }
    } else { Say '   - install nothing (you already have everything)' }
    Say "   - download the config to $Dir"
    if ((Test-Path $GlzrLink) -and -not (Test-OurLink)) { Say "   - move your current ~\.glzr aside (restored on uninstall)" }
    Say '   - start GlazeWM and open a short tour'
    Say ''
    Say '  Nothing starts with Windows unless you choose to keep it.' DarkGray
    Say '  Uninstall restores everything (Start menu > Win2Hyprland > Uninstall).' DarkGray
    Say ''
    $ans = Read-Host '  Continue? [Y/n]'
    if ($ans -match '^(n|no)$') { Say '  Cancelled.'; return }

    $state = Read-State
    if (-not $state) {
        $state = [pscustomobject]@{ installed = @(); hadGlzr = $false; glazeWasRunning = $false; kept = $false; installedAt = (Get-Date).ToString('s') }
    }

    # 1. Apps
    if ($missing) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw 'winget not found. Install "App Installer" from the Microsoft Store and run this again.'
        }
        foreach ($p in $Packages) {
            if (& $p.Test) { continue }              # GlazeWM's installer may have brought Zebar already
            Step "Installing $($p.Name)"
            winget install --id $p.Id --exact --silent --accept-package-agreements --accept-source-agreements
            if (-not (& $p.Test)) { throw "Could not install $($p.Name) ($($p.Id))." }
            $state.installed = @($state.installed) + $p.Id
            Save-State $state
        }
    }

    # 2. Stop a GlazeWM that's already running (yours, or a previous try)
    if (Test-GlazeRunning) {
        if (-not (Test-OurLink)) { $state.glazeWasRunning = $true }
        Step 'Stopping the running GlazeWM'
        Stop-Glaze
    }

    # 3. Files
    Step 'Getting the config'
    $saved = $state
    if ($Source) {
        $src = (Resolve-Path $Source).Path
    } else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $tmp = Join-Path $env:TEMP ('w2h-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $tmp | Out-Null
        $zip = Join-Path $tmp 'repo.zip'
        Invoke-WebRequest -UseBasicParsing "https://github.com/$Repo/archive/refs/heads/$Branch.zip" -OutFile $zip
        Expand-Archive $zip -DestinationPath $tmp
        $src = (Get-ChildItem $tmp -Directory | Select-Object -First 1).FullName
    }
    if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
    New-Item -ItemType Directory -Force $Dir | Out-Null
    $skip = '.git', '.tmp', 'Claude outputs', 'nvim', 'zsh', 'alacritty', 'wezterm'
    Get-ChildItem $src -Force | Where-Object { $skip -notcontains $_.Name } |
        ForEach-Object { Copy-Item $_.FullName -Destination $Dir -Recurse -Force }
    Remove-Item (Join-Path $Dir 'ahk\local.ahk') -ErrorAction SilentlyContinue
    if ($tmp) { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    Save-State $saved
    $state = $saved
    Set-LocalConfig

    # 4. ~\.glzr -> our copy
    if (-not (Test-OurLink)) {
        if (Test-Path $GlzrLink) {
            if (Test-Path $GlzrBak) { throw "$GlzrBak already exists. Move it away and run this again." }
            Rename-Item $GlzrLink $GlzrBak
            $state.hadGlzr = $true
        }
        New-Item -ItemType Junction -Path $GlzrLink -Target (Join-Path $Dir 'glzr') | Out-Null
    }
    Save-State $state

    # 5. Start menu: tour + uninstall
    New-Item -ItemType Directory -Force $MenuDir | Out-Null
    New-Shortcut (Join-Path $MenuDir 'Win2Hyprland tour.lnk') 'conhost.exe' "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$Dir\try.ps1`" -Tutorial" 'Start Win2Hyprland and open the tour'
    New-Shortcut (Join-Path $MenuDir 'Uninstall Win2Hyprland.lnk') 'powershell.exe' "-NoProfile -ExecutionPolicy Bypass -File `"$Dir\try.ps1`" -Uninstall" 'Remove Win2Hyprland and restore your desktop'

    # 6. Go
    Step 'Starting GlazeWM'
    Start-Glaze
    Start-Tour
    Say ''
    Say '  Done! The tour is in the bottom-right corner.' Green
    Say '  Panic button: Ctrl+Alt+Shift+E quits the window manager.' DarkGray
    Say '  Remove it: Start menu > Win2Hyprland > Uninstall' DarkGray
    Say ''
}

# ------------------------------------------------------------------ keep / uninstall
function Invoke-Keep {
    $state = Read-State
    Set-ItemProperty $RunKey $RunName "`"$GlazeExe`" start"
    if ($state) { $state.kept = $true; Save-State $state }
}

function Invoke-Uninstall([switch]$NoConfirm) {
    $state = Read-State
    if (-not $state -and -not (Test-OurLink) -and -not (Test-Path $Dir)) { Say '  Win2Hyprland is not installed.'; return }
    if (-not $NoConfirm) {
        $a = Read-Host '  Remove Win2Hyprland and restore your desktop? [y/N]'
        if ($a -notmatch '^(y|yes)$') { Say '  Nothing changed.'; return }
    }
    $removeApps = $false
    $apps = @(); if ($state) { $apps = @($state.installed) }
    if ($apps.Count) {
        Say "  It installed: $($apps -join ', ')"
        $a = Read-Host '  Uninstall those apps too? [Y/n]'
        $removeApps = ($a -notmatch '^(n|no)$')
    }

    Step 'Stopping GlazeWM'
    if (Test-OurLink) { Stop-Glaze }
    Get-CimInstance Win32_Process | Where-Object {
        $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -like "*$Dir*" -and
        ($_.Name -like 'AutoHotkey*' -or $_.CommandLine -match 'glaze-bridge|restart-bar|uncloak')
    } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if (Test-OurLink) { Stop-Process -Name zebar -Force -ErrorAction SilentlyContinue }

    Step 'Restoring your settings'
    if (Test-OurLink) { Remove-Junction $GlzrLink }
    if ((Test-Path $GlzrBak) -and -not (Test-Path $GlzrLink)) { Rename-Item $GlzrBak $GlzrLink }
    Remove-ItemProperty $RunKey $RunName -ErrorAction SilentlyContinue
    Remove-Item $MenuDir -Recurse -Force -ErrorAction SilentlyContinue

    if ($removeApps) {
        [array]::Reverse($apps)
        foreach ($id in $apps) {
            Step "Uninstalling $id"
            winget uninstall --id $id --exact --silent
        }
    }

    if ($state -and $state.glazeWasRunning -and (Test-Path $GlazeExe)) {
        Step 'Starting your own GlazeWM again'
        Start-Process $GlazeExe -ArgumentList 'start'
    }

    Set-Location $env:USERPROFILE
    [Environment]::CurrentDirectory = $env:USERPROFILE
    Remove-Item $Dir -Recurse -Force -ErrorAction SilentlyContinue
    Say ''
    Say '  Removed. Your desktop is back to how it was.' Green
}

# ------------------------------------------------------------------ talking to GlazeWM
$script:Ws = $null
function Connect-Wm {
    try {
        $c = New-Object System.Net.WebSockets.ClientWebSocket
        $null = $c.ConnectAsync([Uri]'ws://127.0.0.1:6123', [Threading.CancellationToken]::None).Wait(2000)
        if ($c.State -eq 'Open') { return $c }
    } catch {}
    return $null
}
function Invoke-Wm([string]$msg) {
    if (-not $script:Ws -or $script:Ws.State -ne 'Open') { $script:Ws = Connect-Wm }
    if (-not $script:Ws) { return $null }
    try {
        $none = [Threading.CancellationToken]::None
        $bytes = [Text.Encoding]::UTF8.GetBytes($msg)
        $null = $script:Ws.SendAsync((New-Object 'ArraySegment[byte]' (,$bytes)), 'Text', $true, $none).Wait(2000)
        $buf = New-Object byte[] 65536
        while ($true) {
            $ms = New-Object IO.MemoryStream
            do {
                $t = $script:Ws.ReceiveAsync((New-Object 'ArraySegment[byte]' (,$buf)), $none)
                if (-not $t.Wait(3000)) { throw 'timeout' }
                $ms.Write($buf, 0, $t.Result.Count)
            } while (-not $t.Result.EndOfMessage)
            $r = [Text.Encoding]::UTF8.GetString($ms.ToArray()) | ConvertFrom-Json
            if ($r.messageType -eq 'client_response') { return $r.data }
        }
    } catch { try { $script:Ws.Dispose() } catch {}; $script:Ws = $null; return $null }
}

# Flat view of what GlazeWM manages right now.
function Get-WmState {
    $d = Invoke-Wm 'query monitors'
    if (-not $d) { return $null }
    $wins = New-Object System.Collections.ArrayList
    $focusedWs = $null; $focusedId = $null
    function Walk($node, $ws) {
        foreach ($ch in @($node.children)) {
            if ($ch.type -eq 'window') {
                [void]$wins.Add([pscustomobject]@{
                    Id = $ch.id; Handle = [int64]$ch.handle; Ws = $ws; State = $ch.state.type
                    X = $ch.x; Y = $ch.y; Process = $ch.processName; Class = $ch.className
                })
                if ($ch.hasFocus) { $script:fid = $ch.id }
            } elseif ($ch.children) { Walk $ch $ws }
        }
    }
    $script:fid = $null
    foreach ($m in @($d.monitors)) {
        foreach ($w in @($m.children)) {
            if ($w.hasFocus) { $focusedWs = $w.name }
            Walk $w $w.name
        }
    }
    [pscustomobject]@{ Windows = @($wins); FocusedWs = $focusedWs; FocusedId = $script:fid }
}
function Ids($s, [scriptblock]$where) { @($s.Windows | Where-Object $where | ForEach-Object { $_.Id }) }

# ------------------------------------------------------------------ the tour
function Get-Steps {
    @(
        @{ Title = 'Open a terminal'; Keys = 'Win+Enter'
           Help  = 'Opens Windows Terminal. New windows tile by themselves: nothing overlaps, nothing to drag.'
           Init  = { param($s, $c) $c.base = Ids $s { $true } }
           Check = { param($s, $c) [bool](Ids $s { $_.State -eq 'tiling' } | Where-Object { $c.base -notcontains $_ }) } }
        @{ Title = 'Open another one'; Keys = 'Win+Enter'
           Help  = 'The focused window splits along its longer side (Hyprland''s dwindle layout).'
           Init  = { param($s, $c) $c.base = Ids $s { $true } }
           Check = { param($s, $c) [bool](Ids $s { $_.State -eq 'tiling' } | Where-Object { $c.base -notcontains $_ }) } }
        @{ Title = 'Focus with the mouse'; Keys = 'just point'
           Help  = 'Focus follows the mouse: point at another window, no click needed.'
           Init  = { param($s, $c) $c.f = $s.FocusedId }
           Check = { param($s, $c) $s.FocusedId -and $s.FocusedId -ne $c.f -and [bool](Ids $s { $_.Id -eq $s.FocusedId -and $_.State -eq 'tiling' }) } }
        @{ Title = 'Swap two windows'; Keys = 'Win+Left / Win+Right'
           Help  = 'Windows trade places, like swapwindow. Win+Up / Win+Down work too.'
           Init  = { param($s, $c) $c.pos = @{}; foreach ($w in $s.Windows) { if ($w.State -eq 'tiling') { $c.pos[$w.Id] = "$($w.X),$($w.Y)" } }; $c.n = $c.pos.Count }
           Check = { param($s, $c)
                     $t = @($s.Windows | Where-Object { $_.State -eq 'tiling' })
                     if ($t.Count -ne $c.n) { $c.pos = @{}; foreach ($w in $t) { $c.pos[$w.Id] = "$($w.X),$($w.Y)" }; $c.n = $t.Count; return $false }
                     [bool]($t | Where-Object { $c.pos[$_.Id] -and $c.pos[$_.Id] -ne "$($_.X),$($_.Y)" }) } }
        @{ Title = 'Switch workspace'; Keys = 'Alt+2'
           Help  = 'Alt+1 ... Alt+0 are 10 workspaces. Empty ones look empty; the dots in the top bar show where you are.'
           Init  = { param($s, $c, $st) $script:homeWs = $s.FocusedWs; $c.to = if ($s.FocusedWs -eq '2') { '3' } else { '2' }; $st.Keys = "Alt+$($c.to)" }
           Check = { param($s, $c) $s.FocusedWs -eq $c.to } }
        @{ Title = 'Come back'; Keys = 'Alt+1'
           Help  = 'Everything is where you left it.'
           Init  = { param($s, $c, $st) $c.to = $script:homeWs; if (-not $c.to) { $c.to = '1' }; $st.Keys = "Alt+$($c.to)" }
           Check = { param($s, $c) $s.FocusedWs -eq $c.to } }
        @{ Title = 'Send a window away'; Keys = 'Alt+Shift+3'
           Help  = 'Moves the focused window to that workspace and you stay here. Go get it later with Alt+number.'
           Init  = { param($s, $c, $st)
                     $c.ws = $s.FocusedWs
                     $c.to = @('3', '4', '5') | Where-Object { $_ -ne $s.FocusedWs } | Select-Object -First 1
                     $c.base = Ids $s { $_.Ws -eq $c.to }; $st.Keys = "Alt+Shift+$($c.to)" }
           Check = { param($s, $c) $s.FocusedWs -eq $c.ws -and [bool](Ids $s { $_.Ws -eq $c.to } | Where-Object { $c.base -notcontains $_ }) } }
        @{ Title = 'Float a window'; Keys = 'Win+I'
           Help  = 'Floating windows stay on top of tiled ones. Press Win+I again to tile it back.'
           Init  = { param($s, $c) $c.base = Ids $s { $_.State -eq 'floating' } }
           Check = { param($s, $c) [bool](Ids $s { $_.State -eq 'floating' } | Where-Object { $c.base -notcontains $_ }) } }
        @{ Title = 'Fullscreen'; Keys = 'Win+Shift+F'
           Help  = 'Same keys again to leave fullscreen.'
           Init  = { param($s, $c) }
           Check = { param($s, $c) [bool](Ids $s { $_.State -eq 'fullscreen' }) } }
        @{ Title = 'Close a window'; Keys = 'Alt+W'
           Help  = 'Closes the focused window, like killactive.'
           Init  = { param($s, $c) $c.base = Ids $s { $true } }
           Check = { param($s, $c) $now = Ids $s { $true }; [bool]($c.base | Where-Object { $now -notcontains $_ }) } }
        @{ Title = 'File Explorer'; Keys = 'Win+E or Alt+E'
           Help  = 'Apps live on Win: Win+F browser, Win+N Wi-Fi, Win+B Bluetooth, Win+V volume, Win+Q lock.'
           Init  = { param($s, $c) $c.base = Ids $s { $_.Process -eq 'explorer' } }
           Check = { param($s, $c) [bool](Ids $s { $_.Process -eq 'explorer' } | Where-Object { $c.base -notcontains $_ }) } }
    )
}

$Extras = @(
    'Win+Shift+arrows   move a window (may reshape the layout)'
    'Win+M              flip the split for the next window'
    'Ctrl+Alt+P / N     play-pause / next track'
    'Ctrl+Alt+U         screenshot of a region'
    'Ctrl+Alt+Shift+R   reload the config'
    'Ctrl+Alt+Shift+E   quit the window manager'
)

Add-Type -ErrorAction SilentlyContinue @'
using System; using System.Runtime.InteropServices;
public static class W2HWin {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, ref RECT r, uint c);
    public struct RECT { public int Left, Top, Right, Bottom; }
}
'@

function Set-TourWindow {
    $Host.UI.RawUI.WindowTitle = 'Win2Hyprland tour'
    $raw = $Host.UI.RawUI
    $w = 64; $h = 30
    foreach ($i in 1..2) {
        try { $raw.WindowSize = New-Object Management.Automation.Host.Size ([Math]::Min($w, $raw.WindowSize.Width)), ([Math]::Min($h, $raw.WindowSize.Height)) } catch {}
        try { $raw.BufferSize = New-Object Management.Automation.Host.Size $w, 300 } catch {}
        try { $raw.WindowSize = New-Object Management.Automation.Host.Size $w, $h } catch {}
    }
    $hwnd = [W2HWin]::GetConsoleWindow()
    # Tell GlazeWM to leave this window alone, so it stays on every workspace.
    for ($i = 0; $i -lt 20; $i++) {
        $s = Get-WmState
        $me = $null; if ($s) { $me = $s.Windows | Where-Object { $_.Handle -eq [int64]$hwnd } | Select-Object -First 1 }
        if ($me) { & $GlazeCli command --id $me.Id ignore 2>$null | Out-Null; break }
        Start-Sleep -Milliseconds 250
    }
    # Bottom-right corner of the main screen, always on top.
    [void][W2HWin]::SetProcessDPIAware()
    $wa = New-Object W2HWin+RECT; [void][W2HWin]::SystemParametersInfo(0x30, 0, [ref]$wa, 0)
    $r = New-Object W2HWin+RECT; [void][W2HWin]::GetWindowRect($hwnd, [ref]$r)
    $ww = $r.Right - $r.Left; $wh = $r.Bottom - $r.Top
    [void][W2HWin]::SetWindowPos($hwnd, [IntPtr](-1), $wa.Right - $ww - 14, $wa.Bottom - $wh - 14, 0, 0, 0x0001)
}

function Show-Tour($steps, [int]$cur, [string]$note) {
    Clear-Host
    $n = $steps.Count
    Write-Host ''
    Write-Host '  Win2Hyprland tour' -NoNewline -ForegroundColor White
    $done = @($steps | Where-Object { $_.Done }).Count
    Write-Host ("{0,44}" -f "$done/$n done") -ForegroundColor DarkGray
    Write-Host ('  ' + ('-' * 60)) -ForegroundColor DarkGray
    for ($i = 0; $i -lt $n; $i++) {
        $st = $steps[$i]
        if ($st.Done)       { $mark = '[x]'; $col = 'DarkGray' }
        elseif ($i -eq $cur) { $mark = '[>]'; $col = 'Yellow' }
        else                { $mark = '[ ]'; $col = 'Gray' }
        Write-Host ("  {0} {1,-26}" -f $mark, $st.Title) -NoNewline -ForegroundColor $col
        Write-Host ("{0}" -f $st.Keys) -ForegroundColor $(if ($st.Done) { 'DarkGray' } else { 'Cyan' })
    }
    Write-Host ('  ' + ('-' * 60)) -ForegroundColor DarkGray
    if ($cur -lt $n) {
        $st = $steps[$cur]
        Write-Host "  NOW: $($st.Title)  " -NoNewline -ForegroundColor Yellow
        Write-Host $st.Keys -ForegroundColor Cyan
        foreach ($line in (Wrap $st.Help 58)) { Write-Host "  $line" }
    } else {
        Write-Host '  You know the basics! A few more:' -ForegroundColor Green
        foreach ($e in $Extras) { Write-Host "    $e" -ForegroundColor Gray }
        Write-Host ''
        Write-Host '  Like it? Press K to keep it (starts with Windows).' -ForegroundColor Green
        Write-Host '  Not for you? Press U and everything goes back.' -ForegroundColor Gray
    }
    Write-Host ('  ' + ('-' * 60)) -ForegroundColor DarkGray
    if ($note) { Write-Host "  $note" -ForegroundColor Magenta }
    Write-Host '  Click here, then: ' -NoNewline -ForegroundColor DarkGray
    Write-Host 'S' -NoNewline -ForegroundColor White; Write-Host ' skip  ' -NoNewline -ForegroundColor DarkGray
    Write-Host 'B' -NoNewline -ForegroundColor White; Write-Host ' back  ' -NoNewline -ForegroundColor DarkGray
    Write-Host 'K' -NoNewline -ForegroundColor White; Write-Host ' keep  ' -NoNewline -ForegroundColor DarkGray
    Write-Host 'U' -NoNewline -ForegroundColor White; Write-Host ' uninstall  ' -NoNewline -ForegroundColor DarkGray
    Write-Host 'Q' -NoNewline -ForegroundColor White; Write-Host ' close' -ForegroundColor DarkGray
}

function Wrap([string]$text, [int]$width) {
    $lines = @(); $line = ''
    foreach ($word in $text -split ' ') {
        if (($line.Length + $word.Length + 1) -gt $width) { $lines += $line; $line = $word }
        elseif ($line) { $line += ' ' + $word } else { $line = $word }
    }
    if ($line) { $lines += $line }
    $lines
}

function Invoke-Tour {
    if (-not (Test-GlazeRunning)) {
        if (Test-OurLink) { Write-Host 'Starting GlazeWM...'; Start-Glaze }
        else { Write-Host 'Win2Hyprland is not installed. Run the install command first.'; Read-Host 'Enter to close'; return }
    }
    Set-TourWindow
    $steps = @(Get-Steps | ForEach-Object { $_.Done = $false; $_.Ctx = @{}; $_ })
    $cur = 0; $note = ''; $dirty = $true; $inited = -1; $lostWm = 0

    while ($true) {
        $s = Get-WmState
        if (-not $s) {
            $lostWm++
            if ($lostWm -eq 8) { $note = 'GlazeWM is not running. U = uninstall, R = start it again.'; $dirty = $true }
        } else {
            if ($lostWm -ge 8) { $note = ''; $dirty = $true }
            $lostWm = 0
            if ($cur -lt $steps.Count) {
                $st = $steps[$cur]
                if ($inited -ne $cur) { $st.Ctx = @{}; & $st.Init $s $st.Ctx $st; $inited = $cur; $dirty = $true }
                elseif (& $st.Check $s $st.Ctx) {
                    $st.Done = $true; $note = "Nice: $($st.Title.ToLower())."
                    $cur++; $dirty = $true
                }
            }
        }
        if ($dirty) { Show-Tour $steps $cur $note; $dirty = $false }

        $end = (Get-Date).AddMilliseconds(300)
        while ((Get-Date) -lt $end) {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true).Key
                switch ($k) {
                    'S' { if ($cur -lt $steps.Count) { $cur++; $note = '' } }
                    'B' { if ($cur -gt 0) { $cur--; $steps[$cur].Done = $false; $inited = -1; $note = '' } }
                    'R' { if (-not (Test-GlazeRunning)) { Start-Glaze; $note = '' } }
                    'K' {
                        Invoke-Keep
                        $note = 'Kept: GlazeWM now starts with Windows. Uninstall stays in the Start menu.'
                    }
                    'U' {
                        Clear-Host
                        Invoke-Uninstall
                        Write-Host ''; Read-Host '  Enter to close'
                        return
                    }
                    'Q' { return }
                }
                $dirty = $true
                break
            }
            Start-Sleep -Milliseconds 40
        }
    }
}

# ------------------------------------------------------------------ main
try {
    if ($Uninstall)    { Invoke-Uninstall; if ($PSCommandPath) { Read-Host '  Enter to close' | Out-Null } }
    elseif ($Tutorial) { Invoke-Tour }
    elseif ($Keep)     { Invoke-Keep; Say 'Kept: GlazeWM starts with Windows.' Green }
    elseif ($SelfTest) {
        $s = Get-WmState
        if (-not $s) { Say 'GlazeWM IPC not reachable.' Red }
        else {
            Say "focused workspace: $($s.FocusedWs)  focused window: $($s.FocusedId)"
            $s.Windows | Format-Table Ws, State, Process, X, Y -AutoSize | Out-String | Write-Host
            foreach ($st in (Get-Steps)) {
                $c = @{}; & $st.Init $s $c $st
                Say ("  check '{0}' on current state -> {1}" -f $st.Title, (& $st.Check $s $c))
            }
        }
    }
    else { Invoke-Install }
} catch {
    Write-Host ''
    Write-Host "  Something went wrong: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host '  Nothing is half-installed for good: run the uninstall to clean up.' -ForegroundColor DarkGray
    if ($Tutorial) { Read-Host '  Enter to close' }
}
