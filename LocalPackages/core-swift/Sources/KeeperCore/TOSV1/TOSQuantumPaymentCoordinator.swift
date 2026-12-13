import Foundation
import CoreComponents

/// The dedicated two-step path: authorize local signing/estimation, then confirm
/// this exact quote for submission. RPC acceptance is always an unknown outcome.
public final class TOSQuantumPaymentCoordinator {
    public enum Error: Swift.Error { case missingEntry, binding, timedOut }
    private let outbox: TOSQuantumOutbox
    private let baseDirectory: URL?
    private let transport: (@escaping () -> Bool) throws -> TOSQuantumProofBridge.Transport
    internal typealias PublicKey = (UUID, TOSQuantumRole, TOSQuantumSeedKeychain.Context) throws -> Data
    private let publicKey: PublicKey
    private let signer: (TOSQuantumOutbox.Entry, UUID, TOSQuantumSeedKeychain.Context) throws -> Data
    private let broadcaster: (Data, @escaping () -> Bool) throws -> Void
    private let now: () -> Int64
    private static let permits = TOSQuantumAccountReader.Permits()

    public convenience init() throws {
        let custody = TOSQuantumSeedKeychain()
        try self.init(outbox: TOSQuantumOutbox(), transport: { cancelled in
            let endpoint = try Self.endpoint()
            let relay = try TOSQuantumProofHTTPTransport(endpoint: endpoint)
            return { try relay.query($0, maximumBytes: $1, isCancelled: cancelled) }
        }, publicKey: { id, role, context in
            try custody.registeredPublicKey(id: id, role: role, network: context.network, globalID: context.globalID, suite: context.suite)
        }, signer: { entry, id, context in
            try custody.signRegistered(id: id, role: entry.role, network: context.network, globalID: context.globalID,
                suite: entry.suite, expectedPublicKey: entry.signingPublicKey,
                purpose: entry.signingPurpose, digest: entry.requestHash)
        }, broadcaster: { bytes, cancelled in
            let rpc = try TOSQuantumRPCTransport(endpoint: Self.endpoint())
            _ = try rpc.call(method: "sendBocReturnHash", params: ["boc": bytes.base64EncodedString()], isCancelled: cancelled)
        })
    }
    internal init(outbox: TOSQuantumOutbox, baseDirectory: URL? = nil,
                  transport: @escaping (@escaping () -> Bool) throws -> TOSQuantumProofBridge.Transport,
                  publicKey: @escaping PublicKey,
                  signer: @escaping (TOSQuantumOutbox.Entry, UUID, TOSQuantumSeedKeychain.Context) throws -> Data,
                  broadcaster: @escaping (Data, @escaping () -> Bool) throws -> Void,
                  now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970) }) {
        self.outbox = outbox; self.baseDirectory = baseDirectory; self.transport = transport
        self.publicKey = publicKey
        self.signer = signer; self.broadcaster = broadcaster; self.now = now
    }
    private static func endpoint() throws -> URL {
        guard let value = TOSRPCSettings.quantumEndpoint, let url = TOSRPCSettings.jsonRPCEndpoint(for: value) else {
            throw TOSQuantumNetworkProfile.Error.missingEndpoint
        }
        return url
    }
    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private let deadline = DispatchTime.now() + 60
        func cancel() { lock.withLock { cancelled = true } }
        func isCancelled() -> Bool { lock.withLock { cancelled } || DispatchTime.now() >= deadline }
        func check() throws {
            if lock.withLock({ cancelled }) { throw CancellationError() }
            if DispatchTime.now() >= deadline { throw Error.timedOut }
        }
        func failure(_ error: Swift.Error) -> Swift.Error {
            // Cancellation must not hide an uncertain durable write/checkpoint.
            if error is TOSQuantumOutbox.Error || error is TOSQuantumProofBridge.SimulationError { return error }
            if [NSCocoaErrorDomain, NSPOSIXErrorDomain].contains((error as NSError).domain) { return error }
            do { try check(); return error } catch { return error }
        }
    }
    private func perform<Value>(id: UUID, _ operation: @escaping (Job) throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        try Self.permits.enter(id)
        defer { Self.permits.leave(id) }
        let job = Job()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Swift.Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try job.check(); let value = try operation(job); try job.check()
                        continuation.resume(returning: value)
                    } catch { continuation.resume(throwing: job.failure(error)) }
                }
            }
        } onCancel: { job.cancel() }
        try Task.checkCancellation()
        return result
    }

    private func context(_ wallet: Wallet) throws -> (UUID, TOSQuantumSelfPayIdentity) {
        guard case .Quantum(let identity) = wallet.identity.kind, let id = UUID(uuidString: wallet.id),
              wallet.identity.networkGlobalId == identity.wallet.initialAuthority.globalID else { throw Error.binding }
        return (id, identity)
    }
    private func requireSigningKey(_ request: TOSQuantumSelfPayRequest, id: UUID,
                                   context: TOSQuantumSeedKeychain.Context) throws {
        guard try publicKey(id, request.role, context) == request.signingPublicKey else {
            throw TOSQuantumControlError.custody
        }
    }

    private func pending(id: UUID, identity: TOSQuantumSelfPayIdentity) throws -> TOSQuantumOutbox.Entry? {
        let record = try TOSQuantumCreationRecord.load(id: id, baseDirectory: baseDirectory)
        guard record.id == id, record.identity == identity else { throw Error.binding }
        let entry = try outbox.pending(identity: identity)
        guard entry == nil || entry?.profile == record.profile else { throw Error.binding }
        return entry
    }

    /// Background journal inspection for the App. An I/O error is not an empty slot.
    public func pending(wallet: Wallet) async throws -> TOSQuantumOutbox.Entry? {
        let (id, identity) = try context(wallet)
        return try await perform(id: id) { [self] _ in try pending(id: id, identity: identity) }
    }
    /// Only a reservation that never reached signing can be discarded by the user.
    public func cancelUnsigned(wallet: Wallet, operationID: UUID) async throws {
        let (id, identity) = try context(wallet)
        try await perform(id: id) { [self] job in
            guard let entry = try pending(id: id, identity: identity), entry.id == operationID else { throw Error.binding }
            try job.check(); try outbox.cancelUnsigned(entry)
        }
    }
    /// Explicit recovery estimate of the stored signature/BOC after restart.
    /// Fresh state must reproduce the original request, including its deadline.
    public func recoverAndEstimate(wallet: Wallet) async throws -> TOSQuantumPaymentQuote {
        let (id, identity) = try context(wallet)
        return try await perform(id: id) { [self] job in
            guard let entry = try pending(id: id, identity: identity), entry.phase == .signed, let bytes = entry.signedBOC else { throw Error.missingEntry }
            let relay = try transport({ job.isCancelled() })
            let accounts = TOSQuantumAccountReader(baseDirectory: baseDirectory, transport: {
                return { query, capacity in
                    try job.check(); let data = try relay(query, capacity); try job.check(); return data
                }
            }, now: now)
            let observation = try accounts.observeEnrolled(id: id, identity: identity, profile: entry.profile, configIndices: [8, 19, 48])
            let tokenObservation = try entry.paymentIntent?.tokenTransfer.map {
                try accounts.observeToken(owner: observation, master: $0.master, wallet: $0.wallet)
            }
            try job.check()
            let payment = try TOSQuantumPreparedPayment(recovering: entry, observation: observation, now: now(),
                tokenObservation: tokenObservation)
            let session = try TOSQuantumProofSession(walletID: id, locallyProvisionedAnchor: entry.profile.anchor(), baseDirectory: baseDirectory)
            let simulation = try session.simulate(request: payment.simulationRequest(), now: now(), signedMessage: bytes) { query, capacity in
                try job.check(); let data = try relay(query, capacity); try job.check(); return data
            }
            let quote = try TOSQuantumPaymentQuote(payment: payment, entry: entry, simulation: simulation, now: now())
            guard let current = try pending(id: id, identity: identity) else { throw Error.missingEntry }
            try quote.requireSameEntry(current)
            return quote
        }
    }

    /// Call only after the user confirms the visible intent for local signing.
    /// Nothing broadcasts here. Any uncertainty after signing keeps the slot.
    public func authorizeAndEstimate(_ payment: TOSQuantumPreparedPayment) async throws -> TOSQuantumPaymentQuote {
        try await perform(id: payment.walletID) { [self] job in
            try payment.requireFresh(now: now())
            let record = try TOSQuantumCreationRecord.load(id: payment.walletID, baseDirectory: baseDirectory)
            guard record.identity == payment.identity, record.profile == payment.profile else { throw Error.binding }
            let context = try TOSQuantumSeedKeychain.Context(network: payment.identity.wallet.initialAuthority.namespace,
                globalID: payment.profile.globalID, account: record.account, generation: record.generation, suite: payment.identity.wallet.initialAuthority.suite)
            let session = try TOSQuantumProofSession(walletID: payment.walletID,
                locallyProvisionedAnchor: payment.profile.anchor(), baseDirectory: baseDirectory)
            let relay = try transport({ job.isCancelled() })
            try job.check()
            try requireSigningKey(payment.request, id: payment.walletID, context: context)
            try job.check()
            let entry = try outbox.reserve(payment: payment, now: now())
            // Once signing can begin, cancellation must retain the authorization.
            try outbox.signReserved(entry) { stored in
                try job.check(); try payment.requireFresh(now: now())
                return try signer(stored, payment.walletID, context)
            }
            try job.check()
            guard let signed = try outbox.pending(identity: payment.identity), signed.id == entry.id,
                  let bytes = signed.signedBOC else { throw Error.missingEntry }
            let result = try session.simulate(request: payment.simulationRequest(), now: now(), signedMessage: bytes) { query, capacity in
                try job.check()
                let response = try relay(query, capacity)
                try job.check()
                return response
            }
            try job.check()
            return try TOSQuantumPaymentQuote(payment: payment, entry: signed, simulation: result, now: now())
        }
    }

    /// Call only for explicit confirmation of this displayed estimate. This
    /// never constructs another request or signature, even on timeout/retry.
    public func submit(_ quote: TOSQuantumPaymentQuote) async throws {
        try await perform(id: quote.payment.walletID) { [self] job in
            guard let entry = try outbox.pending(identity: quote.payment.identity) else { throw Error.missingEntry }
            try job.check()
            let bytes = try outbox.beginPaymentSubmission(entry, quote: quote, now: now())
            do {
                try job.check()
                // Lock waits and full fsync may outlive the time sampled before
                // durable publication. Recheck immediately before dispatch.
                try quote.requireFresh(entry: entry, now: now())
                try job.check()
                try broadcaster(bytes, { job.isCancelled() })
            } catch {
                // A transport error may follow acceptance; retain the exact BOC.
                try outbox.markUnknown(entry)
                try job.check()
                throw error
            }
            try outbox.markUnknown(entry)
        }
    }

    /// Explicit refresh of the same authorization, including after a lost RPC
    /// response. No request, deadline, signature or message bytes are replaced.
    /// A consumed/expired authorization requires receipt reconciliation instead.
    public func refresh(_ quote: TOSQuantumPaymentQuote) async throws -> TOSQuantumPaymentQuote {
        try await perform(id: quote.payment.walletID) { [self] job in
            try quote.payment.requireFresh(now: now())
            guard let entry = try outbox.pending(identity: quote.payment.identity),
                  let bytes = entry.signedBOC else { throw Error.missingEntry }
            try quote.requireSameEntry(entry)
            let session = try TOSQuantumProofSession(walletID: quote.payment.walletID,
                locallyProvisionedAnchor: quote.payment.profile.anchor(), baseDirectory: baseDirectory)
            let relay = try transport({ job.isCancelled() })
            let result = try session.simulate(request: quote.payment.simulationRequest(), now: now(), signedMessage: bytes) { query, capacity in
                try job.check()
                let response = try relay(query, capacity)
                try job.check()
                return response
            }
            try job.check()
            return try TOSQuantumPaymentQuote(payment: quote.payment, entry: entry, simulation: result, now: now())
        }
    }
}

public enum TOSQuantumControlOutcome {
    case unverified
    case includedWithoutExpectedState(transactionHash: Data)
    case confirmed(transactionHash: Data)
}

extension TOSQuantumPaymentCoordinator {
    public func currentControlAuthority(wallet: Wallet) async throws -> TOSQuantumSelfPayAuthority {
        let (id, identity) = try context(wallet)
        return try await perform(id: id) { [self] job in
            let record = try TOSQuantumCreationRecord.load(id: id, baseDirectory: baseDirectory)
            guard record.id == id, record.identity == identity else { throw Error.binding }
            let accounts = TOSQuantumAccountReader(baseDirectory: baseDirectory, transport: {
                try self.transport { job.isCancelled() }
            }, now: now)
            let observation = try accounts.observeEnrolled(id: id, identity: identity, profile: record.profile,
                                                          configIndices: [8, 19, 48])
            try observation.requireFresh(now: now())
            guard case .active(let state) = observation.snapshot.status else { throw TOSQuantumControlError.inactive }
            return state.authority
        }
    }
}

public struct TOSQuantumPreparedControl {
    public let identity: TOSQuantumSelfPayIdentity
    public let currentAuthority: TOSQuantumSelfPayAuthority
    public let action: TOSQuantumControlAction
    public let expiresAt: UInt32
    public var requestHash: Data { request.digest }
    internal let observation: TOSQuantumAccountReader.Observation
    internal let request: TOSQuantumSelfPayRequest
    internal let expectedDataHash: Data

    internal init(observation: TOSQuantumAccountReader.Observation, action: TOSQuantumControlAction,
                  now: Int64, deadline: UInt32? = nil) throws {
        try observation.requireFresh(now: now)
        try observation.network.requireSameCheckpoint(observation.proof)
        guard case .active(let state) = observation.snapshot.status else { throw TOSQuantumControlError.inactive }
        let authority = state.authority
        let network = try TOSQuantumSelfPayNetwork(proof: observation.network, expectedGlobalID: observation.profile.globalID,
                                                   now: now, maximumAge: TOSQuantumAccountReader.maximumAge)
        try observation.identity.requireNetwork(globalID: network.globalID, namespace: network.namespace)
        guard TOSQuantumProofBridge.supportsSelfPaySimulation(globalVersion: network.protocolVersion,
            walletVersion: UInt32(authority.suite.contractVersion)) else { throw TOSQuantumControlError.unsupported }
        guard let timestamp = UInt32(exactly: now) else { throw TOSPQError.invalidInput }
        let time = max(timestamp, try observation.network.masterchainTime(),
                       try observation.proof.provenAccountTime(expectedAddress: observation.identity.address.toRaw()))
        guard time <= UInt32.max - 120 else { throw TOSPQError.invalidInput }
        expiresAt = deadline ?? time + 120
        let (wire, successor) = try action.transition(from: state)
        let policy = try TOSRPCOrdinaryBOC.decode(observation.network.provenConfigParam(48).base64EncodedString())
        request = try TOSQuantumSelfPayRequest(wallet: observation.identity.address, state: state, role: .rescue,
            validUntil: expiresAt, action: wire, provenTime: time, primaryPolicy: policy)
        if deadline == nil {
            switch action {
            case .configureRequired, .lockPrimary:
                try TOSQuantumSelfPayGas.requirePayment(observation, role: .rescue, now: now)
            case .migrate: break
            }
            try TOSQuantumSelfPayFeeReserve.check(observation, request: request, deployment: false, intent: nil, deadline: expiresAt)
        }
        expectedDataHash = successor.cell.hash()
        identity = observation.identity
        currentAuthority = authority
        self.action = action
        self.observation = observation
    }
}

extension TOSQuantumPaymentCoordinator {
    public func prepareControl(wallet: Wallet, action: TOSQuantumControlAction) async throws -> TOSQuantumPreparedControl {
        let (id, identity) = try context(wallet)
        return try await perform(id: id) { [self] job in
            let record = try TOSQuantumCreationRecord.load(id: id, baseDirectory: baseDirectory)
            guard record.id == id, record.identity == identity else { throw Error.binding }
            let accounts = TOSQuantumAccountReader(baseDirectory: baseDirectory, transport: {
                try self.transport { job.isCancelled() }
            }, now: now)
            let observation = try accounts.observeEnrolled(id: id, identity: identity, profile: record.profile,
                                                          configIndices: TOSQuantumSelfPayFeeReserve.indices)
            return try TOSQuantumPreparedControl(observation: observation, action: action, now: now())
        }
    }
}

extension TOSQuantumPreparedControl {
    internal func simulationRequest() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["mode": "live", "account": identity.address.toRaw(),
            "max_age_seconds": TOSQuantumAccountReader.maximumAge], options: [.sortedKeys])
    }
}

extension TOSQuantumPaymentCoordinator {
    private func estimateControl(_ control: TOSQuantumPreparedControl, entry: TOSQuantumOutbox.Entry,
                                 job: Job) throws -> TOSQuantumControlQuote {
        guard let bytes = entry.signedBOC else { throw Error.missingEntry }
        let relay = try transport { job.isCancelled() }
        let session = try TOSQuantumProofSession(walletID: control.observation.id,
            locallyProvisionedAnchor: entry.profile.anchor(), baseDirectory: baseDirectory)
        let simulation = try session.simulate(request: control.simulationRequest(), now: now(), signedMessage: bytes) {
            query, capacity in
            try job.check()
            let response = try relay(query, capacity)
            try job.check()
            return response
        }
        return try TOSQuantumControlQuote(control: control, entry: entry, simulation: simulation, now: now())
    }

    public func authorizeAndEstimate(_ control: TOSQuantumPreparedControl) async throws -> TOSQuantumControlQuote {
        let id = control.observation.id
        return try await perform(id: id) { [self] job in
            let record = try TOSQuantumCreationRecord.load(id: id, baseDirectory: baseDirectory)
            guard record.identity == control.identity, record.profile == control.observation.profile else { throw Error.binding }
            let authority = control.currentAuthority
            let context = try TOSQuantumSeedKeychain.Context(network: authority.namespace, globalID: authority.globalID,
                account: record.account, generation: record.generation, suite: authority.suite)
            try requireSigningKey(control.request, id: id, context: context)
            if case .migrate(let successor) = control.action {
                guard successor.rescueKey == control.request.signingPublicKey,
                      try publicKey(id, .primary, context) == successor.primaryKey else {
                    throw TOSQuantumControlError.custody
                }
            }
            try control.observation.requireFresh(now: now())
            guard now() < Int64(control.expiresAt) else { throw Error.timedOut }
            try job.check()
            let entry = try outbox.reserve(identity: control.identity, profile: record.profile, request: control.request,
                deploy: false, controlExpectedDataHash: control.expectedDataHash)
            try outbox.signReserved(entry) { stored in
                try job.check()
                try control.observation.requireFresh(now: now())
                guard now() < Int64(control.expiresAt) else { throw Error.timedOut }
                return try signer(stored, id, context)
            }
            guard let signed = try pending(id: id, identity: control.identity), signed.id == entry.id else { throw Error.missingEntry }
            return try estimateControl(control, entry: signed, job: job)
        }
    }

    public func recoverControlAndEstimate(wallet: Wallet) async throws -> TOSQuantumControlQuote {
        let (id, identity) = try context(wallet)
        return try await perform(id: id) { [self] job in
            guard let entry = try pending(id: id, identity: identity), entry.phase == .signed,
                  entry.controlExpectedDataHash != nil else { throw Error.missingEntry }
            let stored = try TOSQuantumStoredRequest(entry: entry)
            guard let action = stored.controlAction else { throw Error.binding }
            let accounts = TOSQuantumAccountReader(baseDirectory: baseDirectory, transport: {
                try self.transport { job.isCancelled() }
            }, now: now)
            let observation = try accounts.observeEnrolled(id: id, identity: identity, profile: entry.profile,
                                                          configIndices: [8, 19, 48])
            let control = try TOSQuantumPreparedControl(observation: observation, action: action, now: now(), deadline: stored.deadline)
            guard control.requestHash == entry.requestHash, control.expectedDataHash == entry.controlExpectedDataHash else { throw Error.binding }
            return try estimateControl(control, entry: entry, job: job)
        }
    }

    public func submit(_ quote: TOSQuantumControlQuote) async throws {
        try await perform(id: quote.control.observation.id) { [self] job in
            guard let entry = try outbox.pending(identity: quote.control.identity) else { throw Error.missingEntry }
            try job.check()
            let bytes = try outbox.beginControlSubmission(entry, quote: quote, now: now())
            do {
                try quote.requireFresh(entry: entry, now: now())
                try job.check()
                try broadcaster(bytes, { job.isCancelled() })
            } catch {
                try outbox.markUnknown(entry)
                throw error
            }
            try outbox.markUnknown(entry)
        }
    }
}

extension TOSQuantumPaymentCoordinator {
    struct ConfirmedControl {
        let entry: TOSQuantumOutbox.Entry
        fileprivate init(_ entry: TOSQuantumOutbox.Entry) { self.entry = entry }
    }

    public func controlOutcome(wallet: Wallet) async throws -> TOSQuantumControlOutcome {
        let (id, identity) = try context(wallet)
        return try await perform(id: id) { [self] job in
            guard let entry = try pending(id: id, identity: identity), let expected = entry.controlExpectedDataHash,
                  let signed = entry.signedBOC else { return .unverified }
            let root = try TOSRPCOrdinaryBOC.decode(signed.base64EncodedString()).hash()
            let accounts = TOSQuantumAccountReader(baseDirectory: baseDirectory, transport: {
                try self.transport { job.isCancelled() }
            }, now: now)
            let observation = try accounts.observeEnrolled(id: id, identity: identity, profile: entry.profile)
            let head = try observation.proof.provenTransactionHead(expectedAddress: identity.address.toRaw())
            let rpc = try TOSQuantumRPCTransport(endpoint: Self.endpoint())
            let query: TOSQuantumHistoryReader.Query = { address, logicalTime, hash in
                let response = try rpc.call(method: "getTransactions", params: ["address": address, "limit": 1,
                    "lt": String(logicalTime), "hash": hash.base64EncodedString()], isCancelled: job.isCancelled)
                guard let items = response as? [[String: Any]], items.count == 1,
                      let encoded = items[0]["data"] as? String else { throw TOSPQError.invalidInput }
                return encoded
            }
            var time = head.logicalTime, hash = head.hash
            while time != 0 {
                try job.check()
                let page = try TOSQuantumHistoryReader.walk(address: identity.address, logicalTime: time, hash: hash,
                    limit: 20, query: query, stopped: job.isCancelled, until: { $0.inbound?.hash == root })
                if let tx = page.transactions.last, tx.inbound?.hash == root {
                    try observation.requireFresh(now: now())
                    guard tx.inbound?.destination == identity.address, tx.inbound?.kind == .externalIn,
                          tx.successfulExecution, tx.outbound.isEmpty, (tx.action?.skipped ?? 0) == 0,
                          case .active(let state) = observation.snapshot.status, state.cell.hash() == expected else {
                        return .includedWithoutExpectedState(transactionHash: tx.hash)
                    }
                    try job.check()
                    try outbox.finishControl(ConfirmedControl(entry))
                    return .confirmed(transactionHash: tx.hash)
                }
                time = page.nextTime
                hash = page.nextHash
            }
            return .unverified
        }
    }
}
