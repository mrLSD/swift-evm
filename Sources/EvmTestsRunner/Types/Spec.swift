import ArgumentParser
import Interpreter

/// Hard forks named by the fixtures, in activation order.
enum Spec: Comparable {
    case Frontier
    case Homestead
    case Tangerine
    case SpuriousDragon
    case Byzantium
    /// Replaced on mainnet by Petersburg, which activated at the same block.
    case Constantinople
    case Petersburg
    case Istanbul
    case Berlin
    case London
    case Merge
    case Shanghai
    case Cancun
    case Prague
    case Osaka

    /// Names used by the fixtures. A transition such as `BerlinToLondonAt5` stands for its later fork.
    private static let names: [String: Spec] = [
        "Frontier": .Frontier,
        "Homestead": .Homestead,
        "FrontierToHomesteadAt5": .Homestead,
        "EIP150": .Tangerine,
        "TangerineWhistle": .Tangerine,
        "HomesteadToDaoAt5": .Tangerine,
        "HomesteadToEIP150At5": .Tangerine,
        "EIP158": .SpuriousDragon,
        "SpuriousDragon": .SpuriousDragon,
        "Byzantium": .Byzantium,
        "EIP158ToByzantiumAt5": .Byzantium,
        "Constantinople": .Constantinople,
        "ConstantinopleFix": .Constantinople,
        "ByzantiumToConstantinopleAt5": .Constantinople,
        "ByzantiumToConstantinopleFixAt5": .Constantinople,
        "Petersburg": .Petersburg,
        "Istanbul": .Istanbul,
        "Berlin": .Berlin,
        "London": .London,
        "BerlinToLondonAt5": .London,
        "Merge": .Merge,
        "Paris": .Merge,
        "Shanghai": .Shanghai,
        "Cancun": .Cancun,
        "Prague": .Prague,
        "Osaka": .Osaka
    ]

    /// Returns the fork with this fixture name.
    static func fromStr(_ value: String) throws -> Spec {
        guard let spec = names[value] else {
            throw InvalidValue(reason: "Unknown Spec value: \(value)")
        }
        return spec
    }

    /// Execution rules of the fork. Nil for the forks before Istanbul, which the runner leaves out.
    var hardFork: HardFork? {
        switch self {
        case .Istanbul: .Istanbul
        case .Berlin: .Berlin
        case .London: .London
        case .Merge: .Paris
        case .Shanghai: .Shanghai
        case .Cancun: .Cancun
        case .Prague: .Prague
        case .Osaka: .Osaka
        default: nil
        }
    }
}

extension Spec: ExpressibleByArgument {
    /// Rejects the forks before Istanbul, which the runner leaves out.
    init?(argument: String) {
        guard let spec = Self.names[argument] else {
            return nil
        }
        guard spec.hardFork != nil else {
            return nil
        }
        self = spec
    }
}
