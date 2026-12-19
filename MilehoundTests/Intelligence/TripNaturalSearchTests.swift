import XCTest
@testable import Milehound

final class TripNaturalSearchTests: XCTestCase {
    private let now = InMemoryStoreFixtures.now
    private var calendar: Calendar {
        var calendar = InMemoryStoreFixtures.utcCalendar
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testRelativePhrasesInBothLanguages() {
        let table: [(String, DateInterval)] = [
            ("bugün", DateInterval(start: date(2026, 12, 18), end: date(2026, 12, 19))),
            ("dün", DateInterval(start: date(2026, 12, 17), end: date(2026, 12, 18))),
            ("yesterday", DateInterval(start: date(2026, 12, 17), end: date(2026, 12, 18))),
            ("bu hafta", DateInterval(start: date(2026, 12, 14), end: date(2026, 12, 21))),
            ("last week", DateInterval(start: date(2026, 12, 7), end: date(2026, 12, 14))),
            ("geçen ay", DateInterval(start: date(2026, 11, 1), end: date(2026, 12, 1))),
            ("this month", DateInterval(start: date(2026, 12, 1), end: date(2027, 1, 1))),
            ("geçen yıl", DateInterval(start: date(2025, 1, 1), end: date(2026, 1, 1))),
        ]
        for (text, interval) in table {
            let search = TripNaturalSearch.parse(text, now: now, calendar: calendar)
            XCTAssertEqual(search.interval, interval, text)
            XCTAssertEqual(search.remainder, "", text)
        }
    }

    func testMonthNamePicksMostRecentOccurrence() {
        XCTAssertEqual(TripNaturalSearch.parse("Mart", now: now, calendar: calendar).interval?.start, date(2026, 3, 1))
        XCTAssertEqual(TripNaturalSearch.parse("december", now: now, calendar: calendar).interval?.start, date(2026, 12, 1))
        let january = calendar.date(from: DateComponents(year: 2027, month: 1, day: 10))!
        XCTAssertEqual(TripNaturalSearch.parse("aralık", now: january, calendar: calendar).interval?.start, date(2026, 12, 1), "December has not come yet in January")
    }

    func testRemainderKeepsOtherWords() {
        let search = TripNaturalSearch.parse("geçen hafta Ankara", now: now, calendar: calendar)
        XCTAssertEqual(search.remainder, "ankara")
        XCTAssertTrue(search.isActive)
        let month = TripNaturalSearch.parse("İzmir mart", now: now, calendar: calendar)
        XCTAssertEqual(month.remainder, "izmir")
    }

    func testPhraseMustBeWholeWords() {
        XCTAssertFalse(TripNaturalSearch.parse("dunya", now: now, calendar: calendar).isActive)
        XCTAssertFalse(TripNaturalSearch.parse("mayıslar", now: now, calendar: calendar).isActive)
        XCTAssertEqual(TripNaturalSearch.parse("", now: now, calendar: calendar), .none)
        XCTAssertEqual(TripNaturalSearch.parse("Ankara", now: now, calendar: calendar), .none)
    }

    func testMatchesNeedsIntervalAndText() {
        let search = TripNaturalSearch.parse("dün Ankara", now: now, calendar: calendar)
        let yesterday = date(2026, 12, 17).addingTimeInterval(3_600)
        XCTAssertTrue(search.matches(startedAt: yesterday) { true })
        XCTAssertFalse(search.matches(startedAt: yesterday) { false })
        XCTAssertFalse(search.matches(startedAt: now) { true })

        let bare = TripNaturalSearch.parse("dün", now: now, calendar: calendar)
        XCTAssertTrue(bare.matches(startedAt: yesterday) { false }, "No text left means every trip that day")
        XCTAssertFalse(TripNaturalSearch.none.matches(startedAt: yesterday) { true })
    }
}
