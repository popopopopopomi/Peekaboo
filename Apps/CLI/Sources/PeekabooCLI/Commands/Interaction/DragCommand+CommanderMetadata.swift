import Commander

extension DragCommand: CommanderSignatureProviding {
    static func commanderSignature() -> CommandSignature {
        CommandSignature(
            options: [
                .commandOption(
                    "from",
                    help: "Starting element ID or coordinates as 'x,y'"
                ),
                .commandOption(
                    "to",
                    help: "Target element ID or coordinates as 'x,y'"
                ),
                .commandOption(
                    "toApp",
                    help: "Target application (e.g., 'Trash', 'Finder')"
                ),
                .commandOption(
                    "snapshot",
                    help: "Snapshot ID for element resolution, or 'latest'"
                ),
                .commandOption(
                    "duration",
                    help: "Drag duration; bare values are milliseconds, or use ms/s suffixes"
                ),
                .commandOption(
                    "steps",
                    help: "Number of intermediate steps"
                ),
                .commandOption(
                    "holdBeforeMove",
                    help: "Background only: stay still after pressing, before moving (0...5000ms)"
                ),
                .commandOption(
                    "liftDistance",
                    help: "Background only: points of one short first move toward the destination (0...32)"
                ),
                .commandOption(
                    "holdAfterLift",
                    help: "Background only: stay still after the lift move (0...5000ms; needs --lift-distance)"
                ),
                .commandOption(
                    "holdBeforeRelease",
                    help: "Background only: stay still at the destination before releasing (0...5000ms)"
                ),
                .commandOption(
                    "modifiers",
                    help: "Comma-separated modifiers: cmd,shift,option,ctrl,fn"
                ),
                .commandOption(
                    "button",
                    help: "Mouse button to hold during drag (left or right)"
                ),
                .commandOption(
                    "profile",
                    help: "Movement profile (linear or human)"
                ),
            ],
            optionGroups: InteractionTargetOptions.withFocus()
        )
    }
}
