//
//  RouteHomingGuidance.swift
//  BigV
//

import CoreLocation
import Foundation

/// What a direct compass bearing is pointing the rider toward.
nonisolated enum RouteHomingKind: String, Sendable, Equatable {

   /// No road lead-in was available; guiding straight-line to the course start.
   case trailhead

   /// Rider is off the active route; guiding straight-line back to the nearest
   /// point on the line.
   case rejoinRoute
}

/// Live straight-line bearing and distance when road turn-by-turn cannot help.
///
/// Kept as scalars rather than storing `CLLocationCoordinate2D` directly so the
/// snapshot stays `Equatable` and `Sendable` across the guidance layer.
nonisolated struct RouteHomingGuidance: Sendable, Equatable {

   let kind: RouteHomingKind
   let targetLatitude: Double
   let targetLongitude: Double

   /// Straight-line distance in meters from the rider to the target.
   let distance: CLLocationDistance

   /// True bearing in degrees clockwise from north (`0..<360`), rider → target.
   let bearing: Double

   /// True once the rider has moved meaningfully farther away than their
   /// closest distance during this homing stretch.
   let isMovingAway: Bool

   var targetCoordinate: CLLocationCoordinate2D {
      CLLocationCoordinate2D(latitude: targetLatitude, longitude: targetLongitude)
   }
}
