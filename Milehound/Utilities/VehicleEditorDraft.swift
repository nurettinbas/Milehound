import Foundation
import SwiftData
import AppIntents

enum VehiclePhotoEdit: Equatable {
    case unchanged
    case removed
    case newThumb(VehiclePhotoThumb)
}

/// In-memory edits for the pairing vehicle form — persisted only on Save.
struct VehicleEditorDraft: Equatable {
    var name: String
    var fuelType: VehicleFuelType
    var consumption: Double
    var chargePricePerKWh: Double?
    var iconName: String
    var wantsDefault: Bool
    /// Digits only. Empty clears the reading.
    var odometerKmText: String
    /// The vehicle's reading this draft last saw. Same text = the user did not type a new one.
    private(set) var syncedOdometerKmText: String
    /// Litres, fuel vehicles only. Empty clears it.
    var tankCapacityText: String
    var photoEdit: VehiclePhotoEdit
    /// Existing on-disk photo when the editor opened (for preview / replace / remove).
    var existingPhotoFileName: String?

    init(from vehicle: VehicleProfile) {
        name = vehicle.name
        fuelType = vehicle.fuelType
        consumption = vehicle.consumption
        chargePricePerKWh = vehicle.chargePricePerKWh
        iconName = vehicle.iconName
        wantsDefault = vehicle.isDefault
        let odometer = vehicle.currentOdometerKm.map(String.init) ?? ""
        odometerKmText = odometer
        syncedOdometerKmText = odometer
        tankCapacityText = vehicle.fuelTankCapacityLitres.map(VehicleExpenseEditorDraft.volumeText) ?? ""
        photoEdit = .unchanged
        existingPhotoFileName = vehicle.photoFileName
    }

    var consumptionLabel: String {
        fuelType == .electric ? L10n.fuelUnitKWhPer100km : L10n.fuelUnitLPer100km
    }

    var odometerInputIsValid: Bool {
        let trimmed = odometerKmText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || VehicleOdometerService.parseReading(trimmed) != nil
    }

    /// A trip moved the odometer while the form was open: show the new value unless the user typed one.
    mutating func syncOdometer(_ km: Int?) {
        let latest = km.map(String.init) ?? ""
        if odometerKmText == syncedOdometerKmText { odometerKmText = latest }
        syncedOdometerKmText = latest
    }

    static let tankCapacityRange = 5.0...300.0

    /// Nil when empty, invalid, or the vehicle is electric.
    var tankCapacityLitres: Double? {
        guard fuelType != .electric,
              let value = ReceiptFuelFieldsParser.decimal(tankCapacityText),
              Self.tankCapacityRange.contains(value) else { return nil }
        return value
    }

    var hasDisplayPhoto: Bool {
        switch photoEdit {
        case .removed: return false
        case .newThumb: return true
        case .unchanged: return existingPhotoFileName != nil
        }
    }

    @MainActor
    func apply(
        to vehicle: VehicleProfile,
        allVehicles: [VehicleProfile],
        in context: ModelContext,
        settings: AppSettings,
        photoStore: VehiclePhotoStore = .shared
    ) async throws {
        vehicle.name = name
        vehicle.fuelType = fuelType
        vehicle.consumption = consumption
        vehicle.chargePricePerKWh = chargePricePerKWh
        vehicle.fuelTankCapacityLitres = tankCapacityLitres
        vehicle.iconName = VehicleIconOption.default.rawValue
        try applyOdometer(to: vehicle, in: context)

        switch photoEdit {
        case .unchanged:
            break
        case .removed:
            if let existing = vehicle.photoFileName {
                photoStore.remove(fileName: existing)
            }
            vehicle.photoFileName = nil
        case .newThumb(let thumb):
            let fileName = try await photoStore.saveThumbnail(
                thumb,
                replacingFileName: vehicle.photoFileName
            )
            vehicle.photoFileName = fileName
        }

        let others = allVehicles.filter { $0.id != vehicle.id }
        if wantsDefault {
            VehiclePairingService.setDefaultVehicle(vehicle, in: context, save: false)
            settings.recordingVehicleID = vehicle.id
        } else if vehicle.isDefault, let next = others.first {
            VehiclePairingService.setDefaultVehicle(next, in: context, save: false)
        }

        try context.save()
        VehicleCareNotificationScheduler.evaluateKmReminders(for: vehicle.id, in: context)
        if !UITestSupport.shouldSkipExternalEffects {
            MilehoundShortcuts.updateAppShortcutParameters()
        }
    }

    private func applyOdometer(to vehicle: VehicleProfile, in context: ModelContext) throws {
        // Untouched field: a stale number must not overwrite kilometres added by a trip meanwhile.
        guard odometerKmText != syncedOdometerKmText else { return }
        let trimmed = odometerKmText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if vehicle.odometerAnchorKm != nil || vehicle.currentOdometerKm != nil {
                VehicleOdometerService.clearReading(vehicle)
            }
            return
        }
        guard let km = VehicleOdometerService.parseReading(trimmed) else {
            throw VehicleCareError.invalidOdometer
        }
        guard km != vehicle.currentOdometerKm else { return }
        VehicleOdometerService.setReading(km: km, at: Date(), vehicle: vehicle, in: context)
    }
}
