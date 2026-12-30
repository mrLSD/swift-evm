/// Runner of VM tests.
enum VmRunner {
    /// Visits `test`, which describes a single execution.
    static func testRun(_: TestConfig, _: VmTestCase) -> TestExecutionResult {
        // Execution will run the code and compare the results.
        TestExecutionResult(total: 1)
    }
}
