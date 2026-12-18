import Foundation
import MCP
import PeekabooAutomation
import TachikomaMCP

extension DragTool {
    func buildResponse(
        from: DragPointDescription,
        to: DragPointDescription,
        context: DragResponseContext) throws -> ToolResponse
    {
        let movement = context.movement
        let executionTime = context.executionTime
        let request = context.request
        let deltaX = to.point.x - from.point.x
        let deltaY = to.point.y - from.point.y
        let distance = sqrt(deltaX * deltaX + deltaY * deltaY)

        var message = """
        \(AgentDisplayTokens.Status.success) Dispatched drag from \(from.description) to \(to.description)
        """
        message += " using \(movement.profileName) profile"
        if let modifiers = request.modifiers, !modifiers.isEmpty {
            message += " with modifiers (\(modifiers))"
        }
        message += " over \(movement.duration)ms with \(movement.steps) steps"
        let phases = request.phases
        if !phases.isNone {
            message += " (hold before move \(phases.holdBeforeMoveMilliseconds)ms, " +
                "lift \(String(format: "%.1f", Double(phases.liftDistance)))pt, " +
                "hold after lift \(phases.holdAfterLiftMilliseconds)ms, " +
                "hold before release \(phases.holdBeforeReleaseMilliseconds)ms)"
        }
        message += " (distance: \(String(format: "%.1f", distance))px)"
        message += " in \(String(format: "%.2f", executionTime))s"
        message += ". Observe the target to verify the drop; delivery is unverified and unsafe to retry blindly."

        var metaData: [String: Value] = [
            "from": .object([
                "x": .double(Double(from.point.x)),
                "y": .double(Double(from.point.y)),
                "description": .string(from.description),
            ]),
            "to": .object([
                "x": .double(Double(to.point.x)),
                "y": .double(Double(to.point.y)),
                "description": .string(to.description),
            ]),
            "duration": .double(Double(movement.duration)),
            "steps": .double(Double(movement.steps)),
            "profile": .string(movement.profileName),
            "distance": .double(distance),
            "execution_time": .double(executionTime),
        ]

        if !phases.isNone {
            metaData["hold_before_move_ms"] = .double(Double(phases.holdBeforeMoveMilliseconds))
            metaData["lift_distance"] = .double(Double(phases.liftDistance))
            metaData["hold_after_lift_ms"] = .double(Double(phases.holdAfterLiftMilliseconds))
            metaData["hold_before_release_ms"] = .double(Double(phases.holdBeforeReleaseMilliseconds))
        }

        if let modifiers = request.modifiers {
            metaData["modifiers"] = .string(modifiers)
        }

        if let toApp = request.targetApp {
            metaData["target_app"] = .string(toApp)
        }
        if let invalidatedSnapshotID = context.invalidatedSnapshotID {
            metaData["invalidated_snapshot"] = .string(invalidatedSnapshotID)
        }
        metaData = try MCPDesktopTargetMetadataProjector.fields(context.actionResult.targetIdentity, merging: metaData)

        let summary = ToolEventSummary(
            targetApp: request.targetApp ?? to.targetApp ?? from.targetApp,
            windowTitle: to.windowTitle ?? from.windowTitle,
            elementRole: to.elementRole ?? from.elementRole,
            elementLabel: to.elementLabel ?? from.elementLabel,
            actionDescription: "Drag",
            coordinates: ToolEventSummary.Coordinates(
                x: Double(to.point.x),
                y: Double(to.point.y)),
            pointerProfile: movement.profileName,
            pointerDistance: Double(distance),
            pointerDirection: pointerDirection(from: from.point, to: to.point),
            pointerDurationMs: Double(movement.duration),
            notes: "from \(from.description) to \(to.description)")

        let meta = try MCPToolResponseMetadataProjector.metadata(
            merging: metaData,
            outcome: context.actionResult.outcome)
        let metaValue = ToolEventSummary.merge(summary: summary, into: meta)

        return ToolResponse(content: [.text(text: message, annotations: nil, _meta: nil)], meta: metaValue)
    }
}
