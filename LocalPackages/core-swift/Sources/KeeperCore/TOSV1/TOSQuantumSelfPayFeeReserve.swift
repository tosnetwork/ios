import BigInt
import CoreComponents
import Foundation
import TonSwift

internal enum TOSQuantumSelfPayFeeReserve {
    static let indices = [8, 18, 19, 21, 25, 48]

    static func indices(for intent: TOSQuantumPaymentIntent) -> [Int] {
        intent.recipient.workchain == -1 ? (indices + [24]).sorted() : indices
    }

    static func check(_ observation: TOSQuantumAccountReader.Observation, request: TOSQuantumSelfPayRequest,
                      deployment: Bool, intent: TOSQuantumPaymentIntent?, deadline: UInt32) throws {
        try observation.network.requireSameCheckpoint(observation.proof)
        func config(_ index: Int) throws -> Cell {
            try TOSRPCOrdinaryBOC.decode(observation.network.provenConfigParam(index).base64EncodedString())
        }
        let snapshot = observation.snapshot
        var roots = [request.request]
        if deployment { roots.append(observation.identity.wallet.stateInit) }
        let signatureBytes = request.role == .primary ? request.suite.signatureSize : request.role.signatureSize
        guard signatureBytes > 0 else { throw TOSPQError.invalidInput }
        let outbound = try intent.map { try Builder().store($0.internalMessage()).endCell() }
        let base = try config(25)
        let forwarding = try intent?.recipient.workchain == -1 ? config(24) : base
        let accrued = try storage(config(18), bits: snapshot.usedBits, cells: snapshot.usedCells,
                                  lastPaid: snapshot.lastPaid, deadline: deadline)
        try requireBalance(snapshot.balance, amount: intent?.amount ?? 0, gas: gas(config(21)),
                           storage: accrued + snapshot.storageDebt, inbound: roots, signatureBytes: signatureBytes,
                           outbound: outbound, importPrices: base, forwardPrices: forwarding)
    }

    static func requireBalance(_ balance: BigUInt, amount: BigUInt, gas: BigUInt, storage: BigUInt,
                               inbound: [Cell], signatureBytes: Int, outbound: Cell?,
                               importPrices: Cell, forwardPrices: Cell) throws {
        let incoming = try size(inbound)
        var required = try amount + gas + storage + forward(importPrices,
            bits: incoming.bits + signatureBytes * 8 + 1600, cells: incoming.cells + (signatureBytes + 126) / 127 + 2)
        if let outbound {
            let outgoing = try size([outbound])
            required += try forward(forwardPrices, bits: outgoing.bits + 1600, cells: outgoing.cells + 2)
        }
        guard balance >= required else { throw TOSQuantumPreparedPayment.Error.insufficientValue }
    }

    static func size(_ roots: [Cell]) throws -> (bits: Int, cells: Int) {
        var stack = roots, seen = Set<Data>(), bits = 0
        while let cell = stack.popLast() {
            guard seen.insert(cell.hash()).inserted else { continue }
            guard seen.count <= 65536 else { throw TOSPQError.invalidInput }
            bits += cell.bits.length
            stack.append(contentsOf: cell.refs)
        }
        return (bits, seen.count)
    }

    private static func rounded(_ value: BigUInt) throws -> BigUInt {
        let numerator = value + 65535
        guard numerator.bitWidth <= 128 else { throw TOSPQError.invalidInput }
        return numerator >> 16
    }

    static func gas(_ cell: Cell) throws -> BigUInt {
        let s = try cell.beginParse()
        var flatLimit: UInt64 = 0, flatPrice: UInt64 = 0
        var tag = try s.loadUint(bits: 8)
        if tag == 0xd1 {
            flatLimit = try s.loadUint(bits: 64)
            flatPrice = try s.loadUint(bits: 64)
            tag = try s.loadUint(bits: 8)
        }
        guard tag == 0xdd || tag == 0xde else { throw TOSPQError.invalidInput }
        let price = try s.loadUint(bits: 64), limit = try s.loadUint(bits: 64)
        if tag == 0xde { try s.skip(64) }
        try s.skip(256)
        try s.endParse()
        return try BigUInt(flatPrice) + rounded(BigUInt(limit - min(flatLimit, limit)) * BigUInt(price))
    }

    static func forward(_ cell: Cell, bits: Int, cells: Int) throws -> BigUInt {
        let s = try cell.beginParse()
        guard try s.loadUint(bits: 8) == 0xea else { throw TOSPQError.invalidInput }
        let lump = try s.loadUint(bits: 64), bitPrice = try s.loadUint(bits: 64), cellPrice = try s.loadUint(bits: 64)
        try s.skip(64)
        try s.endParse()
        return try BigUInt(lump) + rounded(BigUInt(bits) * BigUInt(bitPrice) + BigUInt(cells) * BigUInt(cellPrice))
    }

    // Decode Hashmap 32 StoragePrices in key order. Each valid leaf commits to its
    // full key, so a shared subtree at another prefix cannot form a valid schedule.
    static func storage(_ root: Cell, bits: UInt64, cells: UInt64, lastPaid: UInt32, deadline: UInt32) throws -> BigUInt {
        var periods = [(since: UInt32, rate: BigUInt)]()
        var visited = Set<Data>()
        func walk(_ cell: Cell, _ prefix: UInt32, _ remaining: Int) throws {
            guard visited.insert(cell.hash()).inserted else { throw TOSPQError.invalidInput }
            let s = try cell.beginParse()
            let long = try s.loadBoolean()
            let same = long ? try s.loadBoolean() : false
            let repeatBit = same ? try s.loadBoolean() : false
            let length: Int
            if long {
                let width = Int.bitWidth - remaining.leadingZeroBitCount
                length = width == 0 ? 0 : Int(try s.loadUint(bits: width))
            } else {
                var n = 0
                while try s.loadBoolean() {
                    n += 1
                    guard n <= remaining else { throw TOSPQError.invalidInput }
                }
                length = n
            }
            guard length <= remaining else { throw TOSPQError.invalidInput }
            var key = prefix
            for _ in 0..<length {
                let bit = same ? repeatBit : try s.loadBoolean()
                key = (key << 1) | (bit ? 1 : 0)
            }
            if length < remaining {
                let left = try s.loadRef(), right = try s.loadRef()
                try s.endParse()
                try walk(left, key << 1, remaining - length - 1)
                try walk(right, (key << 1) | 1, remaining - length - 1)
            } else {
                guard try s.loadUint(bits: 8) == 0xcc, try s.loadUint(bits: 32) == UInt64(key) else {
                    throw TOSPQError.invalidInput
                }
                let bitPrice = try s.loadUint(bits: 64), cellPrice = try s.loadUint(bits: 64)
                try s.skip(128)
                try s.endParse()
                periods.append((key, BigUInt(bits) * BigUInt(bitPrice) + BigUInt(cells) * BigUInt(cellPrice)))
            }
        }
        try walk(root, 0, 32)
        guard lastPaid != 0 else { return 0 }
        var total: BigUInt = 0
        for (index, period) in periods.enumerated() {
            let start = max(lastPaid, period.since)
            let end = min(deadline, index + 1 < periods.count ? periods[index + 1].since : deadline)
            if end > start { total += BigUInt(end - start) * period.rate }
        }
        return try rounded(total)
    }
}
