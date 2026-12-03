//
//  RouteApproachPolicyTests.swift
//  BigVTests
//

import CoreLocation
import Testing
@testable import BigV

struct RouteApproachPolicyTests {

   private static let start = CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)

   private func point(east: Double) -> CLLocationCoordinate2D {
      RouteGuidanceTestGeography.coordinate(east: east, north: 0, from: Self.start)
   }

   @Test func aRiderAlreadyAtTheStartDoesNotNeedALeadIn() {
      #expect(RouteApproachPolicy.needsApproach(from: Self.start, to: Self.start) == false)
      #expect(RouteApproachPolicy.needsApproach(from: point(east: 80), to: Self.start) == false)
   }

   @Test func aRiderPastTheParkingLotNeedsALeadIn() {
      #expect(RouteApproachPolicy.needsApproach(from: point(east: 250), to: Self.start))
      #expect(RouteApproachPolicy.needsApproach(from: point(east: 8_000), to: Self.start))
   }

   @Test func anUnusableFixNeverAsksForALeadIn() {
      let nullIsland = CLLocationCoordinate2D(latitude: 0, longitude: 0)

      #expect(RouteApproachPolicy.needsApproach(from: nullIsland, to: Self.start) == false)
      #expect(RouteApproachPolicy.needsApproach(from: Self.start, to: nullIsland) == false)
   }

   @Test func approachConnectingOriginToTrailheadIsUsable() {
      let origin = point(east: 0)
      let trailhead = point(east: 1_200)
      let approach = PlannedRoute(
         id: UUID(),
         source: .appleMaps,
         name: "Road",
         coordinates: [point(east: 30), point(east: 1_160)],
         distance: 1_130,
         expectedTravelTime: 250,
         maneuvers: [],
         advisories: []
      )

      #expect(RouteApproachPolicy.isUsableApproach(approach, from: origin, to: trailhead))
   }

   @Test func approachSnappedToDistantRoadIsRejected() {
      let origin = point(east: 0)
      let trailhead = point(east: 1_200)

      // Apple snapped the destination end 400 m short of the off-road trailhead.
      let shortEnd = PlannedRoute(
         id: UUID(),
         source: .appleMaps,
         name: "Highway",
         coordinates: [point(east: 20), point(east: 800)],
         distance: 780,
         expectedTravelTime: 180,
         maneuvers: [],
         advisories: []
      )
      #expect(RouteApproachPolicy.isUsableApproach(shortEnd, from: origin, to: trailhead) == false)

      // Apple snapped the start 400 m away from where the rider is standing.
      let farStart = PlannedRoute(
         id: UUID(),
         source: .appleMaps,
         name: "Highway",
         coordinates: [point(east: 400), point(east: 1_190)],
         distance: 790,
         expectedTravelTime: 180,
         maneuvers: [],
         advisories: []
      )
      #expect(RouteApproachPolicy.isUsableApproach(farStart, from: origin, to: trailhead) == false)
   }
}
