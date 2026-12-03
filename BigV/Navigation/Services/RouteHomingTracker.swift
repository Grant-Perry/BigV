//
//  RouteHomingTracker.swift
//  BigV
//

import CoreLocation
import Foundation

/// Pure-math state machine for straight-line compass homing.
///
/// Tracks real-time distance and bearing to a target coordinate (a GPX
/// trailhead when no road lead-in exists, or the nearest point back onto a
/// route when off-course), detects whether the rider is closing or drifting
/// away, latches one-shot closing distance milestones, and decides when the
/// rider has joined the course.
struct RouteHomingTracker: Sendable {

   // MARK: - Configuration

   struct Configuration: Sendable {

      /// Meters farther than `bestDistance` before the UI flags "moving away".
      /// Wide enough to ignore GPS jitter at a junction, tight enough to catch
      /// a wrong fork quickly.
      var movingAwayDisplayThreshold: CLLocationDistance = 35

      /// Meters of sustained drift beyond `bestDistance` before speaking a
      /// correction when far from the target.
      var driftAlertDistance: CLLocationDistance = 150

      /// Tighter drift alert once within `nearThreshold` of the target.
      var nearDriftAlertDistance: CLLocationDistance = 75

      /// Distance below which `nearDriftAlertDistance` applies.
      var nearThreshold: CLLocationDistance = 500

      /// Minimum seconds between closing-milestone voice callouts.
      var milestoneCooldown: TimeInterval = 20

      /// Minimum seconds between moving-away drift voice callouts.
      var driftCooldown: TimeInterval = 45

      /// Meters from either the trailhead or anywhere along the GPX line to
      /// count toward joining the course.
      var joinDistance: CLLocationDistance = 25

      /// Close enough to join immediately without waiting for a second fix.
      var immediateJoinDistance: CLLocationDistance = 15

      /// Consecutive fixes within `joinDistance` required to join.
      var joinConfirmationSamples: Int = 2

      static let `default` = Configuration()
   }

   // MARK: - Output

   struct Update: Sendable, Equatable {
      let guidance: RouteHomingGuidance
      let spokenAnnouncement: String?
   }

   // MARK: - Milestones (widest first, meters)

   private static let imperialMilestones: [CLLocationDistance] = [
      3_218.688, // 2 mi
      1_609.344, // 1 mi
      804.672,   // 0.5 mi
      402.336,   // 0.25 mi
      152.4,     // 500 ft
      60.96      // 200 ft
   ]

   private static let metricMilestones: [CLLocationDistance] = [
      3_000,
      2_000,
      1_000,
      500,
      250,
      100
   ]

   // MARK: - State

   private let configuration: Configuration

   private(set) var kind: RouteHomingKind?
   private var bestDistance: CLLocationDistance = .greatestFiniteMagnitude
   private var isMovingAway = false
   private var hasSeeded = false
   private var latchedMilestones: Set<Int> = []
   private var lastSpokenDriftDistance: CLLocationDistance?
   private var lastAnnouncementAt: Date?
   private var joinStreak = 0

   // MARK: - Initialization

   init(configuration: Configuration = .default) {
      self.configuration = configuration
   }

   // MARK: - Lifecycle

   mutating func begin(kind: RouteHomingKind) {
      reset()
      self.kind = kind
   }

   mutating func reset() {
      kind = nil
      bestDistance = .greatestFiniteMagnitude
      isMovingAway = false
      hasSeeded = false
      latchedMilestones.removeAll(keepingCapacity: true)
      lastSpokenDriftDistance = nil
      lastAnnouncementAt = nil
      joinStreak = 0
   }

   // MARK: - Update

   /// Computes live homing guidance for one GPS fix and returns any voice
   /// callout worth speaking on this tick.
   ///
   /// - Parameter allowVoice: Pass `false` while road rerouting is still in
   ///   flight so homing updates the display without talking over "Rerouting."
   mutating func update(
      from coordinate: CLLocationCoordinate2D,
      to target: CLLocationCoordinate2D,
      riderCourse: Double,
      at timestamp: Date,
      allowVoice: Bool = true,
      unitSystem: RideUnitSystem = .current
   ) -> Update? {
      guard let kind,
            RideRouteDownsampler.isUsable(coordinate),
            RideRouteDownsampler.isUsable(target)
      else { return nil }

      let distance = RideRouteDownsampler.meters(from: coordinate, to: target)
      let bearing = RouteGuidanceGeometry.bearing(from: coordinate, to: target)
      let milestones = unitSystem == .imperial ? Self.imperialMilestones : Self.metricMilestones

      var spoken: String?

      if !hasSeeded {
         hasSeeded = true
         bestDistance = distance
         isMovingAway = false

         // Latch milestones the rider is already inside so starting 0.9 mi out
         // never fires "1 mile" or "2 miles" on the first tick.
         for (index, threshold) in milestones.enumerated() where distance <= threshold {
            latchedMilestones.insert(index)
         }

         if allowVoice, kind == .trailhead {
            lastAnnouncementAt = timestamp
            spoken = RouteGuidanceFormatters.directApproachStartPhrase(
               distance: distance,
               bearing: bearing,
               riderCourse: riderCourse,
               system: unitSystem
            )
         }
      } else {
         if distance < bestDistance {
            bestDistance = distance
            isMovingAway = false
            lastSpokenDriftDistance = nil
         } else if distance - bestDistance >= configuration.movingAwayDisplayThreshold {
            isMovingAway = true
         }

         // Closing milestones — only latch and speak the tightest newly crossed
         // band while closing in.
         var tightestNewMilestone: Int?
         for (index, threshold) in milestones.enumerated()
         where distance <= threshold && !latchedMilestones.contains(index) {
            latchedMilestones.insert(index)
            tightestNewMilestone = index
         }

         if allowVoice, !isMovingAway, tightestNewMilestone != nil,
            canAnnounce(at: timestamp, cooldown: configuration.milestoneCooldown) {
            lastAnnouncementAt = timestamp
            spoken = RouteGuidanceFormatters.homingMilestonePhrase(
               kind: kind,
               distance: distance,
               bearing: bearing,
               riderCourse: riderCourse,
               system: unitSystem
            )
         } else if allowVoice, isMovingAway {
            let driftThreshold = bestDistance < configuration.nearThreshold
               ? configuration.nearDriftAlertDistance
               : configuration.driftAlertDistance
            let excursion = distance - bestDistance
            let pastLastSpoken = lastSpokenDriftDistance.map { distance >= $0 + driftThreshold } ?? true

            if excursion >= driftThreshold,
               pastLastSpoken,
               canAnnounce(at: timestamp, cooldown: configuration.driftCooldown) {
               lastSpokenDriftDistance = distance
               lastAnnouncementAt = timestamp
               spoken = RouteGuidanceFormatters.homingDriftPhrase(
                  kind: kind,
                  distance: distance,
                  bearing: bearing,
                  riderCourse: riderCourse,
                  system: unitSystem
               )
            }
         }
      }

      let guidance = RouteHomingGuidance(
         kind: kind,
         targetLatitude: target.latitude,
         targetLongitude: target.longitude,
         distance: distance,
         bearing: bearing,
         isMovingAway: isMovingAway
      )

      return Update(guidance: guidance, spokenAnnouncement: spoken)
   }

   /// Records that the manager already spoke an external homing cue (such as
   /// "Off trail. Route is 160 feet to your left.") so the tracker respects
   /// cooldown before speaking again.
   mutating func noteExternalAnnouncement(at timestamp: Date) {
      lastAnnouncementAt = timestamp
   }

   // MARK: - Join Detection

   /// Returns `true` once the rider reaches the trailhead or intercepts the
   /// course line anywhere along its length.
   mutating func evaluateJoin(
      distanceToTarget: CLLocationDistance,
      lateralDistanceToCourse: CLLocationDistance?
   ) -> Bool {
      let closest = min(distanceToTarget, lateralDistanceToCourse ?? .greatestFiniteMagnitude)

      if closest <= configuration.immediateJoinDistance {
         joinStreak = 0
         return true
      }

      guard closest <= configuration.joinDistance else {
         joinStreak = 0
         return false
      }

      joinStreak += 1
      guard joinStreak >= configuration.joinConfirmationSamples else { return false }

      joinStreak = 0
      return true
   }

   // MARK: - Helpers

   private func canAnnounce(at timestamp: Date, cooldown: TimeInterval) -> Bool {
      guard let lastAnnouncementAt else { return true }
      return timestamp.timeIntervalSince(lastAnnouncementAt) >= cooldown
   }
}
