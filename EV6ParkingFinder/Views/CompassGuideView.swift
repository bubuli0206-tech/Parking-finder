//
//  CompassGuideView.swift
//  EV6ParkingFinder
//
//  🧭 화살표 안내 탭
//  - 🛰️ GPS 직선 안내(야외·지상): Haversine 거리 + Bearing 방위 + 나침반 헤딩으로 회전하는 큰 화살표
//  - 🚶 지하 경로 역추적(실내): 차 → 출구 보행 경로를 거꾸로 따라가는 단계별 안내
//  - Apple / 카카오 / 네이버 지도 길찾기 링크
//

import SwiftUI
import UIKit

// MARK: - 안내 모드

enum GuideMode: String, CaseIterable, Identifiable {
    case gps
    case underground

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gps: return "🛰️ GPS 직선 안내 (야외·지상)"
        case .underground: return "🚶 지하 경로 역추적 (실내)"
        }
    }
}

// MARK: - CompassGuideView

struct CompassGuideView: View {

    @EnvironmentObject private var store: ParkingStore
    @EnvironmentObject private var tracker: MotionTrackingService

    /// 기록 탭에서 "안내 보기"로 넘어올 때 선택되는 주차 기록. nil이면 모드에 맞는 최근 기록 자동 선택.
    @Binding var selectedRecordID: UUID?

    @State private var mode: GuideMode = .gps
    @State private var currentLegIndex: Int = 0
    @State private var legBaselineDistance: Double = 0
    @State private var hasArrived: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    modePicker
                    recordPicker

                    if store.records.isEmpty {
                        EmptyHintCard(
                            icon: "🚗",
                            title: "아직 저장된 주차 위치가 없어요",
                            message: "🚗 주차 기록 탭에서 층수·기둥·GPS·보행 경로를 입력하고 저장하면 여기서 화살표 안내를 보여 드려요."
                        )
                    } else if mode == .gps {
                        gpsGuideContent
                    } else {
                        undergroundGuideContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("🧭 화살표 안내")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                tracker.startHeadingUpdates()
                applyMode(mode)
            }
            .onDisappear {
                tracker.stopHeadingUpdates()
                tracker.stopLocationUpdates()
                tracker.stopGuideWalking()
            }
            .onChange(of: mode) { _, newMode in
                applyMode(newMode)
            }
            .onChange(of: selectedRecordID) { _, _ in
                if mode == .underground {
                    resetUndergroundWalk()
                }
            }
            .onChange(of: tracker.guideWalkedDistance) { _, walked in
                handleGuideProgress(walked)
            }
        }
    }

    // MARK: 모드 · 기록 선택

    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach(GuideMode.allCases) { option in
                Button {
                    mode = option
                } label: {
                    Text(option.title)
                        .font(.footnote.weight(.bold))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(mode == option ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                        )
                        .foregroundStyle(mode == option ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// GPS 직선 안내에 쓸 기록: 선택된 기록 → 좌표가 있는 최신 기록 → 최신 기록.
    private var gpsRecord: ParkingRecord? {
        if let id = selectedRecordID, let record = store.records.first(where: { $0.id == id }) {
            return record
        }
        return store.records.first(where: { $0.coordinate != nil }) ?? store.records.first
    }

    /// 지하 역추적에 쓸 기록: 선택된 기록 → 보행 경로가 있는 최신 기록 → 최신 기록.
    private var undergroundRecord: ParkingRecord? {
        if let id = selectedRecordID, let record = store.records.first(where: { $0.id == id }) {
            return record
        }
        return store.records.first(where: { $0.route?.isUsable == true }) ?? store.records.first
    }

    private var activeRecord: ParkingRecord? {
        mode == .gps ? gpsRecord : undergroundRecord
    }

    @ViewBuilder
    private var recordPicker: some View {
        if !store.records.isEmpty {
            let record = activeRecord
            Menu {
                ForEach(store.records.prefix(15)) { item in
                    Button {
                        selectedRecordID = item.id
                    } label: {
                        Text("\(item.summaryTitle) · \(item.createdAt.formatted(date: .numeric, time: .shortened))")
                    }
                }
                if selectedRecordID != nil {
                    Button("자동 선택으로 되돌리기") {
                        selectedRecordID = nil
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Text(record?.floor.displayName ?? "—")
                        .font(.headline.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.15)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record?.summaryTitle ?? "기록 선택")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(recordSubtitle(record))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
            }
        }
    }

    private func recordSubtitle(_ record: ParkingRecord?) -> String {
        guard let record else { return "눌러서 기록 선택" }
        let dateText = record.createdAt.formatted(date: .abbreviated, time: .shortened)
        return selectedRecordID == nil ? "\(dateText) · 자동 선택" : dateText
    }

    // MARK: 모드 전환

    private func applyMode(_ newMode: GuideMode) {
        switch newMode {
        case .gps:
            tracker.stopGuideWalking()
            tracker.startLocationUpdates()
        case .underground:
            tracker.stopLocationUpdates()
            resetUndergroundWalk()
        }
    }

    private func resetUndergroundWalk() {
        currentLegIndex = 0
        hasArrived = false
        legBaselineDistance = 0
        tracker.stopGuideWalking()
        tracker.startGuideWalking()
        legBaselineDistance = 0
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - 🛰️ GPS 직선 안내

    private var gpsTarget: SavedCoordinate? {
        gpsRecord?.coordinate
    }

    private var gpsDistance: Double? {
        guard let target = gpsTarget, let me = tracker.currentLocation else { return nil }
        return GeoMath.haversineDistance(from: me, to: target)
    }

    private var gpsBearing: Double? {
        guard let target = gpsTarget, let me = tracker.currentLocation else { return nil }
        return GeoMath.bearing(from: me, to: target)
    }

    private var gpsArrowAngle: Double {
        guard let bearing = gpsBearing else { return 0 }
        return GeoMath.relativeArrowAngle(targetBearing: bearing, deviceHeading: tracker.headingDegrees)
    }

    private var gpsSubtitle: String {
        guard let bearing = gpsBearing, let distance = gpsDistance else {
            return "내 위치를 확인하는 중…"
        }
        let direction = GeoMath.compassDirectionName(for: bearing)
        let clock = GeoMath.clockDirectionName(for: bearing)
        let steps = GeoMath.estimatedSteps(forDistance: distance)
        return "\(direction) \(clock) 방향 · 약 \(steps)걸음"
    }

    private var gpsFooter: String? {
        guard let distance = gpsDistance else { return nil }
        let seconds = GeoMath.estimatedWalkingSeconds(forDistance: distance)
        return "걸어서 \(GeoMath.walkingTimeText(seconds)) · GPS 직선 안내"
    }

    @ViewBuilder
    private var gpsGuideContent: some View {
        if let record = gpsRecord, let target = record.coordinate {
            CompassHUDView(
                arrowAngle: gpsArrowAngle,
                heading: tracker.headingDegrees,
                eyebrow: "🛰️ 내 차까지",
                title: gpsDistance.map { GeoMath.distanceText($0) } ?? "위치 확인 중",
                subtitle: gpsSubtitle,
                footer: gpsFooter
            )

            if !tracker.hasValidHeading {
                warningRow("🧭 나침반을 보정하는 중이에요. 아이폰을 8자 모양으로 흔들면 빨리 잡혀요. 지금은 화살표가 북쪽 기준으로 돌아가요.")
            }

            if tracker.currentLocation == nil {
                locationPermissionNotice
            }

            infoCard(for: record)
            mapLinksSection(for: target)
        } else {
            EmptyHintCard(
                icon: "🛰️",
                title: "이 기록에는 GPS 좌표가 없어요",
                message: "좌표가 있는 다른 기록을 위에서 고르거나 ‘자동 선택’으로 되돌려 주세요.\n지하 주차는 🚶 지하 경로 역추적을 사용하세요."
            )
        }
    }

    @ViewBuilder
    private var locationPermissionNotice: some View {
        if tracker.authorizationStatus == .denied || tracker.authorizationStatus == .restricted {
            VStack(alignment: .leading, spacing: 8) {
                Text("📍 위치 권한이 꺼져 있어요.\n설정 → EV6 주차 → 위치에서 ‘앱을 사용하는 동안’과 ‘정확한 위치’를 허용해 주세요.")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    openAppSettings()
                } label: {
                    Label("설정 열기", systemImage: "gearshape.fill")
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.14)))
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("🛰️ 현재 GPS 위치를 찾는 중… 하늘이 트인 곳이 아니면 시간이 조금 걸려요.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        }
    }

    // MARK: - 🚶 지하 경로 역추적

    private var retraceLegs: [RetraceLeg] {
        undergroundRecord?.route?.retraceLegs ?? []
    }

    private var safeLegIndex: Int {
        guard !retraceLegs.isEmpty else { return 0 }
        return min(max(currentLegIndex, 0), retraceLegs.count - 1)
    }

    private var currentLeg: RetraceLeg? {
        guard retraceLegs.indices.contains(safeLegIndex) else { return nil }
        return retraceLegs[safeLegIndex]
    }

    private var nextLeg: RetraceLeg? {
        let nextIndex = safeLegIndex + 1
        guard retraceLegs.indices.contains(nextIndex) else { return nil }
        return retraceLegs[nextIndex]
    }

    private var isLastLeg: Bool {
        safeLegIndex >= max(retraceLegs.count - 1, 0)
    }

    private var walkedInCurrentLeg: Double {
        max(0, tracker.guideWalkedDistance - legBaselineDistance)
    }

    private var remainingInCurrentLeg: Double {
        guard let leg = currentLeg else { return 0 }
        return max(0, leg.distance - walkedInCurrentLeg)
    }

    private var remainingTotalDistance: Double {
        guard !retraceLegs.isEmpty else { return 0 }
        var total = remainingInCurrentLeg
        if safeLegIndex + 1 < retraceLegs.count {
            for index in (safeLegIndex + 1)..<retraceLegs.count {
                total += retraceLegs[index].distance
            }
        }
        return total
    }

    private var undergroundArrowAngle: Double {
        guard let leg = currentLeg else { return 0 }
        return GeoMath.relativeArrowAngle(targetBearing: leg.bearing, deviceHeading: tracker.headingDegrees)
    }

    @ViewBuilder
    private var undergroundGuideContent: some View {
        if let record = undergroundRecord, let route = record.route, route.isUsable, !retraceLegs.isEmpty {
            if hasArrived {
                arrivalCard(for: record)
            } else if let leg = currentLeg {
                CompassHUDView(
                    arrowAngle: undergroundArrowAngle,
                    heading: tracker.headingDegrees,
                    eyebrow: "🚶 지하 역추적 \(safeLegIndex + 1)/\(retraceLegs.count)",
                    title: GeoMath.distanceText(remainingTotalDistance),
                    subtitle: "\(GeoMath.compassDirectionName(for: leg.bearing)) \(GeoMath.clockDirectionName(for: leg.bearing)) 방향 · 약 \(GeoMath.estimatedSteps(forDistance: remainingTotalDistance))걸음",
                    footer: "이 구간 남은 거리 \(GeoMath.distanceText(remainingInCurrentLeg)) · 전체 \(retraceLegs.count)단계"
                )

                currentInstructionCard(leg: leg)

                if !tracker.hasValidHeading {
                    warningRow("🧭 나침반을 보정하는 중이에요. 아이폰을 8자 모양으로 흔들면 빨리 잡혀요. 지금은 화살표가 북쪽 기준으로 돌아가요.")
                }

                stepControls

                stepListCard(legs: retraceLegs)

                infoCard(for: record)

                if let coordinate = record.coordinate {
                    mapLinksSection(for: coordinate)
                }
            }
        } else if let record = undergroundRecord, record.route != nil {
            EmptyHintCard(
                icon: "🚶",
                title: "보행 경로가 너무 짧아요",
                message: "이 기록의 경로는 1m가 안 돼 역추적 안내에 쓸 수 없어요.\n🚗 주차 기록 탭에서 경로를 다시 기록해 주세요."
            )
        } else {
            EmptyHintCard(
                icon: "🚶",
                title: "이 기록에는 보행 경로가 없어요",
                message: "🚗 주차 기록 탭에서 차를 떠나기 전 ‘🚶 보행 경로 기록 시작’을 누르고 엘리베이터·출구까지 걸어 기록하세요.\n경로가 있는 다른 기록을 위에서 고를 수도 있어요."
            )
        }
    }

    private func currentInstructionCard(leg: RetraceLeg) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.15))
                        .frame(width: 46, height: 46)
                    if let turn = leg.turn {
                        Image(systemName: turn.symbolName)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text("\(safeLegIndex + 1)")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("지금 안내 · \(safeLegIndex + 1)단계").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(leg.instruction)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let nextLeg {
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    Text("다음").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nextLeg.instruction).font(.footnote.weight(.semibold))
                        Text("그다음 구간 · \(GeoMath.distanceText(nextLeg.distance)) · \(GeoMath.compassDirectionName(for: nextLeg.bearing)) 방향")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var stepControls: some View {
        VStack(spacing: 8) {
            Button {
                advanceLeg()
            } label: {
                Label(
                    isLastLeg ? "🚗 내 차 도착 확인" : "✅ 도착했어요 · 다음 단계",
                    systemImage: isLastLeg ? "checkmark.circle.fill" : "arrow.right.circle.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            HStack(spacing: 10) {
                Button {
                    goToPreviousLeg()
                } label: {
                    Label("이전 단계", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(safeLegIndex == 0)

                Button {
                    resetUndergroundWalk()
                } label: {
                    Label("처음부터 다시", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func stepListCard(legs: [RetraceLeg]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("단계별 역추적 안내 (\(legs.count)단계)").font(.headline)
            ForEach(legs) { leg in
                stepRow(leg: leg, isLastRow: leg.id == legs.last?.id)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    @ViewBuilder
    private func stepRow(leg: RetraceLeg, isLastRow: Bool) -> some View {
        let isCurrent = leg.id == safeLegIndex
        let isDone = leg.id < safeLegIndex
        HStack(alignment: .top, spacing: 10) {
            Text("\(leg.id + 1)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(isCurrent ? Color.accentColor : Color.gray.opacity(0.2)))
                .foregroundStyle(isCurrent ? Color.white : Color.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(leg.instruction)
                    .font(.footnote.weight(isCurrent ? .bold : .regular))
                    .foregroundStyle(isDone ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(GeoMath.distanceText(leg.distance)) · \(GeoMath.compassDirectionName(for: leg.bearing)) 방향")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if isDone {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
            } else if isCurrent {
                Image(systemName: "location.fill").foregroundStyle(Color.accentColor)
            }
        }
        if !isLastRow {
            Divider()
        }
    }

    private func arrivalCard(for record: ParkingRecord) -> some View {
        VStack(spacing: 12) {
            Text("🎉").font(.system(size: 64))
            Text("내 차에 도착했어요!").font(.title2.weight(.heavy))
            Text("🅿️ \(record.summaryTitle)").font(.headline)
            if !record.memo.isEmpty {
                Text("📝 \(record.memo)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let route = record.route {
                Text("기록 경로 \(route.summaryText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ArrivalPhotoView(photoPath: record.photoPath)
            Button {
                resetUndergroundWalk()
            } label: {
                Label("🔄 처음부터 다시 안내", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    // MARK: 역추적 진행

    private func handleGuideProgress(_ walked: Double) {
        guard mode == .underground, !hasArrived, let leg = currentLeg else { return }
        guard leg.distance > 0.5 else {
            advanceLeg()
            return
        }
        let walkedInLeg = max(0, walked - legBaselineDistance)
        if walkedInLeg >= leg.distance - 0.2 {
            advanceLeg()
        }
    }

    private func advanceLeg() {
        guard !retraceLegs.isEmpty else { return }
        if safeLegIndex + 1 < retraceLegs.count {
            currentLegIndex = safeLegIndex + 1
            legBaselineDistance = tracker.guideWalkedDistance
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            hasArrived = true
            tracker.stopGuideWalking()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func goToPreviousLeg() {
        guard safeLegIndex > 0 else { return }
        currentLegIndex = safeLegIndex - 1
        legBaselineDistance = tracker.guideWalkedDistance
        hasArrived = false
    }

    // MARK: - 공용 카드

    private func warningRow(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.orange.opacity(0.14)))
    }

    private func infoCard(for record: ParkingRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("🅿️ 내 차 정보").font(.headline)
            InfoRow(label: "위치", value: record.summaryTitle)
            if !record.memo.isEmpty {
                InfoRow(label: "메모", value: record.memo)
            }
            if let coordinate = record.coordinate {
                InfoRow(label: "GPS", value: "\(coordinate.latitudeText), \(coordinate.longitudeText) · \(coordinate.accuracyText)")
            }
            if let route = record.route {
                InfoRow(label: "보행 경로", value: route.summaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func mapLinksSection(for coordinate: SavedCoordinate) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("지도 앱으로 길찾기").font(.headline)
            HStack(spacing: 8) {
                MapLinkButton(
                    title: "Apple 지도",
                    symbol: "apple.logo",
                    background: Color.black,
                    foreground: Color.white
                ) {
                    if let url = appleMapsURL(for: coordinate) {
                        UIApplication.shared.open(url)
                    }
                }
                MapLinkButton(
                    title: "카카오맵",
                    symbol: "map.fill",
                    background: Color(red: 0.98, green: 0.79, blue: 0.0),
                    foreground: Color.black
                ) {
                    openKakaoMap(to: coordinate)
                }
                MapLinkButton(
                    title: "네이버 지도",
                    symbol: "map.fill",
                    background: Color(red: 0.02, green: 0.78, blue: 0.33),
                    foreground: Color.white
                ) {
                    openNaverMap(to: coordinate)
                }
            }
            Text("지도 앱이 설치돼 있으면 도보 길찾기로 열리고, 없으면 앱스토어·모바일 웹으로 연결해요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    // MARK: 지도 링크

    private func appleMapsURL(for coordinate: SavedCoordinate) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/"
        components.queryItems = [
            URLQueryItem(name: "daddr", value: "\(coordinate.latitude),\(coordinate.longitude)"),
            URLQueryItem(name: "q", value: "EV6 주차 위치"),
            URLQueryItem(name: "dirflg", value: "w")
        ]
        return components.url
    }

    private func openKakaoMap(to coordinate: SavedCoordinate) {
        let target = "\(coordinate.latitude),\(coordinate.longitude)"
        if let appURL = URL(string: "kakaomap://route?ep=\(target)&by=foot"),
           UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
            return
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "m.map.kakao.com"
        components.path = "/scheme/route"
        components.queryItems = [
            URLQueryItem(name: "ep", value: target),
            URLQueryItem(name: "by", value: "foot")
        ]
        if let webURL = components.url {
            UIApplication.shared.open(webURL)
        }
    }

    private func openNaverMap(to coordinate: SavedCoordinate) {
        let appName = Bundle.main.bundleIdentifier ?? "com.bubuli0206.ev6parkingfinder"
        var items: [URLQueryItem] = []
        if let me = tracker.currentLocation {
            items.append(URLQueryItem(name: "slat", value: String(format: "%.7f", me.latitude)))
            items.append(URLQueryItem(name: "slng", value: String(format: "%.7f", me.longitude)))
            items.append(URLQueryItem(name: "sname", value: "현재 위치"))
        }
        items.append(URLQueryItem(name: "dlat", value: String(format: "%.7f", coordinate.latitude)))
        items.append(URLQueryItem(name: "dlng", value: String(format: "%.7f", coordinate.longitude)))
        items.append(URLQueryItem(name: "dname", value: "EV6 주차 위치"))
        items.append(URLQueryItem(name: "appname", value: appName))

        var components = URLComponents()
        components.scheme = "nmap"
        components.host = "route"
        components.path = "/walk"
        components.queryItems = items

        if let appURL = components.url, UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
        } else if let storeURL = URL(string: "https://apps.apple.com/kr/app/id311867728") {
            // 네이버 지도 앱이 없으면 앱스토어의 네이버 지도 페이지로 보낸다.
            UIApplication.shared.open(storeURL)
        }
    }
}

// MARK: - 다크 나침반 HUD

/// 어두운 원형 나침반 위에서 화살표가 기기 헤딩 기준으로 부드럽게 회전하는 안내 HUD.
struct CompassHUDView: View {

    /// 화살표 회전 각도(시계방향 +). 0이면 아이폰 윗면(정면) 방향.
    let arrowAngle: Double
    /// 기기 상단 방위(0 = 북).
    let heading: Double
    let eyebrow: String
    let title: String
    let subtitle: String?
    let footer: String?

    @State private var displayedAngle: Double = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.07, blue: 0.12),
                            Color(red: 0.10, green: 0.14, blue: 0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            CompassRingView(heading: heading)
                .frame(width: 290, height: 290)
                .padding(.vertical, 36)

            Image(systemName: "location.north.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 136, height: 136)
                .foregroundStyle(
                    LinearGradient(
                        colors: [
                            Color(red: 0.40, green: 0.95, blue: 0.72),
                            Color(red: 0.18, green: 0.62, blue: 0.98)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color(red: 0.25, green: 0.80, blue: 0.70).opacity(0.55), radius: 16)
                .rotationEffect(.degrees(displayedAngle))
                .animation(.easeInOut(duration: 0.22), value: displayedAngle)
                .padding(.vertical, 36)

            VStack(spacing: 2) {
                Text(eyebrow)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.white.opacity(0.72))
                Spacer()
                Text(title)
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(red: 0.55, green: 0.95, blue: 0.80))
                        .multilineTextAlignment(.center)
                }
                if let footer {
                    Text(footer)
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
        }
        .frame(height: 360)
        .onAppear {
            displayedAngle = arrowAngle
        }
        .onChange(of: arrowAngle) { _, newValue in
            displayedAngle = shortestUnwrapped(newValue, near: displayedAngle)
        }
    }

    /// 359° → 1° 같은 경계에서 화살표가 한 바퀴 도는 것을 막는다.
    private func shortestUnwrapped(_ angle: Double, near reference: Double) -> Double {
        var value = angle
        while value - reference > 180 { value -= 360 }
        while value - reference < -180 { value += 360 }
        return value
    }
}

// MARK: - 나침반 눈금 링

/// 기기 헤딩에 맞춰 N/E/S/W 글자와 눈금이 돌아가는 원형 나침반 링.
struct CompassRingView: View {

    let heading: Double

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = max(min(size.width, size.height) / 2 - 10, 10)

            let circleRect = CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
            context.stroke(Path(ellipseIn: circleRect), with: .color(Color.white.opacity(0.18)), lineWidth: 1.5)

            // 5° 간격 눈금 (90°마다 굵게, 30°마다 중간)
            for index in 0..<72 {
                let degrees = Double(index) * 5.0 - heading
                let radians = (degrees - 90.0) * .pi / 180.0
                let isMajor = index % 18 == 0
                let isMedium = index % 6 == 0
                let tickLength: CGFloat = isMajor ? 16.0 : (isMedium ? 10.0 : 5.0)
                let inner = radius - tickLength
                let outer = radius
                let start = CGPoint(
                    x: center.x + CGFloat(cos(radians)) * inner,
                    y: center.y + CGFloat(sin(radians)) * inner
                )
                let end = CGPoint(
                    x: center.x + CGFloat(cos(radians)) * outer,
                    y: center.y + CGFloat(sin(radians)) * outer
                )
                var tickPath = Path()
                tickPath.move(to: start)
                tickPath.addLine(to: end)
                let opacity = isMajor ? 0.9 : (isMedium ? 0.45 : 0.22)
                context.stroke(tickPath, with: .color(Color.white.opacity(opacity)), lineWidth: isMajor ? 2.4 : 1.0)
            }

            // 8방위 글자
            let labels: [(Double, String)] = [
                (0.0, "N"), (45.0, "NE"), (90.0, "E"), (135.0, "SE"),
                (180.0, "S"), (225.0, "SW"), (270.0, "W"), (315.0, "NW")
            ]
            for (baseDegrees, label) in labels {
                let degrees = baseDegrees - heading
                let radians = (degrees - 90.0) * .pi / 180.0
                let ringRadius = radius - 32
                let point = CGPoint(
                    x: center.x + CGFloat(cos(radians)) * ringRadius,
                    y: center.y + CGFloat(sin(radians)) * ringRadius
                )
                let isNorth = label == "N"
                let text = Text(label)
                    .font(.system(size: isNorth ? 17 : 11, weight: isNorth ? .heavy : .semibold))
                    .foregroundColor(isNorth ? Color(red: 1.0, green: 0.42, blue: 0.38) : Color.white.opacity(0.72))
                context.draw(text, at: point, anchor: .center)
            }
        }
    }
}

// MARK: - 작은 공용 뷰

struct EmptyHintCard: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Text(icon).font(.system(size: 40))
            Text(title).font(.headline).multilineTextAlignment(.center)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }
}

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MapLinkButton: View {
    let title: String
    let symbol: String
    let background: Color
    let foreground: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.subheadline.weight(.bold))
                Text(title).font(.caption.weight(.bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(background))
            .foregroundStyle(foreground)
        }
        .buttonStyle(.plain)
    }
}

/// 도착 화면에서 보여 주는 기둥 사진.
struct ArrivalPhotoView: View {
    @EnvironmentObject private var store: ParkingStore
    let photoPath: String?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 200)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .task(id: photoPath) {
            image = store.image(forPhotoPath: photoPath)
        }
    }
}
