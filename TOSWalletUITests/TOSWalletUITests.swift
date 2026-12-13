import CoreImage
import CryptoKit
import UIKit
import Vision
import XCTest

final class TOSWalletUITests: XCTestCase {
    func testEncryptedBackupEntryCancelsPickerAndClearsPasswordOnBackground() {
        openRecoveryPhraseImport()
        let phraseWord = app.textFields["mnemonic.input.0"]
        XCTAssertTrue(phraseWord.waitForExistence(timeout: 5)); phraseWord.tap(); phraseWord.typeText("enhance")
        XCTAssertEqual(phraseWord.value as? String, "enhance")
        let entry = app.navigationBars.buttons["Backup file"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5)); entry.tap()
        let field = app.secureTextFields["quantum.backup.password"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let review = app.buttons["quantum.backup.review"]
        XCTAssertFalse(review.isEnabled)
        field.tap(); field.typeText("public UI backup password")
        let entered = field.value as? String ?? ""
        XCTAssertFalse(entered.isEmpty || entered == "Backup file password", "Typing must populate the secure field before testing cleanup")
        XCTAssertFalse(review.isEnabled, "A password without a selected file must not start inspection")
        field.typeText("\n")
        retainScreenshot(named: "Encrypted backup secure password form")
        app.buttons["quantum.backup.choose"].tap()
        let covered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !field.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [covered], timeout: 5), .completed)
        let documentService = XCUIApplication(bundleIdentifier: "com.apple.DocumentManagerUICore.Service")
        let cancelLabel = NSPredicate(format: "label IN %@", ["Cancel", "キャンセル", "取消", "閉じる", "Close"])
        let cancelQueries = [documentService.buttons.matching(cancelLabel), app.buttons.matching(cancelLabel)]
        func visiblePickerCancel() -> XCUIElement? {
            for query in cancelQueries {
                if let button = query.allElementsBoundByIndex.first(where: { $0.isHittable }) { return button }
            }
            return nil
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            visiblePickerCancel() != nil
        }, object: nil)
        let pickerReady = XCTWaiter.wait(for: [ready], timeout: 20)
        retainScreenshot(named: "System encrypted backup file picker")
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "Actual system screen with backup picker"; screen.lifetime = .keepAlways; add(screen)
        if pickerReady != .completed {
            let hierarchy = XCTAttachment(string: app.debugDescription + "\nDOCUMENT SERVICE\n" + documentService.debugDescription)
            hierarchy.name = "Backup picker accessibility hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertEqual(pickerReady, .completed)
        let pickerCancel = visiblePickerCancel()
        XCTAssertNotNil(pickerCancel); pickerCancel?.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue((field.value as? String ?? "").isEmpty || field.value as? String == "Backup file password")
        field.tap(); field.typeText("public UI backup password")
        let reentered = field.value as? String ?? ""
        XCTAssertFalse(reentered.isEmpty || reentered == "Backup file password", "Background cleanup must start with populated input")
        XCUIDevice.shared.press(.home); app.activate()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue((field.value as? String ?? "").isEmpty || field.value as? String == "Backup file password")
        XCTAssertFalse(review.isEnabled)
        retainScreenshot(named: "Encrypted backup form cleared after background")
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Enter recovery phrase"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(phraseWord.value as? String, "enhance", "Switching restore methods must clear the previous phrase")
    }
    private var app: XCUIApplication!
    private let fixtureMnemonic = "enhance depend evolve rotate creek total enable settle mammal margin round cube truck quote hold correct provide voyage north model sure off strategy pulse"

    override func setUpWithError() throws {
        continueAfterFailure = false
        let rpcURL = ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"] ?? "http://127.0.0.1:18645"
        let endpoint = try XCTUnwrap(URL(string: rpcURL), "The test RPC endpoint must be a URL")
        XCTAssertTrue(["http", "https"].contains(endpoint.scheme ?? ""), "The test RPC endpoint must use HTTP(S)")
        XCTAssertNotNil(endpoint.host, "The test RPC endpoint must have a host")
        if let port = endpoint.port {
            XCTAssertTrue((1...65535).contains(port), "The test RPC endpoint port must be valid")
        }
        if let expected = ProcessInfo.processInfo.environment["TOS_UI_EXPECTED_RPC_URL"] {
            XCTAssertTrue(rpcURL == expected, "The runner RPC endpoint must match the Make configuration")
        }
        let port = endpoint.port ?? (endpoint.scheme == "https" ? 443 : 80)
        print("UI test RPC endpoint: \(endpoint.scheme ?? "")://\(endpoint.host ?? ""):\(port)")
        if URL(string: rpcURL)?.port == 18645 {
            try setProxyMode("normal", resetCounts: true)
        }
        app = XCUIApplication()
        let environment = ProcessInfo.processInfo.environment
        let preservePrivacyWallet = (name.contains("testPrivacyPaymentCanBeSubmittedThroughTor")
            || name.contains("testPrivacyPaymentReviewCanBeCancelled")
            || name.contains("testPrivacyWithdrawal")
            || name.contains("testVerifiedPrivacyBalanceSurvivesProcessRestart")
            || name.contains("testPrivacyBalanceRpcFailureKeepsPlaceholder")
            || name.contains("testEncryptedPrivacyBackupReachesDocumentPicker")
            || name.contains("testRestoreEncryptedPrivacyBackupInFreshStore")
            || name.contains("testDepositFromOrdinaryWalletOnIsolatedChain")
            || name.contains("testSavedPrivacyDepositReceiptAfterRestart"))
            && environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1"
        let preserveRescueWallet = name.contains("testIsolatedV2RescuePaymentToCLIAccount")
            && environment["TOS_QUANTUM_APP_PAYMENT_CANDIDATE"] == "isolated-v2-rescue-id0-to-id42"
        let preservePaymentWallet = name.contains("testIsolatedV2FirstPaymentToCLIAccount")
            && environment["TOS_QUANTUM_APP_PAYMENT_CANDIDATE"] == "isolated-v2-id0-to-id42-existing"
        app.launchEnvironment["TOS_UI_TEST_RESET"] = (preservePrivacyWallet || preservePaymentWallet || preserveRescueWallet) ? "0" : "1"
        app.launchEnvironment["TOS_RPC_URL"] = rpcURL
        app.launchEnvironment["TOS_UI_TEST_SEND_RECIPIENT"] = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU"
        app.launchEnvironment["TOS_UI_TEST_SEND_COMMENT"] = "TOS automated transfer"
        app.launch()
    }

    func testR2InitialAccountScreenShowsPendingGatesOffline() throws {
        let quantum = app.buttons["onboarding.quantum"]
        XCTAssertTrue(quantum.waitForExistence(timeout: 15)); quantum.tap()
        XCTAssertTrue(app.buttons["quantum.import"].waitForExistence(timeout: 15))
        let pending = app.staticTexts["quantum.pending"]
        XCTAssertTrue(pending.exists)
        XCTAssertTrue(pending.label.contains("Network verification and recovery funding are pending"))
    }

    func testPQWalletsCreateDeploySignReconcileAndDeleteBothProfilesOnLocalTos() throws {
        importFixtureWalletToHome();openSettings()
        let row = app.descendants(matching: .any)["settings.PQWalletsItem"]
        if !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10));row.tap()
        XCTAssertTrue(app.buttons["pq.create"].waitForExistence(timeout: 15))
        let feeLabel = app.staticTexts["pq.fee.address"]
        XCTAssertTrue(feeLabel.waitForExistence(timeout: 10))
        let feeAddress = feeLabel.label
        XCTAssertNotNil(feeAddress.range(of: "^0:[a-fA-F0-9]{64}$", options: .regularExpression))
        print("PUBLIC_PQ_UI_FEE_ADDRESS=" + feeAddress)
        _ = try localnetTransfer(address: feeAddress, amount: 150)
        func action(_ id: String) {
            let control = app.buttons[id]
            for _ in 0..<3 { if control.isHittable { break };app.swipeDown() }
            for _ in 0..<8 { if control.isHittable { break };app.swipeUp() }
            XCTAssertTrue(control.waitForExistence(timeout: 10));control.tap()
        }
        func form(_ values: [String]) {
            for (index, value) in values.enumerated() {
                let field = app.textFields["pq.input.\(index)"];XCTAssertTrue(field.waitForExistence(timeout: 10));field.tap();field.typeText(value)
            }
            app.alerts.buttons["Continue"].tap()
        }
        func pin() { XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 20));enterPasscode("1234") }
        func confirm(_ title: String) { let alert = app.alerts[title];XCTAssertTrue(alert.waitForExistence(timeout: 30));alert.buttons["Confirm"].tap() }
        for (index, profile) in ["ML-DSA-44", "Falcon-512 padded"].enumerated() {
            action("pq.create");app.alerts.buttons[profile].tap();form(["PQ UI QA \(index + 1)"]);pin()
            let record = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pq.wallet.' AND label BEGINSWITH %@", "PQ UI QA \(index + 1)")).firstMatch
            XCTAssertTrue(record.waitForExistence(timeout: 30))
            let match = try XCTUnwrap(record.label.range(of: "0:[a-fA-F0-9]{64}", options: .regularExpression))
            let address = String(record.label[match])
            record.tap();action("pq.deploy");form(["5", "20"]);confirm("Confirm deployment");confirm("Review network fees");pin()
            XCTAssertTrue(waitForBalance(address: address, timeout: 60) { $0 >= 19_900_000_000 })
            action("pq.history")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'deployed'")).firstMatch.waitForExistence(timeout: 20))
            let recipient = "0:" + String(repeating: index == 0 ? "7a" : "7b", count: 32)
            let before = try rpcBalance(address: recipient)
            action("pq.send");form([recipient, "0.01", "PUBLIC PQ UI \(index + 1)", "2"]);confirm("Confirm PQ transfer");pin();confirm("Review network fees");pin()
            XCTAssertTrue(waitForBalance(address: recipient, timeout: 60) { $0 > before })
            let senderRows = try legacyRawTransactions(address: address).filter { row in
                (row["out_msgs"] as? [[String: Any]])?.contains { message in
                    message["value"] as? String == "10000000" && message["bounced"] as? Bool == false
                } == true
            }
            XCTAssertEqual(senderRows.count, 1)
            let senderID = try XCTUnwrap(try XCTUnwrap(senderRows.first)["transaction_id"] as? [String: Any])
            let lt = try XCTUnwrap(senderID["lt"] as? String)
            let hash = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(senderID["hash"] as? String)))
            let eventID = lt + ":" + hash.map { String(format: "%02x", $0) }.joined()
            let recipientFee = try assertLegacyRecipientReceipt(sender: address, recipient: recipient, eventID: eventID, amount: 10_000_000)
            XCTAssertTrue(waitForBalance(address: recipient, timeout: 30) { $0 == before + 10_000_000 - recipientFee })
            action("pq.history")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'delivered'")).firstMatch.waitForExistence(timeout: 30))
            action("pq.delete");confirm("Delete PQ UI QA \(index + 1)?");pin()
            XCTAssertTrue(app.buttons["pq.create"].waitForExistence(timeout: 20))
            XCTAssertFalse(record.exists)
        }
        retainScreenshot(named: "PQ local-chain flow completed for both profiles")
    }

    func testOnboardingExposesCoreWalletEntryPoints() {
        XCTAssertTrue(app.staticTexts["TOS Wallet"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Create New Wallet"].exists)
        XCTAssertTrue(app.buttons["Import Existing Wallet"].exists)
        XCTAssertTrue(app.links["Terms of Use"].exists)

        let tosGalaxy = app.images["onboarding.tosGalaxy"]
        XCTAssertTrue(tosGalaxy.exists)
        XCTAssertLessThanOrEqual(tosGalaxy.frame.width, 136)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(tosGalaxy.frame))
        assertReachableControlsAreAccessible()
    }

    func testV1OnboardingLayoutAndContrastAcrossAppearanceAndTextSizes() {
        let configurations = [
            ("Light", "UICTContentSizeCategoryXS"),
            ("Light", "UICTContentSizeCategoryAccessibilityXXXL"),
            ("Dark", "UICTContentSizeCategoryXS"),
            ("Dark", "UICTContentSizeCategoryAccessibilityXXXL"),
        ]
        for (appearance, contentSize) in configurations {
            launchOnboarding(appearance: appearance, contentSize: contentSize)
            XCTAssertTrue(app.staticTexts["TOS Wallet"].waitForExistence(timeout: 15))
            assertVisibleElementsFitWindow()
            let galaxy = app.images["onboarding.tosGalaxy"]
            XCTAssertTrue(galaxy.exists)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(galaxy.frame), "The whole galaxy must remain in the viewport")
            XCTAssertGreaterThanOrEqual(galaxy.frame.width, 44)
            XCTAssertLessThanOrEqual(galaxy.frame.width, 136)
            let statusBar = app.statusBars.firstMatch
            if statusBar.exists {
                XCTAssertFalse(galaxy.frame.intersects(statusBar.frame), "The galaxy must not overlap the status bar")
            }
            let screenshot = app.screenshot().image
            assertScreenshotHasReadableContrast(screenshot)
            assertOnboardingAppearance(screenshot, appearance: appearance)
            let configureNode = app.buttons["onboarding.configureNode"]
            XCTAssertTrue(configureNode.exists)
            XCTAssertTrue(configureNode.isHittable)
            XCTAssertGreaterThanOrEqual(configureNode.frame.height, 44)
            XCTAssertEqual(configureNode.label, "Configure TOS Node")
            assertVisibleNodeTitle(configureNode.screenshot().image)
            retainScreenshot(named: "Onboarding \(appearance) \(contentSize)")
        }
    }

    func testUnavailableNodeCreationCanConfigureAndRetryWithoutLosingRecovery() {
        app.terminate()
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:9"
        app.launch()
        XCTAssertTrue(app.buttons["onboarding.configureNode"].waitForExistence(timeout: 15))
        openCreatePasscode()
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.descendants(matching: .any)["Later"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["Later"].tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 5))
        let walletName = app.textFields["Wallet Name"]
        XCTAssertTrue(walletName.exists)
        let nameBeforeFailure = walletName.value as? String
        XCTAssertNotNil(nameBeforeFailure)
        app.buttons["wallet.customize.continue"].tap()
        let failure = app.alerts["Wallet creation failed"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        failure.buttons["Configure TOS Node"].tap()
        let field = app.textFields["settings.rpc.endpoint"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"] ?? "http://127.0.0.1:18645")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].exists)
        XCTAssertEqual(walletName.value as? String, nameBeforeFailure)
        let retry = app.buttons["wallet.customize.continue"]
        XCTAssertTrue(waitForEnabled(retry, expected: true))
        retry.tap()
        assertNativeWalletHome()
        XCTAssertTrue(waitForAnyProxyCount(greaterThan: 0))
    }

    func testQuantumNetworkConfigurationValidatesAndPersistsBeforeCreation() {
        func openProfile() {
            let configure = app.buttons["onboarding.configureNode"]
            XCTAssertTrue(configure.waitForExistence(timeout: 15)); configure.tap()
            let quantum = app.alerts["RPC Node"].buttons["settings.rpc.quantumNetwork"].firstMatch
            XCTAssertTrue(quantum.waitForExistence(timeout: 5)); quantum.tap()
            XCTAssertTrue(app.alerts["Trusted Quantum Network"].waitForExistence(timeout: 5))
        }
        openProfile()
        // The editor now starts with the valid official mainnet preset.
        // Supply an explicitly invalid ID to exercise validation rejection.
        replaceNetworkField(in: app.textFields["Network ID"], with: "invalid")
        app.alerts["Trusted Quantum Network"].buttons["Save"].tap()
        XCTAssertTrue(app.alerts["Invalid Network Configuration"].waitForExistence(timeout: 5))
        app.alerts["Invalid Network Configuration"].buttons["OK"].tap()
        openProfile()
        // Public synthetic hashes exercise local provisioning only; no chain is
        // contacted and no verified network capability is fabricated here.
        let root = String(repeating: "42", count: 32), file = String(repeating: "24", count: 32)
        for (name, value) in [("Network ID", "-1"), ("Genesis root hash", root), ("Genesis file hash", file)] {
            let field = app.textFields[name]
            XCTAssertTrue(field.exists)
            replaceNetworkField(in: field, with: value)
        }
        app.alerts["Trusted Quantum Network"].buttons["Save"].tap()
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        openProfile()
        XCTAssertEqual(app.textFields["Network ID"].value as? String, "-1")
        XCTAssertEqual(app.textFields["Genesis root hash"].value as? String, root)
        XCTAssertEqual(app.textFields["Genesis file hash"].value as? String, file)
        retainScreenshot(named: "Quantum network configuration")
        app.alerts["Trusted Quantum Network"].buttons["Cancel"].tap()
    }

    /// Uses a locally generated anchor supplied to Make, never an RPC-discovered trust root.
    func testQuantumAppSignsDeploysAndVerifiesPaymentOnIsolatedChain() throws {
        try quantumAppPaymentJourney()
    }

    func testQuantumFullColdRecoveryPaymentJourney() throws {
        let restored = try quantumColdRecoveryJourney()
        let dismiss = app.buttons["Dismiss"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5)); dismiss.tap()
        assertNativeWalletHome()
        try quantumAppPaymentJourney(restoredIdentity: XCTUnwrap(restored["identity_cell_hash"] as? String),
            recipient: "0:9a21d887e406a578e80aab023d334e197bac02afefc48ed7c83ad8ce092736bf")
    }

    func testQuantumActiveWalletColdRecoveryPaymentJourney() throws {
        let restored = try quantumColdRecoveryJourney(payBeforeUninstall: true)
        let dismiss = app.buttons["Dismiss"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5)); dismiss.tap()
        assertNativeWalletHome()
        try quantumAppPaymentJourney(restoredIdentity: XCTUnwrap(restored["identity_cell_hash"] as? String),
            recipient: "0:9a21d887e406a578e80aab023d334e197bac02afefc48ed7c83ad8ce092736bf",
            alreadyDeployed: true)
    }

    func testQuantumHomeSendRejectsInsufficientFundsAndCancelsFeeWithoutBroadcast() throws {
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        func control(_ route: String) throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + route)))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let timeout: TimeInterval = route.hasSuffix("/fund") ? 75 : 10
            request.timeoutInterval = timeout
            return try XCTUnwrap(JSONSerialization.jsonObject(with: synchronousData(
                request: request, description: "home send public fixture", timeout: timeout)) as? [String: Any])
        }
        func tap(_ id: String) {
            let button = app.buttons["quantum.payment." + id]
            for _ in 0..<6 {
                if button.isHittable { break }
                app.scrollViews["quantum.payment.form"].swipeUp()
            }
            XCTAssertTrue(button.waitForExistence(timeout: 10)); XCTAssertTrue(button.isHittable); button.tap()
        }
        func assertNoBroadcast() throws {
            XCTAssertEqual((try control("/__quantum_payment/status")["events"] as? [[String: Any]])?.count, 0)
        }
        func enabled(_ element: XCUIElement) -> Bool {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                element.exists && element.isEnabled
            }, object: element)
            return XCTWaiter.wait(for: [ready], timeout: 60) == .completed
        }
        let original = try control("/__quantum_balance/snapshot")
        let address = try XCTUnwrap(original["address"] as? String)
        XCTAssertEqual(try rpcBalance(address: address), 0)
        app.descendants(matching: .any)["Send"].tap()
        let recipient = app.textFields["quantum.payment.recipient"]
        let amount = app.textFields["quantum.payment.amount"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 10))
        XCTAssertTrue(enabled(recipient))
        recipient.tap(); recipient.typeText("invalid-address")
        amount.tap(); amount.typeText("1.000000001")
        tap("review")
        let status = app.staticTexts["quantum.payment.status"]
        XCTAssertTrue(status.label.hasPrefix("Check the full address"))
        XCTAssertFalse(app.buttons["quantum.payment.sign"].exists)
        try assertNoBroadcast()

        let target = "0:8cd34918c9b179b3f22da35bf741c9713f2b19642871e03f777280db2594bbd0"
        replaceText(in: recipient, with: target)
        tap("review")
        let insufficient = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            status.exists && status.label.hasPrefix("Insufficient TOS balance")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [insufficient], timeout: 30), .completed,
                       "An unfunded Quantum wallet must explain the balance error: " + status.label)
        XCTAssertTrue(recipient.isEnabled); XCTAssertTrue(amount.isEnabled)
        XCTAssertFalse(app.buttons["quantum.payment.sign"].exists)
        XCTAssertEqual(try control("/__quantum_payment/pending")["has_signed_boc"] as? Bool, false)
        try assertNoBroadcast()

        let funding = try control("/__quantum_balance/fund")
        XCTAssertEqual(funding["address"] as? String, address)
        let funded = try rpcBalance(address: address)
        XCTAssertEqual(funded, 10_000_000_000)
        tap("review")
        let sign = app.buttons["quantum.payment.sign"]
        XCTAssertTrue(enabled(sign))
        let details = app.staticTexts["quantum.payment.details"]
        XCTAssertTrue(details.label.contains(target)); XCTAssertTrue(details.label.contains("1.000000001 TOS"))
        tap("sign")
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10)); enterPasscode("1234")
        XCTAssertTrue(enabled(app.buttons["quantum.payment.send"]))
        let signed = try control("/__quantum_payment/pending")
        XCTAssertEqual(signed["phase"] as? String, "signed")
        XCTAssertEqual(signed["fee_confirmed"] as? Bool, false)
        let operation = try XCTUnwrap(signed["operation_id"] as? String)
        let boc = try XCTUnwrap(signed["signed_boc_sha256"] as? String)
        try assertNoBroadcast()
        app.navigationBars.buttons.firstMatch.tap()
        assertNativeWalletHome()
        app.descendants(matching: .any)["Send"].tap()
        XCTAssertTrue(app.buttons["quantum.payment.estimate"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["quantum.payment.send"].exists)
        let retained = try control("/__quantum_payment/pending")
        XCTAssertEqual(retained["operation_id"] as? String, operation)
        XCTAssertEqual(retained["signed_boc_sha256"] as? String, boc)
        XCTAssertEqual(retained["fee_confirmed"] as? Bool, false)
        XCTAssertEqual(try rpcBalance(address: address), funded)
        try assertNoBroadcast()
        retainScreenshot(named: "Quantum home Send retains unconfirmed fee without broadcasting")
    }

    func testIsolatedV2FirstPaymentToCLIAccount() throws {
        try isolatedV2Payment(rescue: false)
    }

    func testIsolatedV2RescuePaymentToCLIAccount() throws {
        try isolatedV2Payment(rescue: true)
    }

    private func isolatedV2Payment(rescue: Bool) throws {
        let env = ProcessInfo.processInfo.environment
        let reuse = env["TOS_QUANTUM_APP_PAYMENT_CANDIDATE"] == "isolated-v2-id0-to-id42-existing"
        let authorized = rescue
            ? env["TOS_QUANTUM_APP_PAYMENT_CANDIDATE"] == "isolated-v2-rescue-id0-to-id42"
            : reuse || env["TOS_QUANTUM_APP_PAYMENT_CANDIDATE"] == "isolated-v2-id0-to-id42-once"
        guard authorized,
              env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18092",
              env["TOS_QUANTUM_GLOBAL_ID"] == "42",
              env["TOS_QUANTUM_ROOT_HASH"] == "737fd9a52d69f81250a1845edbb9a962faaa7559ef512366487ddb87fcb79c09",
              env["TOS_QUANTUM_FILE_HASH"] == "d2556bf39a639cee864c1a20ec3689f9e0e1838758400ef7b347711fa7fa7835" else {
            throw XCTSkip("Requires the reserved isolated V2 first-deployment payment")
        }
        let sender = "0:ceaa897adfa9658c29c8bd3e9d08dc9edde78a8d1bc74a72c3440a4c34f73627"
        let recipient = "0:fed6dfea7b0dc9891ce32bdb1abc4cdf2e8a6054a1bd81f1b8623f6d03ebc7ce"
        let phrase = "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall"
        if reuse || rescue {
            assertNativeWalletHome()
            app.descendants(matching: .any)["Receive"].tap()
            let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            let encoded = address.label.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let bytes = try XCTUnwrap(Data(base64Encoded: encoded))
            XCTAssertEqual(bytes.count, 36)
            XCTAssertEqual(bytes[1], 0)
            XCTAssertEqual("0:" + bytes[2..<34].map { String(format: "%02x", $0) }.joined(), sender)
            app.terminate()
            app.launch()
            assertNativeWalletHome()
        } else {
            openVersionedAccountRecovery(phrase, suite: "ML-DSA-87 (V2)")
            confirmQuantumRestoreAccount(expectedAddress: sender)
            completeImportedWalletToHome()
        }

        let coin = app.collectionViews["wallet.balance.list"].cells.containing(.staticText, identifier: "TOS").firstMatch
        XCTAssertTrue(coin.waitForExistence(timeout: 20))
        coin.tap()
        let payment = app.buttons["quantum.history.payment"]
        XCTAssertTrue(payment.waitForExistence(timeout: 20))
        payment.tap()

        func tapAction(_ id: String) {
            let button = app.buttons["quantum.payment." + id]
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 90), .completed, app.staticTexts["quantum.payment.status"].label)
            for _ in 0..<6 where !button.isHittable { app.scrollViews["quantum.payment.form"].swipeUp() }
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        let details = app.staticTexts["quantum.payment.details"]
        let status = app.staticTexts["quantum.payment.status"]
        if rescue {
            XCTAssertEqual(try rpcBalance(address: sender, endpoint: env["TOS_UI_RPC_URL"]), 3_994_187_221)
            XCTAssertEqual(try rpcBalance(address: recipient, endpoint: env["TOS_UI_RPC_URL"]), 1_000_000_000)
            tapAction("verify")
            let prior = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Transaction: 31b8391967a451a36f47f610c4c2e3f11d3afae7c4a18ad1fbda460c6a8dfe20"), object: details)
            XCTAssertEqual(XCTWaiter.wait(for: [prior], timeout: 60), .completed)
            XCTAssertTrue(status.label.hasPrefix("Verified: this wallet sent"))
            tapAction("end")
            let expired = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Confirm to end the expired authorization"), object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [expired], timeout: 60), .completed)
            tapAction("confirmEnd")
            tapAction("startAnother")
            let role = app.segmentedControls["quantum.payment.role"].buttons["RESCUE"]
            for _ in 0..<8 where !role.isHittable { app.scrollViews["quantum.payment.form"].swipeDown() }
            XCTAssertTrue(role.isHittable)
            role.tap()
            XCTAssertTrue(role.isSelected)
        }
        let transferAmount = rescue ? "0.1" : "1"
        let address = app.textFields["quantum.payment.recipient"]
        XCTAssertTrue(address.waitForExistence(timeout: 15))
        address.tap()
        address.typeText(recipient)
        let amount = app.textFields["quantum.payment.amount"]
        amount.tap()
        amount.typeText(transferAmount)
        tapAction("review")
        let deployment = rescue ? "Wallet deployment: Already deployed" : "Wallet deployment: Required"
        let firstDeployment = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", deployment), object: details)
        XCTAssertEqual(XCTWaiter.wait(for: [firstDeployment], timeout: 90), .completed)
        XCTAssertTrue(details.label.components(separatedBy: .newlines).contains("Amount: " + transferAmount + " TOS"))
        XCTAssertTrue(details.label.contains(recipient))
        XCTAssertTrue(details.label.contains("Return on rejection: No"))
        tapAction("sign")
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        let fee = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Estimated total debit:"), object: details)
        XCTAssertEqual(XCTWaiter.wait(for: [fee], timeout: 90), .completed)
        retainScreenshot(named: "Isolated V2 signed fee review")
        tapAction("send")
        for _ in 0..<8 {
            tapAction("verify")
            let included = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Verified: this wallet sent"), object: status)
            if XCTWaiter.wait(for: [included], timeout: 8) == .completed { break }
        }
        XCTAssertTrue(status.label.hasPrefix("Verified: this wallet sent"), status.label)
        XCTAssertTrue(details.label.contains("Transaction:"))
        let receipt = XCTAttachment(string: details.label)
        receipt.name = "Isolated V2 authenticated payment receipt"
        receipt.lifetime = .keepAlways
        add(receipt)
    }

    private func quantumAppPaymentJourney(restoredIdentity: String? = nil,
        recipient: String = "0:8cd34918c9b179b3f22da35bf741c9713f2b19642871e03f777280db2594bbd0",
        alreadyDeployed: Bool = false) throws {
        let environment = ProcessInfo.processInfo.environment
        let fields = [("Network ID", "TOS_QUANTUM_GLOBAL_ID"), ("Genesis root hash", "TOS_QUANTUM_ROOT_HASH"),
                      ("Genesis file hash", "TOS_QUANTUM_FILE_HASH")]
        guard environment["TOS_QUANTUM_APP_PAYMENT_CANDIDATE"] == "1",
              fields.allSatisfy({ !(environment[$0.1] ?? "").isEmpty }) else {
            throw XCTSkip("Requires an isolated chain and unpublished local availability candidate; protected custody must remain unchanged")
        }
        func control(_ action: String) throws -> [String: String] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_balance/" + action)))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // The isolated faucet waits up to 65 seconds for actual inclusion.
            // Keep ordinary controls short; funding needs its bounded RPC budget.
            let timeout: TimeInterval = action == "fund" ? 75 : 10
            request.timeoutInterval = timeout
            return try XCTUnwrap(JSONSerialization.jsonObject(with: synchronousData(request: request,
                description: "isolated App payment fixture", timeout: timeout)) as? [String: String])
        }
        func paymentControl(_ action: String) throws -> [String: Any] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_payment/" + action)))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: synchronousData(request: request,
                description: "isolated public payment journal")) as? [String: Any])
        }
        func enabled(_ element: XCUIElement, timeout: TimeInterval = 60) -> Bool {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.exists && element.isEnabled }, object: element)
            let result = XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
            if !result {
                let diagnostic = XCTAttachment(string: app.debugDescription); diagnostic.lifetime = .keepAlways; add(diagnostic)
                retainScreenshot(named: "Quantum payment action did not become available")
            }
            return result
        }
        func tapPayment(_ id: String) {
            let button = app.buttons["quantum.payment." + id]
            for _ in 0..<6 {
                if button.isHittable { break }
                app.scrollViews["quantum.payment.form"].swipeUp()
            }
            XCTAssertTrue(button.waitForExistence(timeout: 10)); XCTAssertTrue(button.isHittable); button.tap()
        }
        func openSavedPayment() {
            let coin = app.collectionViews["wallet.balance.list"].cells.containing(.staticText, identifier: "TOS").firstMatch
            XCTAssertTrue(coin.waitForExistence(timeout: 15)); coin.tap()
            let saved = app.buttons["quantum.history.payment"]
            XCTAssertTrue(saved.waitForExistence(timeout: 15)); saved.tap()
            XCTAssertTrue(app.textFields["quantum.payment.recipient"].waitForExistence(timeout: 10))
        }
        if restoredIdentity == nil {
            try configureLiveQuantumTestNetwork()
            createQuantumWalletWithConfirmedBackupToHome()
        }
        let original = try control("snapshot")
        if let restoredIdentity { XCTAssertEqual(original["identity_cell_hash"], restoredIdentity) }
        let initialEvents = try XCTUnwrap(paymentControl("status")["events"] as? [[String: Any]])
        let recipientBefore = try rpcBalance(address: recipient)
        if !alreadyDeployed {
            let funding = try control("fund")
            XCTAssertEqual(funding["address"], original["address"])
        }
        print("PUBLIC_APP_PAYMENT_SENDER=" + (try XCTUnwrap(original["address"])))
        print("PUBLIC_APP_PAYMENT_ID=" + (try XCTUnwrap(original["id"])))
        if restoredIdentity != nil && !alreadyDeployed {
            let list = app.collectionViews["wallet.balance.list"]
            let tenTOS = app.staticTexts.matching(NSPredicate(format: "label MATCHES[c] %@", "10([.,]0+)?\\s*TOS")).firstMatch
            for _ in 0..<5 { pullToRefresh(list); if tenTOS.waitForExistence(timeout: 8) { break } }
            XCTAssertTrue(tenTOS.exists)
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Verified ")).firstMatch.exists)
            app.buttons["History"].tap()
            let table = app.tables["quantum.history.records"]
            XCTAssertTrue(table.waitForExistence(timeout: 10))
            let row = table.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "quantum.history.record.")).firstMatch
            for _ in 0..<5 {
                if row.waitForExistence(timeout: 8) { break }
                let refresh = app.buttons["quantum.history.newest"]
                if waitForEnabled(refresh, expected: true) { refresh.tap() }
            }
            XCTAssertTrue(row.staticTexts["Incoming transfer"].exists)
            XCTAssertTrue(row.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "10 TOS")).firstMatch.exists)
            XCTAssertTrue(row.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Included")).firstMatch.exists)
            app.buttons["Wallet"].tap()
        }
        openSavedPayment()
        let recipientField = app.textFields["quantum.payment.recipient"]
        XCTAssertTrue(enabled(recipientField))
        recipientField.tap(); recipientField.typeText(recipient)
        let amount = app.textFields["quantum.payment.amount"]
        amount.tap(); amount.typeText("1.000000001")
        let comment = app.textViews["quantum.payment.comment"]
        comment.tap(); comment.typeText("App protected payment")
        tapPayment("review")
        let sign = app.buttons["quantum.payment.sign"]
        XCTAssertTrue(enabled(sign), "The isolated local availability candidate must enable the actual product action")
        let details = app.staticTexts["quantum.payment.details"]
        XCTAssertTrue(details.label.contains(recipient))
        XCTAssertTrue(details.label.contains("1.000000001 TOS"))
        XCTAssertTrue(details.label.contains(alreadyDeployed ? "Wallet deployment: Already deployed" : "Wallet deployment: Required"))
        retainScreenshot(named: "Quantum actual App unsigned review")
        tapPayment("sign")
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        let send = app.buttons["quantum.payment.send"]
        XCTAssertTrue(enabled(send), "Protected Keychain signing and native estimation must complete without a replacement signer")
        XCTAssertTrue(details.label.contains("Estimated fee:"))
        XCTAssertTrue(details.label.contains("Estimated total debit:"))
        retainScreenshot(named: "Quantum actual App signed fee confirmation")
        let beforeSubmit = try paymentControl("pending")
        XCTAssertEqual(beforeSubmit["phase"] as? String, "signed")
        let originalBOC = try XCTUnwrap(beforeSubmit["signed_boc_sha256"] as? String)
        let originalOperation = try XCTUnwrap(beforeSubmit["operation_id"] as? String)
        _ = try paymentControl("accept-delay-error")
        tapPayment("send")
        var returned = false
        let deadline = Date().addingTimeInterval(30)
        repeat {
            let relay = try paymentControl("status")
            if (relay["events"] as? [[String: Any]])?.contains(where: {
                $0["operation_id"] as? String == originalOperation &&
                $0["bytes_sha256"] as? String == originalBOC && $0["upstream_returned"] as? Bool == true
            }) == true { returned = true; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        XCTAssertTrue(returned, "The proxy must actually forward the exact App message before backgrounding")
        let submitted = try paymentControl("pending")
        XCTAssertEqual(submitted["operation_id"] as? String, originalOperation)
        XCTAssertEqual(submitted["signed_boc_sha256"] as? String, originalBOC)
        XCTAssertEqual(submitted["phase"] as? String, "submitting")
        XCTAssertEqual(submitted["fee_confirmed"] as? Bool, true)
        XCUIDevice.shared.press(.home)
        app.activate()
        let verify = app.buttons["quantum.payment.verify"]
        XCTAssertTrue(enabled(verify))
        for _ in 0..<6 {
            tapPayment("verify")
            _ = enabled(verify)
            if app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent") { break }
        }
        XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent"))
        XCTAssertTrue(details.label.contains(recipient)); XCTAssertTrue(details.label.contains("1.000000001 TOS"))
        XCTAssertTrue(details.label.contains("Transaction:"))
        let receipt = XCTAttachment(string: details.label); receipt.name = "public-app-sender-receipt"; receipt.lifetime = .keepAlways; add(receipt)
        retainScreenshot(named: "Quantum actual App authenticated sender result")
        XCTAssertTrue(waitForBalance(address: recipient, timeout: 30) { $0 > recipientBefore })
        let recipientPaid = try rpcBalance(address: recipient)
        XCTAssertLessThanOrEqual(recipientPaid - recipientBefore, 1_000_000_001)
        app.terminate(); app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"; app.launch()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 2) { enterPasscode("1234") }
        assertNativeWalletHome(); openSavedPayment()
        XCTAssertTrue(enabled(app.buttons["quantum.payment.verify"]))
        XCTAssertFalse(app.buttons["quantum.payment.send"].exists)
        XCTAssertFalse(app.buttons["quantum.payment.estimate"].exists, "Unknown submission must not be silently re-estimated as an unbroadcast signature")
        tapPayment("verify")
        _ = enabled(app.buttons["quantum.payment.verify"])
        XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent"))
        XCTAssertEqual(try control("snapshot"), original)
        let retained = try paymentControl("pending")
        XCTAssertEqual(retained["operation_id"] as? String, originalOperation)
        XCTAssertEqual(retained["signed_boc_sha256"] as? String, originalBOC)
        XCTAssertEqual(retained["fee_confirmed"] as? Bool, true)
        _ = try paymentControl("normal")
        XCTAssertEqual(try rpcBalance(address: recipient), recipientPaid)
        XCTAssertEqual(try control("snapshot"), original)
        let submissions = try paymentControl("status")
        XCTAssertEqual((submissions["events"] as? [[String: Any]])?.count, initialEvents.count + 1)
        let evidence = XCTAttachment(string: "recipient=\(recipient) before=\(recipientBefore) paid=\(recipientPaid) operation=\(originalOperation) boc_sha256=\(originalBOC)")
        evidence.name = "public-full-journey-payment-and-recipient"; evidence.lifetime = .keepAlways; add(evidence)
        retainScreenshot(named: "Quantum actual App payment retained after relaunch")
        if environment["TOS_QUANTUM_RETIREMENT_LIVE"] == "1" {
            // This is a separate B acceptance extension. It is not part of the
            // previously recorded first-payment result and must run on a fresh
            // isolated candidate with the original protected custody unchanged.
            tapPayment("end")
            XCTAssertTrue(enabled(app.buttons["quantum.payment.end"]))
            XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Authorization is not expired"),
                          "Must actually test the original-deadline guard before expiry")
            XCTAssertFalse(app.buttons["quantum.payment.confirmEnd"].exists)
            XCTAssertEqual(try paymentControl("pending")["signed_boc_sha256"] as? String, originalBOC)
            let expiryWait = Date().addingTimeInterval(160)
            while !app.buttons["quantum.payment.confirmEnd"].exists && Date() < expiryWait {
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                tapPayment("end")
                let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let confirmation = self.app.buttons["quantum.payment.confirmEnd"]
                    let retry = self.app.buttons["quantum.payment.end"]
                    return (confirmation.exists && confirmation.isEnabled) || (retry.exists && retry.isEnabled)
                }, object: app)
                XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 60), .completed)
            }
            XCTAssertTrue(app.buttons["quantum.payment.confirmEnd"].exists)
            XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent"))
            XCTAssertTrue(details.label.contains("Original authorization deadline:"))
            retainScreenshot(named: "Quantum expired original authorization review")
            tapPayment("confirmEnd")
            XCTAssertTrue(enabled(app.buttons["quantum.payment.startAnother"]))
            XCTAssertFalse(recipientField.isEnabled)
            app.terminate(); app.launch(); assertNativeWalletHome(); openSavedPayment()
            XCTAssertTrue(enabled(app.buttons["quantum.payment.startAnother"]))
            XCTAssertEqual(recipientField.value as? String, "Full recipient address")
            XCTAssertFalse(recipientField.isEnabled)
            XCTAssertFalse(app.buttons["quantum.payment.sign"].exists)
            XCTAssertFalse(app.buttons["quantum.payment.send"].exists)
            retainScreenshot(named: "Quantum ended authorization remains gated after relaunch")
            tapPayment("history")
            XCTAssertTrue(app.alerts["Local authorization records"].waitForExistence(timeout: 5))
            app.alerts["Local authorization records"].buttons["Close"].tap()
            tapPayment("startAnother")
            XCTAssertTrue(enabled(recipientField))
            recipientField.tap(); recipientField.typeText(recipient)
            amount.tap(); amount.typeText("0.200000002")
            comment.tap(); comment.typeText("App second explicit payment")
            tapPayment("review"); XCTAssertTrue(enabled(sign))
            XCTAssertTrue(details.label.contains("Wallet deployment: Already deployed"))
            tapPayment("sign")
            XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10)); enterPasscode("1234")
            XCTAssertTrue(enabled(send))
            let second = try paymentControl("pending")
            XCTAssertNotEqual(second["operation_id"] as? String, originalOperation)
            XCTAssertNotEqual(second["signed_boc_sha256"] as? String, originalBOC)
            tapPayment("send"); XCTAssertTrue(enabled(verify))
            for _ in 0..<8 {
                tapPayment("verify"); XCTAssertTrue(enabled(verify))
                if app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent") { break }
            }
            XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent"))
            XCTAssertTrue(details.label.contains("0.200000002 TOS"))
            let secondReceipt = XCTAttachment(string: details.label)
            secondReceipt.name = "public-app-second-sender-receipt"; secondReceipt.lifetime = .keepAlways; add(secondReceipt)
            XCTAssertEqual(try control("snapshot"), original)
            retainScreenshot(named: "Quantum explicit second protected payment verified")
        }
    }

    func testPrivacyPaymentFixtureExportsFundingDescriptor() throws {
        guard let fixture = ProcessInfo.processInfo.environment["TOS_PRIVACY_PAYMENT_FIXTURE"] else {
            throw XCTSkip("Requires the isolated privacy payment fixture")
        }
        app.terminate()
        app.launchEnvironment["TOS_PRIVACY_PAYMENT_FIXTURE"] = fixture
        app.launch()
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        let enter = app.buttons["wallet.enterPrivacy"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15))
        enter.tap()
        let receive = app.buttons["privacy.wallet.receive"]
        XCTAssertTrue(receive.waitForExistence(timeout: 15))
        receive.tap()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        let descriptor = app.textViews["privacy.wallet.descriptor"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (descriptor.value as? String)?.utf8.count == 3432
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed)
        let encoded = try XCTUnwrap(descriptor.value as? String)
        let bytes = try XCTUnwrap(Data(base64Encoded: encoded))
        XCTAssertEqual(bytes.count, 2573)
        let copy = app.buttons["privacy.wallet.descriptor.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        // Verify the simulator clipboard from the host to avoid cross-app paste authorization.
        let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.data")
        attachment.name = "isolated-privacy-funding-descriptor"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPrivacyPaymentReviewCanBeCancelled() throws {
        try privacyPayment(confirm: false)
    }

    func testPrivacyPaymentCanBeSubmittedThroughTor() throws {
        guard ProcessInfo.processInfo.environment["TOS_PRIVACY_UI_SUBMIT"] == "1" else {
            throw XCTSkip("Requires the funded isolated privacy payment chain")
        }
        try privacyPayment(confirm: true)
    }

    func testPrivacyPaymentStopsWhenTorIsUnavailable() throws {
        guard ProcessInfo.processInfo.environment["TOS_PRIVACY_UI_TOR_UNAVAILABLE"] == "1" else {
            throw XCTSkip("Requires an isolated fixture with a closed Tor SOCKS port")
        }
        try privacyPayment(confirm: false, torUnavailable: true)
    }

    func testPrivacyWithdrawalReviewCanBeCancelled() throws {
        try privacyPayment(confirm: false, withdrawal: true)
    }

    func testPrivacyWithdrawalCanBeSubmittedThroughTor() throws {
        guard ProcessInfo.processInfo.environment["TOS_PRIVACY_UI_SUBMIT"] == "1",
              ProcessInfo.processInfo.environment["TOS_PRIVACY_UI_EXPECTED_BALANCE"] != nil else {
            throw XCTSkip("Requires a funded isolated withdrawal wallet and expected final balance")
        }
        try privacyPayment(confirm: true, withdrawal: true)
    }

    func testPrivacyWithdrawalStopsWhenTorIsUnavailable() throws {
        guard ProcessInfo.processInfo.environment["TOS_PRIVACY_UI_TOR_UNAVAILABLE"] == "1" else {
            throw XCTSkip("Requires a closed isolated Tor SOCKS port")
        }
        try privacyPayment(confirm: false, torUnavailable: true, withdrawal: true)
    }

    private func privacyPayment(confirm: Bool, torUnavailable: Bool = false, withdrawal: Bool = false) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let fixture = environment["TOS_PRIVACY_PAYMENT_FIXTURE"],
              let recipient = environment["TOS_PRIVACY_TEST_RECIPIENT"],
              (withdrawal ? [66, 48].contains(recipient.utf8.count) : recipient.utf8.count == 3432) else {
            throw XCTSkip("Requires the isolated privacy payment fixture and recipient")
        }
        let launchEnvironment = [
            "TOS_PRIVACY_PAYMENT_FIXTURE": fixture,
            "TOS_PRIVACY_TEST_RECIPIENT": recipient
        ]
        if environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1" {
            app.terminate()
            app.launchEnvironment.merge(launchEnvironment) { _, new in new }
            app.launch()
        } else if confirm {
            guard let phrase = environment["TOS_PRIVACY_UI_FUNDED_PHRASE"],
                  phrase.split(separator: " ").count == 24 else {
                throw XCTSkip("Requires a funded public 24-word TOS fixture")
            }
            launchRecoveryPhraseImport(phrase: phrase, configureQuantumNetwork: true,
                                       additionalEnvironment: launchEnvironment)
            app.descendants(matching: .any)["mnemonic.continue"].tap()
            let format = app.alerts["Recovery Phrase Format"]
            if format.waitForExistence(timeout: 1) {
                format.buttons["Restore Quantum Wallet"].tap()
            } else {
                let quantum = app.alerts["Restore TOS Wallet"].buttons["Quantum Wallet"]
                guard quantum.waitForExistence(timeout: 5) else {
                    XCTFail("Funded fixture did not reach Quantum wallet recovery")
                    return
                }
                quantum.tap()
            }
            let network = app.alerts["Confirm Recovery Network"]
            XCTAssertTrue(network.waitForExistence(timeout: 10))
            network.buttons["ML-DSA-44 (V1)"].tap()
            confirmQuantumRestoreAccount()
            completeImportedWalletToHome()
        } else {
            app.terminate()
            app.launchEnvironment.merge(launchEnvironment) { _, new in new }
            app.launch()
            try configureLiveQuantumTestNetwork()
            createQuantumWalletWithConfirmedBackupToHome()
        }
        let enter = app.buttons["wallet.enterPrivacy"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15)); enter.tap()
        let backgroundRecovery = environment["TOS_PRIVACY_UI_LOST_RESPONSE"] == "background"
        let balanceLabel = app.staticTexts["privacy.wallet.balance"]
        var balanceBeforeBackgroundPayment: Decimal?
        if backgroundRecovery {
            app.buttons["privacy.wallet.refresh"].tap()
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
            let observed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label ENDSWITH %@", " TOS"),
                object: balanceLabel)
            XCTAssertEqual(XCTWaiter.wait(for: [observed], timeout: 45), .completed)
            balanceBeforeBackgroundPayment = try XCTUnwrap(Decimal(string: String(balanceLabel.label.dropLast(4)),
                locale: Locale(identifier: "en_US_POSIX")))
        }
        let recipientField = app.textFields["privacy.wallet.recipient"]
        let amount = app.textFields["privacy.wallet.send.amount"]
        XCTAssertTrue(recipientField.waitForExistence(timeout: 15))
        XCTAssertEqual(recipientField.value as? String, recipient)
        let insufficient = confirm && environment["TOS_PRIVACY_UI_INSUFFICIENT"] == "1"
        let paymentAmount = withdrawal ? "1000000000" : (insufficient ? "799999998" : "100000000")
        amount.tap(); amount.typeText(paymentAmount)
        XCTAssertEqual(amount.value as? String, paymentAmount)
        let done = app.toolbars.buttons.firstMatch
        if done.exists && done.isHittable {
            done.tap()
        } else {
            app.scrollViews.firstMatch.swipeUp()
        }
        let send = app.buttons[withdrawal ? "privacy.wallet.withdraw" : "privacy.wallet.send"]
        if !send.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(send.isEnabled); send.tap()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        if torUnavailable {
            let status = app.staticTexts["privacy.wallet.status"]
            let failed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", "Unable to prepare the Tor relay quote."),
                object: status
            )
            XCTAssertEqual(XCTWaiter.wait(for: [failed], timeout: 240), .completed, status.label)
            XCTAssertFalse(app.alerts[withdrawal ? "Confirm Tor withdrawal" : "Confirm private payment"].exists)
            if withdrawal {
                let expectedBalance = try XCTUnwrap(environment["TOS_PRIVACY_UI_EXPECTED_BALANCE"]) + " TOS"
                let refresh = app.buttons["privacy.wallet.refresh"]
                if !refresh.isHittable { app.scrollViews.firstMatch.swipeDown() }
                refresh.tap()
                if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
                let unchanged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expectedBalance), object: balanceLabel)
                XCTAssertEqual(XCTWaiter.wait(for: [unchanged], timeout: 90), .completed, status.label)
            }
            return
        }
        let review = app.alerts[withdrawal ? "Confirm Tor withdrawal" : "Confirm private payment"]
        let quoteStatus = app.staticTexts["privacy.wallet.status"]
        let quoteReadyOrFailed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                review.exists || (quoteStatus.exists && quoteStatus.label == "Unable to prepare the Tor relay quote.")
            },
            object: nil
        )
        let quoteResult = XCTWaiter.wait(for: [quoteReadyOrFailed], timeout: 240)
        guard quoteResult == .completed, review.exists else {
            XCTFail(quoteStatus.exists ? quoteStatus.label : "No Tor relay quote or status appeared.")
            return
        }
        let direction: String
        if withdrawal {
            direction = "Privacy pool → ordinary address\nNetwork ID \(try XCTUnwrap(environment["TOS_QUANTUM_GLOBAL_ID"]))\n"
        } else { direction = "" }
        let text = direction + "Amount \(paymentAmount) nanoTOS\nRelay fee 1 nanoTOS\nRoute Tor\nRecipient " +
            (withdrawal ? recipient : String(recipient.prefix(20)) + "…" + String(recipient.suffix(20)))
        if withdrawal {
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: fixture))) as? [String: Any])
            let poolFee = try XCTUnwrap(fields["expected_pool_fee"] as? String)
            XCTAssertEqual(UInt64(poolFee).map(String.init), poolFee)
            let expected = text + "\nPool fee \(poolFee) nanoTOS\nThe recipient and withdrawal amount are public on chain. Tor hides your connection address from the relay; it does not make the payout untraceable."
            let observed = review.staticTexts.allElementsBoundByIndex.map { $0.label }
            XCTAssertTrue(observed.contains(expected),
                          "Expected \(String(reflecting: expected)); observed \(observed.map { String(reflecting: $0) })")
        } else { XCTAssertTrue(review.staticTexts[text].exists) }
        review.buttons[confirm ? "Confirm" : "Cancel"].tap()
        XCTAssertFalse(review.exists)
        if insufficient {
            let status = app.staticTexts["privacy.wallet.status"]
            let rejected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@",
                "Payment status is uncertain. Check the existing payment before trying again."), object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [rejected], timeout: 120), .completed, status.label)
            return
        }
        if confirm {
            let status = app.staticTexts["privacy.wallet.status"]
            let lostResponse = ["1", "background"].contains(environment["TOS_PRIVACY_UI_LOST_RESPONSE"] ?? "")
            let expected = lostResponse
                ? "Payment status is uncertain. Check the existing payment before trying again."
                : "Relay responded. Verify payment confirmation against the chain."
            let responded = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected), object: status
            )
            XCTAssertEqual(XCTWaiter.wait(for: [responded], timeout: 240), .completed, status.label)
            if withdrawal && !lostResponse {
                let refresh = app.buttons["privacy.wallet.refresh"]
                if !refresh.isHittable { app.scrollViews.firstMatch.swipeDown() }
                refresh.tap()
                if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
                let expectedBalance = try XCTUnwrap(environment["TOS_PRIVACY_UI_EXPECTED_BALANCE"]) + " TOS"
                let verified = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expectedBalance), object: balanceLabel)
                XCTAssertEqual(XCTWaiter.wait(for: [verified], timeout: 90), .completed, status.label)
            }
            if lostResponse || withdrawal {
                if backgroundRecovery {
                    XCUIDevice.shared.press(.home)
                    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10)
                        || app.state == .runningBackgroundSuspended)
                    app.activate()
                    XCTAssertTrue(status.waitForExistence(timeout: 15))
                } else {
                    app.terminate()
                    app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
                    app.launch()
                    if withdrawal && app.staticTexts["Enter passcode"].waitForExistence(timeout: 5) { enterPasscode("1234") }
                    XCTAssertTrue(enter.waitForExistence(timeout: 15))
                    enter.tap()
                }
                let retry = app.buttons["privacy.wallet.send.retry"]
                if !retry.isHittable { app.scrollViews.firstMatch.swipeUp() }
                XCTAssertTrue(retry.waitForExistence(timeout: 15))
                retry.tap()
                if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
                let recovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label IN %@", [
                    "No unresolved private payment. Refresh to verify your balance.",
                    "Relay responded. Refresh to verify payment confirmation against the chain."
                ]), object: status)
                XCTAssertEqual(XCTWaiter.wait(for: [recovered], timeout: 90), .completed, status.label)
                let refresh = app.buttons["privacy.wallet.refresh"]
                if !refresh.isHittable { app.scrollViews.firstMatch.swipeDown() }
                refresh.tap()
                if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
                let expectedBalance: String
                if withdrawal {
                    expectedBalance = try XCTUnwrap(environment["TOS_PRIVACY_UI_EXPECTED_BALANCE"]) + " TOS"
                } else {
                    expectedBalance = balanceBeforeBackgroundPayment.map {
                        NSDecimalNumber(decimal: $0 - Decimal(100_000_001) / Decimal(1_000_000_000)).stringValue + " TOS"
                    } ?? "0.799999998 TOS"
                }
                let verified = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expectedBalance),
                    object: balanceLabel)
                XCTAssertEqual(XCTWaiter.wait(for: [verified], timeout: 45), .completed, status.label)
            }
        }
    }

    func testDepositFromOrdinaryWalletOnIsolatedChain() throws {
        let environment = ProcessInfo.processInfo.environment
        let mode = environment["TOS_PRIVACY_UI_SUBMIT_DEPOSIT"]
        guard environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1",
              mode == "1" || mode == "drop-response",
              let fixture = environment["TOS_PRIVACY_PAYMENT_FIXTURE"],
              let expected = environment["TOS_PRIVACY_UI_EXPECTED_BALANCE"],
              let before = Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")), before > 0 else {
            throw XCTSkip("Requires an isolated wallet funded with both ordinary and privacy TOS")
        }
        app.terminate()
        app.launchEnvironment["TOS_PRIVACY_PAYMENT_FIXTURE"] = fixture
        if mode == "drop-response" {
            app.launchArguments += ["-network.tos.wallet.rpcEndpoint", "http://127.0.0.1:20658/jsonRPC"]
        }
        app.launch()
        func press(_ identifier: String) throws {
            let button = app.buttons[identifier]
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"),
                                                  object: button)
            guard XCTWaiter.wait(for: [ready], timeout: 120) == .completed else {
                throw NSError(domain: "PrivacyDepositUITest", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Required action unavailable: " + identifier])
            }
            for _ in 0..<4 where !button.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(button.isHittable, identifier)
            button.tap()
        }
        func unlockIfNeeded() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        }
        func verifyBalance(_ expected: String) {
            let balance = app.staticTexts["privacy.wallet.balance"]
            let match = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected + " TOS"), object: balance
            )
            XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 90), .completed, balance.label)
        }
        try press("wallet.enterPrivacy")
        try press("privacy.wallet.refresh")
        unlockIfNeeded()
        verifyBalance(expected)
        let amount = app.textFields["privacy.wallet.deposit.amount"]
        for _ in 0..<4 where !amount.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(amount.exists)
        amount.tap(); amount.typeText("1000000000")
        let done = app.buttons["privacy.wallet.deposit.keyboard.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        try press("privacy.wallet.deposit")
        unlockIfNeeded()
        let startAnother = app.buttons["quantum.payment.startAnother"]
        if startAnother.waitForExistence(timeout: 3) { try press("quantum.payment.startAnother") }
        try press("quantum.payment.review")
        let details = app.staticTexts["quantum.payment.details"]
        let reviewed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Deposit principal: 1000000000 nanoTOS"),
            object: details
        )
        XCTAssertEqual(XCTWaiter.wait(for: [reviewed], timeout: 120), .completed)
        try press("quantum.payment.sign")
        unlockIfNeeded()
        let quoted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Estimated total debit:"),
                                               object: details)
        XCTAssertEqual(XCTWaiter.wait(for: [quoted], timeout: 120), .completed)
        try press("quantum.payment.send")
        let status = app.staticTexts["quantum.payment.status"]
        let sent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Submission outcome is unknown."),
                                             object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [sent], timeout: 90), .completed, status.label)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-network.tos.wallet.rpcEndpoint" || $0 == "http://127.0.0.1:20658/jsonRPC" }
        app.launch()
        try press("wallet.enterPrivacy")
        try press("privacy.wallet.refresh")
        unlockIfNeeded()
        verifyBalance(NSDecimalNumber(decimal: before + 1).stringValue)
    }

    func testSavedPrivacyDepositReceiptAfterRestart() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1",
              environment["TOS_UI_RPC_URL"] == "http://127.0.0.1:20655/jsonRPC" else {
            throw XCTSkip("Requires the isolated wallet with an already submitted deposit")
        }
        app.terminate()
        app.launch()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        let coin = app.collectionViews["wallet.balance.list"].cells.containing(.staticText, identifier: "TOS").firstMatch
        XCTAssertTrue(coin.waitForExistence(timeout: 15))
        coin.tap()
        let saved = app.buttons["quantum.history.payment"]
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        saved.tap()
        let verify = app.buttons["quantum.payment.verify"]
        XCTAssertTrue(waitForEnabled(verify, expected: true))
        for _ in 0..<4 where !verify.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(verify.isHittable)
        verify.tap()
        let status = app.staticTexts["quantum.payment.status"]
        let verified = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "Verified: this wallet sent the exact deposit request."),
            object: status
        )
        XCTAssertEqual(XCTWaiter.wait(for: [verified], timeout: 60), .completed, status.label)
        let details = app.staticTexts["quantum.payment.details"].label
        XCTAssertTrue(details.contains("Deposit principal: 1000000000 nanoTOS"))
        XCTAssertTrue(details.contains("Transaction:"))
        if environment["TOS_PRIVACY_UI_SUBMIT_DEPOSIT"] == "retire-confirmed" {
            let end = app.buttons["quantum.payment.end"]
            XCTAssertTrue(waitForEnabled(end, expected: true))
            for _ in 0..<4 where !end.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(end.isHittable)
            end.tap()
            let confirm = app.buttons["quantum.payment.confirmEnd"]
            guard waitForEnabled(confirm, expected: true),
                  status.label.contains("Confirm to end the expired authorization.") else {
                XCTFail("The original deposit must be verified and expired before ending it: " + status.label)
                return
            }
            for _ in 0..<4 where !confirm.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(confirm.isHittable)
            confirm.tap()
            let ended = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label BEGINSWITH %@", "Old authorization ended."), object: status
            )
            XCTAssertEqual(XCTWaiter.wait(for: [ended], timeout: 30), .completed, status.label)
        }
    }

    func testEncryptedPrivacyBackupReachesDocumentPicker() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1",
              let fixture = environment["TOS_PRIVACY_PAYMENT_FIXTURE"],
              environment["TOS_UI_RPC_URL"] == "http://127.0.0.1:20655/jsonRPC" else {
            throw XCTSkip("Requires the existing isolated privacy wallet")
        }
        app.terminate()
        app.launchEnvironment["TOS_PRIVACY_PAYMENT_FIXTURE"] = fixture
        app.launch()
        let enter = app.buttons["wallet.enterPrivacy"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15))
        enter.tap()
        let export = app.buttons["privacy.wallet.backup.export"]
        XCTAssertTrue(waitForEnabled(export, expected: true))
        for _ in 0..<5 where !export.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(export.isHittable)
        export.tap()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "保存"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 60))
        save.tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label == %@", "Encrypted privacy backup saved."
        ), object: app.staticTexts["privacy.wallet.status"])
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 30), .completed)
    }

    func testRestoreEncryptedPrivacyBackupInFreshStore() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1",
              environment["TOS_PRIVACY_UI_RESTORE_BACKUP"] == "1",
              let fixture = environment["TOS_PRIVACY_PAYMENT_FIXTURE"],
              environment["TOS_UI_RPC_URL"] == "http://127.0.0.1:20655/jsonRPC" else {
            throw XCTSkip("Requires the isolated wallet with its privacy store moved aside")
        }
        app.terminate()
        app.launchEnvironment["TOS_PRIVACY_PAYMENT_FIXTURE"] = fixture
        app.launch()
        let enter = app.buttons["wallet.enterPrivacy"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15))
        enter.tap()
        func press(_ id: String) {
            let button = app.buttons[id]
            XCTAssertTrue(waitForEnabled(button, expected: true))
            for _ in 0..<5 where !button.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        func unlock() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        }
        press("privacy.wallet.pending")
        unlock()
        let empty = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label == %@", "No pending private payment."
        ), object: app.staticTexts["privacy.wallet.status"])
        guard XCTWaiter.wait(for: [empty], timeout: 90) == .completed else {
            XCTFail("The fresh store must have no pending payment before restore")
            return
        }
        press("privacy.wallet.backup.restore")
        let backup = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "tos-privacy-backup")
        ).firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout: 30))
        backup.tap()
        unlock()
        let balance = app.staticTexts["privacy.wallet.balance"]
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "2.999999999 TOS"),
                                                 object: balance)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 90), .completed, balance.label)
        press("privacy.wallet.pending")
        unlock()
        let pending = XCTNSPredicateExpectation(predicate: NSPredicate(
            format: "label == %@", "The pool accepted this private payment."
        ), object: app.staticTexts["privacy.wallet.status"])
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 90), .completed)
    }

    func testVerifiedPrivacyBalanceSurvivesProcessRestart() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1",
              let fixture = environment["TOS_PRIVACY_PAYMENT_FIXTURE"],
              let expected = environment["TOS_PRIVACY_UI_EXPECTED_BALANCE"],
              let value = Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")), value > 0 else {
            throw XCTSkip("Requires the funded isolated simulator wallet and an expected TOS balance")
        }
        app.terminate()
        app.launchEnvironment["TOS_PRIVACY_PAYMENT_FIXTURE"] = fixture
        for _ in 0..<2 {
            app.launch()
            let enter = app.buttons["wallet.enterPrivacy"]
            XCTAssertTrue(enter.waitForExistence(timeout: 15))
            enter.tap()
            let balance = app.staticTexts["privacy.wallet.balance"]
            XCTAssertEqual(balance.label, "—")
            let refresh = app.buttons["privacy.wallet.refresh"]
            XCTAssertTrue(refresh.waitForExistence(timeout: 15))
            refresh.tap()
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
            let observed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected + " TOS"), object: balance
            )
            XCTAssertEqual(XCTWaiter.wait(for: [observed], timeout: 90), .completed, balance.label)
            app.terminate()
        }
    }

    func testPrivacyBalanceRpcFailureKeepsPlaceholder() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TOS_PRIVACY_UI_USE_EXISTING_WALLET"] == "1",
              let fixture = environment["TOS_PRIVACY_PAYMENT_FIXTURE"],
              environment["TOS_UI_RPC_URL"] == "http://127.0.0.1:20657/jsonRPC" else {
            throw XCTSkip("Requires the isolated simulator wallet and balance fault endpoint")
        }
        app.terminate()
        app.launchEnvironment["TOS_PRIVACY_PAYMENT_FIXTURE"] = fixture
        app.launchArguments += ["-network.tos.wallet.rpcEndpoint", "http://127.0.0.1:20657/jsonRPC"]
        app.launch()
        let enter = app.buttons["wallet.enterPrivacy"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15))
        enter.tap()
        let balance = app.staticTexts["privacy.wallet.balance"]
        XCTAssertEqual(balance.label, "—")
        app.buttons["privacy.wallet.refresh"].tap()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 10) { enterPasscode("1234") }
        let status = app.staticTexts["privacy.wallet.status"]
        let loading = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Loading privacy wallet…"),
                                                object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [loading], timeout: 5), .completed, status.label)
        XCTAssertEqual(balance.label, "—")
        let failure = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Unable to verify your private balance. Refresh to try again."),
                                                object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [failure], timeout: 60), .completed, status.label)
        XCTAssertEqual(balance.label, "—")
    }

    /// Run only on a dedicated disposable QA simulator: setUp resets its data.
    func testPrivacyWalletIndependentUnconfiguredMode() throws {
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        let enter = app.buttons["wallet.enterPrivacy"]
        XCTAssertTrue(enter.waitForExistence(timeout: 15)); enter.tap()
        let status = app.staticTexts["privacy.wallet.status"]
        let unconfigured = "No trusted privacy pool is configured for this wallet's network."
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", unconfigured), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        XCTAssertEqual(app.staticTexts["privacy.wallet.balance"].label, "—")
        XCTAssertFalse(app.buttons["privacy.wallet.refresh"].isEnabled)
        for title in ["Receive privately", "Send privately", "Deposit TOS", "Withdraw TOS"] {
            XCTAssertTrue(app.buttons[title].exists); XCTAssertFalse(app.buttons[title].isEnabled)
        }
        XCTAssertFalse(app.staticTexts["Enter passcode"].exists)
        retainScreenshot(named: "Independent privacy mode without approved pool")
        XCUIDevice.shared.press(.home); app.activate()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:
            NSPredicate(format: "label == %@", unconfigured), object: status)], timeout: 10), .completed)
        XCTAssertFalse(app.staticTexts["Enter passcode"].exists)
        app.buttons["Ordinary wallet"].tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 10))
    }

    func testQuantumCreationOnLiveNetworkPersistsOriginalAddressAcrossRelaunch() throws {
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        app.descendants(matching: .any)["Receive"].tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let originalAddress = address.label
        print("PUBLIC_QUANTUM_CREATED_ADDRESS=" + originalAddress)
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        // New installations leave the optional app lock disabled. This checks
        // public wallet identity persistence; protected custody is tested in the host.
        assertNativeWalletHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts[originalAddress].waitForExistence(timeout: 10))
        retainScreenshot(named: "Quantum address retained after relaunch")
    }

    func testRecoveryControlsGateUndeployedWalletBeforeSigning() throws {
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome(suite: "ML-DSA-65 (V3)")
        openSettings()
        let entry = app.staticTexts["Recovery controls"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        for action in ["required", "lock", "ready"] {
            app.buttons["quantum.controls." + action].tap()
            let status = app.staticTexts["quantum.controls.status"]
            if !status.isHittable { app.scrollViews.firstMatch.swipeUp() }
            let unavailable = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", "Recovery control unavailable. Recovery controls require an active wallet contract."),
                object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [unavailable], timeout: 60), .completed, action)
            XCTAssertFalse(app.staticTexts["Enter passcode"].exists)
            XCTAssertFalse(app.buttons["quantum.controls.sign"].exists)
            XCTAssertFalse(app.buttons["quantum.controls.confirm"].exists)
        }
        let original = app.buttons["quantum.controls.original"]
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        original.tap()
        let choice = app.alerts["Recover original wallet keys"]
        XCTAssertTrue(choice.buttons["Keep payments RESCUE-only"].exists)
        XCTAssertTrue(choice.buttons["Enable PRIMARY payments"].exists)
        choice.buttons["Cancel"].tap()
    }

    func testQuantumV3MnemonicRestoreRetainsCreatedAddress() throws {
        try assertVersionedMnemonicRoundTrip(suite: "ML-DSA-65 (V3)")
    }

    func testQuantumV2MnemonicRestoreRetainsCreatedAddress() throws {
        try assertVersionedMnemonicRoundTrip(suite: "ML-DSA-87 (V2)")
    }

    private func assertVersionedMnemonicRoundTrip(suite: String) throws {
        try configureLiveQuantumTestNetwork()
        let phrase = createQuantumWalletWithConfirmedBackupToHome(suite: suite)
        app.descendants(matching: .any)["Receive"].tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let originalAddress = address.label
        restoreQuantumMnemonicToReceive(phrase, suite: suite)
        XCTAssertTrue(app.staticTexts[originalAddress].waitForExistence(timeout: 10))
    }

    func testOfficialMnemonicRestoresThreeDistinctFixtureAddresses() throws {
        guard ProcessInfo.processInfo.environment["TOS_QUANTUM_GLOBAL_ID"] == "42" else {
            throw XCTSkip("Requires the isolated global-ID-42 network with the official 0x42 namespace")
        }
        // Public tosctl restore vectors. All three wallets use the same phrase.
        let phrase = "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall"
        let cases: [(suite: String, mode: String?, customID: String?, hash: String)] = [
            ("ML-DSA-44 (V1)", nil, nil, "5376c8465ebe31309687e72a7f8e3abdd5e1092ae9943dabd920c233da08f449"),
            ("ML-DSA-65 (V3)", nil, nil, "df60764f12b2cc96b276f7bda0781eba5e09cba83f372d6535c8f05e42eddb27"),
            ("ML-DSA-87 (V2)", nil, nil, "ceaa897adfa9658c29c8bd3e9d08dc9edde78a8d1bc74a72c3440a4c34f73627"),
            ("ML-DSA-65 (V3)", "CLI · 42", nil, "97d87e72d7ff5f0f66df1141eea0d611f4f42af6745cd3af82bcfdeebc84b532"),
            ("ML-DSA-87 (V2)", "Custom", "4294967295", "63ed34695f8e72580910f7a7fbde645d2ec70ee0061853e5eaf621049c4547b7"),
            ("ML-DSA-44 (V1)", "Unknown", nil, "e9596aa001bb4a9f4f42b3cb480bcfef21c96e1f0f0bc2d29e6ce3177f35aa28"),
        ]
        for (suite, mode, customID, hash) in cases {
            restoreQuantumMnemonicToReceive(phrase, suite: suite, mode: mode, customID: customID, expectedAddress: "0:" + hash)
            let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            let base64 = address.label.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let bytes = try XCTUnwrap(Data(base64Encoded: base64))
            XCTAssertEqual(bytes.count, 36)
            XCTAssertEqual(bytes[1], 0, suite)
            XCTAssertEqual(bytes[2..<34].map { String(format: "%02x", $0) }.joined(), hash, suite)
        }
    }

    func testRestoreRejectsMismatchedAccountIDBeforePublishingWallet() throws {
        guard ProcessInfo.processInfo.environment["TOS_QUANTUM_GLOBAL_ID"] == "42" else {
            throw XCTSkip("Requires the global-ID-42 official fixture network")
        }
        let phrase = "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall"
        openVersionedAccountRecovery(phrase, suite: "ML-DSA-44 (V1)")
        // This is the official address for the same phrase at ID 0.
        confirmQuantumRestoreAccount(mode: "CLI · 42", expectedAddress: "0:5376c8465ebe31309687e72a7f8e3abdd5e1092ae9943dabd920c233da08f449")
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 30))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.buttons["wallet.customize.continue"].tap()
        let failure = app.alerts["Wallet import failed"]
        XCTAssertTrue(failure.waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["wallet.settings"].exists)
        failure.buttons["Review account ID"].tap()
        let selection = app.segmentedControls["quantum.restore.account.mode"]
        XCTAssertTrue(selection.waitForExistence(timeout: 10))
        XCTAssertTrue(selection.buttons["CLI · 42"].isSelected)
        let expected = app.textFields["quantum.restore.account.address"]
        XCTAssertEqual(expected.value as? String, "0:5376c8465ebe31309687e72a7f8e3abdd5e1092ae9943dabd920c233da08f449")
        expected.tap()
        expected.typeKey("a", modifierFlags: .command)
        expected.typeText(XCUIKeyboardKey.delete.rawValue)
        selection.buttons["Unknown"].tap()
        let confirm = app.buttons["quantum.restore.account.continue"]
        XCTAssertFalse(confirm.isEnabled)
        selection.buttons["Custom"].tap()
        let field = app.textFields["quantum.restore.account.custom"]
        field.tap()
        field.typeText("4294967296")
        XCTAssertFalse(confirm.isEnabled)
    }

    private func confirmQuantumRestoreAccount(mode: String? = nil, customID: String? = nil, expectedAddress: String? = nil) {
        let selection = app.segmentedControls["quantum.restore.account.mode"]
        XCTAssertTrue(selection.waitForExistence(timeout: 10))
        XCTAssertTrue(selection.buttons["Mobile · 0"].isSelected)
        if let mode { selection.buttons[mode].tap() }
        if let customID {
            let field = app.textFields["quantum.restore.account.custom"]
            field.tap()
            field.typeText(customID)
        }
        if let expectedAddress {
            let field = app.textFields["quantum.restore.account.address"]
            field.tap()
            field.typeText(expectedAddress)
        }
        let confirm = app.buttons["quantum.restore.account.continue"]
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
    }

    private func restoreQuantumMnemonicToReceive(_ phrase: String, suite: String, mode: String? = nil,
                                                customID: String? = nil, expectedAddress: String? = nil) {
        openVersionedAccountRecovery(phrase, suite: suite)
        confirmQuantumRestoreAccount(mode: mode, customID: customID, expectedAddress: expectedAddress)
        completeImportedWalletToHome()
        app.descendants(matching: .any)["Receive"].tap()
    }

    private func openVersionedAccountRecovery(_ phrase: String, suite: String) {
        launchRecoveryPhraseImport(phrase: phrase, configureQuantumNetwork: true)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let format = app.alerts["Recovery Phrase Format"]
        if format.waitForExistence(timeout: 1) {
            format.buttons["Restore Quantum Wallet"].tap()
        } else {
            let quantum = app.alerts["Restore TOS Wallet"].buttons["Quantum Wallet"]
            XCTAssertTrue(quantum.waitForExistence(timeout: 10))
            quantum.tap()
        }
        let version = app.alerts["Confirm Recovery Network"].buttons[suite]
        XCTAssertTrue(version.waitForExistence(timeout: 10))
        version.tap()
    }

    func testExistingQuantumWalletSurvivesRejectedAndCancelledRecovery() throws {
        let pastePermission = addUIInterruptionMonitor(withDescription: "Allow public recovery test clipboard") { alert in
            for title in ["Allow Paste", "ペーストを許可"] {
                if alert.buttons[title].exists { alert.buttons[title].tap(); return true }
            }
            return false
        }
        defer { removeUIInterruptionMonitor(pastePermission) }
        func snapshot() throws -> [String: String] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_balance/snapshot")))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return try XCTUnwrap(JSONSerialization.jsonObject(with:
                synchronousData(request: request, description: "public enrollment preservation")) as? [String: String])
        }
        func restart(phrase: String? = nil) {
            app.terminate()
            app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
            app.launchEnvironment["TOS_UI_TEST_PASTEBOARD"] = phrase
            app.launch()
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 2) { enterPasscode("1234") }
            assertNativeWalletHome()
        }
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        app.descendants(matching: .any)["Receive"].tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let originalAddress = address.label
        let original = try snapshot()
        let validPublicPhrase = "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall"
        let attempts = [Array(repeating: "abandon", count: 23).joined(separator: " "),
            (["notaword"] + Array(repeating: "abandon", count: 23)).joined(separator: " "),
            Array(repeating: "abandon", count: 24).joined(separator: " "), validPublicPhrase]
        for (index, phrase) in attempts.enumerated() {
            restart(phrase: phrase)
            app.buttons["wallet.switch"].tap()
            let addWallet = app.staticTexts["Add Wallet"]
            XCTAssertTrue(addWallet.waitForExistence(timeout: 10)); addWallet.tap()
            let existingWallet = app.cells.containing(.staticText, identifier: "Existing Wallet").firstMatch
            XCTAssertTrue(existingWallet.waitForExistence(timeout: 10))
            existingWallet.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let paste = app.descendants(matching: .any)["mnemonic.paste"]
            XCTAssertTrue(paste.waitForExistence(timeout: 10))
            UIPasteboard.general.string = phrase
            paste.tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for title in ["Allow Paste", "ペーストを許可"] {
                if system.buttons[title].exists { system.buttons[title].tap() }
            }
            for (wordIndex, word) in phrase.split(separator: " ").enumerated() {
                XCTAssertEqual(app.textFields["mnemonic.input.\(wordIndex)"].value as? String, String(word))
            }
            app.descendants(matching: .any)["mnemonic.continue"].tap()
            if index == attempts.count - 1 {
                let format = app.alerts["Recovery Phrase Format"]
                XCTAssertTrue(format.waitForExistence(timeout: 10))
                format.buttons["Restore Quantum Wallet"].tap()
                let network = app.alerts["Confirm Recovery Network"]
                XCTAssertTrue(network.waitForExistence(timeout: 10))
                for version in ["ML-DSA-44 (V1)", "ML-DSA-65 (V3)", "ML-DSA-87 (V2)"] {
                    XCTAssertTrue(network.buttons[version].exists)
                }
                network.buttons["Cancel"].tap()
            }
            XCTAssertTrue(app.textFields["mnemonic.input.0"].exists)
            XCTAssertFalse(app.staticTexts["Customize your Wallet"].exists)
            XCTAssertEqual(try snapshot(), original)
            restart()
            XCTAssertEqual(try snapshot(), original)
            app.descendants(matching: .any)["Receive"].tap()
            XCTAssertTrue(app.staticTexts[originalAddress].waitForExistence(timeout: 10))
        }
        retainScreenshot(named: "Existing Quantum address survives rejected imports and restart")
    }

    func testExistingQuantumRecoveryRejectsWrongNetworkAndReconfirmsCorrectedProfile() throws {
        let pastePermission = addUIInterruptionMonitor(withDescription: "Allow public recovery test clipboard") { alert in
            for title in ["Allow Paste", "ペーストを許可"] {
                if alert.buttons[title].exists { alert.buttons[title].tap(); return true }
            }
            return false
        }
        defer { removeUIInterruptionMonitor(pastePermission) }
        func snapshot() throws -> [String: String] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_balance/snapshot")))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return try XCTUnwrap(JSONSerialization.jsonObject(with:
                synchronousData(request: request, description: "public enrollment preservation")) as? [String: String])
        }
        func restart(phrase: String? = nil) {
            app.terminate()
            app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
            app.launchEnvironment["TOS_UI_TEST_PASTEBOARD"] = phrase
            app.launch()
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 2) { enterPasscode("1234") }
            assertNativeWalletHome()
        }
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        app.descendants(matching: .any)["Receive"].tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let originalAddress = address.label
        let original = try snapshot()
        let validPublicPhrase = "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall"
        let attempts = [validPublicPhrase]
        for (index, phrase) in attempts.enumerated() {
            restart(phrase: phrase)
            app.buttons["wallet.switch"].tap()
            let addWallet = app.staticTexts["Add Wallet"]
            XCTAssertTrue(addWallet.waitForExistence(timeout: 10)); addWallet.tap()
            let existingWallet = app.cells.containing(.staticText, identifier: "Existing Wallet").firstMatch
            XCTAssertTrue(existingWallet.waitForExistence(timeout: 10))
            existingWallet.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let paste = app.descendants(matching: .any)["mnemonic.paste"]
            XCTAssertTrue(paste.waitForExistence(timeout: 10))
            UIPasteboard.general.string = phrase
            paste.tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for title in ["Allow Paste", "ペーストを許可"] {
                if system.buttons[title].exists { system.buttons[title].tap() }
            }
            for (wordIndex, word) in phrase.split(separator: " ").enumerated() {
                XCTAssertEqual(app.textFields["mnemonic.input.\(wordIndex)"].value as? String, String(word))
            }
            app.descendants(matching: .any)["mnemonic.continue"].tap()
            if index == attempts.count - 1 {
                let format = app.alerts["Recovery Phrase Format"]
                XCTAssertTrue(format.waitForExistence(timeout: 10))
                format.buttons["Restore Quantum Wallet"].tap()
                let network = app.alerts["Confirm Recovery Network"]
                XCTAssertTrue(network.waitForExistence(timeout: 10))
                func editRoot(_ value: String) {
                    let rpc = app.alerts["RPC Node"]
                    XCTAssertTrue(rpc.waitForExistence(timeout: 10))
                    rpc.buttons["settings.rpc.quantumNetwork"].firstMatch.tap()
                    let editor = app.alerts["Trusted Quantum Network"]
                    XCTAssertTrue(editor.waitForExistence(timeout: 10))
                    let field = editor.textFields["Genesis root hash"]
                    replaceNetworkField(in: field, with: value)
                    XCTAssertEqual(field.value as? String, value)
                    editor.buttons["Save"].tap()
                }
                let wrongRoot = String(repeating: "77", count: 32)
                network.buttons["Change Trusted Network"].tap()
                editRoot(wrongRoot)
                XCTAssertTrue(network.waitForExistence(timeout: 10))
                XCTAssertTrue(network.staticTexts.allElementsBoundByIndex.map(\.label).joined().contains(wrongRoot))
                network.buttons["ML-DSA-44 (V1)"].tap()
                confirmQuantumRestoreAccount()
                let failure = app.alerts["TOS Node Unavailable"]
                XCTAssertTrue(failure.waitForExistence(timeout: 30))
                XCTAssertFalse(app.staticTexts["Customize your Wallet"].exists)
                XCTAssertEqual(try snapshot(), original)
                failure.buttons["Configure TOS Node"].tap()
                let correctRoot = try XCTUnwrap(ProcessInfo.processInfo.environment["TOS_QUANTUM_ROOT_HASH"])
                editRoot(correctRoot)
                XCTAssertTrue(network.waitForExistence(timeout: 15), "Corrected profile must be presented for explicit confirmation")
                let corrected = network.staticTexts.allElementsBoundByIndex.map(\.label).joined()
                XCTAssertTrue(corrected.contains(correctRoot)); XCTAssertFalse(corrected.contains(wrongRoot))
                XCTAssertEqual(try snapshot(), original)
                network.buttons["Cancel"].tap()
            }
            XCTAssertTrue(app.textFields["mnemonic.input.0"].exists)
            XCTAssertFalse(app.staticTexts["Customize your Wallet"].exists)
            XCTAssertEqual(try snapshot(), original)
            restart()
            XCTAssertEqual(try snapshot(), original)
            app.descendants(matching: .any)["Receive"].tap()
            XCTAssertTrue(app.staticTexts[originalAddress].waitForExistence(timeout: 10))
        }
        retainScreenshot(named: "Existing Quantum address survives wrong network and corrected profile cancellation")
    }

    func testQuantumColdRecoveryRestoresAddressAndPublicKeysOnLiveNetwork() throws {
        _ = try quantumColdRecoveryJourney()
    }

    private func quantumColdRecoveryJourney(payBeforeUninstall: Bool = false) throws -> [String: Any] {
        guard let endpoint = ProcessInfo.processInfo.environment["TOS_QUANTUM_COLD_RECOVERY_CONTROL"],
              let url = URL(string: endpoint), url.scheme == "http", url.host == "127.0.0.1" else {
            throw XCTSkip("Requires the disposable simulator cold-recovery controller")
        }
        func control(_ action: String) throws -> [String: Any] {
            var request = URLRequest(url: url.appendingPathComponent(action))
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 90
            let result = try XCTUnwrap(JSONSerialization.jsonObject(with:
                synchronousData(request: request, description: "cold recovery " + action, timeout: 90)) as? [String: Any])
            XCTAssertNil(result["error"], "Cold recovery controller rejected the stage")
            return result
        }
        try configureLiveQuantumTestNetwork()
        let phrase = createQuantumWalletWithConfirmedBackupToHome()
        XCTAssertEqual(phrase.split(separator: " ").count, 24)
        app.descendants(matching: .any)["Receive"].tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let originalAddress = address.label
        let original = try control("snapshot")
        if payBeforeUninstall {
            let dismiss = app.buttons["Dismiss"]
            XCTAssertTrue(dismiss.waitForExistence(timeout: 5)); dismiss.tap()
            assertNativeWalletHome()
            try quantumAppPaymentJourney(restoredIdentity: XCTUnwrap(original["identity_cell_hash"] as? String))
        }
        app.terminate()
        XCTAssertEqual(try control("reinstall")["reinstalled"] as? Bool, true)
        // The actual bundle has been uninstalled/reinstalled. The test reset
        // also clears simulator keychain remnants; only the runner keeps the
        // backup phrase in memory. No phrase is sent to the control server.
        launchRecoveryPhraseImport(phrase: phrase, configureQuantumNetwork: true)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let format = app.alerts["Recovery Phrase Format"]
        if format.waitForExistence(timeout: 1) {
            format.buttons["Restore Quantum Wallet"].tap()
        } else {
            let identity = app.alerts["Restore TOS Wallet"]
            XCTAssertTrue(identity.waitForExistence(timeout: 10))
            identity.buttons["Quantum Wallet"].tap()
        }
        let network = app.alerts["Confirm Recovery Network"]
        XCTAssertTrue(network.waitForExistence(timeout: 10))
        let confirmation = network.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        for key in ["TOS_QUANTUM_GLOBAL_ID", "TOS_QUANTUM_ROOT_HASH", "TOS_QUANTUM_FILE_HASH"] {
            XCTAssertTrue(confirmation.contains(try XCTUnwrap(ProcessInfo.processInfo.environment[key])))
        }
        network.buttons["ML-DSA-44 (V1)"].tap()
        confirmQuantumRestoreAccount()
        completeImportedWalletToHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts[originalAddress].waitForExistence(timeout: 10))
        let restored = try control("verify")
        for key in ["identity_cell_hash", "profile_sha256", "app_tree_sha256"] {
            let expected = try XCTUnwrap(original[key] as? String)
            XCTAssertEqual(restored[key] as? String, expected)
        }
        retainScreenshot(named: "Quantum cold recovery restored original receive address")
        return restored
    }

    func testQuantumCreationResumesAfterDurableRegistrationFailureAndRelaunch() throws {
        let environment = ProcessInfo.processInfo.environment
        let fields = [("Network ID", "TOS_QUANTUM_GLOBAL_ID"), ("Genesis root hash", "TOS_QUANTUM_ROOT_HASH"),
                      ("Genesis file hash", "TOS_QUANTUM_FILE_HASH")]
        guard fields.allSatisfy({ !(environment[$0.1] ?? "").isEmpty }) else {
            throw XCTSkip("Requires the disposable native chain and local enrollment-fault fixture")
        }
        let configure = app.buttons["onboarding.configureNode"]
        XCTAssertTrue(configure.waitForExistence(timeout: 15)); configure.tap()
        app.alerts["RPC Node"].buttons["settings.rpc.quantumNetwork"].firstMatch.tap()
        for (name, key) in fields {
            let field = app.textFields[name]; XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap(); field.typeText(try XCTUnwrap(environment[key]))
        }
        app.alerts["Trusted Quantum Network"].buttons["Save"].tap()
        configure.tap()
        let endpoint = app.textFields["settings.rpc.endpoint"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5)); endpoint.tap()
        endpoint.typeText(try XCTUnwrap(environment["TOS_UI_RPC_URL"]))
        app.alerts["RPC Node"].buttons["settings.rpc.save"].firstMatch.tap()
        openCreatePasscode(); enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5)); enterPasscode("1234")
        let later = app.descendants(matching: .any)["Later"]
        XCTAssertTrue(later.waitForExistence(timeout: 5)); later.tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 5))
        _ = try quantumCreationControl("arm")
        app.buttons["wallet.customize.continue"].tap()
        let failure = app.alerts["Wallet creation failed"]
        XCTAssertTrue(failure.waitForExistence(timeout: 30))
        let failureText = failure.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTAssertTrue(failureText.contains("FileSystemVault") && failureText.contains("KeeperInfo"),
                      "The injected registration I/O failure must be reached, rather than a network or custody setup error")
        let first = try quantumCreationControl("snapshot")
        failure.buttons["Cancel"].tap()
        app.buttons["wallet.customize.continue"].tap()
        XCTAssertTrue(failure.waitForExistence(timeout: 30))
        let retryFailure = failure.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTAssertTrue(retryFailure.contains("FileSystemVault") && retryFailure.contains("KeeperInfo"))
        XCTAssertEqual(try quantumCreationControl("snapshot"), first, "Warm retry must retain the original enrollment UUID")
        let released = try quantumCreationControl("release")
        XCTAssertEqual(released, first)
        _ = try quantumCreationControl("damage")
        failure.buttons["Manage unfinished wallets"].tap()
        let inventory = app.alerts["Resume wallet creation"]
        XCTAssertTrue(inventory.waitForExistence(timeout: 10))
        inventory.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Unavailable record ")).firstMatch.tap()
        let damaged = app.alerts["Unfinished wallet"]
        XCTAssertTrue(damaged.waitForExistence(timeout: 5)); damaged.buttons["Remove damaged public record"].tap()
        XCTAssertTrue(inventory.waitForExistence(timeout: 10))
        XCTAssertFalse(inventory.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Unavailable record ")).firstMatch.exists)
        app.terminate()
        let original = try quantumCreationControl("snapshot")
        XCTAssertEqual(original, first)
        XCTAssertEqual(original["published"], "false")
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"; app.launch()
        let create = app.buttons["Create New Wallet"]
        XCTAssertTrue(create.waitForExistence(timeout: 15)); create.tap()
        XCTAssertTrue(app.buttons["1"].waitForExistence(timeout: 5)); enterPasscode("1234")
        let recovery = app.alerts["Resume wallet creation"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 10))
        recovery.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Resume ")).firstMatch.tap()
        let confirmation = app.alerts["Unfinished wallet"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5)); confirmation.buttons["Resume wallet"].tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.buttons["wallet.customize.continue"].tap()
        assertNativeWalletHome()
        let completed = try quantumCreationControl("snapshot")
        XCTAssertEqual(completed["published"], "true")
        for key in ["id", "profile_sha256", "identity_sha256"] { XCTAssertEqual(completed[key], original[key]) }
        app.descendants(matching: .any)["Receive"].tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9_-]{48}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10)); let retained = address.label
        app.terminate(); app.launch(); assertNativeWalletHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts[retained].waitForExistence(timeout: 10))
        print("PUBLIC_QUANTUM_RESUMED_ID=" + (original["id"] ?? "missing"))
        retainScreenshot(named: "Resumed Quantum address after registration failure")
    }

    func testQuantumProductHistoryUsesNativeTransactionsAndRejectsCorruption() throws {
        let environment = ProcessInfo.processInfo.environment
        let fields = [("Network ID", "TOS_QUANTUM_GLOBAL_ID"), ("Genesis root hash", "TOS_QUANTUM_ROOT_HASH"),
                      ("Genesis file hash", "TOS_QUANTUM_FILE_HASH")]
        guard fields.allSatisfy({ !(environment[$0.1] ?? "").isEmpty }) else {
            throw XCTSkip("Requires a disposable native chain and local balance relay fixture")
        }
        func control(_ action: String) throws -> [String: String] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_balance/" + action)))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let bytes = try synchronousData(request: request, description: "local Quantum balance fixture")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: String])
        }
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        _ = try control("fund")
        app.buttons["History"].tap()
        let table = app.tables["quantum.history.records"]
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        let refresh = app.buttons["quantum.history.newest"]
        let row = table.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "quantum.history.record.")).firstMatch
        for _ in 0..<5 {
            if row.waitForExistence(timeout: 8) { break }
            if waitForEnabled(refresh, expected: true) { refresh.tap() }
        }
        XCTAssertTrue(row.exists, "A real incoming transfer must appear through the product History route")
        XCTAssertTrue(row.staticTexts["Incoming transfer"].exists)
        XCTAssertTrue(row.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "10 TOS")).firstMatch.exists)
        XCTAssertTrue(row.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Included")).firstMatch.exists)
        let originalID = row.identifier
        row.tap()
        let detail = app.tables["quantum.history.detail"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.staticTexts["Transaction hash"].exists)
        XCTAssertTrue(detail.staticTexts["Logical time"].exists)
        XCTAssertFalse(detail.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "999999999")).firstMatch.exists)
        retainScreenshot(named: "Quantum authenticated incoming transaction detail")
        app.buttons["quantum.history.detail.done"].tap()
        _ = try control("history-corrupt")
        defer { _ = try? control("history-normal") }
        XCTAssertTrue(waitForEnabled(refresh, expected: true)); refresh.tap()
        XCTAssertTrue(app.staticTexts["Unable to verify history. Refresh to try again."].waitForExistence(timeout: 30))
        XCTAssertFalse(row.exists, "Failed native verification must remove previously rendered rows")
        _ = try control("history-normal")
        refresh.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        XCTAssertEqual(row.identifier, originalID)
        // A tab change cancels pending work and must allow a subsequent read.
        app.buttons["Wallet"].tap(); app.buttons["History"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        let status = try control("status")
        XCTAssertGreaterThan(Int(status["transactions"] ?? "0") ?? 0, 0)
        XCTAssertEqual(status["legacy_history"], "0", "Quantum history must not use unverified event summaries")
        retainScreenshot(named: "Quantum history recovered after raw transaction corruption")
        app.buttons["Wallet"].tap()
        let nativeCoin = app.collectionViews["wallet.balance.list"].cells.containing(.staticText, identifier: "TOS").firstMatch
        XCTAssertTrue(nativeCoin.waitForExistence(timeout: 10)); nativeCoin.tap()
        XCTAssertTrue(app.tables["quantum.history.records"].waitForExistence(timeout: 10))
        let embeddedRow = app.tables["quantum.history.records"].cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "quantum.history.record.")).firstMatch
        XCTAssertTrue(embeddedRow.waitForExistence(timeout: 30))
        XCTAssertEqual(embeddedRow.identifier, originalID)
        retainScreenshot(named: "Quantum coin details share authenticated history")
    }

    func testQuantumProofBalanceReceivesFundingAndRefusesPoisonedRelay() throws {
        let environment = ProcessInfo.processInfo.environment
        let fields = [("Network ID", "TOS_QUANTUM_GLOBAL_ID"), ("Genesis root hash", "TOS_QUANTUM_ROOT_HASH"),
                      ("Genesis file hash", "TOS_QUANTUM_FILE_HASH")]
        guard fields.allSatisfy({ !(environment[$0.1] ?? "").isEmpty }) else {
            throw XCTSkip("Requires a disposable native chain and local balance relay fixture")
        }
        func control(_ action: String) throws -> [String: String] {
            var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_balance/" + action)))
            request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let bytes = try synchronousData(request: request, description: "local Quantum balance fixture")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: String])
        }
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        let list = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let verified = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Verified ")).firstMatch
        for _ in 0..<3 {
            if verified.waitForExistence(timeout: 5) { break }
            pullToRefresh(list)
        }
        XCTAssertTrue(verified.waitForExistence(timeout: 30))
        let original = try control("snapshot")
        let funding = try control("fund")
        XCTAssertEqual(funding["address"], original["address"])
        XCTAssertEqual(funding["nanos"], "10000000000")
        let tenTOS = app.staticTexts.matching(NSPredicate(format: "label MATCHES[c] %@", "10([.,]0+)?\\s*TOS")).firstMatch
        for _ in 0..<5 {
            pullToRefresh(list)
            if tenTOS.waitForExistence(timeout: 8) { break }
        }
        if !tenTOS.exists {
            let detail = XCTAttachment(string: app.debugDescription); detail.lifetime = .keepAlways; add(detail)
        }
        XCTAssertTrue(tenTOS.exists, "The new wallet must show its real authenticated 10 TOS prefunding")
        retainScreenshot(named: "Quantum authenticated prefunded balance")
        _ = try control("poison")
        defer { _ = try? control("normal") }
        var ordinary = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/jsonRPC")))
        ordinary.httpMethod = "POST"
        ordinary.setValue("application/json", forHTTPHeaderField: "Content-Type")
        ordinary.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": "poison-control",
            "method": "getAddressInformation", "params": ["address": try XCTUnwrap(original["address"])]])
        let ordinaryResult = try XCTUnwrap(JSONSerialization.jsonObject(with:
            synchronousData(request: ordinary, description: "ordinary relay positive control")) as? [String: Any])
        XCTAssertEqual((ordinaryResult["result"] as? [String: Any])?["balance"] as? String, "999999999000000000")
        pullToRefresh(list)
        XCTAssertTrue(app.staticTexts["Balance unavailable"].waitForExistence(timeout: 30))
        XCTAssertFalse(tenTOS.exists, "A previous numeric balance must disappear after verification fails")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "999999999")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["Receive"].exists)
        retainScreenshot(named: "Quantum proof failure hides previous balance")
        _ = try control("normal")
        pullToRefresh(list)
        XCTAssertTrue(tenTOS.waitForExistence(timeout: 30))
        XCTAssertTrue(verified.waitForExistence(timeout: 10))
        XCTAssertEqual(try control("snapshot"), original)
        let status = try control("status")
        XCTAssertGreaterThan(Int(status["proofs"] ?? "0") ?? 0, 0)
        print("PUBLIC_QUANTUM_BALANCE_ID=" + (original["id"] ?? "missing"))
        retainScreenshot(named: "Quantum proof balance retry restored")
    }

    private func quantumCreationControl(_ action: String) throws -> [String: String] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: proxyEndpoint + "/__quantum_creation/" + action)))
        request.httpMethod = "POST"; request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let bytes = try synchronousData(request: request, description: "local Quantum enrollment fixture")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: String])
    }

    func testUnavailableNodeImportCanRetryWithoutLosingRecovery() throws {
        launchRecoveryPhraseImport(phrase: fixtureMnemonic)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        let walletName = app.textFields["Wallet Name"]
        let nameBeforeFailure = try XCTUnwrap(walletName.value as? String)
        let retry = app.buttons["wallet.customize.continue"]
        XCTAssertTrue(waitForEnabled(retry, expected: true))
        try setProxyMode("offline", resetCounts: true)
        defer { try? setProxyMode("normal", resetCounts: false) }
        retry.tap()
        let failure = app.alerts["Wallet import failed"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        failure.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].exists)
        XCTAssertEqual(walletName.value as? String, nameBeforeFailure)
        XCTAssertTrue(waitForEnabled(retry, expected: true))
        try setProxyMode("normal", resetCounts: false)
        retry.tap()
        assertNativeWalletHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts["UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"].waitForExistence(timeout: 10))
    }

    func testBackgroundPrivacyShieldAppearsAndForegroundRestores() {
        XCUIDevice.shared.press(.home)
        app.activate()
        let hiddenShield = app.descendants(matching: .any)["app.privacyShield"]
        let shieldRemoved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: hiddenShield
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shieldRemoved], timeout: 5), .completed)

        app.terminate()
        app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "1"
        app.launchEnvironment["TOS_UI_TEST_KEEP_PRIVACY_SHIELD"] = "1"
        app.launch()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["app.privacyShield"].waitForExistence(timeout: 5))
    }

    func testCreateWalletRequiresPasscodeConfirmationBeforeBackup() {
        let create = app.buttons["Create New Wallet"]
        XCTAssertTrue(create.waitForExistence(timeout: 15))
        create.tap()

        XCTAssertTrue(app.buttons["1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["0"].exists)

        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        let backupTitle = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Back up your recovery")
        ).firstMatch
        XCTAssertTrue(backupTitle.waitForExistence(timeout: 5))
    }

    func testCreateWalletRejectsMismatchedPasscodeConfirmation() {
        openCreatePasscode()
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))

        enterPasscode("1235")
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 5))
    }

    func testPasscodeBackspaceRemovesOnlyTheLastDigit() {
        openCreatePasscode()
        enterPasscode("123")
        app.buttons["passcode.backspace"].tap()
        enterPasscode("4")

        XCTAssertTrue(app.staticTexts["Create passcode"].exists)
        XCTAssertFalse(app.staticTexts["Re-enter passcode"].exists)

        enterPasscode("5")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
    }

    func testCancelledCreationLeavesNoPartialWallet() {
        openCreatePasscode()
        enterPasscode("12")
        let close = app.descendants(matching: .any)["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["Create New Wallet"].waitForExistence(timeout: 10))

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.buttons["Create New Wallet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Import Existing Wallet"].exists)
    }

    func testQuantumCreationShowsDefaultAndAllowsChangingVersionBeforeBackup() {
        openCreatePasscode()
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        let algorithm = app.buttons["quantum.creation.algorithm"]
        XCTAssertTrue(algorithm.waitForExistence(timeout: 30))
        for title in ["ML-DSA-44 (V1)", "ML-DSA-65 (V3)", "ML-DSA-87 (V2)"] {
            if title != "ML-DSA-44 (V1)" {
                algorithm.tap()
                app.buttons[title].tap()
            }
            let details = app.textViews.matching(NSPredicate(format: "value BEGINSWITH %@", title))
            XCTAssertTrue(details.firstMatch.exists)
        }
    }

    func testRecoveryPhraseBackupRejectsWrongWordAndCompletesWithExactWords() {
        openCreatePasscode()
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")

        let continueControl = app.descendants(matching: .any)["Continue"].firstMatch
        XCTAssertTrue(continueControl.waitForExistence(timeout: 5))
        continueControl.tap()
        XCTAssertTrue(app.staticTexts["Recovery phrase"].waitForExistence(timeout: 5))
        assertReachableControlsAreAccessible()
        var phrase = [Int: String]()
        for index in 1 ... 24 {
            let word = app.descendants(matching: .any)["recovery.word.\(index)"]
            XCTAssertTrue(word.exists)
            phrase[index] = word.value as? String
        }
        XCTAssertEqual(phrase.count, 24)
        app.descendants(matching: .any)["Continue"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["Backup Check"].waitForExistence(timeout: 5))
        assertReachableControlsAreAccessible()
        let inputs = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "backup.check.input.")
        ).allElementsBoundByIndex
        XCTAssertEqual(inputs.count, 3)
        var challengedIndexes = [Int]()
        for (offset, input) in inputs.enumerated() {
            let index = Int(input.identifier.split(separator: ".").last ?? "") ?? 0
            challengedIndexes.append(index)
            input.tap()
            input.typeText(offset == 0 ? "wrong" : phrase[index] ?? "")
        }
        app.descendants(matching: .any)["Continue"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Backup Check"].exists)

        let retryInputs = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "backup.check.input.")
        ).allElementsBoundByIndex
        XCTAssertEqual(retryInputs.count, 3)
        for input in retryInputs {
            let index = Int(input.identifier.split(separator: ".").last ?? "") ?? 0
            input.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            input.typeText(phrase[index] ?? "")
            XCTAssertEqual(input.value as? String, phrase[index])
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        app.descendants(matching: .any)["Continue"].firstMatch.tap()

        if !app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10) {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Backup retry hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Correct recovery challenge answers were not accepted after a rejected attempt")
        }
        app.descendants(matching: .any)["Continue"].firstMatch.tap()
        assertNativeWalletHome()
        XCTAssertFalse(app.staticTexts["Back up your recovery phrase"].exists)

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
        XCTAssertFalse(app.staticTexts["Back up your recovery phrase"].exists)
    }

    func testSkippedBackupWarningPersistsAcrossRelaunch() {
        createNativeWalletToHome()
        XCTAssertTrue(app.staticTexts["Back up your recovery phrase"].exists)

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
        XCTAssertTrue(app.staticTexts["Back up your recovery phrase"].exists)
    }

    func testLegacyRecoveryRequiresExplicitChoiceAndPreservesAddress() {
        launchRecoveryPhraseImport(phrase: "mansion chef affair ancient announce police snap machine vanish liberty peace tennis effort recall law limit mosquito tornado toward advance vibrant bachelor auction voice")
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertTrue(app.alerts["Legacy Recovery Phrase"].waitForExistence(timeout: 10))
        app.alerts["Legacy Recovery Phrase"].buttons["Restore Legacy Wallet"].tap()
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.descendants(matching: .any)["Continue"].tap()
        assertNativeWalletHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts["UQCJFahawZUzYka4uzFTeWns-oQNfoa0VNVOAn8e8BJnXPZe"].waitForExistence(timeout: 10))
    }

    func testClassicRecoveryAutomaticallyRetainsSixAccountsWithoutVersionMenu() throws {
        guard URL(string: ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"] ?? "")?.port == 18648 else {
            throw XCTSkip("Requires the bounded classic_recovery_fixture.py on loopback port 18648")
        }
        let phrase = "mansion chef affair ancient announce police snap machine vanish liberty peace tennis effort recall law limit mosquito tornado toward advance vibrant bachelor auction voice"
        launchRecoveryPhraseImport(phrase: phrase)
        for (index, word) in phrase.split(separator: " ").enumerated() {
            XCTAssertEqual(app.textFields["mnemonic.input.\(index)"].value as? String, String(word))
        }
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let choice = app.alerts["Legacy Recovery Phrase"]
        guard choice.waitForExistence(timeout: 10) else {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Classic recovery missing format confirmation"
            attachment.lifetime = .keepAlways
            add(attachment)
            retainScreenshot(named: "Classic recovery before format confirmation")
            XCTFail("Legacy format confirmation did not appear")
            return
        }
        choice.buttons["Restore Legacy Wallet"].tap()
        completeImportedWalletToHome()
        app.buttons["wallet.switch"].tap()
        for number in 1...6 {
            XCTAssertTrue(app.staticTexts["Wallet \(number)"].waitForExistence(timeout: 5), "Missing restored account \(number)")
        }
        for revision in ["W5", "W5 BETA", "TOS W5", "v5R1", "v5BETA", "v4R2", "v4R1", "v3R2", "v3R1"] {
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", revision)).firstMatch.exists)
        }
        retainScreenshot(named: "Six classic accounts with generic names")
        var addresses = [Int: String]()
        let order = Array(1...6) + Array((1...6).reversed())
        for (index, number) in order.enumerated() {
            if index > 0 {
                XCTAssertTrue(app.buttons["wallet.switch"].waitForExistence(timeout: 10))
                app.buttons["wallet.switch"].tap()
            }
            let target = app.staticTexts["Wallet \(number)"]
            XCTAssertTrue(target.waitForExistence(timeout: 5)); target.tap()
            assertNativeWalletHome()
            app.descendants(matching: .any)["Receive"].tap()
            let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[UE]Q[A-Za-z0-9_-]{46}")).firstMatch
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            if let original = addresses[number] { XCTAssertEqual(address.label, original) }
            else { addresses[number] = address.label }
            if number == 1 { XCTAssertEqual(address.label, "UQCJFahawZUzYka4uzFTeWns-oQNfoa0VNVOAn8e8BJnXPZe") }
            let dismiss = app.buttons["Dismiss"]
            XCTAssertTrue(dismiss.waitForExistence(timeout: 5)); dismiss.tap()
        }
        XCTAssertEqual(Set(addresses.values).count, 6, "Every restored account must have a distinct receive address")
        app.terminate(); app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"; app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts[addresses[1]!].waitForExistence(timeout: 10))
        let evidence = XCTAttachment(string: addresses.sorted { $0.key < $1.key }.map { "Wallet \($0.key): \($0.value)" }.joined(separator: "\n"))
        evidence.name = "Public classic account switch addresses"; evidence.lifetime = .keepAlways; add(evidence)
    }

    func testLegacyWalletDeploysAndTransfersAgainFromActiveStoredContract() throws {
        // PUBLIC TEST DATA. This fixture must begin uninitialized on the isolated
        // test chain; both its deployment and active send go through the App.
        let sender = "UQCJFahawZUzYka4uzFTeWns-oQNfoa0VNVOAn8e8BJnXPZe"
        let recipient = "0:" + String(repeating: "4a", count: 32)
        let comment = "Legacy 已部署 🌌"
        XCTAssertEqual(try rpcResult(method: "getAddressInformation", params: ["address": sender])["state"] as? String, "uninitialized")
        let senderBefore = try rpcBalance(address: sender)
        let recipientBefore = try rpcBalance(address: recipient)
        let eventsBefore = try rpcEventIDs(address: sender)
        XCTAssertGreaterThan(senderBefore, 30_000_000)

        launchRecoveryPhraseImport(
            phrase: "mansion chef affair ancient announce police snap machine vanish liberty peace tennis effort recall law limit mosquito tornado toward advance vibrant bachelor auction voice",
            comment: comment, recipient: "EQBKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSnAa"
        )
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let choice = app.alerts["Legacy Recovery Phrase"]
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        choice.buttons["Restore Legacy Wallet"].tap()
        completeImportedWalletToHome()
        try setProxyMode("normal", resetCounts: true)

        openNativeSendConfirmation(amount: "0.01")
        confirmNativeTransferWithPasscode()
        let deploymentEvents = try waitForLegacyEventIDs(address: sender, excluding: eventsBefore, count: 1)
        let deploymentEvent = try XCTUnwrap(deploymentEvents.first)
        try assertLegacyTransferEvent(address: sender, eventID: deploymentEvent, amount: 10_000_000, comment: comment)
        let firstFee = try assertLegacyRecipientReceipt(sender: sender, recipient: recipient, eventID: deploymentEvent, amount: 10_000_000)
        let firstBalance = recipientBefore.addingReportingOverflow(10_000_000 - firstFee)
        XCTAssertFalse(firstBalance.overflow)
        XCTAssertTrue(waitForBalance(address: recipient, timeout: 30) { $0 == firstBalance.partialValue })
        XCTAssertEqual(try rpcBalance(address: recipient), firstBalance.partialValue)
        assertActiveLegacyCounter(address: sender, expected: 1)
        XCTAssertEqual(try broadcastCount(), 1)

        // Reopen the saved wallet rather than deriving a replacement wallet or
        // attaching a new StateInit to the active account.
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
        openNativeSendConfirmation(amount: "0.02")
        confirmNativeTransferWithPasscode()
        let allNewEvents = try waitForLegacyEventIDs(address: sender, excluding: eventsBefore, count: 2)
        let secondEvents = allNewEvents.subtracting(deploymentEvents)
        XCTAssertEqual(secondEvents.count, 1)
        let secondEvent = try XCTUnwrap(secondEvents.first)
        try assertLegacyTransferEvent(address: sender, eventID: secondEvent, amount: 20_000_000, comment: comment)
        let secondFee = try assertLegacyRecipientReceipt(sender: sender, recipient: recipient, eventID: secondEvent, amount: 20_000_000)
        let finalBalance = firstBalance.partialValue.addingReportingOverflow(20_000_000 - secondFee)
        XCTAssertFalse(finalBalance.overflow)
        XCTAssertTrue(waitForBalance(address: recipient, timeout: 30) { $0 == finalBalance.partialValue })
        XCTAssertEqual(try rpcBalance(address: recipient), finalBalance.partialValue)
        XCTAssertLessThan(try rpcBalance(address: sender), senderBefore - 30_000_000)
        assertActiveLegacyCounter(address: sender, expected: 2)
        XCTAssertEqual(try broadcastCount(), 2)
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 20))
        app.buttons["History"].tap()
        let historyAmount = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "0.02", "TOS")
        ).firstMatch
        XCTAssertTrue(historyAmount.waitForExistence(timeout: 20))
        historyAmount.tap()
        XCTAssertTrue(app.staticTexts[comment].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["UQBKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSi3f"].exists)
        retainScreenshot(named: "Legacy active transfer details")
    }

    func testAmbiguousPhraseCanExplicitlyRestoreTOSWallet() {
        launchRecoveryPhraseImport(phrase: "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall")
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let choice = app.alerts["Recovery Phrase Format"]
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        XCTAssertTrue(choice.buttons["Restore Legacy Wallet"].exists)
        choice.buttons["Restore Classic TOS Wallets"].tap()
        completeImportedWalletToHome()
        app.descendants(matching: .any)["Receive"].tap()
        // Global-ID 3 frozen vector shared with Android TosV1MnemonicTest.
        let expected = "UQAry5n1Kb7aLAUW-GaVSZ0V0rKvHbvWUEMQz07MUfDAC7R_"
        XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 10),
            "Expected network-3 address; rendered addresses: \(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[UE]Q[A-Za-z0-9_-]{46}")).allElementsBoundByIndex.map(\.label))")
    }

    func testAmbiguousPhraseCanExplicitlyRestoreLegacyWallet() {
        launchRecoveryPhraseImport(phrase: "coffee glad rail dry pink piano allow announce system shrug term return vague crater silly state quick glow wrestle wink tail derive device recall")
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let choice = app.alerts["Recovery Phrase Format"]
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        XCTAssertTrue(choice.buttons["Restore Classic TOS Wallets"].exists)
        choice.buttons["Restore Legacy Wallet"].tap()
        completeImportedWalletToHome()
        app.descendants(matching: .any)["Receive"].tap()
        XCTAssertTrue(app.staticTexts["UQCzuE67CycqLve5l3-2JSZmUYAuq7OpQjcnX-7sC5w4Qn4H"].waitForExistence(timeout: 10))
    }

    func testImportWalletOpensRecoveryPhraseFlow() {
        let importWallet = app.buttons["Import Existing Wallet"]
        XCTAssertTrue(importWallet.waitForExistence(timeout: 15))
        importWallet.tap()

        let existingWallet = app.cells.containing(.staticText, identifier: "Existing Wallet").firstMatch
        XCTAssertTrue(existingWallet.waitForExistence(timeout: 5))
        assertV1ImportOptionsAreHidden()
        let chevron = existingWallet.images["Icons/16/ic-chevron-right-16"]
        XCTAssertTrue(chevron.waitForExistence(timeout: 5))
        chevron.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Enter recovery phrase"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Paste"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Continue"].exists)
        assertReachableControlsAreAccessible()
    }

    func testValidFixturePhrasePastesAndStartsNativeImport() {
        launchRecoveryPhraseImport(phrase: fixtureMnemonic)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")

        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.descendants(matching: .any)["Continue"].tap()
        assertNativeWalletHome()

        app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Receive")
        ).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"].waitForExistence(timeout: 10))

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
    }

    func testFundedFixtureLoadsExactNativeBalanceAndIncomingHistory() throws {
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let expectedBalance = try rpcBalance(address: sender)
        importFixtureWalletToHome()
        let walletList = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(walletList.waitForExistence(timeout: 5))
        pullToRefresh(walletList)
        let renderedBalance = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] %@", formatDisplayTOS(expectedBalance), "TOS")
        ).firstMatch
        if !renderedBalance.waitForExistence(timeout: 20) {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Funded home hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Funded home did not expose the live native balance")
        }

        app.descendants(matching: .any)["History"].tap()
        let amount = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "TOS")).firstMatch
        if !amount.waitForExistence(timeout: 20) {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Funded history hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Funded history did not expose the exact native amount")
        }
        XCTAssertFalse(app.staticTexts["Make your first transaction!"].exists)
        assertReachableControlsAreAccessible()
    }

    func testIncomingLocalChainTransferRefreshesBalanceAndHistory() throws {
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let balanceBefore = try rpcBalance(address: sender)
        let eventsBefore = try rpcEventIDs(address: sender)
        importFixtureWalletToHome()

        let transfer = try localnetTransfer(address: sender, amount: 2)
        XCTAssertEqual(transfer.before, balanceBefore)
        XCTAssertGreaterThan(transfer.after, balanceBefore + 1_999_900_000)
        XCTAssertLessThanOrEqual(transfer.after, balanceBefore + 2_000_000_000)
        XCTAssertTrue(waitForBalance(address: sender, timeout: 30) { $0 == transfer.after })

        let walletList = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(walletList.waitForExistence(timeout: 5))
        pullToRefresh(walletList)
        let expectedBalance = formatDisplayTOS(transfer.after)
        let renderedBalance = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] %@", expectedBalance, "TOS")
        ).firstMatch
        if !renderedBalance.waitForExistence(timeout: 15) {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Incoming refresh hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Incoming transfer did not refresh the rendered native balance")
        }
        app.buttons["History"].tap()
        let historyAmount = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES[c] %@", ".*\\+.*2.*TOS.*")
        ).firstMatch
        if !historyAmount.waitForExistence(timeout: 20) {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Incoming history hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Incoming transfer did not appear with its native amount in history")
        }
        let newEvents = try rpcEventIDs(address: sender).subtracting(eventsBefore)
        XCTAssertEqual(newEvents.count, 1)
    }

    func testOfflineLaunchShowsErrorAndReconnectRefreshesRPCData() throws {
        importFixtureWalletToHome()
        try setProxyMode("offline", resetCounts: true)

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(waitForAnyProxyCount(greaterThan: 0))
        XCTAssertTrue(app.staticTexts["TOS node unavailable. Pull to retry."].waitForExistence(timeout: 15))

        let failedCounts = try proxyCounts()
        let failedTotal = failedCounts.values.reduce(0, +)
        XCTAssertGreaterThan(failedTotal, 0)
        try setProxyMode("normal")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
        app.buttons["History"].tap()
        let historyCollection = app.collectionViews["history.list"]
        XCTAssertTrue(historyCollection.waitForExistence(timeout: 5))
        pullToRefresh(historyCollection)
        XCTAssertTrue(waitForProxyCount(method: "getAccountEvents", greaterThan: 0))

        app.buttons["Wallet"].tap()
        let walletCollection = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(walletCollection.waitForExistence(timeout: 5))
        pullToRefresh(walletCollection)
        XCTAssertTrue(waitForAnyProxyCount(greaterThan: failedTotal))

        app.buttons["History"].tap()
        XCTAssertFalse(app.staticTexts["TOS node unavailable. Pull to retry."].exists)

        let normalHistoryCount = try proxyCounts()["getAccountEvents", default: 0]
        try setProxyMode("malformed")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        app.buttons["History"].tap()
        XCTAssertTrue(waitForProxyCount(method: "getAccountEvents", greaterThan: normalHistoryCount))
        XCTAssertTrue(app.staticTexts["TOS node unavailable. Pull to retry."].waitForExistence(timeout: 10))
        try setProxyMode("normal")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "TOS")
        ).firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["TOS node unavailable. Pull to retry."].exists)
    }

    func testRecoveryPhraseNormalization() {
        let decorated = "MANSION Chef affair ancient announce police snap machine vanish liberty peace tennis effort recall law limit mosquito tornado toward advance vibrant bachelor auction VOICE"
        launchRecoveryPhraseImport(phrase: decorated)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertTrue(app.alerts["Legacy Recovery Phrase"].waitForExistence(timeout: 10))
        app.alerts["Legacy Recovery Phrase"].buttons["Restore Legacy Wallet"].tap()
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
    }

    func testRecoveryPhraseInvalidWordCountIsRejected() {
        let invalidCount = fixtureMnemonic.split(separator: " ").dropLast().joined(separator: " ")
        launchRecoveryPhraseImport(phrase: invalidCount)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertFalse(app.staticTexts["Create passcode"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Enter recovery phrase"].exists)
        assertRejectedRecoveryLeavesNoWalletAfterRestart()
    }

    func testRecoveryPhraseUnknownWordIsRejected() {
        var words = fixtureMnemonic.split(separator: " ").map(String.init)
        words[0] = "notaword"
        let unknownWord = words.joined(separator: " ")
        XCTAssertNotEqual(unknownWord, fixtureMnemonic)
        launchRecoveryPhraseImport(phrase: unknownWord)
        XCTAssertEqual(app.descendants(matching: .any)["mnemonic.input.0"].value as? String, "notaword")
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertFalse(app.staticTexts["Create passcode"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Enter recovery phrase"].exists)
        assertRejectedRecoveryLeavesNoWalletAfterRestart()
    }

    func testRecoveryPhraseInvalidChecksumIsRejected() {
        let invalidChecksum = Array(repeating: "abandon", count: 24).joined(separator: " ")
        launchRecoveryPhraseImport(phrase: invalidChecksum)
        XCTAssertEqual(app.descendants(matching: .any)["mnemonic.input.23"].value as? String, "abandon")
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertFalse(app.staticTexts["Create passcode"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["Enter recovery phrase"].exists)
        assertRejectedRecoveryLeavesNoWalletAfterRestart()
    }

    private func assertRejectedRecoveryLeavesNoWalletAfterRestart() {
        XCTAssertFalse(app.alerts["Confirm Recovery Network"].exists)
        XCTAssertFalse(app.staticTexts["Customize your Wallet"].exists)
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.buttons["Create New Wallet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Import Existing Wallet"].exists)
        XCTAssertFalse(app.staticTexts["Enter passcode"].exists)
        XCTAssertFalse(app.buttons["wallet.switch"].exists)
    }

    func testCancelledImportLeavesNoWallet() {
        launchRecoveryPhraseImport(phrase: fixtureMnemonic)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.08)).tap()
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.buttons["Create New Wallet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Import Existing Wallet"].exists)
    }

    func testCreateWalletCompletesAndPersistsAcrossRelaunch() {
        createNativeWalletToHome()

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
    }

    func testUnsupportedLaunchDeepLinkCannotEscapeV1Tabs() {
        importFixtureWalletToHome()
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_UI_TEST_DEEP_LINK"] = "toswallet://swap?from=TON&to=USDT"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
        for forbidden in ["Swap", "USDT", "TRC20", "Jetton", "NFT", "Browser"] {
            XCTAssertFalse(app.staticTexts[forbidden].exists)
        }
    }

    func testReceiveOpensNativeTOSAddressWithoutDeferredAssets() {
        importFixtureWalletToHome()

        let receive = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Receive")
        ).firstMatch
        receive.tap()

        let receiveTitle = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Receive TOS")
        ).firstMatch
        XCTAssertTrue(receiveTitle.waitForExistence(timeout: 10))
        let address = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[UE]Q[A-Za-z0-9_-]{46}")
        ).firstMatch
        XCTAssertTrue(address.exists)
        let qrCode = app.images["receive.qrCode"]
        XCTAssertTrue(qrCode.waitForExistence(timeout: 10))
        let qrImage = CIImage(image: qrCode.screenshot().image)
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let payload = qrImage.flatMap {
            detector?.features(in: $0).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
        }
        XCTAssertEqual(payload, "tos://transfer/\(address.label)", "The rendered QR must open this TOS app with the exact receive address")
        let copy = app.descendants(matching: .any)["Copy"]
        XCTAssertTrue(copy.exists)
        copy.tap()
        XCTAssertTrue(app.staticTexts["Copied"].waitForExistence(timeout: 5))
        let copyResult = app.descendants(matching: .any)["receive.copy.result"]
        XCTAssertTrue(copyResult.waitForExistence(timeout: 5))
        XCTAssertEqual(copyResult.value as? String, address.label)
        let share = app.descendants(matching: .any)["receive.share"]
        XCTAssertTrue(share.exists)
        retainScreenshot(named: "Native TOS Receive")
        share.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5))
        XCTAssertEqual(share.value as? String, address.label)
        for unsupported in ["TRC20", "Jetton", "NFT", "TON"] {
            XCTAssertFalse(app.staticTexts[unsupported].exists, "Unsupported receive asset is visible: \(unsupported)")
        }
        assertReachableControlsAreAccessible()
    }

    func testWrongPasscodePreservesWalletAndCorrectPasscodeStillUnlocks() {
        createNativeWalletToHome()

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        for attempt in 1...5 {
            enterPasscode("9999")
            XCTAssertTrue(
                app.staticTexts["Enter passcode"].waitForExistence(timeout: 5),
                "Wallet unlocked or lost its retry state after wrong attempt \(attempt)"
            )
        }
        enterPasscode("1234")
        assertNativeWalletHome()
    }

    func testRecoveryPhraseInSettingsRequiresCorrectPasscode() {
        launchRecoveryPhraseImport(phrase: fixtureMnemonic)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.descendants(matching: .any)["Continue"].tap()
        assertNativeWalletHome()

        openSettings()
        app.cells["settings.BackupItem"].tap()
        XCTAssertTrue(app.staticTexts["Backup"].waitForExistence(timeout: 10))
        let showPhrase = app.cells.containing(.staticText, identifier: "Show Recovery Phrase").firstMatch
        XCTAssertTrue(showPhrase.waitForExistence(timeout: 5))
        showPhrase.tap()
        XCTAssertTrue(app.staticTexts["Attention"].waitForExistence(timeout: 5))
        app.descendants(matching: .any)["Continue"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("9999")
        XCTAssertFalse(app.descendants(matching: .any)["recovery.word.1"].exists)
        XCTAssertTrue(app.staticTexts["Enter passcode"].exists)
        let passcodeReset = expectation(description: "Wrong-passcode animation resets")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { passcodeReset.fulfill() }
        wait(for: [passcodeReset], timeout: 2)
        enterPasscode("1234")

        XCTAssertTrue(app.staticTexts["Recovery phrase"].waitForExistence(timeout: 10))
        let expectedWords = fixtureMnemonic.split(separator: " ").map(String.init)
        for (offset, expectedWord) in expectedWords.enumerated() {
            let word = app.descendants(matching: .any)["recovery.word.\(offset + 1)"]
            XCTAssertTrue(word.exists)
            XCTAssertEqual(word.value as? String, expectedWord)
        }
    }

    func testSendOpensNativeTOSFormWithoutDeferredAssetSelector() {
        createNativeWalletToHome()

        app.descendants(matching: .any)["Send"].tap()
        XCTAssertTrue(app.staticTexts["Send"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["Address or name"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Amount"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Comment"].exists)
        for unsupported in ["TRC20", "Jetton", "NFT", "Token"] {
            XCTAssertFalse(app.staticTexts[unsupported].exists, "Unsupported send asset is visible: \(unsupported)")
        }
        assertReachableControlsAreAccessible()
    }

    func testSendRejectsInvalidAddressAndAcceptsFixtureAddress() {
        createNativeWalletToHome()
        app.descendants(matching: .any)["Send"].tap()
        XCTAssertTrue(app.staticTexts["Send"].waitForExistence(timeout: 10))

        let recipient = app.textViews["Address or name"]
        let amount = app.textFields["Amount"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        recipient.typeText("invalid-address")
        amount.tap()
        XCTAssertTrue(app.staticTexts["Invalid wallet address."].waitForExistence(timeout: 5))

        let validAddress = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU"
        recipient.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        recipient.typeText(validAddress)
        XCTAssertEqual(recipient.value as? String, validAddress)
        amount.tap()
        let invalidError = app.staticTexts["Invalid wallet address."]
        let errorRemoved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == false"),
            object: invalidError
        )
        XCTAssertEqual(XCTWaiter.wait(for: [errorRemoved], timeout: 10), .completed)
        XCTAssertFalse(
            app.staticTexts["TOS node unavailable. Pull to retry."].exists,
            "Recipient validation must not mark a reachable node as unavailable"
        )
    }

    func testSendPasteButtonsUseExactRecipientAndComment() {
        importFixtureWalletToHome()
        app.descendants(matching: .any)["Send"].tap()

        let recipient = app.textViews["Address or name"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        XCTAssertEqual(recipient.value as? String, "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU")
        app.descendants(matching: .any)["send.comment.paste"].tap()
        XCTAssertEqual(app.textViews["Comment"].value as? String, "TOS automated transfer")
    }

    func testNativeCommentUTF8ByteBoundary() {
        importFixtureWalletToHome(comment: String(repeating: "a", count: 120))
        app.descendants(matching: .any)["Send"].tap()
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        replaceText(in: app.textFields["Amount"], with: "1")
        app.descendants(matching: .any)["send.comment.paste"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()

        let continueButton = app.buttons["send.continue"]
        XCTAssertTrue(waitForEnabled(continueButton, expected: true))

        replaceText(in: app.textViews["Comment"], with: String(repeating: "a", count: 121))
        XCTAssertTrue(app.staticTexts["Comment must be 120 UTF-8 bytes or fewer."].waitForExistence(timeout: 5))
        assertCannotContinue(continueButton: continueButton, amountField: app.textFields["Amount"])
    }

    func testNativeSendAmountBoundaries() throws {
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let currentBalance = try rpcBalance(address: sender)
        importFixtureWalletToHome()
        app.descendants(matching: .any)["Send"].tap()
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        let amount = app.textFields["Amount"]
        let continueButton = app.buttons["send.continue"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))

        replaceText(in: amount, with: "1")
        XCTAssertTrue(waitForEnabled(continueButton, expected: true))
        replaceText(in: amount, with: "1.25")
        XCTAssertTrue(waitForEnabled(continueButton, expected: true))
        replaceText(in: amount, with: "0")
        assertCannotContinue(continueButton: continueButton, amountField: amount)
        replaceText(in: amount, with: formatNanoTOS(currentBalance + 1))
        assertCannotContinue(continueButton: continueButton, amountField: amount)
        replaceText(in: amount, with: "0.0000000001")
        assertCannotContinue(continueButton: continueButton, amountField: amount)
        replaceText(in: amount, with: "999999999999999999999999999999999999")
        assertCannotContinue(continueButton: continueButton, amountField: amount)
        replaceText(in: amount, with: "-1")
        XCTAssertFalse((amount.value as? String)?.contains("-") == true)
    }

    func testMaxAmountUsesSendAllFeeSemantics() throws {
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let balance = try rpcBalance(address: sender)
        importFixtureWalletToHome()
        app.descendants(matching: .any)["Send"].tap()
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        let maxButton = app.descendants(matching: .any)["send.amount.max"]
        XCTAssertTrue(maxButton.waitForExistence(timeout: 10))
        maxButton.tap()
        XCTAssertEqual(app.textFields["Amount"].value as? String, formatDisplayTOS(balance))

        app.descendants(matching: .any)["Continue"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Confirm action"].waitForExistence(timeout: 20))
        let fee = app.descendants(matching: .any)["confirmation.fee"]
        XCTAssertTrue(fee.waitForExistence(timeout: 10))
        XCTAssertFalse(fee.staticTexts["?"].exists)
        app.descendants(matching: .any)["Close"].firstMatch.tap()
        XCTAssertEqual(try rpcBalance(address: sender), balance)
    }

    func testInsufficientBalanceAndFeeAreRejectedSafely() throws {
        createNativeWalletToHome()
        app.descendants(matching: .any)["Send"].tap()
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        replaceText(in: app.textFields["Amount"], with: "1")
        XCTAssertTrue(app.staticTexts["Insufficient balance"].waitForExistence(timeout: 5))
        assertCannotContinue(
            continueButton: app.descendants(matching: .any)["Continue"].firstMatch,
            amountField: app.textFields["Amount"]
        )

        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let balance = try rpcBalance(address: sender)
        importFixtureWalletToHome()
        app.descendants(matching: .any)["Send"].tap()
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        replaceText(in: app.textFields["Amount"], with: formatNanoTOS(balance - 1))
        app.descendants(matching: .any)["Continue"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Confirm action"].waitForExistence(timeout: 20))
        let insufficientFunds = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Insufficient Funds")
        ).firstMatch
        if !insufficientFunds.waitForExistence(timeout: 20) {
            let sliderStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.91))
            let sliderEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.91))
            sliderStart.press(forDuration: 0.2, thenDragTo: sliderEnd)
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 3) {
                enterPasscode("1234")
            }
        }
        if !insufficientFunds.waitForExistence(timeout: 20) {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Insufficient fee hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Insufficient-fee transfer did not expose the safe error")
        }
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "blockchain fees")
        ).firstMatch.exists)
        XCTAssertEqual(try rpcBalance(address: sender), balance)
    }

    func testNativeSendConfirmationShowsExactValuesAndCancelDoesNotBroadcast() throws {
        let faucet = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU"
        let balanceBefore = try rpcBalance(address: faucet)
        importFixtureWalletToHome()
        app.descendants(matching: .any)["Send"].tap()

        let recipient = app.textViews["Address or name"]
        let amount = app.textFields["Amount"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        recipient.typeText(faucet)
        amount.tap()
        amount.typeText("1.25")
        let comment = app.textViews["Comment"]
        comment.tap()
        comment.typeText("TOS automated transfer")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()

        let continueButton = app.buttons["send.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10))
        XCTAssertTrue(continueButton.isEnabled)
        continueButton.tap()

        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "1.25", "TOS")
        ).firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", faucet)
        ).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["TOS automated transfer"].exists)
        let fee = app.descendants(matching: .any)["confirmation.fee"]
        XCTAssertTrue(fee.waitForExistence(timeout: 10))
        XCTAssertTrue(fee.staticTexts["Fee"].exists)
        XCTAssertTrue(fee.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@ AND label != %@", "TOS", "?")
        ).firstMatch.exists)
        assertReachableControlsAreAccessible()

        app.descendants(matching: .any)["Close"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Send"].waitForExistence(timeout: 10))
        XCTAssertEqual(try rpcBalance(address: faucet), balanceBefore)
    }

    func testPasscodeSignsBroadcastsAndReconcilesNativeTransfer() throws {
        let transferComment = "TOS 星河 🚀"
        let faucet = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU"
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let faucetBefore = try rpcBalance(address: faucet)
        let senderBefore = try rpcBalance(address: sender)
        let eventsBefore = try rpcEventIDs(address: sender)
        importFixtureWalletToHome(comment: transferComment)
        app.descendants(matching: .any)["Send"].tap()

        let recipient = app.textViews["Address or name"]
        let amount = app.textFields["Amount"]
        XCTAssertTrue(recipient.waitForExistence(timeout: 5))
        recipient.typeText(faucet)
        amount.tap()
        amount.typeText("0.5")
        let comment = app.textViews["Comment"]
        app.descendants(matching: .any)["send.comment.paste"].tap()
        XCTAssertEqual(comment.value as? String, transferComment)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        let continueButton = app.buttons["send.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10))
        XCTAssertTrue(continueButton.isEnabled)
        continueButton.tap()

        XCTAssertTrue(app.staticTexts["Confirm action"].waitForExistence(timeout: 20))
        let sliderStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.91))
        let sliderEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.91))
        sliderStart.press(forDuration: 0.2, thenDragTo: sliderEnd)
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")

        XCTAssertTrue(waitForBalance(address: faucet, timeout: 30) { $0 >= faucetBefore + 500_000_000 })
        XCTAssertTrue(waitForBalance(address: sender, timeout: 30) { $0 < senderBefore - 500_000_000 })
        let eventsAfter = try rpcEventIDs(address: sender)
        let newEvents = eventsAfter.subtracting(eventsBefore)
        XCTAssertEqual(newEvents.count, 1)
        let eventID = try XCTUnwrap(newEvents.first)
        XCTAssertEqual(try rpcEventComment(address: sender, eventID: eventID), transferComment)
        let eventMetadata = try rpcEventMetadata(address: sender, eventID: eventID)
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 15))
        let historyAmount = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "0.5", "TOS")
        ).firstMatch
        XCTAssertTrue(historyAmount.waitForExistence(timeout: 20))
        historyAmount.tap()
        XCTAssertTrue(app.staticTexts[transferComment].waitForExistence(timeout: 10))
        let recipientAddress = app.staticTexts["Uf8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAG3R"]
        if !recipientAddress.exists {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Native event details hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(recipientAddress.exists)
        let feeItem = app.descendants(matching: .any)["history.details.fee"]
        XCTAssertTrue(feeItem.waitForExistence(timeout: 5))
        XCTAssertTrue(feeItem.staticTexts["Fee"].exists)
        XCTAssertTrue(feeItem.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "TOS")
        ).firstMatch.exists)
        let detailsDateFormatter = DateFormatter()
        detailsDateFormatter.locale = Locale.current
        detailsDateFormatter.dateFormat = "HH:mm"
        let expectedTimestamp = detailsDateFormatter.string(from: Date(timeIntervalSince1970: eventMetadata.timestamp))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", expectedTimestamp)
        ).firstMatch.exists)
        assertReachableControlsAreAccessible()
    }

    func testLostBroadcastResponseDoesNotDuplicateNativeTransfer() throws {
        let faucet = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU"
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let faucetBefore = try rpcBalance(address: faucet)
        let eventsBefore = try rpcEventIDs(address: sender)
        importFixtureWalletToHome(comment: "lost response")
        openNativeSendConfirmation(amount: "0.25")
        try setProxyMode("drop_broadcast_response", resetCounts: true)
        confirmNativeTransferWithPasscode()

        XCTAssertTrue(waitForBalance(address: faucet, timeout: 30) { $0 >= faucetBefore + 250_000_000 })
        XCTAssertTrue(
            waitForBroadcastCount(greaterThan: 0),
            "Proxy did not observe a native broadcast; counts=\((try? proxyCounts()) ?? [:]), endpoint=\(proxyEndpoint)"
        )
        XCTAssertEqual(try broadcastCount(), 1)
        let newEvents = try rpcEventIDs(address: sender).subtracting(eventsBefore)
        XCTAssertEqual(newEvents.count, 1)
        try setProxyMode("normal")
    }

    func testRelaunchReconcilesTransferWithDelayedBroadcastResponse() throws {
        let faucet = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU"
        let sender = "UQCIJpqaXsswJiYI5vuG-K49U06Md9WprgFAzlIXGWoM_oQG"
        let faucetBefore = try rpcBalance(address: faucet)
        let eventsBefore = try rpcEventIDs(address: sender)
        importFixtureWalletToHome(comment: "relaunch pending")
        openNativeSendConfirmation(amount: "0.3")
        try setProxyMode("delay_broadcast_response", resetCounts: true)
        confirmNativeTransferWithPasscode()
        XCTAssertTrue(app.descendants(matching: .any)["process.state.processing"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForBroadcastCount(greaterThan: 0, timeout: 10))

        app.terminate()
        try setProxyMode("normal")
        XCTAssertTrue(waitForBalance(address: faucet, timeout: 30) { $0 >= faucetBefore + 300_000_000 })
        let newEvents = try rpcEventIDs(address: sender).subtracting(eventsBefore)
        XCTAssertEqual(newEvents.count, 1)

        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 30))
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "0.3", "TOS")
        ).firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(try rpcEventIDs(address: sender).subtracting(eventsBefore).count, 1)
    }

    func testNewWalletShowsZeroNativeTOSBalance() {
        createNativeWalletToHome()

        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label MATCHES[c] %@", "0([.,]0+)? TOS")
        ).firstMatch.waitForExistence(timeout: 10))
        for unsupported in ["TON", "TRX", "USDT", "Jetton", "NFT"] {
            XCTAssertFalse(app.staticTexts[unsupported].exists, "Unsupported V1 asset is visible: \(unsupported)")
        }

        app.descendants(matching: .any)["History"].tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Your history")
        ).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Make your first transaction!"].exists)
        for unsupported in ["TRON", "Jetton", "NFT", "DApp", "Spam"] {
            XCTAssertFalse(app.staticTexts[unsupported].exists, "Unsupported V1 history entry is visible: \(unsupported)")
        }
        assertReachableControlsAreAccessible()
    }

    func testSettingsNavigationAndV1Inventory() {
        createNativeWalletToHome()

        let settings = app.descendants(matching: .any)["wallet.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()

        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.cells["settings.BackupItem"].exists)
        XCTAssertTrue(app.cells["settings.RPCNodeItem"].exists)
        XCTAssertTrue(app.cells["settings.SignOutIdentifier"].exists)
        XCTAssertTrue(app.cells["settings.LegalItem"].exists)

        for unsupported in ["Swap", "Staking", "Battery", "Connected Apps", "Notifications", "Currency", "Security", "Change Passcode", "TRON"] {
            XCTAssertFalse(app.staticTexts[unsupported].exists, "Unsupported V1 setting is visible: \(unsupported)")
        }
        for identifier in ["SecurityItem", "Notifications item", "CurrencyItem"] {
            XCTAssertFalse(app.cells["settings.\(identifier)"].exists)
        }
        assertReachableControlsAreAccessible()

        app.descendants(matching: .any)["settings.back"].tap()
        assertNativeWalletHome()
    }

    func testRPCNodeValidationPersistenceAndRestore() throws {
        // This settings journey uses the current Quantum creation path. Missing
        // trusted test-chain inputs must fail this selected test, never skip it.
        for key in ["TOS_QUANTUM_GLOBAL_ID", "TOS_QUANTUM_ROOT_HASH", "TOS_QUANTUM_FILE_HASH"] {
            let value = try XCTUnwrap(ProcessInfo.processInfo.environment[key], "Missing trusted test-chain input: \(key)")
            guard !value.isEmpty else {
                XCTFail("Empty trusted test-chain input: \(key)")
                return
            }
        }
        try configureLiveQuantumTestNetwork()
        createQuantumWalletWithConfirmedBackupToHome()
        openSettings()
        app.cells["settings.RPCNodeItem"].tap()

        let endpoint = app.textFields["settings.rpc.endpoint"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5))
        replaceNetworkField(in: endpoint, with: "not a valid endpoint")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.alerts["Invalid RPC Node"].waitForExistence(timeout: 5))
        app.alerts["Invalid RPC Node"].buttons["OK"].tap()

        app.cells["settings.RPCNodeItem"].tap()
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5))
        replaceNetworkField(in: endpoint, with: "127.0.0.1:18645/jsonRPC")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["http://127.0.0.1:18645"].waitForExistence(timeout: 5))

        app.terminate()
        app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        try? setProxyMode("normal", resetCounts: true)
        app.launch()
        // Lock screen is optional; Quantum wallets do not need the legacy
        // missing-token login. Keep the same restart handling as payment tests.
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 2) {
            enterPasscode("1234")
        }
        assertNativeWalletHome()
        XCTAssertTrue(waitForAnyProxyCount(greaterThan: 0))
        openSettings()
        XCTAssertTrue(app.staticTexts["http://127.0.0.1:18645"].waitForExistence(timeout: 5))

        app.cells["settings.RPCNodeItem"].tap()
        app.buttons["Restore Default"].firstMatch.tap()
        // This UI target is a Debug simulator app. With no launch override,
        // removing the custom value restores the bundled Debug endpoint.
        let defaultEndpoint = "http://127.0.0.1:18545"
        XCTAssertTrue(app.staticTexts[defaultEndpoint].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 2) {
            enterPasscode("1234")
        }
        assertNativeWalletHome()
        openSettings()
        XCTAssertTrue(app.staticTexts[defaultEndpoint].waitForExistence(timeout: 5))
    }

    func testDeleteWalletRequiresAcknowledgementAndCanBeCancelled() {
        createNativeWalletToHome()
        openSettings()
        app.cells["settings.SignOutIdentifier"].tap()

        XCTAssertTrue(app.staticTexts["Sign Out"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["settings.delete.confirm"].isEnabled)
        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        assertNativeWalletHome()
    }

    func testDeletingLastWalletReturnsToCleanOnboarding() {
        createNativeWalletToHome()
        openSettings()
        app.cells["settings.SignOutIdentifier"].tap()

        let acknowledge = app.descendants(matching: .any)["settings.delete.acknowledge"]
        XCTAssertTrue(acknowledge.waitForExistence(timeout: 5))
        acknowledge.tap()
        let confirm = app.descendants(matching: .any)["settings.delete.confirm"]
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()

        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.buttons["Create New Wallet"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Import Existing Wallet"].exists)

        app.terminate()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.buttons["Create New Wallet"].waitForExistence(timeout: 10))
    }

    func testLegalInventoryUsesApprovedTOSBranding() {
        createNativeWalletToHome()
        openSettings()
        app.cells["settings.LegalItem"].tap()

        XCTAssertTrue(app.staticTexts["Legal"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.cells["settings.termsOfServiceIdentifier"].exists)
        XCTAssertTrue(app.cells["settings.privacyPolicyIdentifier"].exists)
        XCTAssertTrue(app.cells["settings.montserratFontIdentifier"].exists)
        XCTAssertTrue(app.staticTexts["Terms of service"].exists)
        XCTAssertTrue(app.staticTexts["Privacy policy"].exists)
        assertReachableControlsAreAccessible()
    }

    private func replaceNetworkField(in field: XCUIElement, with value: String) {
        field.tap()
        if let current = field.value as? String, !current.isEmpty {
            let clear = field.buttons.firstMatch
            XCTAssertTrue(clear.waitForExistence(timeout: 5), "Network fields must expose their clear action")
            clear.tap()
            // Clearing an alert field can move keyboard focus during its update.
            // Reacquire it before typing, while retaining the exact-value assertion.
            field.tap()
        }
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value)
    }

    private func configureLiveQuantumTestNetwork() throws {
        let environment = ProcessInfo.processInfo.environment
        let fields = [("Network ID", "TOS_QUANTUM_GLOBAL_ID"),
                      ("Genesis root hash", "TOS_QUANTUM_ROOT_HASH"),
                      ("Genesis file hash", "TOS_QUANTUM_FILE_HASH")]
        guard fields.allSatisfy({ !(environment[$0.1] ?? "").isEmpty }) else {
            throw XCTSkip("Requires an independently provisioned live Quantum test-chain anchor")
        }
        let configure = app.buttons["onboarding.configureNode"]
        XCTAssertTrue(configure.waitForExistence(timeout: 15)); configure.tap()
        let quantum = app.alerts["RPC Node"].buttons["settings.rpc.quantumNetwork"].firstMatch
        XCTAssertTrue(quantum.waitForExistence(timeout: 5)); quantum.tap()
        XCTAssertTrue(app.alerts["Trusted Quantum Network"].waitForExistence(timeout: 5))
        for (name, key) in fields {
            let field = app.textFields[name]
            XCTAssertTrue(field.exists)
            replaceNetworkField(in: field, with: try XCTUnwrap(environment[key]))
            XCTAssertEqual(field.value as? String, environment[key])
        }
        app.alerts["Trusted Quantum Network"].buttons["Save"].tap()
        XCTAssertFalse(app.alerts["Invalid Network Configuration"].waitForExistence(timeout: 1))
        // The application's explicit RPC setting is separate from the test transport URL.
        configure.tap()
        let endpoint = app.textFields["settings.rpc.endpoint"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 5))
        replaceNetworkField(in: endpoint, with: try XCTUnwrap(environment["TOS_UI_RPC_URL"]))
        XCTAssertEqual(endpoint.value as? String, environment["TOS_UI_RPC_URL"])
        app.alerts["RPC Node"].buttons["settings.rpc.save"].firstMatch.tap()
        XCTAssertFalse(app.alerts["Invalid RPC Node"].waitForExistence(timeout: 1))
    }

    @discardableResult
    private func createQuantumWalletWithConfirmedBackupToHome(suite: String? = nil) -> String {
        openCreatePasscode()
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        let next = app.descendants(matching: .any)["Continue"].firstMatch
        // Creation authenticates the network before persisting protected keys.
        // Wait for that asynchronous result, and surface a real failure directly.
        let failure = app.alerts["Wallet creation failed"]
        let creationFinished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            next.exists || failure.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [creationFinished], timeout: 60), .completed)
        if failure.exists {
            XCTFail("Quantum creation failed: " + failure.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
            return ""
        }
        XCTAssertTrue(next.exists)
        if let suite {
            app.buttons["quantum.creation.algorithm"].tap()
            app.buttons[suite].tap()
        }
        XCTAssertFalse(app.descendants(matching: .any)["Later"].exists,
                       "Quantum creation requires a confirmed recovery backup")
        next.tap()
        XCTAssertTrue(app.staticTexts["Recovery phrase"].waitForExistence(timeout: 10))
        var words = [Int: String]()
        for index in 1...24 {
            let word = app.descendants(matching: .any)["recovery.word.\(index)"]
            XCTAssertTrue(word.exists)
            guard let value = word.value as? String, !value.isEmpty else {
                XCTFail("Recovery word is missing"); return ""
            }
            words[index] = value
        }
        next.tap()
        XCTAssertTrue(app.staticTexts["Backup Check"].waitForExistence(timeout: 10))
        let challenges = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "backup.check.input.")
        ).allElementsBoundByIndex
        XCTAssertEqual(challenges.count, 3)
        for input in challenges {
            guard let index = Int(input.identifier.split(separator: ".").last ?? ""),
                  let word = words[index] else { XCTFail("Invalid backup challenge"); return "" }
            input.tap(); input.typeText(word)
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        next.tap()
        assertNativeWalletHome()
        XCTAssertFalse(app.staticTexts["Back up your recovery phrase"].exists)
        return (1...24).compactMap { words[$0] }.joined(separator: " ")
    }

    private func createNativeWalletToHome() {
        openCreatePasscode()
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")

        let later = app.descendants(matching: .any)["Later"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        later.tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 5))
        let customizeContinue = app.descendants(matching: .any)["Continue"]
        XCTAssertTrue(customizeContinue.waitForExistence(timeout: 10))
        customizeContinue.tap()

        let creationFailure = app.alerts["Wallet creation failed"]
        if creationFailure.waitForExistence(timeout: 2) {
            let message = creationFailure.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
            XCTFail(message)
        }

        assertNativeWalletHome()
    }

    private func importFixtureWalletToHome(comment: String = "TOS automated transfer") {
        launchRecoveryPhraseImport(phrase: fixtureMnemonic, comment: comment)
        app.descendants(matching: .any)["mnemonic.continue"].tap()
        let nativeChoice = app.alerts["Restore TOS Wallet"]
        if nativeChoice.waitForExistence(timeout: 3) {
            XCTAssertTrue(nativeChoice.buttons["Quantum Wallet"].exists)
            nativeChoice.buttons["Classic TOS Wallets"].tap()
        } else {
            let formatChoice = app.alerts["Recovery Phrase Format"]
            XCTAssertTrue(formatChoice.waitForExistence(timeout: 5))
            formatChoice.buttons["Restore Classic TOS Wallets"].tap()
        }
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.descendants(matching: .any)["Continue"].tap()
        assertNativeWalletHome()
    }

    private func completeImportedWalletToHome() {
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Re-enter passcode"].waitForExistence(timeout: 5))
        enterPasscode("1234")
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 10))
        app.descendants(matching: .any)["Continue"].tap()
        assertNativeWalletHome()
    }

    private func assertV1ImportOptionsAreHidden() {
        let unsupportedOptions = [
            "Watch-only Wallet", "Ledger", "Signer", "Keystone", "Testnet", "TRON",
        ]
        for option in unsupportedOptions {
            XCTAssertFalse(app.staticTexts[option].exists, "Unsupported V1 option is visible: \(option)")
        }
    }

    private func enterPasscode(_ passcode: String) {
        for digit in passcode {
            app.buttons[String(digit)].tap()
        }
    }

    private func replaceText(in element: XCUIElement, with value: String) {
        element.tap()
        element.typeKey("a", modifierFlags: .command)
        element.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        element.typeText(value)
    }

    private func pullToRefresh(_ element: XCUIElement) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        start.press(forDuration: 0.2, thenDragTo: end)
    }

    private func formatNanoTOS(_ value: UInt64) -> String {
        let whole = value / 1_000_000_000
        let fraction = String(format: "%09llu", value % 1_000_000_000)
            .replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
        return fraction.isEmpty ? String(whole) : "\(whole).\(fraction)"
    }

    private func formatDisplayTOS(_ value: UInt64) -> String {
        let hundredths = value / 10_000_000
        let whole = hundredths / 100
        let fraction = hundredths % 100
        if fraction == 0 { return String(whole) }
        if fraction % 10 == 0 { return "\(whole).\(fraction / 10)" }
        return String(format: "%llu.%02llu", whole, fraction)
    }

    private func waitForEnabled(_ element: XCUIElement, expected: Bool) -> Bool {
        guard element.waitForExistence(timeout: 5) else { return false }
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in element.exists && element.isEnabled == expected },
            object: element
        )
        let completed = XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
        if !completed {
            retainScreenshot(named: "Continue predicate failure")
            print("Continue state after predicate: exists=\(element.exists), enabled=\(element.exists ? element.isEnabled : false)")
            print(app.debugDescription)
        }
        return completed
    }

    private func assertCannotContinue(continueButton: XCUIElement, amountField: XCUIElement) {
        continueButton.tap()
        XCTAssertTrue(amountField.waitForExistence(timeout: 1), "Invalid amount advanced past the send form")
    }

    private func openNativeSendConfirmation(amount: String) {
        app.descendants(matching: .any)["Send"].tap()
        app.descendants(matching: .any)["send.recipient.paste"].tap()
        replaceText(in: app.textFields["Amount"], with: amount)
        app.descendants(matching: .any)["send.comment.paste"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        let continueButton = app.buttons["send.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 10))
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["Confirm action"].waitForExistence(timeout: 20))
    }

    private func confirmNativeTransferWithPasscode() {
        let sliderStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.91))
        let sliderEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.91))
        sliderStart.press(forDuration: 0.2, thenDragTo: sliderEnd)
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 10))
        enterPasscode("1234")
    }

    private func openCreatePasscode() {
        let create = app.buttons["Create New Wallet"]
        XCTAssertTrue(create.waitForExistence(timeout: 15))
        create.tap()
        XCTAssertTrue(app.staticTexts["Create passcode"].waitForExistence(timeout: 5))
    }

    private func launchOnboarding(appearance: String, contentSize: String) {
        app.terminate()
        app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "1"
        app.launchEnvironment["TOS_RPC_URL"] = ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"]
            ?? "http://127.0.0.1:18645"
        app.launchArguments += [
            "-TKThemeIdentifier", appearance.lowercased(),
            "-UIPreferredContentSizeCategoryName", contentSize,
        ]
        app.launch()
    }

    private func assertOnboardingAppearance(
        _ image: UIImage,
        appearance: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let cgImage = image.cgImage,
              let sample = cgImage.cropping(to: CGRect(
                x: CGFloat(cgImage.width / 20), y: CGFloat(cgImage.height / 10), width: 1, height: 1
              ))
        else {
            return XCTFail("Unable to inspect onboarding appearance", file: file, line: line)
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        let brightness = pixel.withUnsafeMutableBytes { bytes -> Int? in
            guard let context = CGContext(
                data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return (Int(bytes[0]) + Int(bytes[1]) + Int(bytes[2])) / 3
        }
        guard let brightness else {
            return XCTFail("Unable to sample onboarding appearance", file: file, line: line)
        }
        if appearance == "Light" {
            XCTAssertGreaterThan(brightness, 200, "The Light app theme must actually render a light background", file: file, line: line)
        } else {
            XCTAssertLessThan(brightness, 80, "The Dark app theme must actually render a dark background", file: file, line: line)
        }
    }

    private func assertVisibleNodeTitle(
        _ image: UIImage,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let cgImage = image.cgImage else {
            return XCTFail("Unable to inspect the visible node action", file: file, line: line)
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.customWords = ["TOS"]
        do {
            try VNImageRequestHandler(cgImage: cgImage).perform([request])
            let visibleTitle = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ")
                .lowercased()
                .filter { $0.isLetter }
            XCTAssertEqual(visibleTitle, "configuretosnode", "The rendered node title must be complete", file: file, line: line)
        } catch {
            XCTFail("Unable to recognize the visible node title: \(error)", file: file, line: line)
        }
    }

    private func assertVisibleElementsFitWindow(
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        let types: [XCUIElement.ElementType] = [.button, .staticText, .textField, .secureTextField]
        for type in types {
            for element in app.descendants(matching: type).allElementsBoundByIndex where element.isHittable {
                XCTAssertGreaterThan(element.frame.width, 0, file: file, line: line)
                XCTAssertGreaterThan(element.frame.height, 0, file: file, line: line)
                XCTAssertTrue(
                    window.contains(element.frame),
                    "\(type) is clipped at \(element.frame) outside \(window): \(element.label)",
                    file: file,
                    line: line
                )
            }
        }
    }

    private func assertScreenshotHasReadableContrast(
        _ image: UIImage,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let cgImage = image.cgImage,
              let data = cgImage.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data)
        else {
            return XCTFail("Unable to inspect screenshot pixels", file: file, line: line)
        }
        let bytesPerPixel = max(cgImage.bitsPerPixel / 8, 1)
        var minimum = 255
        var maximum = 0
        let step = max(cgImage.width / 80, 1)
        for y in stride(from: 0, to: cgImage.height, by: step) {
            for x in stride(from: 0, to: cgImage.width, by: step) {
                let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
                let red = Int(bytes[offset])
                let green = Int(bytes[offset + min(1, bytesPerPixel - 1)])
                let blue = Int(bytes[offset + min(2, bytesPerPixel - 1)])
                let luminance = (red * 299 + green * 587 + blue * 114) / 1000
                minimum = min(minimum, luminance)
                maximum = max(maximum, luminance)
            }
        }
        XCTAssertLessThan(minimum, 80, file: file, line: line)
        XCTAssertGreaterThan(maximum, 175, file: file, line: line)
        XCTAssertGreaterThan(maximum - minimum, 120, file: file, line: line)
    }

    private func openRecoveryPhraseImport() {
        let importWallet = app.buttons["Import Existing Wallet"]
        XCTAssertTrue(importWallet.waitForExistence(timeout: 15))
        importWallet.tap()
        let existingWallet = app.cells.containing(.staticText, identifier: "Existing Wallet").firstMatch
        XCTAssertTrue(existingWallet.waitForExistence(timeout: 5))
        existingWallet.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Enter recovery phrase"].waitForExistence(timeout: 5))
    }

    private func launchRecoveryPhraseImport(
        phrase: String,
        comment: String = "TOS automated transfer",
        recipient: String = "Ef8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAU",
        configureQuantumNetwork: Bool = false,
        additionalEnvironment: [String: String] = [:]
    ) {
        app.terminate()
        app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "1"
        app.launchEnvironment["TOS_UI_TEST_PASTEBOARD"] = phrase
        app.launchEnvironment["TOS_UI_TEST_SEND_RECIPIENT"] = recipient
        app.launchEnvironment["TOS_UI_TEST_SEND_COMMENT"] = comment
        app.launchEnvironment["TOS_RPC_URL"] = ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"]
            ?? "http://127.0.0.1:18645"
        app.launchEnvironment.merge(additionalEnvironment) { _, new in new }
        app.launch()
        if configureQuantumNetwork {
            do { try configureLiveQuantumTestNetwork() }
            catch { XCTFail("Could not configure the cold recovery network: \(error)"); return }
        }
        openRecoveryPhraseImport()
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 5) {
            let firstWord = app.textFields["mnemonic.input.0"]
            XCTAssertTrue(firstWord.waitForExistence(timeout: 10))
            firstWord.tap()
        }
        XCTAssertTrue(keyboard.waitForExistence(timeout: 15))
        // A fresh iOS keyboard can show its system slide-typing introduction.
        // Dismiss only that identified keyboard panel; the actual paste control
        // must still pass the original visibility/geometry check below.
        let slideTypingTip = keyboard.staticTexts["Speed up your typing by sliding your finger across the letters to compose a word."]
        if slideTypingTip.waitForExistence(timeout: 1) {
            let continueTyping = keyboard.buttons["Continue"]
            XCTAssertTrue(continueTyping.isHittable, "The identified system keyboard introduction must expose its Continue action")
            retainScreenshot(named: "System slide typing introduction before recovery import")
            continueTyping.tap()
        }
        let paste = app.descendants(matching: .any)["mnemonic.paste"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keyboard.exists && paste.isHittable && paste.frame.maxY <= keyboard.frame.minY
        }, object: nil)
        let readyResult = XCTWaiter.wait(for: [ready], timeout: 5)
        if readyResult != .completed {
            let diagnostic = XCTAttachment(string: app.debugDescription)
            diagnostic.name = "recovery-paste-readiness-hierarchy"; diagnostic.lifetime = .keepAlways; add(diagnostic)
        }
        XCTAssertEqual(readyResult, .completed)
        paste.tap()
    }

    private func openSettings() {
        let settings = app.descendants(matching: .any)["wallet.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 10))
    }

    private func assertNativeWalletHome() {
        let send = app.descendants(matching: .any)["Send"]
        guard send.waitForExistence(timeout: 20) else {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Missing wallet home hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Wallet home did not appear")
            return
        }
        let receive = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Receive")
        ).firstMatch
        XCTAssertTrue(receive.waitForExistence(timeout: 5))
        let settings = app.buttons["wallet.settings"]
        XCTAssertTrue(settings.exists, "Wallet home must expose its settings control")
        XCTAssertEqual(settings.label, "Settings")
        let switchWallet = app.buttons["wallet.switch"]
        XCTAssertTrue(switchWallet.exists, "Wallet home must expose its wallet selector")
        XCTAssertEqual(switchWallet.label, "Switch wallet")
        XCTAssertFalse(app.buttons["wallet.scan"].exists)
        XCTAssertFalse(app.buttons["ic qr viewfinder thin 28"].exists)
        XCTAssertFalse(app.staticTexts["Enable transaction notifications"].exists)
        XCTAssertFalse(app.staticTexts["Biometry unavailable"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Wallet"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["History"].exists)
        for unsupported in ["Scan", "Swap", "Buy", "Stake", "Browser", "Collectibles"] {
            XCTAssertFalse(app.buttons[unsupported].exists, "Unsupported V1 home action is visible: \(unsupported)")
            XCTAssertFalse(app.staticTexts[unsupported].exists, "Unsupported V1 tab is visible: \(unsupported)")
        }
        assertReachableControlsAreAccessible()
        retainScreenshot(named: "Wallet home")
    }

    private func retainScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertReachableControlsAreAccessible(
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let forbiddenCopy = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label MATCHES[c] %@",
                ".*(^|[^A-Za-z])(TON|TosWallet|TRON|TRC20|Jetton|NFT|Swap|Staking|Buy|DApp|TonConnect)([^A-Za-z]|$).*"
            )
        )
        XCTAssertEqual(
            forbiddenCopy.count,
            0,
            "Reachable V1 screen exposes inherited or deferred product copy: \(forbiddenCopy.allElementsBoundByIndex.map(\.label))",
            file: file,
            line: line
        )

        let controlTypes: [XCUIElement.ElementType] = [
            .button, .textField, .secureTextField, .link, .switch,
        ]
        let keyboard = app.keyboards.firstMatch
        let keyboardFrame = keyboard.exists ? keyboard.frame : .null
        for type in controlTypes {
            for element in app.descendants(matching: type).allElementsBoundByIndex where element.isHittable {
                if keyboardFrame.intersects(element.frame) {
                    continue
                }
                let hasIdentifier = !element.identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasLabel = !element.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                XCTAssertTrue(
                    hasIdentifier || hasLabel,
                    "Reachable \(type) has no accessibility identifier or label: \(element)",
                    file: file,
                    line: line
                )
            }
        }
    }

    private func rpcResult(method: String, params: [String: Any]) throws -> [String: Any] {
        let endpoint = ProcessInfo.processInfo.environment["TOS_LIVE_RPC_URL"] ?? "http://127.0.0.1:18545"
        let url = try XCTUnwrap(URL(string: endpoint + "/jsonRPC"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        let data = try synchronousData(request: request, description: "TOS RPC \(method)")
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(envelope["result"] as? [String: Any])
    }

    private func assertActiveLegacyCounter(address: String, expected: UInt32) {
        do {
            let snapshot = try rpcResult(method: "getAddressInformation", params: ["address": address])
            XCTAssertEqual(snapshot["state"] as? String, "active")
            let information = try rpcResult(method: "getWalletInformation", params: ["address": address])
            XCTAssertEqual(information["wallet"] as? Bool, false, "Exercise the node's actual legacy classification gap")
            XCTAssertTrue(information["seqno"] is NSNull)
            // An independent VM getter is test evidence only. The production
            // compatibility reader binds code/data from one raw snapshot.
            let getter = try rpcResult(method: "runGetMethod", params: ["address": address, "method": "seqno", "stack": []])
            XCTAssertEqual((getter["exit_code"] as? NSNumber)?.intValue, 0)
            XCTAssertEqual(getter["stack"] as? [[String]], [["num", String(expected)]])
        } catch { XCTFail("Failed to verify active legacy state: \(error)") }
    }

    private func assertLegacyTransferEvent(address: String, eventID: String, amount: UInt64, comment: String) throws {
        let event = try rpcResult(method: "getAccountEvent", params: ["address": address, "event_id": eventID])
        let transfers = try XCTUnwrap(event["transfers"] as? [[String: Any]])
        XCTAssertEqual(transfers.count, 1)
        let transfer = try XCTUnwrap(transfers.first)
        XCTAssertEqual(transfer["direction"] as? String, "outgoing")
        XCTAssertEqual(transfer["source"] as? String, "EQCJFahawZUzYka4uzFTeWns-oQNfoa0VNVOAn8e8BJnXKub")
        XCTAssertEqual(transfer["destination"] as? String, "EQBKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSnAa")
        XCTAssertEqual(transfer["amount"] as? String, String(amount))
        XCTAssertEqual(transfer["comment"] as? String, comment)
        XCTAssertEqual(transfer["bounced"] as? Bool, false)
    }

    private func waitForLegacyEventIDs(address: String, excluding: Set<String>, count: Int) throws -> Set<String> {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let events = try rpcEventIDs(address: address).subtracting(excluding)
            if events.count >= count {
                XCTAssertEqual(events.count, count)
                return events
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        throw LegacyReceiptError.invalid("Timed out waiting for the legacy sender transaction")
    }

    /// Plain, no-code recipients still pay storage fees. Prove the exact message
    /// was credited and subtract only its BOC-bound transaction fee.
    private func assertLegacyRecipientReceipt(
        sender: String, recipient: String, eventID: String, amount: UInt64
    ) throws -> UInt64 {
        let eventParts = eventID.split(separator: ":")
        guard eventParts.count == 2 else { throw LegacyReceiptError.invalid("Malformed sender event ID") }
        let senderTransactions = try legacyRawTransactions(address: sender)
        let senderMatches = senderTransactions.filter { transaction in
            guard let id = transaction["transaction_id"] as? [String: Any],
                  let hash = id["hash"] as? String, let data = Data(base64Encoded: hash) else { return false }
            return id["lt"] as? String == String(eventParts[0])
                && data.map { String(format: "%02x", $0) }.joined() == String(eventParts[1]).lowercased()
        }
        let senderTransaction = try XCTUnwrap(
            senderMatches.count == 1 ? senderMatches.first : nil,
            "Sender event \(eventID) matched \(senderMatches.count) raw transactions; IDs: \(senderTransactions.compactMap { $0["transaction_id"] })"
        )
        let senderReceipt = try LegacyRawReceipt(senderTransaction)
        XCTAssertEqual(senderReceipt.account, try LegacyRawReceipt.addressHash(sender))
        let outgoing = try XCTUnwrap(senderReceipt.outgoing)
        try outgoing.checkInternal(source: sender, destination: recipient, amount: amount)
        let outgoingJSON = try XCTUnwrap(senderTransaction["out_msgs"] as? [[String: Any]])
        XCTAssertEqual(outgoingJSON.count, 1)
        let messageJSON = try XCTUnwrap(outgoingJSON.first)
        XCTAssertEqual(messageJSON["hash"] as? String, outgoing.hash.base64EncodedString())
        XCTAssertEqual(messageJSON["value"] as? String, String(amount))
        XCTAssertEqual(messageJSON["bounced"] as? Bool, false)
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            let matches = try legacyRawTransactions(address: recipient).filter {
                $0["in_msg_hash"] as? String == outgoing.hash.base64EncodedString()
            }
            if !matches.isEmpty {
                XCTAssertEqual(matches.count, 1)
                let transaction = try XCTUnwrap(matches.first)
                let receipt = try LegacyRawReceipt(transaction)
                XCTAssertEqual(receipt.account, try LegacyRawReceipt.addressHash(recipient))
                XCTAssertNil(receipt.outgoing, "A plain recipient must not emit another message")
                let incoming = try XCTUnwrap(receipt.incoming)
                XCTAssertEqual(incoming.hash, outgoing.hash)
                try incoming.checkInternal(source: sender, destination: recipient, amount: amount)
                let incomingJSON = try XCTUnwrap(transaction["in_msg"] as? [String: Any])
                XCTAssertEqual(incomingJSON["hash"] as? String, outgoing.hash.base64EncodedString())
                for key in ["kind", "source", "destination", "value", "created_lt", "created_at"] {
                    XCTAssertEqual(incomingJSON[key] as? NSObject, messageJSON[key] as? NSObject, "Incoming/outgoing \(key) must match")
                }
                XCTAssertEqual(incomingJSON["bounced"] as? Bool, false)
                XCTAssertTrue((transaction["out_msgs"] as? [[String: Any]])?.isEmpty == true)
                guard receipt.fee < amount else { throw LegacyReceiptError.invalid("Recipient fee consumes the gross credit") }
                let proof: [String: Any] = [
                    "sender_event": eventID, "recipient_transaction": transaction["transaction_id"] ?? [:],
                    "message_hash": outgoing.hash.base64EncodedString(), "gross_nanos": String(amount),
                    "recipient_fee_nanos": String(receipt.fee), "net_credit_nanos": String(amount - receipt.fee),
                ]
                let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys]), uniformTypeIdentifier: "public.json")
                attachment.name = "Legacy recipient gross/fee/net receipt"
                attachment.lifetime = .keepAlways
                add(attachment)
                return receipt.fee
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        throw LegacyReceiptError.invalid("No recipient transaction matched the sender outgoing message")
    }

    private func legacyRawTransactions(address: String) throws -> [[String: Any]] {
        let endpoint = ProcessInfo.processInfo.environment["TOS_LIVE_RPC_URL"] ?? "http://127.0.0.1:18545"
        var request = URLRequest(url: try XCTUnwrap(URL(string: endpoint + "/jsonRPC")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "getTransactions", "params": ["address": address, "limit": 100],
        ])
        let data = try synchronousData(request: request, description: "Legacy raw transactions")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(object["result"] as? [[String: Any]])
    }

    private enum LegacyReceiptError: Error { case invalid(String) }

    /// Independent test-only reader for the node's ordinary, root-first, plain
    /// V3 transaction BOCs. This is deliberately not a general-purpose codec.
    private struct LegacyRawReceipt {
        struct Cell {
            let data: [UInt8]
            let bitCount: Int
            let refs: [Int]
            var hash = Data()
            var depth = 0

            func checkInternal(source: String, destination: String, amount: UInt64) throws {
                var bits = Bits(data: data, count: bitCount)
                guard try bits.read(1) == 0, try bits.read(1) == 1,
                      try bits.read(1) == 0, try bits.read(1) == 0 else {
                    throw LegacyReceiptError.invalid("Expected a nonbounceable, nonbounced internal message")
                }
                for address in [source, destination] {
                    guard try bits.read(2) == 2, try bits.read(1) == 0,
                          try bits.read(8) == 0, try bits.bytes(32) == LegacyRawReceipt.addressHash(address) else {
                        throw LegacyReceiptError.invalid("Internal message address does not match")
                    }
                }
                guard try bits.coins() == amount, try bits.read(1) == 0 else {
                    throw LegacyReceiptError.invalid("Internal message amount/currency does not match")
                }
                _ = try bits.coins(); _ = try bits.coins()
                _ = try bits.read(64); _ = try bits.read(32)
                guard try bits.read(1) == 0 else { throw LegacyReceiptError.invalid("Recipient message unexpectedly carries StateInit") }
            }
        }

        struct Bits {
            let data: [UInt8]
            let count: Int
            var position = 0
            mutating func read(_ width: Int) throws -> UInt64 {
                guard (0...64).contains(width), position + width <= count else { throw LegacyReceiptError.invalid("Truncated transaction bits") }
                var result: UInt64 = 0
                for _ in 0..<width {
                    result = (result << 1) | UInt64((data[position / 8] >> (7 - position % 8)) & 1)
                    position += 1
                }
                return result
            }
            mutating func skip(_ width: Int) throws {
                guard width >= 0, position + width <= count else { throw LegacyReceiptError.invalid("Truncated transaction bits") }
                position += width
            }
            mutating func bytes(_ length: Int) throws -> Data {
                var result = Data()
                for _ in 0..<length { result.append(UInt8(try read(8))) }
                return result
            }
            mutating func coins() throws -> UInt64 {
                let length = Int(try read(4))
                guard length <= 8 else { throw LegacyReceiptError.invalid("Transaction fee/value exceeds UInt64") }
                return try read(length * 8)
            }
            var atEnd: Bool { position == count }
        }

        let account: Data
        let fee: UInt64
        let incoming: Cell?
        let outgoing: Cell?

        init(_ transaction: [String: Any]) throws {
            guard let encoded = transaction["data"] as? String, let boc = Data(base64Encoded: encoded),
                  boc.base64EncodedString() == encoded else { throw LegacyReceiptError.invalid("Invalid transaction BOC") }
            let cells = try Self.cells(boc)
            guard let id = transaction["transaction_id"] as? [String: Any],
                  let hash = id["hash"] as? String, Data(base64Encoded: hash) == cells[0].hash,
                  let lt = id["lt"] as? String, let logicalTime = UInt64(lt), String(logicalTime) == lt else {
                throw LegacyReceiptError.invalid("Raw transaction ID is not bound to its BOC")
            }
            var root = Bits(data: cells[0].data, count: cells[0].bitCount)
            guard try root.read(4) == 7 else { throw LegacyReceiptError.invalid("Wrong transaction tag") }
            account = try root.bytes(32)
            guard let accountHex = transaction["account"] as? String,
                  account.map({ String(format: "%02x", $0) }).joined() == accountHex.lowercased(),
                  try root.read(64) == logicalTime else { throw LegacyReceiptError.invalid("Transaction account/LT mismatch") }
            try root.skip(256 + 64 + 32)
            let outCount = Int(try root.read(15))
            try root.skip(4)
            fee = try root.coins()
            guard try root.read(1) == 0, root.atEnd, cells[0].refs.count == 3,
                  let feeText = transaction["fee"] as? String, let jsonFee = UInt64(feeText),
                  String(jsonFee) == feeText, jsonFee == fee else { throw LegacyReceiptError.invalid("BOC and JSON total fee differ") }
            let messages = cells[cells[0].refs[0]]
            var envelope = Bits(data: messages.data, count: messages.bitCount)
            let hasIn = try envelope.read(1) == 1
            let hasOut = try envelope.read(1) == 1
            guard envelope.atEnd, messages.refs.count == (hasIn ? 1 : 0) + (hasOut ? 1 : 0),
                  outCount <= 1, hasOut == (outCount == 1) else { throw LegacyReceiptError.invalid("Unexpected transaction message dictionary") }
            incoming = hasIn ? cells[messages.refs[0]] : nil
            if hasOut {
                let dictionary = cells[messages.refs[hasIn ? 1 : 0]]
                var label = Bits(data: dictionary.data, count: dictionary.bitCount)
                let length: Int
                var key: UInt64 = 0
                if try label.read(1) == 0 {
                    var unary = 0
                    while try label.read(1) == 1 { unary += 1; guard unary <= 15 else { throw LegacyReceiptError.invalid("Invalid short dictionary label") } }
                    length = unary
                    key = try label.read(length)
                } else if try label.read(1) == 0 {
                    length = Int(try label.read(4)); key = try label.read(length)
                } else {
                    let repeated = try label.read(1)
                    length = Int(try label.read(4))
                    key = repeated == 0 ? 0 : 1
                }
                guard length == 15, key == 0, label.atEnd, dictionary.refs.count == 1 else {
                    throw LegacyReceiptError.invalid("Expected exactly outgoing dictionary index zero")
                }
                outgoing = cells[dictionary.refs[0]]
            } else { outgoing = nil }
        }

        static func addressHash(_ address: String) throws -> Data {
            if address.hasPrefix("0:") {
                let hex = Array(address.dropFirst(2))
                guard hex.count == 64 else { throw LegacyReceiptError.invalid("Invalid raw address") }
                var data = Data()
                for index in stride(from: 0, to: 64, by: 2) {
                    guard let byte = UInt8(String(hex[index...index + 1]), radix: 16) else { throw LegacyReceiptError.invalid("Invalid raw address") }
                    data.append(byte)
                }
                return data
            }
            let base64 = address.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            guard let data = Data(base64Encoded: base64), data.count == 36, data[1] == 0 else { throw LegacyReceiptError.invalid("Invalid friendly fixture address") }
            return data.subdata(in: 2..<34)
        }

        private static func cells(_ boc: Data) throws -> [Cell] {
            let bytes = [UInt8](boc)
            guard bytes.count >= 11, bytes.count <= 1_048_576, Array(bytes.prefix(4)) == [0xb5, 0xee, 0x9c, 0x72],
                  (1...4).contains(Int(bytes[4])), (1...4).contains(Int(bytes[5])) else {
                throw LegacyReceiptError.invalid("Unsupported raw transaction BOC header")
            }
            let sizeWidth = Int(bytes[4]), offsetWidth = Int(bytes[5])
            var cursor = 6
            func read(_ width: Int) throws -> Int {
                guard cursor + width <= bytes.count else { throw LegacyReceiptError.invalid("Truncated BOC header/reference") }
                var value = 0
                for _ in 0..<width { value = (value << 8) | Int(bytes[cursor]); cursor += 1 }
                return value
            }
            let count = try read(sizeWidth), roots = try read(sizeWidth), absent = try read(sizeWidth), size = try read(offsetWidth)
            guard (1...4096).contains(count), roots == 1, absent == 0, try read(sizeWidth) == 0,
                  cursor + size == bytes.count else { throw LegacyReceiptError.invalid("Invalid raw transaction BOC lengths/root") }
            var result: [Cell] = []
            for index in 0..<count {
                let d1 = try read(1), d2 = try read(1), length = (d2 + 1) / 2
                guard d1 <= 4, cursor + length <= bytes.count else { throw LegacyReceiptError.invalid("Unsupported/truncated transaction cell") }
                let data = Array(bytes[cursor..<cursor + length]); cursor += length
                let bits: Int
                if d2 % 2 == 0 { bits = length * 8 }
                else {
                    guard let last = data.last, last != 0, last != 128 else { throw LegacyReceiptError.invalid("Invalid transaction top-up bits") }
                    bits = length * 8 - last.trailingZeroBitCount - 1
                }
                var refs: [Int] = []
                for _ in 0..<d1 {
                    let ref = try read(sizeWidth)
                    guard ref > index, ref < count else { throw LegacyReceiptError.invalid("Invalid transaction reference") }
                    refs.append(ref)
                }
                result.append(Cell(data: data, bitCount: bits, refs: refs))
            }
            guard cursor == bytes.count else { throw LegacyReceiptError.invalid("Trailing transaction BOC bytes") }
            for index in result.indices.reversed() {
                let refs = result[index].refs
                let depth = refs.map { result[$0].depth }.max().map { $0 + 1 } ?? 0
                guard depth <= 1023 else { throw LegacyReceiptError.invalid("Excessive transaction cell depth") }
                var representation = Data([UInt8(refs.count), UInt8((result[index].bitCount / 8) + ((result[index].bitCount + 7) / 8))])
                representation.append(contentsOf: result[index].data)
                for ref in refs { representation.append(UInt8(result[ref].depth >> 8)); representation.append(UInt8(result[ref].depth & 255)) }
                for ref in refs { representation.append(result[ref].hash) }
                result[index].hash = Data(SHA256.hash(data: representation)); result[index].depth = depth
            }
            var seen: Set<Int> = [], pending = [0]
            while let index = pending.popLast() { if seen.insert(index).inserted { pending.append(contentsOf: result[index].refs) } }
            guard seen.count == count else { throw LegacyReceiptError.invalid("Unreachable transaction cells") }
            return result
        }
    }

    private func rpcBalance(address: String, endpoint: String? = nil) throws -> UInt64 {
        let endpoint = endpoint ?? ProcessInfo.processInfo.environment["TOS_LIVE_RPC_URL"] ?? "http://127.0.0.1:18545"
        let url = try XCTUnwrap(URL(string: endpoint + "/jsonRPC"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "getAddressInformation",
            "params": ["address": address],
        ])
        let completed = expectation(description: "TOS RPC balance")
        var result: Result<UInt64, Error>?
        URLSession.shared.dataTask(with: request) { data, _, error in
            defer { completed.fulfill() }
            do {
                if let error { throw error }
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [String: Any])
                let envelope = try XCTUnwrap(object["result"] as? [String: Any])
                result = .success(try XCTUnwrap(UInt64(try XCTUnwrap(envelope["balance"] as? String))))
            } catch {
                result = .failure(error)
            }
        }.resume()
        wait(for: [completed], timeout: 10)
        return try XCTUnwrap(result).get()
    }

    private func waitForBalance(
        address: String,
        timeout: TimeInterval,
        predicate: (UInt64) -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let balance = try? rpcBalance(address: address), predicate(balance) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return false
    }

    private func rpcEventIDs(address: String) throws -> Set<String> {
        let endpoint = ProcessInfo.processInfo.environment["TOS_LIVE_RPC_URL"] ?? "http://127.0.0.1:18545"
        let url = try XCTUnwrap(URL(string: endpoint + "/jsonRPC"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "getAccountEvents",
            "params": ["address": address, "limit": 100],
        ])
        let completed = expectation(description: "TOS RPC events")
        var result: Result<Set<String>, Error>?
        URLSession.shared.dataTask(with: request) { data, _, error in
            defer { completed.fulfill() }
            do {
                if let error { throw error }
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [String: Any])
                let envelope = try XCTUnwrap(object["result"] as? [String: Any])
                let events = try XCTUnwrap(envelope["events"] as? [[String: Any]])
                result = .success(Set(events.compactMap { $0["event_id"] as? String }))
            } catch {
                result = .failure(error)
            }
        }.resume()
        wait(for: [completed], timeout: 10)
        return try XCTUnwrap(result).get()
    }

    private func rpcEventComment(address: String, eventID: String) throws -> String? {
        let endpoint = ProcessInfo.processInfo.environment["TOS_LIVE_RPC_URL"] ?? "http://127.0.0.1:18545"
        let url = try XCTUnwrap(URL(string: endpoint + "/jsonRPC"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "getAccountEvent",
            "params": ["address": address, "event_id": eventID],
        ])
        let completed = expectation(description: "TOS RPC event comment")
        var result: Result<String?, Error>?
        URLSession.shared.dataTask(with: request) { data, _, error in
            defer { completed.fulfill() }
            do {
                if let error { throw error }
                let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [String: Any])
                let envelope = try XCTUnwrap(object["result"] as? [String: Any])
                let transfers = try XCTUnwrap(envelope["transfers"] as? [[String: Any]])
                result = .success(transfers.first?["comment"] as? String)
            } catch {
                result = .failure(error)
            }
        }.resume()
        wait(for: [completed], timeout: 10)
        return try XCTUnwrap(result).get()
    }

    private struct RPCEventMetadata {
        let timestamp: TimeInterval
        let fee: UInt64
    }

    private func rpcEventMetadata(address: String, eventID: String) throws -> RPCEventMetadata {
        let endpoint = ProcessInfo.processInfo.environment["TOS_LIVE_RPC_URL"] ?? "http://127.0.0.1:18545"
        let url = try XCTUnwrap(URL(string: endpoint + "/jsonRPC"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "getAccountEvent",
            "params": ["address": address, "event_id": eventID],
        ])
        let data = try synchronousData(request: request, description: "TOS RPC event metadata")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let event = try XCTUnwrap(object["result"] as? [String: Any])
        let timestamp = try XCTUnwrap(event["timestamp"] as? NSNumber).doubleValue
        let fee = try XCTUnwrap(UInt64(try XCTUnwrap(event["fee"] as? String)))
        return RPCEventMetadata(timestamp: timestamp, fee: fee)
    }

    private var proxyEndpoint: String {
        ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"] ?? "http://127.0.0.1:18645"
    }

    private func setProxyMode(_ mode: String, resetCounts: Bool = false) throws {
        let url = try XCTUnwrap(URL(string: proxyEndpoint + "/__control"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "mode": mode,
            "reset_counts": resetCounts,
        ])
        _ = try synchronousData(request: request, description: "fault proxy control")
    }

    private func proxyCounts() throws -> [String: Int] {
        let url = try XCTUnwrap(URL(string: proxyEndpoint + "/__stats"))
        let data = try synchronousData(request: URLRequest(url: url), description: "fault proxy stats")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let counts = try XCTUnwrap(object["counts"] as? [String: Any])
        return counts.reduce(into: [:]) { result, item in
            result[item.key] = (item.value as? NSNumber)?.intValue
        }
    }

    private func waitForProxyCount(method: String, greaterThan minimum: Int, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let counts = try? proxyCounts(), counts[method, default: 0] > minimum {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    private func waitForAnyProxyCount(greaterThan minimum: Int, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let counts = try? proxyCounts(), counts.values.reduce(0, +) > minimum {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    private func broadcastCount() throws -> Int {
        let counts = try proxyCounts()
        return counts["sendBoc", default: 0] + counts["sendBocReturnHash", default: 0]
    }

    private func waitForBroadcastCount(greaterThan minimum: Int, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let count = try? broadcastCount(), count > minimum {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    private func synchronousData(request: URLRequest, description: String, timeout: TimeInterval = 10) throws -> Data {
        let completed = expectation(description: description)
        var result: Result<Data, Error>?
        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { completed.fulfill() }
            do {
                if let error { throw error }
                let status = try XCTUnwrap((response as? HTTPURLResponse)?.statusCode)
                guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
                result = .success(try XCTUnwrap(data))
            } catch {
                result = .failure(error)
            }
        }.resume()
        wait(for: [completed], timeout: timeout)
        return try XCTUnwrap(result).get()
    }

    private func localnetTransfer(address: String, amount: Double) throws -> (before: UInt64, after: UInt64) {
        let endpoint = ProcessInfo.processInfo.environment["TOS_LOCALNET_CONTROL_URL"]
            ?? "http://127.0.0.1:18745"
        let url = try XCTUnwrap(URL(string: endpoint + "/transfer"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "address": address,
            "amount": amount,
        ])
        let data = try synchronousData(request: request, description: "localnet faucet transfer")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (
            try XCTUnwrap(UInt64(try XCTUnwrap(object["before"] as? String))),
            try XCTUnwrap(UInt64(try XCTUnwrap(object["after"] as? String)))
        )
    }

}


/// Opt-in inspection of a retained local QA wallet. This never resets its data.
final class TOSQuantumTokenLiveUITests: XCTestCase {
    func testAddQuantumTokenQAAccountPreservingExistingWallet() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555" else { throw XCTSkip("Local retained Token QA only") }
        let fields = [("Network ID", "TOS_QUANTUM_GLOBAL_ID"), ("Genesis root hash", "TOS_QUANTUM_ROOT_HASH"),
                      ("Genesis file hash", "TOS_QUANTUM_FILE_HASH")]
        for (_, key) in fields { XCTAssertFalse(try XCTUnwrap(env[key]).isEmpty) }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:18555"
        func unlock() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 3) {
                for key in ["1", "2", "3", "4"] { app.buttons[key].tap() }
            }
        }
        func replace(_ field: XCUIElement, _ text: String) {
            field.tap()
            let current = field.value as? String ?? ""
            if !current.isEmpty && current != field.placeholderValue {
                let clear = field.buttons.firstMatch
                XCTAssertTrue(clear.waitForExistence(timeout: 5)); clear.tap(); field.tap()
            }
            field.typeText(text)
            XCTAssertEqual(field.value as? String, text)
        }
        app.launch(); unlock()
        XCTAssertTrue(app.collectionViews["wallet.balance.list"].waitForExistence(timeout: 20))
        app.descendants(matching: .any)["wallet.settings"].tap()
        app.cells["settings.RPCNodeItem"].tap()
        app.alerts["RPC Node"].buttons["settings.rpc.quantumNetwork"].firstMatch.tap()
        for (name, key) in fields { replace(app.textFields[name], try XCTUnwrap(env[key])) }
        app.alerts["Trusted Quantum Network"].buttons["Save"].tap()
        app.cells["settings.RPCNodeItem"].tap()
        replace(app.textFields["settings.rpc.endpoint"], "http://127.0.0.1:18555")
        app.alerts["RPC Node"].buttons["settings.rpc.save"].firstMatch.tap()
        app.terminate(); app.launch(); unlock()
        XCTAssertTrue(app.buttons["wallet.switch"].waitForExistence(timeout: 20)); app.buttons["wallet.switch"].tap()
        let add = app.staticTexts["Add Wallet"]; XCTAssertTrue(add.waitForExistence(timeout: 10)); add.tap()
        let create = app.cells.containing(.staticText, identifier: "New Wallet").firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 10)); create.tap(); unlock()
        if app.alerts["Resume wallet creation"].waitForExistence(timeout: 2) {
            app.alerts["Resume wallet creation"].buttons["Create another wallet"].tap()
        }
        let next = app.descendants(matching: .any)["Continue"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 60)); next.tap()
        XCTAssertTrue(app.staticTexts["Recovery phrase"].waitForExistence(timeout: 10))
        // Do not print recovery words. XCTest typeText activities contain them;
        // retain raw logs and result bundles only in restricted local QA storage.
        var words = [Int: String]()
        for index in 1...24 {
            let word = app.descendants(matching: .any)["recovery.word.\(index)"]
            XCTAssertTrue(word.exists); words[index] = try XCTUnwrap(word.value as? String)
        }
        next.tap()
        XCTAssertTrue(app.staticTexts["Backup Check"].waitForExistence(timeout: 10))
        let challenges = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "backup.check.input.")).allElementsBoundByIndex
        XCTAssertEqual(challenges.count, 3)
        for field in challenges {
            let index = try XCTUnwrap(Int(field.identifier.split(separator: ".").last ?? ""))
            field.tap(); field.typeText(try XCTUnwrap(words[index]))
        }
        words.removeAll()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap(); next.tap()
        XCTAssertTrue(app.staticTexts["Customize your Wallet"].waitForExistence(timeout: 30)); next.tap()
        XCTAssertTrue(app.collectionViews["wallet.balance.list"].waitForExistence(timeout: 30))
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Receive")).firstMatch.tap()
        let address = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[UE]Q[A-Za-z0-9_-]{46}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10)); print("TOKEN_QA_NEW_QUANTUM_OWNER=" + address.label)
    }

    func testInspectRetainedWalletForTokenAcceptance() throws {
        guard ProcessInfo.processInfo.environment["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555" else {
            throw XCTSkip("Requires the retained local Token acceptance environment")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:18555"
        app.launch()
        let passcode = app.staticTexts["Enter passcode"]
        if passcode.waitForExistence(timeout: 8) {
            // Existing disposable simulator QA credential, shared with the native MVP tests.
            for key in ["1", "2", "3", "4"] { app.buttons[key].tap() }
        }
        let list = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 25), "Retained wallet must open without reset")
        print("TOKEN_QA_PUBLIC_HOME=" + list.debugDescription)
        let receive = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Receive")).firstMatch
        XCTAssertTrue(receive.waitForExistence(timeout: 10)); receive.tap()
        let address = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[UE]Q[A-Za-z0-9_-]{46}")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        print("TOKEN_QA_PUBLIC_OWNER=" + address.label)
    }

    func testRetainedQuantumTokenPaymentAndRestart() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555",
              env["TOS_TOKEN_PAYMENT_LIVE"] == "1",
              env["TOS_QUANTUM_ROOT_HASH"] == "d7e8a7ba64911212f1e4bb8f7da111014adc15dd33133e711bd6361bc8cb28f5" else {
            throw XCTSkip("Explicit disposable local Token payment environment required")
        }
        let recipient = try XCTUnwrap(env["TOS_TOKEN_RECIPIENT"])
        let recipientRaw = try XCTUnwrap(env["TOS_TOKEN_RECIPIENT_RAW"])
        let master = try XCTUnwrap(env["TOS_TOKEN_MASTER_RAW"])
        XCTAssertTrue(recipientRaw.hasPrefix("0:")); XCTAssertTrue(master.hasPrefix("0:"))
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:18555"
        func unlock() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 8) {
                for digit in ["1", "2", "3", "4"] { app.buttons[digit].tap() }
            }
        }
        func enabled(_ element: XCUIElement, timeout: TimeInterval = 90) -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:
                NSPredicate { _, _ in element.exists && element.isEnabled }, object: element)], timeout: timeout) == .completed
        }
        func tapPayment(_ id: String) {
            let button = app.buttons["quantum.payment." + id]
            XCTAssertTrue(enabled(button))
            for _ in 0..<8 {
                if button.isHittable { break }
                app.scrollViews["quantum.payment.form"].swipeUp()
            }
            XCTAssertTrue(button.isHittable); button.tap()
        }
        app.launch(); unlock()
        let list = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let token = list.cells.containing(.staticText, identifier: "CR").firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 30)); token.tap()
        let send = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Send")).firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 15)); send.tap()
        let recipientField = app.textFields["quantum.payment.recipient"]
        XCTAssertTrue(recipientField.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(enabled(recipientField)); recipientField.tap(); recipientField.typeText(recipient)
        let amount = app.textFields["quantum.payment.amount"]
        amount.tap(); amount.typeText("1.234567")
        XCTAssertEqual(app.textFields["quantum.payment.attachment"].value as? String, "0.1")
        tapPayment("review")
        XCTAssertTrue(enabled(app.buttons["quantum.payment.sign"]))
        let details = app.staticTexts["quantum.payment.details"]
        XCTAssertTrue(details.label.contains("Token master: " + master))
        XCTAssertTrue(details.label.contains("Recipient: " + recipientRaw))
        XCTAssertTrue(details.label.contains("Raw Token units: 1234567"))
        tapPayment("sign")
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 15)); unlock()
        XCTAssertTrue(enabled(app.buttons["quantum.payment.send"]))
        XCTAssertTrue(details.label.contains("Estimated fee:"))
        XCTAssertTrue(details.label.contains("Token execution and refunds are separate"))
        tapPayment("send")
        let status = app.staticTexts["quantum.payment.status"]
        let deadline = Date().addingTimeInterval(120)
        repeat {
            tapPayment("verify")
            XCTAssertTrue(enabled(app.buttons["quantum.payment.verify"]))
            if status.label.hasPrefix("Verified: this wallet sent the exact request.") { break }
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        } while Date() < deadline
        XCTAssertTrue(status.label.hasPrefix("Verified: this wallet sent the exact request."))
        XCTAssertTrue(details.label.contains("Transaction:"))
        let receipt = details.label
        let attachment = XCTAttachment(string: receipt)
        attachment.name = "public-token-sender-receipt"; attachment.lifetime = .keepAlways; add(attachment)
        app.terminate(); app.launch(); unlock()
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let publicHome = XCTAttachment(string: list.debugDescription)
        publicHome.name = "public-token-home-after-payment-restart"; publicHome.lifetime = .keepAlways; add(publicHome)
        // Independent chain reads must additionally establish recipient Token credit.
    }


    func testRetainedQuantumTokenInvalidAmountsAndAuthenticationCancel() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555",
              env["TOS_TOKEN_NEGATIVES_LIVE"] == "1",
              env["TOS_QUANTUM_ROOT_HASH"] == "d7e8a7ba64911212f1e4bb8f7da111014adc15dd33133e711bd6361bc8cb28f5" else {
            throw XCTSkip("Explicit disposable local Token negative acceptance required")
        }
        let recipient = try XCTUnwrap(env["TOS_TOKEN_RECIPIENT"])
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:18555"
        func unlock() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 8) {
                for digit in ["1", "2", "3", "4"] { app.buttons[digit].tap() }
            }
        }
        func enabled(_ element: XCUIElement) -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:
                NSPredicate { _, _ in element.exists && element.isEnabled }, object: element)], timeout: 60) == .completed
        }
        func tapPayment(_ id: String) {
            let button = app.buttons["quantum.payment." + id]
            XCTAssertTrue(enabled(button))
            for _ in 0..<8 {
                if button.isHittable { break }
                app.scrollViews["quantum.payment.form"].swipeUp()
            }
            XCTAssertTrue(button.isHittable); button.tap()
        }
        func showFields() {
            for _ in 0..<8 {
                if app.textFields["quantum.payment.recipient"].isHittable { break }
                app.scrollViews["quantum.payment.form"].swipeDown()
            }
        }
        func replace(_ field: XCUIElement, _ value: String) {
            XCTAssertTrue(field.isEnabled); field.tap()
            let text = field.value as? String ?? ""
            let current = text == field.placeholderValue ? "" : text
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + value)
            XCTAssertEqual(field.value as? String, value)
        }
        app.launch(); unlock()
        let list = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let token = list.cells.containing(.staticText, identifier: "CR").firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 45)); token.tap()
        let send = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Send")).firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 15)); send.tap()
        XCTAssertTrue(app.textFields["quantum.payment.recipient"].waitForExistence(timeout: 15), app.debugDescription)
        // End only the previous, already proven authorization through the actual
        // expiry/confirmation UI. Never remove a journal or signing key in test setup.
        if app.buttons["quantum.payment.end"].exists {
            tapPayment("verify"); XCTAssertTrue(enabled(app.buttons["quantum.payment.verify"]))
            XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent"))
            tapPayment("end"); XCTAssertTrue(enabled(app.buttons["quantum.payment.confirmEnd"]))
            tapPayment("confirmEnd")
        }
        XCTAssertTrue(enabled(app.buttons["quantum.payment.startAnother"]))
        tapPayment("startAnother"); showFields()
        let recipientField = app.textFields["quantum.payment.recipient"]
        XCTAssertTrue(enabled(recipientField)); replace(recipientField, recipient)
        let amount = app.textFields["quantum.payment.amount"]
        let attached = app.textFields["quantum.payment.attachment"]
        for (quantity, attachment, marker) in [
            ("2000", "0.1", "insufficient_token"), ("0.0000001", "0.1", "excess_precision"),
            ("0", "0.1", "zero_token"), ("1", "0", "zero_attachment"), ("1", "100", "insufficient_tos")
        ] {
            showFields(); replace(amount, quantity); replace(attached, attachment); tapPayment("review")
            XCTAssertTrue(enabled(app.buttons["quantum.payment.review"]))
            XCTAssertTrue(amount.isEnabled, app.staticTexts["quantum.payment.status"].label)
            XCTAssertFalse(app.buttons["quantum.payment.sign"].exists)
            XCTAssertFalse(app.buttons["quantum.payment.send"].exists)
            XCTAssertFalse(app.staticTexts["Enter passcode"].exists)
            print("TOKEN_QA_NEGATIVE_PASSED=" + marker)
        }
        showFields(); replace(amount, "1"); replace(attached, "0.1"); tapPayment("review")
        XCTAssertTrue(enabled(app.buttons["quantum.payment.sign"]))
        tapPayment("sign")
        XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 15))
        let close = app.buttons.matching(identifier: "Close").allElementsBoundByIndex.first(where: { $0.isHittable })
        XCTAssertNotNil(close); close?.tap()
        let status = app.staticTexts["quantum.payment.status"]
        let cancelled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            status.exists && status.label == "Authentication cancelled. Nothing was signed or sent."
        }, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [cancelled], timeout: 15), .completed)
        XCTAssertFalse(app.buttons["quantum.payment.send"].exists)
        print("TOKEN_QA_AUTHENTICATION_CANCEL_PASSED")
        app.terminate(); app.launch(); unlock()
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let home = XCTAttachment(string: list.debugDescription)
        home.name = "public-token-home-after-negative-restart"; home.lifetime = .keepAlways; add(home)
    }


    func testRetainedQuantumTokenLostResponseKeepsOneAuthorization() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555", env["TOS_TOKEN_LOSS_LIVE"] == "1",
              env["TOS_QUANTUM_ROOT_HASH"] == "d7e8a7ba64911212f1e4bb8f7da111014adc15dd33133e711bd6361bc8cb28f5" else {
            throw XCTSkip("Explicit retained local Token response-loss acceptance required")
        }
        let recipient = try XCTUnwrap(env["TOS_TOKEN_RECIPIENT"])
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:18555"
        func unlock() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 8) {
                for digit in ["1", "2", "3", "4"] { app.buttons[digit].tap() }
            }
        }
        func enabled(_ element: XCUIElement) -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:
                NSPredicate { _, _ in element.exists && element.isEnabled }, object: element)], timeout: 60) == .completed
        }
        func tapPayment(_ id: String) {
            let button = app.buttons["quantum.payment." + id]; XCTAssertTrue(enabled(button))
            for _ in 0..<8 {
                if button.isHittable { break }
                app.scrollViews["quantum.payment.form"].swipeUp()
            }
            XCTAssertTrue(button.isHittable); button.tap()
        }
        func openPayment() {
            let list = app.collectionViews["wallet.balance.list"]
            XCTAssertTrue(list.waitForExistence(timeout: 30))
            let token = list.cells.containing(.staticText, identifier: "CR").firstMatch
            XCTAssertTrue(token.waitForExistence(timeout: 45)); token.tap()
            let send = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Send")).firstMatch
            XCTAssertTrue(send.waitForExistence(timeout: 15)); send.tap()
            XCTAssertTrue(app.textFields["quantum.payment.recipient"].waitForExistence(timeout: 15), app.debugDescription)
        }
        func checkpoint(_ stage: String) throws -> [String: Any] {
            let done = expectation(description: "Host relay and durable journal checkpoint " + stage)
            var result: Result<Data, Error>?
            URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:18653/checkpoint-" + stage)!) { data, response, error in
                defer { done.fulfill() }
                do {
                    if let error { throw error }
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let data else { throw URLError(.badServerResponse) }
                    result = .success(data)
                } catch { result = .failure(error) }
            }.resume()
            wait(for: [done], timeout: 10)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(result).get()) as? [String: Any])
        }
        func snapshot(_ value: [String: Any], _ stage: String) throws -> [String: Any] {
            try XCTUnwrap((value["checkpoints"] as? [String: Any])?[stage] as? [String: Any])
        }
        app.launch(); unlock()
        XCTAssertTrue(app.collectionViews["wallet.balance.list"].waitForExistence(timeout: 30))
        app.descendants(matching: .any)["wallet.settings"].tap(); app.cells["settings.RPCNodeItem"].tap()
        let endpoint = app.textFields["settings.rpc.endpoint"]; endpoint.tap()
        let clear = endpoint.buttons.firstMatch; XCTAssertTrue(clear.waitForExistence(timeout: 5)); clear.tap(); endpoint.tap()
        endpoint.typeText("http://127.0.0.1:18653")
        app.alerts["RPC Node"].buttons["settings.rpc.save"].firstMatch.tap()
        app.terminate(); app.launch(); unlock(); openPayment()
        let recipientField = app.textFields["quantum.payment.recipient"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            recipientField.isEnabled ||
                (app.buttons["quantum.payment.startAnother"].exists && app.buttons["quantum.payment.startAnother"].isEnabled) ||
                (app.buttons["quantum.payment.end"].exists && app.buttons["quantum.payment.end"].isEnabled)
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
        if app.buttons["quantum.payment.end"].exists {
            tapPayment("verify"); XCTAssertTrue(enabled(app.buttons["quantum.payment.verify"]))
            XCTAssertTrue(app.staticTexts["quantum.payment.status"].label.hasPrefix("Verified: this wallet sent"))
            tapPayment("end"); XCTAssertTrue(enabled(app.buttons["quantum.payment.confirmEnd"]))
            tapPayment("confirmEnd")
            XCTAssertTrue(enabled(app.buttons["quantum.payment.startAnother"]))
        }
        if app.buttons["quantum.payment.startAnother"].exists { tapPayment("startAnother") }
        XCTAssertTrue(enabled(recipientField))
        for _ in 0..<8 {
            if recipientField.isHittable { break }
            app.scrollViews["quantum.payment.form"].swipeDown()
        }
        recipientField.tap(); recipientField.typeText(recipient)
        let amount = app.textFields["quantum.payment.amount"]; amount.tap(); amount.typeText("2")
        tapPayment("review"); XCTAssertTrue(enabled(app.buttons["quantum.payment.sign"]))
        XCTAssertTrue(app.staticTexts["quantum.payment.details"].label.contains("Raw Token units: 2000000"))
        XCTAssertTrue(app.staticTexts["quantum.payment.details"].label.contains("Token master: " + (try XCTUnwrap(env["TOS_TOKEN_MASTER_RAW"]))))
        XCTAssertTrue(app.staticTexts["quantum.payment.details"].label.contains("Recipient: " + (try XCTUnwrap(env["TOS_TOKEN_RECIPIENT_RAW"]))))
        tapPayment("sign"); XCTAssertTrue(app.staticTexts["Enter passcode"].waitForExistence(timeout: 15)); unlock()
        XCTAssertTrue(enabled(app.buttons["quantum.payment.send"]))
        let signed = try snapshot(checkpoint("signed"), "signed")
        XCTAssertEqual(signed["phase"] as? String, "signed"); XCTAssertEqual(signed["units"] as? String, "2000000")
        tapPayment("send")
        let status = app.staticTexts["quantum.payment.status"]
        let unknown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            status.exists && status.label.hasPrefix("Submission outcome is unknown.")
        }, object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [unknown], timeout: 30), .completed)
        XCTAssertTrue(enabled(app.buttons["quantum.payment.verify"]))
        let immediateEstimateVisible = app.buttons["quantum.payment.estimate"].exists
        let submittedState = try checkpoint("submitted"), submitted = try snapshot(submittedState, "submitted")
        XCTAssertEqual(submitted["phase"] as? String, "unknown")
        let broadcasts = try XCTUnwrap(submittedState["broadcasts"] as? [[String: Any]])
        XCTAssertEqual(broadcasts.count, 1); XCTAssertEqual(broadcasts.first?["forwarded"] as? Bool, true)
        XCTAssertEqual(broadcasts.first?["response_deliberately_dropped"] as? Bool, true)
        XCTAssertEqual(((broadcasts.first?["upstream_reply"] as? [String: Any])?["result"] as? [String: Any])?["status"] as? Int, 1)
        XCTAssertEqual(broadcasts.first?["boc_sha256"] as? String, signed["boc_sha256"] as? String)
        app.terminate(); app.launch(); unlock(); openPayment()
        XCTAssertTrue(enabled(app.buttons["quantum.payment.verify"]))
        XCTAssertFalse(recipientField.isEnabled); XCTAssertFalse(app.textFields["quantum.payment.amount"].isEnabled)
        for id in ["sign", "send", "estimate", "startAnother", "review"] { XCTAssertFalse(app.buttons["quantum.payment." + id].exists) }
        let restartedState = try checkpoint("restarted"), restarted = try snapshot(restartedState, "restarted")
        for key in ["operation_id", "boc_sha256", "units", "query_id"] {
            XCTAssertEqual(signed[key] as? String, submitted[key] as? String)
            XCTAssertEqual(submitted[key] as? String, restarted[key] as? String)
        }
        XCTAssertEqual(submitted["record_sha256"] as? String, restarted["record_sha256"] as? String)
        XCTAssertEqual(restarted["phase"] as? String, "unknown")
        XCTAssertEqual((restartedState["method_counts"] as? [String: Int])?["sendBocReturnHash"], 1)
        let evidence = XCTAttachment(data: try JSONSerialization.data(withJSONObject: restartedState, options: [.sortedKeys]), uniformTypeIdentifier: "public.json")
        evidence.name = "public-token-loss-relay-and-journal"; evidence.lifetime = .keepAlways; add(evidence)
        // Assert after collecting restart evidence, so a baseline UI failure does
        // not discard the independent no-replacement checks above.
        XCTAssertFalse(immediateEstimateVisible, "Unknown delivery must hide re-estimation immediately, as well as after restart")
    }

    func testRestoreRetainedTokenQADirectRPC() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TOS_TOKEN_LOSS_LIVE"] == "1", env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555",
              env["TOS_QUANTUM_ROOT_HASH"] == "d7e8a7ba64911212f1e4bb8f7da111014adc15dd33133e711bd6361bc8cb28f5" else {
            throw XCTSkip("Retained local Token QA cleanup only")
        }
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launch()
        if app.staticTexts["Enter passcode"].waitForExistence(timeout: 8) {
            for digit in ["1", "2", "3", "4"] { app.buttons[digit].tap() }
        }
        XCTAssertTrue(app.collectionViews["wallet.balance.list"].waitForExistence(timeout: 30))
        app.descendants(matching: .any)["wallet.settings"].tap(); app.cells["settings.RPCNodeItem"].tap()
        let endpoint = app.textFields["settings.rpc.endpoint"]; endpoint.tap()
        let clear = endpoint.buttons.firstMatch; XCTAssertTrue(clear.waitForExistence(timeout: 5)); clear.tap(); endpoint.tap()
        endpoint.typeText("http://127.0.0.1:18555")
        app.alerts["RPC Node"].buttons["settings.rpc.save"].firstMatch.tap()
        app.cells["settings.RPCNodeItem"].tap()
        XCTAssertEqual(app.textFields["settings.rpc.endpoint"].value as? String, "http://127.0.0.1:18555")
        app.alerts["RPC Node"].buttons["Cancel"].tap()
    }


    func testRetainedQuantumURITokenIdentityAndUnavailableRPC() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TOS_UI_RPC_URL"] == "http://127.0.0.1:18555", env["TOS_TOKEN_URI_IDENTITY_LIVE"] == "1",
              env["TOS_QUANTUM_ROOT_HASH"] == "d7e8a7ba64911212f1e4bb8f7da111014adc15dd33133e711bd6361bc8cb28f5" else {
            throw XCTSkip("Explicit retained URI Token identity/network QA required")
        }
        let originalMaster = try XCTUnwrap(env["TOS_TOKEN_MASTER_RAW"])
        let twinMaster = try XCTUnwrap(env["TOS_TOKEN_TWIN_MASTER_RAW"])
        let originalBalance = try XCTUnwrap(env["TOS_TOKEN_ORIGINAL_DISPLAY"])
        XCTAssertNotEqual(originalMaster, twinMaster)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TOS_UI_TEST_RESET"] = "0"
        app.launchEnvironment["TOS_RPC_URL"] = "http://127.0.0.1:18555"
        func unlock() {
            if app.staticTexts["Enter passcode"].waitForExistence(timeout: 8) {
                for digit in ["1", "2", "3", "4"] { app.buttons[digit].tap() }
            }
        }
        func setRPC(_ value: String) {
            XCTAssertTrue(app.collectionViews["wallet.balance.list"].waitForExistence(timeout: 30))
            app.descendants(matching: .any)["wallet.settings"].tap(); app.cells["settings.RPCNodeItem"].tap()
            let endpoint = app.textFields["settings.rpc.endpoint"]; endpoint.tap()
            let clear = endpoint.buttons.firstMatch; XCTAssertTrue(clear.waitForExistence(timeout: 5)); clear.tap(); endpoint.tap()
            endpoint.typeText(value)
            app.alerts["RPC Node"].buttons["settings.rpc.save"].firstMatch.tap()
            app.terminate(); app.launch(); unlock()
        }
        func capture(_ name: String, _ text: String) {
            let attachment = XCTAttachment(string: text); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        }
        app.launch(); unlock()
        let list = app.collectionViews["wallet.balance.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 30))
        let original = list.cells.containing(.staticText, identifier: originalBalance).firstMatch
        let twin = list.cells.containing(.staticText, identifier: "42.123456").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 45), list.debugDescription)
        XCTAssertTrue(twin.waitForExistence(timeout: 45), list.debugDescription)
        XCTAssertTrue(original.staticTexts["CR"].exists); XCTAssertTrue(twin.staticTexts["CR"].exists)
        XCTAssertEqual(list.cells.containing(.staticText, identifier: "CR").count, 2)
        XCTAssertEqual(list.cells.containing(.staticText, identifier: "TOS").count, 1)
        capture("public-two-same-symbol-token-balances", list.debugDescription)
        for (balance, master) in [(originalBalance, originalMaster), ("42.123456", twinMaster)] {
            let row = list.cells.containing(.staticText, identifier: balance).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15)); row.tap()
            let info = app.staticTexts["Unverified token"].firstMatch
            XCTAssertTrue(info.waitForExistence(timeout: 15)); info.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 10))
            XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", master)).firstMatch.exists)
            capture("public-master-for-balance-" + balance, alert.debugDescription)
            alert.buttons["OK"].tap()
            let back = app.buttons["Back"].firstMatch; XCTAssertTrue(back.waitForExistence(timeout: 10)); back.tap()
            XCTAssertTrue(list.waitForExistence(timeout: 15))
        }
        setRPC("http://127.0.0.1:18558")
        XCTAssertTrue(app.staticTexts["Balance unavailable"].waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Verified ")).firstMatch.exists)
        XCTAssertEqual(list.cells.containing(.staticText, identifier: "CR").count, 0)
        capture("public-unavailable-rpc-no-stale-token-balances", list.debugDescription)
        setRPC("http://127.0.0.1:18555")
        XCTAssertTrue(original.waitForExistence(timeout: 45), list.debugDescription)
        XCTAssertTrue(twin.waitForExistence(timeout: 45), list.debugDescription)
        capture("public-uri-token-balances-after-rpc-restoration", list.debugDescription)
    }

}
