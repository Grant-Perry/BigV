//
//  PlannedRouteGPXExporter.swift
//  BigV
//

import CoreLocation
import Foundation

/// Turns a planned route into GPX another app or a bike display can follow.
///
/// One track, no timestamps: a time on a point would claim somebody rode it.
/// Heights come from the route's elevation profile, read at each point's own
/// distance, and are left out entirely when no profile has landed.
nonisolated enum PlannedRouteGPXExporter {

   static func data(
      for route: PlannedRoute,
      name: String
   ) throws(RideGPXExporter.Failure) -> Data {
      try RideGPXExporter.data(name: name, startDate: nil, points: points(for: route))
   }

   /// "BigVelo-Noland-Trail.gpx", so the rider can pick it out in Files.
   static func fileName(name: String) -> String {
      let slug = name
         .components(separatedBy: CharacterSet.alphanumerics.inverted)
         .filter { !$0.isEmpty }
         .joined(separator: "-")
         .prefix(60)

      return slug.isEmpty ? "BigVelo-Route.gpx" : "BigVelo-\(slug).gpx"
   }

   // MARK: - Private

   private static func points(for route: PlannedRoute) -> [RideGPXExporter.Point] {
      var elevation = ClimbProgressEngine()
      elevation.prepare(profile: route.elevationProfile, climbs: [])

      let coordinates = route.coordinates
      var travelled: [CLLocationDistance] = []
      travelled.reserveCapacity(coordinates.count)

      var total: CLLocationDistance = 0
      for (index, coordinate) in coordinates.enumerated() {
         if index > 0 {
            total += RideRouteDownsampler.meters(from: coordinates[index - 1], to: coordinate)
         }
         travelled.append(total)
      }

      // The profile spans the provider's distance, which rarely matches the
      // drawn line exactly. Stretch the line onto it so the last point reads
      // the last height.
      let profileLength = route.elevationProfile.last?.distanceAlongRoute ?? 0
      let scale = total > 0 ? profileLength / total : 0

      return zip(coordinates, travelled).map { coordinate, distance in
         RideGPXExporter.Point(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            altitude: elevation.altitude(at: distance * scale)
         )
      }
   }
}
