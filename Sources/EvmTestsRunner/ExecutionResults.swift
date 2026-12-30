/// Numbers of visited and failed tests.
struct TestExecutionResult {
    var total: UInt = 0
    var failed: UInt = 0

    mutating func merge(_ result: TestExecutionResult) {
        total += result.total
        failed += result.failed
    }
}
