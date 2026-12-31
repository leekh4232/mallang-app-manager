# 소개 페이지와 사용법의 화면 사진을 찍는다. 릴리스의 exe를 그대로 켜고 시험용 목록만 넣는다.
# 쓰고 버리는 CI 컴퓨터에서만 돌린다.
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'CI에서만 돌립니다.' }

Add-Type -Path "$PSScriptRoot\win.cs" -ReferencedAssemblies System.Drawing.Common, System.Drawing.Primitives, System.Collections, System.Runtime.InteropServices, Microsoft.Win32.Primitives, System.Private.Windows.GdiPlus, System.Private.Windows.Core
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
[Win]::Aware() | Out-Null
$out = "$env:RUNNER_TEMP\shots"; $down = "$env:RUNNER_TEMP\down"
New-Item -ItemType Directory $out, $down -Force | Out-Null
$app = "$down\app.exe"
$script:failed = @()

function Scene($name, $work) {
    Write-Host "── $name"
    try { & $work } catch { $script:failed += $name; Write-Host "::warning::$name 실패: $($_.Exception.Message) ($($_.InvocationInfo.ScriptLineNumber)줄)" }
}
function Wait-For($text, $test, $seconds = 60) {
    for ($i = 0; $i -lt $seconds * 5; $i++) { $r = & $test; if ($r) { return $r }; Start-Sleep -Milliseconds 200 }
    throw "기다려도 나오지 않음: $text"
}
function Window($class) { Wait-For "창 $class" { [Win]::Windows($script:p.Id) | Where-Object { [Win]::Class($_) -eq $class } | Select-Object -First 1 } }
function Elements($h) {
    $o = [Win+POINT]::new(); [Win]::ClientToScreen($h, [ref]$o) | Out-Null
    $all = [Windows.Automation.AutomationElement]::FromHandle($h).FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)
    foreach ($e in $all) {
        $r = $e.Current.BoundingRectangle
        if ($r.IsEmpty) { continue }
        [pscustomobject]@{ name = $e.Current.Name; x = [int]($r.X - $o.X); y = [int]($r.Y - $o.Y); w = [int]$r.Width; h = [int]$r.Height; hwnd = $e.Current.NativeWindowHandle }
    }
}
function Element($h, $name) { Wait-For "단추 $name" { Elements $h | Where-Object { $_.name -like $name -and $_.h -gt 0 } | Select-Object -First 1 } }
function Press($h, $name) {
    $e = Element $h $name
    [Win]::Click($h, $e.x + $e.w / 2, $e.y + $e.h / 2)
    Start-Sleep -Milliseconds 700
}
# 깜박이는 커서가 있는 때와 없는 때를 모두 찍어 나중에 고른다.
function Shot($h, $name) {
    Start-Sleep -Milliseconds 500
    $size = [Win]::Shot($h, "$out\$name.png")
    Start-Sleep -Milliseconds 530
    [Win]::Shot($h, "$out\$name~.png") | Out-Null
    @(Elements $h) | ConvertTo-Json | Set-Content "$out\$name.json" -Encoding utf8NoBOM
    Write-Host "$name $size"
}
function Shot-Dialog($name) {
    $h = Window '#32770'
    Start-Sleep -Milliseconds 700
    # 제목 줄을 눌러 앞에 있는 창으로 만든다.
    $o = [Win+RECT]::new(); [Win]::GetWindowRect($h, [ref]$o) | Out-Null
    [Win]::SetCursorPos($o.L + 300, $o.T + 25) | Out-Null
    [Win]::mouse_event(2, 0, 0, 0, 0); [Win]::mouse_event(4, 0, 0, 0, 0)
    [Win]::SetCursorPos(1900, 1000) | Out-Null
    Start-Sleep -Milliseconds 700
    $size = [Win]::ShotFrame($h, "$out\$name.png")
    Write-Host "$name $size"
    $h
}
function Stop-App { Get-Process | Where-Object Path -like '*mallang-app-manager.exe' | ForEach-Object { Stop-Process -Id $_.Id -Force; $_.WaitForExit() } }
function Start-App($base, $width = 420, $height = 612, $config = $null, $state = $null) {
    Stop-App
    $data = "$base\mallang-app-manager.data"
    New-Item -ItemType Directory $data -Force | Out-Null
    if ($config) { $config | ConvertTo-Json -Depth 9 | Set-Content "$data\apps.json" -Encoding utf8NoBOM }
    if ($state) { $state | ConvertTo-Json -Depth 9 | Set-Content "$data\state.json" -Encoding utf8NoBOM }
    $script:p = Start-Process "$base\mallang-app-manager.exe" -PassThru
    $h = Window 'HossamAppManager.Panel'
    Start-Sleep 2
    [Win]::Fit($h, [int]($width * $scale), [int]($height * $scale))
    [Win]::SetForegroundWindow($h) | Out-Null
    Start-Sleep 1
    $h
}
function Unpack($file, $to) {
    New-Item -ItemType Directory $to -Force | Out-Null
    & "$env:WINDIR\System32\tar.exe" -xf $file -C $to
    if ($LASTEXITCODE) { throw "압축 풀기 실패: $file" }
}
function Hash($file) { (Get-FileHash $file).Hash.ToLower() }
function Commit($text) { git add -A; git commit -qm $text }
# 원격이 있는 저장소. 받을 것은 다른 사본에서 올려 만든다.
function Repo($at, $name, $ahead, $behind, $changes, $text = '예제 추가') {
    $far = "$env:RUNNER_TEMP\far\$(Split-Path $at -Leaf)\$name.git"
    git init -q --bare -b main $far
    git clone -q $far "$at\$name" 2>$null
    Push-Location "$at\$name"
    'print("안녕")' | Set-Content a.txt; Commit '첫 커밋'; git push -q origin HEAD:main 2>$null; git branch -q -u origin/main
    if ($behind) {
        $other = "$env:RUNNER_TEMP\other\$name"
        git clone -q $far $other 2>$null; Push-Location $other; '새 글' | Set-Content b.txt; Commit '새 글'; git push -q 2>$null; Pop-Location
        git fetch -q
    }
    if ($ahead) { '예제' | Set-Content c.txt; Commit $text }
    for ($i = 1; $i -le $changes; $i++) { "바뀐 글 $i" | Set-Content "바뀐 파일 $i.txt" }
    Pop-Location
}

# ── 준비 ──
Write-Host '── 준비'
Install-Language ko-KR | Out-Null
Set-ItemProperty 'HKCU:\Control Panel\Desktop' PreferredUILanguages ([string[]]'ko-KR') -Type MultiString
Set-WinUILanguageOverride ko-KR
Set-Culture ko-KR
Set-SystemPreferredUILanguage ko-KR
Set-TimeZone 'Korea Standard Time'
Write-Host "세션: $((Get-Process -Id $PID).SessionId) $env:USERNAME"
query session | ForEach-Object { Write-Host "세션: $_" }
Write-Host "화면 언어: $(pwsh -NoProfile -c '[Globalization.CultureInfo]::InstalledUICulture.Name + "" "" + [Globalization.CultureInfo]::CurrentUICulture.Name')"
[Win]::Resize(1920, 1080) | Out-Null
[Win]::SetScale(3) | Out-Null
$scale = 1.75
[Win]::SetCursorPos(1900, 1000) | Out-Null
git config --global user.name me; git config --global user.email me@example.com; git config --global core.autocrlf false
$env:COMPUTERNAME = 'MY-PC'
gh release download v0.1.16 -R leekh4232/mallang-app-manager -p mallang-app-manager-windows-x64.exe -O $app
Write-Host "앱 해시: $(Hash $app)"
gh release download v26.10r6392 -R zufuliu/notepad4 -p 'Notepad4_i18n_x64_*.zip' -O "$down\n.zip"
gh release download 1.8.6 -R Aleksoid1978/MPC-BE -p 'MPC-BE.*.x64.7z' -O "$down\m.7z"
gh release download v0.5.6 -R leekh4232/mallang-soriamp -p 'Hossam-SoriAmp-Windows-*.zip' -O "$down\s.zip"
gh release download -R leekh4232/mallang-text2epub -p mallang-text2epub-windows-x64.exe -O "$down\t.exe"
$epub = gh release view -R leekh4232/mallang-text2epub --json tagName --jq .tagName
Invoke-WebRequest https://download.sysinternals.com/files/ZoomIt.zip -OutFile "$down\z.zip"
Invoke-WebRequest https://update.code.visualstudio.com/latest/win32-x64-archive/stable -OutFile "$down\v.zip"

gh release download v0.2.8 -R leekh4232/mallang-text2epub -p Hossam-Text2Epub-windows-x64.exe -O "$down\t-old.exe"
function Put-Apps($base, $all) {
    New-Item -ItemType Directory $base, "$base\Text2Epub" -Force | Out-Null
    Copy-Item $app "$base\mallang-app-manager.exe"
    Unpack "$down\n.zip" "$base\Notepad4"
    Unpack "$down\z.zip" "$base\ZoomIt"
    Unpack "$down\s.zip" "$base\s"
    $exe = Get-ChildItem "$base\s" -Recurse -Filter '*SoriAmp.exe' | Select-Object -First 1
    Move-Item $exe.DirectoryName "$base\SoriAmp"
    $script:sori = "SoriAmp\$($exe.Name)"
    Copy-Item ($all ? "$down\t.exe" : "$down\t-old.exe") "$base\Text2Epub\말랑말랑 Text2Epub.exe"
    if ($all) {
        New-Item -ItemType Directory "$base\VSCode\data" -Force | Out-Null
        Unpack "$down\v.zip" "$base\VSCode"
        Unpack "$down\m.7z" "$base\m"
        $exe = Get-ChildItem "$base\m" -Recurse -Filter 'mpc-be64.exe' | Select-Object -First 1
        Move-Item $exe.DirectoryName "$base\MPC-BE"
    }
}
function App($id, $name, $path) { [ordered]@{ type = 'app'; id = $id; name = $name; path = $path } }
$quiet = @{ updateCheck = 'manual' }

# ── 접근성 정보: 릴리스와 고친 exe ──
Scene '접근성' {
    gh run download 52973036844 -R leekh4232/mallang-app-manager -D "$down\fixed"
    $fixed = Get-ChildItem "$down\fixed" -Recurse -Filter mallang-app-manager-windows-x64.exe | Select-Object -First 1
    foreach ($exe in $app, $fixed.FullName) {
        $at = "$env:RUNNER_TEMP\uia-$((Hash $exe).Substring(0, 6))"; New-Item -ItemType Directory $at | Out-Null
        Copy-Item $exe "$at\mallang-app-manager.exe"
        $h = Start-App $at 420 612 @{ version = 1; settings = @{ updateCheck = 'manual' }; items = @(@{ type = 'app'; id = 'x'; name = '메모장'; path = 'C:\Windows\notepad.exe' }) }
        $all = [Windows.Automation.AutomationElement]::FromHandle($h).FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)
        foreach ($e in $all) { Write-Host "접근성: $((Hash $exe).Substring(0, 6)) '$($e.Current.Name)' $($e.Current.ControlType.ProgrammaticName) 사용 가능 $($e.Current.IsEnabled)" }
    }
}

# ── 소개 페이지 ──
New-Item -ItemType Directory 'C:\shots' -Force | Out-Null
subst P: C:\shots
$base = 'P:\HossamApps'
Put-Apps $base $true
New-Item -ItemType Directory "$base\작업" | Out-Null
Repo "$base\작업" '개인-사이트' 0 0 0
Repo "$base\작업" '발표-슬라이드' 0 1 0
Repo "$base\작업" '블로그' 0 0 0
Repo "$base\작업" '설정-모음' 0 0 1
Repo "$base\작업" '수업-자료' 0 0 3
Repo "$base\작업" '실습-예제' 1 0 0 '3장 예제 추가'
$config = @{
    version = 1; settings = @{ updateCheck = 'manual'; ai = @{ enabled = $true } }
    items = @((App n Notepad4 'Notepad4\Notepad4.exe'), (App v 'Visual Studio Code' 'VSCode\Code.exe'), (App z ZoomIt 'ZoomIt\ZoomIt.exe'),
        (App m MPC-BE 'MPC-BE\mpc-be64.exe'), (App s '말랑말랑 SoriAmp' $sori), (App t '말랑말랑 Text2Epub' 'Text2Epub\말랑말랑 Text2Epub.exe'))
    folders = @(@{ id = 'w'; name = '작업 저장소'; path = '작업'; openWith = 'repos' })
    frequent = @{ pinned = @('n', 'v', 's') }
    sites = @(@{ id = 's1'; name = '앱 관리자 소개 페이지'; url = 'https://hossam.kr/apps/mallang-app-manager/' }, @{ id = 's2'; name = '파이썬 문서'; url = 'https://docs.python.org/ko/3/' })
}
$state = @{ version = 1; apps = @{ t = @{ installed = @{ version = $epub; sha256 = (Hash "$down\t.exe") } } } }
$theme = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
foreach ($mode in @('', 1), @('-dark', 0)) {
    $tail = $mode[0]
    if (-not (Test-Path $theme)) { New-Item $theme -Force | Out-Null }
    Set-ItemProperty $theme AppsUseLightTheme $mode[1] -Type DWord
    Scene "소개$tail" {
        $h = Start-App $base 425 612 $config $state
        Press $h '업데이트'
        Element $h '새 버전 다시 확인' | Out-Null
        Element $h '*개 업데이트' | Out-Null
        Start-Sleep 3
        Shot $h "updates$tail"
        Press $h '뒤로'
        Shot $h "main$tail"
        Press $h '폴더 *개'
        $e = Element $h '작업 저장소*'
        [Win]::Click($h, $e.x + 60, $e.y + 20); Start-Sleep -Milliseconds 100
        [Win]::PostMessageW($h, 0x203, [IntPtr]1, [IntPtr]((($e.y + 20) -shl 16) -bor ($e.x + 60))) | Out-Null
        [Win]::PostMessageW($h, 0x202, [IntPtr]0, [IntPtr]((($e.y + 20) -shl 16) -bor ($e.x + 60))) | Out-Null
        Element $h '실습-예제*' | Out-Null
        Start-Sleep 3
        Shot $h "repos$tail"

        $info = [Diagnostics.ProcessStartInfo]::new("$base\mallang-app-manager.exe", '--mcp')
        $info.RedirectStandardInput = $info.RedirectStandardOutput = $true
        $info.StandardInputEncoding = $info.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $relay = [Diagnostics.Process]::Start($info)
        $meta = @{ 'io.modelcontextprotocol/protocolVersion' = '2026-07-28'; 'io.modelcontextprotocol/clientCapabilities' = @{}; 'io.modelcontextprotocol/clientInfo' = @{ name = 'claude-code'; version = '1' } }
        $ask = @{ jsonrpc = '2.0'; id = 1; method = 'tools/call'; params = @{ name = 'update_apps'; arguments = @{}; _meta = $meta } }
        $relay.StandardInput.WriteLine(($ask | ConvertTo-Json -Depth 9 -Compress)); $relay.StandardInput.Flush()
        $a = Window 'HossamAppManager.Ask'
        Shot $a "ask$tail"
        Press $a '거부'
        $relay.Kill()
    }
}
Set-ItemProperty $theme AppsUseLightTheme 1 -Type DWord
Stop-App

# ── 사용법: 따라 하기 ──
$base = 'C:\HossamApps'
New-Item -ItemType Directory $base | Out-Null
Copy-Item $app "$base\mallang-app-manager.exe"
Unpack "$down\n.zip" "$base\Notepad4"
New-Item -ItemType Directory "$base\연습자료\과제" -Force | Out-Null
'1주차' | Set-Content "$base\연습자료\과제\1주차 과제.txt"
"[InternetShortcut]`r`nURL=https://hossam.kr/apps/mallang-app-manager/" | Set-Content "$base\연습자료\앱 관리자 소개 페이지.url"
$note = App n Notepad4 'Notepad4\Notepad4.exe'
$task = @{ id = 'f'; name = '과제'; path = '연습자료\과제' }
$home1 = @{ id = 's'; name = '앱 관리자 소개 페이지'; url = 'https://hossam.kr/apps/mallang-app-manager/' }
$once = @{ version = 1; apps = @{ n = @{ runCount = 1; lastRun = '2026-12-31T10:00:00' } } }
Scene 'p1' { $h = Start-App $base 420 612 @{ version = 1; settings = $quiet; items = @() }; Shot $h p1-first }
Scene 'p2' {
    $h = Start-App $base 420 612 @{ version = 1; settings = $quiet; items = @($note) }; Shot $h p2-added
    $h = Start-App $base 420 612 @{ version = 1; settings = $quiet; items = @($note) } $once; Shot $h p2-opened
}
Scene 'p3' {
    $h = Start-App $base; Press $h '폴더 *개'; Shot $h p3-folder-empty
    $h = Start-App $base 420 612 @{ version = 1; settings = $quiet; items = @($note); folders = @($task) }
    Press $h '폴더 *개'; Shot $h p3-folder-added
    [Win]::Drop($h, "$base\연습자료\앱 관리자 소개 페이지.url")
    Element $h '추가' | Out-Null; Shot $h p3-site-form
    Press $h '추가'; Shot $h p3-site-added
}
Scene 'p4' {
    $h = Start-App $base
    $e = Elements $h | Where-Object hwnd | Select-Object -First 1
    [Win]::SendMessageW([IntPtr]$e.hwnd, 0xC, [IntPtr]0, 'ㄱㅈ') | Out-Null
    Shot $h p4-search
}
Scene 'p5' {
    $h = Start-App $base; Press $h '업데이트'; Element $h '1개 업데이트' | Out-Null; Start-Sleep 2; Shot $h p5-list
    Press $h '뒤로'; Shot $h p5-notice
    Press $h '업데이트'; Press $h '1개 업데이트'
    Wait-For '업데이트 끝' { -not (Elements $h | Where-Object name -in '업데이트 중지', '1개 업데이트') } 120 | Out-Null
    Start-Sleep 2; Shot $h p5-done
}
Scene 'p6' {
    $h = Start-App $base; Press $h '폴더 백업'; Start-Sleep 3; Shot $h p6-backup
    Press $h '백업 시작'; Element $h '백업 폴더 열기' | Out-Null; Shot $h p6-done
    Stop-App
    $file = Get-ChildItem "$HOME\HossamApps_*.exe" | Select-Object -First 1
    $script:p = Start-Process $file -PassThru
    $d = Shot-Dialog d-restore
    [Win]::PostMessageW($d, 0x111, [IntPtr]6, [IntPtr]0) | Out-Null
    Start-Sleep 6
    $d = Shot-Dialog d-restored
    [Win]::PostMessageW($d, 0x111, [IntPtr]2, [IntPtr]0) | Out-Null
}

# ── 사용법: 기능 ──
Scene '목록' {
    Stop-App; Remove-Item $base -Recurse -Force
    Put-Apps $base $false
    New-Item -ItemType Directory "$base\연습자료\과제", "$base\수업자료", "$base\실습저장소" -Force | Out-Null
    Repo "$base\실습저장소" 'python-practice' 1 0 0 '인사 예제 추가'
    Repo "$base\실습저장소" 'report' 0 1 0
    Repo "$base\실습저장소" 'web-practice' 0 0 2
}
$full = @{
    version = 1; settings = @{}
    items = @($note, (App z ZoomIt 'ZoomIt\ZoomIt.exe'), @{ type = 'group'; name = '듣기와 읽기'; items = @((App s '말랑말랑 SoriAmp' $sori), (App t '말랑말랑 Text2Epub' 'Text2Epub\말랑말랑 Text2Epub.exe')) })
    folders = @($task, @{ id = 'l'; name = '수업자료'; path = '수업자료' }, @{ id = 'r'; name = '실습저장소'; path = '실습저장소'; openWith = 'repos' })
    sites = @($home1, @{ id = 'a'; name = '파이썬 문서'; url = 'https://docs.python.org/ko/3/'; group = '수업' }, @{ id = 'b'; name = 'MDN 웹 문서'; url = 'https://developer.mozilla.org/ko/'; group = '수업' },
        @{ id = 'c'; name = '위키백과'; url = 'https://ko.wikipedia.org/'; group = '수업' }, @{ id = 'd'; name = '국립중앙도서관'; url = 'https://www.nl.go.kr/'; group = '도서관' }, @{ id = 'e'; name = '국회도서관'; url = 'https://www.nanet.go.kr/'; group = '도서관' })
    frequent = @{ pinned = @('n', 's', 't') }
}
Scene '둘러보기' {
    $h = Start-App $base 420 612 $full @{ version = 1 }
    Press $h '업데이트'; Element $h '3개 업데이트' | Out-Null; Start-Sleep 2; Shot $h t-updates
    Press $h '뒤로'; Shot $h t-main
    [Win]::Tray($h, 900, 900); $m = Window 'HossamAppManager.Menu'; Shot $m f-tray
    [Win]::PostMessageW($m, 0x10, [IntPtr]0, [IntPtr]0) | Out-Null
}
Scene '설정' {
    $h = Start-App $base; Press $h '설정'; Shot $h f-settings
    [Win]::Wheel($h, -1200); Start-Sleep 1; Shot $h f-help
    Press $h '불편한 점 보내기'; Shot $h f-feedback
}
Scene '저장소' {
    $h = Start-App $base; Press $h '폴더 *개'
    $e = Element $h '실습저장소*'; $at = [IntPtr]((($e.y + 20) -shl 16) -bor ($e.x + 60))
    [Win]::Click($h, $e.x + 60, $e.y + 20); [Win]::PostMessageW($h, 0x203, [IntPtr]1, $at) | Out-Null; [Win]::PostMessageW($h, 0x202, [IntPtr]0, $at) | Out-Null
    Element $h 'web-practice*' | Out-Null; Start-Sleep 3; Shot $h f-repos
    Press $h '모두 동기화'
    $d = Shot-Dialog d-commit
    [Win]::PostMessageW($d, 0x111, [IntPtr]6, [IntPtr]0) | Out-Null
    Start-Sleep 15; Shot $h f-repos-done
}
Scene '사이트' {
    $some = $full.Clone(); $some.items = @($note); $some.folders = @($task); $some.Remove('frequent'); $some.settings = $quiet
    $h = Start-App $base 420 612 $some @{ version = 1 }; Press $h '사이트 *개'; Shot $h f-import-done
}
Stop-App
if ($failed) { Write-Host "::error::찍지 못한 장면: $($failed -join ', ')"; exit 1 }
