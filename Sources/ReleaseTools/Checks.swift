/// What an app says of itself, and what its checks ask.
extension Command {
    static let checks = [
        Command(name: "settings", run: SettingsCommand.run),
        Command(name: "lock", run: Lock.command),
        Command(name: "source-file", run: SourceFile.command),
        Command(name: "gate-record") { arguments, world in
            guard let scripts = arguments.first else { return say(Outcome(status: 2, err: GateCommand.usage)) }
            return say(GateCommand(scripts: scripts, world: world).run(Array(arguments.dropFirst())))
        },
        Command(name: "gates") { arguments, world in say(GatesCommand.run(arguments, world)) },
        // One hook of an app's own by itself, and rk_after_it as its clean-up.
        Command(name: "hook") { arguments, world in
            AppHalf.command("hook", world) { half in
                guard let hook = arguments.first else { throw Refusal("it takes a hook of the app's and its words") }
                Ending.shared.add { if (try? half.defines("rk_after_it")) == true { _ = try? half.run("rk_after_it", [], .aside) } }
                return try half.run(hook, Array(arguments.dropFirst()), .shell)
            }
        },
    ]
}
