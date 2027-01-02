/// Each path of ReleaseKit's tree this release vendors, the one list of them: bin/vendor takes these, and
/// bin/check fails on a copy missing one, so a copy written by another release's bin/vendor is caught.
enum VendoredPaths {
    static let all = [
        "scripts", "test/installer", "test/forwarder", "test/saved-env", "bin/side-by-side", "bin/keychain-list-guard",
        "bin/install-test", "bin/full-check", "bin/two-stage", "bin/test-limit", "bin/spec-split", "bin/clean-env", "releasekit.mk",
        "releasekit-xcode.mk", "Package.swift", "Sources", "Lint/rules", "Lint/rule-tests", "Lint/Canary",
    ]
}

/// The files bin/vendor and bin/assemble write in an app, each as it has to be.
enum Assembly {
    /// The pin an installer holds: the certificate its install.app.sh names, and that one's SHA-1.
    struct Pin: Equatable { var certificate, sha1: String }

    /// The downloaded install.sh runs wherever it is piped in, so the pin is written in: a certificate
    /// planted beside it would be read for the app's.
    ///
    /// Whichever bash is given it, macOS's own runs it: the first hands it the whole text as a file of its own,
    /// and becomes it, so its words, input, environment, status and signals are as they were. Cut off anywhere,
    /// the { is never closed, and nothing runs.
    static func installer(tag: String, fetch: String, pin: Pin?, ended: Bytes, half: Bytes, core: Bytes) -> Bytes {
        var text = "rki_fetch=\(fetch)   # releasekit.conf's fetch\n"
        if let pin { text += "RK_RELEASE_SHA1=\(pin.sha1)   # the SHA-1 of install.app.sh's RK_CERTIFICATE, \(pin.certificate)\n" }
        let whole = RawText.encode(text) + ended + withoutShebang(half) + withoutShebang(core)
        // Never a line of the app's own.
        var end = "RELEASEKIT_INSTALL_SH"
        while RawText.decode(whole).contains(end) { end += "_" }
        let head = """
            #!/usr/bin/env bash
            # Assembled from install.app.sh and ReleaseKit \(tag)'s install-core.sh
            # (vendor/ReleaseKit/scripts). Edit install.app.sh, then run
            # vendor/ReleaseKit/bin/assemble; vendor/ReleaseKit/bin/check refuses any
            # other edit.
            {
            # macOS's own bash runs the rest, whichever was given it.
            exec /bin/bash /dev/fd/9 "${BASH_SOURCE[0]:-}" "$@" 9<<'\(end)'
            exec 9<&-
            rki_self="$1" rk_end_name=install.sh
            shift

            """
        return RawText.encode(head) + whole + RawText.encode("\(end)\n}\n")
    }

    /// The pin written in an assembled installer, by its own line near the top.
    static func pin(in installer: Bytes) -> String? {
        let name = "RK_RELEASE_SHA1="
        return RawText.decode(installer.prefix(4096)).split(separator: "\n", omittingEmptySubsequences: false).prefix(14)
            .first { $0.hasPrefix(name) && $0.contains(" ") }.map { String($0.dropFirst(name.count).prefix { $0 != " " }) }
    }

    /// The check for private details, whole in one file, as a landing may run it as a lone copy: it names
    /// the very program it starts by KEY, the checksum of its sources. scripts/git-hook knows one by its
    /// second line.
    static func disclosure(tag: String, key: String, half: Bytes, program: Bytes, core: Bytes) -> Bytes {
        RawText.encode("""
            #!/usr/bin/env bash
            # Assembled from scripts/check-disclosure.app.sh and ReleaseKit \(tag)'s
            # disclosure-core.sh (vendor/ReleaseKit/scripts). Edit the first, then run
            # vendor/ReleaseKit/bin/assemble; vendor/ReleaseKit/bin/check refuses any
            # other edit.
            rkd_assembled_key=\(key)

            """) + withoutShebang(half) + program + core
    }

    /// The git hooks an app's .githooks/ holds. git is never pointed at the vendored folder instead: on a
    /// branch from before the copy it is missing, and git runs no hook without a word.
    static let hooks = ["pre-commit", "commit-msg", "pre-merge-commit", "pre-push"]
    /// The script is sourced, sparing a second env and bash, from where git runs a hook, the top.
    static func hook(_ name: String) -> Bytes {
        RawText.encode("""
            #!/usr/bin/env bash
            # shellcheck disable=SC1090,SC1091
            h=vendor/ReleaseKit/scripts/git-hook; [ -x "$h" ] || h="$(git rev-parse --show-toplevel)/$h"; . "$h" \(name) "$@"

            """)
    }

    /// The copy's own bin/check or bin/assemble.
    static func wrapper(_ mode: String) -> Bytes {
        RawText.encode("""
            #!/usr/bin/env bash
            # Written by ReleaseKit's bin/vendor: scripts/vendor-check.sh \(mode), for this app.
            set -euo pipefail
            vendored="$(cd "$(dirname "$0")/.." && pwd)"
            exec bash "$vendored/scripts/vendor-check.sh" \(mode) "$(cd "$vendored/../.." && pwd)"

            """)
    }

    private static func withoutShebang(_ text: Bytes) -> Bytes {
        guard text.begins("#!") else { return text }
        return text.firstIndex(of: 0x0A).map { Bytes(text[($0 + 1)...]) } ?? []
    }
}
