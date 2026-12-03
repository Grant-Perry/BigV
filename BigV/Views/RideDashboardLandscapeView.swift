//
//  RideDashboardLandscapeView.swift
//  BigV
//

import SwiftUI

/// Landscape cockpit: same three panes as before, content rotated.
///
/// The leading pane stays the large cluster slot — the map lives there now.
/// Trailing top is the old metrics slot (speed). Trailing bottom is the old
/// map slot (tiles). Frames are unchanged; only the children swapped.
struct RideDashboardLandscapeView: View {

   let rideViewModel: RideViewModel
   let rideMapViewModel: RideMapViewModel
   let routeGuidanceViewModel: RouteGuidanceViewModel
   let showsDrawerMap: Bool
   let onExpandMap: () -> Void
   let onShowRadar: () -> Void
   var onShowTraffic: () -> Void = {}
   var onSwipeForward: () -> Void = {}

   @Binding var isDrawerOpen: Bool

   var body: some View {
      HStack(alignment: .top, spacing: 12) {
         VStack(spacing: 8) {
            RideDashboardStatusRow(
               rideViewModel: rideViewModel,
               onShowRadar: onShowRadar
            )

            if routeGuidanceViewModel.showsBanner {
               RouteGuidanceStripView(
                  routeGuidanceViewModel: routeGuidanceViewModel,
                  rideMapViewModel: rideMapViewModel,
                  riderHeading: rideViewModel.course
               )
            }

            RideMapDrawer(
               rideMapViewModel: rideMapViewModel,
               isMapMounted: showsDrawerMap,
               isVertical: false,
               onExpand: onExpandMap,
               isOpen: $isDrawerOpen
            )
            .overlay(alignment: .bottomTrailing) {
               RideControlBar(rideViewModel: rideViewModel, style: .compact)
                  .padding(.trailing, 10)
                  .padding(.bottom, 10)
            }
            .frame(maxHeight: .infinity)
            .layoutPriority(-1)
            .rideRadarTape(
               placement: rideViewModel.radarPlacement,
               tracks: rideViewModel.radarTracks,
               isVisible: rideViewModel.showsRadarTape,
               isDimmed: rideViewModel.isRadarDimmed,
               unitSystem: rideViewModel.unitSystem,
               onCyclePlacement: rideViewModel.cycleRadarPlacement,
               onTap: onShowTraffic,
               thickness: compactTapeThickness,
               inset: 6
            )

            RideDashboardLiveMetricSection(rideViewModel: rideViewModel)
         }
         .frame(maxWidth: .infinity, maxHeight: .infinity)

         VStack(spacing: 8) {
            ZStack {
               RideDashboardMetricsGrid(
                  rideViewModel: rideViewModel,
                  routeGuidanceViewModel: routeGuidanceViewModel,
                  layout: .landscape
               )
               .hidden()
               .accessibilityHidden(true)

               RideDashboardInstrumentHero(
                  rideViewModel: rideViewModel,
                  isExpanded: false,
                  layout: .landscape,
                  targetBearing: routeGuidanceViewModel.homingTargetBearing,
                  isTargetAlerting: routeGuidanceViewModel.isHomingMovingAway
               )
            }
            .layoutPriority(1)

            RideDashboardMetricsGrid(
               rideViewModel: rideViewModel,
               routeGuidanceViewModel: routeGuidanceViewModel,
               layout: .landscape
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .frame(minHeight: isDrawerOpen ? 96 : RideMapDrawer.collapsedHeight)
            .clipped()
            .layoutPriority(-1)
         }
         .frame(maxWidth: 340)
         .contentShape(.rect)
         .simultaneousGesture(swipeForward)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .safeAreaPadding(.leading, 8)
      .safeAreaPadding(.trailing, 8)
   }

   // MARK: - Page Swipe

   /// Recognised on the trailing column only: the leading column is all map now,
   /// and a page-turning drag there would fight every pan.
   private var swipeForward: some Gesture {
      DragGesture(minimumDistance: RidePageSwipe.minimumDistance)
         .onEnded { value in
            guard RidePageSwipe.isForward(value) else { return }
            onSwipeForward()
         }
   }

   // MARK: - Radar

   private var compactTapeThickness: CGFloat {
      rideViewModel.radarPlacement.isVertical
         ? RideRadarTapeView.compactWidth
         : RideRadarTapeView.barThickness
   }
}
