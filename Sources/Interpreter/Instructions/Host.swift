import PrimitiveTypes

/// EVM Host instructions
enum HostInstructions {
    /// Pushes the balance of the account at the given address onto the stack.
    static func balance(machine m: Machine) {
        if !m.verifyStack(pop: 1) {
            return
        }

        // Stack size was verified above; this unwrap cannot fail.
        let address = m.stackPopH256()!.toH160()

        var gasCost: UInt64 = 0
        if m.hardFork.isBerlin() {
            // EIP-2929 charges 2600 gas for a cold account access and 100 for a warm one.
            let isCold = m.handler.isCold(address: address)
            if isCold {
                m.handler.warmTarget(address: address)
            }
            gasCost = GasCost.warmOrColdCost(isCold: isCold)
        } else if m.hardFork.isIstanbul() {
            // EIP-1884 raised BALANCE to 700 gas as state trie lookups became more expensive.
            gasCost = 700
        } else if m.hardFork.isTangerine() {
            // EIP-150 raised BALANCE from 20 to 400 gas to reflect the cost of reading account state.
            gasCost = 400
        } else {
            // Frontier and Homestead used the original fixed price of 20 gas.
            gasCost = 20
        }
        if !m.gasRecordCost(cost: gasCost) {
            return
        }

        m.stackPush(value: m.handler.balance(address: address))
    }

    /// Pushes the balance of the currently executing account onto the stack.
    static func selfBalance(machine m: Machine) {
        // Check hardfork
        guard m.hardFork.isIstanbul() else {
            m.machineStatus = Machine.MachineStatus.Exit(Machine.ExitReason.Error(.HardForkNotActive))
            return
        }

        if !m.verifyStack(pop: 0, push: 1) {
            return
        }

        if !m.gasRecordCost(cost: GasConstant.LOW) {
            return
        }

        m.stackPush(value: m.handler.balance(address: m.context.targetAddress))
    }

    /// Pushes the gas price of the transaction onto the stack.
    static func gasPrice(machine m: Machine) {
        if !m.verifyStack(pop: 0, push: 1) {
            return
        }

        if !m.gasRecordCost(cost: GasConstant.BASE) {
            return
        }

        m.stackPush(value: m.handler.gasPrice())
    }

    /// EIP-4844: pushes a transaction's versioned blob hash, or zero for an out-of-range index.
    static func blobHash(machine m: Machine) {
        // Check hardfork
        guard m.hardFork.isCancun() else {
            m.machineStatus = Machine.MachineStatus.Exit(Machine.ExitReason.Error(.HardForkNotActive))
            return
        }

        if !m.verifyStack(pop: 1) {
            return
        }

        if !m.gasRecordCost(cost: GasConstant.VERYLOW) {
            return
        }

        // Stack size was verified above; UInt.max is outside any transaction's blob list.
        let index = m.stackPop()!.getUInt ?? UInt.max
        m.stackPush(value: m.handler.getBlobHash(index: index) ?? U256.ZERO)
    }

    /// Pushes the address of the originator (sender) of the transaction onto the stack.
    static func origin(machine m: Machine) {
        if !m.verifyStack(pop: 0, push: 1) {
            return
        }

        if !m.gasRecordCost(cost: GasConstant.BASE) {
            return
        }

        m.stackPush(value: U256(from: H256(from: m.handler.origin())))
    }

    /// EIP-1344: ChainID opcode
    static func chainId(machine m: Machine) {
        // Check hardfork
        guard m.hardFork.isIstanbul() else {
            m.machineStatus = Machine.MachineStatus.Exit(Machine.ExitReason.Error(.HardForkNotActive))
            return
        }

        if !m.verifyStack(pop: 0, push: 1) {
            return
        }

        if !m.gasRecordCost(cost: GasConstant.BASE) {
            return
        }

        m.stackPush(value: m.handler.chainId())
    }

    /// Pushes the address of the miner (coinbase) of the current block onto the stack.
    static func coinbase(machine m: Machine) {
        if !m.verifyStack(pop: 0, push: 1) {
            return
        }

        if !m.gasRecordCost(cost: GasConstant.BASE) {
            return
        }

        m.stackPush(value: U256(from: H256(from: m.handler.coinbase())))
    }
}
