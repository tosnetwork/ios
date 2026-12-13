import XCTest
import TonSwift
import CoreComponents
@testable import KeeperCore

final class TOSQuantumSelfPayTests: XCTestCase {
    func testRestoreMatchesTosctlStateInitAndExecuteHashForEverySuite() throws {
        for (resource, account) in [("tos-self-pay-restore", UInt32(0)), ("tos-self-pay-restore-id42", 42),
                                    ("tos-self-pay-restore-maxid", UInt32.max)] {
            try checkRestoreVector(resource: resource, account: account)
        }
    }

    private func checkRestoreVector(resource: String, account: UInt32) throws {
        struct Row: Decodable {
            let suite: Int32, version: UInt8
            let primary, rescue, authority, address, code_hash, state_init_boc, request_hash: String
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: resource, withExtension: "json"))
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: url))
        XCTAssertEqual(Set(rows.map(\.suite)), Set(TOSQuantumPrimarySuite.allCases.map(\.rawValue)))
        let words = "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall"
            .split(separator: " ").map(String.init)
        let namespace = Data(repeating: 0x42, count: 32)
        var password = Data()
        var master = try TOSQuantumMnemonic.masterAndWipePassword(words: words, password: &password)
        defer { master.resetBytes(in: 0..<master.count) }
        for row in rows {
            let suite = try XCTUnwrap(TOSQuantumPrimarySuite(rawValue: row.suite))
            XCTAssertEqual(suite.contractVersion, row.version)
            var primaryMaster = master, rescueMaster = master
            var primarySeed = try TOSQuantumKdf.deriveAndWipe(material: .primary(suite), master: &primaryMaster,
                network: namespace, globalID: 42, account: account, generation: 0)
            var rescueSeed = try TOSQuantumKdf.deriveAndWipe(material: .rescue, master: &rescueMaster,
                network: namespace, globalID: 42, account: account, generation: 0)
            defer {
                primarySeed.resetBytes(in: 0..<primarySeed.count)
                rescueSeed.resetBytes(in: 0..<rescueSeed.count)
            }
            let primary = try TOSQuantumSigner.publicKey(primary: suite, seed: primarySeed)
            let rescue = try TOSQuantumSigner.publicKey(role: .rescue, seed: rescueSeed)
            XCTAssertEqual(primary, Data(hex: row.primary))
            XCTAssertEqual(rescue, Data(hex: row.rescue))
            let authority = try TOSQuantumSelfPayAuthority(globalID: 42, namespace: namespace,
                primaryKey: primary, rescueKey: rescue, suite: suite)
            let wallet = try TOSQuantumSelfPayWallet(authority: authority, walletID: account)
            let profile = try TOSQuantumNetworkProfile(globalID: 42, rootHash: String(repeating: "42", count: 32),
                                                       fileHash: String(repeating: "11", count: 32))
            let record = try TOSQuantumCreationRecord(id: UUID(), profile: profile,
                identity: TOSQuantumSelfPayIdentity(wallet: wallet))
            let encoded = try JSONEncoder().encode(record)
            let decoded = try JSONDecoder().decode(TOSQuantumCreationRecord.self, from: encoded)
            XCTAssertEqual(decoded.account, account)
            XCTAssertEqual(decoded.identity.wallet.walletID, account)
            var changed = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            changed["account"] = account ^ 1
            XCTAssertThrowsError(try JSONDecoder().decode(TOSQuantumCreationRecord.self,
                from: JSONSerialization.data(withJSONObject: changed)))
            XCTAssertEqual(authority.hash, Data(hex: row.authority))
            XCTAssertEqual(wallet.code.hash(), Data(hex: row.code_hash))
            XCTAssertEqual(wallet.address, try Address.parse(row.address))
            let roots = try Cell.fromBoc(src: XCTUnwrap(Data(hex: row.state_init_boc)))
            XCTAssertEqual(roots.count, 1)
            XCTAssertEqual(roots.first?.hash(), wallet.stateInit.hash())
            let request = try TOSQuantumSelfPayRequest(wallet: wallet.address,
                state: TOSQuantumSelfPayState(authority: authority, walletID: account), role: .primary, validUntil: 1_900_000_000,
                action: .execute(Builder().endCell()), provenTime: 1_899_999_900,
                primaryPolicy: policy(["namespace": String(repeating: "42", count: 32)]))
            XCTAssertEqual(request.digest, Data(hex: row.request_hash))
        }
    }

    func testV17ProfilesBindTosctlKeysSignaturesCodeAndRequestDomains() throws {
        struct Fixture: Decodable {
            struct Row: Decodable { let role: Int32, purpose: Int32, seed: String, public_key: Data, signature: Data }
            let digest: String, cases: [Row]
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "tos-self-pay-v17-signatures", withExtension: "json"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let digest = try XCTUnwrap(Data(hex: fixture.digest))
        let cp48 = try vector()
        for suite in TOSQuantumPrimarySuite.allCases {
            let primary = try XCTUnwrap(fixture.cases.first { $0.role == suite.rawValue })
            let rescue = try XCTUnwrap(fixture.cases.first { $0.role == 2 })
            XCTAssertEqual(try TOSQuantumSigner.publicKey(primary: suite, seed: XCTUnwrap(Data(hex: primary.seed))), primary.public_key)
            XCTAssertTrue(TOSQuantumSigner.verify(primary: suite, publicKey: primary.public_key,
                                                  digest: digest, signature: primary.signature))
            let authority = try TOSQuantumSelfPayAuthority(globalID: 42, namespace: bytes(cp48, "namespace"),
                primaryKey: primary.public_key, rescueKey: rescue.public_key, suite: suite)
            let wallet = try TOSQuantumSelfPayWallet(authority: authority)
            let identity = try TOSQuantumSelfPayIdentity(wallet: wallet)
            let decoded = try TOSQuantumSelfPayIdentity(boc: identity.toBOC())
            XCTAssertEqual(decoded.wallet.initialAuthority.suite, suite)
            XCTAssertEqual(decoded.address, wallet.address)
            let state = try wallet.readState(account: wallet.address, code: wallet.code, data: wallet.initialData)
            let req = try TOSQuantumSelfPayRequest(wallet: wallet.address, state: state, role: .primary,
                validUntil: 200, action: .execute(Builder().endCell()), provenTime: 100, primaryPolicy: policy(cp48))
            XCTAssertEqual(try req.request.beginParse().loadUint(bits: 32), 0x51535030 + UInt64(suite.contractVersion))
            let signature = try TOSQuantumSigner.sign(primary: suite, seed: XCTUnwrap(Data(hex: primary.seed)),
                expectedPublicKey: primary.public_key, digest: req.digest)
            XCTAssertNoThrow(try req.submission(signature: signature))
            for wrong in TOSQuantumPrimarySuite.allCases where wrong != suite {
                XCTAssertThrowsError(try TOSQuantumSelfPayState.parse(state.cell, suite: wrong))
                XCTAssertFalse(TOSQuantumSigner.verify(primary: wrong, publicKey: primary.public_key,
                                                       digest: digest, signature: primary.signature))
            }
        }
    }

    private func vector() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "tos-quantum-self-pay", withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func bytes(_ v: [String: Any], _ key: String) throws -> Data {
        Data(hex: try XCTUnwrap(v[key] as? String))
    }
    private func authority(_ v: [String: Any], policy: TOSQuantumPolicy = .ready) throws -> TOSQuantumSelfPayAuthority {
        try TOSQuantumSelfPayAuthority(globalID: 42, namespace: bytes(v, "namespace"),
            primaryKey: bytes(v, "primary_key"), rescueKey: bytes(v, "rescue_key"), policy: policy)
    }
    private func policy(_ v: [String: Any], retired: UInt16 = 0) throws -> Cell {
        try Builder().store(uint: 0xa1, bits: 8).store(data: bytes(v, "namespace")).store(uint: 0, bits: 64)
            .store(uint: retired, bits: 16).store(bit: false)
            .store(data: Data(hex: "5e4380aedc95f8cb72de55f7506de0269b47c03ad1d1ed0e5184c332544262c0")).endCell()
    }

    func testV17ControlRequestsBindPrimarySuiteAndRetirementBit() throws {
        let namespace = Data(repeating: 17, count: 32), rescue = Data(repeating: 34, count: 32)
        for suite in [TOSQuantumPrimarySuite.mlDSA65, .mlDSA87] {
            func authority(_ selected: TOSQuantumPrimarySuite, policy: TOSQuantumPolicy = .ready) throws -> TOSQuantumSelfPayAuthority {
                try TOSQuantumSelfPayAuthority(globalID: 42, namespace: namespace,
                    primaryKey: Data(repeating: 1, count: selected.publicKeySize), rescueKey: rescue, policy: policy, suite: selected)
            }
            let original = try authority(suite)
            let wallet = try TOSQuantumSelfPayWallet(authority: original)
            let state = try TOSQuantumSelfPayState(authority: original)
            func request(_ action: TOSQuantumSelfPayAction, state: TOSQuantumSelfPayState) throws -> TOSQuantumSelfPayRequest {
                try TOSQuantumSelfPayRequest(wallet: wallet.address, state: state, role: .rescue,
                    validUntil: 101, action: action, provenTime: 100)
            }
            let active = try TOSQuantumSelfPayState(authority: original, walletID: 42, seqno: 7,
                epoch: 8, primaryNonce: 9, rescueNonce: 10)
            for action: TOSQuantumControlAction in [.configureRequired, .lockPrimary, .migrate(original)] {
                let (_, next) = try action.transition(from: active)
                XCTAssertEqual(next.epoch, 9)
                XCTAssertEqual(next.walletID, 42)
                XCTAssertEqual(next.primaryNonce, 0)
                XCTAssertEqual(next.rescueNonce, 0)
                switch action {
                case .configureRequired:
                    XCTAssertEqual(next.seqno, 8)
                    XCTAssertEqual(next.authority.policy, .required)
                case .lockPrimary:
                    XCTAssertEqual(next.seqno, 7)
                    XCTAssertEqual(next.retired, UInt16(1) << suite.rawValue)
                case .migrate:
                    XCTAssertEqual(next.seqno, 0)
                    XCTAssertEqual(next.authority.hash, original.hash)
                }
            }
            let lock = try request(.lockPrimary, state: state)
            let payload = try XCTUnwrap(lock.request.refs.first).beginParse()
            XCTAssertEqual(try payload.loadUint(bits: 32), 0x4c4f434b)
            XCTAssertEqual(try payload.loadUint(bits: 8), UInt64(suite.rawValue))
            XCTAssertThrowsError(try request(.migrate(authority(.mlDSA44, policy: .required)), state: state))
            let retired = try TOSQuantumSelfPayState(authority: original, retired: UInt16(1) << suite.rawValue)
            XCTAssertThrowsError(try TOSQuantumSelfPayState(authority: original, retired: 2))
            XCTAssertThrowsError(try request(.migrate(original), state: retired))
            XCTAssertNoThrow(try request(.migrate(authority(suite, policy: .required)), state: retired))
            XCTAssertNoThrow(try request(.execute(Builder().endCell()), state: retired))
            XCTAssertNoThrow(try request(.configureRequired, state: state))
            let empty = try TOSQuantumSelfPayAuthority(globalID: 42, namespace: namespace,
                primaryKey: Data(count: suite.publicKeySize), rescueKey: rescue, suite: suite)
            XCTAssertThrowsError(try TOSQuantumSelfPayWallet(authority: empty))
        }
    }

    func testReadyMigrationAndPrimaryRequirePolicyWhileRequiredRescueDoesNot() throws {
        let v = try vector(), a = try authority(v), wallet = try TOSQuantumSelfPayWallet(authority: a)
        let state = try TOSQuantumSelfPayState(authority: a)
        func migrate(_ successor: TOSQuantumSelfPayAuthority, _ cp48: Cell? = nil) throws -> TOSQuantumSelfPayRequest {
            try TOSQuantumSelfPayRequest(wallet: wallet.address, state: state, role: .rescue,
                validUntil: 1780000600, action: .migrate(successor), provenTime: 1780000000, primaryPolicy: cp48)
        }
        XCTAssertThrowsError(try migrate(a))
        XCTAssertThrowsError(try migrate(a, policy(v, retired: 2)))
        XCTAssertNoThrow(try migrate(a, policy(v)))
        XCTAssertNoThrow(try migrate(authority(v, policy: .required)))
        XCTAssertNoThrow(try migrate(authority(v, policy: .required), policy(v, retired: 2)))
        for cp48 in [nil, try policy(v, retired: 2)] {
            XCTAssertThrowsError(try TOSQuantumSelfPayRequest(wallet: wallet.address, state: state, role: .primary,
                validUntil: 1780000600, action: .execute(Builder().endCell()), provenTime: 1780000000, primaryPolicy: cp48))
        }
        XCTAssertThrowsError(try TOSQuantumSelfPayRequest(wallet: wallet.address,
            state: TOSQuantumSelfPayState(authority: a, retired: 2), role: .rescue, validUntil: 1780000600,
            action: .migrate(a), provenTime: 1780000000, primaryPolicy: policy(v)))
    }

    func testBirthIdentitySurvivesRotationAndRejectsSubstitutedRestoreData() throws {
        let v = try vector(), a = try authority(v), wallet = try TOSQuantumSelfPayWallet(authority: a)
        let identity = try TOSQuantumSelfPayIdentity(wallet: wallet)
        XCTAssertEqual(identity.cell.hash(), try bytes(v, "identity_hash"))
        let golden = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(v["identity_boc"] as? String)))
        XCTAssertEqual(identity, try TOSQuantumSelfPayIdentity(boc: golden))
        let restored = try JSONDecoder().decode(TOSQuantumSelfPayIdentity.self, from: JSONEncoder().encode(identity))
        XCTAssertEqual(identity, restored)
        XCTAssertNoThrow(try restored.requireNetwork(globalID: 42, namespace: a.namespace))
        XCTAssertThrowsError(try restored.requireNetwork(globalID: 43, namespace: a.namespace))
        XCTAssertThrowsError(try restored.requireNetwork(globalID: 42, namespace: Data(count: 32)))
        var newKey = a.primaryKey; newKey[0] ^= 1
        let successor = try TOSQuantumSelfPayAuthority(globalID: 42, namespace: a.namespace, primaryKey: newKey, rescueKey: a.rescueKey)
        let rotated = try TOSQuantumSelfPayState(authority: successor, epoch: 1)
        XCTAssertEqual(restored.address, wallet.address)
        XCTAssertEqual(try restored.wallet.readState(account: restored.address, code: wallet.code, data: rotated.cell).authority.hash, successor.hash)
        XCTAssertNotEqual(wallet.address, try TOSQuantumSelfPayWallet(authority: successor).address)
        func encoded(_ initial: Cell, address: Address? = nil) throws -> Cell {
            try Builder().store(uint: 0x51534931, bits: 32).store(data: address?.hash ?? initial.hash()).store(ref: initial).endCell()
        }
        XCTAssertThrowsError(try TOSQuantumSelfPayIdentity(cell: encoded(TOSQuantumSelfPayWallet.stateInit(code: wallet.code, data: rotated.cell))))
        XCTAssertThrowsError(try TOSQuantumSelfPayIdentity(cell: encoded(TOSQuantumSelfPayWallet.stateInit(code: Builder().endCell(), data: wallet.initialData))))
        XCTAssertThrowsError(try TOSQuantumSelfPayIdentity(cell: encoded(wallet.stateInit, address: Address(workchain: 0, hash: Data(count: 32)))))
        XCTAssertThrowsError(try TOSQuantumSelfPayIdentity(boc: Data(count: TOSQuantumSelfPayIdentity.maximumBOCBytes + 1)))
        for malformed in try TOSRPCBOCTestFixtures.malformedBase64() {
            XCTAssertThrowsError(try TOSQuantumSelfPayIdentity(boc: XCTUnwrap(Data(base64Encoded: malformed))))
        }
    }

    func testVmExecutedAddressStateAllRequestsAndNativeSignatureDomains() throws {
        let v = try vector(), a = try authority(v)
        let wallet = try TOSQuantumSelfPayWallet(authority: a)
        XCTAssertEqual(wallet.code.hash(), try bytes(v, "wallet_code_hash"))
        XCTAssertEqual(a.hash, try bytes(v, "authority_hash"))
        XCTAssertEqual(wallet.initialData.hash(), try bytes(v, "initial_state_hash"))
        XCTAssertEqual(wallet.address, try Address.parse(XCTUnwrap(v["wallet_address"] as? String)))
        let state = try wallet.readState(account: wallet.address, code: wallet.code, data: wallet.initialData)
        XCTAssertEqual(state.epoch, 0)
        XCTAssertEqual(state.cell.hash(), wallet.initialData.hash())
        for row in try XCTUnwrap(v["cases"] as? [[String: Any]]) {
            let role: TOSQuantumRole = (row["role"] as? Int) == 1 ? .primary : .rescue
            let action: TOSQuantumSelfPayAction
            switch row["kind"] as? Int {
            case 0: action = .execute(try Builder().endCell())
            case 1: action = .configureRequired
            case 3: action = .lockPrimary
            default: action = .migrate(try authority(v, policy: .required))
            }
            let r = try TOSQuantumSelfPayRequest(wallet: wallet.address, state: state, role: role,
                validUntil: 1780000600, action: action, provenTime: 1780000000, primaryPolicy: policy(v))
            XCTAssertEqual(r.digest, try bytes(row, "request_hash"))
            let signature = try bytes(row, "signature"), body = try r.submission(signature: signature)
            XCTAssertEqual(body.hash(), try bytes(row, "submission_hash"))
            XCTAssertEqual(try wallet.external(body: body, deploy: false).hash(), try bytes(row, "external_hash"))
            let publicKey = role == .primary ? a.primaryKey : a.rescueKey
            XCTAssertTrue(TOSQuantumSigner.verify(role: role, purpose: .selfPay, publicKey: publicKey, digest: r.digest, signature: signature))
            for other in [TOSQuantumPurpose.auth, .pop, .selfPayPop] {
                XCTAssertFalse(TOSQuantumSigner.verify(role: role, purpose: other, publicKey: publicKey, digest: r.digest, signature: signature))
            }
        }
    }

    func testProofRequiresOriginalUnverifiedAddressAndBothNewSigningDomains() throws {
        let v = try vector(), a = try authority(v), wallet = try TOSQuantumSelfPayWallet(authority: a)
        let row = try XCTUnwrap(v["probe"] as? [String: Any])
        let probe = try TOSQuantumSelfPayProbe(wallet: wallet.address, authority: a, challenge: bytes(row, "challenge"),
            validUntil: 1780000600, provenTime: 1780000000)
        XCTAssertEqual(probe.address, try Address.parse(XCTUnwrap(row["address"] as? String)))
        XCTAssertEqual(try probe.digest, try bytes(row, "digest"))
        XCTAssertEqual(probe.immutable.hash(), try bytes(row, "immutable_hash"))
        XCTAssertEqual(probe.initialData.hash(), try bytes(row, "initial_state_hash"))
        let verified = try Builder().store(uint: 1, bits: 8).store(bit: true).store(ref: probe.immutable).endCell()
        XCTAssertNoThrow(try probe.requireVerified(account: probe.address, installedCode: probe.code, installedData: verified))
        XCTAssertThrowsError(try probe.requireVerified(account: probe.address, installedCode: probe.code, installedData: probe.initialData))
        let forged = Address(workchain: 0, hash: try TOSQuantumSelfPayWallet.stateInit(code: probe.code, data: verified).hash())
        XCTAssertNotEqual(forged, probe.address)
        XCTAssertThrowsError(try probe.requireVerified(account: forged, installedCode: probe.code, installedData: verified))
        for role in [TOSQuantumRole.primary, .rescue] {
            let seed = try bytes(v, role == .primary ? "primary_seed" : "rescue_seed")
            let key = role == .primary ? a.primaryKey : a.rescueKey
            let signature = try TOSQuantumSigner.sign(role: role, purpose: .selfPayPop, seed: seed, expectedPublicKey: key, digest: probe.digest)
            XCTAssertTrue(TOSQuantumSigner.verify(role: role, purpose: .selfPayPop, publicKey: key, digest: try probe.digest, signature: signature))
            XCTAssertFalse(TOSQuantumSigner.verify(role: role, purpose: .selfPay, publicKey: key, digest: try probe.digest, signature: signature))
        }
    }

    func testSaturatedExecutionCountersRetainRescueControlsAndStrictStateParsing() throws {
        let v = try vector(), a = try authority(v), wallet = try TOSQuantumSelfPayWallet(authority: a)
        func request(_ state: TOSQuantumSelfPayState, _ action: TOSQuantumSelfPayAction, role: TOSQuantumRole = .rescue) throws -> TOSQuantumSelfPayRequest {
            try TOSQuantumSelfPayRequest(wallet: wallet.address, state: state, role: role,
                validUntil: 1780000600, action: action, provenTime: 1780000000)
        }
        let saturated = try TOSQuantumSelfPayState(authority: a, seqno: .max, rescueNonce: .max)
        XCTAssertNoThrow(try request(saturated, .lockPrimary))
        XCTAssertNoThrow(try request(saturated, .migrate(authority(v, policy: .required))))
        XCTAssertThrowsError(try request(saturated, .execute(Builder().endCell())))
        XCTAssertThrowsError(try request(TOSQuantumSelfPayState(authority: a, epoch: .max), .lockPrimary))
        XCTAssertThrowsError(try request(TOSQuantumSelfPayState(authority: a, retired: 2), .execute(Builder().endCell()), role: .primary))
        XCTAssertThrowsError(try request(TOSQuantumSelfPayState(authority: a), .lockPrimary, role: .primary))
        let trailing = try Builder().store(slice: wallet.initialData.beginParse()).store(bit: false).endCell()
        XCTAssertThrowsError(try TOSQuantumSelfPayState.parse(trailing))
        XCTAssertThrowsError(try wallet.readState(account: Address(workchain: 0, hash: Data(count: 32)), code: wallet.code, data: wallet.initialData))
    }
}
