import Foundation

/// What was read to be searched, and how it is said.
struct Reading {
    var text = SearchText()
    /// "7 files, as staged"
    var looked = ""
    var report = Report()
    /// A release's archive can be a find by what it records, with no list.
    var recorded = ""
}

/// Each way to read what is to be searched. Whatever can't be read whole is a Refusal: git's own list of
/// the files and commits is held to what its lines were of.
struct Reader {
    let repository: Repository
    let git: Git
    let world: World

    private static let unproved = "so nothing is proved clean"

    /// What the index holds that TREE doesn't, and how many files that is.
    private func added(since tree: String, git: Git, to text: inout SearchText, _ take: ((AddedLine) -> Void)? = nil) throws -> Int {
        guard let diff = git.answer(["diff-index", "--cached"] + Diff.whole + [tree]) else { throw Refusal("what git holds couldn't be read") }
        do {
            return try Diff.read(diff[...], into: &text, added: take) { id in
                guard let blob = git.objects([id])?.first, blob.type == "blob" else { throw Diff.Torn() }
                return blob.bytes
            }
        } catch is Diff.Torn {
            throw Refusal("git's list of the files and the lines it gave aren't of the same ones, \(Self.unproved)")
        }
    }

    /// git's id for a tree of no files.
    private func nothing() throws -> String {
        guard let id = git.lines(["hash-object", "-t", "tree", "/dev/null"])?.first else { throw Refusal("git couldn't be asked") }
        return id
    }

    // MARK: - A commit being made, and the files as they are

    /// What the commit being made adds, its lines given to TAKE too; BASE is what it was held to.
    func staged(_ take: ((AddedLine) -> Void)? = nil) throws -> (reading: Reading, base: String) {
        var reading = Reading(), base = "HEAD", count: Int
        do { count = try added(since: base, git: git, to: &reading.text, take) } catch {
            // A repository's first commit has none before it.
            guard git.run(["rev-parse", "--quiet", "--verify", "HEAD"], nil)?.status == 1 else { throw error }
            base = try nothing()
            reading.text = SearchText()
            count = try added(since: base, git: git, to: &reading.text, take)
        }
        reading.looked = "\(count) files, as staged"
        let (git, held) = (git, base)
        // git commit -a, or of a file by name, has an index of its own here, gone once the commit is
        // refused. A tree of it outlasts that: in git's store, as the commit's own would be, until git
        // clears out what nothing uses.
        let own = Repository.same(repository.index, repository.ownIndex)
        reading.report.fileLookup = {
            var lookup = "git diff --cached --no-renames --name-only"
            if !own, let tree = git.lines(["write-tree"])?.first, let on = held == "HEAD" ? git.lines(["rev-parse", "HEAD"])?.first : held {
                lookup = "git diff-tree -r --no-renames --ignore-submodules=none --name-only \(on) \(tree)"
            }
            return lookup + " | sed -n Np"
        }
        return (reading, base)
    }

    /// Every file git would take now, read as a commit of them would hold it: through an index and a
    /// store of objects of its own, so nothing here changes.
    func tree() throws -> Reading {
        var template = Array("\(world.setting("TMPDIR") ?? "/tmp")/check-disclosure.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { throw Refusal("there's no temporary folder to work in") }
        let work = String(cString: made)
        // It comes to hold every file here, so it goes however this ends, by a signal too.
        let cleanUp = Ending.shared.add { try? FileManager.default.removeItem(atPath: work) }
        defer { Ending.shared.complete(cleanUp) }
        do {
            try FileManager.default.createDirectory(atPath: "\(work)/objects", withIntermediateDirectories: false)
            if access(repository.index, F_OK) == 0 { try FileManager.default.copyItem(atPath: repository.index, toPath: "\(work)/index") }
        } catch { throw Refusal("the temporary folder to work in can't be written to") }
        let git = world.git(repository.root, ["GIT_INDEX_FILE": "\(work)/index", "GIT_OBJECT_DIRECTORY": "\(work)/objects",
                                              "GIT_ALTERNATE_OBJECT_DIRECTORIES": repository.objects])
        guard let add = git.run(["add", "--all", "."], nil), add.status == 0 else { throw Refusal("a file here couldn't be read") }
        // MEASURED (git 2.54): git passes over a folder it can't open, and a changed file in one it can't
        // enter, saying so and exiting 0. Its other warnings are harmless.
        let said = RawText.decode(add.said)
        if ["could not open directory", ": Permission denied", ": Operation not permitted"].contains(where: said.contains) {
            throw Refusal("a folder here, or a file in one, couldn't be read, \(Self.unproved)")
        }
        var reading = Reading()
        let count = try added(since: nothing(), git: git, to: &reading.text)
        guard count > 0 else { throw Refusal("git lists no files, so there was nothing to search") }
        reading.looked = "\(count) files, each as it is now"
        // A file deleted here is listed twice, and is not one of those read.
        reading.report.fileLookup = { "(git ls-files -co --exclude-standard; git ls-files -d) | LC_ALL=C sort | uniq -u | sed -n Np" }
        return reading
    }

    // MARK: - Commits, branches and tags

    struct Ref { let object, name: String }

    /// Each commit git rev-list's arguments name: its people, its message and what it adds; then each
    /// branch's and tag's name, and the message of a tag that has one, and of a tag it is a tag of.
    func history(_ revisions: [String], refs: [Ref] = [], mayBeNone: Bool = false) throws -> Reading {
        let unread = Refusal("a commit, a branch or a tag couldn't be read")
        guard let commits = git.lines(["rev-list", "--topo-order", "--reverse"] + revisions) else { throw unread }
        guard !commits.isEmpty || mayBeNone else { throw Refusal("git lists no commits, so there was nothing to search") }
        var reading = Reading(), files = 0
        if !commits.isEmpty {
            guard let all = git.answer(["diff-tree", "--stdin", "--root", "-r", "-c", "--always", "--abbrev"] + Diff.whole + ["--format=\(Self.format)"],
                                       input: Bytes((commits.joined(separator: "\n") + "\n").utf8)) else { throw unread }
            do {
                files = try Self.commits(all, listed: commits, into: &reading.text) { id in
                    guard let blob = git.objects([id])?.first, blob.type == "blob" else { throw unread }
                    return blob.bytes
                }
            } catch is Diff.Torn { throw unread }
        }
        let messages = try read(refs, into: &reading.text, unread)
        reading.looked = "\(commits.count) commits, \(commits.count + messages) messages, \(files) changed files"
        if !refs.isEmpty { reading.looked += ", \(refs.count) branches and tags" }
        reading.report.fileLookup = { "git diff-tree --root -r -c --no-commit-id --name-only COMMIT | sed -n Np" }
        return reading
    }

    /// No commit holds a NUL, and no line git gives of one starts with one but this.
    static let format = "%x00%H%x00%h%x00%an <%ae>%x00%cn <%ce>%x00%B%x00"

    /// Adds each of LISTED from git's answer in that form: how many files they change.
    static func commits(_ all: Bytes, listed: [String], into text: inout SearchText, blob: (String) throws -> ArraySlice<UInt8>) throws -> Int {
        var at = 0, files = 0, read = 0
        while at < all.count {
            guard all[at] == 0 else { throw Diff.Torn() }
            at += 1
            var fields: [ArraySlice<UInt8>] = []
            for _ in 0..<5 {
                guard let end = all[at...].firstIndex(of: 0) else { throw Diff.Torn() }
                fields.append(all[at..<end])
                at = end + 1
            }
            guard read < listed.count, fields[0].elementsEqual(listed[read].utf8), at < all.count, all[at] == 0x0A else { throw Diff.Torn() }
            read += 1
            let commit = RawText.decode(fields[1])
            text.begin(.init(commit: commit, what: "the author"))
            text.add(fields[2], at: 1)
            text.begin(.init(commit: commit, what: "the committer"))
            text.add(fields[3], at: 1)
            text.begin(.init(commit: commit, what: "the message"))
            text.addMessage(fields[4])
            // From one line break to where the next commit starts.
            var end = at
            while let line = all[end...].firstIndex(of: 0x0A) {
                end = line + 1
                if end == all.count || all[end] == 0 { break }
            }
            files += try Diff.read(all[(at + 1)..<max(end, at + 1)], commit: commit, into: &text, blob: blob)
            at = end
        }
        guard read == listed.count else {
            throw Refusal("git lists \(listed.count) commits and \(read) were read, so nothing is proved clean")
        }
        return files
    }

    private func read(_ refs: [Ref], into text: inout SearchText, _ unread: Refusal) throws -> Int {
        // What each ref's object is, and what a tag is a tag of, until each comes to a commit.
        var tags = [[ArraySlice<UInt8>]](repeating: [], count: refs.count), left = refs.enumerated().map { ($0.offset, $0.element.object) }
        for _ in 0..<100 where !left.isEmpty {
            guard let objects = git.objects(left.map(\.1)) else { throw unread }
            var next: [(Int, String)] = []
            for ((index, _), object) in zip(left, objects) where object.type != "commit" {
                let first = String(decoding: object.bytes.prefix { $0 != 0x0A }, as: UTF8.self)
                guard object.type == "tag", first.hasPrefix("object ") else { throw unread }
                tags[index].append(object.bytes)
                next.append((index, String(first.dropFirst("object ".count))))
            }
            left = next
        }
        guard left.isEmpty else { throw unread }
        for (index, ref) in refs.enumerated() {
            var name = Substring(ref.name)
            for prefix in ["refs/remotes/origin/", "refs/heads/", "refs/tags/"] where name.hasPrefix(prefix) { name = name.dropFirst(prefix.count) }
            text.begin(.init(what: "ref", number: index + 1, name: String(name)))
            text.addName(at: SearchText.newName)
            for tag in tags[index] {
                text.begin(.init(what: "message of ref", number: index + 1, name: String(name)))
                text.addMessage(tag)
            }
        }
        return tags.joined().count
    }

    /// What a push to REMOTE would publish, from git's line for each ref; nil where it only deletes.
    func push(to remote: String, _ lines: Bytes) throws -> Reading? {
        var refs: [Ref] = []
        lines.eachLine { line in
            let words = RawText.decode(line).split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            // An id all zeros is a deletion's.
            if words.count >= 3, words[1].contains(where: { $0 != "0" }) { refs.append(Ref(object: words[1], name: words[2])) }
        }
        guard !refs.isEmpty else { return nil }
        // For an address, git gives that in a remote's name's place, and no commit is known to be there.
        guard git.lines(["remote"])?.contains(remote) == true else {
            throw Refusal("this push is to an address, so what is published there already can't be told: push to a remote by its name (git remote add NAME ADDRESS)")
        }
        var reading = try history(refs.map(\.object) + ["--not", "--remotes=\(remote)"], refs: refs, mayBeNone: true)
        reading.report.refLookup = "Its number, N, is its place in this push."
        return reading
    }

    /// Every commit, branch and tag of origin's.
    func published() throws -> Reading {
        guard !repository.shallow else { throw Refusal("this clone is shallow, so it doesn't hold the whole history") }
        guard let listed = git.run(["for-each-ref", "--format=%(objectname) %(refname)", "refs/remotes/origin", "refs/tags"], nil), listed.status == 0 else {
            throw Refusal("the branches and tags couldn't be listed")
        }
        guard !RawText.decode(listed.said).contains("warning: ignoring ") else {
            throw Refusal("a branch or tag here is broken and git passes it over, \(Self.unproved)")
        }
        var refs: [Ref] = []
        listed.out.eachLine { line in
            let words = RawText.decode(line).split(separator: " ", maxSplits: 1).map(String.init)
            refs.append(Ref(object: words[0], name: words.count > 1 ? words[1] : ""))
        }
        var reading = try history(["--remotes=origin", "--tags"], refs: refs)
        reading.report.refLookup = "git for-each-ref refs/remotes/origin refs/tags | sed -n Np"
        return reading
    }
}

// MARK: - Text that is in no repository

extension Reading {
    /// FILES' text, each shown by the path given.
    static func files(_ paths: [String], in world: World) throws -> Reading {
        var reading = Reading()
        for (index, path) in paths.enumerated() {
            guard let bytes = try? Files.read(world.path(path)) else { throw Refusal("file \(index + 1) of those given can't be read") }
            let shown = path.replacingOccurrences(of: "\n", with: " ")
            reading.text.begin(.init(what: shown, name: shown))
            reading.text.addLines(bytes)
        }
        return reading
    }

    /// A commit's message. MARK asks git for the sign its comments start with.
    static func message(_ bytes: Bytes, edited: Bool, mark: () -> String?) -> Reading {
        var reading = Reading()
        reading.text.begin(.init(what: "the message"))
        reading.text.addMessage(edited ? withoutDiff(bytes, mark: mark) : bytes)
        reading.looked = "the commit's message"
        reading.report.edited = edited
        return reading
    }

    /// An editor's message, less commit -v's diff. Without -v git keeps what is under a cut line, so all
    /// else is read, a comment too: only git knows which it will keep.
    static func withoutDiff(_ bytes: Bytes, mark: () -> String?) -> Bytes {
        let cut = " ------------------------ >8 ------------------------"
        var lines: [ArraySlice<UInt8>] = []
        bytes.eachLine { lines.append($0) }
        guard lines.contains(where: { $0.ends(with: cut.utf8) }), let mark = mark() else { return bytes }
        let marked = Bytes(mark.utf8), whole = Bytes((mark + cut).utf8)
        var from: Int?
        for (index, line) in lines.enumerated() {
            if from == nil {
                if line.elementsEqual(whole) { from = index }
            } else if line.begins("diff --git ") {
                return Bytes(lines[..<from!].joined(separator: [0x0A])) + [0x0A]
            } else if !line.starts(with: marked) { from = nil }
        }
        return bytes
    }

    /// The sign git's comments start with, or nil where only git can tell. Usage: with its settings'
    /// lines, and whether it has any
    static func commentMark(_ answer: Answer?) -> String? {
        guard let answer else { return nil }
        if answer.status == 1 { return "#" }
        guard answer.status == 0, let last = answer.out.split(separator: 0x0A).last else { return nil }
        let value = RawText.decode(last.drop { $0 != 0x20 }.dropFirst())
        return value == "auto" ? nil : value
    }

    /// A release's ARCHIVE.tar.gz.
    static func archive(_ path: String) throws -> Reading {
        guard let packed = try? Files.read(path) else { throw Refusal("the archive given can't be read") }
        var reading = Reading()
        guard let tar = Programs.run("/usr/bin/gzip", ["-dc", "--", path]), tar.status == 0,
              let archive = try? Archive(tar.out, packed: Bytes(packed.prefix(4)), into: &reading.text) else {
            throw Refusal("the archive given couldn't be read")
        }
        reading.looked = "the archive's \(archive.entries) entries, \(archive.files) files, and what it records of them"
        reading.recorded = archive.recorded
        reading.report.fileLookup = { "COPYFILE_DISABLE=1 tar -tzf ARCHIVE | sed -n Np" }
        return reading
    }
}
