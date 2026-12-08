import Foundation
import SwiftParser
import SwiftSyntax

final class ConditionVisitor: SyntaxVisitor {
    var separators: [TokenSyntax] = []

    override func visit(_ node: ConditionElementListSyntax) -> SyntaxVisitorContinueKind {
        separators.append(contentsOf: node.dropLast().compactMap(\.trailingComma))
        return .visitChildren
    }
}

var failed = false
for path in CommandLine.arguments.dropFirst() {
    do {
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let tree = Parser.parse(source: source)
        if tree.hasError {
            print("\(path): error: SwiftParser could not parse this file")
            failed = true
        }
        let visitor = ConditionVisitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        if visitor.separators.isEmpty {
            continue
        }

        let converter = SourceLocationConverter(fileName: path, tree: tree)
        for comma in visitor.separators {
            let location = comma.startLocation(converter: converter)
            print("\(path):\(location.line):\(location.column): error: use Boolean operators or separate checks in if, guard, and while conditions")
        }
        failed = true
    } catch {
        print("\(path): error: \(error.localizedDescription)")
        failed = true
    }
}

exit(failed ? 1 : 0)
