import ArgumentParser

/// Command line runner of Ethereum JSON fixtures.
@main
struct EvmTestsRunner: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "EvmTestsRunner",
        abstract: "Runner of Ethereum JSON tests.",
        discussion: """
        Fixtures are parsed and their tests are visited, but nothing is executed yet. \
        TOTAL counts each transaction variant of a state test on Istanbul and later forks. \
        FAILED stays 0.
        """,
        subcommands: [VmCommand.self, StateCommand.self]
    )

    static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        let options = arguments.prefix { $0 != "--" }
        var normalized = [String]()
        for argument in options {
            // ArgumentParser treats an empty attached value as missing and consumes the next path.
            if argument == "--test-name=" || argument == "--spec=" || argument == "--dump_successful_tx=" {
                normalized.append(String(argument.dropLast()))
                normalized.append("")
                continue
            }

            // Separate preceding flags and mark where the value starts, even if it contains '='.
            // For example, -vns=SECP256K1N becomes -v -n=s=SECP256K1N.
            if argument.hasPrefix("-") {
                let flags = argument.dropFirst().prefix { "vfwp".contains($0) }
                let option = argument[flags.endIndex...]
                if option.first == "n" || option.first == "s" {
                    if !flags.isEmpty {
                        normalized.append("-\(flags)")
                    }
                    let value = option.dropFirst()
                    let separator = value.isEmpty || value.first == "=" ? "" : "="
                    normalized.append("-\(option.prefix(1))\(separator)\(value)")
                    continue
                }
            }
            normalized.append(argument)
        }
        normalized.append(contentsOf: arguments[options.endIndex...])
        main(normalized)
    }

    /// Rejects a call without a command, which would otherwise print the help and succeed.
    func run() throws {
        throw ValidationError("Missing command 'vm' or 'state'")
    }
}

/// Arguments of both commands.
struct CommonOptions: ParsableArguments {
    @Argument(help: "JSON file or directory for tests run", completion: .file())
    var paths: [String]

    @Flag(name: .shortAndLong, help: "Verbose output")
    var verbose = false

    @Flag(name: [.customShort("f"), .customLong("verbose_failed")], help: "Verbose failed only output")
    var verboseFailed = false
}

struct VmCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vm",
        abstract: "vm tests runner",
        discussion: "--verbose_failed reports on executed code and has no effect yet."
    )

    @OptionGroup var common: CommonOptions

    func run() throws {
        let verboseOutput = VerboseOutput(verbose: common.verbose, verboseFailed: common.verboseFailed)
        try FixtureRunner(verboseOutput: verboseOutput, runTest: VmRunner.testRun).run(common.paths)
    }
}

struct StateCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "state",
        abstract: "state tests runner",
        discussion: """
        --verbose_failed, --very_verbose, --print_state, --dump_successful_tx and --slow_tests \
        report on executed transactions and have no effect yet.
        """
    )

    @OptionGroup var common: CommonOptions

    @Option(name: [.customShort("n", allowingJoined: true), .long], help: "Run only the tests whose name contains this string")
    var testName: String?

    @Option(name: [.customShort("s", allowingJoined: true), .long], help: "Run only this Ethereum hard fork, Istanbul or later")
    var spec: Spec?

    @Flag(name: [.customShort("w"), .customLong("very_verbose")], help: "Very verbose output")
    var veryVerbose = false

    @Flag(name: [.customShort("p"), .customLong("print_state")], help: "Print state when the test fails")
    var printState = false

    @Option(
        name: .customLong("dump_successful_tx"),
        help: ArgumentHelp("File to dump all successful transactions", valueName: "file_name")
    )
    var dumpSuccessfulTx: String?

    @Flag(name: .customLong("slow_tests"), help: "Print the slowest tests")
    var slowTests = false

    @Flag(help: "Also run the tests that are skipped because they take a long time")
    var enableSlowTests = false

    func validate() throws {
        if dumpSuccessfulTx == "" {
            throw ValidationError("--dump_successful_tx requires a nonempty file name")
        }
    }

    func run() throws {
        let verboseOutput = VerboseOutput(
            verbose: common.verbose,
            verboseFailed: common.verboseFailed,
            veryVerbose: veryVerbose,
            printState: printState,
            printSlow: slowTests,
            dumpTransactions: dumpSuccessfulTx
        )
        try FixtureRunner(
            verboseOutput: verboseOutput,
            spec: spec,
            testName: testName,
            skippedCases: SkippedCases(enableSlowTests: enableSlowTests),
            runTest: StateRunner.testRun
        ).run(common.paths)
    }
}
