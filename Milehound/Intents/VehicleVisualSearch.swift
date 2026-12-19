 import AppIntents
import Foundation
import os
import SwiftData
@preconcurrency import Vision
#if canImport(VisualIntelligence)
import VisualIntelligence
#endif

/// Feature prints of saved vehicle photos (256 px thumbnails), keyed by photo file name so a new
/// photo gets a new print. Memory only: recomputing a handful of thumbnails is cheap.
/// Observations are immutable once produced, so sharing them behind the lock is safe.
final class VehicleFeaturePrintCache: @unchecked Sendable {
    static let shared = VehicleFeaturePrintCache()

    private let prints = OSAllocatedUnfairLock<[String: VNFeaturePrintObservation]>(initialState: [:])

    func print(fileName: String, url: URL) -> VNFeaturePrintObservation? {
        if let cached = prints.withLock({ $0[fileName] }) { return cached }
        guard let observation = Self.featurePrint(url: url) else { return nil }
        prints.withLock { $0[fileName] = observation }
        return observation
    }

    func removeAll() { prints.withLock { $0.removeAll() } }

    nonisolated static func featurePrint(url: URL) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(url: url)
        try? handler.perform([request])
        return request.results?.first
    }

    nonisolated static func featurePrint(pixelBuffer: CVPixelBuffer) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer)
        try? handler.perform([request])
        return request.results?.first
    }
}

/// Ranks the user's vehicles against a camera frame. The same model of car can match too,
/// so results are "your vehicles that look similar", never a claim of identity.
enum VehicleVisualMatcher {
    static let maxResults = 5
    /// Feature-print distance (revision 2) above which a photo is treated as unrelated.
    static let distanceThreshold: Float = 0.9
    static let vehicleLabels: Set<String> = ["car", "vehicle", "automobile", "truck", "van", "suv", "motorcycle", "sedan", "hatchback"]

    struct Candidate: Sendable {
        var entity: VehicleEntity
        var photoFileName: String?
        var photoURL: URL?
    }

    static func looksLikeVehicle(labels: [String]) -> Bool {
        labels.contains { vehicleLabels.contains($0.lowercased()) }
    }

    /// Photo matches within the threshold, closest first. Without a usable frame or photos,
    /// a vehicle-labelled frame returns every vehicle so the user can still pick one.
    static func rank(
        candidates: [Candidate],
        frame: VNFeaturePrintObservation?,
        labels: [String]
    ) async -> [VehicleEntity] {
        var scored: [(VehicleEntity, Float)] = []
        if let frame {
            for candidate in candidates {
                guard let fileName = candidate.photoFileName, let url = candidate.photoURL,
                      let print = VehicleFeaturePrintCache.shared.print(fileName: fileName, url: url)
                else { continue }
                var distance: Float = .greatestFiniteMagnitude
                guard (try? frame.computeDistance(&distance, to: print)) != nil, distance <= distanceThreshold else { continue }
                scored.append((candidate.entity, distance))
            }
        }
        if !scored.isEmpty {
            return scored.sorted { $0.1 < $1.1 }.prefix(maxResults).map(\.0)
        }
        guard looksLikeVehicle(labels: labels) else { return [] }
        return Array(candidates.prefix(maxResults).map(\.entity))
    }

    @MainActor
    static func candidates(in context: ModelContext) -> [Candidate] {
        let profiles = (try? context.fetch(FetchDescriptor<VehicleProfile>(sortBy: [SortDescriptor(\.name)]))) ?? []
        return profiles.map { profile in
            Candidate(
                entity: VehicleEntity.from(profile),
                photoFileName: profile.photoFileName,
                photoURL: profile.photoFileName.map { VehiclePhotoStore.shared.fileURL(for: $0) }
            )
        }
    }
}

#if canImport(VisualIntelligence)
/// Visual Intelligence: point the camera at a car and Milehound offers the matching vehicle.
/// Tapping a result runs `OpenVehicleIntent`. Empty while App Lock hides private data.
@available(iOS 26.0, *)
struct VehicleVisualSearchQuery: IntentValueQuery {
    func values(for input: SemanticContentDescriptor) async throws -> [VehicleEntity] {
        let candidates: [VehicleVisualMatcher.Candidate]? = await MainActor.run {
            guard AppDataAccessPolicy.mayRevealPrivateData else { return nil }
            return VehicleVisualMatcher.candidates(in: AppServices.modelContainer.mainContext)
        }
        guard let candidates, !candidates.isEmpty else { return [] }
        // `withUnsafeBuffer` wants a `sending` result and Vision observations aren't Sendable.
        // The observation is created here, used only by this task, and immutable, so hand it out
        // through a local instead of the closure's return value.
        nonisolated(unsafe) var frame: VNFeaturePrintObservation?
        input.pixelBuffer?.withUnsafeBuffer { frame = VehicleFeaturePrintCache.featurePrint(pixelBuffer: $0) }
        return await VehicleVisualMatcher.rank(candidates: candidates, frame: frame, labels: input.labels)
    }
}
#endif
