//
//  RideAccessPolicy.swift
//  BigV
//

import Foundation

/// Thirty days from this Apple ID's first download, then pay or read-only.
///
/// Recording, live radar and Watch start follow `canBeginRide`. History, saved
/// routes and export never read this policy. The on-device date is the fast
/// path; `anchoredTrialBegan` pulls it back to the signed original download
/// when that date is earlier, so deleting the app cannot open a new month.
nonisolated enum RideAccessPolicy {

   static let trialLength: TimeInterval = 30 * 24 * 60 * 60

   /// Earlier of this install's clock and the Apple ID's original download.
   ///
   /// A receipt dated in the future is refused. Trusting it would let a skewed
   /// clock pretend the download has not happened yet.
   static func anchoredTrialBegan(
      local: Date,
      originalPurchase: Date,
      now: Date = .now
   ) -> Date? {
      guard originalPurchase <= now else { return nil }
      return min(local, originalPurchase)
   }

   enum Status: Equatable, Sendable {
      case subscribed
      case trial(daysRemaining: Int)
      case expired
   }

   static func status(
      trialBeganAt: Date,
      isSubscribed: Bool,
      now: Date = .now
   ) -> Status {
      if isSubscribed { return .subscribed }

      let remaining = trialLength - now.timeIntervalSince(trialBeganAt)
      guard remaining > 0 else { return .expired }

      let days = Int(ceil(remaining / 86_400))
      return .trial(daysRemaining: min(30, max(1, days)))
   }

   static func canBeginRide(_ status: Status) -> Bool {
      switch status {
         case .subscribed, .trial: true
         case .expired: false
      }
   }
}

/// The session asks this before START. Tests and previews omit it and ride freely.
@MainActor
protocol RideRecordingAccessing: AnyObject {
   var canBeginRide: Bool { get }
}
