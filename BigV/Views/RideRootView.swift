//
//  RideRootView.swift
//  BigV
//

import SwiftUI

/// The app's tab bar and the four places it leads.
///
/// Nothing here is modal except radar pairing, which is hardware setup reached
/// from two places rather than a destination of its own.
struct RideRootView: View {

   let rideViewModel: RideViewModel
   let rideMapViewModel: RideMapViewModel
   let rideHistoryViewModel: RideHistoryViewModel
   let summaryRouteViewModel: RideRouteViewModel
   let historyRouteViewModel: RideRouteViewModel
   let summaryDetailViewModel: RideDetailViewModel
   let historyDetailViewModel: RideDetailViewModel
   let routePlannerViewModel: RoutePlannerViewModel
   let routeGuidanceViewModel: RouteGuidanceViewModel
   let rideRadarPairingViewModel: RideRadarPairingViewModel
   let rideUnitsSettings: RideUnitsSettings
   let rideOnboardingSettings: RideOnboardingSettings
   let plusStore: BigVeloPlusStore
   let rideBackupViewModel: RideBackupViewModel
   let rideClimbSettings: RideClimbSettings
   let rideLapSettings: RideLapSettings
   let rideAppearanceSettings: RideAppearanceSettings
   let rideCockpitLayoutSettings: RideCockpitLayoutSettings
   let routeHomeSettings: RouteHomeSettings
   let routeHomeAddressViewModel: RouteHomeAddressViewModel

   @Environment(RideClimbModel.self) private var rideClimbModel
   @Environment(\.scenePhase) private var scenePhase
   @State private var selectedTab: RideTab = .dashboard
   @State private var isShowingRadarPairing = false

   /// Tapping Dashboard in the tab bar always lands on the speed hero, whether
   /// the rider is coming from another tab or is already on the dashboard tab
   /// and has swiped to the radar, map or climb page.
   ///
   /// The setter is the only place a re-tap can be caught. SwiftUI fires it on
   /// every tab-bar tap, including one that does not change the selection, which
   /// `onChange(of:)` by definition never sees. Reaching into `UITabBar` for the
   /// underlying buttons — the old UIKit trick — finds nothing to attach to
   /// under Liquid Glass: the bar's only subview is a private platter view.
   private var tabSelection: Binding<RideTab> {
      Binding(
         get: { selectedTab },
         set: { tab in
            if tab == .dashboard {
               rideViewModel.requestCockpitHome()
            }
            selectedTab = tab
         }
      )
   }

   var body: some View {
      TabView(selection: tabSelection) {
         Tab(RideTab.dashboard.title, systemImage: RideTab.dashboard.symbolName, value: .dashboard) {
            RideCockpitView(
               rideViewModel: rideViewModel,
               rideMapViewModel: rideMapViewModel,
               routeGuidanceViewModel: routeGuidanceViewModel,
               summaryRouteViewModel: summaryRouteViewModel,
               summaryDetailViewModel: summaryDetailViewModel,
               onShowRadar: { isShowingRadarPairing = true }
            )
         }

         Tab(RideTab.rides.title, systemImage: RideTab.rides.symbolName, value: .rides) {
            RideHistoryView(
               rideHistoryViewModel: rideHistoryViewModel,
               rideRouteViewModel: historyRouteViewModel,
               rideDetailViewModel: historyDetailViewModel
            )
         }

         Tab(RideTab.route.title, systemImage: RideTab.route.symbolName, value: .route) {
            RoutePlannerView(
               routePlannerViewModel: routePlannerViewModel,
               rideViewModel: rideViewModel,
               routeHomeAddressViewModel: routeHomeAddressViewModel,
               onFollowRoute: {
                  rideMapViewModel.recenter()
                  selectedTab = .dashboard
               },
               onStopRoute: { routeGuidanceViewModel.endNavigation() }
            )
         }

         Tab(RideTab.settings.title, systemImage: RideTab.settings.symbolName, value: .settings) {
            RideSettingsView(
               unitsSettings: rideUnitsSettings,
               onboardingSettings: rideOnboardingSettings,
               plusStore: plusStore,
               backupViewModel: rideBackupViewModel,
               climbSettings: rideClimbSettings,
               lapSettings: rideLapSettings,
               appearanceSettings: rideAppearanceSettings,
               cockpitLayoutSettings: rideCockpitLayoutSettings,
               routeHomeSettings: routeHomeSettings,
               routeHomeAddressViewModel: routeHomeAddressViewModel,
               onShowRadar: { isShowingRadarPairing = true },
               onFinishSetup: { selectedTab = .dashboard }
            )
         }
      }
      .overlay {
         // The threat tint sits above every tab: peripheral colour has to work
         // no matter what the rider is looking at.
         RideRadarAlertOverlay(
            tier: rideViewModel.radarTier,
            alertPulse: rideViewModel.radarAlertPulse,
            clearPulse: rideViewModel.radarClearPulse,
            isEnabled: rideViewModel.radarOverlayEnabled && rideViewModel.isRadarAvailable
         )
      }
      .sensoryFeedback(trigger: rideViewModel.radarAlertPulse) { _, _ in
         rideViewModel.radarAlertHapticsEnabled ? .impact(weight: .heavy) : nil
      }
      .sensoryFeedback(trigger: rideViewModel.radarClearPulse) { _, _ in
         rideViewModel.radarAlertHapticsEnabled ? .impact(weight: .light) : nil
      }
      // The rider's day/night choice, not a hardwired night: a black screen
      // in full sun is the one thing a bike computer must never be.
      .rideAppearance()
      .sheet(isPresented: $isShowingRadarPairing) {
         RideRadarPairingView(pairingViewModel: rideRadarPairingViewModel)
      }
      .onChange(of: scenePhase, initial: true) { _, newPhase in
         rideViewModel.sceneDidChange(to: newPhase)
      }
      // A ride can start or end from the wrist while the rider is reading
      // history, so the cockpit comes to them rather than waiting to be found.
      .onChange(of: rideViewModel.isRecording) { _, isRecording in
         if isRecording { selectedTab = .dashboard }
      }
      .onChange(of: rideViewModel.isFinished) { _, isFinished in
         if isFinished { selectedTab = .dashboard }
      }
      .task {
         // First launch lands on settings so units are chosen once; after that
         // the tab bar is the way back in.
         if !rideUnitsSettings.hasCompletedSetup {
            selectedTab = .settings
         }
      }
      // The climb loop lives here, not on the climb page: splits must be cut
      // even while the rider reads history or settings.
      .task { await rideClimbModel.run() }
   }
}
