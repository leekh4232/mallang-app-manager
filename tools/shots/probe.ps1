# 사진을 찍을 수 있는 컴퓨터인지 본다: 글꼴, 해상도, 배율, 첫 화면
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
Add-Type -Path "$here\win.cs" -ReferencedAssemblies System.Drawing.Common, System.Drawing.Primitives, System.Collections, System.Runtime.InteropServices, Microsoft.Win32.Primitives, System.Private.Windows.GdiPlus, System.Private.Windows.Core -ErrorAction Continue
[Win]::Aware() | Out-Null
$out = "$env:RUNNER_TEMP\shots"; New-Item -ItemType Directory $out -Force | Out-Null
(Get-ComputerInfo OsName, OsVersion, OsLanguage | Out-String).Trim()
Add-Type -AssemblyName System.Drawing
[Drawing.Text.InstalledFontCollection]::new().Families.Name | Where-Object { $_ -match 'Segoe|Malgun|맑은|Gothic' }
"해상도 목록: $([Win]::Modes())"
foreach ($size in @(3840, 2160), @(2560, 1600), @(2560, 1440), @(1920, 1440), @(1920, 1200), @(1920, 1080)) {
    $r = [Win]::Resize($size[0], $size[1]); "해상도 $($size -join 'x'): $r"
    if ($r -eq 0) { break }
}
"배율 단계: $([Win]::Scale())"
$max = [int]([Win]::Scale() -split ',')[-1]
"배율 바꾸기: $([Win]::SetScale($max)), $([Win]::Scale())"
$apps = 'C:\HossamApps'; New-Item -ItemType Directory $apps -Force | Out-Null
gh release download v0.1.16 -R leekh4232/mallang-app-manager -p mallang-app-manager-windows-x64.exe -O "$apps\mallang-app-manager.exe" --clobber
$p = Start-Process "$apps\mallang-app-manager.exe" -PassThru
Start-Sleep 12
foreach ($h in [Win]::Windows($p.Id)) {
    "창 $([Win]::Class($h)) '$([Win]::Text($h))' dpi $([Win]::GetDpiForWindow($h)) 크기 $([Win]::Shot($h, "$out\$([Win]::Class($h)).png"))"
}
Get-ChildItem $out
Stop-Process -Id $p.Id -Force
