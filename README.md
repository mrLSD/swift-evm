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

**SwiftEVM** is a modular, ground-up EVM implementation for blockchain nodes, embedded systems, and Layer-2 solutions
that need deterministic bytecode execution. Its 256-bit arithmetic and Keccak-256 libraries also work on their own.

### 📦 Swift Package Index
Build compatibility across platforms and the generated documentation:

[<img src="https://img.shields.io/badge/View_on-Swift_Package_Index-F05138?logo=swift&logoColor=white" alt="Swift Package Index" />](https://swiftpackageindex.com/mrLSD/swift-evm)

---

## Key Features

*   **Fork-aware execution:** Opcodes and gas follow the selected hard fork and are checked against [EELS][eels].
*   **Zero-Copy Architecture:** Optimized memory handling to minimize ARC overhead in hot execution paths.
*   **Inline 256-bit words:** `U256` is four `UInt64` limbs in a struct, with no heap allocation.
*   **Journaled state:** Writes, logs, and warm accesses are tracked per call frame and undone on revert.
*   **100% test coverage:** Tests check results, exact gas, and failures on both sides of a fork boundary.
*   **Portable:** Pure Swift. CI checks macOS and Linux with both Glibc and Musl.

---

## Quick Start

Add SwiftEVM to your `Package.swift`. It requires **Swift 6.1+** and targets macOS 14+, iOS 17+, and Ubuntu 22.04+.

```swift
dependencies: [
    .package(url: "https://github.com/mrLSD/swift-evm.git", from: "0.8.7")
],
targets: [
    .target(name: "MyTarget", dependencies: [
        .product(name: "PrimitiveTypes", package: "swift-evm")
    ])
]
```

### Beyond 256 bits

Squaring 2¹²⁸ gives 2²⁵⁶, one more than a 256-bit word can hold. `MUL` wraps to zero, while `MULMOD` needs
the full product. `U512` keeps it:

```swift
import PrimitiveTypes

let x = U256(from: 1) << 128
let wrapped = x * x                      // 0
let product = x.fullMul(x)               // 2^256 in a U512
let remainder = product % U512(from: 3)  // 1
```

---

## Architecture

SwiftEVM consists of three libraries and optional tracing.

### 1. `PrimitiveTypes` (Arithmetic Core)
Fixed-width integers, addresses (`H160`), and hashes (`H256`) with no external dependencies.
*   **One generic core:** `U128`, `U256`, and `U512` share the [`BigUInt`](Sources/PrimitiveTypes/BigUInt.swift) protocol.
*   **Signed arithmetic:** [`I256`](Sources/PrimitiveTypes/I256.swift) stores a magnitude and a sign, and converts to and from two's complement for `SDIV`, `SMOD`, and `SAR`.

### 2. `EVMCrypto` (Hashing)
Keccak-256 as `Keccak256.hash`, backed by CryptoSwift or a native implementation.
*   **Verified on both backends:** Byte-aligned vectors from the Keccak team's KAT corpus, up to the one-GiB message.

### 3. `EVM` (Core Execution)
The interpreter with its stack, memory, and gasometer. Import it with `import Interpreter`.
*   **Your data source:** Implement [`Backend`](Sources/Interpreter/Backend.swift) to supply accounts, code, storage, and block data.
*   **Exact gas:** [Hard fork rules](Sources/Interpreter/HardFork.swift) set opcode, intrinsic, and memory expansion costs.

### 4. `Tracing`
Records the program counter, opcode, gas, stack, and memory of each instruction. A package trait compiles it in.

---

## Implementation Status & Roadmap

| Component | Status | Notes |
| :--- | :--- | :--- |
| **Machine State** | ✅ Complete | Stack, Memory, Context, Gas |
| **Unit Testing** | ✅ Complete | 100% line coverage required by Codecov |
| **Opcode Logic** | 🔄 In Progress | The `CALL` and `CREATE` families and `SELFDESTRUCT` remain |
| **Runtime** | 🔄 In Progress | Public API for running complete transactions |
| **Precompiles** | 🔜 Planned | ECRecover, SHA256, RIPEMD160, Identity, and others |
| **Ethereum State Tests** | 🔜 Planned | Official Ethereum execution-spec-tests |
| **zkEVM** | 🔜 Planned | Guest program, block validation and execution |

### Supported Ethereum hard forks

<table>
  <tr><td>✅ Frontier</td><td>✅ Homestead</td><td>✅ Tangerine Whistle</td><td>✅ Spurious Dragon</td><td>✅ Byzantium</td></tr>
  <tr><td>✅ Constantinople</td><td>✅ Istanbul</td><td>✅ Berlin</td><td>✅ London</td><td>✅ Paris (The Merge)</td></tr>
  <tr><td>✅ Shanghai</td><td>✅ Cancun</td><td>✅ Prague</td><td>✅ Osaka</td><td>🔜 Amsterdam</td></tr>
</table>

Fork support covers the implemented instructions.

---

## Package Traits

By default, SwiftEVM hashes with CryptoSwift and compiles without tracing. Traits change that at build time.

<details>
<summary><strong>Enable traits and see the full list</strong></summary>

Add the `traits` argument to the package declaration in `Package.swift`:

```swift
traits: [.defaults, "TinyKeccak", "TraceStackInOut"]
```

| Trait | Effect |
| :--- | :--- |
| `TinyKeccak` | Selects the native Keccak-256 implementation. CryptoSwift remains a package dependency. |
| `Tracing` | Compiles instruction tracing support. |
| `TraceStackInOut` | Records stack inputs and outputs for each instruction. |
| `TraceHideMemory`, `TraceHideStack` | Hide memory or the stack in the default trace. |
| `TraceCallTrace`, `TraceGasCalculation`, `TraceHideUnchanged`, `TraceHideStorage`, `TraceStorageHexValue`, `TraceOpcodeHexValue` | Set the corresponding `Trace.Config` defaults. |

Each `Trace…` trait enables `Tracing`. SwiftPM combines the traits requested by all consumers of the package.

</details>

---

## Contributing

We welcome contributions from EVM experts and systems engineers. Every change needs **100% test coverage** and a clean
SwiftLint run. See [CONTRIBUTING.md](CONTRIBUTING.md) for tests, formatting, and CI, and the [changelog](CHANGELOG.md) for releases.

---

## License

SwiftEVM is released under the [MIT License](LICENSE).

[eels]: https://github.com/ethereum/execution-specs
