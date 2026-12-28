import PrimitiveTypes

/// EVM Machine Stack
///
/// Owns one buffer for `limit` words. The whole buffer is allocated in `init` and never grows or moves, so a push
/// or a pop only touches one word and changes `length`. Without tracing, no change to the stack calls the allocator.
/// A fixed buffer can help Swift prove exclusive access to `Machine.stack`. In the release build measured without
/// tracing, optimized SIL contained no dynamic exclusivity checks for this field. This depends on the optimizer.
///
/// The words `0 ..< length` are initialized, bottom first, and the top of the stack is at `length - 1`. The rest of
/// the buffer is uninitialized memory. The pointer has no bounds checks of its own, so each method checks the depth
/// or the index before it touches a word.
///
/// The type is noncopyable: a copy would share the buffer and free it a second time. Use `data` to copy the contents.
struct Stack: ~Copyable {
    /// EVM stack depth limit: 1024 words
    static let STACK_LIMIT: UInt = 1024
    /// Stack data. Only the first `length` words are initialized.
    private let words: UnsafeMutablePointer<U256>
    /// Stack limit: the number of words the buffer can hold
    let limit: Int
    /// Stack length: the number of words on the stack
    private(set) var length = 0

    /// Stack data as an array, bottom word first.
    ///
    /// Each call allocates and copies `length` words, so opcodes use `peek` and `pop` instead. The array does not
    /// depend on the buffer: it stays the same after the stack changes or is destroyed.
    var data: [U256] {
        Array(UnsafeBufferPointer(start: self.words, count: self.length))
    }

    #if TRACING
        /// Stack contents recorded in a trace entry. They do not change when the stack does and can outlive it.
        struct Snapshot {
            /// Stack data, bottom word first
            let data: [U256]
        }

        /// A successful `push` or `pop`, a `set` that changes a word, and every `consume` (even zero) clear the cache.
        /// Restoring the same words later in the instruction does not restore the cached snapshot.
        private var cachedSnapshot: Snapshot?

        /// Returns the current stack contents for a trace entry.
        ///
        /// The first call after the cache is cleared copies the live words. Steps such as `JUMPDEST` reuse that
        /// array, saving up to 32 KiB per step at the EVM stack limit.
        ///
        /// - Returns: An immutable snapshot shared by trace entries until the cache is cleared.
        mutating func snapshot() -> Snapshot {
            if let cachedSnapshot {
                return cachedSnapshot
            }
            let snapshot = Snapshot(data: self.data)
            self.cachedSnapshot = snapshot
            return snapshot
        }
    #endif

    #if TRACING && TRACE_STACK_INOUT
        /// Trace Stack In data flow: words pushed by the current instruction, in push order
        var traceStackIn: [U256] = []
        /// Trace Stack Out data flow: words removed by the current instruction, top word first
        var traceStackOut: [U256] = []
    #endif

    /// Init Machine Stack with a specific limit, or with the EVM limit by default.
    ///
    /// Allocates the buffer for all `limit` words at once: 32 KiB for the default limit. Any other limit departs from
    /// the EVM rules and is left to special use cases.
    ///
    /// The upper bound is not checked separately. A limit above `Int.max` traps in the conversion to `Int`, and a
    /// buffer that cannot be allocated stops the process, so a stack never works with a smaller buffer than `limit`.
    ///
    /// - Parameter limit: The number of words the stack can hold.
    init(limit: UInt = Stack.STACK_LIMIT) {
        // Traps if the value does not fit, in release builds too.
        self.limit = Int(limit)
        self.words = .allocate(capacity: self.limit)
    }

    /// Releases the words left on the stack and frees the buffer. Runs exactly once, since the stack cannot be copied.
    deinit {
        // The slots above `length` hold no words: they were never written, or `pop` and `consume` have released them.
        self.words.deinitialize(count: self.length)
        self.words.deallocate()
    }

    /// Push `U256` value to the Stack. Return error if the stack has reached its limit.
    /// A failed push leaves the stack and the trace data unchanged.
    ///
    /// - Parameter value: `U256` value that will be pushed to Stack.
    /// - Returns: A `Result` containing the `Void` value if successful, or an `ExitError.StackOverflow` if an error occurs.
    @inline(__always)
    mutating func push(value: U256) -> Result<Void, Machine.ExitError> {
        // Check stack overflow. It also keeps the write below inside the buffer.
        guard self.length < self.limit else {
            return .failure(.StackOverflow)
        }
        #if TRACING
            // The contents are about to change, so the next trace entry needs a new copy.
            self.cachedSnapshot = nil
        #endif
        #if TRACING && TRACE_STACK_INOUT
            self.traceStackIn.append(value)
        #endif
        // The slot above the top holds no word yet, so it is initialized rather than assigned.
        (self.words + self.length).initialize(to: value)
        self.length += 1
        return .success(())
    }

    /// Pop `U256` value from the Stack. Return error if the stack is empty.
    /// A failed pop leaves the stack and the trace data unchanged.
    ///
    /// - Returns: A `Result` containing the `U256` value if successful, or an `ExitError.StackUnderflow` if stack is empty.
    @inline(__always)
    mutating func pop() -> Result<U256, Machine.ExitError> {
        guard self.length > 0 else {
            // Return error, if stack is empty
            return .failure(.StackUnderflow)
        }
        #if TRACING
            self.cachedSnapshot = nil
        #endif
        // After the decrement `length` is the index of the old top. Moving the word out leaves its slot
        // uninitialized, ready for the next push.
        self.length -= 1
        let value = (self.words + self.length).move()
        #if TRACING && TRACE_STACK_INOUT
            self.traceStackOut.append(value)
        #endif
        return .success(value)
    }

    /// Pop `H256` value from the Stack. Return error if the stack is empty.
    /// Removes the top word like `pop` and converts it to a big-endian hash.
    ///
    /// - Returns: A `Result` containing the `H256` value if successful, or an `ExitError.StackUnderflow` if stack is empty.
    @inline(__always)
    mutating func popH256() -> Result<H256, Machine.ExitError> {
        self.pop().map { H256(from: $0) }
    }

    /// Peeks `U256` value at a given index from the top of the stack.
    /// The top of the stack is at index `0`. If the index is too large,
    /// `ExitError.StackUnderflow` is returned.
    ///
    /// - Parameter indexFromTop: The index from the top of the stack.
    /// - Returns: A `Result` containing the `U256` value if successful, or an `ExitError` if an error occurs.
    @inline(__always)
    func peek(indexFromTop: Int) -> Result<U256, Machine.ExitError> {
        // Ensure the index is non-negative and within the words on the stack. The pointer would not catch a wrong one.
        guard indexFromTop >= 0 && indexFromTop < self.length else {
            return .failure(.StackUnderflow)
        }
        // Calculate the actual index in the buffer: index 0 from the top is the last initialized word
        let index = self.length - indexFromTop - 1
        return .success(self.words[index])
    }

    /// Peeks `H256` value at a given index from the top of the stack (converts it to `H256`).
    /// The top of the stack is at index `0`. If the index is too large,
    /// `ExitError.StackUnderflow` is returned.
    ///
    /// - Parameter indexFromTop: The index from the top of the stack.
    /// - Returns: A `Result` containing the `H256` value if successful, or an `ExitError` if an error occurs.
    @inline(__always)
    func peekH256(indexFromTop: Int) -> Result<H256, Machine.ExitError> {
        self.peek(indexFromTop: indexFromTop).map { u256 in
            H256(from: u256)
        }
    }

    /// Peeks a value at a given index from the top of the stack and converts it to `UInt`.
    /// Returns `ExitError.OutOfOffset` if the value exceeds the platform's `UInt.max`.
    ///
    /// - Parameter indexFromTop: The index from the top of the stack.
    /// - Returns: A `Result` containing the `UInt` value if successful, or an `ExitError` if an error occurs.
    @inline(__always)
    func peekUInt(indexFromTop: Int) -> Result<UInt, Machine.ExitError> {
        switch self.peek(indexFromTop: indexFromTop) {
        case .success(let u256):
            guard let intValue = u256.getUInt else { return .failure(.OutOfOffset) }
            return .success(intValue)
        case .failure(let error):
            return .failure(error)
        }
    }

    /// Sets a value at the specified index from the top of the stack.
    ///
    /// The top of the stack is considered at index `0`. If the provided index is out of bounds,
    /// the function returns a failure with `ExitError.StackUnderflow`.
    ///
    /// - Parameters:
    ///   - indexFromTop: The zero-based index from the top of the stack.
    ///   - value: The `U256` value to set at the specified index.
    /// - Returns: A `Result` indicating success (`Void`) or failure (`ExitError`).
    @inline(__always)
    mutating func set(indexFromTop: Int, value: U256) -> Result<Void, Machine.ExitError> {
        // Ensure the index is non-negative and within the words on the stack, as in `peek`
        guard indexFromTop >= 0 && indexFromTop < self.length else {
            return .failure(.StackUnderflow)
        }
        // Calculate the actual index in the buffer
        let index = self.length - indexFromTop - 1
        #if TRACING
            // Writing the word that is already there changes nothing, so the snapshot stays valid. A `SWAP` of equal
            // words then adds no copy of the stack to the trace. Without a snapshot there is nothing to preserve and
            // the words are not compared.
            if self.cachedSnapshot != nil && self.words[index] == value {
                return .success(())
            }
            self.cachedSnapshot = nil
        #endif
        // The slot is below `length` and already initialized, so a plain assignment replaces the word.
        self.words[index] = value
        return .success(())
    }

    /// Verifies if the stack has enough elements to perform a pop operation of a specific size.
    ///
    /// This method is used to ensure `StackUnderflow` does not occur before executing an instruction.
    /// It checks if the current stack length is greater than or equal to the required number of elements.
    ///
    /// - Parameter pop: The number of elements intended to be removed from the stack.
    /// - Returns: A `Result` containing `Void` if successful, or `ExitError.StackUnderflow` if there are not enough elements.
    @inline(__always)
    func verifyStack(pop: Int) -> Result<Void, Machine.ExitError> {
        // Check if stack has enough elements
        if self.length < pop {
            return .failure(.StackUnderflow)
        }
        return .success(())
    }

    /// Verifies if the stack can accommodate a specific sequence of pop and push operations.
    ///
    /// This method checks two conditions simultaneously:
    /// 1. **Underflow**: Ensures there are enough elements to pop.
    /// 2. **Overflow**: Ensures that after popping and pushing, the stack size will not exceed the limit.
    ///
    /// - Parameters:
    ///   - pop: The number of elements to be removed.
    ///   - push: The number of elements to be added.
    /// - Returns: A `Result` indicating success, or a specific `ExitError` (Underflow or Overflow).
    @inline(__always)
    func verifyStack(pop: Int, push: Int) -> Result<Void, Machine.ExitError> {
        // 1. Check stack underflow
        if self.length < pop {
            return .failure(.StackUnderflow)
        }

        // 2. Check stack overflow (predicting future size)
        if self.length - pop + push > self.limit {
            return .failure(.StackOverflow)
        }

        return .success(())
    }

    /// Removes exactly `count` items after the opcode has verified the stack depth.
    ///
    /// An opcode whose gas depends on its operands reads them with `peek`, charges the gas, and then removes all of
    /// them with one call. If the gas runs out, the operands are still on the stack. A count above `length` is a defect
    /// in the opcode rather than an EVM error, so it traps, in release builds too, instead of returning
    /// `StackUnderflow`.
    ///
    /// - Parameter count: The number of items to remove from the top.
    @inline(__always)
    mutating func consume(count: UInt) {
        // Traps if the value does not fit. A wrapped count would be negative and pass the depth check below.
        let count = Int(count)
        precondition(count <= self.length, "Stack underflow")
        // The removed items are the words `remaining ..< length`
        let remaining = self.length - count
        let removed = self.words + remaining
        #if TRACING
            self.cachedSnapshot = nil
        #endif
        #if TRACING && TRACE_STACK_INOUT
            // Record the removed words before they are released. The buffer stores them bottom first, and the trace
            // lists them in the order `pop` would return them.
            let values = UnsafeBufferPointer(start: removed, count: count)
            self.traceStackOut.append(contentsOf: values.reversed())
        #endif
        removed.deinitialize(count: count)
        self.length = remaining
    }

    #if TRACING
        /// Clear trace Stack in/out data, so that the next instruction records only its own words
        mutating func clearTraceStack() {
            #if TRACE_STACK_INOUT
                self.traceStackIn = []
                self.traceStackOut = []
            #endif
        }
    #endif
}
