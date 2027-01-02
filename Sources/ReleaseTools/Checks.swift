import Foundation

/// What an app says of itself, and what its checks ask.
extension Command {
    /// The folder three above the kit's scripts.
    private static func app(_ arguments: [String]) -> String {
        URL(fileURLWithPath: arguments.first ?? "").deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
    }

    static let checks = [
        Command(name: "settings", run: SettingsCommand.run),
        Command(name: "source-file", run: SourceFile.command),
        Command(name: "gate-record") { arguments, world in
            guard let scripts = arguments.first else { return say(Outcome(status: 2, err: GateCommand.usage)) }
            return say(GateCommand(scripts: scripts, world: world).run(Array(arguments.dropFirst())))
        },
        Command(name: "keychain-list-guard", run: KeychainGuard.command),
        // Each in the app the scripts, the first word, are vendored into.
        Command(name: "hooks-on") { arguments, world in say(HooksOn(app: app(arguments), world: world).run()) },
        Command(name: "scripts-lint") { arguments, world in say(ScriptsLint(app: app(arguments), world: world).run()) },
        Command(name: "install-guard") { arguments, world in say(InstallGuard.run(arguments, world)) },
        Command(name: "git-credentials") { arguments, world in say(GitCredentials.run(arguments, world)) },
        Command(name: "build-lines") { arguments, world in say(BuildLines.run(arguments, world)) },
        Command(name: "js-check") { arguments, world in say(JavaScriptCheck.run(arguments, world)) },
        Command(name: "sweep") { arguments, world in
            Ending.shared.command {
                let kit = URL(fileURLWithPath: arguments.first ?? "").deletingLastPathComponent().path
                return say(Sweep(kit: kit, world: world).run(Array(arguments.dropFirst())) { try Scratch.folder("releasekit-sweep", world.environment) })
            }
        },
        Command(name: "wiring-check", run: WiringCheck.command),
        Command(name: "device-push", run: DevicePush.command),
        // WHO ROOT package|push RELEASE-BRANCH, for the core that is still shell.
        Command(name: "checkout-current") { arguments, world in
            guard arguments.count == 4 else { return 2 }
            return CheckoutCurrent.check(arguments[1], for: arguments[2] == "push" ? .push : .package, who: arguments[0], release: arguments[3], world) ? 0 : 1
        },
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
