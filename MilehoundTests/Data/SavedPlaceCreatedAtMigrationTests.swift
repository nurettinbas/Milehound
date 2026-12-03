import SwiftData
import XCTest
@testable import Milehound

@MainActor
final class SavedPlaceCreatedAtMigrationTests: XCTestCase {
    func testV24DiskStoreOpensUnderV25AndKeepsPlacesAndTrips() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SavedPlaceV25-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Milehound.store")
        let legacyID = UUID(uuidString: "AAAAAAAA-0000-4000-8000-0000000000A1")!
        let datedID = UUID(uuidString: "AAAAAAAA-0000-4000-8000-0000000000A2")!
        let added = Date(timeIntervalSince1970: 1_700_000_000)
        let started = Date(timeIntervalSince1970: 1_700_000_100)

        do {
            let container = try ModelContainer(
                for: Schema(versionedSchema: MilehoundSchemaV24.self),
                configurations: ModelConfiguration(url: storeURL)
            )
            let context = container.mainContext
            context.insert(SavedPlace(
                id: legacyID,
                name: "Kept Home",
                latitude: 41.01,
                longitude: 29.02,
                radiusMeters: 250,
                kind: .home,
                isPrivacyZone: true,
                createdAt: nil
            ))
            context.insert(SavedPlace(
                id: datedID,
                name: "Kept Office",
                latitude: 41.04,
                longitude: 29.01,
                kind: .work,
                createdAt: added
            ))
            context.insert(Trip(
                startedAt: started,
                endedAt: started.addingTimeInterval(600),
                distanceMeters: 4_200
            ))
            try context.save()
        }

        let reopened = try ModelContainer(
            for: Schema(versionedSchema: MilehoundSchemaV25.self),
            configurations: ModelConfiguration(url: storeURL)
        )
        let context = reopened.mainContext
        let places = try context.fetch(FetchDescriptor<SavedPlace>(sortBy: [SortDescriptor(\.name)]))
        XCTAssertEqual(places.map(\.name), ["Kept Home", "Kept Office"])
        let home = try XCTUnwrap(places.first { $0.id == legacyID })
        XCTAssertNil(home.createdAt)
        XCTAssertEqual(home.latitude, 41.01)
        XCTAssertEqual(home.longitude, 29.02)
        XCTAssertEqual(home.radiusMeters, 250)
        XCTAssertEqual(home.kind, .home)
        XCTAssertTrue(home.isPrivacyZone)
        let office = try XCTUnwrap(places.first { $0.id == datedID })
        XCTAssertEqual(office.createdAt, added)
        XCTAssertEqual(office.kind, .work)
        let trips = try context.fetch(FetchDescriptor<Trip>())
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips.first?.distanceMeters, 4_200)
        XCTAssertEqual(trips.first?.startedAt, started)
    }
}
