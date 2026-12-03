//
//  RouteGuidanceFormatters.swift
//  BigV
//

import CoreLocation
import Foundation

/// Turns guidance figures into what a rider reads on a handlebar and hears in an
/// earpiece.
///
/// Separate from `PlannedRouteFormatters` because guidance units read differently:
/// a route is chosen in miles from a list, but a turn is approached in feet, and
/// the spoken form of a distance is not the written one.
enum RouteGuidanceFormatters {

   // MARK: - Constants

   private static let metersPerFoot: Double = 0.3048
   private static let metersPerMile: Double = 1_609.344

   /// Below this, an imperial distance to a turn reads in feet. A tenth of a
   /// mile is where feet stop being a number a rider can act on.
   private static let feetCeiling: Double = 300

   /// Below a kilometer, a metric distance to a turn reads in meters.
   private static let metersCeiling: Double = 950

   // MARK: - Turn Distance

   /// Distance to a maneuver, written.
   static func turnDistance(
      _ meters: CLLocationDistance,
      system: RideUnitSystem = .current
   ) -> String {
      let clamped = max(0, meters)

      guard system == .imperial else {
         guard clamped >= metersCeiling else {
            let rounded = (clamped / 10).rounded() * 10
            return "\(Int(rounded)) m"
         }
         let kilometers = clamped / 1_000
         return "\(kilometers.formatted(.number.precision(.fractionLength(kilometers < 10 ? 1 : 0)))) km"
      }

      guard clamped >= feetCeiling else {
         let feet = (clamped / metersPerFoot / 10).rounded() * 10
         return "\(Int(feet)) ft"
      }

      let miles = clamped / metersPerMile
      return "\(miles.formatted(.number.precision(.fractionLength(miles < 10 ? 1 : 0)))) mi"
   }

   /// Distance to a maneuver, spoken. Rounded harder than the written form
   /// because "four hundred and thirty feet" is noise at 20 mph.
   static func spokenDistance(
      _ meters: CLLocationDistance,
      system: RideUnitSystem = .current
   ) -> String {
      let clamped = max(0, meters)

      guard system == .imperial else {
         return spokenMetricDistance(clamped)
      }

      guard clamped >= feetCeiling else {
         let feet = (clamped / metersPerFoot / 50).rounded() * 50
         return "\(Int(max(50, feet))) feet"
      }

      let miles = clamped / metersPerMile

      // Under a mile a rider hears fractions better than decimals: "half a mile"
      // lands, "zero point five miles" does not.
      guard miles >= 0.95 else {
         let quarters = min(3, max(1, (miles * 4).rounded()))
         return quarters == 2
            ? "half a mile"
            : "\(Int(quarters)) quarter\(quarters > 1 ? "s" : "") of a mile"
      }

      let rounded = (miles * 10).rounded() / 10

      guard rounded != 1 else { return "1 mile" }

      let value = rounded == rounded.rounded()
         ? "\(Int(rounded))"
         : rounded.formatted(.number.precision(.fractionLength(1)))

      return "\(value) miles"
   }

   /// Metric riders hear whole meters to the nearest fifty, then kilometers to
   /// one decimal — the convention every metric bike computer speaks.
   private static func spokenMetricDistance(_ clamped: CLLocationDistance) -> String {
      guard clamped >= metersCeiling else {
         let rounded = (clamped / 50).rounded() * 50
         return "\(Int(max(50, rounded))) meters"
      }

      let kilometers = (clamped / 1_000 * 10).rounded() / 10

      guard kilometers != 1 else { return "1 kilometer" }

      let value = kilometers == kilometers.rounded()
         ? "\(Int(kilometers))"
         : kilometers.formatted(.number.precision(.fractionLength(1)))

      return "\(value) kilometers"
   }

   // MARK: - Remaining

   static func distanceRemaining(_ meters: CLLocationDistance) -> String {
      RideFormatters.distance(max(0, meters))
   }

   static func timeRemaining(_ seconds: TimeInterval) -> String {
      PlannedRouteFormatters.travelTime(seconds)
   }

   /// Clock time the rider is expected to arrive, which is the figure they
   /// actually plan around.
   static func arrivalTime(_ seconds: TimeInterval, from reference: Date = .now) -> String {
      reference
         .addingTimeInterval(max(0, seconds))
         .formatted(.dateTime.hour().minute())
   }

   // MARK: - Spoken Cues

   /// What to say for one cue band.
   ///
   /// The corner itself gets the bare instruction: at eight meters, a distance is
   /// information the rider no longer has time for.
   static func spokenCue(_ cue: RouteGuidanceCue) -> String {
      let instruction = cue.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !instruction.isEmpty else { return "" }

      return switch cue.band {
         case .now: instruction
         default: "In \(spokenDistance(cue.distance)), \(lowercasedFirstWord(instruction))"
      }
   }

   /// Instructions arrive sentence-cased from the provider, which reads wrong
   /// mid-sentence after "In 500 feet".
   private static func lowercasedFirstWord(_ instruction: String) -> String {
      guard let first = instruction.first, first.isUppercase else { return instruction }

      // Acronyms and route shields ("NE Broadway", "SR 520") must keep their case.
      let secondIsUppercase = instruction.dropFirst().first?.isUppercase ?? false
      guard !secondIsUppercase else { return instruction }

      return instruction.replacingCharacters(
         in: instruction.startIndex...instruction.startIndex,
         with: first.lowercased()
      )
   }

   // MARK: - Homing Distance & Direction

   /// Live straight-line distance to a trailhead or rejoin point.
   ///
   /// Finer precision than `turnDistance` under two miles/kilometers so the
   /// rider visibly sees the readout tick down every few pedal strokes.
   static func homingDistance(
      _ meters: CLLocationDistance,
      system: RideUnitSystem = .current
   ) -> String {
      let clamped = max(0, meters)

      guard system == .imperial else {
         guard clamped >= metersCeiling else {
            let rounded = max(10, (clamped / 10).rounded() * 10)
            return "\(Int(rounded)) m"
         }
         let kilometers = clamped / 1_000
         let decimals = kilometers < 2 ? 2 : (kilometers < 10 ? 1 : 0)
         return "\(kilometers.formatted(.number.precision(.fractionLength(decimals)))) km"
      }

      guard clamped >= feetCeiling else {
         let feet = max(10, (clamped / metersPerFoot / 10).rounded() * 10)
         return "\(Int(feet)) ft"
      }

      let miles = clamped / metersPerMile
      let decimals = miles < 2 ? 2 : (miles < 10 ? 1 : 0)
      return "\(miles.formatted(.number.precision(.fractionLength(decimals)))) mi"
   }

   /// Short on-screen cue from a signed relative bearing (`-180...180`).
   static func relativeDirectionCue(_ relativeDegrees: Double) -> String {
      let magnitude = abs(relativeDegrees)
      let isRight = relativeDegrees >= 0

      if magnitude <= 18 { return "Straight ahead" }
      if magnitude <= 65 { return isRight ? "Ahead right" : "Ahead left" }
      if magnitude <= 115 { return isRight ? "To your right" : "To your left" }
      if magnitude <= 155 { return isRight ? "Behind right" : "Behind left" }
      return "Behind you"
   }

   /// Turn-correction cue when the rider is drifting farther from the target.
   static func correctionCue(_ relativeDegrees: Double) -> String {
      let magnitude = abs(relativeDegrees)
      let isRight = relativeDegrees >= 0

      if magnitude <= 20 { return "Continue straight" }
      if magnitude <= 65 { return isRight ? "Bear right" : "Bear left" }
      if magnitude <= 135 { return isRight ? "Turn right" : "Turn left" }
      return "Turn around"
   }

   /// Spoken full-word eight-point cardinal so speech synthesis never spells
   /// out "N W".
   static func spokenCardinal(_ degrees: Double) -> String {
      let names = [
         "north", "northeast", "east", "southeast",
         "south", "southwest", "west", "northwest"
      ]
      let wrapped = degrees.truncatingRemainder(dividingBy: 360)
      let normalized = wrapped < 0 ? wrapped + 360 : wrapped
      let index = Int((normalized / 45).rounded()) % names.count
      return names[index]
   }

   /// Natural spoken relative direction from a signed angle (`-180...180`).
   static func spokenRelativeDirection(_ relativeDegrees: Double) -> String {
      let magnitude = abs(relativeDegrees)
      let isRight = relativeDegrees >= 0

      if magnitude <= 20 { return "straight ahead" }
      if magnitude <= 65 { return isRight ? "ahead on your right" : "ahead on your left" }
      if magnitude <= 115 { return isRight ? "to your right" : "to your left" }
      if magnitude <= 155 { return isRight ? "behind you on your right" : "behind you on your left" }
      return "behind you"
   }

   /// Spoken orientation when no road route exists to the trailhead.
   static func directApproachStartPhrase(
      distance: CLLocationDistance,
      bearing: Double,
      riderCourse: Double,
      system: RideUnitSystem = .current
   ) -> String {
      let dist = spokenDistance(distance, system: system)
      let cardinal = spokenCardinal(bearing)

      if riderCourse >= 0 {
         let relative = RouteGuidanceGeometry.relativeBearing(from: riderCourse, to: bearing)
         let side = spokenRelativeDirection(relative)
         return "No road route to start. Trailhead is \(dist) \(cardinal), \(side). Follow the arrow."
      }

      return "No road route to start. Trailhead is \(dist) \(cardinal). Follow the arrow."
   }

   /// Spoken progress callout as the rider crosses a closing distance milestone.
   static func homingMilestonePhrase(
      kind: RouteHomingKind,
      distance: CLLocationDistance,
      bearing: Double,
      riderCourse: Double,
      system: RideUnitSystem = .current
   ) -> String {
      let subject = kind == .trailhead ? "Trailhead" : "Route"
      let dist = spokenDistance(distance, system: system)

      if riderCourse >= 0 {
         let relative = RouteGuidanceGeometry.relativeBearing(from: riderCourse, to: bearing)
         let side = spokenRelativeDirection(relative)
         return "\(subject) \(dist) \(side)."
      }

      return "\(subject) \(dist) \(spokenCardinal(bearing))."
   }

   /// Spoken nudge when the rider has ridden noticeably farther from the target.
   static func homingDriftPhrase(
      kind: RouteHomingKind,
      distance: CLLocationDistance,
      bearing: Double,
      riderCourse: Double,
      system: RideUnitSystem = .current
   ) -> String {
      let subject = kind == .trailhead ? "trailhead" : "route"
      let dist = spokenDistance(distance, system: system)

      if riderCourse >= 0 {
         let relative = RouteGuidanceGeometry.relativeBearing(from: riderCourse, to: bearing)
         let correction = correctionCue(relative)
         return "Moving away from \(subject). \(correction), \(dist)."
      }

      return "Moving away from \(subject). Head \(spokenCardinal(bearing)), \(dist)."
   }

   /// Spoken guidance when rerouting is unavailable or a protected trail was left.
   static func offRouteHomingPhrase(
      distance: CLLocationDistance,
      bearing: Double,
      riderCourse: Double,
      isProtectedTrail: Bool,
      system: RideUnitSystem = .current
   ) -> String {
      let lead = isProtectedTrail ? "Off trail." : "No road route available."
      let dist = spokenDistance(distance, system: system)

      if riderCourse >= 0 {
         let relative = RouteGuidanceGeometry.relativeBearing(from: riderCourse, to: bearing)
         let side = spokenRelativeDirection(relative)
         return "\(lead) Route is \(dist) \(side). Follow the arrow."
      }

      return "\(lead) Route is \(dist) \(spokenCardinal(bearing)). Follow the arrow."
   }
}
