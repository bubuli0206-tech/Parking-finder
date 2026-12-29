//
//  ContentView.swift
//  EV6ParkingFinder
//
//  하단 탭 3개: 🚗 주차 기록 · 🧭 화살표 안내 · 🕘 기록 & 단축어
//

import SwiftUI

/// 하단 탭 구분.
enum AppTab: Hashable {
    case record
    case guide
    case history
}

struct ContentView: View {

    @EnvironmentObject private var store: ParkingStore
    @EnvironmentObject private var tracker: MotionTrackingService

    @Binding var selectedTab: AppTab
    /// 🧭 화살표 안내 탭에서 보고 싶은 주차 기록. nil이면 각 모드에 맞는 최근 기록을 고른다.
    @State private var guideRecordID: UUID?

    var body: some View {
        TabView(selection: $selectedTab) {
            RecordView()
                .tabItem {
                    Label("주차 기록", systemImage: "car.fill")
                }
                .tag(AppTab.record)

            CompassGuideView(selectedRecordID: $guideRecordID)
                .tabItem {
                    Label("화살표 안내", systemImage: "location.north.fill")
                }
                .tag(AppTab.guide)

            HistoryView(selectedTab: $selectedTab, selectedRecordID: $guideRecordID)
                .tabItem {
                    Label("기록·단축어", systemImage: "clock.arrow.circlepath")
                }
                .tag(AppTab.history)
        }
        .tint(Color(red: 0.16, green: 0.72, blue: 0.55))
        .onAppear {
            tracker.startAltimeterIfNeeded(baseline: store.draft.floor)
        }
    }
}
