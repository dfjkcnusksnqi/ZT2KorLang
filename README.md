# Zoo Tycoon 2 Unofficial Korean Patch
 
주타이쿤2 비공식 한국어 패치
* 모든 번역은 한글판 Zoo Tycoon 2의 형태와 유사하여야 합니다.
* 최대한 많은 부분을 한글화 하고자 합니다.
* 비공식도 한글화 대상입니다.
  * 비공식 파일의 z2f파일을 압축 프로그램을 사용해 ZIP형식으로 열면 "lang/1033"폴더가 있습니다.
  * 이 폴더안에 있는 모든 파일을 한글화 하면 됩니다.

## 설치법
1. [Releases](../../releases)에서 원하는 한국어 패치 파일(`ZZZZZZKorlang<날짜>-Complete-Gulim.z2f` 권장)과 필요한 애드온을 내려받습니다.
2. Zoo Tycoon 2가 설치된 위치(`zt.exe`가 있는 폴더, 보통 `C:\Program Files (x86)\Microsoft Games\Zoo Tycoon 2`)에 압축을 풀지 말고 그대로 복사합니다.
3. Windows 10/11 최신 PC 환경에서는 선택적으로 `ZT2-ModernPC-Optimizer.ps1` 스크립트를 실행해 4GB 메모리·와이드스크린·High-DPI·DXVK 최적화를 함께 적용할 수 있습니다.

`main` 브랜치에 새 변경점이 반영되면 GitHub Releases에 KST 빌드 날짜(`YYYY-MM-DD`) 기준으로 자동 배포됩니다. (오프라인 로컬 빌드 시 기본 `--date` 값은 재현성을 위해 `2026-10-11`을 사용합니다.)

https://cafe.naver.com/newzootycooncafe/187
이 네이버 카페글의 GaMERCaT님께서 작업하신 결과물을 누구나 수정 및 재배포가 가능하도록 배포해주신 덕분에 시작 할 수 있게 되었습니다. 기반 번역과 배포 구조는 [hijae/ZT2KorLang](https://github.com/hijae/ZT2KorLang)을 계승해 단독 배포합니다.

## 배포 파일 및 보완 패치

[Korean](Korean)은 본편·공식 확장팩·공식 다운로드의 문구와 UI를 보완하는 통합 패치와 최신 PC용 애드온·스크립트를 제공합니다.

| 종류 | 파일명 (`<날짜>`는 `YYYY-MM-DD`) | 용도 |
|---|---|---|
| 공식 콘텐츠 보완판·굴림 (권장) | `ZZZZZZKorlang<날짜>-Complete-Gulim.z2f` | 기존 번역 + 공식 콘텐츠 보완 + UI/글꼴 크기·제한된 메뉴 굵기 보정 (Windows 굴림 사용) |
| 공식 콘텐츠 보완판·프리텐다드 | `ZZZZZZKorlang<날짜>-Complete-Pretendard.z2f` | 같은 보완 콘텐츠, Pretendard 글꼴 + 제목/버튼 Bold·본문/알림 Regular 2단계 굵기 체계 ([정적 TTF Regular·Bold](https://github.com/orioncactus/pretendard) 별도 설치 또는 `-Pretendard` 자동 설치) |
| 기존 패치 | `ZZZZZZKorlang<날짜>.z2f` | 현재 `lang`/`config` 원본 기반 (`Extinct Animals`·`Dino Danger Pack`·크레딧 등 공식 번역 역이식 포함, 보완판 UI 미포함) |
| 버그 수정·최신 PC 애드온 (권장 선택) | `ZZZZZZZKorlang<날짜>-Addon-Bugfix-ModernPC.z2f` | 선택 설치: 화석 조립 해제 방지, 재활용품 수거함 수익 버그 수정, >2GB VRAM `lowmem` 저화질 강등·세부 오브젝트 프리셋 수정, 4K 기본 그래픽·카메라 줌/시야 및 길찾기 상향 (Radical Remake·Blue Planet 비충돌) |
| 주피디아 애드온·RR 바위 | `ZZZZZZZKorlang<날짜>-Addon-RR-Zoopedia.z2f` | 선택 설치: 보완판과 함께 넣어 Radical Remake 바위 8토픽 가나다순 목차 추가 |
| 주피디아 애드온·Blue Planet 등 | `ZZZZZZZKorlang<날짜>-Addon-BluePlanet-Zoopedia.z2f` | 선택 설치: 보완판과 함께 넣어 Blue Planet 등 비공식 모드 80토픽 가나다순 목차 추가 |
| 최신 PC 최적화 스크립트 | `ZT2-ModernPC-Optimizer.ps1` | Windows 10/11 최신 PC 최적화 PowerShell 스크립트 (4GB LAA, 16:9/21:9 와이드스크린 해제, High-DPI 보정, 고성능 외장 GPU 우선 지정, 4K 포함 모니터 네이티브 해상도 자동 적용, 안티앨리어싱·DXVK 120FPS/AF 16x/SampleRateShading, `zWidescreen.z2f` 자동 호환, `-Pretendard`, `-InstallKoreanPatch`, `-Restore`) |

게임을 종료하고 이전 한글패치·보충 파일을 백업 후 빼 둔 다음, **기존 패치와 두 보완판 중 하나만** 설치 폴더에 넣습니다. 보완판에는 기존 번역이 이미 포함되어 있어 기존판과 함께 설치할 필요가 없습니다. 함께 넣었을 때 로드 순서에 의존하는 설치는 지원하지 않습니다.

`ZZZZZZZKorlang<날짜>-Addon-Bugfix-ModernPC.z2f`는 보완판과 기존판 모두와 함께 사용할 수 있으며, 보완판을 선택한 경우에만 필요에 따라 주피디아 호환 애드온(`Addon-RR-Zoopedia`, `Addon-BluePlanet-Zoopedia`)을 함께 배치해 보완판의 단일 목차 경로(`ui/zoopedia/korean_entries/`)에 각 토픽을 가나다순으로 병합할 수 있습니다. 애드온에 포함되지 않은 외부 모드의 추가 목차나 UI와 자동으로 호환되는 것은 아니며, 기존 패치도 모든 모드와의 호환성을 보장하지 않습니다.

### 최신 PC 최적화 스크립트 (`ZT2-ModernPC-Optimizer.ps1`)

```powershell
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1 -InstallKoreanPatch
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1 -InstallKoreanPatch -Pretendard -ReShade -UpscaleUi
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1 -Restore
```

- `-InstallKoreanPatch`: 게임 폴더를 자동 탐지해 기존 패치를 `_backup_korlang`에 백업하고 최신 한국어 패치(`Complete-*`)·`Addon-Bugfix-ModernPC` 및 감지된 RR/BP 주피디아 애드온을 함께 내려받습니다.
- `-Pretendard`: 공식 Pretendard 정적 TTF(`Regular`·`Bold`)를 Windows에 자동 설치하고, `-InstallKoreanPatch`와 함께 지정 시 `Complete-Pretendard.z2f`를 선택 설치합니다.
- `-ReShade`: DXVK(Vulkan) 위에서 동작하는 공식 ReShade Vulkan 레이어와 SweetFX SMAA 후처리 안티앨리어싱 프리셋을 자동 설치합니다(인게임 `Home` 키로 조정 가능).
- `-UpscaleUi`: 로컬 PC에 설치된 `.z2f`의 주메뉴·로고·공용·HUD 2D UI `.dds`를 Real-ESRGAN(Vulkan)으로 4배 AI 업스케일(RGB+알파 실루엣)하고 활성 UI XML의 `<BFRect>` 픽셀 좌표까지 자동 보정해 `ZZZZZZZZ_LocalHD_UI.z2f`를 로컬 생성합니다(원본 저작권 파일 외부 전송 없음, SHA256 캐시 재사용).
- 기본 실행 시 게임 폴더의 `ZT2-OneClick-Update.bat` 및 바탕화면 바로가기(`ZT2 최신 패치 적용.lnk`)를 생성해 이후 패치 갱신을 더블클릭으로 적용할 수 있습니다(`-SkipDesktopUpdater`로 생략 가능).
- `-Restore`: 백업된 `zt.exe.bak`·`options.xml.bak`·`d3d9.dll.bak`과 High-DPI·GPU 우선 지정 레지스트리, ReShade 설정, `ZZZZZZZZ_LocalHD_UI.z2f`, 원클릭 업데이터 및 호환 브리지를 원래대로 복원합니다.

수정 범위·빌드 방법과 검증 한계는 [패치 안내](Korean/README.md), 용어 기준은 [용어표](Korean/TERMINOLOGY.md)를 확인하십시오.
