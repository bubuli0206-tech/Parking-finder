//
//  HistoryView.swift
//  EV6ParkingFinder
//
//  🕘 기록 & 단축어 탭
//  - 최근 주차 이력 15건 (사진 썸네일·층수·구역/기둥·GPS·경로 요약, 안내 보기·삭제)
//  - CarPlay / EV6 블루투스 연결 해제 시 ev6parking://park 자동 실행 단축어 설정 방법
//

import SwiftUI
import UIKit

struct HistoryView: View {

    @EnvironmentObject private var store: ParkingStore

    @Binding var selectedTab: AppTab
    @Binding var selectedRecordID: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    usageSection
                } header: {
                    Text("📖 사용 순서")
                }

                Section {
                    if store.records.isEmpty {
                        Text("아직 저장된 주차 기록이 없어요.\n🚗 주차 기록 탭에서 첫 주차 위치를 저장해 보세요.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(Array(store.records.prefix(15))) { record in
                            HistoryRecordRow(
                                record: record,
                                onGuide: {
                                    selectedRecordID = record.id
                                    selectedTab = .guide
                                },
                                onDelete: {
                                    store.deleteRecord(record)
                                }
                            )
                            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                            .listRowBackground(Color.clear)
                        }
                    }
                } header: {
                    Text("🕘 최근 주차 이력 (최대 15건)")
                } footer: {
                    if store.records.count > 15 {
                        Text("전체 \(store.records.count)건 중 최근 15건만 보여 드려요.")
                    } else {
                        Text("카드를 왼쪽으로 밀면 삭제할 수 있어요.")
                    }
                }

                Section {
                    ShortcutGuideView()
                        .padding(.vertical, 4)
                } header: {
                    Text("⚡ CarPlay · 블루투스 끊김 자동 실행 단축어")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("🕘 기록 & 단축어")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var usageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            usageRow(icon: "🏢", title: "지하 주차장", text: "차를 세우고 내리기 전 🚗 주차 기록 탭에서 ‘🚶 보행 경로 기록 시작’ → 엘리베이터·출구까지 걷기 → ‘기록 종료’ → 구역·기둥·사진 입력 후 ‘💾 주차 위치 저장’")
            Divider()
            usageRow(icon: "🧭", title: "다시 찾을 때(지하)", text: "🧭 화살표 안내 탭 → ‘🚶 지하 경로 역추적 (실내)’ → 출구에서 화살표를 따라가며 ‘✅ 도착했어요 · 다음 단계’")
            Divider()
            usageRow(icon: "🛰️", title: "야외·지상 주차장", text: "🚗 주차 기록 탭에서 ‘📍 GPS 주차 저장’ → 🧭 화살표 안내 탭 → ‘🛰️ GPS 직선 안내 (야외·지상)’")
        }
        .padding(.vertical, 4)
    }

    private func usageRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(icon).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.bold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 주차 이력 카드

struct HistoryRecordRow: View {

    @EnvironmentObject private var store: ParkingStore

    let record: ParkingRecord
    let onGuide: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Text(record.floor.displayName)
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 42)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.15)))

                VStack(alignment: .leading, spacing: 3) {
                    Text(record.summaryTitle)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !record.memo.isEmpty {
                        Text("📝 \(record.memo)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            HStack(spacing: 6) {
                if record.hasGPS {
                    tag("🛰️ GPS")
                }
                if let route = record.route, route.isUsable {
                    tag("🚶 경로 \(route.distanceText) · 코너 \(route.corners.count)")
                }
                if record.photoPath != nil, thumbnail == nil {
                    tag("📷 사진")
                }
            }

            Button(action: onGuide) {
                Label("🧭 이 주차 위치로 안내 보기", systemImage: "location.north.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(Color.accentColor)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .task(id: record.photoPath) {
            thumbnail = store.thumbnailImage(forPhotoPath: record.photoPath, maxPixel: 180)
        }
        .swipeActions(edge: .trailing, allowFullScreenSwipe: true) {
            Button(role: .destructive, action: onDelete) {
                Label("삭제", systemImage: "trash")
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.gray.opacity(0.16)))
    }
}

// MARK: - 단축어 설정 안내

struct ShortcutGuideView: View {

    @State private var copied = false

    private let deepLink = "ev6parking://park"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("차 시동을 끄고 내리면 CarPlay(또는 EV6 블루투스)가 끊깁니다. 그 순간 아이폰 「단축어」가 이 앱을 자동으로 열어 주도록 설정하면, 앱이 🚶 보행 경로 기록을 스스로 시작합니다.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            step(number: 1, title: "아이폰 「단축어」 앱 → 하단 「자동화」 탭 → 오른쪽 위 ＋")
            step(number: 2, title: "「CarPlay」 → 「연결 해제될 때」 선택\n(EV6 블루투스로 하려면 「Bluetooth」 → EV6 차량 이름 → 「연결 해제될 때」)")
            step(number: 3, title: "「즉시 실행」을 고르고 다음")
            step(number: 4, title: "「동작 추가」 → 「URL 열기」 검색 → 아래 주소를 붙여넣기")

            HStack(spacing: 10) {
                Text(deepLink)
                    .font(.system(.callout, design: .monospaced).weight(.bold))
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                Button(copied ? "복사됨 ✓" : "복사") {
                    UIPasteboard.general.string = deepLink
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        copied = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.gray.opacity(0.12)))

            step(number: 5, title: "「완료」 → 만들어진 자동화가 켜져 있는지 확인")

            Text("💡 처음에는 앱을 직접 한 번 열어 위치 권한(‘앱을 사용하는 동안 허용’ + ‘정확한 위치’)과 ‘동작 및 피트니스’ 권한을 모두 허용해 두세요. 권한이 없으면 자동 실행돼도 경로를 기록할 수 없어요.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("※ 단축어는 앱을 여는 역할만 합니다. 실제 경로 기록은 앱 안에서 자동으로 시작되고, 도착하면 ‘🚶 보행 경로 기록 종료’를 누르면 됩니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private func step(number: Int, title: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
                .foregroundStyle(Color.white)
            Text(title)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
