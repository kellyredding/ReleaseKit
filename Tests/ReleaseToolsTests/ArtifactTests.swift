import XCTest
@testable import ReleaseTools

/// A program's bytes, as a linker writes the parts ReleaseKit reads.
enum MadeProgram {
    private static func word(_ value: UInt32) -> Bytes { (0..<4).map { UInt8(value >> ($0 * 8) & 0xFF) } }
    static func slice(_ arch: String = "arm64", libraries: [String] = ["/usr/lib/libSystem.B.dylib"], minMacOS: String = "14.0", debug: Bool = false) -> Bytes {
        let (type, subtype): (UInt32, UInt32) = arch == "x86_64" ? (0x0100_0007, 3) : (0x0100_000C, 0)
        let parts = minMacOS.split(separator: ".").map { UInt32($0)! }
        var commands = [word(0x32) + word(24) + word(1) + word(parts[0] << 16 | (parts.count > 1 ? parts[1] << 8 : 0)) + word(0) + word(0)]
        for library in libraries {
            let name = Bytes(library.utf8), size = (24 + name.count + 8) / 8 * 8
            commands.append(word(0xC) + word(UInt32(size)) + word(24) + word(0) + word(0) + word(0) + name + Bytes(repeating: 0, count: size - 24 - name.count))
        }
        let after = 32 + commands.map(\.count).reduce(0, +) + 24
        commands.append(word(0x2) + word(24) + word(UInt32(after)) + word(1) + word(0) + word(0))
        let header = word(0xFEED_FACF) + word(type) + word(subtype) + word(2) + word(UInt32(commands.count)) + word(UInt32(commands.map(\.count).reduce(0, +))) + word(0) + word(0)
        return header + commands.flatMap { $0 } + [0, 0, 0, 0, debug ? 0x64 : 0x0F] + Bytes(repeating: 0, count: 11)
    }
    static func universal(_ slices: [Bytes]) -> Bytes {
        func big(_ value: Int) -> Bytes { word(UInt32(value)).reversed() }
        var out = Bytes([0xCA, 0xFE, 0xBA, 0xBE]) + big(slices.count), at = 8 + slices.count * 20
        for slice in slices { out += big(0) + big(0) + big(at) + big(slice.count) + big(0); at += slice.count }
        return out + slices.flatMap { $0 }
    }
}

/// What an archive holds: which files are programs, what each says of itself, a bundle's stamp, its
/// checksum and its signature, and the manifest that records them.
final class ArtifactTests: ToolsTestCase {
    private func stops(_ words: String, line: UInt = #line, _ make: () throws -> Void) {
        XCTAssertThrowsError(try make(), line: line) { XCTAssertTrue((($0 as? Stop)?.words ?? "\($0)").contains(words), "\($0)", line: line) }
    }
    /// "Sample Viewer.app", with a helper, a framework that holds a program and a bundle that holds none.
    private func viewer(_ folder: String, helper: Bytes = MadeProgram.slice(), info: [String: Any] = [:]) throws -> Artifact {
        let path = "\(folder)/Sample Viewer.app/Contents"
        for name in ["MacOS/Sample Viewer", "Frameworks/Odd.framework/Versions/A/Odd"] { try write("\(path)/\(name)", bytes: MadeProgram.slice()) }
        try write("\(path)/Helpers/sample-helper", bytes: helper)
        try write("\(path)/Resources/Empty.bundle/text", "no program")
        try FileManager.default.createSymbolicLink(atPath: "\(path)/Frameworks/Odd.framework/Odd", withDestinationPath: "Versions/A/Odd")
        let all = ["CFBundleExecutable": "Sample Viewer", "CFBundleIdentifier": "com.example.viewer"].merging(info) { $1 }
        try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0).write(to: URL(fileURLWithPath: "\(path)/Info.plist"))
        return Artifact("\(folder)/Sample Viewer.app")
    }

    func testWhichFilesAreProgramsAndWhatEachSays() throws {
        let folder = try scratch()
        for (bytes, isOne) in [([0xCF, 0xFA, 0xED, 0xFE], true), ([0xCE, 0xFA, 0xED, 0xFE], true), ([0xFE, 0xED, 0xFA, 0xCF], true), ([0xFE, 0xED, 0xFA, 0xCE], true),
                               ([0xCA, 0xFE, 0xBA, 0xBE], true), ([0xCA, 0xFE, 0xBA, 0xBF], true), ([0xCF, 0xFA, 0xED], false), ([0, 0xFA, 0xED, 0xFE], false), (Bytes("#!/b".utf8), false), ([], false),
                               // A universal header is always the one way round, and a line of shell is no program.
                               ([0xBE, 0xBA, 0xFE, 0xCA], false), ([0xBF, 0xBA, 0xFE, 0xCA], false), (Bytes("echo".utf8), false), ([0, 0xCF, 0xFA, 0xED, 0xFE], false)] as [(Bytes, Bool)] {
            XCTAssertEqual(try MachO.isOne(try write("\(folder)/a file", bytes: bytes + (bytes.count < 4 ? [] : [0, 0, 0, 2]))), isOne, "\(bytes)")
        }
        XCTAssertTrue(try MachO.isOne("/usr/bin/true"))
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/link", withDestinationPath: try write("\(folder)/program", bytes: MadeProgram.slice()))
        XCTAssertFalse(try MachO.isOne("\(folder)/link"))
        XCTAssertThrowsError(try MachO.isOne("\(folder)/nothing"))
        chmod("\(folder)/program", 0)
        XCTAssertThrowsError(try MachO.isOne("\(folder)/program"))

        let two = MadeProgram.universal([MadeProgram.slice("x86_64", minMacOS: "13.0"), MadeProgram.slice(libraries: ["/a", "/b"], minMacOS: "14.2", debug: true)])
        XCTAssertEqual(try MachO(two).slices, [.init(arch: "x86_64", libraries: ["/usr/lib/libSystem.B.dylib"], minMacOS: ["13.0"]),
                                              .init(arch: "arm64", libraries: ["/a", "/b"], minMacOS: ["14.2"], namesFolders: true)])
        // Cut short anywhere, it says nothing at all.
        for count in stride(from: 0, to: two.count, by: 7) { XCTAssertThrowsError(try MachO(Bytes(two[..<count]))) }
    }

    func testARealProgramOfTwoSlices() throws {
        // A source folder's name in it, as a compiler and a linker leave one.
        let folder = try scratch(), source = try write("\(folder)/main.c", "#include <stdio.h>", "int main(void) { puts(__FILE__); return 0; }"), program = "\(folder)/program"
        let made = try XCTUnwrap(Programs.run("/usr/bin/xcrun", ["clang", "-g", "-arch", "x86_64", "-arch", "arm64", "-mmacosx-version-min=13.0", "-o", program, source]))
        XCTAssertEqual(made.status, 0, RawText.decode(made.said))
        let slices = try MachO(program).slices
        XCTAssertEqual(slices.map(\.arch), ["x86_64", "arm64"])
        XCTAssertTrue(slices.allSatisfy { $0.libraries == ["/usr/lib/libSystem.B.dylib"] && $0.minMacOS == ["13.0"] && $0.namesFolders })
        let tools = World.starting(ProcessInfo.processInfo.environment)
        try BuildPaths.remove(BuildPaths.named([folder]), from: Artifact(program)) { from, to in
            let answer = tools(["xcrun", "strip", "-S", "-o", to, from], nil)
            return answer?.status == 0 ? nil : RawText.decode(answer?.said ?? [])
        }
        XCTAssertFalse(RawText.decode(try Files.read(program)).contains(folder))
        XCTAssertFalse(try MachO(program).slices.contains(where: \.namesFolders))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder).sorted(), ["main.c", "program", "program.dSYM"].filter { access("\(folder)/\($0)", F_OK) == 0 })

        // Signed ad hoc by the real codesign, it still runs, and its signature is read.
        var world = World.made(["TMPDIR": folder])
        world.program = tools
        var rules = SignatureRules(how: .adhoc, prefix: "com.example", world: world)
        stops("program does not verify") { try rules.check(program, bundle: false, identifier: "com.example.program", label: "program") }
        XCTAssertEqual(tools(["codesign", "--force", "-s", "-", "-i", "com.example.program", program], nil)?.status, 0)
        try rules.check(program, bundle: false, identifier: "com.example.program", label: "program")
        XCTAssertEqual(RawText.decode(try XCTUnwrap(tools([program], nil)).out).filter { $0 != "_" }, "//main.c\n")
        stops("program is not signed as com.example.other") { try rules.check(program, bundle: false, identifier: "com.example.other", label: "program") }
        rules.hardenedRuntime = "all"
        stops("program is signed without the hardened runtime, which hardened_runtime=all asks for") { try rules.check(program, bundle: false, identifier: nil, label: "program") }
    }

    func testTheListOfItsOtherFiles() throws {
        let folder = "\(try scratch())/sample-tool"
        func link(_ path: String, to target: String) throws { try FileManager.default.createSymbolicLink(atPath: "\(folder)/\(path)", withDestinationPath: target) }
        func list() throws -> String { try FileList.text(folder, tool: "sample-tool", version: "1.2.3", commit: "0123456789ab") }
        for path in ["VERSION", "manifest.json", "files.sha256", "files.sha256.signature", "bin/sample-tool", "Sample Viewer.app/Contents/Info.plist", "lib/b.sh", "lib/a b.sh", "lib/.hidden", "lib.sh"] {
            try write("\(folder)/\(path)", bytes: Bytes(path.utf8))
        }
        // By the system's own call, which takes each as it is spelled.
        for path in ["lib/\u{E9}.sh", "lib/u\u{308}.sh", "lib/\u{2126}.sh"] {
            let file = open("\(folder)/\(path)", O_CREAT | O_WRONLY, 0o644)
            XCTAssertEqual(Darwin.write(file, path, path.utf8.count), path.utf8.count)
            close(file)
        }
        try FileManager.default.createDirectory(atPath: "\(folder)/empty", withIntermediateDirectories: false)
        try link("lib/link", to: "../VERSION")
        try link("lib/folder", to: "../lib")
        func line(_ path: String, as spelled: String? = nil) -> String { "\(Checksum.sha256(Bytes(path.utf8)))  ./\(spelled ?? path)\n" }
        let whole = "files of sample-tool 1.2.3 (0123456789ab)\n" + line("VERSION") + line("lib.sh") + line("lib/.hidden") + line("lib/a b.sh") + line("lib/b.sh")
            + line("lib/\u{E9}.sh", as: "lib/e\u{301}.sh") + "link  ./lib/folder -> ../lib\nlink  ./lib/link -> ../VERSION\n" + line("lib/u\u{308}.sh") + line("lib/\u{2126}.sh") + line("manifest.json")
        let listed = try list()
        XCTAssertEqual(Bytes(listed.utf8), Bytes(whole.utf8), listed)
        // As it still is once it has been archived and unpacked.
        let out = try scratch()
        XCTAssertEqual(Programs.run("/usr/bin/tar", ["-czf", "\(out)/a.tar.gz", "-C", (folder as NSString).deletingLastPathComponent, "sample-tool"])?.status, 0)
        XCTAssertEqual(Programs.run("/usr/bin/tar", ["-xzf", "\(out)/a.tar.gz", "-C", out])?.status, 0)
        XCTAssertEqual(Bytes(try FileList.text("\(out)/sample-tool", tool: "sample-tool", version: "1.2.3", commit: "0123456789ab").utf8), Bytes(whole.utf8))

        // Signed into a file of its own by the real codesign, and read back from there.
        var world = World.made(["TMPDIR": folder])
        world.program = World.starting(ProcessInfo.processInfo.environment)
        let file = try write("\(folder)/files.sha256", bytes: Bytes(whole.utf8)), signature = "\(folder)/files.sha256.signature"
        var rules = SignatureRules(how: .adhoc, hardenedRuntime: "all", prefix: "com.example", world: world)
        func check() throws { try rules.check(file, bundle: false, identifier: "com.example.files.sha256", label: "files.sha256", detached: signature) }
        stops("files.sha256 does not verify", check)
        let step = Signing.Step(path: file, identifier: rules.identifier(of: file), runtime: false, detached: signature)
        XCTAssertEqual(world.program(step.words(identity: "-", keychain: nil), nil)?.status, 0)
        try check()
        XCTAssertEqual(try Files.read(file), Bytes(whole.utf8))
        rules.how = .identity
        stops("files.sha256 is not signed by an identity", check)
        rules.how = .adhoc
        try write(file, bytes: Bytes(whole.utf8) + [0x0A])
        stops("files.sha256 does not verify", check)

        // What no line can name, and a link that leads out or nowhere.
        for (path, target, says) in [("out", "/etc/hosts", "out is a link to /etc/hosts, which isn't a file or folder of the archive"), ("lib/up", "../../other", "lib/up is a link to ../../other, which isn't"),
                                     ("gone", "nothing", "gone is a link to nothing, which isn't"), ("lib/through", "folder/../../..", "lib/through is a link to folder/../../.., which isn't"),
                                     ("a -> b", "VERSION", "\"a -> b\" can't be listed in the archive"), ("a\nb", "VERSION", "\"a\\nb\" can't be listed in the archive")] {
            try link(path, to: target)
            stops(says) { _ = try list() }
            unlink("\(folder)/\(path)")
        }
        try write("\(folder)/back\\slash", "")
        stops("can't be listed in the archive") { _ = try list() }
        unlink("\(folder)/back\\slash")
        XCTAssertEqual(mkfifo("\(folder)/lib/pipe", 0o600), 0)
        stops("lib/pipe is no file, folder or link, so it can't be in the archive") { _ = try list() }
        unlink("\(folder)/lib/pipe")
        XCTAssertEqual(try list(), whole)
        chmod("\(folder)/empty", 0)
        defer { chmod("\(folder)/empty", 0o755) }
        stops("the archive's files couldn't all be listed") { _ = try list() }
    }

    func testBuildPaths() throws {
        let clean = BuildPaths.without(["/made/up", "/made/up/app"], Bytes("a /made/up/app/x /made/upper /made/up\0/made/up".utf8))
        XCTAssertEqual(clean.map { RawText.decode($0) }, "a /___________/x /made/upper /_______\0/_______")
        XCTAssertNil(BuildPaths.without(["/made/up"], Bytes("/made/up-x /made/up.y /made".utf8)))
        XCTAssertEqual(BuildPaths.named(["", "/", "/tmp", "relative/one", "/no/such"]), [])
        let folder = try scratch(), program = try write("\(folder)/program", bytes: MadeProgram.slice() + Bytes("/made/up".utf8))
        chmod(program, 0o555)
        try BuildPaths.remove(["/made/up"], from: Artifact(program)) { _, _ in "never asked" }
        XCTAssertTrue(RawText.decode(try Files.read(program)).hasSuffix("/_______") && access(program, X_OK) == 0 && access(program, W_OK) != 0)
        // One with nothing to take out is left as it is on disk, and a script in a program's place still runs.
        var was = stat(), now = stat()
        let plain = try write("\(folder)/plain", bytes: MadeProgram.slice() + Bytes("/made/upper".utf8)), script = try write("\(folder)/script", "#!/bin/sh", "echo /made/up/a")
        utimes(plain, [timeval(tv_sec: 1234, tv_usec: 0), timeval(tv_sec: 1234, tv_usec: 0)])
        stat(plain, &was)
        try BuildPaths.remove(["/made/up"], from: Artifact(plain)) { _, _ in "never asked" }
        stat(plain, &now)
        XCTAssertTrue(now.st_ino == was.st_ino && now.st_mtimespec.tv_sec == 1234)
        chmod(script, 0o755)
        try BuildPaths.remove(["/made/up"], from: Artifact(script)) { _, _ in "never asked" }
        XCTAssertEqual(Programs.run(script, []).map { RawText.decode($0.out) }, "/_______/a\n")
        // By a folder's two names, where a link leads to it.
        symlink(folder, "\(folder)/linked")
        XCTAssertEqual(BuildPaths.named(["\(folder)/linked"]), ["\(folder)/linked", folder])
        // A read-only library in a bundle stays so, with nothing left beside it.
        let bundle = "\(folder)/Sample.app", library = try write("\(bundle)/Contents/Frameworks/libpaths.dylib", bytes: MadeProgram.slice(debug: true) + Bytes("/made/up/a".utf8))
        chmod(library, 0o444)
        try BuildPaths.remove(["/made/up"], from: Artifact(bundle)) { _, to in
            try? Data(MadeProgram.slice() + Bytes("/made/up/a".utf8)).write(to: URL(fileURLWithPath: to))
            return nil
        }
        stat(library, &now)
        XCTAssertEqual(now.st_mode & 0o7777, 0o444)
        XCTAssertEqual(try Files.read(library), MadeProgram.slice() + Bytes("/_______/a".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "\(bundle)/Contents/Frameworks"), ["libpaths.dylib"])
        stops("program's debug entries, which name the folders it was built in, couldn't be removed:\nno room") {
            try BuildPaths.remove(["/made/up"], from: Artifact(try write("\(folder)/other/program", bytes: MadeProgram.slice(debug: true)))) { _, _ in "no room" }
        }
    }

    func testTheRulesForAProgram() throws {
        let folder = try scratch(), greeting = "/opt/homebrew/lib/libgreet.dylib"
        let program = Artifact(try write("\(folder)/sample-fat", bytes: MadeProgram.universal([MadeProgram.slice("x86_64", libraries: ["/usr/lib/a", greeting]), MadeProgram.slice(minMacOS: "15.1")])))
        var rules = ArtifactRules(archs: ["x86_64", "arm64"], minMacOS: "15.1")
        stops("sample-fat links a library outside the system (RK_ALLOWED_LIBRARY_ROOTS allows none of these):\n\(greeting)") { try rules.check(program) }
        rules.allowedLibraryRoots = ["/usr/local/", "/opt/homebrew/lib/"]
        try rules.check(program)
        rules.minMacOS = "15"
        stops("sample-fat (arm64) is built for macOS 15.1, newer than RK_MIN_MACOS 15") { try rules.check(program) }
        let thin = Artifact(try write("\(folder)/thin", bytes: MadeProgram.slice()))
        stops("thin has no x86_64 slice, though RK_ARCHS says it runs on x86_64 (it holds: arm64)") { try rules.check(thin) }
        rules.archs = ["arm64", "ppc"]
        stops("RK_ARCHS takes arm64 and x86_64, not ppc") { try rules.check(thin) }
        // With no RK_ARCHS neither is asked, and the libraries always are.
        try ArtifactRules(minMacOS: "1").check(thin)
        stops("odd couldn't be read, so which libraries it loads isn't known") { try ArtifactRules().check(Artifact(try write("\(folder)/odd", bytes: [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52]))) }

        for (one, other, newer) in [("15.10", "15.9", true), ("15.0", "15", false), ("15", "15.0", false), ("26", "15.6", true), ("14.0", "26", false)] { XCTAssertEqual(Version.isNewer(one, than: other), newer) }
        for (text, plain) in [("1.2.3", true), ("1.2", false), ("1.2.3" + ".4", false), ("v1.2.3", false), ("1.2.x", false), ("1..3", false), ("", false)] { XCTAssertEqual(Version.isPlain(text), plain) }

        XCTAssertEqual(ArtifactRules.programFaults(made: ["app", "helper"], binaries: ["app"], helpers: ["helper"]), [])
        XCTAssertEqual(ArtifactRules.programFaults(made: ["app", "extra"], binaries: ["app", "viewer"], helpers: ["helper"]), [
            "the build made bin/extra, which install.app.sh names in neither RK_BINARIES nor RK_HELPERS, so no install would put it in place.",
            "install.app.sh names viewer in RK_BINARIES, but the build made no bin/viewer, so every install would refuse the archive.",
            "install.app.sh names helper in RK_HELPERS, but the build made no bin/helper."])
    }

    func testABundle() throws {
        let folder = try scratch(), bundle = try viewer(folder, helper: MadeProgram.slice(minMacOS: "15.1")), inside = "\(bundle.path)/Contents"
        XCTAssertTrue(bundle.isBundle)
        try FileManager.default.createSymbolicLink(atPath: "\(folder)/Link.app", withDestinationPath: bundle.path)
        XCTAssertFalse(Artifact.isBundle("\(folder)/Link.app"))
        XCTAssertEqual(try bundle.programs().map { String($0.dropFirst(inside.count + 1)) }, ["Frameworks/Odd.framework/Versions/A/Odd", "Helpers/sample-helper", "MacOS/Sample Viewer"])
        // Each piece before whatever holds it, never the bundle's own program, nor a folder with none in it.
        XCTAssertEqual(try bundle.nestedCode().map { String($0.dropFirst(inside.count + 1)) }, ["Frameworks/Odd.framework/Versions/A/Odd", "Frameworks/Odd.framework", "Helpers/sample-helper"])
        stops("sample-helper (arm64) is built for macOS 15.1, newer than RK_MIN_MACOS 15") { try ArtifactRules(archs: ["arm64"], minMacOS: "15").check(bundle) }
        try ArtifactRules(archs: ["arm64"], minMacOS: "16").check(bundle)

        try bundle.stamp(version: "1.2.3", commit: "abc123")
        try bundle.checkStamp(version: "1.2.3", commit: "abc123")
        XCTAssertEqual(bundle.plist("CFBundleIdentifier"), "com.example.viewer")
        stops("Sample Viewer.app is stamped '1.2.3 1.2.3 abc123' (CFBundleShortVersionString, CFBundleVersion, RKBuildCommit), not '1.2.4 1.2.4 abc123'") { try bundle.checkStamp(version: "1.2.4", commit: "abc123") }
        let newer = try viewer(try scratch(), info: ["LSMinimumSystemVersion": "17.0"])
        stops("Sample Viewer.app's LSMinimumSystemVersion is 17.0, newer than RK_MIN_MACOS 16") { try ArtifactRules(archs: ["arm64"], minMacOS: "16").check(newer) }

        // The same sum as the installer's own shell works out.
        let shell = try XCTUnwrap(Programs.run("/bin/bash", ["-c", "find . \\( -type f -o -type l \\) -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' p; do if [[ -L $p ]]; then printf 'link %s -> %s\\n' \"$p\" \"$(readlink \"$p\")\"; else s=\"$(shasum -a 256 <\"$p\")\"; printf '%s %s\\n' \"${s%% *}\" \"$p\"; fi; done | shasum -a 256"], in: bundle.path))
        XCTAssertEqual(try bundle.checksum() + "  -\n", RawText.decode(shell.out))

        // What can't all be looked at is never listed in part.
        chmod("\(inside)/Helpers", 0)
        defer { chmod("\(inside)/Helpers", 0o755) }
        stops("the programs inside Sample Viewer.app couldn't all be listed, so they weren't all looked at") { _ = try bundle.programs() }
        XCTAssertThrowsError(try bundle.checksum())
    }

    // MARK: - A signature, by a codesign that says what a case has it say

    private let pin = "0000000000000000000000000000000000000000"
    private func signature(_ shown: String, _ change: (inout SignatureRules) -> Void = { _ in }, verifies: Bool = true, entitlements: String = "") throws -> SignatureRules {
        var world = World.made(["TMPDIR": try scratch()])
        world.program = { words, folder in
            switch words[1] {
            case "--verify": return Answer(status: verifies ? 0 : 1)
            case "-dv": return Answer(said: Bytes(shown.utf8))
            case "-d" where words.contains("--xml"): return Answer(out: Bytes(entitlements.utf8))
            default:
                try? Data("a certificate".utf8).write(to: URL(fileURLWithPath: "\(folder!)/cert0"))
                return Answer()
            }
        }
        var rules = SignatureRules(how: .pinned(name: "Example Signing", sha1: Checksum.sha1(Bytes("a certificate".utf8))), prefix: "com.example", world: world)
        change(&rules)
        return rules
    }

    func testASignature() throws {
        func shown(_ flags: String = "none", id: String = "com.example.app", by: String = "Authority=Example Signing\nAuthority=Example Root\n") -> String {
            "Executable=/x/app\nIdentifier=\(id)\nFormat=Mach-O thin (arm64)\nCodeDirectory v=20400 size=1 flags=0x0(\(flags)) hashes=1+2 location=embedded\n\(by)Sealed Resources=none\n"
        }
        func check(_ rules: SignatureRules) throws { try rules.check("/x/app", bundle: false, identifier: "com.example.app", label: "app") }
        try check(signature(shown()))
        try check(signature(shown("runtime"), { $0.hardenedRuntime = "all" }))
        for (words, rules) in [
            ("app does not verify", try signature(shown(), verifies: false)),
            ("app is not signed by Example Signing", try signature(shown(by: "Authority=Example Signing 2\n"))),
            ("app is not signed by an identity", try signature(shown(by: ""), { $0.how = .identity })),
            ("app is not signed as com.example.app", try signature(shown(id: "com.example.app2"))),
            ("app is signed without the hardened runtime, which hardened_runtime=all asks for", try signature(shown("adhoc,linker-signed"), { $0.hardenedRuntime = "all" })),
            ("app is signed with the hardened runtime, which hardened_runtime=bundles leaves off", try signature(shown("adhoc,runtime"), { $0.hardenedRuntime = "bundles" })),
            ("the app's hardened_runtime setting couldn't be read, so nothing more was signed or checked", try signature(shown(), { $0.hardenedRuntime = "" })),
            ("is signed by certificate \(Checksum.sha1(Bytes("a certificate".utf8))), not the pinned \(pin)", try signature(shown(), { $0.how = .pinned(name: "Example Signing", sha1: self.pin) })),
        ] { stops(words) { try check(rules) } }
        try check(signature(shown(by: ""), { $0.how = .adhoc }))

        // Entitlements as the file gives them, whatever order they are in.
        let folder = try scratch(), file = try write("\(folder)/app.plist", bytes: try self.entitlements(["a": true, "b": "c"]))
        let same = RawText.decode(try entitlements(["b": "c", "a": true])), other = RawText.decode(try entitlements(["a": true]))
        func entitled(_ given: String) throws -> SignatureRules { try signature(shown("runtime"), { ($0.hardenedRuntime, $0.entitlements) = ("all", ["com.example.app": file]) }, entitlements: given) }
        try check(entitled(same))
        for given in [other, ""] { stops("app is not signed with the entitlements in \(file)") { try check(entitled(given)) } }
        XCTAssertEqual(try SignatureRules.entitlements(["com.example.app=app.plist", "x=\(file)"], root: folder), ["com.example.app": file, "x": file])
        stops("RK_ENTITLEMENTS takes IDENTIFIER=PLIST words, not 'a/b=c'") { _ = try SignatureRules.entitlements(["a/b=c"], root: folder) }
        stops("RK_ENTITLEMENTS gives x \(folder)/none, which is no property list") { _ = try SignatureRules.entitlements(["x=none"], root: folder) }

        // Each piece of a bundle, named by its place in it.
        let bundle = try viewer(folder)
        var asked: [String] = []
        var rules = try signature(shown(id: "com.example.viewer"), { $0.how = .adhoc })
        let tools = rules.world.program
        var world = rules.world
        world.program = { words, folder in
            if words[1] == "--verify" { asked.append("\(words[2]) \((words.last! as NSString).lastPathComponent)") }
            return words.last!.hasSuffix("/sample-helper") ? Answer(status: 1) : tools(words, folder)
        }
        rules = SignatureRules(how: .adhoc, prefix: "com.example", world: world)
        stops("Sample Viewer.app/Contents/Helpers/sample-helper does not verify") { try rules.check(bundle: bundle, identifier: "com.example.viewer") }
        XCTAssertEqual(asked, ["--deep Sample Viewer.app", "--strict Odd", "--deep Odd.framework", "--strict sample-helper"])
    }
    private func entitlements(_ all: [String: Any]) throws -> Bytes { Bytes(try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0)) }

    // MARK: - The manifest

    func testAManifestWrittenAndReadBack() throws {
        var manifest = Manifest("{\n}\n")
        manifest?.fields = [Manifest.text("version", "1.2.3"), .init(name: "dirty", value: "false")]
            + Manifest.sums([.init(name: "app", value: "aa"), .init(name: "viewer", value: "bb")]) + [Manifest.versions([.init(name: "app", value: "1.2.3"), .init(name: "viewer", value: "2.0.0")]),
                                                                                                     .init(name: "update", value: "{\"command\": \(Manifest.json("say \"hi\"\n\\"))}")]
        manifest?.bundles = [.init(name: "Sample Viewer.app", identifier: "com.example.viewer", version: "1.2.3", sha256: "cc")]
        let text = try XCTUnwrap(manifest).text
        XCTAssertEqual(text, """
        {
          "version": "1.2.3",
          "dirty": false,
          "binaries_sha256": "app:aa viewer:bb",
          "binary_versions": {"app": "1.2.3", "viewer": "2.0.0"},
          "update": {"command": "say \\"hi\\"\\n\\\\"},
          "bundles": [
            {"name": "Sample Viewer.app", "identifier": "com.example.viewer", "version": "1.2.3", "sha256": "cc"}
          ]
        }

        """)
        let read = try XCTUnwrap(Manifest(text))
        XCTAssertEqual(read, manifest)
        XCTAssertEqual(read["version"], "1.2.3")
        XCTAssertEqual(read[raw: "dirty"], "false")
        XCTAssertEqual(read.sums(only: "x").map(\.name), ["app", "viewer"])
        XCTAssertEqual(read.versions?.map(\.value), ["1.2.3", "2.0.0"])
        XCTAssertEqual(Manifest("{\n  \"binary_sha256\": \"aa\",\n  \"binary_versions\": {}\n}\n")?.sums(only: "app"), [.init(name: "app", value: "aa")])
        XCTAssertEqual(Manifest("{\n  \"binary_versions\": {}\n}\n")?.versions, [])
        for odd in ["", "{}", "{\n  \"version\": \"1.2.3\"\n", "{\n    \"version\": \"1.2.3\"\n}\n", text.replacingOccurrences(of: "\"identifier\"", with: "\"other\""), text.replacingOccurrences(of: "  ]\n", with: "")] {
            XCTAssertNil(Manifest(odd), odd)
        }
        for odd in ["{\"app\": 1}", "{\"app\": \"1.2.3\", }", "\"app\"", "{\"app\": {\"a\": \"b\"}}"] { XCTAssertNil(Manifest("{\n  \"binary_versions\": \(odd)\n}\n")?.versions, odd) }
    }
}
