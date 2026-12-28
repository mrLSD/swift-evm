# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.8.7] - 2026-12-24

Transaction gas and frame gas are now tracked separately from the state journal. Clients that pass gas to `MemoryState` or its metadata need to update their calls. Frame settlement is internal and still requires an explicit call after execution.

### Breaking Changes
- **Root state and metadata.** Replace `MemoryState(gasLimit:backend:hardFork:)` with `MemoryState(backend:hardFork:)` and `MemoryState.Metadata(gasometer:hardFork:)` with `MemoryState.Metadata(hardFork:)`. To start with a prewarmed journal, populate the metadata and pass it to the unchanged `MemoryState(metadata:backend:)` initializer. Metadata equality no longer includes gas ([#154]).
- **Child states.** Replace `MemoryState.enter(gasLimit:isStatic:)` with `enter(isStatic:)` and `MemoryState.Metadata.spitChild(gasLimit:isStatic:)` with `spitChild(isStatic:)`. Both inherit the parent's hard fork and static restrictions ([#154]).
- **Commit and rollback.** Use `MemoryState.exitRevert()` in place of the removed `exitDiscard()` to roll back a child. For standalone metadata, drop the child on rollback. `MemoryState.Metadata.swallowRevert(from:)` was removed. `swallowCommit(from:)` merges only access records and delegation targets. Neither `exitCommit()` nor `exitRevert()` transfers gas or refunds ([#154]).

### Fixed
- **Gas on frame exit.** The internal `Executor.exitSubstateForCall(reason:gas:parentGas:)` closes the journal and settles the machine's actual gas balance with the transaction or the immediate parent machine. Success commits the changes and returns unused gas plus the signed refund adjustment. `REVERT` rolls back changes and returns only unused gas. Errors and fatal exits roll back changes and return neither gas nor refunds ([#154]).

### Changed
- **Transaction accounting.** The internal `Executor` initializer now takes `gasLimit:` explicitly, and `recordTransaction(cost:)` moved from metadata to the executor. The transaction meter retains the intrinsic charge, EIP-7623 calldata floor and EIP-7702 authorization refunds across frame exits. Each machine pays for its own opcodes and memory expansion. `Executor.usedGas()` applies the refund cap and then the floor to the final charge ([#154]).
- **Call preparation.** `callInner` reserves the top-level budget and passes it to `prepareCall`. Depth and sender balance are checked before opening a child journal. On rejection, `callInner` returns the full reservation and any delegate warmed during code selection stays warm in the caller. A successful transfer reuses the checked sender account. Preparation still returns an unstarted runtime ([#154]).

### Tests
- **Frame accounting.** Across all supported forks, a call with empty calldata running `PUSH1 1`, `POP` and `STOP` costs 21,005 gas including the intrinsic charge. Tests also cover signed storage refunds across successive child frames, the `SSTORE` stipend boundary, memory expansion, log and transient storage rollback, and fatal host failures ([#154]).
- **Jumps and addresses.** Tests check full-width `JUMP` and `JUMPI` targets, untaken conditional jumps and `JUMPDEST` bytes inside complete and truncated `PUSH1` through `PUSH32` data. They also verify that `ORIGIN` zero-extends the address and `BALANCE` uses the low 160 bits for both pricing and lookup ([#149], [#150]).
- **Memory expansion.** Tests prefill newly allocated bytes with a nonzero pattern to verify that expansion clears the entire new region and preserves existing bytes, including after a failed allocation and retry ([#151]).
- **Full-width operands.** Tests cover division by zero and the signed minimum in `SDIV`, 256-bit exponents and fork-dependent `EXP` pricing, oversized indices in `BYTE` and `SIGNEXTEND`, shifts across limb boundaries, and signed and unsigned comparisons ([#152], [#153]).

## [0.8.6] - 2026-12-15

`SLOAD` and `SSTORE` now recognize storage slots warmed by an access list or a parent call frame. This release also corrects EIP-7702 refunds and adds internal gas accounting for message-call and contract-creation transactions. Custom interpreter handlers and clients that reference `ExecutionState` require source changes.

### Breaking Changes
- **Two new `InterpreterHandler` requirements.** Implement `isCold(address: H160, index: H256) -> Bool` as a read-only lookup of the address and storage key in the current frame and its ancestors. Implement `warmTarget(address: H160, index: H256)` to record the pair in the current frame. The address-only overloads remain separate. `Executor` implements both new methods publicly. Before Berlin, a direct slot lookup reports cold and warming has no effect ([#146]).
- **Removed the public `ExecutionState` type.** Move any remaining slot tracking into the handler's access journal. The `state:` parameter was removed from the internal `Machine` and `Runtime` initializers ([#146]).

### Fixed
- **Storage access gas across frames.** From Berlin, a slot warmed by an access list or an ancestor costs 100 gas on the first `SLOAD` and incurs no cold surcharge on `SSTORE`. Warming an account alone leaves its slots cold. A child commit merges newly warmed slots into the parent. Revert and discard drop the child's additions ([#146]).
- **Authorization refunds.** From Prague, each accepted EIP-7702 entry credits 12,500 gas only if the authority had a nonzero balance, a nonzero nonce or nonempty code immediately before that update. An existing empty account earns no refund. The executor reuses the authority's code and basic fields, avoiding an existence check and a second account read when writing the delegation ([#146]).

### Added
- **Intrinsic transaction gas.** Internal helpers price calls and contract creation from Frontier through Osaka. The creation base rises from 21,000 to 53,000 gas at Homestead. Nonzero data bytes cost 16 gas instead of 68 from Istanbul. Berlin charges for every access-list address and storage key, including duplicates. Shanghai adds 2 gas per started 32-byte word of initcode. From Prague, calls pay 25,000 gas per authorization, including entries later skipped. No public transaction entry point was added ([#147]).
- **Gas limits and refunds.** `MemoryState.Metadata.recordTransaction(cost:)` checks the remaining gas against the intrinsic cost and, from Prague, the original limit against the EIP-7623 calldata floor. Failure returns `.OutOfGas` without changing the meter or journal. Only the intrinsic cost reduces the execution budget. The root meter retains the floor. After the top-level frame closes, `Executor.usedGas()` caps the refund at half the gas spent before London and one fifth thereafter, then applies the floor without changing the root refund counter ([#147]).

### Tests
- **Storage and authorizations.** Tests cover inherited slot warmth, commit and rollback, a 100-gas listed `SLOAD` beside a 2100-gas unlisted read, and a child `SSTORE` restoring a slot cleared by its parent. Refund cases cover empty and touched accounts, local balance and code changes, repeated authorities and backend reads ([#146]).
- **Transaction gas across forks.** Tests cover exact limits and budgets one gas short, duplicate list entries, initcode word boundaries, large counts and the interaction between refund caps and the calldata floor. A call test runs `PUSH1` and `SLOAD` with exactly the gas left after the intrinsic charge on every supported fork ([#147]).

## [0.8.5] - 2026-12-09

The executor gains an internal helper for applying EIP-7702 authorization lists to transaction state from Prague onward. The public API is unchanged. The helper uses the existing `Authorization` type and is not yet called by a transaction entry point.

### Added
- **Authorization processing.** `Executor.authorizedAccounts(_:)` processes entries in list order before the first call frame. It relies on the caller to validate the chain ID and recover the signer. Entries marked invalid or carrying nonce `UInt64.max` are skipped before any account read or warming. Other entries contribute their authority address to the warm set even if their code or nonce later disqualifies them. These addresses are merged into the journal after the list is processed. Before Prague the helper returns immediately ([#143]).
- **Delegation and refunds.** An entry is accepted when the authority has empty code or a valid delegation designation and its current nonce matches. A nonzero target installs the designation, and a zero target clears it. Both update the cached target and increment the nonce, so later entries see the new state. Each accepted entry credits 12,500 gas to the refund counter if the authority existed immediately before the write, including a present empty account. Creating an absent authority earns no refund for that entry. The helper leaves the execution gas budget unchanged ([#143]).

### Changed
- **Swift conditions and tooling.** Interpreter, primitive and test code now uses explicit Boolean operators and separate binding checks. SwiftFormat disables `andOperator`, `nestedIf` and `repeatedGuard`. The lint job uses SwiftParser to reject comma-separated conditions in tracked Swift files, including tests and package manifests. Test-only changes now select lint. The README documents the formatter settings and local condition check, and corrects the one-GiB Keccak instructions to use the release test bundle built by CI ([#144]).

### Tests
- **Authorization lists.** Tests cover the Prague boundary, malformed designations, rejected entries and their warm-set effects, nonce limits, and setting, replacing and clearing delegation. Cases with self-delegation, precompile targets and repeated authorities verify the resulting code, nonce and cached target. Refund tests distinguish absent and existing empty accounts, including an authority created by an earlier entry in the same list ([#143]).
- **Metadata accounting.** Tests check that authorization credits accumulate against positive and negative refund balances while preserving the gas limit and remaining gas. Bulk address warming preserves existing entries and leaves a lazy input sequence unread before Berlin ([#143]).

## [0.8.4] - 2026-12-07

The `Interpreter` module adds a public type for EIP-2930 access-list entries. Existing clients can upgrade without source changes. The executor also gains an internal helper for recording initial transaction warmth.

### Added
- **Public `AccessListItem` API.** `AccessListItem(address: H160, storageKeys: [H256])` creates an immutable entry with public `address` and `storageKeys` properties. It accepts an empty key list and preserves key order and duplicates. The type conforms to `Equatable` and `Sendable`, so host transactions can use `[AccessListItem]` and retain both conformances. Equality compares the address and the full key sequence ([#141]).
- **Initial address and storage warmth.** When invoked, `Executor.warmAddressesAndStorage(caller:address:accessList:)` does nothing before Berlin. From Berlin it warms the sender, recipient, each listed address (including entries with no keys), and each listed address/key pair. From Shanghai it also reads and warms the block coinbase. The helper adds entries to the current substate's journal, preserves existing entries, and leaves gas and refunds intact. Precompiles receive no automatic warmth as a group. The helper is internal and has no transaction entry point calling it yet. `SLOAD` and `SSTORE` still price slots through the machine's separate slot journal ([#141]).

### Tests
- **Public API and external use.** Tests cover empty lists, zero and maximum addresses and keys, order- and duplicate-sensitive equality, and an `Equatable`, `Sendable` host transaction. The Linux consumer now constructs an entry and reads both properties through ordinary module imports ([#141]).
- **Fork boundaries and rollback.** Tests check the Berlin and Shanghai boundaries, duplicate entries and overlapping participant addresses, coinbase reads, and the absence of account or slot reads during warming. Child frames inherit parent entries, and reverting a child drops its additions. After explicit warming, `BALANCE` costs 100 gas for the caller, recipient and a listed address, and 2600 for a cold address. An unlisted `0x01` stays cold unless it qualifies in another role, such as the recipient ([#141]).

## [0.8.3] - 2026-12-06

Account-access opcodes now see addresses warmed during call preparation or in a parent frame. From Prague, the first `EXTCODEHASH` of a delegation target already warmed by the executor costs 100 gas. Custom interpreter handlers and clients that construct `ExecutionState` directly require source changes.

### Breaking Changes
- **Two new `InterpreterHandler` requirements.** Implement `isCold(address: H160) -> Bool` as a read-only lookup in the current frame and its ancestors. Implement `warmTarget(address: H160)` to record the address in the current frame. A child commit merges its additions into the parent. Revert and discard drop the child's additions and preserve prior parent entries. Before Berlin, a direct lookup reports cold and warming has no effect ([#139]).
- **Removed the public `ExecutionState.init()`.** The type now tracks only persistent storage-slot accesses for `SLOAD` and `SSTORE`, keyed by both account and slot. The interpreter creates this state internally. External callers that constructed it for account tracking should keep the address journal in their handler. There is no public replacement constructor ([#139]).

### Fixed
- **Account-access gas across frames.** From Berlin, `BALANCE`, `EXTCODESIZE`, `EXTCODEHASH` and `EXTCODECOPY` query the handler before charging. A cold address is recorded before the 2600-gas access charge. An already warm address costs 100 gas, including when its entry is inherited. Copy and memory-expansion costs still apply to `EXTCODECOPY`. On earlier forks, active opcodes use their existing fixed prices. With `Executor` as the handler, a delegate warmed in the parent during EIP-7702 code selection is therefore warm on its first access in the prepared frame ([#139]).

### Changed
- **Explicit machine configuration.** Both internal `Machine` initialization paths now require a hard fork and either a memory instance or a memory limit. This removes the implicit Prague selection from `HardFork.latest()` and the internal no-argument `Memory` initializer. The executor's default memory limit is still `Int.max` ([#139]).

### Tests
- **Gas and rollback.** A Prague regression test runs the same `EXTCODEHASH` against the same address in two prepared frames. It checks the same hash and charges 100 gas after delegation warmed the address, versus 2600 when it is cold. Other tests cover inherited warmth across commit, revert and discard, and a zero-length `EXTCODECOPY` that pays only the inherited warm access charge ([#139]).
- **Address and slot selection.** Tests cover the four account-access opcodes with the executing account, caller, coinbase and a precompile address under explicitly cold and warm journals. They also check that `EXTCODECOPY` reads the account's stored code when it differs from the running bytecode, and that storage-slot warmth distinguishes both the address and the key ([#139]).

## [0.8.2] - 2026-12-04

The hard fork selected for a transaction now governs both its access journal and every call frame prepared by `Executor`. This patch release includes a source-breaking change for clients that construct frame metadata directly.

### Breaking Changes
- **Removed `MemoryState.Metadata.init(gasometer:isStatic:depth:accessed:)`.** Create root metadata with `init(gasometer:hardFork:)`. The root starts nonstatic with no depth. To seed its journal, use `accessAddress(_:)`, `accessStorage(address:key:)` and, for cached delegation targets, `addAuthority(authority:address:)` before passing the metadata to `MemoryState(metadata:backend:)`. Use `spitChild(gasLimit:isStatic:)` for child metadata or `enter(gasLimit:isStatic:)` to open a child on a live state. External callers can no longer inject an arbitrary depth or journal at initialization ([#137]).

### Changed
- **Fork inheritance.** Root metadata stores the selected `HardFork`, children inherit it, and the internal executor initializer now reads it from the supplied state. Each frame has no access journal before Berlin and starts with an empty local journal from Berlin onward. Metadata equality now distinguishes forks even when the gas and journal contents match. `HardFork` also conforms to `Sendable` ([#137]).
- **Metadata commits.** `swallowCommit(from:)` merges access records only when both frames have journals. A parent without a journal keeps it absent even if passed separately constructed child metadata with a journal. The parent still receives the child's remaining gas and refund ([#137]).
- **Path-based CI.** Swift checks are selected from the full push or PR diff. Documentation-only changes skip builds. Interpreter changes select the default Keccak backend across three tracing configurations. Crypto and shared primitive changes exercise both backends. Unknown paths or an unavailable diff select all checks. The macOS matrix builds debug and release, caches debug builds, checks for a nonempty successful debug test run and validates Swift source records before uploading LCOV. Strict lint runs once when selected, and `Verify CI results` checks the selected jobs. The README documents the check selection and the `Interpreter` module name for the `EVM` product ([#136], [#137]).

### Tests
- **Fork and journal consistency.** Tests cover executor and descendant fork selection from Frontier through Osaka, the Istanbul/Berlin journal boundary, unequal metadata on forks with identical journals, and direct commits between metadata values with and without journals in both directions ([#137]).
- **Keccak and Linux integration.** The opt-in one-GiB vector has its own `Keccak256OneGiBSpec`. When selected, CI builds a release test bundle without tracing for each Keccak backend and requires the named vector to pass. A Linux consumer builds all three public library products in debug and release, then runs the debug executable to check the empty Keccak digest and the `STOP` opcode value ([#136], [#137]).

## [0.8.1] - 2026-12-02

`Executor` can now prepare a top-level message call to a non-precompile address from an initialized transaction state. Preparation returns an unstarted frame to the caller, which owns the frame and must close its substate. The new API is internal. Transaction execution and finalization remain outside this release.

### Added
- **Call preparation.** `Executor.callInner` reserves the lesser of the requested gas and the parent's remaining budget, without a 63/64 cap or value-transfer stipend. It selects code in the parent, opens a child substate, touches the context's target address, checks depth, then applies the supplied transfer. From Prague, code selection follows one EIP-7702 delegation and warms the delegate in the parent. The frame keeps the original code address as its tag, and the transfer credits its specified recipient ([#134]).
- **Frame handoff and rollback.** Success returns `Capture.Trap` with a `TaggedRuntime`, including for empty code or a zero gas budget. Child depth 1024 is allowed. A deeper child or insufficient funds returns `Capture.Exit` with `CallTooDeep` or `OutOfFund` and empty output. Both failures revert the child and return its reserved gas exactly once. Account touches in the child roll back, while a delegate warmed in the parent stays warm ([#134]).

### Changed
- **Runtime initialization.** The internal `Runtime` initializer now passes an explicit hard fork and memory limit to `Machine`. Each prepared call gets fresh `ExecutionState`, the reserved gas, the supplied calldata and context, and the executor as its handler. The machine starts at program counter zero with an empty stack ([#134]).
- **CodeRabbit summaries.** The repository configuration now requests the heading `## Summary by CodeRabbit` after a single horizontal rule, with optional sections nested below it. Updates reuse the existing separator ([#134]).

### Tests
- **Call preparation across forks.** Tests cover exact gas reservation and restoration, separate code, context and transfer addresses, zero-value and self-transfers, both sides of the depth limit, and retry after insufficient funds. Delegation cases check that pre-Prague frames receive the original designation and that, from Prague, delegate warmth survives rollback while the recipient's balance is restored ([#134]).
- **Runtime ownership and limits.** Tests verify that releasing the caller's frame releases the runtime, retries get independent machine state, and the selected fork reaches the machine on every supported fork. A memory-limit test accepts a resize to the configured limit and rejects one byte beyond it ([#134]).

## [0.8.0] - 2026-12-01

`Executor` now implements `InterpreterHandler`, so a `Machine` can read accounts and apply opcode effects through the executor's active `MemoryState`. This release changes public storage and log callbacks. Custom handlers and backends need the updates listed under **Breaking Changes**. The executor initializer remains internal, and this release adds no public transaction execution entry point.

### Breaking Changes
- **`Backend.originalStorage(address:index:)` and `MemoryState.originalStorage(address:index:)` now return `H256` instead of `H256?`.** Return the slot's value at transaction entry, including zero for an absent slot. An immutable entry snapshot can use its regular storage lookup. A backend that tracks writes must retain the original value so `SSTORE` can price a later write or refund correctly. Callers can remove optional unwrapping. An explicit storage reset in the active substate or an ancestor still supplies zero ([#132]).
- **`InterpreterHandler.tload(address:index:)` now returns `U256` instead of `Result<U256, Machine.ExitError>`.** Return the full transient word, or zero for an unset slot. Remove the switch over success and failure at call sites ([#132]).
- **`InterpreterHandler.setStorage(address:index:value:)`, `tstore(address:index:value:)` and `log(address:topics:data:)` now return `Void` instead of `Result<Void, Machine.ExitError>`.** Record the write or append the event in the active substate and remove result handling at call sites. Hosts that used a storage or log callback to halt execution via `.failure` must move that decision outside the callback ([#132]).

### Added
- **State-backed opcode handler.** The same executor follows the active substate across entry, commit and revert. It reads balances, account code, current and original storage, and the static flag from `MemoryState`, and forwards transaction and block queries, including blob hashes and fees. A child commit merges storage writes and logs into its parent. A revert restores the parent's values and drops the child's logs ([#132]).
- **Fork-aware account existence and code hashes.** `Backend.exists(address:)` reports raw presence, including a present empty account. The executor counts any present account before Spurious Dragon and excludes EIP-161 empty accounts from that fork onward. `Executor.codeHash(address:)` reads the account's own hash first, including the hash of an EIP-7702 designation. Only `KECCAK_EMPTY` needs an existence check. On forks supporting `EXTCODEHASH` (Constantinople onward), absent and empty accounts yield zero, while an account with empty code and a nonzero balance or nonce yields `KECCAK_EMPTY` ([#132]).

### Changed
- **Opcode validation and gas.** `Machine` checks operands, applicable fork and static restrictions, and gas before a storage write or log append. `SSTORE` records its refund after the write. `TLOAD` and `TSTORE` require Cancun, and `TSTORE` rejects a static frame. Direct executor calls to `tload` and `tstore` access the transient journal on any fork. The executor's pre-opcode hook leaves charging to `Machine.gas` ([#132]).
- **Documentation and review tooling.** The README lists configured forks from Frontier through Osaka, marks Amsterdam as pending, and identifies the CALL and CREATE families and SELFDESTRUCT as outstanding. CodeRabbit's PR summary instructions were revised and automatic reviews and incremental re-reviews were disabled ([#132]).

### Tests
- **Executor integration.** Opcode tests now use the production handler for code hashes, storage and logs. They cover local and inherited account state, delegation hashes, original versus current slot values, full-width transient words, static-write rejection, child commit and rollback, and environment reads charged only to the machine ([#132]).
- **Fork and gas boundaries.** Regression tests check fork predicates, `EXP` pricing at Spurious Dragon, first and repeated `BALANCE` access, and `EXTCODECOPY` failures at the access, copy and memory-expansion stages. Storage tests check refunds when restoring a dirty slot and that an out-of-gas cold clear stays halted. Other tests cover refund-cap rounding at London and reservation of the full remaining top-level gas budget ([#132]).

## [0.7.4] - 2026-11-29

This release fixes a crash when parsing malformed Unicode input with `fromString(hex:)` on `U128`, `U256`, `U512` and `I256`. The parser now measures input length in UTF-8 bytes.

### Changed
- **Integer hex parsing.** After stripping an optional `0x` or `0X` byte prefix, the parser checks the UTF-8 byte count before decoding any digits. Inputs over the type's limit (32 bytes for `U128`, 64 for `U256` and `I256`, 128 for `U512`) return `InvalidStringLength` even if they contain invalid characters. ASCII hex digits are decoded directly from bytes. An odd number of digits still implies a leading zero, and empty or prefix-only input still yields zero ([#130]).

### Fixed
- **Unicode error reporting.** A leading combining mark can join the padding zero into a single Swift character. The parser now returns `InvalidHexCharacter` with the offending text for such inputs within the byte limit. It also recognizes either prefix when a combining mark immediately follows the `x` or `X` ([#130]).

### Tests
- **Invalid input and length boundaries.** Regression tests check the exact error text for combining marks, a zero-width joiner and a variation selector on all four integer types. Additional `U128` cases check the error pair for a misplaced sign and distinguish invalid input at the 32-byte limit from a length error at 33 bytes using `é`, CRLF and a combining mark directly after either prefix ([#130]).

## [0.7.3] - 2026-11-28

This release adds an internal helper to select bytecode for top-level calls under EIP-7702 and fixes stale delegation targets after account code changes. Public API signatures are unchanged. Call execution remains unimplemented in `Executor`.

### Added
- **`Executor.authorityCode(codeAddress:)`** returns the account's own bytecode before Prague. From Prague onward, an exact 23-byte designation (`0xef0100` followed by a 20-byte address) causes the executor to warm the delegate in the current substate before reading its code. Resolution stops after one hop, even for self-delegation or a delegate whose code is another designation. Ordinary code, empty code and malformed designations pass through unchanged ([#128]).

### Fixed
- **Stale delegation targets after `setCode`.** `MemoryState.getAuthorityTargetRecursive(authority:)` now checks a cached target against the nearest visible code override. If the targets differ, `getAuthorityTarget(authority:)` resolves the replacement code, returning the new delegate or `nil` for ordinary or empty code. A child commit preserves the replacement. Reverting or discarding the child restores the parent's resolution ([#128]).

### Tests
- **Fork boundary and code selection.** Tests cover every supported fork, malformed designations, delegation chains, self-delegation and empty delegate code. They check the exact backend reads, that the delegate is warm before its code is read, and that code selection preserves gas. Encoding and decoding tests use an explicit 20-byte sequence to check address byte order ([#128]).
- **Delegation cache and substate exits.** Tests cover repeated lookups with and without an access journal, inherited targets after a touch, and competing code writes in nested substates. Replacing a designation with another delegate, ordinary code or empty code is checked in the root and across child commit, revert and discard ([#128]).

## [0.7.2] - 2026-11-27

This release caches backend bytecode and code hashes for the lifetime of a transaction's root `MemoryState`, reuses those reads when checking code presence and account emptiness, and expands regression tests for account boundaries and nested substates. Public method signatures are unchanged, but hosts must observe the backend snapshot lifetime described in **Breaking Changes**. Call preparation and execution remain unimplemented.

### Breaking Changes
- **Backend snapshot lifetime:** the backend must provide a stable snapshot for the lifetime of a root `MemoryState`. Repeated bytecode and code-hash lookups now reuse the first backend response instead of reading it again, including after a substate reverts or is discarded. Apply transaction changes through the current `MemoryState` and create a new root for each new backend snapshot; mutating the backend behind a live root can leave cached code and hashes stale. Both public root initializers create an independent cache ([#123]).

### Changed
- **Transaction-scoped code cache:** `MemoryState.code(address:)` and `codeHash(address:)` load and cache their backend fields independently and on demand, including empty bytecode and `KECCAK_EMPTY`. Reading a hash does not load or hash bytecode, and reading bytecode does not request its hash. Parent and child substates share the backend cache across commit, revert and discard; local and ancestor code overrides take precedence and continue to follow the substate journal. Cache reads do not touch accounts, make an absent account exist or warm addresses ([#123]).
- **Code presence and emptiness:** `hasCode(address:)` and `isEmpty(address:)` reuse local code hashes and previously cached bytecode or hashes before falling back to `Backend.hasCode(address:)`. Known nonempty code settles emptiness without a basic-account read; otherwise balance and nonce are checked before querying backend code presence. Neither check loads bytecode or requests a hash itself. The `Backend.codeHash(address:)` contract now explicitly warns that an absent account must return `KECCAK_EMPTY`, never `H256.ZERO`: cached hashes remain raw, and the `EXTCODEHASH` empty-account rule must still use the current balance and nonce ([#123]).

### Tests
- **Code caching and `EXTCODEHASH`:** independent lazy reads and cached empty results on every hard fork; backend reads shared across nested substates while local code overrides commit or roll back; fresh snapshots through both root initializers; code presence and emptiness from cached bytecode or hashes for touched and untouched accounts without redundant backend queries; and three `EXTCODEHASH` reads observing zero, `KECCAK_EMPTY` after a child receives funds, and zero again after revert, with only one backend hash read and no bytecode read ([#123]).
- **Account and primitive boundaries:** withdrawing an entire balance and transferring it to an already funded recipient on every hard fork; incrementing a nonce from `UInt64.max - 1` to `UInt64.max`, then returning the concrete `MaxNonce` error while preserving balance and backend state; and `H160.isZero` and `H256.isZero` returning false when each individual limb is the only nonzero limb. These changes add or strengthen tests without changing production behavior ([#124]).
- **Substate exits:** exact remaining gas, refunds, warm addresses, warm storage slots and deletion markers for commit, revert and discard on every hard fork. Commit returns unused child gas and merges its refund and journal entries; revert returns unused gas without child refunds or journal entries; discard returns neither child gas nor child changes. Metadata tests also check merging a negative child refund and preserving parent access records on revert. These tests exercise existing exit behavior rather than introduce new exit semantics ([#125]).
- **Ancestor lookups:** balances and created/deleted flags through an untouched intermediate parent on every hard fork; inherited warm addresses and exact storage slots from Berlin; transient storage inherited through an empty parent and after an unrelated parent-slot write from Cancun; cached delegation inherited without backend code reads from Prague; and nearest-value lookup followed by an inner commit and outer revert, restoring balances, transient storage, delegation, warm records and account flags. These are regression tests for existing recursive lookup and rollback behavior ([#126]).

## [0.7.1] - 2026-11-16

This release adds an internal gas-reservation helper for future top-level call preparation. It caps the requested execution budget at the remaining gas and deducts the reserved amount, preventing the same gas from being allocated twice. Public APIs are unchanged; call preparation and execution are not yet connected to this helper.

### Added
- **`MemoryState.Metadata.calcGasLimitAndRecord(targetGas:)`:** returns `min(targetGas, gasometer.remaining)` and charges that amount to the current gasometer, leaving the returned budget available to initialize a child's gasometer. A zero request or an empty gasometer returns zero without changing the remaining gas, and consecutive reservations draw only from what the previous reservation left. The helper applies neither the EIP-150 63/64 cap nor the value-transfer stipend, since it reserves gas for a top-level call. It preserves the gas limit, signed refund counter, memory gas, static flag, depth and access journal, works identically on every hard fork, and does not open a substate, read the backend or change opcode pricing ([#121]).

### Tests
- **Gas reservation:** zero requests and empty budgets; requests below, equal to and above the remaining gas; `UInt64.max` reserved in full; a 100000 request capped at a 79000 budget; consecutive requests of 30 and 90 from 100 reserving 30 and 70; reservation after gas has already been spent, preserving the original limit, positive and negative refunds, nonzero memory gas, static flag, depth and a populated access journal; and identical results on every supported hard fork, with the journal preserved when present and left absent before Berlin ([#121]).

## [0.7.0] - 2026-11-13

This release starts the Executor's transition from a published no-op stub to a state owner for message calls over `MemoryState`. It removes the old public initializer and empty execution method and contains source-breaking API changes; see **Breaking Changes**. Call preparation and execution are not implemented in this release.

### Breaking Changes
- **`Executor.init(state: ExecutionState)` removed:** the replacement `init(state: MemoryState, hardFork: HardFork, memoryLimit: Int = Int.max)` is internal. `Executor` remains a public type, but external clients can no longer construct it through the old initializer; this release provides no replacement public executor entry point. The `ExecutionState` type itself is unchanged ([#119]).
- **`Executor.execute()` removed:** the method previously returned without executing any instructions. Code that called the stub must remove that call; no running or transaction API replaces it in this release ([#119]).

### Changed
- **Executor state and configuration:** `Executor` retains the supplied `MemoryState` by identity through a constant reference, stores an explicit `HardFork` and a memory limit defaulting to `Int.max`, and defines the internal call-depth constant `callStackLimit = 1024`. The previous `ExecutionState` property and stored runtime-machine stack are removed. Initialization does not open a substate, read the backend, change gas or accounts, or create or run a machine. The caller must keep the selected fork consistent with the state's metadata, whose access journal exists from Berlin; this stage does not validate that agreement. The stored limits are the foundation for future call handling, rather than an implemented call-depth or memory check in Executor ([#119]).

### Tests
- **Executor initialization:** the exact supplied `MemoryState` is retained with no parent, accounts, gas, depth or backend-read changes; every supported hard fork is stored explicitly without substituting `HardFork.latest()`; explicit memory limits 0, 1 MiB and `Int.max` are preserved; the default is `Int.max` on every fork and matches `Memory().limit`; the call-depth constant is 1024; and executors over the same state share its identity while different states remain distinct. These checks replace the example that merely constructed the old stub and called its empty `execute()` ([#119]).

## [0.6.21] - 2026-11-11

This release adds the `MCOPY` opcode, which copies bytes between memory ranges with overlap-safe semantics. `Backend` and `InterpreterHandler` are unchanged.

### Added
- **`MCOPY` opcode (0x5E, EIP-5656):** active from Cancun; takes the destination offset, source offset and size from the top three stack words and copies `size` bytes within the machine's memory as if the source were read before any destination bytes were written, including overlapping ranges in either direction. It costs `VERYLOW` (3) gas plus 3 gas per copied 32-byte word, rounded up, and memory expansion to cover both ranges. Newly expanded source bytes read as zero, and even identical nonempty ranges expand memory and pay the expansion cost. A zero size ignores both full-width offsets and does not expand memory, but still costs 3 gas. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked. Stack underflow fails before gas is charged; an unrepresentable size or nonempty offset fails with `OutOfGas` before any charge, while range overflow, unrepresentable memory gas and insufficient expansion gas fail after the copy cost is charged. Memory limits fail with `OutOfGas` after expansion gas is charged, and host allocation failure ends with `.Fatal(.ReadMemory)`. All failures preserve operands and memory; a successful copy consumes only the three operands and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#117]).

### Tests
- **`MCOPY`:** snapshot-based expected bytes, exact copy and expansion gas and final memory size on every hard fork from Cancun for sources and destinations 0, 1, 31, 32, 63 and 96 and sizes 0, 1, 8, 31, 32, 33 and 65, covering both overlap directions, identical ranges and zero-filled expansion; `HardForkNotActive` on every earlier fork with zero to three operands before stack or gas checks; all stack underflows before charging; empty copies with offsets zero, `Int.max` and the maximum word at budgets of 2 and 3 gas; quadratic expansion for an identical range charged only once, observed by a following `MSIZE`; unpaid copy and expansion gas without changing bytes, consuming operands or resuming execution; unrepresentable operands, high-limb offsets, overflowing source and destination ranges and unrepresentable memory gas before allocation; rounded memory limits for both ranges, including an identical range; a static copy consuming only three operands from a full stack; allocation failures with empty and existing memory on supported allocator-test platforms; and tracing of destination, source, size, copied bytes and both gas charges ([#117]).

## [0.6.20] - 2026-11-09

This release adds the `SSTORE` opcode, which writes the executing account's persistent storage through two new `InterpreterHandler` requirements, with hard-fork pricing, signed refund deltas and storage-slot warming shared with `SLOAD`. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler.originalStorage(address:index:) -> H256` requirement:** conformers must return the slot's value at the start of the transaction, unchanged by subsequent writes, or zero for an absent slot. `SSTORE` reads it from Istanbul onward to price writes and calculate refunds; returning the current value after a write does not satisfy the contract. The existing `MemoryState.originalStorage(address:index:)` lookup returns an optional, so an adapter must supply the correct transaction-original value for the nonoptional handler requirement; `Backend` is unchanged ([#115]).
- **New `InterpreterHandler.setStorage(address:index:value:) -> Result<Void, Machine.ExitError>` requirement:** conformers must write the value to the current substate and leave storage unchanged on failure. An implementation over `MemoryState` uses the existing `setStorage(address:key:value:)`. A handler failure ends the machine with the supplied error after gas is charged, without consuming either operand or recording a refund ([#115]).

### Added
- **`SSTORE` opcode (0x55):** available from Frontier; takes the top stack word as a big-endian storage key and the word below it as the value and writes them through `InterpreterHandler.setStorage(address:index:value:)` for `context.targetAddress`. Stack underflow fails before static, gas or storage checks. A static write, including an unchanged value, fails with `WriteInStaticContext` before gas is charged, storage is read or the slot is warmed. From Istanbul, a remaining gas budget of 2300 or less fails with `OutOfGas` before reads or warming, even if the write itself would cost less. From Berlin, slot warmth is tracked in `ExecutionState` and shared with `SLOAD`, independently of account warmth; after the sentry check, a cold slot is warmed before the original and current values are read and the write cost is charged. If that charge fails, operands, storage and refunds are preserved, but the slot remains warm. A successful write consumes both operands and records its signed refund delta without changing memory. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#115]).
- **Storage write pricing and refunds:** before Istanbul, including the project's `Constantinople` case, a zero-to-nonzero write costs 20000 gas and every other write costs 5000, with a 15000 refund for clearing a nonzero value. From Istanbul, pricing compares the transaction-original, current and new values: unchanged and dirty-slot writes cost 800 gas, a clean zero-to-nonzero write costs 20000 and a clean nonzero change costs 5000. From Berlin, the warm read price is 100, the clean nonzero reset price is 2900, and a cold slot adds 2100. From London, the clearing refund falls from 15000 to 4800. Refund calculation reverses earlier clearing refunds and credits restoring the original value; the frame's refund counter may be negative, and these deltas precede the existing transaction refund cap ([#115]).

### Tests
- **`SSTORE`:** two-write sequences on every hard fork with exact gas, signed refunds, original-value lookup and slot warming; full-width key and value bytes in big-endian order written only to the target account; stack underflow before static, gas or storage checks; static rejection even for an unchanged value at zero and sufficient gas; Istanbul sentry boundaries at 0, 2299, 2300 and 2301 gas for cold and warm slots; one gas below the write cost without writing or granting a clearing refund; a concrete handler failure after charging without changing storage, refunding, consuming operands or resuming execution; a negative frame refund when restoring a slot cleared by a parent, with inherited warmth; slot warming shared with `SLOAD` in both instruction orders; only two operands consumed from a full stack; repeated writes through `MemoryState` followed by `SLOAD`, preserving the transaction original and backend value; and tracing of both operands, the write cost and clearing refund. `TestHandler` records original reads and writes independently of current storage reads ([#115]).
- **Gas accounting:** `GasCost.sstoreCost` and `sstoreRefund` check 15 original/current/new transitions, both cold and warm, on every hard fork across the legacy, Istanbul, Berlin and London pricing eras, including clearing, restoring, unchanged and dirty slots and negative refund deltas. `Gas.recordRefund` tests assert traps on signed-counter overflow and underflow ([#115]).

## [0.6.19] - 2026-11-08

This release adds the `SLOAD` opcode, which reads the executing account's persistent storage through a new `InterpreterHandler.storage(address:index:)` requirement, with hard-fork pricing and storage-slot warming from Berlin. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `storage(address:index:) -> H256`, which returns the current persistent storage value for the given account and full-width key, or zero for an unset slot, including in static calls. An implementation over `MemoryState` delegates to the existing `storage(address:index:)`, which reads local and parent overlays before falling back to the backend; `Backend` is unchanged ([#113]).

### Added
- **`SLOAD` opcode (0x54):** available from Frontier; replaces the top stack word, used as a big-endian storage key, with the value returned by `InterpreterHandler.storage(address:index:)` for `context.targetAddress`. It costs 50 gas before Tangerine, 200 from Tangerine until Istanbul, 800 from Istanbul until Berlin, and from Berlin 2100 for a cold slot or 100 for a warm one. Slot warmth is tracked by the full account-and-key pair in `ExecutionState`, independently of account warmth, and inherited from parent states. From Berlin the slot is marked warm before gas is charged, including when the instruction fails with `OutOfGas`; insufficient gas preserves the key without reading storage. Stack underflow fails before gas, warming or handler access. Each successful read queries the current value without caching it, does not change memory or refunds and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#113]).

### Tests
- **`SLOAD`:** exact cold and warm gas, full-width keys and values on every hard fork for zero, one, `UInt64.max`, each limb boundary, the highest bit, an asymmetric byte pattern and the maximum word; byte order and the target account distinguished from its caller; zero for an unset slot and static reads on every fork; stack underflow before gas, warming or storage reads; zero gas and one gas below each cold and warm cost, with the key and refunds preserved, no handler access and the slot warmed from Berlin even on failure; repeated reads charged as warm while observing a changed handler value; account warmth, other keys and other accounts kept independent; parent slot warmth inherited without inserting it into the child; the top word replaced on a full stack; `MemoryState` local and parent overlays, including zero, read before falling back to the backend; and tracing of the key, loaded value and cold gas cost. `TestHandler` serves persistent values and records `storage(address:index:)` requests ([#113]).
- **Storage pricing and access journal:** `GasCost.sloadCost` checks both cold and warm prices on every hard fork across the Tangerine, Istanbul and Berlin boundaries. `ExecutionState` tests cover full account-and-key tracking independently of account warmth, skipped and repeated warming, recursive parent lookup and child records isolated from parents and siblings ([#113]).

## [0.6.18] - 2026-11-07

This release adds the `TSTORE` opcode, which writes the executing account's transient storage through a new `InterpreterHandler.tstore(address:index:value:)` requirement. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `tstore(address:index:value:) -> Result<Void, Machine.ExitError>`, which writes a word to the current transaction's transient storage for the given account and full-width key and leaves the storage unchanged on failure. An implementation over `MemoryState` passes the value converted to `H256` to the existing `setTStorage(address:key:value:)`; `Backend` is unchanged. A handler failure ends the machine with the supplied error after gas is charged, leaving both operands on the stack ([#111]).

### Added
- **`TSTORE` opcode (0x5D, EIP-1153):** active from Cancun; takes the top stack word as a big-endian storage key and the word below it as the value and writes them through `InterpreterHandler.tstore(address:index:value:)` for `context.targetAddress`, for a fixed 100 gas (`WARM_STORAGE_READ_COST`), as specified by EIP-1153 and EELS. Every write costs the same, including zero and unchanged values, with no cold-access surcharge, no refunds and no EIP-2200 sentry, so it succeeds with 2300 gas or less left; it does not warm accounts or storage slots, access persistent storage or change memory. Earlier forks fail with `HardForkNotActive` before the stack, static context or gas is checked and without querying the handler, and stack underflow fails before the static context or gas is checked. In a static call the opcode fails with `WriteInStaticContext` before gas is charged and without querying the handler; EELS charges the 100 gas before raising the same error, and both are exceptional halts. Insufficient gas leaves both operands on the stack without querying the handler. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#111]).

### Tests
- **`TSTORE`:** exact gas and the address, key and value passed to the handler on every hard fork from Cancun for every combination of zero, one, `UInt64.max`, each limb boundary, the highest bit, an asymmetric byte pattern and the maximum word as key and value; `HardForkNotActive` on every hard fork before Cancun in a static call with zero to two operands, without charging gas or querying the handler; all key bytes taken in big-endian order and only the target account written; stack underflow before the static context or gas is checked, in ordinary and static calls; `WriteInStaticContext` on every active fork at four gas budgets, including zero and unchanged values, without charging gas, querying the handler or changing the slot; insufficient gas without consuming operands, querying the handler or changing refunds; writes with 2299, 2300 and 2301 gas left and exactly 100 gas charged at the largest gas limits; two operands consumed from a full stack; overwritten and cleared slots for cold and warm accounts and slots without changing refunds, memory, memory gas or access sets; a concrete handler error propagated after charging without consuming operands, changing the slot or resuming execution; `MemoryState` slots stored, overwritten, cleared and read back by `TLOAD` without touching persistent storage or accounts; a write inside a substate that ends with `STOP`, `REVERT` or `INVALID`, kept by `exitCommit` and dropped by `exitRevert` and `exitDiscard` as a following `TLOAD` observes; and tracing of the key, value and gas. `TestHandler` stores transient values and records `tstore(address:index:value:)` requests ([#111]).

## [0.6.17] - 2026-11-04

This release adds the `TLOAD` opcode, which reads the executing account's transient storage through a new `InterpreterHandler.tload(address:index:)` requirement. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `tload(address:index:) -> Result<U256, Machine.ExitError>`, which reads a word from the current transaction's transient storage for the given account and full-width key, returning zero for an unset slot, including in static calls. An implementation over `MemoryState` converts the result of the existing `getTStorage(address:key:)` from `H256` to `U256`; `Backend` is unchanged. A handler failure ends the machine with the supplied error after gas is charged, leaving the key on the stack ([#109]).

### Added
- **`TLOAD` opcode (0x5C, EIP-1153):** active from Cancun; replaces the top stack word, used as a big-endian storage key, with the transient value returned by `InterpreterHandler.tload(address:index:)` for `context.targetAddress`, for a fixed 100 gas (`WARM_STORAGE_READ_COST`). Reads have no cold-access surcharge or warm-access discount and do not warm accounts or storage slots, access persistent storage, change memory or refunds, or modify the transient value. The opcode is available in static calls. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked and without querying the handler. Stack underflow fails before gas is charged, and insufficient gas leaves the key on the stack without querying the handler. Previously no handler was registered and the opcode executed as `InvalidOpcode`.

### Tests
- **`TLOAD`:** exact gas and full-width keys and values on every hard fork from Cancun for zero, one, `UInt64.max`, each limb boundary, the highest bit, an asymmetric byte pattern and the maximum word; `HardForkNotActive` on every hard fork before Cancun with an empty and a one-item stack, before gas or handler access; all key bytes passed in big-endian order and storage read for the target rather than the caller; zero for an unset slot without reading another account or key; stack underflow and insufficient gas before handler access, with the key and refunds preserved; the top word replaced on a full stack; static reads for exactly 100 gas on every active fork; repeated reads at the same cost for cold and warm accounts and slots, with an out-of-gas stop before the third handler query and unchanged memory, refunds and access sets; a concrete handler error propagated after charging without consuming the key or resuming execution; existing `MemoryState` transient storage read independently of persistent storage without touching accounts; and tracing of the key, loaded value and gas. `TestHandler` serves transient values and records `tload(address:index:)` requests ([#109]).

## [0.6.16] - 2026-11-03

This release adds the `RETURNDATACOPY` opcode, which copies a range of the output of the most recent child call into memory. `Backend` and `InterpreterHandler` are unchanged.

### Added
- **`RETURNDATACOPY` opcode (0x3E, EIP-211):** active from Byzantium; copies `size` bytes of the machine's return-data buffer, starting at the source offset, into memory at the destination offset for `VERYLOW` (3) gas plus 3 gas per copied 32-byte word and memory expansion, as specified by the Yellow Paper and EELS. Unlike `CALLDATACOPY` and `CODECOPY`, it never zero-fills: a source range that ends past the buffer, including an empty range that starts past its end and a source offset that does not fit in `Int`, ends the machine with `OutOfOffset` after the copy and memory costs are charged, as EELS raises `OutOfBoundsRead` after charging gas. A zero size ignores the destination offset and does not expand memory. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked. Stack underflow fails before gas is charged, a size or a nonempty destination offset that does not fit in `Int` fails with `OutOfGas` before any gas is charged, and the operands stay on the stack on every failure, as for the other memory opcodes. The opcode does not touch refunds, the frame's own output range or the buffer and is available in static calls. Nothing fills the buffer until `CALL` and `CREATE` exist, so in ordinary execution only an empty copy from offset zero succeeds and any nonempty copy fails with `OutOfOffset`. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#107]).

### Tests
- **`RETURNDATACOPY`:** the copied bytes, memory size and exact copy and memory gas for sizes 1, 31, 32, 33 and 65 at destinations 0, 1, 31 and 32 on every hard fork from Byzantium, with the buffer and its bookkeeping fields untouched; `HardForkNotActive` on every hard fork before Byzantium with zero to three operands, without charging gas; stack underflow before gas is charged; empty copies from every source offset through the end of the buffer with destinations zero, `Int.max` and the maximum word, without expanding memory; `OutOfOffset` for ranges past the end, empty reads past the end, source offsets at and beyond `Int.max`, words that differ only in a higher limb and the maximum word, with the copy cost charged and memory and operands preserved; a nonempty read from an empty buffer after memory is charged and expanded; a copy ending exactly at the end of the buffer without changing the surrounding bytes, refunds, the frame's output range or the size read by a following `RETURNDATASIZE`; quadratic expansion charged once across two copies from a replaced buffer; insufficient copy or memory gas, unrepresentable sizes and destinations, overflowing memory ranges and unrepresentable memory gas without consuming operands; unpaid memory reported before an invalid source range; only the three operands consumed on a full stack; the memory limit and allocation failures; a static call; and tracing of the operands, copied byte and gas. The spec supplies the buffer through the internal `returnData` field until child calls exist ([#107]).

## [0.6.15] - 2026-11-02

This release adds the `RETURNDATASIZE` opcode, which reads the size of the output of the most recent child call. `Backend` and `InterpreterHandler` are unchanged.

### Added
- **`RETURNDATASIZE` opcode (0x3D, EIP-211):** active from Byzantium; pushes the byte count of the machine's return-data buffer, the complete output of the most recent child call regardless of the range the caller asked to copy, for `BASE` (2) gas, as specified by the Yellow Paper and EELS. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked. A full stack fails with `StackOverflow` before gas is charged, and the opcode does not touch memory, refunds or the frame's own output range and is available in static calls. Nothing fills the buffer until `CALL` and `CREATE` exist, so ordinary execution pushes zero; the EIP-211 buffer lifecycle, cleared by every call-like opcode and then set to the callee's output or revert data, belongs to the future executor. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#105]).

### Tests
- **`RETURNDATASIZE`:** an empty buffer in both machine initializers; the byte count for buffer sizes from zero to 65536 around the byte and word boundaries on every hard fork from Byzantium, with the buffer and its bookkeeping fields untouched; `HardForkNotActive` on every hard fork before Byzantium at four gas budgets with an empty and a full stack, without charging gas; insufficient gas and stack overflow before gas is charged, with the buffer preserved; the last free stack slot; a replaced and then cleared buffer read between steps without caching its size; buffers local to each machine; the cost charged for every read with an out-of-gas stop on the second; the count distinguished from `CALLDATASIZE`, `CODESIZE`, `MSIZE` and the frame's output range with unchanged memory and refunds; a static call; and tracing of the pushed count and gas. The spec supplies the buffer through the internal `returnData` field until child calls exist ([#105]).

## [0.6.14] - 2026-11-01

This release adds the `BLOBBASEFEE` opcode, which reads the block's base fee per blob gas through a new `InterpreterHandler.blobBaseFee()` requirement, and a `U256` initializer from `U128`. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `blobBaseFee()`, which returns the base fee per blob gas of the current block in wei as a `U128`, derived from the header's excess blob gas as EIP-4844 specifies, or `nil` for a chain without a blob market, which `BLOBBASEFEE` reads as zero; it is constant for the whole block. An implementation over `MemoryState` delegates to the existing `Backend.blobGasPrice()`; `Backend` is unchanged ([#103]).

### Added
- **`BLOBBASEFEE` opcode (0x4A, EIP-7516):** active from Cancun; pushes the base fee per blob gas returned by `InterpreterHandler.blobBaseFee()`, zero-extended to a word, or zero when the handler returns `nil`, for `BASE` (2) gas, as specified by EIP-7516 and EELS. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked and without querying the handler. A full stack fails with `StackOverflow` before gas is charged, insufficient gas fails without querying the handler, and the opcode does not touch memory and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#103]).
- **`U256.init(from: U128)`:** zero-extends a 128-bit value to an EVM word by placing its two limbs in the low half of the word ([#103]).

### Tests
- **`BLOBBASEFEE`:** exact gas and the pushed value on every hard fork from Cancun for `nil`, zero, one, 7, `UInt64.max`, 2^64, 2^127, `U128.MAX` and a limb pattern that detects a swapped or dropped limb; `HardForkNotActive` on every hard fork before Cancun at four gas budgets with an empty and a full stack, without charging gas or querying the handler; the EIP-7516 example (`BLOBBASEFEE`, `STOP` with a fee of 7); insufficient gas without charging gas or querying the handler; stack overflow before gas or handler access; the last free stack slot; the fee independent of `BASEFEE`, the transaction gas price and the changing execution gas, with the other handler requests counted; a subsequent out-of-gas instruction stopping before the handler is queried again; unchanged memory and refunds; a static call; and tracing of the pushed value and gas. `TestHandler` records `blobBaseFee()` requests ([#103]).
- **`U256.init(from: U128)`:** the limb array `[low, high, 0, 0]` for zero, one, a full low limb, 2^64, 2^127, `U128.MAX` and an asymmetric limb pattern ([#103]).

## [0.6.13] - 2026-10-30

This release adds the `BLOBHASH` opcode, which reads the versioned hashes of the transaction's blobs through a new `InterpreterHandler.getBlobHash(index:)` requirement. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `getBlobHash(index:)`, which returns the versioned hash at `index` of the transaction's blob list as a `U256` in big-endian order, or `nil` for an index outside the list, including every index of a transaction without blobs. An implementation over `MemoryState` delegates to the existing `Backend.getBlobHash(index:)`; `Backend` is unchanged ([#101]).

### Added
- **`BLOBHASH` opcode (0x49, EIP-4844):** active from Cancun; pops an index and pushes the versioned hash returned by `InterpreterHandler.getBlobHash(index:)` for that position in the transaction's blob list, or zero when the handler returns `nil`, for `VERYLOW` (3) gas, as specified by EIP-4844 and EELS. An index that does not fit in `UInt` is passed to the handler as `UInt.max`, which lies outside any blob list, so the result matches the full 256-bit comparison of EELS. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked and without querying the handler. Stack underflow fails before gas is charged, insufficient gas fails without consuming the index or querying the handler, and the opcode does not touch memory and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#101]).

### Tests
- **`BLOBHASH`:** exact gas, the pushed hash and the index passed to the handler on every hard fork from Cancun for both hashes of a two-blob transaction, the two indexes just past the list, `Int.max`, `Int.max + 1`, `UInt.max`, words that differ only in a higher limb and the maximum word; `HardForkNotActive` on every hard fork before Cancun at four gas budgets with an empty and a one-item stack, without charging gas or querying the handler; zero for a transaction without blobs on every active fork; handler words pushed without hashing or masking; all nine hashes of a Prague transaction and zero past its end; stack underflow and insufficient gas before gas is charged or the handler is queried, with the index left on the stack; the top word replaced on a full stack; three gas for each of two reads, with an out-of-gas stop before the second read reaches the handler; unchanged memory and refunds; a static call; and tracing of the consumed index, pushed hash and gas. `TestHandler` serves hashes from a list and records `getBlobHash(index:)` requests ([#101]).

## [0.6.12] - 2026-10-29

This release adds the `BASEFEE` opcode, which reads the block base fee per gas through a new `InterpreterHandler.blockBaseFeePerGas()` requirement, and corrects a README test command. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `blockBaseFeePerGas()`, which returns the base fee per gas of the current block header in wei as a `U256`; it is constant for the whole block and independent of the transaction gas price. An implementation over `MemoryState` delegates to the existing `Backend.blockBaseFeePerGas()`; `Backend` is unchanged ([#99]).

### Added
- **`BASEFEE` opcode (0x48, EIP-3198):** active from London; pushes the block base fee per gas returned by `InterpreterHandler.blockBaseFeePerGas()` for `BASE` (2) gas, as specified by the Yellow Paper and EELS. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked and without querying the handler. A full stack fails with `StackOverflow` before gas is charged, insufficient gas fails without querying the handler, and the opcode does not touch memory and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#99]).

### Changed
- **Documentation:** the README's test commands show `Tests/cli-test-runner`, which prints only the failed expectations with their file, line, example, expected and actual values, in place of a `Scripts/coverage.sh` that never existed in the repository ([#99]).

### Tests
- **`BASEFEE`:** exact gas and the pushed value on every hard fork from London for zero, one, 7, 10 gwei, `UInt64.max`, each limb boundary and the maximum word; `HardForkNotActive` on every hard fork before London at four gas budgets with an empty and a full stack, without charging gas or querying the handler; the EIP-3198 example (`BASEFEE`, `STOP` with a base fee of 7) at its exact gas; insufficient gas without charging gas or querying the handler; stack overflow before gas or handler access; the last free stack slot; the base fee independent of the transaction gas price and the changing execution gas; a subsequent out-of-gas instruction stopping before the handler is queried again; unchanged memory and refunds; a static call; and tracing of the pushed value and gas. `TestHandler` records `blockBaseFeePerGas()` requests ([#99]).

## [0.6.11] - 2026-10-28

This release adds the `BLOCKHASH` opcode, which reads the hashes of the previous 256 blocks through a new `InterpreterHandler.blockHash(number:)` requirement, and makes `Backend.blockHash(number:)` optional so that a missing hash aborts execution instead of being invented. Custom `Backend` and `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **`Backend.blockHash(number:)` returns `H256?`:** a conformer returns the canonical hash of block `number`, or `nil` when the environment has none; `BLOCKHASH` asks only for the 256 blocks before the current one, where a missing hash aborts execution. `MemoryState.blockHash(number:)` forwards the optional unchanged ([#97]).
- **New `InterpreterHandler` requirement:** conformers must implement `blockHash(number:)`, which returns the canonical hash of a block within the previous 256 blocks as an `H256` in big-endian order, or `nil` when the environment has none. An implementation over `MemoryState` delegates to `Backend.blockHash(number:)` ([#97]).
- **New `Machine.ExitFatal.UnknownBlockHash` case:** exhaustive `switch` statements over `ExitFatal` must handle it; like `ReadMemory`, it means the enclosing execution must abort ([#97]).

### Added
- **`BLOCKHASH` opcode (0x40):** pops a block number and pushes the hash returned by `InterpreterHandler.blockHash(number:)` when that number is below the current block number returned by `InterpreterHandler.blockNumber()` and at most 256 blocks before it; any other number, including the current and later blocks, pushes zero without asking for a hash, as specified by the Yellow Paper and EELS (EIP-2935 does not widen this window). It costs `BLOCKHASH` (20) gas in every hard fork from Frontier, charged after the stack check and before the handler is queried, compares the full 256-bit number and does not underflow at genesis. A `nil` hash for an eligible block ends the machine with `ExitFatal.UnknownBlockHash` rather than pushing zero. The opcode does not touch memory or refunds, is available in static calls and has no warm-access discount. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#97]).

### Tests
- **`BLOCKHASH`:** the 256-block window at the exact gas budget on every hard fork for requested numbers at and around both edges, beyond the window, `UInt64.max`, the maximum word and words that differ only in a higher limb; the absolute number passed to the handler for each of the 256 ancestors; genesis and the first 257 blocks; full-width comparisons across every limb boundary and near the maximum word; a zero hash returned by the handler; the fatal exit for an eligible block without a hash at distances 1 and 256, with the number consumed, gas charged and no resumption after a hash is supplied later; zero for the current, later and far older blocks without a hash query; stack underflow and insufficient gas before gas is charged or the handler is queried; the top word of a full stack; the same cost for repeated reads, including an out-of-gas stop between them; unchanged memory and refunds; a static call; and tracing of the consumed number, pushed hash and gas. `TestHandler` serves hashes from a table and records `blockHash(number:)` requests; `MockBackend.blockHash(number:)` returns `nil` except for block zero, and the `MemoryState` spec asserts the `nil` passthrough ([#97]).

## [0.6.10] - 2026-10-25

This release adds the `PREVRANDAO` opcode, which executes as `DIFFICULTY` before Paris and reads the block difficulty and the beacon-chain randomness through two new `InterpreterHandler` requirements, and moves the Keccak 1 GiB check into the regular CI. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirements:** conformers must implement `blockDifficulty()`, which returns the difficulty of the current block header as a `U256`, and `blockRandomness()`, which returns the header's RANDAO mix (`prevRandao`, the former `mixHash`) as an `H256` in big-endian order and may be `nil` only before Paris; both are constant for the whole block. An implementation over `MemoryState` delegates to the existing `Backend.blockDifficulty()` and `Backend.blockRandomness()`; `Backend` is unchanged ([#95]).

### Added
- **`PREVRANDAO` opcode (0x44, EIP-4399):** before Paris it is `DIFFICULTY` and pushes the block difficulty returned by `InterpreterHandler.blockDifficulty()`; from Paris it pushes the 32 bytes returned by `InterpreterHandler.blockRandomness()` as a big-endian word, as specified by the Yellow Paper and EELS. It costs `BASE` (2) gas in every hard fork from Frontier and queries the handler once, only for the active branch. A full stack fails with `StackOverflow` before gas is charged, insufficient gas fails without querying the handler, and the opcode does not touch memory and is available in static calls. From Paris a `nil` randomness violates the handler contract and traps with a precondition failure rather than falling back to the difficulty. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#95]).

### Tests
- **`PREVRANDAO`:** exact gas and the pushed value for zero, one, `UInt64.max`, each limb boundary and the maximum word, as the difficulty on every hard fork before Paris with and without randomness supplied and as the randomness from Paris onward; all 32 randomness bytes read as a big-endian word; the precondition message for missing randomness on every hard fork from Paris; insufficient gas without charging gas or querying the handler; stack overflow before gas or handler access; the last free stack slot; the value independent of the changing execution gas; a subsequent out-of-gas instruction stopping before the handler is queried again; unchanged memory and refunds; a static call; and tracing of the pushed value and gas. `TestHandler` records `blockDifficulty()` and `blockRandomness()` requests ([#95]).
- **Keccak-256 known-answer recipe:** ordinary runs parse the `ExtremelyLongMsgKAT_256` fixture and assert its repetition count, message and digest, so the recipe reader is verified without the opt-in one-GiB hash ([#95]).

### CI/Build
- **Keccak 1 GiB job in the regular CI:** the release-mode `Keccak256Spec` run with the one-GiB `ExtremelyLongMsgKAT_256` vector moved from the manual **Keccak 1 GiB** workflow into a separate `keccak` job of the **Swift** workflow, so it runs for both backends on every push and pull request to `master` instead of through `workflow_dispatch` before a release. The job's steps are unchanged: a release build of the tests with `-enable-testing`, `xcrun xctest` on `Keccak256Spec` with `EVM_KECCAK_EXTREMELY_LONG_KAT=1`, and a failure unless that example actually ran.
- **Documentation:** the README and the opt-in comment in `Keccak256Spec` describe the CI job instead of the manual workflow.

## [0.6.9] - 2026-10-24

This release adds the `NUMBER` opcode, which reads the block number through a new `InterpreterHandler.blockNumber()` requirement. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `blockNumber()`, which returns the number of the current block header as a `U256`; it is constant for the whole block. An implementation over `MemoryState` delegates to the existing `Backend.blockNumber()`; `Backend` is unchanged ([#93]).

### Added
- **`NUMBER` opcode (0x43):** pushes the block number returned by `InterpreterHandler.blockNumber()` for `BASE` (2) gas in every hard fork from Frontier, as specified by the Yellow Paper and EELS. A full stack fails with `StackOverflow` before gas is charged, insufficient gas fails without querying the handler, and the opcode does not touch memory and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#93]).

### Tests
- **`NUMBER`:** exact gas and the pushed value on every hard fork for zero, one, a realistic block number, 2^31, 2^32, `UInt64.max`, each limb boundary and the maximum word; insufficient gas without charging gas or querying the handler; stack overflow before gas or handler access; the last free stack slot; the block number independent of the changing execution gas; a subsequent out-of-gas instruction stopping before the handler is queried again; unchanged memory and refunds; a static call; and tracing of the pushed value and gas. `TestHandler` records `blockNumber()` requests ([#93]).

## [0.6.8] - 2026-10-23

This release adds the `TIMESTAMP` opcode, which reads the block timestamp through a new `InterpreterHandler.blockTimestamp()` requirement, and refreshes the README. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `blockTimestamp()`, which returns the current block header's Unix timestamp in seconds as a `U256`; it is constant for the whole block. An implementation over `MemoryState` delegates to the existing `Backend.blockTimestamp()`; `Backend` is unchanged ([#91]).

### Added
- **`TIMESTAMP` opcode (0x42):** pushes the block timestamp returned by `InterpreterHandler.blockTimestamp()` for `BASE` (2) gas in every hard fork from Frontier, as specified by the Yellow Paper and EELS. A full stack fails with `StackOverflow` before gas is charged, insufficient gas fails without querying the handler, and the opcode does not touch memory and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#91]).

### Changed
- **Documentation:** the README states compliance with the Ethereum Execution Layer Specifications (EELS) next to the Yellow Paper, describes the `PrimitiveTypes` design (inline limb storage without heap allocation, EVM wrapping and signed semantics, the shared `BigUInt` core with Knuth division, portability and the test corpus) in place of an inaccurate note about native `UInt128`, lists the runtime as in progress, and uses a new logo ([#91]).

### Tests
- **`TIMESTAMP`:** exact gas and the pushed value on every hard fork for zero, one, a realistic timestamp, 2^31, 2^32, `UInt64.max`, each limb boundary and the maximum word; insufficient gas without charging gas or querying the handler; stack overflow before gas or handler access; the last free stack slot; the timestamp independent of the changing execution gas; a subsequent out-of-gas instruction stopping before the handler is queried again; unchanged memory and refunds; a static call; and tracing of the pushed value and gas. `TestHandler` records `blockTimestamp()` requests ([#91]).

## [0.6.7] - 2026-10-22

This release adds the `GASLIMIT` opcode, which reads the block gas limit through a new `InterpreterHandler.blockGasLimit()` requirement. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `blockGasLimit()`, which returns the gas limit of the current block header as a `U256`; it is constant for the whole block and independent of the gas remaining in the transaction. An implementation over `MemoryState` delegates to the existing `Backend.blockGasLimit()`; `Backend` is unchanged ([#89]).

### Added
- **`GASLIMIT` opcode (0x45):** pushes the block gas limit returned by `InterpreterHandler.blockGasLimit()` for `BASE` (2) gas in every hard fork from Frontier, as specified by the Yellow Paper and EELS. A full stack fails with `StackOverflow` before gas is charged, insufficient gas fails without querying the handler, and the opcode does not touch memory and is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#89]).

### Tests
- **`GASLIMIT`:** exact gas and the pushed value on every hard fork for zero, one, a 30M limit, each limb boundary and the maximum word; insufficient gas without charging gas or querying the handler; stack overflow before gas or handler access; the last free stack slot; the block limit independent of the changing execution gas; a subsequent out-of-gas instruction stopping before the handler is queried again; unchanged memory and refunds; a static call; and tracing of the pushed value and gas. `TestHandler` records `blockGasLimit()` requests ([#89]).

## [0.6.6] - 2026-10-20

This release adds the `EXTCODEHASH` opcode and makes the code hash part of account state: `Backend` supplies it for stored accounts, and `StateAccount` keeps it with code set during execution, so code is hashed once when it is set and an emptiness check asks the backend for neither code nor its hash. Custom `InterpreterHandler` and `Backend` conformers, and code that assigns `StateAccount.code`, need source changes; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `codeHash(address:)`, which returns the `EXTCODEHASH` result (EIP-1052): zero for an absent or EIP-161 empty account, otherwise the Keccak-256 hash of the account's own code, including an EIP-7702 delegation indicator, without following the delegation. An implementation over `MemoryState` should read `codeHash(address:)` first and consult `basic(address:)` only when the hash is `KECCAK_EMPTY`, so a contract costs one backend read ([#87]).
- **New `Backend` requirements:** conformers must implement `codeHash(address:)` and `hasCode(address:)`. `codeHash(address:)` returns the Keccak-256 hash of `code(address:)`, or `KECCAK_EMPTY` for empty code and absent accounts, from stored or cached data rather than by hashing code on every call. `hasCode(address:)` reports whether that hash differs from `KECCAK_EMPTY` and must be answered from the account record or the code key without loading or hashing code. A trie or witness backend answers both from the account leaf ([#87]).
- **`StateAccount.code` is read-only:** its setter is private; set code through `setCode(_:)`, which keeps it paired with `codeHash` ([#87]).

### Added
- **`EXTCODEHASH` opcode (0x3F, EIP-1052):** pushes the result of `InterpreterHandler.codeHash(address:)`; the address is the low 160 bits of the operand. The account access costs 400 gas from Constantinople, 700 from Istanbul (EIP-1884) until Berlin, and 2600 cold or 100 warm from Berlin (EIP-2929), as specified by the Yellow Paper and EELS. From Berlin the opcode warms the address before charging, as EELS does; it never warms a delegate, and for an EIP-7702 delegated account it pushes the hash of the 23-byte delegation indicator. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked. The opcode requests only the hash, never the code, does not touch memory, and on `OutOfGas` leaves the operand on the stack without requesting the hash. It is available in static calls. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#87]).
- **Code hash in account state:** `StateAccount.codeHash` holds the Keccak-256 hash of `code`, or `nil` without code. `StateAccount.setCode(_:)` replaces both and gives empty code `KECCAK_EMPTY` without hashing; `init(basic:code:reset:)` hashes non-nil code the same way. `MemoryState.codeHash(address:)` and `MemoryState.hasCode(address:)` answer from code set in the substate chain and otherwise from the backend ([#87]).

### Changed
- **Setting code computes its hash:** `MemoryState.setCode(address:code:)` hashes nonempty code once and stores the hash with it; reads, and substates that copy an inherited account, reuse the stored hash. The extra field grows `MemoryLayout<StateAccount>.stride` from 56 to 88 bytes on 64-bit platforms ([#87]).
- **`MemoryState.isEmpty(address:)` asks the backend for neither code nor its hash:** balance and nonce come from the substate chain or, for an account unknown to it, from `Backend.basic(address:)`. Only when both are zero does it decide by the hash of code set in the substate chain, or else by `Backend.hasCode(address:)`. Previously, for zero balance and nonce without code set in the substate chain, it loaded the code with `Backend.code(address:)`. Results are unchanged when `hasCode(address:)` agrees with `code(address:)`. An emptiness check therefore needs no code bytes, which a stateless witness may omit, and never makes a backend without stored hashes hash code ([#87]).

### Tests
- **`EXTCODEHASH`:** exact gas and the pushed hash on every active hard fork for cold and warm addresses with zero, `KECCAK_EMPTY`, a contract hash and the maximum word; `HardForkNotActive` before Constantinople with an empty or one-item stack, without charging gas, requesting a hash or warming; stack underflow before gas or account access; insufficient gas on every active hard fork without consuming the operand, charging gas, requesting a hash or reading code; a full stack with unchanged memory and memory gas; each of the 96 high address bits ignored for lookup and warming; warming shared with `EXTCODESIZE`, `EXTCODECOPY`, `BALANCE` and a repeated `EXTCODEHASH` in both orders; absent, empty, funded, nonce-only and code accounts through `MemoryState` with one backend hash request, a `basic` request only for codeless accounts, and no code loads or journaled reads; the EIP-7702 indicator's hash in a static call without accessing the delegate; and tracing of the operand, hash and gas ([#87]).
- **`GasCost.extCodeHashCost`:** cold and warm prices for every active hard fork ([#87]).
- **`StateAccount`:** the initializer's hash against `cast keccak` reference digests, no hash for unknown code, `KECCAK_EMPTY` for empty code, and code replaced together with its hash ([#87]).
- **`MemoryState` code hashes:** a contract's backend hash served without loading code or journaling reads; emptiness decided from balance and nonce before `hasCode` is requested, and from code set in the transaction even when the backend disagrees; `hasCode` answered from the local hash, asking the backend only for accounts without local code; hashes of code set and then emptied in the transaction taking precedence over a stale backend hash; hashes inherited and restored after commit, revert and discard; and absence restored after a reverted creation. `MockBackend` records `basic`, `code`, `codeHash` and `hasCode` requests, the existing emptiness example for known and unknown accounts asserts that `hasCode` is requested instead of code or its hash, and `TestHandler` records `codeHash(address:)` requests ([#87]).

## [0.6.5] - 2026-10-15

This release adds the `EXTCODESIZE` opcode, which shares its account access pricing with `EXTCODECOPY`. It reads code through the `InterpreterHandler.code(address:)` requirement introduced in 0.6.4, so existing conformers need no source changes.

### Added
- **`EXTCODESIZE` opcode (0x3B):** pushes the byte length of an account's own code as returned by `InterpreterHandler.code(address:)`, so an absent account or empty code yields 0; the address is the low 160 bits of the operand. The account access costs 20 gas before Tangerine Whistle, 700 from Tangerine Whistle until Berlin, and 2600 cold or 100 warm from Berlin (EIP-2929), as specified by the Yellow Paper and EELS. From Berlin the opcode warms the address before charging, as EELS does; it never warms a delegate, and for an EIP-7702 delegated account it returns 23, the length of the delegation indicator. It reads the account's stored code rather than the executing initialization code, does not touch memory, and on `OutOfGas` leaves the operand on the stack without reading code. The opcode is available in static calls and in every hard fork. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#85]).

### Changed
- **Shared account access pricing:** `EXTCODECOPY` takes its account access cost from `GasCost.extCodeAccessCost(hardFork:isCold:)`, which also prices `EXTCODESIZE`. Gas costs and results are unchanged ([#85]).

### Tests
- **`EXTCODESIZE`:** exact access gas on every hard fork for cold and warm addresses and code sizes up to 24576 bytes; stack underflow before gas or code access; insufficient gas on every hard fork without consuming the operand, charging gas or reading code; a full stack; absent accounts and empty code; each of the 96 high address bits ignored for lookup and warming; cold then warm repeated queries; warming shared with `BALANCE` and `EXTCODECOPY` in both orders; account code rather than the executing initialization code; unchanged memory and memory gas; the EIP-7702 indicator in a static call without warming the delegate; and tracing of the operand, result and gas ([#85]).
- **`GasCost.extCodeAccessCost`:** cold and warm prices for every hard fork, with a check that the price table covers all of them ([#85]).
- **One spec per opcode:** the `EXTCODECOPY` examples move from the `CODECOPY` spec to `ExtCodeCopyTests.swift` without changes to their assertions, the `EXTCODESIZE` examples live in `ExtCodeSizeTests.swift`, and the nested `StaticHandler` becomes a shared test handler in `MachineTestsUtil.swift` ([#85]).

## [0.6.4] - 2026-10-12

This release adds the `EXTCODECOPY` opcode and aligns every memory-accessing opcode on one evaluation order: read the operands, validate them, charge the opcode cost, charge memory expansion, and only then consume the stack. Custom `InterpreterHandler` conformers need a source change; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirement:** conformers must implement `code(address:)`, which returns the account's own code, including an EIP-7702 delegation indicator, or an empty array for an absent account ([#83]).

### Added
- **`EXTCODECOPY` opcode (0x3C):** copies an account's code into memory, zero-filling bytes past the end of the code; the address is the low 160 bits of the operand. The account access costs 20 gas before Tangerine Whistle, 700 from Tangerine Whistle until Berlin, and 2600 cold or 100 warm from Berlin (EIP-2929), plus 3 gas per copied 32-byte word and memory expansion, as specified by the Yellow Paper and EELS. From Berlin the opcode warms the address before charging, but never a delegate, and it copies an EIP-7702 delegation indicator itself. A zero size ignores both offsets and does not expand memory but still charges the access cost and, from Berlin, warms the address. The opcode is available in static calls and in every hard fork ([#83]).

### Changed
- **Memory opcodes consume operands only after charging:** `MLOAD`, `MSTORE`, `MSTORE8`, `KECCAK256`, `CODECOPY`, `CALLDATACOPY`, `EXTCODECOPY`, `LOG0`–`LOG4`, `RETURN` and `REVERT` read their operands without popping, convert the size and, for a nonempty range, the memory offset to `Int` before charging the opcode cost, then charge memory expansion, and consume the operands once both charges succeed. Results of successful execution and the error on failure are unchanged. After an `OutOfGas` exit the machine now keeps the operands on the stack, where `MLOAD`, `MSTORE`, `MSTORE8`, `RETURN` and `REVERT` previously had popped them, and an offset or size that does not fit in `Int` fails before any gas is charged, where the opcode cost was previously charged first. EELS pops the operands first and charges the opcode, copy and memory costs as one sum, with the same execution results ([#83]).

### Tests
- **`EXTCODECOPY`:** exact access, copy and memory gas on every hard fork for cold and warm addresses; stack underflow before gas or account access; zero size with oversized offsets; address masking; slice copies and zero-fill at every source, destination and size boundary; absent and empty accounts; quadratic expansion of already allocated memory; warming shared with `BALANCE`, repeated copies and a parent's warm set; insufficient gas, unrepresentable operands and overflowing memory gas without consuming operands or reading code; the memory limit and allocation failures; the EIP-7702 indicator in a static call; and tracing of all four operands ([#83]).
- **`GasCost.extCodeCopyCost`:** hard-fork pricing with word rounding, the maximum representable size, and the negative-size trap message ([#83]).
- **Evaluation order:** expectations for `MLOAD`, `MSTORE`, `MSTORE8`, `KECCAK256`, `CODECOPY`, `CALLDATACOPY`, `LOG0`, `RETURN`, `REVERT` and the allocation-failure machine test now assert preserved operands and no charge for unrepresentable operands; `TestHandler` records `code(address:)` requests ([#83]).

### CI/Build
- **Dependencies:** `Package.resolved` moves CryptoSwift from 1.9.0 to 1.10.0 and the transitive swift-argument-parser from 1.7.0 to 1.8.2 ([#83]).

## [0.6.3] - 2026-10-10

This release adds the Osaka `CLZ` opcode, moves Keccak-256 into a new `EVMCrypto` module with a trait-selected native implementation, introduces SwiftPM package traits, and hardens interpreter memory, gas, machine-state and tracing behavior. It requires Swift tools 6.1 and contains source-breaking changes; see **Breaking Changes**.

### Breaking Changes
- **Swift tools 6.1:** the manifest declares `swift-tools-version: 6.1` for package traits, so Swift 6.0 toolchains can no longer resolve the package ([#80]).
- **`Opcode.CLZ`:** the new case breaks exhaustive `switch` statements over `Opcode` that have no `default` ([#80]).
- **`Memory.ceil32(_:)` and `Memory.numWords(_:)`:** `ceil32(_:)` returns `Int?` and yields `nil` when rounding up overflows `Int`, instead of saturating to a capacity smaller than the requested end. Both functions trap on negative input, and `numWords(_:)` is exact up to `Int.max` instead of undercounting by one word near it ([#80]).

### Added
- **`CLZ` opcode (0x1E, EIP-7939):** active from Osaka; pushes the number of leading zero bits of the top stack item, 256 for zero, for `LOW` (5) gas. Earlier forks fail with `HardForkNotActive` before the stack or gas is checked ([#80]).
- **`EVMCrypto` module and product:** `Keccak256.hash(_:)` computes the EVM Keccak-256 digest (`0x01` padding, not SHA3-256) of an `UnsafeRawBufferPointer`. The buffer needs no alignment, may be empty with a `nil` base address, and is neither modified nor retained. CryptoSwift is the default backend; the `TinyKeccak` trait selects a native Keccak-f[1600] sponge that keeps its state in temporary storage without per-hash heap allocations. `Interpreter` uses `EVMCrypto` and no longer depends on CryptoSwift directly ([#80]).
- **Package traits:** `TinyKeccak`, `Tracing`, `TraceCallTrace`, `TraceGasCalculation`, `TraceStackInOut`, `TraceHideUnchanged`, `TraceHideMemory`, `TraceHideStack`, `TraceHideStorage`, `TraceStorageHexValue` and `TraceOpcodeHexValue` map to the existing compiler defines, and every `Trace...` trait also enables `Tracing`. The default trait set is empty, so the default build is unchanged, and legacy `-Xswiftc -D...` options still work ([#80]).
- **`U256.leadingZeroBitCount`:** counts leading zero bits on the stored limbs and returns 256 for zero ([#80]).

### Changed
- **Memory limit bounds allocation:** `Memory` checks the whole-word capacity against its limit before calling the allocator, for reads as well as writes, so memory never grows past the limit; a limit that is not a multiple of 32 is rounded down. An opcode whose expansion exceeds the limit ends with `OutOfGas` after charging the expansion and without allocating. Previously opcode expansion allocated without checking the limit, and only a following write reported a `MemoryOperation` limit error. With the default limit of `Int.max`, gas runs out long before the limit ([#80]).
- **Allocation failure is fatal:** when the host allocator fails after the gas and limit checks, a memory-expanding opcode ends with `.Fatal(.ReadMemory)` instead of `OutOfGas`, so a host failure is no longer reported as an ordinary EVM error. An embedding executor must abort the enclosing execution on a fatal exit ([#80]).
- **In-place memory access:** opcodes expand and charge a range first and then read or write it through precondition-checked accessors. `MSTORE` and `MSTORE8` write into the expanded range, `CODECOPY` and `CALLDATACOPY` copy with zero-fill, and `KECCAK256` passes the range to `Keccak256.hash` without copying it through `Memory.get`; only the CryptoSwift backend still copies it internally. The checked `set`, `copy` and `copyData` methods keep their own limit validation. Results of successful operations are unchanged ([#80]).
- **Allocation-free opcodes:** `SIGNEXTEND`, `BYTE`, `MSTORE8`, `ORIGIN`, `COINBASE` and the `EXP` gas calculation work on stored fields instead of building `BYTES` arrays. Results are unchanged ([#80]).
- **Shared instruction table:** opcode dispatch uses a static, immutable table of `@Sendable` functions shared by all machines, so creating a `Machine` no longer rebuilds 256 entries ([#80]).
- **Exact memory gas:** `GasCost.memoryGas(numWords:)` evaluates `3 * N + floor(N * N / 512)` with a full-width square and reports overflow only when the total does not fit in `UInt64`. It previously reported overflow from 2^32 words, as soon as `N * N` exceeded 64 bits, although the cost still fit. Both thresholds lie far beyond the gas an Ethereum block can pay, so results are unchanged for such budgets; only a machine given more than about 3.6 × 10^16 gas can now pay for 2^32 words or more instead of failing with `OutOfGas` ([#80]).
- **Documented contracts:** `Keccak256.hash(_:)` documents its buffer contract, `Memory` documents its two access tiers, `ExitFatal.ReadMemory` documents allocation failure, and the arithmetic handler comments state that a stack underflow or gas failure sets an error exit ([#80]).

### Fixed
- **Terminal machine state:** `step()` does nothing once the machine has exited, and `evalLoop()` preserves an existing exit reason. Previously `step()` executed the instruction at the program counter again, and `evalLoop()` reset the status to `.Continue`, so a second call re-ran the instruction that had exited and could replace the exit reason ([#80]).
- **Trace data:** each entry stores a snapshot of memory instead of a reference to the machine's live memory, which made every entry show the final memory. `afterEval` keeps the program counter of the executed opcode instead of the advanced one, and a new step discards the previous `afterEval`. With `TRACE_STACK_INOUT`, entries record stack inputs and outputs when `Trace.Config.stackInOut` is set, and the stack journal is cleared around each instruction so values pushed by the caller are not attributed to it ([#80]).

### Tests
- **Keccak-256 KAT corpus:** `EVMCryptoTests` checks every byte-aligned entry of the Keccak team's `ShortMsgKAT_256` (lengths 0–255) and `LongMsgKAT_256` (256–4288 bytes) at eight buffer alignments, all 100 `MonteCarlo_256` checkpoints, an empty buffer with a `nil` base address, and vectors published by tiny-keccak, alloy-primitives (including EIP-191) and CryptoSwift (including one million bytes). Under `TinyKeccak`, seeded messages are also compared with CryptoSwift. Fixtures keep the original format and record the source archive and its SHA-256; the one-GiB `ExtremelyLongMsgKAT_256` recipe runs only when `EVM_KECCAK_EXTREMELY_LONG_KAT=1` is set ([#80]).
- **`CLZ`:** activation in every fork before stack and gas checks, every leading-bit position and zero, exact gas, and a full stack ([#80]).
- **Memory:** rounded-capacity limits for every memory-expanding opcode, the last allocated byte against the next word, empty ranges with a zero limit, rejection before the allocator for limits and rounding overflow, in-place reads and writes at unaligned offsets, zero-filled copies, accessor precondition messages, and exact `ceil32`/`numWords` near `Int.max` ([#80]).
- **Allocation failures:** `MLOAD`, `MSTORE` and `LOG` end with `.Fatal(.ReadMemory)` on a failed `malloc` or `realloc` without changing memory or emitting logs, the fatal exit survives later `step()` and `evalLoop()` calls, and limit and gas failures never reach the allocator ([#80]).
- **Gas:** `memoryGas` against independently computed values around 2^32 words and at the true overflow boundary, and an `MLOAD` that needs 2^32 words failing before allocation ([#80]).
- **Machine state and tracing:** every exit reason and all observable state survive repeated `step()` and `evalLoop()` calls; tracing records historical memory, the executed program counter, gas and per-instruction stack changes, honors hiding and stack-journal settings, maps traits to the default configuration, and renders output ([#80]).
- **Opcodes and primitives:** `MSTORE8` stores only the low byte, `KECCAK256` hashes memory ranges with exact gas, and `U256.leadingZeroBitCount` is checked at all 256 bit positions with sparse and dense lower bits ([#80]).

### CI/Build
- **Trait matrix:** CI builds, lints and tests six configurations, CryptoSwift and `TinyKeccak` each without tracing, with `Tracing` and with every `Trace...` trait, and uploads coverage for each configuration under its own name ([#80]).
- **Manual Keccak workflow:** the **Keccak 1 GiB** workflow runs only through `workflow_dispatch`. It builds the tests in release, runs `Keccak256Spec` with the one-GiB vector for both backends, and fails unless that example actually ran ([#80]).
- **Documentation:** the README describes `EVMCrypto`, the package traits, the Swift 6.1 requirement, the manual workflow, and that the full test suite requires a debug build ([#80]).

## [0.6.2] - 2026-10-08

This release implements `LOG0`–`LOG4`, enforces hard-fork activation for `SHL`, `SHR`, `SAR` and `PUSH0`, reports oversized memory operands and jump destinations with the same errors as EELS, and fixes `MemoryState` reads and storage resets across nested substates. Custom `InterpreterHandler` conformers and code that matches `Machine.ExitError` cases need source changes; see **Breaking Changes**.

### Breaking Changes
- **New `InterpreterHandler` requirements:** conformers must implement `isStatic()`, which reports whether the current call forbids state changes, and `log(address:topics:data:)`, which appends a log to the current substate and must leave the logs unchanged when it returns a failure ([#78]).
- **`Machine.ExitError` cases:** `WriteInStaticContext` was added for state changes attempted in a static call ([#78]), and `IntOverflow` was removed ([#79]). Exhaustive `switch` statements over this `@frozen` enum must handle the new case; code that matched `IntOverflow` should match `OutOfGas` for memory operands or `InvalidJump` for jump destinations instead (see **Changed**).

### Added
- **`LOG0`–`LOG4` opcodes (0xA0–0xA4):** pass the executing contract's address, 0–4 topics as big-endian `H256` values in EVM order, and a copy of the memory range to `InterpreterHandler.log(address:topics:data:)`. Gas is `375 + 8 * size + 375 * topics` plus memory expansion, as specified by the Yellow Paper and EELS; a cost that does not fit in `UInt64` fails with `OutOfGas`. An empty range ignores the offset and does not expand memory. A static call fails with `WriteInStaticContext`, and a handler failure ends execution with the returned error ([#78]).

### Changed
- **Oversized memory operands fail with `OutOfGas`:** offsets and sizes that do not fit in `Int` for `MLOAD`, `MSTORE`, `MSTORE8`, `KECCAK256`, `CODECOPY`, `CALLDATACOPY`, `RETURN` and `REVERT` end execution with `OutOfGas`, because the memory expansion they require cannot be paid for; this matches EELS and revm. They previously ended with `IntOverflow` ([#79]).
- **Oversized jump destinations fail with `InvalidJump`:** `JUMP`, and `JUMPI` with a nonzero condition, treat a destination that does not fit in `Int` like any other invalid destination. They previously ended with `IntOverflow`. A `JUMPI` with a zero condition still ignores its destination ([#79]).

### Fixed
- **Hard-fork activation:** `SHL`, `SHR` and `SAR` (EIP-145) require Constantinople and `PUSH0` (EIP-3855) requires Shanghai. On earlier forks they fail with `HardForkNotActive` before the stack or gas is checked, as `REVERT` already does before Byzantium; previously they executed in every fork ([#79]).
- **Empty `RETURN` and `REVERT` output:** a zero length ignores the offset, as in EELS, and produces an empty return range without touching memory. Previously the offset was converted first, so an offset that did not fit in `Int` failed with `IntOverflow` ([#79]).
- **`MemoryState` reads:** `basic(address:)`, `code(address:)` and `storage(address:index:)` return the value known to the substate chain or the backend's value without recording it in the current substate. Previously a read cached the backend value like a write, which made it part of the substate and merged it into the parent on commit ([#79]).
- **Storage reset across commits:** committing a child substate keeps a storage reset made by an enclosing state. Previously a child that touched the account committed a copy with the reset flag cleared, replacing the parent's account, so later reads of untouched slots could return pre-reset backend values ([#79]).
- **Original storage after a reset:** `originalStorage(address:index:)` returns zero when the account's storage was reset in the current or any enclosing substate, instead of always returning the backend value ([#79]).
- **Stepping a new machine:** `step()` on a machine that has not started now starts it. Previously the status stayed `.NotStarted`, the program counter did not advance, and the next step executed the same instruction again ([#79]).

### Tests
- **`LOG0`–`LOG4`:** for every topic count, emitted address, data and topic order; empty data without inspecting the offset or expanding memory; exact memory expansion including the quadratic term; unaligned zero-padded slices; insufficient base, data and memory gas; missing arguments checked before consuming stack or gas; static calls; handler failures; a full stack; and availability in every hard fork. Further cases cover unrepresentable operands, gas overflow before allocation, allocation failures, event order and data snapshots, no double charge after `MSTORE`, refunds that cannot pay for logs, substate log retention through commit, revert and discard, and tracing. `GasCost.logCost` is checked at the last representable cost and on overflow ([#78]).
- **Fork activation:** `SHL`, `SHR`, `SAR` and `PUSH0` in every supported fork, with activation checked before stack and gas requirements, and `REVERT` activation at Byzantium before its stack check ([#79]).
- **Error classification:** oversized memory operands report `OutOfGas` across opcodes, copies from oversized source offsets are zero-filled, zero-length `CODECOPY` and `CALLDATACOPY` accept any offset, and oversized jump destinations fail only when the jump is taken ([#79]).
- **`RETURN` and `REVERT`:** empty output for every offset, including a `PUSH32` offset with the highest bit set, and exact nonempty slices across a word boundary ([#79]).
- **Stepping:** stepping a new machine executes each instruction once and matches `evalLoop`, preserves immediate exits and specific errors, starts before invoking the handler, and keeps instruction-controlled program-counter changes ([#79]).
- **`MemoryState`:** reads of existing and absent accounts stay out of the journal across committed substates, and zero or empty overrides are preserved. Reset cases cover a parent reset surviving a touched child's commit on every fork, post-reset writes through nested commits, parent writes cleared only by the child's own reset, restoration after a reverted or discarded inner reset, and zero original storage after local and ancestor resets ([#79]).

## [0.6.1] - 2026-10-03

### Added
- **`GAS` opcode (0x5A):** pushes the gas remaining after the instruction's own `BASE` cost of 2, as specified by the Yellow Paper and the EELS `gas_left` instruction. The handler lives in `SystemInstructions`. Previously no handler was registered and the opcode executed as `InvalidOpcode` ([#76]).

### Tests
- **`GAS` behavior:** remaining gas after the instruction cost, exact-limit and `OutOfGas` cases, full 64-bit values, per-step updates across a sequence, inclusion of prior opcode and memory-expansion costs, exclusion of refunds, the stack-overflow check before charging, and availability in every hard fork ([#76]).

## [0.6.0] - 2026-09-30

`PrimitiveTypes` now stores every value inline in fixed machine-word fields and implements only the arithmetic the EVM needs on each concrete type. This release contains source-breaking API changes; see **Breaking Changes** for migration notes. It also fixes wrong `DIV`, `MOD`, `SDIV`, `SMOD`, `ADDMOD` and `MULMOD` results on Apple OS versions without runtime `UInt128` support.

### Breaking Changes
- **`BasicAccount.nonce` is `UInt64`:** `BasicAccount.nonce` and `BasicAccount.init(balance:nonce:)` take `UInt64` instead of `U256`, matching the EIP-2681 nonce limit of 2^64 - 1. `incNonce()` uses checked arithmetic and traps at `UInt64.max`; `MemoryState.incNonce(address:)` still returns `.MaxNonce` before incrementing ([#70]).
- **Generic `BigUInt` operators removed:** the protocol extension no longer implements arithmetic (`+`, `-`, `*`, `+=`, `-=`, `*=`, `overflowAdd`, `overflowSub`, `overflowMul`, `mul`), ordering (`<`, `<=`, `>`, `>=`, `cmpLess(lhs:rhs:)`) or bitwise operators (`~`, `&`, `|`, `^`, `<<`, `>>`). Each concrete type keeps only what the EVM needs: `U256` retains all of them except `cmpLess(lhs:rhs:)`; `U128` keeps `+`, `*`, `overflowAdd` and `mul`; `U512` keeps `+`, `*`, `overflowAdd`, `mul` and ordering; `I256` keeps signed ordering, arithmetic `>>` and `&` ([#70]).
- **Division operators are protocol requirements:** `/`, `%`, `/=` and `%=` moved from `BigUInt` extension defaults to requirements, so generic code dispatches to the concrete type. All built-in types implement them; custom conformers must implement all four, for example by delegating to `divRem(divisor:)` ([#74]).
- **Custom conformers define their own basics:** `BigUInt` and `FixedArray` no longer provide a default `==`, and `FixedArray` no longer provides a default `isZero` or the `getMax`/`getZero` helpers ([#70]); on `BigUInt` those helpers are internal ([#74]). Implement `==` (or rely on synthesized `Equatable`), `isZero`, `MAX` and `ZERO` explicitly.
- **Generic shifts renamed:** `BigUInt.shiftLeft(_:)` and `shiftRight(_:)` are now `shiftLeftForBytes(_:)` and `shiftRightForBytes(_:)`. `U256` still provides `shiftLeft(_:)`, `shiftRight(_:)`, `<<` and `>>`; `I256.shiftRight(_:)` and `>>` remain the arithmetic shift ([#70]).
- **Division internals are no longer public:** the public `divModKnuth(v:n:m:)` was replaced by a private helper that works on limb arrays ([#72]); `divMod(_:)`, `divModWord(hi:lo:y:)`, `addSlice(a:from:b:to:)` and `carryAddSlice(carry:q_hat:a:from:b:to:)` became internal, and `subSlice(a:from:b:to:)` was removed ([#74]). Use `divRem(divisor:)` or the division operators.
- **`I256` behavior changed:** `&` uses two's-complement semantics, zero is always non-negative, and `shiftRight(_:)`/`>>` handle zero values and non-positive shifts differently; see **Fixed** ([#70]).
- **No transitive `Foundation`:** `PrimitiveTypes` no longer imports `Foundation`. Code that used Foundation APIs (for example `String(format:)` or `Error.localizedDescription`) only through that transitive import must import `Foundation` itself ([#70]).

### Added
- **Field initializers:** `U128(l0:h0:)`, `U256(l0:l1:h0:h1:)`, `U512(l0:l1:l2:l3:h0:h1:h2:h3:)` and `I256(l0:l1:h0:h1:signExtend:)` take little-endian limbs; `H160(l0:l1:l2:)` and `H256(l0:l1:l2:l3:)` take big-endian fields, with `l0` holding the first eight bytes. They build values without an intermediate array ([#70]).
- **EVM word conversions:** `U256(bigEndian:)` reads up to 32 big-endian bytes from an `UnsafeRawBufferPointer` without alignment requirements, padding shorter input on the left; `writeBigEndian(to:)` writes exactly 32 bytes to a raw buffer, also without alignment requirements; `U256(from: H256)` and `H256(from: U256)` convert between hashes and words in big-endian order; `U256(truncating: U512)` keeps the low 256 bits ([#74]).
- **Exact 256-bit product:** `U256.fullMul(_:)` returns the full 512-bit product as `U512`; `overflowMul(_:)` derives its low half and overflow flag from it ([#74]).
- **Hex encoding helpers:** public `hexEncode(_:uppercase:)`, `hexEncodeNoPad(_:uppercase:)` and `hexByteAscii(_:uppercase:)` provide hex encoding without `Foundation` ([#70]).

### Changed
- **Inline value storage:** `U128`, `U256`, `U512`, `I256`, `H160` and `H256` keep their value in fixed machine-word fields instead of a heap-allocated array, so stored values need no heap buffer and copying them involves no reference counting. Array-based paths still allocate: `BYTES` is now a computed view that builds a new array on every access, and generic helpers such as `init(from: UInt64)` on `U128`, `U512` and `I256` go through a temporary array; prefer field-based APIs on hot paths. `H160` and `H256` hashing is synthesized from the stored fields ([#70]).
- **Field-based operations:** concrete types implement their addition, subtraction, multiplication, comparison, bitwise and shift operators directly on stored fields, and `H160`↔`H256` conversions shuffle limbs without byte arrays ([#70]). `U256` also specializes `getInt`/`getUInt` and `fromBigEndian`/`toBigEndian` ([#70]), `init(from: UInt64)` ([#72]) and `saturatingInt` ([#74]) instead of going through `BYTES`.
- **Faster division:** Knuth's Algorithm D runs on limb arrays, converting each operand once instead of rebuilding values at every step, and corrects quotient digits with `multipliedFullWidth` instead of `U128` temporaries ([#72]); step D4 subtracts `q_hat * v` in a single fused multiply-subtract pass without a temporary product ([#73]). `U256` division returns early when the dividend is smaller than the divisor, divides by a single limb with four chained `dividingFullWidth` steps ([#72]) and recognizes a quotient of one with a single subtraction ([#73]).
- **Word division:** 128-by-64-bit division uses `UInt64.dividingFullWidth` on every platform; the `#available`-gated `DivModUtils`, with its `UInt128` path and bitwise fallback, was removed (see **Fixed**) ([#70]).
- **Opcode word I/O:** `MLOAD` and `MSTORE` read and write 32-byte words directly in memory; `PUSH1`–`PUSH32` and `CALLDATALOAD` decode straight from code and call data, still zero-padding truncated input on the right; `ADDRESS`, `CALLER`, the empty-input `KECCAK256` hash and stack `H256` conversions no longer build byte arrays. `MULMOD` computes the exact product with `U256.fullMul` (4×4 limbs) instead of multiplying zero-extended 8-limb `U512` operands, and `ADDMOD`/`MULMOD` narrow results with `U256(truncating:)`. Opcode results are unchanged ([#74]).
- **`SAR`:** delegates to the `I256` arithmetic shift and handles zero input and shifts of 256 or more up front; results are unchanged ([#70]).
- **Formatting without `Foundation`:** hex strings of `BigUInt` and `FixedArray` values, `Opcode.description` and trace stack dumps use the new helpers; output is unchanged ([#70]).
- **Checked invariants:** once `verifyStack` succeeds, opcode handlers force-unwrap stack reads instead of keeping unreachable `guard … else { return }` branches ([#70] for bitwise opcodes, [#72] for the rest), and `Memory` force-unwraps its buffer after a successful resize ([#73]). A broken invariant now traps instead of returning silently.
- **Documented contracts:** `I256` documents its magnitude-plus-sign representation, the two's-complement boundary of `fromU256`/`toU256`, and that `MAX` is the all-ones magnitude rather than the signed maximum 2^255 - 1; `BigUInt` integer-conversion documentation was clarified ([#74]).

### Fixed
- **Word division on older Apple OS versions:** where `UInt128` is unavailable at runtime (macOS < 15, iOS < 18, tvOS < 18, watchOS < 11, visionOS < 2), the bitwise fallback for 128-by-64-bit division dropped the high bit of the running remainder, so `DIV`, `MOD`, `SDIV`, `SMOD`, `ADDMOD` and `MULMOD` could return wrong results; for example, 2^127 / (2^64 - 1) yielded 0 instead of 2^63. Linux and newer Apple OS versions already used the correct `UInt128` path ([#70]).
- **`I256` compound division:** `/=` and `%=` resolved to the unsigned `BigUInt` defaults and dropped the sign (for example, `-6 /= 2` produced `3`); they now match `/` and `%` ([#72]).
- **`I256` division in generic code:** `/` and `%` called through a generic `BigUInt` context performed unsigned magnitude division; they now dispatch to the signed implementation ([#74]).
- **`I256` bitwise AND:** `&` now combines two's-complement representations and returns a correctly signed result; it previously ANDed magnitudes and always returned a non-negative value (for example, `-6 & -3` produced `2` instead of `-8`) ([#70]).
- **`I256` zero and arithmetic shift:** initializers normalize a zero magnitude to non-negative, so a negative zero can no longer be constructed; `shiftRight(_:)` and `>>` return zero for a zero value (negative zero produced `-1`) and return the value unchanged for a non-positive shift (a negative shift produced `0` or `-1`) ([#70]).
- **Strict hex parsing:** `fromString(hex:)` on every `BigUInt` and `FixedArray` type decoded byte pairs with `UInt8(_:radix:)`, which accepts a leading sign, so `"+f"` parsed as `0x0f` and `"-0"` as `0x00`. Only ASCII hex digits are accepted now; prefix, length, odd-length and empty-input rules are unchanged ([#74]).
- **Oversized shifts:** `U256` `<<`, `>>`, `shiftLeft(_:)` and `shiftRight(_:)` ([#70]) and the generic `shiftLeftForBytes(_:)` and `shiftRightForBytes(_:)` ([#72]) return zero for any shift at or beyond the type width; previously every shift larger than the width trapped with a range error. `SHL`, `SHR` and `SAR` already bounded the shift and were not affected.

### Tests
- **Division properties:** `U256` and `U512` quotients and remainders are checked for `a = q * d + r` and `r < d` against an independent base-256 reference, with seeded (SplitMix64) operands for every normalization shift, operand length and full-width case through generic and concrete paths ([#70], [#72]) and with deterministic limb-boundary, saturated-estimate and quotient-one/two cases ([#70], [#73]). Knuth add-back, `r_hat` overflow and double-correction cases assert exact results ([#70]). Word division is checked around every divisor bit boundary and against `UInt128` where the runtime provides it, including traps for a zero divisor and for `hi >= divisor` ([#70]).
- **Independent references:** `I256` division and remainder sign identities, `SAR` against a bit-level reference, two's-complement AND, canonical zero, and compound, optional, returned and generic-context division; `U128`, `U256` and `U512` multiplication, `fullMul` and `overflowMul` flags against an independent full product ([#70], [#72], [#74]).
- **Encoding and conversions:** strict hex parsing for every integer, address and hash type, exhaustive `hexDecodeByte` ASCII cases, the hex helpers, `H160`/`H256` limb packing and per-limb equality, and unaligned big-endian word reads and writes of every length and offset, including precondition failures ([#70], [#74]).
- **Opcode regressions:** `DIV`, `MOD`, `SDIV`, `SMOD`, `ADDMOD` and `MULMOD` with high-bit remainders, sign combinations and Knuth corrections; `SAR` boundaries; `SIGNEXTEND`; unaligned `MSTORE`/`MLOAD`; truncated `PUSH` immediates and `CALLDATALOAD` padding ([#70], [#72], [#73], [#74]).
- **Failure paths:** deterministic allocation failures through internal `Memory` allocation hooks (contents preserved, errors propagated, `MSTORE` stopping with `OutOfGas` after charging memory gas), the `BasicAccount.incNonce()` overflow trap, and `Stack.peekUInt` rejecting values wider than `UInt` without consuming the stack ([#70], [#72], [#73]).

### CI/Build
- **Toolchain:** CI uses the Swift toolchain bundled with the runner's default Xcode instead of `SwiftyLab/setup-swift` pinned to Swift 6.0 ([#70]).
- **Coverage gates:** the Codecov patch target rose from 50% to 100% and the project status is enabled at 100%, both with a zero threshold ([#74]); the obsolete `DivModUtils.swift` ignore entry was removed ([#70]).
- **SwiftLint:** the configuration follows Xcode SwiftFormat — `trailing_comma` is disabled, and `opening_brace` accepts multiline type headers, statement conditions and function signatures ([#74]).
- **Repository:** the local `docs/` directory is ignored by Git ([#74]).

## [0.5.26] - 2026-05-11

### Added
- **`H256.KECCAK_EMPTY` Constant:** Added the canonical Keccak-256 hash of the empty string (`""`) as a public static constant on `H256`. Useful for code-hash queries against accounts with no code without recomputing the digest at every call site ([#69]).
- **`BigUInt.saturatingInt`:** Added a saturating conversion to `Int` that returns `Int.max` when the value exceeds the host word size, instead of returning `nil`. Used by data-copy opcodes where any offset past `Int.max` is semantically equivalent to "past end of buffer" ([#69]).
- **`Stack.consume(count:)`:** Added a safe helper that removes the top N elements from the stack without returning them, with assertion-based underflow protection. Replaces idiomatic `_ = stackPop()` chains in instructions that have already validated their operands via `stackPeek` ([#69]).

### Changed
- **`CODECOPY` and `CALLDATACOPY` Stack Discipline:** Refactored both opcodes from the *pop-then-validate* pattern to the *peek-then-consume* pattern: operands are first read with `stackPeek(indexFromTop:)` and validated; the stack is mutated only via `stack.consume(count: 3)` after gas charging and memory resize succeed. This preserves the stack on failure paths, matching the pattern used by the rest of the instruction set ([#69]).
- **Code/Data Offset Handling:** `CODECOPY` and `CALLDATACOPY` now use `saturatingInt` for the source offset rather than `getIntOrFail`. Previously, an out-of-range offset caused a runtime fault; now it is correctly treated as "read past end of buffer", which `Memory.copyData` zero-fills as required by the Yellow Paper ([#69]).

### Fixed
- **Trace Stack-Out Ordering:** Fixed `Stack.consume(count:)` to record traced popped values in logical (least-significant-first) order rather than physical (top-down) order, so the `TRACE_STACK_INOUT` output matches the order produced by other instructions ([#69]).

### Tests
- **MachineStackTests:** Added a new test file (98 LOC) covering `consume(count:)` underflow safety, no-op behaviour with `count: 0`, and trace-output ordering ([#69]).
- **System Instructions:** Extended `KeccakTests`, `CallDataCopyTests`, and `CodeCopyTests` for the new peek/consume flow and saturating-offset behaviour ([#69]).
- **Primitive Types:** Added `saturatingInt` test cases to `H256Tests`, `I256Tests`, `U128Tests`, `U256Tests`, and `U512Tests` ([#69]).

## [0.5.25] - 2026-04-27

### Added
- **EIP-7702 Authorization:** Introduced public `Authorization` struct holding an `authority`, target `address`, `nonce`, and `isValid` flag, plus helpers for delegation-designator parsing — `Authorization.isDelegated(code:)`, `Authorization.getDelegatedAddress(_:)`, and `Authorization.delegationCode()` (encodes the canonical `0xef0100 ++ address` 23-byte sequence) ([#64]).
- **Account Models:** Replaced the previous single `Account.swift` with a richer `Accounts.swift` containing `BasicAccount` (saturating `addBalance`/`subBalance`, `incNonce`, default value) and `StateAccount` (basic + optional code + reset flag) ([#64]).
- **Transfer Type:** Added a public `Transfer` struct as the foundation for value-transfer semantics in future `CALL`-family opcodes ([#64]).
- **Hierarchical MemoryState:** Major extension of `MemoryState` with full nested-call substate support: `enter()` / `exitCommit()` / `exitRevert()` / `exitDiscard()`, swap-and-merge logic for `accounts`/`storages`/`tstorages`, recursive parent-chain queries (`knownAccount`, `knownStorage`, `isCold`, `isStorageCold`, `isDeleted`, `isCreated`), authority-target cache with parent traversal, plus `incNonce`, `setStorage`, `resetStorage`, `setCode`, and `isEmpty` helpers ([#64]).
- **Transient Storage State:** Added per-substate `tstorages` storage map for EIP-1153 transient storage (`TLOAD`/`TSTORE`) groundwork ([#64], [#66]).
- **Gas Helpers:** Extended `Gas` with stipend-merging logic used during substate exit-commit ([#64]).

### Changed
- **MemoryState Architecture:** `MemoryState` is now a hierarchical chain of substates linked via a `parent` reference, with O(1) state swap on enter/exit (Swift COW semantics on dictionaries/sets) and explicit cycle-breaking (`exited.parent = nil`) on exit. Lookups walk the parent chain until a known answer is found ([#64]).
- **Backend Integration:** Refined backend integration helpers (`getAccountAndTouch`, `basic(address:)`, etc.) to centralize cache-or-fetch logic between local substate and the host `Backend` ([#64]).

### Fixed
- **Substate Swap Logic:** Corrected an early issue in `MemoryState` swap ordering that surfaced during deeper nesting validation ([#64]).

### Tests
- **Foundational Coverage:** Added `AccountsTests`, `AuthorizationTests`, `LogsTests`, `TransferTests`, and the initial `MemoryStateTests`/`AccessedTests`/`MetadataTests` suites (~1000 LOC across the substate model) ([#64]).
- **Transient Storage Tests:** Added comprehensive `TStorage` tests covering set/get within a substate, propagation on commit, and isolation on revert ([#66]).
- **Authorization List Tests:** Added tests for the authority-target cache including parent-chain lookup, delegation-code parsing, and the address resolution flow used by EIP-7702 ([#66]).
- **Full-Coverage Pass:** Brought `MemoryState.swift` to 100% line coverage by exercising the previously-unhit branches: `isStorageCold` (current-state and recursive parent lookup), `recursiveIsCold` nil-accessed branch (Frontier hard fork before access lists existed), `exitCommit` merge of accounts/storages/tstorages with `reset` flag and conflict-resolution closures, `exitRevert` (state restoration plus gas-stipend merging), and `exitDiscard` (state restoration without gas merging) ([#67]).

## [0.5.24] - 2026-02-17

### Added
- **Memory State Management:** Introduced `MemoryState` class to handle hierarchical execution states, access tracking, and in-memory state mutations for nested executions ([#63]).
- **Backend Protocol:** Added a public `Backend` protocol providing a standardized interface for environment, block, account, and storage queries, including blob hash support ([#63]).
- **Primitive Types API:** Significantly expanded the public API surface for `U128`, `U256`, `I256`, `H160`, and `H256`. Added new constructors, overflow-aware arithmetic helpers, and hex parsing for `FixedArray` ([#62]).
- **Enhanced Error Reporting:** Expanded `Machine.ExitError` with granular runtime error types, including `StackUnderflow`, `StackOverflow`, `CallTooDeep`, `OutOfFund`, `IntOverflow`, and `InvalidRange` ([#63]).
- **State Models:** Added `BasicAccount` struct, `StateAccount` class, and a public `Log` struct to model account states and execution logs ([#63]).

### Changed
- **Instruction Validation:** Refactored the entire instruction set (Arithmetic, Bitwise, Control, Stack, System, and Host) to use the `verifyStack` pattern. Stack depth and gas requirements are now validated *before* execution to prevent inconsistent states ([#62]).
- **Interpreter Visibility:** Made `Executor`, `ExecutionState`, and their initializers `public` to allow external integration and custom execution flows ([#62]).
- **Arithmetic Semantics:** Updated `DIV`, `SDIV`, `MOD`, and `SMOD` instructions to explicitly return zero when the divisor is zero, aligning with EVM specifications ([#62]).
- **Memory & Gas Ordering:** Reordered memory resize and gas validation logic to ensure that state mutations (like `numWords` updates) only occur after successful validation ([#62]).
- **Host Interface:** Extended `InterpreterHandler` with mandatory methods for `balance`, `gasPrice`, `origin`, `chainId`, and `coinbase` to support the new backend architecture ([#63]).

### Fixed
- **Memory Safety:** Improved `memCpy` behavior in `copyData` with safer length computation and explicit zero-fill for out-of-range data ([#62]).

### Tests
- **Non-Destructive Testing:** Updated the test suite to use stack `peek` patterns instead of `pop`, allowing for better verification of the stack state after operations ([#62]).
- **Validation Coverage:** Added dedicated tests for stack underflow and overflow conditions across various opcodes ([#62]).

## [0.5.23] - 2026-01-19

### Added
- **CALLER Opcode:** Implemented the `CALLER` (0x33) opcode, allowing smart contracts to retrieve the address of the account that invoked the transaction or execution ([#59]).
- **Machine Status:** Introduced explicit `MachineStatus` enum (including `ExitSuccess`, `ExitFatal`, `ExitError`, `ExitRevert`) to strictly define the execution state and exit reasons ([#61]).
- **Stack Validation:** Added centralized `verifyStack(pop:push:)` methods to `MachineStack` for safer checking of underflow/overflow conditions before stack mutation ([#61]).
- **Memory Helpers:** Added optimized `memCpy` and `memSet` internal helpers for memory operations ([#61]).
- **Documentation:** Major overhaul of `README.md` and formatting updates to `CHANGELOG.md` ([#61]).

### Changed
- **Context Refactoring:** Renamed `Context` fields for greater clarity across the codebase ([#59]):
  - `target` → `targetAddress`
  - `sender` → `callerAddress`
  - `value` → `callValue`
- **Arithmetic Safety:** Completely refactored `ArithmeticInstructions` to use the new `verifyStack` pattern. Now, gas availability and stack requirements are validated *before* any operands are popped, preserving stack integrity in case of failure ([#61]).
- **Opcode Architecture:** Moved `ADDRESS` from Host to System instructions and standardized the implementation of `SELFBALANCE`, `ORIGIN`, and `COINBASE` within the Host instruction set ([#59]).
- **Jump Validation:** Updated `isValidJumpDestination` signature and logic to align with the new `MachineStatus` model ([#61]).
- **Visibility:** Made `HardFork` enum public to facilitate configuration from the host environment ([#61]).

### Tests
- **Caller Tests:** Added dedicated `CallerTests` suite covering standard execution, gas costs, and context propagation ([#59]).
- **Refactored Tests:** Updated `ArithmeticTests` and `MachineTests` to reflect the new `MachineStatus` error handling models and renamed Context fields ([#61]).
- **CLI Runner:** Added a CLI test-runner script for better test output formatting ([#61]).

## [0.5.22] - 2026-01-05

### Added
- **KECCAK256 Opcode:** Implemented full logic for the `SHA3` (KECCAK256) opcode, including gas cost calculation (base cost + dynamic word cost), memory expansion, and stack operations ([#56]).
- **Hex Encoding Helpers:** Added explicit helpers `encodeHexLower`, `encodeHexUpper`, and `hexString(uppercase:)` to `BigUInt` and `FixedArray` for flexible string representation ([#57]).
- **Error Handling:** Introduced public `HexStringError` enum to handle parsing failures (e.g., `invalidHexCharacter`, `invalidStringLength`) instead of runtime crashes ([#57]).
- **Prefix Support:** `BigUInt` hex parsing now supports `0x` and `0X` prefixes and handles empty strings by treating them as zero ([#57]).
- **Dependencies:** Added `CryptoSwift` (v1.9.0) dependency to support cryptographic hashing operations ([#56]).
- **Hardforks:** Added "Osaka" to the list of supported hard forks ([#56]).

### Changed
- **Hex Parsing Refactor:** Migrated hex string parsing from throwing fatal errors to returning `Result<Self, HexStringError>` across all primitive types (`BigUInt`, `U256`, `H160`, etc.) for safer error handling ([#57]).
- **String Output:** Standardized default hex string representations to use lowercase characters across the project ([#57]).
- **BigUInt Parsing:** Parsing logic now automatically pads odd-length hex strings for `BigUInt` (matching Rust implementation behavior), whereas `FixedArray` continues to enforce strict length requirements ([#57]).

### Fixed
- **Endianness Bug:** Fixed a critical issue in `BigUInt` hex parsing where input strings were incorrectly interpreted as little-endian bytes. They are now correctly parsed as big-endian ([#57]).

### Tests
- Added comprehensive test suite for `KECCAK256` covering gas accounting, memory limits, and hash correctness ([#56]).
- Added extensive tests for hex conversion edge cases including overflows, invalid characters, and prefix handling ([#57]).

## [0.5.21] - 2025-12-14

### Added
- **Tracing Enhancements:** Added `used` and `totalSpent` fields to `TraceGas` struct for granular gas tracking and introduced `TRACE_HIDE_MEMORY` configuration to conditionally suppress memory dumps in traces ([#55]).
- **CI/CD:** Added `.coderabbit.yaml` configuration for automated code reviews ([#55]).

### Changed
- **Memory Safety:** Strengthened memory bounds validation in `Memory.swift` by replacing arithmetic checks with remaining space calculations to better prevent overflow vulnerabilities ([#55]).
- **API Visibility:** Updated `Executor` class to be `public final` and restricted `STACK_LIMIT` access to `internal` ([#55]).
- **Documentation:** Corrected Ethereum hard fork block heights in comments and fixed various typos across opcode and primitive type documentation ([#55]).
- **Test Infrastructure:** Refactored `ReturnTests` to use per-test `Machine` instances instead of a shared static instance, eliminating `@MainActor` dependencies and improving test isolation ([#55]).

### Fixed
- **HardFork Logic:** Fixed `HardForkTests` where checking `isByzantium` was incorrectly validating against the Berlin fork logic ([#55]).
- **Test Descriptions:** Corrected misleading test descriptions for `ADDMOD`, `MULMOD`, `EXP`, and `MSIZE` to accurately reflect "OutOfGas" scenarios ([#55]).
- **Terminology:** Fixed endianness labeling in tests, correcting "Bit Endian" to "Big Endian" in `I256` and `U256` test suites ([#55]).

## [0.5.20] - 2025-12-01

### Changed
- **Memory Gas Calculation:** Refactored `memoryGas` logic in `Gas.swift` to explicitly separate linear (`3*N`) and quadratic (`N²/512`) costs with improved overflow protection ([#54]).
- **Test Suite Refactoring:** Removed shared `machineLowGas` static instances in favor of per-test `TestMachine` instantiation to ensure better test isolation and remove `@MainActor` dependencies ([#54]).
- **Gas Accounting:** Updated gas charging order for Arithmetic and Bitwise instructions to ensure consistency (charging gas after operand pops in specific cases) ([#54]).
- **Code Style:** Standardized stack push bindings in tests (replaced `let _ =` with `_ =`) ([#54]).
- **CI/CD:** Updated `.spi.yml` documentation targets and refined `.github/workflows/swift.yaml` to use dynamic test binary paths ([#54]).

### Fixed
- **SAR Opcode:** Fixed edge case handling for Shift Arithmetic Right (`SAR`) when shift amount is >= 255 ([#54]).

## [0.5.19] - 2025-08-24

### Added
- **COINBASE Opcode:** Implemented logic for the `COINBASE` (0x41) opcode, allowing the retrieval of the block's beneficiary address ([#53]).
- **Host Interface:** Updated the `InterpreterHandler` protocol to include `func coinbase() -> H160`, enabling the host environment to provide the miner/validator address ([#53]).
- **Documentation:** Added `.spi.yml` configuration to support automatic documentation generation on the Swift Package Index ([#53]).

### Tests
- **Coverage:** Added unit tests for `COINBASE` covering standard execution, out-of-gas scenarios, and stack overflow protections ([#53]).

## [0.5.18] - 2025-08-18

### Added
- **CHAINID Opcode:** Implemented logic for the `CHAINID` (0x46) opcode, allowing smart contracts to retrieve the current chain identifier ([#52]).
- **Host Interface:** Updated the `InterpreterHandler` protocol to include `var chainID: U256 { get }`, enabling the host environment to supply the correct chain configuration ([#52]).

### Tests
- **Coverage:** Added unit tests for the `CHAINID` opcode to verify correct return values and gas consumption (Base Gas: 2) ([#52]).

## [0.5.17] - 2025-08-11

### Added
- **ORIGIN Opcode:** Implemented logic for the `ORIGIN` (0x32) opcode, allowing smart contracts to retrieve the address of the account that originated the transaction (tx.origin) ([#51]).
- **Host Interface:** Updated the `InterpreterHandler` protocol to include `var origin: H160 { get }`, enabling the host environment to supply the transaction initiator's address ([#51]).

### Tests
- **Coverage:** Added unit tests for the `ORIGIN` opcode to verify correct return values and gas consumption (Base Gas: 2) ([#51]).

## [0.5.16] - 2025-07-21

### Added
- **GASPRICE Opcode:** Implemented logic for the `GASPRICE` (0x3A) opcode, allowing smart contracts to retrieve the gas price of the current transaction ([#50]).
- **Host Interface:** Updated the `InterpreterHandler` protocol to include `var gasPrice: U256 { get }`, enabling the host environment to supply the transaction gas price ([#50]).

### Tests
- **Coverage:** Added unit tests for the `GASPRICE` opcode to verify correct return values and gas consumption (Base Gas: 2) ([#50]).

## [0.5.15] - 2025-06-22

### Added
- **ADDRESS Opcode:** Implemented logic for the `ADDRESS` (0x30) opcode, allowing the executing code to retrieve its own address (the address of the account currently executing the contract) ([#49]).

### Tests
- **Coverage:** Added unit tests for the `ADDRESS` opcode to verify correct return values and gas consumption (Base Gas: 2) ([#49]).

## [0.5.14] - 2025-06-17

### Added
- **SELFBALANCE Opcode:** Implemented logic for the `SELFBALANCE` (0x47) opcode, allowing the contract to retrieve its own balance directly (available from the Istanbul hard fork) ([#48]).
- **Hardfork Support:** Logic ensures `SELFBALANCE` is only available when the active hard fork is Istanbul or later ([#48]).

### Tests
- **Coverage:** Added unit tests for `SELFBALANCE` covering gas costs (Low: 5), stack operations, and hard fork restrictions ([#48]).

## [0.5.13] - 2025-06-09

### Added
- **External State Opcodes:** Implemented a full suite of opcodes for interacting with external accounts, allowing the VM to query balances and code of other contracts:
  - `BALANCE` (0x31): Get balance of the given account.
  - `EXTCODESIZE` (0x3B): Get code size of an account.
  - `EXTCODECOPY` (0x3C): Copy an account's code to memory.
  - `EXTCODEHASH` (0x3F): Get the code hash of an account.
- **Host Interface:** Significantly expanded the `InterpreterHandler` protocol to support state access. New required methods include:
  - `balance(at address: H160) -> U256`
  - `codeSize(at address: H160) -> U256`
  - `codeHash(at address: H160) -> H256`
  - `codeCopy(at address: H160, range: Range<Int>) -> [UInt8]`
- **Gas Logic:** Added gas calculation logic for account access, including costs for accessing "cold" vs "warm" accounts (where applicable) and memory expansion costs for code copying ([#47]).

### Changed
- **State Architecture:** Refactored the internal execution model to delegate state queries (balance/code) to the host environment via the updated `InterpreterHandler` interface, enabling integration with complex state tries or mock environments ([#47]).

### Tests
- **Coverage:** Added extensive tests for the new opcodes, covering edge cases like non-existent accounts, memory boundary checks during code copy, and gas accounting accuracy ([#47]).

## [0.5.12] - 2025-06-07

### Added
- **WASM Support:** Added support for compiling and running the EVM on WebAssembly (wasm32) targets, enabling execution in browser environments ([#46]).
- **Cross-Platform Memory:** Implemented a unified memory management model that supports diverse build targets (macOS, Linux, Windows, WASM) without platform-specific conditional compilation ([#46]).

### Changed
- **Memory Refactor:** Completely refactored the internal `Memory` implementation to use safe, platform-agnostic buffer manipulations, removing dependencies on specific pointer widths or endianness that previously hindered WASM support ([#46]).
- **Build Targets:** Updated package configuration to explicitly support non-Apple platforms, verifying successful builds on Linux and Windows ([#46]).

## [0.5.11] - 2025-06-04

### Added
- **CALLVALUE Opcode:** Implemented logic for the `CALLVALUE` (0x34) opcode, allowing smart contracts to retrieve the value (in Wei) deposited by the instruction or transaction responsible for this execution ([#45]).
- **Runtime Context:** Updated the `Runtime` and `Machine` structures to correctly propagate transaction values (`msg.value`) into the execution context ([#45]).

### Changed
- **Runtime Refactor:** Refactored the internal Runtime initialization logic to support value transfers and context propagation, preparing the architecture for future `CALL` operations ([#45]).

### Tests
- **Coverage:** Added unit tests for `CALLVALUE` to verify it correctly places the transaction value onto the stack and charges the appropriate gas (Base Gas: 2) ([#45]).

## [0.5.10] - 2025-06-02

### Added
- **Runtime Environment:** Introduced the basic `Runtime` structure, laying the foundation for managing execution context, transactions, and block data ([#44]).

### Changed
- **Machine Architecture:** Refactored the core `Machine` type from a `struct` (value type) to a `class` (reference type). This change ensures a single mutable instance throughout execution, removing the need for `inout` passing and simplifying state management ([#44]).
- **Test Suite:** Updated all unit tests to align with the new reference semantics of the `Machine` class ([#44]).

## [0.5.9] - 2025-05-06

### Added
- **Flow Control Opcodes:** Implemented the core set of control flow instructions ensuring correct program counter manipulation:
  - `JUMP` (0x56): Unconditional jump to a destination.
  - `JUMPI` (0x57): Conditional jump based on stack value.
  - `JUMPDEST` (0x5B): Marks a valid destination for jumps.
  - `PC` (0x58): Get the value of the program counter before to the increment.
- **MSIZE:** Implemented `MSIZE` (0x59): Get the size of active memory in bytes.
- **Jump Validation:** Added `JumpTable` and valid destination verification logic to trap invalid jumps (jumping to non-JUMPDEST bytes or into immediate data) with `BadJumpDestination` error ([#43]).

### Tests
- **Coverage:** Added comprehensive tests for jump validity, infinite loops (with gas limits), and stack/memory interaction for `MSIZE` ([#43]).

## [0.5.8] - 2025-05-04

### Added
- **Stack Manipulation Opcodes:** Implemented a full suite of instructions for managing the EVM stack:
  - `PUSH0` through `PUSH32` (0x5F-0x7F): For pushing zero or immediate data from code to stack ([#42]).
  - `POP` (0x50): For removing the top item from the stack ([#42]).
  - `DUP1` through `DUP16` (0x80-0x8F): For duplicating stack elements ([#42]).
  - `SWAP1` through `SWAP16` (0x90-0x9F): For exchanging the top stack element with others ([#42]).
- **Memory Opcodes:** Implemented core instructions for volatile memory interaction:
  - `MLOAD` (0x51): Load a 32-byte word from memory onto the stack ([#42]).
  - `MSTORE` (0x52): Save a 32-byte word to memory ([#42]).
  - `MSTORE8` (0x53): Save a single byte to memory ([#42]).
- **Execution Lifecycle Opcodes:** Added instructions for halting and reverting execution:
  - `RETURN` (0xF3): Halts execution and returns a specified memory range as output ([#42]).
  - `REVERT` (0xFD): Halts execution, reverts state changes, and returns a memory range ([#42]).
  - `INVALID` (0xFE): Designated instruction to abort execution with an error ([#42]).
- **Memory Gas Calculation:** Implemented dynamic gas accounting for memory expansion, ensuring costs are correctly calculated based on the highest accessed memory word ([#42]).

### Changed
- **Memory Architecture:** Updated internal memory management to support byte-level addressing and automatic expansion during `MSTORE` and `MLOAD` operations ([#42]).

### Tests
- **Opcode Coverage:** Added exhaustive unit tests for all PUSH, DUP, and SWAP variations, covering both standard usage and stack boundary conditions ([#42]).
- **Memory Integrity:** Added tests for `MLOAD` and `MSTORE` to verify big-endian byte ordering and proper memory growth ([#42]).
- **Flow Control:** Added tests for `RETURN` and `REVERT` to ensure correct output data capture and execution status reporting ([#42]).

## [0.5.7] - 2025-04-28

### Added
- **CALLDATASIZE Opcode:** Implemented the `CALLDATASIZE` (0x36) opcode, returning the size in bytes of the input data sent with the current call ([#40]).
- **CALLDATALOAD Opcode:** Implemented the `CALLDATALOAD` (0x35) opcode, loading a 32-byte word from the input data starting at a given offset (zero-padded if the read extends past the end) ([#41]).
- **CALLDATACOPY Opcode:** Implemented the `CALLDATACOPY` (0x37) opcode, copying a range of input data into memory with proper memory expansion and gas accounting ([#41]).

### Tests
- **CALLDATASIZE Coverage:** Added unit tests for `CALLDATASIZE` covering empty calldata, normal sizes, and gas consumption (Base Gas: 2). Extended `CODESIZE` tests for parity ([#40]).
- **CALLDATALOAD/CALLDATACOPY Coverage:** Added unit tests covering offset boundaries, zero-padding past end-of-data, memory expansion costs, and stack discipline ([#41]).

## [0.5.6] - 2025-03-23

### Added
- **MSIZE Opcode:** Implemented the `MSIZE` (0x59) opcode, returning the active memory size in bytes (rounded up to the nearest 32-byte word) ([#39]).

### Tests
- **Coverage:** Added unit tests for `MSIZE` verifying memory expansion behavior, gas consumption (Base Gas: 2), and stack interactions ([#39]).

## [0.5.5] - 2025-03-16

### Added
- **MSTORE8 Opcode:** Implemented the `MSTORE8` (0x53) opcode for storing a single byte to memory at a given offset, taking only the least-significant byte of the 32-byte stack value ([#38]).

### Tests
- **Coverage:** Added unit tests for `MSTORE8` covering byte truncation behavior, memory expansion, gas accounting, and edge cases at memory boundaries ([#38]).

## [0.5.4] - 2025-03-15

### Added
- **MSTORE Opcode:** Implemented the `MSTORE` (0x52) opcode for saving a 32-byte word to memory at a given offset, including dynamic memory expansion and gas accounting ([#37]).

### Changed
- **Build Targets:** Updated minimum supported Apple OS versions in `Package.swift` to enable native `UInt128` support required for arithmetic primitives ([#37]).

### Tests
- **Coverage:** Added unit tests for `MSTORE` verifying big-endian byte ordering, memory growth on writes past current size, and gas cost correctness ([#37]).

## [0.5.3] - 2025-03-11

### Added
- **Hard Fork Configuration:** Extended the `HardFork` enum with additional fork-aware predicates and gas configuration entries, enabling fork-conditional behavior across the interpreter ([#36]).
- **EXP Gas Schedule:** Added EIP-160 (Spurious Dragon) aware gas pricing for the `EXP` opcode (per-byte cost increased from 10 to 50 gas after Spurious Dragon) ([#36]).
- **Documentation:** Updated `README.md` with hard-fork configuration details and additional usage notes ([#36]).

### Changed
- **Package Metadata:** Updated `Package.swift` configuration in support of broader hard-fork coverage ([#36]).

### Tests
- **Hard Fork Coverage:** Extended `HardForkTests` and `ExpTests` to verify pre-/post-Spurious Dragon EXP cost schedule and fork-conditional gating ([#36]).

## [0.5.2] - 2025-03-10

### Added
- **HardFork Enum:** Introduced a public `HardFork` enum covering all major Ethereum forks, allowing the `Machine` to gate fork-dependent behavior at runtime ([#34]).
- **MLOAD Opcode:** Implemented the `MLOAD` (0x51) opcode, loading a 32-byte word from memory onto the stack with automatic memory expansion ([#35]).

### Tests
- **HardFork Coverage:** Added a comprehensive `HardForkTests` suite verifying fork ordering and predicate accuracy ([#34]).
- **MLOAD Coverage:** Added unit tests for `MLOAD` covering big-endian byte order, memory expansion, gas accounting, and reads past current memory size ([#35]).

## [0.5.1] - 2025-03-02

### Added
- **CODECOPY Opcode:** Implemented the `CODECOPY` (0x39) opcode for copying a portion of the executing contract's code into memory, with proper memory expansion semantics ([#33]).
- **Memory Gas Costs:** Added formalized memory-expansion gas calculation logic in `Gas.swift` (linear `3·N` plus quadratic `N²/512` cost components) used by all memory-touching opcodes ([#33]).
- **`Memory.copyData`:** Added an internal helper for safe memory-from-buffer copy with offset clamping and zero-fill for out-of-range reads, used by `CODECOPY` and later by `CALLDATACOPY` ([#33]).

### Tests
- **CODECOPY Coverage:** Added unit tests for `CODECOPY` covering source-offset boundaries, target memory expansion, zero-fill of out-of-range bytes, and gas accounting accuracy ([#33]).
- **Gas Tests:** Added dedicated gas-cost tests for the new memory-expansion formula ([#33]).

## [0.5.0] - 2025-02-23

This is the first **0.5.x** baseline release, gathering a substantial Memory subsystem rewrite together with broad lint/CI hygiene work.

### Added
- **CI: SwiftLint Integration:** Added `.swiftlint.yml` configuration and wired SwiftLint into the GitHub Actions workflow to enforce code-style consistency on every push ([#32]).

### Changed
- **Memory Subsystem Refactor:** Major refactor of `Memory.swift` (~348-line delta): improved bounds validation, expansion accounting, and integration with the gas layer. Bitwise opcode implementations refactored in lock-step (~398-line delta in `Bitwise.swift`) for consistent stack/memory semantics ([#31]).
- **Stack Utilities & Gas Recording:** Refactored stack helpers and gas-record bookkeeping across the entire instruction set (Arithmetic, Bitwise, Control, Stack, System) — broad cleanup with ~340-line delta in `Arithmetic.swift` alone, standardizing the order of validate-then-pop-then-charge ([#32]).

### Tests
- **Memory & Stack Tests:** Reworked `MemoryTests` and `MachineTests` to align with the new memory bounds model; extended arithmetic tests for additional edge cases following the stack-utility refactor ([#31], [#32]).

## [0.4.0] - 2025-01-28

### Added
- **Control Flow Opcodes:** Implemented the core control-flow instruction set:
  - `STOP` (0x00) — halts execution successfully ([#30]).
  - `JUMP` (0x56) — unconditional jump to a destination popped from the stack ([#30]).
  - `JUMPI` (0x57) — conditional jump (jumps if the top-of-stack condition is non-zero) ([#30]).
  - `JUMPDEST` (0x5B) — marks valid jump destinations within bytecode ([#30]).
- **Jump Destination Validation:** Added `JumpTable` for indexing valid `JUMPDEST` positions in code, with verification that rejects jumps into the immediate-data region of `PUSH` instructions or onto non-`JUMPDEST` bytes (`BadJumpDestination` error) ([#30]).
- **Stack DUP Opcodes:** Implemented `DUP1` through `DUP16` (0x80–0x8F), duplicating the Nth stack item to the top with the canonical 3-gas (`VERYLOW`) cost ([#29]).
- **Stack SWAP Opcodes:** Implemented `SWAP1` through `SWAP16` (0x90–0x9F), exchanging the top of the stack with the (N+1)-th item ([#28]).

### Changed
- **Instruction Organization:** Moved `PC` opcode tests from `InstructionsTests/System/` to `InstructionsTests/Control/` to group flow-control tests together with the new `JUMP`/`JUMPI`/`STOP` tests ([#30]).
- **Gas Test Refactor:** Refactored gas-cost tests across Arithmetic and Bitwise instruction suites for consistency, in preparation for the broader gas-record cleanup that landed in v0.5.0 ([#29]).

### Tests
- **Stack Coverage:** Added `DupTests` covering all 16 `DUP` variants with stack-boundary checks ([#29]); added `SwapTests` covering all 16 `SWAP` variants ([#28]).
- **Control Coverage:** Added `JumpTests`, `JumpITests`, `StopTests`, and `JumpTableTests` for jump-validity checks, infinite-loop protection (gas-bounded), and PC manipulation ([#30]).

## [0.3.0] - 2025-01-19

### Added
- **Extended Arithmetic Opcodes:** Added the signed and modulus-based instruction family ([#20]):
  - `SDIV` (0x05) — signed integer division.
  - `SMOD` (0x07) — signed integer modulus.
  - `ADDMOD` (0x08) — `(a + b) mod n` using `U512` intermediate.
  - `MULMOD` (0x09) — `(a * b) mod n` using `U512` intermediate.
  - `EXP` (0x0A) — exponentiation with byte-length-aware gas cost.
  - `SIGNEXTEND` (0x0B) — sign-extend a value at a specified byte index.
- **Comparison Opcodes:** Implemented `LT` (0x10), `GT` (0x11), `SLT` (0x12), `SGT` (0x13), `EQ` (0x14), `ISZERO` (0x15) ([#21]).
- **Bitwise Logical Opcodes:** Implemented `AND` (0x16), `OR` (0x17), `XOR` (0x18), `NOT` (0x19), `BYTE` (0x1A) ([#21]).
- **Shift Opcodes:** Implemented `SHL` (0x1B), `SHR` (0x1C), `SAR` (0x1D), with correct semantics for shift amounts ≥ 256 ([#21]).
- **CODESIZE Opcode:** Implemented `CODESIZE` (0x38) returning the size of the executing contract code ([#23]).
- **PC Opcode:** Implemented `PC` (0x58) returning the current program counter prior to its post-instruction increment ([#24]).
- **POP Opcode:** Implemented `POP` (0x50) ([#25]).
- **PUSH Opcodes:** Implemented `PUSH0` (0x5F, EIP-3855) and `PUSH1`–`PUSH32` (0x60–0x7F) for pushing immediate values from bytecode to the stack, with proper PC advancement past the immediate-data region ([#27]).
- **Tracing Subsystem:** Added optional execution-tracing module (`Sources/Interpreter/Tracing/Trace.swift`, ~252 LOC) with conditional-compilation flags (`TRACING`, `TRACE_STACK_INOUT`). Provides per-instruction stack/memory/gas snapshots for debugging ([#26]).

### Changed
- **Stack Module Rename:** Renamed `Sources/Interpreter/Stack.swift` → `Sources/Interpreter/MachineStack.swift` (and the corresponding test file) to clarify its role as the EVM machine-stack abstraction ([#25]).

### Tests
- **Arithmetic Suite:** Added comprehensive tests for `SDIV`, `SREM`, `SIGNEXTEND`, `EXP`, `MUL`, and updated `SUB`/`DIV` (~907-line delta) ([#20]).
- **Bitwise Suite:** Added `AndTests`, `OrTests`, `XorTests`, `NotTests`, `ByteTests`, `ShlTests`, `ShrTests`, `SarTests`, `LtTests`, `GtTests`, `SltTests`, `SgtTests`, `EqTests`, `IsZeroTests`, `MachineTests` (~1247-line delta) ([#21]).
- **Bitwise Coverage Pass:** Added missing bitwise tests (extended `SLT`, `SGT`, `SHL`, `SHR`, `XOR` cases) and extended `I256Tests` (~1146-line delta) ([#22]).
- **System Coverage:** Added `CodeSizeTests` ([#23]), `PcTests` ([#24]), `PopTests` ([#25]).
- **Stack Coverage:** Added `Push0Tests` and `PushTests` covering PUSH0 + all PUSH1..PUSH32 variants ([#27]).

## [0.2.0] - 2024-11-04

### Added
- **U128 Integer Type:** Introduced `U128` as a 128-bit unsigned integer with full arithmetic and a comprehensive test suite (~441 LOC). Used internally as a primitive for multiply-accumulate carries and 128-by-64 division ([#15]).
- **U512 Integer Type:** Introduced `U512` as a 512-bit unsigned integer (used as the intermediate type for `ADDMOD`/`MULMOD`) with arithmetic and ~317 LOC of tests ([#18]).
- **I256 Signed Integer:** Introduced `I256` as a 256-bit signed integer with two's-complement representation, arithmetic, comparison, and arithmetic shift operations ([#18], [#19]).
- **Knuth Long Division:** Implemented Knuth Algorithm D (`divModKnuth`) for 256-bit division, with normalization and the `q_hat` correction loop, plus a fast-path `divModSmall` for divisors fitting in `UInt64` ([#15]).
- **`DivModUtils` Helper:** Added `DivModUtils.divModWord` (128-by-64 word division) used internally by Knuth's quotient-digit estimation ([#19]).
- **Bitwise Module:** Added a dedicated bitwise-operations file for `BigUInt` types — shift left/right, AND, OR, XOR, NOT — used by the upcoming Bitwise opcodes ([#18]).
- **DIV/MOD Opcodes:** Implemented `DIV` (0x04) and `MOD` (0x06) instructions with proper division-by-zero semantics (push zero, do not error) ([#17]).
- **CI: Code Coverage:** Added `.codecov.yml` configuration so coverage reports are published on each push ([#19]).

### Changed
- **Bitwise File Rename:** Corrected the typo `Bifwise.swift` → `Bitwise.swift` introduced in PR #18 ([#19]).
- **Arithmetic Helpers Refactor:** Refactored shared helpers in `PrimitiveTypes/Arithmetic.swift` for cleaner integration of Knuth division and `fullShr` utilities ([#17], [#19]).

### Tests
- **Division Fuzz:** Added a 100 000-iteration fuzz test (`FuzzDivTests`) validating `divRem` correctness against the platform-native `UInt128` ([#17], [#19]).
- **Division Edge Cases:** `DivRemTests` covering divide-by-zero (precondition), divisor > dividend, divisor = 1, multi-word divisors, and `qhat`-adjustment paths ([#15], [#17], [#18]).
- **U512 Coverage:** ~317 LOC of `U512Tests` covering construction, arithmetic, and bit manipulation ([#18]).
- **I256 Coverage:** ~534 LOC of `I256Tests` covering construction, signed arithmetic, comparison, sign-extend, and conversion to/from `U256` ([#18], [#19]).
- **Shift Tests:** Comprehensive shift-left/right test coverage with sign-handling cases for `I256` ([#18]).

## [0.1.0] - 2024-10-22

This is the **initial public release** of `swift-evm` — a Swift-native Ethereum Virtual Machine implementation. It establishes the entire foundation: primitive arithmetic types, the execution machine with status/eval loop, memory and stack subsystems, gas accounting, the opcode dispatch table, and the first wave of arithmetic and shift instructions.

### Added

#### Primitive Types (`PrimitiveTypes` module)
- **`BigUInt` Protocol:** Generic protocol covering arbitrary-width unsigned integers with `numberBytes`, `numberBase`, `BYTES` accessor, `MAX`/`ZERO` constants, hex parsing/encoding, big-endian/little-endian conversions, equality and comparison operators ([#2], [#3], [#10]).
- **`FixedArray` Protocol:** Companion protocol for fixed-size byte arrays (used by hash types) with hex parsing, equality, and zero/max helpers ([#3]).
- **`U256`:** 256-bit unsigned integer (4 × `UInt64` limbs) with full arithmetic, comparison, and bitwise operations ([#2], [#3], [#4], [#10]).
- **`H160`:** 20-byte fixed array representing Ethereum addresses ([#4]).
- **`H256`:** 32-byte fixed array representing hashes, with conversion helpers from/to `H160` ([#5]).
- **Arithmetic Primitives:** Reusable implementations of `overflowAdd`, `overflowSub`, and the multiply-accumulate (`mac`) primitive used across integer types ([#11], [#12]).
- **Shift Operations:** Full implementation of bit-level left/right shifts on `BigUInt` types with correct word/bit boundary handling, plus `U128` shift helpers ([#16]).

#### Interpreter (`Interpreter` module)
- **Opcode Table:** Complete `Opcodes` enum mapping all standard EVM opcodes (0x00–0xFF) with mnemonic names and per-opcode metadata ([#1], [#13], [#14]).
- **`Machine`:** Core EVM execution machine holding program counter, code/data buffers, memory, stack, gas, and an opcode-dispatch table built from function pointers ([#1], [#6], [#7], [#14]).
- **Machine Status & Eval Loop:** `MachineStatus` enum (`Continue`, `Stop`, `Exit*`), `step()` / `evalLoop()` execution control, and structured exit reasons ([#6], [#7]).
- **Memory Subsystem:** Initial `Memory` implementation with byte-addressable buffer, automatic expansion semantics, and integration with the gas layer ([#1], [#2], [#7], [#14]).
- **Stack Subsystem:** `Stack` type with `push`/`pop`/`peek`, the canonical 1024-element depth limit, and structured underflow/overflow errors ([#8]).
- **Gas Accounting:** `Gas` and `GasConstant` modules with `recordCost`, gas tracking, and the canonical EVM gas constants used by the instruction set ([#9], [#12], [#14]).
- **Arithmetic Instructions:**
  - `ADD` (0x01) ([#11]).
  - `MUL` (0x02) ([#13]).
  - `SUB` (0x03) ([#12]).
- **Instruction Modules:** Established `Sources/Interpreter/Instructions/` (Arithmetic, Bitwise) with the canonical pattern of *gas-charge → pop operands → execute → push result* ([#13], [#14]).

### Tests
- **PrimitiveTypes Coverage:** `U256Tests` (~140 LOC), `H160Tests` (~55 LOC), `H256Tests` (~101 LOC), and `CustomBigUIntTests` — BDD-style tests verifying the `BigUInt` protocol contract via a custom 128-bit conformance ([#3], [#4], [#5]).
- **Arithmetic Coverage:** Comprehensive opcode tests for `ADD`, `SUB`, `MUL`, with stack and gas verification — `AddTests` (~190 LOC), `SubTests` (~159 LOC), `MulTests` (~204 LOC), `MacTests` (~282 LOC) ([#11], [#12], [#13], [#14]).
- **Stack & Memory Coverage:** `StackTests` (~413 LOC) and initial `MemoryTests` covering push/pop, expansion, and gas accounting ([#8], [#14]).
- **Opcode Coverage:** `OpcodeTests` (~485 LOC) verifying the opcode table, gas costs, and dispatch correctness ([#10], [#13]).
- **Gas Coverage:** `GasTests` (~294 LOC) for `recordCost` accuracy and edge cases ([#12]).

### CI/Build
- **Swift Toolchain & CI:** Initial `Package.swift` configuration; CI pipeline (`.github/workflows/swift.yaml`) runs the unit-test suite on every push ([#1], [#10]).
- **Quick / Nimble:** Adopted [Quick](https://github.com/Quick/Quick) and [Nimble](https://github.com/Quick/Nimble) for BDD-style testing across the entire test suite ([#3]).
- **README:** Initial project README with architecture overview ([#10]).


<!-- Versions -->
[Unreleased]: https://github.com/mrLSD/swift-evm/compare/v0.8.7...HEAD
[0.8.7]: https://github.com/mrLSD/swift-evm/compare/v0.8.6...v0.8.7
[0.8.6]: https://github.com/mrLSD/swift-evm/compare/v0.8.5...v0.8.6
[0.8.5]: https://github.com/mrLSD/swift-evm/compare/v0.8.4...v0.8.5
[0.8.4]: https://github.com/mrLSD/swift-evm/compare/v0.8.3...v0.8.4
[0.8.3]: https://github.com/mrLSD/swift-evm/compare/v0.8.2...v0.8.3
[0.8.2]: https://github.com/mrLSD/swift-evm/compare/v0.8.1...v0.8.2
[0.8.1]: https://github.com/mrLSD/swift-evm/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/mrLSD/swift-evm/compare/v0.7.4...v0.8.0
[0.7.4]: https://github.com/mrLSD/swift-evm/compare/v0.7.3...v0.7.4
[0.7.3]: https://github.com/mrLSD/swift-evm/compare/v0.7.2...v0.7.3
[0.7.2]: https://github.com/mrLSD/swift-evm/compare/v0.7.1...v0.7.2
[0.7.1]: https://github.com/mrLSD/swift-evm/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/mrLSD/swift-evm/compare/v0.6.21...v0.7.0
[0.6.21]: https://github.com/mrLSD/swift-evm/compare/v0.6.20...v0.6.21
[0.6.20]: https://github.com/mrLSD/swift-evm/compare/v0.6.19...v0.6.20
[0.6.19]: https://github.com/mrLSD/swift-evm/compare/v0.6.18...v0.6.19
[0.6.18]: https://github.com/mrLSD/swift-evm/compare/v0.6.17...v0.6.18
[0.6.17]: https://github.com/mrLSD/swift-evm/compare/v0.6.16...v0.6.17
[0.6.16]: https://github.com/mrLSD/swift-evm/compare/v0.6.15...v0.6.16
[0.6.15]: https://github.com/mrLSD/swift-evm/compare/v0.6.14...v0.6.15
[0.6.14]: https://github.com/mrLSD/swift-evm/compare/v0.6.13...v0.6.14
[0.6.13]: https://github.com/mrLSD/swift-evm/compare/v0.6.12...v0.6.13
[0.6.12]: https://github.com/mrLSD/swift-evm/compare/v0.6.11...v0.6.12
[0.6.11]: https://github.com/mrLSD/swift-evm/compare/v0.6.10...v0.6.11
[0.6.10]: https://github.com/mrLSD/swift-evm/compare/v0.6.9...v0.6.10
[0.6.9]: https://github.com/mrLSD/swift-evm/compare/v0.6.8...v0.6.9
[0.6.8]: https://github.com/mrLSD/swift-evm/compare/v0.6.7...v0.6.8
[0.6.7]: https://github.com/mrLSD/swift-evm/compare/v0.6.6...v0.6.7
[0.6.6]: https://github.com/mrLSD/swift-evm/compare/v0.6.5...v0.6.6
[0.6.5]: https://github.com/mrLSD/swift-evm/compare/v0.6.4...v0.6.5
[0.6.4]: https://github.com/mrLSD/swift-evm/compare/v0.6.3...v0.6.4
[0.6.3]: https://github.com/mrLSD/swift-evm/compare/v0.6.2...v0.6.3
[0.6.2]: https://github.com/mrLSD/swift-evm/compare/v0.6.1...v0.6.2
[0.6.1]: https://github.com/mrLSD/swift-evm/compare/v0.6.0...v0.6.1
[0.6.0]: https://github.com/mrLSD/swift-evm/compare/v0.5.26...v0.6.0
[0.5.26]: https://github.com/mrLSD/swift-evm/compare/v0.5.25...v0.5.26
[0.5.25]: https://github.com/mrLSD/swift-evm/compare/v0.5.24...v0.5.25
[0.5.24]: https://github.com/mrLSD/swift-evm/compare/v0.5.23...v0.5.24
[0.5.23]: https://github.com/mrLSD/swift-evm/compare/v0.5.22...v0.5.23
[0.5.22]: https://github.com/mrLSD/swift-evm/compare/v0.5.21...v0.5.22
[0.5.21]: https://github.com/mrLSD/swift-evm/compare/v0.5.20...v0.5.21
[0.5.20]: https://github.com/mrLSD/swift-evm/compare/v0.5.19...v0.5.20
[0.5.19]: https://github.com/mrLSD/swift-evm/compare/v0.5.18...v0.5.19  
[0.5.18]: https://github.com/mrLSD/swift-evm/compare/v0.5.17...v0.5.18
[0.5.17]: https://github.com/mrLSD/swift-evm/compare/v0.5.16...v0.5.17
[0.5.16]: https://github.com/mrLSD/swift-evm/compare/v0.5.15...v0.5.16
[0.5.15]: https://github.com/mrLSD/swift-evm/compare/v0.5.14...v0.5.15
[0.5.14]: https://github.com/mrLSD/swift-evm/compare/v0.5.13...v0.5.14
[0.5.13]: https://github.com/mrLSD/swift-evm/compare/v0.5.12...v0.5.13
[0.5.12]: https://github.com/mrLSD/swift-evm/compare/v0.5.11...v0.5.12
[0.5.11]: https://github.com/mrLSD/swift-evm/compare/v0.5.10...v0.5.11
[0.5.10]: https://github.com/mrLSD/swift-evm/compare/v0.5.9...v0.5.10
[0.5.9]: https://github.com/mrLSD/swift-evm/compare/v0.5.8...v0.5.9
[0.5.8]: https://github.com/mrLSD/swift-evm/compare/v0.5.7...v0.5.8
[0.5.7]: https://github.com/mrLSD/swift-evm/compare/v0.5.6...v0.5.7
[0.5.6]: https://github.com/mrLSD/swift-evm/compare/v0.5.5...v0.5.6
[0.5.5]: https://github.com/mrLSD/swift-evm/compare/v0.5.4...v0.5.5
[0.5.4]: https://github.com/mrLSD/swift-evm/compare/v0.5.3...v0.5.4
[0.5.3]: https://github.com/mrLSD/swift-evm/compare/v0.5.2...v0.5.3
[0.5.2]: https://github.com/mrLSD/swift-evm/compare/v0.5.1...v0.5.2
[0.5.1]: https://github.com/mrLSD/swift-evm/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/mrLSD/swift-evm/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/mrLSD/swift-evm/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/mrLSD/swift-evm/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/mrLSD/swift-evm/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/mrLSD/swift-evm/releases/tag/v0.1.0

<!-- PRs -->
[#154]: https://github.com/mrLSD/swift-evm/pull/154
[#153]: https://github.com/mrLSD/swift-evm/pull/153
[#152]: https://github.com/mrLSD/swift-evm/pull/152
[#151]: https://github.com/mrLSD/swift-evm/pull/151
[#150]: https://github.com/mrLSD/swift-evm/pull/150
[#149]: https://github.com/mrLSD/swift-evm/pull/149
[#147]: https://github.com/mrLSD/swift-evm/pull/147
[#146]: https://github.com/mrLSD/swift-evm/pull/146
[#144]: https://github.com/mrLSD/swift-evm/pull/144
[#143]: https://github.com/mrLSD/swift-evm/pull/143
[#141]: https://github.com/mrLSD/swift-evm/pull/141
[#139]: https://github.com/mrLSD/swift-evm/pull/139
[#137]: https://github.com/mrLSD/swift-evm/pull/137
[#136]: https://github.com/mrLSD/swift-evm/pull/136
[#134]: https://github.com/mrLSD/swift-evm/pull/134
[#132]: https://github.com/mrLSD/swift-evm/pull/132
[#130]: https://github.com/mrLSD/swift-evm/pull/130
[#128]: https://github.com/mrLSD/swift-evm/pull/128
[#126]: https://github.com/mrLSD/swift-evm/pull/126
[#125]: https://github.com/mrLSD/swift-evm/pull/125
[#124]: https://github.com/mrLSD/swift-evm/pull/124
[#123]: https://github.com/mrLSD/swift-evm/pull/123
[#121]: https://github.com/mrLSD/swift-evm/pull/121
[#119]: https://github.com/mrLSD/swift-evm/pull/119
[#117]: https://github.com/mrLSD/swift-evm/pull/117
[#115]: https://github.com/mrLSD/swift-evm/pull/115
[#113]: https://github.com/mrLSD/swift-evm/pull/113
[#111]: https://github.com/mrLSD/swift-evm/pull/111
[#109]: https://github.com/mrLSD/swift-evm/pull/109
[#107]: https://github.com/mrLSD/swift-evm/pull/107
[#105]: https://github.com/mrLSD/swift-evm/pull/105
[#103]: https://github.com/mrLSD/swift-evm/pull/103
[#101]: https://github.com/mrLSD/swift-evm/pull/101
[#99]: https://github.com/mrLSD/swift-evm/pull/99
[#97]: https://github.com/mrLSD/swift-evm/pull/97
[#95]: https://github.com/mrLSD/swift-evm/pull/95
[#93]: https://github.com/mrLSD/swift-evm/pull/93
[#91]: https://github.com/mrLSD/swift-evm/pull/91
[#89]: https://github.com/mrLSD/swift-evm/pull/89
[#87]: https://github.com/mrLSD/swift-evm/pull/87
[#85]: https://github.com/mrLSD/swift-evm/pull/85
[#83]: https://github.com/mrLSD/swift-evm/pull/83
[#80]: https://github.com/mrLSD/swift-evm/pull/80
[#79]: https://github.com/mrLSD/swift-evm/pull/79
[#78]: https://github.com/mrLSD/swift-evm/pull/78
[#76]: https://github.com/mrLSD/swift-evm/pull/76
[#74]: https://github.com/mrLSD/swift-evm/pull/74
[#73]: https://github.com/mrLSD/swift-evm/pull/73
[#72]: https://github.com/mrLSD/swift-evm/pull/72
[#70]: https://github.com/mrLSD/swift-evm/pull/70
[#69]: https://github.com/mrLSD/swift-evm/pull/69
[#67]: https://github.com/mrLSD/swift-evm/pull/67
[#66]: https://github.com/mrLSD/swift-evm/pull/66
[#64]: https://github.com/mrLSD/swift-evm/pull/64
[#63]: https://github.com/mrLSD/swift-evm/pull/63
[#62]: https://github.com/mrLSD/swift-evm/pull/62
[#61]: https://github.com/mrLSD/swift-evm/pull/61
[#59]: https://github.com/mrLSD/swift-evm/pull/59
[#57]: https://github.com/mrLSD/swift-evm/pull/57
[#56]: https://github.com/mrLSD/swift-evm/pull/56
[#55]: https://github.com/mrLSD/swift-evm/pull/55
[#54]: https://github.com/mrLSD/swift-evm/pull/54
[#53]: https://github.com/mrLSD/swift-evm/pull/53
[#52]: https://github.com/mrLSD/swift-evm/pull/52
[#51]: https://github.com/mrLSD/swift-evm/pull/51
[#50]: https://github.com/mrLSD/swift-evm/pull/50
[#49]: https://github.com/mrLSD/swift-evm/pull/49
[#48]: https://github.com/mrLSD/swift-evm/pull/48
[#47]: https://github.com/mrLSD/swift-evm/pull/47
[#46]: https://github.com/mrLSD/swift-evm/pull/46
[#45]: https://github.com/mrLSD/swift-evm/pull/45
[#44]: https://github.com/mrLSD/swift-evm/pull/44
[#43]: https://github.com/mrLSD/swift-evm/pull/43
[#42]: https://github.com/mrLSD/swift-evm/pull/42
[#41]: https://github.com/mrLSD/swift-evm/pull/41
[#40]: https://github.com/mrLSD/swift-evm/pull/40
[#39]: https://github.com/mrLSD/swift-evm/pull/39
[#38]: https://github.com/mrLSD/swift-evm/pull/38
[#37]: https://github.com/mrLSD/swift-evm/pull/37
[#36]: https://github.com/mrLSD/swift-evm/pull/36
[#35]: https://github.com/mrLSD/swift-evm/pull/35
[#34]: https://github.com/mrLSD/swift-evm/pull/34
[#33]: https://github.com/mrLSD/swift-evm/pull/33
[#32]: https://github.com/mrLSD/swift-evm/pull/32
[#31]: https://github.com/mrLSD/swift-evm/pull/31
[#30]: https://github.com/mrLSD/swift-evm/pull/30
[#29]: https://github.com/mrLSD/swift-evm/pull/29
[#28]: https://github.com/mrLSD/swift-evm/pull/28
[#27]: https://github.com/mrLSD/swift-evm/pull/27
[#26]: https://github.com/mrLSD/swift-evm/pull/26
[#25]: https://github.com/mrLSD/swift-evm/pull/25
[#24]: https://github.com/mrLSD/swift-evm/pull/24
[#23]: https://github.com/mrLSD/swift-evm/pull/23
[#22]: https://github.com/mrLSD/swift-evm/pull/22
[#21]: https://github.com/mrLSD/swift-evm/pull/21
[#20]: https://github.com/mrLSD/swift-evm/pull/20
[#19]: https://github.com/mrLSD/swift-evm/pull/19
[#18]: https://github.com/mrLSD/swift-evm/pull/18
[#17]: https://github.com/mrLSD/swift-evm/pull/17
[#16]: https://github.com/mrLSD/swift-evm/pull/16
[#15]: https://github.com/mrLSD/swift-evm/pull/15
[#14]: https://github.com/mrLSD/swift-evm/pull/14
[#13]: https://github.com/mrLSD/swift-evm/pull/13
[#12]: https://github.com/mrLSD/swift-evm/pull/12
[#11]: https://github.com/mrLSD/swift-evm/pull/11
[#10]: https://github.com/mrLSD/swift-evm/pull/10
[#9]: https://github.com/mrLSD/swift-evm/pull/9
[#8]: https://github.com/mrLSD/swift-evm/pull/8
[#7]: https://github.com/mrLSD/swift-evm/pull/7
[#6]: https://github.com/mrLSD/swift-evm/pull/6
[#5]: https://github.com/mrLSD/swift-evm/pull/5
[#4]: https://github.com/mrLSD/swift-evm/pull/4
[#3]: https://github.com/mrLSD/swift-evm/pull/3
[#2]: https://github.com/mrLSD/swift-evm/pull/2
[#1]: https://github.com/mrLSD/swift-evm/pull/1
