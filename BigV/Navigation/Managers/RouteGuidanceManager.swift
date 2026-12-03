//
//  RouteGuidanceManager.swift
//  BigV
//

import CoreLocation
import Foundation

/// Owns live guidance: feeds the engine, publishes what it decides, and handles
/// the consequences the engine deliberately refuses to — speaking, rerouting and
/// clearing the route on arrival.
///
/// Attaches where stage one said it would: `PlannedRouteManager` for the route,
/// the accepted-sample forward from `RideSessionManager` for position. Nothing in
/// the ride pipeline learns what a turn is.
///
/// Guidance runs only while a route is active *and* the ride is recording. A route
/// planned but never started draws a line and says nothing, which is the honest
/// behaviour: with no ride there is no location stream to guide from.
@Observable
@MainActor
final class RouteGuidanceManager {

   // MARK: - Tuning

   struct Configuration: Sendable {

      /// Minimum gap between reroute attempts. Long enough that a rider threading
      /// a gap in coverage does not generate a request per sample, short enough to
      /// still be useful when they really have left the route.
      var rerouteCooldown: TimeInterval = 25

      /// Consecutive failures before guidance stops asking. Telling a rider once
      /// that rerouting is not working respects them; telling them every
      /// twenty-five seconds for an hour does not.
      var maximumRerouteAttempts = 3

      static let `default` = Configuration()
   }

   private static let voicePreferenceKey = "guidance.voice.enabled"

   // MARK: - Published State

   private(set) var phase: RouteGuidancePhase = .inactive
   private(set) var progress: RouteGuidanceProgress = .inactive
   private(set) var destinationName: String?

   /// Live straight-line compass guidance when no road route is available —
   /// either approaching a trailhead off-road (including pre-ride standby right
   /// after tapping Follow Route) or rejoining a route off-course.
   var homing: RouteHomingGuidance? {
      activeHoming ?? standbyDirectApproachHoming
   }

   /// Last known rider coordinate, exposed so the map can stay centered on the
   /// rider and draw a live dashed vector tether to `homing?.targetCoordinate`.
   var latestRiderCoordinate: CLLocationCoordinate2D? {
      recordingRiderCoordinate
         ?? standbyRiderCoordinate
         ?? plannedRouteManager.directApproachOrigin
   }

   /// True when a direct-approach route is armed while idle, so the cockpit
   /// streams lightweight foreground location updates until recording starts.
   var needsStandbyLocation: Bool {
      phase == .inactive && plannedRouteManager.needsDirectApproach
   }

   /// Trail distance for the standby footer before recording has started.
   var standbyTrailDistance: CLLocationDistance {
      plannedRouteManager.activeRoute?.distance ?? 0
   }

   private var activeHoming: RouteHomingGuidance?
   private var recordingRiderCoordinate: CLLocationCoordinate2D?
   private var standbyRiderCoordinate: CLLocationCoordinate2D?

   private var standbyDirectApproachHoming: RouteHomingGuidance? {
      guard phase == .inactive,
            plannedRouteManager.needsDirectApproach,
            let route = plannedRouteManager.activeRoute,
            let target = route.startCoordinate,
            let origin = standbyRiderCoordinate ?? plannedRouteManager.directApproachOrigin,
            RideRouteDownsampler.isUsable(origin),
            RideRouteDownsampler.isUsable(target)
      else { return nil }

      return RouteHomingGuidance(
         kind: .trailhead,
         targetLatitude: target.latitude,
         targetLongitude: target.longitude,
         distance: RideRouteDownsampler.meters(from: origin, to: target),
         bearing: RouteGuidanceGeometry.bearing(from: origin, to: target),
         isMovingAway: false
      )
   }

   /// Real MapKit steps from the active route. Empty when nothing is being followed.
   var maneuvers: [PlannedRouteManeuver] {
      plannedRouteManager.activeRoute?.maneuvers ?? []
   }

   /// Bumped when a turn is close enough to be worth feeling rather than reading.
   /// The view triggers a haptic off the change; the manager stays free of UIKit.
   private(set) var turnPulse = 0

   /// Persisted across launches, because a rider who turned voice off did not
   /// mean "until the next ride".
   var isVoiceEnabled: Bool {
      get { voicePreference }
      set {
         guard newValue != voicePreference else { return }

         voicePreference = newValue
         announcer.isEnabled = newValue
         defaults.set(newValue, forKey: Self.voicePreferenceKey)

         DebugPrint(mode: .navigation, "Voice guidance \(newValue ? "on" : "off")")
      }
   }

   private var voicePreference: Bool

   // MARK: - Dependencies

   private let plannedRouteManager: PlannedRouteManager
   private let plannedRouteProvider: any PlannedRouteProviding
   private let routeElevationEnricher: RouteElevationEnricher
   private let announcer: RouteGuidanceSpeechAnnouncer
   private let defaults: UserDefaults
   private let configuration: Configuration

   private var engine: RouteGuidanceEngine
   private var homingTracker = RouteHomingTracker()

   // MARK: - Private State

   /// The route the engine is currently loaded with, so a swap is detected
   /// without comparing geometry — `CLLocationCoordinate2D` is not `Equatable`.
   private var followedRouteID: PlannedRoute.ID?

   /// A route the rider explicitly stopped following. Kept so the next accepted
   /// sample does not immediately restart guidance on the line they just dropped.
   private var suppressedRouteID: PlannedRoute.ID?

   private var latestFix: RouteGuidanceFix?

   /// True while guiding straight-line to a course's trailhead after road
   /// approach planning failed. Cleared the moment the rider reaches the start
   /// or intercepts the course line.
   private var isInDirectApproach = false
   private var directApproachStartCoordinate: CLLocationCoordinate2D?

   private var rerouteGeneration = RouteRequestGeneration()
   private var rerouteTask: Task<Void, Never>?
   private var isRerouting = false
   private var rerouteFailureCount = 0
   private var lastRerouteAttemptAt: Date?

   /// Open-Meteo for a freshly rerouted line. Separate from the reroute task:
   /// guidance must resume the instant the new route lands, with the profile
   /// arriving alongside whenever it does.
   private var elevationTask: Task<Void, Never>?

   // MARK: - Initialization

   init(
      plannedRouteManager: PlannedRouteManager = PlannedRouteManager(),
      plannedRouteProvider: any PlannedRouteProviding = MapKitCyclingRoutePlanner(),
      routeElevationEnricher: RouteElevationEnricher = RouteElevationEnricher(),
      announcer: RouteGuidanceSpeechAnnouncer = RouteGuidanceSpeechAnnouncer(),
      configuration: Configuration = .default,
      engineConfiguration: RouteGuidanceEngine.Configuration = .default,
      defaults: UserDefaults = .standard
   ) {
      self.plannedRouteManager = plannedRouteManager
      self.plannedRouteProvider = plannedRouteProvider
      self.routeElevationEnricher = routeElevationEnricher
      self.announcer = announcer
      self.defaults = defaults
      self.configuration = configuration
      self.engine = RouteGuidanceEngine(configuration: engineConfiguration)

      // On by default: a rider who bothered to plan a route wants to be told
      // about the turns without hunting for a switch first.
      voicePreference = defaults.object(forKey: Self.voicePreferenceKey) as? Bool ?? true
      announcer.isEnabled = voicePreference
   }

   // MARK: - Sample Intake

   /// One accepted ride sample, forwarded from `RideSessionManager`.
   ///
   /// Guidance activation is decided here rather than there: the ride pipeline
   /// hands over position and phase and learns nothing about routes.
   func follow(_ location: CLLocation, state: RideState) {
      guard state.phase == .recording else { return }

      guard let route = plannedRouteManager.activeRoute, route.isDrawable else {
         // The rider cleared the route while it was being followed.
         if followedRouteID != nil { stop() }
         return
      }

      guard suppressedRouteID != route.id else { return }

      if followedRouteID != route.id {
         begin(route, greeting: startPhrase)
      }

      guard engine.isReady else { return }

      let fix = RouteGuidanceFix(
         coordinate: location.coordinate,
         course: state.course,
         speed: state.speed,
         timestamp: location.timestamp
      )
      latestFix = fix
      recordingRiderCoordinate = location.coordinate
      standbyRiderCoordinate = nil

      if isInDirectApproach {
         followDirectApproach(fix)
         return
      }

      let events = engine.ingest(fix)
      progress = engine.progress

      for event in events {
         handle(event, at: fix)
      }

      refreshPhase()
      attemptRerouteIfNeeded()
      refreshOffRouteHoming(at: fix)
   }

   // MARK: - Lifecycle

   /// Tears guidance down. Called when the location stream stops, so guidance and
   /// the audio session can never outlive the ride that drives them.
   func stop() {
      cancelRerouting()

      engine.reset()
      homingTracker.reset()
      progress = .inactive
      phase = .inactive
      destinationName = nil
      activeHoming = nil
      recordingRiderCoordinate = nil
      standbyRiderCoordinate = nil
      isInDirectApproach = false
      directApproachStartCoordinate = nil
      followedRouteID = nil
      suppressedRouteID = nil
      latestFix = nil
      rerouteFailureCount = 0
      lastRerouteAttemptAt = nil

      announcer.silence()
   }

   /// Stops guidance without touching the ride or the drawn route.
   ///
   /// The line stays on the map — a rider who silences the turn calls often still
   /// wants to see where they were going.
   func stopFollowing() {
      let dropped = followedRouteID
      stop()
      suppressedRouteID = dropped

      DebugPrint(mode: .navigation, "Rider stopped guidance")
   }

   /// Ends navigation outright: the turn calls stop and the planned line comes
   /// off the map.
   ///
   /// The ride is deliberately untouched. Recording, the clock, the breadcrumb
   /// and the Health export all carry on — abandoning a route is not abandoning
   /// the ride, and losing a workout to a cancelled navigation would be
   /// indefensible.
   func endNavigation() {
      stopFollowing()
      plannedRouteManager.clear()

      DebugPrint(mode: .navigation, "Rider ended navigation; ride continues")
   }

   func dismissArrival() {
      guard phase == .arrived else { return }
      stop()
   }

   /// Lightweight foreground position stream while a direct-approach route is
   /// armed before the rider presses START. Cancelled automatically the moment
   /// recording starts, navigation ends, or the app leaves the foreground.
   func runStandbyLocationUpdates() async {
      guard needsStandbyLocation else { return }

      do {
         for try await update in CLLocationUpdate.liveUpdates(.default) {
            guard !Task.isCancelled, needsStandbyLocation else { return }
            if update.authorizationDenied || update.authorizationDeniedGlobally { return }

            guard let location = update.location,
                  location.horizontalAccuracy >= 0,
                  RideRouteDownsampler.isUsable(location.coordinate)
            else { continue }

            standbyRiderCoordinate = location.coordinate
         }
      } catch {
         DebugPrint(mode: .navigation, "Standby homing location stopped: \(error.localizedDescription)")
      }
   }

   // MARK: - Route Activation

   private func begin(_ route: PlannedRoute, greeting: String?) {
      cancelRerouting()

      engine.prepare(route)
      homingTracker.reset()
      activeHoming = nil
      standbyRiderCoordinate = nil
      isInDirectApproach = false
      directApproachStartCoordinate = nil
      progress = engine.progress
      followedRouteID = route.id
      suppressedRouteID = nil
      destinationName = plannedRouteManager.destination?.name
      rerouteFailureCount = 0
      lastRerouteAttemptAt = nil

      guard engine.isReady else {
         phase = .inactive
         DebugPrint(mode: .navigation, "Route carries no guidable geometry")
         return
      }

      if plannedRouteManager.needsDirectApproach, let start = route.startCoordinate {
         isInDirectApproach = true
         directApproachStartCoordinate = start
         homingTracker.begin(kind: .trailhead)
         progress = RouteGuidanceProgress(distanceRemaining: engine.totalDistance)
         phase = .directApproach
         DebugPrint(mode: .navigation, "Entered direct compass approach to trailhead")
         return
      }

      phase = .guiding

      if let greeting {
         announcer.speak(greeting)
      }
   }

   // MARK: - Direct Approach

   /// Straight-line compass homing to a course's start when no road lead-in
   /// exists. Transitions seamlessly into route tracking as soon as the rider
   /// reaches the trailhead or intercepts the trail anywhere along its length.
   private func followDirectApproach(_ fix: RouteGuidanceFix) {
      guard let start = directApproachStartCoordinate else {
         isInDirectApproach = false
         phase = .guiding
         return
      }

      let distanceToStart = RideRouteDownsampler.meters(from: fix.coordinate, to: start)
      let projection = engine.nearestPoint(to: fix.coordinate, course: fix.course)

      if homingTracker.evaluateJoin(
         distanceToTarget: distanceToStart,
         lateralDistanceToCourse: projection?.lateralDistance
      ) {
         isInDirectApproach = false
         directApproachStartCoordinate = nil
         activeHoming = nil
         homingTracker.reset()
         plannedRouteManager.clearDirectApproach()

         let events = engine.ingest(fix)
         progress = engine.progress
         phase = .guiding
         turnPulse += 1

         announcer.speak("Joined \(courseJoinLabel).")
         DebugPrint(mode: .navigation, "Joined course from direct approach")

         for event in events {
            handle(event, at: fix)
         }
         refreshPhase()
         return
      }

      if let update = homingTracker.update(
         from: fix.coordinate,
         to: start,
         riderCourse: fix.course,
         at: fix.timestamp
      ) {
         activeHoming = update.guidance
         progress = RouteGuidanceProgress(
            isTracking: false,
            distanceAlongRoute: 0,
            distanceRemaining: engine.totalDistance,
            lateralDeviation: update.guidance.distance,
            nearestRouteLatitude: start.latitude,
            nearestRouteLongitude: start.longitude,
            bearingToRoute: update.guidance.bearing
         )

         if let spoken = update.spokenAnnouncement {
            announcer.speak(spoken)
         }
      }

      phase = .directApproach
   }

   private var courseJoinLabel: String {
      if let name = plannedRouteManager.courseRoute?.name, !name.isEmpty { return name }
      if let name = destinationName, !name.isEmpty { return name }
      return "the route"
   }

   private var startPhrase: String {
      guard let name = plannedRouteManager.destination?.name, !name.isEmpty else {
         return "Guidance started."
      }
      return "Guidance started to \(name)."
   }

   // MARK: - Events

   /// Every branch here runs only while a route is being followed, which is what
   /// keeps guidance silent when it is inactive.
   private func handle(_ event: RouteGuidanceEvent, at fix: RouteGuidanceFix) {
      switch event {
         case .cue(let cue):
            announcer.speak(RouteGuidanceFormatters.spokenCue(cue))

            if cue.band == .imminent || cue.band == .now {
               turnPulse += 1
            }

         case .departedRoute:
            if isOffProtectedCourse, let target = progress.nearestRouteCoordinate {
               let distance = RideRouteDownsampler.meters(from: fix.coordinate, to: target)
               let bearing = RouteGuidanceGeometry.bearing(from: fix.coordinate, to: target)
               announcer.speak(
                  RouteGuidanceFormatters.offRouteHomingPhrase(
                     distance: distance,
                     bearing: bearing,
                     riderCourse: fix.course,
                     isProtectedTrail: true
                  )
               )
               homingTracker.begin(kind: .rejoinRoute)
               homingTracker.noteExternalAnnouncement(at: fix.timestamp)
            } else {
               announcer.speak("Off route.")
            }

         case .regainedRoute:
            cancelRerouting()
            rerouteFailureCount = 0
            activeHoming = nil
            homingTracker.reset()
            announcer.speak("Back on route.")

         case .arrived:
            handleArrival()
      }
   }

   private func handleArrival() {
      announcer.speak(
         destinationName.map { "Arrived at \($0)." } ?? "Arrived."
      )

      phase = .arrived
      cancelRerouting()
      engine.reset()
      homingTracker.reset()
      activeHoming = nil
      recordingRiderCoordinate = nil
      standbyRiderCoordinate = nil
      isInDirectApproach = false
      directApproachStartCoordinate = nil
      followedRouteID = nil
      suppressedRouteID = nil
      latestFix = nil

      // Following a dashed line to a place the rider is already standing is worse
      // than no line at all, so the route goes and the arrival banner takes over.
      plannedRouteManager.clear()
   }

   // MARK: - Off-Route Homing

   /// Keeps a live bearing and straight-line distance back to the route while
   /// off-course so the rider always has an arrow instead of dead red text.
   private func refreshOffRouteHoming(at fix: RouteGuidanceFix) {
      guard phase == .rerouteUnavailable || phase == .offRoute,
            let target = progress.nearestRouteCoordinate
      else {
         if activeHoming != nil {
            activeHoming = nil
            homingTracker.reset()
         }
         return
      }

      if homingTracker.kind != .rejoinRoute {
         homingTracker.begin(kind: .rejoinRoute)
      }

      if let update = homingTracker.update(
         from: fix.coordinate,
         to: target,
         riderCourse: fix.course,
         at: fix.timestamp,
         allowVoice: phase == .rerouteUnavailable
      ) {
         activeHoming = update.guidance
         if let spoken = update.spokenAnnouncement {
            announcer.speak(spoken)
         }
      }
   }

   // MARK: - Phase

   private func refreshPhase() {
      guard phase != .arrived else { return }

      guard !isRerouting else {
         phase = .rerouting
         return
      }

      guard progress.isOffRoute else {
         phase = .guiding
         return
      }

      if isOffProtectedCourse {
         phase = .rerouteUnavailable
         return
      }

      phase = rerouteFailureCount >= configuration.maximumRerouteAttempts
         ? .rerouteUnavailable
         : .offRoute
   }

   // MARK: - Rerouting

   /// Driven by samples rather than by a retry timer: while the rider is off
   /// route, every accepted sample is a chance to try again, and the cooldown plus
   /// the attempt cap are what keep that from becoming a request storm.
   private func attemptRerouteIfNeeded() {
      guard progress.isOffRoute,
            !isRerouting,
            rerouteFailureCount < configuration.maximumRerouteAttempts,
            let origin = latestFix?.coordinate
      else { return }

      // Street directions to a trail's endpoint would throw the trail away.
      guard !isOffProtectedCourse, let destination = rerouteDestination else { return }

      if let lastRerouteAttemptAt,
         Date.now.timeIntervalSince(lastRerouteAttemptAt) < configuration.rerouteCooldown {
         return
      }

      lastRerouteAttemptAt = .now
      isRerouting = true
      phase = .rerouting
      announcer.speak("Rerouting.")

      let ticket = rerouteGeneration.issue()
      rerouteTask?.cancel()
      rerouteTask = Task { [weak self] in
         await self?.reroute(from: origin, to: destination, ticket: ticket)
      }
   }

   /// The rider left the course they meant to ride, not the lead-in to it.
   ///
   /// A bare GPX or retrace course with no stitched road approach is protected
   /// along its entire length so Apple street directions never overwrite the
   /// trail the rider chose.
   private var isOffProtectedCourse: Bool {
      guard let active = plannedRouteManager.activeRoute else { return false }

      if active.source != .appleMaps, !active.hasApproach {
         return true
      }

      guard plannedRouteManager.courseRoute != nil, active.hasApproach else {
         return false
      }

      return progress.distanceAlongRoute >= active.approachDistance
   }

   /// Lead-in departures reroute to the trailhead so the course can be
   /// stitched back on. Everything else still aims at the published destination.
   private var rerouteDestination: RouteDestination? {
      if let course = plannedRouteManager.courseRoute,
         let start = course.startCoordinate,
         let join = plannedRouteManager.activeRoute?.approachDistance,
         join > 1,
         progress.distanceAlongRoute < join
      {
         return RouteDestination(
            name: course.name.isEmpty ? "Trailhead" : course.name,
            coordinate: start
         )
      }

      return plannedRouteManager.destination
   }

   private func reroute(
      from origin: CLLocationCoordinate2D,
      to destination: RouteDestination,
      ticket: UInt64
   ) async {
      do {
         let routes = try await plannedRouteProvider.routes(from: origin, to: destination)

         // A slower earlier request must never overwrite a newer one, so the
         // ticket is checked before anything is published.
         guard rerouteGeneration.isCurrent(ticket) else { return }

         guard let replacement = routes.first(where: \.isDrawable) else {
            apply(rerouteFailure: .failed)
            return
         }

         isRerouting = false

         if let published = applyReroute(replacement) {
            begin(published, greeting: "Route updated.")
            refreshPhase()
            enrichElevation(for: published)
         } else {
            apply(rerouteFailure: .failed)
         }
      } catch {
         guard rerouteGeneration.isCurrent(ticket) else { return }
         apply(rerouteFailure: error)
      }
   }

   /// Publishes a reroute. A lead-in is stitched back onto the protected
   /// course so the trail the rider asked for is not replaced by streets.
   private func applyReroute(_ replacement: PlannedRoute) -> PlannedRoute? {
      if let course = plannedRouteManager.courseRoute {
         guard let stitched = PlannedRouteApproachAssembler.stitched(
            approach: replacement,
            course: course
         ), let destination = plannedRouteManager.destination else {
            return nil
         }

         plannedRouteManager.activate(stitched, to: destination, course: course)
         return stitched
      }

      guard let destination = plannedRouteManager.destination else { return nil }
      plannedRouteManager.activate(replacement, to: destination)
      return replacement
   }

   private func apply(rerouteFailure failure: RoutePlanningFailure) {
      isRerouting = false
      rerouteTask = nil
      rerouteFailureCount += 1

      DebugPrint(
         mode: .navigation,
         "Reroute failed (\(failure.rawValue)), attempt \(rerouteFailureCount) of \(configuration.maximumRerouteAttempts)"
      )

      guard rerouteFailureCount >= configuration.maximumRerouteAttempts else {
         refreshPhase()
         if let fix = latestFix {
            refreshOffRouteHoming(at: fix)
         }
         return
      }

      phase = .rerouteUnavailable

      if let fix = latestFix, let target = progress.nearestRouteCoordinate {
         let distance = RideRouteDownsampler.meters(from: fix.coordinate, to: target)
         let bearing = RouteGuidanceGeometry.bearing(from: fix.coordinate, to: target)
         announcer.speak(
            RouteGuidanceFormatters.offRouteHomingPhrase(
               distance: distance,
               bearing: bearing,
               riderCourse: fix.course,
               isProtectedTrail: false
            )
         )
         if homingTracker.kind != .rejoinRoute {
            homingTracker.begin(kind: .rejoinRoute)
         }
         homingTracker.noteExternalAnnouncement(at: fix.timestamp)
         if let update = homingTracker.update(
            from: fix.coordinate,
            to: target,
            riderCourse: fix.course,
            at: fix.timestamp,
            allowVoice: false
         ) {
            activeHoming = update.guidance
         }
      } else {
         announcer.speak("Could not find a new route. Head back to the route.")
      }
   }

   private func cancelRerouting() {
      rerouteTask?.cancel()
      rerouteTask = nil
      rerouteGeneration.retireAll()
      plannedRouteProvider.cancel()
      isRerouting = false
   }

   // MARK: - Elevation

   /// Backfills the profile onto a rerouted line, so remaining climb survives
   /// a detour.
   ///
   /// Attached in place through `PlannedRouteManager` rather than by
   /// re-activating: the engine keys on the route's identity, and a stale
   /// enrichment is dropped there by the id check rather than raced here.
   private func enrichElevation(for route: PlannedRoute) {
      guard !route.hasElevationProfile else { return }

      let enricher = routeElevationEnricher
      let manager = plannedRouteManager

      elevationTask?.cancel()
      elevationTask = Task {
         let enriched = await enricher.enriched(route)
         guard !Task.isCancelled else { return }
         manager.attachElevation(from: enriched)
      }
   }
}
