//
//  RouteHomingArrowView.swift
//  BigV
//

import SwiftUI

/// Precision circular homing dial that points straight to a trailhead or
/// rejoin point relative to the rider's handlebars.
///
/// Uses an unwrapped rotation angle so crossing ±180° glides along the
/// shortest arc instead of spinning backward. When no live heading is known
/// yet, it falls back to North-up true bearing with a subtle "N" pip so the
/// dial stays honest rather than pointing arbitrarily.
struct RouteHomingArrowView: View {

   /// True bearing in degrees clockwise from north (`0..<360`), rider → target.
   let targetBearing: Double

   /// Rider heading in degrees (`0..<360`), or negative when unknown.
   let riderHeading: Double

   /// True when the rider has drifted meaningfully farther from the target.
   var isMovingAway: Bool = false

   /// Outer dial diameter in points (`54` on the map banner, `38` on the strip).
   var diameter: CGFloat = 54

   @Environment(\.accessibilityReduceMotion) private var reduceMotion
   @State private var shownAngle: Double = 0

   private var hasHeading: Bool { riderHeading >= 0 }

   private var desiredAngle: Double {
      hasHeading
         ? RouteGuidanceGeometry.relativeBearing(from: riderHeading, to: targetBearing)
         : targetBearing
   }

   /// True when the rider is pointed almost straight at the target.
   private var isAligned: Bool {
      hasHeading && !isMovingAway && abs(desiredAngle) <= 18
   }

   private var dialAccent: Color {
      if isMovingAway { return RideDashboardTheme.amber }
      if isAligned { return RideDashboardTheme.Compass.needleLight }
      return PlannedRouteStyle.line
   }

   private var arrowLight: Color {
      if isMovingAway { return RideDashboardTheme.amber }
      if isAligned { return RideDashboardTheme.Compass.needleLight }
      return RideDashboardTheme.ice
   }

   private var arrowMid: Color {
      if isMovingAway { return RideDashboardTheme.ember }
      if isAligned { return RideDashboardTheme.Compass.needleMid }
      return PlannedRouteStyle.line
   }

   private var arrowDark: Color {
      if isMovingAway { return Color(red: 0.56, green: 0.20, blue: 0.02) }
      if isAligned { return RideDashboardTheme.Compass.needleDark }
      return Color(red: 0.02, green: 0.34, blue: 0.54)
   }

   var body: some View {
      ZStack {
         dialFace
         perimeterTicks

         if isAligned {
            Circle()
               .fill(
                  RadialGradient(
                     colors: [
                        RideDashboardTheme.Compass.needleLight.opacity(0.28),
                        .clear
                     ],
                     center: .center,
                     startRadius: 2,
                     endRadius: diameter * 0.48
                  )
               )
         }

         if !hasHeading {
            Text("N")
               .font(.system(size: max(7, diameter * 0.14), weight: .black, design: .rounded))
               .foregroundStyle(RideDashboardTheme.Compass.dialYellow)
               .frame(maxHeight: .infinity, alignment: .top)
               .padding(.top, diameter * 0.07)
         }

         facetedArrow
            .frame(width: diameter * 0.46, height: diameter * 0.54)
            .rotationEffect(.degrees(shownAngle))
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1.5)
            .shadow(color: dialAccent.opacity(isAligned ? 0.55 : 0.25), radius: isAligned ? 6 : 3)
      }
      .frame(width: diameter, height: diameter)
      .onAppear {
         shownAngle = desiredAngle
      }
      .onChange(of: desiredAngle) { _, next in
         follow(next)
      }
      .accessibilityHidden(true)
   }

   // MARK: - Motion

   private func follow(_ target: Double) {
      var delta = (target - shownAngle).truncatingRemainder(dividingBy: 360)
      if delta > 180 { delta -= 360 }
      if delta < -180 { delta += 360 }

      let animation: Animation? = reduceMotion
         ? nil
         : .spring(response: 0.36, dampingFraction: 0.84)

      withAnimation(animation) {
         shownAngle += delta
      }
   }

   // MARK: - Pieces

   private var dialFace: some View {
      Circle()
         .fill(
            RadialGradient(
               colors: [
                  RideDashboardTheme.veil(0.42),
                  RideDashboardTheme.veil(0.66)
               ],
               center: .center,
               startRadius: 2,
               endRadius: diameter * 0.52
            )
         )
         .overlay {
            Circle()
               .strokeBorder(
                  dialAccent.opacity(isAligned ? 0.85 : 0.55),
                  lineWidth: isAligned ? 2 : 1.5
               )
         }
   }

   /// Eight subtle instrument ticks around the rim so the dial reads as a
   /// directional compass even before the arrow moves.
   private var perimeterTicks: some View {
      Canvas { context, size in
         let center = CGPoint(x: size.width / 2, y: size.height / 2)
         let outerRadius = min(size.width, size.height) / 2 - 3
         let majorLength = max(3, diameter * 0.08)
         let minorLength = max(2, diameter * 0.05)

         for index in 0..<8 {
            let isMajor = index.isMultiple(of: 2)
            let radians = Double(index) * (.pi / 4) - (.pi / 2)
            let innerRadius = outerRadius - (isMajor ? majorLength : minorLength)

            var path = Path()
            path.move(
               to: CGPoint(
                  x: center.x + cos(radians) * innerRadius,
                  y: center.y + sin(radians) * innerRadius
               )
            )
            path.addLine(
               to: CGPoint(
                  x: center.x + cos(radians) * outerRadius,
                  y: center.y + sin(radians) * outerRadius
               )
            )

            let color = (index == 0 && hasHeading)
               ? dialAccent.opacity(0.9)
               : RideDashboardTheme.ink(isMajor ? 0.34 : 0.18)

            context.stroke(
               path,
               with: .color(color),
               style: StrokeStyle(lineWidth: isMajor ? 1.4 : 1, lineCap: .round)
            )
         }
      }
      .allowsHitTesting(false)
   }

   /// Two-facet lit pointer matching `RideCompassNeedle`'s sculptural language.
   private var facetedArrow: some View {
      ZStack {
         PointerFacet(side: .left)
            .fill(
               LinearGradient(
                  colors: [arrowLight, arrowMid],
                  startPoint: .top,
                  endPoint: .bottom
               )
            )

         PointerFacet(side: .right)
            .fill(
               LinearGradient(
                  colors: [arrowMid, arrowDark],
                  startPoint: .top,
                  endPoint: .bottom
               )
            )

         PointerFacet(side: .left)
            .stroke(RideDashboardTheme.ink(0.28), lineWidth: 0.6)
      }
   }

   nonisolated private struct PointerFacet: Shape {

      enum Side { case left, right }

      let side: Side

      func path(in rect: CGRect) -> Path {
         let tip = CGPoint(x: rect.midX, y: rect.minY)
         let notch = CGPoint(x: rect.midX, y: rect.maxY * 0.72)
         var path = Path()
         path.move(to: tip)
         switch side {
            case .left:
               path.addLine(to: notch)
               path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            case .right:
               path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
               path.addLine(to: notch)
         }
         path.closeSubpath()
         return path
      }
   }
}

#Preview("Homing Dial States") {
   ZStack {
      RideAtmosphereBackground()
      HStack(spacing: 18) {
         RouteHomingArrowView(targetBearing: 315, riderHeading: 320, diameter: 54)
         RouteHomingArrowView(targetBearing: 90, riderHeading: 30, diameter: 54)
         RouteHomingArrowView(targetBearing: 180, riderHeading: 10, isMovingAway: true, diameter: 54)
         RouteHomingArrowView(targetBearing: 315, riderHeading: -1, diameter: 38)
      }
      .padding()
   }
   .preferredColorScheme(.dark)
}
