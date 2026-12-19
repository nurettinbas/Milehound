import Foundation

/// Launch arguments for Apple Intelligence UI tests and snapshots. Release builds ignore them.
enum IntelligenceUITestSupport {
    private static func has(_ argument: String) -> Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(argument)
        #else
        false
        #endif
    }

    /// Deterministic runner, model reported available.
    static var usesFakeRunner: Bool { has("-UITesting.intelligenceFake") }

    /// Model reported unavailable; every surface must fall back to its template.
    static var forcesUnavailable: Bool { has("-UITesting.intelligenceUnavailable") }

    static var seedsFillUps: Bool { has("-UITesting.fillUpSeed") }
    static var seedsExpenseQA: Bool { has("-UITesting.expenseQASeed") }
    /// Home and Work plus commutes in the latest March and February.
    static var seedsCommute: Bool { has("-UITesting.commuteSeed") }
    static var turnsAppLockOn: Bool { has("-UITesting.appLockOn") }
    /// The simulator never reports the hinge, so it reads as half open unless this is passed.
    static var forcesHingeFullyOpen: Bool { has("-UITesting.hingeFullyOpen") }

    static var forcedStatus: IntelligenceStatus? {
        if forcesUnavailable { return .deviceNotEligible }
        if usesFakeRunner { return .available }
        return nil
    }

    static let fillUpSeedVehicleID = UUID(uuidString: "aaaaaaaa-0000-4000-8000-0000000000f1")!
}
