import Foundation

/// A failure that ends the run with a message.
struct RunnerError: Error, CustomStringConvertible {
    let description: String
}

/// Parses fixture files and runs each of their test cases.
struct FixtureRunner<TestCase: Decodable> {
    let verboseOutput: VerboseOutput
    /// The only fork to run, or nil for all of them.
    var spec: Spec?
    /// Runs only the tests whose name contains this text.
    var testName: String?
    var skippedCases = SkippedCases.none
    /// Runs one test case.
    let runTest: (TestConfig, TestCase) -> TestExecutionResult

    /// Runs the fixtures at `paths` and prints the totals. Throws if a test has failed or none was selected.
    func run(_ paths: [String]) throws {
        var result = TestExecutionResult()
        for path in paths {
            try run(path, &result)
        }

        print("\nTOTAL: \(result.total)")
        print("FAILED: \(result.failed)\n")
        // A mistyped filter or fork must not look like a successful run.
        if result.total == 0 {
            throw RunnerError(description: "no tests selected")
        }
        if result.failed != 0 {
            throw RunnerError(description: "tests failed: \(result.failed)")
        }
    }

    /// Runs a file or a directory. Errors name the whole path, of which Foundation reports only the last component.
    private func run(_ path: String, _ result: inout TestExecutionResult) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw RunnerError(description: "data source does not exist: \(path)")
        }
        do {
            if isDirectory.boolValue {
                try runDirectory(path, &result)
            } else {
                try runFile(path, &result)
            }
        } catch let error as RunnerError {
            // An entry of this directory has already named its own path.
            throw error
        } catch let error as DecodingError {
            throw RunnerError(description: "\(path): \(error.location)")
        } catch {
            throw RunnerError(description: "\(path): \(error.localizedDescription)")
        }
    }

    /// Runs everything in a directory except hidden entries, in the order of names.
    private func runDirectory(_ path: String, _ result: inout TestExecutionResult) throws {
        if skippedCases.contains(path) {
            print("Skipping the test case \(path)")
            return
        }
        let directory = path.hasSuffix("/") ? path : path + "/"
        for name in try FileManager.default.contentsOfDirectory(atPath: path).sorted() where !name.hasPrefix(".") {
            try run(directory + name, &result)
        }
    }

    /// Runs the test cases of a file in the order of names.
    private func runFile(_ path: String, _ result: inout TestExecutionResult) throws {
        if skippedCases.contains(path) {
            if verboseOutput.verbose {
                print("Skipping the test case \(path)")
            }
            return
        }
        if verboseOutput.verbose {
            print("RUN for: \(shortTestFileName(path))")
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let tests = try JSONDecoder().decode(OrderedObject<TestCase>.self, from: data)
        for (name, testCase) in tests.members where isSelected(name) {
            let config = TestConfig(verboseOutput: verboseOutput, spec: spec, fileName: path, name: name)
            let testResult = runTest(config, testCase)
            report(testResult, path)
            result.merge(testResult)
        }
    }

    private func isSelected(_ name: String) -> Bool {
        guard let testName else {
            return true
        }
        // Foundation does not find an empty text in any name.
        return testName.isEmpty || name.range(of: testName, options: .literal) != nil
    }

    private func report(_ result: TestExecutionResult, _ path: String) {
        if result.failed > 0 {
            if !verboseOutput.verbose && verboseOutput.verboseFailed {
                print("RUN for: \(shortTestFileName(path))")
            }
            if verboseOutput.verbose || verboseOutput.verboseFailed {
                print("Tests count:\t\(result.total)")
                print("Failed:\t\t\(result.failed) - \(shortTestFileName(path))\n")
            }
        } else if verboseOutput.verbose {
            print("Tests count: \(result.total)\n")
        }
    }

    /// Returns the path inside `GeneralStateTests`, or the whole path of other fixtures.
    private func shortTestFileName(_ path: String) -> String {
        let parts = path.components(separatedBy: "GeneralStateTests/")
        return parts.count > 1 ? parts[1] : path
    }
}

private extension DecodingError {
    /// Position of the wrong field in the file and what is wrong with it.
    var location: String {
        switch self {
        case let .typeMismatch(_, context), let .valueNotFound(_, context),
             let .keyNotFound(_, context), let .dataCorrupted(context):
            // Only the underlying error tells where the JSON is malformed. It is nil on Linux.
            let cause = (context.underlyingError as Any as? NSError)?.userInfo[NSDebugDescriptionErrorKey] as? String
            let reason = [context.debugDescription, cause].compactMap(\.self).joined(separator: " ")
            // The wrong value can be calldata of several megabytes.
            let shortReason = reason.count > 200 ? "\(reason.prefix(200))…" : reason
            return (context.codingPath.map(\.stringValue) + [shortReason]).joined(separator: " > ")
        @unknown default:
            return localizedDescription
        }
    }
}
