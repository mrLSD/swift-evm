#if canImport(Darwin)
import Darwin
#endif
@testable import Interpreter
import Nimble
import PrimitiveTypes
import Quick

final class InterpreterMachineStackSpec: QuickSpec {
    override class func spec() {
        describe("Stack type") {
            context("initialization") {
                it("should initialize with the correct limit") {
                    let stack = Stack(limit: 1024)
                    expect(stack.limit).to(equal(1024))
                    expect(stack.length).to(equal(0))
                }

                it("should initialize with the default limit") {
                    let stack = Stack()
                    expect(stack.limit).to(equal(1024))
                    expect(stack.length).to(equal(0))
                }

                it("traps on a limit that does not fit in Int") {
                    // The first value past the boundary and the largest one.
                    for limit in [UInt(Int.max) + 1, UInt.max] {
                        expect(captureStandardError {
                            expect { _ = Stack(limit: limit) }.to(throwAssertion())
                        }).to(contain("Not enough bits to represent the passed value"), description: "limit \(limit)")
                    }
                }

                it("holds as many words as a limit above the EVM one allows") {
                    var stack = Stack(limit: Stack.STACK_LIMIT + 1)
                    expect(stack.limit).to(equal(1025))
                    let words = (0 ..< 1025).map { U256(from: UInt64($0)) }
                    for word in words {
                        let push = stack.push(value: word)
                        expect(push).to(beSuccess())
                    }
                    let overflow = stack.push(value: .MAX)
                    expect(overflow).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackOverflow))
                    })
                    expect(stack.data).to(equal(words))
                }
            }

            context("fixed-capacity storage") {
                #if canImport(Darwin)
                    func expectBufferRelease(length: Int, prepare: (inout Stack) -> Void) {
                        // AddressSanitizer replaces the allocator, so mstats cannot track buffer releases.
                        guard dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__asan_init") == nil else { return }
                        let before = mstats().bytes_used
                        for _ in 0 ..< 1000 {
                            var stack = Stack()
                            prepare(&stack)
                            guard stack.length == length else {
                                fail("Expected \(length) live words before deinit, got \(stack.length)")
                                return
                            }
                        }
                        // Allow for unrelated process allocations. Losing all 1000 buffers would retain 31.25 MiB.
                        let retained = mstats().bytes_used - before
                        expect(retained).to(beLessThan(1 << 20), description: "\(length) live words at deinit")
                    }

                    it("returns its buffer to the allocator") {
                        expectBufferRelease(length: 0) { _ in }
                    }

                    it("returns its buffer with one word still on the stack") {
                        expectBufferRelease(length: 1) { stack in
                            _ = stack.push(value: .MAX)
                        }
                    }

                    it("returns its buffer when all 1024 words are live") {
                        expectBufferRelease(length: 1024) { stack in
                            for _ in 0 ..< 1024 {
                                _ = stack.push(value: .MAX)
                            }
                        }
                    }

                    it("returns its buffer after pop and consume leave two live words") {
                        expectBufferRelease(length: 2) { stack in
                            for _ in 0 ..< 5 {
                                _ = stack.push(value: .MAX)
                            }
                            _ = stack.pop()
                            stack.consume(count: 2)
                        }
                    }
                #endif

                it("preserves a suspended stack while another stack reuses its own slots") {
                    // A parent frame waits with its stack intact while its child runs on a buffer of its own.
                    var parent = Stack()
                    _ = parent.push(value: .MAX)
                    _ = parent.push(value: .ZERO)
                    do {
                        var child = Stack()
                        _ = child.push(value: .ZERO)
                        _ = child.push(value: .MAX)
                        child.consume(count: 2)
                        _ = child.push(value: U256(from: 42))
                        expect(child.data).to(equal([U256(from: 42)]))
                        expect(parent.data).to(equal([.MAX, .ZERO]))
                    }
                    let top = parent.pop()
                    expect(top).to(beSuccess { word in expect(word).to(equal(.ZERO)) })
                    expect(parent.data).to(equal([.MAX]))
                }

                it("accepts an empty range at zero capacity and rejects any push or pop") {
                    var stack = Stack(limit: 0)
                    stack.consume(count: 0)
                    let push = stack.push(value: .MAX)
                    let pop = stack.pop()
                    expect(push).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackOverflow))
                    })
                    expect(pop).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                    expect(stack.length).to(equal(0))
                    expect(stack.data).to(beEmpty())
                    #if TRACING && TRACE_STACK_INOUT
                        expect(stack.traceStackIn).to(beEmpty())
                        expect(stack.traceStackOut).to(beEmpty())
                    #endif
                }

                it("preserves all 1024 words on overflow and reuses both ends of the buffer") {
                    var stack = Stack()
                    let words = (0 ..< 1023).map { U256(from: UInt64($0)) }
                    for word in words {
                        _ = stack.push(value: word)
                    }
                    expect(stack.length).to(equal(1023))
                    let last = stack.push(value: .MAX)
                    expect(last).to(beSuccess())
                    expect(stack.length).to(equal(1024))
                    let overflow = stack.push(value: .ZERO)
                    expect(overflow).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackOverflow))
                    })
                    let full = words + [.MAX]
                    expect(stack.data).to(equal(full))
                    #if TRACING && TRACE_STACK_INOUT
                        expect(stack.traceStackIn).to(equal(full))
                    #endif

                    let marker = U256(l0: 1, l1: 2, h0: 3, h1: 4)
                    // The bottom word is the farthest valid index, and 1024 is the first invalid one.
                    let replace = stack.set(indexFromTop: 1023, value: marker)
                    expect(replace).to(beSuccess())
                    let bottom = stack.peek(indexFromTop: 1023)
                    expect(bottom).to(beSuccess { word in expect(word).to(equal(marker)) })
                    for index in [Int.min, -1, 1024, Int.max] {
                        let read = stack.peek(indexFromTop: index)
                        let write = stack.set(indexFromTop: index, value: .ZERO)
                        expect(read).to(beFailure { error in
                            expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                        }, description: "peek at \(index)")
                        expect(write).to(beFailure { error in
                            expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                        }, description: "set at \(index)")
                    }

                    stack.consume(count: 1023)
                    expect(stack.data).to(equal([marker]))
                    #if TRACING && TRACE_STACK_INOUT
                        let removed = Array(full.dropFirst().reversed())
                        expect(stack.traceStackOut).to(equal(removed))
                    #endif
                    stack.consume(count: 1)
                    #if TRACING && TRACE_STACK_INOUT
                        let allRemoved = removed + [marker]
                        expect(stack.traceStackOut).to(equal(allRemoved))
                    #endif

                    // Fill the released slots again in the opposite order, so that stale words would show.
                    for word in words.reversed() {
                        _ = stack.push(value: word)
                    }
                    let refill = stack.push(value: U256(from: 42))
                    expect(refill).to(beSuccess())
                    let refilled = Array(words.reversed()) + [U256(from: 42)]
                    expect(stack.data).to(equal(refilled))
                    stack.consume(count: 1024)
                    expect(stack.data).to(beEmpty())
                }

                #if TRACING
                    it("invalidates the snapshot when any single limb of a word changes") {
                        // A comparison that skips one limb would keep the old snapshot for one of these words.
                        let words = [
                            U256(l0: 1, l1: 0, h0: 0, h1: 0),
                            U256(l0: 0, l1: 1, h0: 0, h1: 0),
                            U256(l0: 0, l1: 0, h0: 1, h1: 0),
                            U256(l0: 0, l1: 0, h0: 0, h1: 1),
                        ]
                        for (limb, word) in words.enumerated() {
                            var stack = Stack(limit: 1)
                            _ = stack.push(value: .ZERO)
                            let before = stack.snapshot()
                            let result = stack.set(indexFromTop: 0, value: word)
                            let after = stack.snapshot()
                            expect(result).to(beSuccess(), description: "limb \(limb)")
                            expect(before.data).to(equal([.ZERO]), description: "limb \(limb)")
                            expect(after.data).to(equal([word]), description: "limb \(limb)")
                        }
                    }

                    it("retains the snapshot across rejected writes and stack destruction") {
                        let before: Stack.Snapshot
                        let after: Stack.Snapshot
                        do {
                            var stack = Stack(limit: 1)
                            _ = stack.push(value: .MAX)
                            before = stack.snapshot()
                            _ = stack.push(value: .ZERO)
                            _ = stack.set(indexFromTop: 1, value: .ZERO)
                            after = stack.snapshot()
                        }
                        expect(before.data).to(equal([.MAX]))
                        expect(after.data).to(equal([.MAX]))
                        // Equal contents would also pass if a rejected write dropped the snapshot and forced a new copy.
                        let shared = before.data.withUnsafeBufferPointer { first in
                            after.data.withUnsafeBufferPointer { second in
                                first.baseAddress == second.baseAddress
                            }
                        }
                        expect(shared).to(beTrue())
                    }
                #endif

                it("matches an array across mixed full-width writes, removals and slot reuse") {
                    // The array is an independent model of the stack: bottom word first, the top is the last element.
                    var stack = Stack()
                    var words: [U256] = []
                    let seed: UInt64 = 0x5EED
                    var state = seed
                    for step in 0 ..< 256 {
                        state = state &* 6_364_136_223_846_793_005 &+ 1
                        let word = U256(l0: state, l1: ~state, h0: UInt64(step), h1: .max)
                        let op = words.isEmpty ? 0 : Int((state >> 32) % 8)
                        let detail = "seed \(seed), step \(step), op \(op), word \(word), depth \(words.count)"
                        #if TRACING
                            let before = stack.snapshot()
                            let previous = words
                        #endif

                        switch op {
                        case 0 ... 3:
                            let result = stack.push(value: word)
                            expect(result).to(beSuccess(), description: detail)
                            words.append(word)
                        case 4:
                            let result = stack.pop()
                            let expected = words.removeLast()
                            expect(result).to(beSuccess { value in expect(value).to(equal(expected)) }, description: detail)
                        case 5:
                            let result = stack.popH256()
                            let expected = H256(from: words.removeLast().toBigEndian)
                            expect(result).to(beSuccess { value in expect(value).to(equal(expected)) }, description: detail)
                        case 6:
                            let index = Int(state % UInt64(words.count))
                            let result = stack.set(indexFromTop: words.count - 1 - index, value: word)
                            expect(result).to(beSuccess(), description: detail)
                            words[index] = word
                        default:
                            let count = min(words.count, Int(state % 4) + 1)
                            stack.consume(count: UInt(count))
                            words.removeLast(count)
                        }
                        expect(stack.data).to(equal(words), description: detail)
                        #if TRACING
                            let after = stack.snapshot()
                            expect(before.data).to(equal(previous), description: detail)
                            expect(after.data).to(equal(words), description: detail)
                        #endif
                    }
                }
            }

            context("push operation") {
                it("should push a value to the stack successfully") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 1))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 2))
                    expect(result2).to(beSuccess())
                    expect(stack.length).to(equal(2))
                }

                it("should return a StackOverflow error when pushing past the limit") {
                    var stack = Stack(limit: 1)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackOverflow))
                    })
                    expect(stack.length).to(equal(1))
                }
            }

            context("pop operation") {
                it("should pop a value from the stack successfully") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    expect(stack.length).to(equal(1))

                    let result2 = stack.pop()
                    expect(result2).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    expect(stack.length).to(equal(0))
                }

                it("should return a StackUnderflow error when popping from an empty stack") {
                    var stack = Stack(limit: 1)
                    let result = stack.pop()
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }
            }

            context("popH256 operation") {
                it("should pop a value from the stack successfully") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    expect(stack.length).to(equal(1))

                    let result2 = stack.popH256()
                    expect(result2).to(beSuccess { value in
                        let expectValue = H256(from: U256(from: 10).toBigEndian)
                        expect(value).to(equal(expectValue))
                    })
                    expect(stack.length).to(equal(0))
                }

                it("should return a StackUnderflow error when popping from an empty stack") {
                    var stack = Stack(limit: 1)
                    let result = stack.popH256()
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }
            }

            context("peek operation") {
                it("should return values from the stack successfully") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    expect(stack.length).to(equal(2))

                    let result3 = stack.peek(indexFromTop: 1)
                    expect(result3).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    let result4 = stack.peek(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                    expect(stack.length).to(equal(2))
                }

                it("should return a StackUnderflow error when peeking an out of bounds index") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    expect(stack.length).to(equal(1))

                    let result2 = stack.peek(indexFromTop: 2)
                    expect(result2).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                    let result4 = stack.peek(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    expect(stack.length).to(equal(1))
                }

                it("should return a StackUnderflow error when peeking from an empty stack") {
                    let stack = Stack(limit: 2)
                    let result = stack.peek(indexFromTop: 0)
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }
            }

            context("peek H256 operation") {
                it("should return values from the stack successfully") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    expect(stack.length).to(equal(2))

                    let result3 = stack.peekH256(indexFromTop: 1)
                    expect(result3).to(beSuccess { value in
                        let expectedValue = H256(from: U256(from: 10).toBigEndian)
                        expect(value).to(equal(expectedValue))
                    })
                    let result4 = stack.peekH256(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        let expectedValue = H256(from: U256(from: 20).toBigEndian)
                        expect(value).to(equal(expectedValue))
                    })
                    expect(stack.length).to(equal(2))
                }

                it("should return a StackUnderflow error when peeking an out of bounds index") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    expect(stack.length).to(equal(1))

                    let result2 = stack.peekH256(indexFromTop: 2)
                    expect(result2).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                    let result4 = stack.peekH256(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        let expectedValue = H256(from: U256(from: 10).toBigEndian)
                        expect(value).to(equal(expectedValue))
                    })
                    expect(stack.length).to(equal(1))
                }

                it("should return a StackUnderflow error when peeking from an empty stack") {
                    let stack = Stack(limit: 2)
                    let result = stack.peekH256(indexFromTop: 0)
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }
            }

            context("peek UInt operation") {
                it("rejects values wider than UInt without consuming the stack") {
                    var stack = Stack(limit: 1)
                    expect(stack.push(value: U256(from: [0, 1, 0, 0]))).to(beSuccess())
                    expect(stack.peekUInt(indexFromTop: 0)).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.OutOfOffset))
                    })
                    expect(stack.length).to(equal(1))
                }

                it("should return values from the stack successfully") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    expect(stack.length).to(equal(2))

                    let result3 = stack.peekUInt(indexFromTop: 1)
                    expect(result3).to(beSuccess { value in
                        expect(value).to(equal(10))
                    })
                    let result4 = stack.peekUInt(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        expect(value).to(equal(20))
                    })
                    expect(stack.length).to(equal(2))
                }

                it("should return a StackUnderflow error when peeking an out of bounds index") {
                    var stack = Stack(limit: 2)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    expect(stack.length).to(equal(1))

                    let result2 = stack.peekUInt(indexFromTop: 2)
                    expect(result2).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                    let result4 = stack.peekUInt(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        expect(value).to(equal(10))
                    })
                    expect(stack.length).to(equal(1))
                }

                it("should return a StackUnderflow error when peeking from an empty stack") {
                    let stack = Stack(limit: 2)
                    let result = stack.peekUInt(indexFromTop: 0)
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }
            }

            context("set operation") {
                it("should successfully set a value at the top of the stack (index 0)") {
                    var stack = Stack(limit: 3)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    let result3 = stack.push(value: U256(from: 30))
                    expect(result3).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result5 = stack.peek(indexFromTop: 0)
                    expect(result5).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 30)))
                    })

                    let result6 = stack.set(indexFromTop: 0, value: U256(from: 999))
                    expect(result6).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result7 = stack.peek(indexFromTop: 0)
                    expect(result7).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 999)))
                    })
                    let result8 = stack.peek(indexFromTop: 1)
                    expect(result8).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                    let result9 = stack.peek(indexFromTop: 2)
                    expect(result9).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    expect(stack.length).to(equal(3))
                }

                it("should successfully set a value in the middle of the stack") {
                    var stack = Stack(limit: 3)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    let result3 = stack.push(value: U256(from: 30))
                    expect(result3).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result5 = stack.peek(indexFromTop: 1)
                    expect(result5).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })

                    let result6 = stack.set(indexFromTop: 1, value: U256(from: 999))
                    expect(result6).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result7 = stack.peek(indexFromTop: 0)
                    expect(result7).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 30)))
                    })
                    let result8 = stack.peek(indexFromTop: 1)
                    expect(result8).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 999)))
                    })
                    let result9 = stack.peek(indexFromTop: 2)
                    expect(result9).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    expect(stack.length).to(equal(3))
                }

                it("should successfully set a value at the bottom of the stack") {
                    var stack = Stack(limit: 3)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    let result3 = stack.push(value: U256(from: 30))
                    expect(result3).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result5 = stack.peek(indexFromTop: 2)
                    expect(result5).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })

                    let result6 = stack.set(indexFromTop: 2, value: U256(from: 999))
                    expect(result6).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result7 = stack.peek(indexFromTop: 0)
                    expect(result7).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 30)))
                    })
                    let result8 = stack.peek(indexFromTop: 1)
                    expect(result8).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                    let result9 = stack.peek(indexFromTop: 2)
                    expect(result9).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 999)))
                    })
                }

                it("should return a StackUnderflow error when trying to set a value out of bounds") {
                    var stack = Stack(limit: 3)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    let result3 = stack.push(value: U256(from: 30))
                    expect(result3).to(beSuccess())
                    expect(stack.length).to(equal(3))

                    let result4 = stack.set(indexFromTop: 3, value: U256(from: 555))
                    expect(result4).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })

                    let result5 = stack.peek(indexFromTop: 0)
                    expect(result5).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 30)))
                    })
                    let result6 = stack.peek(indexFromTop: 1)
                    expect(result6).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                    let result7 = stack.peek(indexFromTop: 2)
                    expect(result7).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    expect(stack.length).to(equal(3))
                }

                it("should return a StackUnderflow error when trying to set a value in an empty stack") {
                    var stack = Stack(limit: 3)
                    expect(stack.length).to(equal(0))
                    let result = stack.set(indexFromTop: 0, value: U256(from: 555))
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }

                it("should handle setting values in a stack with only one element") {
                    var stack = Stack(limit: 3)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    expect(stack.length).to(equal(1))

                    let result2 = stack.peek(indexFromTop: 0)
                    expect(result2).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    let result3 = stack.set(indexFromTop: 0, value: U256(from: 111))
                    expect(result3).to(beSuccess())
                    let result4 = stack.peek(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 111)))
                    })
                }

                it("should return StackUnderflow error if index is negative") {
                    var stack = Stack(limit: 3)
                    let result1 = stack.push(value: U256(from: 10))
                    expect(result1).to(beSuccess())
                    let result2 = stack.push(value: U256(from: 20))
                    expect(result2).to(beSuccess())
                    expect(stack.length).to(equal(2))

                    let result3 = stack.set(indexFromTop: -1, value: U256(from: 555))
                    expect(result3).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })

                    let result4 = stack.peek(indexFromTop: 0)
                    expect(result4).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                    let result5 = stack.peek(indexFromTop: 1)
                    expect(result5).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                    expect(stack.length).to(equal(2))
                }
            }

            context("consume operation") {
                it("should be a no-op when count is zero on a non-empty stack") {
                    var stack = Stack(limit: 3)
                    _ = stack.push(value: U256(from: 10))
                    _ = stack.push(value: U256(from: 20))
                    expect(stack.length).to(equal(2))

                    stack.consume(count: 0)
                    expect(stack.length).to(equal(2))

                    let top = stack.peek(indexFromTop: 0)
                    expect(top).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                }

                it("should be a no-op when count is zero on an empty stack") {
                    var stack = Stack(limit: 3)
                    expect(stack.length).to(equal(0))

                    stack.consume(count: 0)
                    expect(stack.length).to(equal(0))
                }

                it("should remove a single element from the top") {
                    var stack = Stack(limit: 3)
                    _ = stack.push(value: U256(from: 10))
                    _ = stack.push(value: U256(from: 20))
                    _ = stack.push(value: U256(from: 30))
                    expect(stack.length).to(equal(3))

                    stack.consume(count: 1)
                    expect(stack.length).to(equal(2))

                    let top = stack.peek(indexFromTop: 0)
                    expect(top).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 20)))
                    })
                    let bottom = stack.peek(indexFromTop: 1)
                    expect(bottom).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                }

                it("should remove multiple elements from the top") {
                    var stack = Stack(limit: 5)
                    _ = stack.push(value: U256(from: 10))
                    _ = stack.push(value: U256(from: 20))
                    _ = stack.push(value: U256(from: 30))
                    _ = stack.push(value: U256(from: 40))
                    expect(stack.length).to(equal(4))

                    stack.consume(count: 3)
                    expect(stack.length).to(equal(1))
                    #if TRACING && TRACE_STACK_INOUT
                        expect(stack.traceStackOut).to(equal([U256(from: 40), U256(from: 30), U256(from: 20)]))
                    #endif

                    let top = stack.peek(indexFromTop: 0)
                    expect(top).to(beSuccess { value in
                        expect(value).to(equal(U256(from: 10)))
                    })
                }

                it("should clear the stack when count equals stack length") {
                    var stack = Stack(limit: 3)
                    _ = stack.push(value: U256(from: 10))
                    _ = stack.push(value: U256(from: 20))
                    expect(stack.length).to(equal(2))

                    stack.consume(count: 2)
                    expect(stack.length).to(equal(0))

                    let result = stack.peek(indexFromTop: 0)
                    expect(result).to(beFailure { error in
                        expect(error).to(matchError(Machine.ExitError.StackUnderflow))
                    })
                }
            }

            context("consume preconditions") {
                it("traps on a count that does not fit in Int instead of wrapping it") {
                    // UInt.max wraps to -1, which would add an uninitialized word to the stack instead of removing any.
                    for count in [UInt(Int.max) + 1, UInt.max] {
                        var stack = Stack(limit: 3)
                        _ = stack.push(value: U256(from: 10))
                        expect(captureStandardError {
                            expect { stack.consume(count: count) }.to(throwAssertion())
                        }).to(contain("Not enough bits to represent the passed value"), description: "count \(count)")
                    }
                }

                it("rejects a count greater than the stack depth") {
                    var stack = Stack(limit: 3)
                    _ = stack.push(value: U256(from: 10))
                    expect(stack.length).to(equal(1))
                    expect(captureStandardError {
                        expect { stack.consume(count: 2) }.to(throwAssertion())
                    }).to(contain("Stack underflow"))
                }

                it("rejects a positive count on an empty stack") {
                    var stack = Stack(limit: 3)
                    expect(stack.length).to(equal(0))
                    expect(captureStandardError {
                        expect { stack.consume(count: 1) }.to(throwAssertion())
                    }).to(contain("Stack underflow"))
                }
            }
        }
    }
}
