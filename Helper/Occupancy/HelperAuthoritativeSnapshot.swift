import Foundation
import IOKit
import IOKit.storage

struct HelperAuthoritativeSnapshotProvider: Sendable {
    typealias Snapshot = @Sendable (
        String,
        ContinuousClock.Instant,
        HelperOperationCancellation
    ) async throws -> HelperOccupancyScope
    private let snapshot: Snapshot

    init(snapshot: @escaping Snapshot = LiveHelperAuthoritativeSnapshot.snapshot) {
        self.snapshot = snapshot
    }

    func scope(
        for bsdName: String,
        deadline: ContinuousClock.Instant,
        cancellation: HelperOperationCancellation
    ) async throws -> HelperOccupancyScope {
        try await snapshot(bsdName, deadline, cancellation)
    }

    static func validating(
        registryIdentity: @escaping @Sendable (String) async -> UInt64?,
        media: @escaping @Sendable (String) async throws -> HelperDiskMedia?,
        topology: @escaping @Sendable (
            String,
            ContinuousClock.Instant,
            HelperOperationCancellation
        ) async throws -> HelperDiskTopology?
    ) -> Self {
        Self { bsdName, deadline, cancellation in
            try HelperOccupancyRequestValidator.validateBSDName(bsdName)
            guard let identityBefore = await registryIdentity(bsdName),
                  let currentMedia = try await media(bsdName) else {
                throw HelperOccupancyError.targetUnavailable
            }
            try HelperOccupancyRequestValidator.validate(currentMedia)
            guard !cancellation.isCancelled, ContinuousClock.now < deadline else {
                throw CancellationError()
            }
            guard let currentTopology = try await topology(bsdName, deadline, cancellation) else {
                throw HelperOccupancyError.targetUnavailable
            }
            guard !cancellation.isCancelled, ContinuousClock.now < deadline else {
                throw CancellationError()
            }
            guard let identityAfter = await registryIdentity(bsdName),
                  identityBefore == identityAfter else {
                throw HelperOccupancyError.unsafeTarget
            }
            return try await HelperDiskTopologyResolver(load: { _ in currentTopology })
                .resolve(wholeBSDName: bsdName)
        }
    }
}

enum LiveHelperAuthoritativeSnapshot {
    static func snapshot(
        _ bsdName: String,
        deadline: ContinuousClock.Instant,
        cancellation: HelperOperationCancellation
    ) async throws -> HelperOccupancyScope {
        try HelperOccupancyRequestValidator.validateBSDName(bsdName)
        guard let identityBefore = registryIdentity(for: bsdName) else {
            throw HelperOccupancyError.targetUnavailable
        }

        let runner = HelperTopologyCommandRunner()
        guard let mediaInfo = try await runner.propertyList(
            arguments: ["info", "-plist", bsdName],
            deadline: deadline,
            cancellation: cancellation
        ) else { throw HelperOccupancyError.targetUnavailable }
        guard let media = physicalMedia(from: mediaInfo, for: bsdName) else {
            throw HelperOccupancyError.unsafeTarget
        }
        try HelperOccupancyRequestValidator.validate(media)

        let topology = try await LiveHelperDiskTopologySource.topology(
            bsdName,
            deadline: deadline,
            cancellation: cancellation,
            runner: runner
        )
        guard let topology else { throw HelperOccupancyError.targetUnavailable }
        guard !cancellation.isCancelled, ContinuousClock.now < deadline else {
            throw CancellationError()
        }
        guard let identityAfter = registryIdentity(for: bsdName),
              identityBefore == identityAfter else {
            throw HelperOccupancyError.unsafeTarget
        }
        return try await HelperDiskTopologyResolver(load: { _ in topology }).resolve(wholeBSDName: bsdName)
    }

    static func physicalMedia(
        for bsdName: String,
        deadline: ContinuousClock.Instant
    ) async throws -> HelperDiskMedia? {
        try Task.checkCancellation()
        guard let identityBefore = registryIdentity(for: bsdName) else { return nil }

        let cancellation = HelperOperationCancellation()
        let info = try await withTaskCancellationHandler {
            try await HelperTopologyCommandRunner().propertyList(
                arguments: ["info", "-plist", bsdName],
                deadline: deadline,
                cancellation: cancellation
            )
        } onCancel: {
            cancellation.cancel()
        }
        try Task.checkCancellation()
        guard let info,
              registryIdentity(for: bsdName) == identityBefore else { return nil }
        return physicalMedia(from: info, for: bsdName)
    }

    static func physicalMedia(from info: [String: Any], for bsdName: String) -> HelperDiskMedia? {
        guard info["DeviceIdentifier"] as? String == bsdName,
              info["VirtualOrPhysical"] as? String == "Physical" else { return nil }
        return diskMedia(from: info)
    }

    private static func diskMedia(from info: [String: Any]) -> HelperDiskMedia {
        HelperDiskMedia(
            whole: info["WholeDisk"] as? Bool == true,
            external: info["Internal"] as? Bool == false,
            ejectable: info["Ejectable"] as? Bool == true
        )
    }

    static func registryIdentity(for bsdName: String) -> UInt64? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var identity: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &identity) == KERN_SUCCESS else { return nil }
        return identity
    }
}
