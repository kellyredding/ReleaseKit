import XCTest
@testable import ReleaseTools

/// What an app says of itself: its choices, its names, its installer's half and the pin in it, and where it is.
final class SettingsTests: ToolsTestCase {
    private func choices(_ lines: String...) -> Choices { Choices(text: Bytes(lines.joined(separator: "\n").utf8)) }

    func testChoices() throws {
        let none = choices()
        XCTAssertEqual(Choices.Key.allCases.map { none[$0] }, ["assembled", "true", "none", "gh", "op", "kit", "refused"])
        XCTAssertEqual(none.faults(who: "x"), [])
        let some = choices("# a comment", "", "fetch=curl", "installer=own", "fetch=", "local_sign=auto")
        XCTAssertEqual([some[.installer], some[.fetch], some[.local_sign]], ["own", "gh", "auto"], "an empty one is its default, and a last line needs no break")
        for key in Choices.Key.allCases { for value in key.takes { XCTAssertEqual(choices("\(key.rawValue)=\(value)").faults(who: "x"), []) } }
        let takes = "bin/app: it takes installer=assembled|own, wrapped=true|false, hardened_runtime=none|bundles|all, fetch=gh|curl, local_sign=op|auto, git_hooks=kit|none, main_commits=refused|allowed"
        for bad in ["fetch=wget", "fetch", "fetch=", " fetch=gh", "fetch= gh", "fetch=gh ", "nothing=gh", "=", "  "] {
            XCTAssertEqual(choices("fetch=gh", bad).faults(who: "bin/app"), ["bin/app: releasekit.conf: not a setting: \(bad)", takes], bad)
        }
        XCTAssertEqual(choices("a", "installer=own", "b=c").faults(who: "x").count, 3)

        let folder = try scratch()
        XCTAssertEqual(try Choices(at: folder), none)
        XCTAssertEqual(try Choices(at: nil), none)
        try write("\(folder)/releasekit.conf", "fetch=curl")
        XCTAssertEqual(try Choices(at: folder)[.fetch], "curl")
        chmod("\(folder)/releasekit.conf", 0)
        refuses("releasekit.conf couldn't be read") { try Choices(at: folder) }
    }

    func testNames() throws {
        XCTAssertEqual(Names.app(["RK_DISPLAY_NAME": "An App", "RK_TOOL": "app"]), "An App")
        XCTAssertEqual(Names.app(["RK_DISPLAY_NAME": "", "RK_TOOL": "app"]), "app")
        XCTAssertEqual(Names.app([:]), "this app")
        for (list, named) in [(nil, "Apple Silicon"), ("", "Apple Silicon"), ("x86_64", "Intel"), (" arm64  x86_64\n", "Apple Silicon or Intel")] as [(String?, String)] {
            XCTAssertEqual(try Names.archs(list), named)
        }
        refuses("RK_ARCHS names no architecture") { try Names.archs("  ") }
        refuses("RK_ARCHS takes arm64 and x86_64, not arm64e") { try Names.archs("arm64 arm64e") }
    }

    func testWhatTheInstallersHalfSets() throws {
        func merged(_ here: [String: String], _ there: String...) throws -> [String: String] { try InstallerHalf.merged(["RK_TOOL", "RK_ARCHS"], here: here, there: there, who: "bin/app") }
        XCTAssertEqual(try merged([:], "tool", "arm64"), ["RK_TOOL": "tool", "RK_ARCHS": "arm64"])
        XCTAssertEqual(try merged(["RK_TOOL": " ", "RK_ARCHS": "arm64  x86_64"], "tool", "arm64 x86_64"), ["RK_TOOL": "tool"])
        XCTAssertEqual(try merged(["RK_TOOL": "mine"], "", " \n"), [:])
        refuses("RK_TOOL is 'mine' in the app's settings but 'tool' in install.app.sh: set it once, in install.app.sh, which bin/app reads it from.") { try merged(["RK_TOOL": "mine"], "tool", "") }

        let root = try scratch(), names = ["RK_TOOL", "RK_MIN_MACOS"]
        let taken = { try InstallerHalf.taken(root, names, here: [:], who: "bin/app", home: "/nowhere") }
        XCTAssertEqual(try taken(), [:])
        try write("\(root)/install.app.sh", "set -eu", "RK_TOOL=example", "echo said; echo it >&2", "rk_hook() { rm x; }", "RK_MIN_MACOS=$((10 + 5)); RK_NOT=\"$HOME\"")
        XCTAssertEqual(try taken(), ["RK_TOOL": "example", "RK_MIN_MACOS": "15"])
        XCTAssertEqual(InstallerHalf.values(root, ["RK_NOT"], home: "/nowhere"), ["/nowhere"])
        try write("\(root)/releasekit.conf", "installer=own")
        XCTAssertEqual(try taken(), [:])
        // One with no line break at its end, and one whose last line is a comment, are whole.
        for text in ["RK_TOOL=a", "RK_TOOL=a # done", "RK_TOOL=a\nfalse"] {
            try write("\(root)/install.app.sh", bytes: Bytes(text.utf8))
            XCTAssertEqual(InstallerHalf.values(root, names, home: nil), ["a", ""], text)
        }
        // None of these was read to its end, so none says what isn't set.
        for text in ["RK_TOOL=a\nif true; then", "RK_TOOL=a\nexit 0", "RK_TOOL='a", "RK_TOOL=a\n)", "RK_TOOL=a\ncat <<END\nmore"] {
            try write("\(root)/install.app.sh", bytes: Bytes(text.utf8))
            XCTAssertNil(InstallerHalf.values(root, names, home: nil), text)
        }
        try write("\(root)/install.app.sh", "RK_TOOL=a")
        chmod("\(root)/install.app.sh", 0)
        XCTAssertNil(InstallerHalf.values(root, names, home: nil))
    }

    func testThePin() throws {
        let root = try scratch()
        refuses("install.app.sh isn't there") { try Pin(at: root, home: nil) }
        func pin(_ lines: String) throws -> Pin {
            try write("\(root)/install.app.sh", lines)
            return try Pin(at: root, home: nil)
        }
        XCTAssertNil(try pin("RK_TOOL=a").sha1)
        XCTAssertEqual(try pin("RK_RELEASE_SHA1=ABC").sha1, "ABC")
        let made = try XCTUnwrap(Programs.run("/usr/bin/openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=Example", "-days", "2", "-outform", "DER", "-keyout", "\(root)/key", "-out", "\(root)/it.cer"]))
        XCTAssertEqual(made.status, 0)
        let sum = RawText.decode(try XCTUnwrap(Programs.run("/usr/bin/shasum", ["-a", "1", "\(root)/it.cer"])).out).prefix(40).uppercased()
        let held = try pin("RK_CERTIFICATE=it.cer")
        XCTAssertTrue(held.sha1 == sum && held.certificate == "it.cer")
        try write("\(root)/text.cer", "-----BEGIN")
        for (line, why) in [("RK_CERTIFICATE=it.cer RK_RELEASE_SHA1=A", "sets both RK_CERTIFICATE and RK_RELEASE_SHA1"), ("RK_CERTIFICATE=/a/it.cer", "RK_CERTIFICATE is /a/it.cer: it takes a path under the app's root"),
                            ("RK_CERTIFICATE=a/../../it.cer", "it takes a path under the app's root"), ("RK_CERTIFICATE=gone.cer", "names gone.cer, which isn't there"),
                            ("RK_CERTIFICATE=text.cer", "text.cer isn't a DER certificate"), ("RK_TOOL=a; exit 0", "couldn't be read whole")] { refuses(why) { try pin(line) } }
    }

    func testWhereTheAppIs() throws {
        let folder = try scratch(), app = "\(folder)/app", other = "\(folder)/other"
        let vendored = AppRoot(scripts: "\(app)/vendor/ReleaseKit/scripts"), own = AppRoot(scripts: "\(folder)/scripts")
        XCTAssertEqual(vendored.root(told: nil), app)
        XCTAssertEqual(vendored.root(told: "/elsewhere"), "/elsewhere")
        XCTAssertNil(own.root(told: ""))
        XCTAssertEqual([vendored.path("a.cer", told: nil, folder: "/here"), own.path("a.cer", told: nil, folder: "/here"), own.path("/a.cer", told: "/r", folder: "/here"), own.path("a.cer", told: "/r", folder: "/here")],
                       ["\(app)/a.cer", "/here/a.cer", "/a.cer", "/r/a.cer"])
        for made in ["\(app)/vendor", "\(other)/vendor", "\(folder)/kit/scripts"] { try FileManager.default.createDirectory(atPath: made, withIntermediateDirectories: true) }
        XCTAssertNoThrow(try vendored.held(told: other), "a copy of its own, so wherever it points is followed")
        symlink("\(folder)/kit", "\(app)/vendor/ReleaseKit")
        refuses("RK_ROOT is \(other), but this is the ReleaseKit of the app in \(app), so nothing was signed: unset RK_ROOT.") { try vendored.held(told: other) }
        for told in [nil, "", app, "\(other)/../app"] { XCTAssertNoThrow(try vendored.held(told: told)) }
        XCTAssertNoThrow(try own.held(told: other))
    }

    /// As the scripts that are still shell ask.
    func testWhatTheShellIsTold() throws {
        let root = try scratch()
        try write("\(root)/releasekit.conf", "fetch=curl")
        try write("\(root)/install.app.sh", "RK_TOOL='an app'", "RK_RELEASE_SHA1=ABC")
        let script = """
        set -euo pipefail
        . "\(Self.root)/scripts/settings.sh"
        rk_program() { rk_program_at="\(Bundle(for: SettingsTests.self).bundleURL.deletingLastPathComponent().path)/releasekit"; }
        printf '%s|' "$(rk_setting fetch "$1")" "$(rk_setting installer "$1")"
        rk_settings_check x "$1"
        rk_settings_shared x "$1"; printf '%s|' "$RK_TOOL"
        rk_install_app_pins x "$1"; printf '%s|%s|' "$rk_pin_sha1" "$rk_pin_certificate"
        echo fetch=no >"$1/releasekit.conf"; rk_settings_check x "$1" || printf '%s|' "$?"
        RK_TOOL=other; rk_settings_shared_root=; rk_settings_shared x "$1" || printf '%s|' "$?"
        rm "$1/install.app.sh"; rk_install_app_pins x "$1" || printf '%s' "$?"
        """
        for bash in AppHalfTests.shells {
            try write("\(root)/releasekit.conf", "fetch=curl")
            try write("\(root)/install.app.sh", "RK_TOOL='an app'", "RK_RELEASE_SHA1=ABC")
            let answer = try XCTUnwrap(Programs.run(bash, ["-c", script, "_", root], environment: ["PATH": "/usr/bin:/bin"]))
            XCTAssertEqual(RawText.decode(answer.out), "curl|assembled|an app|ABC||2|2|2", bash + RawText.decode(answer.said))
            for words in ["not a setting: fetch=no", "RK_TOOL is 'other'", "install.app.sh isn't there"] { XCTAssertTrue(RawText.decode(answer.said).contains("x: ") && RawText.decode(answer.said).contains(words), words) }
        }
        // What the shell still says for itself, and the program too: the names install.app.sh shares, and the app's.
        let both = """
        . "\(Self.root)/scripts/settings.sh"
        rk_settings_from_installer() { shift 2; printf '%s ' "$@"; }
        rk_settings_shared x "$1"; echo
        rk_app_name; echo; RK_TOOL=app; rk_app_name; echo; RK_DISPLAY_NAME=; rk_app_name; echo; RK_DISPLAY_NAME='An App'; rk_app_name
        """
        let said = try XCTUnwrap(Programs.run("/bin/bash", ["-c", both, "_", root], environment: ["PATH": "/usr/bin:/bin"]))
        XCTAssertEqual(RawText.decode(said.out), InstallerHalf.shared.map { "\($0) " }.joined() + "\n"
            + [[:], ["RK_TOOL": "app"], ["RK_TOOL": "app", "RK_DISPLAY_NAME": ""], ["RK_TOOL": "app", "RK_DISPLAY_NAME": "An App"]].map { Names.app($0) }.joined(separator: "\n"))
    }
}
