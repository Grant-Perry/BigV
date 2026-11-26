//
//  PlannedRouteGPXExporterTests.swift
//  BigVTests
//

import CoreLocation
import Foundation
import Testing
@testable import BigV

struct PlannedRouteGPXExporterTests {

   private func route(
      profile: [RouteElevationSample] = [],
      pointCount: Int = 3
   ) -> PlannedRoute {
      PlannedRoute(
         id: UUID(),
         source: .appleMaps,
         name: "Oak St",
         coordinates: (0..<pointCount).map {
            CLLocationCoordinate2D(latitude: 37 + Double($0) * 0.001, longitude: -76)
         },
         distance: 222,
         expectedTravelTime: 60,
         maneuvers: [],
         advisories: [],
         elevationProfile: profile
      )
   }

   private func xml(_ route: PlannedRoute) throws -> String {
      String(
         decoding: try PlannedRouteGPXExporter.data(for: route, name: "Noland Trail"),
         as: UTF8.self
      )
   }

   @Test func aRouteWithoutElevationHasNoHeightsOrTimes() throws {
      let text = try xml(route())

      #expect(text.contains("<name>Noland Trail</name>"))
      #expect(text.components(separatedBy: "<trkpt ").count == 4)
      #expect(!text.contains("<ele>"))
      #expect(!text.contains("<time>"))
   }

   @Test func heightsAreInterpolatedAlongTheLine() throws {
      let profile = [
         RouteElevationSample(distanceAlongRoute: 0, altitude: 10),
         RouteElevationSample(distanceAlongRoute: 222, altitude: 30)
      ]

      let text = try xml(route(profile: profile))

      #expect(text.contains("<ele>10.000000</ele>"))
      #expect(text.contains("<ele>20.000000</ele>"))
      #expect(text.contains("<ele>30.000000</ele>"))
   }

   @Test func theExportImportsBackAsTheSameLine() throws {
      let original = route()

      let imported = try GPXRouteImporter.route(
         from: PlannedRouteGPXExporter.data(for: original, name: "Noland Trail")
      )

      #expect(imported.name == "Noland Trail")
      #expect(imported.coordinates.count == original.coordinates.count)
   }

   @Test func aSinglePointIsNotARoute() {
      #expect(throws: RideGPXExporter.Failure.noTrack) {
         _ = try PlannedRouteGPXExporter.data(for: route(pointCount: 1), name: "Short")
      }
   }

   @Test func fileNamesAreSafeAndReadable() {
      #expect(PlannedRouteGPXExporter.fileName(name: "Noland Trail / North") == "BigVelo-Noland-Trail-North.gpx")
      #expect(PlannedRouteGPXExporter.fileName(name: " / ") == "BigVelo-Route.gpx")
   }
}
