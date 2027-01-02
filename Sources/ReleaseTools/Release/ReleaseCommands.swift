extension Command {
    /// What a release is asked by: scripts/release-core.sh, and scripts/approval.sh, whose functions an app's
    /// own approval calls.
    static let releasing = [
        Command(name: "approval") { arguments, world in say(Approval.run(arguments, world, terminal: Approval.terminal)) },
        Command(name: "release", run: Release.command),
    ]
}
