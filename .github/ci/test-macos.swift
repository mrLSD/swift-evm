// Tests one tracing mode of the Keccak backend named by BACKEND and exports its coverage.
// Usage: swift .github/ci/test-macos.swift <report> [tracing traits]
import Foundation

struct CommandFailure: LocalizedError {
    let errorDescription: String?
}

func run(_ command: [String], output: Any? = nil, error: Any? = nil) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = command
    if let output {
        process.standardOutput = output
    }
    if let error {
        process.standardError = error
    }
    try process.run()
    return process
}

func finish(_ process: Process) throws {
    process.waitUntilExit()
    if process.terminationReason != .exit || process.terminationStatus != 0 {
        let command = (process.arguments ?? []).joined(separator: " ")
        throw CommandFailure(errorDescription: "\(command) failed with status \(process.terminationStatus)")
    }
}

/// Returns the command's standard output. `echo` also prints it live, together with standard error.
func capture(_ command: [String], echo: Bool = false) throws -> String {
    let pipe = Pipe()
    let process = try run(command, output: pipe, error: echo ? pipe : nil)
    var data = Data()
    while true {
        let chunk = pipe.fileHandleForReading.availableData
        if chunk.isEmpty {
            break
        }
        data.append(chunk)
        if echo {
            FileHandle.standardOutput.write(chunk)
        }
    }
    try finish(process)
    guard let text = String(bytes: data, encoding: .utf8) else {
        throw CommandFailure(errorDescription: "\(command.joined(separator: " ")) printed invalid UTF-8")
    }
    return text
}

/// The native build system links all test targets into one bundle; Swift Build gives each its own.
func testBinaries(in directory: String) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory)
        .filter { $0.hasSuffix(".xctest") }
        .map { "\(directory)/\($0)/Contents/MacOS/\($0.dropLast(".xctest".count))" }
}

/// Requires a line record for a Swift file under Sources.
func coversSources(_ lcov: String) -> Bool {
    var isSource = false
    for line in lcov.split(separator: "\n") {
        if line.hasPrefix("SF:") {
            isSource = line.range(of: #"^SF:(.*/)?Sources/.+\.swift$"#, options: .regularExpression) != nil
        } else if isSource && line.range(of: "^DA:[0-9]+,[0-9]+", options: .regularExpression) != nil {
            return true
        }
    }
    return false
}

func test(report: String, tracing: String?, backend: String) throws {
    // SwiftPM also accepts tracing traits, so it cannot validate the backend name.
    guard backend == "CryptoSwift" || backend == "TinyKeccak" else {
        throw CommandFailure(errorDescription: "BACKEND must be CryptoSwift or TinyKeccak")
    }
    let traits = [backend == "CryptoSwift" ? nil : backend, tracing].compactMap { $0 }.joined(separator: ",")
    let flags = traits.isEmpty ? ["--disable-default-traits"] : ["--traits", traits]

    try finish(run(["swift", "build", "-c", "debug"] + flags))
    try finish(run(["swift", "build", "-c", "release"] + flags))

    let log = try capture(["swift", "test", "-c", "debug", "--verbose", "--enable-code-coverage"] + flags, echo: true)
    if log.range(of: #"(?m)^\s*Executed [1-9][0-9]* tests?, with 0 failures"#, options: .regularExpression) == nil {
        throw CommandFailure(errorDescription: "XCTest did not report a nonempty successful test run")
    }

    // The next test run replaces this profile, so each mode exports its own report.
    let bin = try capture(["swift", "build", "-c", "debug", "--show-bin-path"] + flags)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let lcov = try capture([
        "xcrun", "llvm-cov", "export", "-format=lcov",
        "-instr-profile=\(bin)/codecov/default.profdata",
        #"-ignore-filename-regex=(^|/)(\.build|Tests)/"#,
    ] + testBinaries(in: bin).flatMap { ["-object", $0] })
    if !coversSources(lcov) {
        throw CommandFailure(errorDescription: "The coverage report contains no Swift sources")
    }
    try FileManager.default.createDirectory(atPath: "coverage", withIntermediateDirectories: true)
    try lcov.write(toFile: "coverage/\(report).info", atomically: true, encoding: .utf8)
}

let arguments = CommandLine.arguments.dropFirst()
do {
    guard let report = arguments.first else {
        throw CommandFailure(errorDescription: "Missing the report name")
    }
    guard let backend = ProcessInfo.processInfo.environment["BACKEND"] else {
        throw CommandFailure(errorDescription: "BACKEND is not set")
    }
    try test(report: report, tracing: arguments.dropFirst().first, backend: backend)
} catch {
    print("::error::\(error.localizedDescription)")
    exit(1)
}
