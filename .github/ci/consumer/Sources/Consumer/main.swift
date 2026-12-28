import EVMCrypto
import Interpreter
import PrimitiveTypes

let digest: H256 = Keccak256.hash(UnsafeRawBufferPointer(start: nil, count: 0))
precondition(digest == .KECCAK_EMPTY)
precondition(Opcode.STOP.rawValue == 0)

let entry = AccessListItem(address: .ZERO, storageKeys: [digest])
precondition(entry.address == .ZERO && entry.storageKeys == [digest])
