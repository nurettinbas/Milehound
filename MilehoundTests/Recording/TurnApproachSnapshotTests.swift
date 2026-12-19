import CoreLocation
import SnapshotTesting
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

/// The approach card and the turn moment on every phone, Duo shell, and iPad the live map runs on.
///
/// Card slots follow `LiveFollowMapView.destinationCard`. The HUD block is a stand-in of the HUD's
/// height; on device the budget comes from the measured HUD. Each cell also checks, with the card's
/// real fitted height, that the expanded card stops above the HUD.
@MainActor
final class TurnApproachSnapshotTests: XCTestCase {
    private var savedTimeZone: TimeZone?

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        savedTimeZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "UTC")!
    }

    override func tearDown() {
        if let savedTimeZone {
            NSTimeZone.default = savedTimeZone
        }
        super.tearDown()
    }

    // MARK: Devices

    private enum Slot {
        /// Upright phone, iPad pane, book pane: leading 64, trailing 76.
        case standard
        /// Any landscape phone and the closed cover sideways: 59.5% of the width, trailing.
        case landscape
        /// Closed cover upright: 81% of the gap between Back and the camera, centred.
        case coverPortrait
        /// Open Duo upright: 59.5% of the width under the fold header, leading.
        case foldUpright
    }

    private struct Device {
        var name: String
        var size: CGSize
        var safe: UIEdgeInsets
        var slot: Slot
        var isPad = false
        /// The hinge band inside the map, when the map spans it.
        var hinge: CGRect?
    }

    private let devices: [Device] = [
        Device(name: "se", size: CGSize(width: 375, height: 667), safe: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0), slot: .standard),
        Device(name: "se-landscape", size: CGSize(width: 667, height: 375), safe: .zero, slot: .landscape),
        Device(name: "mini", size: CGSize(width: 375, height: 812), safe: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0), slot: .standard),
        Device(name: "11", size: CGSize(width: 414, height: 896), safe: UIEdgeInsets(top: 48, left: 0, bottom: 34, right: 0), slot: .standard),
        Device(name: "15", size: CGSize(width: 393, height: 852), safe: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0), slot: .standard),
        Device(name: "15-landscape", size: CGSize(width: 852, height: 393), safe: UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59), slot: .landscape),
        Device(name: "16pro", size: CGSize(width: 402, height: 874), safe: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), slot: .standard),
        Device(name: "15promax", size: CGSize(width: 430, height: 932), safe: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0), slot: .standard),
        Device(name: "17promax", size: CGSize(width: 440, height: 956), safe: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), slot: .standard),
        Device(name: "17promax-landscape", size: CGSize(width: 956, height: 440), safe: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), slot: .landscape),
        Device(name: "duo-closed-portrait", size: CGSize(width: 402, height: 680), safe: UIEdgeInsets(top: 32, left: 0, bottom: 20, right: 0), slot: .coverPortrait),
        Device(name: "duo-closed-landscape", size: CGSize(width: 680, height: 402), safe: UIEdgeInsets(top: 0, left: 0, bottom: 16, right: 40), slot: .landscape),
        Device(
            name: "duo-open-portrait", size: CGSize(width: 680, height: 1100),
            safe: UIEdgeInsets(top: 32, left: 0, bottom: 20, right: 0), slot: .foldUpright,
            hinge: CGRect(x: 0, y: 538, width: 680, height: 24)
        ),
        Device(name: "duo-open-book-pane", size: CGSize(width: 788, height: 1100), safe: UIEdgeInsets(top: 32, left: 0, bottom: 20, right: 0), slot: .standard),
        Device(name: "pad-mini", size: CGSize(width: 744, height: 1133), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0), slot: .standard, isPad: true),
        Device(name: "pad-pro-split", size: CGSize(width: 678, height: 1376), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0), slot: .standard, isPad: true),
        Device(name: "pad-pro-landscape", size: CGSize(width: 1376, height: 1032), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0), slot: .standard, isPad: true),
        Device(name: "pad-slide-over", size: CGSize(width: 320, height: 1000), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0), slot: .standard, isPad: true),
    ]

    private struct Placement {
        var card: CGRect
        var hud: CGRect
    }

    /// Card slot from `destinationCard`, HUD block from the HUD's resting height.
    private func placement(for device: Device) -> Placement {
        let w = device.size.width
        let h = device.size.height
        let landscape = device.slot == .landscape
        let hudHeight: CGFloat = landscape ? 118 : 150
        let hudBottom = landscape ? 10 + 6 : max(device.safe.bottom, 12) + 6
        let hud = CGRect(x: 0, y: h - hudBottom - hudHeight, width: w, height: hudHeight)
        let card: CGRect
        switch device.slot {
        case .standard:
            card = CGRect(x: 64, y: device.safe.top + 8, width: max(0, w - 64 - 76), height: 0)
        case .landscape:
            let width = max(0, w - 24) * 0.85 * 0.70
            let top = device.safe.left >= 44 ? max(device.safe.top, 32) : max(device.safe.top, 22)
            card = CGRect(x: w - 12 - width, y: top, width: width, height: 0)
        case .coverPortrait:
            let slot = max(0, w - 64 - 92)
            let width = slot * 0.81
            card = CGRect(x: 64 + (slot - width) / 2, y: device.safe.top + 8 + 16, width: width, height: 0)
        case .foldUpright:
            card = CGRect(x: 12, y: 80, width: max(0, w - 64 - 76) * 0.70 * 0.85, height: 0)
        }
        return Placement(card: card, hud: hud)
    }

    private func budget(_ placement: Placement, device: Device) -> CGFloat {
        var floor = placement.hud.minY
        if let hinge = device.hinge, hinge.minY > placement.card.minY {
            floor = min(floor, hinge.minY)
        }
        let puck = CGPoint(x: device.size.width / 2, y: device.size.height / 2)
        if placement.card.minX < puck.x, placement.card.maxX > puck.x {
            floor = min(floor, puck.y - RouteCardMetrics.puckClearance)
        }
        return max(0, floor - placement.card.minY - RouteCardMetrics.obstacleGap)
    }

    // MARK: Fixtures

    private func approach(_ phase: TurnApproachState.Phase, slices: Int, distance: Double) -> TurnApproachState {
        var state = TurnApproachState()
        state.phase = phase
        state.slices = slices
        state.fixDistance = distance
        state.expandDistance = 100
        if phase == .turnMoment { state.momentKind = .keep(.right) }
        return state
    }

    /// A fork right, a left turn 120 m after it, then the destination.
    private func store(_ state: TurnApproachState, thenGap: Double = 120) async -> PlannedRouteStore {
        let origin = CLLocationCoordinate2D(latitude: 41, longitude: 29)
        let destination = PlannedRouteDestination(
            id: "place.office",
            name: "Office",
            coordinate: CLLocationCoordinate2D(latitude: 41.01, longitude: 29)
        )
        let route = DrivingRoute(
            coordinates: [origin, destination.coordinate],
            distanceMeters: 12_400,
            expectedTravelTime: 1_080,
            steps: [
                RouteStep(instruction: "", distanceMeters: 0),
                RouteStep(instruction: "Keep right toward O-1 Ring Road", distanceMeters: 80),
                RouteStep(instruction: "Turn left onto Kennedy Cd.", distanceMeters: thenGap),
                RouteStep(instruction: "The destination is on your right", distanceMeters: 12_000),
            ]
        )
        let store = PlannedRouteStore(provider: FixedRouteProvider(route: route), isConnected: { true })
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        store.now = { fixed }
        store.setDestination(destination, origin: origin)
        await store.requestTask?.value
        store.setTurnApproachForPreview(state)
        return store
    }

    /// A median U-turn as MapKit sends it, folded by `ManeuverMerge`, then the destination.
    private func uTurnStore(_ state: TurnApproachState) async -> PlannedRouteStore {
        let origin = CLLocationCoordinate2D(latitude: 41, longitude: 29)
        let destination = PlannedRouteDestination(
            id: "place.office",
            name: "Office",
            coordinate: CLLocationCoordinate2D(latitude: 41.01, longitude: 29)
        )
        let route = DrivingRoute(
            coordinates: [origin, destination.coordinate],
            distanceMeters: 12_400,
            expectedTravelTime: 1_080,
            steps: ManeuverMerge.mergingUTurns([
                RouteStep(instruction: "", distanceMeters: 0),
                RouteStep(instruction: "Turn left", distanceMeters: 80, turnAngle: -90),
                RouteStep(instruction: "Bear left", distanceMeters: 20, turnAngle: -90),
                RouteStep(instruction: "The destination is on your right", distanceMeters: 12_300),
            ])
        )
        let store = PlannedRouteStore(provider: FixedRouteProvider(route: route), isConnected: { true })
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        store.now = { fixed }
        store.setDestination(destination, origin: origin)
        await store.requestTask?.value
        store.setTurnApproachForPreview(state)
        return store
    }

    // MARK: Tests

    /// The folded U-turn on phones and every Duo posture: one U glyph, the action as the headline,
    /// no repeated sentence, no "Then" chip; the moment glyph clears the card, HUD, and hinge.
    func testUTurnCardAcrossPhoneAndDuo() async {
        let names: Set<String> = [
            "se", "15", "15-landscape", "duo-closed-portrait", "duo-closed-landscape",
            "duo-open-portrait", "duo-open-book-pane", "pad-mini",
        ]
        var moment = approach(.turnMoment, slices: 10, distance: 0)
        moment.momentKind = .uTurn(.left)
        let cells: [(String, TurnApproachState, ColorScheme)] = [
            ("uturn-prepare-dark", approach(.prepare, slices: 0, distance: 300), .dark),
            ("uturn-expanded-light", approach(.expanded, slices: 6, distance: 40), .light),
            ("uturn-expanded-dark", approach(.expanded, slices: 6, distance: 40), .dark),
            ("uturn-moment-light", moment, .light),
        ]
        for device in devices where names.contains(device.name) {
            let placement = placement(for: device)
            let room = budget(placement, device: device)
            for (name, state, scheme) in cells {
                let routeStore = await uTurnStore(state)
                XCTAssertEqual(routeStore.upcomingManeuver?.kind, .uTurn(.left))
                XCTAssertNil(routeStore.upcomingManeuver?.then)
                let card = cardView(store: routeStore, width: placement.card.width, budget: room, scheme: scheme)
                let fitted = fittedHeight(card, width: placement.card.width, height: device.size.height)
                if state.isExpanded {
                    XCTAssertLessThanOrEqual(fitted, room + 1, "\(device.name) \(name): card \(fitted) pt tall in a \(room) pt budget")
                }
                let root = composition(device: device, placement: placement, card: card, state: state, cardHeight: fitted, scheme: scheme)
                withSnapshotTesting(record: .missing) {
                    assertHosted(root, size: device.size, scheme: scheme, named: "\(device.name)-\(name)")
                }
            }
        }
    }

    func testApproachCardAcrossDevices() async {
        let cells: [(String, TurnApproachState, ColorScheme)] = [
            ("prepare-light", approach(.prepare, slices: 0, distance: 300), .light),
            ("expanded5-light", approach(.expanded, slices: 5, distance: 50), .light),
            ("expanded9-dark", approach(.expanded, slices: 9, distance: 10), .dark),
            ("moment-dark", approach(.turnMoment, slices: 10, distance: 0), .dark),
        ]
        for device in devices {
            let placement = placement(for: device)
            let room = budget(placement, device: device)
            for (name, state, scheme) in cells {
                let routeStore = await store(state)
                let card = cardView(store: routeStore, width: placement.card.width, budget: room, scheme: scheme)
                // Proposed the whole screen height, as on device: a greedy child would fill it and fail here.
                let fitted = fittedHeight(card, width: placement.card.width, height: device.size.height)
                if state.isExpanded {
                    XCTAssertLessThanOrEqual(
                        fitted, room + 1,
                        "\(device.name) \(name): card \(fitted) pt tall in a \(room) pt budget"
                    )
                }
                let root = composition(device: device, placement: placement, card: card, state: state, cardHeight: fitted, scheme: scheme)
                withSnapshotTesting(record: .missing) {
                    assertHosted(root, size: device.size, scheme: scheme, named: "\(device.name)-\(name)")
                }
            }
        }
    }

    func testApproachCardTextVariants() async {
        let expanded = approach(.expanded, slices: 6, distance: 40)
        let routeStore = await store(expanded)
        let width: CGFloat = 262
        withSnapshotTesting(record: .missing) {
            assertHosted(
                cardCanvas(store: routeStore, width: width, budget: 600, scheme: .light, direction: .rightToLeft),
                size: CGSize(width: width + 32, height: 320), scheme: .light, named: "rtl"
            )
            assertHosted(
                cardCanvas(store: routeStore, width: width, budget: 600, scheme: .dark, typeSize: .accessibility3),
                size: CGSize(width: width + 32, height: 420), scheme: .dark, named: "ax3"
            )
            // The folded card's disc and its ten-slice ring. The interactive plate around it has its own
            // appear shimmer, so the ring is checked on the disc alone.
            for scheme in [ColorScheme.light, .dark] {
                let ink = LiveFollowHUDInk.primary(scheme: scheme, palette: .sky, reduceTransparency: false)
                let disc = HStack(spacing: 18) {
                    ForEach([0, 4, 9, 10], id: \.self) { filled in
                        ZStack {
                            MilehoundTintCapsule().frame(width: 34, height: 34)
                            ManeuverGlyph(kind: .keep(.right), side: 24, ink: .white, roadInk: .white)
                            ApproachSliceRing(filled: filled, side: 41, ink: ink)
                        }
                        .frame(width: 44, height: 44)
                    }
                }
                .padding(16)
                .background(Backdrop(scheme: scheme))
                .environment(\.colorScheme, scheme)
                .environment(\.shellPalette, .sky)
                assertHosted(disc, size: CGSize(width: 290, height: 76), scheme: scheme, named: "collapsed-ring-\(scheme == .dark ? "dark" : "light")")
            }
        }
    }

    /// A left turn 40 m after the fork: the chip is louder and stays up through the moment,
    /// and the moment plate names it under the action.
    func testCloseFollowingTurn() async {
        let width: CGFloat = 262
        let expanded = await store(approach(.expanded, slices: 7, distance: 30), thenGap: 40)
        let moment = await store(approach(.turnMoment, slices: 10, distance: 0), thenGap: 40)
        XCTAssertEqual(expanded.upcomingManeuver?.then?.isClose, true)
        withSnapshotTesting(record: .missing) {
            assertHosted(
                cardCanvas(store: expanded, width: width, budget: 600, scheme: .light),
                size: CGSize(width: width + 32, height: 300), scheme: .light, named: "close-expanded-light"
            )
            assertHosted(
                cardCanvas(store: moment, width: width, budget: 600, scheme: .dark),
                size: CGSize(width: width + 32, height: 300), scheme: .dark, named: "close-moment-card-dark"
            )
            for (side, scheme) in [(CGFloat(240), ColorScheme.dark), (96, .light)] {
                let plate = TurnMomentPlate(
                    kind: .keep(.right),
                    then: moment.upcomingManeuver?.then,
                    side: side,
                    startedAt: Date(timeIntervalSince1970: 0),
                    plate: TurnFillPalette.plate(from: ShellPalette.sky.atmosphere(for: scheme).tint).color
                )
                .padding(16)
                .background(Backdrop(scheme: scheme))
                .environment(\.colorScheme, scheme)
                .environment(\.locale, Locale(identifier: "en_TR"))
                assertHosted(
                    plate, size: CGSize(width: side + 32, height: side + 32), scheme: scheme,
                    named: "close-moment-plate-\(Int(side))"
                )
            }
        }
    }

    func testGlyphSheet() {
        let kinds: [(String, ManeuverKind)] = [
            ("keep R", .keep(.right)), ("keep L", .keep(.left)),
            ("turn R", .turn(.right, .normal)), ("slight L", .turn(.left, .slight)),
            ("sharp R", .turn(.right, .sharp)), ("exit R", .exit(.right)),
            ("merge", .merge(.left)), ("round 2", .roundabout(exit: 2)),
            ("round 4", .roundabout(exit: 4)), ("U L", .uTurn(.left)),
            ("straight", .straight), ("arrive", .arrive),
        ]
        for scheme in [ColorScheme.light, .dark] {
            let tint = TurnFillPalette.plate(from: ShellPalette.sky.atmosphere(for: scheme).tint).color
            let sheet = VStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { column in
                            let item = kinds[row * 4 + column]
                            VStack(spacing: 6) {
                                ManeuverGlyph(kind: item.1, side: 64, ink: .white, roadInk: .white)
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint))
                                ManeuverGlyph(kind: item.1, side: 30, ink: scheme == .dark ? .white : tint)
                                Text(item.0).font(.caption2.weight(.semibold))
                            }
                        }
                    }
                }
            }
            .padding(16)
            .environment(\.locale, Locale(identifier: "tr_TR"))
            withSnapshotTesting(record: .missing) {
                assertHosted(sheet, size: CGSize(width: 420, height: 470), scheme: scheme, named: scheme == .dark ? "dark" : "light")
            }
        }
    }

    // MARK: Builders

    private func cardView(
        store: PlannedRouteStore,
        width: CGFloat,
        budget: CGFloat,
        scheme: ColorScheme,
        collapsed: Bool = false
    ) -> some View {
        LiveFollowRouteCard(
            plannedRoute: store,
            isCollapsed: .constant(collapsed),
            heightBudget: budget,
            widthHint: width,
            action: {}
        )
        .frame(width: width)
        .environment(\.colorScheme, scheme)
        .environment(\.locale, Locale(identifier: "en_TR"))
        .environment(\.shellPalette, .sky)
        .environment(\.glassForcesSolidPlate, true)
    }

    private func cardCanvas(
        store: PlannedRouteStore,
        width: CGFloat,
        budget: CGFloat,
        scheme: ColorScheme,
        direction: LayoutDirection = .leftToRight,
        typeSize: DynamicTypeSize = .large,
        collapsed: Bool = false
    ) -> some View {
        ZStack(alignment: .topLeading) {
            Backdrop(scheme: scheme)
            cardView(store: store, width: width, budget: budget, scheme: scheme, collapsed: collapsed)
                .padding(16)
        }
        .environment(\.layoutDirection, direction)
        .environment(\.dynamicTypeSize, typeSize)
    }

    private func composition(
        device: Device,
        placement: Placement,
        card: some View,
        state: TurnApproachState,
        cardHeight: CGFloat,
        scheme: ColorScheme
    ) -> some View {
        let cardFrame = CGRect(origin: placement.card.origin, size: CGSize(width: placement.card.width, height: cardHeight))
        let puck = CGPoint(x: device.size.width / 2, y: device.size.height / 2)
        let edges = [
            CGRect(x: 0, y: 0, width: device.size.width, height: device.safe.top),
            CGRect(x: 0, y: device.size.height - device.safe.bottom, width: device.size.width, height: device.safe.bottom),
            CGRect(x: 0, y: 0, width: device.safe.left, height: device.size.height),
            CGRect(x: device.size.width - device.safe.right, y: 0, width: device.safe.right, height: device.size.height),
        ].filter { !$0.isEmpty }
        let obstacles = [cardFrame, placement.hud] + (device.hinge.map { [$0] } ?? []) + edges
        let square = state.phase == .turnMoment
            ? TurnMomentLayout.frame(container: device.size, puck: puck, obstacles: obstacles, isPad: device.isPad)
            : nil
        if let square {
            for obstacle in [cardFrame, placement.hud] + (device.hinge.map { [$0] } ?? []) {
                XCTAssertFalse(square.intersects(obstacle), "\(device.name): turn moment overlaps \(obstacle)")
            }
        }
        return ZStack(alignment: .topLeading) {
            Backdrop(scheme: scheme)
            if let hinge = device.hinge {
                Rectangle().fill(Color.black.opacity(0.5))
                    .frame(width: hinge.width, height: hinge.height)
                    .offset(x: hinge.minX, y: hinge.minY)
            }
            // HUD stand-in.
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.gray.opacity(0.35))
                .frame(width: placement.hud.width - 24, height: placement.hud.height)
                .offset(x: placement.hud.minX + 12, y: placement.hud.minY)
            // Puck stand-in.
            Circle().fill(Color.blue).frame(width: 40, height: 40)
                .offset(x: puck.x - 20, y: puck.y - 20)
            card
                .offset(x: placement.card.minX, y: placement.card.minY)
            if let square, let kind = state.momentKind {
                TurnMomentPlate(
                    kind: kind,
                    side: square.width,
                    startedAt: Date(timeIntervalSince1970: 0),
                    plate: TurnFillPalette.plate(from: ShellPalette.sky.atmosphere(for: scheme).tint).color
                )
                .offset(x: square.minX, y: square.minY)
            }
        }
        .frame(width: device.size.width, height: device.size.height, alignment: .topLeading)
        .environment(\.colorScheme, scheme)
        .environment(\.shellPalette, .sky)
    }

    private func fittedHeight(_ view: some View, width: CGFloat, height: CGFloat) -> CGFloat {
        let controller = UIHostingController(rootView: view)
        let size = controller.sizeThatFits(in: CGSize(width: width, height: height))
        return size.height
    }

    private func assertHosted(
        _ root: some View,
        size: CGSize,
        scheme: ColorScheme,
        named name: String,
        file: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line
    ) {
        let controller = UIHostingController(rootView: root.environment(\.glassForcesSolidPlate, true))
        controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        controller.view.bounds = CGRect(origin: .zero, size: size)
        controller.view.backgroundColor = scheme == .dark ? .black : .white
        assertSnapshot(
            of: controller,
            as: .image(precision: 0.98, perceptualPrecision: 0.98, size: size),
            named: name,
            file: file,
            testName: testName,
            line: line
        )
    }
}

private struct FixedRouteProvider: DrivingRouteProviding {
    var route: DrivingRoute

    func route(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async throws -> DrivingRoute {
        route
    }
}

private struct Backdrop: View {
    var scheme: ColorScheme

    var body: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [Color(white: 0.16), Color(red: 0.12, green: 0.16, blue: 0.2)]
                : [Color(red: 0.93, green: 0.92, blue: 0.88), Color(red: 0.82, green: 0.9, blue: 0.84)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
