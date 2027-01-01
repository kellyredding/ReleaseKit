import Foundation

// MEASURED (Swift 6.4.2): built -O, a task closure returning a String var it
// reassigns on one path lost the var's value, and reading it crashed. So the
// shape runs in a child, beside a `let` control that proves the canary runs.
// Exits 0 when fixed, 3 when affected; anything else means it is broken.

@inline(never) func fetch(_ n: Int) async -> String { n > 0 ? "a\(n)" : "" }

func canaryChild(reassigning: Bool) -> Never {
    // MEASURED: without these, each affected run wrote a crash report.
    for crash in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT] { signal(crash) { _ in _exit(4) } }
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var wrong = 0
    Task.detached {
        for i in 1...200 {
            let got = await Task.detached { () async -> String in
                if reassigning {
                    var value = await fetch(i)
                    if value.isEmpty { value = "x" }
                    return value
                }
                let value = await fetch(i)
                return value.isEmpty ? "x" : value
            }.value
            if got != "a\(i)" { wrong += 1 }
        }
        done.signal()
    }
    done.wait()
    exit(wrong == 0 ? 0 : 3)
}

func canaryRun(_ mode: String) -> Int32 {
    let child = Process()
    child.executableURL = Bundle.main.executableURL
    child.arguments = [mode]
    do { try child.run() } catch { return -1 }
    child.waitUntilExit()
    return child.terminationReason == .exit ? child.terminationStatus : -child.terminationStatus
}

switch CommandLine.arguments.dropFirst().first {
case "shape": canaryChild(reassigning: true)
case "control": canaryChild(reassigning: false)
default: break
}

let control = canaryRun("control")
let shape = canaryRun("shape")
if control != 0 {
    print("canary: broken: the let control exited \(control), so the reproducer itself fails")
    exit(1)
} else if shape == 0 {
    print("canary: fixed: this Swift no longer miscompiles a task closure returning a var it reassigns on one path at -O")
} else if shape == 3 || shape == 4 {
    let how = shape == 4 ? "it crashed" : "wrong values"
    print("canary: affected: this Swift at -O loses a var a task closure reassigns on one path and returns (\(how)); never write that shape")
    exit(3)
} else {
    print("canary: broken: the reproducer exited \(shape), neither right nor the known miscompile")
    exit(1)
}
