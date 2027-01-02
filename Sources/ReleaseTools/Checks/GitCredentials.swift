import Foundation

/// How a build fetches a private package: it borrows gh's GitHub sign-in for that build alone, through its
/// environment, and writes nothing to git's global, system or repository config, which is why it is not
/// `gh auth setup-git`. It never asks gh for a token.
enum GitCredentials {
    private static let key = "credential.https://github.com.helper"
    /// A helper that gives nothing, and says to sign gh in. bin/clean-env lets this very text through, and no
    /// other helper but gh's.
    private static let asks = #"!f() { [ "$1" = store ] || echo "GitHub wants a sign-in for this, and gh has none it takes. Run: gh auth login" >&2; }; f"#

    /// What a build's ENVIRONMENT gains, after any entries GIT_CONFIG_COUNT already holds, which stay: three
    /// for github.com's helper, emptied, so the keychain isn't asked, then gh's, then the one above; and no
    /// prompt, so a missing sign-in fails. git asks for a sign-in only once GitHub has refused to go on
    /// without one, and asks the third only when gh gave none, or GitHub didn't take what it gave: so a public
    /// package is fetched with no sign-in at all, and the one that can't be says what to do, right above git's
    /// own error, never to someone who is only offline. They are the same three whether gh is signed in or
    /// not. Nothing but the last where its three are already the last there, as under a build that called it.
    ///
    /// gh runs with HOME the user's real one, whatever the build's: a build under a sandbox still reaches gh's
    /// own sign-in, which that sandbox's keychain search list can't.
    static func lent(_ environment: [String: String], home: String) throws -> [(name: String, value: String)] {
        let given = environment["GIT_CONFIG_COUNT"]?.nonEmpty ?? "0"
        guard given.utf8.allSatisfy(\.isDigit), let count = Int(given) else { throw Refusal("GIT_CONFIG_COUNT is '\(given)', not a count of git config entries") }
        let values = ["", "!HOME='\(home.replacingOccurrences(of: "'", with: #"'\''"#))' gh auth git-credential", asks]
        let prompt = (name: "GIT_TERMINAL_PROMPT", value: "0")
        let there = count >= 3 && values.enumerated().allSatisfy { at, value in
            environment["GIT_CONFIG_KEY_\(count - 3 + at)"] == key && environment["GIT_CONFIG_VALUE_\(count - 3 + at)"] == value
        }
        if there { return [prompt] }
        return [("GIT_CONFIG_COUNT", "\(count + 3)")] + values.enumerated().flatMap { [("GIT_CONFIG_KEY_\(count + $0)", key), ("GIT_CONFIG_VALUE_\(count + $0)", $1)] } + [prompt]
    }

    /// The same of this world's, and the line that says there is no sign-in where that is known: gh's own
    /// check asks GitHub, so it fails offline too, in words that aren't those for signed out.
    static func lend(_ world: World) throws -> (lent: [(name: String, value: String)], said: String?) {
        guard let home = Home.account(world) else { throw Refusal("couldn't find this user's home folder, where gh keeps its GitHub sign-in") }
        let lent = try lent(world.environment, home: home), none = "so this goes on with no GitHub sign-in: a private package can't be fetched"
        guard Programs.find("gh", path: world.environment["PATH"] ?? "") != nil else { return (lent, "gh isn't installed, \(none)") }
        // A token in the environment would answer for a sign-in, and no build is given one.
        let asked = world.program(["/usr/bin/env", "-u", "GH_TOKEN", "-u", "GITHUB_TOKEN", "HOME=\(home)", "gh", "auth", "status"], nil)
        let signedOut = asked.map { RawText.decode($0.out + $0.said).contains("You are not logged into any") } ?? false
        return (lent, signedOut ? "gh isn't signed in, \(none)" : nil)
    }

    /// `releasekit git-credentials WHO`, for scripts/git-credentials.sh: a NAME=VALUE a line, then "end".
    static func run(_ words: [String], _ world: World) -> Outcome {
        let who = words.first ?? "releasekit"
        do {
            let (lent, said) = try lend(world)
            guard lent.allSatisfy({ !$0.value.contains("\n") }) else { throw Refusal("this user's home folder has a line break in its name, which git's settings can't hold") }
            return Outcome(status: 0, out: lent.map { "\($0.name)=\($0.value)\n" }.joined() + "end\n", err: said.map { "\(who): \($0)\n" } ?? "")
        } catch { return Outcome(status: 1, err: "\(who): \((error as? Refusal)?.words ?? "gh's sign-in couldn't be lent")\n") }
    }
}
