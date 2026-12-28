// NOTE: we're testing each opcode separately. And it includes be default
// each step of Machine eval loop.

import Foundation
@testable import Interpreter
import Nimble
import PrimitiveTypes

class TestHandler: InterpreterHandler {
    static let address1: H160 = try! .fromString(hex: "9A6402EEa6d967dBd7609346c11A1702Db4E5001").get()
    static let address2: H160 = try! .fromString(hex: "9A6402EEa6d967dBd7609346c11A1702Db4E5002").get()
    static let address3: H160 = try! .fromString(hex: "9A6402EEa6d967dBd7609346c11A1702Db4E5003").get()
    static let testGasPrice: U256 = .init(from: 123)
    var logs: [Log] = []
    var accessedAddresses: Set<H160> = []
    var accessedStorage: Set<MemoryState.Storage> = []
    var isStorageColdRequests: [MemoryState.Storage] = []
    var warmStorageRequests: [MemoryState.Storage] = []
    var isColdRequests: [H160] = []
    var warmTargetRequests: [H160] = []
    var balanceRequests: [H160] = []
    var codes: [H160: [UInt8]] = [:]
    var codeRequests: [H160] = []
    var codeHashes: [H160: H256] = [:]
    var codeHashRequests: [H160] = []
    var storages: [H160: [H256: H256]] = [:]
    var storageRequests: [(address: H160, index: H256)] = []
    var originalStorages: [H160: [H256: H256]] = [:]
    var originalStorageRequests: [(address: H160, index: H256)] = []
    var setStorageRequests: [(address: H160, index: H256, value: H256)] = []
    var tstorages: [H160: [H256: U256]] = [:]
    var tloadRequests: [(address: H160, index: H256)] = []
    var tstoreRequests: [(address: H160, index: H256, value: U256)] = []
    var blobVersionedHashes: [U256] = []
    var blobHashRequests: [UInt] = []
    var blockGasLimitValue = U256(from: 30_000_000)
    var blockGasLimitRequests = 0
    var blockBaseFeePerGasValue = U256(from: 7)
    var blockBaseFeePerGasRequests = 0
    var blobBaseFeeValue: U128? = U128(from: 7)
    var blobBaseFeeRequests = 0
    var blockTimestampValue = U256(from: 1_700_000_123)
    var blockTimestampRequests = 0
    var blockNumberValue = U256(from: 20_000_123)
    var blockNumberRequests = 0
    var blockHashes: [U256: H256] = [:]
    var blockHashRequests: [U256] = []
    var blockDifficultyValue = U256(from: 999)
    var blockDifficultyRequests = 0
    var blockRandomnessValue: H256? = H256(from: U256(from: 22))
    var blockRandomnessRequests = 0

    func beforeOpcodeExecution(machine: Machine, opcode: Opcode?) -> Machine.ExitError? {
        return nil
    }

    func isCold(address: H160) -> Bool {
        isColdRequests.append(address)
        return !accessedAddresses.contains(address)
    }

    func warmTarget(address: H160) {
        warmTargetRequests.append(address)
        accessedAddresses.insert(address)
    }

    func isCold(address: H160, index: H256) -> Bool {
        let slot = MemoryState.Storage(address: address, index: index)
        isStorageColdRequests.append(slot)
        return !accessedStorage.contains(slot)
    }

    func warmTarget(address: H160, index: H256) {
        let slot = MemoryState.Storage(address: address, index: index)
        warmStorageRequests.append(slot)
        accessedStorage.insert(slot)
    }

    func balance(address: H160) -> U256 {
        balanceRequests.append(address)
        switch address {
        case Self.address1:
            return U256(from: 5)
        case Self.address2:
            return U256(from: 10)
        default:
            return U256.ZERO
        }
    }

    func code(address: H160) -> [UInt8] {
        codeRequests.append(address)
        return codes[address] ?? []
    }

    func codeHash(address: H160) -> H256 {
        codeHashRequests.append(address)
        return codeHashes[address] ?? .ZERO
    }

    func gasPrice() -> U256 {
        Self.testGasPrice
    }

    func storage(address: H160, index: H256) -> H256 {
        storageRequests.append((address, index))
        return storages[address]?[index] ?? .ZERO
    }

    func tload(address: H160, index: H256) -> U256 {
        tloadRequests.append((address, index))
        return tstorages[address]?[index] ?? .ZERO
    }

    func originalStorage(address: H160, index: H256) -> H256 {
        originalStorageRequests.append((address, index))
        return originalStorages[address]?[index] ?? .ZERO
    }

    func setStorage(address: H160, index: H256, value: H256) {
        setStorageRequests.append((address, index, value))
        storages[address, default: [:]][index] = value
    }

    func tstore(address: H160, index: H256, value: U256) {
        tstoreRequests.append((address, index, value))
        tstorages[address, default: [:]][index] = value
    }

    func getBlobHash(index: UInt) -> U256? {
        blobHashRequests.append(index)
        guard index < UInt(blobVersionedHashes.count) else { return nil }
        return blobVersionedHashes[Int(index)]
    }

    func origin() -> H160 {
        Self.address1
    }

    func chainId() -> U256 {
        U256(from: 33)
    }

    func coinbase() -> H160 {
        Self.address2
    }

    func blockHash(number: U256) -> H256? {
        blockHashRequests.append(number)
        return blockHashes[number]
    }

    func blockTimestamp() -> U256 {
        blockTimestampRequests += 1
        return blockTimestampValue
    }

    func blockNumber() -> U256 {
        blockNumberRequests += 1
        return blockNumberValue
    }

    func blockDifficulty() -> U256 {
        blockDifficultyRequests += 1
        return blockDifficultyValue
    }

    func blockRandomness() -> H256? {
        blockRandomnessRequests += 1
        return blockRandomnessValue
    }

    func blockGasLimit() -> U256 {
        blockGasLimitRequests += 1
        return blockGasLimitValue
    }

    func blockBaseFeePerGas() -> U256 {
        blockBaseFeePerGasRequests += 1
        return blockBaseFeePerGasValue
    }

    func blobBaseFee() -> U128? {
        blobBaseFeeRequests += 1
        return blobBaseFeeValue
    }

    func isStatic() -> Bool {
        false
    }

    func log(address: H160, topics: [H256], data: [UInt8]) {
        logs.append(Log(address: address, topics: topics, data: data))
    }
}

/// A handler for calls that forbid state changes.
class StaticHandler: TestHandler {
    override func isStatic() -> Bool {
        true
    }
}

enum TestMachine {
    static func defaultContext() -> Machine.Context {
        Machine.Context(targetAddress: H160.ZERO, callerAddress: H160.ZERO, callValue: U256.ZERO)
    }

    /// Creates a single-opcode Prague machine with optional call data and the default call context.
    static func machine(data: [UInt8] = [], opcode: Opcode, gasLimit: UInt64) -> Machine {
        Machine(data: data, code: [opcode.rawValue], gasLimit: gasLimit, memoryLimit: .max, context: defaultContext(), handler: TestHandler(), hardFork: .Prague)
    }

    /// Creates a machine from an opcode sequence and optional call data.
    /// Tests can select a fork and memory limit explicitly. By default they use Prague and leave memory unlimited.
    static func machine(data: [UInt8] = [], opcodes code: [Opcode], gasLimit: UInt64, memoryLimit: UInt = .max, hardFork: HardFork = .Prague) -> Machine {
        Machine(data: data, code: code.map(\.rawValue), gasLimit: gasLimit, memoryLimit: memoryLimit, context: defaultContext(), handler: TestHandler(), hardFork: hardFork)
    }

    /// Creates a machine from raw bytecode, including PUSH data and unknown opcodes.
    static func machine(rawCode code: [UInt8], gasLimit: UInt64, hardFork: HardFork = .Prague) -> Machine {
        Machine(data: [], code: code, gasLimit: gasLimit, memoryLimit: .max, context: defaultContext(), handler: TestHandler(), hardFork: hardFork)
    }

    static func machineWithContext(opcode: Opcode, gasLimit: UInt64, context: Machine.Context) -> Machine {
        Machine(data: [], code: [opcode.rawValue], gasLimit: gasLimit, memoryLimit: .max, context: context, handler: TestHandler(), hardFork: .Prague)
    }

    static func machine(opcode: Opcode, gasLimit: UInt64, context: Machine.Context, hardFork: HardFork) -> Machine {
        Machine(data: [], code: [opcode.rawValue], gasLimit: gasLimit, memoryLimit: 32000, context: context, handler: TestHandler(), hardFork: hardFork)
    }

    static func machine(opcodes code: [Opcode], gasLimit: UInt64, context: Machine.Context, hardFork: HardFork) -> Machine {
        Machine(data: [], code: code.map(\.rawValue), gasLimit: gasLimit, memoryLimit: 32000, context: context, handler: TestHandler(), hardFork: hardFork)
    }
}

func expectBinaryOpcode(_ opcode: Opcode, _ first: U256, _ second: U256, result: U256, gas: UInt64, fork: HardFork) {
    let m = TestMachine.machine(opcodes: [opcode], gasLimit: gas, memoryLimit: 0, hardFork: fork)
    m.stackPush(value: second)
    m.stackPush(value: first)

    m.evalLoop()

    let input = "\(opcode)(\(first), \(second)) on \(fork)"
    expect(m.machineStatus).to(equal(.Exit(.Success(.Stop))), description: input)
    expect(m.stack.data).to(equal([result]), description: input)
    expect(m.gas.remaining).to(equal(0), description: input)
    expect(m.pc).to(equal(1), description: input)
    #if TRACING
    expect(m.trace.data.first?.opcode).to(equal(opcode), description: input)
    expect(m.trace.data.first?.tracedGas?.used).to(equal(gas), description: input)
    #if TRACE_STACK_INOUT
    expect(m.trace.data.first?.stackOut).to(equal([first, second]), description: input)
    expect(m.trace.data.first?.stackIn).to(equal([result]), description: input)
    #endif
    #endif
}

func withStandardErrorRedirected(to writeStream: FileHandle, action: () -> Void) {
    let originalStderr = dup(fileno(stderr))
    dup2(writeStream.fileDescriptor, fileno(stderr))
    action()
    fflush(stderr)
    dup2(originalStderr, fileno(stderr))
    close(originalStderr)
}

func captureStandardError(action: () -> Void) -> String {
    let pipe = Pipe()
    let writeHandle = pipe.fileHandleForWriting
    let readHandle = pipe.fileHandleForReading

    defer { readHandle.closeFile() }

    do {
        defer { writeHandle.closeFile() }

        withStandardErrorRedirected(to: writeHandle) {
            action()
        }
    }

    let data = readHandle.readDataToEndOfFile()

    return String(data: data, encoding: .utf8) ?? ""
}

#if TRACING
func captureStandardOutput(action: () -> Void) -> String {
    let pipe = Pipe()
    fflush(stdout)
    let original = dup(fileno(stdout))
    dup2(pipe.fileHandleForWriting.fileDescriptor, fileno(stdout))
    action()
    fflush(stdout)
    dup2(original, fileno(stdout))
    close(original)
    pipe.fileHandleForWriting.closeFile()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    pipe.fileHandleForReading.closeFile()
    return String(data: data, encoding: .utf8) ?? ""
}
#endif
