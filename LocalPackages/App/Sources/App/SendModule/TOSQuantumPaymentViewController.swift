import UIKit
import KeeperCore
import CoreComponents
import TonSwift
import BigInt
import TKLogging

/// Dedicated native-coin and standard Token flow. Signing consent and final fee confirmation are
/// separate actions. A relay response never becomes a successful payment.
@MainActor
final class TOSQuantumPaymentViewController: UIViewController {
    private var tokenItem: JettonItem?
    private let attachment = UITextField()
    private let attachmentTitle = UILabel()
    private let bounceRow = UIStackView()
    private let signingRole = UISegmentedControl(items: ["PRIMARY", "RESCUE"])
    private let wallet: Wallet
    private let authenticate: @MainActor () async -> Bool
    private let recipientResolver: RecipientResolver
    private let initialRecipient: TonRecipient?
    private var requiresComment: Bool
    private var flaggedRecipient: Bool
    private var lastResolvedAddress: Address?
    private let warningRow = UIStackView(), commentTitle = UILabel()
    private let recipient = UITextField(), amount = UITextField(), comment = UITextView()
    private let bounce = UISwitch(), acknowledge = UISwitch()
    private let status = UILabel(), details = UILabel()
    private let review = UIButton(type: .system), sign = UIButton(type: .system)
    private let send = UIButton(type: .system), refreshQuote = UIButton(type: .system)
    private let verify = UIButton(type: .system), older = UIButton(type: .system)
    private let configureRPC = UIButton(type: .system)
    private let reload = UIButton(type: .system), edit = UIButton(type: .system), discard = UIButton(type: .system)
    private let endAuthorization = UIButton(type: .system), endUnverified = UIButton(type: .system)
    private let confirmEnd = UIButton(type: .system), startAnother = UIButton(type: .system), localHistory = UIButton(type: .system)
    private var retirement: TOSQuantumRetirementCoordinator?
    private var retirementReview: TOSQuantumRetirementCoordinator.Review?
    private var ended: TOSQuantumRetirementSummary?
    private var acknowledgedHistory: UUID?
    private var recoveringRetirement = false
    private var coordinator: TOSQuantumPaymentCoordinator?
    private let preparation = TOSQuantumPaymentService()
    private var pending: TOSQuantumOutbox.Entry?
    private var prepared: TOSQuantumPreparedPayment?
    private var quote: TOSQuantumPaymentQuote?
    private var cursor: TOSQuantumPaymentOutcomeReader.Cursor?
    private var operation: Task<Void, Never>?
    private var requestID = UUID()
    private var busy = false, emptyJournal = false, authenticated = false
    private var outcomeUnavailable = false
    private var reloadOnAppearance = true
    private let depositIntent: TOSQuantumPaymentIntent?

    init(wallet: Wallet, amount initialAmount: BigUInt, recipient initialRecipient: TonRecipient?,
         comment initialComment: String?, token: JettonItem? = nil,
         depositIntent: TOSQuantumPaymentIntent? = nil, recipientResolver: RecipientResolver,
         authenticate: @escaping @MainActor () async -> Bool) {
        self.wallet = wallet; self.authenticate = authenticate; self.recipientResolver = recipientResolver
        self.tokenItem = token
        self.depositIntent = depositIntent
        self.initialRecipient = initialRecipient
        requiresComment = initialRecipient?.isMemoRequired == true
        flaggedRecipient = initialRecipient?.isScam == true
        super.init(nibName: nil, bundle: nil)
        recipient.text = depositIntent?.recipient.toRaw() ?? initialRecipient?.recipientAddress.addressString
        bounce.isOn = initialRecipient?.recipientAddress.isBouncable ?? false
        if initialAmount > 0, let formatted = TOSQuantumHistoryRecord.formatNano(String(initialAmount)) {
            amount.text = String(formatted.dropLast(4))
        }
        if let token, initialAmount > 0 { amount.text = try? TOSTokenAmount.format(initialAmount, decimals: token.jettonInfo.fractionDigits) }
        attachment.text = "0.1"
        comment.text = token == nil ? initialComment : nil
    }
    required init?(coder: NSCoder) { return nil }
    deinit { operation?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad(); title = "Quantum payment"; view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.accessibilityIdentifier = "quantum.payment.form"
        scroll.keyboardDismissMode = .interactive
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 14; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20), stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        func label(_ text: String) -> UILabel {
            let value = UILabel(); value.text = text; value.numberOfLines = 0
            value.font = .preferredFont(forTextStyle: .body); value.adjustsFontForContentSizeCategory = true; return value
        }
        stack.addArrangedSubview(label("Keep your wallet recovery secrets safely backed up before funding or sending. Public account details cannot restore signing keys."))
        if case .Quantum(let identity) = wallet.identity.kind, identity.wallet.initialAuthority.suite != .mlDSA44 {
            stack.addArrangedSubview(label("Signing key"))
            signingRole.selectedSegmentIndex = 0
            signingRole.accessibilityIdentifier = "quantum.payment.role"
            stack.addArrangedSubview(signingRole)
        }
        for (field, text, id) in [(recipient, "Full recipient address", "recipient"), (amount, "Amount (TOS)", "amount")] {
            field.borderStyle = .roundedRect; field.placeholder = text; field.font = .preferredFont(forTextStyle: .body)
            field.adjustsFontForContentSizeCategory = true; field.autocorrectionType = .no; field.autocapitalizationType = .none
            field.accessibilityIdentifier = "quantum.payment." + id; stack.addArrangedSubview(field)
        }
        if tokenItem != nil { amount.placeholder = "Token amount" }
        attachment.placeholder = "Attached TOS"; attachment.borderStyle = .roundedRect
        attachment.keyboardType = .decimalPad; attachment.accessibilityIdentifier = "quantum.payment.attachment"
        attachmentTitle.text = "Attached TOS for Token execution (unused TOS may return separately)"
        attachmentTitle.numberOfLines = 0; stack.addArrangedSubview(attachmentTitle)
        stack.addArrangedSubview(attachment); attachment.isHidden = tokenItem == nil
        amount.keyboardType = .decimalPad; recipient.keyboardType = .asciiCapable
        commentTitle.font = .preferredFont(forTextStyle: .body); commentTitle.adjustsFontForContentSizeCategory = true
        commentTitle.text = requiresComment ? "Comment (required)" : "Comment (optional)"; stack.addArrangedSubview(commentTitle)
        comment.font = .preferredFont(forTextStyle: .body); comment.adjustsFontForContentSizeCategory = true
        comment.layer.borderWidth = 1; comment.layer.borderColor = UIColor.separator.cgColor; comment.layer.cornerRadius = 8
        comment.accessibilityIdentifier = "quantum.payment.comment"; comment.heightAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
        stack.addArrangedSubview(comment)
        bounceRow.addArrangedSubview(label("Return funds if recipient cannot accept")); bounceRow.addArrangedSubview(bounce); stack.addArrangedSubview(bounceRow)
        bounce.accessibilityIdentifier = "quantum.payment.bounce"
        warningRow.addArrangedSubview(label("This recipient is flagged as potentially unsafe. I understand the risk."))
        warningRow.addArrangedSubview(acknowledge); warningRow.isHidden = !flaggedRecipient
        acknowledge.accessibilityIdentifier = "quantum.payment.acknowledge"
        acknowledge.addTarget(self, action: #selector(acknowledgmentChanged), for: .valueChanged)
        stack.addArrangedSubview(warningRow)
        for (item, id) in [(details, "details"), (status, "status")] {
            item.font = .preferredFont(forTextStyle: .body); item.adjustsFontForContentSizeCategory = true
            item.numberOfLines = 0; item.accessibilityIdentifier = "quantum.payment." + id; stack.addArrangedSubview(item)
        }
        configure(review, "Review payment", "review") { [weak self] in self?.prepare() }
        configure(sign, "Sign and estimate locally", "sign") { [weak self] in self?.authorize() }
        configure(send, "Confirm fee and send", "send") { [weak self] in self?.submit() }
        configure(refreshQuote, "Re-estimate saved payment", "estimate") { [weak self] in self?.recoverEstimate() }
        configure(verify, "Verify payment result", "verify") { [weak self] in self?.verifyResult(continuing: false) }
        configure(older, "Check older transactions", "older") { [weak self] in self?.verifyResult(continuing: true) }
        configure(configureRPC, "Configure TOS node", "configureRPC") { [weak self] in
            guard let self else { return }
            TOSRPCNodeEditor.present(from: self) { [weak self] in self?.loadJournal() }
        }
        configure(edit, "Edit unsigned payment", "edit") { [weak self] in
            guard let self else { return }; prepared = nil; quote = nil; authenticated = false; details.text = nil; render()
        }
        configure(discard, "Discard unsigned request", "discard") { [weak self] in self?.confirmDiscard() }
        configure(reload, "Reload saved payment", "reload") { [weak self] in self?.loadJournal() }
        configure(endAuthorization, "Verify and end old authorization", "end") { [weak self] in self?.reviewEnd(unverified: false) }
        configure(endUnverified, "Check expiry without verifying payment result", "endUnverified") { [weak self] in self?.reviewEnd(unverified: true) }
        configure(confirmEnd, "Confirm end of old authorization", "confirmEnd") { [weak self] in self?.completeEnd() }
        configure(startAnother, "Start another payment", "startAnother") { [weak self] in
            guard let self, let ended else { return }
            acknowledgedHistory = ended.authorization.operationID; self.ended = nil
            clearIntent(); emptyJournal = true; status.text = "Enter a new recipient and amount. No previous payment will be retried."; render()
        }
        configure(localHistory, "Local authorization history", "history") { [weak self] in self?.showLocalHistory() }
        [review, sign, send, refreshQuote, verify, older, configureRPC, edit, discard, reload, endAuthorization, endUnverified, confirmEnd, startAnother, localHistory].forEach(stack.addArrangedSubview)
        NotificationCenter.default.addObserver(self, selector: #selector(backgrounded), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(foregrounded), name: UIApplication.didBecomeActiveNotification, object: nil)
        do { coordinator = try TOSQuantumPaymentCoordinator(); retirement = try TOSQuantumRetirementCoordinator() }
        catch { status.text = "Wallet storage is unavailable. Reload before preparing another payment." }
        render()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if reloadOnAppearance && !busy { reloadOnAppearance = false; loadJournal() }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A full-screen passcode presentation must not cancel its own action.
        if isBeingDismissed || navigationController?.isBeingDismissed == true || isMovingFromParent { invalidate() }
    }
    @objc private func close() {
        invalidate()
        if navigationController?.viewControllers.first === self { dismiss(animated: true) }
        else { navigationController?.popViewController(animated: true) }
    }
    @objc private func backgrounded() { invalidate(); reloadOnAppearance = true }
    @objc private func foregrounded() {
        guard reloadOnAppearance, isViewLoaded, view.window != nil, !busy else { return }
        reloadOnAppearance = false; loadJournal()
    }
    @objc private func acknowledgmentChanged() { render() }
    private func invalidate() {
        operation?.cancel(); operation = nil; requestID = UUID(); busy = false
        authenticated = false; quote = nil; prepared = nil; retirementReview = nil; emptyJournal = false; cursor = nil; render()
    }
    private func configure(_ button: UIButton, _ title: String, _ id: String, _ action: @escaping () -> Void) {
        var config = UIButton.Configuration.tinted(); config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12)
        button.configuration = config; button.accessibilityIdentifier = "quantum.payment." + id
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
    private func render() {
        let editable = !busy && emptyJournal && prepared == nil && pending == nil && ended == nil
        let fieldsEditable = editable && depositIntent == nil
        signingRole.isEnabled = editable
        if let pending { signingRole.selectedSegmentIndex = pending.role == .rescue ? 1 : 0 }
        recipient.isEnabled = fieldsEditable; amount.isEnabled = fieldsEditable; attachment.isEnabled = fieldsEditable
        attachment.isHidden = tokenItem == nil; attachmentTitle.isHidden = tokenItem == nil
        bounceRow.isHidden = tokenItem != nil
        comment.isEditable = fieldsEditable && tokenItem == nil; comment.isHidden = tokenItem != nil
        commentTitle.isHidden = tokenItem != nil; bounce.isEnabled = fieldsEditable && tokenItem == nil
        acknowledge.isEnabled = !busy && (editable || pending?.phase == .signed)
        review.isHidden = pending != nil || prepared != nil || ended != nil; review.isEnabled = editable
        sign.isHidden = prepared == nil || pending != nil; sign.isEnabled = !busy && wallet.isQuantumSelfPayAvailable
        send.isHidden = quote == nil; send.isEnabled = !busy && authenticated && wallet.isQuantumSelfPayAvailable && (!flaggedRecipient || acknowledge.isOn)
        refreshQuote.isHidden = recoveringRetirement || retirementReview != nil || pending?.phase != .signed || pending?.paymentIntent == nil
        refreshQuote.isEnabled = !busy && wallet.isQuantumSelfPayAvailable
        verify.isHidden = recoveringRetirement || pending?.signedBOC == nil || pending?.paymentIntent == nil; verify.isEnabled = !busy
        older.isHidden = cursor == nil; older.isEnabled = !busy
        configureRPC.isHidden = !outcomeUnavailable || recoveringRetirement || pending?.signedBOC == nil
        configureRPC.isEnabled = !busy
        edit.isHidden = prepared == nil || pending != nil; edit.isEnabled = !busy
        discard.isHidden = pending?.phase != .reserved; discard.isEnabled = !busy
        endAuthorization.isHidden = pending == nil || retirementReview != nil
        endUnverified.isHidden = pending == nil || retirementReview != nil
        endAuthorization.isEnabled = !busy; endUnverified.isEnabled = !busy
        confirmEnd.isHidden = retirementReview == nil; confirmEnd.isEnabled = !busy
        startAnother.isHidden = ended == nil; startAnother.isEnabled = !busy
        localHistory.isEnabled = !busy
        reload.isEnabled = !busy
        isModalInPresentation = busy
        if !wallet.isQuantumSelfPayAvailable && (prepared != nil || quote != nil) {
            status.text = "Payment sending is not available yet. Your reviewed payment has not been sent."
        }
    }
    private func run(_ message: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }; busy = true; status.text = message
        let id = UUID(); requestID = id; render()
        operation = Task { [weak self] in
            guard let self else { return }
            defer { if requestID == id { operation = nil; busy = false; render() } }
            do { try Task.checkCancellation(); try await work(); try Task.checkCancellation() }
            catch {
                record(error)
                guard requestID == id else { return }
                quote = nil; prepared = nil; retirementReview = nil; authenticated = false; emptyJournal = false
                if case TOSQuantumPreparedPayment.Error.expired = error {
                    status.text = "This payment review expired. Reload the saved payment to check its status before reviewing again."
                } else {
                    status.text = "Unable to complete this action. Any saved authorization is retained. Reload or verify its result."
                }
            }
        }
    }
    private func record(_ error: Swift.Error) {
        var info: [String: String] = ["type": String(reflecting: type(of: error)), "code": String((error as NSError).code)]
        if case TOSPQError.keychain(let status) = error { info["keychainStatus"] = String(status) }
        // Never log the request, signature, protected record, or secret material.
        Log.e("Quantum payment action failed", extraInfo: info)
    }
    private func show(_ intent: TOSQuantumPaymentIntent) {
        if let principal = intent.privacyDepositPrincipal {
            let attached = TOSQuantumHistoryRecord.formatNano(String(intent.amount)) ?? String(intent.amount)
            let poolFee = intent.amount - BigUInt(principal)
            let network: String
            if case .Quantum(let identity) = wallet.identity.kind {
                network = String(identity.wallet.initialAuthority.globalID)
            } else {
                network = "Unavailable"
            }
            details.text = "Network global ID: \(network)\nDeposit principal: \(principal) nanoTOS\nPool fee: \(poolFee) nanoTOS\nPrivacy pool: \(intent.recipient.toRaw())\nAttached value, including pool fee: \(attached)\nRoute: configured TOS node"
            return
        }
        if let token = intent.tokenTransfer {
            details.text = "Token master: \(token.master.toRaw())\nRecipient: \(token.recipient.toRaw())\nToken amount: \((try? TOSTokenAmount.format(token.units, decimals: token.decimals)) ?? String(token.units))\nRaw Token units: \(token.units)\nSender Token wallet: \(token.wallet.toRaw())\nAttached TOS: \(TOSQuantumHistoryRecord.formatNano(String(token.attachedTos)) ?? String(token.attachedTos))\nForwarded TOS: \(TOSQuantumHistoryRecord.formatNano(String(token.forwardTos)) ?? String(token.forwardTos))\nQuery ID: \(token.queryId)"
            return
        }
        details.text = "Recipient: \(intent.recipient.toRaw())\nAmount: \(TOSQuantumHistoryRecord.formatNano(String(intent.amount)) ?? String(intent.amount))\nReturn on rejection: \(intent.bounce ? "Yes" : "No")\nComment: \(intent.comment ?? "None")"
    }
    private func loadJournal() {
        outcomeUnavailable = false
        run("Loading saved payment…") { [self] in
            if coordinator == nil { coordinator = try TOSQuantumPaymentCoordinator() }
            if retirement == nil { retirement = try TOSQuantumRetirementCoordinator() }
            guard let retirement else { return }
            let state = try await retirement.inspect(wallet: wallet)
            try Task.checkCancellation()
            var value: TOSQuantumOutbox.Entry?
            ended = nil; recoveringRetirement = false; retirementReview = nil
            switch state {
            case .authorization(let entry, let recovering): value = entry; recoveringRetirement = recovering
            case .completed(let summary): ended = summary
            case .none:
                let history = try await retirement.localHistory(wallet: wallet)
                try Task.checkCancellation()
                // Local records only gate UI after a cancellation between durable
                // completion and its callback. They never mint release authority.
                if let latest = history.first(where: { $0.publication == .releaseCompleted }),
                   latest.authorization.operationID != acknowledgedHistory { ended = latest }
            }
            pending = value; emptyJournal = value == nil && ended == nil; prepared = nil; quote = nil; authenticated = false; cursor = nil
            if let value {
                if let intent = value.paymentIntent {
                    if let token = intent.tokenTransfer {
                        tokenItem = JettonItem(jettonInfo: JettonInfo(isTransferable: true, hasCustomPayload: false,
                            address: token.master, fractionDigits: token.decimals, name: "Token", symbol: nil,
                            verification: .none, imageURL: nil), walletAddress: token.wallet)
                        recipient.text = token.recipient.toRaw()
                        amount.text = try TOSTokenAmount.format(token.units, decimals: token.decimals)
                        if let text = TOSQuantumHistoryRecord.formatNano(String(token.attachedTos)) { attachment.text = String(text.dropLast(4)) }
                    } else {
                        tokenItem = nil; recipient.text = intent.recipient.toRaw()
                        if let formatted = TOSQuantumHistoryRecord.formatNano(String(intent.amount)) { amount.text = String(formatted.dropLast(4)) }
                    }
                    comment.text = intent.comment; bounce.isOn = intent.bounce; show(intent)
                }
                else { details.text = "A wallet authorization is already pending." }
                status.text = value.signedBOC == nil ? "Authorization saved before signing completed. It cannot be replaced automatically." : "Saved payment. Verify its result or re-estimate the same signed message."
                let deadline = try TOSQuantumRetirementCoordinator.originalDeadline(value)
                details.text = (details.text ?? "") + "\nOriginal authorization expires: \(Date(timeIntervalSince1970: TimeInterval(deadline)).formatted())\nEnding requires verified shard time strictly after this deadline, independently of the fee estimate."
                if recoveringRetirement { status.text = "Interrupted authorization retirement. Fresh verification is required to finish; no replacement can be signed." }
                if !recoveringRetirement, value.signedBOC != nil {
                    do {
                        let reader = try TOSQuantumPaymentOutcomeReader()
                        let page = try await reader.read(wallet: wallet, cursor: nil)
                        try Task.checkCancellation()
                        try applyOutcomePage(page, entry: value)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        record(error)
                        outcomeUnavailable = true
                        status.text = "Payment result could not be verified. The saved authorization remains unchanged; verify again when connected."
                    }
                }
            } else if let ended { showEnded(ended) }
            else { details.text = nil; status.text = "Enter the recipient and exact amount to review." }
        }
    }
    private func prepare() {
        view.endEditing(true)
        guard emptyJournal, pending == nil else { return }
        if let depositIntent {
            run("Verifying the wallet and privacy deposit…") { [self] in
                try await prepareIntent(depositIntent)
            }
            return
        }
        do {
            let text = (recipient.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let address = try Address.parse(text)
            if let friendly = try? FriendlyAddress(string: text) {
                guard !friendly.isTestOnly || wallet.network == .testnet else { throw TOSPQError.invalidInput }
                bounce.isOn = friendly.isBounceable
            }
            let amountText = (amount.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let value = try tokenItem.map { try TOSTokenAmount.parse(amountText, decimals: $0.jettonInfo.fractionDigits) }
                ?? TOSQuantumPaymentIntent.parseAmount(amountText)
            let attached = tokenItem == nil ? BigUInt(0) : try TOSQuantumPaymentIntent.parseAmount(attachment.text ?? "")
            let body = tokenItem == nil ? (comment.text ?? "") : ""
            let selectedBounce = bounce.isOn
            run("Verifying recipient, account and payment…") { [self] in
                guard try await validateRecipient(text, expected: address, body: body) else { return }
                let intent: TOSQuantumPaymentIntent
                if let tokenItem, case .Quantum(let identity) = wallet.identity.kind {
                    guard let tokenWallet = tokenItem.walletAddress else { throw TOSPQError.keyBinding }
                    let token = try TOSQuantumTokenTransferIntent(owner: identity.address, master: tokenItem.jettonInfo.address,
                        wallet: tokenWallet, recipient: address, units: value,
                        decimals: tokenItem.jettonInfo.fractionDigits, queryId: UInt64.random(in: .min ... .max), attachedTos: attached)
                    intent = TOSQuantumPaymentIntent(tokenTransfer: token)
                } else {
                    intent = try TOSQuantumPaymentIntent(recipient: address, amount: value, bounce: selectedBounce, comment: body)
                }
                try await prepareIntent(intent)
            }
        } catch {
            status.text = "Check the full address, positive amount and asset precision, attached TOS, required comment and recipient warning. Comments are limited to 4096 UTF-8 bytes."
        }
    }
    private func prepareIntent(_ intent: TOSQuantumPaymentIntent) async throws {
        let value: TOSQuantumPreparedPayment
        do {
            let role: TOSQuantumRole = signingRole.selectedSegmentIndex == 1 ? .rescue : .primary
            value = try await preparation.prepare(wallet: wallet, intent: intent, role: role)
        } catch TOSQuantumPreparedPayment.Error.unsupportedSimulator {
            status.text = "The installed proof SDK cannot estimate this wallet’s fee on the current protocol version."
            return
        } catch let error as TOSQuantumNetworkAdmissionError {
            status.text = error.localizedDescription
            return
        } catch TOSQuantumPreparedPayment.Error.insufficientValue {
            // Preparation is read-only: no signature or journal reservation
            // exists yet, so the user can safely correct the amount.
            status.text = "Insufficient TOS balance for this amount. Edit the amount or receive more TOS."
            return
        } catch TOSQuantumPreparedPayment.Error.insufficientTokenBalance {
            status.text = "Insufficient Token balance. Edit the amount or receive more Tokens."
            return
        }
        try Task.checkCancellation(); prepared = value; show(value.intent)
        details.text = (details.text ?? "") + "\nWallet deployment: \(value.requiresDeployment ? "Required, paid by this wallet" : "Already deployed")"
        status.text = "Review these details. Signing and estimating locally will not broadcast."
    }

    private func validateRecipient(_ text: String, expected: Address, body: String) async throws -> Bool {
        let resolved = try await recipientResolver.resolverTonRecipient(string: text, network: wallet.network)
        try Task.checkCancellation()
        guard resolved.recipientAddress.address == expected else { throw TOSPQError.keyBinding }
        if case .domain = resolved.recipientAddress { throw TOSPQError.keyBinding }
        if lastResolvedAddress != expected { acknowledge.isOn = false; lastResolvedAddress = expected }
        let originalMatches = initialRecipient?.recipientAddress.address == expected
        requiresComment = resolved.isMemoRequired || (originalMatches && initialRecipient?.isMemoRequired == true)
        flaggedRecipient = resolved.isScam || (originalMatches && initialRecipient?.isScam == true)
        commentTitle.text = requiresComment ? "Comment (required)" : "Comment (optional)"
        warningRow.isHidden = !flaggedRecipient
        if requiresComment && (body.isEmpty || tokenItem != nil) {
            status.text = "This recipient requires a comment. A saved signed message cannot be edited or replaced automatically."
            return false
        }
        if flaggedRecipient && !acknowledge.isOn {
            status.text = "Review and acknowledge the recipient warning before proceeding."
            return false
        }
        return true
    }
    private func authorize() {
        guard wallet.isQuantumSelfPayAvailable, let prepared, pending == nil, let coordinator else { return }
        run("Authenticate to sign and estimate locally…") { [self] in
            let approved = await authenticate(); try Task.checkCancellation()
            guard approved else { status.text = "Authentication cancelled. Nothing was signed or sent."; return }
            guard Date().timeIntervalSince1970 < Double(prepared.expiresAt) else {
                // Authentication can outlive the unsigned review. A concurrent
                // journal entry still takes precedence over editing this intent.
                let saved = try await coordinator.pending(wallet: wallet)
                try Task.checkCancellation()
                guard saved == nil else { throw TOSQuantumPreparedPayment.Error.expired }
                self.prepared = nil
                quote = nil
                authenticated = false
                details.text = nil
                emptyJournal = true
                status.text = "This payment review expired. Review the recipient and amount again before signing."
                return
            }
            authenticated = true
            let value = try await coordinator.authorizeAndEstimate(prepared)
            try Task.checkCancellation(); let saved = try await coordinator.pending(wallet: wallet)
            try Task.checkCancellation(); pending = saved; showQuote(value)
        }
    }
    private func showQuote(_ value: TOSQuantumPaymentQuote) {
        quote = value; show(value.intent)
        if value.intent.tokenTransfer != nil { details.text = (details.text ?? "") + "\nThe fee below covers sender wallet execution. Initial debit includes attached TOS; Token execution and refunds are separate." }
        details.text = (details.text ?? "") + "\nEstimated fee: \(TOSQuantumHistoryRecord.formatNano(String(value.estimatedFee)) ?? String(value.estimatedFee))\nEstimated total debit: \(TOSQuantumHistoryRecord.formatNano(String(value.estimatedDebit)) ?? String(value.estimatedDebit))\nEstimate expires: \(Date(timeIntervalSince1970: TimeInterval(value.expiresAt)).formatted())"
        status.text = "Not sent. Confirm this estimated fee to send the saved signed message. Fees are an estimate."
    }
    private func recoverEstimate() {
        guard wallet.isQuantumSelfPayAvailable, pending?.phase == .signed, let coordinator else { return }
        run("Checking the saved recipient…") { [self] in
            guard let intent = pending?.paymentIntent,
                  try await validateRecipient((intent.tokenTransfer?.recipient ?? intent.recipient).toRaw(), expected: intent.tokenTransfer?.recipient ?? intent.recipient, body: intent.comment ?? "") else { return }
            let approved = await authenticate(); try Task.checkCancellation()
            guard approved else { status.text = "Authentication cancelled. Saved authorization retained."; return }
            authenticated = true
            let value = try await coordinator.recoverAndEstimate(wallet: wallet)
            try Task.checkCancellation(); showQuote(value)
        }
    }
    private func submit() {
        guard wallet.isQuantumSelfPayAvailable, authenticated, !flaggedRecipient || acknowledge.isOn,
              let quote, let coordinator else { return }
        guard Int64(Date().timeIntervalSince1970) < Int64(quote.expiresAt) else {
            self.quote = nil; authenticated = false; status.text = "Estimate expired. Re-estimate the saved payment."; render(); return
        }
        run("Submitting the saved signed message…") { [self] in
            var submissionFailed = false
            do { try await coordinator.submit(quote) }
            catch {
                record(error)
                submissionFailed = true
            }
            // Both relay acceptance and a lost response can have durably advanced
            // the authorization. Never render a stale in-memory signed phase.
            try Task.checkCancellation(); self.quote = nil; authenticated = false
            pending = nil; emptyJournal = false
            let saved = try await coordinator.pending(wallet: wallet)
            try Task.checkCancellation(); pending = saved
            status.text = submissionFailed
                ? "Submission outcome is unknown. Verify the result before another payment."
                : "Submission outcome is unknown. Verify the result; relay acceptance is not payment confirmation."
        }
    }
    private func verifyResult(continuing: Bool) {
        let start = continuing ? cursor : nil
        run("Verifying the saved payment result…") { [self] in
            do {
                let reader = try TOSQuantumPaymentOutcomeReader()
                let page = try await reader.read(wallet: wallet, cursor: start)
                try Task.checkCancellation(); cursor = page.next
                guard let entry = pending, page.operationID == entry.id else { throw TOSPQError.keyBinding }
                try applyOutcomePage(page, entry: entry)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                record(error); try Task.checkCancellation()
                outcomeUnavailable = true
                status.text = "Payment result could not be verified. The saved authorization remains unchanged; configure the TOS node or retry when connected."
            }
        }
    }
    private func applyOutcomePage(_ page: TOSQuantumPaymentOutcomeReader.Page, entry: TOSQuantumOutbox.Entry) throws {
        guard page.operationID == entry.id else { throw TOSPQError.keyBinding }
        outcomeUnavailable = false
        cursor = page.next
        if let receipt = page.receipt {
            show(receipt.intent)
            let hash = receipt.transactionHash.map { String(format: "%02x", $0) }.joined()
            details.text = (details.text ?? "") + "\nTransaction: \(hash)\nLogical time: \(receipt.logicalTime)"
            if receipt.outcome == .senderSent, receipt.intent.privacyDepositPrincipal != nil {
                status.text = "Verified: this wallet sent the exact deposit request. Refresh the privacy balance to check pool credit. The authorization remains saved."
            } else {
                status.text = receipt.outcome == .senderSent ? "Verified: this wallet sent the exact request. Recipient credit is not verified here. The authorization remains saved." : "The exact request was included, but this transaction did not confirm the exact transfer. Authorization retained."
            }
        } else {
            status.text = page.authorizationExpired ? "Authorization expired according to verified chain time. Payment outcome is unverified; authorization retained." : "Payment outcome is unverified. Authorization retained."
        }
    }
    private func clearIntent() {
        recipient.text = nil; amount.text = nil; comment.text = nil; bounce.isOn = false
        acknowledge.isOn = false; flaggedRecipient = false; requiresComment = false
        warningRow.isHidden = true; commentTitle.text = "Comment (optional)"; lastResolvedAddress = nil
        prepared = nil; quote = nil; authenticated = false; cursor = nil; details.text = nil
    }
    private func showEnded(_ summary: TOSQuantumRetirementSummary) {
        pending = nil; retirementReview = nil; emptyJournal = false; clearIntent()
        details.text = "Local record: \(summary.authorization.operationID.uuidString)\nOriginal deadline: \(Date(timeIntervalSince1970: TimeInterval(summary.authorization.deadline)).formatted())\nThis saved record is not a fresh chain proof."
        status.text = summary.outcome == .expiredUnverified
            ? "Authorization ended after verified expiry. Payment outcome remains unverified. Start another payment explicitly if needed."
            : "Old authorization ended. The local record preserves the verified sender result observed then. Start another payment explicitly."
    }
    private func reviewEnd(unverified: Bool) {
        guard let pending, let retirement else { return }
        run("Verifying original authorization expiry…") { [self] in
            do {
                let value = try await retirement.review(wallet: wallet, operationID: pending.id,
                    mode: unverified ? .explicitlyUnverified : .verifySenderOutcome)
                try Task.checkCancellation(); retirementReview = value; quote = nil; prepared = nil; authenticated = false
                details.text = "Original authorization deadline: \(Date(timeIntervalSince1970: TimeInterval(value.deadline)).formatted())\nVerified shard time: \(Date(timeIntervalSince1970: TimeInterval(value.provenShardTime)).formatted())"
                switch value.outcome {
                case .expiredUnverified: status.text = "Authorization expired; payment outcome remains unverified. Ending it does not prove the payment was unpaid. Confirm to end the saved authorization."
                case .senderSent: status.text = "Verified: this wallet sent the exact request. Recipient credit is not verified here. Confirm to end the expired authorization."
                case .includedWithoutExactTransfer: status.text = "The exact request was included without confirming the exact transfer. Confirm to end the expired authorization."
                }
            } catch TOSQuantumExpiredAuthorization.Error.notExpired(let deadline, let shardTime) {
                try Task.checkCancellation()
                status.text = "Authorization is not expired according to verified shard time (\(shardTime)). It must be strictly after the original deadline (\(deadline)); fee estimate expiry does not release it."
            }
        }
    }
    private func completeEnd() {
        guard let retirementReview, let retirement else { return }
        run("Ending the verified old authorization…") { [self] in
            let summary = try await retirement.complete(retirementReview)
            try Task.checkCancellation(); ended = summary; showEnded(summary)
        }
    }
    private func showLocalHistory() {
        guard let retirement else { return }
        run("Loading local authorization history…") { [self] in
            let rows = try await retirement.localHistory(wallet: wallet)
            try Task.checkCancellation()
            let text = rows.map { row in
                let outcome: String
                switch row.outcome {
                case .expiredUnverified: outcome = "Expired; payment outcome unverified"
                case .senderSent: outcome = "Exact request sent by this wallet"
                case .includedWithoutExactTransfer: outcome = "Request included; exact transfer unconfirmed"
                }
                let state = row.publication == .releaseCompleted ? "Authorization ended" : "Ending incomplete"
                return "\(row.authorization.operationID.uuidString)\n\(state). \(outcome)."
            }.joined(separator: "\n\n")
            let alert = UIAlertController(title: "Local authorization records", message: "Saved local metadata, not fresh chain proof.\n" + (text.isEmpty ? "No records." : text), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Close", style: .cancel)); present(alert, animated: true)
        }
    }
    private func confirmDiscard() {
        guard let entry = pending, entry.phase == .reserved else { return }
        let alert = UIAlertController(title: "Discard unsigned request?", message: "Only a request that has never reached signing can be discarded.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Keep", style: .cancel))
        alert.addAction(UIAlertAction(title: "Discard", style: .destructive) { [weak self] _ in
            guard let self, let coordinator else { return }
            run("Discarding unsigned request…") { [self] in
                try await coordinator.cancelUnsigned(wallet: self.wallet, operationID: entry.id)
                try Task.checkCancellation(); self.pending = nil; self.prepared = nil; self.quote = nil; self.emptyJournal = true; self.details.text = nil
                self.status.text = "Unsigned request discarded. No signed authorization was released."
            }
        })
        present(alert, animated: true)
    }
}
