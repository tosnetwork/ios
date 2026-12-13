import CoreComponents

extension TOSQuantumPrimarySuite {
    var walletTitle: String {
        let name: String
        switch self {
        case .mlDSA44: name = "ML-DSA-44"
        case .mlDSA65: name = "ML-DSA-65"
        case .mlDSA87: name = "ML-DSA-87"
        }
        return "\(name) (V\(contractVersion))"
    }

    var creationGuidance: String {
        switch self {
        case .mlDSA44: return "Compatible with v16 and v17. Lowest PRIMARY signature fee."
        case .mlDSA65: return "Requires v17. PRIMARY payments need at least 26,000 gas credit and a 29,000 gas limit."
        case .mlDSA87: return "Requires v17. PRIMARY payments need at least 32,000 gas credit and a 34,000 gas limit."
        }
    }
}
