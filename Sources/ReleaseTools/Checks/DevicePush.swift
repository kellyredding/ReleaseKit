import CryptoKit
import Foundation

/// Puts the app's latest build on a client device over USB in one step (scripts/device-push.sh says all the app
/// sets): builds it only when there is none yet, when it is older than what it is built from, or when it isn't
/// signed with the release key; installs it unless the device already has that very build; then opens it.
///
/// It never stops adb's server or a build tool's daemon: a device attached over the network drops with adb's
/// server, and a daemon is the developer's.
struct DevicePush {
    struct Settings {
        var package = "", artifact = "", sources: [String] = [], launch = "", serial = ""
        /// The release key's certificate SHA-256, or none for a build no release key signs.
        var certificate = "", name = ""
        /// Both where the app names them.
        var adb = "", apksigner = ""

        static let names = ["RK_DEVICE_PACKAGE", "RK_DEVICE_ARTIFACT", "RK_DEVICE_LAUNCH", "RK_DEVICE_CERT_SHA256", "RK_KEYSTORE_CERT_SHA256", "RK_DEVICE_ADB", "RK_DEVICE_APKSIGNER",
                            "RK_DEVICE_SERIAL", "RK_DEVICE_DISPLAY_NAME", "RK_DISPLAY_NAME", "RK_TOOL"]

        init() {}
        init(_ values: [String: String], sources: [String]) {
            func first(_ names: String...) -> String { names.compactMap { values[$0]?.nonEmpty }.first ?? "" }
            package = first("RK_DEVICE_PACKAGE")
            artifact = first("RK_DEVICE_ARTIFACT")
            self.sources = sources
            launch = first("RK_DEVICE_LAUNCH").nonEmpty ?? (package.isEmpty ? "" : "\(package)/.MainActivity")
            serial = first("RK_DEVICE_SERIAL")
            certificate = first("RK_DEVICE_CERT_SHA256", "RK_KEYSTORE_CERT_SHA256")
            name = first("RK_DEVICE_DISPLAY_NAME", "RK_DISPLAY_NAME", "RK_TOOL", "RK_DEVICE_PACKAGE")
            (adb, apksigner) = (first("RK_DEVICE_ADB"), first("RK_DEVICE_APKSIGNER"))
        }

        /// Each that can't be taken. BUILDS and CONNECTS are whether the app defines each hook.
        func faults(builds: Bool, connects: Bool, arguments: [String], isThere: (String) -> Bool) -> [String] {
            func isName(_ text: some StringProtocol) -> Bool { !text.isEmpty && text.utf8.allSatisfy { $0.isWordByte || $0 == 0x2E } }
            var faults: [String] = []
            if package.isEmpty { faults.append("RK_DEVICE_PACKAGE is unset: the app's package name on the device") }
            else if !isName(package) { faults.append("RK_DEVICE_PACKAGE is not a package name: \(package)") }
            if artifact.isEmpty { faults.append("RK_DEVICE_ARTIFACT is unset: the build's file") }
            if sources.isEmpty { faults.append("RK_DEVICE_SOURCES is unset: what the build is made from") }
            faults += sources.filter { !isThere($0) }.map { "RK_DEVICE_SOURCES names \($0), which isn't there" }
            if certificate.isEmpty { faults.append("no release key is pinned: set RK_DEVICE_CERT_SHA256 (or RK_KEYSTORE_CERT_SHA256), or none for a build no release key signs") }
            else if certificate != "none", certificate.utf8.count != 64 || !certificate.utf8.allSatisfy({ $0.isDigit || (0x61...0x66).contains($0) }) {
                faults.append("RK_DEVICE_CERT_SHA256 is not a SHA-256 in lower case without colons, nor none")
            }
            let parts = launch.split(separator: "/", omittingEmptySubsequences: false)
            if !launch.isEmpty, parts.count != 2 || !parts.allSatisfy(isName) { faults.append("RK_DEVICE_LAUNCH is not PACKAGE/ACTIVITY: \(launch)") }
            if !builds { faults.append("the app defines no rk_device_build, which builds RK_DEVICE_ARTIFACT") }
            if !connects, !arguments.isEmpty { faults.append("takes no arguments without rk_device_connect, not: \(arguments.joined(separator: " "))") }
            return faults
        }
    }

    /// The app's own hooks: how each ended, and what rk_device_connect printed; nil for one it has none of.
    struct Hooks {
        var connect: (() throws -> (status: Int32, out: String))?
        var build: () throws -> Int32
    }
    /// What ends the push by a status of its own, the hook's or adb's, and a line where nothing has said why.
    struct Failed: Error, Equatable { let status: Int32, words: String? }

    let settings: Settings, hooks: Hooks
    /// Where a path of the settings is from, and where the SDK and PATH's tools are.
    let world: World
    /// A tool's answer, with no input; SHOWN, its words are the terminal's.
    let tool: (_ words: [String], _ shown: Bool) -> Answer?
    /// A line of the push's own.
    let say: (String) -> Void

    private static func lines(_ answer: Answer?) -> [String] { RawText.decode(answer?.out ?? []).replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") }

    /// Each tool: the app's setting, else the SDK's under ANDROID_HOME, else PATH's.
    func find(_ name: String, _ given: String) -> String? {
        if given.isEmpty, let sdk = world.setting("ANDROID_HOME") {
            let tools = (try? FileManager.default.contentsOfDirectory(atPath: "\(sdk)/build-tools")) ?? []
            func numbers(_ version: String) -> [Int] { version.split(separator: ".").prefix(3).map { Int($0.prefix { $0.isNumber }) ?? 0 } }
            let places = name == "adb" ? ["\(sdk)/platform-tools/adb"]
                : tools.sorted { numbers($1).lexicographicallyPrecedes(numbers($0)) }.map { "\(sdk)/build-tools/\($0)/\(name)" }
            if let found = places.first(where: { access($0, X_OK) == 0 }) { return found }
        }
        let asked = given.nonEmpty ?? name
        return asked.contains("/") ? (access(world.path(asked), X_OK) == 0 ? asked : nil) : Programs.find(asked, path: world.environment["PATH"] ?? "")
    }

    /// Throws a Refusal, or a Failed.
    func run() throws {
        guard let adb = find("adb", settings.adb) else {
            throw Refusal("can't find adb, the device bridge, at \(settings.adb.nonEmpty ?? "adb"); install the platform tools, or set ANDROID_HOME to the SDK holding them, or RK_DEVICE_ADB to it.")
        }
        var signer = ""
        if settings.certificate != "none" {
            guard let found = find("apksigner", settings.apksigner) else {
                throw Refusal("can't find apksigner, which reads the build's signature, at \(settings.apksigner.nonEmpty ?? "apksigner"); install the build tools, or set ANDROID_HOME to the SDK holding them, or RK_DEVICE_APKSIGNER to it.")
            }
            signer = found
        }
        let (serial, device) = try attached(adb)
        say("== \(device) (\(serial))")
        try build { isSigned(signer) }
        try install(adb, serial, device)

        let started = Self.lines(tool([adb, "-s", serial, "shell", "am", "start", "-n", settings.launch], false).map { Answer(status: $0.status, out: $0.out + $0.said) })
        if let error = started.first(where: { $0.contains("Error") }) { throw Refusal("the device couldn't open \(settings.launch): \(error)") }
        say("== opened \(settings.name) on \(device)")
        if serial.contains(":") || serial.hasSuffix("._adb-tls-connect._tcp") { say("Turn wireless debugging off on the device when you're done with it.") }
    }

    private func attached(_ adb: String) throws -> (serial: String, name: String) {
        if let connect = hooks.connect {
            let found = try connect()
            guard found.status == 0 else { throw Failed(status: found.status, words: nil) }
            let words = found.out.components(separatedBy: "\n")[0].split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard !words[0].isEmpty else { throw Refusal("no device was found to install on.") }
            return (words[0], words.count > 1 ? words[1].nonEmpty ?? words[0] : words[0])
        }
        let listed = Self.lines(tool([adb, "devices"], false)).map { $0.components(separatedBy: "\t") }.filter { $0.count == 2 }
        let ready = listed.filter { $0[1] == "device" }.map { $0[0] }, unready = listed.filter { $0[1] == "unauthorized" }.map { $0[0] }
        func unallowed(_ serial: String) -> Refusal { Refusal("the device \(serial) hasn't allowed USB debugging from this computer; unlock it, allow it, and run this again.") }
        let serial: String
        if let wanted = settings.serial.nonEmpty {
            if unready.contains(wanted) { throw unallowed(wanted) }
            guard ready.contains(wanted) else { throw Refusal("the device RK_DEVICE_SERIAL names, \(wanted), isn't attached.") }
            serial = wanted
        } else if ready.count == 1 { serial = ready[0] } else if ready.count > 1 {
            throw Refusal("\(ready.count) devices are attached (\(ready.joined(separator: " "))); set RK_DEVICE_SERIAL to the one to install on.")
        } else if let first = unready.first { throw unallowed(first) } else {
            throw Refusal("no device is attached; connect one over USB with USB debugging on, and run this again.")
        }
        return (serial, Self.lines(tool([adb, "-s", serial, "shell", "getprop", "ro.product.model"], false))[0].nonEmpty ?? serial)
    }

    /// Whether the build's signature names the release key's certificate.
    private func isSigned(_ signer: String) -> Bool {
        if settings.certificate == "none" { return true }
        let answer = tool([signer, "verify", "--print-certs", settings.artifact], false)
        return answer?.status == 0 && Self.lines(answer).contains { $0.hasSuffix(" certificate SHA-256 digest: \(settings.certificate)") }
    }

    /// Whether a file under one of the sources is newer than the build; nil where they can't all be looked at.
    static func isStale(_ artifact: String, _ sources: [String], from folder: String) -> Bool? {
        func whole(_ path: String) -> String { path.hasPrefix("/") ? path : "\(folder)/\(path)" }
        var built = stat()
        guard stat(whole(artifact), &built) == 0 else { return nil }
        func look(_ path: String) -> Bool? {
            var about = stat()
            guard lstat(path, &about) == 0 else { return nil }
            if about.st_mode & S_IFMT == S_IFREG {
                return (about.st_mtimespec.tv_sec, about.st_mtimespec.tv_nsec) > (built.st_mtimespec.tv_sec, built.st_mtimespec.tv_nsec)
            }
            guard about.st_mode & S_IFMT == S_IFDIR else { return false }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
            var all: Bool? = false
            for name in names { switch look("\(path)/\(name)") { case true?: return true; case nil: all = nil; case false?: break } }
            return all
        }
        var all: Bool? = false
        for source in sources { switch look(whole(source)) { case true?: return true; case nil: all = nil; case false?: break } }
        return all
    }

    private func build(_ isSigned: () -> Bool) throws {
        let artifact = world.path(settings.artifact)
        let why: String? = if !Choices.isFile(artifact) { "there is none yet" } else {
            switch Self.isStale(artifact, settings.sources, from: world.folder) {
            case nil: "its sources couldn't all be looked at, so it may be older than them"
            case true?: "it is older than its sources"
            case false?: isSigned() ? nil : "it isn't signed with the release key"
            }
        }
        guard let why else { return say("== the build is current") }
        say("== building \(settings.name): \(why)")
        // Gone first, so what is there afterwards is this build's: one that fails without saying so would
        // otherwise leave the old one to be installed.
        unlink(artifact)
        guard access(artifact, F_OK) != 0 else { throw Refusal("the build already at \(settings.artifact) couldn't be removed; nothing was installed.") }
        let status = try hooks.build()
        guard status == 0 else {
            throw Failed(status: status, words: "the build failed (above); nothing was installed.")
        }
        guard Choices.isFile(artifact) else { throw Refusal("the build wrote nothing at \(settings.artifact); nothing was installed.") }
        guard isSigned() else { throw Refusal("the new build isn't signed with the release key, whose certificate is \(settings.certificate); nothing was installed.") }
    }
    private func install(_ adb: String, _ serial: String, _ device: String) throws {
        // The device's copy, by its checksum. A package that isn't installed answers with a failure, read here
        // as no copy.
        let path = Self.lines(tool([adb, "-s", serial, "shell", "pm", "path", settings.package], false)).first { $0.hasPrefix("package:") }.map { String($0.dropFirst(8)) } ?? ""
        let theirs = path.isEmpty ? "" : Names.words(Self.lines(tool([adb, "-s", serial, "shell", "sha256sum", path], false))[0]).first ?? ""
        let ours = (try? Files.read(world.path(settings.artifact))).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? ""
        if !ours.isEmpty, ours == theirs { return say("== \(device) already has this build") }
        let status = tool([adb, "-s", serial, "install", "-r", settings.artifact], true)?.status ?? 127
        guard status == 0 else { throw Failed(status: status, words: "the device didn't take the build (adb said why, above).") }
    }

    /// `releasekit device-push SCRIPTS WHO ARG...`, from the app's push script, WHO, through
    /// scripts/device-push.sh: 0 once the app is open; 2 for a setting or an argument it can't take; 1 for a
    /// refusal; or the status of the hook, or of adb's install, that failed.
    static func command(_ words: [String], _ world: World) -> Int32 {
        guard words.count >= 2 else { return 2 }
        let (scripts, who, arguments) = (words[0], words[1], Array(words.dropFirst(2)))
        return AppHalf.command(who, world) { half in
            func refused(_ lines: [String], _ status: Int32) -> Int32 { lines.forEach { Command.write("\(who): \($0)\n", to: 2) }; return status }
            let root: String?
            do { root = try half.share(who: who, scripts: scripts, home: world.environment["HOME"]) } catch let refusal as Refusal { return refused([refusal.words], 2) }
            let settings = Settings(try half.values(Settings.names), sources: try half.list("RK_DEVICE_SOURCES")), connects = try half.defines("rk_device_connect")
            let faults = settings.faults(builds: try half.defines("rk_device_build"), connects: connects, arguments: arguments) { access(world.path($0), F_OK) == 0 }
            guard faults.isEmpty else { return refused(faults, 2) }
            // Before the device is looked for, which may ask the person something. None in ReleaseKit's own checkout.
            if let root, !CheckoutCurrent.check(root, for: .push, who: who, release: try half.value("RK_RELEASE_BRANCH"), world) { return 1 }
            let connect: (() throws -> (status: Int32, out: String))? = connects ? {
                let said = try half.said(by: "rk_device_connect", arguments)
                return (said.status, RawText.decode(said.out))
            } : nil
            let push = DevicePush(settings: settings, hooks: Hooks(connect: connect, build: { try half.run("rk_device_build", [], .aside) }), world: world, tool: { words, shown in
                let path = words[0].contains("/") ? world.path(words[0]) : words[0]
                return Programs.run(path, Array(words.dropFirst()), in: world.folder, out: shown ? .own : .back, said: shown ? .own : .back)
            }, say: { Command.write($0 + "\n", to: 1) })
            do { try push.run(); return 0 } catch let failed as Failed { return refused(failed.words.map { [$0] } ?? [], failed.status) }
        }
    }
}
