//
//  RideGPXExporter.swift
//  BigV
//

import Foundation

/// Writes a track as GPX 1.1 so other apps can open it: a recorded ride, or a
/// planned route that has no clock yet and may have no altitudes.
nonisolated enum RideGPXExporter {

   enum Failure: Error, Equatable {
      case noTrack
   }

   struct Point: Sendable {
      /// `nil` for a planned route: nobody has ridden it at any time.
      var timestamp: Date? = nil
      let latitude: Double
      let longitude: Double
      var altitude: Double? = nil
   }

   static func data(
      name: String,
      startDate: Date?,
      points: [Point]
   ) throws(Failure) -> Data {
      guard points.count >= 2 else { throw .noTrack }

      let iso = ISO8601DateFormatter()
      iso.formatOptions = [.withInternetDateTime]

      let trackPoints = points.map { point in
         var lines = [
            "         <trkpt lat=\"\(gpxNumber(point.latitude))\" lon=\"\(gpxNumber(point.longitude))\">"
         ]
         if let altitude = point.altitude {
            lines.append("            <ele>\(gpxNumber(altitude))</ele>")
         }
         if let timestamp = point.timestamp {
            lines.append("            <time>\(iso.string(from: timestamp))</time>")
         }
         lines.append("         </trkpt>")
         return lines.joined(separator: "\n")
      }.joined(separator: "\n")

      var metadata = ["      <name>\(escaped(name))</name>"]
      if let startDate {
         metadata.append("      <time>\(iso.string(from: startDate))</time>")
      }

      let xml = """
      <?xml version="1.0" encoding="UTF-8"?>
      <gpx version="1.1" creator="BigVelo" xmlns="http://www.topografix.com/GPX/1/1">
         <metadata>
      \(metadata.joined(separator: "\n"))
         </metadata>
         <trk>
            <name>\(escaped(name))</name>
            <trkseg>
      \(trackPoints)
            </trkseg>
         </trk>
      </gpx>
      """

      return Data(xml.utf8)
   }

   /// "BigVelo-2026-08-30-1053.gpx", on the rider's own clock so it matches the
   /// ride list. The start time keeps rides from the same day apart.
   static func fileName(startDate: Date, timeZone: TimeZone = .current) -> String {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = timeZone
      formatter.dateFormat = "yyyy-MM-dd-HHmm"
      return "BigVelo-\(formatter.string(from: startDate)).gpx"
   }

   // MARK: - Private

   private static func gpxNumber(_ value: Double) -> String {
      String(format: "%.6f", value)
   }

   private static func escaped(_ raw: String) -> String {
      raw
         .replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
   }
}
