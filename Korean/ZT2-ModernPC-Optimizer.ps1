<#
.SYNOPSIS
    Windows 10/11 환경에서 주타이쿤 2(Zoo Tycoon 2)를 최신 PC에 맞게 최적화합니다.

.DESCRIPTION
    이 스크립트는 주타이쿤 2 실행 파일과 그래픽 설정을 최신 PC 환경에 맞게 자동 구성합니다.
    - 4GB Large Address Aware PE 헤더 패치 (메모리 부족 크래시 완화)
    - 16:9 / 21:9 네이티브 와이드스크린 비율 제한 해제 패치
    - Windows High-DPI 스케일링 보정 (~ HIGHDPIAWARE)
    - Windows 고성능 외장 GPU 강제 지정 (내장 그래픽 탑재 CPU 환경에서 외장 GPU 우선)
    - 4K(3840x2160) 포함 모니터 원본 네이티브 해상도 자동 적용 + options.xml 최고 화질·안티앨리어싱 설정(기존 uiTextShadows 유지)
    - 32비트 DXVK (x32\d3d9.dll) 및 dxvk.conf 설치 (기본 최대 120 FPS, 2048MB VRAM, AF 16x, SampleRateShading)
    - -ReShade 스위치 지정 시 ReShade Vulkan 레이어 및 공식 SweetFX SMAA 후처리 안티앨리어싱 자동 설치
    - -UpscaleUi 스위치 지정 시 로컬 4배 AI HD UI 텍스처 업스케일러(ZT2-HD-UI-Upscaler.ps1)를 실행해 ZZZZZZZZ_LocalHD_UI.z2f 생성
    - zWidescreen.z2f 공존 시 카메라 16:9 frustum 자동 호환 병합
    - -Pretendard 스위치 지정 시 Pretendard 정적 TTF(Regular/Bold) 자동 설치 및 프리텐다드판 선택
    - 선택적 한국어 패치(Complete-Gulim / Complete-Pretendard 및 애드온) 자동 설치
    - 바탕화면 원클릭 최신 패치 적용 바로가기(ZT2 최신 패치 적용.lnk) 자동 생성 (-SkipDesktopUpdater로 생략 가능)
    - -Restore 스위치를 통한 원상 복구 지원

.EXAMPLE
    .\ZT2-ModernPC-Optimizer.ps1

.EXAMPLE
    .\ZT2-ModernPC-Optimizer.ps1 -InstallKoreanPatch -Pretendard -ReShade -UpscaleUi

.EXAMPLE
    .\ZT2-ModernPC-Optimizer.ps1 -Restore
#>

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [int]$Width = 0,
    [int]$Height = 0,
    [int]$MaxFps = 120,
    [switch]$SkipDxvk,
    [switch]$SkipWidescreenPatch,
    [switch]$InstallKoreanPatch,
    [switch]$Pretendard,
    [switch]$ReShade,
    [switch]$UpscaleUi,
    [switch]$SkipDesktopUpdater,
    [switch]$Restore
)

$ErrorActionPreference = "Stop"
$ScriptPath = $PSCommandPath
$ScriptDir = $PSScriptRoot

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    catch {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Resolve-FullDirectoryPath {
    param([string]$InputPath)

    if ([string]::IsNullOrWhiteSpace($InputPath)) {
        return $null
    }

    $trimmed = $InputPath.Trim().Trim('"').TrimEnd('\')
    if ($trimmed -match '^[A-Za-z]:$') {
        $trimmed += '\'
    }

    if (Test-Path -LiteralPath $trimmed -PathType Container) {
        try {
            return (Resolve-Path -LiteralPath $trimmed -ErrorAction Stop).ProviderPath
        }
        catch {
            return $trimmed
        }
    }

    return $trimmed
}

function Resolve-GameDirectory {
    param(
        [string]$ExplicitDir,
        [string]$CurrentScriptDir
    )

    # 1. 명시적으로 전달된 -GameDir 우선 확인
    if (-not [string]::IsNullOrWhiteSpace($ExplicitDir)) {
        $candidate = Resolve-FullDirectoryPath -InputPath $ExplicitDir
        if ($null -ne $candidate -and (Test-Path -LiteralPath $candidate -PathType Container)) {
            $exeCandidate = Join-Path $candidate "zt.exe"
            if (Test-Path -LiteralPath $exeCandidate -PathType Leaf) {
                return $candidate
            }
        }
        Write-Host "[오류] 지정한 -GameDir 경로에서 zt.exe를 찾지 못했습니다: $ExplicitDir" -ForegroundColor Red
        return $null
    }

    # 2. 스크립트가 게임 폴더 안에 함께 있는 경우
    if (-not [string]::IsNullOrWhiteSpace($CurrentScriptDir)) {
        $exeCandidate = Join-Path $CurrentScriptDir "zt.exe"
        if (Test-Path -LiteralPath $exeCandidate -PathType Leaf) {
            return $CurrentScriptDir
        }
    }

    # 3. Windows 레지스트리 조회
    $registryKeys = @(
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Microsoft Games\Zoo Tycoon 2",
        "HKLM:\SOFTWARE\Microsoft\Microsoft Games\Zoo Tycoon 2"
    )
    $propertyNames = @("InstallationDirectory", "EXE Path", "Path")

    foreach ($regKey in $registryKeys) {
        if (-not (Test-Path -LiteralPath $regKey)) {
            continue
        }
        try {
            $props = Get-ItemProperty -LiteralPath $regKey -ErrorAction Stop
        }
        catch {
            continue
        }

        foreach ($propName in $propertyNames) {
            $propObj = $props.PSObject.Properties[$propName]
            if ($null -eq $propObj -or [string]::IsNullOrWhiteSpace([string]$propObj.Value)) {
                continue
            }

            $rawValue = ([string]$propObj.Value).Trim().Trim('"')
            if ($rawValue -match '(?i)zt\.exe$' -or (Test-Path -LiteralPath $rawValue -PathType Leaf)) {
                $rawValue = Split-Path -Parent $rawValue
            }

            $candidate = Resolve-FullDirectoryPath -InputPath $rawValue
            if ($null -ne $candidate -and (Test-Path -LiteralPath $candidate -PathType Container)) {
                $exeCandidate = Join-Path $candidate "zt.exe"
                if (Test-Path -LiteralPath $exeCandidate -PathType Leaf) {
                    return $candidate
                }
            }
        }
    }

    # 4. 기본 설치 경로 순차 탐색
    $defaultPaths = @(
        "C:\Program Files (x86)\Microsoft Games\Zoo Tycoon 2",
        "C:\Program Files\Microsoft Games\Zoo Tycoon 2",
        "D:\Program Files (x86)\Microsoft Games\Zoo Tycoon 2",
        "D:\Games\Zoo Tycoon 2"
    )

    foreach ($defaultPath in $defaultPaths) {
        if (Test-Path -LiteralPath $defaultPath -PathType Container) {
            $exeCandidate = Join-Path $defaultPath "zt.exe"
            if (Test-Path -LiteralPath $exeCandidate -PathType Leaf) {
                return $defaultPath
            }
        }
    }

    Write-Host "[오류] 주타이쿤 2 설치 폴더(zt.exe)를 자동으로 찾지 못했습니다." -ForegroundColor Red
    Write-Host "       -GameDir `"설치경로`" 인자를 지정하거나 스크립트를 zt.exe와 같은 폴더에 두고 실행해 주세요." -ForegroundColor Yellow
    return $null
}

function Test-DirectoryWritable {
    param([string]$TargetDir)

    $probeName = ".zt2_write_test_" + [Guid]::NewGuid().ToString("N") + ".tmp"
    $probePath = Join-Path $TargetDir $probeName

    try {
        $stream = [System.IO.File]::Open(
            $probePath,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        $stream.Close()
        Remove-Item -LiteralPath $probePath -Force -ErrorAction SilentlyContinue
        return $true
    }
    catch [System.UnauthorizedAccessException] {
        return $false
    }
    catch {
        if ($_.Exception -is [System.UnauthorizedAccessException] -or
            ($null -ne $_.Exception.InnerException -and $_.Exception.InnerException -is [System.UnauthorizedAccessException])) {
            return $false
        }
        throw
    }
}

function Invoke-SelfElevate {
    param(
        [string]$TargetScriptPath,
        [string]$ResolvedGameDir,
        [System.Collections.IDictionary]$BoundParameters,
        [int]$WidthValue,
        [int]$HeightValue,
        [int]$MaxFpsValue,
        [bool]$SkipDxvkFlag,
        [bool]$SkipWidescreenFlag,
        [bool]$InstallKoreanFlag,
        [bool]$PretendardFlag,
        [bool]$ReShadeFlag,
        [bool]$UpscaleUiFlag,
        [bool]$SkipDesktopUpdaterFlag,
        [bool]$RestoreFlag
    )

    if ([string]::IsNullOrWhiteSpace($TargetScriptPath)) {
        throw "스크립트 경로를 확인할 수 없어 관리자 권한으로 재실행할 수 없습니다."
    }

    $argList = New-Object System.Collections.Generic.List[string]
    $argList.Add("-NoProfile")
    $argList.Add("-ExecutionPolicy")
    $argList.Add("Bypass")
    $argList.Add("-NoExit")
    $argList.Add("-File")
    $argList.Add('"' + $TargetScriptPath + '"')

    $dirToPass = if ($BoundParameters.Contains("GameDir") -and -not [string]::IsNullOrWhiteSpace([string]$BoundParameters["GameDir"])) {
        [string]$BoundParameters["GameDir"]
    }
    else {
        $ResolvedGameDir
    }

    if (-not [string]::IsNullOrWhiteSpace($dirToPass)) {
        $safeDir = $dirToPass.Trim().Trim('"').TrimEnd('\')
        if ($safeDir -match '^[A-Za-z]:$') {
            $safeDir += '\.'
        }
        $argList.Add("-GameDir")
        $argList.Add('"' + $safeDir + '"')
    }

    if ($BoundParameters.Contains("Width")) {
        $argList.Add("-Width")
        $argList.Add([string]$WidthValue)
    }
    if ($BoundParameters.Contains("Height")) {
        $argList.Add("-Height")
        $argList.Add([string]$HeightValue)
    }
    if ($BoundParameters.Contains("MaxFps")) {
        $argList.Add("-MaxFps")
        $argList.Add([string]$MaxFpsValue)
    }
    if ($BoundParameters.Contains("SkipDxvk") -and $SkipDxvkFlag) {
        $argList.Add("-SkipDxvk")
    }
    if ($BoundParameters.Contains("SkipWidescreenPatch") -and $SkipWidescreenFlag) {
        $argList.Add("-SkipWidescreenPatch")
    }
    if ($BoundParameters.Contains("InstallKoreanPatch") -and $InstallKoreanFlag) {
        $argList.Add("-InstallKoreanPatch")
    }
    if ($BoundParameters.Contains("Pretendard") -and $PretendardFlag) {
        $argList.Add("-Pretendard")
    }
    if ($BoundParameters.Contains("ReShade") -and $ReShadeFlag) {
        $argList.Add("-ReShade")
    }
    if ($BoundParameters.Contains("UpscaleUi") -and $UpscaleUiFlag) {
        $argList.Add("-UpscaleUi")
    }
    if ($BoundParameters.Contains("SkipDesktopUpdater") -and $SkipDesktopUpdaterFlag) {
        $argList.Add("-SkipDesktopUpdater")
    }
    if ($BoundParameters.Contains("Restore") -and $RestoreFlag) {
        $argList.Add("-Restore")
    }

    Write-Host "[안내] 필요한 쓰기·레지스트리 권한을 위해 관리자 권한으로 다시 실행합니다..." -ForegroundColor Cyan
    Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList.ToArray() | Out-Null
}

function Clear-ReadOnlyAttribute {
    param([string]$FilePath)

    if (Test-Path -LiteralPath $FilePath -PathType Leaf) {
        $item = Get-Item -LiteralPath $FilePath -ErrorAction SilentlyContinue
        if ($null -ne $item -and $item.IsReadOnly) {
            $item.IsReadOnly = $false
        }
    }
}

function Invoke-RestoreMode {
    param(
        [string]$TargetGameDir,
        [string]$ZtExePath
    )

    Write-Host ""
    Write-Host "=== 주타이쿤 2 설정 및 패치 복원(-Restore) 시작 ===" -ForegroundColor Cyan

    # 1. zt.exe.bak -> zt.exe 복원
    $ztExeBak = Join-Path $TargetGameDir "zt.exe.bak"
    if (Test-Path -LiteralPath $ztExeBak -PathType Leaf) {
        Clear-ReadOnlyAttribute -FilePath $ZtExePath
        Move-Item -LiteralPath $ztExeBak -Destination $ZtExePath -Force
        Write-Host "[복원] zt.exe.bak 파일로 zt.exe를 복원했습니다." -ForegroundColor Green
    }
    else {
        Write-Host "[건너뜀] zt.exe.bak 백업 파일이 없어 실행 파일 복원을 건너뜁니다." -ForegroundColor Yellow
    }

    # 2. %APPDATA%\Microsoft Games\Zoo Tycoon 2\*\options.xml.bak -> options.xml 복원
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        $zt2ProfileRoot = Join-Path $env:APPDATA "Microsoft Games\Zoo Tycoon 2"
        if (Test-Path -LiteralPath $zt2ProfileRoot -PathType Container) {
            $profileDirs = @(Get-ChildItem -LiteralPath $zt2ProfileRoot -Directory -ErrorAction SilentlyContinue)
            $restoredOptionsCount = 0
            foreach ($profileDir in $profileDirs) {
                $optBakMatches = @(Get-ChildItem -LiteralPath $profileDir.FullName -Filter "options.xml.bak" -File -ErrorAction SilentlyContinue)
                foreach ($optBak in $optBakMatches) {
                    $optDest = Join-Path $profileDir.FullName "options.xml"
                    Clear-ReadOnlyAttribute -FilePath $optDest
                    Move-Item -LiteralPath $optBak.FullName -Destination $optDest -Force
                    $restoredOptionsCount++
                    Write-Host "[복원] 프로필 '$($profileDir.Name)'의 options.xml을 복원했습니다." -ForegroundColor Green
                }
            }
            if ($restoredOptionsCount -eq 0) {
                Write-Host "[건너뜀] options.xml.bak 백업 파일을 찾지 못했습니다." -ForegroundColor Yellow
            }
        }
        else {
            Write-Host "[건너뜀] 프로필 폴더가 존재하지 않아 options.xml 복원을 건너뜁니다." -ForegroundColor Yellow
        }
    }

    # 3. 관리 중인 dxvk.conf 및 d3d9.dll 정리
    $dxvkConfPath = Join-Path $TargetGameDir "dxvk.conf"
    $d3d9Path = Join-Path $TargetGameDir "d3d9.dll"
    $d3d9BakPath = Join-Path $TargetGameDir "d3d9.dll.bak"

    if (Test-Path -LiteralPath $dxvkConfPath -PathType Leaf) {
        $confContent = [System.IO.File]::ReadAllText($dxvkConfPath, [System.Text.Encoding]::UTF8)
        if ($null -ne $confContent -and $confContent.Contains("# Managed by ZT2-ModernPC-Optimizer")) {
            Clear-ReadOnlyAttribute -FilePath $dxvkConfPath
            Remove-Item -LiteralPath $dxvkConfPath -Force
            Write-Host "[복원] dxvk.conf를 삭제했습니다." -ForegroundColor Green

            if (Test-Path -LiteralPath $d3d9Path -PathType Leaf) {
                Clear-ReadOnlyAttribute -FilePath $d3d9Path
                Remove-Item -LiteralPath $d3d9Path -Force
                Write-Host "[복원] DXVK d3d9.dll을 삭제했습니다." -ForegroundColor Green
            }

            if (Test-Path -LiteralPath $d3d9BakPath -PathType Leaf) {
                Clear-ReadOnlyAttribute -FilePath $d3d9Path
                Move-Item -LiteralPath $d3d9BakPath -Destination $d3d9Path -Force
                Write-Host "[복원] 기존 d3d9.dll.bak을 d3d9.dll로 복원했습니다." -ForegroundColor Green
            }
        }
        else {
            Write-Host "[보존] dxvk.conf가 본 도구에서 생성된 파일이 아니므로 d3d9.dll과 함께 보존합니다." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "[건너뜀] dxvk.conf 파일이 없어 DXVK 제거를 건너뜁니다." -ForegroundColor Yellow
    }

    # 4. High-DPI 호환성 레지스트리 항목 제거
    $layersPath = "HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers"
    if (Test-Path -LiteralPath $layersPath) {
        $layersKey = Get-Item -LiteralPath $layersPath -ErrorAction SilentlyContinue
        if ($null -ne $layersKey -and ($layersKey.Property -contains $ZtExePath)) {
            Remove-ItemProperty -LiteralPath $layersPath -Name $ZtExePath -ErrorAction Stop
            Write-Host "[복원] High-DPI 레지스트리 설정을 제거했습니다." -ForegroundColor Green
        }
        else {
            Write-Host "[건너뜀] 등록된 High-DPI 레지스트리 항목이 없습니다." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "[건너뜀] AppCompatFlags\Layers 키가 없어 High-DPI 제거를 건너뜁니다." -ForegroundColor Yellow
    }

    # 5. 고성능 GPU 우선 지정 레지스트리 항목 제거
    $gpuPrefPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
    if (Test-Path -LiteralPath $gpuPrefPath) {
        $gpuPrefKey = Get-Item -LiteralPath $gpuPrefPath -ErrorAction SilentlyContinue
        if ($null -ne $gpuPrefKey -and ($gpuPrefKey.Property -contains $ZtExePath)) {
            Remove-ItemProperty -LiteralPath $gpuPrefPath -Name $ZtExePath -ErrorAction Stop
            Write-Host "[복원] Windows 고성능 GPU 우선 지정 설정을 제거했습니다." -ForegroundColor Green
        }
        else {
            Write-Host "[건너뜀] 등록된 고성능 GPU 레지스트리 항목이 없습니다." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "[건너뜀] DirectX\UserGpuPreferences 키가 없어 GPU 우선 지정 제거를 건너뜁니다." -ForegroundColor Yellow
    }

    # 6. zWidescreen 카메라 호환 브리지 및 로컬 HD UI 팩 제거
    $wsCompatPath = Join-Path $TargetGameDir "ZZZZZZZZ_WidescreenCamCompat.z2f"
    if (Test-Path -LiteralPath $wsCompatPath -PathType Leaf) {
        Clear-ReadOnlyAttribute -FilePath $wsCompatPath
        Remove-Item -LiteralPath $wsCompatPath -Force
        Write-Host "[복원] ZZZZZZZZ_WidescreenCamCompat.z2f를 삭제했습니다." -ForegroundColor Green
    }

    $localHdUiPath = Join-Path $TargetGameDir "ZZZZZZZZ_LocalHD_UI.z2f"
    if (Test-Path -LiteralPath $localHdUiPath -PathType Leaf) {
        Clear-ReadOnlyAttribute -FilePath $localHdUiPath
        Remove-Item -LiteralPath $localHdUiPath -Force
        Write-Host "[복원] ZZZZZZZZ_LocalHD_UI.z2f를 삭제했습니다." -ForegroundColor Green
    }

    # 7. 관리 중인 ReShade(SMAA) 설정 및 셰이더 제거 (타 게임 영향 없도록 게임 폴더 파일만 정리)
    $reshadeIniPath = Join-Path $TargetGameDir "ReShade.ini"
    if (Test-Path -LiteralPath $reshadeIniPath -PathType Leaf) {
        $rsContent = [System.IO.File]::ReadAllText($reshadeIniPath, [System.Text.Encoding]::UTF8)
        if ($null -ne $rsContent -and $rsContent.Contains("; Managed by ZT2-ModernPC-Optimizer")) {
            foreach ($rsFile in @("ReShade.ini", "ReShadePreset.ini", "ReShade.log")) {
                $rsTarget = Join-Path $TargetGameDir $rsFile
                if (Test-Path -LiteralPath $rsTarget -PathType Leaf) {
                    Clear-ReadOnlyAttribute -FilePath $rsTarget
                    Remove-Item -LiteralPath $rsTarget -Force -ErrorAction SilentlyContinue
                }
            }
            $rsShadersDir = Join-Path $TargetGameDir "reshade-shaders"
            if (Test-Path -LiteralPath $rsShadersDir -PathType Container) {
                Remove-Item -LiteralPath $rsShadersDir -Recurse -Force -ErrorAction SilentlyContinue
            }
            Write-Host "[복원] 게임 폴더의 ReShade(SMAA) 설정 및 셰이더를 삭제했습니다." -ForegroundColor Green
        }
        else {
            Write-Host "[보존] ReShade.ini가 본 도구에서 생성된 파일이 아니므로 보존합니다." -ForegroundColor Yellow
        }
    }

    # 8. 원클릭 업데이터 배치 및 바탕화면 바로가기 제거
    $batPath = Join-Path $TargetGameDir "ZT2-OneClick-Update.bat"
    if (Test-Path -LiteralPath $batPath -PathType Leaf) {
        Clear-ReadOnlyAttribute -FilePath $batPath
        Remove-Item -LiteralPath $batPath -Force -ErrorAction SilentlyContinue
        Write-Host "[복원] ZT2-OneClick-Update.bat을 삭제했습니다." -ForegroundColor Green
    }
    try {
        $desktopDir = [Environment]::GetFolderPath("Desktop")
        if (-not [string]::IsNullOrWhiteSpace($desktopDir)) {
            $lnkPath = Join-Path $desktopDir "ZT2 최신 패치 적용.lnk"
            if (Test-Path -LiteralPath $lnkPath -PathType Leaf) {
                Remove-Item -LiteralPath $lnkPath -Force -ErrorAction SilentlyContinue
                Write-Host "[복원] 바탕화면 원클릭 업데이트 바로가기를 삭제했습니다." -ForegroundColor Green
            }
        }
    }
    catch {
        # 바탕화면 경로 조회 실패 시 무시
    }

    Write-Host "=== 복원 작업이 완료되었습니다. ===" -ForegroundColor Cyan
}

function Update-ZtExePatches {
    param(
        [string]$ZtExePath,
        [bool]$SkipWidescreen
    )

    $ztExeDir = Split-Path -Parent $ZtExePath
    $ztExeBak = Join-Path $ztExeDir "zt.exe.bak"

    if (-not (Test-Path -LiteralPath $ztExeBak -PathType Leaf)) {
        Copy-Item -LiteralPath $ZtExePath -Destination $ztExeBak -Force
        Write-Host "[백업] 원본 zt.exe를 zt.exe.bak으로 백업했습니다." -ForegroundColor Gray
    }

    Clear-ReadOnlyAttribute -FilePath $ZtExePath
    [byte[]]$bytes = [System.IO.File]::ReadAllBytes($ZtExePath)
    $exeModified = $false

    # Step 4: 4GB Large Address Aware PE 헤더 패치
    $peValid = $false
    if ($bytes.Length -ge 0x40) {
        $dosSig = [BitConverter]::ToUInt16($bytes, 0)
        if ($dosSig -eq 0x5A4D) {
            $eLfanew = [BitConverter]::ToInt32($bytes, 0x3C)
            if ($eLfanew -gt 0 -and ($eLfanew + 24) -le $bytes.Length) {
                $peSig = [BitConverter]::ToUInt32($bytes, $eLfanew)
                if ($peSig -eq 0x00004550) {
                    $peValid = $true
                    $charOffset = $eLfanew + 22
                    $characteristics = [BitConverter]::ToUInt16($bytes, $charOffset)
                    if (($characteristics -band 0x0020) -ne 0) {
                        Write-Host "[유지] 4GB Large Address Aware가 이미 적용되어 있습니다." -ForegroundColor Gray
                    }
                    else {
                        $newCharacteristics = [uint16]($characteristics -bor 0x0020)
                        $charBytes = [BitConverter]::GetBytes($newCharacteristics)
                        $bytes[$charOffset] = $charBytes[0]
                        $bytes[$charOffset + 1] = $charBytes[1]
                        $exeModified = $true
                        Write-Host ("[완료] 4GB Large Address Aware를 적용했습니다 (0x{0:X4} -> 0x{1:X4})." -f $characteristics, $newCharacteristics) -ForegroundColor Green
                    }
                }
            }
        }
    }

    if (-not $peValid) {
        Write-Host "[경고] zt.exe의 PE 헤더 검증에 실패해 4GB 패치를 건너뜁니다." -ForegroundColor Yellow
    }

    # Step 5: 16:9 / 21:9 네이티브 와이드스크린 비율 제한 해제 패치
    if ($SkipWidescreen) {
        Write-Host "[건너뜀] -SkipWidescreenPatch 지정으로 와이드스크린 비율 패치를 건너뜁니다." -ForegroundColor Yellow
    }
    else {
        $unpatchedOffsets = New-Object System.Collections.Generic.List[int]
        $patchedOffsets = New-Object System.Collections.Generic.List[int]

        if ($bytes.Length -ge 5) {
            $searchStart = 3
            $limit = $bytes.Length - 1
            while ($searchStart -lt $limit) {
                $idx = [Array]::IndexOf($bytes, [byte]0xFB, [int]$searchStart)
                if ($idx -lt 0 -or $idx -ge $limit) {
                    break
                }
                if ($idx -ge 3 -and
                    $bytes[$idx - 3] -eq 0x40 -and
                    $bytes[$idx - 2] -eq 0x33 -and
                    $bytes[$idx - 1] -eq 0x33) {
                    if ($bytes[$idx + 1] -eq 0x3F) {
                        $unpatchedOffsets.Add($idx - 3)
                    }
                    elseif ($bytes[$idx + 1] -eq 0x4F) {
                        $patchedOffsets.Add($idx - 3)
                    }
                }
                $searchStart = $idx + 1
            }
        }

        if ($unpatchedOffsets.Count -eq 1) {
            $patchOffset = $unpatchedOffsets[0]
            $bytes[$patchOffset + 4] = 0x4F
            $exeModified = $true
            Write-Host ("[완료] 16:9 / 21:9 와이드스크린 비율 제한 해제 패치를 적용했습니다 (오프셋: 0x{0:X})." -f $patchOffset) -ForegroundColor Green
        }
        elseif ($unpatchedOffsets.Count -eq 0 -and $patchedOffsets.Count -ge 1) {
            Write-Host ("[유지] 와이드스크린 비율 제한 해제 패치가 이미 적용되어 있습니다 (오프셋: 0x{0:X})." -f $patchedOffsets[0]) -ForegroundColor Gray
        }
        else {
            Write-Host ("[경고] 와이드스크린 비율 시퀀스 매치 수({0}곳)가 안전 기준(정확히 1곳)과 달라 건너뜁니다." -f $unpatchedOffsets.Count) -ForegroundColor Yellow
        }
    }

    if ($exeModified) {
        $ztExeTmp = Join-Path $ztExeDir "zt.exe.tmp"
        try {
            [System.IO.File]::WriteAllBytes($ztExeTmp, $bytes)
            Move-Item -LiteralPath $ztExeTmp -Destination $ZtExePath -Force
        }
        finally {
            if (Test-Path -LiteralPath $ztExeTmp -PathType Leaf) {
                Remove-Item -LiteralPath $ztExeTmp -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

function Set-HighDpiCompatibility {
    param([string]$ZtExePath)

    $layersPath = "HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers"
    if (-not (Test-Path -LiteralPath $layersPath)) {
        New-Item -Path $layersPath | Out-Null
    }

    Set-ItemProperty -LiteralPath $layersPath -Name $ZtExePath -Value "~ HIGHDPIAWARE" -Type String -ErrorAction Stop
    Write-Host "[완료] Windows High-DPI 스케일링 보정(~ HIGHDPIAWARE)을 등록했습니다." -ForegroundColor Green
}

function Set-HighPerformanceGpuPreference {
    param([string]$ZtExePath)

    $gpuPrefPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
    if (-not (Test-Path -LiteralPath $gpuPrefPath)) {
        New-Item -Path $gpuPrefPath -Force | Out-Null
    }

    Set-ItemProperty -LiteralPath $gpuPrefPath -Name $ZtExePath -Value "GpuPreference=2;" -Type String -ErrorAction Stop
    Write-Host "[완료] Windows 고성능 외장 GPU 우선 실행(GpuPreference=2)을 등록했습니다." -ForegroundColor Green
}

function Get-MonitorResolution {
    # 1순위: C# P/Invoke GetDC(0) + GetDeviceCaps(DESKTOPHORZRES / DESKTOPVERTRES)
    try {
        if (-not ([System.Management.Automation.PSTypeName]"ZT2DisplayHelper").Type) {
            $csharpSource = @'
using System;
using System.Runtime.InteropServices;

public static class ZT2DisplayHelper {
    [DllImport("user32.dll")]
    private static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll")]
    private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("gdi32.dll")]
    private static extern int GetDeviceCaps(IntPtr hdc, int nIndex);

    public static int[] GetPrimaryPhysicalResolution() {
        IntPtr hdc = GetDC(IntPtr.Zero);
        if (hdc == IntPtr.Zero) {
            return new int[] { 0, 0 };
        }
        try {
            int width = GetDeviceCaps(hdc, 118);
            int height = GetDeviceCaps(hdc, 117);
            return new int[] { width, height };
        }
        finally {
            ReleaseDC(IntPtr.Zero, hdc);
        }
    }
}
'@
            Add-Type -TypeDefinition $csharpSource -Language CSharp -ErrorAction Stop
        }

        $res = [ZT2DisplayHelper]::GetPrimaryPhysicalResolution()
        if ($null -ne $res -and $res.Length -ge 2 -and $res[0] -gt 0 -and $res[1] -gt 0) {
            return @{
                Width = [int]$res[0]
                Height = [int]$res[1]
                Source = "Win32 GetDeviceCaps"
            }
        }
    }
    catch {
        Write-Host "[참고] P/Invoke 해상도 감지에 실패해 WMI/CIM 조회로 전환합니다." -ForegroundColor Gray
    }

    # 2순위: Win32_VideoController
    try {
        $controllers = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop |
            Where-Object {
                $null -ne $_.CurrentHorizontalResolution -and
                $null -ne $_.CurrentVerticalResolution -and
                [int]$_.CurrentHorizontalResolution -gt 0 -and
                [int]$_.CurrentVerticalResolution -gt 0
            })

        if ($controllers.Count -gt 0) {
            $primary = $controllers[0]
            return @{
                Width = [int]$primary.CurrentHorizontalResolution
                Height = [int]$primary.CurrentVerticalResolution
                Source = "Win32_VideoController"
            }
        }
    }
    catch {
        Write-Host "[참고] Win32_VideoController 조회에 실패해 기본 해상도로 대체합니다." -ForegroundColor Gray
    }

    # 3순위: 기본값 3840x2160 (4K)
    return @{
        Width = 3840
        Height = 2160
        Source = "기본값(4K)"
    }
}

function Get-RecommendedGameResolution {
    param(
        [int]$PhysicalWidth,
        [int]$PhysicalHeight
    )

    $safeWidth = if ($PhysicalWidth -gt 0) { $PhysicalWidth } else { 3840 }
    $safeHeight = if ($PhysicalHeight -gt 0) { $PhysicalHeight } else { 2160 }

    return @{
        Width = $safeWidth
        Height = $safeHeight
        Adjusted = $false
    }
}

function Update-OptionsXmlProfiles {
    param(
        [int]$ScreenWidth,
        [int]$ScreenHeight
    )

    if ([string]::IsNullOrWhiteSpace($env:APPDATA)) {
        Write-Host "[경고] APPDATA 환경 변수를 찾을 수 없어 options.xml 설정을 건너뜁니다." -ForegroundColor Yellow
        return
    }

    $zt2ProfileRoot = Join-Path $env:APPDATA "Microsoft Games\Zoo Tycoon 2"
    if (-not (Test-Path -LiteralPath $zt2ProfileRoot -PathType Container)) {
        Write-Host "[안내] 프로필 폴더($zt2ProfileRoot)가 아직 없습니다. 게임을 1회 실행한 뒤 다시 실행하면 options.xml이 자동 설정됩니다." -ForegroundColor Yellow
        return
    }

    $profileDirs = @(Get-ChildItem -LiteralPath $zt2ProfileRoot -Directory -ErrorAction SilentlyContinue)
    $updatedCount = 0

    $graphicsAttributes = [ordered]@{
        "graphicsDetail" = "high"
        "screenWidth" = [string]$ScreenWidth
        "screenHeight" = [string]$ScreenHeight
        "screenDepth" = "32"
        "antiAliasing" = "true"
    }

    $detailAttributes = [ordered]@{
        "shadowsOn" = "true"
        "terrainDetail" = "true"
        "ambientsOn" = "true"
        "skyboxQuality" = "2"
        "physAnimOn" = "true"
        "propAttachOn" = "true"
        "textureReplaceOn" = "true"
        "environmentDetail" = "2"
        "lightingDetail" = "2"
        "shadowDetail" = "3"
        "specularEffects" = "1"
        "terrainResolution" = "2"
        "terrainTextureSize" = "2"
        "waterDetail" = "3"
        "detailObjects" = "2"
        "objectDetail" = "2"
        "objectTextureDetail" = "2"
        "animationDetail" = "2"
        "viewDistance" = "2"
        "maxOverheadZoom" = "2"
        "screenDetail" = "1"
        "uiTextTextures" = "1"
        "shaderDetail" = "2"
    }

    foreach ($profileDir in $profileDirs) {
        $optionFiles = @(Get-ChildItem -LiteralPath $profileDir.FullName -Filter "options.xml" -File -ErrorAction SilentlyContinue)
        foreach ($optionFile in $optionFiles) {
            $optPath = $optionFile.FullName
            $optBakPath = $optPath + ".bak"

            if (-not (Test-Path -LiteralPath $optBakPath -PathType Leaf)) {
                Copy-Item -LiteralPath $optPath -Destination $optBakPath -Force
            }

            Clear-ReadOnlyAttribute -FilePath $optPath

            try {
                $xmlDoc = New-Object System.Xml.XmlDocument
                $xmlDoc.PreserveWhitespace = $false
                $readStream = [System.IO.File]::OpenRead($optPath)
                try {
                    $xmlDoc.Load($readStream)
                }
                finally {
                    $readStream.Dispose()
                }

                if ($null -eq $xmlDoc.DocumentElement) {
                    Write-Host "[경고] 프로필 '$($profileDir.Name)'의 options.xml 루트 노드가 비어 있어 건너뜁니다." -ForegroundColor Yellow
                    continue
                }

                $graphicsNode = $xmlDoc.DocumentElement.SelectSingleNode("Graphics")
                if ($null -eq $graphicsNode) {
                    $graphicsNode = $xmlDoc.CreateElement("Graphics")
                    $xmlDoc.DocumentElement.AppendChild($graphicsNode) | Out-Null
                }

                # 이전 버전이 <Graphics>에 잘못 기록한 세부 슬라이더 속성 정리
                foreach ($detailKey in (@($detailAttributes.Keys) + @("uiTextShadows"))) {
                    if ($graphicsNode.HasAttribute($detailKey)) {
                        $graphicsNode.RemoveAttribute($detailKey)
                    }
                }
                foreach ($key in $graphicsAttributes.Keys) {
                    $graphicsNode.SetAttribute($key, $graphicsAttributes[$key])
                }

                $attributesNode = $xmlDoc.DocumentElement.SelectSingleNode("Attributes")
                if ($null -eq $attributesNode) {
                    $attributesNode = $xmlDoc.CreateElement("Attributes")
                    $xmlDoc.DocumentElement.AppendChild($attributesNode) | Out-Null
                }

                foreach ($detailKey in $detailAttributes.Keys) {
                    $attributesNode.SetAttribute($detailKey, $detailAttributes[$detailKey])
                }
                if (-not $attributesNode.HasAttribute("uiTextShadows")) {
                    $attributesNode.SetAttribute("uiTextShadows", "0")
                }

                $writerSettings = New-Object System.Xml.XmlWriterSettings
                $writerSettings.Encoding = New-Object System.Text.UTF8Encoding($false)
                $writerSettings.Indent = $true
                $writerSettings.IndentChars = "   "
                $writerSettings.NewLineChars = "`r`n"
                $hasDecl = ($null -ne $xmlDoc.FirstChild -and $xmlDoc.FirstChild.NodeType -eq [System.Xml.XmlNodeType]::XmlDeclaration)
                $writerSettings.OmitXmlDeclaration = (-not $hasDecl)

                $optTmpPath = $optPath + ".tmp"
                try {
                    $writer = [System.Xml.XmlWriter]::Create($optTmpPath, $writerSettings)
                    try {
                        $xmlDoc.Save($writer)
                    }
                    finally {
                        $writer.Dispose()
                    }
                    Move-Item -LiteralPath $optTmpPath -Destination $optPath -Force
                    $updatedCount++
                    Write-Host "[완료] 프로필 '$($profileDir.Name)'의 options.xml을 ${ScreenWidth}x${ScreenHeight} 최고 화질로 설정했습니다." -ForegroundColor Green
                }
                finally {
                    if (Test-Path -LiteralPath $optTmpPath -PathType Leaf) {
                        Remove-Item -LiteralPath $optTmpPath -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            catch {
                Write-Host "[경고] 프로필 '$($profileDir.Name)'의 options.xml 처리 중 오류가 발생했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
    }

    if ($updatedCount -eq 0) {
        Write-Host "[안내] 수정할 options.xml 프로필 파일을 찾지 못했습니다. 게임을 1회 실행 후 다시 시도해 주세요." -ForegroundColor Yellow
    }
}

function Install-Dxvk {
    param(
        [string]$TargetGameDir,
        [int]$TargetMaxFps
    )

    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("zt2_dxvk_" + [Guid]::NewGuid().ToString("N"))
    $prevProgress = $ProgressPreference

    try {
        $ProgressPreference = "SilentlyContinue"
        $headers = @{
            "User-Agent" = "ZT2-ModernPC-Optimizer"
            "Accept" = "application/vnd.github+json"
        }

        Write-Host "[진행] 최신 DXVK 릴리즈 정보를 조회하고 있습니다..." -ForegroundColor Cyan
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/doitsujin/dxvk/releases/latest" -Headers $headers -TimeoutSec 30 -ErrorAction Stop

        if ($null -eq $release -or $null -eq $release.assets) {
            throw "DXVK 릴리즈 자산 목록을 가져오지 못했습니다."
        }

        $asset = $release.assets |
            Where-Object { $_.name -match '^dxvk-[0-9].*\.tar\.gz$' } |
            Select-Object -First 1

        if ($null -eq $asset) {
            $asset = $release.assets |
                Where-Object { $_.name -like "dxvk-*.tar.gz" -and $_.name -notlike "*native*" } |
                Select-Object -First 1
        }

        if ($null -eq $asset) {
            throw "DXVK 릴리즈에서 dxvk-*.tar.gz 파일을 찾지 못했습니다."
        }

        $tarCmd = Get-Command "tar.exe" -ErrorAction SilentlyContinue
        if ($null -eq $tarCmd) {
            $fallbackTar = Join-Path $env:SystemRoot "System32\tar.exe"
            if (Test-Path -LiteralPath $fallbackTar -PathType Leaf) {
                $tarExe = $fallbackTar
            }
            else {
                throw "Windows 내장 tar.exe를 찾을 수 없어 압축을 해제할 수 없습니다."
            }
        }
        else {
            $tarExe = $tarCmd.Source
        }

        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        $tarPath = Join-Path $tempDir $asset.name
        $extractDir = Join-Path $tempDir "extracted"
        New-Item -ItemType Directory -Path $extractDir -Force | Out-Null

        Write-Host "[진행] DXVK 다운로드 중: $($asset.name)" -ForegroundColor Cyan
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $tarPath -Headers @{ "User-Agent" = "ZT2-ModernPC-Optimizer" } -TimeoutSec 120 -UseBasicParsing -ErrorAction Stop

        & $tarExe -xzf $tarPath -C $extractDir
        if ($LASTEXITCODE -ne 0) {
            throw "tar.exe 압축 해제 실패 (종료 코드: $LASTEXITCODE)"
        }

        $x32Dll = Get-ChildItem -LiteralPath $extractDir -Recurse -Filter "d3d9.dll" -File -ErrorAction Stop |
            Where-Object { $_.Directory.Name -eq "x32" } |
            Select-Object -First 1

        if ($null -eq $x32Dll) {
            throw "DXVK 압축 해제 결과에서 32비트(x32\d3d9.dll) 파일을 찾지 못했습니다."
        }

        $d3d9Dest = Join-Path $TargetGameDir "d3d9.dll"
        $d3d9Bak = Join-Path $TargetGameDir "d3d9.dll.bak"
        $dxvkConfPath = Join-Path $TargetGameDir "dxvk.conf"

        $managedByOptimizer = $false
        if (Test-Path -LiteralPath $dxvkConfPath -PathType Leaf) {
            $existingConf = [System.IO.File]::ReadAllText($dxvkConfPath, [System.Text.Encoding]::UTF8)
            if ($null -ne $existingConf -and $existingConf.Contains("# Managed by ZT2-ModernPC-Optimizer")) {
                $managedByOptimizer = $true
            }
        }

        if ((Test-Path -LiteralPath $d3d9Dest -PathType Leaf) -and (-not $managedByOptimizer)) {
            $isExistingDxvk = $false
            try {
                $verInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($d3d9Dest)
                if (($null -ne $verInfo.ProductName -and $verInfo.ProductName -match '(?i)DXVK') -or
                    ($null -ne $verInfo.FileDescription -and $verInfo.FileDescription -match '(?i)DXVK')) {
                    $isExistingDxvk = $true
                }
            }
            catch {
                $isExistingDxvk = $false
            }

            if ((-not $isExistingDxvk) -and (-not (Test-Path -LiteralPath $d3d9Bak -PathType Leaf))) {
                Copy-Item -LiteralPath $d3d9Dest -Destination $d3d9Bak -Force
                Write-Host "[백업] 기존 non-DXVK d3d9.dll을 d3d9.dll.bak으로 백업했습니다." -ForegroundColor Gray
            }
        }

        Clear-ReadOnlyAttribute -FilePath $d3d9Dest
        Copy-Item -LiteralPath $x32Dll.FullName -Destination $d3d9Dest -Force

        $dxvkConfLines = @(
            "# Managed by ZT2-ModernPC-Optimizer",
            "d3d9.maxAvailableMemory = 2048",
            "d3d9.memoryTrackTest = True",
            "d3d9.maxFrameRate = $TargetMaxFps",
            "d3d9.presentInterval = 1",
            "d3d9.samplerAnisotropy = 16",
            "d3d9.forceSampleRateShading = True"
        )
        $dxvkConfContent = ($dxvkConfLines -join "`r`n") + "`r`n"

        Clear-ReadOnlyAttribute -FilePath $dxvkConfPath
        [System.IO.File]::WriteAllText($dxvkConfPath, $dxvkConfContent, (New-Object System.Text.UTF8Encoding($false)))

        Write-Host "[완료] DXVK ($($release.tag_name), x32\d3d9.dll) 및 dxvk.conf(최대 ${TargetMaxFps} FPS, AF 16x, SampleRateShading)를 설치했습니다." -ForegroundColor Green
    }
    catch {
        Write-Host "[경고] DXVK 자동 설치에 실패했습니다(오프라인이거나 GitHub API 응답 오류일 수 있습니다): $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "       DXVK 설치만 건너뛰고 나머지 최적화 작업을 계속 진행합니다." -ForegroundColor Yellow
    }
    finally {
        $ProgressPreference = $prevProgress
        if (Test-Path -LiteralPath $tempDir -PathType Container) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Install-PretendardFonts {
    $fontSpecs = @(
        @{
            FileName = "Pretendard-Regular.ttf"
            RegName = "Pretendard (TrueType)"
            RawUrl = "https://raw.githubusercontent.com/orioncactus/pretendard/main/packages/pretendard/dist/public/static/alternative/Pretendard-Regular.ttf"
        },
        @{
            FileName = "Pretendard-Bold.ttf"
            RegName = "Pretendard Bold (TrueType)"
            RawUrl = "https://raw.githubusercontent.com/orioncactus/pretendard/main/packages/pretendard/dist/public/static/alternative/Pretendard-Bold.ttf"
        }
    )

    $isAdmin = Test-IsAdministrator
    $systemFontsDir = Join-Path $env:WINDIR "Fonts"
    $userFontsDir = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA "Microsoft\Windows\Fonts"
    }
    else {
        ""
    }
    $targetFontsDir = if ($isAdmin) { $systemFontsDir } else { $userFontsDir }
    $targetRegPath = if ($isAdmin) {
        "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
    }
    else {
        "HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
    }

    $missingSpecs = New-Object System.Collections.Generic.List[hashtable]
    foreach ($spec in $fontSpecs) {
        $sysPath = Join-Path $systemFontsDir $spec.FileName
        $usrPath = if (-not [string]::IsNullOrWhiteSpace($userFontsDir)) { Join-Path $userFontsDir $spec.FileName } else { "" }
        $alreadyInstalled = (Test-Path -LiteralPath $sysPath -PathType Leaf) -or
            ((-not [string]::IsNullOrWhiteSpace($usrPath)) -and (Test-Path -LiteralPath $usrPath -PathType Leaf))
        if ($alreadyInstalled) {
            Write-Host "[유지] $($spec.FileName) 글꼴이 이미 설치되어 있습니다." -ForegroundColor Gray
        }
        else {
            $missingSpecs.Add($spec)
        }
    }

    if ($missingSpecs.Count -eq 0) {
        return $true
    }

    if ([string]::IsNullOrWhiteSpace($targetFontsDir)) {
        Write-Host "[경고] Windows 글꼴 폴더를 확인할 수 없어 Pretendard 자동 설치를 건너뜁니다." -ForegroundColor Yellow
        return $false
    }

    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("zt2_pretendard_" + [Guid]::NewGuid().ToString("N"))
    $prevProgress = $ProgressPreference

    try {
        $ProgressPreference = "SilentlyContinue"
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

        $downloadedPaths = @{}
        $needZipFallback = New-Object System.Collections.Generic.List[hashtable]

        foreach ($spec in $missingSpecs) {
            $tmpFont = Join-Path $tempDir $spec.FileName
            try {
                Write-Host "[진행] Pretendard 정적 TTF 다운로드 중: $($spec.FileName)" -ForegroundColor Cyan
                Invoke-WebRequest -Uri $spec.RawUrl -OutFile $tmpFont -Headers @{ "User-Agent" = "ZT2-ModernPC-Optimizer" } -TimeoutSec 120 -UseBasicParsing -ErrorAction Stop
                $hdr = [System.IO.File]::ReadAllBytes($tmpFont)
                if ($hdr.Length -gt 100000 -and $hdr[0] -eq 0x00 -and $hdr[1] -eq 0x01 -and $hdr[2] -eq 0x00 -and $hdr[3] -eq 0x00) {
                    $downloadedPaths[$spec.FileName] = $tmpFont
                }
                else {
                    $needZipFallback.Add($spec)
                }
            }
            catch {
                $needZipFallback.Add($spec)
            }
        }

        if ($needZipFallback.Count -gt 0) {
            Write-Host "[진행] orioncactus/pretendard 최신 릴리즈 압축 파일에서 정적 TTF를 추출합니다..." -ForegroundColor Cyan
            $headers = @{
                "User-Agent" = "ZT2-ModernPC-Optimizer"
                "Accept" = "application/vnd.github+json"
            }
            $release = Invoke-RestMethod -Uri "https://api.github.com/repos/orioncactus/pretendard/releases/latest" -Headers $headers -TimeoutSec 30 -ErrorAction Stop
            $zipAsset = $release.assets | Where-Object { $_.name -match '^Pretendard-[0-9].*\.zip$' } | Select-Object -First 1
            if ($null -eq $zipAsset) {
                throw "orioncactus/pretendard 릴리즈에서 Pretendard-*.zip을 찾지 못했습니다."
            }
            $zipPath = Join-Path $tempDir $zipAsset.name
            Invoke-WebRequest -Uri $zipAsset.browser_download_url -OutFile $zipPath -Headers @{ "User-Agent" = "ZT2-ModernPC-Optimizer" } -TimeoutSec 180 -UseBasicParsing -ErrorAction Stop

            Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            $archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
            try {
                foreach ($spec in $needZipFallback) {
                    $entry = $archive.Entries | Where-Object { $_.Name -ieq $spec.FileName } | Select-Object -First 1
                    if ($null -eq $entry) {
                        throw "릴리즈 압축 파일에서 $($spec.FileName)을 찾지 못했습니다."
                    }
                    $tmpFont = Join-Path $tempDir $spec.FileName
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $tmpFont, $true)
                    $downloadedPaths[$spec.FileName] = $tmpFont
                }
            }
            finally {
                $archive.Dispose()
            }
        }

        if (-not ([System.Management.Automation.PSTypeName]"ZT2FontHelper").Type) {
            $fontCsharp = @'
using System;
using System.Runtime.InteropServices;

public static class ZT2FontHelper {
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)]
    public static extern int AddFontResourceW(string lpszFilename);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SendMessageTimeoutW(
        IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam,
        uint fuFlags, uint uTimeout, out IntPtr lpdwResult);

    public static void BroadcastFontChange() {
        IntPtr result;
        SendMessageTimeoutW(new IntPtr(0xFFFF), 0x001D, IntPtr.Zero, IntPtr.Zero, 2, 1000, out result);
    }
}
'@
            Add-Type -TypeDefinition $fontCsharp -Language CSharp -ErrorAction SilentlyContinue
        }

        if (-not (Test-Path -LiteralPath $targetFontsDir -PathType Container)) {
            New-Item -ItemType Directory -Path $targetFontsDir -Force | Out-Null
        }
        if (-not (Test-Path -LiteralPath $targetRegPath)) {
            New-Item -Path $targetRegPath -Force | Out-Null
        }

        $installedAny = $false
        foreach ($spec in $missingSpecs) {
            $srcPath = $downloadedPaths[$spec.FileName]
            if ([string]::IsNullOrWhiteSpace($srcPath) -or (-not (Test-Path -LiteralPath $srcPath -PathType Leaf))) {
                throw "$($spec.FileName) 다운로드 파일을 찾지 못했습니다."
            }
            $destPath = Join-Path $targetFontsDir $spec.FileName
            Copy-Item -LiteralPath $srcPath -Destination $destPath -Force
            $regValue = if ($isAdmin) { $spec.FileName } else { $destPath }
            Set-ItemProperty -LiteralPath $targetRegPath -Name $spec.RegName -Value $regValue -Type String -ErrorAction Stop
            if (([System.Management.Automation.PSTypeName]"ZT2FontHelper").Type) {
                [ZT2FontHelper]::AddFontResourceW($destPath) | Out-Null
            }
            $installedAny = $true
            Write-Host "[완료] Windows 글꼴 설치 및 등록됨: $($spec.FileName)" -ForegroundColor Green
        }

        if ($installedAny -and ([System.Management.Automation.PSTypeName]"ZT2FontHelper").Type) {
            [ZT2FontHelper]::BroadcastFontChange()
        }
        return $true
    }
    catch {
        Write-Host "[경고] Pretendard 정적 TTF 자동 설치에 실패했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "       https://github.com/orioncactus/pretendard/releases 에서 정적 TTF(Regular/Bold)를 직접 설치해 주세요." -ForegroundColor Yellow
        return $false
    }
    finally {
        $ProgressPreference = $prevProgress
        if (Test-Path -LiteralPath $tempDir -PathType Container) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Install-KoreanPatchFiles {
    param(
        [string]$TargetGameDir,
        [bool]$ForcePretendard = $false
    )

    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("zt2_korlang_" + [Guid]::NewGuid().ToString("N"))
    $prevProgress = $ProgressPreference

    try {
        $ProgressPreference = "SilentlyContinue"
        $allZ2f = @(Get-ChildItem -LiteralPath $TargetGameDir -Filter "*.z2f" -File -ErrorAction SilentlyContinue)
        $existingKorlang = @($allZ2f | Where-Object { $_.Name -like "*Korlang*" })

        $usePretendard = $ForcePretendard
        if (-not $usePretendard) {
            foreach ($item in $existingKorlang) {
                if ($item.Name -like "*Pretendard*") {
                    $usePretendard = $true
                    break
                }
            }
        }

        $hasRadicalRemake = $false
        $hasBluePlanet = $false
        foreach ($z2f in $allZ2f) {
            $fname = $z2f.Name
            if (($fname -like "*Radical*Remake*") -or ($fname -clike "*RR*.z2f") -or ($fname -match '(?i)(?:^|[^a-z])rr(?:[^a-z]|\.z2f$)')) {
                $hasRadicalRemake = $true
            }
            if (($fname -like "*Blue*Planet*") -or ($fname -like "*Bleu*Planet*") -or ($fname -clike "*BP*.z2f") -or ($fname -match '(?i)(?:^|[^a-z])bp(?:[^a-z]|\.z2f$)')) {
                $hasBluePlanet = $true
            }
        }

        $completeKind = if ($usePretendard) { "Complete-Pretendard" } else { "Complete-Gulim" }
        $completePattern = "*$completeKind*.z2f"

        $headers = @{
            "User-Agent" = "ZT2-ModernPC-Optimizer"
            "Accept" = "application/vnd.github+json"
        }

        Write-Host "[진행] 최신 한국어 패치 릴리즈 정보를 조회하고 있습니다..." -ForegroundColor Cyan
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/dfjkcnusksnqi/ZT2KorLang/releases/latest" -Headers $headers -TimeoutSec 30 -ErrorAction Stop

        if ($null -eq $release -or $null -eq $release.assets) {
            throw "한국어 패치 릴리즈 자산 목록을 가져오지 못했습니다."
        }

        $assetsToDownload = New-Object System.Collections.Generic.List[object]

        $completeAsset = $release.assets | Where-Object { $_.name -like $completePattern } | Select-Object -First 1
        if ($null -eq $completeAsset) {
            throw "최신 릴리즈($($release.tag_name))에서 '$completeKind' 자산을 찾지 못했습니다."
        }
        $assetsToDownload.Add($completeAsset)

        $bugfixAsset = $release.assets | Where-Object { $_.name -like "*Addon-Bugfix-ModernPC*.z2f" } | Select-Object -First 1
        if ($null -ne $bugfixAsset) {
            $assetsToDownload.Add($bugfixAsset)
        }
        else {
            Write-Host "[참고] 최신 릴리즈에 Addon-Bugfix-ModernPC.z2f가 아직 없어 생략합니다." -ForegroundColor Yellow
        }

        if ($hasRadicalRemake) {
            $rrAsset = $release.assets | Where-Object { $_.name -like "*Addon-RR-Zoopedia*.z2f" } | Select-Object -First 1
            if ($null -ne $rrAsset) {
                $assetsToDownload.Add($rrAsset)
            }
            else {
                Write-Host "[참고] Radical Remake 감지됨 - 릴리즈에서 Addon-RR-Zoopedia.z2f를 찾지 못했습니다." -ForegroundColor Yellow
            }
        }

        if ($hasBluePlanet) {
            $bpAsset = $release.assets | Where-Object { $_.name -like "*Addon-BluePlanet-Zoopedia*.z2f" } | Select-Object -First 1
            if ($null -ne $bpAsset) {
                $assetsToDownload.Add($bpAsset)
            }
            else {
                Write-Host "[참고] Blue Planet 감지됨 - 릴리즈에서 Addon-BluePlanet-Zoopedia.z2f를 찾지 못했습니다." -ForegroundColor Yellow
            }
        }

        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        $downloadedFiles = New-Object System.Collections.Generic.List[string]

        foreach ($asset in $assetsToDownload) {
            $destTemp = Join-Path $tempDir $asset.name
            Write-Host "[진행] 다운로드 중: $($asset.name)" -ForegroundColor Cyan
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $destTemp -Headers @{ "User-Agent" = "ZT2-ModernPC-Optimizer" } -TimeoutSec 180 -UseBasicParsing -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $destTemp -PathType Leaf) -or (Get-Item -LiteralPath $destTemp).Length -le 0) {
                throw "다운로드한 파일이 비어 있습니다: $($asset.name)"
            }
            $downloadedFiles.Add($destTemp)
        }

        $backupDir = Join-Path $TargetGameDir "_backup_korlang"
        $oldFilesToBackup = @($allZ2f | Where-Object {
            ($_.Name -like "*Korlang*") -or ($_.Name -like "*Addon-Bugfix-ModernPC*.z2f")
        })

        if ($oldFilesToBackup.Count -gt 0) {
            if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) {
                New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            }
            foreach ($oldFile in $oldFilesToBackup) {
                $backupTarget = Join-Path $backupDir $oldFile.Name
                Clear-ReadOnlyAttribute -FilePath $oldFile.FullName
                Move-Item -LiteralPath $oldFile.FullName -Destination $backupTarget -Force
            }
            Write-Host "[백업] 기존 한국어 패치 $($oldFilesToBackup.Count)개를 '_backup_korlang' 폴더로 이동했습니다." -ForegroundColor Gray
        }

        foreach ($stagedPath in $downloadedFiles) {
            $fileName = Split-Path -Leaf $stagedPath
            $finalPath = Join-Path $TargetGameDir $fileName
            Clear-ReadOnlyAttribute -FilePath $finalPath
            Move-Item -LiteralPath $stagedPath -Destination $finalPath -Force
            Write-Host "[완료] 설치됨: $fileName" -ForegroundColor Green
        }
    }
    catch {
        Write-Host "[경고] 한국어 패치 자동 설치 중 오류가 발생했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "       기존 한국어 패치 파일은 변경하지 않고 유지합니다." -ForegroundColor Yellow
    }
    finally {
        $ProgressPreference = $prevProgress
        if (Test-Path -LiteralPath $tempDir -PathType Container) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Sync-WidescreenCameraCompat {
    param([string]$TargetGameDir)

    $compatPath = Join-Path $TargetGameDir "ZZZZZZZZ_WidescreenCamCompat.z2f"
    $allZ2f = @(Get-ChildItem -LiteralPath $TargetGameDir -Filter "*.z2f" -File -ErrorAction SilentlyContinue)
    $widescreenMod = $allZ2f | Where-Object {
        ($_.Name -like "*zWidescreen*.z2f") -and ($_.Name -ne "ZZZZZZZZ_WidescreenCamCompat.z2f")
    } | Select-Object -First 1
    $bugfixAddon = $allZ2f | Where-Object {
        $_.Name -like "*Addon-Bugfix-ModernPC*.z2f"
    } | Select-Object -First 1

    if ($null -eq $widescreenMod -or $null -eq $bugfixAddon) {
        if (Test-Path -LiteralPath $compatPath -PathType Leaf) {
            Clear-ReadOnlyAttribute -FilePath $compatPath
            Remove-Item -LiteralPath $compatPath -Force -ErrorAction SilentlyContinue
            Write-Host "[정리] zWidescreen.z2f가 없어 기존 ZZZZZZZZ_WidescreenCamCompat.z2f를 제거했습니다." -ForegroundColor Gray
        }
        else {
            Write-Host "[확인] zWidescreen.z2f 미사용 환경: 기본 4:3 frustum 정렬 및 확장 줌/시야 카메라를 유지합니다." -ForegroundColor Gray
        }
        return
    }

    try {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop

        $cameraPaths = @(
            "world/cameras/overheadcam.xml",
            "world/cameras/fpscam.xml"
        )
        $mergedXmlMap = @{}

        $wsZip = [System.IO.Compression.ZipFile]::OpenRead($widescreenMod.FullName)
        $bfZip = [System.IO.Compression.ZipFile]::OpenRead($bugfixAddon.FullName)
        try {
            foreach ($camRelPath in $cameraPaths) {
                $wsEntry = $wsZip.Entries | Where-Object { $_.FullName.Replace('\', '/') -ieq $camRelPath } | Select-Object -First 1
                $bfEntry = $bfZip.Entries | Where-Object { $_.FullName.Replace('\', '/') -ieq $camRelPath } | Select-Object -First 1
                if ($null -eq $wsEntry -or $null -eq $bfEntry) {
                    continue
                }

                $wsDoc = New-Object System.Xml.XmlDocument
                $wsStream = $wsEntry.Open()
                try {
                    $wsDoc.Load($wsStream)
                }
                finally {
                    $wsStream.Dispose()
                }

                $bfDoc = New-Object System.Xml.XmlDocument
                $bfStream = $bfEntry.Open()
                try {
                    $bfDoc.Load($bfStream)
                }
                finally {
                    $bfStream.Dispose()
                }

                $wsFrustum = $wsDoc.SelectSingleNode("//frustum")
                $bfFrustum = $bfDoc.SelectSingleNode("//frustum")
                if ($null -eq $wsFrustum -or $null -eq $bfFrustum) {
                    continue
                }

                $bfFrustum.Attributes.RemoveAll()
                foreach ($attr in $wsFrustum.Attributes) {
                    $bfFrustum.SetAttribute($attr.Name, $attr.Value)
                }

                $sw = New-Object System.IO.StringWriter
                $settings = New-Object System.Xml.XmlWriterSettings
                $settings.OmitXmlDeclaration = $true
                $settings.Indent = $true
                $settings.IndentChars = "   "
                $settings.NewLineChars = "`n"
                $xw = [System.Xml.XmlWriter]::Create($sw, $settings)
                try {
                    $bfDoc.Save($xw)
                }
                finally {
                    $xw.Dispose()
                }
                $mergedXmlMap[$camRelPath] = ($sw.ToString() + "`n")
                $sw.Dispose()
            }
        }
        finally {
            $bfZip.Dispose()
            $wsZip.Dispose()
        }

        if ($mergedXmlMap.Count -eq 0) {
            Write-Host "[참고] zWidescreen.z2f에서 병합할 카메라 frustum을 찾지 못해 호환 브리지를 생략합니다." -ForegroundColor Yellow
            return
        }

        $compatTmp = $compatPath + ".tmp"
        if (Test-Path -LiteralPath $compatTmp -PathType Leaf) {
            Remove-Item -LiteralPath $compatTmp -Force -ErrorAction SilentlyContinue
        }

        try {
            $outStream = [System.IO.File]::Open($compatTmp, [System.IO.FileMode]::Create)
            try {
                $outZip = New-Object System.IO.Compression.ZipArchive($outStream, [System.IO.Compression.ZipArchiveMode]::Create, $false)
                try {
                    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
                    foreach ($entryPath in ($mergedXmlMap.Keys | Sort-Object)) {
                        $zipEntry = $outZip.CreateEntry($entryPath, [System.IO.Compression.CompressionLevel]::Optimal)
                        $entryStream = $zipEntry.Open()
                        try {
                            $xmlBytes = $utf8NoBom.GetBytes($mergedXmlMap[$entryPath])
                            $entryStream.Write($xmlBytes, 0, $xmlBytes.Length)
                        }
                        finally {
                            $entryStream.Dispose()
                        }
                    }
                }
                finally {
                    $outZip.Dispose()
                }
            }
            finally {
                $outStream.Dispose()
            }

            Clear-ReadOnlyAttribute -FilePath $compatPath
            Move-Item -LiteralPath $compatTmp -Destination $compatPath -Force
            Write-Host "[완료] $($widescreenMod.Name) 감지됨 - 16:9 frustum과 확장 줌/시야를 병합한 ZZZZZZZZ_WidescreenCamCompat.z2f를 생성했습니다." -ForegroundColor Green
        }
        finally {
            if (Test-Path -LiteralPath $compatTmp -PathType Leaf) {
                Remove-Item -LiteralPath $compatTmp -Force -ErrorAction SilentlyContinue
            }
        }
    }
    catch {
        Write-Host "[경고] zWidescreen.z2f 카메라 호환 병합 중 오류가 발생했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Install-ReShadeVulkanSmaa {
    param(
        [string]$TargetGameDir,
        [string]$ZtExePath
    )

    $d3d9Path = Join-Path $TargetGameDir "d3d9.dll"
    if (-not (Test-Path -LiteralPath $d3d9Path -PathType Leaf)) {
        Write-Host "[경고] DXVK(d3d9.dll)가 없어 ReShade Vulkan 모드를 설치할 수 없습니다. -SkipDxvk 없이 실행해 주세요." -ForegroundColor Yellow
        return
    }

    if (-not (Test-IsAdministrator)) {
        Write-Host "[경고] ReShade Vulkan 레이어 등록에는 관리자 권한이 필요합니다. 관리자 PowerShell에서 다시 실행해 주세요." -ForegroundColor Yellow
        return
    }

    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("zt2_reshade_" + [Guid]::NewGuid().ToString("N"))
    $prevProgress = $ProgressPreference

    try {
        $ProgressPreference = "SilentlyContinue"
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

        # 1. 공식 crosire/reshade 최신 버전 조회 (실패 시 6.8.0 폴백)
        $reshadeVer = "6.8.0"
        try {
            $ghHeaders = @{
                "User-Agent" = "ZT2-ModernPC-Optimizer"
                "Accept" = "application/vnd.github+json"
            }
            $tags = Invoke-RestMethod -Uri "https://api.github.com/repos/crosire/reshade/tags?per_page=10" -Headers $ghHeaders -TimeoutSec 20 -ErrorAction Stop
            foreach ($tag in @($tags)) {
                if ($null -ne $tag.name -and $tag.name -match '^v(\d+\.\d+\.\d+)$') {
                    $reshadeVer = $Matches[1]
                    break
                }
            }
        }
        catch {
            Write-Host "[참고] ReShade 최신 태그 조회에 실패해 검증된 버전($reshadeVer)으로 진행합니다." -ForegroundColor Gray
        }

        $setupUrl = "https://reshade.me/downloads/ReShade_Setup_${reshadeVer}.exe"
        $setupExe = Join-Path $tempDir "ReShade_Setup_${reshadeVer}.exe"
        Write-Host "[진행] 공식 ReShade $reshadeVer 다운로드 중: $setupUrl" -ForegroundColor Cyan
        Invoke-WebRequest -Uri $setupUrl -OutFile $setupExe -Headers @{ "User-Agent" = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) ZT2-ModernPC-Optimizer" } -TimeoutSec 120 -UseBasicParsing -ErrorAction Stop

        $exeBytes = [System.IO.File]::ReadAllBytes($setupExe)
        if ($exeBytes.Length -lt 500000 -or $exeBytes[0] -ne 0x4D -or $exeBytes[1] -ne 0x5A) {
            throw "다운로드한 ReShade 설치 파일이 유효한 Windows 실행 파일이 아닙니다."
        }

        $reshadeIniPath = Join-Path $TargetGameDir "ReShade.ini"
        $stateArg = if (Test-Path -LiteralPath $reshadeIniPath -PathType Leaf) { "--state update " } else { "" }
        $setupArgString = "--headless --elevated --api vulkan ${stateArg}`"$ZtExePath`""

        Write-Host "[진행] ReShade Vulkan 레이어 무인 설치 실행 중..." -ForegroundColor Cyan
        $proc = Start-Process -FilePath $setupExe -ArgumentList $setupArgString -Wait -PassThru -WindowStyle Hidden

        $commonReShadeDir = Join-Path ([Environment]::GetFolderPath("CommonApplicationData")) "ReShade"
        $rs32Dll = Join-Path $commonReShadeDir "ReShade32.dll"
        $rs32Json = Join-Path $commonReShadeDir "ReShade32.json"

        if (-not ((Test-Path -LiteralPath $rs32Dll -PathType Leaf) -and (Test-Path -LiteralPath $rs32Json -PathType Leaf))) {
            throw "ReShade Vulkan 레이어(ReShade32.dll / ReShade32.json) 설치를 확인하지 못했습니다(종료 코드: $($proc.ExitCode))."
        }

        # 2. 공식 SweetFX SMAA 셰이더 및 텍스처(6종) 설치
        $shadersDir = Join-Path $TargetGameDir "reshade-shaders\Shaders"
        $texturesDir = Join-Path $TargetGameDir "reshade-shaders\Textures"
        New-Item -ItemType Directory -Path $shadersDir -Force | Out-Null
        New-Item -ItemType Directory -Path $texturesDir -Force | Out-Null

        $shaderAssets = @(
            @{
                Url = "https://raw.githubusercontent.com/crosire/reshade-shaders/slim/Shaders/ReShade.fxh"
                Dest = Join-Path $shadersDir "ReShade.fxh"
            },
            @{
                Url = "https://raw.githubusercontent.com/crosire/reshade-shaders/slim/Shaders/ReShadeUI.fxh"
                Dest = Join-Path $shadersDir "ReShadeUI.fxh"
            },
            @{
                Url = "https://raw.githubusercontent.com/CeeJayDK/SweetFX/master/Shaders/SweetFX/SMAA.fx"
                Dest = Join-Path $shadersDir "SMAA.fx"
            },
            @{
                Url = "https://raw.githubusercontent.com/CeeJayDK/SweetFX/master/Shaders/SweetFX/SMAA.fxh"
                Dest = Join-Path $shadersDir "SMAA.fxh"
            },
            @{
                Url = "https://raw.githubusercontent.com/CeeJayDK/SweetFX/master/Textures/SweetFX/AreaTex.png"
                Dest = Join-Path $texturesDir "AreaTex.png"
            },
            @{
                Url = "https://raw.githubusercontent.com/CeeJayDK/SweetFX/master/Textures/SweetFX/SearchTex.png"
                Dest = Join-Path $texturesDir "SearchTex.png"
            }
        )

        Write-Host "[진행] 공식 SMAA 셰이더 및 텍스처 다운로드 중..." -ForegroundColor Cyan
        foreach ($asset in $shaderAssets) {
            Clear-ReadOnlyAttribute -FilePath $asset.Dest
            Invoke-WebRequest -Uri $asset.Url -OutFile $asset.Dest -Headers @{ "User-Agent" = "ZT2-ModernPC-Optimizer" } -TimeoutSec 60 -UseBasicParsing -ErrorAction Stop
        }

        # 3. ReShade.ini 및 ReShadePreset.ini(SMAA 전용) 작성
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $reshadeIniLines = @(
            "; Managed by ZT2-ModernPC-Optimizer",
            "[GENERAL]",
            "EffectSearchPaths=.\reshade-shaders\Shaders\**",
            "TextureSearchPaths=.\reshade-shaders\Textures\**",
            "PresetPath=.\ReShadePreset.ini",
            "PerformanceMode=1",
            "SkipLoadingDisabledEffects=1",
            "PreprocessorDefinitions=RESHADE_DEPTH_LINEARIZATION_FAR_PLANE=1000.0,RESHADE_DEPTH_INPUT_IS_UPSIDE_DOWN=0,RESHADE_DEPTH_INPUT_IS_REVERSED=0,RESHADE_DEPTH_INPUT_IS_LOGARITHMIC=0",
            "",
            "[INPUT]",
            "KeyOverlay=36,0,0,0",
            "GamepadNavigation=0",
            "",
            "[OVERLAY]",
            "TutorialProgress=4",
            "ShowClock=0",
            "ShowFPS=0",
            "",
            "[PROXY]",
            "EnableProxyLibrary=0",
            "ProxyLibrary="
        )
        $reshadeIniContent = ($reshadeIniLines -join "`r`n") + "`r`n"
        Clear-ReadOnlyAttribute -FilePath $reshadeIniPath
        [System.IO.File]::WriteAllText($reshadeIniPath, $reshadeIniContent, $utf8NoBom)

        $presetPath = Join-Path $TargetGameDir "ReShadePreset.ini"
        $presetLines = @(
            "PreprocessorDefinitions=",
            "Techniques=SMAA@SMAA.fx",
            "TechniqueSorting=SMAA@SMAA.fx",
            "",
            "[SMAA.fx]",
            "CornerRounding=25",
            "DebugOutput=0",
            "DepthEdgeDetectionThreshold=0.010000",
            "EdgeDetectionThreshold=0.080000",
            "EdgeDetectionType=1",
            "MaxSearchSteps=32",
            "MaxSearchStepsDiagonal=16",
            "PredicationEnabled=0",
            "PredicationScale=2.000000",
            "PredicationStrength=0.400000",
            "PredicationThreshold=0.010000"
        )
        $presetContent = ($presetLines -join "`r`n") + "`r`n"
        Clear-ReadOnlyAttribute -FilePath $presetPath
        [System.IO.File]::WriteAllText($presetPath, $presetContent, $utf8NoBom)

        # 4. 일반 권한 게임 실행 시에도 로그/프리셋 저장이 가능하도록 Users(S-1-5-32-545) 쓰기 권한 부여
        $icaclsExe = Join-Path $env:SystemRoot "System32\icacls.exe"
        if (Test-Path -LiteralPath $icaclsExe -PathType Leaf) {
            $rsLogPath = Join-Path $TargetGameDir "ReShade.log"
            if (-not (Test-Path -LiteralPath $rsLogPath -PathType Leaf)) {
                [System.IO.File]::WriteAllText($rsLogPath, "", $utf8NoBom)
            }
            $prevEap = $ErrorActionPreference
            try {
                $ErrorActionPreference = "Continue"
                foreach ($permTarget in @($reshadeIniPath, $presetPath, $rsLogPath)) {
                    & $icaclsExe $permTarget /grant "*S-1-5-32-545:(M)" /Q 2>$null | Out-Null
                }
            }
            catch {
                # 권한 부여 보조 단계 실패는 설치를 중단하지 않음
            }
            finally {
                $ErrorActionPreference = $prevEap
            }
        }

        Write-Host "[완료] ReShade $reshadeVer (Vulkan 모드) + SMAA 후처리 안티앨리어싱을 설치했습니다." -ForegroundColor Green
        Write-Host "       게임 내 Home 키로 ReShade 오버레이를 열어 SMAA 효과를 바로 비교·조정할 수 있습니다." -ForegroundColor Gray
    }
    catch {
        Write-Host "[경고] ReShade(Vulkan+SMAA) 자동 설치에 실패했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "       https://reshade.me/ 에서 수동 설치 시 API는 반드시 Vulkan을 선택해 주세요." -ForegroundColor Yellow
    }
    finally {
        $ProgressPreference = $prevProgress
        if (Test-Path -LiteralPath $tempDir -PathType Container) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-LocalHdUiUpscaler {
    param(
        [string]$TargetGameDir,
        [string]$CurrentScriptDir
    )

    $prevProgress = $ProgressPreference
    $prevEap = $ErrorActionPreference
    $downloadedTempUpscaler = $null
    try {
        $ProgressPreference = "SilentlyContinue"
        $upscalerPath = $null
        $tempRootNorm = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\')

        # 원클릭 업데이터는 %TEMP%\ZT2-ModernPC-Optimizer.ps1 에서 실행되므로,
        # %TEMP% 에 남아 있는 구버전 ZT2-HD-UI-Upscaler.ps1 를 로컬 소스로 오인해 재사용하지 않도록 차단
        if (-not [string]::IsNullOrWhiteSpace($CurrentScriptDir)) {
            $curDirNorm = [System.IO.Path]::GetFullPath($CurrentScriptDir).TrimEnd('\')
            $isUnderTemp = $curDirNorm.StartsWith($tempRootNorm, [System.StringComparison]::OrdinalIgnoreCase)
            if (-not $isUnderTemp) {
                $localCandidate = Join-Path $CurrentScriptDir "ZT2-HD-UI-Upscaler.ps1"
                if (Test-Path -LiteralPath $localCandidate -PathType Leaf) {
                    $upscalerPath = $localCandidate
                }
            }
        }

        if ($null -eq $upscalerPath) {
            $cb = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            $upscalerUrl = "https://raw.githubusercontent.com/dfjkcnusksnqi/ZT2KorLang/main/Korean/ZT2-HD-UI-Upscaler.ps1?cb=$cb"
            $downloadedTempUpscaler = Join-Path ([System.IO.Path]::GetTempPath()) ("ZT2-HD-UI-Upscaler-" + [Guid]::NewGuid().ToString("N") + ".ps1")
            $staleSharedTemp = Join-Path ([System.IO.Path]::GetTempPath()) "ZT2-HD-UI-Upscaler.ps1"
            if (Test-Path -LiteralPath $staleSharedTemp -PathType Leaf) {
                Remove-Item -LiteralPath $staleSharedTemp -Force -ErrorAction SilentlyContinue
            }
            Write-Host "[진행] 최신 로컬 HD UI 업스케일러 스크립트 다운로드 중..." -ForegroundColor Cyan
            Invoke-WebRequest -Uri $upscalerUrl -OutFile $downloadedTempUpscaler -Headers @{
                "User-Agent" = "ZT2-ModernPC-Optimizer"
                "Cache-Control" = "no-cache"
                "Pragma" = "no-cache"
            } -TimeoutSec 60 -UseBasicParsing -ErrorAction Stop
            $upscalerPath = $downloadedTempUpscaler
        }

        $ErrorActionPreference = "Continue"
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $upscalerPath -GameDir $TargetGameDir
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            Write-Host "[경고] 로컬 4배 HD UI 업스케일러가 오류 코드($exitCode)로 종료했습니다. 게임 실행에는 영향이 없습니다." -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host "[경고] 로컬 4배 HD UI 업스케일러 실행에 실패했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
    }
    finally {
        if (-not [string]::IsNullOrWhiteSpace($downloadedTempUpscaler) -and (Test-Path -LiteralPath $downloadedTempUpscaler -PathType Leaf)) {
            Remove-Item -LiteralPath $downloadedTempUpscaler -Force -ErrorAction SilentlyContinue
        }
        $ErrorActionPreference = $prevEap
        $ProgressPreference = $prevProgress
    }
}

function Install-OneClickDesktopUpdater {
    param(
        [string]$TargetGameDir,
        [string]$ZtExePath,
        [System.Collections.IDictionary]$BoundParameters,
        [int]$WidthValue,
        [int]$HeightValue,
        [int]$MaxFpsValue,
        [bool]$SkipDxvkFlag,
        [bool]$SkipWidescreenFlag,
        [bool]$InstallKoreanFlag,
        [bool]$PretendardFlag,
        [bool]$ReShadeFlag,
        [bool]$UpscaleUiFlag
    )

    try {
        $psArgs = New-Object System.Collections.Generic.List[string]
        $psArgs.Add('-GameDir "%~dp0."')
        if ($BoundParameters.Contains("Width") -and $WidthValue -gt 0) {
            $psArgs.Add("-Width $WidthValue")
        }
        if ($BoundParameters.Contains("Height") -and $HeightValue -gt 0) {
            $psArgs.Add("-Height $HeightValue")
        }
        if ($BoundParameters.Contains("MaxFps")) {
            $psArgs.Add("-MaxFps $MaxFpsValue")
        }
        if ($SkipDxvkFlag) {
            $psArgs.Add("-SkipDxvk")
        }
        if ($SkipWidescreenFlag) {
            $psArgs.Add("-SkipWidescreenPatch")
        }
        if ($InstallKoreanFlag) {
            $psArgs.Add("-InstallKoreanPatch")
        }
        if ($PretendardFlag) {
            $psArgs.Add("-Pretendard")
        }
        if ($ReShadeFlag) {
            $psArgs.Add("-ReShade")
        }
        if ($UpscaleUiFlag) {
            $psArgs.Add("-UpscaleUi")
        }
        $argLine = ($psArgs.ToArray() -join " ")

        $batLines = @(
            "@echo off",
            "setlocal",
            "chcp 65001 >nul",
            "title ZT2 Korean Patch + ModernPC One-Click Updater",
            'set "ZT2_SELF=%~f0"',
            "net session >nul 2>&1",
            "if %errorlevel% neq 0 (",
            '    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:ZT2_SELF -Verb RunAs"',
            "    exit /b",
            ")",
            'set "ZT2_SCRIPT=%TEMP%\ZT2-ModernPC-Optimizer.ps1"',
            "echo [ZT2] Downloading latest optimizer script from GitHub...",
            'powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $cb = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); Invoke-WebRequest -UseBasicParsing -Headers @{''Cache-Control''=''no-cache''} -Uri (''https://raw.githubusercontent.com/dfjkcnusksnqi/ZT2KorLang/main/Korean/ZT2-ModernPC-Optimizer.ps1?cb='' + $cb) -OutFile $env:ZT2_SCRIPT"',
            "if errorlevel 1 (",
            "    echo [ERROR] Download failed. Check internet connection.",
            "    pause",
            "    exit /b 1",
            ")",
            "powershell -NoProfile -ExecutionPolicy Bypass -File `"%ZT2_SCRIPT%`" $argLine",
            "echo.",
            "pause"
        )

        $batPath = Join-Path $TargetGameDir "ZT2-OneClick-Update.bat"
        Clear-ReadOnlyAttribute -FilePath $batPath
        [System.IO.File]::WriteAllText($batPath, ($batLines -join "`r`n") + "`r`n", [System.Text.Encoding]::ASCII)

        $desktopDir = [Environment]::GetFolderPath("Desktop")
        if (-not [string]::IsNullOrWhiteSpace($desktopDir) -and (Test-Path -LiteralPath $desktopDir -PathType Container)) {
            $lnkPath = Join-Path $desktopDir "ZT2 최신 패치 적용.lnk"
            $wsh = New-Object -ComObject WScript.Shell
            try {
                $shortcut = $wsh.CreateShortcut($lnkPath)
                $shortcut.TargetPath = $batPath
                $shortcut.WorkingDirectory = $TargetGameDir
                if (Test-Path -LiteralPath $ZtExePath -PathType Leaf) {
                    $shortcut.IconLocation = "$ZtExePath,0"
                }
                $shortcut.Description = "Zoo Tycoon 2 One-Click Korean Patch & ModernPC Updater"
                $shortcut.Save()
            }
            finally {
                [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
            }
            Write-Host "[완료] 바탕화면 원클릭 업데이터 바로가기를 생성했습니다: $lnkPath" -ForegroundColor Green
            Write-Host "       앞으로 패치가 갱신되면 바탕화면 아이콘을 더블클릭하기만 하면 자동 적용됩니다." -ForegroundColor Gray
        }
        else {
            Write-Host "[완료] 게임 폴더에 원클릭 업데이터를 생성했습니다: $batPath" -ForegroundColor Green
        }
    }
    catch {
        Write-Host "[경고] 바탕화면 원클릭 업데이터 생성에 실패했습니다: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# === 메인 실행 흐름 ===
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  주타이쿤 2 (Zoo Tycoon 2) 최신 PC 최적화 도구" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan

if ($MaxFps -lt 0) {
    Write-Host "[경고] -MaxFps 값이 0보다 작아 기본값 120으로 조정합니다." -ForegroundColor Yellow
    $MaxFps = 120
}

Enable-Tls12

$resolvedGameDir = Resolve-GameDirectory -ExplicitDir $GameDir -CurrentScriptDir $ScriptDir
if ($null -eq $resolvedGameDir) {
    exit 1
}

$ztExePath = Join-Path $resolvedGameDir "zt.exe"
Write-Host "[확인] 게임 폴더: $resolvedGameDir" -ForegroundColor White

$runningGame = Get-Process -Name "zt" -ErrorAction SilentlyContinue
if ($null -ne $runningGame) {
    Write-Host "[오류] 주타이쿤 2(zt.exe)가 현재 실행 중입니다." -ForegroundColor Red
    Write-Host "       게임을 완전히 종료한 뒤 스크립트를 다시 실행해 주세요." -ForegroundColor Yellow
    exit 1
}

$canWrite = Test-DirectoryWritable -TargetDir $resolvedGameDir
$needsAdminForReShade = ($ReShade.IsPresent -and (-not $Restore.IsPresent) -and (-not (Test-IsAdministrator)))
if ((-not $canWrite) -or $needsAdminForReShade) {
    if (-not (Test-IsAdministrator)) {
        try {
            Invoke-SelfElevate `
                -TargetScriptPath $ScriptPath `
                -ResolvedGameDir $resolvedGameDir `
                -BoundParameters $PSBoundParameters `
                -WidthValue $Width `
                -HeightValue $Height `
                -MaxFpsValue $MaxFps `
                -SkipDxvkFlag $SkipDxvk.IsPresent `
                -SkipWidescreenFlag $SkipWidescreenPatch.IsPresent `
                -InstallKoreanFlag $InstallKoreanPatch.IsPresent `
                -PretendardFlag $Pretendard.IsPresent `
                -ReShadeFlag $ReShade.IsPresent `
                -UpscaleUiFlag $UpscaleUi.IsPresent `
                -SkipDesktopUpdaterFlag $SkipDesktopUpdater.IsPresent `
                -RestoreFlag $Restore.IsPresent
            exit 0
        }
        catch {
            Write-Host "[오류] 관리자 권한으로 다시 실행하지 못했습니다: $($_.Exception.Message)" -ForegroundColor Red
            exit 1
        }
    }
    else {
        Write-Host "[오류] 관리자 권한 상태에서도 게임 폴더에 쓸 수 없습니다: $resolvedGameDir" -ForegroundColor Red
        exit 1
    }
}

if ($Restore.IsPresent) {
    Invoke-RestoreMode -TargetGameDir $resolvedGameDir -ZtExePath $ztExePath
    exit 0
}

Write-Host ""
Write-Host "--- 1. 실행 파일 패치 (4GB LAA / 와이드스크린) ---" -ForegroundColor Cyan
Update-ZtExePatches -ZtExePath $ztExePath -SkipWidescreen $SkipWidescreenPatch.IsPresent

Write-Host ""
Write-Host "--- 2. Windows High-DPI 보정 및 고성능 외장 GPU 우선 지정 ---" -ForegroundColor Cyan
Set-HighDpiCompatibility -ZtExePath $ztExePath
Set-HighPerformanceGpuPreference -ZtExePath $ztExePath

Write-Host ""
Write-Host "--- 3. 모니터 해상도 및 options.xml 화질 설정 ---" -ForegroundColor Cyan
$targetWidth = $Width
$targetHeight = $Height
if ($targetWidth -le 0 -and $targetHeight -le 0) {
    $detected = Get-MonitorResolution
    $recommended = Get-RecommendedGameResolution -PhysicalWidth $detected.Width -PhysicalHeight $detected.Height
    $targetWidth = $recommended.Width
    $targetHeight = $recommended.Height
    if ($recommended.Adjusted) {
        Write-Host "[감지] 물리 모니터 해상도: $($detected.Width)x$($detected.Height) (방식: $($detected.Source))" -ForegroundColor White
        Write-Host "[조정] 고정 픽셀 UI 축소 방지를 위해 권장 해상도 ${targetWidth}x${targetHeight}로 설정합니다." -ForegroundColor Cyan
        Write-Host "       (모니터 원본 해상도를 원하면 -Width $($detected.Width) -Height $($detected.Height) 옵션을 지정하세요.)" -ForegroundColor Gray
    }
    else {
        Write-Host "[감지] 대상 해상도: ${targetWidth}x${targetHeight} (방식: $($detected.Source))" -ForegroundColor White
    }
}
elseif ($targetWidth -le 0 -or $targetHeight -le 0) {
    $detected = Get-MonitorResolution
    if ($targetWidth -le 0) {
        $targetWidth = $detected.Width
    }
    if ($targetHeight -le 0) {
        $targetHeight = $detected.Height
    }
    Write-Host "[지정] 사용자 부분 지정 해상도: ${targetWidth}x${targetHeight}" -ForegroundColor White
}
else {
    Write-Host "[지정] 사용자 지정 해상도: ${targetWidth}x${targetHeight}" -ForegroundColor White
}
Update-OptionsXmlProfiles -ScreenWidth $targetWidth -ScreenHeight $targetHeight

Write-Host ""
Write-Host "--- 4. DXVK (DirectX 9 -> Vulkan) 설치 ---" -ForegroundColor Cyan
if ($SkipDxvk.IsPresent) {
    Write-Host "[건너뜀] -SkipDxvk 지정으로 DXVK 설치를 건너뜁니다." -ForegroundColor Yellow
}
else {
    Install-Dxvk -TargetGameDir $resolvedGameDir -TargetMaxFps $MaxFps
}

if ($ReShade.IsPresent) {
    Write-Host ""
    Write-Host "--- 4-1. ReShade (Vulkan) + SMAA 후처리 안티앨리어싱 설치 ---" -ForegroundColor Cyan
    Install-ReShadeVulkanSmaa -TargetGameDir $resolvedGameDir -ZtExePath $ztExePath
}

if ($Pretendard.IsPresent) {
    Write-Host ""
    Write-Host "--- 5. Pretendard 정적 TTF 글꼴 설치 ---" -ForegroundColor Cyan
    $fontOk = Install-PretendardFonts
    if (-not $fontOk) {
        Write-Host "[안내] Pretendard 정적 TTF가 설치되지 않으면 게임 내 글꼴이 기본 글꼴로 표시될 수 있습니다." -ForegroundColor Yellow
    }
    if (-not $InstallKoreanPatch.IsPresent) {
        Write-Host "[안내] Complete-Pretendard.z2f까지 함께 설치하려면 -InstallKoreanPatch -Pretendard 옵션을 함께 지정하세요." -ForegroundColor Gray
    }
}

if ($InstallKoreanPatch.IsPresent) {
    Write-Host ""
    Write-Host "--- 6. 한국어 패치 및 애드온 설치 ---" -ForegroundColor Cyan
    Install-KoreanPatchFiles -TargetGameDir $resolvedGameDir -ForcePretendard $Pretendard.IsPresent
}

Write-Host ""
Write-Host "--- 7. zWidescreen.z2f 카메라 호환성 점검 ---" -ForegroundColor Cyan
Sync-WidescreenCameraCompat -TargetGameDir $resolvedGameDir

if ($UpscaleUi.IsPresent) {
    Write-Host ""
    Write-Host "--- 7-1. 로컬 4배 AI HD UI 텍스처 업스케일 (ZZZZZZZZ_LocalHD_UI.z2f) ---" -ForegroundColor Cyan
    Invoke-LocalHdUiUpscaler -TargetGameDir $resolvedGameDir -CurrentScriptDir $ScriptDir
}

if (-not $SkipDesktopUpdater.IsPresent) {
    Write-Host ""
    Write-Host "--- 8. 바탕화면 원클릭 최신 패치 업데이터 생성 ---" -ForegroundColor Cyan
    Install-OneClickDesktopUpdater `
        -TargetGameDir $resolvedGameDir `
        -ZtExePath $ztExePath `
        -BoundParameters $PSBoundParameters `
        -WidthValue $Width `
        -HeightValue $Height `
        -MaxFpsValue $MaxFps `
        -SkipDxvkFlag $SkipDxvk.IsPresent `
        -SkipWidescreenFlag $SkipWidescreenPatch.IsPresent `
        -InstallKoreanFlag $InstallKoreanPatch.IsPresent `
        -PretendardFlag $Pretendard.IsPresent `
        -ReShadeFlag $ReShade.IsPresent `
        -UpscaleUiFlag $UpscaleUi.IsPresent
}

Write-Host ""
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  최적화가 완료되었습니다. 주타이쿤 2를 실행해 보세요." -ForegroundColor Green
Write-Host "  문제가 생기면 -Restore 옵션을 붙여 실행해 복원할 수 있습니다." -ForegroundColor Gray
Write-Host "=====================================================" -ForegroundColor Cyan
exit 0
