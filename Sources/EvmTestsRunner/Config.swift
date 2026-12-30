/// Output selected on the command line.
struct VerboseOutput {
    /// Prints every file and the number of variants of each test.
    var verbose = false
    /// Prints only the files with failed tests.
    var verboseFailed = false
    /// Prints details of every executed transaction.
    var veryVerbose = false
    /// Prints the accounts of a failed test.
    var printState = false
    /// Prints the slowest tests after the run.
    var printSlow = false
    /// File for the transactions that succeeded.
    var dumpTransactions: String?
}

/// A test case to run and how to report it.
struct TestConfig {
    let verboseOutput: VerboseOutput
    /// The only fork to run, or nil for all of them.
    let spec: Spec?
    let fileName: String
    /// Name of the test in its file.
    let name: String
}
