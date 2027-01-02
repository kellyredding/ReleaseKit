import Foundation

/// A release key, asked for in the app's own shell: through its key source, or from 1Password at this machine
/// without one (rkse_obtain, scripts/signing-env.sh). The password comes back over the shell's own pipe, and is
/// left in neither.
final class SigningKey {
    struct Request: Equatable {
        /// What is signed, and which version of it, to the key source and whoever approves.
        var label: String, what: String
        var place: SigningSettings.Place
        /// The key file's field in the item, which its password is beside.
        var field: String
        /// Where the key goes, in the signing's own folder.
        var file: String
    }
    struct Got { var password: String, remote: Bool, source: String }

    private let shell: AppShell, name: String
    /// The shell's own TMPDIR while it has another, nil in it for one that was unset.
    private var temporary: String??
    private var report: Int?
    /// What a key source that gave the key is told of how the signing ended.
    var outcome: [String]

    /// NAME is the signing's. From here on, however the command ends, a key source that gave a key is told, last
    /// of all, how the signing ended. So this is made before whatever removes the key.
    init(_ shell: AppShell, name: String, failing: String) throws {
        (self.shell, self.name, outcome) = (shell, name, ["failed", failing])
        // No key has come from anywhere yet, whatever the caller's shell says.
        try shell.set("RK_KEY_VIA", "", exported: false)
        report = Ending.shared.add { [self] in
            guard (try? shell.value("RK_KEY_VIA")) == "remote" else { return }
            _ = try? shell.run("rkse_report", [name] + outcome, .aside, input: .own, output: .own, errors: .own)
        }
    }
    /// Takes away FOLDER, which a release key was in, or says that it is still there.
    static func remove(_ folder: String, _ complain: (String) -> Void) {
        do { try Files.remove(folder) } catch { complain("\(folder) couldn't be removed, and may hold the release key: remove it.\n") }
    }
    /// The functions that ask for a key, and the wait and the loader a key source is given, in SHELL.
    static func load(_ shell: AppShell, scripts: String) throws {
        if try shell.defines("rkse_obtain") { return }
        let status = try shell.run(".", ["\(scripts)/signing-env.sh"], .answer, input: .own, output: .own, errors: .own)
        guard status == 0, !shell.ended else { throw Stop("the scripts that ask for the key couldn't be read, so nothing was signed.") }
    }
    /// Tells it now.
    func settle() {
        if let report { Ending.shared.drop(report) }
        report = nil
    }

    /// A refusal is a Stop of the key source's own status, with no words: whoever refused has said its own.
    func obtain(_ request: Request) throws -> Got {
        // What getting it leaves there, op's errors among it, goes with the folder however the signing ends.
        temporary = .some(try shell.value("TMPDIR"))
        try shell.set("TMPDIR", (request.file as NSString).deletingLastPathComponent, exported: true)
        // In the shell itself and bare, so `set -e` holds in the key source, and its status is the signing's.
        let status = try shell.run("rkse_obtain", [name, request.label, request.what, request.file, request.place.account, request.place.item.reference, request.field],
                                   .shell, input: .own, output: .own, errors: .own)
        guard status == 0, !shell.ended else { throw Stop("", status: status == 0 ? 1 : status) }
        giveBack()
        let names = ["RK_KEY_PASSWORD", "rkse_password"]
        let values = try shell.values(names + ["RK_KEY_VIA", "RK_KEY_SOURCE_NAME"])
        for name in names { try shell.unset(name) }
        func value(_ name: String) -> String? { values[name].flatMap { $0.isEmpty ? nil : $0 } }
        guard let via = value("RK_KEY_VIA"), ["local", "remote"].contains(via) else { throw AppHalf.Gone() }
        return Got(password: value(names[0]) ?? value(names[1]) ?? "", remote: via == "remote", source: value("RK_KEY_SOURCE_NAME") ?? "the key source")
    }

    /// The shell's own TMPDIR again, once: what a hook sets later stays.
    func giveBack() {
        guard let own = temporary else { return }
        temporary = nil
        if let own { try? shell.set("TMPDIR", own, exported: false) } else { try? shell.unset("TMPDIR") }
    }
}
