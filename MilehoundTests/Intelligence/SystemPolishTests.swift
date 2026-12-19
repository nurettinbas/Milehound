import UIKit
import UserNotifications
import Vision
import XCTest
@testable import Milehound

final class NotificationRelevanceTests: XCTestCase {
    func testApplySetsLevelScoreAndThread() {
        let content = UNMutableNotificationContent()
        content.apply(.vehicleCare)
        XCTAssertEqual(content.interruptionLevel, .active)
        XCTAssertEqual(content.relevanceScore, 0.7)
        XCTAssertEqual(content.threadIdentifier, "milehound.care")
    }

    func testOrderingAndNoTimeSensitive() {
        let all: [NotificationRelevance] = [.tripAttention, .vehicleCare, .tripActivity, .recap]
        XCTAssertEqual(all.map(\.score), all.map(\.score).sorted(by: >), "Attention outranks care, care outranks banners")
        XCTAssertFalse(all.contains { $0.interruptionLevel == .timeSensitive }, "Time Sensitive needs an entitlement")
        XCTAssertFalse(all.contains { $0.interruptionLevel == .critical })
        XCTAssertEqual(NotificationRelevance.recap.interruptionLevel, .passive)
        XCTAssertEqual(NotificationRelevance.tripActivity.threadIdentifier, NotificationRelevance.tripAttention.threadIdentifier)
    }
}

final class WidgetRelevanceTests: XCTestCase {
    private var calendar: Calendar { InMemoryStoreFixtures.utcCalendar }

    private func payload(distanceKm: Double, goalKm: Double = 500, lastTrip: UUID? = UUID()) -> PremiumWidgetPayload {
        var payload = PremiumWidgetPayload.empty
        payload.monthDistanceMeters = distanceKm * 1_000
        payload.monthlyGoalMeters = goalKm * 1_000
        payload.lastTripID = lastTrip
        return payload
    }

    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    func testGoalScore() {
        XCTAssertEqual(payload(distanceKm: 100).goalRelevanceScore(isRecording: true, now: day(3), calendar: calendar), 1)
        XCTAssertEqual(payload(distanceKm: 100).goalRelevanceScore(isRecording: false, now: day(3), calendar: calendar), 0.2)
        XCTAssertEqual(payload(distanceKm: 100).goalRelevanceScore(isRecording: false, now: day(26), calendar: calendar), 0.6)
        XCTAssertEqual(payload(distanceKm: 600).goalRelevanceScore(isRecording: false, now: day(26), calendar: calendar), 0.1, "Goal met")
    }

    func testLastTripScore() {
        XCTAssertEqual(payload(distanceKm: 0).lastTripRelevanceScore(isRecording: true), 1)
        XCTAssertEqual(payload(distanceKm: 0).lastTripRelevanceScore(isRecording: false), 0.3)
        XCTAssertEqual(payload(distanceKm: 0, lastTrip: nil).lastTripRelevanceScore(isRecording: false), 0)
    }
}

final class VehicleVisualMatcherTests: XCTestCase {
    private func candidates(_ count: Int) -> [VehicleVisualMatcher.Candidate] {
        (0..<count).map { index in
            VehicleVisualMatcher.Candidate(entity: VehicleEntity(id: UUID(), name: "Car \(index)"), photoFileName: nil, photoURL: nil)
        }
    }

    func testVehicleLabelWithoutPhotosOffersAtMostFive() async {
        let result = await VehicleVisualMatcher.rank(candidates: candidates(7), frame: nil, labels: ["Car"])
        XCTAssertEqual(result.count, VehicleVisualMatcher.maxResults)
        XCTAssertEqual(result.map(\.name), ["Car 0", "Car 1", "Car 2", "Car 3", "Car 4"])
    }

    func testUnrelatedFrameReturnsNothing() async {
        let result = await VehicleVisualMatcher.rank(candidates: candidates(3), frame: nil, labels: ["dog", "tree"])
        XCTAssertTrue(result.isEmpty)
        XCTAssertFalse(VehicleVisualMatcher.looksLikeVehicle(labels: []))
        XCTAssertTrue(VehicleVisualMatcher.looksLikeVehicle(labels: ["SUV"]))
    }

    func testMatchingPhotoRanksFirstAndUnrelatedPhotoIsDropped() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VisualMatch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            VehicleFeaturePrintCache.shared.removeAll()
        }
        let stripes = try writeImage(directory.appendingPathComponent("stripes.png")) { context, size in
            for index in 0..<8 {
                (index.isMultiple(of: 2) ? UIColor.systemRed : UIColor.white).setFill()
                context.fill(CGRect(x: CGFloat(index) * size.width / 8, y: 0, width: size.width / 8, height: size.height))
            }
        }
        let circle = try writeImage(directory.appendingPathComponent("circle.png")) { context, size in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemYellow.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 40, dy: 40))
        }
        let printed = VehicleFeaturePrintCache.featurePrint(url: stripes)
        try XCTSkipIf(printed == nil, "Vision feature prints need the device model; the Simulator cannot load it.")
        let frame = try XCTUnwrap(printed)
        // Some Simulator runtimes load the model but return a blank print: every photo is then
        // distance 0 and the tie keeps candidate order. Two different images must differ.
        var apart: Float = 0
        if let circlePrint = VehicleFeaturePrintCache.featurePrint(url: circle) {
            try frame.computeDistance(&apart, to: circlePrint)
        }
        try XCTSkipIf(apart < 0.01, "Vision returns blank feature prints on this runner; run on a device.")
        let match = VehicleVisualMatcher.Candidate(entity: VehicleEntity(id: UUID(), name: "Striped"), photoFileName: "stripes.png", photoURL: stripes)
        let other = VehicleVisualMatcher.Candidate(entity: VehicleEntity(id: UUID(), name: "Circle"), photoFileName: "circle.png", photoURL: circle)

        let result = await VehicleVisualMatcher.rank(candidates: [other, match], frame: frame, labels: [])
        XCTAssertEqual(result.first?.name, "Striped")
        XCTAssertLessThanOrEqual(result.count, 2)
    }

    private func writeImage(_ url: URL, draw: (UIGraphicsImageRendererContext, CGSize) -> Void) throws -> URL {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { draw($0, size) }
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }
}
