//
//  RoutePlannerViewModel.swift
//  BigV
//

import CoreLocation
import Foundation
import MapKit

/// Drives the whole plan-a-route flow: type a destination, pick one, look at the
/// candidates, commit or walk away.
///
/// One view model rather than three because the stages share one piece of state —
/// the chosen destination — and splitting them would mean either a view model
/// calling another or a view wiring them together in its body. Search and routing
/// are separate services underneath; only their coordination lives here.
@Observable
@MainActor
final class RoutePlannerViewModel {

   // MARK: - Stage

   enum Stage: Sendable {
      case search
      case planning
      case preview
   }

   // MARK: - Query

   /// Writing this schedules a search. Backed by a tracked stored property so
   /// SwiftUI can still bind to it directly.
   var query: String {
      get { queryText }
      set {
         guard newValue != queryText else { return }
         queryText = newValue
         scheduleSearch()
      }
   }

   private var queryText = ""

   // MARK: - Published State

   private(set) var suggestions: [RouteSearchSuggestion] = []
   private(set) var searchFailure: RouteSearchFailure?

   private(set) var candidates: [PlannedRoute] = []
   private(set) var selectedCandidateID: PlannedRoute.ID?
   private(set) var planningFailure: RoutePlanningFailure?
   private(set) var destination: RouteDestination?

   /// Frames every candidate at once, so choosing an alternate never moves the
   /// camera out from under the rider's finger.
   private(set) var previewRegion: MKCoordinateRegion?

   private(set) var isPlanning = false

   /// Follow Route is asking Apple for a lead-in to the trailhead.
   private(set) var isPlanningApproach = false

   /// Guards a double tap while the location probe or the lead-in is in flight.
   private var isConfirming = false

   /// Whether Open-Meteo elevation is still in flight for the candidates. The
   /// preview shows "Loading elevation…" from this rather than from each row,
   /// because every candidate is enriched by the same pass.
   private(set) var isEnrichingElevation = false

   /// Set when a chosen GPX file could not become a route, cleared by the next
   /// import or search.
   private(set) var gpxImportFailureMessage: String?

   // MARK: - Dependencies

   private let routeSearchService: RouteSearchService
   private let plannedRouteProvider: any PlannedRouteProviding
   private let currentLocationProbe: CurrentLocationProbe
   private let plannedRouteManager: PlannedRouteManager
   private let routeElevationEnricher: RouteElevationEnricher
   private let routeFavoriteStore: RouteFavoriteStore
   private let routeRecentStore: RouteRecentStore
   private let routeHomeSettings: RouteHomeSettings

   init(
      routeSearchService: RouteSearchService = RouteSearchService(),
      plannedRouteProvider: any PlannedRouteProviding = MapKitCyclingRoutePlanner(),
      currentLocationProbe: CurrentLocationProbe = CurrentLocationProbe(),
      plannedRouteManager: PlannedRouteManager = PlannedRouteManager(),
      routeElevationEnricher: RouteElevationEnricher = RouteElevationEnricher(),
      routeFavoriteStore: RouteFavoriteStore = RouteFavoriteStore(),
      routeRecentStore: RouteRecentStore = RouteRecentStore(),
      routeHomeSettings: RouteHomeSettings = RouteHomeSettings()
   ) {
      self.routeSearchService = routeSearchService
      self.plannedRouteProvider = plannedRouteProvider
      self.currentLocationProbe = currentLocationProbe
      self.plannedRouteManager = plannedRouteManager
      self.routeElevationEnricher = routeElevationEnricher
      self.routeFavoriteStore = routeFavoriteStore
      self.routeRecentStore = routeRecentStore
      self.routeHomeSettings = routeHomeSettings
   }

   // MARK: - Private State

   /// Retires a resolution or a routing request the rider has moved on from.
   private var generation = RouteRequestGeneration()

   private var eventsTask: Task<Void, Never>?
   private var searchTask: Task<Void, Never>?
   private var planTask: Task<Void, Never>?
   private var biasTask: Task<Void, Never>?
   private var enrichTask: Task<Void, Never>?

   /// Enrichment for a route the rider already committed to. Deliberately not
   /// cancelled by `end()`: confirming a route leaves the planner tab, and the
   /// profile should still land on the active route moments later.
   private var activationEnrichTask: Task<Void, Never>?

   /// Long enough that a rider typing a street name does not fire a request per
   /// character, short enough to still feel like it is keeping up.
   private let keystrokeSettleDelay: Duration = .milliseconds(220)

   // MARK: - Derived State

   var stage: Stage {
      if !candidates.isEmpty { return .preview }
      if isPlanning { return .planning }
      return .search
   }

   var selectedCandidate: PlannedRoute? {
      candidates.first { $0.id == selectedCandidateID } ?? candidates.first
   }

   var hasActiveRoute: Bool { plannedRouteManager.hasActiveRoute }

   var activeDestinationName: String? { plannedRouteManager.destination?.name }

   var destinationName: String { destination?.name ?? "Route" }

   /// What to say when the results list has nothing in it. `nil` means the list
   /// is doing its job and needs no explanation.
   var searchStatusMessage: String? {
      if let searchFailure { return searchFailure.message }
      guard !queryText.trimmed.isEmpty else { return nil }
      return suggestions.isEmpty ? RouteSearchFailure.noResults.message : nil
   }

   var canConfirm: Bool {
      (selectedCandidate?.isDrawable ?? false) && !isConfirming
   }

   // MARK: - Lifecycle

   func begin() {
      guard eventsTask == nil else { return }

      currentLocationProbe.requestAuthorizationIfNeeded()

      let stream = routeSearchService.startUpdates()
      eventsTask = Task { [weak self] in
         for await event in stream {
            self?.handle(event)
         }
      }

      biasTask = Task { [weak self] in
         guard let coordinate = await self?.currentLocationProbe.coordinate() else { return }
         self?.routeSearchService.biasResults(toward: coordinate)
      }

      // Leaving the tab cancels enrichment mid-flight; pick it back up for any
      // candidate still missing its profile.
      if candidates.contains(where: { !$0.hasElevationProfile }) {
         enrichCandidates(ticket: generation.issue())
      }
   }

   func end() {
      searchTask?.cancel()
      searchTask = nil

      planTask?.cancel()
      planTask = nil

      biasTask?.cancel()
      biasTask = nil

      enrichTask?.cancel()
      enrichTask = nil

      eventsTask?.cancel()
      eventsTask = nil

      generation.retireAll()
      routeSearchService.stopUpdates()
      plannedRouteProvider.cancel()

      // Cancelled work never reports back, so the flags it owned would spin
      // forever. Suggestions go with the service's own cleared completions.
      isPlanning = false
      isPlanningApproach = false
      isEnrichingElevation = false
      queryText = ""
      suggestions = []
      searchFailure = nil
   }

   // MARK: - Search Intent

   private func scheduleSearch() {
      searchTask?.cancel()
      discardPlanning()

      guard !queryText.trimmed.isEmpty else {
         routeSearchService.cancel()
         suggestions = []
         searchFailure = nil
         return
      }

      let fragment = queryText
      let settleDelay = keystrokeSettleDelay

      searchTask = Task { [weak self] in
         try? await Task.sleep(for: settleDelay)
         guard !Task.isCancelled else { return }
         self?.routeSearchService.search(for: fragment)
      }
   }

   private func handle(_ event: RouteSearchService.Event) {
      switch event {
         case .suggestions(let suggestions):
            self.suggestions = suggestions
            searchFailure = nil

         case .failure(let failure):
            suggestions = []
            searchFailure = failure
      }
   }

   // MARK: - Planning Intent

   func select(_ suggestion: RouteSearchSuggestion) {
      planTask?.cancel()

      let ticket = generation.issue()
      searchFailure = nil
      planningFailure = nil
      candidates = []
      previewRegion = nil
      isPlanning = true

      planTask = Task { [weak self] in
         await self?.plan(suggestion, ticket: ticket)
      }
   }

   func selectCandidate(_ id: PlannedRoute.ID) {
      guard candidates.contains(where: { $0.id == id }) else { return }
      selectedCandidateID = id
   }

   /// Commits the selected route. When the rider is not already at its start,
   /// a cycling lead-in is planned from here and stitched in front.
   ///
   /// Returns `false` when the rider walked away mid-request, so the tab does
   /// not jump to the dashboard for a route that was never activated.
   @discardableResult
   func confirm() async -> Bool {
      guard !isConfirming, let route = selectedCandidate, let destination else {
         return false
      }

      isConfirming = true
      let ticket = generation.issue()

      let prepared = await prepareForFollow(route, destination: destination, ticket: ticket)

      isConfirming = false
      isPlanningApproach = false

      guard generation.isCurrent(ticket), let prepared else { return false }

      plannedRouteManager.activate(
         prepared.route,
         to: destination,
         course: prepared.course,
         needsDirectApproach: prepared.needsDirectApproach,
         directApproachOrigin: prepared.origin
      )
      enrichActiveRouteIfNeeded(prepared.route)

      // A searched place is worth offering again. A course's endpoint is not:
      // replanning to it would trade the trail for streets, and the trail
      // itself is a favorite's job.
      if prepared.route.source == .appleMaps {
         routeRecentStore.record(destination)
      }

      discardPlanning()
      queryText = ""
      suggestions = []
      routeSearchService.cancel()
      return true
   }

   /// The trail as-is when the rider is already there; approach plus trail
   /// when they are not. Falls back to the trail alone if Apple has no bike
   /// route to the start, so Follow Route never leaves them stuck.
   ///
   /// Only a *course* — GPX, Trailforks, a retrace — can need a lead-in. An
   /// Apple route was planned from the rider, so its start is wherever they
   /// were when they searched; a rider who kept pedalling while they typed
   /// must not be routed back to that spot. Guidance places them along the
   /// line on its first sample instead.
   private func prepareForFollow(
      _ route: PlannedRoute,
      destination: RouteDestination,
      ticket: UInt64
   ) async -> (
      route: PlannedRoute,
      course: PlannedRoute?,
      needsDirectApproach: Bool,
      origin: CLLocationCoordinate2D?
   )? {
      guard route.source != .appleMaps,
            let origin = await currentLocationProbe.coordinate(),
            let start = route.startCoordinate,
            RouteApproachPolicy.needsApproach(from: origin, to: start)
      else {
         guard generation.isCurrent(ticket) else { return nil }
         let protectedCourse = route.source != .appleMaps ? route : nil
         return (route, protectedCourse, false, nil)
      }

      isPlanningApproach = true

      let trailhead = RouteDestination(
         name: route.name.isEmpty ? destination.name : route.name,
         coordinate: start
      )

      do {
         let approaches = try await plannedRouteProvider.routes(from: origin, to: trailhead)
         guard generation.isCurrent(ticket) else { return nil }

         if let approach = approaches.first(where: {
               RouteApproachPolicy.isUsableApproach($0, from: origin, to: start)
            }),
            let stitched = PlannedRouteApproachAssembler.stitched(approach: approach, course: route) {
            DebugPrint(
               mode: .navigation,
               "Stitched \(Int(approach.distance)) m approach onto \(route.name)"
            )
            return (stitched, route, false, origin)
         }
      } catch {
         DebugPrint(mode: .navigation, "Approach planning failed — switching to direct compass homing: \(error)")
      }

      guard generation.isCurrent(ticket) else { return nil }
      return (route, route, true, origin)
   }

   func cancelPreview() {
      discardPlanning()
   }

   // MARK: - GPX Import

   /// Turns a picked GPX file into a single-candidate preview.
   ///
   /// Same stage flow as a search: the imported route lands in `candidates`,
   /// the stage flips to preview, and Follow Route works unchanged. The
   /// destination pin is the track's own endpoint.
   func importGPXRoute(from url: URL) {
      searchTask?.cancel()
      routeSearchService.cancel()
      discardPlanning()
      suggestions = []
      searchFailure = nil
      gpxImportFailureMessage = nil

      let ticket = generation.issue()
      isPlanning = true

      planTask = Task { [weak self] in
         await self?.importGPX(url, ticket: ticket)
      }
   }

   private func importGPX(_ url: URL, ticket: UInt64) async {
      let route: PlannedRoute?

      // Parsed off the main actor: a season of track points is real work, and
      // the planning spinner is already on screen.
      do {
         route = try await Task.detached(priority: .userInitiated) {
            try GPXRouteImporter.route(from: Self.readImportedFile(url))
         }.value
      } catch {
         route = nil
         DebugPrint(mode: .navigation, "GPX import failed: \(error)")
      }

      guard generation.isCurrent(ticket) else { return }

      guard let route, let endCoordinate = route.endCoordinate else {
         isPlanning = false
         gpxImportFailureMessage = "That file doesn't contain a rideable track."
         return
      }

      destination = RouteDestination(
         name: route.name.isEmpty ? "GPX Route" : route.name,
         coordinate: endCoordinate
      )
      candidates = [route]
      selectedCandidateID = route.id
      previewRegion = RideRouteBounds.region(for: route.coordinates)
      isPlanning = false

      // A track with no <ele> is enriched like any Apple route.
      enrichCandidates(ticket: ticket)
   }

   /// Reads a document-picker URL under its security scope.
   private nonisolated static func readImportedFile(_ url: URL) throws -> Data {
      let isScoped = url.startAccessingSecurityScopedResource()
      defer {
         if isScoped { url.stopAccessingSecurityScopedResource() }
      }
      return try Data(contentsOf: url)
   }

   func clearActiveRoute() {
      plannedRouteManager.clear()
   }

   // MARK: - GPX Export

   /// The route in preview, ready to share. `nil` outside preview.
   var selectedRouteGPXFile: PlannedRouteGPXFile? {
      gpxFile(for: selectedCandidate, to: destination)
   }

   /// The route being followed, lead-in and any reroute included.
   var activeRouteGPXFile: PlannedRouteGPXFile? {
      gpxFile(for: plannedRouteManager.activeRoute, to: plannedRouteManager.destination)
   }

   private func gpxFile(
      for route: PlannedRoute?,
      to destination: RouteDestination?
   ) -> PlannedRouteGPXFile? {
      guard let route, route.isDrawable, let destination else { return nil }
      return PlannedRouteGPXFile(route: route, name: destination.name)
   }

   // MARK: - Favorites

   var favorites: [SavedRouteFavorite] { routeFavoriteStore.favorites }

   var hasFavorites: Bool { !routeFavoriteStore.isEmpty }

   var isSelectedRouteFavorite: Bool {
      guard let route = selectedCandidate, let destination else { return false }
      return routeFavoriteStore.isFavorite(route: route, destination: destination)
   }

   /// Opens a saved route straight into preview.
   func openFavorite(_ favorite: SavedRouteFavorite) {
      searchTask?.cancel()
      routeSearchService.cancel()
      discardPlanning()

      queryText = ""
      suggestions = []
      searchFailure = nil
      gpxImportFailureMessage = nil
      planningFailure = nil

      destination = favorite.routeDestination
      candidates = [favorite.plannedRoute]
      selectedCandidateID = favorite.plannedRoute.id
      previewRegion = RideRouteBounds.region(for: favorite.plannedRoute.coordinates)
      isPlanning = false
      isEnrichingElevation = false
   }

   /// Star or unstar the route in preview. Returns the new favorite state.
   @discardableResult
   func toggleSelectedRouteFavorite() -> Bool {
      guard let route = selectedCandidate, let destination else { return false }
      return routeFavoriteStore.toggle(route: route, destination: destination)
   }

   func removeFavorite(id: SavedRouteFavorite.ID) {
      routeFavoriteStore.remove(id: id)
   }

   // MARK: - Recents

   var recents: [RouteRecentDestination] { routeRecentStore.recents }

   var hasRecents: Bool { !routeRecentStore.isEmpty }

   /// Plans a fresh route to a place the rider has been before.
   func openRecent(_ recent: RouteRecentDestination) {
      planRoute(to: recent.routeDestination)
   }

   func removeRecent(id: RouteRecentDestination.ID) {
      routeRecentStore.remove(id: id)
   }

   func clearRecents() {
      routeRecentStore.clear()
   }

   // MARK: - Home

   var hasHome: Bool { routeHomeSettings.hasHome }

   /// The address line for the Home button, or `nil` until home is set.
   var homeLabel: String? { routeHomeSettings.homeLabel }

   /// Plans the way home from here. Lands in preview like any search, so the
   /// rider still chooses the line and, mid-ride, how it joins the ride.
   func rideHome() {
      guard let home = routeHomeSettings.home else { return }
      planRoute(to: home)
   }

   // MARK: - Planning

   /// Plans straight to a known place, skipping search and resolution.
   func planRoute(to destination: RouteDestination) {
      searchTask?.cancel()
      routeSearchService.cancel()
      discardPlanning()

      queryText = ""
      suggestions = []
      searchFailure = nil
      gpxImportFailureMessage = nil

      let ticket = generation.issue()
      self.destination = destination
      isPlanning = true

      planTask = Task { [weak self] in
         await self?.plan(to: destination, ticket: ticket)
      }
   }

   private func plan(_ suggestion: RouteSearchSuggestion, ticket: UInt64) async {
      let resolved: RouteDestination

      do {
         resolved = try await routeSearchService.resolve(suggestion)
      } catch {
         apply(searchFailure: error, ticket: ticket)
         return
      }

      guard generation.isCurrent(ticket) else { return }
      destination = resolved

      await plan(to: resolved, ticket: ticket)
   }

   private func plan(to destination: RouteDestination, ticket: UInt64) async {
      guard let origin = await currentLocationProbe.coordinate() else {
         apply(planningFailure: .originUnavailable, ticket: ticket)
         return
      }

      guard generation.isCurrent(ticket) else { return }

      do {
         let routes = try await plannedRouteProvider.routes(from: origin, to: destination)
         guard generation.isCurrent(ticket) else { return }

         candidates = routes
         selectedCandidateID = routes.first?.id
         previewRegion = RideRouteBounds.region(for: routes.flatMap(\.coordinates))
         isPlanning = false
         enrichCandidates(ticket: ticket)
      } catch {
         apply(planningFailure: error, ticket: ticket)
      }
   }

   // MARK: - Elevation

   /// Attaches Open-Meteo profiles to every candidate at once.
   ///
   /// Candidates are replaced in place by id as each profile lands, so the row
   /// the rider is reading grows its gain figure without the list reordering.
   /// Fail-soft throughout: a candidate that cannot be enriched previews and
   /// rides exactly as before, minus the climb figures.
   private func enrichCandidates(ticket: UInt64) {
      enrichTask?.cancel()

      let routes = candidates.filter { !$0.hasElevationProfile }
      guard !routes.isEmpty else { return }

      isEnrichingElevation = true
      let enricher = routeElevationEnricher

      enrichTask = Task { [weak self] in
         await withTaskGroup(of: PlannedRoute.self) { group in
            for route in routes {
               group.addTask { await enricher.enriched(route) }
            }

            for await enriched in group {
               guard !Task.isCancelled else { return }
               self?.replaceCandidate(with: enriched, ticket: ticket)
            }
         }

         guard let self, self.generation.isCurrent(ticket) else { return }
         self.isEnrichingElevation = false
      }
   }

   private func replaceCandidate(with enriched: PlannedRoute, ticket: UInt64) {
      guard generation.isCurrent(ticket),
            let index = candidates.firstIndex(where: { $0.id == enriched.id })
      else { return }

      candidates[index] = enriched
   }

   /// Backfills the profile onto a route confirmed before enrichment landed.
   private func enrichActiveRouteIfNeeded(_ route: PlannedRoute) {
      guard !route.hasElevationProfile else { return }

      let enricher = routeElevationEnricher
      let manager = plannedRouteManager

      activationEnrichTask?.cancel()
      activationEnrichTask = Task {
         let enriched = await enricher.enriched(route)
         guard !Task.isCancelled else { return }
         manager.attachElevation(from: enriched)
      }
   }

   // MARK: - Failure Handling

   private func apply(searchFailure failure: RouteSearchFailure, ticket: UInt64) {
      guard generation.isCurrent(ticket) else { return }

      isPlanning = false
      searchFailure = failure
   }

   private func apply(planningFailure failure: RoutePlanningFailure, ticket: UInt64) {
      guard generation.isCurrent(ticket) else { return }

      isPlanning = false
      planningFailure = failure
   }

   // MARK: - Reset

   private func discardPlanning() {
      generation.retireAll()
      planTask?.cancel()
      planTask = nil
      enrichTask?.cancel()
      enrichTask = nil
      plannedRouteProvider.cancel()

      candidates = []
      selectedCandidateID = nil
      previewRegion = nil
      destination = nil
      planningFailure = nil
      isPlanning = false
      isPlanningApproach = false
      isEnrichingElevation = false
   }
}

// MARK: - Trimming

private extension String {

   var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
