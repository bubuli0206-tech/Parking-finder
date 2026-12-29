#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
EV6ParkingFinder 정적 점검 스크립트 (Linux/macOS 공용, 외부 패키지: PyYAML 만 사용)

검사 항목
  1. Info.plist 파싱 + 필수 권한 문구(한국어)·URL Scheme(ev6parking) 확인
  2. project.yml / .github/workflows/build-ipa.yml YAML 문법과 핵심 키 확인
  3. 모든 .swift 파일: 주석·문자열 리터럴을 제거한 뒤 괄호/중괄호/대괄호 균형 검사
  4. Swift 파일별 import 적합성 (UIKit / Combine / CoreLocation / CoreMotion / PhotosUI)
  5. ParkingStore / MotionTrackingService 멤버 참조 검증 (store.xxx, tracker.xxx)
  6. 자체 정의 타입·멤버십 이니셜라이저 라벨/순서 검증
  7. Assets.xcassets JSON 및 AppIcon(1024x1024, 알파 없음) 확인
"""

import json
import os
import plistlib
import re
import sys

try:
    import yaml
except ImportError:  # pragma: no cover
    print("PyYAML 이 필요합니다: pip install pyyaml")
    sys.exit(2)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "EV6ParkingFinder")
ERRORS = []
WARNINGS = []


def error(msg):
    ERRORS.append(msg)
    print("  [FAIL]", msg)


def warn(msg):
    WARNINGS.append(msg)
    print("  [WARN]", msg)


def ok(msg):
    print("  [ OK ]", msg)


# ---------------------------------------------------------------------------
# Swift 토크나이저: 주석 / 문자열 리터럴을 공백으로 치환 (줄 번호는 유지)
# ---------------------------------------------------------------------------

def strip_swift(source):
    """주석과 문자열 리터럴 내용을 공백으로 바꾼 코드 뷰를 돌려준다.
    문자열 보간 \\( ... ) 은 괄호 균형 검사에 포함되도록 그대로 둔다."""
    out = []
    i = 0
    n = len(source)
    line = 1
    while i < n:
        ch = source[i]
        # line comment
        if ch == "/" and i + 1 < n and source[i + 1] == "/":
            j = source.find("\n", i)
            if j == -1:
                j = n
            out.append(" " * (j - i))
            i = j
            continue
        # block comment (nested)
        if ch == "/" and i + 1 < n and source[i + 1] == "*":
            depth = 1
            j = i + 2
            while j < n and depth > 0:
                if source[j] == "/" and j + 1 < n and source[j + 1] == "*":
                    depth += 1
                    j += 2
                elif source[j] == "*" and j + 1 < n and source[j + 1] == "/":
                    depth -= 1
                    j += 2
                else:
                    if source[j] == "\n":
                        line += 1
                    j += 1
            out.append("".join("\n" if c == "\n" else " " for c in source[i:j]))
            i = j
            continue
        # multiline string
        if source.startswith('"""', i):
            j = i + 3
            depth = 0
            while j < n:
                if source.startswith('"""', j) and depth == 0:
                    j += 3
                    break
                if source.startswith("\\(", j):
                    depth += 1
                elif source[j] == ")" and depth > 0:
                    depth -= 1
                if source[j] == "\n":
                    line += 1
                j += 1
            out.append('""' + "".join("\n" if c == "\n" else " " for c in source[i + 3:j - 3]) + '""')
            i = j
            continue
        # string literal
        if ch == '"':
            j = i + 1
            buf = ['"']
            while j < n:
                c = source[j]
                if c == "\\" and j + 1 < n:
                    if source[j + 1] == "(":
                        # interpolation: keep a placeholder marker
                        buf.append("(")
                        j += 2
                        continue
                    buf.append(" ")
                    j += 2
                    continue
                if c == '"':
                    buf.append('"')
                    j += 1
                    break
                if c == "\n":
                    line += 1
                buf.append(c if c in "()" else (" " if c != "\n" else "\n"))
                j += 1
            out.append("".join(buf))
            i = j
            continue
        if ch == "\n":
            line += 1
        out.append(ch)
        i += 1
    return "".join(out)


def check_balance(path, code):
    pairs = {")": "(", "]": "[", "}": "{"}
    stack = []
    line = 1
    for ch in code:
        if ch == "\n":
            line += 1
        elif ch in "([{":
            stack.append((ch, line))
        elif ch in ")]}":
            if not stack:
                error(f"{path}:{line}: 닫는 '{ch}' 에 짝이 되는 여는 괄호가 없음")
                return False
            open_ch, open_line = stack.pop()
            if open_ch != pairs[ch]:
                error(f"{path}:{line}: '{ch}' 가 {open_line}행의 '{open_ch}' 와 짝이 맞지 않음")
                return False
    if stack:
        open_ch, open_line = stack[-1]
        error(f"{path}:{open_line}: 여는 '{open_ch}' 가 닫히지 않음")
        return False
    return True


# ---------------------------------------------------------------------------
# 1. Info.plist
# ---------------------------------------------------------------------------

REQUIRED_PLIST_KEYS = [
    "NSLocationWhenInUseUsageDescription",
    "NSLocationAlwaysAndWhenInUseUsageDescription",
    "NSMotionUsageDescription",
    "NSCameraUsageDescription",
]


def check_info_plist():
    print("\n[1] Info.plist")
    path = os.path.join(APP, "Info.plist")
    try:
        with open(path, "rb") as fh:
            plist = plistlib.load(fh)
    except Exception as exc:
        error(f"Info.plist 파싱 실패: {exc}")
        return {}
    ok("Info.plist 파싱 성공")
    for key in REQUIRED_PLIST_KEYS:
        value = plist.get(key)
        if not isinstance(value, str) or len(value.strip()) < 10:
            error(f"Info.plist: {key} 권한 안내 문구가 없거나 너무 짧음")
        elif not re.search(r"[가-힣]", value):
            error(f"Info.plist: {key} 가 한국어가 아님")
        else:
            ok(f"{key}: {value[:26]}…")
    url_types = plist.get("CFBundleURLTypes", [])
    schemes = []
    for item in url_types:
        schemes.extend(item.get("CFBundleURLSchemes", []))
    if "ev6parking" not in schemes:
        error("Info.plist: URL Scheme ev6parking 이 CFBundleURLTypes 에 없음")
    else:
        ok("URL Scheme ev6parking 등록됨")
    queries = plist.get("LSApplicationQueriesSchemes", [])
    for scheme in ("nmap", "kakaomap"):
        if scheme not in queries:
            error(f"Info.plist: LSApplicationQueriesSchemes 에 {scheme} 누락")
    if "UILaunchScreen" not in plist:
        warn("UILaunchScreen 키 없음")
    for key in ("CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion"):
        if key not in plist:
            error(f"Info.plist: {key} 누락")
    return plist


# ---------------------------------------------------------------------------
# 2. YAML: project.yml, workflow
# ---------------------------------------------------------------------------

def check_yaml():
    print("\n[2] project.yml / build-ipa.yml")
    proj_path = os.path.join(ROOT, "project.yml")
    wf_path = os.path.join(ROOT, ".github", "workflows", "build-ipa.yml")

    try:
        with open(proj_path, encoding="utf-8") as fh:
            proj = yaml.safe_load(fh)
        ok("project.yml YAML 파싱 성공")
    except Exception as exc:
        error(f"project.yml 파싱 실패: {exc}")
        proj = {}

    if proj:
        if proj.get("name") != "EV6ParkingFinder":
            error("project.yml: name 이 EV6ParkingFinder 가 아님")
        targets = proj.get("targets", {})
        target = targets.get("EV6ParkingFinder")
        if not target:
            error("project.yml: targets.EV6ParkingFinder 없음")
        else:
            if target.get("type") != "application":
                error("project.yml: target type 이 application 이 아님")
            if target.get("platform") != "iOS":
                error("project.yml: platform 이 iOS 가 아님")
            srcs = target.get("sources", [])
            for src in srcs:
                src_path = os.path.join(ROOT, src.get("path", ""))
                if not os.path.isdir(src_path):
                    error(f"project.yml: sources 경로 없음 {src.get('path')}")
            settings = target.get("settings", {}).get("base", {})
            for key in ("PRODUCT_BUNDLE_IDENTIFIER", "INFOPLIST_FILE"):
                if key not in settings:
                    error(f"project.yml: target settings.{key} 누락")
            infoplist = settings.get("INFOPLIST_FILE")
            if infoplist and not os.path.isfile(os.path.join(ROOT, infoplist)):
                error(f"project.yml: INFOPLIST_FILE 경로 없음 {infoplist}")
            if "Info.plist" not in target.get("sources", [{}])[0].get("excludes", []):
                warn("project.yml: sources 에서 Info.plist 를 exclude 하지 않음 (리소스로 중복 포함될 수 있음)")
            if str(settings.get("GENERATE_INFOPLIST_FILE", "")).upper() != "NO":
                warn("project.yml: GENERATE_INFOPLIST_FILE: NO 권장")
        schemes = proj.get("schemes", {})
        if "EV6ParkingFinder" not in schemes:
            error("project.yml: schemes.EV6ParkingFinder 가 없어 -scheme 빌드가 실패할 수 있음")
        else:
            build_targets = schemes["EV6ParkingFinder"].get("build", {}).get("targets", {})
            if "EV6ParkingFinder" not in build_targets:
                error("project.yml: scheme build targets 에 EV6ParkingFinder 없음")
            else:
                ok("scheme EV6ParkingFinder 정의 확인")
        dep = proj.get("options", {}).get("deploymentTarget", {}).get("iOS")
        if str(dep) != "17.0":
            error(f"project.yml: deploymentTarget iOS 가 17.0 이 아님 ({dep})")

    try:
        with open(wf_path, encoding="utf-8") as fh:
            wf_text = fh.read()
        wf = yaml.safe_load(wf_text)
        ok("build-ipa.yml YAML 파싱 성공")
    except Exception as exc:
        error(f"build-ipa.yml 파싱 실패: {exc}")
        wf = None

    if isinstance(wf, dict):
        # PyYAML(YAML 1.1)은 on 키를 True 로 읽는다.
        triggers = wf.get("on") if "on" in wf else wf.get(True)
        if not isinstance(triggers, dict):
            error("build-ipa.yml: on 트리거가 dict 가 아님")
        else:
            if "workflow_dispatch" not in triggers:
                error("build-ipa.yml: workflow_dispatch 트리거 없음")
            if "push" not in triggers:
                error("build-ipa.yml: push 트리거 없음")
            else:
                ok("workflow_dispatch + push 트리거 확인")
        jobs = wf.get("jobs", {})
        build = jobs.get("build")
        if not build:
            error("build-ipa.yml: jobs.build 없음")
        else:
            if build.get("runs-on") != "macos-15":
                error(f"build-ipa.yml: runs-on 이 macos-15 가 아님 ({build.get('runs-on')})")
            steps = build.get("steps", [])
            joined = "\n".join(json.dumps(s, ensure_ascii=False) for s in steps)
            for needle in [
                "actions/checkout@v4",
                "brew install xcodegen",
                "xcodegen generate",
                "xcodebuild",
                "-project EV6ParkingFinder.xcodeproj",
                "-scheme EV6ParkingFinder",
                "-sdk iphoneos",
                "-configuration Release",
                "CODE_SIGNING_ALLOWED=NO",
                "Payload",
                "EV6ParkingFinder-unsigned.ipa",
                "actions/upload-artifact@v4",
            ]:
                if needle not in joined:
                    error(f"build-ipa.yml: 필수 요소 누락 → {needle}")
            ok("워크플로우 필수 명령·아티팩트 확인")
            for step in steps:
                if "uses" in step and "@" not in step["uses"]:
                    error(f"build-ipa.yml: uses 액션에 버전 태그 없음 → {step['uses']}")
    elif wf is not None:
        error("build-ipa.yml 최상위가 매핑이 아님")


# ---------------------------------------------------------------------------
# 3~6. Swift 점검
# ---------------------------------------------------------------------------

CUSTOM_TYPES_FOR_INIT_CHECK = {
    "SavedCoordinate": ["latitude", "longitude", "altitude", "horizontalAccuracy", "timestamp"],
    "RoutePoint": ["x", "y", "heading", "distance", "altitudeDelta", "timestamp"],
    "CornerNode": ["id", "pointIndex", "x", "y", "turnDegrees", "headingBefore", "headingAfter", "distanceFromStart", "altitudeDelta"],
    "RouteStop": ["kind", "x", "y", "distanceFromStart"],
    "RetraceLeg": ["id", "from", "to", "distance", "bearing", "turnRelativeToPrevious", "turn", "instruction"],
    "WalkingRoute": ["points", "corners", "totalDistance", "totalSteps", "startedAt", "endedAt", "startFloor", "estimatedEndFloor", "altitudeChange", "isFinished"],
    "ParkingRecord": ["id", "createdAt", "floor", "zone", "pillar", "memo", "photoPath", "coordinate", "route"],
    "ParkingDraft": ["floor", "zone", "pillar", "memo", "photoPath", "coordinate", "route"],
}


def parse_args(call_text):
    """'TypeName(label: v, label2: v)' 안의 인자 라벨 목록을 돌려준다 (중첩 괄호 무시)."""
    labels = []
    depth = 1  # 호출부의 여는 '(' 는 이미 call_text 에서 잘려 나갔다
    token = []
    parts = []
    for ch in call_text:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
            if depth == 0:
                parts.append("".join(token))
                break
        if depth == 1 and ch == ",":
            parts.append("".join(token))
            token = []
            continue
        if depth >= 1:
            token.append(ch)
    for part in parts:
        part = part.strip()
        if not part:
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*:", part)
        if m:
            labels.append(m.group(1))
        else:
            labels.append("<positional>")
    return labels


def check_swift_init_calls(path, code, struct_defaults):
    for type_name, fields in CUSTOM_TYPES_FOR_INIT_CHECK.items():
        for m in re.finditer(r"(?<![A-Za-z0-9_\.])" + type_name + r"\s*\(", code):
            head = code[max(0, m.start() - 30):m.start()]
            if re.search(r"(struct|class|enum|extension|func|->)\s*$", head.strip()):
                continue
            # 선언부 제외: 'struct TypeName: ...' 나 init(...)
            if re.search(r"(func|init|case)\s+" + type_name + r"\s*$", head):
                continue
            args_text = code[m.end():]
            labels = parse_args(args_text)
            if labels and labels[0] in ("<positional>",):
                continue
            required = [f for f in fields if f not in struct_defaults.get(type_name, set())]
            # 라벨 순서가 fields 부분 수열인지 확인
            it = iter(fields)
            ok_order = True
            for lab in labels:
                found = False
                for f in it:
                    if f == lab:
                        found = True
                        break
                if not found:
                    ok_order = False
                    break
            if not ok_order:
                error(f"{path}: {type_name}(...) 인자 라벨 순서가 멤버 선언 순서와 다름 → {labels} / 선언 {fields}")
                continue
            # 필수(기본값 없는) 필드가 빠졌는지
            missing = [f for f in required if f not in labels]
            if missing:
                error(f"{path}: {type_name}(...) 필수 인자 누락 {missing} → {labels}")


def check_swift(plist):
    print("\n[3-6] Swift 정적 점검")
    swift_files = []
    for base, _dirs, files in os.walk(APP):
        for f in sorted(files):
            if f.endswith(".swift"):
                swift_files.append(os.path.join(base, f))

    expected = [
        "EV6ParkingFinderApp.swift",
        "Models/ParkingModels.swift",
        "Services/MotionTrackingService.swift",
        "Views/ContentView.swift",
        "Views/RecordView.swift",
        "Views/CompassGuideView.swift",
        "Views/HistoryView.swift",
    ]
    for rel in expected:
        if not os.path.isfile(os.path.join(APP, rel)):
            error(f"필수 Swift 파일 누락: EV6ParkingFinder/{rel}")

    codes = {}
    raw = {}
    for path in swift_files:
        rel = os.path.relpath(path, ROOT)
        with open(path, encoding="utf-8") as fh:
            src = fh.read()
        raw[rel] = src
        code = strip_swift(src)
        codes[rel] = code
        if check_balance(rel, code):
            pass
        # import 점검
        imports = set(re.findall(r"^\s*import\s+([A-Za-z_][A-Za-z0-9_]*)", src, re.M))
        needs = []
        if re.search(r"\b(UIImage|UIColor|UIApplication|UIPasteboard|UINotificationFeedbackGenerator|UIViewControllerRepresentable|UIImagePickerController|UIKeyboardType|UIGraphicsImageRenderer|UIRectFill|UIScreen)\b", code):
            needs.append("UIKit")
        if re.search(r"\b(ObservableObject|@Published)\b", code):
            if "SwiftUI" not in imports and "Combine" not in imports:
                needs.append("Combine 또는 SwiftUI")
        if re.search(r"\b(CLLocationManager|CLHeading|CLLocation|CLAuthorizationStatus|CLLocationCoordinate2D)\b", code):
            needs.append("CoreLocation")
        if re.search(r"\b(CMAltimeter|CMPedometer|CMMotionManager|CMDeviceMotion|CMAltitudeData)\b", code):
            needs.append("CoreMotion")
        if re.search(r"\bPhotosPicker(Item)?\b", code):
            needs.append("PhotosUI")
        for need in needs:
            if need in ("Combine 또는 SwiftUI",):
                if "Combine" not in imports and "SwiftUI" not in imports:
                    error(f"{rel}: ObservableObject/@Published 사용하는데 Combine/SwiftUI import 없음")
            elif need not in imports:
                error(f"{rel}: {need} 를 사용하는데 import {need} 없음")
        if not re.search(r"^\s*import\s+", src, re.M):
            error(f"{rel}: import 문이 없음")

    ok(f"Swift 파일 {len(swift_files)}개: 괄호 균형·import 점검 완료")

    all_code = "\n".join(codes.values())
    all_raw = "\n".join(raw.values())

    # 타입 정의 확인
    declared_types = set()
    for code in codes.values():
        declared_types.update(re.findall(r"\b(?:struct|class|enum|protocol)\s+([A-Z][A-Za-z0-9_]*)", code))
    custom_types = set(CUSTOM_TYPES_FOR_INIT_CHECK.keys()) | {
        "GarageFloor", "GeoMath", "TurnDirection", "ParkingStore", "MotionTrackingService",
        "LocationCaptureError", "AppTab", "GuideMode", "ContentView", "RecordView",
        "CompassGuideView", "HistoryView", "RouteMiniMapView", "CameraPicker",
        "CompassHUDView", "CompassRingView", "EmptyHintCard", "InfoRow", "MapLinkButton",
        "ArrivalPhotoView", "HistoryRecordRow", "ShortcutGuideView", "EV6ParkingFinderApp",
    }
    for t in sorted(custom_types):
        if t not in declared_types:
            error(f"자체 타입 {t} 정의를 찾을 수 없음")
    ok(f"자체 타입 {len(custom_types)}개 정의 확인")

    # ParkingStore / MotionTrackingService 멤버 추출
    def members_of(type_name):
        # 해당 타입 본문에서 선언된 func/var/let 이름
        m = re.search(r"\b(?:final\s+)?class\s+" + type_name + r"\b[^{]*\{", all_code)
        names = set()
        if not m:
            return names
        # 본문 전체(다른 파일 extension 포함)에서 func/var/let 이름 수집
        for mm in re.finditer(r"\b(?:func|var|let)\s+([A-Za-z_][A-Za-z0-9_]*)", all_code):
            names.add(mm.group(1))
        return names

    # 타입별로 정확히 하기 위해 파일 단위로 해당 타입 파일 + extension 파일의 선언 수집
    def declared_members(type_name, files):
        names = set()
        for rel, code in codes.items():
            if any(f in rel for f in files):
                names.update(re.findall(r"\b(?:func|var|let)\s+([A-Za-z_][A-Za-z0-9_]*)", code))
        return names

    store_members = declared_members("ParkingStore", ["ParkingModels.swift"])
    tracker_members = declared_members("MotionTrackingService", ["MotionTrackingService.swift"])
    # @EnvironmentObject 변수 이름이 store / tracker 인 파일에서 멤버 참조 검사
    for rel, code in codes.items():
        if re.search(r"@EnvironmentObject\s+(?:private\s+)?var\s+store\b", code):
            for m in re.finditer(r"(?<![A-Za-z0-9_\.])store\.([A-Za-z_][A-Za-z0-9_]*)", code):
                member = m.group(1)
                if member not in store_members:
                    error(f"{rel}: store.{member} 가 ParkingStore 에 선언돼 있지 않음")
        if re.search(r"@EnvironmentObject\s+(?:private\s+)?var\s+tracker\b", code):
            for m in re.finditer(r"(?<![A-Za-z0-9_\.])tracker\.([A-Za-z_][A-Za-z0-9_]*)", code):
                member = m.group(1)
                if member not in tracker_members:
                    error(f"{rel}: tracker.{member} 가 MotionTrackingService 에 선언돼 있지 않음")
    ok("store.* / tracker.* 멤버 참조 검증 완료")

    # 구조체 멤버십 이니셜라이저 라벨/순서 검사
    struct_defaults = {
        "SavedCoordinate": set(),
        "RoutePoint": set(),
        "CornerNode": {"id"},
        "RouteStop": set(),
        "RetraceLeg": set(),
        "WalkingRoute": {"isFinished"},
        "ParkingRecord": {"id", "createdAt"},
        "ParkingDraft": {"floor", "zone", "pillar", "memo", "photoPath", "coordinate", "route"},
    }
    for rel, code in codes.items():
        check_swift_init_calls(rel, code, struct_defaults)

    # enum / switch 케이스 흔한 오타 패턴
    for rel, code in codes.items():
        for bad in [r"\.controlSize\(\.[0-9]", r"\.foregroundStyle\(\.[a-z]+\.", r"\bif\s+let\s+self\b[^\n]*=\s*self\b"]:
            for m in re.finditer(bad, code):
                error(f"{rel}: 의심 패턴 '{m.group(0)}'")
        # print/debug leftovers
        if re.search(r"\bprint\(", code):
            warn(f"{rel}: print( 남아 있음")

    # 파일 간 핵심 요구사항 키워드
    checks = [
        ("Models/ParkingModels.swift", ["struct ParkingRecord", "struct WalkingRoute", "struct CornerNode", "struct RoutePoint", "struct SavedCoordinate", "class ParkingStore", "JSONEncoder", "FileManager", "haversineDistance", "func bearing("]),
        ("Services/MotionTrackingService.swift", ["CMAltimeter", "CMPedometer", "CMMotionManager", "CLLocationManager", "cornerThresholdDegrees: Double = 35", "func startRouteTracking", "func stopRouteTracking", "func setFloorBaseline", "func captureCurrentCoordinate", "floorEstimate"]),
        ("Views/ContentView.swift", ["TabView", "RecordView", "CompassGuideView", "HistoryView"]),
        ("Views/RecordView.swift", ["📍 GPS 주차 저장", "🚶 보행 경로 기록 시작", "🚶 보행 경로 기록 종료", "CameraPicker", "PhotosPicker", "RouteMiniMapView", "Canvas", "기압계", "층고", "기준점 리셋"]),
        ("Views/CompassGuideView.swift", ["GPS 직선 안내", "지하 경로 역추적", "CompassHUDView", "CompassRingView", "maps.apple.com", "kakaomap://", 'components.scheme = "nmap"', "/walk", "rotationEffect"]),
        ("Views/HistoryView.swift", ["prefix(15)", "CarPlay", "ev6parking://park", "ShortcutGuideView"]),
        ("EV6ParkingFinderApp.swift", ["ev6parking", "onOpenURL", '"park"', "activateShortcutParking"]),
    ]
    for rel_part, needles in checks:
        rel = "EV6ParkingFinder/" + rel_part
        src = raw.get(rel, "")
        for needle in needles:
            if needle not in src:
                error(f"{rel}: 요구사항 키워드 누락 → {needle}")
    ok("요구사항 키워드 점검 완료")


# ---------------------------------------------------------------------------
# 7. Assets
# ---------------------------------------------------------------------------

def check_assets():
    print("\n[7] Assets.xcassets")
    assets = os.path.join(APP, "Assets.xcassets")
    if not os.path.isdir(assets):
        error("Assets.xcassets 폴더 없음")
        return
    for root, _dirs, files in os.walk(assets):
        for f in files:
            if f.endswith(".json"):
                p = os.path.join(root, f)
                try:
                    json.load(open(p, encoding="utf-8"))
                except Exception as exc:
                    error(f"{os.path.relpath(p, ROOT)}: JSON 파싱 실패 {exc}")
    icon = os.path.join(assets, "AppIcon.appiconset", "AppIcon-1024.png")
    if not os.path.isfile(icon):
        error("AppIcon-1024.png 없음")
    else:
        try:
            from PIL import Image
            im = Image.open(icon)
            if im.size != (1024, 1024):
                error(f"AppIcon 크기 {im.size} (1024x1024 필요)")
            if im.mode in ("RGBA", "LA"):
                if im.getchannel("A").getextrema()[0] < 255:
                    error("AppIcon 에 투명 알파 채널이 있음 (App Store 반려 사유)")
                else:
                    ok("AppIcon 1024x1024 (알파 불투명)")
            else:
                ok(f"AppIcon 1024x1024 ({im.mode})")
        except ImportError:
            warn("PIL 없음 — 아이콘 크기 점검 생략")
    for c in ("AccentColor.colorset", "LaunchBackground.colorset"):
        if not os.path.isdir(os.path.join(assets, c)):
            error(f"{c} 없음")
    acc = json.load(open(os.path.join(assets, "AccentColor.colorset", "Contents.json"), encoding="utf-8"))
    launch = json.load(open(os.path.join(assets, "LaunchBackground.colorset", "Contents.json"), encoding="utf-8"))
    if not acc.get("colors") or not launch.get("colors"):
        error("colorset colors 비어 있음")
    else:
        ok("AccentColor / LaunchBackground colorset 확인")


# ---------------------------------------------------------------------------

def main():
    print("=== EV6ParkingFinder 정적 점검 ===")
    print("루트:", ROOT)
    plist = check_info_plist()
    check_yaml()
    check_swift(plist)
    check_assets()
    print("\n=== 결과 ===")
    print(f"오류 {len(ERRORS)}개, 경고 {len(WARNINGS)}개")
    if ERRORS:
        sys.exit(1)
    print("모든 정적 점검 통과 ✅")


if __name__ == "__main__":
    main()
