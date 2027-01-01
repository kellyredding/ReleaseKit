import Foundation
import ReleaseForward

// An app whose update and doctor are ReleaseForward's, which test/forwarder-swift-spec builds against
// a vendored copy. It ignores SIGPIPE and blocks every signal, as a runtime and its worker threads
// may, so the library has to undo both. EXAMPLE_TOOL_SAYS is a line it prints before it hands over,
// EXAMPLE_TOOL_OFF makes its own check off.
signal(SIGPIPE, SIG_IGN)
var every = sigset_t()
sigfillset(&every)
pthread_sigmask(SIG_SETMASK, &every, nil)

let environment = ProcessInfo.processInfo.environment
let forwarder = Forwarder(app: "Example Tool") {
    [environment["EXAMPLE_TOOL_OFF"] == nil ? .ok("the app's own check") : .off("the app's own check"), .warn("the cache is large")]
}

if let status = forwarder.ownChecks() { exit(status) }
if let line = environment["EXAMPLE_TOOL_SAYS"] { print(line) }
let words = Array(CommandLine.arguments.dropFirst(2))
switch CommandLine.arguments.dropFirst().first {
case "update": exit(forwarder.update(words))
case "doctor": exit(forwarder.doctor(words))
default:
    print("example-tool: a stand-in app whose update and doctor forward")
}
