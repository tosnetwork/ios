import XCTest
@testable import CoreComponents
final class TOSQuantumProofBridgeTests: XCTestCase {
    func testProvenHeadJSONIntegerStorageRetainsUnsigned64BitRange() throws {
        for text in ["0", "9223372036854775808", "18446744073709551615"] {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("{\"lt\":\(text)}".utf8)) as? [String: Any])
            XCTAssertEqual(try TOSQuantumProofBridge.transactionLogicalTime(object["lt"]), UInt64(text))
        }
        for text in ["true", "-1", "1.25", "18446744073709551616", "\"123\""] {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("{\"lt\":\(text)}".utf8)) as? [String: Any])
            XCTAssertThrowsError(try TOSQuantumProofBridge.transactionLogicalTime(object["lt"]))
        }
        XCTAssertThrowsError(try TOSQuantumProofBridge.transactionLogicalTime(NSNumber(value: 1.0)))
    }

    func testPinnedSimulationProfiles() {
        for version: UInt32 in [15, 16, 17, 18, .max] {
            for wallet: UInt32 in [0, 1, 2, 3, .max] {
                XCTAssertEqual(TOSQuantumProofBridge.supportsSelfPaySimulation(globalVersion: version, walletVersion: wallet),
                               (version == 16 && wallet == 1) || (version == 17 && (1...3).contains(wallet)), "protocol \(version), wallet \(wallet)")
            }
        }
    }

    func testCommitteeRotations() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "quantum-proof", withExtension: nil))
        for committee in ["44", "65", "87", "44-65", "44-87", "65-87", "44-65-87"] {
            let directory = root.appendingPathComponent("committees/" + committee)
            func bytes(_ name: String) throws -> Data { try Data(contentsOf: directory.appendingPathComponent(name)) }
            let anchor = try bytes("anchor.json")
            let request = try bytes("request.json")
            let chain = try bytes("material/chain-0000.tl")
            func verify(_ proof: Data) throws -> Data {
                try TOSQuantumProofBridge.verify(anchor: anchor, request: request, state: Data(), now: 1791200932,
                    material: [.init(kind: 2, bytes: proof)]).verified
            }
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: verify(chain)) as? [String: Any])
            XCTAssertEqual(json["status"] as? String, "verified", committee)
            let requestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: request) as? [String: Any])
            let expected = try XCTUnwrap(requestJSON["target"] as? [String: Any])
            let target = try XCTUnwrap(json["target"] as? [String: Any])
            for field in ["root_hash", "file_hash"] {
                XCTAssertEqual(try XCTUnwrap(target[field] as? String), try XCTUnwrap(expected[field] as? String), committee)
            }
            var corrupted = chain
            corrupted[corrupted.count - 32] ^= 1
            XCTAssertThrowsError(try verify(corrupted), committee)
        }
    }

    func testRealHistoricalProofAndMissingMaterialRefusal() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "quantum-proof", withExtension: nil))
        func bytes(_ path: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent(path)) }
        let anchor = try bytes("anchor.json"), request = try bytes("historical-request.json")
        let material = try [(2, "chain-0000.tl"), (4, "config.tl"), (5, "account.tl"), (6, "exec-config.tl")].map { kind, name in
            TOSQuantumProofBridge.Material(kind: UInt32(kind), bytes: try bytes("historical/" + name))
        }
        let result = try TOSQuantumProofBridge.verify(anchor: anchor, request: request, state: Data(), now: 1791200932, material: material)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: result.verified) as? [String: Any])
        XCTAssertEqual(object["status"] as? String, "verified")
        XCTAssertTrue(result.nextState.isEmpty)
        let bound = try TOSQuantumProofBridge.verifyHistoricalBound(anchor: anchor, request: request, now: 1791200932, material: material)
        let account = try XCTUnwrap(object["account"] as? [String: Any])
        let codeText = try XCTUnwrap(account["code_hash"] as? String)
        let code = Data(stride(from: 0, to: codeText.count, by: 2).map { offset -> UInt8 in
            let start = codeText.index(codeText.startIndex, offsetBy: offset)
            return UInt8(codeText[start..<codeText.index(start, offsetBy: 2)], radix: 16)!
        })
        XCTAssertFalse(try bound.accountState(expectedAddress: "-1:" + String(repeating: "33", count: 32), expectedCodeHash: code).isEmpty)
        XCTAssertThrowsError(try bound.accountState(expectedAddress: "-1:" + String(repeating: "44", count: 32), expectedCodeHash: code))
        XCTAssertThrowsError(try bound.accountState(expectedAddress: "-1:" + String(repeating: "33", count: 32), expectedCodeHash: Data(repeating: 0, count: 32)))
        XCTAssertThrowsError(try bound.requireLive(now: 1791200932, maximumAge: 300))
        try bound.requireSameCheckpoint(bound)

        XCTAssertThrowsError(try TOSQuantumProofBridge.verify(anchor: anchor, request: request, state: Data(), now: 1791200932, material: []))
    }
}
