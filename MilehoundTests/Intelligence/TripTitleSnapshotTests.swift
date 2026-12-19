import SnapshotTesting
import SwiftData
import SwiftUI
import XCTest
@testable import Milehound

/// Trip rows with rule, model, and user titles. Every row keeps one title line and one route
/// line, so a title written later never changes the row height.
@MainActor
final class TripTitleSnapshotTests: XCTestCase {
    private var container: ModelContainer!
    private var places: [SavedPlace] = []

    override func setUp() async throws {
        try await super.setUp()
        container = try ModelContainerFactory.makeInMemory()
        let home = SavedPlace(name: "Home", latitude: 41.0, longitude: 29.0, kind: .home, isPrivacyZone: true)
        let work = SavedPlace(name: "Office", latitude: 41.05, longitude: 29.05, kind: .work)
        container.mainContext.insert(home)
        container.mainContext.insert(work)
        places = [home, work]
    }

    override func tearDown() async throws {
        container = nil
        places = []
        try await super.tearDown()
    }

    /// Wednesday 16 Dec 2026, 08:00 local time of the simulator's calendar.
    private func trip(
        hour: Int,
        start: (Double, Double),
        end: (Double, Double),
        startName: String,
        endName: String,
        label: String? = nil,
        origin: TripLabelOrigin? = nil
    ) -> Trip {
        let started = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: hour))!
        let trip = Trip(
            startedAt: started,
            endedAt: started.addingTimeInterval(1_800),
            distanceMeters: 12_400,
            estimatedFuelCost: 60,
            startPlaceName: startName,
            endPlaceName: endName
        )
        trip.startLatitude = start.0
        trip.startLongitude = start.1
        trip.endLatitude = end.0
        trip.endLongitude = end.1
        trip.label = label
        trip.labelOriginRaw = origin?.raw
        container.mainContext.insert(trip)
        return trip
    }

    private var rows: [Trip] {
        [
            trip(hour: 8, start: (41.0, 29.0), end: (41.05, 29.05), startName: "Home", endName: "Office"),
            trip(hour: 19, start: (41.3, 29.7), end: (41.4, 29.9), startName: "Moda Sahili", endName: "Bağdat Caddesi Kuzey Girişi",
                 label: "Sahilde akşam yürüyüşü", origin: .model(language: IntelligenceFacts.currentLanguageCode, fingerprint: "f")),
            trip(hour: 10, start: (41.3, 29.7), end: (41.4, 29.9), startName: "Okul", endName: "Spor Salonu",
                 label: "Çocukları okuldan alıp yüzme kursuna bırakma turu", origin: .user),
        ]
    }

    private func list(_ trips: [Trip]) -> some View {
        let places = places
        return VStack(spacing: 10) {
            ForEach(trips, id: \.id) { trip in
                TripRowView(trip: trip, places: places)
                    .padding(.horizontal, 12)
                    .glassCard(contentInset: 0)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .modelContainer(container)
    }

    private func rowWidth(_ posture: MilehoundPosture) -> CGFloat {
        posture.layout.layoutClass == .duoOpen ? (posture.size.width - GlassTokens.hingeGutter) / 2 : min(posture.size.width, 520)
    }

    func testRowTitlesAcrossPostures() {
        let trips = rows
        MilehoundSnapshotMatrix.assert(
            postures: MilehoundPosture.representative + [.iPhoneWideLandscape, .padNarrowSplit],
            height: 330,
            widthForPosture: rowWidth
        ) {
            self.list(trips)
        }
    }

    func testRowTitlesTurkishAndLargeText() {
        let saved = AppLanguageStore.shared.language
        AppLanguageStore.shared.select(.tr)
        defer { if AppLanguageStore.shared.language != saved { AppLanguageStore.shared.select(saved) } }
        let trips = rows
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE, .padNarrowSplit], locale: Locale(identifier: "tr_TR"), height: 330, widthForPosture: rowWidth) {
            self.list(trips)
        }
        MilehoundSnapshotMatrix.assert(postures: [.iPhoneSE], dynamicType: .accessibility3, locale: Locale(identifier: "tr_TR"), height: 360, widthForPosture: rowWidth, named: "ax3-") {
            self.list(trips)
        }
    }

    func testRowHeightIsTheSameForEveryTitleKind() {
        let places = places
        let container = container!
        let heights = rows.map { trip -> CGFloat in
            let host = UIHostingController(rootView: TripRowView(trip: trip, places: places).modelContainer(container))
            return host.sizeThatFits(in: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height
        }
        XCTAssertEqual(Set(heights).count, 1, "Row heights differ by title: \(heights)")
    }
}
