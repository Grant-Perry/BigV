//
//  RouteGuidancePhase.swift
//  BigV
//

import Foundation

/// What the guidance layer is doing, for a rider glancing at a handlebar.
///
/// Separate from `RidePhase`: a ride can be recording with no route, and a route
/// can be drawn with guidance switched off.
enum RouteGuidancePhase: String, Sendable, Equatable {

   /// No route being followed, or the rider stopped guidance.
   case inactive

   /// No road lead-in was available; guiding straight-line by compass bearing
   /// and distance until the rider reaches the trailhead or joins the course.
   case directApproach

   /// Following the line, calling turns.
   case guiding

   /// Sustained deviation confirmed and no reroute in flight.
   case offRoute

   /// A replacement route has been asked for.
   case rerouting

   /// Repeated reroute attempts failed, or the rider left a protected trail.
   /// Guidance stops asking for streets and homes back by bearing instead.
   case rerouteUnavailable

   case arrived

   // MARK: - Derived

   var isActive: Bool { self != .inactive }

   /// Whether turn instructions are worth showing. Off-route instructions point
   /// at a line the rider is not on.
   var showsInstructions: Bool { self == .guiding }

   /// Whether guidance is pointing the rider straight-line toward a target.
   var isHoming: Bool {
      self == .directApproach || self == .rerouteUnavailable || self == .offRoute
   }
}
