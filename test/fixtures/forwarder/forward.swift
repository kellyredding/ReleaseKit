import Foundation
import ReleaseForward

// An app whose update and doctor are ReleaseForward's, which test/forwarder-swift-spec builds against
// a vendored copy. It ignores SIGPIPE and blocks every signal, as a runtime and its worker threads
// may, so the library has to undo both. What each EXAMPLE_TOOL_ variable asks for is in
// test/lib/forwarder-front-cases.sh.
signal(SIGPIPE, SIG_IGN)
var every = sigset_t()
sigfillset(&every)
pthread_sigmask(SIG_SETMASK, &every, nil)

let environment = ProcessInfo.processInfo.environment
let checks: @Sendable () -> [DoctorCheck] = {
    guard environment["EXAMPLE_TOOL_MADE_NONE"] == nil else { return [] }
    if environment["EXAMPLE_TOOL_SLOW"] != nil {
        for descriptor in [STDIN_FILENO, STDERR_FILENO] {
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        }
        print("")
        fflush(stdout)
        usleep(300_000)
    }
    let text = environment["EXAMPLE_TOOL_TEXT"] ?? "the app's own check"
    return [environment["EXAMPLE_TOOL_OFF"] == nil ? .ok(text) : .off(text), .warn("the cache is large")]
}
let forwarder = environment["EXAMPLE_TOOL_NO_CHECKS"] == nil
    ? Forwarder(app: "Example Tool", checks: checks) : Forwarder(app: "Example Tool")

/// Prints how the two signals are, once bash couldn't be started.
func goOn(_ status: Int32) -> Never {
    var action = sigaction()
    sigaction(SIGPIPE, nil, &action)
    let ignored = unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self)
    var blocked = sigset_t()
    pthread_sigmask(SIG_SETMASK, nil, &blocked)
    print("SIGPIPE \(ignored ? "ignored" : "not ignored"), SIGUSR2 \(sigismember(&blocked, SIGUSR2) == 1 ? "blocked" : "not blocked")")
    exit(status)
}

if let status = forwarder.ownChecks() { exit(status) }
if let text = environment["EXAMPLE_TOOL_SAYS"] {
    print(text, terminator: "")
    fputs(text, stderr)
}
if environment["EXAMPLE_TOOL_GONE"] != nil {
    try! FileManager.default.removeItem(at: Bundle.main.executableURL!.resolvingSymlinksInPath())
}
let words = Array(CommandLine.arguments.dropFirst(2))
switch CommandLine.arguments.dropFirst().first {
case "update": goOn(forwarder.update(words))
case "doctor": goOn(forwarder.doctor(words))
case "doctor-made-none":
    setenv("EXAMPLE_TOOL_MADE_NONE", "1", 1)
    goOn(forwarder.doctor(words))
case "doctor-no-list": goOn(Forwarder(app: "Example Tool").doctor(words))
default:
    print("example-tool: a stand-in app whose update and doctor forward")
}
