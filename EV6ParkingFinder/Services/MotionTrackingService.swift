//
//  MotionTrackingService.swift
//  EV6ParkingFinder
//
//  기압계(CMAltimeter) 상대 고도로 지하 층수(B1~B5)를 추정하고,
//  만보계(CMPedometer) + 자이로 자세(CMMotionManager) + 나침반(CLLocationManager heading)으로
//  보행 거리·걸음 수·방위를 기록하며 35° 이상 회전하면 코너 노드를 자동 분리한다.
//  야외 GPS 좌표 저장과 실시간 거리(Haversine)·방위각(Bearing) 계산도 담당한다.
//

import Foundation
import CoreLocation
import CoreMotion
import Combine

// MARK: - 위치 오류

enum LocationCaptureError: Error {
    case servicesDisabled
    case permissionDenied
    case timeout
    case unavailable

    var message: String {
        switch self {
        case .servicesDisabled:
            return "아이폰 위치 서비스가 꺼져 있어요. 설정 → 개인정보 보호 및 보안 → 위치 서비스를 켜 주세요."
        case .permissionDenied:
            return "위치 권한이 없어요. 설정 → EV6 주차 → 위치에서 ‘앱을 사용하는 동안’을 허용해 주세요."
        case .timeout:
            return "GPS 신호를 잡지 못했어요. 하늘이 보이는 곳에서 다시 시도해 주세요."
        case .unavailable:
            return "지금은 위치를 가져올 수 없어요."
        }
    }
}

// MARK: - MotionTrackingService

final class MotionTrackingService: NSObject, ObservableObject {

    // MARK: 기압계 (층수 추정)

    @Published private(set) var isBarometerAvailable: Bool = CMAltimeter.isRelativeAltitudeAvailable()
    /// 기준점(0m) 대비 상대 고도(m). 아래로 내려가면 음수.
    @Published private(set) var relativeAltitude: Double?
    /// 기압(kPa)
    @Published private(set) var barometricPressureKPa: Double?
    /// 기준점으로 잡은 층.
    @Published private(set) var floorBaseline: GarageFloor = .b1
    /// 층고(m). 2.4~4.2 범위에서 조절하며 UserDefaults에 저장된다.
    @Published var floorHeight: Double {
        didSet { UserDefaults.standard.set(floorHeight, forKey: Self.floorHeightKey) }
    }

    // MARK: 만보계·모션

    @Published private(set) var isPedometerAvailable: Bool = CMPedometer.isStepCountingAvailable()
    @Published private(set) var isMotionAvailable: Bool = false
    @Published private(set) var isDeviceMoving: Bool = false
    @Published private(set) var motionYawDegrees: Double = 0
    @Published private(set) var liveSteps: Int = 0
    @Published private(set) var liveDistance: Double = 0
    @Published private(set) var liveCadence: Double?
    @Published private(set) var livePace: Double?

    // MARK: 나침반

    /// 기기 상단이 가리키는 방위(0 = 북, 90 = 동).
    @Published private(set) var headingDegrees: Double = 0
    @Published private(set) var headingAccuracy: Double = -1
    @Published private(set) var hasValidHeading: Bool = false

    // MARK: 보행 경로 기록

    @Published private(set) var isRecordingRoute: Bool = false
    @Published private(set) var liveRoutePoints: [RoutePoint] = []
    @Published private(set) var liveCorners: [CornerNode] = []
    @Published private(set) var liveRouteDistance: Double = 0
    @Published private(set) var liveRouteSteps: Int = 0
    @Published private(set) var currentSegmentHeading: Double = 0
    @Published private(set) var routeStartedAt: Date?

    // MARK: 지하 역추적용 보행 측정

    @Published private(set) var isGuideWalking: Bool = false
    @Published private(set) var guideWalkedDistance: Double = 0
    @Published private(set) var guideSteps: Int = 0

    // MARK: GPS

    @Published private(set) var currentLocation: SavedCoordinate?
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var isTrackingLocation: Bool = false

    /// 마지막 오류 안내 (기압계·만보계 오류 등). UI에서 참고용으로 보여 줄 수 있다.
    @Published private(set) var lastErrorMessage: String?

    /// 코너로 분리하는 최소 회전 각도(도).
    let cornerThresholdDegrees: Double = 35.0
    /// 만보계가 거리를 주지 않을 때 쓰는 기본 보폭(m).
    let defaultStepLengthMeters: Double = GeoMath.averageStepLengthMeters

    // MARK: 내부 상태

    private let locationManager = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let pedometer = CMPedometer()
    private let motionManager = CMMotionManager()

    private var isAltimeterRunning = false
    private var isHeadingRunning = false
    private var headingClients = 0
    private var isDeviceMotionRunning = false
    private var motionClients = 0

    private var isContinuousLocationRequested = false
    private var oneShotCallbacks: [(Result<SavedCoordinate, LocationCaptureError>) -> Void] = []
    private var oneShotBest: SavedCoordinate?
    private var oneShotTimer: DispatchWorkItem?
    private var oneShotStartedAt: Date?

    // 보행 경로 기록 상태
    private var liveX: Double = 0
    private var liveY: Double = 0
    private var lastPedometerDistance: Double = 0
    private var lastPedometerSteps: Int = 0
    private var pendingTurnSamples: Int = 0
    private var pendingTurnDelta: Double = 0
    private var routeHasAnchorHeading: Bool = false

    // 자이로 상대 회전각으로 만든 보조 헤딩(나침반이 무효일 때만 사용)
    private var inertialHeadingDegrees: Double = 0
    private var lastMotionYawRadians: Double?

    private static let floorHeightKey = "ev6.floorHeightMeters"

    // MARK: init

    override init() {
        let storedHeight = UserDefaults.standard.double(forKey: Self.floorHeightKey)
        floorHeight = storedHeight > 0 ? storedHeight : 3.0
        super.init()

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 1.0
        locationManager.headingFilter = 1.0
        locationManager.headingOrientation = .portrait
        locationManager.pausesLocationUpdatesAutomatically = false

        motionManager.deviceMotionUpdateInterval = 1.0 / 20.0

        authorizationStatus = locationManager.authorizationStatus
        isMotionAvailable = motionManager.isDeviceMotionAvailable
        isBarometerAvailable = CMAltimeter.isRelativeAltitudeAvailable()
        isPedometerAvailable = CMPedometer.isStepCountingAvailable()
    }

    // MARK: - 기압계 / 층수 추정

    /// 현재 상대 고도로 추정한 지금 위치의 층. 기준층 + 고도 변화 / 층고.
    var estimatedFloor: GarageFloor? {
        guard isBarometerAvailable, isAltimeterRunning, let relativeAltitude = relativeAltitude else { return nil }
        return Self.floorEstimate(
            fromRelativeAltitude: relativeAltitude,
            baseline: floorBaseline,
            floorHeight: floorHeight
        )
    }

    /// 기준층에서 상대 고도만큼 내려갔(올라갔)을 때의 층을 계산한다.
    /// - relativeAltitude: 기준점에서 잰 상대 고도(m). 아래가 음수.
    static func floorEstimate(fromRelativeAltitude relativeAltitude: Double, baseline: GarageFloor, floorHeight: Double) -> GarageFloor {
        let height = max(floorHeight, 1.5)
        let floorsMoved = Int((-relativeAltitude / height).rounded())
        return GarageFloor.clamped(baseline.rawValue - floorsMoved)
    }

    var isAltimeterActive: Bool { isAltimeterRunning }

    /// 아직 기압계를 켜지 않았으면 기준층을 정하고 측정을 시작한다.
    func startAltimeterIfNeeded(baseline: GarageFloor? = nil) {
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            isBarometerAvailable = false
            return
        }
        isBarometerAvailable = true
        if !isAltimeterRunning {
            if let baseline {
                floorBaseline = baseline
            }
            relativeAltitude = 0
            startAltimeter()
        }
    }

    private func startAltimeter() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            isBarometerAvailable = false
            return
        }
        guard !isAltimeterRunning else { return }
        isAltimeterRunning = true
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, error in
            guard let self else { return }
            if let error {
                self.isAltimeterRunning = false
                self.isBarometerAvailable = false
                self.lastErrorMessage = "기압계 오류: \(error.localizedDescription)"
                return
            }
            guard let data else { return }
            self.relativeAltitude = data.relativeAltitude.doubleValue
            self.barometricPressureKPa = data.pressure.doubleValue
        }
    }

    func stopAltimeter() {
        guard isAltimeterRunning else { return }
        altimeter.stopRelativeAltitudeUpdates()
        isAltimeterRunning = false
    }

    /// 기압계 기준점(0m)을 지금 위치로 다시 잡는다.
    func setFloorBaseline(_ floor: GarageFloor) {
        floorBaseline = floor
        if isAltimeterRunning {
            altimeter.stopRelativeAltitudeUpdates()
            isAltimeterRunning = false
        }
        relativeAltitude = 0
        startAltimeter()
    }

    // MARK: - 나침반 헤딩

    /// 나침반 업데이트를 켠다. (여러 화면에서 켜고 끌 수 있도록 참조 횟수로 관리)
    func startHeadingUpdates() {
        guard CLLocationManager.headingAvailable() else { return }
        headingClients += 1
        requestLocationPermissionIfNeeded()
        ensureHeadingRunning()
    }

    func stopHeadingUpdates() {
        headingClients = max(0, headingClients - 1)
        if headingClients == 0, isHeadingRunning {
            locationManager.stopUpdatingHeading()
            isHeadingRunning = false
        }
    }

    private func ensureHeadingRunning() {
        guard headingClients > 0, CLLocationManager.headingAvailable() else { return }
        guard isAuthorizedForLocation else { return }
        if !isHeadingRunning {
            locationManager.startUpdatingHeading()
            isHeadingRunning = true
        }
    }

    // MARK: - CMMotionManager (자이로 자세)

    func startDeviceMotionUpdates() {
        guard motionManager.isDeviceMotionAvailable else {
            isMotionAvailable = false
            return
        }
        motionClients += 1
        guard !isDeviceMotionRunning else { return }
        isDeviceMotionRunning = true
        lastMotionYawRadians = nil
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.handleDeviceMotion(motion)
        }
    }

    func stopDeviceMotionUpdates() {
        motionClients = max(0, motionClients - 1)
        if motionClients == 0, isDeviceMotionRunning {
            motionManager.stopDeviceMotionUpdates()
            isDeviceMotionRunning = false
            lastMotionYawRadians = nil
            isDeviceMoving = false
        }
    }

    private func handleDeviceMotion(_ motion: CMDeviceMotion) {
        let yawRadians = motion.attitude.yaw
        if let lastYaw = lastMotionYawRadians {
            // .xArbitraryZVertical 기준: z축이 위쪽(중력 반대)이라 yaw 변화가 수평 회전각이 된다.
            // CoreMotion yaw는 위에서 볼 때 반시계(+)이고, 나침반 방위는 시계(+)이므로 부호를 뒤집는다.
            let yawDeltaDegrees = GeoMath.normalizedDelta(GeoMath.degrees(yawRadians - lastYaw))
            inertialHeadingDegrees = GeoMath.normalizedAngle(inertialHeadingDegrees - yawDeltaDegrees)
        }
        lastMotionYawRadians = yawRadians
        motionYawDegrees = GeoMath.normalizedAngle(GeoMath.degrees(yawRadians))

        let acceleration = motion.userAcceleration
        let magnitude = sqrt(
            acceleration.x * acceleration.x
                + acceleration.y * acceleration.y
                + acceleration.z * acceleration.z
        )
        let moving = isDeviceMoving ? (magnitude > 0.035) : (magnitude > 0.08)
        if moving != isDeviceMoving {
            isDeviceMoving = moving
        }
    }

    // MARK: - 보행 경로 기록 (CMPedometer + 나침반 + 코너 검출)

    /// 보행 경로 기록을 시작한다. 현 위치가 내 차(원점 0, 0)가 된다.
    func startRouteTracking() {
        guard !isRecordingRoute else { return }
        if isGuideWalking {
            stopGuideWalking()
        }

        let startDate = Date()
        let startHeading = hasValidHeading ? headingDegrees : currentSegmentHeading
        routeHasAnchorHeading = hasValidHeading

        isRecordingRoute = true
        routeStartedAt = startDate
        liveSteps = 0
        liveDistance = 0
        liveRouteSteps = 0
        liveRouteDistance = 0
        liveX = 0
        liveY = 0
        lastPedometerDistance = 0
        lastPedometerSteps = 0
        pendingTurnSamples = 0
        pendingTurnDelta = 0
        currentSegmentHeading = startHeading
        liveCorners = []
        liveRoutePoints = [
            RoutePoint(
                x: 0,
                y: 0,
                heading: startHeading,
                distance: 0,
                altitudeDelta: relativeAltitude ?? 0,
                timestamp: startDate
            )
        ]
        inertialHeadingDegrees = startHeading

        startHeadingUpdates()
        startDeviceMotionUpdates()
        startAltimeterIfNeeded()
        startRoutePedometer(from: startDate)
    }

    /// 보행 경로 기록을 멈추고 완성된 경로를 돌려준다.
    @discardableResult
    func stopRouteTracking() -> WalkingRoute? {
        guard isRecordingRoute else { return nil }
        isRecordingRoute = false
        pedometer.stopUpdates()
        stopHeadingUpdates()
        stopDeviceMotionUpdates()
        pendingTurnSamples = 0
        pendingTurnDelta = 0

        let endedAt = Date()
        let route = WalkingRoute(
            points: liveRoutePoints,
            corners: liveCorners,
            totalDistance: max(liveRouteDistance, liveRoutePoints.last?.distance ?? 0),
            totalSteps: liveRouteSteps,
            startedAt: routeStartedAt ?? endedAt,
            endedAt: endedAt,
            startFloor: floorBaseline,
            estimatedEndFloor: estimatedFloor,
            altitudeChange: relativeAltitude ?? 0,
            isFinished: true
        )
        routeStartedAt = nil
        return route
    }

    private func startRoutePedometer(from startDate: Date) {
        guard CMPedometer.isStepCountingAvailable() else {
            isPedometerAvailable = false
            lastErrorMessage = "이 기기에서는 걸음 수 측정을 사용할 수 없어요."
            return
        }
        isPedometerAvailable = true
        pedometer.startUpdates(from: startDate) { [weak self] data, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async {
                    self.lastErrorMessage = "만보계 오류: \(error.localizedDescription)"
                }
                return
            }
            guard let data else { return }
            let cumulativeDistance = data.distance?.doubleValue ?? 0
            let cumulativeSteps = data.numberOfSteps.intValue
            let cadence = data.currentCadence?.doubleValue
            let pace = data.currentPace?.doubleValue
            DispatchQueue.main.async {
                guard self.isRecordingRoute else { return }
                self.handleRoutePedometerUpdate(
                    cumulativeDistance: cumulativeDistance,
                    cumulativeSteps: cumulativeSteps,
                    cadence: cadence,
                    pace: pace
                )
            }
        }
    }

    private func handleRoutePedometerUpdate(cumulativeDistance: Double, cumulativeSteps: Int, cadence: Double?, pace: Double?) {
        let steps = max(cumulativeSteps, lastPedometerSteps)
        let distance = max(cumulativeDistance, lastPedometerDistance)
        let deltaSteps = steps - lastPedometerSteps
        let deltaDistance = distance - lastPedometerDistance
        lastPedometerSteps = steps
        lastPedometerDistance = distance
        liveSteps = steps
        liveDistance = distance
        liveRouteSteps = steps
        liveCadence = cadence
        livePace = pace

        guard deltaSteps > 0 || deltaDistance > 0.05 else { return }

        let meters: Double
        if CMPedometer.isDistanceAvailable(), deltaDistance > 0.05 {
            meters = deltaDistance
        } else {
            meters = Double(max(deltaSteps, 1)) * defaultStepLengthMeters
        }
        appendRouteMovement(meters: meters)
    }

    /// 이번 업데이트에서 걸은 만큼 위치를 이동시키고, 진행 방향이 35° 이상 바뀌었으면 코너 노드를 분리한다.
    private func appendRouteMovement(meters: Double) {
        guard isRecordingRoute, meters > 0 else { return }

        // 코너 검출: 나침반 헤딩이 유효할 때만. 한 번의 튐은 무시하고 같은 편차가 2회 연속일 때 확정한다.
        if hasValidHeading, routeHasAnchorHeading {
            let deviation = GeoMath.normalizedDelta(headingDegrees - currentSegmentHeading)
            if abs(deviation) >= cornerThresholdDegrees {
                pendingTurnSamples += 1
                pendingTurnDelta = deviation
                if pendingTurnSamples >= 2 {
                    commitCorner(turnDegrees: pendingTurnDelta, headingBefore: currentSegmentHeading, headingAfter: headingDegrees)
                    currentSegmentHeading = headingDegrees
                    pendingTurnSamples = 0
                    pendingTurnDelta = 0
                }
            } else {
                pendingTurnSamples = 0
                pendingTurnDelta = 0
            }
        }

        let headingUsed = headingForMovement()
        let headingRadians = GeoMath.radians(headingUsed)
        liveX += meters * sin(headingRadians)
        liveY += meters * cos(headingRadians)
        liveRouteDistance += meters

        let point = RoutePoint(
            x: liveX,
            y: liveY,
            heading: headingUsed,
            distance: liveRouteDistance,
            altitudeDelta: relativeAltitude ?? 0,
            timestamp: Date()
        )
        liveRoutePoints.append(point)
    }

    private func headingForMovement() -> Double {
        if hasValidHeading { return headingDegrees }
        return GeoMath.normalizedAngle(inertialHeadingDegrees)
    }

    private func commitCorner(turnDegrees: Double, headingBefore: Double, headingAfter: Double) {
        let corner = CornerNode(
            pointIndex: max(liveRoutePoints.count - 1, 0),
            x: liveX,
            y: liveY,
            turnDegrees: turnDegrees,
            headingBefore: headingBefore,
            headingAfter: headingAfter,
            distanceFromStart: liveRouteDistance,
            altitudeDelta: relativeAltitude ?? 0
        )
        // 같은 자리에서 연속으로 생긴 코너는 하나로 합친다.
        if let last = liveCorners.last, hypot(corner.x - last.x, corner.y - last.y) < 0.6 {
            liveCorners[liveCorners.count - 1] = corner
        } else {
            liveCorners.append(corner)
        }
    }

    // MARK: - 지하 역추적용 보행 측정

    /// 지금부터 걸은 거리(m)를 만보계로 잰다. 역추적 안내에서 현재 구간의 남은 거리를 계산하는 데 쓴다.
    func startGuideWalking() {
        guard !isGuideWalking else { return }
        guard !isRecordingRoute else { return }
        guard CMPedometer.isStepCountingAvailable() else { return }
        isGuideWalking = true
        guideWalkedDistance = 0
        guideSteps = 0
        pedometer.startUpdates(from: Date()) { [weak self] data, error in
            guard let self, error == nil, let data else { return }
            let distance = data.distance?.doubleValue ?? 0
            let steps = data.numberOfSteps.intValue
            DispatchQueue.main.async {
                guard self.isGuideWalking else { return }
                self.guideSteps = steps
                if CMPedometer.isDistanceAvailable(), distance > 0 {
                    self.guideWalkedDistance = distance
                } else {
                    self.guideWalkedDistance = Double(steps) * self.defaultStepLengthMeters
                }
            }
        }
    }

    func stopGuideWalking() {
        guard isGuideWalking else { return }
        isGuideWalking = false
        if !isRecordingRoute {
            pedometer.stopUpdates()
        }
    }

    // MARK: - GPS 위치 (CLLocationManager)

    var isAuthorizedForLocation: Bool {
        let status = locationManager.authorizationStatus
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }

    private func requestLocationPermissionIfNeeded() {
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }

    /// 🧭 GPS 직선 안내 모드에서 계속 위치를 추적한다.
    func startLocationUpdates() {
        isContinuousLocationRequested = true
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            startLocationManagerIfNeeded()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func stopLocationUpdates() {
        isContinuousLocationRequested = false
        if oneShotCallbacks.isEmpty {
            locationManager.stopUpdatingLocation()
            isTrackingLocation = false
        }
    }

    /// 한 번만 현재 GPS 좌표를 가져온다. (📍 GPS 주차 저장)
    func captureCurrentCoordinate(timeout: TimeInterval = 10, completion: @escaping (Result<SavedCoordinate, LocationCaptureError>) -> Void) {
        guard CLLocationManager.locationServicesEnabled() else {
            completion(.failure(.servicesDisabled))
            return
        }
        let status = locationManager.authorizationStatus
        switch status {
        case .denied, .restricted:
            completion(.failure(.permissionDenied))
            return
        case .notDetermined:
            oneShotCallbacks.append(completion)
            if oneShotStartedAt == nil { oneShotStartedAt = Date() }
            locationManager.requestWhenInUseAuthorization()
            scheduleOneShotTimeout(timeout)
        case .authorizedWhenInUse, .authorizedAlways:
            oneShotCallbacks.append(completion)
            if oneShotStartedAt == nil { oneShotStartedAt = Date() }
            startLocationManagerIfNeeded()
            scheduleOneShotTimeout(timeout)
        @unknown default:
            completion(.failure(.unavailable))
        }
    }

    private func scheduleOneShotTimeout(_ timeout: TimeInterval) {
        oneShotTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.finishOneShotWithBestOrTimeout()
        }
        oneShotTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func startLocationManagerIfNeeded() {
        guard isAuthorizedForLocation else { return }
        if !isTrackingLocation {
            locationManager.startUpdatingLocation()
            isTrackingLocation = true
        }
    }

    private func finishOneShot(with result: Result<SavedCoordinate, LocationCaptureError>) {
        oneShotTimer?.cancel()
        oneShotTimer = nil
        let callbacks = oneShotCallbacks
        oneShotCallbacks.removeAll()
        oneShotBest = nil
        oneShotStartedAt = nil
        if !isContinuousLocationRequested {
            locationManager.stopUpdatingLocation()
            isTrackingLocation = false
        }
        callbacks.forEach { $0(result) }
    }

    private func finishOneShotWithBestOrTimeout() {
        guard !oneShotCallbacks.isEmpty else { return }
        if let best = oneShotBest {
            finishOneShot(with: .success(best))
        } else {
            finishOneShot(with: .failure(.timeout))
        }
    }

    private func handleLocationUpdate(_ location: CLLocation) {
        guard location.horizontalAccuracy >= 0 else { return }
        let coordinate = SavedCoordinate(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: location.altitude,
            horizontalAccuracy: location.horizontalAccuracy,
            timestamp: location.timestamp
        )
        currentLocation = coordinate

        guard !oneShotCallbacks.isEmpty else { return }
        if oneShotBest == nil || coordinate.horizontalAccuracy <= (oneShotBest?.horizontalAccuracy ?? .greatestFiniteMagnitude) {
            oneShotBest = coordinate
        }
        let elapsed = oneShotStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        if coordinate.horizontalAccuracy <= 25 {
            finishOneShot(with: .success(coordinate))
        } else if elapsed > 4, coordinate.horizontalAccuracy <= 100 {
            finishOneShot(with: .success(coordinate))
        }
    }

    private func handleHeadingUpdate(_ newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        let trueHeading = newHeading.trueHeading
        let magneticHeading = newHeading.magneticHeading
        let heading: Double
        if trueHeading >= 0 {
            heading = trueHeading
        } else if magneticHeading >= 0 {
            heading = magneticHeading
        } else {
            return
        }
        headingDegrees = GeoMath.normalizedAngle(heading)
        headingAccuracy = newHeading.headingAccuracy
        hasValidHeading = true
        inertialHeadingDegrees = headingDegrees

        // 기록 시작 시 나침반 값이 아직 없었다면, 첫 유효 헤딩을 기준 방향으로 삼는다.
        if isRecordingRoute, !routeHasAnchorHeading, liveRoutePoints.count <= 1 {
            currentSegmentHeading = headingDegrees
            routeHasAnchorHeading = true
            if !liveRoutePoints.isEmpty {
                liveRoutePoints[0].heading = headingDegrees
            }
        }
    }
}

// MARK: - CLLocationManagerDelegate

extension MotionTrackingService: CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.authorizationStatus = status
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                if self.isContinuousLocationRequested || !self.oneShotCallbacks.isEmpty {
                    self.startLocationManagerIfNeeded()
                }
                self.ensureHeadingRunning()
            case .denied, .restricted:
                if !self.oneShotCallbacks.isEmpty {
                    self.finishOneShot(with: .failure(.permissionDenied))
                }
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        DispatchQueue.main.async { [weak self] in
            self?.handleLocationUpdate(location)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let nsError = error as NSError
        if nsError.code == CLError.denied.rawValue {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if !self.oneShotCallbacks.isEmpty {
                    self.finishOneShot(with: .failure(.permissionDenied))
                }
            }
        }
        // 위치를 아직 못 잡은 경우(kCLErrorLocationUnknown)는 다음 업데이트를 기다린다.
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        DispatchQueue.main.async { [weak self] in
            self?.handleHeadingUpdate(newHeading)
        }
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        false
    }
}
