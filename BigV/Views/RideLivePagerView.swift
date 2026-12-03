//
//  RideLivePagerView.swift
//  BigV
//

import SwiftUI

/// Swipeable pages of the live ride screen, dashboard first.
///
/// The dashboard drawer is the primary map. This page is the expanded map.
struct RideLivePagerView: View {

   @Bindable var rideViewModel: RideViewModel
   let rideMapViewModel: RideMapViewModel
   let routeGuidanceViewModel: RouteGuidanceViewModel
   let onShowRadar: () -> Void

   @Environment(RideClimbModel.self) private var rideClimbModel
   @State private var isMapPageMounted = false
   @Environment(\.scenePhase) private var scenePhase

   /// The radar page exists only when a radar does — no rider without one
   /// should ever swipe onto an empty road. The climb page is always present:
   /// freeride still detects climbs, and an empty page teaches the swipe.
   ///
   /// Filtered rather than listed, so `RidePage`'s declaration order stays the
   /// single place swipe order is decided.
   private var pages: [RidePage] {
      RidePage.allCases.filter { !$0.requiresRadar || rideViewModel.isRadarAvailable }
   }

   private var readouts: RideCockpitMetricReadouts {
      RideCockpitMetricReadouts(
         rideViewModel: rideViewModel,
         rideClimbModel: rideClimbModel,
         routeGuidanceViewModel: routeGuidanceViewModel
      )
   }

   var body: some View {
      VStack(spacing: 0) {
         TabView(selection: $rideViewModel.selectedCockpitPage) {
            ForEach(pages) { ridePage in
               page(for: ridePage)
                  .tag(ridePage)
            }
         }
         .tabViewStyle(.page(indexDisplayMode: .never))

         bottomStrip
      }
      .background(Color.clear)
      .overlay(alignment: .top) {
         metricPicker
      }
      .animation(.smooth(duration: 0.28), value: rideViewModel.metricSwapRequest)
      .sensoryFeedback(.impact(weight: .medium), trigger: rideViewModel.metricSwapRequest) { _, request in
         request != nil
      }
      // The magnetometer gives the ribbon a heading at a standstill and costs
      // battery, so it runs only while a page showing it is in front.
      .onAppear { updateCompass() }
      .onDisappear {
         rideViewModel.stopCompassHeading()
         rideViewModel.cancelMetricSwap()
      }
      .onChange(of: scenePhase) { _, _ in updateCompass() }
      .onChange(of: rideViewModel.isFinished) { _, finished in
         if finished { rideViewModel.cancelMetricSwap() }
         updateCompass()
      }
      .onChange(of: routeGuidanceViewModel.isHoming) { _, _ in
         updateCompass()
      }
      .task(id: standbyLocationActive) {
         guard standbyLocationActive else { return }
         await routeGuidanceViewModel.runStandbyLocationUpdates()
      }
      .onChange(of: rideViewModel.selectedCockpitPage) { _, page in
         updateCompass()
         if page == .map { isMapPageMounted = true }
         routeGuidanceViewModel.collapseTurnList()
         // A card held on one page is not a card held on the next.
         rideViewModel.cancelMetricSwap()
      }
      .onChange(of: pages) { _, available in
         // A radar that appears or disappears mid-ride reorders the deck under
         // the rider; keep them on the page they were reading.
         guard !available.contains(rideViewModel.selectedCockpitPage) else { return }
         rideViewModel.selectedCockpitPage = .dashboard
      }
      // A categorized climb starting pulls the dashboard onto the climb page.
      // Only the dashboard: a rider reading the map or the radar chose to.
      .onChange(of: rideClimbModel.climbStartPulse) { _, _ in
         guard rideClimbModel.isAutoSwitchEnabled,
               rideViewModel.selectedCockpitPage == .dashboard
         else { return }
         withAnimation { rideViewModel.selectedCockpitPage = .climb }
      }
   }

   private var standbyLocationActive: Bool {
      routeGuidanceViewModel.needsStandbyLocation && scenePhase == .active
   }

   private func updateCompass() {
      let page = rideViewModel.selectedCockpitPage
      let wantsCompass = (
         page == .dashboard
            || page == .traffic
            || (page == .map && routeGuidanceViewModel.isHoming)
      )
         && scenePhase == .active
         && !rideViewModel.isFinished
      if wantsCompass {
         rideViewModel.startCompassHeading()
      } else {
         rideViewModel.stopCompassHeading()
      }
   }

   // MARK: - Card Picker

   /// Dropped over the deck, not the page: a card can be held on the
   /// dashboard or the Traffic page, and the picker reads the same either
   /// way. Over the deck alone, so the page dots stay put and the tab bar
   /// stays the tab bar.
   @ViewBuilder
   private var metricPicker: some View {
      if let request = rideViewModel.metricSwapRequest {
         let readouts = readouts
         let available = readouts.available

         RideCockpitMetricPickerView(
            request: request,
            choices: rideViewModel.cockpitLayout.choices(
               for: request.metric,
               on: request.surface,
               available: available
            ),
            readouts: readouts,
            onSelect: { rideViewModel.resolveMetricSwap(with: $0, available: available) },
            onCancel: { rideViewModel.cancelMetricSwap() }
         )
         .transition(.move(edge: .top).combined(with: .opacity))
         .zIndex(1)
      }
   }

   // MARK: - Bottom Strip

   /// Page dots and the attribution whisper share one band above the tab bar.
   /// Stacking them as two separate rows would cost the speed hero another
   /// twenty points for no extra information.
   private var bottomStrip: some View {
      VStack(spacing: 4) {
         RidePageIndicatorView(
            pages: pages,
            selectedPage: rideViewModel.selectedCockpitPage,
            onSelect: { rideViewModel.selectedCockpitPage = $0 }
         )

         RideAppFooterView(style: .compact)
      }
      .padding(.top, 6)
      .padding(.bottom, 2)
   }

   // MARK: - Page Swipe

   /// Moves one page along the deck, stopping at either end.
   private func turnPage(by offset: Int) {
      guard let index = pages.firstIndex(of: rideViewModel.selectedCockpitPage) else { return }

      let destination = index + offset
      guard pages.indices.contains(destination) else { return }

      rideViewModel.selectedCockpitPage = pages[destination]
   }

   /// The map page pans everywhere now, so a drag anywhere in it is a pan and
   /// nothing else. Only the leading edge still turns a page — the same corner
   /// of the screen every iOS back gesture lives in — and the collapse button in
   /// the overlay is the way out that needs no gesture at all.
   private var swipeOffMap: some Gesture {
      DragGesture(minimumDistance: RidePageSwipe.minimumDistance)
         .onEnded { value in
            guard RidePageSwipe.isBack(value),
                  RidePageSwipe.startsAtLeadingEdge(value)
            else { return }

            turnPage(by: -1)
         }
   }

   // MARK: - Pages

   @ViewBuilder
   private func page(for ridePage: RidePage) -> some View {
      switch ridePage {
         case .dashboard:
            RideDashboardView(
               rideViewModel: rideViewModel,
               rideMapViewModel: rideMapViewModel,
               routeGuidanceViewModel: routeGuidanceViewModel,
               showsDrawerMap: rideViewModel.selectedCockpitPage == .dashboard,
               onExpandMap: { rideViewModel.selectedCockpitPage = .map },
               onShowRadar: onShowRadar,
               onShowTraffic: { rideViewModel.showCockpitPage(.traffic) },
               onSwipeForward: { turnPage(by: 1) }
            )

         case .traffic:
            RideTrafficPageView(
               rideViewModel: rideViewModel,
               rideMapViewModel: rideMapViewModel,
               routeGuidanceViewModel: routeGuidanceViewModel,
               showsDrawerMap: rideViewModel.selectedCockpitPage == .traffic,
               onExpandMap: { rideViewModel.selectedCockpitPage = .map },
               onShowRadar: onShowRadar,
               onShowRadarPage: { rideViewModel.showCockpitPage(.radar) },
               onSwipeForward: { turnPage(by: 1) }
            )

         case .climb:
            RideClimbPageView()

         case .map:
            Group {
               if isMapPageMounted {
                  RideMapView(
                     rideViewModel: rideViewModel,
                     rideMapViewModel: rideMapViewModel,
                     routeGuidanceViewModel: routeGuidanceViewModel,
                     onCollapse: { rideViewModel.requestCockpitHome() }
                  )
               } else {
                  Color.clear
               }
            }
            .simultaneousGesture(swipeOffMap)

         case .radar:
            RideRadarPageView(
               rideViewModel: rideViewModel,
               onShowRadar: onShowRadar
            )
      }
   }
}

// MARK: - Indicator

/// Page dots drawn in-layout rather than overlaid, so they can never sit on top
/// of the control bar the rider is reaching for.
private struct RidePageIndicatorView: View {

   let pages: [RidePage]
   let selectedPage: RidePage
   var onSelect: (RidePage) -> Void = { _ in }

   var body: some View {
      HStack(spacing: 0) {
         ForEach(pages) { page in
            Button {
               onSelect(page)
            } label: {
               Capsule()
                  .fill(page == selectedPage ? RideDashboardTheme.ice.opacity(0.9) : RideDashboardTheme.ink(0.22))
                  .frame(width: page == selectedPage ? 18 : 6, height: 6)
                  // A 6-point dot is a target no gloved thumb can hit on a
                  // moving bike, so each one carries a pad far larger than the
                  // mark it draws. The spacing lives here rather than between
                  // the dots, so the pads meet instead of leaving dead gaps.
                  .frame(width: 30, height: 26)
                  .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(page.title)
            .accessibilityAddTraits(page == selectedPage ? [.isButton, .isSelected] : .isButton)
         }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Page \(selectedPage.title)")
   }
}

#Preview {
   RideLivePagerView(
      rideViewModel: RideViewModel(),
      rideMapViewModel: RideMapViewModel(),
      routeGuidanceViewModel: RouteGuidanceViewModel(),
      onShowRadar: {}
   )
   .environment(RideWeatherModel(unitsSettings: RideUnitsSettings()))
   .environment(RideClimbModel())
   .environment(RideBackToStartModel())
   .environment(RideAppearanceSettings())
   .preferredColorScheme(.dark)
}
