import Foundation

/// One kind of private detail: what it looks for, in which files, and what is fine by itself.
struct Kind {
    /// What a find is read as. A release's archive is searched for homes and secrets alone.
    enum Reads { case match, address, home, secret }

    let name: String
    let reads: Reads
    /// The files it is for, tried from the start of each folder and name in a path; nil for all.
    let files: SearchPattern?
    let filesText: String
    /// Nil for an address, which is read by Addresses.
    let pattern: SearchPattern?
    /// Each matches the whole of a find that is fine.
    let allowed: [SearchPattern]

    init(_ name: String, files: String = "", pattern: String, allowed: [String] = [], reads: Reads = .match, unicode: Bool = false) throws {
        self.name = name
        self.reads = reads
        filesText = files
        do {
            self.pattern = reads == .address ? nil : try .toSearchFor(pattern, unicode: unicode)
        } catch {
            throw Refusal("the pattern for \"\(name)\" isn't one that can be searched for")
        }
        guard !Self.startsWithASlash(files) else {
            throw Refusal("\"\(name)\"'s pattern for files has a \"/\" at a start, where no folder or name has one: leave it out")
        }
        do { self.files = files.isEmpty ? nil : try SearchPattern("^(?:\(files))") } catch {
            throw Refusal("\"\(name)\"'s pattern for files isn't one that can be searched for")
        }
        do { self.allowed = try allowed.map { try SearchPattern($0, whole: true) } } catch {
            throw Refusal("what \"\(name)\" allows couldn't be told")
        }
    }

    /// A pattern, or a choice in one, that starts with a "/" it can't do without.
    private static let slash = try! Ere(#"^(\^|\\A|\((\?[a-zA-Z-]*[:)])?|([^()]|\([^()]*\))*\|)*\\?/([^?*|)]|$)"#, utf8: false)
    private static func startsWithASlash(_ files: String) -> Bool { slash.matches(Bytes(files.utf8)) }

    func covers(_ path: String) throws -> Bool {
        guard let files else { return true }
        var rest = path.unicodeScalars[...]
        while true {
            if try files.holds(String(rest)) { return true }
            guard let slash = rest.firstIndex(of: "/") else { return false }
            rest = rest[rest.index(after: slash)...]
        }
    }
}

/// The kinds an app's half names, each by the word its rk_disclosure_… function ends in.
///
/// Everyday file names have some of these shapes. An image's that gives its scale is fine by itself,
/// and only the app can say which others are its own.
enum Kinds {
    /// This machine's names, as it runs; nil for one that can't be read.
    typealias MachineNames = () -> [String?]

    static func named(_ word: String, _ words: [String], machine: MachineNames) throws -> [Kind] {
        guard let name = words.first, !name.isEmpty || word == "kind" else { throw unknown }
        let fine = Array(words.dropFirst())
        switch word {
        case "kind":
            guard words.count >= 3 else { throw unknown }
            return [try Kind(name, files: words[1], pattern: words[2], allowed: Array(words.dropFirst(3)))]
        case "addresses": return [try Kind(name, pattern: "", allowed: fine, reads: .address)]
        case "emails": return [try emails(name, files: "", fine)]
        // Not in a commit's people or message, where a contributor's own stands: those have no name.
        case "emails_in_files": return [try emails(name, files: ".", fine)]
        case "homes": return [try homes(name, fine)]
        case "local_hosts": return [try ending(name, #"[a-z0-9-]+"#, #"\.l[o]cal\b"#, fine)]
        case "tailnets": return [try ending(name, #"[a-z0-9.-]+"#, #"\.ts\.n[e]t(\b|_)"#, fine)]
        case "op_accounts": return [try ending(name, #"[a-z0-9_.-]+"#, #"\.1passw[o]rd\.(com|ca|eu)(\b|_)"#, fine)]
        // One of letters or of digits alone is a word or a number, and the last two are pieces of the
        // program packed in test/forwarder, which every app vendors.
        case "op_ids":
            return [try Kind(name, pattern: #"\b[a-z0-9]{26}\b"#,
                             allowed: ["[A-Za-z]+", "[0-9]+", "[a]gIqPP72ciiDIufa8k2Vtaklxs", "[3]5ps3VFspWUdm8P1VtdHx7JFe0"] + fine)]
        case "references": return try references(name, fine)
        case "clouds": return try clouds(name, fine)
        case "machine_names": return try machineNames(name, fine, machine())
        // Short words joined by dashes, as a style sheet's or a key type's name is, are no token. A
        // GitHub app's has the app's number and a "_" before the rest.
        case "tokens":
            return [try led(name, #"_|%[0-9a-f]{2}|\\[nrt]"#,
                            #"(sk-[a-z0-9_-]{20,}|gh[a-z]_([0-9]+_)?[a-z0-9]{20,}|github_pat_[a-z0-9_]{20,}|(xox[a-z]|xapp|xwfp)-[a-z0-9-]{10,})"#,
                            [#"sk(-[a-z]{1,14}[0-9]{0,5})+"#] + fine, .secret)]
        case "keys": return [try Kind(name, pattern: "BEGIN [A-Z ]*PRIVATE KEY", allowed: fine, reads: .secret)]
        default: throw unknown
        }
    }

    private static let unknown = Refusal("the app's half asks for a kind in words this doesn't take")

    private static func emails(_ name: String, files: String, _ fine: [String]) throws -> Kind {
        try Kind(name, files: files, pattern: #"[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}"#,
                 allowed: [#"(?i)[^@]*@[0-9]x\.(png|jpe?g|gif|tiff?|pdf)"#] + fine)
    }

    /// A folder in /Users or /home, in any case since macOS takes any, wherever in a path they stand.
    private static func homes(_ name: String, _ fine: [String]) throws -> Kind {
        // In /Users a name may start with a mark or any letter, never with what opens a pattern or a
        // template, "<" "%" "(" "[" "{". A link writes "é" as %C3%A9. The shell's word for whoever
        // runs it names no one.
        let person = #"[!#$+.=@^~-]*((?u:[\p{L}\p{M}\p{N}\p{So}_])|[\x80-\xff][a-z0-9_]|%[c-f][0-9a-f]%[89ab])(?u:[\p{L}\p{M}\p{N}._-])*"#
        return try Kind(name, pattern: "/(Us[e]rs/\(person)|h[o]me/[a-z0-9_][a-z0-9._-]*)",
                        allowed: ([#"\$USER"#] + fine).map { "/[^/]+/(?:\($0))\\.?" }, reads: .home)
    }

    /// Names that end in END, but these.
    private static func ending(_ name: String, _ pattern: String, _ end: String, _ fine: [String]) throws -> Kind {
        try Kind(name, pattern: pattern + end, allowed: fine.map { "[.-]*(?:\($0))(?i:\(end))" })
    }

    /// PATTERN at a word's start or right after LEAD, such as a \n written out, whose letter would hide
    /// that start. LEAD is then part of the find, so what is fine may have it too.
    private static func led(_ name: String, _ lead: String, _ pattern: String, _ fine: [String], _ reads: Kind.Reads = .match) throws -> Kind {
        try Kind(name, pattern: "(\\b|\(lead))\(pattern)", allowed: fine.map { "(?i:\(lead))?(?:\($0))" }, reads: reads)
    }

    /// 1Password references but to these vaults, and as ReleaseKit's own scripts write them. A vault
    /// can hold a space, so one reference's can run into the next: that is a find of its own.
    private static func references(_ name: String, _ fine: [String]) throws -> [Kind] {
        [try Kind(name, pattern: ##"o[p]://([^/\\s"'`)\]},][^/"'`)\]},]*)?"##,
                  allowed: ["o[p]://", #"o[p]://(VAULT|<vault>|\(\[\^|[$](rkkn_vault_id|rkkn_vault_name|rksi_vault))"#]
                      + fine.map { "o[p]://(?:\($0))" }),
         try Kind(name, pattern: ##"o[p]://[^/"'`)\]},]*o[p]://"##)]
    }

    /// An account's number, a resource's name, a host inside a company and a range of addresses. Part
    /// of a UUID or of a decimal can be twelve digits too, so each of those is taken whole.
    private static func clouds(_ name: String, _ fine: [String]) throws -> [Kind] {
        [try Kind("\(name): account number", pattern: #"\b([0-9a-f]{8}(-[0-9a-f]{4}){3}-|[0-9]+\.)?[0-9]{12}(\.[0-9]+)?\b"#,
                  allowed: [#"(?i)[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9]{12}"#, #"[0-9]+\.[0-9]{12}"#, #"[0-9]{12}\.[0-9]+"#] + fine),
         try led("\(name): resource name", #"_|%[0-9a-f]{2}|\\[nrt]"#, "a[r]n:[a-z-]*:", fine),
         try Kind("\(name): internal host", pattern: #"[a-z0-9.-]*\.(internal|corp|intranet)\b"#, allowed: fine),
         try Kind("\(name): range of addresses", pattern: #"\b[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}\b"#, allowed: fine)]
    }

    /// A path or a prompt copied from this machine's terminal carries its names. One under four letters
    /// is in ordinary words, and the short host name can be one.
    private static func machineNames(_ name: String, _ fine: [String], _ machine: [String?]) throws -> [Kind] {
        try machine.compactMap { given in
            guard let given, !given.isEmpty else { throw Refusal("this machine's name couldn't be read, so nothing is proved clean") }
            guard given.unicodeScalars.count >= 4 else { return nil }
            return try Kind(name, pattern: PatternSyntax.quoted(given), allowed: fine, unicode: true)
        }
    }

    /// Of an archive, only the tokens, the keys and the homes, the kit's own where the app has none.
    /// MEASURED (35 compiled programs): 7 hold an address's shape, and none a token's or a key's.
    static func ofAnArchive(_ kinds: [Kind]) throws -> [Kind] {
        let kept = kinds.filter { $0.reads == .home || $0.reads == .secret }
        if kept.contains(where: { $0.reads == .home }) { return kept }
        return try kept + [homes("home folder", ["me", "you", "someone", "[Ee]xample", "Shared"])]
    }
}
