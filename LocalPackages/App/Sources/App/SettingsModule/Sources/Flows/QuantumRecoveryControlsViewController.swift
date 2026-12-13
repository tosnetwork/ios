import CoreComponents
import CryptoKit
import KeeperCore
import UIKit

/// Control requests change the wallet's authority and have no payment recipient.
@MainActor
final class QuantumRecoveryControlsViewController: UIViewController {
    private let wallet: Wallet
    private let identity: TOSQuantumSelfPayIdentity
    private let coordinator: TOSQuantumPaymentCoordinator
    private let authenticate: @MainActor () async -> Bool
    private let stack = UIStackView()
    private let status = UILabel()
    private var prepared: TOSQuantumPreparedControl?
    private var quote: TOSQuantumControlQuote?
    private var operation: Task<Void, Never>?

    init(wallet: Wallet, authenticate: @escaping @MainActor () async -> Bool) throws {
        guard case .Quantum(let identity) = wallet.identity.kind else { throw TOSPQError.keyBinding }
        self.wallet = wallet
        self.identity = identity
        self.authenticate = authenticate
        coordinator = try TOSQuantumPaymentCoordinator()
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Recovery controls"
        view.backgroundColor = .systemBackground
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        status.numberOfLines = 0
        status.font = .preferredFont(forTextStyle: .body)
        status.adjustsFontForContentSizeCategory = true
        status.accessibilityIdentifier = "quantum.controls.status"
        NotificationCenter.default.addObserver(self, selector: #selector(invalidateReview),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        render()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true { invalidateReview() }
    }

    @objc private func invalidateReview() {
        operation?.cancel()
        operation = nil
        if presentedViewController is UIAlertController { presentedViewController?.dismiss(animated: false) }
        prepared = nil
        quote = nil
        status.text = "Review a new request or check the last control outcome."
        render()
    }

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let prepared {
            addText(Self.review(prepared))
            if let quote {
                let fee = TOSQuantumHistoryRecord.formatNano(String(quote.estimatedFee)) ?? "\(quote.estimatedFee) nanoTOS"
                addText("Estimated fee: \(fee)\nQuote expires: \(Self.time(quote.expiresAt))")
                button("Confirm submission", "confirm") { [weak self] in self?.confirmSubmission() }
            } else {
                button("Authenticate, sign and estimate", "sign") { [weak self] in self?.sign() }
            }
            button("Close review", "cancel") { [weak self] in self?.invalidateReview() }
        } else {
            addText("\(identity.wallet.initialAuthority.suite.walletTitle)\n\(identity.address.toRaw())")
            button("Require RESCUE for payments", "required") { [weak self] in self?.prepare(.configureRequired) }
            button("Permanently lock PRIMARY", "lock") { [weak self] in self?.prepare(.lockPrimary) }
            button("Restore PRIMARY with current keys", "ready") { [weak self] in self?.prepareMigration(useOriginal: false, policy: .ready) }
            button("Recover with original wallet keys", "original") { [weak self] in self?.chooseOriginalPolicy() }
            button("Review saved signed control", "resume") { [weak self] in self?.resumeSigned() }
            button("Check last control outcome", "verify") { [weak self] in self?.verify() }
        }
        status.isHidden = status.text?.isEmpty != false
        stack.addArrangedSubview(status)
    }

    private func addText(_ text: String) {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(label)
    }

    private func button(_ title: String, _ id: String, _ action: @escaping () -> Void) {
        let button = UIButton(type: .system)
        var configuration = UIButton.Configuration.tinted()
        configuration.title = title
        button.configuration = configuration
        button.accessibilityIdentifier = "quantum.controls." + id
        button.isEnabled = operation == nil
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        stack.addArrangedSubview(button)
    }

    private func runControlOperation(_ progress: String, body: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        status.text = progress
        operation = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await body()
            } catch {
                guard !Task.isCancelled else { return }
                prepared = nil
                quote = nil
                status.text = "Recovery control unavailable. \(error.localizedDescription)"
            }
            guard !Task.isCancelled else { return }
            operation = nil
            render()
        }
        render()
    }

    private func prepare(_ action: TOSQuantumControlAction) {
        runControlOperation("Verifying the installed wallet and its current RESCUE authority…") { [self] in
            let result = try await coordinator.prepareControl(wallet: wallet, action: action)
            try Task.checkCancellation()
            prepared = result
            status.text = nil
        }
    }

    private func chooseOriginalPolicy() {
        let alert = UIAlertController(title: "Recover original wallet keys",
            message: "Use the original PRIMARY and RESCUE public keys for this wallet. Both protected keys must be available, and the current RESCUE key must authorize the change.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Keep payments RESCUE-only", style: .default) { [weak self] _ in
            self?.prepareMigration(useOriginal: true, policy: .required)
        })
        alert.addAction(UIAlertAction(title: "Enable PRIMARY payments", style: .default) { [weak self] _ in
            self?.prepareMigration(useOriginal: true, policy: .ready)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    private func prepareMigration(useOriginal: Bool, policy: TOSQuantumPolicy) {
        runControlOperation("Verifying the current authority and replacement keys…") { [self] in
            let current = try await coordinator.currentControlAuthority(wallet: wallet)
            try Task.checkCancellation()
            let keys = useOriginal ? identity.wallet.initialAuthority : current
            let next = try TOSQuantumSelfPayAuthority(globalID: current.globalID, namespace: current.namespace,
                primaryKey: keys.primaryKey, rescueKey: keys.rescueKey, policy: policy, suite: current.suite)
            let result = try await coordinator.prepareControl(wallet: wallet, action: .migrate(next))
            try Task.checkCancellation()
            guard result.currentAuthority.hash == current.hash else { throw TOSPQError.keyBinding }
            guard next.hash != current.hash else {
                status.text = "This authority and payment policy are already installed."
                return
            }
            prepared = result
            status.text = nil
        }
    }

    private func sign() {
        guard let prepared, quote == nil else { return }
        runControlOperation("Waiting for authentication…") { [self] in
            guard await authenticate() else {
                try Task.checkCancellation()
                status.text = "Authentication cancelled."
                return
            }
            try Task.checkCancellation()
            try Self.requireUnexpired(prepared.expiresAt)
            let signed = try await coordinator.authorizeAndEstimate(prepared)
            try Task.checkCancellation()
            try Self.requireUnexpired(signed.expiresAt)
            guard signed.control.identity == identity, signed.control.requestHash == prepared.requestHash else {
                throw TOSPQError.keyBinding
            }
            self.prepared = signed.control
            quote = signed
            status.text = "The RESCUE request is signed. Review the fee before submitting."
        }
    }

    private func resumeSigned() {
        runControlOperation("Checking the saved signed control…") { [self] in
            guard await authenticate() else {
                try Task.checkCancellation()
                status.text = "Authentication cancelled."
                return
            }
            try Task.checkCancellation()
            let signed = try await coordinator.recoverControlAndEstimate(wallet: wallet)
            try Task.checkCancellation()
            try Self.requireUnexpired(signed.expiresAt)
            guard signed.control.identity == identity else { throw TOSPQError.keyBinding }
            prepared = signed.control
            quote = signed
            status.text = "Review the saved RESCUE request and its refreshed fee."
        }
    }

    private func confirmSubmission() {
        guard let prepared, let quote, operation == nil else { return }
        let alert = UIAlertController(title: "Submit signed recovery control?",
            message: "\(Self.actionTitle(prepared.action))\n\(identity.address.toRaw())\n\nEstimated fee: \(TOSQuantumHistoryRecord.formatNano(String(quote.estimatedFee)) ?? "\(quote.estimatedFee) nanoTOS")\nExpires: \(Self.time(quote.expiresAt))",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Submit control", style: .destructive) { [weak self] _ in
            guard let self, self.quote?.operationID == quote.operationID else { return }
            self.runControlOperation("Submitting the signed request…") {
                try Self.requireUnexpired(prepared.expiresAt)
                try Self.requireUnexpired(quote.expiresAt)
                // Consume the local confirmation before the first transport attempt.
                self.quote = nil
                self.prepared = nil
                do {
                    try await self.coordinator.submit(quote)
                    try Task.checkCancellation()
                    self.status.text = "Submitted. Check the outcome to verify the authority change."
                } catch {
                    try Task.checkCancellation()
                    self.status.text = "Submission could not be confirmed. Check the outcome before taking another action. \(error.localizedDescription)"
                }
            }
        })
        present(alert, animated: true)
    }

    private func verify() {
        runControlOperation("Verifying the control transaction and wallet state…") { [self] in
            let outcome = try await coordinator.controlOutcome(wallet: wallet)
            try Task.checkCancellation()
            switch outcome {
            case .unverified:
                status.text = "Control outcome is unverified."
            case .includedWithoutExpectedState(let transactionHash):
                status.text = "Transaction included. The expected authority change was not verified.\n\(Self.hex(transactionHash))"
            case .confirmed(let transactionHash):
                status.text = "Control transaction and expected wallet state verified.\n\(Self.hex(transactionHash))"
            }
        }
    }

    private static func requireUnexpired(_ expiry: UInt32) throws {
        guard Date().timeIntervalSince1970 < Double(expiry) else {
            throw NSError(domain: "QuantumRecoveryControl", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The request expired. Review a fresh control."])
        }
    }

    private static func time(_ value: UInt32) -> String {
        DateFormatter.localizedString(from: Date(timeIntervalSince1970: Double(value)), dateStyle: .medium, timeStyle: .medium)
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    private static func actionTitle(_ action: TOSQuantumControlAction) -> String {
        switch action {
        case .configureRequired: return "Require RESCUE for payments"
        case .lockPrimary: return "Permanently lock PRIMARY"
        case .migrate: return "Replace wallet authority"
        }
    }

    private static func review(_ control: TOSQuantumPreparedControl) -> String {
        let current = control.currentAuthority
        let effect: String
        switch control.action {
        case .configureRequired:
            effect = "Payments will require RESCUE. The current keys stay installed."
        case .lockPrimary:
            effect = "PRIMARY will be permanently retired for this wallet. Changing the authority cannot undo this lock."
        case .migrate(let next):
            effect = "Replacement key fingerprints (SHA-256)\nPRIMARY: \(hex(Data(SHA256.hash(data: next.primaryKey))))\nRESCUE: \(hex(Data(SHA256.hash(data: next.rescueKey))))\nReplacement policy: \(next.policy == .ready ? "PRIMARY enabled" : "RESCUE required")"
        }
        return """
        \(actionTitle(control.action))
        \(effect)

        Wallet: \(control.identity.address.toRaw())
        Network ID: \(current.globalID)
        Namespace: \(hex(current.namespace))
        Wallet version: \(current.suite.walletTitle)
        Signing role: RESCUE
        Current policy: \(current.policy == .ready ? "READY (subject to retirement)" : "RESCUE required")
        Current key fingerprints (SHA-256)
        PRIMARY: \(hex(Data(SHA256.hash(data: current.primaryKey))))
        RESCUE: \(hex(Data(SHA256.hash(data: current.rescueKey))))
        Request hash: \(hex(control.requestHash))
        Request expires: \(time(control.expiresAt))
        """
    }
}
