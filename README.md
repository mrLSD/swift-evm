[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Swift CI](https://github.com/mrLSD/swift-evm/actions/workflows/swift.yaml/badge.svg)](https://github.com/mrLSD/swift-evm/actions/workflows/swift.yaml)
[![codecov](https://codecov.io/gh/mrLSD/swift-evm/graph/badge.svg?token=1uc0niBI3c)](https://codecov.io/gh/mrLSD/swift-evm)
[![SwiftLint CI](https://img.shields.io/badge/SwiftLint-CI-blue.svg)](https://github.com/mrLSD/swift-evm/actions/workflows/swift.yaml)
[![Swift versions badge](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FmrLSD%2Fswift-evm%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/mrLSD/swift-evm)


<div align="center">
  <img src=".github/logo-v2.png" alt="SwiftEVM" />

  <h1>mrLSD<code>/SwiftEVM</code></h1>
  <p><strong>Portable, compliant, and high-performance pure Swift implementation of the Ethereum Virtual Machine (EVM)</strong></p>
</div>

---

**SwiftEVM** is a modular EVM implementation for the Ethereum protocol, written in pure Swift. It is designed for low-overhead 
integration into blockchain nodes, embedded systems, and Layer-2 solutions requiring deterministic EVM bytecode execution.

Unlike general-purpose wrappers, SwiftEVM offers a ground-up implementation of the **Yellow Paper** and the Ethereum
Execution Layer Specifications ([EELS][eels]), optimizing critical paths (dispatch loop, stack operations, and memory
expansion) for Apple Silicon and other architectures.

### 📦 Swift Package Index
The project is indexed and verified on the Swift Package Index. You can view detailed build compatibility reports across platforms 
and generated documentation here:

[<img src="https://img.shields.io/badge/View_on-Swift_Package_Index-F05138?logo=swift&logoColor=white" alt="Swift Package Index" />](https://swiftpackageindex.com/mrLSD/swift-evm)

---

## Key Features

*   **Fork-aware execution:** The interpreter applies the selected fork's opcode and gas rules. Implemented instructions are checked against [EELS][eels].
*   **Zero-Copy Architecture:** Optimized memory handling to minimize ARC overhead in hot execution paths.
*   **Platform support:** CI checks macOS and Linux (Glibc). Interpreter memory uses the C runtime supplied by Darwin, Glibc, Musl, Android, Windows or WASI.
*   **Test coverage:** The project requires **100% test coverage** of implemented functionality. Opcode tests check results, gas costs, and failure conditions across fork boundaries.
*   **Deterministic Execution:** 100% reproducible state transitions.
*   **Modular Design:** Decoupled components (Gasometer, Stack, Memory, Interpreter) allowing for custom extensions and instrumentation.

## Architecture

SwiftEVM is composed of specialized modules to ensure performance and correctness:

### 1. `PrimitiveTypes` (Arithmetic Core)
A dependency-free, fixed-width integer library built for the EVM's 256-bit word rather than a general-purpose BigInt.
*   **Inline value layout, no heap:** `U256` is four `UInt64` limbs stored directly in the struct, so an EVM word is a trivially copyable 32-byte value with no allocation, reference counting or dynamic length. Arithmetic works on the limbs in place; byte arrays are computed only at the EVM encoding boundary.
*   **EVM semantics are the API:** wrapping `+`, `-` and `*`; full-width intermediates for `ADDMOD` and `MULMOD` through `U512`; `I256` with two's-complement conversions, truncating signed division and remainder, canonical nonnegative zero and arithmetic shifts for `SDIV`, `SMOD` and `SAR`. Preconditions such as a nonzero divisor are explicit, and the opcodes implement the EVM's zero-result rules on top.
*   **One generic core:** `U128`, `U256`, `U512` and `I256` share the `BigUInt` protocol with little-endian limbs, explicit big-endian EVM encoding, hex parsing and Knuth Algorithm D division (normalization, quotient correction, add-back) built on `UInt64.dividingFullWidth`; hot paths are `@inlinable`, so the interpreter specializes them across the module boundary.
*   **Portable and deterministic:** pure Swift with no external dependencies and no platform-specific intrinsics, so results are identical on macOS, iOS, Linux and WebAssembly.
*   **Proven, not assumed:** over 500 examples cover zero, one, maxima, the signed minimum, every limb boundary, carry and borrow propagation, oversized shifts and endian conversions; seeded, reproducible property tests exercise full-width division and normalization for `U256` and `U512`; line and region coverage is 100% and enforced in CI.

### 2. `EVMCrypto` (Hashing)
Keccak-256 for the `KECCAK256` opcode, exposed as `Keccak256.hash` over a raw byte buffer.
*   **Two implementations:** CryptoSwift by default, or a native Keccak-f[1600] sponge selected by the `TinyKeccak` trait.
*   **Verified against the Keccak team's KAT corpus:** every byte-aligned `ShortMsgKAT`/`LongMsgKAT` vector, all `MonteCarlo` checkpoints and the one-GiB `ExtremelyLongMsgKAT` vector.

### 3. `EVM` (Core Execution)
Use `import Interpreter` to access the `EVM` library product.
*   **Interpreter:** Optimized opcode dispatch loop.
*   **Stack:** Fixed-size, high-performance LIFO structure with boundary safety checks.
*   **Memory:** Dynamic linear memory with gas-metered expansion logic.
*   **Gasometer:** Exact gas accounting for opcodes, intrinsic costs, and memory expansion.

### 4. `Tracing`
Granular execution tracing for debugging and state analysis. Supports standard JSON-RPC trace formats and custom hooks for indexers.

---

## Implementation Status & Roadmap

The project targets the Ethereum specification upgrades listed below.

| Component | Status | Notes |
| :--- | :--- | :--- |
| **Machine State** | ✅ Complete | Stack, Memory, Context, Gas |
| **Opcode Logic** | 🔄 In Progress | Remaining instructions include the CALL and CREATE families and SELFDESTRUCT. |
| **Runtime** | 🔄 In Progress | Transaction context, Block environment |
| **Precompiles** | 🔄 In Progress | ECRecover, SHA256, RIPEMD160, Identity etc. |
| **zkEVM** | 🔜 Planned | Guest program, Block validation & execution |

### Compliance & Verification
*  ✅ **Unit Testing:** 100% Code Coverage enforced by CI and CodeCov.
*  🔜 **Ethereum State Tests:** Planned full integration with the official Ethereum Test Suite (execution-spec-tests) to guarantee pixel-perfect consensus compatibility.


### Supported Ethereum hard forks

- [x] Frontier
- [x] Homestead
- [x] Tangerine Whistle
- [x] Spurious Dragon
- [x] Byzantium
- [x] Constantinople
- [x] Istanbul
- [x] Berlin
- [x] London
- [x] Paris (The Merge)
- [x] Shanghai
- [x] Cancun
- [x] Prague
- [x] Osaka
- [ ] Amsterdam

---

## Integration

### Requirements
*   **Swift 6.1+** (Required for package traits).
*   **OS:** macOS 14+, iOS 17+, Ubuntu 22.04+, or a Swift 6 environment with a supported C runtime.

### Swift Package Manager
Add SwiftEVM to your `Package.swift` dependencies:

```swift
dependencies: [
    .package(url: "https://github.com/mrLSD/swift-evm.git", from: "0.8.7")
]
```

### Package traits

The default configuration uses CryptoSwift and compiles without instruction tracing.
Traits require Swift tools 6.1 or newer. To enable them from a consuming package,
use a SwiftEVM revision that contains these declarations; for a local checkout:

```swift
.package(
    path: "../evm-swift",
    traits: [.defaults, "TinyKeccak", "TraceStackInOut"]
)
```

| Trait | Effect |
| :--- | :--- |
| `TinyKeccak` | Selects the native Keccak-256 implementation instead of CryptoSwift. |
| `Tracing` | Compiles instruction tracing support. |
| `TraceStackInOut` | Collects per-instruction stack inputs and outputs. |
| `TraceHideMemory`, `TraceHideStack` | Hide memory or the stack in the default trace configuration. |
| `TraceCallTrace`, `TraceGasCalculation`, `TraceHideUnchanged`, `TraceHideStorage`, `TraceStorageHexValue`, `TraceOpcodeHexValue` | Set the corresponding existing `Trace.Config` defaults; they do not implement additional tracing features. |

Every `Trace...` trait also enables `Tracing`. Traits are combined across the
package dependency graph: one consumer enabling a trait enables it for that
shared package. An empty trait list cannot veto another consumer's selection.
CryptoSwift remains a dependency of `EVMCrypto` in both Keccak configurations.

```sh
swift test --enable-code-coverage
swift test --enable-code-coverage --traits TinyKeccak
swift test --enable-code-coverage --traits Tracing
swift test --enable-code-coverage --traits TinyKeccak,TraceStackInOut
```

Traits map to the existing compiler defines. `DISABLE_TRACING` remains the
explicit default marker; `TRACING` is the opt-in that the source checks.
Legacy global `-Xswiftc -D...` options still work, but package traits configure
SwiftEVM specifically and can be declared by a dependent package.

## Contributing

We welcome contributions from EVM experts and systems engineers. To maintain the integrity of the consensus engine, we enforce strict quality gates:

1.  **100% Test Coverage:** No code merges without full unit test coverage. Edge cases must be proven.
2.  **Linting:** Code must pass `swiftlint` and be formatted via `swiftformat`.
3.  **Performance:** PRs affecting the hot loop must demonstrate no regression in benchmarks.

### Development Environment

The SwiftFormat CLI reads the repository's `.swiftformat`. SwiftFormat for
Xcode uses app-wide settings. In the host application's **Rules** tab, turn off
`andOperator`, `nestedIf`, and `repeatedGuard` to preserve explicit Boolean
operators and separate checks in `if`, `guard`, and `while`. Changing these
three switches preserves your other formatting preferences. If you load a
configuration through the **File** menu, reload it after the file changes.
[SwiftFormat's Xcode extension documentation](https://github.com/nicklockwood/SwiftFormat#xcode-source-editor-extension)

On macOS, `Build & test package` runs the default configuration (CryptoSwift
with tracing off). A suffix such as `- full tracing` or `- TinyKeccak` names
the options enabled for that run. Each selected configuration builds the
whole package in debug and release, runs the selected tests in debug,
and uploads its coverage. Up to three configurations run at once. CI caches
SwiftPM debug builds per toolchain, backend and trait combination. A Linux
client builds all three library products in both modes and uses their public API.

Changes under `Sources/` run the build and test matrix and one `Lint Swift`
check. Changes limited to `Sources/Interpreter/`, `Tests/InterpreterTests/`,
or `Tests/PrimitiveTypesTests/` run `InterpreterTests` and `PrimitiveTypesTests`
in all three tracing configurations. The interpreter uses CryptoSwift for
Keccak by default.
Changes to `Sources/EVMCrypto/`, `Tests/EVMCryptoTests/`, `Sources/PrimitiveTypes/`,
`Package.swift`, `Package.resolved`, the Swift workflow, or `.codecov.yml` run
`EVMCryptoTests` on both Keccak backends.
Changes to Swift tests also run the condition check. It parses tracked Swift
files, including tests, package manifests, and the Linux consumer, and reports
the location of any comma separating conditions in `if`, `guard`, or `while`.
Commas in tuples, arguments, and patterns are valid. SwiftLint retains its existing
exclusion for `Tests/`. Changes limited to `.swiftformat`, `.swiftlint.yml`, or
the condition checker run the lint job.

To run the check from the repository root:

```bash
resources=$(swift -print-target-info | sed -n 's/^ *"runtimeResourcePath": "\(.*\)"/\1/p')
host="${resources:?Cannot locate Swift toolchain resources}/host"
git ls-files -z -- '*.swift' | xargs -0 swift -I "$host" -L "$host" -lSwiftParser -lSwiftSyntax \
  .github/ci/check-swift-conditions.swift
```

Pushes to `master` and PRs targeting it use the same file filters. Pushes
compare the branch before and after the entire push. PRs compare the head
with its merge base. A new commit cancels the previous run of that PR.
Documentation-only changes skip the builds. Changes to Keccak, its tests
and fixtures, PrimitiveTypes, package dependencies, or the workflow also run
the one-GiB vector on both backends. Unknown paths or an unavailable diff
trigger the full suite.
Each job has a ten-minute limit. Branch protection can require `Verify CI results`,
which succeeds when all selected jobs pass.

The one-GiB jobs build a release test bundle without tracing for each backend,
with `-enable-testing` for the tests' `@testable` imports. Release keeps these
jobs fast; they report no coverage.
To reproduce locally on macOS, run these commands from the package root (use
`--traits TinyKeccak` in both Swift commands for the native backend).
CryptoSwift needs several GiB of RAM for the message and its input copy.

```bash
swift build -c release --build-tests -Xswiftc -enable-testing --disable-default-traits
bin=$(swift build -c release --show-bin-path --disable-default-traits)
EVM_KECCAK_EXTREMELY_LONG_KAT=1 xcrun xctest -XCTest EVMCryptoTests.Keccak256OneGiBSpec "$bin/SwiftEVMPackageTests.xctest"
```

The full suite needs debug assertions to verify trap messages.

```bash
# Run test suite
swift test

# Run tests with prettified output
swift test | xcbeautify

# Show failed tests report only with details
./Tests/cli-test-runner
```

---

## License

SwiftEVM is released under the [MIT License](LICENSE).

[eels]: https://github.com/ethereum/execution-specs
