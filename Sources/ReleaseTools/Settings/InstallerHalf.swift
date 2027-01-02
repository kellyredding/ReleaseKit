import CryptoKit
import Foundation
import Security

/// An assembled installer's own half, install.app.sh at the app's root, which sets names and defines hooks
/// and runs nothing else at its top level. It is bash, so one bash, of nothing else, reads it.
enum InstallerHalf {
    /// The names it shares with the app's scripts, which the app sets once, there: the app's names, where it
    /// runs, what it installs, the identity its installer may pin by name and whether it registers its
    /// bundles with Launch Services. The pin itself is not among them: RK_CERTIFICATE is read where signing
    /// reads it, and RK_RELEASE_SHA1, which bin/assemble writes, never.
    static let shared = ["RK_TOOL", "RK_DISPLAY_NAME", "RK_REPO", "RK_ASSET", "RK_IDENTITY", "RK_MIN_MACOS", "RK_ARCHS",
                         "RK_BINARIES", "RK_HELPERS", "RK_PRIVACY_GRANTS", "RK_LAUNCH_SERVICES"]

    static func isThere(_ root: String) -> Bool { Choices.isFile("\(root)/install.app.sh") }

    /// A file it can't open, or stops reading at a syntax error or a heredoc never closed, gives every name
    /// as empty as one that sets none. So the last line it is given sets that one (after IFS's third
    /// character, a line break).
    private static let reader = #"set +eu; { rkv_open=1; ! IFS= read -r -d "" rkv_text || rkv_open=; } 2>/dev/null <"$1"; eval "$rkv_text${IFS:2}rkv_whole=\$rkv_open" >/dev/null 2>&1; shift; for rkv_name in "$@"; do printf "%s\0" "${!rkv_name-}"; done; printf "%s\0" "$rkv_whole""#

    /// Each name's value, empty for one it doesn't set; nil when the file wasn't read to its end.
    static func values(_ root: String, _ names: [String], home: String?) -> [String]? {
        guard let answer = Programs.run("/bin/bash", ["-c", reader, "_", "\(root)/install.app.sh"] + names,
                                        environment: ["HOME": home ?? "", "PATH": "/usr/bin:/bin"]), answer.status == 0, answer.out.last == 0 else { return nil }
        let words = answer.out.dropLast().split(separator: 0, omittingEmptySubsequences: false).map { RawText.decode($0) }
        return words.count == names.count + 1 && words.last == "1" ? words.dropLast() : nil
    }

    /// What each name the two may set comes to, THERE its installer's half's and HERE its scripts': the
    /// installer's where the scripts set none. Set in both, they must be the same words, so the build and
    /// the installer never disagree. Only the names that change.
    static func merged(_ names: [String], here: [String: String], there: [String], who: String) throws -> [String: String] {
        var taken: [String: String] = [:]
        for (name, value) in zip(names, there) where !Names.words(value).isEmpty {
            let own = here[name] ?? ""
            if Names.words(own).isEmpty {
                taken[name] = value
            } else if Names.words(own) != Names.words(value) {
                throw Refusal("\(name) is '\(own)' in the app's settings but '\(value)' in install.app.sh: set it once, in install.app.sh, which \(who) reads it from.")
            }
        }
        return taken
    }

    /// The same of the app at ROOT: nothing with installer=own or no install.app.sh, as the app then sets
    /// each where its scripts see it. A file that couldn't be read whole sets nothing here; `Pin` refuses it.
    static func taken(_ root: String, _ names: [String] = shared, here: [String: String], who: String, home: String?) throws -> [String: String] {
        guard try Choices(at: root)[.installer] == "assembled", isThere(root) else { return [:] }
        return try merged(names, here: here, there: values(root, names, home: home) ?? [], who: who)
    }
}

/// The certificate an installer is pinned to.
struct Pin: Equatable {
    /// Both nil where it pins nothing. The file is as install.app.sh names it, under the app's root.
    var certificate: String?, sha1: String?

    /// What the installer of the app at ROOT holds: only a file read to its end can say it pins nothing.
    init(at root: String, home: String?) throws {
        guard InstallerHalf.isThere(root) else { throw Refusal("install.app.sh isn't there, so whether the installer pins a certificate isn't known.") }
        guard let values = InstallerHalf.values(root, ["RK_CERTIFICATE", "RK_RELEASE_SHA1"], home: home) else {
            throw Refusal("install.app.sh couldn't be read whole, so whether it pins a certificate isn't known. A syntax error in it, or an exit at its top level, ends the reading early.")
        }
        guard !values[0].isEmpty else { sha1 = values[1].isEmpty ? nil : values[1]; return }
        let named = values[0]
        guard values[1].isEmpty else { throw Refusal("install.app.sh sets both RK_CERTIFICATE and RK_RELEASE_SHA1: keep RK_CERTIFICATE alone, and bin/assemble writes its SHA-1.") }
        guard !named.hasPrefix("/"), !"/\(named)/".contains("/../") else { throw Refusal("install.app.sh's RK_CERTIFICATE is \(named): it takes a path under the app's root.") }
        guard Choices.isFile("\(root)/\(named)") else { throw Refusal("install.app.sh's RK_CERTIFICATE names \(named), which isn't there.") }
        guard let bytes = try? Files.read("\(root)/\(named)") else { throw Refusal("the SHA-1 of \(named) couldn't be worked out, so the pin isn't known.") }
        guard let sum = Self.sha1(der: bytes) else { throw Refusal("\(named) isn't a DER certificate.") }
        (certificate, sha1) = (named, sum)
    }

    /// The SHA-1 of a DER certificate, upper case without colons: what the installer and verification hash a
    /// signature's extracted certificate to. Nil where the bytes aren't one.
    static func sha1(der bytes: Bytes) -> String? {
        guard SecCertificateCreateWithData(nil, Data(bytes) as CFData) != nil else { return nil }
        return Insecure.SHA1.hash(data: bytes).map { String(format: "%02X", $0) }.joined()
    }
}

/// `releasekit settings`, for the scripts that are still shell (scripts/settings.sh): each answer's words
/// ended by a NUL, or 2 with why on stderr.
enum SettingsCommand {
    static func run(_ words: [String], _ world: World) -> Int32 {
        func say(_ words: [String]) -> Int32 { Command.write(words.map { $0 + "\0" }.joined(), to: 1) ? 0 : 2 }
        let who = words.count > 1 ? words[1] : "releasekit"
        do {
            switch (words.first, words.count) {
            case ("check", 3):
                let faults = try Choices(at: words[2]).faults(who: who)
                Command.write(faults.map { $0 + "\n" }.joined(), to: 2)
                return faults.isEmpty ? 0 : 2
            case ("choice", 3):
                guard let key = Choices.Key(rawValue: words[1]) else { return say([""]) }
                return say([try Choices(at: words[2])[key]])
            case ("archs", 3): return say([try Names.archs(words[2])])
            case ("certificate", 2):
                guard Choices.isFile(words[1]) else { return 1 }
                guard let bytes = try? Files.read(words[1]) else { return 2 }
                return Pin.sha1(der: bytes).map { say([$0]) } ?? 1
            case ("pins", 3):
                let pin = try Pin(at: words[2], home: world.environment["HOME"])
                return say([pin.certificate ?? "", pin.sha1 ?? ""])
            case ("taken", 4...):
                // Each name, then its value here.
                let given = Array(words[3...]), names = stride(from: 0, to: given.count - 1, by: 2).map { given[$0] }
                let here = Dictionary(zip(names, stride(from: 1, to: given.count, by: 2).map { given[$0] })) { $1 }
                let taken = try InstallerHalf.taken(words[2], names, here: here, who: who, home: world.environment["HOME"])
                return say(names.flatMap { name in taken[name].map { [name, $0] } ?? [] })
            default:
                Command.write("releasekit settings: it is asked by scripts/settings.sh alone\n", to: 2)
                return 2
            }
        } catch {
            Command.write("\(who): \((error as? Refusal)?.words ?? "the app's settings couldn't be read")\n", to: 2)
            return 2
        }
    }
}
