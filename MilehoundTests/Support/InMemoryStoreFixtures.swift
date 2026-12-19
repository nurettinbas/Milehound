import Foundation
import SwiftData
@testable import Milehound

/// In-memory stores for the fuel, expense, and assistant tests. Records come from the same
/// `IntelligenceFixtures` the UI test seeds use, so unit and end-to-end tests agree.
@MainActor
enum InMemoryStoreFixtures {
    /// Fixed "now" so month boundaries never move under a test: 18 Dec 2026, 12:00 UTC.
    nonisolated static let now = Date(timeIntervalSince1970: 1_797_595_200)

    nonisolated static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func empty() throws -> ModelContainer {
        try ModelContainerFactory.makeInMemory()
    }

    static func fillUps(now: Date = now) throws -> (ModelContainer, VehicleProfile) {
        let container = try empty()
        let vehicle = IntelligenceFixtures.insertFillUpScenario(in: container.mainContext, now: now)
        try container.mainContext.save()
        return (container, vehicle)
    }

    static func expenses(now: Date = now) throws -> (ModelContainer, VehicleProfile) {
        let container = try empty()
        let vehicle = IntelligenceFixtures.insertExpenseScenario(in: container.mainContext, now: now, calendar: utcCalendar)
        try container.mainContext.save()
        return (container, vehicle)
    }
}

/// Receipt text and QR payloads seen on Turkish fuel receipts, anonymised.
enum ReceiptFixtures {
    /// Pump cash register QR: VKN, date, receipt number, fuel, quantity.
    static let pumpQR = "1234567890 18.12.2026 0042 KURSUNSUZ95 40,25"
    static let pumpQRAtSeparated = "1234567890@18.12.2026@0042@MOTORIN@52,10"
    /// e-Archive QR JSON with a matching base + VAT.
    static let eArchiveQR = #"{"vkntckn":"1234567890","tarih":"2026-12-18","parabirimi":"TRY","matrah":"1413.78","hesaplanankdv":"282.76","odenecek":"1696.54"}"#
    /// e-Archive QR whose base + VAT does not add up; must be rejected.
    static let eArchiveQRMismatch = #"{"vkntckn":"1234567890","matrah":"1000.00","hesaplanankdv":"200.00","odenecek":"1696.54"}"#

    static let textLines = [
        "AKARYAKIT ISTASYONU",
        "KURSUNSUZ 95",
        "40,25 LT X 42,15",
        "TOPLAM *1.696,54",
        "KDV %20 *282,76",
    ]

    static let englishTextLines = [
        "FUEL STATION",
        "UNLEADED",
        "Volume 40.25 L",
        "Price 42.15 /L",
        "TOTAL 1,696.54",
    ]
}
