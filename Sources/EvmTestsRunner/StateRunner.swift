/// Runner of state tests.
enum StateRunner {
    /// Visits every variant of `test` on every fork with execution rules.
    static func testRun(_ testConfig: TestConfig, _ test: StateTestCase) -> TestExecutionResult {
        var testsResult = TestExecutionResult()
        for postStateGroup in test.postStates {
            if testConfig.spec != nil && testConfig.spec != postStateGroup.spec {
                continue
            }
            guard postStateGroup.spec.hardFork != nil else {
                continue
            }

            // States iteration
            for _ in postStateGroup.states {
                testsResult.total += 1
                // Execution will use this variant's indexes to select the transaction inputs.
            }
        }
        return testsResult
    }
}
