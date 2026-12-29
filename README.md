# EV6 주차 찾기 — EV6ParkingFinder (iOS 17+, SwiftUI)

2023년식 기아 EV6 지하 주차장에서 **내 차가 어디 있는지** 다시 찾아가기 위한 진짜 아이폰 네이티브 앱입니다.
차를 세우고 내릴 때의 **보행 경로를 걸음·방향·고도로 기록**해 두었다가, 돌아올 때 **출구에서 내 차까지 화살표로 거꾸로 안내**합니다. 야외·지상 주차장은 **GPS 좌표**로 직선 안내합니다.

> 기아 커넥트/어라운드뷰 카메라 영상은 차량 보안상 외부 앱이 가져올 수 없어서, 순정 카메라 대신 **아이폰의 기압계·만보계·자이로·나침반·GPS**를 사용합니다.

---

## ✨ 기능

| 탭 | 기능 |
|---|---|
| **🚗 주차 기록** | 층수 선택(B1~B5·지상) + **기압계 자동 층수 배지**(기준점 리셋·층고 2.4~4.2m 조절) · 구역/기둥/메모 입력 · **카메라/사진 보관함으로 기둥 사진 1장** 첨부 · **📍 GPS 주차 저장** · **🚶 보행 경로 기록 시작/종료** + 실시간 경로 캔버스 미니맵 |
| **🧭 화살표 안내** | **🛰️ GPS 직선 안내(야외·지상)** ↔ **🚶 지하 경로 역추적(실내)** 전환 · 다크 나침반 HUD 위 부드럽게 회전하는 큰 화살표 · 남은 거리·걸음 수·예상 시간 · 단계별 역추적 안내(현재/다음/전체 목록) · 도착하면 기둥 사진 카드 · **Apple / 카카오 / 네이버 지도 길찾기 링크** |
| **🕘 기록 & 단축어** | 최근 주차 이력 **15건**(층수·구역/기둥·메모·사진 썸네일·GPS/경로 배지, 안내 보기, 스와이프 삭제) · **CarPlay/블루투스 연결 해제 시 `ev6parking://park` 자동 실행 단축어 설정 방법** 내장 |

### 어떻게 동작하나요?

- **지하 층수 자동 추정** — `CMAltimeter` 상대 고도 변화 ÷ 층고(기본 3.0m)로 현재 위치 층을 추정합니다. "기준점 리셋"으로 지금 위치를 기준층(0m)으로 잡고, 배지의 "적용"을 누르면 추정한 층을 내 차 층수로 반영합니다. (기준 B1에서 6m 내려가면 B3)
- **보행 경로 기록** — `CMPedometer` 걸음 수·보행 거리 + `CLLocationManager` 나침반 헤딩(방위)로 한 걸음마다 위치를 적분(PDR)합니다. `CMMotionManager` 자이로 자세(`attitude.yaw`)는 나침반이 아직 보정되지 않았을 때 방위 보조와 기기 움직임 감지에 씁니다. 진행 방향이 **35° 이상** 바뀌면(같은 편차가 2회 연속) 그 지점에 **코너 노드**를 자동으로 분리합니다.
- **지하 경로 역추적** — 기록한 경로(내 차 → 코너들 → 출구)를 뒤집어 **출구 → … → 내 차** 구간 목록을 만듭니다. 각 구간의 방위·거리로 "좌회전 → 동쪽으로 8m" 같은 안내 문장을 만들고, 만보계로 잰 구간 이동 거리로 남은 거리·걸음 수를 줄여 가며 화살표를 돌립니다. 구간 거리에 도달하면 자동으로 다음 단계로 넘어가고, 버튼으로 직접 넘길 수도 있습니다.
- **GPS 직선 안내** — 저장한 내 차 좌표까지 **Haversine 거리**와 **Bearing 방위각**을 계산해, 기기 헤딩 기준으로 화살표를 회전시키고 "북동 1시 방향 · 약 58걸음"처럼 보여 줍니다.
- **저장** — 모든 기록·사진·초안은 앱 내부 `Application Support/EV6ParkingFinder/`에 `Codable` JSON과 JPEG 파일로 저장됩니다. (UserDefaults에는 마지막 층수·층고만)

---

## 📁 프로젝트 구조

```
ev6-parking-ios/
├── project.yml                              # XcodeGen 스펙 (xcodegen generate → EV6ParkingFinder.xcodeproj)
├── EV6ParkingFinder/
│   ├── EV6ParkingFinderApp.swift            # @main, ev6parking://park Deep Link 처리
│   ├── Info.plist                           # 한국어 권한 안내 4종 + URL Scheme + 지도 앱 스킴
│   ├── Models/
│   │   └── ParkingModels.swift              # GarageFloor, GeoMath(Haversine/Bearing), RoutePoint, CornerNode,
│   │                                        # WalkingRoute(역추적 구간 계산), ParkingRecord, ParkingDraft, ParkingStore
│   ├── Services/
│   │   └── MotionTrackingService.swift      # CMAltimeter 층수 추정 · CMPedometer+CMMotionManager 보행 기록 ·
│   │                                        # 코너 검출(35°) · CLLocationManager GPS/나침반
│   ├── Views/
│   │   ├── ContentView.swift                # 하단 탭 3개
│   │   ├── RecordView.swift                 # 🚗 주차 기록 + 미니맵 Canvas + CameraPicker
│   │   ├── CompassGuideView.swift           # 🧭 화살표 안내 + 다크 나침반 HUD + 지도 링크
│   │   └── HistoryView.swift                # 🕘 기록 15건 + 단축어 설정 안내
│   └── Assets.xcassets/                     # AppIcon(1024), AccentColor, LaunchBackground
└── .github/workflows/build-ipa.yml          # macos-15 + xcodegen + xcodebuild → unsigned .ipa 아티팩트
```

- 번들 ID: `com.bubuli0206.ev6parkingfinder` · 배포 최소 버전: **iOS 17.0** · 지원 기기: iPhone (세로)
- URL Scheme: `ev6parking://park` (보행 경로 기록 자동 시작), `ev6parking://guide` (화살표 안내 탭 열기)

---

## ⚙️ 1단계 — GitHub Actions로 `.ipa` 빌드 (Mac 없이)

이 저장소는 **GitHub Actions `macos-15` 러너**에서 XcodeGen으로 프로젝트를 만들고, 서명 없는(`CODE_SIGNING_ALLOWED=NO`) `.ipa`를 아티팩트로 올립니다.

저장소: <https://github.com/bubuli0206-tech/ev6-parking-finder> (Public)

1. GitHub 저장소의 **Actions** 탭 → 왼쪽 **Build Unsigned IPA** → **Run workflow** (또는 `main` 브랜치에 push하면 자동 실행)
2. 초록색 체크가 뜨면 실행 결과 화면 아래 **Artifacts**에서 **`EV6ParkingFinder-unsigned`**를 받습니다.
   - 받은 zip을 풀면 **`EV6ParkingFinder-unsigned.ipa`** 파일이 나옵니다.
   - 실패했다면 같은 화면의 **xcodebuild-log** 아티팩트(또는 `gh run view --log-failed -R bubuli0206-tech/ev6-parking-finder`)로 원인을 볼 수 있습니다.
3. CLI에서 받으려면:
   ```bash
   gh run list -R bubuli0206-tech/ev6-parking-finder
   gh run download -R bubuli0206-tech/ev6-parking-finder -n EV6ParkingFinder-unsigned -D ./ipa
   ```

로컬 Mac이 있다면:

```bash
brew install xcodegen
xcodegen generate
open EV6ParkingFinder.xcodeproj     # Xcode에서 실행하거나
xcodebuild -project EV6ParkingFinder.xcodeproj -scheme EV6ParkingFinder -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO build
```

---

## 🪟 2단계 — 윈도우 PC에서 Sideloadly로 아이폰에 설치

> 서명 없는 `.ipa`는 Sideloadly가 **내 Apple ID(무료도 가능)** 로 그 자리에서 서명해 아이폰에 설치합니다. Mac은 필요 없습니다.

### 준비물

1. **Windows 10/11 PC**와 아이폰을 연결할 **USB(또는 Lightning) 케이블**
2. **Apple Devices 앱** (Microsoft Store에서 `Apple Devices` 검색해 설치) — 아이폰 인식 드라이버와 `Apple Mobile Device Service`를 넣어 줍니다. (iTunes를 Microsoft Store 버전으로 설치해도 됩니다)
3. **Sideloadly** — <https://sideloadly.io> 에서 Windows용 설치 파일 다운로드 후 설치
4. **`EV6ParkingFinder-unsigned.ipa`** — 위 Actions 아티팩트에서 받은 파일

### 설치 순서

1. **아이폰 준비**
   - 설정 → 일반 → 정보에서 iOS 버전이 **17.0 이상**인지 확인
   - 케이블로 PC에 연결 → 아이폰에 뜨는 **"이 컴퓨터를 신뢰하시겠습니까?" → 신뢰** → 암호 입력
2. **Sideloadly 실행**
   - `IPA` 칸에 `EV6ParkingFinder-unsigned.ipa` 파일을 **끌어다 놓기**
   - `Apple ID` 칸에 **본인 Apple ID** 입력 (무료 계정 가능)
   - 기기 목록에 내 아이폰이 보이는지 확인 (안 보이면 Apple Devices 앱을 한 번 실행해 기기 연결을 확인)
3. **Start(시작)** 클릭
   - Apple ID 암호를 묻습니다. 2단계 인증이 켜져 있으면 **Sideloadly 창에 뜨는 6자리 인증 코드** 입력(또는 앱 전용 암호) 안내를 따릅니다.
   - "Signing / Installing"이 끝나면 **Done** 이 뜹니다.
4. **아이폰에서 개발자 신뢰하기** (처음 한 번)
   - 설정 → 일반 → **VPN 및 기기 관리** → DEVELOPER APP 아래 **내 Apple ID** → **"EV6 주차" 신뢰**
   - iOS 16 이상은 **개발자 모드**도 켜야 합니다: 설정 → 개인정보 보호 및 보안 → 맨 아래 **개발자 모드** → 켬 → 재시동 후 확인
5. **첫 실행 권한 허용** (매우 중요)
   - **위치**: "앱을 사용하는 동안 허용" + **정확한 위치** 켜기
   - **동작 및 피트니스**: 허용 (기압계·만보계·나침반에 필수)
   - **카메라**: 허용 (기둥 사진 촬영 시)

### 무료 Apple ID 주의사항

- 무료 Apple ID로 서명한 앱은 **7일 뒤 만료**됩니다. 만료되면 앱이 안 열리니, Sideloadly로 **같은 `.ipa`를 다시 설치**(재서명)해 주세요. (앱 안의 주차 기록은 앱을 삭제하지 않는 한 유지됩니다)
- 무료 계정은 동시에 서명된 앱이 최대 3개까지입니다.
- 앱 번들 ID가 이미 등록된 무료 계정에서 충돌하면 Sideloadly의 **Bundle ID** 값을 `com.bubuli0206.ev6parkingfinder` → 다른 값(예: `com.bubuli0206.ev6park.<숫자>`)으로 바꿔 설치하세요.
- 유료 Apple Developer 계정이 있다면 같은 `.ipa`를 Sideloadly에 넣어 **1년**짜리로 서명할 수 있습니다.

---

## 🧭 3단계 — 사용 방법

### A. 지하 주차장 (핵심 기능)

1. 주차 후 시동을 끄고 내리기 전에 **🚗 주차 기록** 탭을 엽니다.
2. **층수**에서 지금 주차한 층(예: `B2`)을 고릅니다. 기압계가 지난 기준점과 비교해 다른 층을 추정하면 배지에 `📊 기압계 추정 B2 · 적용`이 뜹니다 → **적용**을 누르면 층수와 기준점이 함께 맞춰집니다. (처음 쓰거나 기준이 이상하면 **기준점 리셋**)
3. **🚶 보행 경로 기록 시작**을 누릅니다. (이 순간 기압계 기준점 = 선택한 층, 내 위치 = 원점)
4. 차에서 내려 **엘리베이터·출구까지 걸어갑니다.** 화면의 미니맵에 경로와 코너 노드가 실시간으로 그려집니다.
5. 도착지에 서서 **🚶 보행 경로 기록 종료**를 누릅니다. → `기록된 보행 경로 · 42m · 61걸음 · 코너 2개` 요약이 뜹니다.
6. 구역/기둥 번호/메모를 적고, **📷 카메라로 촬영** 또는 **🖼 사진 보관함**으로 기둥 표지판 사진 1장을 붙입니다.
7. **💾 주차 위치 저장**을 누릅니다.

### B. 다시 찾을 때 (지하)

1. **🧭 화살표 안내** 탭 → **🚶 지하 경로 역추적 (실내)** 선택
2. 출구/엘리베이터에 서서 아이폰을 들고, **큰 화살표**가 가리키는 방향으로 걷습니다.
   - 위쪽: 지금 안내 ("좌회전 → 동쪽으로 8m"), 아래쪽: 다음 구간과 남은 거리·걸음 수
   - **✅ 도착했어요 · 다음 단계**를 누르거나, 구간 거리만큼 걸으면 자동으로 다음 단계로 넘어갑니다.
   - 화면 아래 **단계별 역추적 안내** 목록에서 전체 순서를 미리 볼 수 있습니다.
3. 마지막 구간에 도착하면 **🎉 내 차에 도착했어요!** 카드에 저장해 둔 층수·구역·기둥·메모·기둥 사진이 뜹니다.
4. 지도 앱으로 크게 보고 싶으면 **Apple 지도 / 카카오맵 / 네이버 지도** 버튼을 누릅니다.

### C. 야외·지상 주차장 (GPS)

1. 차를 세운 자리에서 **🚗 주차 기록** 탭 → **📍 GPS 주차 저장** (현재 GPS 좌표가 저장되며 바로 기록에 남습니다)
2. **🧭 화살표 안내** 탭 → **🛰️ GPS 직선 안내 (야외·지상)** → 화살표와 남은 거리·걸음 수를 보며 걷습니다.

### D. CarPlay·블루투스 끊김 자동 실행 (아이폰 단축어)

차 시동을 끄고 내리면 CarPlay(또는 EV6 블루투스)가 끊깁니다. 그 순간 자동으로 앱이 열려 **보행 경로 기록을 자동 시작**하게 할 수 있습니다.

1. 아이폰 **단축어** 앱 → 하단 **자동화** 탭 → 오른쪽 위 **＋**
2. **CarPlay** → **연결 해제될 때** (블루투스라면 **Bluetooth** → EV6 차량 → **연결 해제될 때**) → **즉시 실행**
3. **동작 추가** → **URL 열기** 검색 → 주소에 **`ev6parking://park`** 입력
4. **완료** → 자동화가 켜져 있는지 확인

> 앱을 직접 한 번 열어 위치·동작 권한을 허용해 둬야 자동 실행 때 바로 기록이 됩니다. 자동 실행되면 🚗 주차 기록 탭 위에 **⚡ 단축어 자동 실행** 배너가 뜨고 경로 기록이 시작됩니다. 도착하면 **기록 종료** → 구역/기둥 입력 → **저장**.

---

## ⚠️ 알아 두면 좋은 점 (한계)

- **실기기 필요**: 기압계·만보계·나침반은 시뮬레이터에 없습니다. 반드시 아이폰에서 실행하세요.
- **보행 추적은 추정(PDR)** 입니다. 30~60m 정도의 지하 주차장 이동에서 잘 맞지만, 많이 돌아다니거나 뛰면 오차가 쌓일 수 있습니다. 기록할 때 너무 빠르게 돌지 말고 **아이폰을 세로로 들고** 걸어 주세요.
- 나침반이 보정되지 않으면 HUD에 "나침반을 보정하는 중" 안내가 뜹니다. 아이폰을 **8자 모양으로 흔들면** 금방 잡힙니다. 금속 기둥·차 가까이에서는 방위가 흔들릴 수 있습니다.
- **지하에서의 층수는 기압(고도) 변화 기반 추정**이라 실제 층과 1개 정도 다를 수 있습니다. 자동 승강기를 타면 고도가 변해 추정이 틀어질 수 있으니, 그때는 **기준점 리셋**을 누르세요.
- 보행 경로 기록 중에는 **앱을 화면에 띄워 둔 채** 걷는 것을 권장합니다. (화면이 꺼지면 걸음 업데이트가 늦게 올 수 있음)
- 카메라 촬영은 실기기에서만 됩니다. 시뮬레이터에서는 사진 보관함만 열립니다.
- 앱은 인터넷 서버를 사용하지 않습니다. 모든 기록은 **아이폰 내부**에만 저장됩니다.

---

## 🛠 정적 검증

이 저장소는 Linux 환경에서도 Python 스크립트(`scripts/static_check.py`)로 다음을 점검할 수 있습니다: Swift 파일의 중괄호·딸기 호·문자열 보간 균형, `Info.plist` 키와 URL Scheme, `project.yml` 스키마, `.github/workflows/build-ipa.yml` YAML 문법, 모델·서비스·뷰 간 타입/멤버 참조. 실제 컴파일은 GitHub Actions의 macOS 러너에서 수행됩니다.
