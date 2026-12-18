import CoreGraphics
import Foundation
import PeekabooFoundation
import Testing
@testable import PeekabooAutomationKit

/// Hold and lift phases for exact-window drag: event order, coordinates, and the virtual time of every event.
@Suite(.serialized)
@MainActor
struct ExactWindowDragPhasesTests {
    @Test
    func `phase free drag keeps the historical event and sleep sequence`() async throws {
        let recorder = TimelineRecorder()
        let fixture = try DragPhaseFixture(recorder: recorder)
        let request = fixture.request(phases: .none)
        #expect(request == fixture.request(phases: ExactWindowDragPhases()))
        _ = try await fixture.lifecycle.drag(request: request, boundTo: nil)

        #expect(recorder.types == [.mouseMoved, .leftMouseDown] + Array(repeating: .leftMouseDragged, count: 5) + [
            .leftMouseUp,
        ])
        let samples = (1...5).map { CGPoint(x: 80 + $0 * 20, y: 90 + $0 * 20) }
        #expect(recorder.points == [request.from, request.from] + samples + [request.to])
        // Exactly one duration/steps sleep before each sample and none anywhere else.
        #expect(recorder.sleeps.map(\.milliseconds) == Array(repeating: 20, count: 5))
        #expect(recorder.sleeps.map(\.eventsBefore) == [2, 3, 4, 5, 6])
        #expect(recorder.eventTimes == [0, 0, 20, 40, 60, 80, 100, 100])
        #expect(request.dispatchedUnitCount == 8)
        #expect(request.totalDurationMilliseconds == 100)
    }

    @Test
    func `hold lift path and release hold run in order at exact points and times`() async throws {
        let recorder = TimelineRecorder()
        let fixture = try DragPhaseFixture(recorder: recorder)
        let phases = ExactWindowDragPhases(
            holdBeforeMoveMilliseconds: 800,
            liftDistance: 10,
            holdAfterLiftMilliseconds: 300,
            holdBeforeReleaseMilliseconds: 400)
        // A vertical path keeps the lift point exact: 10 points straight down from the press.
        let request = fixture.request(to: CGPoint(x: 80, y: 190), phases: phases)
        let result = try await fixture.lifecycle.drag(request: request, boundTo: nil)

        #expect(recorder.types == [.mouseMoved, .leftMouseDown, .leftMouseDragged] +
            Array(repeating: .leftMouseDragged, count: 5) + [.leftMouseUp])
        let lift = CGPoint(x: 80, y: 100)
        let samples = [118.0, 136.0, 154.0, 172.0, 190.0].map { CGPoint(x: 80, y: $0) }
        #expect(recorder.points == [request.from, request.from, lift] + samples + [request.to])
        #expect(recorder.sleeps.map(\.milliseconds) == [800, 300, 20, 20, 20, 20, 20, 400])
        #expect(recorder.sleeps.map(\.eventsBefore) == [2, 3, 3, 4, 5, 6, 7, 8])
        // Press at 0, still until 800, lift, still until 1100, paced path to 1200, still until 1600, release.
        #expect(recorder.eventTimes == [0, 0, 800, 1120, 1140, 1160, 1180, 1200, 1600])
        #expect(request.dispatchedUnitCount == 9)
        #expect(result.outcome?.dispatchState.unitCount?.rawValue == 9)
        #expect(request.totalDurationMilliseconds == 1600)
        #expect(fixture.lifecycle.registeredOwnerCountForTesting == 0)
    }

    @Test
    func `holds without lift add stillness only at press and release`() async throws {
        let recorder = TimelineRecorder()
        let fixture = try DragPhaseFixture(recorder: recorder)
        let request = fixture.request(phases: .init(holdBeforeMoveMilliseconds: 600, holdBeforeReleaseMilliseconds: 250))
        _ = try await fixture.lifecycle.drag(request: request, boundTo: nil)

        let samples = (1...5).map { CGPoint(x: 80 + $0 * 20, y: 90 + $0 * 20) }
        #expect(recorder.points == [request.from, request.from] + samples + [request.to])
        #expect(recorder.sleeps.map(\.milliseconds) == [600, 20, 20, 20, 20, 20, 250])
        #expect(recorder.eventTimes == [0, 0, 620, 640, 660, 680, 700, 950])
        #expect(request.dispatchedUnitCount == 8)
    }

    @Test
    func `lift along a diagonal lands exactly lift distance from the press`() throws {
        let fixture = try DragPhaseFixture(recorder: TimelineRecorder())
        let request = fixture.request(phases: .init(liftDistance: 8))
        let lift = try #require(request.liftPoint)
        #expect(abs(hypot(lift.x - request.from.x, lift.y - request.from.y) - 8) < 1e-9)
        #expect(abs((lift.x - request.from.x) - (lift.y - request.from.y)) < 1e-9)
    }

    @Test
    func `cancelling during the hold before release still sends exactly one mouse up`() async throws {
        let recorder = TimelineRecorder()
        let gate = DragPhaseGate()
        let fixture = try DragPhaseFixture(recorder: recorder, blockOnMilliseconds: 400, gate: gate)
        let request = fixture.request(phases: .init(holdBeforeReleaseMilliseconds: 400))
        let task = Task { @MainActor in try await fixture.lifecycle.drag(request: request, boundTo: nil) }
        await gate.waitUntilEntered()
        task.cancel()
        gate.open()
        await #expect(throws: (any Error).self) { _ = try await task.value }
        #expect(recorder.types.filter { $0 == .leftMouseUp }.count == 1)
        #expect(recorder.points.last == request.to)
        #expect(fixture.lifecycle.registeredOwnerCountForTesting == 0)
    }

    @Test(arguments: [
        ExactWindowDragPhases(holdBeforeMoveMilliseconds: -1),
        ExactWindowDragPhases(holdBeforeMoveMilliseconds: 5001),
        ExactWindowDragPhases(holdBeforeReleaseMilliseconds: 5001),
        ExactWindowDragPhases(liftDistance: 33),
        ExactWindowDragPhases(liftDistance: -1),
        ExactWindowDragPhases(liftDistance: .nan),
        ExactWindowDragPhases(liftDistance: .infinity),
        ExactWindowDragPhases(holdAfterLiftMilliseconds: 100),
    ])
    func `out of range phases refuse before any event`(phases: ExactWindowDragPhases) async throws {
        let recorder = TimelineRecorder()
        let fixture = try DragPhaseFixture(recorder: recorder)
        await #expect(throws: DesktopActionFailure.self) {
            _ = try await fixture.lifecycle.drag(request: fixture.request(phases: phases), boundTo: nil)
        }
        #expect(recorder.types.isEmpty)
        #expect(fixture.lifecycle.registeredOwnerCountForTesting == 0)
    }

    @Test
    func `lift as long as the whole path refuses`() throws {
        let fixture = try DragPhaseFixture(recorder: TimelineRecorder())
        let request = fixture.request(to: CGPoint(x: 80, y: 100), phases: .init(liftDistance: 10))
        #expect(throws: DesktopActionFailure.self) { try request.validate() }
    }

    @Test
    func `longest phases stay inside the held pointer watchdog bound`() throws {
        let fixture = try DragPhaseFixture(recorder: TimelineRecorder())
        let request = ExactWindowDragRequest(
            snapshotID: "ps1_0123456789abcdef0123456789abcdef",
            target: fixture.target,
            from: CGPoint(x: 80, y: 90),
            to: CGPoint(x: 180, y: 190),
            durationMilliseconds: 10000,
            steps: 96,
            phases: .init(
                holdBeforeMoveMilliseconds: 5000,
                liftDistance: 32,
                holdAfterLiftMilliseconds: 5000,
                holdBeforeReleaseMilliseconds: 5000))
        try request.validate()
        #expect(Double(request.totalDurationMilliseconds) / 1000 + 2 <= 30)
    }

    @Test
    func `phase free requests keep the pre phase wire shape and old payloads decode`() throws {
        let fixture = try DragPhaseFixture(recorder: TimelineRecorder())
        let plain = fixture.request(phases: .none)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(plain)) as? [String: Any])
        #expect(object["phases"] == nil)
        #expect(Set(object.keys) == ["snapshotID", "target", "from", "to", "durationMilliseconds", "steps", "button"])
        #expect(try JSONDecoder().decode(ExactWindowDragRequest.self, from: encoder.encode(plain)) == plain)

        let phased = fixture.request(phases: .init(
            holdBeforeMoveMilliseconds: 700,
            liftDistance: 6,
            holdAfterLiftMilliseconds: 200,
            holdBeforeReleaseMilliseconds: 300))
        let decoded = try JSONDecoder().decode(ExactWindowDragRequest.self, from: encoder.encode(phased))
        #expect(decoded == phased)
        #expect(decoded.phases.holdBeforeMoveMilliseconds == 700)
    }
}

// MARK: - Support

private func wholeMilliseconds(_ duration: Duration) -> Int {
    let components = duration.components
    return Int((Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15).rounded())
}

@MainActor
private final class TimelineRecorder {
    struct Sleep: Equatable {
        let eventsBefore: Int
        let milliseconds: Int
    }

    private(set) var types: [CGEventType] = []
    private(set) var points: [CGPoint] = []
    private(set) var sleeps: [Sleep] = []
    private(set) var eventTimes: [Int] = []
    private var clock = 0

    func post(_ event: CGEvent) {
        self.types.append(event.type)
        self.points.append(event.location)
        self.eventTimes.append(self.clock)
    }

    func sleep(_ duration: Duration) {
        let milliseconds = wholeMilliseconds(duration)
        self.sleeps.append(.init(eventsBefore: self.types.count, milliseconds: milliseconds))
        self.clock += milliseconds
    }
}

@MainActor
private final class DragPhaseGate {
    private var entered = false
    private var isOpen = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var openWaiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        self.entered = true
        let waiters = self.enteredWaiters
        self.enteredWaiters.removeAll()
        waiters.forEach { $0.resume() }
        guard !self.isOpen else { return }
        await withCheckedContinuation { self.openWaiters.append($0) }
    }

    func waitUntilEntered() async {
        guard !self.entered else { return }
        await withCheckedContinuation { self.enteredWaiters.append($0) }
    }

    func open() {
        self.isOpen = true
        let waiters = self.openWaiters
        self.openWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}

@MainActor
private struct DragPhaseFixture {
    let lifecycle: ExactWindowHeldPointerLifecycle
    let target: UIAutomationTarget.ExactWindow

    init(recorder: TimelineRecorder, blockOnMilliseconds: Int? = nil, gate: DragPhaseGate? = nil) throws {
        let bounds = CGRect(x: 10, y: 20, width: 400, height: 300)
        let identity = WindowMutationIdentity(
            windowID: 88,
            ownerProcessIdentifier: 44001,
            ownerProcessStartIdentity: 77,
            capturedBounds: bounds)
        let route = WindowRoutedPointerDriver.RouteReceipt(
            identity: identity,
            bounds: bounds,
            screenPoint: CGPoint(x: 80, y: 90))
        let driver = WindowRoutedPointerDriver(
            hasPostEventAccess: { true },
            resolveRoute: { _, _, _ in route },
            routeIsCurrent: { _ in true },
            processGenerationIsCurrent: { _ in true },
            makeEvent: { specification, point in
                CGEvent(
                    mouseEventSource: nil,
                    mouseType: specification.type,
                    mouseCursorPosition: point,
                    mouseButton: specification.button)
            },
            stampWindowLocation: { _, _ in true },
            postSkyLight: { _, _ in false },
            postPublic: { event, _ in recorder.post(event) },
            resolveTransport: { _ in .publicCGEvent },
            sleep: { _ in })
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("drag-phase-tests-\(UUID().uuidString)", isDirectory: true)
        let now = Date(timeIntervalSinceReferenceDate: 10000)
        let monotonic = ContinuousClock.now
        self.lifecycle = ExactWindowHeldPointerLifecycle(
            laneCoordinator: DesktopOperationLaneCoordinator(coordinationRootURL: root),
            pointerDriver: driver,
            processStartIdentityProvider: { pid in pid == 55001 ? 9 : 77 },
            now: { now },
            monotonicNow: { monotonic },
            watchdogSleeper: { try await Task.sleep(for: .milliseconds(2)) },
            dragSleeper: { duration in
                recorder.sleep(duration)
                if let gate, wholeMilliseconds(duration) == blockOnMilliseconds {
                    await gate.enter()
                    try Task.checkCancellation()
                }
            })
        self.target = try UIAutomationTarget.ExactWindow(identity: identity, bounds: bounds)
    }

    func request(
        to: CGPoint = CGPoint(x: 180, y: 190),
        phases: ExactWindowDragPhases) -> ExactWindowDragRequest
    {
        ExactWindowDragRequest(
            snapshotID: "ps1_0123456789abcdef0123456789abcdef",
            target: self.target,
            from: CGPoint(x: 80, y: 90),
            to: to,
            durationMilliseconds: 100,
            steps: 5,
            phases: phases)
    }
}
