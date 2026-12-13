import Foundation
import Security
import TOSPQNative

public enum TOSQuantumRole: Int32, Codable, Sendable {
    case primary = 1, rescue = 2
    public var seedSize: Int { Int(tos_quantum_seed_size(rawValue)) }
    public var publicKeySize: Int { Int(tos_quantum_public_key_size(rawValue)) }
    public var signatureSize: Int { Int(tos_quantum_signature_size(rawValue)) }
    public var entropySize: Int { Int(tos_quantum_entropy_size(rawValue)) }
}
public enum TOSQuantumPurpose: Int32, Sendable {
    case auth = 1, pop = 2, preparation = 3, selfPay = 4, selfPayPop = 5
    case selfPayV2Rescue = 6, selfPayV3Rescue = 7
}

/// Suite identifiers used in a self-pay authority. Wallet roles are encoded separately.
public enum TOSQuantumPrimarySuite: Int32, CaseIterable, Sendable {
    case mlDSA44 = 1, mlDSA65 = 5, mlDSA87 = 6

    public func selfPayPurpose(for role: TOSQuantumRole) -> TOSQuantumPurpose {
        guard role == .rescue else { return .selfPay }
        switch self {
        case .mlDSA44: return .selfPay
        case .mlDSA65: return .selfPayV3Rescue
        case .mlDSA87: return .selfPayV2Rescue
        }
    }

    fileprivate func allows(_ purpose: TOSQuantumPurpose, role: TOSQuantumRole) -> Bool {
        switch purpose {
        case .selfPay, .selfPayV2Rescue, .selfPayV3Rescue:
            return purpose == selfPayPurpose(for: role)
        default:
            return self == .mlDSA44
        }
    }

    public var contractVersion: UInt8 {
        switch self {
        case .mlDSA44: return 1
        case .mlDSA65: return 3
        case .mlDSA87: return 2
        }
    }
    public var publicKeySize: Int { Int(tos_quantum_public_key_size(rawValue)) }
    public var signatureSize: Int { Int(tos_quantum_signature_size(rawValue)) }
}

/// Stateless PQ primitive. The wallet service must bind live proofs and durable fee state.
public enum TOSQuantumSigner {
    public static func publicKey(role: TOSQuantumRole, suite: TOSQuantumPrimarySuite = .mlDSA44, seed: Data) throws -> Data {
        try publicKey(nativeRole: role == .primary ? suite.rawValue : role.rawValue, seed: seed)
    }

    public static func publicKey(primary suite: TOSQuantumPrimarySuite, seed: Data) throws -> Data {
        try publicKey(nativeRole: suite.rawValue, seed: seed)
    }

    private static func publicKey(nativeRole: Int32, seed: Data) throws -> Data {
        let keySize = Int(tos_quantum_public_key_size(nativeRole))
        guard seed.count == Int(tos_quantum_seed_size(nativeRole)) else { throw TOSPQError.invalidInput }
        var key = Data(count: keySize)
        let rc = seed.withUnsafeBytes { s in key.withUnsafeMutableBytes { k in
            tos_quantum_public_key(nativeRole, s.bindMemory(to: UInt8.self).baseAddress, seed.count,
                k.bindMemory(to: UInt8.self).baseAddress, keySize)
        }}
        guard rc == 0 else { throw TOSPQError.signingFailure }
        return key
    }
    public static func sign(role: TOSQuantumRole, suite: TOSQuantumPrimarySuite = .mlDSA44, purpose: TOSQuantumPurpose, seed: Data,
                            expectedPublicKey: Data, digest: Data) throws -> Data {
        guard suite.allows(purpose, role: role) else { throw TOSPQError.invalidInput }
        return try sign(nativeRole: role == .primary ? suite.rawValue : role.rawValue, purpose: purpose, seed: seed,
                 expectedPublicKey: expectedPublicKey, digest: digest)
    }

    public static func sign(primary suite: TOSQuantumPrimarySuite, seed: Data,
                            expectedPublicKey: Data, digest: Data) throws -> Data {
        try sign(nativeRole: suite.rawValue, purpose: .selfPay, seed: seed,
                 expectedPublicKey: expectedPublicKey, digest: digest)
    }

    private static func sign(nativeRole: Int32, purpose: TOSQuantumPurpose, seed: Data,
                             expectedPublicKey: Data, digest: Data) throws -> Data {
        let entropySize = Int(tos_quantum_entropy_size(nativeRole))
        let signatureSize = Int(tos_quantum_signature_size(nativeRole))
        guard digest.count == 32, tos_quantum_supports_purpose(nativeRole, purpose.rawValue) == 1 else { throw TOSPQError.invalidInput }
        guard try publicKey(nativeRole: nativeRole, seed: seed) == expectedPublicKey else { throw TOSPQError.keyBinding }
        var entropy = Data(count: entropySize)
        defer { entropy.resetBytes(in: 0..<entropy.count) }
        let randomStatus = entropy.withUnsafeMutableBytes { p -> OSStatus in
            guard let address = p.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, entropySize, address)
        }
        guard randomStatus == errSecSuccess else { throw TOSPQError.entropyFailure }
        var signature = Data(count: signatureSize)
        let rc = seed.withUnsafeBytes { s in entropy.withUnsafeBytes { e in digest.withUnsafeBytes { d in
            signature.withUnsafeMutableBytes { sig in
                tos_quantum_sign(nativeRole, purpose.rawValue, s.bindMemory(to: UInt8.self).baseAddress, seed.count,
                    e.bindMemory(to: UInt8.self).baseAddress, entropySize,
                    d.bindMemory(to: UInt8.self).baseAddress, digest.count,
                    sig.bindMemory(to: UInt8.self).baseAddress, signatureSize)
            }
        }}}
        guard rc == 0, verify(nativeRole: nativeRole, purpose: purpose, publicKey: expectedPublicKey, digest: digest, signature: signature) else {
            signature.resetBytes(in: 0..<signature.count)
            throw TOSPQError.signingFailure
        }
        return signature
    }
    public static func verify(role: TOSQuantumRole, suite: TOSQuantumPrimarySuite = .mlDSA44, purpose: TOSQuantumPurpose, publicKey: Data, digest: Data, signature: Data) -> Bool {
        guard suite.allows(purpose, role: role) else { return false }
        return verify(nativeRole: role == .primary ? suite.rawValue : role.rawValue, purpose: purpose, publicKey: publicKey, digest: digest, signature: signature)
    }

    public static func verify(primary suite: TOSQuantumPrimarySuite, publicKey: Data, digest: Data, signature: Data) -> Bool {
        verify(nativeRole: suite.rawValue, purpose: .selfPay, publicKey: publicKey, digest: digest, signature: signature)
    }

    private static func verify(nativeRole: Int32, purpose: TOSQuantumPurpose, publicKey: Data, digest: Data, signature: Data) -> Bool {
        guard publicKey.count == Int(tos_quantum_public_key_size(nativeRole)), digest.count == 32, signature.count == Int(tos_quantum_signature_size(nativeRole)) else { return false }
        return publicKey.withUnsafeBytes { k in digest.withUnsafeBytes { d in signature.withUnsafeBytes { s in
            tos_quantum_verify(nativeRole, purpose.rawValue, k.bindMemory(to: UInt8.self).baseAddress, publicKey.count,
                d.bindMemory(to: UInt8.self).baseAddress, digest.count, s.bindMemory(to: UInt8.self).baseAddress, signature.count) == 1
        }}}
    }
}

/// Pure fee signature verification. Enrollment, expiry and broadcast require authenticated chain state.
public enum TOSQuantumFeeVerifier {
    public static func verify(leaf: UInt32, publicKey: Data, digest: Data, signature: Data) -> Bool {
        guard leaf < (1 << 20), publicKey.count == 60, digest.count == 32, signature.count == 2832 else { return false }
        return publicKey.withUnsafeBytes { k in digest.withUnsafeBytes { d in signature.withUnsafeBytes { s in
            tos_wallet_lms_fee_verify(leaf, d.bindMemory(to: UInt8.self).baseAddress, 32,
                s.bindMemory(to: UInt8.self).baseAddress, 2832, k.bindMemory(to: UInt8.self).baseAddress, 60) == 1
        }}}
    }
}
