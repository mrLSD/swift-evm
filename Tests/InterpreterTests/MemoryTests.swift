@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class FailingAllocationMemory: Memory {
    var failAllocations = false
    var allocationSizes: [Int] = []

    override func allocateBuffer(byteCount: Int) -> UnsafeMutableRawPointer? {
        allocationSizes.append(byteCount)
        return failAllocations ? nil : super.allocateBuffer(byteCount: byteCount)
    }

    override func reallocateBuffer(_ buffer: UnsafeMutableRawPointer, byteCount: Int) -> UnsafeMutableRawPointer? {
        allocationSizes.append(byteCount)
        guard !failAllocations else { return nil }
        let resized = super.reallocateBuffer(buffer, byteCount: byteCount)
        // Make missing zero-fill observable even when realloc returns fresh zeroed pages.
        resized?.advanced(by: effectiveLength).initializeMemory(as: UInt8.self, repeating: 0xAA, count: byteCount - effectiveLength)
        return resized
    }
}

final class InterpreterMemorySpec: QuickSpec {
    override class func spec() {
        describe("Interpreter Memory") {
            context("rounded capacity limits") {
                it("accepts only whole-word capacities within the limit") {
                    for limit: UInt in [0, 1, 31, 32, 33, 63, 64, 65] {
                        for end in [0, 1, 31, 32, 33, 63, 64, 65, 96] {
                            let memory = Memory(limit: limit)
                            let capacity = (end + 31) / 32 * 32
                            let fits = capacity <= limit
                            expect(memory.resize(end: end)).to(equal(fits), description: "limit=\(limit), end=\(end)")
                            expect(memory.effectiveLength).to(equal(fits ? capacity : 0))
                        }
                    }
                }

                it("keeps a limit up to Int.max and treats a larger one as unlimited") {
                    let largest = UInt(Int.max)
                    let cases: [(requested: UInt, stored: Int)] = [
                        (largest - 1, Int.max - 1), (largest, Int.max), (largest + 1, Int.max), (.max, Int.max),
                    ]
                    for (requested, stored) in cases {
                        let memory = Memory(limit: requested)
                        expect(memory.limit).to(equal(stored), description: "requested \(requested)")
                        // The largest multiple of 32 that fits in Int.
                        expect(memory.capacityLimit).to(equal(Int.max - 31), description: "requested \(requested)")
                        // A limit that wrapped to a negative value would reject any growth.
                        expect(memory.resize(end: 33)).to(beTrue(), description: "requested \(requested)")
                        expect(memory.effectiveLength).to(equal(64), description: "requested \(requested)")
                    }
                }

                it("preserves existing data when the next word exceeds the limit") {
                    let memory = Memory(limit: 33)
                    expect(memory.set(offset: 0, value: [0xAB], size: 32)).to(beSuccess())
                    expect(memory.resize(end: 33)).to(beFalse())
                    expect(memory.resize(end: 32)).to(beTrue())
                    expect(memory.resize(end: 0)).to(beTrue())
                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([0xAB] + [UInt8](repeating: 0, count: 31)))
                }

                it("reports limit errors consistently from checked writes and copies") {
                    let memory = Memory(limit: 33)
                    expect(memory.set(offset: 0, value: [0xAB], size: 32)).to(beSuccess())
                    expect(memory.set(offset: 1, word: .MAX)).to(beFailure(equal(.Error(.MemoryOperation(.SetLimitExceeded)))))
                    expect(memory.set(offset: 32, value: [0xCD], size: 1)).to(beFailure(equal(.Error(.MemoryOperation(.SetLimitExceeded)))))
                    expect(memory.copy(srcOffset: 0, dstOffset: 32, size: 1)).to(beFailure(equal(.Error(.MemoryOperation(.CopyLimitExceeded)))))
                    expect(memory.copyData(memoryOffset: 32, dataOffset: 0, size: 1, data: [0xCD])).to(beFailure(equal(.Error(.MemoryOperation(.CopyDataLimitExceeded)))))
                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([0xAB] + [UInt8](repeating: 0, count: 31)))
                    expect(memory.set(offset: 1, value: [], size: 31)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 32)).to(equal([0xAB] + [UInt8](repeating: 0, count: 31)))
                }

                it("rejects limits and rounding overflow before calling the allocator") {
                    let bounded = FailingAllocationMemory(limit: 33)
                    expect(bounded.resize(end: 33)).to(beFalse())
                    expect(bounded.resize(end: 64)).to(beFalse())
                    expect(bounded.allocationSizes).to(beEmpty())
                    expect(bounded.resize(end: 32)).to(beTrue())
                    expect(bounded.resize(end: 33)).to(beFalse())
                    expect(bounded.allocationSizes).to(equal([32]))

                    let unlimited = FailingAllocationMemory(limit: .max)
                    for end in [Int.max - 30, Int.max] {
                        expect(unlimited.resize(end: end)).to(beFalse())
                    }
                    expect(unlimited.allocationSizes).to(beEmpty())
                }
            }

            context("access to expanded ranges") {
                it("reads unaligned ranges without changing memory and writes only the requested byte") {
                    let memory = Memory(limit: 64)
                    expect(memory.set(offset: 0, value: Array(0 ..< 64), size: 64)).to(beSuccess())
                    for offset in [0, 1, 7, 31, 32, 63] {
                        let bytes = memory.withUnsafeBytes(offset: offset, size: 64 - offset) { Array($0) }
                        expect(bytes).to(equal(Array(UInt8(offset) ..< 64)))
                    }
                    var expected = Array(UInt8(0) ..< 64)
                    for offset in [0, 31, 32, 63] {
                        memory.writeByte(offset: offset, 0xAB)
                        expected[offset] = 0xAB
                        expect(memory.get(offset: 0, size: 64)).to(equal(expected))
                    }
                    expect(memory.effectiveLength).to(equal(64))
                }

                it("copies input bytes and zero-fills missing data without touching neighboring bytes") {
                    let cases: [(data: [UInt8], offset: Int, expected: [UInt8])] = [
                        ([1, 2, 3, 4, 5], 0, [1, 2, 3, 4, 5]),
                        ([1, 2, 3], 1, [2, 3, 0, 0, 0]),
                        ([1, 2, 3], 3, [0, 0, 0, 0, 0]),
                        ([1, 2, 3], Int.max, [0, 0, 0, 0, 0]),
                        ([], 0, [0, 0, 0, 0, 0]),
                    ]
                    for testCase in cases {
                        let memory = Memory(limit: 32)
                        expect(memory.set(offset: 0, value: [UInt8](repeating: 0xEE, count: 32), size: 32)).to(beSuccess())
                        memory.writeData(offset: 1, size: 5, from: testCase.data, dataOffset: testCase.offset)
                        expect(memory.get(offset: 0, size: 32)).to(equal([0xEE] + testCase.expected + [UInt8](repeating: 0xEE, count: 26)))
                    }
                }

                it("rejects invalid read and write ranges with the specific contract message") {
                    for initialized in [false, true] {
                        let memory = Memory(limit: 64)
                        if initialized { expect(memory.resize(end: 64)).to(beTrue()) }
                        for (offset, size) in [(-1, 1), (0, 0), (0, -1), (64, 1), (63, 2), (Int.max, 1)] {
                            expect(captureStandardError {
                                expect { memory.withUnsafeBytes(offset: offset, size: size) { _ in () } }.to(throwAssertion())
                            }).to(contain("Byte read requires an allocated range."))
                            expect(captureStandardError {
                                expect { memory.writeData(offset: offset, size: size, from: [1], dataOffset: 0) }.to(throwAssertion())
                            }).to(contain("Data write requires an allocated range."))
                        }

                        for offset in [-1, 33, Int.max] {
                            expect(captureStandardError {
                                expect { memory.writeWord(offset: offset, .MAX) }.to(throwAssertion())
                            }).to(contain("Word write requires 32 allocated bytes."))
                        }

                        for offset in [-1, 64, Int.max] {
                            expect(captureStandardError {
                                expect { memory.writeByte(offset: offset, 1) }.to(throwAssertion())
                            }).to(contain("Byte write requires an allocated byte."))
                        }
                    }
                    let memory = Memory(limit: 32)
                    expect(memory.resize(end: 32)).to(beTrue())
                    expect(captureStandardError {
                        expect { memory.writeData(offset: 0, size: 1, from: [1], dataOffset: -1) }.to(throwAssertion())
                    }).to(contain("Data offsets must be nonnegative."))
                }
            }

            context("word access") {
                it("stores and loads unaligned words without touching neighboring bytes") {
                    let word = U256(from: [0x18191A1B1C1D1E1F, 0x1011121314151617, 0x08090A0B0C0D0E0F, 0x0001020304050607])
                    for offset in [0, 1, 7, 8, 31, 32, 33] {
                        let memory = Memory(limit: UInt((offset + 64) / 32 * 32))
                        expect(memory.set(offset: 0, value: [UInt8](repeating: 0xEE, count: offset + 33), size: offset + 33)).to(beSuccess())
                        expect(memory.set(offset: offset, word: word)).to(beSuccess())
                        expect(memory.get(offset: 0, size: offset + 33)).to(equal([UInt8](repeating: 0xEE, count: offset) + Array(0 ..< 32) + [0xEE]))
                        expect(memory.getWord(offset: offset)).to(equal(word))
                    }

                    let memory = Memory(limit: 64)
                    expect(memory.set(offset: 32, word: .MAX)).to(beSuccess())
                    expect(memory.getWord(offset: 0)).to(equal(.ZERO))
                    expect(memory.getWord(offset: 32)).to(equal(.MAX))
                    expect(memory.set(offset: 33, word: .ZERO)).to(beFailure(equal(.Error(.MemoryOperation(.SetLimitExceeded)))))
                    expect(memory.getWord(offset: 32)).to(equal(.MAX))
                }

                it("rejects word access outside its precondition domain") {
                    let memory = Memory(limit: .max)
                    for offset in [-1, 0, Int.max] {
                        expect(captureStandardError {
                            expect { _ = memory.getWord(offset: offset) }.to(throwAssertion())
                        }).to(contain("Word read requires 32 allocated bytes"), description: "offset \(offset)")
                    }
                    expect(captureStandardError {
                        expect { _ = memory.set(offset: -1, word: .ZERO) }.to(throwAssertion())
                    }).to(contain("Memory offsets must be nonnegative"))
                }
            }

            context("allocation failure") {
                it("preserves length and contents when allocation or reallocation fails, and can retry") {
                    let memory = FailingAllocationMemory(limit: .max)
                    memory.failAllocations = true
                    expect(memory.resize(end: 1)).to(beFalse())
                    expect(memory.effectiveLength).to(equal(0))
                    expect(memory.get(offset: 0, size: 1)).to(equal([0]))

                    memory.failAllocations = false
                    let original = [UInt8](1 ... 32)
                    let write = memory.set(offset: 0, value: original, size: original.count)
                    expect(write).to(beSuccess())
                    memory.failAllocations = true
                    expect(memory.resize(end: 33)).to(beFalse())
                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 33)).to(equal(original + [0]))

                    memory.failAllocations = false
                    let retried = memory.resize(end: 33)
                    expect(retried).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 0, size: 64)).to(equal(original + [UInt8](repeating: 0, count: 32)))
                    expect(memory.allocationSizes).to(equal([32, 32, 64, 64]))
                }

                it("clears the entire extension when it is larger than the original allocation") {
                    let memory = FailingAllocationMemory(limit: .max)
                    let original = [UInt8](1 ... 32)
                    let write = memory.set(offset: 0, value: original, size: original.count)
                    expect(write).to(beSuccess())

                    let resized = memory.resize(end: 65)

                    expect(resized).to(beTrue())
                    expect(memory.effectiveLength).to(equal(96))
                    expect(memory.allocationSizes).to(equal([32, 96]))
                    expect(memory.get(offset: 0, size: 96)).to(equal(original + [UInt8](repeating: 0, count: 64)))
                }

                it("propagates write and copy allocation failures without modifying existing bytes") {
                    let operations: [(Memory) -> Result<Void, Machine.ExitReason>] = [
                        { $0.set(offset: 32, value: [0xCD], size: 1) },
                        { $0.set(offset: 32, word: .MAX) },
                        { $0.copy(srcOffset: 0, dstOffset: 32, size: 1) },
                        { $0.copyData(memoryOffset: 32, dataOffset: 0, size: 1, data: [0xCD]) },
                    ]
                    for operation in operations {
                        for initialized in [false, true] {
                            let memory = FailingAllocationMemory(limit: .max)
                            if initialized {
                                expect(memory.set(offset: 0, value: [0xAB], size: 1)).to(beSuccess())
                            }
                            memory.failAllocations = true
                            expect(operation(memory)).to(beFailure(equal(.Fatal(.ReadMemory))))
                            expect(memory.effectiveLength).to(equal(initialized ? 32 : 0))
                            expect(memory.get(offset: 0, size: 1)).to(equal([initialized ? 0xAB : 0]))
                        }
                    }
                }
            }

            context("initialization") {
                it("should have a length of 0 after initialization") {
                    let memory = Memory(limit: 100)
                    expect(memory.effectiveLength).to(equal(0))
                }
            }

            context("length after resize") {
                it("should return the correct length for double resize with same length") {
                    let memory = Memory(limit: 100)
                    expect(memory.effectiveLength).to(equal(0))

                    let res = memory.resize(end: 50)
                    expect(res).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))

                    let res2 = memory.resize(end: 50)
                    expect(res2).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                }

                it("should return the correct length for double resize with different length") {
                    let memory = Memory(limit: 100)
                    expect(memory.effectiveLength).to(equal(0))

                    let res = memory.resize(end: 50)
                    expect(res).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))

                    let res2 = memory.resize(end: 70)
                    expect(res2).to(beTrue())
                    expect(memory.effectiveLength).to(equal(96))
                }
            }

            context("resize offset") {
                it("accepts an empty range at any offset without allocating") {
                    for initialized in [false, true] {
                        let memory = FailingAllocationMemory(limit: 32)
                        if initialized { expect(memory.resize(end: 32)).to(beTrue()) }
                        memory.failAllocations = true

                        for offset in [0, 32, 1000, Int.max] {
                            let resized = memory.resize(offset: offset, size: 0)
                            expect(resized).to(beTrue(), description: "initialized=\(initialized), offset=\(offset)")
                        }

                        expect(memory.effectiveLength).to(equal(initialized ? 32 : 0))
                        expect(memory.allocationSizes).to(equal(initialized ? [32] : []))
                    }
                }

                it("should increase the size and fill new bytes with zeros") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 30, size: 10)
                    expect(res1).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 30, size: 10)).to(equal([UInt8](repeating: 0, count: 10)))
                }

                it("double resize") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 30, size: 10)
                    expect(res1).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 30, size: 10)).to(equal([UInt8](repeating: 0, count: 10)))

                    let res2 = memory.resize(offset: 50, size: 10)
                    expect(res2).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 50, size: 10)).to(equal([UInt8](repeating: 0, count: 10)))

                    let res3 = memory.resize(offset: 60, size: 10)
                    expect(res3).to(beTrue())
                    expect(memory.effectiveLength).to(equal(96))
                    expect(memory.get(offset: 50, size: 10)).to(equal([UInt8](repeating: 0, count: 10)))
                }

                it("should not decrease the size") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 30, size: 10)
                    expect(res1).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 30, size: 10)).to(equal([UInt8](repeating: 0, count: 10)))

                    let res2 = memory.resize(offset: 0, size: 10)
                    expect(res2).to(equal(true))
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 0, size: 10)).to(equal([UInt8](repeating: 0, count: 10)))
                }

                it("check is new size is filled with zeros") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 3)).to(equal([0, 0, 0]))

                    expect(memory.set(offset: 0, value: [7, 7, 7], size: 3)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 3)).to(equal([7, 7, 7]))
                    expect(memory.get(offset: 3, size: 29)).to(equal([UInt8](repeating: 0, count: 29)))

                    expect(memory.set(offset: 3, value: [UInt8](repeating: 7, count: 29), size: 29)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 7, count: 32)))

                    let res2 = memory.resize(offset: 30, size: 3)
                    expect(res2).to(beTrue())
                    expect(memory.effectiveLength).to(equal(64))
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 7, count: 32)))
                    expect(memory.get(offset: 32, size: 32)).to(equal([UInt8](repeating: 0, count: 32)))
                }

                it("resize with Int.max offset returns false") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: Int.max, size: 3)
                    expect(res1).to(beFalse())
                    expect(memory.effectiveLength).to(equal(0))
                }
            }

            context("Get memory method") {
                it("rejects negative offsets and sizes before allocating or reading") {
                    let memory = Memory(limit: 32)
                    expect(memory.resize(end: 32)).to(beTrue())
                    for size in [0, 1] {
                        expect(captureStandardError {
                            expect { _ = memory.get(offset: -1, size: size) }.to(throwAssertion())
                        }).to(contain("Memory offsets must be nonnegative."))
                    }
                    expect(captureStandardError {
                        expect { _ = memory.get(offset: 0, size: -1) }.to(throwAssertion())
                    }).to(contain("Memory size must be nonnegative."))
                }

                it("zero-fills reads crossing the allocated boundary") {
                    let memory = Memory(limit: 100)
                    expect(memory.set(offset: 30, value: [7, 8], size: 2)).to(beSuccess())
                    expect(memory.get(offset: 30, size: 4)).to(equal([7, 8, 0, 0]))
                }

                it("zero size") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 0)).to(equal([]))
                }

                it("offset beyond the end") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 4, size: 1)).to(equal([0]))
                }
            }

            context("Set memory method") {
                it("zero size") {
                    let memory = Memory(limit: .max)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.set(offset: 0, value: [1, 1], size: 0)).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 3)).to(equal([0, 0, 0]))
                }

                it("size beyond the limit") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.set(offset: 100, value: [1, 1], size: 2)).to(beFailure(equal(Machine.ExitReason.Error(.MemoryOperation(.SetLimitExceeded)))))

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 3)).to(equal([0, 0, 0]))
                }

                it("success set") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.set(offset: 1, value: [1, 1, 1], size: 3)).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 5)).to(equal([0, 1, 1, 1, 0]))
                }

                it("size greater than value") {
                    let memory = Memory(limit: 100)
                    expect(memory.set(offset: 0, value: [UInt8](repeating: 1, count: 32), size: 32)).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 1, count: 32)))

                    expect(memory.set(offset: 1, value: [2, 2, 2], size: 5)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 7)).to(equal([1, 2, 2, 2, 0, 0, 1]))
                }

                it("value greater than size") {
                    let memory = Memory(limit: 100)
                    expect(memory.set(offset: 0, value: [UInt8](repeating: 1, count: 32), size: 32)).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 1, count: 32)))

                    expect(memory.set(offset: 1, value: [2, 2, 2], size: 2)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 7)).to(equal([1, 2, 2, 1, 1, 1, 1]))
                }
            }

            context("Copy memory method") {
                it("rejects negative offsets and sizes even for an empty or identical range") {
                    let memory = Memory(limit: 32)
                    expect(memory.resize(end: 32)).to(beTrue())
                    for (src, dst, size) in [(-1, 0, 1), (0, -1, 1), (-1, 0, 0), (0, -1, 0), (-1, -1, 1)] {
                        expect(captureStandardError {
                            expect { _ = memory.copy(srcOffset: src, dstOffset: dst, size: size) }.to(throwAssertion())
                        }).to(contain("Memory offsets must be nonnegative."), description: "src \(src), dst \(dst), size \(size)")
                    }

                    for dst in [0, 1] {
                        expect(captureStandardError {
                            expect { _ = memory.copy(srcOffset: 0, dstOffset: dst, size: -1) }.to(throwAssertion())
                        }).to(contain("Memory size must be nonnegative."))
                    }
                }

                it("zero size") {
                    let memory = Memory(limit: .max)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.copy(srcOffset: 0, dstOffset: 2, size: 0)).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 0, count: 32)))
                }

                it("srcOffset == dstOffset") {
                    let memory = Memory(limit: .max)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.copy(srcOffset: 2, dstOffset: 2, size: 2)).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 0, count: 32)))
                }

                it("size beyond the limit") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.copy(srcOffset: 2, dstOffset: 3, size: 100)).to(beFailure(equal(Machine.ExitReason.Error(.MemoryOperation(.CopyLimitExceeded)))))
                    expect(memory.effectiveLength).to(equal(32))
                }

                it("copy success") {
                    let memory = Memory(limit: .max)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.set(offset: 0, value: [UInt8](repeating: 1, count: 16), size: 16)).to(beSuccess())
                    expect(memory.set(offset: 16, value: [UInt8](repeating: 2, count: 16), size: 16)).to(beSuccess())

                    expect(memory.get(offset: 0, size: 16)).to(equal([UInt8](repeating: 1, count: 16)))
                    expect(memory.get(offset: 16, size: 16)).to(equal([UInt8](repeating: 2, count: 16)))
                    expect(memory.effectiveLength).to(equal(32))

                    expect(memory.copy(srcOffset: 0, dstOffset: 16, size: 8)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 24)).to(equal([UInt8](repeating: 1, count: 24)))
                    expect(memory.get(offset: 24, size: 8)).to(equal([UInt8](repeating: 2, count: 8)))
                    expect(memory.effectiveLength).to(equal(32))

                    expect(memory.copy(srcOffset: 24, dstOffset: 0, size: 4)).to(beSuccess())
                    expect(memory.get(offset: 0, size: 4)).to(equal([UInt8](repeating: 2, count: 4)))
                    expect(memory.get(offset: 4, size: 20)).to(equal([UInt8](repeating: 1, count: 20)))
                    expect(memory.get(offset: 24, size: 8)).to(equal([UInt8](repeating: 2, count: 8)))
                    expect(memory.effectiveLength).to(equal(32))
                }
            }

            context("CopyData memory method") {
                it("zero size") {
                    let memory = Memory(limit: .max)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.copyData(memoryOffset: 1, dataOffset: 2, size: 0, data: [1])).to(beSuccess())

                    expect(memory.effectiveLength).to(equal(32))
                    expect(memory.get(offset: 0, size: 32)).to(equal([UInt8](repeating: 0, count: 32)))
                }

                it("destOffset > data count") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())

                    let res2 = memory.copyData(memoryOffset: 1, dataOffset: 10, size: 1, data: [1])
                    expect(res2).to(beSuccess())
                    expect(memory.effectiveLength).to(equal(32))
                }

                it("destOffset < 0") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())

                    let res2 = memory.copyData(memoryOffset: 1, dataOffset: -1, size: 1, data: [1])
                    expect(res2).to(beFailure(equal(Machine.ExitReason.Error(.MemoryOperation(.CopyDataOffsetOutOfBounds)))))
                    expect(memory.effectiveLength).to(equal(32))
                }

                it("memory offset + size > limit") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.copyData(memoryOffset: 100, dataOffset: 0, size: 1, data: [1])).to(beFailure(equal(Machine.ExitReason.Error(.MemoryOperation(.CopyDataLimitExceeded)))))
                    expect(memory.effectiveLength).to(equal(32))
                }

                it("copyData success") {
                    let memory = Memory(limit: 100)
                    let res1 = memory.resize(offset: 0, size: 3)
                    expect(res1).to(beTrue())
                    expect(memory.set(offset: 0, value: [UInt8](repeating: 1, count: 16), size: 16)).to(beSuccess())
                    expect(memory.set(offset: 16, value: [UInt8](repeating: 2, count: 16), size: 16)).to(beSuccess())

                    expect(memory.get(offset: 0, size: 16)).to(equal([UInt8](repeating: 1, count: 16)))
                    expect(memory.get(offset: 16, size: 16)).to(equal([UInt8](repeating: 2, count: 16)))
                    expect(memory.effectiveLength).to(equal(32))

                    expect(memory.copyData(memoryOffset: 5, dataOffset: 2, size: 3, data: [3, 3, 3, 3, 3])).to(beSuccess())
                    expect(memory.get(offset: 0, size: 5)).to(equal([UInt8](repeating: 1, count: 5)))
                    expect(memory.get(offset: 5, size: 3)).to(equal([UInt8](repeating: 3, count: 3)))
                    expect(memory.get(offset: 8, size: 8)).to(equal([UInt8](repeating: 1, count: 8)))
                    expect(memory.get(offset: 16, size: 16)).to(equal([UInt8](repeating: 2, count: 16)))
                    expect(memory.effectiveLength).to(equal(32))

                    expect(memory.copyData(memoryOffset: 20, dataOffset: 2, size: 5, data: [3, 3, 3, 3, 3])).to(beSuccess())
                    expect(memory.get(offset: 0, size: 5)).to(equal([UInt8](repeating: 1, count: 5)))
                    expect(memory.get(offset: 5, size: 3)).to(equal([UInt8](repeating: 3, count: 3)))
                    expect(memory.get(offset: 8, size: 8)).to(equal([UInt8](repeating: 1, count: 8)))
                    expect(memory.get(offset: 16, size: 4)).to(equal([UInt8](repeating: 2, count: 4)))
                    expect(memory.get(offset: 20, size: 3)).to(equal([UInt8](repeating: 3, count: 3)))
                    expect(memory.get(offset: 23, size: 2)).to(equal([UInt8](repeating: 0, count: 2)))
                    expect(memory.get(offset: 25, size: 7)).to(equal([UInt8](repeating: 2, count: 7)))
                    expect(memory.effectiveLength).to(equal(32))
                }
            }

            context("ceil32 method") {
                it("should return the same value if it is a multiple of 32") {
                    expect(Memory.ceil32(32)).to(equal(32))
                    expect(Memory.ceil32(64)).to(equal(64))
                    expect(Memory.ceil32(0)).to(equal(0))
                }

                it("should return the next multiple of 32 if the value is not a multiple of 32") {
                    expect(Memory.ceil32(1)).to(equal(32))
                    expect(Memory.ceil32(31)).to(equal(32))
                    expect(Memory.ceil32(33)).to(equal(64))
                    expect(Memory.ceil32(63)).to(equal(64))
                    expect(Memory.ceil32(65)).to(equal(96))
                }

                it("rejects unrepresentable rounded capacities") {
                    expect(Memory.ceil32(Int.max - 32)).to(equal(Int.max - 31))
                    expect(Memory.ceil32(Int.max - 31)).to(equal(Int.max - 31))
                    for value in (Int.max - 30) ... Int.max {
                        expect(Memory.ceil32(value)).to(beNil(), description: "value=\(value)")
                    }
                    expect(captureStandardError {
                        expect { _ = Memory.ceil32(-1) }.to(throwAssertion())
                    }).to(contain("Memory size must be nonnegative."))
                }
            }

            context("numWords method") {
                it("should return the same value if it is a multiple of 32") {
                    expect(Memory.numWords(32)).to(equal(1))
                    expect(Memory.numWords(64)).to(equal(2))
                    expect(Memory.numWords(0)).to(equal(0))
                }

                it("should return the next multiple of 32 if the value is not a multiple of 32") {
                    expect(Memory.numWords(1)).to(equal(1))
                    expect(Memory.numWords(31)).to(equal(1))
                    expect(Memory.numWords(33)).to(equal(2))
                    expect(Memory.numWords(63)).to(equal(2))
                    expect(Memory.numWords(65)).to(equal(3))
                }

                it("counts the final partial word without overflow") {
                    expect(Memory.numWords(Int.max - 31)).to(equal(Int.max / 32))
                    for value in (Int.max - 30) ... Int.max {
                        expect(Memory.numWords(value)).to(equal(Int.max / 32 + 1), description: "value=\(value)")
                    }
                    expect(captureStandardError {
                        expect { _ = Memory.numWords(-1) }.to(throwAssertion())
                    }).to(contain("Memory size must be nonnegative."))
                }
            }
        }
    }
}
