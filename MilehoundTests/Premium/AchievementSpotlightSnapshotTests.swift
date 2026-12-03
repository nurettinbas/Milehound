import SnapshotTesting
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

/// Locks the look of the notification spotlight at fixed moments of its life.
@MainActor
final class AchievementSpotlightSnapshotTests: XCTestCase {
    private static let size = CGSize(width: 220, height: 260)
    private static let schemes: [(String, ColorScheme)] = [("light", .light), ("dark", .dark)]
    /// Moments: sheen mid-sweep with pop, steady hold, mid fade-out.
    private static let moments: [(String, TimeInterval)] = [
        ("sheen", 0.6),
        ("hold", 2.0),
        ("fade", SpotlightTokens.duration - 0.45),
    ]

    private static let item = AchievementDisplay(
        id: .distance100,
        currentValue: AchievementID.distance100.threshold,
        unlockedAt: Date(timeIntervalSince1970: 1_790_000_000),
        needsCelebration: false
    )

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    func testSpotlightMoments() {
        for (momentName, elapsed) in Self.moments {
            for (schemeName, scheme) in Self.schemes {
                assertSnapshot(
                    of: host(card(spotlit: true), scheme: scheme, elapsed: elapsed, reduceMotion: false),
                    as: .image(precision: 0.98, perceptualPrecision: 0.98, size: Self.size),
                    named: "\(momentName)-\(schemeName)"
                )
            }
        }
    }

    func testReduceMotionKeepsOnlyTheRim() {
        for (schemeName, scheme) in Self.schemes {
            assertSnapshot(
                of: host(card(spotlit: true), scheme: scheme, elapsed: 2.0, reduceMotion: true),
                as: .image(precision: 0.98, perceptualPrecision: 0.98, size: Self.size),
                named: "reduce-motion-\(schemeName)"
            )
        }
    }

    func testUnspotlitCardIsUntouched() {
        for (schemeName, scheme) in Self.schemes {
            assertSnapshot(
                of: host(card(spotlit: false), scheme: scheme, elapsed: 2.0, reduceMotion: false),
                as: .image(precision: 0.98, perceptualPrecision: 0.98, size: Self.size),
                named: "plain-\(schemeName)"
            )
        }
    }

    private func card(spotlit: Bool) -> some View {
        AchievementGalleryCard(
            item: Self.item,
            playsMotion: false,
            spotlightStartedAt: spotlit ? Date(timeIntervalSince1970: 0) : nil
        )
        .padding(20)
    }

    private func host(_ view: some View, scheme: ColorScheme, elapsed: TimeInterval, reduceMotion: Bool) -> UIViewController {
        // Solid plate, not native Liquid Glass, so CI runtimes match (see NotificationRowSnapshotTests).
        let root = ZStack {
            AtmosphericBackground(style: .full)
            view
        }
        .environment(\.colorScheme, scheme)
        .environment(\.shellPalette, .sky)
        .environment(\.glassForcesSolidPlate, true)
        .environment(\.spotlightFrozenElapsed, elapsed)
        .environment(\.spotlightReduceMotionOverride, reduceMotion)
        .transaction { $0.disablesAnimations = true }
        .frame(width: Self.size.width, height: Self.size.height)
        let controller = UIHostingController(rootView: root)
        controller.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        controller.view.bounds = CGRect(origin: .zero, size: Self.size)
        controller.view.backgroundColor = .clear
        return controller
    }
}
