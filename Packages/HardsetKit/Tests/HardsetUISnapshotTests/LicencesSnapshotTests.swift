#if canImport(UIKit)
  import Foundation
  @testable import HardsetFeature
  import SwiftUI
  import Testing

  /// The licence catalogue is part of the shipped app, so its completeness and the presence of a
  /// real notice are asserted as well as rendered.
  @MainActor
  @Suite("Licences carry every resolved package's notice")
  struct LicencesTests {
    @Test("The dependencies Hardset is built on are in the catalogue")
    func dependenciesAreListed() {
      let packages = Set(Licences.all.map(\.package))
      for expected in ["GRDB.swift", "SQLiteData", "Swift Collections", "Swift Syntax"] {
        #expect(packages.contains(expected), "\(expected) is missing from the licences")
      }
    }

    @Test("Every entry has a version, a copyright line and licence text")
    func entriesAreComplete() {
      #expect(!Licences.all.isEmpty)
      for entry in Licences.all {
        #expect(!entry.version.isEmpty, "\(entry.package) has no version")
        #expect(!entry.repository.isEmpty, "\(entry.package) has no repository")
        #expect(!entry.copyright.isEmpty, "\(entry.package) has no copyright line")
        #expect(
          entry.text.contains("Permission is hereby granted, free of charge")
            || entry.text.contains("Apache License"),
          "\(entry.package) has no recognisable licence text"
        )
      }
    }
  }

  @MainActor
  @Suite("Licence screens render for review", .serialized)
  struct LicencesSnapshotTests {
    @Test func listAndGRDBNotice() async throws {
      let tall = CGSize(width: 402, height: 1400)
      try await Snapshot.capture("licences-dark", size: tall) {
        LicencesScreen()
      }
      try await Snapshot.capture("licences-light", size: tall, style: .light) {
        LicencesScreen()
      }
      try await Snapshot.capture("licence-grdb-dark", size: tall) {
        NavigationStack {
          LicenceDetailScreen(entry: Licences.all[1])
        }
      }
    }
  }
#endif
