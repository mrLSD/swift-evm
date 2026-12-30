/// Runner of state tests.
enum StateRunner {
    /// Visits every variant of `test` on every fork with execution rules.
    static func test(_ config: TestConfig, _ test: StateTestCase) -> TestExecutionResult {
        var result = TestExecutionResult()
        for group in test.postStates {
            if config.spec != nil && config.spec != group.spec {
                continue
            }
            guard group.spec.hardFork != nil else {
                continue
            }

            for _ in group.states {
                result.total += 1
                // Execution will use this variant's indexes to select the transaction inputs.
            }
        }
        return result
    }
}
