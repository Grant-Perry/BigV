//
//  RouteApproachPolicy.swift
//  BigV
//

import CoreLocation
import Foundation

/// Decides whether the rider is already at a route's start, or needs a
/// lead-in from where they are standing.
///
/// Following a trail that begins a town away would start every ride off-route.
/// This is the one number that question hangs on.
nonisolated enum RouteApproachPolicy {

   /// Far enough from the first point that riding the line would begin off
   /// the route. Past a parking lot and typical GPS slop; short of "I can
   /// see the trailhead."
   static let nearStartDistance: CLLocationDistance = 200

   /// Maximum gap between an Apple Maps approach's snapped endpoints and the
   /// rider's actual origin or trailhead. Out in the woods, MapKit can snap
   /// both ends to a road half a mile away — rejecting those hands control
   /// straight to direct compass homing instead of a disconnected road line.
   static let maxApproachSnapGap: CLLocationDistance = 250

   /// Whether Apple should be asked for cycling directions to `start`.
   static func needsApproach(
      from origin: CLLocationCoordinate2D,
      to start: CLLocationCoordinate2D
   ) -> Bool {
      guard RideRouteDownsampler.isUsable(origin),
            RideRouteDownsampler.isUsable(start)
      else { return false }

      return RideRouteDownsampler.meters(from: origin, to: start) > nearStartDistance
   }

   /// Whether an Apple cycling approach genuinely connects `origin` to `start`
   /// rather than snapping either end onto a distant road.
   static func isUsableApproach(
      _ approach: PlannedRoute,
      from origin: CLLocationCoordinate2D,
      to start: CLLocationCoordinate2D
   ) -> Bool {
      guard approach.isDrawable,
            let approachStart = approach.startCoordinate,
            let approachEnd = approach.endCoordinate
      else { return false }

      let originGap = RideRouteDownsampler.meters(from: origin, to: approachStart)
      let trailheadGap = RideRouteDownsampler.meters(from: approachEnd, to: start)
      return originGap <= maxApproachSnapGap && trailheadGap <= maxApproachSnapGap
   }
}
