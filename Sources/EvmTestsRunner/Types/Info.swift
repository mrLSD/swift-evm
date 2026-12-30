/// `_info` of a fixture: how it was generated.
struct Info: Decodable {
    let comment: String
    let fillingRpcServer: String?
    let fillingToolVersion: String?
    let fixtureFormat: String?
    let generatedTestHash: String?
    let lllcVersion: String?
    let solidity: String?
    let source: String?
    let sourceHash: String?
    let labels: [String: String]?
    let fillingTransitionTool: String?
    let hash: String?
    let description: String?
    let url: String?
    let referenceSpec: String?
    let referenceSpecVersion: String?
    let eelsResolution: EelsResolution?

    enum CodingKeys: String, CodingKey {
        case comment
        case fillingRpcServer = "filling-rpc-server"
        case fillingToolVersion = "filling-tool-version"
        case fixtureFormat = "fixture-format"
        /// Older spelling of `fixture-format`.
        case fixtureFormatAlias = "fixture_format"
        case generatedTestHash
        case lllcVersion = "lllcversion"
        case solidity
        case source
        case sourceHash
        case labels
        case fillingTransitionTool = "filling-transition-tool"
        case hash
        case description
        case url
        case referenceSpec = "reference-spec"
        case referenceSpecVersion = "reference-spec-version"
        case eelsResolution = "eels-resolution"
        /// Statistics of the generator, not read.
        case metadata
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.strictContainer(keyedBy: CodingKeys.self)
        comment = try fields.decode(String.self, forKey: .comment)
        fillingRpcServer = try fields.decodeIfPresent(String.self, forKey: .fillingRpcServer)
        fillingToolVersion = try fields.decodeIfPresent(String.self, forKey: .fillingToolVersion)
        if fields.contains(.fixtureFormat) && fields.contains(.fixtureFormatAlias) {
            throw DecodingError.dataCorruptedError(
                forKey: .fixtureFormatAlias, in: fields, debugDescription: "Both fixture-format and fixture_format are present"
            )
        }
        fixtureFormat = try fields.decodeIfPresent(String.self, forKey: .fixtureFormat)
            ?? fields.decodeIfPresent(String.self, forKey: .fixtureFormatAlias)
        generatedTestHash = try fields.decodeIfPresent(String.self, forKey: .generatedTestHash)
        lllcVersion = try fields.decodeIfPresent(String.self, forKey: .lllcVersion)
        solidity = try fields.decodeIfPresent(String.self, forKey: .solidity)
        source = try fields.decodeIfPresent(String.self, forKey: .source)
        sourceHash = try fields.decodeIfPresent(String.self, forKey: .sourceHash)
        labels = try fields.decodeIfPresent([String: String].self, forKey: .labels)
        fillingTransitionTool = try fields.decodeIfPresent(String.self, forKey: .fillingTransitionTool)
        hash = try fields.decodeIfPresent(String.self, forKey: .hash)
        description = try fields.decodeIfPresent(String.self, forKey: .description)
        url = try fields.decodeIfPresent(String.self, forKey: .url)
        referenceSpec = try fields.decodeIfPresent(String.self, forKey: .referenceSpec)
        referenceSpecVersion = try fields.decodeIfPresent(String.self, forKey: .referenceSpecVersion)
        eelsResolution = try fields.decodeIfPresent(EelsResolution.self, forKey: .eelsResolution)
    }
}

/// Version of the execution specifications that filled the fixture.
struct EelsResolution: Decodable {
    let gitUrl: String
    let branch: String
    let commit: String

    enum CodingKeys: String, CodingKey {
        case gitUrl = "git-url"
        case branch, commit
    }
}
