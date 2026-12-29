//
//  ParkingModels.swift
//  EV6ParkingFinder
//
//  주차 위치·보행 경로 데이터 모델, 거리/방위 계산(GeoMath), 로컬 저장(ParkingStore).
//

import Foundation
import Combine
import CoreLocation
import UIKit
import ImageIO

// MARK: - 층수

/// 지하 B1~B5와 지상(0)을 나타내는 층수 모델.
enum GarageFloor: Int, Codable, CaseIterable, Identifiable, Hashable {
    case b5 = -5
    case b4 = -4
    case b3 = -3
    case b2 = -2
    case b1 = -1
    case ground = 0

    var id: Int { rawValue }

    /// "B1" ~ "B5", "지상"
    var displayName: String {
        rawValue < 0 ? "B\(-rawValue)" : "지상"
    }

    var isUnderground: Bool { rawValue < 0 }

    /// 층수 선택 UI에 보여 줄 순서 (B1 → B5 → 지상)
    static let pickerOrder: [GarageFloor] = [.b1, .b2, .b3, .b4, .b5, .ground]

    /// 범위를 벗어나면 B5~지상 사이로 잘라 준다.
    static func clamped(_ rawValue: Int) -> GarageFloor {
        let lower = GarageFloor.b5.rawValue
        let upper = GarageFloor.ground.rawValue
        let safeValue = min(max(rawValue, lower), upper)
        return GarageFloor(rawValue: safeValue) ?? .ground
    }
}

// MARK: - GeoMath

/// 위경도 거리(Haversine)·방위각(Bearing)·방위 이름·각도 정규화 계산 모음.
enum GeoMath {
    static let earthRadiusMeters: Double = 6_371_000.0
    /// 성인 평균 보폭(m). 걸음 수 ↔ 거리 환산에 사용.
    static let averageStepLengthMeters: Double = 0.72
    /// 평균 보행 속도(m/s). 예상 소요 시간에 사용.
    static let averageWalkingSpeedMetersPerSecond: Double = 1.2

    static func radians(_ degrees: Double) -> Double { degrees * .pi / 180.0 }
    static func degrees(_ radians: Double) -> Double { radians * 180.0 / .pi }

    /// 0 ≤ 결과 < 360
    static func normalizedAngle(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360.0)
        return value < 0 ? value + 360.0 : value
    }

    /// -180 < 결과 ≤ 180 — 두 방위의 최단 차이 (시계방향 +)
    static func normalizedDelta(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360.0)
        while value > 180.0 { value -= 360.0 }
        while value <= -180.0 { value += 360.0 }
        return value
    }

    /// 두 위경도 사이의 대원 거리(m) — Haversine 공식.
    static func haversineDistance(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let phi1 = radians(lat1)
        let phi2 = radians(lat2)
        let deltaPhi = radians(lat2 - lat1)
        let deltaLambda = radians(lon2 - lon1)
        let a = sin(deltaPhi / 2) * sin(deltaPhi / 2)
            + cos(phi1) * cos(phi2) * sin(deltaLambda / 2) * sin(deltaLambda / 2)
        let clamped = min(1.0, max(0.0, a))
        return 2.0 * earthRadiusMeters * atan2(sqrt(clamped), sqrt(1.0 - clamped))
    }

    static func haversineDistance(from: SavedCoordinate, to: SavedCoordinate) -> Double {
        haversineDistance(lat1: from.latitude, lon1: from.longitude, lat2: to.latitude, lon2: to.longitude)
    }

    /// from → to 방위각 (0 = 북, 90 = 동, 180 = 남, 270 = 서)
    static func bearing(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let phi1 = radians(lat1)
        let phi2 = radians(lat2)
        let deltaLambda = radians(lon2 - lon1)
        let y = sin(deltaLambda) * cos(phi2)
        let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(deltaLambda)
        return normalizedAngle(degrees(atan2(y, x)))
    }

    static func bearing(from: SavedCoordinate, to: SavedCoordinate) -> Double {
        bearing(lat1: from.latitude, lon1: from.longitude, lat2: to.latitude, lon2: to.longitude)
    }

    /// 동쪽 이동 dx, 북쪽 이동 dy 인 상대 좌표의 방위각 (0 = 북, 90 = 동)
    static func bearingDegrees(dx: Double, dy: Double) -> Double {
        guard dx != 0 || dy != 0 else { return 0 }
        return normalizedAngle(degrees(atan2(dx, dy)))
    }

    private static let directionNames8 = ["북", "북동", "동", "남동", "남", "남서", "서", "북서"]

    /// 8방위 이름 — "북", "북동", "동" …
    static func compassDirectionName(for heading: Double) -> String {
        let index = Int((normalizedAngle(heading) / 45.0).rounded()) % 8
        return directionNames8[index]
    }

    /// 시계 방위 이름 — 0°(북) = 12시, 90°(동) = 3시
    static func clockDirectionName(for heading: Double) -> String {
        let hour = Int((normalizedAngle(heading) / 30.0).rounded()) % 12
        return hour == 0 ? "12시" : "\(hour)시"
    }

    /// "12m", "3.5m", "1.2km"
    static func distanceText(_ meters: Double) -> String {
        guard meters.isFinite, meters > 0 else { return "0m" }
        if meters >= 1000.0 { return String(format: "%.1fkm", meters / 1000.0) }
        if meters < 10.0 { return String(format: "%.1fm", meters) }
        return "\(Int(meters.rounded()))m"
    }

    /// 거리로 환산한 예상 걸음 수
    static func estimatedSteps(forDistance meters: Double) -> Int {
        guard meters > 0 else { return 0 }
        return max(1, Int(ceil(meters / averageStepLengthMeters)))
    }

    /// 예상 도보 시간(초)
    static func estimatedWalkingSeconds(forDistance meters: Double) -> Int {
        guard meters > 0 else { return 0 }
        return max(1, Int((meters / averageWalkingSpeedMetersPerSecond).rounded()))
    }

    /// "약 40초", "약 2분"
    static func walkingTimeText(_ seconds: Int) -> String {
        if seconds < 60 { return "약 \(seconds)초" }
        let minutes = Int((Double(seconds) / 60.0).rounded())
        return "약 \(max(1, minutes))분"
    }

    /// 목표 방위와 기기 헤딩의 차이 — 화살표를 회전시킬 각도(시계방향 +, -180~180)
    static func relativeArrowAngle(targetBearing: Double, deviceHeading: Double) -> Double {
        normalizedDelta(targetBearing - deviceHeading)
    }
}

// MARK: - 좌표·경로 모델

/// GPS로 저장한 좌표.
struct SavedCoordinate: Codable, Hashable {
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var horizontalAccuracy: Double
    var timestamp: Date

    var latitudeText: String { String(format: "%.5f", latitude) }
    var longitudeText: String { String(format: "%.5f", longitude) }

    var accuracyText: String {
        horizontalAccuracy >= 0 ? String(format: "±%.0fm", horizontalAccuracy) : "정확도 정보 없음"
    }

    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// 보행 경로의 한 점. 좌표는 주차한 내 차(시작점)를 원점(0, 0)으로 한 상대 미터 좌표.
/// x = 동쪽(+), y = 북쪽(+). heading = 그 시점의 진행 방위(0 = 북).
struct RoutePoint: Codable, Hashable {
    var x: Double
    var y: Double
    var heading: Double
    var distance: Double
    var altitudeDelta: Double
    var timestamp: Date
}

/// 회전 방향.
enum TurnDirection: String, Codable, Hashable {
    case left
    case right
    case uturn
    case straight

    init(turnDegrees: Double) {
        let magnitude = abs(turnDegrees)
        if magnitude >= 150.0 {
            self = .uturn
        } else if turnDegrees >= 35.0 {
            self = .right
        } else if turnDegrees <= -35.0 {
            self = .left
        } else {
            self = .straight
        }
    }

    var label: String {
        switch self {
        case .left: return "좌회전"
        case .right: return "우회전"
        case .uturn: return "유턴"
        case .straight: return "직진"
        }
    }

    var symbolName: String {
        switch self {
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .uturn: return "arrow.uturn.down"
        case .straight: return "arrow.up"
        }
    }
}

/// 35° 이상 방향이 바뀐 지점(코너 노드).
struct CornerNode: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var pointIndex: Int
    var x: Double
    var y: Double
    /// 양수 = 우회전(시계방향), 음수 = 좌회전. 절댓값 150° 이상은 유턴.
    var turnDegrees: Double
    var headingBefore: Double
    var headingAfter: Double
    var distanceFromStart: Double
    var altitudeDelta: Double

    var turn: TurnDirection { TurnDirection(turnDegrees: turnDegrees) }
}

/// 역추적 안내에서 쓰는 경유 지점.
struct RouteStop: Hashable {
    enum Kind: String, Hashable {
        case car
        case corner
        case exit
    }

    var kind: Kind
    var x: Double
    var y: Double
    var distanceFromStart: Double

    var kindLabel: String {
        switch kind {
        case .car: return "🚗 내 차"
        case .corner: return "코너"
        case .exit: return "🚶 출구 지점"
        }
    }
}

/// 내 차 → 출구로 기록한 보행 경로를 거꾸로 따라갈 때의 한 구간.
struct RetraceLeg: Identifiable, Hashable {
    var id: Int
    var from: RouteStop
    var to: RouteStop
    var distance: Double
    /// from → to 로 걸어가는 방위 (0 = 북, 90 = 동)
    var bearing: Double
    /// 직전 구간 방위와의 차이(도). 첫 구간은 nil.
    var turnRelativeToPrevious: Double?
    /// 직전 구간 대비 회전 방향. 첫 구간은 nil.
    var turn: TurnDirection?
    /// 사람이 읽는 안내 문장.
    var instruction: String
}

/// 보행 경로 전체.
struct WalkingRoute: Codable, Hashable {
    var points: [RoutePoint]
    var corners: [CornerNode]
    var totalDistance: Double
    var totalSteps: Int
    var startedAt: Date
    var endedAt: Date
    var startFloor: GarageFloor
    var estimatedEndFloor: GarageFloor?
    var altitudeChange: Double
    var isFinished: Bool = true

    var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }

    /// 역추적 안내에 쓸 수 있는 경로인지 (2점 이상 + 1m 이상 걷기).
    var isUsable: Bool {
        isFinished && points.count >= 2 && totalDistance >= 1.0
    }

    /// 실제 걸음으로 계산한 보폭(m). 기록이 없으면 0.72m.
    var measuredStepLength: Double {
        guard totalSteps > 0, totalDistance > 0 else { return GeoMath.averageStepLengthMeters }
        let value = totalDistance / Double(totalSteps)
        return min(max(value, 0.45), 1.0)
    }

    var distanceText: String { GeoMath.distanceText(totalDistance) }

    var summaryText: String {
        "\(distanceText) · \(totalSteps)걸음 · 코너 \(corners.count)개"
    }

    var altitudeChangeText: String {
        guard abs(altitudeChange) >= 0.8 else { return "높이 변화 없음" }
        let direction = altitudeChange < 0 ? "아래" : "위"
        return "\(String(format: "%.1fm", abs(altitudeChange))) \(direction)로 이동"
    }

    /// 앞으로 걸은 순서: 내 차 → 코너들 → 출구.
    var forwardStops: [RouteStop] {
        guard let first = points.first, let last = points.last else { return [] }
        var stops: [RouteStop] = [
            RouteStop(kind: .car, x: first.x, y: first.y, distanceFromStart: 0)
        ]
        for corner in corners {
            if let previous = stops.last,
               hypot(corner.x - previous.x, corner.y - previous.y) < 0.4 {
                continue
            }
            stops.append(RouteStop(kind: .corner, x: corner.x, y: corner.y, distanceFromStart: corner.distanceFromStart))
        }
        if stops.count >= 2, let previous = stops.last,
           hypot(last.x - previous.x, last.y - previous.y) < 0.4 {
            stops.removeLast()
        }
        stops.append(RouteStop(kind: .exit, x: last.x, y: last.y, distanceFromStart: last.distance))
        return stops
    }

    /// 거꾸로 따라가는 안내 구간 목록 — 출구 → … → 내 차.
    var retraceLegs: [RetraceLeg] {
        let stops = forwardStops
        guard stops.count >= 2 else { return [] }
        let reversedStops = Array(stops.reversed())
        var legs: [RetraceLeg] = []
        var previousBearing: Double?

        for index in 0..<(reversedStops.count - 1) {
            let from = reversedStops[index]
            let to = reversedStops[index + 1]
            let dx = to.x - from.x
            let dy = to.y - from.y
            let distance = hypot(dx, dy)
            guard distance >= 0.3 else { continue }

            let bearing = GeoMath.bearingDegrees(dx: dx, dy: dy)
            let legIndex = legs.count
            var turnDelta: Double?
            var turnDirection: TurnDirection?

            if let previous = previousBearing {
                let delta = GeoMath.normalizedDelta(bearing - previous)
                turnDelta = delta
                if abs(delta) >= 150.0 {
                    turnDirection = .uturn
                } else if delta >= 30.0 {
                    turnDirection = .right
                } else if delta <= -30.0 {
                    turnDirection = .left
                } else {
                    turnDirection = .straight
                }
            }

            let directionName = GeoMath.compassDirectionName(for: bearing)
            let distanceText = GeoMath.distanceText(distance)
            var instruction: String

            if legIndex == 0 {
                instruction = "출구에서 \(directionName) 방향으로 \(distanceText) 직진"
            } else if let turnDirection {
                switch turnDirection {
                case .left:
                    instruction = "좌회전 → \(directionName) 방향으로 \(distanceText)"
                case .right:
                    instruction = "우회전 → \(directionName) 방향으로 \(distanceText)"
                case .uturn:
                    instruction = "뒤돌아(유턴) → \(directionName) 방향으로 \(distanceText)"
                case .straight:
                    instruction = "계속 \(directionName) 방향으로 \(distanceText) 직진"
                }
            } else {
                instruction = "\(directionName) 방향으로 \(distanceText) 직진"
            }

            if to.kind == .car {
                instruction += " → 🚗 내 차 도착"
            }

            legs.append(
                RetraceLeg(
                    id: legIndex,
                    from: from,
                    to: to,
                    distance: distance,
                    bearing: bearing,
                    turnRelativeToPrevious: turnDelta,
                    turn: turnDirection,
                    instruction: instruction
                )
            )
            previousBearing = bearing
        }
        return legs
    }
}

// MARK: - 주차 기록·초안

/// 저장된 주차 기록 한 건.
struct ParkingRecord: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var floor: GarageFloor
    var zone: String
    var pillar: String
    var memo: String
    /// Application Support/EV6ParkingFinder/photos 안의 파일명.
    var photoPath: String?
    var coordinate: SavedCoordinate?
    var route: WalkingRoute?

    /// "B2 · A구역 · 12번 기둥"
    var summaryTitle: String {
        var parts: [String] = [floor.displayName]
        if !zone.isEmpty { parts.append(zone) }
        if !pillar.isEmpty { parts.append(pillar) }
        return parts.joined(separator: " · ")
    }

    var placementText: String {
        var parts: [String] = []
        if !zone.isEmpty { parts.append(zone) }
        if !pillar.isEmpty { parts.append(pillar) }
        return parts.isEmpty ? "구역·기둥 정보 없음" : parts.joined(separator: " · ")
    }

    var hasGPS: Bool { coordinate != nil }
    var hasRoute: Bool { route?.isUsable == true }
}

/// 아직 저장하지 않은 작성 중인 주차 기록(초안). 매 입력마다 JSON으로 자동 저장된다.
struct ParkingDraft: Codable, Equatable {
    var floor: GarageFloor = .b1
    var zone: String = ""
    var pillar: String = ""
    var memo: String = ""
    var photoPath: String? = nil
    var coordinate: SavedCoordinate? = nil
    var route: WalkingRoute? = nil

    init(floor: GarageFloor = .b1) {
        self.floor = floor
    }

    var trimmedZone: String { zone.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedPillar: String { pillar.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedMemo: String { memo.trimmingCharacters(in: .whitespacesAndNewlines) }

    var isEmpty: Bool {
        trimmedZone.isEmpty
            && trimmedPillar.isEmpty
            && trimmedMemo.isEmpty
            && photoPath == nil
            && coordinate == nil
            && route == nil
    }
}

// MARK: - ParkingStore (Codable + FileManager 저장)

/// 주차 기록과 초안을 Application Support/EV6ParkingFinder 아래 JSON과 사진 파일로 저장한다.
final class ParkingStore: ObservableObject {

    @Published var records: [ParkingRecord] = [] {
        didSet { persistRecords() }
    }

    @Published var draft: ParkingDraft = ParkingDraft() {
        didSet { persistDraft() }
    }

    /// 화면 상단에 잠깐 보여 줄 안내 메시지.
    @Published var statusMessage: String?

    /// 단축어(ev6parking://park)로 자동 실행됐을 때 보여 줄 배너 문구.
    @Published var shortcutNotice: String?

    /// GPS 위치를 찾는 중인지.
    @Published var isCapturingGPS: Bool = false

    @Published private(set) var lastSavedRecordID: UUID?

    private let fileManager = FileManager.default
    private let baseDirectory: URL
    private let photosDirectory: URL
    private let recordsURL: URL
    private let draftURL: URL
    private var isLoading = true
    private var statusClearWorkItem: DispatchWorkItem?
    private var routeStartFloor: GarageFloor = .b1

    private static let lastFloorKey = "ev6.lastFloorRawValue"

    init() {
        let supportDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        baseDirectory = supportDirectory.appendingPathComponent("EV6ParkingFinder", isDirectory: true)
        photosDirectory = baseDirectory.appendingPathComponent("photos", isDirectory: true)
        recordsURL = baseDirectory.appendingPathComponent("records.json")
        draftURL = baseDirectory.appendingPathComponent("draft.json")

        do {
            try fileManager.createDirectory(at: photosDirectory, withIntermediateDirectories: true)
        } catch {
            // 폴더 생성에 실패해도 앱은 빈 목록으로 동작한다.
        }

        loadFromDisk()
        isLoading = false
    }

    // MARK: 저장 / 불러오기

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func loadFromDisk() {
        let decoder = makeDecoder()

        if let data = try? Data(contentsOf: recordsURL),
           let saved = try? decoder.decode([ParkingRecord].self, from: data) {
            records = saved.sorted { $0.createdAt > $1.createdAt }
        }

        let storedFloorRaw = UserDefaults.standard.object(forKey: Self.lastFloorKey) as? Int
            ?? GarageFloor.b1.rawValue
        let fallbackFloor = GarageFloor(rawValue: storedFloorRaw) ?? .b1

        if let data = try? Data(contentsOf: draftURL),
           let savedDraft = try? decoder.decode(ParkingDraft.self, from: data) {
            draft = savedDraft
        } else {
            draft = ParkingDraft(floor: fallbackFloor)
        }
    }

    private func persistRecords() {
        guard !isLoading else { return }
        do {
            let data = try makeEncoder().encode(records)
            try data.write(to: recordsURL, options: .atomic)
        } catch {
            // 다음 변경 때 다시 저장을 시도한다.
        }
    }

    private func persistDraft() {
        guard !isLoading else { return }
        do {
            let data = try makeEncoder().encode(draft)
            try data.write(to: draftURL, options: .atomic)
        } catch {
            // 다음 변경 때 다시 저장을 시도한다.
        }
    }

    // MARK: 안내 메시지

    func flash(_ message: String) {
        statusMessage = message
        statusClearWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if self?.statusMessage == message {
                self?.statusMessage = nil
            }
        }
        statusClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: work)
    }

    func dismissShortcutNotice() {
        shortcutNotice = nil
    }

    func updateDraft(_ mutate: (inout ParkingDraft) -> Void) {
        var copy = draft
        mutate(&copy)
        draft = copy
    }

    // MARK: 기둥 사진

    static func resizedImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let largest = max(image.size.width, image.size.height)
        guard largest > maxDimension, largest > 0 else { return image }
        let scale = maxDimension / largest
        let newSize = CGSize(
            width: max(1, floor(image.size.width * scale)),
            height: max(1, floor(image.size.height * scale))
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: newSize))
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// 사진을 photos 폴더에 JPEG로 저장하고 초안에 연결한다.
    func setPhoto(_ image: UIImage) {
        let resized = ParkingStore.resizedImage(image, maxDimension: 1600)
        guard let data = resized.jpegData(compressionQuality: 0.82) else {
            flash("사진을 변환하지 못했어요. 다른 사진으로 다시 시도해 주세요.")
            return
        }
        let filename = "pillar-\(UUID().uuidString).jpg"
        let url = photosDirectory.appendingPathComponent(filename)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            flash("사진을 저장하지 못했어요. 저장 공간을 확인해 주세요.")
            return
        }
        let previous = draft.photoPath
        draft.photoPath = filename
        if let previous, previous != filename {
            deletePhotoFile(named: previous)
        }
        flash("📷 기둥 사진을 첨부했어요.")
    }

    func removePhotoFromDraft() {
        guard let path = draft.photoPath else { return }
        draft.photoPath = nil
        deletePhotoFile(named: path)
        flash("기둥 사진을 삭제했어요.")
    }

    private func deletePhotoFile(named filename: String) {
        let url = photosDirectory.appendingPathComponent(filename)
        try? fileManager.removeItem(at: url)
    }

    func photoURL(forPhotoPath path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        return photosDirectory.appendingPathComponent(path)
    }

    func image(forPhotoPath path: String?) -> UIImage? {
        guard let url = photoURL(forPhotoPath: path) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// 큰 원본 대신 작은 썸네일만 디코딩해 목록에 쓴다.
    func thumbnailImage(forPhotoPath path: String?, maxPixel: CGFloat = 300) -> UIImage? {
        guard let url = photoURL(forPhotoPath: path) else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    // MARK: 초안 조작

    /// 초안을 저장하지 않고 비운다. 초안에만 있던 사진 파일도 지운다.
    func discardDraft() {
        let keptFloor = draft.floor
        let previousPhoto = draft.photoPath
        draft = ParkingDraft(floor: keptFloor)
        if let previousPhoto {
            deletePhotoFile(named: previousPhoto)
        }
        shortcutNotice = nil
        flash("초안을 비웠어요.")
    }

    /// 초안을 주차 기록으로 저장한다.
    @discardableResult
    func saveDraft(silent: Bool = false) -> ParkingRecord? {
        guard !draft.isEmpty else {
            if !silent {
                flash("저장할 내용이 없어요. 층수·구역·기둥·GPS·보행 경로 중 하나 이상 입력해 주세요.")
            }
            return nil
        }
        let record = ParkingRecord(
            floor: draft.floor,
            zone: draft.trimmedZone,
            pillar: draft.trimmedPillar,
            memo: draft.trimmedMemo,
            photoPath: draft.photoPath,
            coordinate: draft.coordinate,
            route: draft.route
        )
        records.insert(record, at: 0)
        records.sort { $0.createdAt > $1.createdAt }
        lastSavedRecordID = record.id
        let keptFloor = draft.floor
        draft = ParkingDraft(floor: keptFloor)
        UserDefaults.standard.set(keptFloor.rawValue, forKey: Self.lastFloorKey)
        shortcutNotice = nil
        if !silent {
            flash("💾 저장 완료 — \(record.summaryTitle) · 🧭 화살표 안내 탭에서 안내를 시작하세요.")
        }
        return record
    }

    func saveDraftWithFeedback() {
        _ = saveDraft(silent: false)
    }

    func deleteRecord(_ record: ParkingRecord) {
        records.removeAll { $0.id == record.id }
        if let photo = record.photoPath {
            deletePhotoFile(named: photo)
        }
        if lastSavedRecordID == record.id {
            lastSavedRecordID = nil
        }
        flash("주차 기록을 삭제했어요.")
    }

    // MARK: GPS 저장

    /// 현재 GPS 위치를 찾아 초안에 넣고 바로 주차 기록으로 저장한다.
    func captureGPSAndSave(tracker: MotionTrackingService) {
        guard !tracker.isRecordingRoute else {
            flash("보행 경로를 기록 중에는 GPS 저장을 할 수 없어요. 먼저 기록을 종료해 주세요.")
            return
        }
        guard !isCapturingGPS else { return }
        isCapturingGPS = true
        flash("🛰️ 현재 GPS 위치를 찾는 중…")

        tracker.captureCurrentCoordinate(timeout: 12) { [weak self] result in
            guard let self else { return }
            self.isCapturingGPS = false
            switch result {
            case .success(let coordinate):
                self.draft.coordinate = coordinate
                _ = self.saveDraft(silent: true)
                self.flash("📍 GPS 주차 위치를 저장했어요 (\(coordinate.latitudeText), \(coordinate.longitudeText) · \(coordinate.accuracyText))")
            case .failure(let error):
                self.flash("GPS 저장 실패 — \(error.message)")
            }
        }
    }

    // MARK: 기압계 기준점

    /// 기압계 추정 층을 내 차 층수로 적용하고, 지금 위치를 기준점(0m)으로 다시 잡는다.
    func applyEstimatedFloor(tracker: MotionTrackingService) {
        guard !tracker.isRecordingRoute else {
            flash("보행 경로 기록 중에는 층수를 바꿀 수 없어요. 기록 종료 후 적용해 주세요.")
            return
        }
        guard let estimated = tracker.estimatedFloor else {
            flash("기압계 추정값이 아직 없어요. 잠시 후 다시 시도해 주세요.")
            return
        }
        draft.floor = estimated
        tracker.setFloorBaseline(estimated)
        flash("층수를 \(estimated.displayName)으로 맞추고 기압계 기준점을 지금 위치로 다시 잡았어요.")
    }

    /// 선택한 층수를 기준점으로 기압계 상대 고도를 다시 0m부터 잰다.
    func resetBarometerBaseline(tracker: MotionTrackingService) {
        tracker.setFloorBaseline(draft.floor)
        flash("기압계 기준점을 \(draft.floor.displayName) · 지금 위치로 다시 잡았어요.")
    }

    // MARK: 보행 경로 기록

    /// 보행 경로 기록을 시작한다. 기압계 기준점은 현재 선택한 층수(내 차 층)로 맞춘다.
    func startRouteRecording(tracker: MotionTrackingService) {
        guard !tracker.isRecordingRoute else { return }
        if draft.route != nil {
            draft.route = nil
        }
        let startFloor = draft.floor
        routeStartFloor = startFloor
        tracker.startAltimeterIfNeeded(baseline: startFloor)
        tracker.setFloorBaseline(startFloor)
        tracker.startRouteTracking()
        shortcutNotice = nil
        flash("🚶 보행 경로 기록을 시작했어요. 엘리베이터·출구까지 걸어간 뒤 ‘기록 종료’를 누르세요.")
    }

    /// 보행 경로 기록을 끝내고 초안에 경로를 붙인다.
    func stopRouteRecording(tracker: MotionTrackingService) {
        guard tracker.isRecordingRoute else { return }
        guard var route = tracker.stopRouteTracking() else {
            flash("기록된 보행 경로가 없어요.")
            return
        }
        route.startFloor = routeStartFloor
        route.estimatedEndFloor = tracker.estimatedFloor
        draft.route = route
        flash("✅ 경로 기록 완료 — \(route.summaryText). 이제 구역·기둥을 적고 💾 저장하세요.")
    }

    // MARK: 단축어 딥링크 (ev6parking://park)

    /// CarPlay·블루투스 끊김 단축어로 앱이 열리면 보행 경로 기록을 자동으로 시작한다.
    func activateShortcutParking(tracker: MotionTrackingService) {
        if tracker.isRecordingRoute {
            shortcutNotice = "이미 보행 경로를 기록 중이에요. 도착하면 ‘🚶 보행 경로 기록 종료’를 눌러 주세요."
            return
        }
        var preservedNotice = ""
        if !draft.isEmpty, let saved = saveDraft(silent: true) {
            preservedNotice = "이전 초안(\(saved.summaryTitle))은 기록에 자동 저장했어요. "
        }
        let sessionFloor = draft.floor
        tracker.startAltimeterIfNeeded(baseline: sessionFloor)
        tracker.setFloorBaseline(sessionFloor)
        tracker.startRouteTracking()
        shortcutNotice = preservedNotice
            + "⚡ 단축어로 자동 시작 — 차에서 내려 엘리베이터·출구까지 걷는 경로를 기록 중이에요. 도착하면 ‘🚶 보행 경로 기록 종료’를 누르세요."

        // 야외 주차라면 GPS 좌표도 함께 확보해 둔다. (실내에서는 정확도가 나쁘면 버린다)
        tracker.captureCurrentCoordinate(timeout: 6) { [weak self] result in
            guard let self else { return }
            if case .success(let coordinate) = result,
               coordinate.horizontalAccuracy >= 0,
               coordinate.horizontalAccuracy <= 120,
               self.draft.coordinate == nil {
                self.draft.coordinate = coordinate
            }
        }
    }
}
