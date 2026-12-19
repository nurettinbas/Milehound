import AppIntents
import XCTest
@testable import Milehound

final class QueryIntentMappingTests: XCTestCase {
    func testExpenseQuestionsCoverEveryExpenseTopicOnce() {
        let topics = ExpenseQuestion.allCases.map(\.topic)
        XCTAssertEqual(topics.count, 12)
        XCTAssertEqual(Set(topics), Set(MilehoundQueryTopic.expenseTopics))
    }

    func testIntentPeriodMapsOneToOne() {
        XCTAssertEqual(IntentPeriod.allCases.map(\.queryPeriod), MilehoundQueryPeriod.allCases)
    }

    func testIntentCategoriesAreStoredCategories() {
        for category in IntentExpenseCategory.allCases {
            XCTAssertNotNil(VehicleExpenseCategory(rawValue: category.rawValue), category.rawValue)
        }
    }

    func testDataIntentsRequireAuthentication() {
        XCTAssertEqual(PeriodSummaryIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(ExpenseQueryIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(NextServiceIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(FuelRangeIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(LastTripIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertFalse(PeriodSummaryIntent.openAppWhenRun)
        XCTAssertFalse(ExpenseQueryIntent.openAppWhenRun)
    }

    func testIntentStringsAreLocalized() {
        let keys = [
            "intent.period_summary.title", "intent.expense_query.title", "intent.next_service.title",
            "intent.fuel_range.title", "intent.last_trip.title", "intent.open_trip.title", "intent.open_vehicle.title",
            "intent.open_trip.description", "intent.open_vehicle.description", "intent.locked",
        ] + ["total", "by_category", "category_share", "fuel", "cost_per_km", "compare", "top_category",
             "forecast", "by_vehicle", "monthly_average", "installments", "last_fill_up"].map { "intent.expense.\($0)" }
        for key in keys {
            XCTAssertNotEqual(L10n.string(key), key, key)
        }
    }

    func testStartTripIntentCarriesDonatedVehicle() {
        let entity = VehicleEntity(id: UUID(), name: "Clio")
        let intent = StartTripRecordingIntent(vehicle: entity)
        XCTAssertEqual(intent.vehicle.id, entity.id)
    }
}
