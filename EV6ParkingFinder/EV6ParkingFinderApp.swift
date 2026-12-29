//
//  EV6ParkingFinderApp.swift
//  EV6ParkingFinder
//
//  2023 기아 EV6 지하 주차장 위치 찾기 — 진짜 아이폰 네이티브 앱 (SwiftUI, iOS 17+)
//
//  Deep Link: ev6parking://park
//  → 아이폰 「단축어」의 CarPlay 연결 해제 / EV6 블루투스 연결 해제 자동화가 이 주소를 열면
//    🚗 주차 기록 탭으로 이동해 보행 경로 기록을 자동으로 시작한다.
//

import SwiftUI

@main
struct EV6ParkingFinderApp: App {

    @StateObject private var store = ParkingStore()
    @StateObject private var tracker = MotionTrackingService()
    @State private var selectedTab: AppTab = .record

    var body: some Scene {
        WindowGroup {
            ContentView(selectedTab: $selectedTab)
                .environmentObject(store)
                .environmentObject(tracker)
                .onOpenURL { url in
                    handleDeepLink(url)
                }
        }
    }

    /// `ev6parking://park` (또는 `ev6parking://record`, `ev6parking://guide`) 처리.
    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "ev6parking" else { return }
        let host = (url.host ?? "").lowercased()
        let path = url.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        let destination = host.isEmpty ? path : host

        switch destination {
        case "park", "record", "record-park":
            selectedTab = .record
            store.activateShortcutParking(tracker: tracker)
        case "guide":
            selectedTab = .guide
        default:
            break
        }
    }
}
