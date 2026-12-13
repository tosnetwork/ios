import Foundation
import TonSwift
import CoreComponents

/// Compiled from TOS b29eb517d. Network identity belongs to wallet state.
public enum TOSQuantumSelfPayCode {
    public static func wallet(primary suite: TOSQuantumPrimarySuite = .mlDSA44) throws -> Cell {
        if suite != .mlDSA44 {
            let name = "quantum-self-pay-v\(suite.contractVersion)"
            guard let url = Bundle.module.url(forResource: name, withExtension: "boc", subdirectory: "QuantumSelfPay")
            else { throw TOSPQError.invalidInput }
            let roots = try Cell.fromBoc(src: Data(contentsOf: url))
            let hash = suite == .mlDSA65
                ? "f51ba3f47d6bf7a6ca8087b281c31b2363361def54ec3c7bb8c01675fe9dc0a3"
                : "65c533161d94f7f4816f9c3f554e1533a82d907c55dd2a252ac98b58dd51267c"
            guard roots.count == 1, roots[0].hash() == Data(hex: hash) else { throw TOSPQError.keyBinding }
            return roots[0]
        }
        guard let bytes = Data(base64Encoded: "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") else { throw TOSPQError.invalidInput }
        let roots = try Cell.fromBoc(src: bytes)
        guard roots.count == 1, roots[0].hash() == Data(hex: "4f4d4d55622992eeee9b4db05c2b447ca05d9c49e6ad5d027c7f9b16d759b93b") else { throw TOSPQError.keyBinding }
        return roots[0]
    }
    public static func probe() throws -> Cell {
        guard let bytes = Data(base64Encoded: "te6ccgECDwEAAjIAART/APSkE/S88sgLAQIBIAMCAAryMPLHDwIBSAUEAEmgDu3aiEDd5a44Qa5zgAAFrs2AACVh5c45pg4DgAPlzh2mAamjAgLMCQYCAfQIBwBBCHAAfK91znyf9Mf1NECwAGTgQUgkXDiUhC68r5c8A4BgAJkf5EgjkAi1znyfyDXSSHXSiF3sPJ/IMIB8n8BqwJTBLzyfwHAAZg0I8B/8r/UMI4QbCEgwgAhgQCAubDyvwJwAeJQI6EB6DAxwADyv4AHF2ZaGmBmDjYSJhwdqIQN3lrjhBrnOAAAWuzYAAJWHlzjmmDgOAA+XOHaYBqaIDIrfAQ44BIrfAQEDd5a44Qa5zgAAFrs2AACVh5c45pj4DBCCioKBjdeXOHaQ/p//0gAMCDhUCgGUIddJgQELuiLXSsAAsFIQ8vQh1wsCwARSEPL0AfpEAcAAEvL0MNP/AcMA8ucW0x/U0fg1UkC68ucJIfgjvPgjgQ4QoBO7ErDy5w0LA/4gbvLXHCDXOcAAAtdmwAASsPLnHNMHAcAB8ucR0h/T/9MH1NP/0wfRI8ABIcABIsACsbDy5w4wMlA1ugO6ErDy5wkD1NTR+Cr5AIIQUVBQMcjLH8v/UkDMyfkAyMv/yYhUQRNBRXH5MQLy5xADyMv/yYgQNFlz+TEC8ucQcSDIDg0MABDLB8sAzMntVAAsVE9TLVFTUC1QT1AtU0xIMTI4Uy12MQAsVE9TLVFTUC1QT1AtTUxEU0E0NC12MQ==") else { throw TOSPQError.invalidInput }
        let roots = try Cell.fromBoc(src: bytes)
        guard roots.count == 1, roots[0].hash() == Data(hex: "5081cfa21af2be6e51df5cca02905250471b7602dd9df969c6e423ffe934cc6e") else { throw TOSPQError.keyBinding }
        return roots[0]
    }
}
