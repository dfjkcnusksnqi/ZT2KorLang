# 주타이쿤 2 한국어 패치

기존 번역을 보완한 통합 XML 패치입니다. 기본판은 굴림(Gulim), 선택판은 Pretendard를 사용하며 두 판의 문구·배치는 같고 굴림판에만 제한된 메뉴 굵기 보정을 적용합니다. 바이너리 실행 파일·DLL·TTF·이미지·저장 게임·개인 설정은 저장소에 포함하지 않으며, 선택용 최신 PC 최적화 도구(`ZT2-ModernPC-Optimizer.ps1`)만 일반 텍스트 PowerShell 스크립트로 함께 제공합니다.

## 이번 변경

- 메뉴와 패널 글자가 고해상도에서 축소되는 문제를 완화하도록 `MaxFontScalingResolution`을 600에서 20000으로 복원했습니다. 그 밖의 로케일 설정과 `disableTextEditExtension="true"`는 유지합니다.
- 주피디아 팝업·툴팁 8곳의 ‘동물원 백과사전’을 ‘주피디아’로 통일하고 조사를 수정했습니다.
- 기본 게임·공식 확장팩 목차 60개와 공식 다운로드 팩 목차 9개를 전용 목차 경로로 묶었습니다. 루트는 하나로 유지하고 시작 안내를 맨 위에, 나머지는 각 분류 안에서 한글 제목 기준 가나다순으로 정렬합니다. 항목 ID·링크·분류 관계·버전 조건은 유지합니다.
- 상단 ‘주피디아’ 제목을 금색 탭 안에서 가운데로 배치했습니다.
- 동물·생물 페이지의 사실 제목 218곳(공식 177곳 + Blue Planet 41곳)을 ‘이름에 대한’ / ‘재밌는 사실’로 나누어 명시적인 줄바꿈을 넣고 제목 칸 폭을 236으로 통일했습니다.
- 기본판의 입력창 등 남은 글꼴 설정도 굴림으로 통일했습니다.
- 기존 `lang`/`config` 패치(`ZZZZZZKorlang<날짜>.z2f`)에도 공식 확장팩(`Extinct Animals`·`Dino Danger Pack` 등)·어워드·크레딧 한국어 번역을 역이식했습니다(63개 파일, 교체 1,708건·추가 173건).
- 보완판은 `Complete-Gulim` / `Complete-Pretendard` 이름으로 구분하며, 선택형 모듈 애드온 3종(`ZZZZZZZKorlang<날짜>-Addon-Bugfix-ModernPC.z2f`, `ZZZZZZZKorlang<날짜>-Addon-RR-Zoopedia.z2f`, `ZZZZZZZKorlang<날짜>-Addon-BluePlanet-Zoopedia.z2f`)과 최신 PC 최적화 스크립트(`ZT2-ModernPC-Optimizer.ps1`)를 함께 배포합니다.
- 굴림판은 패키지의 BFFont와 `ui.xml`·`*_ui.xml`·`ui2.xml`·`ui_rr.xml`·`zzz_ui_patched_rr.xml`의 일반 font 내용을 빌드 단계에서 굵게 처리합니다(총 28개 파일). Pretendard판은 제목·헤더·탭·주요 메뉴 버튼(`color_mainmenu` 및 14pt 이상)을 Bold로 통일하고 9~12pt 알림 티커·관람객 생각·안내·저작권 문구를 Regular로 정리해 2단계 굵기 체계를 맞춥니다. 또한 `ui/layout/ingameoptions.xml`의 하드코딩된 가짜 그림자 5개를 숨겨 인게임 글꼴 그림자 끄기 설정이 정상 반영되도록 수정했습니다.
- **버그 수정 및 최신 PC 인게임 애드온 (`Addon-Bugfix-ModernPC`)**:
  - 화석 조립 해제 버그 3중 원인 해결: `freeform_mode.xml`·`challenge_mode.xml`·`campaign_mode.xml`의 `ZTPuzzleMgr` `saveable="true"` 및 `configData="config/puzzlemgr.xml"` 보존, `ui/modes/modes.xml` `ZTPuzzleMode` `snapDistance` `0.25 -> 0.45`·`autoExitDelay` `20 -> 2`(`ZTCloningGestureMode` `20 -> 4`), `ui/hotkeys/hotkeys.xml` `<puzzlemode>` 내 `Ctrl-R`(`ZT_RESET_PUZZLE`) 제거.
  - 바닐라 버그 및 최신 GPU/카메라 개선: `RecyclingBin_df.xml` 재활용품 수거함 수익 버그(`type="debit" -> type="credit"`), `ui/options/settings.xml` >2GB VRAM 환경의 `lowmem` 저화질 강등 방지(`terrainTextureSize`/`objectTextureDetail` `lowmem="2"`) 및 세부 오브젝트(`detailObjects` `high="2"`)·`specularEffects`/`screenDetail`(`high="1"`) 프리셋 수정, `config/graphics.xml` 기본 4K(`3840x2160`·32비트·안티앨리어싱 활성), `config/pathfindermgr.xml` 길찾기 예산 상향, `world/cameras/`(`overheadcam.xml`·`fpscam.xml`·`puzzlecam.xml`) 줌·시야 확장(명성 별 UI `<frustum>` 유지), Radical Remake·Blue Planet 비충돌.
- **Windows 10/11 최신 PC 최적화 스크립트 (`ZT2-ModernPC-Optimizer.ps1`)**:
  - 4GB Large Address Aware PE 패치, 16:9/21:9 와이드스크린 비율 제한 해제, High-DPI 마우스 오프셋 보정(`~ HIGHDPIAWARE`), 고성능 외장 GPU 우선 지정(`UserGpuPreferences`), 4K(`3840x2160`) 포함 모니터 원본 네이티브 해상도 자동 적용(`-Width`/`-Height` 수동 지정 가능) 및 `options.xml` 최고 화질·안티앨리어싱 설정(기존 `uiTextShadows` 보존), DXVK(`x32\d3d9.dll`, 기본 최대 120 FPS·2048MB VRAM·AF 16x·SampleRateShading `dxvk.conf`) 자동 설치, `zWidescreen.z2f` 공존 시 16:9 frustum 자동 호환 병합, `-Pretendard`·`-InstallKoreanPatch` 및 `-Restore` 롤백 지원.

**굵기 보정은 전체 게임 UI나 모든 본문을 포괄하지 않습니다.** 패키지 밖 UI, 주피디아 본문, 기존 부분 강조 및 동적 서식은 기존 굵기가 남을 수 있습니다. 검증하지 않은 게임 리소스를 추가로 덮어쓰지는 않습니다.

**기본 목차는 공식 팩 기준이며, Radical Remake 바위(8토픽)와 Blue Planet·내장 비공식 모드(80토픽) 목차는 아래의 선택형 주피디아 애드온 파일로 분리 제공합니다.** 다른 외부 모드가 추가하는 목차 XML은 자동으로 포함하지 않으며, 해당 모드와의 추가 호환 작업이 필요할 수 있습니다.

## 설치

GitHub Releases에서는 KST 빌드 날짜(`YYYY-MM-DD`)가 `<날짜>` 위치에 자동으로 붙어 배포됩니다. (오프라인 로컬 빌드 시 기본 `--date` 값은 재현성을 위해 `2026-10-11`입니다.)

| 판 | 파일 (`<날짜>`는 `YYYY-MM-DD`) | 글꼴·설치 준비 |
|---|---|---|
| 공식 콘텐츠 보완·굴림 (권장) | `ZZZZZZKorlang<날짜>-Complete-Gulim.z2f` | Windows 굴림 (단독 설치) |
| 공식 콘텐츠 보완·프리텐다드 | `ZZZZZZKorlang<날짜>-Complete-Pretendard.z2f` | [Pretendard 정적 TTF Regular·Bold](https://github.com/orioncactus/pretendard) 설치 (단독 설치) |
| 기존 패치 | `ZZZZZZKorlang<날짜>.z2f` | Windows 굴림 (단독 설치, `Extinct Animals` 등 역이식 포함) |
| 버그 수정·최신 PC 애드온 (권장 선택) | `ZZZZZZZKorlang<날짜>-Addon-Bugfix-ModernPC.z2f` | 선택 설치: 보완판·기존판 모두와 함께 `zt.exe` 폴더에 배치 (RR·BP 비충돌) |
| 주피디아 애드온·RR 바위 (8토픽) | `ZZZZZZZKorlang<날짜>-Addon-RR-Zoopedia.z2f` | 선택 설치: 보완판(`Complete-*`)과 함께 `zt.exe` 폴더에 배치 |
| 주피디아 애드온·Blue Planet 등 (80토픽) | `ZZZZZZZKorlang<날짜>-Addon-BluePlanet-Zoopedia.z2f` | 선택 설치: 보완판(`Complete-*`)과 함께 `zt.exe` 폴더에 배치 |
| 최신 PC 최적화 스크립트 | `ZT2-ModernPC-Optimizer.ps1` | Windows 10/11 PowerShell 실행 (`-InstallKoreanPatch`, `-Restore` 지원) |

1. 게임을 종료합니다.
2. 이전 한국어 패치와 보충 파일을 백업 후 게임 설치 폴더에서 빼 둡니다.
3. 위 기본판/보완판 **세 파일 중 하나만** `zt.exe`가 있는 폴더에 넣습니다. 압축을 풀지 않습니다.
4. `ZZZZZZZKorlang<날짜>-Addon-Bugfix-ModernPC.z2f`는 필요에 따라 기본판과 보완판 어느 쪽과도 함께 넣을 수 있습니다. 주피디아 애드온(`Addon-RR-Zoopedia`, `Addon-BluePlanet-Zoopedia`)은 보완판을 선택한 경우에만 필요에 따라 함께 넣으며, 애드온 파일명(`ZZZZZZZ...`)이 본 패치(`ZZZZZZ...`)보다 뒤에 로드되어 공식 목차의 가나다순 사이에 보간 병합됩니다.
5. 게임을 다시 실행해 메뉴·주피디아와 사용하는 콘텐츠를 확인합니다.

### 최신 PC 최적화 도구 사용 예 (`ZT2-ModernPC-Optimizer.ps1`)

```powershell
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1 -InstallKoreanPatch
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1 -InstallKoreanPatch -Pretendard -ReShade -UpscaleUi
powershell -ExecutionPolicy Bypass -File .\ZT2-ModernPC-Optimizer.ps1 -Restore
```

- 기본 실행 시 게임 폴더(`zt.exe`)를 찾은 뒤 `zt.exe.bak`·`options.xml.bak`·`d3d9.dll.bak` 백업을 만들고 4GB LAA·와이드스크린 해제·High-DPI 보정·고성능 외장 GPU 우선 지정·4K 포함 모니터 네이티브 해상도 적용·최고 화질·안티앨리어싱·DXVK 120FPS/AF 16x/SampleRateShading 래퍼·`zWidescreen.z2f` 호환 점검 및 바탕화면 원클릭 업데이터(`ZT2 최신 패치 적용.lnk`, `-SkipDesktopUpdater`로 생략 가능)를 적용합니다.
- `-InstallKoreanPatch`를 함께 주면 기존 `*Korlang*.z2f`를 `_backup_korlang` 폴더로 옮기고 최신 릴리즈의 보완판과 `Addon-Bugfix-ModernPC`(감지 시 RR/BP 주피디아 애드온 포함)를 자동 설치합니다.
- `-Pretendard`를 함께 주면 공식 Pretendard 정적 TTF(`Regular`·`Bold`)를 Windows에 자동 설치하고 `Complete-Pretendard.z2f`를 선택합니다.
- `-ReShade`를 함께 주면 DXVK(Vulkan) 위에서 동작하는 공식 ReShade Vulkan 레이어와 SweetFX SMAA 후처리 안티앨리어싱 프리셋을 무인 설치합니다(인게임 `Home` 키로 오버레이 확인 가능).
- `-UpscaleUi`를 함께 주면 `ZT2-HD-UI-Upscaler.ps1`을 호출해 로컬 설치 `.z2f`의 2D UI `.dds` 텍스처를 Real-ESRGAN(Vulkan)으로 4배 AI 업스케일(RGB+알파 실루엣)하고 활성 UI XML의 `<BFRect>` 좌표를 4배로 동기화한 `ZZZZZZZZ_LocalHD_UI.z2f`를 로컬 생성합니다(SHA256 캐시 지원, `-Clean` 단독 제거 가능).
- `-Restore`를 주면 백업한 원본 파일과 High-DPI·GPU 우선 지정 레지스트리, ReShade 설정, `ZZZZZZZZ_LocalHD_UI.z2f`, 원클릭 업데이터 및 호환 브리지를 원래대로 되돌립니다.

보완판에는 기존 번역이 포함됩니다. 기존판과 보완판을 함께 설치하지 마십시오. 기존판은 보완판의 목차·레이아웃·locale 변경을 포함하지 않으므로 주피디아 애드온이 필요하지 않습니다(기존판에서는 외부 모드 자체 목차가 그대로 사용됩니다). 파일 날짜는 KST 기준 빌드 날짜(`YYYY-MM-DD`)가 자동 적용됩니다.

## 번역 기준과 출처

기존 한글판의 표현을 바탕으로 같은 동물·시설의 이름을 제목·툴팁·본문·사진 목표·기념품에서 맞춥니다. 주피디아·관람객·우리·동물원 명성 등의 용어를 통일하고, 자유 울타리 모드와 자유 게임 모드를 구별합니다. 제품 이름은 영어 고유명사로 유지합니다. 신생대 시대 이름은 팔레오세·에오세·올리고세·마이오세·플라이오세·플라이스토세·홀로세를 사용합니다. 상세 기준과 과학 교정 출처는 [TERMINOLOGY.md](TERMINOLOGY.md)를 참고하십시오.

주피디아 일반 본문은 크기 10, 본문·학명·링크 색은 #3C3626입니다. 링크 동작과 보존 상태 색은 유지합니다. 이 색은 기본 게임의 밝은 배경용입니다.

- 기존 번역과 배포 기반: [hijae/ZT2KorLang](https://github.com/hijae/ZT2KorLang) (본 저장소는 단독 릴리즈로 유지·배포합니다).
- 초기 한국어 작업: **GaMERCaT**. [원 카페 글](https://cafe.naver.com/newzootycooncafe/187)의 기여를 존중합니다.
- 글꼴: [Gulim — Microsoft](https://learn.microsoft.com/en-us/typography/font-list/gulim), [Pretendard — orioncactus](https://github.com/orioncactus/pretendard).
- **AI 사용:** Codex와 Antigravity를 이용해 XML 수정·표현 검토·버그 수정 애드온·최적화 스크립트·빌드·자동 검사를 진행했습니다. 아래에 명시한 게임 화면은 사용자가 확인했습니다.

게임 내 저작권·상표 고지와 기존 번역자의 기여를 유지합니다. 이 문서는 이용 조건을 새로 정하지 않습니다.

## 빌드와 검증

Python 표준 라이브러리로 빌드하며, 저장소 루트 또는 `Korean` 폴더에서 실행합니다.

```text
python3 Korean/build_patch.py --check
python3 Korean/build_patch.py --edition legacy
python3 Korean/build_patch.py
python3 Korean/build_patch.py --font pretendard
python3 Korean/build_patch.py --edition bugfix-modernpc
python3 Korean/build_patch.py --edition rr-zoopedia
python3 Korean/build_patch.py --edition bp-zoopedia
python3 Korean/build_patch.py --check --write-release-notes Korean/release_notes.md
python3 -m unittest discover -s Korean -v
```

`--date YYYY-MM-DD`로 파일명 날짜를 지정할 수 있고(오프라인 기본 날짜는 재현성을 위해 `2026-10-11`), `--output-dir PATH`로 `.z2f` 출력 경로를 분리할 수 있습니다. 워크플로는 `pull_request`에서 단위 테스트·기존판 호환 검사·보완판/애드온 빌드를 사전 검증하고, `main` 브랜치 `push` 시 KST 날짜(`YYYY-MM-DD`) 기준으로 `legacy_release`가 원격 태그를 최신 커밋으로 갱신하고 기존판과 릴리즈 노트(`bodyFile`)를 올린 뒤 `complete_release`가 보완판 2종·애드온 3종(`Bugfix-ModernPC`, `RR-Zoopedia`, `BluePlanet-Zoopedia`)·`ZT2-ModernPC-Optimizer.ps1`을 이어서 첨부합니다. 각 단계별 실패 시 실행 요약에 실패 지점과 점검 안내를 표시합니다.

검토 소스는 언어 XML 332개·UI XML 97개·설정 XML 2개, 총 431개입니다. 기존 저장소 XML과 합친 통합본은 485개 항목(언어 XML 386개)을 포함합니다. 매니페스트의 해시·XML 구문·ID·형식 토큰·참조·구조를 검증하며, `source/`와 기존 소스를 모두 LF로 정규화해 비교합니다. Pretendard 선택은 허용된 글꼴 속성·태그·본문 변경 여부를 검증하며, 굴림 선택은 검증 후 제한된 굵기 변환을 추가로 수행합니다. 기존판은 매니페스트 검증을 건너뛰고 현재 `lang/`·`config/` 아래 일반 파일(`.DS_Store` 자동 제외)을 경로 안전 검사 후 바이트 그대로 묶습니다. 파일 개수·해시를 고정하지 않고 XML 구문 검사·글꼴 변환·줄바꿈 정규화도 하지 않습니다. 빌드 산출물(`.z2f`)에는 문서·검사 스크립트를 넣지 않습니다.

자동 검사 36개는 기존 30개 검증(배포 분리, `--output-dir` 출력 분리, `.DS_Store` 제외, `ui2.xml`/`ui_rr.xml`/`zzz_ui_patched_rr.xml` 굵기 보정 및 `<font/>` 자기 닫힘 안전성, TOC 동일 파일 중복 0건, 2종 주피디아 애드온 빌드·정렬·언어 매핑 일관성, 통합 386개 언어 XML 내 `aa_*`/`zz_*` 충돌 0건, `font_probe` 문자 수집 범위)에 더해 `Bugfix-ModernPC` 12종 XML 빌드·매니페스트 비충돌·화석/재활용품/VRAM 불변식, 애드온 경로 검증 거부 규칙, `--write-release-notes` CLI, `ZT2-ModernPC-Optimizer.ps1` UTF-8 BOM/CRLF/패치 바이트 무결성, 기존판 역이식 한글 커버리지와 `lang/1033/*.xml` 전수 XML 파싱을 확인합니다. 6종 산출물의 CRC·파일 내용·반복 빌드 재현성을 별도로 확인합니다. 자세한 결과는 [validation_summary.json](validation_summary.json)에 기록합니다.

사용자는 이전 프리텐다드 선명도 개선, 목차 단일화와 제목 좌우 정렬을 확인했고 굴림 시험본의 굵기도 양호하다고 보고했습니다. 이후 기존 강조·동적 서식 보존 방식과 신규 애드온(`Addon-Bugfix-ModernPC`), 최적화 스크립트(`ZT2-ModernPC-Optimizer.ps1`)가 통합되어 배포되며, 사용 환경에 따라 이상이 있을 경우 `-Restore` 옵션이나 애드온 파일 분리로 즉시 복구·점검할 수 있습니다. 사용자는 여러 해상도에서 얇음이 비슷했다고 보고했으며, 모든 저해상도 화면에서 잘림이 없다는 검증이나 전수 인게임 시나리오 실행을 완료한 것은 아닙니다.

남은 확인 대상은 동물 정보·메인 메뉴·하단 패널·확인창·주피디아 본문, 돈·상태 숫자, 긴 툴팁과 800×600/1024×768의 잘림입니다. 모든 페이지·캠페인·저장/불러오기·다른 PC의 실행을 검증했다고 주장하지 않습니다.

기존 `lang/1033/aa_entity_foliage_rr.xml`의 고아 닫는 태그 구문 오류와 `lang/1033/speciessurvival_entries_cp2_edits.xml`의 중복 속성 오류는 교정되어 기존판과 보완판 모두에 XML 구문 오류가 남지 않습니다. 바이너리 실행 파일 변경본은 배포하지 않으며, 필요한 실행 파일 패치는 사용자가 직접 실행하는 `ZT2-ModernPC-Optimizer.ps1`을 통해 백업 후 로컬 적용합니다.

### 공통 화면 배치 조정

- 1024×768에서 긴 주피디아 제목이 불필요하게 줄바꿈되지 않도록 재미있는 사실 제목 칸을 176에서 236으로 넓혔습니다. 300 폭의 기존 열 안에서 아이콘 64와 제목 236을 배치합니다.
- 목차 행 높이를 12에서 16으로, 클릭 영역 폭을 180에서 200으로 조정했습니다. 환영 목차 이름과 본문은 원래 문구를 유지합니다.
- 기존 공통 레이아웃을 조정했으며 XML 자체에 자동 화면 비율 감지 기능은 추가하지 않았습니다. 사용자가 로컬 수정본을 확인하고 수용했으나, 모든 페이지를 4:3과 16:9에서 전수 검증한 것은 아닙니다.
