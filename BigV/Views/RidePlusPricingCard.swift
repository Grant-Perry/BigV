//
//  RidePlusPricingCard.swift
//  BigV
//

import StoreKit
import SwiftUI

/// Monthly / yearly / lifetime rows shared by onboarding, Settings and the lock sheet.
struct RidePlusPricingCard: View {

   @Bindable var plusStore: BigVeloPlusStore
   var accessibilityPrefix: String = "plus"

   @Environment(\.scenePhase) private var scenePhase

   var body: some View {
      VStack(alignment: .leading, spacing: 10) {
         if plusStore.isPlus {
            Label("BigVelo is unlocked", systemImage: "checkmark.seal.fill")
               .font(.subheadline.weight(.semibold))
               .foregroundStyle(RideDashboardTheme.go)
         }

         pricingRow(
            title: "Yearly",
            detail: plusStore.yearlyDetail,
            product: plusStore.yearlyProduct,
            emphasized: true
         )

         pricingRow(
            title: "Monthly",
            detail: plusStore.monthlyDetail,
            product: plusStore.monthlyProduct,
            emphasized: false
         )

         pricingRow(
            title: "Lifetime",
            detail: plusStore.lifetimeDetail,
            product: plusStore.lifetimeProduct,
            emphasized: false
         )

         if !plusStore.hasProducts && !plusStore.isLoadingProducts {
            Button {
               Task { await plusStore.loadProducts() }
            } label: {
               Label("Retry", systemImage: "arrow.clockwise")
                  .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(RideDashboardTheme.ice)
            .accessibilityIdentifier("\(accessibilityPrefix).plus.retry")
         }

         Text(Self.autoRenewCopy)
            .font(.caption2)
            .foregroundStyle(RideDashboardTheme.ink(0.5))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("\(accessibilityPrefix).plus.legal")

         if let message = plusStore.lastErrorMessage {
            Text(message)
               .font(.caption2)
               .foregroundStyle(RideDashboardTheme.halt)
         }
      }
      // Catalog fetch can fail offline; try again when the rider comes back.
      .onChange(of: scenePhase) { _, phase in
         if phase == .active, !plusStore.hasProducts {
            Task { await plusStore.loadProducts() }
         }
      }
   }

   /// Guideline 3.1.2 — period, price (on the rows), auto-renew, and where to cancel.
   private static let autoRenewCopy = "BigVelo+ Monthly and Yearly auto-renew unless you cancel at least 24 hours before the period ends. Payment is charged to your Apple ID at confirmation. Manage or cancel in Settings or your Apple ID subscriptions. The 30-day trial follows this Apple ID's first download of BigVelo. It is not an App Store introductory offer and does not auto-renew. Lifetime is a one-time purchase."

   private func pricingRow(
      title: String,
      detail: String,
      product: Product?,
      emphasized: Bool
   ) -> some View {
      Button {
         guard let product else { return }
         Task { await plusStore.purchase(product) }
      } label: {
         HStack {
            VStack(alignment: .leading, spacing: 2) {
               Text(title)
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(RideDashboardTheme.ink)
               Text(detail)
                  .font(.caption)
                  .foregroundStyle(RideDashboardTheme.ink(0.6))
            }
            Spacer()
            if plusStore.isPurchasing {
               ProgressView()
                  .tint(RideDashboardTheme.ink)
            } else {
               Image(systemName: emphasized ? "sparkles" : "plus.circle")
                  .foregroundStyle(emphasized ? RideDashboardTheme.ember : RideDashboardTheme.ice)
            }
         }
         .padding(12)
         .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
               .fill(emphasized ? RideDashboardTheme.ember.opacity(0.18) : RideDashboardTheme.ink(0.06))
         )
         .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
               .strokeBorder(
                  emphasized ? RideDashboardTheme.ember.opacity(0.55) : RideDashboardTheme.ink(0.12),
                  lineWidth: 1
               )
         }
      }
      .buttonStyle(.plain)
      .disabled(product == nil || plusStore.isPurchasing || plusStore.isPlus)
      .accessibilityIdentifier("\(accessibilityPrefix).plus.\(title.lowercased())")
   }
}
