import SnapshotTesting
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

/// Recap card placement on every posture, with the January story hub on and off.
/// Placeholder cards stand in for the live hubs so the snapshot does not read the
/// recap cache or open MapKit.
@MainActor
final class YearRecapLayoutSnapshotTests: XCTestCase {
    private static let postures: [(String, MilehoundLayoutSnapshot)] = [
        ("phone", MilehoundLayoutSnapshot(layoutClass: .phone, size: CGSize(width: 393, height: 852), isLandscape: false)),
        ("closed-duo-landscape", MilehoundLayoutSnapshot(layoutClass: .phoneLandscape, size: CGSize(width: 678, height: 420), isLandscape: true)),
        ("open-duo-book", MilehoundLayoutSnapshot(layoutClass: .duoOpen, size: CGSize(width: 1600, height: 1100), isLandscape: true)),
        ("upright-duo", MilehoundLayoutSnapshot(layoutClass: .duoOpen, size: CGSize(width: 680, height: 1100), isLandscape: false)),
        ("pad-portrait", MilehoundLayoutSnapshot(layoutClass: .pad, size: CGSize(width: 820, height: 1180), isLandscape: false)),
        ("pad-landscape", MilehoundLayoutSnapshot(layoutClass: .pad, size: CGSize(width: 1180, height: 820), isLandscape: true)),
    ]

    func testRecapPlacementAcrossPostures() {
        let schemes: [(String, ColorScheme)] = [("light", .light), ("dark", .dark)]
        let windows: [(String, Bool)] = [("january", true), ("offseason", false)]
        withSnapshotTesting(record: .missing) {
            for (postureName, layout) in Self.postures {
                for (windowName, hubVisible) in windows {
                    for scheme in schemes {
                        let root = YearRecapLayoutSnapshotPage(storyHubVisible: hubVisible)
                            .environment(\.milehoundLayout, layout)
                            .environment(\.colorScheme, scheme.1)
                            .environment(\.dynamicTypeSize, .large)
                            .environment(\.locale, Locale(identifier: "en_US"))
                            .environment(\.shellPalette, .sky)
                            .frame(width: layout.size.width, height: layout.size.height)
                        let controller = UIHostingController(rootView: root)
                        controller.overrideUserInterfaceStyle = scheme.1 == .dark ? .dark : .light
                        controller.view.bounds = CGRect(origin: .zero, size: layout.size)
                        controller.view.backgroundColor = scheme.1 == .dark ? .black : .white
                        assertSnapshot(
                            of: controller,
                            as: .image(precision: 0.98, perceptualPrecision: 0.98, size: layout.size),
                            named: "\(postureName)-\(windowName)-\(scheme.0)"
                        )
                    }
                }
            }
        }
    }

    /// Multi-column postures keep the story in the leading column, never across the hinge.
    func testStoryStaysInTheLeadingColumnOnTheOpenBook() {
        let order = RecapSection.order(storyHubVisible: true)
        XCTAssertEqual(order.first, .recap)
        XCTAssertFalse(MilehoundLayoutSnapshot(
            layoutClass: .duoOpen,
            size: CGSize(width: 680, height: 1100),
            isLandscape: false
        ).usesWidePanes)
        XCTAssertTrue(MilehoundLayoutSnapshot(
            layoutClass: .duoOpen,
            size: CGSize(width: 680, height: 1100),
            isLandscape: false
        ).packsPortraitRecapHalves)
        XCTAssertTrue(MilehoundLayoutSnapshot(
            layoutClass: .duoOpen,
            size: CGSize(width: 1600, height: 1100),
            isLandscape: true
        ).usesWidePanes)
    }
}

/// Mirrors `YearView`: the hinge stack and the phone list follow `RecapSection.order`;
/// the portrait grid puts the story at the top of the leading column.
private struct YearRecapLayoutSnapshotPage: View {
    let storyHubVisible: Bool
    @Environment(\.milehoundLayout) private var layout

    var body: some View {
        ScrollView {
            page
        }
        .scrollIndicators(.hidden)
        .background(AtmosphericBackground())
    }

    @ViewBuilder
    private var page: some View {
        Group {
            if layout.usesWidePanes {
                MilehoundHingeCardStack {
                    ForEach(RecapSection.order(storyHubVisible: storyHubVisible)) { section in
                        card(section)
                    }
                }
                .padding(16)
            } else if layout.packsPortraitRecapHalves {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        if storyHubVisible {
                            card(.recap)
                        }
                        card(.awards)
                        card(.routes)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    VStack(spacing: 12) {
                        card(.badges)
                        card(.forecast)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .padding(16)
            } else {
                VStack(spacing: 12) {
                    ForEach(RecapSection.order(storyHubVisible: storyHubVisible)) { section in
                        card(section)
                    }
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func card(_ section: RecapSection) -> some View {
        switch section {
        case .awards: hub("Year in review", identifier: "recap.section.awards")
        case .badges: hub("Badges", identifier: "recap.section.badges")
        case .routes: routesPlaceholder
        case .forecast: hub("This month's forecast", identifier: "recap.section.forecast")
        case .recap: storyPlaceholder
        case .explore, .records, .fuel: EmptyView()
        }
    }

    private func hub(_ title: String, identifier: String) -> some View {
        Text(title)
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .glassCard(
                cornerRadius: StatsCardTokens.radius,
                contentInset: StatsCardTokens.contentInset,
                frozen: true,
                allowsNative: false
            )
            .accessibilityIdentifier(identifier)
    }

    /// Poster plus chapter rail at their real heights, without the Canvas scenes.
    private var storyPlaceholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recap")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: RecapHubTeaserMetrics.posterHeight, alignment: .topLeading)
                .glassCard(
                    cornerRadius: StatsCardTokens.radius,
                    contentInset: StatsCardTokens.contentInset,
                    frozen: true,
                    allowsNative: false
                )
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: RecapChapterRailTokens.spacing) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(.quaternary)
                            .frame(width: RecapChapterRailTokens.cardWidth, height: RecapChapterRailTokens.cardHeight)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("recap.section.recap")
    }

    /// Static plate. The live Recap card draws a MapKit snapshot; this does not.
    private var routesPlaceholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Frequent routes")
                .font(.headline)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.quaternary)
                .frame(height: 88)
            Text("No frequent routes yet")
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(
            cornerRadius: StatsCardTokens.radius,
            contentInset: StatsCardTokens.contentInset,
            frozen: true,
            allowsNative: false
        )
        .accessibilityIdentifier("recap.section.routes")
    }
}
