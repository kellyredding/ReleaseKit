import XCTest
@testable import ReleaseTools

/// What each kind of private detail finds and what it leaves alone, a line a case; and the two looked for
/// in every app.
final class KindsTests: ToolsTestCase {
    private let desk = "Zz Désk (two) No.1", host = "zz-desk-two"

    /// Judges every row by one check: KIND finds something on that line, or doesn't.
    private func judge(_ kind: String, _ word: [String], finds: [String] = [], leaves: [String] = [], names: [String?] = [],
                       line: UInt = #line) throws {
        let (_, found) = try look(half(word), files(["rows": finds + leaves]), names: names)
        for (index, text) in (finds + leaves).enumerated() {
            XCTAssertEqual(found.contains(Said(kind, "rows:\(index + 1)")), index < finds.count, "\(kind): \(text)", line: line)
        }
        for text in finds { XCTAssertFalse(everything.contains(text), "printed a find", line: line) }
    }

    func testTokens() throws {
        let b = Made.letters, gh = "gh", sk = "s" + "k", xox = "xo" + "x", grained = "git" + "hub_pat_11\(b)Ab_\(b)\(b)\(b)"
        let jwt = "\(gh)s_1234567_\(b)\(b).\(b)"
        try judge("API token", ["tokens", "API token", "gh[p]_x{20}"], finds: "pousr".map { "token: \(gh)\($0)_\(b)\(b)" } + [
            grained, "\(sk)-\(b)\(b)", "\(sk)-abcdefghijklmnopqrstu", "KEY=\"\(sk)-ant-api03-\(b)\(b)-\(b)_\(b)\"", "\(sk)-proj-\(b)\(b)",
            "\(sk)-proj-abcdefghijklmnopqrstuvwxyz", "\(sk)-A1b-C2d_E3f-G4h-J5k-L6m", "\(sk)-or-v1-0123456789abcdef0123456789abcdef",
            "\(xox)b-0123456789-abcdef", "xa" + "pp-1-A0123456789-0123456789-abcdef", "xw" + "fp-0123456789-abcdef", jwt + "-_\(b).\(b)",
            "{\"env\":\"A=b\\n\(gh)p_\(b)\(b)\"}", "x\\r\(sk)-ant-\(b)\(b)", "x\\t\(xox)b-0123456789-abcdef", "x\\n\(jwt)",
            "sk-fading-circle-before-after \(sk)-ant-\(b)",
        ], leaves: [
            ".sk-fading-circle-before-after { } .sk-circle12-and-a-child-of-it", #"a {}\nsk-fading-circle-before-after\tsk-circle12-and-a-child-of-it"#,
            "sk-ssh-ed25519-cert-v01 sk-ecdsa-sha2-nistp256-cert-v01", "a task-force-of-twenty-people, disk-0123456789-0123456789",
            #"x\ndisk-0123456789-0123456789 \task-force-of-twenty-people"#, "sk-ant-... ghp_... github_pat_<token> sk-ant-your-key-goes-here-please",
            "ghs_APPID_JWT ghs_1234567_<jwt> ghs_1234567_... xapp-<token> xwfp-...", "myxapp-0123456789-abcdef wxwfp-0123456789-abcdef",
            "gh[a-z]_([0-9]+_)?[a-z0-9]{20,} github_pat_[a-z0-9_]{20,} (xox[a-z]|xapp|xwfp)-[a-z0-9-]{10,}",
        ])
        // A "_" or a percent code hides where a word starts, as a line break written out does.
        for lead in ["_", "%0A", "%0a", "%3D", "%3d", "%22"] {
            try judge("API token", ["tokens", "API token", "gh[p]_x{20}"],
                      finds: ("pousr".map { "\(gh)\($0)_\(b)\(b)" } + [jwt, grained, "\(sk)-ant-\(b)\(b)", "\(xox)b-0123456789-abcdef",
                              "xa" + "pp-1-A0123456789-abcdef", "xw" + "fp-0123456789-abcdef"]).map { "x\(lead)\($0)" },
                      leaves: ["x\(lead)\(gh)p_xxxxxxxxxxxxxxxxxxxx", "x\(lead)sk-fading-circle-before-after \(lead)sk-circle12-and-a-child-of-it",
                               "x\(lead)task-force-of-twenty-people \(lead)disk-0123456789-0123456789 \(lead)myxapp-0123456789-abcdef"])
        }
    }

    func testPrivateKeys() throws {
        let end = "ATE KEY"
        try judge("private key", ["keys", "private key"],
                  finds: ["", "RSA ", "EC ", "OPENSSH ", "ENCRYPTED "].map { "-----BEGIN \($0)PRIV\(end)-----" }
                      + ["-----BEGIN PGP PRIV\(end) BLOCK-----", "begin private" + " key"],
                  leaves: ["-----BEGIN PUBLIC KEY----- -----BEGIN CERTIFICATE----- -----END PRIV\(end)-----", "BEGIN [A-Z ]*PRIVATE KEY"])
    }

    func testAccounts() throws {
        let w = "1pass" + "word"
        try judge("account", ["op_accounts", "account", "(?i)example"], finds: [
            "https://acme.\(w).com/app", "my.\(w).com", "acme.\(w).eu", "acme-team.\(w).ca", "ACME.\(w).COM", "acme_team.\(w).com", "examples.\(w).com",
            "example.\(w).com acme.\(w).com", "acme.\(w).com_login", "_acme.\(w).eu_", "example.\(w).com_acme.\(w).com",
        ], leaves: ["example.\(w).com_login example.\(w).ca_", "https://example.\(w).com Example.\(w).eu ...example.\(w).ca",
                    "<account>.\(w).com ${account}.\(w).com", "\(w).com and www.\(w).community"])
    }

    func testIds() throws {
        try judge("id", ["op_ids", "id", "[z]z26made0up0id0that0is0fin"], finds: [
            "k7m2q9x4w8r3t6" + "y1z5b0n7c2v9", "K7M2Q9X4W8R3T6" + "Y1Z5B0N7C2V9", "agIqPP72ciiDI" + "ufa8k2Vtaklxz", "35ps3VFspWUdm" + "8P1VtdHx7JFe1",
        ], leaves: ["zz26made0up0id0that0is0fin", "abcdefghijklmnopqrstuvwxyz allowsNonnumericFormatting 01234567890123456789012345",
                    "k7m2q9x4w8r3t6y1z5b0n7c2v k7m2q9x4w8r3t6y1z5b0n7c2v9z", "+agIqPP72ciiDI" + "ufa8k2Vtaklxs/ 35ps3VFspWUdm" + "8P1VtdHx7JFe0/"])
    }

    func testTailnets() throws {
        let n = ".ts" + ".net"
        try judge("tailnet", ["tailnets", "tailnet", #"(?i)([a-z0-9-]+\.)*example"#], finds: [
            "tail1a2b3c\(n)", "https://box.tail1a2b3c\(n):8443", "box.acme-corp\(n)", "BOX.ACME.TS" + ".NET", "box.myexample\(n)", "box.example\(n) box.acme\(n)",
            "box.tail1a2b3c\(n)_8443", "_box.acme-corp\(n)_", "box.example\(n)_box.acme\(n)",
        ], leaves: ["box.example\(n)_8443 example\(n)_", "example\(n) https://box.example\(n):8443 a.b.Example\(n)", "<host>.<tailnet>\(n) *\(n)",
                    "notes.ts network.ts.nets"])
    }

    func testClouds() throws {
        let a = "123456" + "789012", r = "ar"
        let word = ["clouds", "cloud", "1{12}", #"metadata\.internal"#, #"10\.0\.0\.0/8"#, "a[r]n:example:"]
        try judge("cloud: account number", word, finds: [
            "account: \(a)", "acme-\(a) and \(a).registry.example.com", "https://example.com/\(a)/queue", "0b0e7a52-5d3c-4c1e-9a51-000000000001 \(a)",
        ], leaves: ["0b0e7a52-5d3c-4c1e-9a51-000000000001 0B0E7A52-5D3C-4C1E-9A51-000000000001", "0.707106781187 203012312359.59",
                    "12345678901 1234567890123 v123456789012", "111111111111"])
        try judge("cloud: resource name", word, finds: [
            "\(r)n:aws:iam::\(a):role/x", "\(r)n:aws-cn:s3:::x", "{\"env\":\"A=b\\n\(r)n:aws:iam::\(a):role/x\"}", "x\\t\(r)n:aws:s3:::x", "old_\(r)n:aws:s3:::x",
            "https://example.com/?q=%22\(r)n:aws:s3:::x%22",
        ] + ["%2F", "%3A", "%2f", "%22"].map { "x\($0)\(r)n:aws:s3:::x" }, leaves: [
            #"arn:example:x \narn:example:x \tarn:example:x old_arn:example:x %22arn:example:x"#, #"warn::shout learn:more: barn:red: \nbarn:red: \nlearn:more:"#,
        ] + ["%2F", "%3A", "%2f", "%22"].map { "x\($0)arn:example:x" })
        try judge("cloud: internal host", word, finds: ["db.acme.internal", "wiki.corp", "http://intranet.intranet/", "*.internal", "my.metadata.internal"],
                  leaves: ["a.internally b.corporate c.internals", "src/internal/x", "http://metadata.internal/"])
        try judge("cloud: range of addresses", word, finds: ["10.20.30" + ".0/24", "10.0.0" + ".0/80"],
                  leaves: ["10.0.0" + ".0/8", "127.0.0.1 127.0.0.1/index 1/2/30"])
    }

    func testThisMachinesNames() throws {
        try judge("this machine", ["machine_names", "this machine"],
                  finds: ["at the \(desk) now", "zz dÉsk (TWO) no.1", "me@\(host):~"], leaves: ["Zz Désk two Nox1", "a sea otter"], names: [desk, host])
        // Three letters, in five bytes, are in ordinary words; four aren't. One said to be fine is left.
        try judge("this machine", ["machine_names", "this machine"], finds: ["the éàxé"], leaves: ["the éàx alone"], names: ["éàx", "éàxé"])
        let fine = try look(half(["machine_names", "this machine", "zz-desk-.*"]), message("fix: a", "", "ssh \(host)", "ssh \(desk)"), names: [desk, host])
        finds(fine.found, Said("this machine", "the message:4"))
        let named = try look(half(["machine_names", "this machine"]), files(["\(host).txt": ["fine"]]), names: [desk, host])
        finds(named.found, Said("this machine", "file 1: its name"))
        for names in [[nil, host], [desk, nil], ["", host]] as [[String?]] {
            refuses("this machine's name couldn't be read") { try look(half(["machine_names", "this machine"]), message("fine"), names: names) }
        }
        XCTAssertFalse(everything.contains(host) || everything.contains(desk))
    }

    func testEmails() throws {
        let fine = #"[^@]*@example\.com"#
        try judge("email", ["emails", "email", fine],
                  finds: [Made.mail, "icon@2x.png \(Made.mail)", "icon@2x." + "png.acme.dev", "icon@12x." + "png"],
                  leaves: ["pat@example.com", "icon@2x.png Icon-60@3x.PNG a/b@2x.jpg c@1x.jpeg d@2x.gif e@2x.tiff f@3x.pdf"])
        // In files alone: not a commit's people or message, but a file's name, a ref's and a tag's.
        var reading = files(["b": ["ask \(Made.mail)", "pat@example.com, \(Made.mail)", "pat@example.com", "icon@2x.png"], Made.mail: []])
        for what in ["the author", "the committer", "the message"] {
            reading.text.begin(.init(commit: "abc1234", what: what))
            reading.text.addMessage(Bytes("by \(Made.mail)".utf8))
        }
        reading.text.begin(.init(what: "message of ref", number: 1, name: "v1"))
        reading.text.addMessage(Bytes("for \(Made.mail)".utf8))
        let inFiles = try look(half(["emails_in_files", "email", fine]), reading)
        finds(inFiles.found, Said("email", "b:1"), Said("email", "b:2"), Said("email", "file 2: its name"), Said("email", "message of ref v1:1"))
        let everywhere = try look(half(["emails", "email", fine]), reading)
        XCTAssertTrue(Set(everywhere.found).isSuperset(of: ["the author", "the committer", "the message"].map { Said("email", "abc1234 \($0):1") }))
    }

    func testHomes() throws {
        let s = Made.users, h = Made.home
        try judge("home", ["homes", "home", "example", #"Screen\.swift"#, #"\.localized"#, "zoë"], finds: [
            "cd \(s)/pat/x", "cd /us" + "ers/pat", "cd \(h)/pat", "/mnt/disk\(h)/pat /srv\(h)/pat", "\(h)/Window.swift", "\(s)/examples", "\(s)/q",
            "\(s)/example \(s)/pat", "\(h)/_pat", "\(s)/9pat", "$tmp/home/.config \(h)/pat", "cd \(s)/.pat/x", "cd /us" + "ers/..pat", "cd \(s)/$pat", "cd \(s)/$USERS",
            "cd \(s)/émile", "cd \(s)/é", "cd \(s)/дом", "cd \(s)/★pat", "file://\(s)/%C3%A9mile", "file://\(s)/%c3%a9", "cd \(s)/\u{F7E9}mile",
            "cd \(s)/exampleé", "cd \(s)/example\u{0301}",
        ] + "!#+=@^~-".map { "cd \(s)/\($0)pat" }, leaves: [
            "/Users/example/x /home/example. /users/example ui/ho" + "me/Screen.swift", #"$tmp/home/.config "$sandbox/home/.local/bin" /home/-x"#,
            "/Users/<name>/x /Users/$USER /home/${USER} /Users and /home", "\(s)/.localized \(s)/zoë",
            #""/Users/$USER", /Users/$USER. /Users/$USER: /Users/${USER}/x"#,
            "/Users/%s /Users/%@ /Users/[^/]+ /Users/(a|b) /Users/{name} /Users/* /Users/?q=1 /Users/:id /Users/|/x",
            ##"/Users/\(name) /Users/#{name} /Users/$(whoami) /Users/$((1)) "/Users/\n""##, "/Users/... /Users/.../x /Users/… /Users/. /Users/.. /Users/.* /Users/.+",
            "/Users/~ /Users/- /Users/$ /Users/@/x /Users/=== /Users/, /Users/; “/Users/”",
            "/Users/example, /Users/example: /Users/example) /Users/example’s /Users/example… “/Users/example”",
            "/home/.pat /home/$pat /home/@pat /home/émile /home/example.é",
        ])
    }

    func testLocalHostsAndVaults() throws {
        let l = Made.local, o = Made.reference
        try judge("local host", ["local_hosts", "local host", "example", "settings"],
                  finds: ["ssh build-box\(l)", "ssh BUILD-BOX.LOC" + "AL:80", ".env\(l)", "compose\(l).yml"],
                  leaves: ["example\(l) settings\(l).json", "~/\(l)/bin /usr/local/bin a\(l)e"])
        try judge("vault", ["references", "vault", "Example"],
                  finds: ["\(o)Acme/Item", "\(o)VAULTS/ITEM", "\(o)<vaults>/x", "\(o)$rksi_vaults/x", "\(o)$rksi_vault acme/x", "\(o)<vault> \(o)Acme/Item"],
                  leaves: ["op://Example/Item", "op://VAULT/ITEM op://<vault>/<item>",
                           #"op://$rkkn_vault_id/$rkkn_id op://$rkkn_vault_name/x "op://$rksi_vault/$rksi_title""#])
    }

    func testAddresses() throws {
        let q = Made.address
        try judge("network address", ["addresses", "network address", #"127\.0\.0\.1"#], finds: [
            q, "http://\(q)/api", "\(q):8090", "someone@\(q)", "`\(q)`", "[\(q)]", "It is at \(q).", "\(q)/24", "server:\(q)", "http://\(q).nip.io",
            "http%3A%2F%2F\(q)%3A8090", "'device\\t\(q)'", "host-\(q).log", "\(q)-backup", "127.0.0.1 \(q)", "127.0.0.1-\(q)", "http://127.0.0.1:80/peer/\(q):81",
            "example@example.com, \(q)", "app.\(q).nip.io", "\(q).52344", "web01-\(q)", "127.0.0.1..\(q)", "...\(q)", "<\(q)>", "{\(q)}", "“\(q)”", "\\\"\(q)\\\"",
        ], leaves: [
            "v\(q)", "\(q).5", "\(q)rc1", "zm.5.3.2.1", "c.5.3.2.1l-2", "M3-1.5.5.5", "c-1.5.5.5-2.5", "l 1.5.5.5-2 3", "127.0.0.1:80", "http://127.0.0.1/",
            "someone@127.0.0.1", "`127.0.0.1`", "[127.0.0.1]", "127.0.0.1/24", "It is at 127.0.0.1.", "http%3A%2F%2F127.0.0.1%3A8090", #"'a\t127.0.0.1:40'"#,
            "127.0.0.1-127.0.0.1", ".5.3.2.1", "s-.5.3.2.1", "l1.5.5.5z", "0zm-1.5.5.5", "h -1.5.5.5",
        ])
    }

    /// Everyday names that look like one, said to be fine, then a real one beside or inside each.
    func testARealOneBesideWhatIsFine() throws {
        let q = Made.address, mail = Made.mail, h = Made.home, s = Made.users, l = Made.local, at = "ui/ho" + "me"
        let app = half(["addresses", "network address", #"127\.0\.0\.1"#], ["emails", "email address", #"[^@]*@example\.com"#],
                       ["homes", "home folder", "example", #"Screen\.kt"#, "icon", #"settings\.local\.json"#, #"a\.b"#, "index"],
                       ["local_hosts", "local host", "example", "settings", "env", "compose"])
        let real = ["\(at)/Screen.kt \(h)/pat", "file://\(h)/pat", "/Volumes/disk\(s)/pat", "icon@2x.png \(mail)", "icon@2x.png" + ".acme.dev",
                    "settings.local.json build-box\(l)", "build-box\(l):80/settings.local.json", "build-box\(l)/icon@2x.png", "\(at)/\(mail)/Screen.kt",
                    "\(at)/\(q)/Screen.kt", "\(q)/icon@2x.png", "settings.local.json@\(q)", "/Users/example \(s)/pat"]
        let (_, found) = try look(app, files([
            "names": ["\(at)/Screen.kt", "icon@2x.png", "settings.local.json", "/Users/example/x", "cd /home/example.", "example.local", "app/\(at)/a.b",
                      "app/us" + "ers/index", ".env.local", "compose.local.yml"],
            "real": real, "\(at)/icon@2x.png": [], "\(at)/settings.local.json": [], "\(at)/icon-2-\(q).png": [], "Users/pat/x": [],
        ]))
        XCTAssertEqual(Set(found.map(\.place).filter { $0.hasPrefix("real:") }), Set(real.indices.map { "real:\($0 + 1)" }))
        XCTAssertEqual(Set(found.filter { !$0.place.hasPrefix("real:") }), [
            Said("network address", "file 5: its name"), Said("home folder", "file 5: its name"), Said("home folder", "file 6: its name"),
        ])
    }

    func testTokensAndKeysAreLookedForInEveryApp() throws {
        let both = [Said("API token", "a:1"), Said("private key", "a:2")]
        let held = files(["a": [Made.token, "-----\(Made.keyLine)-----"]])
        finds(try look(half(["kind", "odd", "", "o[d]dity"]), held).found, both[0], both[1])
        finds(try look(half(["kind", "odd", "", "o[d]dity"]), held, [], ["--release"]).found, both[0], both[1])
        // A half that says what is fine: that alone is left alone, all else found by its names.
        let gh = "gh"
        let theirs = [Made.token, Made.keyLine, "\(gh)p_xxxxxxxxxxxxxxxxxxxx", "BEGIN MADE UP PRIV" + "ATE KEY", "\(gh)p_xxxxxxxxxxxxxxxxxxxxx", "x\\n\(gh)p_xxxxxxxxxxxxxxxxxxxx"]
        let own = half(["homes", "my home", "example"], ["tokens", "my token", "gh[p]_x{20}"], ["keys", "my key", "BEGIN MADE UP PRIV[A]TE KEY"])
        finds(try look(own, files(["a": theirs])).found, Said("my token", "a:1"), Said("my token", "a:5"), Said("my key", "a:2"))
    }

    func testAnArchiveIsSearchedForHomesAndSecretsAlone() throws {
        let app = half(["kind", "odd", "", "o[d]dity"], ["emails", "email"], ["homes", "my home", "example"], ["tokens", "my token"])
        let held = files(["a": [Made.token, Made.keyLine, "an oddity", Made.mail, "/home/example", "\(Made.home)/pat"]])
        finds(try look(app, held, [], ["--archive", "x"]).found, Said("my token", "a:1"), Said("private key", "a:2"), Said("my home", "a:6"))
        // With none of its own, whatever its other kinds say of /Users, the kit's.
        let none = files(["a": ["me", "you", "someone", "example", "Example", "Shared"].map { "/Users/\($0)" } + ["/Users/example \(Made.users)/pat", "\(Made.users)/yours"]])
        for app in [half(["kind", "my homes", "", "/U[s]ers/[a-z]+"]), CheckDisclosure.Half()] {
            finds(try look(app, none, [], ["--archive", "x"]).found, Said("home folder", "a:7"), Said("home folder", "a:8"))
        }
    }

    func testAHalfThatNamesNothingIsRefused() throws {
        refuses("the app's half names no kind and no list to look for") { try look(half(), files(["a": ["fine"]])) }
        var none = half(["kind", "odd", "", "odd"])
        none.isThere = false
        refuses("the app's half names no kind") { try look(none, files(["a": ["fine"]])) }
        for words in [["nope", "x"], ["kind", "x", ""], ["emails"]] {
            refuses("the app's half asks for a kind in words this doesn't take") { try look(half(words), files(["a": ["fine"]])) }
        }
    }

    // MARK: - A kind for some files

    func testEachFormOfAPatternForFiles() throws {
        let forms = [
            ("one", "one/"), ("two", "^two/"), ("three", "none/|^three/"), ("four", "(^four)/"), ("five", "(^|/)five/"), ("six", #"\Asix/"#),
            ("seven", "(?-m)^seven/"), ("eight", #"\beight/"#), ("nine", #"nine\b"#), ("ten", #"te\w+/a$"#), ("eleven", #"eleven/a\z"#),
            ("twelve", "(?:none|twelve)/"), ("thirteen", "thirteen(/|$)"), ("fourteen", "/?fourteen/"), ("fifteen", #"fifteen\/a"#), ("sixteen", "sixt.*/a$"),
            ("v12", #"v1\d+/"#), ("v34", "v3[0-9]{1}/"), ("v56", #"^v5\d{1}/"#), ("seventeen", "(?i)SEVENTEEN/"),
        ]
        for (name, pattern) in forms + [("one", forms.map(\.1).joined(separator: "|"))] {
            let kind = try Kind("odd", files: pattern, pattern: "x")
            XCTAssertTrue(try kind.covers("\(name)/a") && kind.covers("lib/\(name)/a"), pattern)
            XCTAssertFalse(try kind.covers("other/a") || kind.covers("my\(name)/a") || kind.covers(""), pattern)
        }
        XCTAssertTrue(try Kind("odd", files: #"[^/]*\.kt$"#, pattern: "x").covers("src/Screen.kt"))
        for none in [#"\.kt$"#, "Two/", #"two\\/a"#, "wo/"] {
            XCTAssertFalse(try Kind("odd", files: none, pattern: "x").covers("lib/two/a") || Kind("odd", files: none, pattern: "x").covers("src/Screen.kt"), none)
        }
        let (outcome, found) = try look(half(["kind", "host", "^fixtures/", "://[a-z.]+"], ["kind", "for none", #"\.kt$"#, "://[a-z.]+"]),
                                        files(["lib/fixtures/a": ["http://host"], "lib/a": ["http://host"]]), [], [])
        finds(found, Said("host", "lib/fixtures/a:1"))
        XCTAssertEqual(outcome.out.components(separatedBy: "LOOKED FOR IN NO FILE").count, 2)
        XCTAssertTrue(outcome.out.contains("\n  for none: LOOKED FOR IN NO FILE"))
    }

    func testAPatternForFilesThatCantBeMeant() throws {
        for files in ["/fixtures/", "^/fixtures/", "none/|/fixtures/", "(none/|/fixtures/)", "(?i)/fixtures/", "(a|b)/|/fixtures/"] {
            refuses("\"odd\"'s pattern for files has a \"/\" at a start") { try Kind("odd", files: files, pattern: "x") }
        }
        for files in ["fixtures(", "fixtures\\", "*.kt", #"fixtures/a\n"#, "fixtures/\nlib/", "a{,2}"] {
            refuses("\"odd\"'s pattern for files isn't one") { try Kind("odd", files: files, pattern: "x") }
        }
        refuses("the pattern for \"odd\" isn't one") { try Kind("odd", pattern: "a(") }
        refuses("what \"odd\" allows couldn't be told") { try Kind("odd", pattern: "a", allowed: ["a("]) }
    }

    /// Over the very files an app vendors, with nothing said to be fine but what every machine has.
    func testAllAnAppVendorsPassesEveryKind() throws {
        let listed = try XCTUnwrap(Programs.run("/bin/bash", ["\(Self.root)/scripts/vendor-check.sh", "paths"]))
        var paths: [String] = []
        for path in RawText.decode(listed.out).split(separator: "\n").map({ "\(Self.root)/\($0)" }) {
            let inside = try? FileManager.default.subpathsOfDirectory(atPath: path)
            paths += inside.map { $0.map { "\(path)/\($0)" } } ?? [path]
        }
        var reading = Reading()
        for (index, path) in paths.enumerated() {
            guard let held = try? Files.read(path) else { continue }
            reading.text.begin(.init(what: "file", number: index + 1, name: String(path.dropFirst(Self.root.count + 1))))
            reading.text.addName(at: SearchText.newName)
            reading.text.addLines(held)
        }
        XCTAssertGreaterThan(reading.text.parts.count, 80)
        let every = half(["addresses", "address", #"127\.0\.0\.1"#, #"0\.0\.0\.0"#], ["emails", "email"], ["homes", "home"], ["local_hosts", "local host"], ["references", "vault"],
                         ["op_accounts", "account"], ["op_ids", "id"], ["tailnets", "tailnet"], ["clouds", "cloud"], ["machine_names", "this machine"])
        finds(try look(every, reading, names: [desk, host]).found)
    }

    /// A file whose own name a pattern matches too, as an app says is fine, hides no find in it.
    func testAFindInAFileWhoseNameMatchesAPatternToo() throws {
        let app = half(["homes", "home folder", #"Screen\.kt"#, "fixtures"], ["kind", "host", #"fixtures/|[^/]*\.kt$"#, "://[a-z.]+"])
        let (screen, fixture) = ("ui/ho" + "me/Screen.kt", "ui/ho" + "me/fixtures/a")
        finds(try look(app, files([screen: ["http://host"], fixture: ["fine", "http://host"]])).found, Said("host", "\(screen):1"), Said("host", "\(fixture):2"))
    }
}
