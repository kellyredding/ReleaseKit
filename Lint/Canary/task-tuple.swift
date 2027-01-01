import Foundation

// MEASURED (Swift 6.4.2): built -O, a task closure returning a tuple with a
// throwing await, inside do/catch, lost the tuple's first value. Exits 0 when
// fixed, 3 when affected; anything else means the canary itself is broken.

@inline(never) func probe() async throws -> Bool {
    try await Task.sleep(nanoseconds: 1_000_000)
    return true
}

let done = DispatchSemaphore(value: 0)
nonisolated(unsafe) var got = (0, false)
Task.detached {
    got = await Task.detached { () async -> (Int, Bool) in
        do { return (42, try await probe()) } catch { return (42, false) }
    }.value
    done.signal()
}
done.wait()

if got == (42, true) {
    print("canary: fixed: this Swift no longer miscompiles a task closure returning (value, try await …) in do/catch at -O")
} else if got.1 && got.0 != 42 {
    print("canary: affected: this Swift at -O loses the first value of (value, try await …) returned from a task closure in do/catch (got \(got.0), not 42); never write that shape")
    exit(3)
} else {
    print("canary: broken: the reproducer returned \(got), neither the right value nor the known miscompile")
    exit(1)
}
