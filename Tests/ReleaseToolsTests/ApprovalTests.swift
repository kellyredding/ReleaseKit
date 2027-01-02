import XCTest
@testable import ReleaseTools

/// Whether words approve a release of an app, however they are typed or dictated, and what is said where
/// they don't.
final class ApprovalTests: ToolsTestCase {
    private let sample = Approval.App(tool: "sample-tool")
    private func app(_ names: String, others: String = "") -> Approval.App { .init(tool: "sample-tool", names: names, others: others) }
    private func ab(_ others: String = "ab-cd") -> Approval.App { .init(tool: "ab", others: others) }

    /// The refusal's words for a message and a quote, or "" where they approve it.
    private func said(_ app: Approval.App, _ message: String, _ quoted: String? = nil, what: String = "message m-0001") -> String {
        let outcome = Approval.named(app, message: message, quoted: quoted ?? message, what: what)
        XCTAssertEqual(outcome.status == 0, outcome.err.isEmpty)
        return outcome.err
    }
    private func names(_ app: Approval.App, _ texts: String..., line: UInt = #line) {
        for text in texts { XCTAssertEqual(said(app, text), "", text, line: line) }
    }
    private func doesnt(_ app: Approval.App, _ texts: String..., line: UInt = #line) {
        for text in texts {
            XCTAssertEqual(said(app, text), "bin/release: message m-0001 doesn't name \(app.first) as a word of its own, so it approves no release of \(app.first): ask again for approval in words that name \(app.first).\n", text, line: line)
        }
    }

    func testAMessageAQuestionAndAQuote() {
        names(sample, "Notes look good. Go ahead, it’s   time to RELEASE Sample-Tool.", "it's time to release sample-tool", "sounds good, sample-tool",
              "Do you approve the release notes for sample-tool 1.2.3, so the release can go ahead?",
              "Do you approve the release notes for (SAMPLE-TOOL) 1.2.3, so the release can go ahead?", "release sample-tool.",
              "Looks good.\nsample-tool can go", "sample-tool-extras is fixed; release sample-tool")
        doesnt(sample, "it's time to release sample", "it's time to release sample-tool-extras",
               "Do you approve the release notes for mysample-tool 1.2.3, so the release can go ahead?", "release sample-tool_2", "release sample-tool2", "")
    }

    func testAnOwnersNameApprovesNothing() {
        doesnt(sample, "Release sample-tool's diff fix", "sample-tool’s notes look good", "the notes for (SAMPLE-TOOL'S) 1.2.3 look good", "release sample-tool's",
               "release `sample-tool`'s fix", "release “Sample Tool”’s fix", "approve sample-tool's release", "sample-tool's ready, ship it")
        names(sample, "sample-tool's notes look good, release sample-tool", "release sample-tool, sample-tool’s notes look good", "release 'sample-tool' now",
              "release ‘sample-tool’ now", "release \"sample-tool\" now", "'release sample-tool' it is", "release sample-tool, please", "release sample-tool!", "sample-tool: go ahead")
        let plural = app("Sample Tools")
        doesnt(plural, "release Sample Tools' fix", "release SAMPLE TOOLS’ fix", "release Sample Tools's fix", "release sample tools'")
        names(plural, "release Sample Tools.", "release 'Sample Tools' now", "release ‘Sample Tools’ now", "Sample Tools' notes look good, release Sample Tools")
        // Two marks in a row, as a typing slip leaves them, and letters right after.
        doesnt(plural, "release Sample Tools''sample")
        doesnt(sample, "release sample-tool'’s fix", "release sample-tool'’sample")
        // Another of the app's names inside the owner's names it no more.
        doesnt(app("Sample, Sample Viewer"), "release Sample Viewer's fix")
        names(app("Sample, Sample Viewer"), "Sample Viewer's notes look good, release Sample")
    }

    func testHoweverItIsSpelledAndNeverOverAnEnd() {
        names(sample, "release sAmPlEtOoL 1.2.3", "release SAMPLE tOOL 1.2.3", "release sample tool", "release sample_tool", "release sampletool.", "release sample   tool",
              "release sample _ tool now", "ship the sample\nsample tool can go", "release sam ple tool")
        doesnt(sample, "ship sample\nTool can wait until next week", "release sample  \n tool", "ship sample\r\ntool can wait", "Ship sample. Tool can wait.",
               "ship sample, tool can wait", "release sample - tool now", "release sample- tool now", "Sample Tool's notes look good", "release mysample tool",
               "release sampletools", "release sample tool-extras", "release sample__tool", "release sample.tool")
    }

    func testSymbolsAndSeveralNames() {
        let several = app("Q+, Q Plus, q-plus")
        names(several, "release Q+", "go ahead, release q+.", "Q+'s notes look good, release Q+", "release 'Q+' now", "the notes (Q+) look good", "Release Q Plus", "release qplus")
        doesnt(several, "Q+’s notes look good", "release q\n  plus now", "Q-PLUS's notes look good", "release Q", "release Q++", "release C+Q+", "release Q+x",
               "release Q Plusses", "release q-plus-extras", "release sample-tool")
        let one = app("Q+")
        names(one, "release q plus", "release Q + 1.2.3.", "release q+", "release q_plus", "release Q-PLUS", "release QPlus now", "release 'Q plus' now",
              "Release Q plus 0.4.0.", "Release Q+ 0.4.0.", "release q+ 0.4.0", "Release QPlus 0.4.0.")
        doesnt(one, "Q plus's notes look good", "release Q plus' fix", "Release Q Plus's fix.", "Release Q+'s fix.", "release Q +1", "release Q+1", "release Q plusses",
               "release Q plus+", "release CQ plus", "release Q now")
        names(app("C++"), "release c plus plus", "release C plus +")
        doesnt(app("C++"), "release C plus now")
        names(app("x.y"), "release x.y now", "release x dot y now", "release x .y now")
        doesnt(app("x.y"), "release x. Y can wait", "release xay now", "release x y now")
        names(app("R&D, at@home"), "release r and d", "release at at home")
        doesnt(app("R&D, at@home"), "release r and dee")
    }

    func testTheNamesAnAppSets() {
        var both = Approval.App(display: "Sample Viewer", tool: "sample-tool")
        names(both, "release Sample Viewer 1.2.3", "release sampleviewer")
        XCTAssertEqual(said(both, "release Sample Viewer and sample-tool", "release Sample Viewer"), "")
        XCTAssertEqual(said(both, "release Sample Viewer and sample-tool", "release sample-tool"), "")
        doesnt(both, "Go ahead")
        names(.init(display: "Sample Viewer"), "release Sample Viewer")
        both = .init(display: "X+", tool: "x-plus")
        names(both, "release X+ 1.2.3", "release X Plus 1.2.3", "release x PLUS", "release XPlus now", "release xplus",
              "Notes look good, so go ahead and release X+ today, thanks.", "release x-plus")
        doesnt(both, "release X++", "release X+1", "release my-x-plus", "release boxplus")
        XCTAssertEqual(said(both, "Notes look good, release X+", "release X++"),
                       "bin/release: the quoted words don't name X+ as a word of its own, though message m-0001 does: quote the words that name X+, e.g. \"good, release X+\", with no need to ask again.\n")
        let listed = Approval.App(display: "Example Tool", tool: "x-plus", names: "X+, Example Tool")
        names(listed, "release X Plus", "release xplus 1.2.3.", "release Example Tool")
        doesnt(listed, "release X++", "Go ahead")

        // A long list, oddly spaced and each given twice, with names that read as patterns of another.
        let odd = ["ab", "a*", "a?", "[ab]b", "a\\b", "a\\\\b", "\\|*", "AB", "é", "two  words", "a name of over twenty characters", "a name of over twenty characters more"]
        let many = odd + (1...600).map { String(format: "name-%04d", $0) }
        XCTAssertEqual(AppWords.names(list: " " + many.joined(separator: " ,\t,-, _ - ,") + "," + many.joined(separator: " ,\n ")), many)
        doesnt(app((["first-name"] + (1...8000).map { String(format: "name-%05d", $0) }).joined(separator: ", ")), "Go ahead")
    }

    func testAMessageAndItsQuote() {
        let quote = "quote the words that name sample-tool, e.g. ", again = ", with no need to ask again.\n"
        XCTAssertEqual(said(sample, "Notes look good, release sample-tool", "release sample-tool"), "")
        for (message, quoted, example) in [
            ("Notes look good, release sample-tool", "Notes look good", "good, release sample-tool"),
            ("Release Sample Tool 1.2.3.", "Release Sample", "Release Sample Tool 1.2.3."),
            ("Sample-tool’s notes look good, release sample-tool", "Sample-tool’s notes look good", "good, release sample-tool"),
            ("release sample-tool", "", "release sample-tool"),
        ] {
            XCTAssertEqual(said(sample, message, quoted), "bin/release: the quoted words don't name sample-tool as a word of its own, though message m-0001 does: \(quote)\"\(example)\"\(again)")
        }
        XCTAssertEqual(said(sample, "Release Sample Tool 1.2.3.", "Sample tool"), "")
        // Cut inside a longer name, or before an owner's 's: the message itself approves nothing.
        for (message, quoted) in [("Release sample-tool-extras's fix", "Release sample-tool"), ("Release sample-tool's fix", "Release sample-tool"), ("", "release sample-tool")] {
            XCTAssertTrue(said(sample, message, quoted).contains("message m-0001 doesn't name sample-tool") && !said(sample, message, quoted).contains("quote"))
        }

        // The example is the message's own words around the first place, and it is taken when it is quoted.
        let two = app("Sample Tool, sample-tool")
        for (message, example) in [
            ("Sample Tool can go now, thanks", "Sample Tool can go"),
            ("The notes look good, so release sample-tool.", "so release sample-tool."),
            ("Notes are fine.\nRelease   sample  tool\n now please", "fine. Release sample tool now please"),
            ("sample-tool-extras is fixed; release sample-tool today", "fixed; release sample-tool today"),
            ("Sample-Tool's notes look good, release Sample-Tool today", "good, release Sample-Tool today"),
            ("Sample Tool’s good: release 'Sample Tool' now please", "good: release 'Sample Tool' now please"),
        ] {
            XCTAssertTrue(said(two, message, "it's ready").contains("e.g. \"\(example)\", with"), said(two, message, "it's ready"))
            XCTAssertEqual(said(two, message, example), "")
        }
    }

    // MARK: - Another app beside it

    func testAnotherAppsName() {
        let other = "bin/release: message m-0001 names ab-cd, another app, not ab, so it approves no release of ab: ask again for approval in words that name ab.\n"
        for text in ["release ab cd", "release Ab Cd", "release ab-cd", "release abcd", "release AB CD", "release ab  _ cd now"] {
            XCTAssertEqual(said(ab(), text), other)
            XCTAssertTrue(said(ab("AB-CD, other-app"), text).contains("names AB-CD, another app"))
        }
        // Over two lines, a list is read whole.
        XCTAssertEqual(said(ab("other-app,\n  ab-cd"), "release ab cd"), other)
        names(ab(), "release ab", "release ab, not ab cd")
        doesnt(ab(), "Release Ab's fix")
        XCTAssertEqual(said(ab(), "release ab cd's fix, Ab's can wait", "release ab"), other)
        XCTAssertEqual(said(ab(), "release ab cd", "release ab"), other)
        XCTAssertEqual(said(ab(), "release ab, not ab cd", "release ab cd"),
                       "bin/release: the quoted words name ab-cd, another app, not ab, though message m-0001 names ab: quote the words that name ab, e.g. \"release ab, not ab cd\", with no need to ask again.\n")
        // Widened to the start of the other's name, and the first place the app's stands of its own.
        XCTAssertTrue(said(ab(), "release ab cd today, ab too", "release ab cd").contains("e.g. \"ab cd today, ab too\""))
        XCTAssertTrue(said(ab(), "release Ab-Cd, then release ab today", "Release Ab Cd").contains("e.g. \"then release ab today\""))
        // Letters running through two words name no one; the app's own name in the list is left out.
        doesnt(.init(tool: "sample-tool", others: "ab-cd"), "Mend the crab cdrom, then release it")
        names(ab("ab, AB"), "release ab")
        names(ab(""), "release ab cd")
    }

    func testWordsThatMayMeanAnotherApp() {
        let maybe = "bin/release: message m-0001 may mean ab-cd, another app, and not ab, so it approves no release of ab: ask again for approval in words that name ab alone, such as \"release ab\", from whoever approves it.\n"
        for text in ["release ab, cd", "release ab/cd", "release ab / cd", "release ab sync cd", "release the cd for ab", "release the CD of AB",
                     "release ab. cd too", "release ab (cd)", "release ab\ncd", "release ab+cd", "release ab, cds", "release the new cd for the ab",
                     "release cd, ab", "release ab - cd", "ship ab\nCd can wait until next week", "Ship ab. Cd can wait.", "release ab cds", "release ab cdrom",
                     "release the cd 0.15.1 for ab", "release ab 0.15.1 cd", "release ab 0.15.1, cd next", "release the cd for `ab`", "release the cd for \"ab\"",
                     "release the cd for **ab**", "release the cd for (ab)", "release the cd\nfor ab"] { XCTAssertEqual(said(ab(), text), maybe, text) }
        names(ab(), "release ab", "Release AB 1.2.3.", "Notes look good, release ab now", "release ab, and restart it", "release ab cd today, ab too",
              "release ab, not ab-cd", "release ab, ab cd too", "release ab, cdrom next", "release ab from the cdrom", "the abcd is done, release ab", "the cds look good, release ab",
              "release ab, not the cd", "release ab. Then the cd", "release ab, cd. Release ab alone",
              "Do you approve the release notes for ab 1.2.3, so the release can go ahead?")
        // Another app named between the two parts them no more than "and" does.
        for text in ["release the cds for xy and ab", "release the ab and xy cds", "release ab, xy and cd"] { XCTAssertEqual(said(ab("ab-cd, xy, xy-cd"), text), maybe, text) }
        names(ab("ab-cd, xy, xy-cd"), "release xy and ab", "release ab, then xy, then see to the cd")
        XCTAssertEqual(said(ab(), "release ab, not ab cd", "release ab, not cd"),
                       "bin/release: the quoted words may mean ab-cd, another app, and not ab, though message m-0001 names ab: quote the words that name ab, e.g. \"release ab, not ab cd\", with no need to ask again.\n")
        XCTAssertEqual(said(ab(), "release ab. Then cd", "release ab"), maybe)
        XCTAssertTrue(said(ab(), "release ab, cd. Then release ab alone", "release it").contains("e.g. \"Then release ab alone\""))
        // A name of several words, one with a symbol, and the other app's rest before it.
        let symbol = app("Q+, Sample Viewer", others: "my q+ viewer")
        for text in ["release the viewer of Q plus", "release q+, viewer", "release my Q+", "release Q+ viewers"] {
            XCTAssertTrue(said(symbol, text).contains("message m-0001 may mean my q+ viewer, another app, and not Q+"), text)
        }
        XCTAssertEqual(said(symbol, "release Q+, Sample Viewer", "release Q+"), "")
        for text in ["release ab tool", "release the tool for ab"] { XCTAssertTrue(said(ab("ab-tools"), text).contains("may mean ab-tools, another app, and not ab"), text) }
    }

    func testAPlainNo() {
        for text in ["don't release ab", "Don’t ship ab yet", "do not release ab", "Dont release ab 0.15.1", "release the cd, not ab", "not ab", "no ab today",
                     "release the cd, no ab", "hold off on ab", "Hold off on releasing ab", "don't release \"ab\"", "release ab cd, not ab", "ab can wait", "ab 0.15.1 can wait",
                     "ab, can wait", "ab, not yet", "ab not yet ready", "ab, not yet, the notes need work", "ab later", "ab later today", "ab, later please", "release the cd\nnot ab",
                     "yes to the cd, no to ab", "no to ab for now, yes to the cd", "release ab? Not yet.", "release ab 0.15.1? Later", "ab? Can wait, I think",
                     "`ab` can wait", "Don't release ab until I say release ab", "release the cd, not the ab"] {
            XCTAssertEqual(said(ab(), text), "bin/release: message m-0001 says no to ab, so it approves no release of ab: ask again for approval in words that name ab alone, such as \"release ab\", from whoever approves it.\n", text)
        }
        names(ab(), "go ahead with ab, not the cd", "yes, ship ab 0.15.1", "no notes, release ab", "release ab, not ab cd", "release ab, and not a day later",
              "I can wait no more: release ab", "don't release the cd today, just release ab", "no, ship ab", "release ab. Later, see to the rest", "release ab today, the rest can wait",
              "Any changes? No\nRelease ab", "Anything to wait for? Not \nab can go out", "Anything else? No \nab.", "release ab\nLater we do the rest", "no release ab", "No ab is fine, release it",
              "no ab issues left, release it", "release ab, later the cd", "release ab, later I'll do the rest", "release ab, not yet the cd", "ab can wait no longer, release it",
              "why not release ab now", "ab is not yet out, so release it", "don't hold off on ab, ship it", "no to the cd, yes to ab", "I said no to ab issues, release it",
              "release ab? Later we do the rest", "release ab? Not yet the cd", "Any to hold? No to\nab is good")
        XCTAssertEqual(said(ab(), "release ab now", "don't release ab"),
                       "bin/release: the quoted words say no to ab, though message m-0001 names ab: quote the words that name ab, e.g. \"release ab now\", with no need to ask again.\n")
    }

    /// What people type and dictate, for four shapes of an app with a sister app of a longer name: two
    /// letters; a short word said letter by letter; its neighbour, one letter away; and a name many hold.
    func testWhatPeopleSay() throws {
        let goes: KeyValuePairs = [
            "ab": ["release ab", "Yes, release ab.", "release AB 0.15.1", "Notes look good, go ahead and release ab", "Ship ab", "ab is good to release",
                   "release ab first and then the cd", "The cd is already out, so release ab", "A B is good, release it", "Release ab. I'll do the cd tomorrow.",
                   "Go ahead with ab, not the cd", "Looks good on GitHub, release ab", "release ab and restart it", "Yes release ab once the cd is deployed", "ok ab can go",
                   "approved, ab 0.15.1", "I tested it against the cd and it works. Release ab", "please release ab tonight", "yes, ship ab 0.15.1", "release ab and ab cd"],
            "ab-cd": ["release ab cd", "yes, ship ab cd 0.15.1", "release ab and ab cd"],
            "wxyz": ["release wxyz", "Yes, release wxyz", "release WXYZ 0.3.0", "W X Y Z looks good, release it", "Notes look good, ship wxyz", "go ahead and release wxyz now",
                     "release wxyz and then the cd", "the cd went out fine, release wxyz", "Release wxyz but not the cd", "wxyz is approved", "ok release wxyz and update it here",
                     "I tried it at home with the cd, all good, release wxyz", "yes, wxyz looks good, ship it", "release wxyz tonight", "Release wxyz, leave the cd alone",
                     "you can release wxyz when the cd is back up", "approved for wxyz 0.3.0", "yes, ship wxyz 0.15.1"],
            "wxyz-cd": ["yes, ship wxyz cd 0.15.1"],
            "vxyz": ["yes, ship vxyz 0.15.1", "V X Y Z looks good, release it"],
            "vxyz-cd": ["yes, ship vxyz cd 0.15.1"],
            "garden": ["release Garden", "Yes, release Garden.", "Notes look good, release Garden now", "Ship it, Garden 0.9 is good to go", "go ahead and release garden",
                       "The pages panel looks great. Release Garden.", "I read the draft and it's fine, release Garden", "Release Garden, and have your helpers pick it up after",
                       "ok the helpers are all idle so go ahead and release Garden", "Approved, release Garden 0.9.1 and restart it",
                       "Looks right to me, the draft view is so much faster now. Release Garden", "release Garden but hold off on the cd", "Yes to Garden, no to the cd for now",
                       "Release Garden please, then tell the other helpers", "garden release is approved", "You can release Garden once the pages are pushed",
                       "Release garden and then we will look at the prints", "Notes are good. Garden can go out.", "Yes release Garden, I want that planner tonight", "yes, ship Garden 0.15.1"],
            "garden-cd": ["yes, ship Garden cd 0.15.1"],
        ]
        let asks: KeyValuePairs = [
            "ab": ["Release ab, the cd can wait", "Release ab now, cd stays where it is", "yes, ship ab cd 0.15.1", "ship ab, cd can wait"],
            "ab-cd": ["yes, ship ab 0.15.1", "release ab, cd", "release ab/cd", "release ab. cd", "release ab - cd", "ship ab. Cd can wait.", "ship ab, cd can wait",
                      "ship ab\nCd can wait until next week", "release the cd for ab"],
            "wxyz": ["Release wxyz, the cd is next", "Release wxyz. The cd's notes need work.", "wxyz yes, cd no", "yes, ship vxyz 0.15.1"],
            "wxyz-cd": ["ship wxyz\nCd can wait"],
            "vxyz": ["release vxyz, cd", "yes, ship wxyz 0.15.1"],
            "vxyz-cd": ["yes, ship wxyz cd 0.15.1"],
            "garden": ["Release Garden. The planner fix can wait for the next one.", "release garden page", "release the draft tool for garden"],
            "garden-cd": ["ship Garden\nCd can wait"],
        ]
        func app(_ tool: String) -> Approval.App {
            if tool == "garden" { return .init(display: "Garden", tool: tool, others: "garden-cd,garden-pages,garden-draft,garden-helpers,garden-planner,garden-prints") }
            return .init(tool: tool, others: tool.contains("-") ? "" : "\(tool)-cd")
        }
        for (tool, texts) in goes { for text in texts { XCTAssertEqual(said(app(tool), text), "", "\(tool): \(text)") } }
        for (tool, texts) in asks {
            for text in texts {
                let refusal = said(app(tool), text)
                XCTAssertTrue(refusal.contains("ask again for approval"), "\(tool): \(text): \(refusal)")
                // The words such a refusal gives, said back, go on at once.
                guard refusal.contains(" may mean ") else { continue }
                XCTAssertEqual(said(app(tool), try XCTUnwrap(refusal.components(separatedBy: "\"").dropFirst().first)), "")
            }
        }
    }

    // MARK: - What can't be told, and the subcommand

    private func asked(_ words: [String], _ fields: [String]? = nil, _ environment: [String: String] = [:], terminal: ((String) -> String)? = nil) -> Outcome {
        Approval.run(words, .made(environment, input: fields.map { Bytes($0.map { $0 + "\0" }.joined().utf8) }), terminal: terminal)
    }

    func testWhatCantBeTold() {
        for (message, quoted) in [("release sample-tool", "release sample-tool"), ("Go ahead", "Go ahead"), ("release sample-tool", "it's ready")] {
            XCTAssertEqual(Approval.named(.init(), message: message, quoted: quoted, what: "message m-0001"), Outcome(status: 2, err: "bin/release: couldn't tell whether message m-0001 and the quoted words name the app: RK_APPROVAL_NAMES, or RK_DISPLAY_NAME and RK_TOOL without it, name nothing for words to name.\n"))
        }
        for names in [" , ", "-, _ "] { XCTAssertEqual(Approval.named(app(names), message: "release - now", quoted: "release - now", what: "").status, 2) }
        let given = ["", "sample-tool", "", ""]
        XCTAssertEqual(asked(["words"], given + ["texts", "release sample-tool", "release sample-tool", "end"]), Outcome(status: 0))
        XCTAssertTrue(asked(["words"], given + ["texts", "release sample-tool", "release it", "end"]).err.contains("though the approving message does"))
        XCTAssertTrue(asked(["words"], given + ["texts", "Do you approve sample 1.2.3?", "Do you approve sample 1.2.3?", "decision d-0001's question", "end"]).err.hasPrefix("bin/release: decision d-0001's question doesn't name sample-tool "))
        for texts in [["release sample-tool"], []] {
            XCTAssertEqual(asked(["words"], given + ["texts"] + texts + ["end"]), Outcome(status: 2, err: "bin/release: the approval check gave one text to hold to naming sample-tool, where it takes two: the whole message and the words quoted from it.\n  rk_approve: call rk_refuse_unless_named MESSAGE QUOTED [WHAT], with an answered question as both.\n"))
        }
        XCTAssertEqual(asked(["words"], ["", "ab", " Q+ ,Q+, ab", "xy,\nab-cd", "names", "end"]), Outcome(status: 0, out: "Q+\nab\n"))
        XCTAssertEqual(asked(["words"], ["", "ab", "", "xy,\nab-cd", "others", "end"]), Outcome(status: 0, out: "xy\nab-cd\n"))
        XCTAssertEqual(asked(["words"], given + ["lines", " one", "one", "two,three", "end"]), Outcome(status: 0, out: "one\ntwo,three\n"))
        XCTAssertEqual(asked(["words"], given + ["old form", "end"]), Outcome(status: 2, err: "bin/release: the approval check holds a single text to naming sample-tool, which this ReleaseKit refuses: the whole message and the words quoted from it must both name it.\n  rk_approve: call rk_refuse_unless_named MESSAGE QUOTED [WHAT] in place of rk_words_name_app and rk_refuse_unnamed.\n"))
        // Cut short, or never given.
        for fields in [nil, [], given + ["texts", "release sample-tool", "release sample-tool"]] as [[String]?] { XCTAssertEqual(asked(["words"], fields).status, 2) }
        XCTAssertEqual(asked(["other"]).status, 2)
    }

    private let forms = "--relayed-by LEAD --message m-… --words \"…\""

    func testAnAgentWithNoWord() {
        let refusal = "bin/release: a release of Sample Tool goes only on its approver's word, and no agent runs it without that word. Run bin/release --dry-run, which needs none, and show what it prints.\nOn that word, an agent runs it relayed: bin/release \(forms) (bin/release --help).\n"
        XCTAssertEqual(asked(["unrelayed", "false", "Sample Tool", forms, ""], nil, ["CLAUDECODE": "1"]), Outcome(status: 1, err: refusal))
        XCTAssertEqual(asked(["unrelayed", "false", "Sample Tool", forms, "Signing asks."], nil, ["CLAUDECODE": "1"]), Outcome(status: 1, err: refusal + "Signing asks.\n"))
        XCTAssertEqual(asked(["unrelayed", "true", "Sample Tool", forms, ""], nil, ["CLAUDECODE": "1"]), Outcome(status: 0))
        XCTAssertEqual(asked(["unrelayed", "false", "Sample Tool", forms, ""], nil, ["CLAUDECODE": ""]), Outcome(status: 0))
    }

    func testTheHelpOnWhoReleases() {
        let help = "A release of Sample Tool goes only on its approver's word, which must name Sample Tool:\nthe whole message and the words quoted from it. An agent runs bin/release\nonly relayed, saying how that word reached it:\n\n  bin/release \(forms)\n\nbin/release can't tell who runs it, so that word, as the approval check\nreads it, is the gate. A dry run needs no word.\n"
        XCTAssertEqual(asked(["help", "Sample Tool", forms, ""]), Outcome(status: 0, out: help))
        XCTAssertEqual(asked(["help", "Sample Tool", forms, "Signing asks."]), Outcome(status: 0, out: help + "\nSigning asks.\n"))
        let long = "--relayed-by LEAD --message m-… --words \"the words\", or --relayed-by LEAD --decision d-…"
        XCTAssertEqual(Approval.lines(long), "  bin/release --relayed-by LEAD --message m-… --words \"the words\", or\n              --relayed-by LEAD --decision d-…")
        let twice = Approval.lines("\(long) \(long)").split(separator: "\n")
        XCTAssertTrue(twice.count == 3 && twice.allSatisfy { $0.utf8.count <= 80 })
    }

    func testAYesAtTheTerminal() {
        let confirm = ["confirm", "false", "Sample Tool", "1.2.3"]
        XCTAssertEqual(asked(confirm), Outcome(status: 1, err: "bin/release: with no approval source, a release of Sample Tool goes on only on a yes typed at a terminal, and there's none here. Run it from a terminal, or run bin/release --dry-run, which needs none.\n"))
        // An agent is refused at a terminal too, and never asked.
        XCTAssertEqual(asked(confirm, nil, ["CLAUDECODE": "1"]) { _ in XCTFail("asked"); return "yes" }, Outcome(status: 1, err: "bin/release: a release of Sample Tool goes only on its approver's word, and with no approval source nothing can take that word from an agent. Run bin/release --dry-run, which needs none, and show what it prints.\n"))
        for yes in ["yes", "  YES "] {
            XCTAssertEqual(asked(confirm) { XCTAssertEqual($0, "Release Sample Tool 1.2.3? With no approval source, it goes on your word alone. Type yes to release it: "); return yes }, Outcome(status: 0))
        }
        for no in ["no", "y", ""] {
            XCTAssertEqual(asked(confirm) { _ in no }, Outcome(status: 1, err: "bin/release: not approved, as only yes releases Sample Tool; nothing was tagged or published.\n"))
        }
        XCTAssertEqual(asked(["confirm", "true", "Sample Tool", "1.2.3"], nil, ["CLAUDECODE": "1"]), Outcome(status: 0))
    }
}
