import SnapshotTesting
import SwiftUI
import UIKit
import XCTest
@testable import Milehound

/// Every posture the plan's screen matrix names, with the size the app sees in that posture.
struct MilehoundPosture: Sendable {
    var name: String
    var layout: MilehoundLayoutSnapshot
    /// Only meaningful on the open Duo book.
    var hingeFullyOpen: Bool = false

    var size: CGSize { layout.size }

    static let iPhone = MilehoundPosture(name: "iphone", layout: .init(layoutClass: .phone, size: CGSize(width: 393, height: 852), isLandscape: false))
    static let iPhoneSE = MilehoundPosture(name: "iphone-se", layout: .init(layoutClass: .phone, size: CGSize(width: 375, height: 667), isLandscape: false))
    static let iPhoneSELandscape = MilehoundPosture(name: "iphone-se-landscape", layout: .init(layoutClass: .phoneLandscape, size: CGSize(width: 667, height: 375), isLandscape: true))
    static let iPhoneWideLandscape = MilehoundPosture(name: "iphone-wide-landscape", layout: .init(layoutClass: .phoneLandscape, size: CGSize(width: 932, height: 430), isLandscape: true))
    static let closedCoverPortrait = MilehoundPosture(name: "duo-cover-portrait", layout: .init(layoutClass: .phone, size: CGSize(width: 420, height: 678), isLandscape: false))
    static let closedCoverLandscape = MilehoundPosture(name: "duo-cover-landscape", layout: .init(layoutClass: .phoneLandscape, size: CGSize(width: 678, height: 420), isLandscape: true))
    static let uprightDuo = MilehoundPosture(name: "duo-upright", layout: .init(layoutClass: .duoOpen, size: CGSize(width: 680, height: 1100), isLandscape: false))
    static let openBookFlat = MilehoundPosture(name: "duo-book-flat", layout: .init(layoutClass: .duoOpen, size: CGSize(width: 1600, height: 1100), isLandscape: true), hingeFullyOpen: true)
    static let openBookHalf = MilehoundPosture(name: "duo-book-half", layout: .init(layoutClass: .duoOpen, size: CGSize(width: 1600, height: 1100), isLandscape: true), hingeFullyOpen: false)
    static let padPortrait = MilehoundPosture(name: "pad-portrait", layout: .init(layoutClass: .pad, size: CGSize(width: 820, height: 1180), isLandscape: false))
    static let padLandscape = MilehoundPosture(name: "pad-landscape", layout: .init(layoutClass: .pad, size: CGSize(width: 1180, height: 820), isLandscape: true))
    static let padMini = MilehoundPosture(name: "pad-mini", layout: .init(layoutClass: .pad, size: CGSize(width: 744, height: 1133), isLandscape: false))
    static let pad13Landscape = MilehoundPosture(name: "pad-13-landscape", layout: .init(layoutClass: .pad, size: CGSize(width: 1376, height: 1032), isLandscape: true))
    static let padNarrowSplit = MilehoundPosture(name: "pad-narrow-split", layout: .init(layoutClass: .phone, size: CGSize(width: 320, height: 1180), isLandscape: false))

    static let all: [MilehoundPosture] = [
        .iPhone, .iPhoneSE, .iPhoneSELandscape, .iPhoneWideLandscape,
        .closedCoverPortrait, .closedCoverLandscape, .uprightDuo, .openBookFlat, .openBookHalf,
        .padPortrait, .padLandscape, .padMini, .pad13Landscape, .padNarrowSplit,
    ]

    /// One per presentation family. Card-level snapshots use this to keep reference counts sane.
    static let representative: [MilehoundPosture] = [
        .iPhoneSE, .closedCoverLandscape, .uprightDuo, .openBookHalf, .padPortrait, .padNarrowSplit,
    ]
}

@MainActor
enum MilehoundSnapshotMatrix {
    static let schemes: [(String, ColorScheme)] = [("light", .light), ("dark", .dark)]

    /// Hosts `content` at each posture and scheme and records missing references only.
    /// `width` overrides the posture width for card-level views (one pane, not the window).
    static func assert<Content: View>(
        postures: [MilehoundPosture] = MilehoundPosture.representative,
        schemes: [(String, ColorScheme)] = schemes,
        dynamicType: DynamicTypeSize = .large,
        locale: Locale = Locale(identifier: "en_US"),
        height: CGFloat? = nil,
        widthForPosture: (MilehoundPosture) -> CGFloat = { $0.size.width },
        named prefix: String = "",
        file: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line,
        @ViewBuilder content: @escaping () -> Content
    ) {
        defer { MilehoundHingeMonitor.shared.setFullyOpen(false) }
        withSnapshotTesting(record: .missing) {
            for posture in postures {
                MilehoundHingeMonitor.shared.setFullyOpen(posture.hingeFullyOpen)
                for scheme in schemes {
                    let size = CGSize(width: widthForPosture(posture), height: height ?? posture.size.height)
                    // Solid plate over the shell backdrop: off-screen native glass samples nothing
                    // and flips its ink, and its shader differs between simulator runtimes.
                    let root = ZStack {
                        AtmosphericBackground(style: .full)
                        content()
                    }
                    .environment(\.milehoundLayout, posture.layout)
                    .environment(\.colorScheme, scheme.1)
                    .environment(\.dynamicTypeSize, dynamicType)
                    .environment(\.locale, locale)
                    .environment(\.shellPalette, .sky)
                    .environment(\.glassForcesSolidPlate, true)
                    .frame(width: size.width, height: size.height)
                    let controller = UIHostingController(rootView: root)
                    controller.overrideUserInterfaceStyle = scheme.1 == .dark ? .dark : .light
                    controller.view.bounds = CGRect(origin: .zero, size: size)
                    controller.view.backgroundColor = .clear
                    let typeSuffix = dynamicType == .large ? "" : "-ax"
                    let localeSuffix = locale.identifier == "en_US" ? "" : "-\(locale.identifier)"
                    assertSnapshot(
                        of: controller,
                        as: .shellImage(size: size),
                        named: "\(prefix)\(posture.name)-\(scheme.0)\(typeSuffix)\(localeSuffix)",
                        file: file,
                        testName: testName,
                        line: line
                    )
                }
            }
        }
    }
}
