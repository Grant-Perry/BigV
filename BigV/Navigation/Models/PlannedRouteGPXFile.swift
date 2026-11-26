//
//  PlannedRouteGPXFile.swift
//  BigV
//

import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A planned route offered to the share sheet as a `.gpx` file.
///
/// The file is written only when the rider actually shares, so it always holds
/// the route as it stands then, elevation included if it has landed.
nonisolated struct PlannedRouteGPXFile: Transferable, Sendable {

   let route: PlannedRoute

   /// The place or course name the rider knows this route by.
   let name: String

   var fileName: String { PlannedRouteGPXExporter.fileName(name: name) }

   static var transferRepresentation: some TransferRepresentation {
      FileRepresentation(exportedContentType: .gpx) { file in
         let data = try PlannedRouteGPXExporter.data(for: file.route, name: file.name)
         let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(file.fileName)
         try data.write(to: url, options: .atomic)
         return SentTransferredFile(url)
      }
      .suggestedFileName { $0.fileName }
   }
}

nonisolated extension UTType {

   /// Declared in Info.plist; GPX has no system type.
   static var gpx: UTType { UTType(importedAs: "com.topografix.gpx", conformingTo: .xml) }
}
