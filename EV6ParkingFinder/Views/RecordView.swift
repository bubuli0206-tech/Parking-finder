//
//  RecordView.swift
//  EV6ParkingFinder
//
//  🚗 주차 기록 탭
//  - 층수 선택 + 기압계 자동 층수 배지
//  - 구역/기둥/메모 입력, 카메라·사진 보관함으로 기둥 사진 1장 첨부
//  - 📍 GPS 주차 저장
//  - 🚶 보행 경로 기록 시작/종료 + 실시간 경로 캔버스 미니맵
//

import SwiftUI
import PhotosUI
import UIKit

struct RecordView: View {

    @EnvironmentObject private var store: ParkingStore
    @EnvironmentObject private var tracker: MotionTrackingService

    @State private var showCamera = false
    @State private var showCameraUnavailableAlert = false
    @State private var photoPickerItem: PhotosPickerItem?
    @State private var draftImage: UIImage?
    @State private var showOverwriteRouteDialog = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    banners
                    floorCard
                    detailCard
                    photoCard
                    captureCard
                    miniMapCard
                    saveSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("🚗 주차 기록")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                tracker.startAltimeterIfNeeded(baseline: store.draft.floor)
                if draftImage == nil {
                    draftImage = store.image(forPhotoPath: store.draft.photoPath)
                }
            }
            .onChange(of: store.draft.photoPath) { _, newPath in
                draftImage = store.image(forPhotoPath: newPath)
            }
            .onChange(of: photoPickerItem) { _, item in
                loadPickedPhoto(item)
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker(isPresented: $showCamera) { image in
                    store.setPhoto(image)
                }
                .ignoresSafeArea()
            }
            .alert("카메라를 사용할 수 없어요", isPresented: $showCameraUnavailableAlert) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("이 기기에서는 카메라 촬영을 지원하지 않아요. 사진 보관함에서 선택해 주세요.")
            }
            .confirmationDialog("이미 기록된 보행 경로가 있어요", isPresented: $showOverwriteRouteDialog, titleVisibility: .visible) {
                Button("덮어쓰고 새로 기록", role: .destructive) {
                    store.startRouteRecording(tracker: tracker)
                }
                Button("취소", role: .cancel) {}
            } message: {
                Text("새로 기록하면 지금 초안에 있는 경로가 지워집니다.")
            }
        }
    }

    // MARK: - 배너

    @ViewBuilder
    private var banners: some View {
        if let notice = store.shortcutNotice {
            HStack(alignment: .top, spacing: 10) {
                Text("⚡").font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text("단축어 자동 실행").font(.subheadline.weight(.bold))
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button {
                    store.dismissShortcutNotice()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.16)))
        }

        if let message = store.statusMessage {
            Text(message)
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(0.14)))
        }

        if let errorMessage = tracker.lastErrorMessage {
            Text("⚠️ \(errorMessage)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 층수 + 기압계

    private var floorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("층수").font(.headline)
                Spacer(minLength: 0)
                barometerBadge
            }

            Picker("내 차 층수", selection: $store.draft.floor) {
                ForEach(GarageFloor.pickerOrder) { floor in
                    Text(floor.displayName).tag(floor)
                }
            }
            .pickerStyle(.segmented)
            .disabled(tracker.isRecordingRoute)

            HStack(spacing: 8) {
                Text(barometerDetailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("기준점 리셋") {
                    store.resetBarometerBaseline(tracker: tracker)
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(tracker.isRecordingRoute)
            }

            HStack(spacing: 10) {
                Text("층고").font(.caption).foregroundStyle(.secondary)
                Slider(value: $tracker.floorHeight, in: 2.4...4.2, step: 0.1)
                    .frame(maxWidth: 170)
                    .disabled(tracker.isRecordingRoute)
                Text(String(format: "%.1fm", tracker.floorHeight))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    @ViewBuilder
    private var barometerBadge: some View {
        if let estimated = tracker.estimatedFloor {
            if tracker.isRecordingRoute {
                Text("📊 기압계 추정 현재 위치 \(estimated.displayName)")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.gray.opacity(0.18)))
                    .foregroundStyle(.secondary)
            } else if estimated == store.draft.floor {
                Text("📊 기압계 추정 \(estimated.displayName) ✓")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
                    .foregroundStyle(Color(red: 0.08, green: 0.56, blue: 0.36))
            } else {
                Button {
                    store.applyEstimatedFloor(tracker: tracker)
                } label: {
                    Text("📊 기압계 추정 \(estimated.displayName) · 적용")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.green.opacity(0.18)))
                        .foregroundStyle(Color(red: 0.08, green: 0.56, blue: 0.36))
                }
                .buttonStyle(.plain)
            }
        } else {
            Text("📊 기압계 사용 불가")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var barometerDetailText: String {
        guard tracker.isBarometerAvailable else {
            return "이 기기에는 기압 센서가 없어 층수를 자동 추정할 수 없어요."
        }
        guard tracker.isAltimeterActive, let relative = tracker.relativeAltitude else {
            return "기압계로 높이 변화를 재는 중…"
        }
        let baselineName = tracker.floorBaseline.displayName
        if abs(relative) < 0.15 {
            return "기준 \(baselineName) · 높이 변화 없음 (0.0m)"
        }
        let direction = relative < 0 ? "아래" : "위"
        return "기준 \(baselineName)에서 \(String(format: "%.1fm", abs(relative))) \(direction)"
    }

    // MARK: - 구역 · 기둥 · 메모

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("구역 · 기둥 · 메모").font(.headline)
            HStack(alignment: .top, spacing: 10) {
                inputField(title: "구역", placeholder: "예: A구역", text: $store.draft.zone, keyboard: .default)
                inputField(title: "기둥 번호", placeholder: "예: 12번", text: $store.draft.pillar, keyboard: .numbersAndPunctuation)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("메모").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextField("예: 엘리베이터 바로 앞, 흰색 SUV 옆", text: $store.draft.memo, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill)))
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private func inputField(title: String, placeholder: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.tertiarySystemFill)))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 기둥 사진

    private var photoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("기둥 사진 (1장)").font(.headline)
            if let image = draftImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 190)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 8) {
                    Button(role: .destructive) {
                        store.removePhotoFromDraft()
                    } label: {
                        Label("사진 삭제", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        openCamera()
                    } label: {
                        Label("다시 촬영", systemImage: "camera.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    PhotosPicker(selection: $photoPickerItem, matching: .images, photoLibrary: .shared()) {
                        Label("보관함에서 변경", systemImage: "photo.on.rectangle")
                            .font(.caption.weight(.semibold))
                    }
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 10) {
                    Button {
                        openCamera()
                    } label: {
                        Label("📷 카메라로 촬영", systemImage: "camera.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    PhotosPicker(selection: $photoPickerItem, matching: .images, photoLibrary: .shared()) {
                        Label("🖼 사진 보관함", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
                Text("기둥 번호·구역 표지판을 찍어 두면 나중에 찾기 쉬워요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    private func openCamera() {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            showCamera = true
        } else {
            showCameraUnavailableAlert = true
        }
    }

    private func loadPickedPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            await MainActor.run {
                if let data, let image = UIImage(data: data) {
                    store.setPhoto(image)
                } else {
                    store.flash("사진을 불러오지 못했어요. 다른 사진으로 다시 시도해 주세요.")
                }
                photoPickerItem = nil
            }
        }
    }

    // MARK: - GPS · 보행 경로

    private var captureCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("위치 저장").font(.headline)

            Button {
                store.captureGPSAndSave(tracker: tracker)
            } label: {
                HStack(spacing: 8) {
                    Text("📍 GPS 주차 저장").font(.headline)
                    Spacer(minLength: 4)
                    if store.isCapturingGPS {
                        ProgressView()
                    } else {
                        Text(store.draft.coordinate == nil ? "현재 GPS 위치로 내 차 저장" : "다시 눌러 최신 위치로 저장")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(tracker.isRecordingRoute || store.isCapturingGPS)

            if let coordinate = store.draft.coordinate {
                Text("🛰️ \(coordinate.latitudeText), \(coordinate.longitudeText) · \(coordinate.accuracyText) · \(coordinate.timestamp.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            routeRecordingControls
        }
        .padding(14)
        .background(cardBackground)
    }

    @ViewBuilder
    private var routeRecordingControls: some View {
        if tracker.isRecordingRoute {
            Button {
                store.stopRouteRecording(tracker: tracker)
            } label: {
                Label("🚶 보행 경로 기록 종료", systemImage: "stop.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)

            Text("엘리베이터·출구에 도착하면 위 버튼을 누르세요. 지금까지 \(GeoMath.distanceText(tracker.liveRouteDistance)) · \(tracker.liveRouteSteps)걸음 · 코너 \(tracker.liveCorners.count)개")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let route = store.draft.route {
            VStack(alignment: .leading, spacing: 4) {
                Text("기록된 보행 경로").font(.subheadline.weight(.bold))
                Text(route.summaryText).font(.caption).foregroundStyle(.secondary)
                Text("출구 → 내 차 역추적 \(route.retraceLegs.count)단계 · \(route.altitudeChangeText)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Button {
                showOverwriteRouteDialog = true
            } label: {
                Label("🚶 보행 경로 다시 기록", systemImage: "figure.walk")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        } else {
            Button {
                store.startRouteRecording(tracker: tracker)
            } label: {
                Label("🚶 보행 경로 기록 시작", systemImage: "figure.walk")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.25, green: 0.35, blue: 0.85))
            .controlSize(.large)

            Text("지하 주차장에서 차를 떠나기 전에 누르세요. 걸음마다 방향·거리를 기록해, 나중에 출구에서 내 차까지 거꾸로 안내해 드려요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 실시간 경로 미니맵

    private var miniMapCard: some View {
        let points = tracker.isRecordingRoute ? tracker.liveRoutePoints : (store.draft.route?.points ?? [])
        let corners = tracker.isRecordingRoute ? tracker.liveCorners : (store.draft.route?.corners ?? [])
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("실시간 경로 미니맵").font(.headline)
                Spacer()
                if tracker.isRecordingRoute {
                    HStack(spacing: 4) {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                        Text("기록 중").font(.caption.weight(.bold)).foregroundStyle(.red)
                    }
                } else if points.count >= 2 {
                    Text("위쪽 = 북쪽").font(.caption2).foregroundStyle(.secondary)
                }
            }
            RouteMiniMapView(points: points, corners: corners, isLive: tracker.isRecordingRoute)
                .frame(height: 220)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.tertiarySystemFill)))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            if points.count < 2 {
                Text(tracker.isRecordingRoute ? "걸음을 시작하면 경로가 그려져요." : "보행 경로를 기록하면 여기에 미니맵이 표시돼요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - 저장

    private var saveSection: some View {
        VStack(spacing: 10) {
            Button {
                store.saveDraftWithFeedback()
            } label: {
                Label("💾 주차 위치 저장", systemImage: "square.and.arrow.down.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.16, green: 0.72, blue: 0.55))
            .controlSize(.large)
            .disabled(tracker.isRecordingRoute || store.draft.isEmpty)

            if tracker.isRecordingRoute {
                Text("보행 경로 기록을 종료한 뒤 저장할 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if store.draft.isEmpty {
                Text("층수·구역·기둥·사진·GPS·보행 경로 중 하나 이상 입력하면 저장할 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Button(role: .destructive) {
                    store.discardDraft()
                } label: {
                    Label("초안 비우기", systemImage: "trash")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground))
    }
}

// MARK: - 실시간 경로 미니맵 (Canvas)

/// 보행 경로(상대 미터 좌표)를 위쪽 = 북쪽으로 그리는 캔버스 미니맵.
struct RouteMiniMapView: View {

    let points: [RoutePoint]
    let corners: [CornerNode]
    var isLive: Bool = false

    var body: some View {
        Canvas { context, size in
            // 옅은 격자
            var gridPath = Path()
            for index in 1..<6 {
                let x = size.width * CGFloat(index) / 6.0
                gridPath.move(to: CGPoint(x: x, y: 0))
                gridPath.addLine(to: CGPoint(x: x, y: size.height))
                let y = size.height * CGFloat(index) / 6.0
                gridPath.move(to: CGPoint(x: 0, y: y))
                gridPath.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(gridPath, with: .color(Color.gray.opacity(0.15)), lineWidth: 0.5)

            guard let first = points.first, let last = points.last else { return }

            // 경로 전체를 감싸도록 자동 확대/축소
            var minX = first.x
            var maxX = first.x
            var minY = first.y
            var maxY = first.y
            for point in points {
                minX = min(minX, point.x)
                maxX = max(maxX, point.x)
                minY = min(minY, point.y)
                maxY = max(maxY, point.y)
            }

            let padding: CGFloat = 30
            let spanX = max(maxX - minX, 1.0)
            let spanY = max(maxY - minY, 1.0)
            let availableWidth = max(size.width - padding * 2, 1)
            let availableHeight = max(size.height - padding * 2, 1)
            let scale = min(availableWidth / CGFloat(spanX), availableHeight / CGFloat(spanY))
            let centerX = (minX + maxX) / 2.0
            let centerY = (minY + maxY) / 2.0

            func mapPoint(_ x: Double, _ y: Double) -> CGPoint {
                // 화면 y는 아래로 증가하므로 북쪽(+)을 위로 그리려면 y를 뒤집는다.
                CGPoint(
                    x: size.width / 2 + CGFloat(x - centerX) * scale,
                    y: size.height / 2 - CGFloat(y - centerY) * scale
                )
            }

            // 경로 선
            var routePath = Path()
            routePath.move(to: mapPoint(first.x, first.y))
            for point in points.dropFirst() {
                routePath.addLine(to: mapPoint(point.x, point.y))
            }
            context.stroke(
                routePath,
                with: .color(Color.accentColor),
                style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
            )

            // 코너 노드
            for corner in corners {
                let point = mapPoint(corner.x, corner.y)
                let rect = CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)
                context.fill(Path(ellipseIn: rect), with: .color(.orange))
            }

            // 시작점(내 차)
            let carPoint = mapPoint(first.x, first.y)
            let carBackground = CGRect(x: carPoint.x - 14, y: carPoint.y - 14, width: 28, height: 28)
            context.fill(Path(ellipseIn: carBackground), with: .color(Color.accentColor.opacity(0.18)))
            context.draw(Text("🚗").font(.system(size: 20)), at: carPoint, anchor: .center)

            // 현재/출구 지점
            let endPoint = mapPoint(last.x, last.y)
            if isLive {
                let dot = CGRect(x: endPoint.x - 7, y: endPoint.y - 7, width: 14, height: 14)
                context.fill(Path(ellipseIn: dot), with: .color(.red))
            } else if points.count >= 2 {
                context.draw(Text("🚶").font(.system(size: 20)), at: endPoint, anchor: .center)
            }
        }
        .padding(6)
    }
}

// MARK: - 카메라 촬영 (UIImagePickerController 래퍼)

/// 카메라로 기둥 사진 1장을 찍는다. (시뮬레이터처럼 카메라가 없는 기기에서는 호출 전에 확인한다)
struct CameraPicker: UIViewControllerRepresentable {

    @Binding var isPresented: Bool
    let onImage: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {

        private let parent: CameraPicker

        init(parent: CameraPicker) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onImage(image)
            }
            parent.isPresented = false
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.isPresented = false
        }
    }
}
