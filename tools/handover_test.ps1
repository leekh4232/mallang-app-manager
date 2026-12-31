# 0.1.15를 쓰던 폴더의 목록, 실행 기록, 자동 시작, MCP 등록이 새 버전으로 이어지는지 본다.
# 자동 시작은 이 PC의 레지스트리를 쓰므로 쓰고 버리는 CI 컴퓨터에서만 돌린다.
# 사용법: pwsh tools/handover_test.ps1 -Old <0.1.15의 exe> -New <새 exe>
param([Parameter(Mandatory)][string]$Old, [Parameter(Mandatory)][string]$New)

$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'CI에서만 돌립니다.' }

$root = Join-Path $env:RUNNER_TEMP "이어받기 $PID"
$apps = "$root\HossamApps"
$oldExe, $newExe = "$apps\HossamAppManager.exe", "$apps\mallang-app-manager.exe"
$oldData, $newData = "$apps\HossamAppManager.data", "$apps\mallang-app-manager.data"
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'

function Check($text, $ok) {
    if (-not $ok) { throw "실패: $text" }
    Write-Host "확인: $text"
}
function Wait-Until($text, $test) {
    for ($i = 0; $i -lt 150; $i++) {
        if (& $test) { Write-Host "확인: $text"; return }
        Start-Sleep -Milliseconds 200
    }
    throw "실패: $text"
}
# 폴더 안의 exe로 켜진 프로그램. 중계 프로세스는 뺀다.
function Running {
    @(Get-Process | Where-Object { $_.Path -like "$apps\*" -and $script:relays -notcontains $_.Id })
}
function Stop-App {
    Running | ForEach-Object { Stop-Process -Id $_.Id -Force; $_.WaitForExit() }
}
function Open-Relay($exe) {
    $info = [Diagnostics.ProcessStartInfo]::new($exe, '--mcp')
    $info.RedirectStandardInput = $info.RedirectStandardOutput = $true
    $info.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
    $relay = [Diagnostics.Process]::Start($info)
    $script:relays += $relay.Id
    $relay
}
# 목록을 물어 모든 항목이 그대로 있는지 본다.
function Check-List($text, $relay) {
    $meta = @{
        'io.modelcontextprotocol/protocolVersion'    = '2026-07-28'
        'io.modelcontextprotocol/clientCapabilities' = @{}
        'io.modelcontextprotocol/clientInfo'         = @{ name = 'ci'; version = '1' }
    }
    $ask = @{ jsonrpc = '2.0'; id = 1; method = 'tools/call'; params = @{ name = 'list_items'; arguments = @{}; _meta = $meta } }
    $relay.StandardInput.WriteLine(($ask | ConvertTo-Json -Depth 9 -Compress))
    $relay.StandardInput.Flush()
    $answer = $relay.StandardOutput.ReadLineAsync()
    if (-not $answer.Wait(40000)) { throw "실패: $text (답이 없음)" }
    $names = '안쪽 앱', '바깥 앱', '묶음 속 앱', '작업 폴더', '소개 사이트'
    $lost = $names | Where-Object { -not $answer.Result.Contains($_) }
    if ($lost) { throw "실패: $text (없는 항목: $lost)`n$($answer.Result)" }
    Write-Host "확인: $text"
}

$relays = @()
New-Item -ItemType Directory $oldData, "$root\Roaming\Claude", "$root\Roaming\npm", "$root\codex", "$root\claude" | Out-Null
$env:APPDATA, $env:CODEX_HOME, $env:CLAUDE_CONFIG_DIR = "$root\Roaming", "$root\codex", "$root\claude"
try {
    # ── 0.1.15를 쓰던 상태 ──
    Copy-Item $Old $oldExe
    @'
{"version":1,
 "settings":{"showPanelOnStartup":false,"panelHotkey":"Ctrl+Alt+F9","menuHotkey":null,"updateCheck":"manual","ai":{"enabled":true}},
 "items":[{"type":"app","id":"in","name":"안쪽 앱","path":"도구\\a.exe","hotkey":"Ctrl+Alt+F8"},
  {"type":"separator"},
  {"type":"app","id":"out","name":"바깥 앱","path":"C:\\Windows\\notepad.exe","args":"한글.txt"},
  {"type":"group","name":"묶음","items":[{"type":"app","id":"deep","name":"묶음 속 앱","path":"%windir%\\regedit.exe"}]}],
 "folders":[{"id":"work","name":"작업 폴더","path":"%USERPROFILE%","openWith":"repos"}],
 "sites":[{"id":"site","name":"소개 사이트","url":"https://example.com/","group":"내 사이트"}],
 "frequent":{"pinned":["out"]}}
'@ | Set-Content "$oldData\apps.json" -Encoding utf8NoBOM
    '{"version":1,"apps":{"in":{"runCount":37,"lastRun":"2026-12-26T09:00:00"}}}' | Set-Content "$oldData\state.json" -Encoding utf8NoBOM
    $list = (Get-FileHash "$oldData\apps.json").Hash

    if (-not (Test-Path $run)) { New-Item $run -Force | Out-Null }
    Set-ItemProperty $run HossamAppManager "`"$oldExe`" --tray"
    if (-not (Test-Path $approved)) { New-Item $approved -Force | Out-Null }
    Set-ItemProperty $approved HossamAppManager ([byte[]](3, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8)) -Type Binary

    $server = @{ command = $oldExe; args = @('--mcp'); env = @{ KEEP = 'x' } }
    $config = @{ mcpServers = @{ other = @{ command = 'x' }; 'hossam-app-manager' = $server } } | ConvertTo-Json -Depth 9
    $config | Set-Content "$root\Roaming\Claude\claude_desktop_config.json" -Encoding utf8NoBOM
    $config | Set-Content "$root\claude\.claude.json" -Encoding utf8NoBOM
    "model = `"a`"`n`n[mcp_servers.hossam-app-manager]`ncommand = $($oldExe | ConvertTo-Json)`nargs = [`"--mcp`"]`ntool_timeout_sec = 1800`n" |
        Set-Content "$root\codex\config.toml" -Encoding utf8NoBOM
    # 등록 명령만 알아듣는 가짜 Claude Code.
    "@pwsh -NoProfile -File `"%~dp0fake.ps1`" %*" | Set-Content "$root\Roaming\npm\claude.cmd" -Encoding ascii
    @'
$file = "$env:CLAUDE_CONFIG_DIR\.claude.json"
$config = Get-Content $file -Raw | ConvertFrom-Json -AsHashtable
switch ($args[1]) {
    'add-json' { $config.mcpServers[$args[4]] = $args[5] | ConvertFrom-Json -AsHashtable }
    'remove' { $config.mcpServers.Remove($args[4]) }
    default { exit 1 }
}
$config | ConvertTo-Json -Depth 9 | Set-Content $file -Encoding utf8NoBOM
'@ | Set-Content "$root\Roaming\npm\fake.ps1" -Encoding utf8BOM

    Start-Process $oldExe '--tray'
    $talk = Open-Relay $oldExe
    Check-List '0.1.15의 목록' $talk

    # ── 0.1.15의 자체 업데이트와 같은 방법으로 바꾼다. AI 대화는 열어 둔다 ──
    Stop-App
    Move-Item $oldExe "$oldExe.old"
    Copy-Item $New $oldExe
    Start-Process $oldExe '--updated', '--tray'
    Check-List '업데이트한 뒤에도 열려 있던 대화가 이어짐' $talk
    Check '업데이트 직후에는 옛 폴더를 그대로 씀' ((Test-Path $oldData) -and -not (Test-Path $newData))
    Stop-App
    Start-Process $oldExe '--tray'
    Check-List '다시 켜도 열려 있던 대화가 이어짐' $talk
    Check '옛 대화가 있는 동안에는 옮기지 않음' (-not (Test-Path $newExe) -and (Test-Path $oldData))

    # ── 대화를 끝내고 다시 켠다 ──
    $talk.StandardInput.Close()
    Check '옛 대화가 끝남' ($talk.WaitForExit(10000))
    Stop-App
    Start-Process $oldExe '--tray'
    Wait-Until '새 이름의 exe 하나만 켜짐' { $now = Running; $now.Count -eq 1 -and $now[0].Path -eq $newExe }
    Check '데이터 폴더가 옮겨짐' ((Test-Path $newData) -and -not (Test-Path $oldData))
    Check '목록과 설정이 한 글자도 바뀌지 않음' ((Get-FileHash "$newData\apps.json").Hash -eq $list)
    Check '실행 기록이 남음' ((Get-Content "$newData\state.json" -Raw | ConvertFrom-Json).apps.in.runCount -eq 37)

    Wait-Until '옛 이름의 exe를 숨김' { (Get-Item $oldExe -Force).Attributes -band [IO.FileAttributes]::Hidden }
    Check '새 이름의 exe는 보임' (-not ((Get-Item $newExe -Force).Attributes -band [IO.FileAttributes]::Hidden))
    $value = Get-ItemProperty $run
    Check '자동 시작이 새 exe를 가리킴' ($value.'mallang-app-manager' -eq "`"$newExe`" --tray" -and -not $value.HossamAppManager)
    $value = Get-ItemProperty $approved
    Check '작업 관리자에서 끈 것이 이어짐' ($value.'mallang-app-manager'[0] -eq 3 -and -not $value.HossamAppManager)
    foreach ($file in "$root\Roaming\Claude\claude_desktop_config.json", "$root\claude\.claude.json") {
        $servers = (Get-Content $file -Raw | ConvertFrom-Json -AsHashtable).mcpServers
        $mine = $servers['mallang-app-manager']
        Check "MCP 등록이 옮겨짐: $(Split-Path $file -Leaf)" ($mine.command -eq $newExe -and $mine.env.KEEP -eq 'x' -and
            $servers.other -and -not $servers.Contains('hossam-app-manager'))
    }
    $text = Get-Content "$root\codex\config.toml" -Raw
    Check 'MCP 등록이 옮겨짐: Codex' ($text.Contains('[mcp_servers.mallang-app-manager]') -and $text.Contains(($newExe | ConvertTo-Json)) -and
        $text.Contains('tool_timeout_sec') -and -not $text.Contains('hossam'))

    # ── 두 exe가 함께 있을 때 ──
    Check-List '옛 경로로 등록한 AI도 새 앱에 이어짐' (Open-Relay $oldExe)
    Check-List '새 경로로 등록한 AI' (Open-Relay $newExe)
    Start-Process $oldExe '--tray' -Wait
    $now = Running
    Check '옛 exe를 또 켜도 하나만 켜짐' ($now.Count -eq 1 -and $now[0].Path -eq $newExe)
    Stop-App
    Check-List '꺼져 있으면 옛 경로로도 새 앱을 켬' (Open-Relay $oldExe)
    Wait-Until '새 이름의 exe 하나만 켜짐' { $now = Running; $now.Count -eq 1 -and $now[0].Path -eq $newExe }
    Check '옛 데이터 폴더가 다시 생기지 않음' (-not (Test-Path $oldData))
}
finally {
    $relays | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction Ignore }
    Stop-App
    Remove-ItemProperty $run HossamAppManager, mallang-app-manager -ErrorAction Ignore
    Remove-ItemProperty $approved HossamAppManager, mallang-app-manager -ErrorAction Ignore
    Remove-Item $root -Recurse -Force -ErrorAction Ignore
}
