import CoreComponents
@testable import KeeperCore
import TonSwift
import XCTest

final class TOSQuantumSelfPayGasTests: XCTestCase {
    private func version(_ value: Int) throws -> Cell {
        try Builder().store(uint: 0xc4, bits: 8).store(uint: value, bits: 32).store(uint: 0, bits: 64).endCell()
    }

    private func gas(_ credit: UInt64, _ limit: UInt64, extended: Bool = true) throws -> Cell {
        let b = Builder()
        if extended {
            try b.store(uint: 0xd1, bits: 8).store(uint: 999_999, bits: 64).store(uint: 0, bits: 64)
        }
        try b.store(uint: extended ? 0xde : 0xdd, bits: 8).store(uint: 1, bits: 64).store(uint: limit, bits: 64)
        if extended { try b.store(uint: UInt64.max, bits: 64) }
        return try b.store(uint: credit, bits: 64).store(uint: 0, bits: 64)
            .store(uint: 0, bits: 64).store(uint: 0, bits: 64).endCell()
    }

    func testIndependentBoundariesAndLiveGas() throws {
        let profiles: [(TOSQuantumPrimarySuite, TOSQuantumRole, UInt64, UInt64)] = [
            (.mlDSA87, .primary, 32_000, 34_000), (.mlDSA65, .primary, 26_000, 29_000),
            (.mlDSA87, .rescue, 20_000, 24_000), (.mlDSA65, .rescue, 20_000, 24_000)]
        for (suite, role, credit, limit) in profiles {
            func check(_ c: UInt64, _ l: UInt64, vm: Int = 17, extended: Bool = true) throws {
                try TOSQuantumSelfPayGas.validate(version: version(vm), gas: gas(c, l, extended: extended), suite: suite, role: role)
            }
            XCTAssertThrowsError(try check(credit - 1, .max)) { error in
                guard case TOSQuantumNetworkAdmissionError.credit(credit - 1, credit) = error else {
                    return XCTFail("Unexpected credit error: \(error)")
                }
            }
            XCTAssertThrowsError(try check(.max, limit - 1)) { error in
                guard case TOSQuantumNetworkAdmissionError.limit(limit - 1, limit) = error else {
                    return XCTFail("Unexpected limit error: \(error)")
                }
            }
            try check(credit, limit)
            try check(credit + 1, limit, extended: false)
            try check(credit, limit + 1)
            XCTAssertThrowsError(try check(.max, .max, vm: 16)) { error in
                guard case TOSQuantumNetworkAdmissionError.version = error else { return XCTFail("Unexpected version error") }
            }
            if role == .rescue { try check(20_000, 2_000_000) }
            else { XCTAssertThrowsError(try check(20_000, 2_000_000)) }
            XCTAssertThrowsError(try TOSQuantumSelfPayGas.validate(version: version(17),
                gas: Builder().store(uint: 0xde, bits: 8).endCell(), suite: suite, role: role)) { error in
                XCTAssertFalse(error is TOSQuantumNetworkAdmissionError)
            }
        }
    }
}
