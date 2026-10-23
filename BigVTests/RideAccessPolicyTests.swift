//
//  RideAccessPolicyTests.swift
//  BigVTests
//

import Foundation
import Testing
@testable import BigV

struct RideAccessPolicyTests {

   private let began = Date(timeIntervalSince1970: 1_700_000_000)

   @Test func aPaidRiderCanAlwaysBegin() {
      let later = began.addingTimeInterval(RideAccessPolicy.trialLength * 4)
      let status = RideAccessPolicy.status(
         trialBeganAt: began,
         isSubscribed: true,
         now: later
      )

      #expect(status == .subscribed)
      #expect(RideAccessPolicy.canBeginRide(status))
   }

   @Test func dayZeroHasThirtyDaysLeft() {
      let status = RideAccessPolicy.status(
         trialBeganAt: began,
         isSubscribed: false,
         now: began
      )

      #expect(status == .trial(daysRemaining: 30))
      #expect(RideAccessPolicy.canBeginRide(status))
   }

   @Test func theLastHourStillCountsAsOneDay() {
      let now = began.addingTimeInterval(RideAccessPolicy.trialLength - 3_600)
      let status = RideAccessPolicy.status(
         trialBeganAt: began,
         isSubscribed: false,
         now: now
      )

      #expect(status == .trial(daysRemaining: 1))
      #expect(RideAccessPolicy.canBeginRide(status))
   }

   @Test func theThirtiethDayEndsTheTrial() {
      let now = began.addingTimeInterval(RideAccessPolicy.trialLength)
      let status = RideAccessPolicy.status(
         trialBeganAt: began,
         isSubscribed: false,
         now: now
      )

      #expect(status == .expired)
      #expect(RideAccessPolicy.canBeginRide(status) == false)
   }

   @Test func aReinstallKeepsTheOriginalDownload() {
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let original = now.addingTimeInterval(-RideAccessPolicy.trialLength * 2)
      let began = RideAccessPolicy.anchoredTrialBegan(
         local: now,
         originalPurchase: original,
         now: now
      )

      #expect(began == original)
      let status = RideAccessPolicy.status(trialBeganAt: began ?? now, isSubscribed: false, now: now)
      #expect(status == .expired)
   }

   @Test func theReceiptCannotMoveTheClockLater() {
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let local = now.addingTimeInterval(-5 * 86_400)
      let began = RideAccessPolicy.anchoredTrialBegan(
         local: local,
         originalPurchase: now.addingTimeInterval(-86_400),
         now: now
      )

      #expect(began == local)
   }

   @Test func aFutureReceiptIsIgnored() {
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let began = RideAccessPolicy.anchoredTrialBegan(
         local: now,
         originalPurchase: now.addingTimeInterval(86_400),
         now: now
      )

      #expect(began == nil)
   }
}
