//
//  RouteHomingTrackerTests.swift
//  BigVTests
//

import CoreLocation
import Testing
@testable import BigV

@MainActor
struct RouteHomingTrackerTests {

   private static let origin = CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)
   private static let reference = Date(timeIntervalSince1970: 1_000_000)

   private func point(east: Double, north: Double = 0) -> CLLocationCoordinate2D {
      RouteGuidanceTestGeography.coordinate(east: east, north: north, from: Self.origin)
   }

   // MARK: - Relative Bearing Geometry

   @Test func relativeBearingWrapsAcrossNorthAndSouth() {
      #expect(abs(RouteGuidanceGeometry.relativeBearing(from: 350, to: 10) - 20) < 0.001)
      #expect(abs(RouteGuidanceGeometry.relativeBearing(from: 10, to: 350) - (-20)) < 0.001)
      #expect(abs(RouteGuidanceGeometry.relativeBearing(from: 90, to: 180) - 90) < 0.001)
      #expect(abs(RouteGuidanceGeometry.relativeBearing(from: 90, to: 0) - (-90)) < 0.001)
      #expect(abs(abs(RouteGuidanceGeometry.relativeBearing(from: 0, to: 180)) - 180) < 0.001)
   }

   // MARK: - Opening Announcement & Live Distance

   @Test func trailheadHomingAnnouncesOnceOnFirstFixAndTracksLiveDistance() throws {
      var tracker = RouteHomingTracker()
      tracker.begin(kind: .trailhead)

      let trailhead = point(east: 1_609, north: 0) // ~1 mile due east

      // Facing north (0°), so due east (90°) is to the rider's right.
      let firstResult = tracker.update(
         from: point(east: 0),
         to: trailhead,
         riderCourse: 0,
         at: Self.reference,
         unitSystem: .imperial
      )
      let first = try #require(firstResult)

      #expect(first.guidance.kind == .trailhead)
      #expect(abs(first.guidance.distance - 1_609) < 15)
      #expect(abs(first.guidance.bearing - 90) < 2)
      #expect(first.guidance.isMovingAway == false)
      #expect(first.spokenAnnouncement?.contains("No road route to start.") == true)
      #expect(first.spokenAnnouncement?.contains("east") == true)
      #expect(first.spokenAnnouncement?.contains("to your right") == true)

      // Move 200 m closer — distance drops in real time, no spam announcement.
      let secondResult = tracker.update(
         from: point(east: 200),
         to: trailhead,
         riderCourse: 90,
         at: Self.reference.addingTimeInterval(30),
         unitSystem: .imperial
      )
      let second = try #require(secondResult)
      #expect(second.guidance.distance < first.guidance.distance - 180)
      #expect(second.guidance.isMovingAway == false)
      #expect(second.spokenAnnouncement == nil)
   }

   @Test func unknownHeadingOmitsRelativeSideFromStartAnnouncement() throws {
      var tracker = RouteHomingTracker()
      tracker.begin(kind: .trailhead)

      let trailhead = point(east: 0, north: 1_000)
      let firstResult = tracker.update(
         from: point(east: 0),
         to: trailhead,
         riderCourse: -1,
         at: Self.reference,
         unitSystem: .imperial
      )
      let first = try #require(firstResult)

      #expect(first.spokenAnnouncement?.contains("north") == true)
      #expect(first.spokenAnnouncement?.contains("Follow the arrow.") == true)
      #expect(first.spokenAnnouncement?.contains("to your") == false)
   }

   // MARK: - Milestones

   @Test func closingMilestonesFireOnceWhenCrossed() throws {
      var tracker = RouteHomingTracker()
      tracker.begin(kind: .trailhead)

      let trailhead = point(east: 1_200)

      // Seed at 1,200 m (just under 1 mi, so 2 mi and 1 mi are pre-latched).
      _ = tracker.update(
         from: point(east: 0),
         to: trailhead,
         riderCourse: 90,
         at: Self.reference,
         unitSystem: .imperial
      )

      // Cross 0.5 mi (804.67 m) after cooldown.
      let halfMileResult = tracker.update(
         from: point(east: 420), // 780 m remaining
         to: trailhead,
         riderCourse: 90,
         at: Self.reference.addingTimeInterval(30),
         unitSystem: .imperial
      )
      let halfMile = try #require(halfMileResult)
      #expect(halfMile.spokenAnnouncement?.contains("Trailhead") == true)
      #expect(halfMile.spokenAnnouncement?.contains("straight ahead") == true)

      // Still inside 0.5 mi band — must not repeat.
      let stillHalfResult = tracker.update(
         from: point(east: 460), // 740 m remaining
         to: trailhead,
         riderCourse: 90,
         at: Self.reference.addingTimeInterval(60),
         unitSystem: .imperial
      )
      let stillHalf = try #require(stillHalfResult)
      #expect(stillHalf.spokenAnnouncement == nil)

      // Cross 0.25 mi (402.34 m) after cooldown.
      let quarterMileResult = tracker.update(
         from: point(east: 820), // 380 m remaining
         to: trailhead,
         riderCourse: 90,
         at: Self.reference.addingTimeInterval(90),
         unitSystem: .imperial
      )
      let quarterMile = try #require(quarterMileResult)
      #expect(quarterMile.spokenAnnouncement?.contains("Trailhead") == true)
   }

   // MARK: - Moving Away & Drift Alerts

   @Test func movingAwayFlagsUIAndSpeaksDriftCorrectionWithoutSpam() throws {
      var tracker = RouteHomingTracker()
      tracker.begin(kind: .trailhead)

      let trailhead = point(east: 1_000)

      // Start at 1,000 m out.
      _ = tracker.update(
         from: point(east: 0),
         to: trailhead,
         riderCourse: 270,
         at: Self.reference,
         unitSystem: .imperial
      )

      // Move 50 m west (away) — crosses 35 m UI threshold, below 150 m voice drift threshold.
      let smallDriftResult = tracker.update(
         from: point(east: -50),
         to: trailhead,
         riderCourse: 270,
         at: Self.reference.addingTimeInterval(50),
         unitSystem: .imperial
      )
      let smallDrift = try #require(smallDriftResult)
      #expect(smallDrift.guidance.isMovingAway == true)
      #expect(smallDrift.spokenAnnouncement == nil)

      // Continue west to 180 m past best distance — triggers drift voice callout.
      let bigDriftResult = tracker.update(
         from: point(east: -180),
         to: trailhead,
         riderCourse: 270,
         at: Self.reference.addingTimeInterval(100),
         unitSystem: .imperial
      )
      let bigDrift = try #require(bigDriftResult)
      #expect(bigDrift.guidance.isMovingAway == true)
      #expect(bigDrift.spokenAnnouncement?.contains("Moving away from trailhead.") == true)
      #expect(bigDrift.spokenAnnouncement?.contains("Turn around") == true)

      // Another 20 m west — must not spam again immediately.
      let repeatedResult = tracker.update(
         from: point(east: -200),
         to: trailhead,
         riderCourse: 270,
         at: Self.reference.addingTimeInterval(160),
         unitSystem: .imperial
      )
      let repeated = try #require(repeatedResult)
      #expect(repeated.spokenAnnouncement == nil)

      // Turn around and beat best distance — clears isMovingAway.
      let recoveringResult = tracker.update(
         from: point(east: 100),
         to: trailhead,
         riderCourse: 90,
         at: Self.reference.addingTimeInterval(220),
         unitSystem: .imperial
      )
      let recovering = try #require(recoveringResult)
      #expect(recovering.guidance.isMovingAway == false)
   }

   // MARK: - Join Detection

   @Test func joinDetectsImmediateArrivalOrTwoConfirmedSamplesOrCourseIntercept() {
      var tracker = RouteHomingTracker()
      tracker.begin(kind: .trailhead)

      // Far away — not joined.
      #expect(tracker.evaluateJoin(distanceToTarget: 500, lateralDistanceToCourse: 400) == false)

      // Single sample within 25 m (but > 15 m) does not join yet.
      #expect(tracker.evaluateJoin(distanceToTarget: 22, lateralDistanceToCourse: 22) == false)

      // Second consecutive sample within 25 m joins.
      #expect(tracker.evaluateJoin(distanceToTarget: 20, lateralDistanceToCourse: 20) == true)

      // Intercepting the GPX polyline 800 m away from the trailhead still joins!
      var interceptTracker = RouteHomingTracker()
      interceptTracker.begin(kind: .trailhead)
      #expect(interceptTracker.evaluateJoin(distanceToTarget: 800, lateralDistanceToCourse: 12) == true)
   }

   // MARK: - Formatters

   @Test func homingDistanceFormattingMatchesPrecisionTiers() {
      #expect(RouteGuidanceFormatters.homingDistance(100, system: .imperial) == "330 ft")
      #expect(RouteGuidanceFormatters.homingDistance(1_500, system: .imperial) == "0.93 mi")
      #expect(RouteGuidanceFormatters.homingDistance(2_414, system: .imperial) == "1.50 mi")
      #expect(RouteGuidanceFormatters.homingDistance(4_828, system: .imperial) == "3.0 mi")
      #expect(RouteGuidanceFormatters.homingDistance(420, system: .metric) == "420 m")
      #expect(RouteGuidanceFormatters.homingDistance(1_420, system: .metric) == "1.42 km")
   }

   @Test func relativeDirectionCuesMatchSectors() {
      #expect(RouteGuidanceFormatters.relativeDirectionCue(0) == "Straight ahead")
      #expect(RouteGuidanceFormatters.relativeDirectionCue(15) == "Straight ahead")
      #expect(RouteGuidanceFormatters.relativeDirectionCue(45) == "Ahead right")
      #expect(RouteGuidanceFormatters.relativeDirectionCue(-45) == "Ahead left")
      #expect(RouteGuidanceFormatters.relativeDirectionCue(90) == "To your right")
      #expect(RouteGuidanceFormatters.relativeDirectionCue(-90) == "To your left")
      #expect(RouteGuidanceFormatters.relativeDirectionCue(175) == "Behind you")
   }
}
