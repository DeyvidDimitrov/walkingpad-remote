import Foundation
import HealthKit
import WalkingPadKit

/// Saves finished walks to Apple Health as an Indoor Walk workout carrying the treadmill's steps and
/// distance. Write-only: the app never reads Health data. Calories are left out on purpose: the
/// treadmill does not know the walker's weight, and the iPhone or Watch already estimates them.
final class HealthWalkWriter: WalkSessionSink, @unchecked Sendable {

    static let shared = HealthWalkWriter()
    static let enabledKey = "health.saveWalks"

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    /// The owner's switch in Settings. Kept as set, even if Health access is later removed: the remote
    /// then says why a walk was not saved instead of the switch quietly turning itself off.
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
    /// The sink the remote should use right now: nil while saving is off.
    static var sinkIfEnabled: (any WalkSessionSink)? { isEnabled && isAvailable ? shared : nil }

    enum WriterError: LocalizedError {
        case notAvailable
        case notAllowed

        var errorDescription: String? {
            switch self {
            case .notAvailable: "Apple Health is not available on this device"
            case .notAllowed: "Apple Health access is off (Health app → profile picture → Apps → WalkingPad)"
            }
        }
    }

    private let store = HKHealthStore()
    private let stepType = HKQuantityType(.stepCount)
    private let distanceType = HKQuantityType(.distanceWalkingRunning)
    private var shareTypes: Set<HKSampleType> { [HKObjectType.workoutType(), stepType, distanceType] }

    /// The source shown in Health for these samples.
    private let treadmill = HKDevice(name: "WalkingPad", manufacturer: "KingSmith", model: "ksmb.walkingpad.v1",
                                     hardwareVersion: nil, firmwareVersion: nil, softwareVersion: nil,
                                     localIdentifier: nil, udiDeviceIdentifier: nil)

    /// Write permission for every type. (Unlike read access, Health reports write access honestly.)
    var canWrite: Bool { shareTypes.allSatisfy { store.authorizationStatus(for: $0) == .sharingAuthorized } }

    /// Shows Apple's permission sheet the first time; afterwards only the Health app can change it.
    func requestAccess() async throws -> Bool {
        guard Self.isAvailable else { throw WriterError.notAvailable }
        try await store.requestAuthorization(toShare: shareTypes, read: [])
        return canWrite
    }

    func save(_ walk: WalkSessionRecord) async throws {
        guard Self.isAvailable else { throw WriterError.notAvailable }
        guard canWrite else { throw WriterError.notAllowed }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .walking
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: treadmill)
        try await builder.beginCollection(at: walk.start)

        var samples: [HKSample] = [
            HKQuantitySample(type: stepType, quantity: HKQuantity(unit: .count(), doubleValue: Double(walk.steps)),
                             start: walk.start, end: walk.end, device: treadmill, metadata: syncMetadata(walk.id + ".steps")),
        ]
        if walk.meters > 0 {
            samples.append(HKQuantitySample(type: distanceType, quantity: HKQuantity(unit: .meter(), doubleValue: Double(walk.meters)),
                                            start: walk.start, end: walk.end, device: treadmill,
                                            metadata: syncMetadata(walk.id + ".distance")))
        }
        try await builder.addSamples(samples)
        try await builder.endCollection(at: walk.end)
        var metadata = syncMetadata(walk.id)
        metadata[HKMetadataKeyIndoorWorkout] = true
        try await builder.addMetadata(metadata)
        _ = try await builder.finishWorkout()
    }

    /// Same walk, same identifier: a retry replaces the earlier copy instead of doubling the steps.
    private func syncMetadata(_ identifier: String) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: identifier, HKMetadataKeySyncVersion: 1]
    }
}
