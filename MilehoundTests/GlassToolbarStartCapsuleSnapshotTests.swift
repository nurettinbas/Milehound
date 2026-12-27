import SnapshotTesting
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

@MainActor
final class GlassToolbarStartCapsuleSnapshotTests: XCTestCase {
    private static let canvas = CGSize(width: 160, height: 72)
    private static let schemes: [(String, ColorScheme)] = [("light", .light), ("dark", .dark)]

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    func testVehicleAndStartShareTheLeadingCapsule() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let vehicle = VehicleProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000c1")!,
            name: "Trail",
            isDefault: true
        )
        container.mainContext.insert(vehicle)
        try container.mainContext.save()

        withSnapshotTesting(record: .missing) {
            for (name, scheme) in Self.schemes {
                assertSnapshot(
                    of: host(vehicle: vehicle, container: container, scheme: scheme),
                    as: .image(precision: 0.98, perceptualPrecision: 0.98, size: Self.canvas),
                    named: name
                )
            }
        }
    }

    private func host(
        vehicle: VehicleProfile,
        container: ModelContainer,
        scheme: ColorScheme
    ) -> UIViewController {
        let root = ZStack {
            AtmosphericBackground(style: .full)
            GlassToolbarStartCapsule {
                RecordingVehiclePicker(
                    vehicles: [vehicle],
                    selectedVehicleID: vehicle.id,
                    onSelect: { _ in }
                )
                Button(action: {}) {
                    MilehoundRunningHoundIcon(reduceMotion: true)
                }
                .buttonStyle(.glassPlainHit)
            }
        }
        .modelContainer(container)
        .environment(\.colorScheme, scheme)
        .environment(\.shellPalette, .sky)
        .environment(\.locale, Locale(identifier: "en_US"))
        .frame(width: Self.canvas.width, height: Self.canvas.height)
        let controller = UIHostingController(rootView: root)
        controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        controller.view.bounds = CGRect(origin: .zero, size: Self.canvas)
        controller.view.backgroundColor = .clear
        return controller
    }
}
