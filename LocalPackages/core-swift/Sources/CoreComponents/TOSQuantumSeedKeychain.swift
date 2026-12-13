import Foundation
import Security

/// Local role custody. Independent rescue custody requires keeping its record on the separate device.
/// Keychain presence does not authorize a transaction or establish a live chain route.
public final class TOSQuantumSeedKeychain {
    public enum MasterProfile { case nativeMnemonic, rawMaster32 }
    public struct Context {
        public let suite: TOSQuantumPrimarySuite
        public let network: Data
        public let globalID: Int32
        public let account: UInt32
        public let generation: UInt32
        public init(network: Data, globalID: Int32, account: UInt32, generation: UInt32, suite: TOSQuantumPrimarySuite = .mlDSA44) throws {
            guard network.count == 32 else { throw TOSPQError.invalidInput }
            self.suite = suite
            self.network = network; self.globalID = globalID; self.account = account; self.generation = generation
        }
    }
    private let lock = NSLock()
    public init() {}
    /// Initial binding only. Native mnemonic validation precedes this call;
    /// successful storage neither returns a signer nor approves current authority.
    public func restoreDerivedAndWipe(id: UUID, role: TOSQuantumRole, context: Context, master: inout Data,
                                     inputProfile: MasterProfile, declaredProfile: MasterProfile,
                                     expectedPublicKey: Data) throws -> Data {
        var seed = try Self.deriveBoundAndWipe(role: role, context: context, master: &master,
            inputProfile: inputProfile, declaredProfile: declaredProfile, expectedPublicKey: expectedPublicKey)
        defer { seed.resetBytes(in: 0..<seed.count) }
        return try importAndWipe(id: id, role: role, context: context, seed: &seed)
    }
    internal static func deriveBoundAndWipe(role: TOSQuantumRole, context: Context, master: inout Data,
                                           inputProfile: MasterProfile, declaredProfile: MasterProfile,
                                           expectedPublicKey: Data) throws -> Data {
        defer { master.resetBytes(in: 0..<master.count) }
        guard inputProfile == declaredProfile, expectedPublicKey.count == (role == .primary ? context.suite.publicKeySize : role.publicKeySize) else { throw TOSPQError.keyBinding }
        var seed = try TOSQuantumKdf.deriveAndWipe(material: role == .primary ? .primary(context.suite) : .rescue,
            master: &master, network: context.network, globalID: context.globalID, account: context.account, generation: context.generation)
        do {
            guard try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: seed) == expectedPublicKey else { throw TOSPQError.keyBinding }
            return seed
        } catch { seed.resetBytes(in: 0..<seed.count); throw error }
    }
    private func query(id: UUID, role: TOSQuantumRole) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "network.tos.wallet.quantum.seed.v1",
         kSecAttrAccount: "\(role.rawValue).\(id.uuidString)", kSecAttrSynchronizable: false]
    }
    internal static func header(id: UUID, role: TOSQuantumRole, context: Context) -> Data {
        var bytes = Data("TOSR2K01".utf8) + Data([UInt8(role.rawValue)])
        var uuid = id.uuid
        bytes.append(withUnsafeBytes(of: &uuid) { Data($0) }); bytes.append(context.network)
        for value in [UInt32(bitPattern: context.globalID), context.account, context.generation] {
            var big = value.bigEndian
            bytes.append(withUnsafeBytes(of: &big) { Data($0) })
        }
        if context.suite != .mlDSA44 {
            bytes.replaceSubrange(0..<8, with: Data("TOSR2K02".utf8))
            bytes.append(UInt8(context.suite.rawValue))
        }
        return bytes
    }
    internal static func seed(record: Data, id: UUID, role: TOSQuantumRole, context: Context) throws -> Data {
        let expected = header(id: id, role: role, context: context)
        guard record.count == expected.count + role.seedSize, record.prefix(expected.count) == expected else {
            throw TOSPQError.keyBinding
        }
        return record.subdata(in: expected.count..<record.count)
    }
    /// Context is read from the protected role record, never guessed from birth generation 0/0.
    internal static func registeredContext(record: Data, id: UUID, role: TOSQuantumRole,
                                           network: Data, globalID: Int32) throws -> Context {
        guard network.count == 32 else { throw TOSPQError.keyBinding }
        let suite: TOSQuantumPrimarySuite
        if record.count == 69 + role.seedSize {
            suite = .mlDSA44
        } else if record.count == 70 + role.seedSize,
                  let tagged = TOSQuantumPrimarySuite(rawValue: Int32(record[record.startIndex + 69])),
                  tagged != .mlDSA44 {
            suite = tagged
        } else { throw TOSPQError.keyBinding }
        let bytes = Data(record)
        func uint32(_ offset: Int) -> UInt32 {
            bytes[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        let context = try Context(network: bytes.subdata(in: 25..<57),
            globalID: Int32(bitPattern: uint32(57)), account: uint32(61), generation: uint32(65), suite: suite)
        guard context.network == network, context.globalID == globalID,
              bytes.prefix(record.count - role.seedSize) == header(id: id, role: role, context: context) else { throw TOSPQError.keyBinding }
        return context
    }
    public func importAndWipe(id: UUID, role: TOSQuantumRole, context: Context, seed: inout Data) throws -> Data {
        defer { seed.resetBytes(in: 0..<seed.count) }
        lock.lock(); defer { lock.unlock() }
        return try importAndWipeLocked(id: id, role: role, context: context, seed: &seed)
    }
    private func importAndWipeLocked(id: UUID, role: TOSQuantumRole, context: Context, seed: inout Data) throws -> Data {
        let publicKey = try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: seed)
        var record = Self.header(id: id, role: role, context: context) + seed
        defer { record.resetBytes(in: 0..<record.count) }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           .userPresence, &error) else { throw TOSPQError.invalidInput }
        var q = query(id: id, role: role)
        q[kSecAttrAccessControl] = access; q[kSecValueData] = record
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw TOSPQError.keychain(status) }
        return publicKey
    }
    /// Restore both roles for an already registered identity without leaving a
    /// newly inserted single role behind when the other role cannot be read or
    /// stored. Existing matching roles are retained; mismatched roles fail closed.
    public func importMissingRolesAndWipe(id: UUID, context: Context,
                                          primarySeed: inout Data, rescueSeed: inout Data,
                                          expectedPrimaryKey: Data, expectedRescueKey: Data) throws {
        defer { primarySeed.resetBytes(in: 0..<primarySeed.count); rescueSeed.resetBytes(in: 0..<rescueSeed.count) }
        lock.lock(); defer { lock.unlock() }
        var insertedPrimary = false
        do {
            insertedPrimary = try importRoleIfMissingLocked(id: id, role: .primary, context: context,
                seed: &primarySeed, expectedPublicKey: expectedPrimaryKey)
            _ = try importRoleIfMissingLocked(id: id, role: .rescue, context: context,
                seed: &rescueSeed, expectedPublicKey: expectedRescueKey)
        } catch {
            var cleanupError: Swift.Error?
            if insertedPrimary {
                do { try deleteLocked(id: id, role: .primary) }
                catch { cleanupError = error }
            }
            throw cleanupError ?? error
        }
    }
    private func importRoleIfMissingLocked(id: UUID, role: TOSQuantumRole, context: Context,
                                           seed: inout Data, expectedPublicKey: Data) throws -> Bool {
        guard expectedPublicKey.count == (role == .primary ? context.suite.publicKeySize : role.publicKeySize),
              try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: seed) == expectedPublicKey else { throw TOSPQError.keyBinding }
        do {
            let current = try withSeedLocked(id: id, role: role, context: context) {
                try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: $0)
            }
            guard current == expectedPublicKey else { throw TOSPQError.keyBinding }
            return false
        } catch TOSPQError.keychain(let status) where status == errSecItemNotFound {
            do {
                _ = try importAndWipeLocked(id: id, role: role, context: context, seed: &seed)
                return true
            } catch TOSPQError.keychain(let status) where status == errSecDuplicateItem {
                let current = try withSeedLocked(id: id, role: role, context: context) {
                    try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: $0)
                }
                guard current == expectedPublicKey else { throw TOSPQError.keyBinding }
                return false
            }
        }
    }
    /// Retry an enrollment without replacing a protected role already present.
    /// Only a genuinely absent item permits insertion; denied access and corrupt
    /// or mismatched records fail closed. Concurrent identical inserts converge.
    public func importMissingAndWipe(id: UUID, role: TOSQuantumRole, context: Context, seed: inout Data) throws -> Data {
        defer { seed.resetBytes(in: 0..<seed.count) }
        let expected = try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: seed)
        func existing() throws -> Data {
            let key = try publicKey(id: id, role: role, context: context)
            guard key == expected else { throw TOSPQError.keyBinding }
            return key
        }
        do { return try existing() }
        catch TOSPQError.keychain(let status) where status == errSecItemNotFound {
            do { return try importAndWipe(id: id, role: role, context: context, seed: &seed) }
            catch TOSPQError.keychain(let status) where status == errSecDuplicateItem { return try existing() }
        }
    }
    private func withSeed<Result>(id: UUID, role: TOSQuantumRole, context: Context,
                                  body: (Data) throws -> Result) throws -> Result {
        lock.lock(); defer { lock.unlock() }
        return try withSeedLocked(id: id, role: role, context: context, body: body)
    }
    private func withSeedLocked<Result>(id: UUID, role: TOSQuantumRole, context: Context,
                                        body: (Data) throws -> Result) throws -> Result {
        try withRecordLocked(id: id, role: role) { record in
            var seed = try Self.seed(record: record, id: id, role: role, context: context)
            defer { seed.resetBytes(in: 0..<seed.count) }
            return try body(seed)
        }
    }
    private func withRecordLocked<Result>(id: UUID, role: TOSQuantumRole,
                                          body: (Data) throws -> Result) throws -> Result {
        var q = query(id: id, role: role); q[kSecReturnData] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        guard status == errSecSuccess, var record = value as? Data else { throw TOSPQError.keychain(status) }
        defer { record.resetBytes(in: 0..<record.count) }
        return try body(record)
    }

    /// Derives the selected role key using the account and generation in its protected record.
    public func registeredPublicKey(id: UUID, role: TOSQuantumRole, network: Data, globalID: Int32,
                                    suite: TOSQuantumPrimarySuite) throws -> Data {
        try withRegisteredSeed(id: id, role: role, network: network, globalID: globalID, suite: suite) {
            try TOSQuantumSigner.publicKey(role: role, suite: suite, seed: $0)
        }
    }
    public func signRegistered(id: UUID, role: TOSQuantumRole, network: Data, globalID: Int32, suite: TOSQuantumPrimarySuite = .mlDSA44,
                               expectedPublicKey: Data, purpose: TOSQuantumPurpose, digest: Data) throws -> Data {
        try withRegisteredSeed(id: id, role: role, network: network, globalID: globalID, suite: suite) {
            try TOSQuantumSigner.sign(role: role, suite: suite, purpose: purpose, seed: $0,
                expectedPublicKey: expectedPublicKey, digest: digest)
        }
    }

    private func withRegisteredSeed<T>(id: UUID, role: TOSQuantumRole, network: Data, globalID: Int32,
                                       suite: TOSQuantumPrimarySuite, body: (Data) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        return try withRecordLocked(id: id, role: role) { record in
            let context = try Self.registeredContext(record: record, id: id, role: role, network: network, globalID: globalID)
            guard context.suite == suite else { throw TOSPQError.keyBinding }
            var seed = try Self.seed(record: record, id: id, role: role, context: context)
            defer { seed.resetBytes(in: 0..<seed.count) }
            return try body(seed)
        }
    }
    /// Internal export primitive; service must validate birth/snapshot before and after export.
    /// Template seeds are ignored. Only existing user-presence-protected custody supplies seeds.
    internal func encryptedBackup(id: UUID, template: TOSQuantumBackupPayload,
                                  primary: Data, rescue: Data, password: String, suite: TOSQuantumPrimarySuite = .mlDSA44) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        var roles: [TOSQuantumBackupPayload.Role] = []
        defer { for index in roles.indices { roles[index].wipe() } }
        for entry in template.roles {
            guard let role = TOSQuantumRole(rawValue: Int32(entry.role)) else { throw TOSPQError.invalidInput }
            let context = try Context(network: template.namespace, globalID: template.globalID,
                account: entry.account, generation: entry.generation, suite: suite)
            try withSeedLocked(id: id, role: role, context: context) { seed in
                roles.append(TOSQuantumBackupPayload.Role(role: entry.role, account: entry.account,
                    generation: entry.generation, seed: seed, publicKeyHash: entry.publicKeyHash,
                    sourceProfile: entry.sourceProfile, wordIndices: entry.wordIndices,
                    phrasePassword: entry.phrasePassword, master: entry.master))
            }
        }
        var plaintext = try TOSQuantumBackupPayload.encodeUnverified(globalID: template.globalID,
            root: template.rootHash, file: template.fileHash, namespace: template.namespace,
            birth: template.birthBOC, authority: template.authorityBOC, roles: roles)
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        let bound = try TOSQuantumBackupPayload.parseUnverified(plaintext)
        defer { bound.wipe() }
        try bound.validateSnapshotKeys(primary: primary, rescue: rescue, suite: suite)
        try bound.validateProvenance(suite: suite)
        return try TOSQuantumBackupCipher.encrypt(plaintext, password: password)
    }

    /// Requires the same protected record access as signing; never returns seed material.
    public func publicKey(id: UUID, role: TOSQuantumRole, context: Context) throws -> Data {
        try withSeed(id: id, role: role, context: context) {
            try TOSQuantumSigner.publicKey(role: role, suite: context.suite, seed: $0)
        }
    }
    public func sign(id: UUID, role: TOSQuantumRole, context: Context, expectedPublicKey: Data,
                     purpose: TOSQuantumPurpose, digest: Data) throws -> Data {
        try withSeed(id: id, role: role, context: context) {
            try TOSQuantumSigner.sign(role: role, suite: context.suite, purpose: purpose, seed: $0,
                                  expectedPublicKey: expectedPublicKey, digest: digest)
        }
    }
    public func delete(id: UUID, role: TOSQuantumRole) throws {
        lock.lock(); defer { lock.unlock() }
        try deleteLocked(id: id, role: role)
    }
    /// Explicit whole-wallet removal; does not delete other wallets or release recovery isolation.
    public func deleteRecoveryMaterial(id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        try TOSQuantumRecoveryMaterialKeychain.delete(id: id)
    }
    private func deleteLocked(id: UUID, role: TOSQuantumRole) throws {
        let status = SecItemDelete(query(id: id, role: role) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TOSPQError.keychain(status) }
    }

    /// Explicit application sign-out, including records from interrupted creation.
    public func deleteAll() throws {
        lock.lock(); defer { lock.unlock() }
        let status = SecItemDelete([kSecClass: kSecClassGenericPassword,
            kSecAttrService: "network.tos.wallet.quantum.seed.v1", kSecAttrSynchronizable: false] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TOSPQError.keychain(status) }
    }
}
