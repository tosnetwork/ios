import CoreComponents
import Foundation
import TonSwift

public enum TOSQuantumNetworkAdmissionError: LocalizedError {
    case version, credit(UInt64, UInt64), limit(UInt64, UInt64)

    public var errorDescription: String? {
        switch self {
        case .version: return "This wallet requires protocol version 17 or later."
        case let .credit(actual, minimum): return "Basechain gas credit is \(actual). This payment requires \(minimum)."
        case let .limit(actual, minimum): return "Paid gas limit is \(actual). This payment requires \(minimum)."
        }
    }
}

internal enum TOSQuantumSelfPayGas {
    static func requirePayment(_ observation: TOSQuantumAccountReader.Observation,
                               role: TOSQuantumRole, now: Int64) throws {
        let suite = observation.identity.wallet.initialAuthority.suite
        guard suite != .mlDSA44 else { return }
        try observation.requireFresh(now: now)
        try observation.network.requireSameCheckpoint(observation.proof)
        func config(_ index: Int) throws -> Cell {
            try TOSRPCOrdinaryBOC.decode(observation.network.provenConfigParam(index).base64EncodedString())
        }
        try validate(version: config(8), gas: config(21), suite: suite, role: role)
    }

    static func validate(version: Cell, gas: Cell, suite: TOSQuantumPrimarySuite, role: TOSQuantumRole) throws {
        try TOSQuantumSelfPayAuthority.ordinary(version)
        let v = try version.beginParse()
        guard try v.loadUint(bits: 8) == 0xc4 else { throw TOSPQError.invalidInput }
        let protocolVersion = try v.loadUint(bits: 32)
        try v.skip(64)
        try v.endParse()
        guard protocolVersion >= 17 else { throw TOSQuantumNetworkAdmissionError.version }

        try TOSQuantumSelfPayAuthority.ordinary(gas)
        let prices = try gas.beginParse()
        var tag = try prices.loadUint(bits: 8)
        while tag == 0xd1 {
            try prices.skip(128)
            tag = try prices.loadUint(bits: 8)
        }
        guard tag == 0xdd || tag == 0xde else { throw TOSPQError.invalidInput }
        try prices.skip(64)
        let limit = try prices.loadUint(bits: 64)
        if tag == 0xde { try prices.skip(64) }
        let credit = try prices.loadUint(bits: 64)
        try prices.skip(192)
        try prices.endParse()

        let minimum: (credit: UInt64, limit: UInt64)
        switch (suite, role) {
        case (.mlDSA87, .primary): minimum = (32_000, 34_000)
        case (.mlDSA65, .primary): minimum = (26_000, 29_000)
        case (.mlDSA87, .rescue), (.mlDSA65, .rescue): minimum = (20_000, 24_000)
        case (.mlDSA44, _): throw TOSPQError.invalidInput
        }
        guard credit >= minimum.credit else { throw TOSQuantumNetworkAdmissionError.credit(credit, minimum.credit) }
        guard limit >= minimum.limit else { throw TOSQuantumNetworkAdmissionError.limit(limit, minimum.limit) }
    }
}
