import CoreGraphics
import Foundation
import PeekabooFoundation

/// Optional stillness and lift phases around a bounded exact-window drag.
///
/// Touch-style targets (iPhone Mirroring, sortable lists, sliders) recognise a drag only after the pointer
/// rests where it was pressed, starts moving by a small amount, and rests again at the drop point before release.
/// All phases default to zero, which is exactly the historical press, samples, release sequence.
public struct ExactWindowDragPhases: Codable, Equatable, Sendable {
    public static let holdMillisecondsRange = 0...5000
    public static let liftDistanceRange: ClosedRange<CGFloat> = 0...32
    public static let none = ExactWindowDragPhases()

    /// Stillness after mouse-down, before the first drag sample.
    public let holdBeforeMoveMilliseconds: Int
    /// Length of one short first sample toward the destination, in global logical points. Zero disables the lift.
    public let liftDistance: CGFloat
    /// Stillness after the lift sample, before the paced path continues. Requires a non-zero lift.
    public let holdAfterLiftMilliseconds: Int
    /// Stillness at the destination after the last sample, before mouse-up.
    public let holdBeforeReleaseMilliseconds: Int

    public init(
        holdBeforeMoveMilliseconds: Int = 0,
        liftDistance: CGFloat = 0,
        holdAfterLiftMilliseconds: Int = 0,
        holdBeforeReleaseMilliseconds: Int = 0)
    {
        self.holdBeforeMoveMilliseconds = holdBeforeMoveMilliseconds
        self.liftDistance = liftDistance
        self.holdAfterLiftMilliseconds = holdAfterLiftMilliseconds
        self.holdBeforeReleaseMilliseconds = holdBeforeReleaseMilliseconds
    }

    public var isNone: Bool {
        self == .none
    }

    var totalHoldMilliseconds: Int {
        self.holdBeforeMoveMilliseconds + self.holdAfterLiftMilliseconds + self.holdBeforeReleaseMilliseconds
    }

    func isValid(pathLength: CGFloat) -> Bool {
        Self.holdMillisecondsRange.contains(self.holdBeforeMoveMilliseconds) &&
            Self.holdMillisecondsRange.contains(self.holdAfterLiftMilliseconds) &&
            Self.holdMillisecondsRange.contains(self.holdBeforeReleaseMilliseconds) &&
            self.liftDistance.isFinite && Self.liftDistanceRange.contains(self.liftDistance) &&
            self.liftDistance < pathLength &&
            (self.holdAfterLiftMilliseconds == 0 || self.liftDistance > 0)
    }
}

/// One bounded linear drag inside a single capture-owned window. Coordinates are global logical points.
/// This is a separate contract from foreground drag and the fixed-point split held-pointer API.
public struct ExactWindowDragRequest: Codable, Equatable, Sendable {
    public static let durationMillisecondsRange = 1...10000
    public static let sampleCountRange = 1...96

    public let snapshotID: String
    public let target: UIAutomationTarget.ExactWindow
    public let from: CGPoint
    public let to: CGPoint
    public let durationMilliseconds: Int
    public let steps: Int
    public let button: ExactWindowHeldPointerButton
    public let phases: ExactWindowDragPhases

    public init(
        snapshotID: String,
        target: UIAutomationTarget.ExactWindow,
        from: CGPoint,
        to: CGPoint,
        durationMilliseconds: Int = 500,
        steps: Int = 20,
        button: ExactWindowHeldPointerButton = .left,
        phases: ExactWindowDragPhases = .none)
    {
        self.snapshotID = snapshotID
        self.target = target
        self.from = from
        self.to = to
        self.durationMilliseconds = durationMilliseconds
        self.steps = steps
        self.button = button
        self.phases = phases
    }

    private enum CodingKeys: String, CodingKey {
        case snapshotID, target, from, to, durationMilliseconds, steps, button, phases
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.snapshotID = try container.decode(String.self, forKey: .snapshotID)
        self.target = try container.decode(UIAutomationTarget.ExactWindow.self, forKey: .target)
        self.from = try container.decode(CGPoint.self, forKey: .from)
        self.to = try container.decode(CGPoint.self, forKey: .to)
        self.durationMilliseconds = try container.decode(Int.self, forKey: .durationMilliseconds)
        self.steps = try container.decode(Int.self, forKey: .steps)
        self.button = try container.decode(ExactWindowHeldPointerButton.self, forKey: .button)
        self.phases = try container.decodeIfPresent(ExactWindowDragPhases.self, forKey: .phases) ?? .none
    }

    /// Phase-free requests keep the exact pre-phase wire shape, so signed payloads and older peers are unchanged.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.snapshotID, forKey: .snapshotID)
        try container.encode(self.target, forKey: .target)
        try container.encode(self.from, forKey: .from)
        try container.encode(self.to, forKey: .to)
        try container.encode(self.durationMilliseconds, forKey: .durationMilliseconds)
        try container.encode(self.steps, forKey: .steps)
        try container.encode(self.button, forKey: .button)
        if !self.phases.isNone {
            try container.encode(self.phases, forKey: .phases)
        }
    }

    /// Primer, down, an optional lift sample, each paced drag sample, and the sole terminal up.
    public var dispatchedUnitCount: Int {
        guard Self.sampleCountRange.contains(self.steps) else { return 0 }
        return self.steps + 3 + (self.phases.liftDistance > 0 ? 1 : 0)
    }

    /// Paced movement plus every requested stillness phase.
    public var totalDurationMilliseconds: Int {
        self.durationMilliseconds + self.phases.totalHoldMilliseconds
    }

    /// The point the optional lift sample reaches: `liftDistance` along the straight path from `from` to `to`.
    public var liftPoint: CGPoint? {
        guard self.phases.liftDistance > 0 else { return nil }
        let length = hypot(self.to.x - self.from.x, self.to.y - self.from.y)
        guard length > 0 else { return nil }
        let fraction = self.phases.liftDistance / length
        return CGPoint(
            x: self.from.x + (self.to.x - self.from.x) * fraction,
            y: self.from.y + (self.to.y - self.from.y) * fraction)
    }

    public func validate() throws {
        _ = try UIAutomationTarget.ExactWindow(identity: self.target.identity, bounds: self.target.bounds)
        guard SnapshotReference(rawValue: self.snapshotID) != nil,
              Self.durationMillisecondsRange.contains(self.durationMilliseconds),
              Self.sampleCountRange.contains(self.steps),
              self.target.identity.ownerProcessIdentifier > 0,
              self.target.identity.ownerProcessStartIdentity > 0,
              self.target.identity.windowID > 0, UInt32(exactly: self.target.identity.windowID) != nil,
              self.target.identity.capturedBounds == self.target.bounds,
              self.target.bounds.origin.x.isFinite, self.target.bounds.origin.y.isFinite,
              self.target.bounds.width.isFinite, self.target.bounds.height.isFinite,
              self.target.bounds.width > 0, self.target.bounds.height > 0,
              self.from.x.isFinite, self.from.y.isFinite, self.to.x.isFinite, self.to.y.isFinite,
              self.from != self.to,
              self.target.bounds.contains(self.from), self.target.bounds.contains(self.to)
        else {
            throw DesktopActionFailure.preDispatchRefusal(
                reason: .invalidRequest,
                message: "Background drag requires distinct finite endpoints inside one exact snapshot window, " +
                    "a duration of 1...10000 milliseconds, and 1...96 samples.",
                hint: "Capture the exact window again; use explicit foreground mode for cross-window gestures.")
        }
        guard self.phases.isValid(pathLength: hypot(self.to.x - self.from.x, self.to.y - self.from.y)) else {
            throw DesktopActionFailure.preDispatchRefusal(
                reason: .invalidRequest,
                message: "Background drag holds accept 0...5000 milliseconds each, and a lift of 0...32 points " +
                    "shorter than the drag path; a hold after the lift requires a non-zero lift.",
                hint: "Lower the hold or lift values; every phase defaults to zero.")
        }
    }
}

@MainActor
public protocol ExactWindowDragServiceProtocol: UIAutomationServiceProtocol {
    var supportsExactWindowDrag: Bool { get }

    func dragExactWindow(
        _ request: ExactWindowDragRequest,
        boundTo processIdentity: ApplicationProcessIdentity?) async throws -> UIAutomationActionResult<Void>
}

extension UIAutomationService: ExactWindowDragServiceProtocol {
    public var supportsExactWindowDrag: Bool {
        true
    }

    public func dragExactWindow(
        _ request: ExactWindowDragRequest,
        boundTo processIdentity: ApplicationProcessIdentity? = nil) async throws -> UIAutomationActionResult<Void>
    {
        try await self.heldPointerLifecycle.drag(request: request, boundTo: processIdentity) {
            let detection = try await self.snapshotManager.getDetectionResult(snapshotId: request.snapshotID)
            let receipt = try DesktopOperationSnapshotReceiptValidator.captureReceipt(
                snapshotID: request.snapshotID,
                detectionResult: detection,
                requireExactWindow: true,
                processStartIdentityProvider: self.processStartIdentityProvider,
                exactWindowIdentityValidator: self.exactWindowIdentityValidator)
            guard receipt.exactWindow == request.target else {
                throw PeekabooError.snapshotStale("Drag target differs from its capture-owned exact-window receipt")
            }
        }
    }
}
