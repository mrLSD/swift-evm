# Contributing to SwiftEVM

Use Swift 6.1 or later. Run the commands below from the repository root.
Extend the existing Quick and Nimble spec for the behavior you want to
change. For example, use `MCopySpec` to focus on memory copies.

```sh
swift build
xcodebuild test -scheme SwiftEVM-Package -destination platform=macOS -only-testing:InterpreterTests/MCopySpec
swift test --enable-code-coverage
```

The second command runs one spec. A mistyped name runs nothing and still
succeeds, so check the number of executed tests. Do not use
`swift test --filter`: it runs none of the Quick examples and succeeds too.

Run the full suite in debug. Some examples check the messages produced by
failed preconditions, which release builds omit. For a shorter test log,
use `swift test | xcbeautify`. If your `awk` supports the three-argument
form of `match`, [`./Tests/cli-test-runner`](Tests/cli-test-runner) can
extract expected and actual values from failed assertions.

## What to cover

For a regression, show that the new example fails on the old code.

- **Instructions.** Check the selected fork against the
  [Ethereum execution specifications](https://github.com/ethereum/execution-specs).
  Exercise both sides of a fork boundary. Check the stack, memory, remaining
  gas and state changes, including the exact error on failure.
- **Arithmetic.** Include values that cross 64-bit limb boundaries and
  cases where the intermediate result exceeds 256 bits. Verify the result
  independently.
- **Performance.** For changes to the interpreter loop or arithmetic, measure
  the affected operations in a release build. Include the workload, toolchain
  and before-and-after results with performance claims.

Cover all implemented behavior of the libraries. Inspect their executable
lines and regions in `Sources` for every affected configuration. The
[Codecov configuration](.codecov.yml) sets both patch and project coverage
targets to 100% and excludes `Tests`. Swift does not emit branch counts for
this project, so exercise each outcome explicitly.

## Formatting and linting

Run `swiftlint lint --strict` and check changed Swift files with
`swiftformat --lint`. [SwiftLint](.swiftlint.yml) excludes `Tests`.
The [condition checker](.github/ci/check-swift-conditions.swift) checks
all tracked Swift files, including tests, package manifests and the Linux
consumer.

Write one condition per `if`, `guard` or `while`. Combine Boolean expressions
with `&&`, `||` and `!`. Never separate conditions with a comma.
Keep optional bindings, pattern matching and availability checks separate.
Commas in arguments, tuples, patterns and availability lists are valid.

The SwiftFormat CLI reads [`.swiftformat`](.swiftformat). The
[Xcode extension](https://github.com/nicklockwood/SwiftFormat#xcode-source-editor-extension)
uses app-wide settings. In the host application's **Rules** tab, disable
`andOperator`, `nestedIf` and `repeatedGuard`. If you import the configuration
through the **File** menu, reimport it after the file changes.

To run the condition checker on macOS, compile it with the active toolchain's
SwiftParser and SwiftSyntax libraries.

```sh
resources=$(swift -print-target-info | sed -n 's/^ *"runtimeResourcePath": "\([^"]*\)".*/\1/p')
host="${resources:?Cannot locate Swift toolchain resources}/host"
tools=$(mktemp -d)
swiftc -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" \
  .github/ci/check-swift-conditions.swift -o "$tools/check-swift-conditions"
git ls-files -z -- '*.swift' | xargs -0 "$tools/check-swift-conditions"
```

## Testing package traits

The [package manifest](Package.swift) maps traits to compiler flags.
Use traits to configure SwiftEVM without passing global `-Xswiftc -D` flags
to every dependency. The interpreter checks `TRACING` to enable tracing.
`DISABLE_TRACING` marks the default configuration. Each `Trace…` trait
also enables `Tracing`.

```sh
swift test --enable-code-coverage --traits TinyKeccak
swift test --enable-code-coverage --traits Tracing
swift test --enable-code-coverage --traits TinyKeccak,TraceStackInOut
```

### Reproduce a macOS job

Each selected Keccak backend has one macOS job. Its three steps run in
sequence. [`test-macos.swift`](.github/ci/test-macos.swift) builds debug and
release, runs the debug tests with coverage and exports LCOV before the
next step replaces the profile.

Run the following commands for `CryptoSwift` and repeat with
`BACKEND=TinyKeccak`. For the shorter CryptoSwift job, set
`EVM_RUN_CRYPTO_TESTS=false` to skip the crypto tests.

```sh
export BACKEND=CryptoSwift
export EVM_RUN_CRYPTO_TESTS=true
swift .github/ci/test-macos.swift off
swift .github/ci/test-macos.swift basic Tracing
swift .github/ci/test-macos.swift full \
  TraceCallTrace,TraceGasCalculation,TraceStackInOut,TraceHideUnchanged,TraceHideMemory,TraceHideStack,TraceHideStorage,TraceStorageHexValue,TraceOpcodeHexValue
```

The first argument names the report. The optional second argument selects
the tracing traits. Copy `coverage/off.info`, `coverage/basic.info` and
`coverage/full.info` before switching backends if you need both sets.

CI caches SwiftPM debug builds by toolchain and backend. A failed mode
fails the job, but the remaining modes still run unless the job is cancelled.
A successful job uploads its three coverage reports together.

### Run the one-GiB Keccak vector

The regular crypto suite checks the byte-aligned short and long Keccak-256
vectors, the Monte Carlo checkpoints and the one-GiB message recipe.
The separate Keccak job hashes the full message in release mode without
tracing. It enables `@testable` imports and runs only the named XCTest spec.
This job does not upload coverage. Allow several GiB of RAM for CryptoSwift's
input and its copy.

On macOS, use `--disable-default-traits` for CryptoSwift or replace it
with `--traits TinyKeccak` in both Swift commands. SwiftPM can produce
a single package test bundle or one bundle per target.

```sh
swift build -c release --build-tests -Xswiftc -enable-testing --disable-default-traits
bin=$(swift build -c release --show-bin-path --disable-default-traits)
bundle="$bin/SwiftEVMPackageTests.xctest"
if [ ! -d "$bundle" ]; then
  bundle="$bin/EVMCryptoTests.xctest"
fi
EVM_KECCAK_EXTREMELY_LONG_KAT=1 xcrun xctest \
  -XCTest EVMCryptoTests.Keccak256OneGiBSpec "$bundle"
```

## Running the Ethereum fixtures

`EvmTestsRunner` reads these suites:

- `GeneralStateTests`, `LegacyTests/Cancun/GeneralStateTests` and
  `LegacyTests/Constantinople/VMTests` of
  [ethereum/tests v17.0](https://github.com/ethereum/tests/tree/v17.0)
- `state_tests` of
  [execution-specs tests@v20.0.2](https://github.com/ethereum/execution-specs/releases/tag/tests%40v20.0.2)

The runner decodes fixtures and counts selected cases. It does not execute
EVM code yet. State tests count each transaction variant from Istanbul
onwards. Each VM test counts once and has no fork. A run that selects no
case fails.

For the legacy suites, run `git submodule update --init LegacyTests` in
the v17.0 checkout first.

```sh
swift run -c release EvmTestsRunner state path/to/GeneralStateTests
swift run -c release EvmTestsRunner state -v --spec Cancun --test-name add11 path/to/GeneralStateTests/stExample
swift run -c release EvmTestsRunner vm path/to/LegacyTests/Constantinople/VMTests
```

A path is a JSON file or a directory. The runner skips excluded paths
before opening files. It decodes each remaining file before filtering
its cases. Every State variant must refer to existing entries
in the transaction's data, gas limit and value arrays. Fork aliases keep
their own variants. Conflicting spellings of an account or storage key
are rejected.

Unknown fields are rejected in block environments, post entries, accounts,
receipts, receipt logs, VM execution inputs and State `_info`. VM fixtures
ignore `_info`. Transaction and index objects allow extra fields.
`JSONDecoder` hides two mistakes. It keeps only the first of two equal
names in one object, even if they differ in Unicode normalization, and it
rounds an index such as `0.99999999999999999`.

An error stops the run and names the file. A decoding error also names the
test and the field, unless `JSONDecoder` rejects the JSON text itself. On
macOS the message then adds the cause, such as the line and the column.

`--enable-slow-tests` includes the slow State cases. The other exclusions
in [SkippedCases](Sources/EvmTestsRunner/SkippedCases.swift) still apply.
`EvmTestsRunner help state` lists the other options.

The runner has no unit tests and does not count towards coverage. CI runs it
on these suites, including the slow State cases, and checks the number of
visited cases. Update the totals in the [workflow](.github/workflows/swift.yaml)
together with the fixture versions or the skipped cases. CI builds a change
of the runner only on Linux, so build it on macOS before you push.

## How CI selects checks

The [Swift workflow](.github/workflows/swift.yaml) compares the head of a PR
targeting `master` with its merge base. A new commit cancels the previous
run for that PR. For pushes to `master`, CI compares the branch before
and after the entire push. Changes in multiple groups select all checks
listed for those groups.

The **CryptoSwift** job runs the interpreter and primitive type tests in
three tracing modes. When CI selects **both backends**, it includes the
crypto tests in all six configurations.

| Changed files | Checks |
| --- | --- |
| `Sources/EvmTestsRunner/` | Fixtures only |
| `Sources/Interpreter/` | CryptoSwift, lint, Linux and the fixtures |
| `Tests/InterpreterTests/`, `Tests/PrimitiveTypesTests/` | CryptoSwift and lint |
| `Sources/EVMCrypto/`, `Sources/PrimitiveTypes/`, package manifest or lockfile | Both backends, lint, Linux, the fixtures and the one-GiB vector |
| `Tests/EVMCryptoTests/` including fixtures | Both backends, lint and the one-GiB vector |
| `.github/ci/test-macos.swift` | Both backends and lint |
| `.codecov.yml` | Both backends |
| `.github/ci/consumer/` | Linux and lint |
| `.swiftformat`, `.swiftlint.yml`, condition checker | Lint only |
| `README.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, `TODO.md`, `LICENSE`, `docs/` | Skip builds |

On Linux, a [client package](.github/ci/consumer/Package.swift)
builds all three library products in debug and release with Glibc and runs
the debug executable. The same job builds and runs a debug client with
Musl and builds SwiftEVM with TinyKeccak and all tracing traits.

The fixtures job builds the runner in release on Linux and runs it. When
the general lint job is skipped, the fixtures job also checks conditions
and style in `Sources/EvmTestsRunner`.

An edit confined to one workflow job selects that job. The one-GiB job
also requires the macOS tests. Changes to shared settings, `Detect changes`
or `Verify CI results` select all checks, as do unknown paths and unavailable
diffs. Linux jobs have a ten-minute timeout, except the fixtures job. It
and the macOS jobs use the GitHub Actions default. Branch protection can
require `Verify CI results`, which checks that each selected job succeeded
and each unselected job was skipped.
