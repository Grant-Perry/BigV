//
//  RouteGuidanceViewModel.swift
//  BigV
//

import CoreLocation
import Foundation

/// Presents live guidance to SwiftUI and forwards rider intent to the session.
///
/// Every string a guidance view shows is built here, so the banner and the
/// dashboard strip render the same figures without either of them formatting
/// anything.
@Observable
@MainActor
final class RouteGuidanceViewModel {

   // MARK: - Dependencies

   private let routeGuidanceManager: RouteGuidanceManager

   init(routeGuidanceManager: RouteGuidanceManager = RouteGuidanceManager()) {
      self.routeGuidanceManager = routeGuidanceManager
   }

   // MARK: - State

   private var phase: RouteGuidancePhase { routeGuidanceManager.phase }
   private var progress: RouteGuidanceProgress { routeGuidanceManager.progress }

   var isActive: Bool { phase.isActive }
   var isGuiding: Bool { phase == .guiding }
   var isDirectApproach: Bool { phase == .directApproach || homing?.kind == .trailhead }
   var hasArrived: Bool { phase == .arrived }

   /// Live straight-line bearing and distance when no road route is available
   /// — both while recording and in pre-ride standby right after Follow Route.
   var homing: RouteHomingGuidance? { routeGuidanceManager.homing }
   var isHoming: Bool { homing != nil }
   var homingTargetBearing: Double? { homing?.bearing }
   var isHomingMovingAway: Bool { homing?.isMovingAway ?? false }

   /// Whether the guidance strip (dashboard/traffic) and banner (expanded map)
   /// should be visible — true during live guidance and during pre-ride direct
   /// homing so the pointer and distance appear immediately after Follow Route.
   var showsBanner: Bool { isActive || isHoming }

   var needsStandbyLocation: Bool { routeGuidanceManager.needsStandbyLocation }

   func runStandbyLocationUpdates() async {
      await routeGuidanceManager.runStandbyLocationUpdates()
   }

   /// Whether the rider is being shown a turn rather than a problem.
   var showsInstruction: Bool {
      phase.showsInstructions && progress.upcomingInstruction != nil
   }

   var destinationName: String? { routeGuidanceManager.destinationName }

   /// Changes when a turn is close enough to be worth feeling. Views drive a
   /// haptic off this rather than the manager reaching for UIKit.
   var turnPulse: Int { routeGuidanceManager.turnPulse }

   // MARK: - Instruction

   var instruction: String? { progress.upcomingInstruction }

   /// A legal or safety notice attached to the upcoming step, shown verbatim.
   var notice: String? { progress.upcomingNotice }

   /// `nil` at the corner itself, where a "0 ft" readout is noise and the
   /// instruction is the whole message. The spoken cue drops the distance at the
   /// same point for the same reason.
   var turnDistance: String? {
      guard let distance = progress.distanceToUpcomingManeuver,
            distance >= Self.turnDistanceFloor
      else { return nil }

      return RouteGuidanceFormatters.turnDistance(distance)
   }

   private static let turnDistanceFloor: CLLocationDistance = 12

   var followingInstruction: String? {
      progress.followingInstruction.map { "Then \($0)" }
   }

   // MARK: - Destination Readouts

   var distanceRemaining: String {
      let meters = (!isActive && isDirectApproach)
         ? routeGuidanceManager.standbyTrailDistance
         : progress.distanceRemaining
      return RouteGuidanceFormatters.distanceRemaining(meters)
   }

   var distanceRemainingUnit: String { RideUnitSystem.current.distanceUnit }

   var arrivalTime: String {
      RouteGuidanceFormatters.arrivalTime(progress.estimatedTimeRemaining)
   }

   var timeRemaining: String {
      RouteGuidanceFormatters.timeRemaining(progress.estimatedTimeRemaining)
   }

   /// `nil` while everything is normal, so views can show the turn instead.
   var summaryLine: String? {
      guard isActive else { return nil }
      return "\(distanceRemaining) \(distanceRemainingUnit) · \(arrivalTime)"
   }

   // MARK: - Homing Readouts

   var homingDistanceText: String? {
      guard let homing else { return nil }
      return RouteGuidanceFormatters.homingDistance(homing.distance)
   }

   var homingCardinal: String? {
      guard let homing else { return nil }
      return RideFormatters.cardinal(homing.bearing)
   }

   var homingBearingDegreesText: String? {
      guard let homing else { return nil }
      return RideFormatters.headingDegrees(homing.bearing)
   }

   var homingTitle: String? {
      guard let homing else { return nil }
      return switch homing.kind {
         case .trailhead: "TO TRAILHEAD"
         case .rejoinRoute: "BACK TO ROUTE"
      }
   }

   /// Human-readable live direction line relative to the handlebars, falling
   /// back to true compass bearing when heading is unknown.
   func homingDirectionDetail(forRiderHeading riderHeading: Double) -> String? {
      guard let homing else { return nil }

      if riderHeading >= 0 {
         let relative = RouteGuidanceGeometry.relativeBearing(
            from: riderHeading,
            to: homing.bearing
         )
         if homing.isMovingAway {
            return "Moving away · \(RouteGuidanceFormatters.correctionCue(relative))"
         }
         let cue = RouteGuidanceFormatters.relativeDirectionCue(relative)
         if let cardinal = homingCardinal {
            return "\(cardinal) · \(cue)"
         }
         return cue
      }

      if homing.isMovingAway {
         if let cardinal = homingCardinal {
            return "Moving away · Head \(cardinal)"
         }
         return "Moving away"
      }

      if let cardinal = homingCardinal, let degrees = homingBearingDegreesText {
         return "\(cardinal) · \(degrees)"
      }
      return homingCardinal ?? homingBearingDegreesText
   }

   // MARK: - Exceptions

   /// The headline for anything that is not a turn: direct approach, off route,
   /// rerouting, arrival. `nil` means guidance is behaving and the instruction
   /// should show.
   var statusTitle: String? {
      switch phase {
         case .inactive: nil
         case .directApproach: "TO TRAILHEAD"
         case .guiding: progress.isAgainstRoute ? "WRONG WAY" : nil
         case .offRoute: "OFF ROUTE"
         case .rerouting: "REROUTING"
         case .rerouteUnavailable: "NO NEW ROUTE"
         case .arrived: "ARRIVED"
      }
   }

   var statusDetail: String? {
      switch phase {
         case .inactive: nil
         case .directApproach: destinationName ?? "Follow the arrow to start"
         case .guiding: progress.isAgainstRoute ? "You are riding the route backwards" : nil
         case .offRoute: "Looking for a way back"
         case .rerouting: "Asking for a new route from here"
         case .rerouteUnavailable: "Head back to the route to resume"
         case .arrived: destinationName
      }
   }

   /// Whether the banner should read as a warning rather than as an instruction.
   var isAlerting: Bool {
      switch phase {
         case .offRoute, .rerouteUnavailable: true
         case .directApproach: isHomingMovingAway
         case .guiding: progress.isAgainstRoute
         case .inactive, .rerouting, .arrived: false
      }
   }

   var isWorking: Bool { phase == .rerouting }

   // MARK: - Turn List

   /// Provider steps for the active route. Never synthesized.
   var turns: [PlannedRouteManeuver] { routeGuidanceManager.maneuvers }

   var upcomingTurnID: PlannedRouteManeuver.ID? { progress.upcomingManeuverID }

   private(set) var selectedTurnID: PlannedRouteManeuver.ID?
   private(set) var isTurnListPresented = false

   var canPresentTurnList: Bool { isActive && !turns.isEmpty }

   func toggleTurnList() {
      guard canPresentTurnList else { return }
      isTurnListPresented.toggle()
   }

   func collapseTurnList() {
      isTurnListPresented = false
   }

   func selectTurn(_ turn: PlannedRouteManeuver) {
      selectedTurnID = turn.id
      isTurnListPresented = false
   }

   func distanceText(for turn: PlannedRouteManeuver) -> String? {
      if turn.id == upcomingTurnID, let remaining = progress.distanceToUpcomingManeuver {
         return remaining >= Self.turnDistanceFloor
            ? RouteGuidanceFormatters.turnDistance(remaining)
            : nil
      }

      guard turn.distance >= Self.turnDistanceFloor else { return nil }
      return RouteGuidanceFormatters.turnDistance(turn.distance)
   }

   // MARK: - Voice

   var isVoiceEnabled: Bool {
      get { routeGuidanceManager.isVoiceEnabled }
      set { routeGuidanceManager.isVoiceEnabled = newValue }
   }

   var voiceButtonLabel: String {
      isVoiceEnabled ? "Mute voice guidance" : "Unmute voice guidance"
   }

   func toggleVoice() {
      routeGuidanceManager.isVoiceEnabled.toggle()
   }

   // MARK: - Intent

   /// Drops the route and the turn calls in one action. The ride keeps
   /// recording, which is the part riders need spelled out.
   func endNavigation() {
      collapseTurnList()
      selectedTurnID = nil
      routeGuidanceManager.endNavigation()
   }

   func dismissArrival() {
      collapseTurnList()
      selectedTurnID = nil
      routeGuidanceManager.dismissArrival()
   }
}
