import Nimble
import PrimitiveTypes
import Quick

@testable import Interpreter

final class InterpreterHardForkSpec: QuickSpec {
    override class func spec() {
        describe("Hard fork Enumeration") {
            context("HardFork rawValue") {
                it("should have correct rawValue for all HardFork cases") {
                    let hardForkRawValues: [HardFork: UInt8] = [
                        .Frontier: 0x00,
                        .Homestead: 0x01,
                        .Tangerine: 0x02,
                        .SpuriousDragon: 0x03,
                        .Byzantium: 0x04,
                        .Constantinople: 0x05,
                        .Istanbul: 0x06,
                        .Berlin: 0x07,
                        .London: 0x08,
                        .Paris: 0x09,
                        .Shanghai: 0x0a,
                        .Cancun: 0x0b,
                        .Prague: 0x0c,
                        .Osaka: 0x0d,
                    ]

                    // Check that covered all cases
                    expect(HardFork.allCases.count).to(equal(hardForkRawValues.count))

                    for (hardFork, rawValue) in hardForkRawValues {
                        expect(hardFork.rawValue).to(
                            equal(rawValue),
                            description:
                            "HardFork \(hardFork) should have rawValue \(String(format: "0x%02X", rawValue))"
                        )
                    }
                }

                it("latest hard fork should be correct") {
                    expect(HardFork.latest()).to(equal(HardFork.Prague))
                }
            }

            context("HardFork in Machine") {
                it("validate Machine hard fork") {
                    let m = Machine(data: [], code: [], gasLimit: 100, memoryLimit: 1024, context: TestMachine.defaultContext(), state: ExecutionState(), handler: TestHandler(), hardFork: HardFork.London)
                    expect(m.hardFork).to(equal(HardFork.London))
                }

                it("validate Machine hard fork has latest hard fork") {
                    let m = Machine(data: [], code: [], gasLimit: 100, context: TestMachine.defaultContext(), state: ExecutionState(), handler: TestHandler())
                    expect(m.hardFork).to(equal(HardFork.latest()))
                }
            }
        }

        context("Test for description of each case") {
            it("should return correct description for all HardFork cases") {
                let hardForkDescriptions: [HardFork: String] = [
                    .Frontier: "Frontier",
                    .Homestead: "Homestead",
                    .Tangerine: "Tangerine",
                    .SpuriousDragon: "SpuriousDragon",
                    .Byzantium: "Byzantium",
                    .Constantinople: "Constantinople",
                    .Istanbul: "Istanbul",
                    .Berlin: "Berlin",
                    .London: "London",
                    .Paris: "Paris",
                    .Shanghai: "Shanghai",
                    .Cancun: "Cancun",
                    .Prague: "Prague",
                    .Osaka: "Osaka",
                ]

                // Check that covered all cases
                expect(HardFork.allCases.count).to(equal(hardForkDescriptions.count))

                for (hardFork, description) in hardForkDescriptions {
                    expect(hardFork.description).to(
                        equal(description),
                        description:
                        "\(hardFork) should have description \"\(description)\""
                    )
                }
            }
        }

        context("Validate functions isHardFork") {
            it("should return true for all cases") {
                expect(HardFork.Frontier.isFrontier()).to(beTrue())
                expect(HardFork.Homestead.isHomestead()).to(beTrue())
                expect(HardFork.Tangerine.isTangerine()).to(beTrue())
                expect(HardFork.SpuriousDragon.isSpuriousDragon()).to(beTrue())
                expect(HardFork.Byzantium.isByzantium()).to(beTrue())
                expect(HardFork.Constantinople.isConstantinople()).to(beTrue())
                expect(HardFork.Istanbul.isIstanbul()).to(beTrue())
                expect(HardFork.Berlin.isBerlin()).to(beTrue())
                expect(HardFork.London.isLondon()).to(beTrue())
                expect(HardFork.Paris.isParis()).to(beTrue())
                expect(HardFork.Shanghai.isShanghai()).to(beTrue())
                expect(HardFork.Cancun.isCancun()).to(beTrue())
                expect(HardFork.Prague.isPrague()).to(beTrue())
                expect(HardFork.Osaka.isOsaka()).to(beTrue())
            }

            it("disables each predicate on earlier forks and keeps it enabled on later forks") {
                let rules: [(activation: HardFork, isActive: (HardFork) -> Bool)] = [
                    (.Frontier, { $0.isFrontier() }),
                    (.Homestead, { $0.isHomestead() }),
                    (.Tangerine, { $0.isTangerine() }),
                    (.SpuriousDragon, { $0.isSpuriousDragon() }),
                    (.Byzantium, { $0.isByzantium() }),
                    (.Constantinople, { $0.isConstantinople() }),
                    (.Istanbul, { $0.isIstanbul() }),
                    (.Berlin, { $0.isBerlin() }),
                    (.London, { $0.isLondon() }),
                    (.Paris, { $0.isParis() }),
                    (.Shanghai, { $0.isShanghai() }),
                    (.Cancun, { $0.isCancun() }),
                    (.Prague, { $0.isPrague() }),
                    (.Osaka, { $0.isOsaka() }),
                ]

                expect(rules.map(\.activation)).to(equal(HardFork.allCases))
                for (activation, isActive) in rules {
                    let earlier = HardFork.allCases.prefix(while: { $0 != activation })
                    let later = HardFork.allCases.dropFirst(earlier.count + 1)
                    expect(earlier.filter(isActive)).to(beEmpty(), description: "before \(activation)")
                    expect(later.filter(isActive)).to(equal(Array(later)), description: "after \(activation)")
                }
            }
        }
    }
}
