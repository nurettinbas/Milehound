import CoreGraphics
import XCTest
@testable import Milehound

final class TripDetailPanelDetentLayoutTests: XCTestCase {
    /// Window height, status band and where the navigation bar ends on screen.
    /// The card's container is laid out under the bar (measured on iOS 26:
    /// container minY 116 on a 874 pt iPhone 17 Pro).
    private struct Device {
        let name: String
        let windowHeight: CGFloat
        let statusBand: CGFloat
        let barBottom: CGFloat
    }

    private let devices: [Device] = [
        Device(name: "iPhone SE portrait", windowHeight: 667, statusBand: 20, barBottom: 74),
        Device(name: "iPhone 17 Pro portrait (iOS 26 bar)", windowHeight: 874, statusBand: 62, barBottom: 116),
        Device(name: "iPhone 17 Pro Max portrait", windowHeight: 956, statusBand: 62, barBottom: 116),
        Device(name: "notch iPhone portrait (44 pt bar)", windowHeight: 844, statusBand: 47, barBottom: 91),
        Device(name: "iPhone SE landscape (compact bar)", windowHeight: 375, statusBand: 0, barBottom: 32),
        Device(name: "upright Duo", windowHeight: 1600, statusBand: 32, barBottom: 86),
    ]

    private func detents(for device: Device) -> (rest: CGFloat, full: CGFloat, barBottom: CGFloat, container: CGFloat) {
        let barBottom = TripDetailPanelDetentLayout.barBottom(
            containerMinY: device.barBottom,
            windowSafeTop: device.statusBand
        )
        XCTAssertEqual(barBottom, device.barBottom, device.name)
        let container = device.windowHeight - device.barBottom
        let rest = TripDetailPanelDetentLayout.restHeight(containerHeight: container)
        let full = TripDetailPanelDetentLayout.fullHeight(
            containerHeight: container,
            containerMaxY: device.windowHeight,
            barBottom: barBottom
        )
        return (rest, full, barBottom, container)
    }

    func testRestKeepsTheHistoricFraction() {
        XCTAssertEqual(TripDetailPanelDetentLayout.restHeight(containerHeight: 800), 800 * 0.52, accuracy: 0.001)
        XCTAssertEqual(TripDetailPanelDetentLayout.restHeight(containerHeight: 0), 0)
    }

    func testFullStopsUnderTheNavigationBarOnEveryDevice() {
        for device in devices {
            let d = detents(for: device)
            let cardTop = device.windowHeight - d.full
            XCTAssertGreaterThanOrEqual(
                cardTop,
                d.barBottom + TripDetailPanelDetentLayout.barGap - 0.001,
                "\(device.name): full card covers the bar"
            )
            XCTAssertLessThanOrEqual(d.full, d.container, "\(device.name): taller than its container")
            XCTAssertTrue(
                TripDetailPanelDetentLayout.supportsFull(rest: d.rest, full: d.full),
                "\(device.name): no room for a full detent"
            )
            XCTAssertGreaterThan(d.full, d.rest, device.name)
        }
    }

    func testBarBottomFallsBackToTheStatusBand() {
        typealias L = TripDetailPanelDetentLayout
        XCTAssertEqual(L.barBottom(containerMinY: 116, windowSafeTop: 62), 116)
        // A container drawn from the window top still keeps clear of the status band.
        XCTAssertEqual(L.barBottom(containerMinY: 0, windowSafeTop: 62), 62)
        XCTAssertEqual(L.barBottom(containerMinY: -10, windowSafeTop: -1), 0)
    }

    func testFullNeverDropsBelowRest() {
        // A window so short the bar leaves less than the rest height.
        let full = TripDetailPanelDetentLayout.fullHeight(containerHeight: 200, containerMaxY: 200, barBottom: 150)
        XCTAssertEqual(full, 200 * 0.52, accuracy: 0.001)
        XCTAssertFalse(TripDetailPanelDetentLayout.supportsFull(rest: 200 * 0.52, full: full))
    }

    func testWithoutRoomTheCardStaysAtRest() {
        let rest: CGFloat = 300
        let full: CGFloat = 320
        XCTAssertEqual(TripDetailPanelDetentLayout.height(for: .full, rest: rest, full: full), rest)
        XCTAssertEqual(TripDetailPanelDetentLayout.draggedHeight(detent: .rest, translation: -200, rest: rest, full: full), rest)
        XCTAssertEqual(
            TripDetailPanelDetentLayout.snappedDetent(predictedTranslation: -900, from: .rest, rest: rest, full: full),
            .rest
        )
    }

    func testDragFollowsTheFingerWithinARubberBand() {
        let rest: CGFloat = 400
        let full: CGFloat = 760
        XCTAssertEqual(TripDetailPanelDetentLayout.draggedHeight(detent: .rest, translation: -100, rest: rest, full: full), 500)
        XCTAssertEqual(TripDetailPanelDetentLayout.draggedHeight(detent: .full, translation: 60, rest: rest, full: full), 700)
        XCTAssertEqual(
            TripDetailPanelDetentLayout.draggedHeight(detent: .full, translation: -500, rest: rest, full: full),
            full + TripDetailPanelDetentLayout.rubberBand
        )
        XCTAssertEqual(
            TripDetailPanelDetentLayout.draggedHeight(detent: .rest, translation: 500, rest: rest, full: full),
            rest - TripDetailPanelDetentLayout.rubberBand
        )
    }

    func testSnapUsesFlickThenMidpoint() {
        let rest: CGFloat = 400
        let full: CGFloat = 760
        typealias L = TripDetailPanelDetentLayout
        XCTAssertEqual(L.snappedDetent(predictedTranslation: -260, from: .rest, rest: rest, full: full), .full)
        XCTAssertEqual(L.snappedDetent(predictedTranslation: 260, from: .full, rest: rest, full: full), .rest)
        // Past the midpoint (580) without a flick.
        XCTAssertEqual(L.snappedDetent(predictedTranslation: -200, from: .rest, rest: rest, full: full), .full)
        XCTAssertEqual(L.snappedDetent(predictedTranslation: -100, from: .rest, rest: rest, full: full), .rest)
        XCTAssertEqual(L.snappedDetent(predictedTranslation: 100, from: .full, rest: rest, full: full), .full)
        XCTAssertEqual(L.snappedDetent(predictedTranslation: 200, from: .full, rest: rest, full: full), .rest)
    }

    func testKeyboardGrowsARestingCardButNeverShrinksAFullOne() {
        let container: CGFloat = 800
        let mapPeek: CGFloat = 130
        let rest = TripDetailPanelDetentLayout.restHeight(containerHeight: container)
        let editing = TripDetailKeyboardLayout.panelHeight(containerHeight: container, isEditing: true, mapPeek: mapPeek)
        typealias L = TripDetailPanelDetentLayout

        XCTAssertEqual(L.panelHeight(detentHeight: rest, containerHeight: container, isEditing: false, mapPeek: mapPeek), rest)
        XCTAssertEqual(L.panelHeight(detentHeight: rest, containerHeight: container, isEditing: true, mapPeek: mapPeek), editing)

        let full: CGFloat = 760
        XCTAssertEqual(L.panelHeight(detentHeight: full, containerHeight: container, isEditing: true, mapPeek: mapPeek), full)
    }

    // MARK: - Which layouts offer the detents

    func testDetentsOnlyWhereTheCardRestsOnAFullScreenMap() {
        let phone = MilehoundLayoutResolver.snapshot(
            horizontal: .compact, vertical: .regular, size: CGSize(width: 402, height: 874), idiom: .phone
        )
        XCTAssertEqual(phone.tripDetailStyle, .overlay)
        XCTAssertTrue(phone.tripDetailSupportsPanelDetents)

        let narrowLandscape = MilehoundLayoutResolver.snapshot(
            horizontal: .compact, vertical: .compact, size: CGSize(width: 667, height: 375), idiom: .phone
        )
        XCTAssertEqual(narrowLandscape.layoutClass, .phoneLandscape)
        XCTAssertEqual(narrowLandscape.tripDetailStyle, .floatingPanel)
        XCTAssertTrue(narrowLandscape.tripDetailSupportsPanelDetents)

        let phoneBook = MilehoundLayoutResolver.snapshot(
            horizontal: .compact, vertical: .compact, size: CGSize(width: 874, height: 402), idiom: .phone
        )
        XCTAssertEqual(phoneBook.tripDetailStyle, .split)
        XCTAssertFalse(phoneBook.tripDetailSupportsPanelDetents)

        let uprightDuo = MilehoundLayoutResolver.snapshot(
            horizontal: .compact, vertical: .regular, size: CGSize(width: 402, height: 1600), idiom: .phone
        )
        XCTAssertEqual(uprightDuo.layoutClass, .duoOpen)
        XCTAssertEqual(uprightDuo.tripDetailStyle, .overlay)
        XCTAssertTrue(uprightDuo.tripDetailSupportsPanelDetents)

        let openDuo = MilehoundLayoutResolver.snapshot(
            horizontal: .compact, vertical: .regular, size: CGSize(width: 1600, height: 402), idiom: .phone
        )
        XCTAssertEqual(openDuo.tripDetailStyle, .split)
        XCTAssertFalse(openDuo.tripDetailSupportsPanelDetents)

        let padPortrait = MilehoundLayoutResolver.snapshot(
            horizontal: .regular, vertical: .regular, size: CGSize(width: 820, height: 1180), idiom: .pad
        )
        XCTAssertEqual(padPortrait.tripDetailStyle, .stacked)
        XCTAssertFalse(padPortrait.tripDetailSupportsPanelDetents)

        let padLandscape = MilehoundLayoutResolver.snapshot(
            horizontal: .regular, vertical: .regular, size: CGSize(width: 1180, height: 820), idiom: .pad
        )
        XCTAssertEqual(padLandscape.tripDetailStyle, .floatingPanel)
        XCTAssertFalse(padLandscape.tripDetailSupportsPanelDetents)
    }
}
