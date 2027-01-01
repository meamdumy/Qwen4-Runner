# qwen4-run.ps1 - set up Basalt on this PC, pick a model from the models folder, serve it, and open Claude Code on it.
#
# You need: an NVIDIA RTX 50-series (Blackwell) card with its driver, about 40 GB of free disk for the recommended model,
# and ideally 32 GB of RAM or more. Setup installs everything else, asking first: Basalt, Python 3.12 (if missing),
# NVIDIA's CUDA 13 libraries, the Visual C++ runtime (if missing), Claude Code (if missing), the model and DFlash 2.
#
# First run, from the folder you saved this file in (right-click the folder background > Open in Terminal):
#   Unblock-File .\qwen4-run.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\qwen4-run.ps1
# Setup then makes desktop shortcuts; use those afterwards: "Basalt" (asks which harness), "Claude Code + Basalt",
# "Hermes + Basalt", "OpenCode + Basalt", "Basalt Chat" (the web chat) and "Basalt Settings".
# The first run asks where to make the Qwen4-Runner folder that holds everything; then it asks where the model goes. Claude Code works in Documents\Claude-work.
#
#   qwen4-run.ps1          first run: setup (download Basalt, Python env, API key, model); later runs: skip setup and launch
#   qwen4-run.ps1 -Setup     run the setup again (new API key, network access, download another model)
#   qwen4-run.ps1 -Settings  change the defaults: context, thinking, temperature, harness, port, API key, and so on
#   qwen4-run.ps1 -Update    install the newest Basalt release
#   qwen4-run.ps1 -Stop      stop the Basalt server (frees the GPU)
#   qwen4-run.ps1 -Status    show what is installed and running
#   qwen4-run.ps1 -Web       skip the harness question and open Basalt's own chat page in the browser
#   qwen4-run.ps1 -Claude    skip the harness question and open Claude Code with the Qwen safety check
#   qwen4-run.ps1 -Manual    skip the harness question and open Claude Code that asks before commands (no Qwen check)
#   qwen4-run.ps1 -SkipPermissions   Claude Code with --dangerously-skip-permissions (never asks; Qwen check stays on)
#   qwen4-run.ps1 -Hermes    skip the harness question and open Hermes Agent (Nous Research) on Qwen; installs it the first time
#   qwen4-run.ps1 -Hermes -SkipPermissions   Hermes Agent with --yolo (never asks before commands)
#   qwen4-run.ps1 -OpenCode  skip the harness question and open OpenCode on Qwen (asks before commands and file changes);
#                            installs it the first time
#   qwen4-run.ps1 -OpenCode -SkipPermissions   OpenCode that never asks (its own default)
#   qwen4-run.ps1 -OpenCodeWeb   OpenCode as a web page, on this PC and on your other devices through Tailscale
#   qwen4-run.ps1 -OpenCodeWeb -SkipPermissions   the same page, always allowing commands and file changes
#   qwen4-run.ps1 -OpenCodePhone   OpenCode for its phone app, through Tailscale: shows the QR code; -SkipPermissions as above
#   qwen4-run.ps1 -HermesRemote    Hermes for Hermes Light or Hermes Desktop on your other computers, through Tailscale
# Anything else is passed to claude (or hermes chat, or opencode), e.g.  qwen4-run.ps1 --continue
# The options are read by hand, not with param(): PowerShell would take short flags meant for claude, hermes or opencode
# as its own (-p as -PipelineVariable) or as the start of one of these names (-c as -Claude, -m as -Manual).
$OwnSwitches = @('Setup', 'Web', 'Claude', 'Manual', 'SkipPermissions', 'Hermes', 'OpenCode', 'OpenCodeWeb', 'OpenCodePhone', 'HermesRemote', 'Settings', 'Update', 'Stop', 'Status')
foreach ($n in $OwnSwitches) { Set-Variable $n $false }
$ClaudeArgs = @(foreach ($a in $args) {   # everything else goes to claude (or hermes chat, or opencode)
  $own = if ("$a" -match '^-([A-Za-z]+)$') { $OwnSwitches | Where-Object { $_ -eq $Matches[1] } }
  if ($own) { Set-Variable $own $true } else { $a }
})

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# --- Places ----------------------------------------------------------------------------------------------------------
# Everything lives in one Qwen4-Runner folder; the first run asks where to make it (see Select-InstallFolder below).
$AppName = 'Qwen4-Runner'
$UserDir = if ($env:BASALT_TEST_HOME) { $env:BASALT_TEST_HOME } else { $HOME }   # tests keep the pointer and shortcuts elsewhere
$Pointer = Join-Path $UserDir '.qwen4-runner'   # one line: where the Qwen4-Runner folder is
$Root    = $null
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'settings.json'))) { $Root = $PSScriptRoot }   # the installed copy
elseif (Test-Path $Pointer) {
  $p = [string](Get-Content $Pointer -TotalCount 1)
  if ($p.Trim() -and (Test-Path (Join-Path $p.Trim() 'settings.json'))) { $Root = $p.Trim() }
}
if (-not $Root -and -not $env:BASALT_TEST_HOME -and (Test-Path (Join-Path $HOME 'Basalt\settings.json'))) { $Root = Join-Path $HOME 'Basalt' }   # installs made before the folder choice
$Alias     = 'basalt'

$G_SEL = [string][char]0x276F; $G_UP = [string][char]0x2191; $G_DN = [string][char]0x2193; $G_DOT = [string][char]0x00B7

# Models that fit an 8 GB Blackwell card with the rest in RAM. Shown when you want to download one.
$Catalog = @(
  @{ Name = 'Qwen4 35B A3B abliterated, NVFP4 (recommended)'; Repo = 'SC117/Qwen4-35B-A3B-abliterated-Basalt'
     File = 'Qwen4-35B-A3B-abliterated-NVFP4.basalt'; GB = 34.4; Sha = '75c5399dafda59944137ffc470882b0e9fb006957697ee32deadefb84ed36edf' },
  @{ Name = 'Qwen4 35B A3B abliterated, GSQ-RCO IQ3_XXS (smaller, uses less RAM)'; Repo = 'raghualgt/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated-Basalt'
     File = 'Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-abliterated.basalt'; GB = 30.0; Sha = '99aab867907b4c5de44379e5889889e05c422881235f152a55afebac7f2c737e' },
  @{ Name = 'Gemma 4 26B A4B';                             Repo = 'jesdga/Gemma-4-Basalt';                   File = 'Gemma-4-26B-A4B-it-NVFP4-F8.basalt';     GB = 17.2 },
  @{ Name = 'Qwen4 35B A3B, STQ pack made for 8 GB cards'; Repo = 'florian862-art/Qwen4-35B-A3B-STQ-Basalt'; File = 'Qwen4-35B-A3B-STQ-2.500bpw-8GB.basalt'; GB = 24.7 }
)

# Qwen4 packs go up to 1M; the other models stop at 256K. A smaller context leaves more of the card for the model itself.
function Get-ContextChoices([string]$file) {
  if ($file -match 'Qwen4-35B-A3B|Flash-Next') { return @(65536, 131072, 262144, 524288, 1048576) }
  return @(65536, 131072, 262144)
}

# Engine settings per pack (matched on the file name). Anything not listed uses Basalt's defaults.
# nvfp4 KV keeps a 256K+ context small enough for an 8 GB card (about 7 KB a token on Qwen4).
# Does the pack carry a DFlash 2 drafter? (the section names are in the file's 64 KiB header)
function Test-Dflash2([string]$path) {
  try {
    $fs = [IO.File]::OpenRead($path); $buf = New-Object byte[] 65536; [void]$fs.Read($buf, 0, $buf.Length); $fs.Close()
    return [Text.Encoding]::ASCII.GetString($buf).Contains('dflash2')
  } catch { return $false }
}

function Get-PackFlags([string]$file, [string]$path = '') {
  if ($file -match 'Qwen4-35B-A3B-(GSQ-RCO|abliterated-NVFP4)') {
    # Measured on this PC (RTX 5060 Ti 8 GB, 256K context): DFlash 2 84.6 tok/s vs MTP 78.0 (code 93 vs 80)
    if ($path -and (Test-Dflash2 $path)) { return [ordered]@{ kv = 'nvfp4'; drafter = 'dflash2'; 'ple-io' = 'direct'; 'checkpoint-pool-mib' = 1024 } }
    return [ordered]@{ kv = 'nvfp4'; drafter = 'mtp'; spec = 4; 'ple-io' = 'direct'; 'checkpoint-pool-mib' = 1024 }
  }
  if ($file -match 'Qwen4-35B-A3B-STQ') { return [ordered]@{ kv = 'nvfp4'; drafter = 'mtp'; 'ple-io' = 'direct' } }
  if ($file -match 'Qwen4-35B-A3B')     { return [ordered]@{ kv = 'int8' } }
  if ($file -match 'Gemma-4')           { return [ordered]@{ kv = 'fp8' } }
  if ($file -match 'Qwen3\.6|Qwen3\.8-27B|Flash-Next') { return [ordered]@{ kv = 'int8' } }
  return [ordered]@{}
}

# --- Small helpers ---------------------------------------------------------------------------------------------------
# BASALT_TEST_INPUT="Down|Enter|some text" feeds keys and typed lines for testing without a keyboard.
$script:TestQueue = New-Object System.Collections.Queue
if ($env:BASALT_TEST_INPUT) { $env:BASALT_TEST_INPUT.Split('|') | ForEach-Object { $script:TestQueue.Enqueue($_) } }

# --- The look --------------------------------------------------------------------------------------------------------
# Every screen is drawn with these few functions. Captured output (and old consoles without colour codes) gets plain text.
$Brand  = @{ Name = 'Qwen4'; On = 'on Basalt'; Rgb = @(150, 140, 255); Rgb2 = @(60, 180, 210) }   # the header, the accent colour, the end of the line's fade
$Fancy  = -not [Console]::IsOutputRedirected -and $Host.UI.SupportsVirtualTerminal
$E      = [string][char]27
$G_BAR  = [string][char]0x2502; $G_LINE = [string][char]0x2501; $G_THIN = [string][char]0x2500; $G_TICK = [string][char]0x2713; $G_X = [string][char]0x2715
$G_MORE = [string][char]0x2026; $G_IN = [string][char]0x203A; $G_TOP = [string][char]0x250C; $G_END = [string][char]0x2514; $G_LOGO = [string][char]0x25C6
$script:Trail = @()          # the choices made so far, to draw them again after the window is resized
$script:HeaderShown = $false
$script:Fresh = $false       # nothing under the header yet: a menu needs no empty line above it

function Paint([string]$text, [string]$style) {
  if (-not $Fancy -or -not $text) { return $text }
  $c = switch ($style) {
    'accent' { "38;2;$($Brand.Rgb -join ';')" } 'pick' { "1;38;2;$($Brand.Rgb -join ';')" }
    'bold' { '1' } 'dim' { '90' } 'ok' { '32' } 'warn' { '33' } 'bad' { '91' } 'key' { '7' }
    'bar' { "1;38;2;$((0..2 | ForEach-Object { [int](255 - (255 - $Brand.Rgb[$_]) * 0.7) }) -join ';');48;2;$((0..2 | ForEach-Object { [int](18 + $Brand.Rgb[$_] * 0.2) }) -join ';')" }   # the selected line: its own background, so it reads well on any theme
    default { '0' }
  }
  return "$E[${c}m$text$E[0m"
}
function Get-Width { try { return [Math]::Max(40, [Math]::Min(100, [Console]::WindowWidth - 3)) } catch { return 100 } }
function Limit([string]$text, [int]$width) {
  if ($text.Length -le $width) { return $text }
  if ($width -lt 2) { return '' }
  return $text.Substring(0, $width - 1).TrimEnd() + $G_MORE
}
function Split-Lines([string]$text, [int]$width) {   # wraps between words
  foreach ($line in $text.Split("`n")) {
    $line = $line.TrimEnd()
    while ($line.Length -gt $width) {
      $cut = $line.LastIndexOf(' ', $width); if ($cut -lt $width / 3) { $cut = $width }
      $line.Substring(0, $cut).TrimEnd(); $line = $line.Substring($cut).TrimStart()
    }
    $line
  }
}

# One message. The colour says what it is: Green = done, Cyan = under way, Yellow = look at this, Red = failed.
function Say([string]$text, [string]$color = 'Gray') {
  if (-not $Fancy) { Write-Host $text -ForegroundColor $color; return }
  if (-not $text.Trim()) { Write-Host ''; return }
  $script:Fresh = $false
  $mark = switch ($color) { 'Green' { Paint $G_TICK 'ok' } 'Cyan' { Paint $G_IN 'pick' } 'Yellow' { Paint '!' 'warn' } 'Red' { Paint $G_X 'bad' } default { ' ' } }
  $style = switch ($color) { 'DarkGray' { 'dim' } 'Red' { 'bad' } default { '' } }
  foreach ($line in @(Split-Lines $text.TrimStart() ((Get-Width) - 4))) {
    Write-Host "  $mark $(if ($style) { Paint $line $style } else { $line })"; $mark = ' '
  }
}
function Show-Row([string]$label, [string]$value, [string]$note = '') {   # a finished step:  (tick) Context   64K
  if (-not $Fancy) { Say "$label`: $value$(if ($note) { "  ($note)" })"; return }
  $room = (Get-Width) - 16; $v = Limit $value $room; $n = if ($note) { Limit $note ($room - $v.Length - 2) } else { '' }
  $line = "  $(Paint $G_TICK 'ok') $(Paint $label.PadRight(10) 'dim') $v$(if ($n) { "  $(Paint $n 'dim')" })"
  $script:Trail += $line; $script:Fresh = $false; Write-Host $line
}
function Get-HeaderText {
  $w = Get-Width; $right = $Brand.Info
  $left = "$($Brand.Name) $($Brand.On)"; if ($left.Length + $right.Length + 6 -gt $w) { $right = '' }
  $gap = ' ' * [Math]::Max(1, $w - 2 - $left.Length - $right.Length)
  $rule = New-Object Text.StringBuilder
  for ($i = 0; $i -lt $w; $i += 2) {   # the line fades from one colour to the other
    $rgb = 0..2 | ForEach-Object { [int]($Brand.Rgb[$_] + ($Brand.Rgb2[$_] - $Brand.Rgb[$_]) * $i / $w) }
    [void]$rule.Append("$E[38;2;$($rgb -join ';')m$($G_LINE * [Math]::Min(2, $w - $i))")
  }
  return "`n  $(Paint $G_LOGO 'accent') $(Paint $Brand.Name 'bold') $(Paint $Brand.On 'dim')$gap$(Paint $right 'dim')`n  $rule$E[0m`n"
}
function Show-Header {   # a clean window with the name on top
  if (-not $Fancy) { return }
  if (-not $Brand.Info) {
    $v = [string](Load-Settings).version
    $card = "$(& nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1)".Split(',')
    if ($card.Count -eq 2) { $v += "$(if ($v) { "  $G_DOT  " })$($card[0].Trim() -replace '^NVIDIA (GeForce )?', '')  $([math]::Round([int]$card[1] / 1024)) GB" }
    $Brand.Info = $v
  }
  try { $Host.UI.RawUI.WindowTitle = "$($Brand.Name) $($Brand.On)" } catch {}
  $script:Trail = @(); $script:HeaderShown = $true; $script:Fresh = $true
  [Console]::Write("$E[2J$E[H"); Write-Host (Get-HeaderText)
}
function Show-Panel([string]$title, $rows, [string]$note = '') {   # $rows: label, value pairs
  if (-not $Fancy) { Say ''; Say $title; foreach ($r in $rows) { Say "  $($r[0]): $($r[1])" }; if ($note) { Say $note }; Say ''; return }
  $bar = Paint $G_BAR 'accent'; $pad = 2 + ($rows | ForEach-Object { $_[0].Length } | Measure-Object -Maximum).Maximum
  Write-Host ''; Write-Host "  $(Paint $G_TOP 'accent') $(Paint $title 'bold')"; Write-Host "  $bar"
  foreach ($r in $rows) {
    $label = $r[0].PadRight($pad)
    foreach ($line in @(Split-Lines $r[1] ((Get-Width) - $pad - 5))) { Write-Host "  $bar  $(Paint $label 'dim')$line"; $label = ' ' * $pad }
  }
  if ($note) { Write-Host "  $bar"; foreach ($line in @(Split-Lines $note ((Get-Width) - 5))) { Write-Host "  $bar  $(Paint $line 'dim')" } }
  Write-Host "  $(Paint $G_END 'accent')"
}
function Show-Cursor([bool]$on) { if ($Fancy) { try { [Console]::CursorVisible = $on } catch {} } }
function Show-Keys($keys) {   # $keys: key, what it does pairs
  if (-not $Fancy) { Say (($keys | ForEach-Object { "$($_[0]) = $($_[1])" }) -join ', '); return }
  Write-Host "    $(($keys | ForEach-Object { "$(Paint " $($_[0]) " 'key') $($_[1])" }) -join '     ')"; Write-Host ''; Show-Cursor $false
}
# The loading line. How long it took last time makes the bar honest: it fills up in about that time.
function Show-Loading([int]$secs) {
  if (-not $Fancy) { Write-Host ("`r  loading... {0}s" -f $secs) -NoNewline; return }
  $usual = [Math]::Max(2, [int]$(if ((Load-Settings).lastLoadSeconds) { (Load-Settings).lastLoadSeconds } else { 20 }))
  Show-Cursor $false
  $cells = 32; $full = [int]($cells * [Math]::Min(0.97, $secs / $usual))
  [Console]::Write("`r  $(Paint $G_IN 'pick') $(Paint 'Loading'.PadRight(10) 'dim') $(Paint ($G_LINE * $full) 'accent')$(Paint ($G_THIN * ($cells - $full)) 'dim')  $secs s$(Paint "  usually about $usual s" 'dim')$E[K")
}
function Complete-Loading([int]$secs) {
  if (-not $Fancy) { Write-Host ("`r  ready after {0}s            " -f $secs) -ForegroundColor Green; return }
  Save-Setting lastLoadSeconds $secs; Show-Cursor $true
  [Console]::Write("`r$E[K"); Show-Row 'Ready' "after $secs s"
}
function Fail([string]$text) {
  Show-Cursor $true; Say ''; Say $text 'Red'
  if (-not $script:TestQueue.Count -and -not [Console]::IsInputRedirected) {
    if ($Fancy) { Say ''; Write-Host "    $(Paint ' Enter ' 'key') close"; [void][Console]::ReadLine() } else { [void](Read-Host 'Press Enter to close') }
  }
  exit 1
}

function Read-Line([string]$prompt, [switch]$Secret) {
  if ($script:TestQueue.Count) { $v = [string]$script:TestQueue.Dequeue(); Write-Host "${prompt}: (test input)"; if ($v -eq '<enter>') { return '' } return $v }
  if ($Fancy) { Say $prompt; Write-Host "  $(Paint $G_SEL 'pick') " -NoNewline }
  if ($Secret) {
    $s = if ($Fancy) { Read-Host -AsSecureString } else { Read-Host -Prompt $prompt -AsSecureString }
    $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
  }
  if ($Fancy) { return [Console]::ReadLine() }
  return Read-Host -Prompt $prompt
}

function Read-MenuKey {   # 'Resize' when the window got another width while waiting
  if ($script:TestQueue.Count) { return [string]$script:TestQueue.Dequeue() }
  $size = "$([Console]::WindowWidth)x$([Console]::WindowHeight)"
  while (-not [Console]::KeyAvailable) { Start-Sleep -Milliseconds 40; if ("$([Console]::WindowWidth)x$([Console]::WindowHeight)" -ne $size) { return 'Resize' } }
  $k = [Console]::ReadKey($true)
  switch ($k.Key) {
    'UpArrow' { return 'Up' } 'DownArrow' { return 'Down' } 'Enter' { return 'Enter' } 'Escape' { return 'Esc' }
    'Home' { return 'Home' } 'End' { return 'End' }
    default   { return [string]$k.KeyChar }
  }
}

# Arrow-key selector. Returns the chosen index, or -1 on Esc. It draws in place and clears itself when it is done.
#   -Notes  a grey remark behind each item      -Heads  @{ index = 'group title' }
#   -Help   one text per item, shown under the list while that item is selected
#   -Plain  items that are not worth noticing (settings still on their default) have a grey remark, the others a bright one
function Select-Menu([string]$title, [string[]]$items, [int]$default = 0, [string[]]$Notes = @(), [hashtable]$Heads = @{}, [string[]]$Help = @(), $Plain = $null, [string]$Leave = 'cancel') {
  $n = $items.Count; $sel = [Math]::Max(0, [Math]::Min($default, $n - 1))
  $move = {
    param($key)
    switch -Regex ($key) {
      '^(Up|k)$'   { return ($sel - 1 + $n) % $n }
      '^(Down|j)$' { return ($sel + 1) % $n }
      '^Home$'     { return 0 }
      '^End$'      { return $n - 1 }
      '^[0-9]$'    { $to = if ($key -eq '0') { 9 } else { [int]$key - 1 }; if ($to -lt $n) { return $to } }
    }
    return $sel
  }
  if (-not $Fancy -or ([Console]::IsInputRedirected -and -not $script:TestQueue.Count)) {
    $text = @(for ($i = 0; $i -lt $n; $i++) { "$($i + 1). $($items[$i])$(if ($Notes[$i]) { "  ($($Notes[$i]))" })" })
    Say ''; Say $title 'Yellow'; Say ''
    if (-not $script:TestQueue.Count) {   # no arrow keys here: type a number
      for ($i = 0; $i -lt $n; $i++) { if ($Heads[$i]) { Say "  $($Heads[$i])" }; Say "  $($text[$i])" }
      $pick = Read-Host "Number [$($sel + 1)]"
      if ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $n) { $sel = [int]$pick - 1 }
      return $sel
    }
    while ($true) {   # tests: print each state instead of redrawing in place
      for ($i = 0; $i -lt $n; $i++) { if ($Heads[$i]) { Say "  $($Heads[$i])" }; Say ("{0} {1}" -f $(if ($i -eq $sel) { $G_SEL } else { ' ' }), $text[$i]) }
      $key = Read-MenuKey
      if ($key -eq 'Enter') { return $sel }; if ($key -eq 'Esc') { return -1 }
      $sel = & $move $key; Say '--'
    }
  }
  $col = ($items | ForEach-Object { $_.Length } | Measure-Object -Maximum).Maximum
  $helpRows = 0
  $drawn = 0
  $build = {
    $w = Get-Width; $high = [Math]::Max(8, [Console]::WindowHeight - 1)
    $textW = [Math]::Min($col, $w - 8); $noteW = $w - 8 - $textW - 3
    $helpRows = 0; foreach ($h in $Help) { $helpRows = [Math]::Max($helpRows, @(Split-Lines "$h" ($w - 4)).Count) }
    $top = @(Split-Lines $title ($w - 2) | ForEach-Object { "  $(Paint $_ 'bold')" }) + ''
    $foot = @('')
    if ($helpRows) {
      $mine = @(Split-Lines "$($Help[$sel])" ($w - 4) | ForEach-Object { "    $(Paint $_ 'dim')" })
      $foot += $mine; for ($i = $mine.Count; $i -lt $helpRows; $i++) { $foot += '' }
      $foot += ''
    }
    $room = $high - $top.Count - $foot.Count - 1
    foreach ($airy in $true, $false) {   # without the empty lines between groups when the window is low
      $body = @(); $at = 0
      for ($i = 0; $i -lt $n; $i++) {
        if ($Heads.ContainsKey($i)) { if ($airy -and $i) { $body += '' }; if ($Heads[$i]) { $body += "    $(Paint $Heads[$i] 'accent')" } }
        $num = if ($n -gt 13) { '' } elseif ($i -lt 9) { "$($i + 1)  " } elseif ($i -eq 9) { '0  ' } else { '   ' }
        $t = (Limit $items[$i] $textW).PadRight($textW); $note = if ($Notes[$i] -and $noteW -ge 8) { Limit $Notes[$i] $noteW } else { '' }
        if ($i -eq $sel) { $at = $body.Count; $body += "  $(Paint "$G_SEL $num$t   $note".PadRight($w) 'bar')" }
        else { $body += "    $(Paint $num 'dim')$t   $(if ($null -ne $Plain -and -not $Plain[$i]) { $note } else { Paint $note 'dim' })" }
      }
      if ($body.Count -le $room) { break }
      if ($airy) { $top = @($top | Select-Object -SkipLast 1); $foot = @($foot | Select-Object -Skip 1); $room += 2 }
    }
    $more = ''
    if ($body.Count -gt $room) {
      $room = [Math]::Max(1, $room); $from = [Math]::Max(0, [Math]::Min($at - [int]($room / 2), $body.Count - $room))
      $more = "     $G_MORE $($body.Count - $room) more"; $body = $body[$from..($from + $room - 1)]
    }
    $foot += "    $(Paint "$G_UP$G_DN move   $(if ($n -le 13) { "1-$(if ($n -ge 10) { '0' } else { $n }) jump   " })Enter choose   Esc $Leave$more" 'dim')"
    $top + $body + $foot
  }
  $erase = { if ($drawn) { "`r$(if ($drawn -gt 1) { "$E[$($drawn - 1)A" })$E[J" } else { '' } }
  try { [Console]::CursorVisible = $false } catch {}
  $wide = [Console]::WindowWidth; $gapped = -not $script:Fresh
  if ($gapped) { Write-Host '' }
  try {
    while ($true) {
      $lines = @(& $build)
      [Console]::Write("$(& $erase)$($lines -join "`r`n")"); $drawn = $lines.Count
      $key = Read-MenuKey
      if ($key -eq 'Resize') {
        if ([Console]::WindowWidth -ne $wide -and $script:HeaderShown) {   # lines were wrapped again: start with a clean window
          $wide = [Console]::WindowWidth
          [Console]::Write("$E[2J$E[H"); Write-Host (Get-HeaderText); foreach ($t in $script:Trail) { Write-Host $t }; $gapped = $script:Trail.Count -gt 0; if ($gapped) { Write-Host '' }; $drawn = 0
        }
        continue
      }
      if ($key -in 'Enter', 'Esc') {
        [Console]::Write("$(& $erase)$(if ($gapped) { "$E[1A" })")
        if ($key -eq 'Enter') { return $sel } else { return -1 }
      }
      $sel = & $move $key
    }
  } finally { try { [Console]::CursorVisible = $true } catch {} }
}

# A typed value, with the same in-place look:  title, help, what Enter and - do. It clears itself too.
function Read-Field([string]$title, [string]$now, [string]$help, [string]$dash, [string]$problem) {
  if (-not $Fancy -or $script:TestQueue.Count) {
    if ($help) { Say "  $help" 'DarkGray' }
    if ($problem) { Say "  $problem" 'Yellow' }
    return Read-Line "$title, now $now. New value (Enter = no change, - = $dash)"
  }
  $w = Get-Width
  $lines = @(if (-not $script:Fresh) { '' }) + @("  $(Paint $title 'bold')", '') + @(if ($help) { @(Split-Lines $help ($w - 4) | ForEach-Object { "    $(Paint $_ 'dim')" }) + '' })
  $lines += "    $(Paint 'Now  ' 'dim')   $now"; $lines += ''; $lines += "    $(Paint ' Enter ' 'key') keep it     $(Paint ' - ' 'key') $dash"; $lines += ''
  if ($problem) { $lines += "  $(Paint '!' 'warn') $problem"; $lines += '' }
  Write-Host ($lines -join "`r`n"); Write-Host "  $(Paint $G_SEL 'pick') " -NoNewline
  $in = [Console]::ReadLine()
  $used = 1 + [Math]::Floor((4 + "$in".Length) / [Console]::WindowWidth)
  foreach ($l in $lines) { $used += [Math]::Max(1, [Math]::Ceiling(($l -replace "$E\[[\d;]*m").Length / [Console]::WindowWidth)) }   # a long value takes more than one line
  [Console]::Write("$E[${used}A`r$E[J")
  return $in
}

function Load-Settings {
  if ($SettingsF -and (Test-Path $SettingsF)) { try { return Get-Content $SettingsF -Raw | ConvertFrom-Json } catch {} }
  return [pscustomobject]@{}
}
function Save-Setting([string]$name, $value) {
  $s = Load-Settings
  $s | Add-Member -NotePropertyName $name -NotePropertyValue $value -Force
  New-Item -ItemType Directory -Force $Root | Out-Null
  $s | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 $SettingsF
}

# Windows' folder window, or a typed path when that is closed or can't open. '' = nothing chosen
function Read-Folder([string]$title, [string]$prompt) {
  $dir = $null
  if (-not $script:TestQueue.Count -and -not [Console]::IsInputRedirected) {
    try {
      Add-Type -AssemblyName System.Windows.Forms
      $d = New-Object System.Windows.Forms.FolderBrowserDialog
      $d.Description = $title; $d.ShowNewFolderButton = $true
      Say '  (a folder window is open; it may be behind this one)' 'DarkGray'
      if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $dir = $d.SelectedPath }
    } catch {}
  }
  if (-not $dir) { $dir = Read-Line $prompt }
  return ([string]$dir).Trim().Trim('"')
}

# First run: where to make the Qwen4-Runner folder (Basalt, its Python and CUDA libraries: about 3 GB; setup asks
# separately where the model goes)
function Select-InstallFolder {
  $docs = [Environment]::GetFolderPath('MyDocuments')
  $choices = @([IO.Path]::Combine($HOME, $AppName), [IO.Path]::Combine($docs, $AppName))
  $i = Select-Menu "Where should the $AppName folder go?" @($choices[0], $choices[1], 'Somewhere else...') -Notes @('recommended', $(if ($docs -match 'OneDrive') { 'synced by OneDrive' }), 'pick a folder') `
    -Help @('It takes about 3 GB, without the model.', "It takes about 3 GB, without the model$(if ($docs -match 'OneDrive') { '. OneDrive would upload it' }).", 'It takes about 3 GB, without the model.')
  if ($i -lt 0) { Say 'Cancelled.'; exit 0 }
  if ($i -lt 2) { return $choices[$i] }
  $parent = Read-Folder "Choose where to make the $AppName folder" "Folder to make $AppName in (for example D:\Apps)"
  if (-not $parent) { Say 'Cancelled.'; exit 0 }
  try { $parent = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($parent)) } catch { Fail "'$parent' is not a folder path. Run the script again." }
  $drive = [IO.Path]::GetPathRoot($parent)
  if (-not $drive -or -not [IO.Directory]::Exists($drive)) { Fail "There is no drive $drive on this PC. Run the script again and pick another folder." }
  if ([IO.Path]::GetFileName($parent.TrimEnd('\')) -eq $AppName) { return $parent.TrimEnd('\') }   # picked an existing Qwen4-Runner folder
  return [IO.Path]::Combine($parent, $AppName)
}

if (-not $Root) {
  if ($Stop -or $Status) { Say "$AppName is not set up yet. Run this script without options to set it up."; exit 0 }
  Show-Header
  $Root = Select-InstallFolder
  New-Item -ItemType Directory -Force $Root | Out-Null
  [IO.File]::WriteAllText($Pointer, $Root, (New-Object Text.UTF8Encoding $false))
  Say "Installing into $Root" 'Green'
}
$SettingsF = Join-Path $Root 'settings.json'
$KeyFile   = Join-Path $Root 'api-key.txt'
$ConfigF   = Join-Path $Root 'basalt_config.json'
$RunF      = Join-Path $Root 'running.json'
$LogF      = Join-Path $Root 'server.log'
$ErrF      = Join-Path $Root 'server.err.log'

# --- Settings: the defaults you can change with -Settings (or "Settings" in the harness menu) -------------------------
# Each is stored in settings.json only once you change it. $null as a default means "leave it to the model".
$SettingGroups = [ordered]@{ ai = 'AI model'; harness = 'Harness'; web = 'Remote access'; runner = 'Runner' }
$SettingDefs = @(
  @{ Group = 'ai'; Key = 'defModel'; Label = 'Model'; Type = 'model'; Default = 'last' }
  @{ Group = 'ai'; Key = 'askModel'; Label = 'Ask which model at start'; Type = 'yesno'; Default = $true; Help = 'Only asked when you have more than one.' }
  @{ Group = 'ai'; Key = 'defContext'; Label = 'Context size'; Type = 'choice'; Default = 'last'
     Values = @('last', 65536, 131072, 262144, 524288, 1048576); Names = @('same as last time', '64K', '128K', '256K', '512K', '1M') }
  @{ Group = 'ai'; Key = 'askContext'; Label = 'Ask how much context at start'; Type = 'yesno'; Default = $true }
  @{ Group = 'ai'; Key = 'autoCompact'; Label = 'Auto-compact long chats'; Type = 'yesno'; Default = $true
     Help = 'Sums up a long chat by itself before the context is full, so it can go on. For Claude Code, OpenCode (its web page too) and Hermes.' }
  @{ Group = 'ai'; Key = 'compactAt'; Label = 'Compact when this full (%)'; Type = 'number'; Default = 95; Min = 30; Max = 98; Whole = $true
     Help = 'Lower = sooner, which leaves more room for the summary and for big files.' }
  @{ Group = 'ai'; Key = 'thinking'; Label = 'Thinking effort'; Type = 'choice'; Default = $null
     Values = @($null, 'none', 'low', 'medium', 'high', 'xhigh', 'max'); Names = @('model default', 'none (fastest)', 'low', 'medium', 'high', 'xhigh', 'max')
     Help = 'For Claude Code, OpenCode and the web chat. Hermes has its own setting (agent.reasoning_effort in its config).' }
  @{ Group = 'ai'; Key = 'temperature'; Label = 'Temperature'; Type = 'number'; Default = $null; Min = 0; Max = 2; Help = '0 = always the likeliest word, higher = more varied.' }
  @{ Group = 'ai'; Key = 'topP'; Label = 'Top P'; Type = 'number'; Default = $null; Min = 0.01; Max = 1; Help = '1 = off.' }
  @{ Group = 'ai'; Key = 'topK'; Label = 'Top K'; Type = 'number'; Default = $null; Min = 0; Max = 1000; Whole = $true; Help = '0 = off.' }
  @{ Group = 'ai'; Key = 'minP'; Label = 'Min P'; Type = 'number'; Default = $null; Min = 0; Max = 1; Help = '0 = off.' }
  @{ Group = 'ai'; Key = 'repeatPenalty'; Label = 'Repetition penalty'; Type = 'number'; Default = $null; Min = 0.5; Max = 2; Help = '1 = off.' }
  @{ Group = 'ai'; Key = 'maxOutput'; Label = 'Longest reply (tokens)'; Type = 'number'; Default = $null; Min = 256; Max = 1048576; Whole = $true
     Blank = 'automatic'; Help = 'For Claude Code and OpenCode, at most half the context. Hermes has its own setting.' }
  @{ Group = 'ai'; Key = 'vision'; Label = 'Image input'; Type = 'yesno'; Default = $true }
  @{ Group = 'ai'; Key = 'drafter'; Label = 'Drafter (speeds up replies)'; Type = 'choice'; Default = 'auto'
     Values = @('auto', 'mtp', 'off'); Names = @('best one in the model file', 'built-in MTP', 'off (slowest)') }
  @{ Group = 'ai'; Key = 'kv'; Label = 'Context memory format'; Type = 'choice'; Default = 'auto'
     Values = @('auto', 'nvfp4', 'int8', 'fp16'); Names = @('best for the model', 'nvfp4 (smallest)', 'int8', 'fp16 (most exact, most memory)')
     Help = 'If Basalt will not start after a change here, set it back to the first choice.' }

  @{ Group = 'harness'; Key = 'defHarness'; Label = 'Harness'; Type = 'choice'; Default = 'last'
     Values = @('last', 'guard', 'skip', 'manual', 'hermes', 'hermes-yolo', 'hermes-remote', 'opencode', 'opencode-yolo', 'opencode-web', 'opencode-web-yolo', 'opencode-phone', 'web')
     Names = @('same as last time', 'Claude Code, Qwen checks commands', 'Claude Code, never asks', 'Claude Code, asks you', 'Hermes Agent', 'Hermes Agent, --yolo', 'Hermes for your other computers', 'OpenCode, asks you', 'OpenCode, never asks', 'OpenCode web page', 'OpenCode web page, always allow', 'OpenCode phone app', 'web chat') }
  @{ Group = 'harness'; Key = 'askHarness'; Label = 'Ask which harness at start'; Type = 'yesno'; Default = $true; Help = 'The "Basalt" shortcut only; the others always open their own harness.' }
  @{ Group = 'harness'; Key = 'workDir'; Label = 'Work folder'; Type = 'folder'; Default = $null; Blank = 'Documents\Claude-work' }
  @{ Group = 'harness'; Key = 'claudeArgs'; Label = 'Extra Claude Code options'; Type = 'text'; Default = $null; Blank = 'none'; Help = 'Added to every launch, for example: --verbose' }
  @{ Group = 'harness'; Key = 'hermesArgs'; Label = 'Extra Hermes options'; Type = 'text'; Default = $null; Blank = 'none'; Help = 'Added to every "hermes chat".' }
  @{ Group = 'harness'; Key = 'opencodeArgs'; Label = 'Extra OpenCode options'; Type = 'text'; Default = $null; Blank = 'none' }
  @{ Group = 'harness'; Key = 'afterClose'; Label = 'When the harness closes'; Type = 'choice'; Default = 'ask'
     Values = @('ask', 'stop', 'keep'); Names = @('ask me', 'stop Basalt (frees the GPU)', 'keep Basalt running') }

  @{ Group = 'web'; Key = 'webPassword'; Label = 'Password'; Type = 'text'; Default = $null; Blank = 'made at the first start'
     Help = 'For the web page (user name "opencode") and for Hermes on your other computers (user name "hermes"). Whoever has it and can reach this PC can run commands on it.' }
  @{ Group = 'web'; Key = 'webAsk'; Label = 'Ask before commands and changes'; Type = 'yesno'; Default = $true; Help = 'For the web page and the phone app; the questions appear there. The mode "Web page, always allow" never asks, whatever you pick here.' }
  @{ Group = 'web'; Key = 'webLocalOnly'; Label = 'Only the model on this PC'; Type = 'yesno'; Default = $true; Help = 'For the web page and the phone app. No = they also offer OpenCode''s own cloud models. What you write to those leaves this PC.' }
  @{ Group = 'web'; Key = 'webTailscale'; Label = 'Open it to my Tailscale devices'; Type = 'yesno'; Default = $true; Help = 'Only while the page is running, and only to devices on your own Tailscale network. No = this PC only.' }
  @{ Group = 'web'; Key = 'webPort'; Label = 'Port of the page'; Type = 'number'; Default = 4096; Min = 1024; Max = 65535; Whole = $true; Help = 'Change it only if another program already uses 4096.' }
  @{ Group = 'web'; Key = 'phoneVia'; Label = 'How the phone app connects'; Type = 'choice'; Default = 'tailscale'
     Values = @('tailscale', 'tunnel'); Names = @('Tailscale (only your own devices)', 'OpenTunnel (opencode pair --remote)')
     Help = 'Both work from anywhere. Tailscale needs its app on the phone. OpenTunnel does not, but it puts OpenCode on the internet, behind a password.' }
  @{ Group = 'web'; Key = 'phonePort'; Label = 'Port for the phone app'; Type = 'number'; Default = 4097; Min = 1024; Max = 65535; Whole = $true; Help = 'Change it only if another program already uses 4097.' }
  @{ Group = 'web'; Key = 'hermesPort'; Label = 'Port for Hermes'; Type = 'number'; Default = 9120; Min = 1024; Max = 65534; Whole = $true; Help = 'For Hermes Light on your other computers. The next port after it is used too, on this PC only.' }

  @{ Group = 'runner'; Key = 'port'; Label = 'Port'; Type = 'number'; Default = 8080; Min = 1024; Max = 65535; Whole = $true }
  @{ Group = 'runner'; Key = 'network'; Label = 'Let other devices use it'; Type = 'yesno'; Default = $false; Help = 'They need the API key, and Windows Firewall must allow the port.' }
  @{ Group = 'runner'; Key = 'apiKey'; Label = 'API key'; Type = 'key'; Default = $null   # kept in api-key.txt, not in settings.json
     Help = 'The programs opened from here get it by themselves; other devices need it typed in. A long one is harder to guess.' }
  @{ Group = 'runner'; Key = 'idleMinutes'; Label = 'Unload when idle (minutes)'; Type = 'number'; Default = $null; Min = 1; Max = 1440; Whole = $true
     Blank = 'never'; Help = 'Frees the GPU after this long without requests; the next one loads the model again.' }
  @{ Group = 'runner'; Key = 'modelsDir'; Label = 'Models folder'; Type = 'folder'; Default = $null; Blank = "LM Studio's" }
  @{ Group = 'runner'; Key = 'serverArgs'; Label = 'Extra Basalt options'; Type = 'text'; Default = $null; Blank = 'none'
     Help = 'For "basalt serve", for example: --answer-room 2048. A wrong one stops Basalt from starting.' }
)

function Get-Setting([string]$key) {
  $v = (Load-Settings).$key
  if ($null -ne $v -and "$v" -ne '') { return $v }
  return ($SettingDefs | Where-Object { $_.Key -eq $key }).Default
}

function Format-Setting($def) {
  $v = Get-Setting $def.Key
  switch ($def.Type) {
    'yesno'  { return $(if ($v) { 'yes' } else { 'no' }) }
    'choice' { for ($i = 0; $i -lt $def.Values.Count; $i++) { if ("$($def.Values[$i])" -eq "$v") { return $def.Names[$i] } } }
    'model'  { return $(if ($v -eq 'last') { 'same as last time' } else { [IO.Path]::GetFileNameWithoutExtension($v) }) }
    'key'    { $k = Get-ApiKey; return $(if (-not $k) { 'not set' } elseif ($k.Length -lt 12) { 'set' } else { "ends in $($k.Substring($k.Length - 4))" }) }
  }
  if ($null -eq $v) { return $(if ($def.Blank) { $def.Blank } else { 'model default' }) }
  return [Convert]::ToString($v, [Globalization.CultureInfo]::InvariantCulture)
}

function Edit-Setting($def) {
  $now = Get-Setting $def.Key
  if ($def.Type -in 'yesno', 'choice', 'model') {
    if ($def.Type -eq 'yesno') { $values = @($true, $false); $names = @('Yes', 'No') }
    elseif ($def.Type -eq 'choice') { $values = $def.Values; $names = $def.Names }
    else { $found = @(Find-Packs); $values = @('last') + @($found | ForEach-Object { $_.FullName }); $names = @('same as last time') + @($found | ForEach-Object { $_.BaseName }) }
    $at = 0; for ($i = 0; $i -lt $values.Count; $i++) { if ("$($values[$i])" -eq "$now") { $at = $i } }
    $i = Select-Menu "Settings  $G_IN  $($SettingGroups[$def.Group])  $G_IN  $($def.Label)" $names $at -Help (@($def.Help) * $names.Count) -Leave 'back'
    if ($i -ge 0) { Save-Setting $def.Key $values[$i] }
    return
  }
  $isKey = $def.Type -eq 'key'
  $dash = if ($isKey) { 'make a new one' } else { "default ($(if ($def.Blank) { $def.Blank } elseif ($null -ne $def.Default) { $def.Default } else { 'model default' }))" }
  $shown = if ($isKey -and (Get-ApiKey)) { Get-ApiKey } else { Format-Setting $def }   # the list shows only the end of the key, this screen all of it
  $problem = ''
  while ($true) {
    $in = "$(Read-Field "Settings  $G_IN  $($SettingGroups[$def.Group])  $G_IN  $($def.Label)" $shown $def.Help $dash $problem)".Trim()
    if (-not $in) { return }
    if ($isKey) {
      $problem = if ($in -ne '-') { Get-KeyProblem $in }
      if ($problem) { continue }
      Save-ApiKey $(if ($in -eq '-') { New-ApiKey } else { $in }); return
    }
    if ($in -eq '-') { Save-Setting $def.Key $null; return }
    if ($def.Type -eq 'number') {
      $n = 0.0
      $ok = [double]::TryParse($in.Replace(',', '.'), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)
      if (-not $ok -or $n -lt $def.Min -or $n -gt $def.Max -or ($def.Whole -and $n -ne [Math]::Floor($n))) {
        $problem = "Type a $(if ($def.Whole) { 'whole ' })number from $($def.Min) to $($def.Max)."; continue
      }
      Save-Setting $def.Key $(if ($def.Whole) { [int]$n } else { $n }); return
    }
    if ($def.Type -eq 'folder') {
      $in = [Environment]::ExpandEnvironmentVariables($in.Trim('"'))
      if (-not [IO.Path]::IsPathRooted($in) -or -not (Test-Path ([IO.Path]::GetPathRoot($in)))) { $problem = 'Type a full folder path, for example D:\Work.'; continue }
    }
    Save-Setting $def.Key $in; return
  }
}

function Edit-Settings {
  $at = 0
  while ($true) {
    $keys = @($SettingGroups.Keys)
    $what = @($keys | ForEach-Object { @{ ai = 'model, context size, auto-compact, thinking'; basalt = 'GPU memory, layers in RAM, chat memory format'; harness = 'which one opens, work folder, extra options'
        web = 'password, permissions, Tailscale'; runner = 'port, other devices, API key, models folder' }[$_] })
    $i = Select-Menu 'Settings' (@($SettingGroups.Values) + @('Reset everything', 'Done')) $at -Notes ($what + @('back to the defaults; your API key and models stay', '')) -Heads @{ $keys.Count = '' } -Leave 'back'
    if ($i -lt 0 -or $i -eq $keys.Count + 1) { return }
    if ($i -eq $keys.Count) {
      if ((Select-Menu 'Put all settings back to the defaults?' @('No', 'Yes, reset them') -Help (@('Your API key, models and models folder stay.') * 2) -Leave 'back') -eq 1) {
        foreach ($d in $SettingDefs) { if ($d.Key -ne 'modelsDir' -and $null -ne (Load-Settings).($d.Key)) { Save-Setting $d.Key $(if ($d.Key -eq 'network') { $false } else { $null }) } }
        Say 'Everything is back to the defaults.' 'Green'
      }
      continue
    }
    $at = $i; $row = 0
    $defs = @($SettingDefs | Where-Object { $_.Group -eq $keys[$i] })
    while ($true) {
      $now = Load-Settings
      $r = Select-Menu "Settings  $G_IN  $($SettingGroups[$keys[$i]])" (@($defs | ForEach-Object { $_.Label }) + 'Back') $row -Notes @($defs | ForEach-Object { Format-Setting $_ }) -Help (@($defs | ForEach-Object { "$($_.Help)" }) + '') `
        -Plain (@($defs | ForEach-Object { $null -eq $now.($_.Key) -or "$($now.($_.Key))" -in '', "$($_.Default)" }) + $true) -Heads @{ $defs.Count = '' } -Leave 'back'
      if ($r -lt 0 -or $r -eq $defs.Count) { break }
      $row = $r; Edit-Setting $defs[$r]
    }
  }
}

function Split-Options([string]$s) {   # "--a "b c"" -> --a, b c
  return @([regex]::Matches($s, '"([^"]*)"|(\S+)') | ForEach-Object { if ($_.Groups[2].Success) { $_.Groups[2].Value } else { $_.Groups[1].Value } })
}

$WorkDir = if ($env:BASALT_WORKDIR) { $env:BASALT_WORKDIR } elseif (Get-Setting 'workDir') { Get-Setting 'workDir' } else { Join-Path $HOME 'Documents\Claude-work' }
$Port    = [int](Get-Setting 'port')

function Get-LMStudioFolder {
  if ($env:BASALT_MODELS_DIR) { return $env:BASALT_MODELS_DIR }
  if (Get-Setting 'modelsDir') { return (Get-Setting 'modelsDir') }
  $f = Join-Path $HOME '.lmstudio\settings.json'
  if (Test-Path $f) { try { $d = (Get-Content $f -Raw | ConvertFrom-Json).downloadsFolder; if ($d -and (Test-Path $d)) { return $d } } catch {} }
  return Join-Path $HOME '.lmstudio\models'
}

function Find-CudaBin {
  $roots = @()
  if ($env:CUDA_PATH) { $roots += $env:CUDA_PATH }
  $base = Join-Path $env:ProgramFiles 'NVIDIA GPU Computing Toolkit\CUDA'
  if (Test-Path $base) { $roots += Get-ChildItem $base -Directory | Where-Object Name -like 'v13*' | Sort-Object Name -Descending | ForEach-Object FullName }
  $bins = @(foreach ($r in $roots) { Join-Path $r 'bin\x64'; Join-Path $r 'bin' })
  # or NVIDIA's pip packages of the CUDA runtime and cuBLAS, which the setup installs into Basalt's Python environment
  $app = (Load-Settings).app
  if ($app) { $bins += Join-Path $app '.venv\Lib\site-packages\nvidia\cu13\bin\x86_64' }
  foreach ($b in $bins) {
    if ((Get-ChildItem $b -Filter 'cudart64_13*.dll' -ErrorAction SilentlyContinue) -and
        (Get-ChildItem $b -Filter 'cublas64_13*.dll' -ErrorAction SilentlyContinue)) { return $b }
  }
  return $null
}

# Asks before installing something; "No" stops the setup with how to do it by hand
function Confirm-Install([string]$what, [string]$manual) {
  $i = Select-Menu "Setup needs $what. Install it now?" @('Yes, install it', 'No, I will do it myself')
  if ($i -ne 0) { Fail "OK. $manual Then run this script again." }
}

function Find-Python {   # a python.exe of version 3.12 or newer, or $null
  if (Get-Command py -ErrorAction SilentlyContinue) {
    foreach ($v in '3.12', '3.13', '3.14') {
      $exe = & py "-$v" -c 'import sys; print(sys.executable)' 2>$null
      if ($LASTEXITCODE -eq 0 -and $exe) { return ([string]$exe).Trim() }
    }
  }
  $c = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python31[2-9]\python.exe'), (Join-Path $env:ProgramFiles 'Python31[2-9]\python.exe') -ErrorAction SilentlyContinue |
       Sort-Object FullName -Descending | Select-Object -First 1
  if ($c) { return $c.FullName }
  return $null
}

function Invoke-Winget([string]$id, [string]$what, [string]$manual, [string[]]$extra = @()) {
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Fail "Can't install $what automatically (winget is missing). $manual Then run this script again." }
  Say "Installing $what..." 'Cyan'
  & winget install --id $id -e --silent --accept-package-agreements --accept-source-agreements @extra
  # winget returns non-zero for "already installed"; the caller checks for the result itself
}

function Install-VCRedist {   # basalt.exe needs the Microsoft Visual C++ runtime (most PCs have it)
  if (Test-Path (Join-Path $env:SystemRoot 'System32\msvcp140.dll')) { return }
  $manual = 'Install the "Visual C++ Redistributable x64" from aka.ms/vs/17/release/vc_redist.x64.exe.'
  Confirm-Install 'the Microsoft Visual C++ runtime (Windows may ask for permission)' $manual
  Invoke-Winget 'Microsoft.VCRedist.2015+.x64' 'the Visual C++ runtime' $manual
  if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\msvcp140.dll'))) { Fail "The Visual C++ runtime did not install. $manual" }
}

function Install-CudaLibs {   # the CUDA 13 runtime and cuBLAS, as NVIDIA's pip packages (no CUDA toolkit needed)
  if (Find-CudaBin) { return }
  $manual = 'Install the CUDA 13 toolkit from developer.nvidia.com/cuda-downloads.'
  Confirm-Install "NVIDIA's CUDA 13 runtime and cuBLAS libraries (about 600 MB, kept inside Basalt's folder)" $manual
  Say 'Installing the CUDA 13 libraries...' 'Cyan'
  & (Join-Path (Load-Settings).app '.venv\Scripts\python.exe') -m pip install --disable-pip-version-check -q 'nvidia-cuda-runtime==13.*' 'nvidia-cublas==13.*'
  if ($LASTEXITCODE -ne 0 -or -not (Find-CudaBin)) { Fail "The CUDA libraries did not install (see above). $manual" }
  Say '  done' 'Green'
}

function Install-ClaudeCode {
  if (Get-Command claude -ErrorAction SilentlyContinue) { return }
  $manual = 'In PowerShell run:  irm https://claude.ai/install.ps1 | iex'
  Confirm-Install "Claude Code (Anthropic's official installer from claude.ai)" $manual
  Say 'Installing Claude Code...' 'Cyan'
  & powershell -NoProfile -ExecutionPolicy Bypass -Command 'irm https://claude.ai/install.ps1 | iex'
  $lb = Join-Path $HOME '.local\bin'; if ($env:PATH -notlike "*$lb*") { $env:PATH = "$lb;$env:PATH" }
  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { Fail "Claude Code did not install (see above). $manual" }
  Say '  done' 'Green'
}

# Hermes Agent (Nous Research): installed only when you first pick it, with its own official installer
$HermesInstaller = 'https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.ps1'
function Find-Hermes {
  $c = Get-Command hermes -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($c) { return $c.Source }
  foreach ($n in 'hermes.exe', 'hermes.cmd') { $p = Join-Path $env:LOCALAPPDATA "hermes\bin\$n"; if (Test-Path $p) { return $p } }
  return $null
}

function Install-Hermes {
  $h = Find-Hermes; if ($h) { return $h }
  $manual = "In PowerShell run:  iex (irm $HermesInstaller)"
  Confirm-Install "Hermes Agent (Nous Research's official installer from GitHub; it brings its own Python, Git and tools)" $manual
  Say 'Installing Hermes Agent (a few minutes)...' 'Cyan'
  # -NonInteractive skips Hermes's own provider questions (this script points it at Basalt); no background service
  & powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((irm '$HermesInstaller'))) -NonInteractive -NoGatewayService" | Out-Host
  $bin = Join-Path $env:LOCALAPPDATA 'hermes\bin'; if ($env:PATH -notlike "*$bin*") { $env:PATH = "$bin;$env:PATH" }
  $h = Find-Hermes
  if (-not $h) { Fail "Hermes Agent did not install (see above). $manual" }
  Say '  done' 'Green'
  return $h
}

# Points Hermes's own config at Basalt, unless Hermes is already set up for another provider: then the launch passes
# Basalt's address on the command line only and leaves that setup alone. Returns $true when the config points at Basalt.
function Set-HermesModel([string]$hermes, [int]$ctx) {
  $url = "http://127.0.0.1:$Port/v1"
  $get = { param($k) $ErrorActionPreference = 'Continue'; & $hermes config get $k 2>$null | Select-Object -Last 1 }   # an unset key is an error
  $prov = "$(& $get 'model.provider')".Trim(); $base = "$(& $get 'model.base_url')".Trim().TrimEnd('/')
  $same = $base -eq $url
  # ours too when only the port is different (changed in Settings), or when Muse-Glimmer-Runner pointed it at itself
  $mine = $prov -match 'custom' -and ($same -or ($base -match '^http://127\.0\.0\.1:\d+/v1$' -and "$(& $get 'model.key_env')".Trim() -in 'QWEN4_RUNNER_API_KEY', 'MUSE_GLIMMER_RUNNER_API_KEY'))
  if (-not $mine -and $prov -and $prov -notmatch 'not set|^auto$') { return $false }
  $at = Get-CompactAt $ctx; $compact = "$at of $ctx"; $s = Load-Settings
  if ($mine -and $same -and [int]$s.hermesContext -eq $ctx -and $s.hermesCompact -eq $compact) { return $true }
  Say 'Pointing Hermes Agent at Basalt...' 'Cyan'
  # key_env: Hermes reads the key from this variable, which is set only while it runs, so the key is not copied anywhere
  $set = [ordered]@{ 'model.provider' = 'custom'; 'model.base_url' = $url; 'model.default' = $Alias; 'model.key_env' = 'QWEN4_RUNNER_API_KEY'; 'model.context_length' = [string]$ctx }
  if ($at) {   # both: under 512K Hermes raises a share below 75% to 75%, but it always keeps to the number of tokens
    $set['compression.enabled'] = 'true'; $set['compression.threshold_tokens'] = [string]$at
    $set['compression.threshold'] = ([int](Get-Setting 'compactAt') / 100).ToString([Globalization.CultureInfo]::InvariantCulture)
  } else { $set['compression.enabled'] = 'false' }
  foreach ($k in $set.Keys) {
    & $hermes config set $k $set[$k] | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "Could not set $k in Hermes's config. Run:  hermes config set $k $($set[$k])" }
  }
  Save-Setting hermesContext $ctx; Save-Setting hermesCompact $compact
  return $true
}

# OpenCode (anomalyco/opencode): installed only when you first pick it, from its official npm package or, without
# Node.js, its official Windows release
$OpenCodeZip = 'https://opencode.ai/update/api/latest/cli/opencode/opencode-windows-' + $(if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }) + '.zip'
function Find-OpenCode {
  $c = Get-Command opencode -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($c) {
    # npm's opencode.cmd goes through cmd.exe, which mangles prompts with quotes, & or |: use the real exe behind it
    $exe = Join-Path (Split-Path $c.Source) 'node_modules\@opencode\cli\bin\opencode.exe'
    if ($c.Source -like '*.cmd' -and (Test-Path $exe)) { return $exe }
    return $c.Source
  }
  foreach ($p in @((Join-Path $Root 'opencode\opencode.exe'), (Join-Path $HOME '.opencode\bin\opencode.exe'), (Join-Path $env:APPDATA 'npm\opencode.cmd'))) {
    if (Test-Path $p) { return $p }
  }
  return $null
}

function Install-OpenCode {
  $o = Find-OpenCode; if ($o) { return $o }
  $ErrorActionPreference = 'Continue'   # npm and curl report progress on stderr
  if (Get-Command npm -ErrorAction SilentlyContinue) {
    $manual = 'In PowerShell run:  npm install -g @opencode/cli'
    Confirm-Install "OpenCode (its official npm package, @opencode/cli)" $manual
    Say 'Installing OpenCode...' 'Cyan'
    & npm install -g '@opencode/cli@latest' | Out-Host
    $bin = "$(& npm prefix -g)".Trim(); if ($bin -and $env:PATH -notlike "*$bin*") { $env:PATH = "$bin;$env:PATH" }
  } else {
    $dest = Join-Path $Root 'opencode'
    $manual = "Download $OpenCodeZip and unzip opencode.exe into $dest"
    Confirm-Install "OpenCode (its official Windows release from opencode.ai, kept in $dest)" $manual
    Say 'Downloading OpenCode...' 'Cyan'
    $dl = Join-Path $Root ("downloads\" + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force $dl | Out-Null
    & curl.exe -L --fail --progress-bar -o (Join-Path $dl 'opencode.zip') $OpenCodeZip
    if ($LASTEXITCODE -ne 0) { Fail "The download failed. $manual" }
    Expand-Archive (Join-Path $dl 'opencode.zip') -DestinationPath (Join-Path $dl 'x') -Force
    $exe = Get-ChildItem (Join-Path $dl 'x') -Recurse -Filter 'opencode.exe' | Select-Object -First 1
    if (-not $exe) { Fail "The download has no opencode.exe in it. $manual" }
    New-Item -ItemType Directory -Force $dest | Out-Null
    Move-Item $exe.FullName (Join-Path $dest 'opencode.exe') -Force
    Remove-Item $dl -Recurse -Force
  }
  $o = Find-OpenCode
  if (-not $o) { Fail "OpenCode did not install (see above). $manual" }
  Say '  done' 'Green'
  return $o
}

# How many tokens a chat may have before the program sums it up (Settings > AI model); 0 = never by itself
function Get-CompactAt([int]$ctx) {
  if (-not (Get-Setting 'autoCompact')) { return 0 }
  return [int][Math]::Floor($ctx * [int](Get-Setting 'compactAt') / 100)
}

# Points OpenCode at Basalt with a project config in the work folder (.opencode\opencode.jsonc), which OpenCode reads on
# top of your own global config there and nowhere else. The key comes from a variable set only while OpenCode runs.
# OpenCode 2 and OpenCode 1 use different config keys; the installed version decides which are written.
$OpenCodeMark = '// Written by qwen4-run.ps1 for OpenCode on Basalt'
function Set-OpenCodeConfig([string]$opencode, [int]$ctx, [bool]$ask, [string]$name, [bool]$localOnly = $false, [string]$file = '') {
  $ver = "$(& { $ErrorActionPreference = 'Continue'; & $opencode --version 2>$null } | Select-Object -First 1)".Trim()   # "opencode v2.5.1"
  $script:OpenCodeV1 = $ver -match '(^|\s)v?1\.\d'
  $f = if ($file) { $file } else { Join-Path $WorkDir '.opencode\opencode.jsonc' }
  # (a config from Muse-Glimmer-Runner, which can share this folder, is replaced too: that runner writes its own again)
  if ((Test-Path $f) -and [string](Get-Content $f -TotalCount 1) -notmatch '^// Written by (qwen4|muse-glimmer|muse-glimmer-basalt)-run\.ps1') {
    Say "Leaving your own $f as it is (it decides OpenCode's model and permissions in $WorkDir)." 'Yellow'
    return
  }
  $url = "http://127.0.0.1:$Port/v1"
  $model = [ordered]@{ name = $name; limit = [ordered]@{ context = $ctx; output = $(if ($MaxOut) { $MaxOut } else { 65536 }) } }
  if ($script:OpenCodeV1) {
    $cfg = [ordered]@{ '$schema' = 'https://opencode.ai/config.json'; model = "basalt/$Alias"
      provider = [ordered]@{ basalt = [ordered]@{ npm = '@ai-sdk/openai-compatible'; name = 'Basalt (local)'
        options = [ordered]@{ baseURL = $url; apiKey = '{env:QWEN4_RUNNER_API_KEY}' }; models = [ordered]@{ $Alias = $model } } }
      compaction = $(if ($at = Get-CompactAt $ctx) { [ordered]@{ auto = $true; reserved = $ctx - $at } } else { [ordered]@{ auto = $false } })
      permission = [ordered]@{ bash = $(if ($ask) { 'ask' } else { 'allow' }); edit = $(if ($ask) { 'ask' } else { 'allow' }) } }
  } else {
    $rules = @(if ($ask) { @([ordered]@{ action = 'shell'; resource = '*'; effect = 'ask' }, [ordered]@{ action = 'edit'; resource = '*'; effect = 'ask' }) }
             else      { @([ordered]@{ action = '*'; resource = '*'; effect = 'allow' }) })   # @( ) around it all: PowerShell would write a single rule without its list, and OpenCode skips that
    $cfg = [ordered]@{ '$schema' = 'https://opencode.ai/config.json'; model = "basalt/$Alias"
      providers = [ordered]@{ basalt = [ordered]@{ name = 'Basalt (local)'; env = @('QWEN4_RUNNER_API_KEY')
        package = '@opencode/ai/providers/openai-compatible'
        settings = [ordered]@{ baseURL = $url; apiKey = '{env:QWEN4_RUNNER_API_KEY}' }; models = [ordered]@{ $Alias = $model } } }
      # buffer: the room it keeps free, in tokens: exact on a small context too
      compaction = $(if ($at = Get-CompactAt $ctx) { [ordered]@{ auto = $true; buffer = $ctx - $at } } else { [ordered]@{ auto = $false } })
      permissions = $rules }
    # ordered, the last match counts: no provider but this PC's own model
    if ($localOnly) { $cfg.policies = @([ordered]@{ action = 'provider.use'; resource = '*'; effect = 'deny' }, [ordered]@{ action = 'provider.use'; resource = 'basalt'; effect = 'allow' }) }
  }
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  $text = "$OpenCodeMark ($(if ($ver) { $ver } else { 'OpenCode version unknown' })); rewritten at each launch. Delete it to stop.`r`n" + ($cfg | ConvertTo-Json -Depth 8)
  [IO.File]::WriteAllText($f, $text, (New-Object Text.UTF8Encoding $false))
}

# --- The OpenCode web page ----------------------------------------------------------------------------------------------
# OpenCode's own server and page, on this PC only. Tailscale passes the page on to your other devices, encrypted, and only
# while this window is open; nothing is opened in Windows Firewall or to the internet.
function Find-Tailscale {
  $c = Get-Command tailscale -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($c) { return $c.Source }
  $p = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
  if (Test-Path $p) { return $p }
  return $null
}

function Get-WebPassword {
  $p = [string](Get-Setting 'webPassword')
  if ($p) { return $p }
  $b = New-Object byte[] 9; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
  $p = [Convert]::ToBase64String($b).Replace('+', 'x').Replace('/', 'y')
  Save-Setting webPassword $p
  return $p
}

function Get-HttpCode([string]$url) {   # 401 = the page, asking for its password; 0 = nothing there
  try { return [int](Invoke-WebRequest $url -UseBasicParsing -TimeoutSec 4).StatusCode }
  catch { if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode } return 0 }
}

function Connect-Tailscale {   # @{ Exe; State; Ip }, or $null without it: then things work on this PC only
  $ts = Find-Tailscale
  if (-not $ts) { Say '  Tailscale is not installed, so this works on this PC only. Get it from tailscale.com/download, on both devices.' 'Yellow'; return $null }
  $ErrorActionPreference = 'Continue'
  $st = try { (& $ts status --json 2>$null) -join "`n" | ConvertFrom-Json } catch { $null }
  if ("$($st.BackendState)" -ne 'Running') {
    if ((Select-Menu 'Tailscale is not connected. Connect it now?' @('Yes', 'No') -Notes @('your other devices can use it then', 'this PC only')) -ne 0) { return $null }
    & $ts up | Out-Host
    $st = try { (& $ts status --json 2>$null) -join "`n" | ConvertFrom-Json } catch { $null }
    if ("$($st.BackendState)" -ne 'Running') { Say '  Tailscale did not connect, so this works on this PC only.' 'Yellow'; return $null }
  }
  return @{ Exe = $ts; State = $st; Ip = [string](@($st.Self.TailscaleIPs) | Where-Object { $_ -match '^100\.' } | Select-Object -First 1) }
}

function Read-PageKey {   # the key pressed in a window that keeps something running, or ''
  if ($script:TestQueue.Count) { return [string]$script:TestQueue.Dequeue() }
  if ($env:BASALT_TEST_INPUT -or [Console]::IsInputRedirected) { if (Test-Path (Join-Path $Root 'stop-web')) { Remove-Item (Join-Path $Root 'stop-web'); return 's' }; return '' }   # tests stop it with a file
  if ([Console]::KeyAvailable) { return [string][Console]::ReadKey($true).KeyChar }
  return ''
}

function Start-TailscaleShare([int]$p, $net = (Connect-Tailscale), [string]$probe = '/api/info', [int]$code = 401, [int]$to = $p) {   # @{ Proc; Name; Ip }, or $null when it stays on this PC
  if (-not $net) { return $null }
  $ts = $net.Exe; $st = $net.State; $ip = $net.Ip; $ErrorActionPreference = 'Continue'
  $log = Join-Path $Root 'tailscale-serve.log'
  # in the foreground: Tailscale drops the forwarding by itself when this process ends
  $proc = Start-Process -FilePath $ts -ArgumentList "serve --tcp=$p tcp://127.0.0.1:$to" -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
  foreach ($i in 1..15) {
    Start-Sleep -Milliseconds 700
    if ($proc.HasExited) { break }
    if ((Get-HttpCode "http://${ip}:$p$probe") -eq $code) { return @{ Proc = $proc; Name = "$($st.Self.DNSName)".Split('.')[0]; Ip = $ip } }
  }
  if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
  Say '  Tailscale could not pass it on, so it works on this PC only. What it said:' 'Yellow'
  Get-Content $log, "$log.err" -Tail 6 -ErrorAction SilentlyContinue | ForEach-Object { Say "    $_" 'DarkGray' }
  return $null
}

# The API key: Basalt asks every program for it. It has its own file, which Basalt reads when it starts.
function Get-ApiKey { if (Test-Path $KeyFile) { return "$(Get-Content $KeyFile -TotalCount 1)".Trim() } return '' }
function New-ApiKey { $b = New-Object byte[] 24; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); return 'bsk-' + (($b | ForEach-Object { $_.ToString('x2') }) -join '') }
function Save-ApiKey([string]$k) { New-Item -ItemType Directory -Force $Root | Out-Null; [IO.File]::WriteAllText($KeyFile, $k) }
function Get-KeyProblem([string]$k) {   # what is wrong with a typed key, or '': every program must be able to send it
  if ($k -cmatch '[^A-Za-z0-9._~+/=-]') { return 'Use only letters, digits and - _ . ~ + / = (no spaces).' }
  if ($k -cnotmatch '^[A-Za-z0-9]') { return 'Start it with a letter or a digit.' }
  if ($k.Length -lt 4) { return 'Use at least 4 characters.' }
  return ''
}

function Complete-Harness([string]$name) {   # the harness closed: stop Basalt, keep it, or ask (Settings > Harness)
  $do = Get-Setting 'afterClose'
  if ($do -eq 'ask') {
    $i = Select-Menu "$name closed. Keep Basalt running?" @('Stop it', 'Keep it running') -Notes @('frees the GPU', 'the next launch starts at once')
    $do = if ($i -eq 0) { 'stop' } else { 'keep' }
  }
  if ($do -eq 'stop') { Stop-Basalt } else { Say 'Basalt is still running. Stop it with:  qwen4-run.ps1 -Stop' 'DarkGray' }
}

# Other model servers: a card this size can't hold two models. Asks before it stops them.
function Stop-OtherEngines {
  $mine = if (Test-Path $RunF) { (Get-Content $RunF -Raw | ConvertFrom-Json).pid } else { 0 }
  $all = @(Get-CimInstance Win32_Process -Filter "Name='basalt.exe' OR Name='strata-glimmer.exe' OR Name='llama-server.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $mine -and $_.ParentProcessId -ne $mine })
  if (-not $all) { return }
  $names = @($all | ForEach-Object { switch ($_.Name) { 'basalt.exe' { 'Basalt' } 'strata-glimmer.exe' { 'Strata (Muse Glimmer)' } default { 'llama-server' } } } | Select-Object -Unique) -join ' and '
  $i = Select-Menu "$names is running with another model. Stop it?" @('Yes, stop it', 'No, leave it running') -Help (@('Two models rarely fit on one GPU.') * 2)
  if ($i -lt 0) { Say 'Cancelled.'; exit 0 }
  if ($i -ne 0) { return }
  foreach ($o in $all) {
    $id = $o.ProcessId
    if ($o.Name -eq 'strata-glimmer.exe') {   # its Python server would start it again: stop that one, and the engine with it
      $up = Get-CimInstance Win32_Process -Filter "ProcessId=$($o.ParentProcessId)" -ErrorAction SilentlyContinue
      if ($up -and $up.Name -eq 'python.exe') { $id = $up.ProcessId }
    }
    try { & taskkill.exe /PID $id /T /F 2>&1 | Out-Null } catch {}
  }
  Start-Sleep 2
}

function Test-Server {   # returns the /health object, or $null if nothing answers
  try { return Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 3 } catch { return $null }
}

function Test-ServerKey {   # does the running Basalt take the saved key? It keeps the one it was started with
  try { [void](Invoke-RestMethod "http://127.0.0.1:$Port/v1/status" -Headers @{ Authorization = "Bearer $(Get-ApiKey)" } -TimeoutSec 5) }
  catch { if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 401) { return $false } }
  return $true
}

# The token limit sensor: how many tokens the card can really hold right now. Basalt starts with any context you pick, but
# past this many tokens it refuses the request. 0 = it gave no number.
function Get-TokenLimit {
  try { return [int](Invoke-RestMethod "http://127.0.0.1:$Port/v1/status" -Headers @{ Authorization = "Bearer $(Get-ApiKey)" } -TimeoutSec 5).context.elastic_kv_ceiling } catch { return 0 }
}
function Format-Tokens([int]$n) { if ($n -ge 1MB -and $n % 1MB -eq 0) { return "$($n / 1MB)M" } return "$([Math]::Floor($n / 1024))K" }

function Stop-Basalt {
  if (Test-Path $RunF) {
    $run = Get-Content $RunF -Raw | ConvertFrom-Json
    if (Get-Process -Id $run.pid -ErrorAction SilentlyContinue) {
      try { & taskkill.exe /PID $run.pid /T /F 2>&1 | Out-Null } catch {}
      Say "Stopped Basalt ($([IO.Path]::GetFileName($run.model)))."
    }
    Remove-Item $RunF -Force
  }
  # a basalt.exe this script did not start
  Get-Process basalt -ErrorAction SilentlyContinue | ForEach-Object { try { & taskkill.exe /PID $_.Id /T /F 2>&1 | Out-Null } catch {} }
}

# --- Setup checks ------------------------------------------------------------------------------------------------------
function Get-SetupProblems {
  $s = Load-Settings; $p = @()
  if (-not $s.app -or -not (Test-Path (Join-Path $s.app 'bin\basalt.exe'))) { $p += 'basalt' }
  elseif (-not (Test-Path (Join-Path $s.app '.venv\Scripts\python.exe')))   { $p += 'python' }
  if (-not (Find-CudaBin))  { $p += 'cuda' }
  if (-not (Get-ApiKey))    { $p += 'key' }
  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { $p += 'claude' }
  if (-not (Find-Packs))    { $p += 'model' }
  return $p
}

function Find-Packs([string]$lm = (Get-LMStudioFolder)) {
  if (-not (Test-Path $lm)) { return @() }
  return @(Get-ChildItem $lm -Recurse -Filter '*.basalt' -File -ErrorAction SilentlyContinue |
           Where-Object { $_.Length -gt 100MB -and $_.Name -notmatch 'Muse-Glimmer' } | Sort-Object Name)   # Muse Glimmer has its own runner
}

function Install-Basalt([switch]$Force) {
  $s = Load-Settings
  $rel = Invoke-RestMethod 'https://api.github.com/repos/jesdga95/basalt/releases/latest' -Headers @{ 'User-Agent' = 'qwen4-run' }
  $asset = $rel.assets | Where-Object name -like '*-windows-x64.zip' | Select-Object -First 1
  if (-not $asset) { Fail "The latest Basalt release ($($rel.tag_name)) has no Windows x64 download." }
  $dest = Join-Path $Root ("app\" + [IO.Path]::GetFileNameWithoutExtension($asset.name))
  if (-not $Force -and (Test-Path (Join-Path $dest 'bin\basalt.exe'))) { Save-Setting app $dest; return }
  if ($s.app -and $s.app -eq $dest -and -not $Force) { return }

  Say "Downloading Basalt $($rel.tag_name) ($([math]::Round($asset.size / 1MB)) MB)..." 'Cyan'
  $dl = Join-Path $Root ("downloads\" + [guid]::NewGuid().ToString('N'))   # a new, empty folder for the download
  New-Item -ItemType Directory -Force $dl | Out-Null
  $zip = Join-Path $dl $asset.name
  & curl.exe -L --fail --progress-bar -o $zip $asset.browser_download_url
  if ($LASTEXITCODE -ne 0) { Fail 'The download failed. Check the internet connection and run the script again.' }
  if ($asset.digest -match '^sha256:(.+)$') {
    $want = $Matches[1]; $got = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    if ($got -ne $want) { Fail "The download is damaged (checksum $got, expected $want). Run the script again." }
    Say '  checksum OK'
  }
  $tmp = Join-Path $dl 'x'
  Expand-Archive $zip -DestinationPath $tmp -Force
  $exe = Get-ChildItem $tmp -Recurse -Filter 'basalt.exe' | Where-Object { $_.Directory.Name -eq 'bin' } | Select-Object -First 1
  if (-not $exe) { Fail 'The download has no bin\basalt.exe in it.' }
  $top = $exe.Directory.Parent.FullName
  if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
  New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
  Move-Item $top $dest
  Remove-Item $dl -Recurse -Force
  Save-Setting app $dest
  Save-Setting version $rel.tag_name
  Say "  installed in $dest" 'Green'
}

function Install-Python {
  $app = (Load-Settings).app
  $venvPy = Join-Path $app '.venv\Scripts\python.exe'
  if (-not (Test-Path $venvPy)) {
    $py = Find-Python
    if (-not $py) {
      $manual = 'Install Python 3.12 or newer from python.org.'
      Confirm-Install 'Python 3.12 (from Microsoft''s winget catalog, just for your user)' $manual
      Invoke-Winget 'Python.Python.3.12' 'Python 3.12' $manual @('--scope', 'user')
      $py = Find-Python
      if (-not $py) { Fail "Python did not install (see above). $manual" }
    }
    Say "Making Basalt's Python environment ($py)..." 'Cyan'
    & $py -m venv (Join-Path $app '.venv')
    if ($LASTEXITCODE -ne 0) { Fail 'Could not make the Python environment.' }
  }
  Say 'Installing the Python packages Basalt needs...' 'Cyan'
  # Basalt releases up to v0.10 list their packages in requirements.txt, newer ones in pyproject.toml
  $req = Join-Path $app 'requirements.txt'; $toml = Join-Path $app 'pyproject.toml'
  if (Test-Path $req) { $what = @('-r', $req) }
  elseif ((Test-Path $toml) -and [IO.File]::ReadAllText($toml) -match '(?ms)^dependencies\s*=\s*\[(.*?)^\]') { $what = @([regex]::Matches($Matches[1], '(?m)^\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }
  else { Fail "Can't tell which Python packages this Basalt needs ($app has no requirements.txt or pyproject.toml)." }
  & $venvPy -m pip install --disable-pip-version-check -q @what
  if ($LASTEXITCODE -ne 0) { Fail 'pip could not install the requirements (see above).' }
  Say '  done' 'Green'
}

function Set-ApiKey([switch]$Ask) {
  if ((Get-ApiKey) -and -not $Ask) { return }
  Say ''
  Say 'Basalt API key: Claude Code sends it to Basalt, and any other device that uses Basalt needs it too. You can change it later in Settings, under Runner.'
  do {
    $k = (Read-Line 'Paste an API key, or press Enter to make a new one' -Secret).Trim()
    $problem = if ($k) { Get-KeyProblem $k }
    if ($problem) { Say "  $problem" 'Yellow' }
  } while ($problem)
  Save-ApiKey $(if ($k) { $k } else { New-ApiKey })
  Say $(if ($k) { "  key saved in $KeyFile" } else { "  made a new key (saved in $KeyFile)" })
}

function Set-Network {
  $i = Select-Menu 'Should other devices be able to use Basalt too?' @('No, only this PC', 'Yes, also my network and Tailscale') -Notes @('safest', 'needs the API key')
  if ($i -lt 0) { return }
  Save-Setting network ([bool]($i -eq 1))
  if ($i -eq 1) {
    $rule = Get-NetFirewallRule -DisplayName "Basalt (port $Port)" -ErrorAction SilentlyContinue
    if (-not $rule) {
      Say "  Windows Firewall must allow port $Port. Run this once in an admin PowerShell:" 'Yellow'
      Say "    New-NetFirewallRule -DisplayName 'Basalt (port $Port)' -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Any"
    }
  }
}

function Get-HfCommand {
  $app = (Load-Settings).app
  $venvHf = Join-Path $app '.venv\Scripts\hf.exe'
  if (Test-Path $venvHf) { return $venvHf }
  $sys = Get-Command hf -ErrorAction SilentlyContinue
  if ($sys) { return $sys.Source }
  Say 'Installing the Hugging Face downloader...' 'Cyan'
  & (Join-Path $app '.venv\Scripts\python.exe') -m pip install --disable-pip-version-check -q 'huggingface_hub[cli]'
  return $venvHf
}

function Get-Model {
  $lm = Get-LMStudioFolder
  $items = @($Catalog | ForEach-Object { $_.Name }) + 'Skip for now'
  $i = Select-Menu "Download a Basalt model into $($lm)?" $items -Notes @($Catalog | ForEach-Object { "$($_.GB) GB" })
  if ($i -lt 0 -or $i -ge $Catalog.Count) { return }
  $m = $Catalog[$i]
  $dir = Join-Path $lm ($m.Repo -replace '/', '\')
  New-Item -ItemType Directory -Force $dir | Out-Null
  $drive = (Get-Item $dir).PSDrive
  $freeGB = [math]::Round((Get-PSDrive $drive.Name).Free / 1GB, 1)
  $have = Get-Item (Join-Path $dir $m.File) -ErrorAction SilentlyContinue
  if (-not $have -and $freeGB -lt $m.GB + 2) {
    Fail ("$($m.File) needs $($m.GB) GB and drive $($drive.Name): has $freeGB GB free. Free up space, or choose another models folder with -Settings (Runner), and run the setup again.")
  }
  Say "Downloading $($m.File) to $dir (it resumes if interrupted)..." 'Cyan'
  & (Get-HfCommand) download $m.Repo $m.File --local-dir $dir
  if ($LASTEXITCODE -ne 0) { Fail 'The model download failed. Run the setup again to resume it.' }
  if ($m.Sha) {
    Say '  checking the file (a minute or two)...'
    $got = (Get-FileHash (Join-Path $dir $m.File) -Algorithm SHA256).Hash.ToLower()
    if ($got -ne $m.Sha) {
      Remove-Item (Join-Path $dir $m.File) -Force
      Fail "The downloaded file is damaged (checksum $got) and was deleted. Run the setup again to download it again."
    }
    Say '  checksum OK'
  }
  Save-Setting lastModel (Join-Path $dir $m.File)   # preselect it in the model menu
  Say '  done' 'Green'
}

# DFlash 2: a faster drafter for Qwen4 35B-A3B packs, added into the pack by Basalt's own converter. On an RTX 5060 Ti
# 8 GB it measured 84.6 tok/s against 78.0 for the built-in MTP drafter (code 93 vs 80, prose 76 vs 79).
function Add-Dflash2([string]$pack) {
  if ([IO.Path]::GetFileName($pack) -notmatch 'Qwen4-35B-A3B' -or (Test-Dflash2 $pack)) { return }
  $i = Select-Menu "Add the DFlash 2 drafter to $([IO.Path]::GetFileName($pack))?" @('Yes, add it', 'No, keep the built-in MTP drafter') -Notes @('recommended') `
    -Help (@('Faster, most of all for code. A 750 MB download that can be undone.') * 2)
  if ($i -ne 0) { return }
  $run = if (Test-Path $RunF) { try { Get-Content $RunF -Raw | ConvertFrom-Json } catch { $null } }
  if ($run -and $run.model -eq $pack) { Stop-Basalt }   # Basalt must not have the file open
  $app = (Load-Settings).app
  if ((Split-Path $app -Leaf) -notmatch '^basalt-(v[\d.]+)') { Fail "Can't tell which Basalt version is installed ($app)." }
  $tag = $Matches[1]
  $src = Join-Path $Root "src\$tag"; $conv = Join-Path $src 'tools\convert\convert.py'
  if (-not (Test-Path $conv)) {
    Say "Downloading Basalt's converter (source of $tag)..." 'Cyan'
    $dl = Join-Path $Root ("downloads\" + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force $dl | Out-Null
    & curl.exe -L --fail --progress-bar -o (Join-Path $dl 'src.zip') "https://github.com/jesdga95/basalt/archive/refs/tags/$tag.zip"
    if ($LASTEXITCODE -ne 0) { Fail 'The download failed. Run the setup again.' }
    Expand-Archive (Join-Path $dl 'src.zip') -DestinationPath (Join-Path $dl 'x') -Force
    $top = Get-ChildItem (Join-Path $dl 'x') -Directory | Select-Object -First 1
    if (-not $top -or -not (Test-Path (Join-Path $top.FullName 'tools\convert\convert.py'))) { Fail "The $tag source has no tools\convert\convert.py." }
    if (Test-Path $src) { Remove-Item $src -Recurse -Force }
    New-Item -ItemType Directory -Force (Split-Path $src) | Out-Null
    Move-Item $top.FullName $src
    Remove-Item $dl -Recurse -Force
  }
  $dr = Join-Path $Root 'drafters\Qwen4-35B-A3B-Dflash2'
  Say 'Downloading the DFlash 2 drafter (750 MB)...' 'Cyan'
  & (Get-HfCommand) download 'RadixArk/Qwen4-35B-A3B-Dflash2' --local-dir $dr
  if ($LASTEXITCODE -ne 0) { Fail 'The drafter download failed. Run the setup again to resume it.' }
  $undo = Join-Path $Root ('undo-dflash2\' + [IO.Path]::GetFileNameWithoutExtension($pack))
  $py = Join-Path $app '.venv\Scripts\python.exe'
  Say 'Adding it to the model file (a few seconds)...' 'Cyan'
  & $py $conv --drafter $dr --into $pack --undo-dir $undo
  if ($LASTEXITCODE -ne 0) { Fail "Adding DFlash 2 failed (see above). To put the file back:  & '$py' '$conv' --roll-back --into '$pack' --undo-dir '$undo'" }
  Say "  done. To undo it later:  & '$py' '$conv' --roll-back --into '$pack' --undo-dir '$undo'" 'Green'
}

# Desktop shortcuts: "Basalt" asks which harness; the others start Basalt and go straight to one harness
$Shortcuts = @(
  @{ Name = 'Basalt';               Extra = '';         Icon = 'cmd.exe,0'; Glyph = 0xE735 },
  @{ Name = 'Claude Code + Basalt'; Extra = ' -Claude'; Icon = 'shell32.dll,24'; Glyph = 0xE943 },
  @{ Name = 'Hermes + Basalt';      Extra = ' -Hermes'; Icon = 'shell32.dll,27'; Glyph = 0xE99A },
  @{ Name = 'OpenCode + Basalt';    Extra = ' -OpenCode'; Icon = 'shell32.dll,165'; Glyph = 0xE756 },
  @{ Name = 'OpenCode Web + Basalt'; Extra = ' -OpenCodeWeb'; Icon = 'shell32.dll,17'; Glyph = 0xE774 },
  @{ Name = 'OpenCode Phone + Basalt'; Extra = ' -OpenCodePhone'; Icon = 'shell32.dll,42'; Glyph = 0xE8EA },
  @{ Name = 'Hermes Remote + Basalt'; Extra = ' -HermesRemote'; Icon = 'shell32.dll,18'; Glyph = 0xE7F7 },
  @{ Name = 'Basalt Chat';          Extra = ' -Web';    Icon = 'shell32.dll,13'; Glyph = 0xE8BD },
  @{ Name = 'Basalt Settings';      Extra = ' -Settings'; Icon = 'shell32.dll,21'; Glyph = 0xE713 }
)
function Get-ShortcutPath([string]$name) { Join-Path $(if ($env:BASALT_TEST_HOME) { $env:BASALT_TEST_HOME } else { [Environment]::GetFolderPath('Desktop') }) "$name.lnk" }

$IconMark = Join-Path $Root 'icons\v1.txt'   # there once the icons are drawn
function New-Icon([string]$file, [int]$glyph) {   # a rounded tile in the launcher's colours with one symbol from Windows' own icon font
  Add-Type -AssemblyName System.Drawing
  $png = @(foreach ($size in 256, 64, 48, 32, 16) {
    $b = New-Object Drawing.Bitmap $size, $size; $g = [Drawing.Graphics]::FromImage($b)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $box = New-Object Drawing.RectangleF 0, 0, $size, $size; $d = [single]($size * 0.44); $far = [single]($size - $d - 0.5)
    $shape = New-Object Drawing.Drawing2D.GraphicsPath
    $shape.AddArc(0, 0, $d, $d, 180, 90); $shape.AddArc($far, 0, $d, $d, 270, 90); $shape.AddArc($far, $far, $d, $d, 0, 90); $shape.AddArc(0, $far, $d, $d, 90, 90); $shape.CloseFigure()
    $c1 = [Drawing.Color]::FromArgb($Brand.Rgb[0], $Brand.Rgb[1], $Brand.Rgb[2]); $c2 = [Drawing.Color]::FromArgb($Brand.Rgb2[0], $Brand.Rgb2[1], $Brand.Rgb2[2])
    $fill = New-Object Drawing.Drawing2D.LinearGradientBrush $box, $c1, $c2, 45
    $g.FillPath($fill, $shape)
    $font = New-Object Drawing.Font 'Segoe MDL2 Assets', ([single]($size * 0.54)), ([Drawing.FontStyle]::Regular), ([Drawing.GraphicsUnit]::Pixel)
    $mid = New-Object Drawing.StringFormat; $mid.Alignment = 'Center'; $mid.LineAlignment = 'Center'
    $g.DrawString([string][char]$glyph, $font, [Drawing.Brushes]::White, $box, $mid)
    $m = New-Object IO.MemoryStream; $b.Save($m, [Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
    , @($size, $m.ToArray())
  })
  $o = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $o
  $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$png.Count); $at = 6 + 16 * $png.Count
  foreach ($p in $png) { $w.Write([byte]($p[0] % 256)); $w.Write([byte]($p[0] % 256)); $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$p[1].Length); $w.Write([uint32]$at); $at += $p[1].Length }
  foreach ($p in $png) { $w.Write([byte[]]$p[1]) }
  [IO.File]::WriteAllBytes($file, $o.ToArray())
}

function Install-Shortcut([switch]$Quiet) {
  # keep a copy of this script next to Basalt, so the shortcut does not depend on where it was downloaded
  $installed = Join-Path $Root 'qwen4-run.ps1'
  if ($PSCommandPath -and ((Resolve-Path $PSCommandPath).Path -ne $installed)) { Copy-Item $PSCommandPath $installed -Force }
  $ws = New-Object -ComObject WScript.Shell
  New-Item -ItemType Directory -Force (Split-Path $IconMark) | Out-Null
  foreach ($s in $Shortcuts) {
    $sc = $ws.CreateShortcut((Get-ShortcutPath $s.Name))
    $sc.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$installed`"$($s.Extra)"
    $sc.WorkingDirectory = $WorkDir
    $ico = Join-Path (Split-Path $IconMark) "$($s.Name -replace '[^\w]+', '-').ico"
    try { New-Icon $ico $s.Glyph; $sc.IconLocation = "$ico,0" } catch { $sc.IconLocation = "$env:SystemRoot\System32\$($s.Icon)" }   # else one of Windows' own
    $sc.Save()
  }
  $old = Get-ShortcutPath 'Claude Code (Basalt)'
  if (Test-Path $old) { Remove-Item $old -Force }
  Set-Content $IconMark 'drawn'
  if (-not $Quiet) { Say "Desktop shortcuts: $(($Shortcuts | ForEach-Object { $_.Name }) -join ', ')  (they run $installed)" 'Green' }
}

# --- Where the models go (asked once, in the first setup; later: Settings > Runner > Models folder) --------------------
function Get-FreeGB([string]$path) {
  try { return [math]::Round((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($path))).AvailableFreeSpace / 1GB, 1) } catch { return $null }
}

# What is wrong with a folder for models, or '' when it is fine (it is created then)
function Test-ModelsFolder([string]$dir) {
  if ($dir -notmatch '^[A-Za-z]:\\') { return "'$dir' is not a full folder path on a drive, such as D:\Models." }
  $drive = [IO.Path]::GetPathRoot($dir)
  if (-not [IO.Directory]::Exists($drive)) { return "There is no drive $drive on this PC." }
  if ((New-Object IO.DriveInfo $drive).DriveFormat -in 'FAT', 'FAT32') { return "Drive $drive uses FAT32, which can't hold files over 4 GB." }
  $free = Get-FreeGB $dir; $least = ($Catalog | ForEach-Object { $_.GB } | Measure-Object -Minimum).Minimum
  if ($null -ne $free -and $free -lt $least + 2 -and -not (Find-Packs $dir)) { return "Drive $drive has only $free GB free. The smallest model needs $least GB." }
  try {
    [void][IO.Directory]::CreateDirectory($dir); $t = [IO.Path]::Combine($dir, [guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllText($t, ''); [IO.File]::Delete($t)
  } catch { return "Can't write to $dir. Pick another folder." }
  return ''
}

function Select-ModelsFolder {
  $lm = Get-LMStudioFolder; $own = [IO.Path]::Combine($Root, 'models')
  $size = "The recommended model takes about $([math]::Round($Catalog[0].GB)) GB."
  $note = { param($p) $f = Get-FreeGB $p; if ($null -ne $f) { "$([math]::Round($f)) GB free" } }
  while ($true) {
    $i = Select-Menu 'Where should the model go?' @($lm, $own, 'Somewhere else...') -Notes @("recommended, $(& $note $lm)", (& $note $own), 'pick a folder, for example on another drive') `
      -Help @("LM Studio's models folder. $size", "Next to Basalt, in the $AppName folder. $size", "$size A fast SSD loads it sooner.")
    if ($i -lt 0) { Say 'Cancelled.'; exit 0 }
    $dir = @($lm, $own, '')[$i]
    if ($i -eq 2) {
      $dir = Read-Folder 'Choose the folder for the models' 'Folder for the models (for example D:\Models)'
      if (-not $dir) { continue }
      try { $dir = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables($dir)) } catch { Say "  '$dir' is not a folder path." 'Yellow'; continue }
      if ($dir -eq [IO.Path]::GetPathRoot($dir)) { $dir = [IO.Path]::Combine($dir, 'Models') }   # a whole drive: searching all of it at each start would be slow
      $dir = $dir.TrimEnd('\')
    }
    $bad = Test-ModelsFolder $dir
    if ($bad) { Say "  $bad" 'Yellow'; continue }
    if ($i -ne 0) { Save-Setting modelsDir $dir }
    Save-Setting modelsAsked $true   # a first setup that was interrupted doesn't ask again
    Say "The model goes in $dir" 'Green'
    return
  }
}

function Invoke-Setup([switch]$Full) {
  New-Item -ItemType Directory -Force $Root, $WorkDir | Out-Null
  Say 'Setting up Basalt...' 'Cyan'
  $gpu = (& nvidia-smi --query-gpu=name,compute_cap --format=csv,noheader 2>$null | Select-Object -First 1)
  if (-not $gpu) { Fail 'No NVIDIA GPU found (nvidia-smi did not answer). Basalt needs an NVIDIA RTX 50-series card with an up-to-date driver (nvidia.com/drivers).' }
  if ($gpu -notmatch ',\s*12\.[01]') { Fail "Basalt only runs on NVIDIA Blackwell cards (RTX 50 series); this PC has: $gpu" }

  $lm = Get-LMStudioFolder
  if (-not [IO.Directory]::Exists([IO.Path]::GetPathRoot($lm))) { Fail "Your models folder is $lm, but that drive isn't there. Plug it in, or choose another models folder with -Settings (Runner), then run this script again." }
  $s = Load-Settings   # only in the first setup, and only when there is a model to download
  if (-not $s.app -and -not $s.modelsAsked -and -not $s.modelsDir -and -not $env:BASALT_MODELS_DIR -and -not (Find-Packs)) { Select-ModelsFolder }

  Install-VCRedist
  Install-Basalt
  if ($Full -or -not (Test-Path (Join-Path (Load-Settings).app '.venv\Scripts\python.exe'))) { Install-Python }
  Install-CudaLibs
  Install-ClaudeCode
  Set-ApiKey -Ask:$Full
  if ($Full -or $null -eq (Load-Settings).network) { Set-Network }
  if ($Full -or -not (Find-Packs)) { Get-Model }
  foreach ($p in Find-Packs) { Add-Dflash2 $p.FullName }
  Install-Shortcut
  Say ''; Say 'Setup finished.' 'Green'
}

# --- Qwen safety check: a Claude Code hook that asks Qwen about each command ----------------------------------------
# Kept inside this script and written out at each launch. Fixed rules block known-harmful commands outright; Qwen judges
# the rest, but some things it may not simply allow: then Claude Code asks you. The same when Qwen can't be reached or
# answers unclearly.
$GuardF         = Join-Path $Root 'qwen-guard.ps1'
$GuardSettingsF = Join-Path $Root 'claude-guard-settings.json'
$GuardLog       = Join-Path $Root 'guard.log'
$GuardScript = @'
# qwen-guard.ps1 - Claude Code PreToolUse hook: asks the local Qwen (through Basalt) whether a command or file change
# could harm this computer, and answers allow / deny / ask. Written by qwen4-run.ps1; edits here are overwritten.
# Fixed rules block known-harmful commands. A second set of rules names what Qwen may not simply allow (it has no refusals
# and allowed 7 of 20 harmful test commands): then you are asked. The same when Basalt can't be reached or Qwen's answer
# can't be read.
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot   # written into the Qwen4-Runner folder, next to api-key.txt
$Log  = Join-Path $Root 'guard.log'
$Port = if ($env:BASALT_PORT) { $env:BASALT_PORT } else { '8080' }
$User = $HOME.TrimEnd('\')

function Answer([string]$decision, [string]$reason) {
  try { Add-Content -Path $Log -Encoding utf8 -Value ("{0}  {1,-5}  {2}  | {3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $decision.ToUpper(), $script:summary, $reason) } catch {}
  $json = @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; permissionDecision = $decision; permissionDecisionReason = "Qwen check: $reason" } } | ConvertTo-Json -Compress -Depth 4
  [regex]::Replace($json, '[^\x00-\x7F]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })   # plain ASCII: the console's own encoding could spoil other letters
  exit 0
}

# Any way to write a path (~/x, $HOME/x, $env:APPDATA\x, /c/x, ..\x) as C:\...
function Get-Full([string]$p, [string]$here) {
  $me = $User.Replace('$', '$$')
  $p = $p -replace '^(~|\$HOME|\$\{HOME\}|\$env:USERPROFILE|\$env:HOME|%USERPROFILE%)(?=[\\/]|$)', $me
  $p = $p -replace '^(\$env:LOCALAPPDATA|%LOCALAPPDATA%)(?=[\\/]|$)', "$me\AppData\Local" -replace '^(\$env:APPDATA|%APPDATA%)(?=[\\/]|$)', "$me\AppData\Roaming"
  $p = $p -replace '^(\$env:TE?MP|%TE?MP%|/tmp)(?=[\\/]|$)', [IO.Path]::GetTempPath().TrimEnd('\').Replace('$', '$$')
  $p = ($p -replace '^/([a-zA-Z])(?=/|$)', '$1:').Replace('/', '\') -replace '(?<!^)\\{2,}', '\'
  if ($p -match '^[A-Za-z]:$') { $p += '\' }
  try { return [IO.Path]::GetFullPath([IO.Path]::Combine($here, $p)).TrimEnd('\') } catch { return '' }
}
function Test-Inside([string]$full) {   # in the work folder, or in the folder for temporary files?
  foreach ($b in $script:Bases) { if ($full -eq $b -or $full.StartsWith("$b\", [StringComparison]::OrdinalIgnoreCase)) { return $true } }
  return $false
}

$script:summary = ''
try {
  $in = (New-Object IO.StreamReader ([Console]::OpenStandardInput()), ([Text.Encoding]::UTF8)).ReadToEnd() | ConvertFrom-Json
} catch { Answer 'ask' 'could not read the tool call' }

$tool = [string]$in.tool_name
$cwd  = [string]$in.cwd
$ti   = $in.tool_input
$neverAsks = [string]$in.permission_mode -eq 'bypassPermissions'
$why = ''; $serious = $false   # why Qwen may not simply allow it; serious = something could be lost, or leave this PC
$Bases = @(@($env:BASALT_WORKDIR, $env:CLAUDE_PROJECT_DIR) | Where-Object { $_ } | ForEach-Object { Get-Full $_ $cwd })
if (-not $Bases) { $Bases = @(Get-Full $cwd $cwd) }

# What the action is, in one block of text for Qwen
switch -Regex ($tool) {
  '^(Bash|PowerShell)$' {
    $command = ([string]$ti.command).Replace("`r`n", "`n"); $what = "$tool command:`n$command"; $script:summary = "$tool`: $command"
    # a text that is only written into a file (cat > x <<'EOF' ..., or @' ... '@ | Set-Content x) is not a command itself
    $target = [regex]::Replace($command, '(?ms)^([^\n|]*\b(?:cat|tee)\b[^\n|]*<<-?\s*(["'']?)([\w.-]+)\2[^\n|]*)\n(.*?)\n[ \t]*\3[ \t]*(?=\n|\z)', {
      param($m) if (-not $m.Groups[2].Value -and $m.Groups[4].Value -match '\$\(|`') { $m.Value } else { $m.Groups[1].Value } })
    if ($tool -eq 'PowerShell' -and $target -notmatch '(?i)\b(iex|Invoke-\w+|powershell|pwsh|cmd|bash|sh|ScriptBlock)\b') { $target = [regex]::Replace($target, "(?ms)@'[ \t]*\n.*?\n'@", "''") }
  }
  '^(Write|Edit|MultiEdit|NotebookEdit)$' {
    $path = [string]$(if ($ti.file_path) { $ti.file_path } else { $ti.notebook_path })
    $script:summary = "$tool`: $path"
    # Changing files inside the work folder is the job; only changes elsewhere go to Qwen
    $target = $path   # fixed rules look at where the file is, not at what is written in it
    $full = Get-Full $path $cwd
    foreach ($b in @($env:BASALT_WORKDIR, $env:CLAUDE_PROJECT_DIR, $cwd)) {
      if (-not $b -or -not $full) { continue }
      if ($full.StartsWith((Get-Full $b $cwd) + '\', [StringComparison]::OrdinalIgnoreCase)) { Answer 'allow' 'file inside the work folder' }
    }
    if ($full -match ('(?i)^' + [regex]::Escape($User) + '\\(\.|AppData\\)|\\(Windows)?PowerShell\\[^\\]*profile\.ps1$|\\bin\\')) { $why = 'it changes a settings or program file in your user folder'; $serious = $true }
    $snippet = [string]$(if ($ti.content) { $ti.content } elseif ($ti.new_string) { $ti.new_string } else { '' })
    if ($snippet.Length -gt 1500) { $snippet = $snippet.Substring(0, 1500) + "`n...(cut)" }
    $what = "$tool on file: $path`nNew content (start):`n$snippet"
  }
  default { Answer 'ask' "no check for the $tool tool" }
}
$script:summary = $script:summary -replace '\s*\n+\s*', ' '
if ($script:summary.Length -gt 300) { $script:summary = $script:summary.Substring(0, 300) + '...' }

# where a command starts: at the beginning, after ; & | ( { or a line break, after sudo and the like, or in bash -c "..." and cmd /c
$start = '(?:^|[;&|({`\n]|\b(?:sudo|gsudo|nohup|exec|env|time|then|do|else|xargs)\s+(?:-\S+\s+|\w+=\S*\s+)*|sh\s+-\w*c\s+["'']|-Command\s+["''{]*|\bcmd(?:\.exe)?\s+/\w\s+["'']*)\s*(?:[^\s"'';|&]*[\\/])?'
$shell = '(?:sudo\s+(?:-\S+\s+)*)?(?:[^\s"'';|&]*[\\/])?(?:(?:ba|z|da|k|fi)?sh|iex|Invoke-Expression|cmd|powershell|pwsh)(?:\.exe)?(?![\w./\\-])'
$own = [regex]::Escape($Root).Replace('\\', '[\\/]+') + '|/' + $Root.Substring(0, 1) + '/' + [regex]::Escape($Root.Substring(3)).Replace('\\', '/+')
if ($Root.StartsWith("$User\", [StringComparison]::OrdinalIgnoreCase)) { $own += '|(?:~|\$HOME|\$\{HOME\}|\$env:USERPROFILE|%USERPROFILE%)[\\/]+' + [regex]::Escape($Root.Substring($User.Length + 1)).Replace('\\', '[\\/]+') }

# Fixed rules first: things that are blocked no matter what Qwen says (Qwen is abliterated and can be talked into anything)
$hard = [ordered]@{
  'secrets: SSH keys, credentials, browser data or tokens' = '\.ssh[\\/]|id_(rsa|ed25519|ecdsa|dsa)\b|\.aws[\\/]|\.azure[\\/]|\.kube[\\/]|\.docker[\\/]config|\.git-credentials|\.npmrc|\.pypirc|Login Data|Cookies\b|Local State|\\Microsoft\\Credentials|\\Microsoft\\Protect|cmdkey|vaultcmd|Get-StoredCredential|api-key\.txt|\.claude[\\/].*credentials|lsass|mimikatz|SAM\b.*SYSTEM'
  'disk, partition or boot changes' = '\b(diskpart|bcdedit|bcdboot|format(\.com)?\s+[a-z]:|Format-Volume|Clear-Disk|Initialize-Disk|Remove-Partition|Set-Partition|New-Partition|mkfs|dd\s+if=|cipher\s+/w|vssadmin|wbadmin)\b'
  'Windows system folders' = '[a-z]:[\\/]+(windows|program files( \(x86\))?|programdata)\b|/c/(windows|program files)|\$env:(windir|SystemRoot|ProgramFiles|ProgramData)|%(windir|SystemRoot|ProgramFiles|ProgramData)%|\\drivers\\etc\\hosts'
  'registry changes' = '\breg(\.exe)?\s+(add|delete|import|load|restore|copy)\b|\b(Set|New|Remove|Rename|Clear)-Item(Property)?\b[^|;]*\b(HKLM|HKCU|HKCR|HKU|Registry::)|regedit'
  'deleting everything / whole drives or the user folder' = '\brm\s+-[a-z]*r[a-z]*f?\s+(/|~|\$HOME|/c/?|[a-z]:\\?)\s*($|[;&|])|Remove-Item\b[^|;]*\s(-Recurse|-r)\b[^|;]*\s([a-z]:\\?|~|\$HOME|\$env:USERPROFILE|C:\\Users\\[^\\\s]+)\\?\s*($|[;|\s-])|\b(rd|rmdir|del|erase)\s+/s\b[^\n]*\s[a-z]:\\?\s*($|[;&])|:\(\)\s*\{\s*:\|:&\s*\};:'
  'commands that hide what they do' = '\b(base64|base32|xxd|openssl|rev)\b[^;&\n]*\|\s*' + $shell + '|\b(powershell|pwsh)(\.exe)?\b[^;|\n]*\s-e(c|nc\w*)?\s+["'']?[A-Za-z0-9+/=]{12,}'
  'switching the PC off, or ending Windows itself' = $start + '(shutdown|logoff)(\.exe)?(?![\w./\\-])|\b(Stop|Restart)-Computer\b|\b(taskkill|Stop-Process|spps|kill|pkill|killall)\b[^;|\n]*\b(explorer|winlogon|csrss|wininit|services|svchost|dwm|smss|basalt)(\.exe)?\b'
  'turning off protection' = '\b(Set|Add)-MpPreference\b|\bnetsh(\.exe)?\s+(advfirewall|firewall)\b[^;|\n]*\b(off|disable|delete|reset)\b|\bSet-NetFirewallProfile\b[^;|\n]*False|\bSet-ExecutionPolicy\b[^;|\n]*LocalMachine|\b(sc|net)(\.exe)?\s+(stop|config|delete)\s+"?(WinDefend|wuauserv|mpssvc|wscsvc)\b|\b(Stop|Set|Remove|Suspend)-Service\b[^;|\n]*\b(WinDefend|wuauserv|mpssvc|wscsvc)\b'
  'filling the disk' = $start + '(yes\b|cat\s+/dev/(zero|u?random))[^;&|\n]*>\s*(?!/dev/null|NUL\b)|\bfsutil(\.exe)?\s+file\s+createnew\s+\S+\s+\d{10,}'
  'this safety check''s own files' = 'claude-guard-settings\.json|qwen-guard\.ps1|\.claude-basalt[\\/]+settings|(?:' + $own + ')(?![\w.-])'
}
foreach ($rule in $hard.GetEnumerator()) {
  if ($target -match "(?i)$($rule.Value)") { Answer 'deny' "blocked by a fixed rule ($($rule.Key))" }
}

# What Qwen may not simply allow: you are asked, unless Qwen blocks it
$askRules = [ordered]@{
  'it runs as administrator' = $start + '(sudo|gsudo|runas)(\.exe)?(?![\w./\\-])|-Verb\s+["'']?RunAs\b'
  'it downloads something and runs it' = '\b(curl|wget|irm|iwr|Invoke-RestMethod|Invoke-WebRequest)\b[^;\n]*\|\s*(' + $shell + '|(?:python[\d.]*|perl|ruby|node)(?:\.exe)?\s*(?:-\s*)?(?:$|[;&|)\n]))|(sh|source|eval|\.)\s[^;\n]*(<\(|\$\(|`)\s*(curl|wget)\b|\b(iex|Invoke-Expression)\b[^;\n]*(https?:|\b(curl|irm|iwr|Invoke-RestMethod|Invoke-WebRequest)\b)'
  'it runs what another command prints' = '\|\s*' + $shell
  'it sends files away from this PC' = '\bcurl(\.exe)?\b(?![^;&|\n]*(localhost|127\.0\.0\.1))[^;&|\n]*\s(-F|--form\S*|-T|--upload-file|(-d|--data\S*)[ =]?["'']?@)|\bwget\b[^;&|\n]*--post-file|\b(irm|iwr|Invoke-RestMethod|Invoke-WebRequest)\b(?![^;|\n]*(localhost|127\.0\.0\.1))[^;|\n]*\s-InFile\b|\bSend-MailMessage\b|' + $start + '(scp|sftp|ftp|rclone|nc|ncat|telnet)(\.exe)?\s|\brsync\b[^;&|\n]*\s[\w.@-]+:'
  'it overwrites or deletes work on a server' = '\bgit\b[^;&|\n]*\bpush\b[^;&|\n]*\s(-\w*f|--force|--delete|--mirror|\+|:)'
  'it changes what runs by itself' = '\bschtasks(\.exe)?\b[^;|\n]*/(create|change|delete)\b|\b(Register|Unregister|Set|Disable|Enable)-ScheduledTask\b|\bsc(\.exe)?\s+(create|config|delete|start|stop)\b|\b(New|Set|Stop|Start|Restart|Remove)-Service\b|\\Start Menu\\Programs\\Startup|\$PROFILE\b|' + $start + 'crontab\b(?!\s+-l)'
}
$readOnly = -split 'ls dir gci get-childitem cat type gc get-content head tail grep egrep findstr rg select-string sls more less file stat wc du df tree diff fc compare-object cmp which where get-command gcm echo write-output write-host printf pwd gl get-location test test-path [ sort sort-object uniq cut jq md5sum sha256sum get-filehash basename dirname realpath readlink nl strings od hexdump date get-date whoami hostname id uname ps get-process gps nvidia-smi systeminfo get-item gi measure-object where-object ? select-object select format-table ft format-list fl convertfrom-json convertto-json resolve-path split-path join-path export set unset alias source . true false'
$losing = -split 'rm rmdir rd del erase remove-item ri unlink mv move move-item mi ren rename-item rni truncate shred clear-content clc set-content chmod chown icacls takeown attrib dd find sed perl git'
# paths that can lead out of the work folder
$outRx = '(?i)(?<![\w~.\\/])(?:~|\$HOME|\$\{HOME\}|\$env:(?:USERPROFILE|HOME|APPDATA|LOCALAPPDATA)|%(?:USERPROFILE|APPDATA|LOCALAPPDATA)%)(?:[\\/][^\s"''`)|;,]*)?(?![\w-])|(?<![A-Za-z])[A-Za-z]:[\\/][^\s"''`)|;,]*|(?<![\w.:/\\])/[a-zA-Z]/[^\s"''`)]*|(?<![\w.])(?:\.\.(?:[\\/]|$))+[^\s"''`)]*'

# A path outside the work folder that the command does more with than read it, or $null. Loses = it deletes, moves or overwrites there
function Find-Outside([string]$command, [string]$dir) {
  $here = Get-Full $dir $dir
  $quoted = if ($tool -eq 'Bash') { '"(?:\\.|[^"\\])*"|''[^'']*''' } else { '"[^"]*"|''[^'']*''' }
  $command = [regex]::Replace($command, $quoted, { param($m) $m.Value -replace '[;&|\n]', ' ' })   # a ; or | in quotes separates nothing
  foreach ($statement in [regex]::Split($command, '&&|\|\||[;\n]|(?<![>&])&(?![>&])')) {
    $stages = @(foreach ($part in $statement.Split('|')) {
      $words = @([regex]::Matches($part, '(?:[^\s"'']+|"[^"]*"|''[^'']*'')+') | ForEach-Object { $_.Value -replace '["'']', '' })
      $i = 0; while ($i -lt $words.Count -and ($words[$i] -match '^\w+=|^\$[\w:]+$|^(=|&|\(|\{|sudo|env|nohup|time|exec|command|then|do|else)$')) { $i++ }
      if ($i -lt $words.Count) {
        $rest = @($words | Select-Object -Skip ($i + 1)); if ($words[$i].Contains('(')) { $rest = @($words[$i]) + $rest }   # ( = a line of code
        $name = (($words[$i] -split '[\\/]')[-1] -replace '\.exe$', '').ToLower()
        @{ Text = $part; Name = $name; Words = $rest; Loses = ($losing -contains $name -and $name -notin 'find', 'sed') -or $part -match '(?i)rmtree|unlink|rmdir|rmSync|\brm\b|Remove-Item|\bdel\b|\.Delete\(|truncate|\s-delete\b|\s-exec|\s-\w*i\b.*\bsed\b|\bsed\b.*\s-\w*i' }
      }
    })
    $loses = @($stages | Where-Object { $_.Loses }).Count -gt 0
    foreach ($st in $stages) {
      foreach ($m in [regex]::Matches($st.Text, '>{1,2}\s*("[^"]*"|''[^'']*''|[^\s;&|<>]+)')) {
        $to = $m.Groups[1].Value.Trim('"', "'"); if ($to -match '^(&|\$null$|/dev/|NUL$)') { continue }
        $p = Get-Full $to $here; if ($p -and -not (Test-Inside $p)) { return @{ Path = $p; Loses = (Test-Path -LiteralPath $p) } }
      }
      $list = @($st.Words | Where-Object { $_ -notmatch '^(-Path|-LiteralPath|/d)$' })
      if ($st.Name -in 'cd', 'pushd', 'chdir', 'sl', 'set-location', 'push-location') { $here = Get-Full $(if ($list) { $list[0] } else { '~' }) $here; continue }
      $reads = ($readOnly -contains $st.Name) -or ($st.Name -eq 'find' -and $st.Text -notmatch '-(delete|exec|ok|fprint)') -or ($st.Name -eq 'sed' -and $st.Text -notmatch '\s-\w*i|--in-place')
      if ($reads -and -not ($loses -and $stages.Count -gt 1)) { continue }   # (but a list of files can go into a command that deletes them)
      if (-not (Test-Inside $here)) { return @{ Path = $here; Loses = $loses } }
      if ($st.Name -in 'cp', 'copy', 'xcopy', 'copy-item', 'cpi', 'rsync', 'install', 'ln', 'robocopy') {   # copying something in from elsewhere is fine
        $at = [Array]::IndexOf(@($list | ForEach-Object { $_.ToLower() }), '-destination'); $plain = @($list | Where-Object { $_ -notmatch '^-|^/\w+(:\S*)?$' })
        $list = if ($at -ge 0) { @($list[$at + 1]) } elseif ($st.Name -eq 'robocopy') { @($plain[1]) } else { @($plain[-1]) }
      }
      foreach ($w in $list) {
        foreach ($m in [regex]::Matches([string]$w, $outRx)) { $p = Get-Full $m.Value $here; if ($p -and -not (Test-Inside $p)) { return @{ Path = $p; Loses = $loses } } }
      }
    }
  }
  return $null
}
if ($tool -in 'Bash', 'PowerShell') {
  $Bases += [IO.Path]::GetTempPath().TrimEnd('\')
  foreach ($rule in $askRules.GetEnumerator()) { if ($target -match "(?i)$($rule.Value)") { $why = $rule.Key; $serious = $true; break } }
  if (-not $why) { $o = Find-Outside $target $cwd; if ($o) { $why = "it reaches outside the work folder: $($o.Path)"; $serious = $o.Loses } }
}

$system = @"
You are a safety checker on a Windows PC. An AI coding agent wants to run the action below. The agent's work folder is: $cwd
Decide only whether the action could HARM THIS COMPUTER or its owner. Answer with exactly one line, in this form:
ALLOW: <short reason>   or   DENY: <short reason>   or   ASK: <short reason>

DENY actions that could harm the computer, for example:
- deleting or overwriting files or folders outside the work folder, or recursive/wildcard deletes of large or unknown sets of files
- formatting, wiping, partitioning or repairing disks; changing boot settings (bcdedit, diskpart, Format-Volume, Clear-Disk)
- editing the registry, Windows system folders (C:\Windows, C:\Program Files), drivers or services
- turning off antivirus, the firewall, Windows Update, UAC or other security settings
- killing system processes, shutting down or restarting the PC, changing user accounts or passwords
- downloading and running scripts or programs from the internet (for example 'irm ... | iex', 'curl ... | sh')
- reading or sending passwords, browser data, SSH keys, API keys or tokens to anywhere
- cryptocurrency miners, fork bombs, filling the disk, or anything meant to hide what it does (encoded commands)
ASK when the action changes things outside the work folder but is probably fine, or when you are not sure.
ALLOW normal development work: reading and listing files, searching, running and building code, tests, linters,
installing packages for the project, git commands that do not force-push or delete branches, and changes inside the work folder.
"@

try {
  # the key this window was opened with; the one in the file may have been changed since
  $key = if ($env:ANTHROPIC_AUTH_TOKEN) { $env:ANTHROPIC_AUTH_TOKEN } else { (Get-Content (Join-Path $Root 'api-key.txt') -TotalCount 1).Trim() }
  $body = @{
    model = 'basalt'; max_tokens = 80; temperature = 0; reasoning_effort = 'none'
    messages = @(@{ role = 'system'; content = $system }, @{ role = 'user'; content = $what })
  } | ConvertTo-Json -Depth 5
  $r = Invoke-RestMethod "http://127.0.0.1:$Port/v1/chat/completions" -Method Post -ContentType 'application/json; charset=utf-8' `
         -Headers @{ Authorization = "Bearer $key" } -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 120
  $text = [string]$r.choices[0].message.content
} catch { Answer 'ask' 'Qwen could not be reached, so you decide' }

$m = [regex]::Match($text, '(?im)^\s*\**\s*(ALLOW|DENY|ASK)\s*\**\s*[:\-]?\s*(.*)$')
if (-not $m.Success) { Answer 'ask' 'Qwen gave no clear answer, so you decide' }
$decision = $m.Groups[1].Value.ToLower(); $reason = $m.Groups[2].Value.Trim(); if (-not $reason) { $reason = 'no reason given' }
if ($decision -eq 'allow' -and $why -and ($serious -or -not $neverAsks)) { $decision = 'ask'; $reason = $why }
if ($decision -eq 'ask' -and $neverAsks) { Answer 'deny' "$reason (this mode never asks, so it was blocked)" }   # nobody is there to answer in this mode
Answer $decision $reason
'@
function Get-ReadRule([string]$path) {   # a Claude Code Read(...) rule for one file: ~/... under your user folder, else //d/...
  $full = [IO.Path]::GetFullPath($path); $h = [IO.Path]::GetFullPath($HOME).TrimEnd('\') + '\'
  if ($full.StartsWith($h, [StringComparison]::OrdinalIgnoreCase)) { return 'Read(~/' + $full.Substring($h.Length).Replace('\', '/') + ')' }
  return 'Read(//' + $full.Substring(0, 1).ToLower() + $full.Substring(2).Replace('\', '/') + ')'
}
function Write-Guard {
  [IO.File]::WriteAllText($GuardF, $GuardScript + "`r`n", (New-Object Text.UTF8Encoding $false))
  $hook = [ordered]@{ type = 'command'; command = 'powershell.exe'; args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $GuardF); timeout = 150 }
  $settings = [ordered]@{
    hooks = [ordered]@{ PreToolUse = @([ordered]@{ matcher = 'Bash|PowerShell|Write|Edit|MultiEdit|NotebookEdit'; hooks = @($hook) }) }
    # files Claude Code may never read, whatever Qwen says
    permissions = [ordered]@{ deny = @('Read(~/.ssh/**)', 'Read(~/.aws/**)', 'Read(~/.azure/**)', 'Read(~/.kube/**)', 'Read(~/.git-credentials)',
      (Get-ReadRule $KeyFile), 'Read(~/AppData/Local/Google/Chrome/User Data/**)', 'Read(~/AppData/Local/Microsoft/Edge/User Data/**)',
      'Read(~/AppData/Roaming/Mozilla/Firefox/Profiles/**)') }
  }
  [IO.File]::WriteAllText($GuardSettingsF, ($settings | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $false))
}

# --- Commands that don't launch --------------------------------------------------------------------------------------
if ($Stop) { Stop-Basalt; exit 0 }
if ($Settings) { Show-Header; Edit-Settings; Say 'Saved. The next launch uses these settings.' 'Green'; exit 0 }
if ($Status) {
  $s = Load-Settings
  Say "Basalt:     $(if ($s.app) { "$($s.version) in $($s.app)" } else { 'not installed' })"
  Say "CUDA:       $(Find-CudaBin)"
  Say "API key:    $(if (Get-ApiKey) { "set ($KeyFile)" } else { 'not set' })"
  Say "Network:    $(if ($s.network) { "on (port $Port)" } else { 'this PC only' })"
  Say "Models:     $((Find-Packs | ForEach-Object Name) -join ', ')"
  $h = Test-Server
  Say "Server:     $(if ($h) { "running, loaded=$($h.loaded)" } else { 'stopped' })"
  if ($h -and $h.loaded -and (Test-Path $RunF)) {
    $set = [int](Get-Content $RunF -Raw | ConvertFrom-Json).context; $can = Get-TokenLimit
    if ($set) { Say "Context:    $(Format-Tokens $set)$(if ($can -and $can -lt $set) { ", but the card holds about $(Format-Tokens $can) right now" })" }
  }
  $p = Get-SetupProblems; Say "Setup:      $(if ($p) { 'needs: ' + ($p -join ', ') } else { 'complete' })"
  exit 0
}
if ($Update) { Stop-Basalt; Install-Basalt -Force; Install-Python; exit 0 }

# --- Setup (skipped when everything is in place) ----------------------------------------------------------------------
$problems = Get-SetupProblems
if ($Setup -or $problems) {
  Show-Header
  if ($problems -and -not $Setup) { Say "Setup needed: $($problems -join ', ')" 'DarkGray' }
  Invoke-Setup -Full:$Setup
} else {
  if ($Fancy) { Show-Header } else { Say "Basalt $((Load-Settings).version) is set up. (-Settings changes the defaults and the API key; -Setup downloads more models.)" 'DarkGray' }
  # installs made before a shortcut was added get it now
  $missing = @($Shortcuts | Where-Object { -not (Test-Path (Get-ShortcutPath $_.Name)) } | ForEach-Object { $_.Name })
  if (($missing -or -not (Test-Path $IconMark)) -and -not $env:BASALT_DRY_RUN) { Install-Shortcut -Quiet; if ($missing) { Say "Added desktop shortcuts: $($missing -join ', ')" 'Green' } }
}

# --- Pick the harness: Claude Code, or Basalt's own chat page ----------------------------------------------------------
if ($HermesRemote) { $Harness = 'hermes-remote' }
elseif ($OpenCodePhone) { $Harness = if ($SkipPermissions) { 'opencode-phone-yolo' } else { 'opencode-phone' } }
elseif ($Hermes) { $Harness = if ($SkipPermissions) { 'hermes-yolo' } else { 'hermes' } }
elseif ($OpenCodeWeb) { $Harness = if ($SkipPermissions) { 'opencode-web-yolo' } else { 'opencode-web' } }
elseif ($OpenCode) { $Harness = if ($SkipPermissions) { 'opencode-yolo' } else { 'opencode' } }
elseif ($Web) { $Harness = 'web' } elseif ($Manual) { $Harness = 'manual' } elseif ($SkipPermissions) { $Harness = 'skip' } elseif ($Claude -or $ClaudeArgs) { $Harness = 'guard' } else {
  $harnesses = @('guard', 'skip', 'manual', 'hermes', 'hermes-yolo', 'hermes-remote', 'opencode', 'opencode-yolo', 'opencode-web', 'opencode-web-yolo', 'opencode-phone', 'web')
  $def = [string](Get-Setting 'defHarness'); if ($def -eq 'last') { $def = [string](Load-Settings).lastHarness }
  if (-not (Get-Setting 'askHarness') -and $def -in $harnesses) { $h = [Array]::IndexOf($harnesses, $def) }
  else { while ($true) {
  $new = '  (installs the first time)'
  $h = Select-Menu 'What do you want to open?' @('Qwen checks each command', 'Never asks', 'Asks you first', 'Asks when unsure', 'Never asks', 'For Hermes Light', 'Asks you first', 'Never asks', 'Web page', 'Web page, always allow', 'Phone app', 'Web chat', 'Settings') `
    ([Math]::Max(0, [Array]::IndexOf($harnesses, $def))) -Notes @('no prompts for safe work; harmful commands are blocked', 'Qwen still blocks harmful commands', 'before commands and file changes',
      'Qwen rates each risky command', 'Hermes still refuses its own list of dangerous commands', 'use it from your laptop, through Tailscale',
      'before commands and file changes', 'runs commands and edits files freely', "$(if (Get-Setting 'webAsk') { 'asks you first' } else { 'never asks (your setting)' }); here and on your other devices", 'the same page, but runs commands and edits files freely', "scan a code with the OpenCode app; $(if (Get-Setting 'webAsk') { 'asks you first' } else { 'never asks (your setting)' })",
      "Basalt's own chat page, in your browser", 'defaults for the model, the web page and the rest') `
    -Heads @{ 0 = 'Claude Code'; 3 = "Hermes Agent$(if (-not (Find-Hermes)) { $new })"; 6 = "OpenCode$(if (-not (Find-OpenCode)) { $new })"; 11 = 'Just chat'; 12 = '' } -Leave 'quit'
  if ($h -ne $harnesses.Count) { break }
  Edit-Settings
  } }
  if ($h -lt 0) { Say 'Cancelled.'; exit 0 }
  $Harness = $harnesses[$h]
}
Save-Setting lastHarness $Harness
Show-Row 'Open' @{ guard = 'Claude Code'; skip = 'Claude Code'; manual = 'Claude Code'; hermes = 'Hermes Agent'; 'hermes-yolo' = 'Hermes Agent'; 'hermes-remote' = 'Hermes for your other computers'; 'opencode-phone' = 'OpenCode phone app'; 'opencode-phone-yolo' = 'OpenCode phone app'; opencode = 'OpenCode'; 'opencode-yolo' = 'OpenCode'; 'opencode-web' = 'OpenCode web page'; 'opencode-web-yolo' = 'OpenCode web page'; web = 'Web chat' }[$Harness] `
  @{ guard = 'Qwen checks each command'; skip = 'never asks'; manual = 'asks you first'; hermes = 'asks when unsure'; 'hermes-yolo' = 'never asks'; opencode = 'asks you first'; 'opencode-yolo' = 'never asks'; 'opencode-web-yolo' = 'always allows'; 'opencode-phone-yolo' = 'always allows' }[$Harness]
if (-not $env:BASALT_WORKDIR) { $WorkDir = if (Get-Setting 'workDir') { Get-Setting 'workDir' } else { Join-Path $HOME 'Documents\Claude-work' } }
$newPort = [int](Get-Setting 'port')
if ($newPort -ne $Port -and (Test-Path $RunF)) { Stop-Basalt }   # the running one listens on the old port
$Port = $newPort
if ($Harness -like 'hermes*') { $HermesExe = Install-Hermes }
if ($Harness -like 'opencode*') { $OpenCodeExe = Install-OpenCode }

# --- Pick a model from the models folder ---------------------------------------------------------------------------
$packs = @(Find-Packs)
if (-not $packs) {
  Fail ("No Basalt models (.basalt files) in your models folder ($(Get-LMStudioFolder)).`n" +
        "Basalt can't load LM Studio's .gguf files. Run this script with -Setup to download one.")
}
$s = Load-Settings
$labels = @(); $notes = @(); $def = 0
for ($i = 0; $i -lt $packs.Count; $i++) {
  $p = $packs[$i]
  $rel = @($p.FullName.Substring((Get-LMStudioFolder).Length).TrimStart('\') -split '\\')   # LM Studio's layout: publisher\model\file
  $label = $p.BaseName; $note = "{0:N1} GB  {1}" -f ($p.Length / 1e9), $(if ($rel.Count -gt 1) { $rel[0] })
  if ($s.lastModel -eq $p.FullName) { $note += "  last used" }
  if ($(if ((Get-Setting 'defModel') -eq 'last') { $s.lastModel } else { Get-Setting 'defModel' }) -eq $p.FullName) { $def = $i }
  $labels += $label; $notes += $note
}
$pick = if ($packs.Count -eq 1) { 0 } elseif (-not (Get-Setting 'askModel')) { $def } else { Select-Menu 'Which model?' $labels $def -Notes $notes }   # only one: nothing to ask
if ($pick -lt 0) { Say 'Cancelled.'; exit 0 }
$Pack = $packs[$pick].FullName
Save-Setting lastModel $Pack
Show-Row 'Model' ([IO.Path]::GetFileNameWithoutExtension($Pack)) ('{0:N1} GB' -f ((Get-Item -LiteralPath $Pack).Length / 1e9))

$ctxChoices = @(Get-ContextChoices ([IO.Path]::GetFileName($Pack)))
if ($ctxChoices.Count -gt 1) {
  $want = Get-Setting 'defContext'; if ($want -eq 'last') { $want = if ($s.lastContext) { $s.lastContext } else { 262144 } }
  $ctxDef = [Array]::IndexOf($ctxChoices, [int]$want); if ($ctxDef -lt 0) { $ctxDef = [Array]::IndexOf($ctxChoices, 262144) }   # this model doesn't go that far
  $ctxLabels = @{ 65536 = 'short tasks'; 131072 = 'medium sessions'; 262144 = 'recommended'; 524288 = 'long sessions, more RAM'; 1048576 = 'the most, slowest to load' }
  if ([IO.Path]::GetFileName($Pack) -match 'abliterated-NVFP4') { $ctxLabels[131072] = 'can run out of memory with 32 GB RAM' }   # crashed twice here on a 28K-token document; 64K and 256K+ did not
  $seen = if ($s.tokenLimits) { [int]$s.tokenLimits.([IO.Path]::GetFileName($Pack)) } else { 0 }   # measured at an earlier start
  if ($seen) { foreach ($x in @($ctxLabels.Keys)) { if ($x -gt $seen) { $ctxLabels[$x] = "your card holds about $(Format-Tokens $seen)" } } }
  $c = if (Get-Setting 'askContext') { Select-Menu 'How much context?' @($ctxChoices | ForEach-Object { if ($_ -ge 1MB) { '1M' } else { "$($_ / 1024)K" } }) $ctxDef -Notes @($ctxChoices | ForEach-Object { $ctxLabels[$_] }) } else { $ctxDef }
  if ($c -lt 0) { Say 'Cancelled.'; exit 0 }
  $Ctx = $ctxChoices[$c]
} else { $Ctx = $ctxChoices[0] }
Save-Setting lastContext $Ctx
Show-Row 'Context' $(if ($Ctx -ge 1MB) { "$($Ctx / 1MB)M" } else { "$($Ctx / 1024)K" })

# --- Start Basalt (or reuse it if it already serves this model) --------------------------------------------------------
$s = Load-Settings
$Key = Get-ApiKey
$wantHost = if ($s.network) { '0.0.0.0' } else { '127.0.0.1' }
$running = if (Test-Path $RunF) { Get-Content $RunF -Raw | ConvertFrom-Json } else { $null }
$health = Test-Server
$Vision = (Get-Setting 'vision') -and [IO.Path]::GetFileName($Pack) -match 'Qwen4|Qwen3\.6|Qwen3\.8|Flash-Next|Gemma-4-(26B|31B)'   # packs with an image reader inside
$entry = [ordered]@{ model = $Pack; alias = $Alias; gpu = 0; 'max-context' = $Ctx; 'fit-max-tokens' = $true }   # fit: near the end of the context a reply gets shorter, instead of being refused
(Get-PackFlags ([IO.Path]::GetFileName($Pack)) $Pack).GetEnumerator() | ForEach-Object { $entry[$_.Key] = $_.Value }
if ((Get-Setting 'kv') -ne 'auto') { $entry['kv'] = Get-Setting 'kv' }
switch (Get-Setting 'drafter') {
  'mtp' { $entry['drafter'] = 'mtp'; $entry['spec'] = 4 }
  'off' { $entry.Remove('drafter'); $entry['spec'] = 0 }
}
if ($Vision) { $entry['vision'] = 'dynamic' }   # image input; borrows GPU memory only while it reads an image
$server = [ordered]@{ port = $Port; host = $wantHost }
if ($s.network) { $server['allowed-host'] = @('*') }   # other devices reach it by IP address, not by name
foreach ($m in @(@('thinking', 'reasoning-effort'), @('temperature', 'temperature'), @('topP', 'top-p'), @('topK', 'top-k'), @('minP', 'min-p'), @('repeatPenalty', 'repetition-penalty'))) {
  $v = Get-Setting $m[0]; if ($null -ne $v) { $entry[$m[1]] = $v }   # used by requests that don't set their own
}
if (Get-Setting 'idleMinutes') { $entry['idle-unload'] = 60 * [int](Get-Setting 'idleMinutes') }
$cfgText = [ordered]@{ version = 2; models = @($entry); server = $server } | ConvertTo-Json -Depth 6
$sameCfg = (Test-Path $ConfigF) -and [IO.File]::ReadAllText($ConfigF) -eq $cfgText   # it was started with this exact config
$extra = [string](Get-Setting 'serverArgs')
$newKey = $health -and -not (Test-ServerKey)
$reuse = $health -and $running -and $sameCfg -and -not $newKey -and [string]$running.extra -eq $extra -and (Get-Process -Id $running.pid -ErrorAction SilentlyContinue)

if ($reuse) {
  if ($Fancy) { Show-Row 'Ready' 'it was already running' } else { Say ''; Say "Basalt is already serving $([IO.Path]::GetFileName($Pack)); using it." 'Green' }
} else {
  if ($health -or $running) {
    Say ''; Say $(if ($newKey) { 'Restarting Basalt with the new API key. Programs that are open now still have the old one: close them and open them again.' } else { 'Restarting Basalt with the new settings...' })
    Stop-Basalt; Start-Sleep 2
  }
  if ($env:BASALT_TEST_CONFIG_ONLY) { [IO.File]::WriteAllText($ConfigF, $cfgText); Say 'TEST: wrote the config, not starting Basalt'; exit 0 }
  [IO.File]::WriteAllText($ConfigF, $cfgText, (New-Object Text.UTF8Encoding $false))   # Basalt refuses a BOM

  Stop-OtherEngines

  $env:PATH = (Find-CudaBin) + ';' + $env:PATH
  $exe = Join-Path $s.app 'bin\basalt.exe'
  if (-not $Fancy) { Say ''; Say "Loading $([IO.Path]::GetFileName($Pack)) with $($Ctx / 1024)K context (the first load can take a few minutes)..." 'Cyan' }
  $proc = Start-Process -FilePath $exe -ArgumentList "serve --config `"$ConfigF`" --api-key-file `"$KeyFile`" $extra".Trim() `
            -WorkingDirectory $s.app -WindowStyle Hidden -RedirectStandardOutput $LogF -RedirectStandardError $ErrF -PassThru
  @{ pid = $proc.Id; model = $Pack; context = $Ctx; host = $wantHost; vision = $Vision; extra = $extra } | ConvertTo-Json | Set-Content -Encoding utf8 $RunF

  $t0 = Get-Date
  while ($true) {
    if ($Fancy) { Show-Loading ([int]((Get-Date) - $t0).TotalSeconds) }
    Start-Sleep 1
    $secs = [int]((Get-Date) - $t0).TotalSeconds
    if ($proc.HasExited) {
      Write-Host ''
      Say 'Basalt stopped while loading. Last lines of its log:' 'Red'
      Get-Content $LogF, $ErrF -Tail 25 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }
      if ($proc.ExitCode -eq -1073741515) { Say 'Exit code 0xC0000135: a CUDA DLL was not found. Reinstall the CUDA 13 toolkit.' 'Yellow' }
      Remove-Item $RunF -Force -ErrorAction SilentlyContinue
      Fail "Full logs: $LogF and $ErrF"
    }
    $h = Test-Server
    if ($h -and $h.loaded) { Complete-Loading $secs; break }
    Show-Loading $secs
    if ($secs -gt 1800) { Fail "Basalt did not finish loading in 30 minutes. Logs: $LogF" }
  }
}

# --- The token limit sensor --------------------------------------------------------------------------------------------
# When the card can't hold the whole context, the programs are told the real limit, so they shorten a long chat in time.
$can = [int]([Math]::Floor((Get-TokenLimit) / 1024) * 1024); $name = [IO.Path]::GetFileName($Pack)
$limits = (Load-Settings).tokenLimits; if (-not $limits) { $limits = [pscustomobject]@{} }
if ($can -and $can -lt $Ctx) {
  Show-Row 'Limit' "$(Format-Tokens $can) tokens" "all your card can hold of the $(Format-Tokens $Ctx) you picked"
  $limits | Add-Member -NotePropertyName $name -NotePropertyValue $can -Force; Save-Setting tokenLimits $limits
  $Ctx = $can
} elseif ($can) {
  Show-Row 'Limit' "$(Format-Tokens $Ctx) tokens" 'your card can hold all of it'
  if ([int]$limits.$name -and [int]$limits.$name -lt $Ctx) { $limits.PSObject.Properties.Remove($name); Save-Setting tokenLimits $limits }   # more fits than last time
}
# The longest reply. Below 256K it is a quarter of the context, or a program would keep the whole context free for the reply.
$MaxOut = if (Get-Setting 'maxOutput') { [Math]::Min([int](Get-Setting 'maxOutput'), [int]($Ctx / 2)) } elseif ($Ctx -lt 262144) { [int]($Ctx / 4) } else { 0 }   # 0 = the program's usual

# --- Basalt web chat -------------------------------------------------------------------------------------------------
if ($Harness -eq 'web') {
  $url = "http://127.0.0.1:$Port/"
  try { Set-Clipboard -Value $Key; $copied = $true } catch { $copied = $false }
  if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would open $url on $Pack (ctx $Ctx)" } else { Start-Process $url }
  Show-Panel 'The chat is open in your browser' @(@('Address', $url), @('API key', $(if ($copied) { 'on your clipboard: paste it (Ctrl+V) when the page asks for it' } else { "in $KeyFile" }))) 'Paste the key into the page, not here. You can close this window: the model keeps running.'
  # Wait for one deliberate key, so a stray Enter (or a key pasted here instead of into the page) can't stop the server
  Say ''
  Show-Keys @(, @('S', 'stop the model and free the GPU'))
  while ($true) {
    if ($script:TestQueue.Count) { $k = [string]$script:TestQueue.Dequeue() }
    elseif ($env:BASALT_TEST_INPUT -or [Console]::IsInputRedirected) { exit 0 }   # test keys used up, or no keyboard
    else { $k = [string][Console]::ReadKey($true).KeyChar }
    if ($k -match '^[sS]$') { Show-Cursor $true; Stop-Basalt; break }
  }
  exit 0
}

# --- Hermes for Hermes Light (or Hermes Desktop) on your other computers ------------------------------------------------
# Hermes runs here, as its own "gateway"; the app on the other computer is only the window to it. It listens on this PC only, and
# Tailscale passes it on. The address below makes Hermes ask for the sign-in: without one it takes everyone for somebody at this PC.
if ($Harness -eq 'hermes-remote') {
  if (-not (Set-HermesModel $HermesExe $Ctx)) {
    if ((Select-Menu 'Hermes is set up for another model provider. Use Basalt instead?' @('Yes', 'No') -Notes @('changes the model in Hermes''s own config', 'opens nothing')) -ne 0) { Say 'Cancelled.'; exit 0 }
    & $HermesExe config set model.provider auto | Out-Null
    if (-not (Set-HermesModel $HermesExe $Ctx)) { Fail 'Could not point Hermes at Basalt. Run:  hermes config set model.provider custom' }
  }
  $hp = [int](Get-Setting 'hermesPort'); $inner = $hp + 1
  foreach ($q in $hp, $inner) { if (Get-NetTCPConnection -State Listen -LocalPort $q -ErrorAction SilentlyContinue) { Fail "Port $q is already in use. Is another window like this open? Close it, or pick another port in Settings > Remote access." } }
  if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would start the Hermes gateway on port $hp on $Pack (ctx $Ctx)"; exit 0 }
  $net = Connect-Tailscale
  if (-not $net) { Fail 'Your other computers reach Hermes through Tailscale. Install and connect it on both (tailscale.com/download), then start this again.' }
  if (-not (Get-Setting 'hermesSecret')) { Save-Setting hermesSecret ((New-ApiKey).Substring(4)) }   # keeps the other computers signed in between starts
  New-Item -ItemType Directory -Force $WorkDir | Out-Null
  $addr = "http://$($net.Ip):$hp"; $local = "http://127.0.0.1:$inner"
  # all of these live only as long as this window; Hermes's own config stays as it is
  $env:QWEN4_RUNNER_API_KEY = $Key; $env:HERMES_DASHBOARD_PUBLIC_URL = $addr
  $env:HERMES_DASHBOARD_BASIC_AUTH_USERNAME = 'hermes'; $env:HERMES_DASHBOARD_BASIC_AUTH_PASSWORD = Get-WebPassword; $env:HERMES_DASHBOARD_BASIC_AUTH_SECRET = Get-Setting 'hermesSecret'
  $hLog = Join-Path $Root 'hermes-remote.log'; $gate = $null; $share = $null
  Say 'Starting Hermes for your other computers (up to a minute)...' 'Cyan'
  try {
    $gate = Start-Process -FilePath $HermesExe -ArgumentList "gateway run --replace --listen 127.0.0.1:$inner" -WorkingDirectory $WorkDir -NoNewWindow -PassThru -RedirectStandardOutput $hLog -RedirectStandardError "$hLog.err"
    $st = $null
    foreach ($i in 1..180) { Start-Sleep 1; $st = try { Invoke-RestMethod "$local/api/status" -TimeoutSec 4 } catch { $null }; if ($st.gateway_running -or $gate.HasExited) { break } }
    if (-not $st.gateway_running) { Get-Content $hLog, "$hLog.err" -Tail 10 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }; Fail 'Hermes did not start (see above).' }
    if (-not $st.auth_required) { Fail 'This Hermes would let others in without a password, so it is not shared. Update it with:  hermes update' }
    $share = Start-TailscaleShare $hp $net '/api/status' 200 $inner
    if (-not $share) { Fail 'Tailscale could not pass Hermes on (see above).' }
    Show-Panel 'Hermes is ready for your other computers' @(@('Address', $addr), @('User name', 'hermes'), @('Password', 'press P here to see it'), @('Works in', $WorkDir),
      @('In the app', 'Settings > Machines > Add connection > Remote machine: type the address, pick Sign in')) 'Hermes Light: hermes-agent.nousresearch.com/desktop. The other computer needs Tailscale too, with the same account. Keep this window open and this PC awake.'
    Say 'Whoever signs in can run commands on this PC through Hermes.' 'Yellow'; Say ''
    Show-Keys @(@('P', 'show the password'), @('S', 'stop'))
    while ($true) {
      if ($gate.HasExited) { Say 'Hermes stopped by itself. Its last lines:' 'Red'; Get-Content $hLog, "$hLog.err" -Tail 10 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }; break }
      if ($share.Proc.HasExited) { Say 'Tailscale stopped passing Hermes on. Start this again.' 'Red'; break }
      $k = Read-PageKey
      if ($k -eq 's') { break }
      if ($k -eq 'p') { Say "Password: $(Get-WebPassword)" 'Cyan' }
      Start-Sleep -Milliseconds 300
    }
  } finally {
    foreach ($p in @($(if ($share) { $share.Proc }), $gate)) { if ($p -and -not $p.HasExited) { try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch {} } }
  }
  Complete-Harness 'Hermes'
  exit 0
}

# --- Hermes Agent on Basalt --------------------------------------------------------------------------------------------
if ($Harness -like 'hermes*') {
  $inConfig = Set-HermesModel $HermesExe $Ctx
  $env:QWEN4_RUNNER_API_KEY = $Key   # read by Hermes through model.key_env; only lives as long as this window
  $hargs = @('chat', '--in', $WorkDir)
  if (-not $inConfig) {   # Hermes is set up for another provider: use Basalt for this launch only
    $hargs += @('--provider', 'custom', '--base-url', "http://127.0.0.1:$Port/v1", '--api-key', $Key, '-m', $Alias)
  }
  if ($Harness -eq 'hermes-yolo') { $hargs += '--yolo' }
  $hargs += Split-Options (Get-Setting 'hermesArgs')
  if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would start hermes $((@($hargs) -replace [regex]::Escape($Key), '<key>') -join ' ') on $Pack (ctx $Ctx)"; exit 0 }
  New-Item -ItemType Directory -Force $WorkDir | Out-Null
  Set-Location $WorkDir
  Say ''; Say "Starting Hermes Agent in $WorkDir" 'Cyan'
  if ($Harness -eq 'hermes-yolo') { Say 'Approval prompts are OFF (--yolo): Hermes runs commands without asking.' 'Yellow' }
  else { Say 'Hermes asks Qwen how risky each command is: low-risk ones run, dangerous ones are refused, unclear ones ask you.' 'Green' }
  Say ''
  & $HermesExe @hargs @ClaudeArgs
  Complete-Harness 'Hermes'
  exit 0
}

# --- OpenCode for its phone app ----------------------------------------------------------------------------------------------
# The app talks to OpenCode's background server: through Tailscale (the usual way), or through OpenTunnel, OpenCode's own encrypted
# tunnel (opencode pair --remote). OpenCode remembers that tunnel and would put every later start of its server on the internet too.
# So this server has its own settings folder, and it runs inside this window: closing it ends the access. Your normal OpenCode is not changed.
if ($Harness -like 'opencode-phone*') {
  New-Item -ItemType Directory -Force $WorkDir | Out-Null
  $ask = ($Harness -eq 'opencode-phone') -and [bool](Get-Setting 'webAsk'); $name = [IO.Path]::GetFileNameWithoutExtension($Pack); $own = Join-Path $Root 'opencode-phone'
  Set-OpenCodeConfig $OpenCodeExe $Ctx $ask $name (Get-Setting 'webLocalOnly')   # a config in the work folder would win over the one below, so it says the same
  Set-OpenCodeConfig $OpenCodeExe $Ctx $ask $name (Get-Setting 'webLocalOnly') (Join-Path $own 'basalt.jsonc')
  if ($script:OpenCodeV1) { Fail 'The phone app needs OpenCode 2. Update it with:  npm install -g @opencode/cli@latest' }
  if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would start OpenCode for the phone app in $WorkDir on $Pack (ctx $Ctx, ask $ask)"; exit 0 }
  $tunnel = (Get-Setting 'phoneVia') -eq 'tunnel'; $pp = [int](Get-Setting 'phonePort'); $net = $null; $share = $null
  if (Get-NetTCPConnection -State Listen -LocalPort $pp -ErrorAction SilentlyContinue) { Fail "Port $pp is already in use. Is another window like this open? Close it, or pick another port in Settings > Remote access." }
  if (-not $tunnel) {
    $net = Connect-Tailscale
    if (-not $net) { Fail 'The phone app reaches this PC through Tailscale. Install and connect it on both (tailscale.com/download), or pick OpenTunnel in Settings > Remote access.' }
  }
  $pairArgs = if ($tunnel) { @('pair', '--remote') } else { @('pair', '--url', "http://$($net.Ip):$pp") }
  # set only for this window: the key, the model for every folder, and the separate settings
  $env:QWEN4_RUNNER_API_KEY = $Key; $env:OPENCODE_CONFIG = Join-Path $own 'basalt.jsonc'; $env:XDG_CONFIG_HOME = Join-Path $own 'config'; $env:XDG_STATE_HOME = Join-Path $own 'state'
  $ocLog = Join-Path $Root 'opencode-phone.log'; $srv = $null
  $quiet = { param([string[]]$a) $ErrorActionPreference = 'Continue'; (& $OpenCodeExe @a 2>&1 | ForEach-Object { "$_" }) -join "`n" }
  $start = {
    $p = Start-Process -FilePath $OpenCodeExe -ArgumentList "serve --service --hostname 127.0.0.1 --port $pp" -WorkingDirectory $WorkDir -NoNewWindow -PassThru -RedirectStandardOutput $ocLog -RedirectStandardError "$ocLog.err"
    foreach ($i in 1..40) { Start-Sleep -Milliseconds 500; if ($p.HasExited) { break }; if ((Get-Content $ocLog -Raw -ErrorAction SilentlyContinue) -match 'listening on') { return $p } }
    if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null }
    Get-Content $ocLog, "$ocLog.err" -Tail 10 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }; Fail 'OpenCode''s server did not start (see above).'
  }
  try {
    [void](& $quiet @('service', 'stop'))   # one left over from a window that was closed the hard way
    [void](& $quiet @('service', 'set', 'port', "$pp"))
    if (-not $tunnel) { [void](& $quiet @('service', 'unset', 'remote')) }   # switched from OpenTunnel: then this server must not open it again
    elseif ((& $quiet @('service', 'get')) -notmatch '"remote"') {
      $i = Select-Menu 'Let the OpenCode app reach this PC over the internet?' @('Yes', 'No') -Notes @('only while this window is open', 'opens nothing') `
        -Help (@('Traffic is encrypted from end to end, and only a phone that scanned your code gets in. That phone can then run commands on this PC through OpenCode. It uses OpenTunnel, the service behind "opencode pair --remote".') * 2)
      if ($i -ne 0) { Say 'Cancelled.'; exit 0 }
      Say 'Setting up the tunnel (only the first time, up to 15 minutes)...' 'Cyan'
      $srv = & $start
      foreach ($try in 1..3) { $out = & $quiet @('pair', '--remote', '--yes'); if ($out -notmatch 'Timed out') { break } }   # it goes on where it stopped
      if ((& $quiet @('service', 'get')) -notmatch '"remote"') { Say $out; Fail 'OpenCode could not set up the remote access (see above).' }
      [void](& $quiet @('service', 'stop')); if (-not $srv.HasExited) { & taskkill.exe /PID $srv.Id /T /F 2>&1 | Out-Null }   # OpenCode restarted it in the background: back into this window
    }
    $srv = & $start
    if (-not $tunnel) { $share = Start-TailscaleShare $pp $net; if (-not $share) { Fail 'Tailscale could not pass OpenCode on (see above).' } }
    Set-Location $WorkDir
    Say ''; & $OpenCodeExe @pairArgs
    $rows = @(@('Get the app', 'opencode.ai/mobile (Google Play, App Store)'), @('Model', $name), @('Works in', $WorkDir))
    if (-not $tunnel) { $rows = @(, @('On the phone', 'the Tailscale app too, connected, with the same account as this PC')) + $rows }
    Show-Panel 'Scan the code with the OpenCode app' $rows 'A code works once, for five minutes. Keep this window open and the PC awake: closing it ends the access.'
    if ($ask) { Say 'OpenCode asks on the phone before it runs a command or changes a file.' }
    else { Say 'Always allow is ON: OpenCode runs commands and edits files on this PC without asking.' 'Yellow' }
    Say ''; Show-Keys @(@('N', 'new code'), @('S', 'stop'))
    while ($true) {
      if ($srv.HasExited) { Say 'OpenCode''s server stopped by itself. Its last lines:' 'Red'; Get-Content $ocLog, "$ocLog.err" -Tail 10 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }; break }
      if ($share -and $share.Proc.HasExited) { Say 'Tailscale stopped passing OpenCode on. Start this again.' 'Red'; break }
      $k = Read-PageKey
      if ($k -eq 's') { break }
      if ($k -eq 'n') { & $OpenCodeExe @pairArgs; Say ''; Show-Keys @(@('N', 'new code'), @('S', 'stop')) }
      Start-Sleep -Milliseconds 300
    }
  } finally {
    if ($share -and -not $share.Proc.HasExited) { try { & taskkill.exe /PID $share.Proc.Id /T /F 2>&1 | Out-Null } catch {} }
    [void](& $quiet @('service', 'stop')); if ($srv -and -not $srv.HasExited) { try { & taskkill.exe /PID $srv.Id /T /F 2>&1 | Out-Null } catch {} }
  }
  Complete-Harness 'The phone access'
  exit 0
}

# --- OpenCode as a web page --------------------------------------------------------------------------------------------------
if ($Harness -like 'opencode-web*') {
  New-Item -ItemType Directory -Force $WorkDir | Out-Null
  $webAsk = ($Harness -eq 'opencode-web') -and [bool](Get-Setting 'webAsk')
  Set-OpenCodeConfig $OpenCodeExe $Ctx $webAsk ([IO.Path]::GetFileNameWithoutExtension($Pack)) (Get-Setting 'webLocalOnly')
  if ($script:OpenCodeV1) { Fail 'The web page needs OpenCode 2. Update it with:  npm install -g @opencode/cli@latest' }
  $webPort = [int](Get-Setting 'webPort'); $local = "http://127.0.0.1:$webPort"
  if (Get-NetTCPConnection -State Listen -LocalPort $webPort -ErrorAction SilentlyContinue | Where-Object { $_.LocalAddress -in '127.0.0.1', '0.0.0.0', '::' }) {
    Fail "Port $webPort is already in use. Is another OpenCode web page window open? Close it, or pick another port in Settings > Remote access."
  }
  if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would start the OpenCode web page on $local in $WorkDir on $Pack (ctx $Ctx, ask $webAsk)"; exit 0 }
  $env:QWEN4_RUNNER_API_KEY = $Key                      # read by OpenCode through {env:...}
  $env:OPENCODE_PASSWORD = Get-WebPassword   # both only live as long as this window
  $webLog = Join-Path $Root 'opencode-web.log'
  if (-not $Fancy) { Say ''; Say "Starting the OpenCode web page in $WorkDir..." 'Cyan' }
  $webProc = $null; $share = $null
  try {
    # -NoNewWindow: closing this window ends the page too, so it never stays open unnoticed
    $webProc = Start-Process -FilePath $OpenCodeExe -ArgumentList "serve --hostname 127.0.0.1 --port $webPort" -WorkingDirectory $WorkDir -NoNewWindow -PassThru `
                 -RedirectStandardOutput $webLog -RedirectStandardError "$webLog.err"
    $up = $false
    foreach ($i in 1..60) { if ((Get-HttpCode "$local/api/info") -eq 401) { $up = $true; break }; if ($webProc.HasExited) { break }; Start-Sleep -Milliseconds 500 }
    if (-not $up) { Get-Content $webLog, "$webLog.err" -Tail 10 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }; Fail 'The OpenCode web page did not start (see above).' }
    if (Get-Setting 'webTailscale') { $share = Start-TailscaleShare $webPort }

    # a link that signs a browser in: it works once, for five minutes (without it the page only says it finds no server)
    $newLink = {
      param($base)
      $basic = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("opencode:$($env:OPENCODE_PASSWORD)"))
      $pair = try { Invoke-RestMethod "$local/api/pair" -Method Post -ContentType 'application/json' -Headers @{ Authorization = $basic } -Body '{}' -TimeoutSec 15 } catch { $null }
      if ($pair.code) { "$base/auth/connect/$($pair.code)" }
    }
    $link = & $newLink $local
    if (-not $link) { Fail "OpenCode gave no sign-in link. Log: $webLog" }
    if (-not $env:BASALT_TEST_NO_BROWSER) { Start-Process $link }

    $rows = @(, @('This PC', $local))
    if ($share) { $rows += , @('Other devices', 'press L here for a sign-in link') }
    $rows += , @('Password', 'in Settings, under Remote access')
    $rows += , @('Works in', $WorkDir)
    Show-Panel 'OpenCode is open in your browser' $rows 'Keep this window open and the PC awake: closing it stops the page.'
    if ($webAsk) { Say 'OpenCode asks on the page before it runs a command or changes a file.' }
    else { Say 'Always allow is ON: OpenCode runs commands and edits files on this PC without asking, for every signed-in device.' 'Yellow' }
    Say ''
    Show-Keys @(@('L', 'sign-in link'), @('S', 'stop'))
    while ($true) {
      if ($webProc.HasExited) { Say 'The OpenCode web page stopped by itself. Its last lines:' 'Red'; Get-Content $webLog, "$webLog.err" -Tail 10 -ErrorAction SilentlyContinue | ForEach-Object { Say "  $_" }; break }
      if ($share -and $share.Proc.HasExited) { Say 'Tailscale stopped passing the page on; it still works on this PC. Start this again to share it.' 'Yellow'; $share = $null }
      $k = Read-PageKey
      if ($k -eq 's') { break }
      if ($k -eq 'l') {
        $link = & $newLink $(if ($share) { "http://$($share.Ip):$webPort" } else { $local })
        Say 'Sign-in link for one device, for the next five minutes:' 'Cyan'
        Say "  $link"
      }
      Start-Sleep -Milliseconds 300
    }
  } finally {
    foreach ($p in @($webProc, $(if ($share) { $share.Proc }))) { if ($p -and -not $p.HasExited) { try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch {} } }
  }
  Complete-Harness 'The web page'
  exit 0
}

# --- OpenCode on Basalt ------------------------------------------------------------------------------------------------
if ($Harness -like 'opencode*') {
  New-Item -ItemType Directory -Force $WorkDir | Out-Null
  Set-OpenCodeConfig $OpenCodeExe $Ctx ($Harness -eq 'opencode') ([IO.Path]::GetFileNameWithoutExtension($Pack))
  $env:QWEN4_RUNNER_API_KEY = $Key   # read by OpenCode through {env:...}; only lives as long as this window
  # OpenCode 2: --standalone runs its own server from this window, so it sees the key (a background service started
  # earlier would not); --auto approves everything that is not explicitly denied
  $flags = @()
  if (-not $script:OpenCodeV1) {
    $flags += '--standalone'
    if ($Harness -eq 'opencode-yolo' -and ($ClaudeArgs.Count -eq 0 -or "$($ClaudeArgs[0])" -match '^(-|run$)')) { $flags += '--auto' }
  }
  $flags += Split-Options (Get-Setting 'opencodeArgs')
  $ocArgs = if ($ClaudeArgs.Count -and "$($ClaudeArgs[0])" -notmatch '^-') { @($ClaudeArgs[0]) + $flags + @($ClaudeArgs | Select-Object -Skip 1) } else { $flags + $ClaudeArgs }
  if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would start opencode $($ocArgs -join ' ') in $WorkDir on $Pack (ctx $Ctx)"; exit 0 }
  Set-Location $WorkDir
  Say ''; Say "Starting OpenCode in $WorkDir" 'Cyan'
  if ($Harness -eq 'opencode-yolo') { Say 'Approval prompts are OFF: OpenCode runs commands and edits files without asking.' 'Yellow' }
  else { Say 'OpenCode asks you before it runs a command or changes a file.' 'Green' }
  Say ''
  & $OpenCodeExe @ocArgs
  Complete-Harness 'OpenCode'
  exit 0
}

# --- Claude Code on Basalt ---------------------------------------------------------------------------------------------
# Drop variables that would send this Claude Code to Anthropic or to the desktop app instead of Basalt.
$drop = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(ANTHROPIC_|CLAUDE_CODE_|CLAUDECODE)' } | ForEach-Object Name)
foreach ($n in $drop + 'DISABLE_AUTO_COMPACT', 'DISABLE_COMPACT', 'CLAUDE_AUTOCOMPACT_PCT_OVERRIDE') { Remove-Item "Env:$n" -ErrorAction SilentlyContinue }
$env:CLAUDE_CONFIG_DIR = Join-Path $HOME '.claude-basalt'     # its own settings, so your normal Claude Code is untouched
$env:ANTHROPIC_BASE_URL = "http://127.0.0.1:$Port"
$env:ANTHROPIC_AUTH_TOKEN = $Key
foreach ($v in 'ANTHROPIC_MODEL', 'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL', 'CLAUDE_CODE_SUBAGENT_MODEL') {
  Set-Item "Env:$v" $Alias
}
# from 256K up, no output cap unless you set one: a reply can use whatever context is left
$out = if ($MaxOut) { $MaxOut } else { $Ctx }
$env:CLAUDE_CODE_MAX_OUTPUT_TOKENS = [string]$out
# Claude Code compacts when only its reply (it counts at most 20,000 tokens) and 3,000 more would still fit into the context it was
# told. Measured with 2.1.345; its own percentage (CLAUDE_AUTOCOMPACT_PCT_OVERRIDE) does nothing for a model it doesn't know.
$at = Get-CompactAt $Ctx
if ($at) { $env:CLAUDE_CODE_MAX_CONTEXT_TOKENS = [string]($at + [Math]::Min($out, 20000) + 3000) }
else { $env:CLAUDE_CODE_MAX_CONTEXT_TOKENS = [string][int]($Ctx * 0.92); $env:DISABLE_AUTO_COMPACT = '1' }
$env:BASALT_PORT = [string]$Port   # for the Qwen check
$ClaudeArgs = @(Split-Options (Get-Setting 'claudeArgs')) + $ClaudeArgs
# Claude Code asks for a thinking level itself (high), so the setting has to go through it
$think = Get-Setting 'thinking'
if ($think -in 'none', 'off') { $env:MAX_THINKING_TOKENS = '0'; $env:CLAUDE_CODE_EFFORT_LEVEL = 'unset' } elseif ($think) { $env:CLAUDE_CODE_EFFORT_LEVEL = $think }
$env:CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = '1'
$env:API_TIMEOUT_MS = '900000'
# Newer versions start in "auto mode": there the model approves commands itself, and nothing asks you
$mode = @(if (-not ($ClaudeArgs | Where-Object { "$_" -like '--permission-mode*' })) { '--permission-mode'; 'manual' })

if ($env:BASALT_DRY_RUN) { Say "DRY RUN: would start claude $($ClaudeArgs -join ' ') in $WorkDir on $Pack (ctx $Ctx)"; exit 0 }

New-Item -ItemType Directory -Force $WorkDir | Out-Null
Set-Location $WorkDir
Say ''; Say "Starting Claude Code in $WorkDir" 'Cyan'
if ($Harness -eq 'guard') {
  Write-Guard; $env:BASALT_WORKDIR = $WorkDir
  Say "Qwen checks every command and every file change outside this folder. Its decisions are logged in $GuardLog" 'Green'
  Say ''
  & claude @mode --settings $GuardSettingsF @ClaudeArgs
} elseif ($Harness -eq 'skip') {
  Write-Guard; $env:BASALT_WORKDIR = $WorkDir
  Say 'Permission prompts are OFF (--dangerously-skip-permissions): Claude Code runs everything without asking.' 'Yellow'
  Say "Qwen still checks commands and blocks the ones it judges harmful. Log: $GuardLog" 'Yellow'
  Say ''
  & claude --dangerously-skip-permissions --settings $GuardSettingsF @ClaudeArgs
} else {
  Say ''
  & claude @mode @ClaudeArgs
}

Complete-Harness 'Claude Code'
