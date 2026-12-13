import BigInt
import CoreComponents
@testable import KeeperCore
import TonSwift
import XCTest

final class TOSQuantumSelfPayFeeReserveTests: XCTestCase {
    private typealias Reserve = TOSQuantumSelfPayFeeReserve

    private func prices(_ lump: Int, _ bits: Int, _ cells: Int) throws -> Cell {
        try Builder().store(uint: 0xea, bits: 8).store(uint: lump, bits: 64)
            .store(uint: bits, bits: 64).store(uint: cells, bits: 64).store(uint: 0, bits: 64).endCell()
    }

    func testExactBalanceForEachRoleWithAndWithoutDeployment() throws {
        let body = try Builder().store(bit: true).endCell()
        let state = try Builder().store(ref: body).endCell()
        let base = try prices(7, 65536, 65536), master = try prices(17, 131072, 65536)
        for bytes in [2420, 3309, 4627, 7856] {
            for deploy in [false, true] {
                let roots = deploy ? [body, state] : [body]
                let externalFee = 7 + 1601 + bytes * 8 + (bytes + 126) / 127 + (deploy ? 4 : 3)
                let internalFee = 17 + 1601 * 2 + 3
                let expected = BigUInt(1000 + 123 + 9 + externalFee + internalFee)
                func check(_ balance: BigUInt) throws {
                    try Reserve.requireBalance(balance, amount: 1000, gas: 123, storage: 9, inbound: roots,
                        signatureBytes: bytes, outbound: body, importPrices: base, forwardPrices: master)
                }
                XCTAssertThrowsError(try check(expected - 1))
                try check(expected)
            }
        }
    }

    func testFlatAndMeteredGas() throws {
        let b = try Builder().store(uint: 0xd1, bits: 8).store(uint: 100, bits: 64).store(uint: 10, bits: 64)
            .store(uint: 0xde, bits: 8).store(uint: 32769, bits: 64).store(uint: 102, bits: 64)
        for _ in 0..<5 { try b.store(uint: 0, bits: 64) }
        XCTAssertEqual(try Reserve.gas(b.endCell()), 12)
        XCTAssertThrowsError(try Reserve.gas(prices(1, 2, 3)))
    }

    func testStorageAccumulatorOverflowRefusesTheSchedule() throws {
        let root = try Builder().store(uint: 3, bits: 2).store(bit: false).store(uint: 32, bits: 6)
            .store(uint: 0xcc, bits: 8).store(uint: 0, bits: 32).store(uint: UInt64.max, bits: 64)
            .store(uint: UInt64.max, bits: 64).store(uint: 0, bits: 64).store(uint: 0, bits: 64).endCell()
        let maximumCounter: UInt64 = (1 << 48) - 1
        XCTAssertThrowsError(try Reserve.storage(root, bits: maximumCounter, cells: maximumCounter,
                                                 lastPaid: 1, deadline: UInt32.max))
    }

    func testStorageClipsPeriodsAndRoundsOnce() throws {
        func leaf(_ since: Int, _ rate: Int) throws -> Cell {
            try Builder().store(uint: 0, bits: 2).store(uint: 0xcc, bits: 8).store(uint: since, bits: 32)
                .store(uint: rate, bits: 64).store(uint: 0, bits: 64).store(uint: 0, bits: 64)
                .store(uint: 0, bits: 64).endCell()
        }
        func root(_ secondKey: Int) throws -> Cell {
            // Long label, 31-bit common prefix of keys 2 and 3.
            try Builder().store(uint: 2, bits: 2).store(uint: 31, bits: 6).store(uint: 1, bits: 31)
                .store(ref: leaf(2, 10000)).store(ref: leaf(secondKey, 20000)).endCell()
        }
        let schedule = try root(3)
        XCTAssertEqual(try Reserve.storage(schedule, bits: 1, cells: 0, lastPaid: 1, deadline: 5), 1)
        XCTAssertEqual(try Reserve.storage(schedule, bits: 1, cells: 0, lastPaid: 0, deadline: 5), 0)
        XCTAssertThrowsError(try Reserve.storage(root(4), bits: 1, cells: 0, lastPaid: 2, deadline: 5))
    }
}
