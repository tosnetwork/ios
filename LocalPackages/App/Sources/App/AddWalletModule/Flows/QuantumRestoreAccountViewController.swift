import CoreComponents
import TonSwift
import UIKit

struct QuantumRestoreAccount {
    let id: UInt32?
    let expectedAddress: Address?
}

@MainActor
final class QuantumRestoreAccountViewController: UIViewController {
    private enum Source: Int { case mobile, cli, custom, unknown }
    private let initial: QuantumRestoreAccount?
    private let suite: TOSQuantumPrimarySuite
    private let mode = UISegmentedControl(items: ["Mobile · 0", "CLI · 42", "Custom", "Unknown"])
    private let help = UILabel(), validation = UILabel()
    private let account = UITextField(), address = UITextField()
    var didConfirm: ((QuantumRestoreAccount) -> Void)?

    init(suite: TOSQuantumPrimarySuite, initial: QuantumRestoreAccount? = nil) {
        self.initial = initial
        self.suite = suite
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Restore account ID"
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Continue", style: .done, target: self, action: #selector(confirm))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "quantum.restore.account.continue"

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 18
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        let heading = UILabel()
        heading.text = suite.walletTitle
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(heading)
        if let initial {
            address.text = initial.expectedAddress?.toRaw()
            switch initial.id {
            case 0: mode.selectedSegmentIndex = Source.mobile.rawValue
            case 42: mode.selectedSegmentIndex = Source.cli.rawValue
            case nil: mode.selectedSegmentIndex = Source.unknown.rawValue
            case let id?: mode.selectedSegmentIndex = Source.custom.rawValue; account.text = String(id)
            }
        } else {
            mode.selectedSegmentIndex = Source.mobile.rawValue
        }
        mode.accessibilityIdentifier = "quantum.restore.account.mode"
        mode.addTarget(self, action: #selector(update), for: .valueChanged)
        stack.addArrangedSubview(mode)
        for label in [help, validation] {
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        stack.addArrangedSubview(help)
        for field in [account, address] {
            field.borderStyle = .roundedRect
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.clearButtonMode = .whileEditing
            field.addTarget(self, action: #selector(update), for: .editingChanged)
            stack.addArrangedSubview(field)
        }
        account.keyboardType = .numberPad
        account.placeholder = "Subwallet ID (0–4294967295)"
        account.accessibilityIdentifier = "quantum.restore.account.custom"
        address.keyboardType = .asciiCapable
        address.accessibilityIdentifier = "quantum.restore.account.address"
        validation.accessibilityIdentifier = "quantum.restore.account.validation"
        stack.addArrangedSubview(validation)
        update()
    }

    private var source: Source { Source(rawValue: mode.selectedSegmentIndex) ?? .unknown }

    @objc private func update() {
        switch source {
        case .mobile: help.text = "Earlier mobile wallets use account ID 0."
        case .cli: help.text = "tosctl uses subwallet ID 42 by default. Select Custom if you supplied a different ID."
        case .custom: help.text = "Enter the unsigned 32-bit subwallet ID used to create the wallet."
        case .unknown: help.text = "Enter the original raw address to check IDs 0 and 42. Other IDs require the original subwallet ID."
        }
        account.isHidden = source != .custom
        address.placeholder = source == .unknown ? "Required raw address (0:…)" : "Optional raw address (0:…)"
        address.accessibilityLabel = address.placeholder
        do {
            _ = try selection()
            validation.text = nil
            navigationItem.rightBarButtonItem?.isEnabled = true
        } catch {
            validation.text = error.localizedDescription
            navigationItem.rightBarButtonItem?.isEnabled = false
        }
    }

    private enum InputError: LocalizedError {
        case id, address, missing
        var errorDescription: String? {
            switch self {
            case .id: return "Enter an account ID between 0 and 4294967295."
            case .address: return "Use a raw address starting with 0: followed by 64 hexadecimal digits."
            case .missing: return "The original raw address is required to identify an unknown account ID."
            }
        }
    }

    private func selection() throws -> QuantumRestoreAccount {
        let id: UInt32?
        switch source {
        case .mobile: id = 0
        case .cli: id = 42
        case .unknown: id = nil
        case .custom:
            let text = account.text ?? ""
            guard !text.isEmpty, text.utf8.count <= 10, text.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = UInt32(text) else { throw InputError.id }
            id = value
        }
        let raw = (address.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            guard id != nil else { throw InputError.missing }
            return QuantumRestoreAccount(id: id, expectedAddress: nil)
        }
        guard raw.hasPrefix("0:"), raw.utf8.count == 66, raw.utf8.dropFirst(2).allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let parsed = try? Address.parse(raw) else { throw InputError.address }
        return QuantumRestoreAccount(id: id, expectedAddress: parsed)
    }

    @objc private func cancel() { dismiss(animated: true) }
    @objc private func confirm() {
        guard let selected = try? selection() else { update(); return }
        navigationItem.rightBarButtonItem?.isEnabled = false
        dismiss(animated: true) { [didConfirm] in didConfirm?(selected) }
    }
}
