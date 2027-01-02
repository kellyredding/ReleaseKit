import Foundation

/// Xcode's components an app's build needs (RK_XCODE_COMPONENTS), each asked of `xcodebuild -showComponent`
/// and refused unless it says it is installed.
///
/// A pass is stamped, a file a component, in a folder for the Xcode it passed on, under
/// ~/Library/Caches/ReleaseKit/xcode-components: one named by a checksum of that Xcode's folder and of its
/// version.plist, both of which the file holds too, so another Xcode, or this one updated, asks again. Only a
/// build's own check trusts one. Under RK_SANDBOX, which every test sets, nothing is stamped or trusted unless
/// HOME is a sandbox.
struct XcodeComponents {
    let world: World
    /// The app's name in words.
    let name: String

    /// The components TEXT names, or the word in it that can't be one.
    static func named(_ text: String) throws -> [String] {
        let words = text.words
        if let bad = words.first(where: { !$0.utf8.allSatisfy { $0.isLetter || $0.isDigit || [0x2E, 0x5F, 0x2D].contains($0) } }) {
            throw Refusal("RK_XCODE_COMPONENTS takes the names of Xcode's components, not '\(bad)'")
        }
        return words
    }

    static func isInstalled(_ said: String) -> Bool { said.split(separator: "\n").contains { $0.hasPrefix("Status: installed") } }

    /// Thrown at the first of COMPONENTS that isn't installed. With TRUSTING, one stamped for this Xcode isn't
    /// asked again.
    func check(_ components: [String], trusting: Bool) throws {
        guard !components.isEmpty else { return }
        let xcode = Home.mayKeep(world) ? xcode() : nil
        let folder = xcode.map { "\(store)/\(Checksum.sha256(Bytes($0.utf8)).prefix(16))" }
        for component in components {
            if trusting, let xcode, let folder, isStamped(component, folder, xcode) { continue }
            let answer = world.start(["xcodebuild", "-showComponent", component])
            guard let answer, answer.status == 0, Self.isInstalled(RawText.decode(answer.out + [0x0A] + answer.said)) else {
                throw Refusal("this machine can't build \(name): Xcode's \(component) component isn't installed. Run: xcodebuild -downloadComponent \(component).")
            }
            if let xcode, let folder { stamp(component, folder, xcode) }
        }
    }

    var store: String { "\(world.environment["HOME"] ?? "")/Library/Caches/ReleaseKit/xcode-components" }

    /// This Xcode's folder and its version.plist's checksum, a line each; nil where either can't be read.
    private func xcode() -> String? {
        guard let folder = world.setting("DEVELOPER_DIR") ?? world.said(["xcode-select", "-p"]), folder.hasPrefix("/"),
              let plist = try? Files.read("\(folder)/../version.plist") else { return nil }
        return "xcode \(folder)\nversion.plist \(Checksum.sha256(plist))\n"
    }

    /// FOLDER, the store and the folder above it.
    private func above(_ folder: String) -> [String] { [(store as NSString).deletingLastPathComponent, store, folder] }
    private func isStamped(_ component: String, _ folder: String, _ xcode: String) -> Bool {
        above(folder).allSatisfy(Files.isPrivate) && Files.isPrivate("\(folder)/\(component)")
            && (try? Files.read("\(folder)/\(component)")) == Bytes(xcode.utf8)
    }
    /// Where it can't, it writes nothing and says nothing, and the next check asks again.
    private func stamp(_ component: String, _ folder: String, _ xcode: String) {
        try? Files.makeFolder(((store as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent)
        for path in above(folder) {
            if Files.kind(path) == nil { try? Files.makeFolder(path, mode: 0o700) }
            guard Files.isPrivate(path) else { return }
        }
        try? Files.put("\(folder)/\(component)", Bytes(xcode.utf8), mode: 0o600)
    }
}

extension String {
    /// Its words, blanks and line breaks apart, as a shell splits a list.
    var words: [String] { split { $0 == " " || $0 == "\t" || $0 == "\n" }.map(String.init) }
}
