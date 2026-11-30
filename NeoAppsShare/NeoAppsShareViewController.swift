import UIKit
import UniformTypeIdentifiers

/// A share extension saves a handoff; the host chooses the profile and Neo App
/// after the student opens and unlocks it. It never tries to launch the host.
final class NeoAppsShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let doneButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private var saveTask: Task<Void, Never>?
    private var didStart = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 440, height: 330)

        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        detailLabel.font = .preferredFont(forTextStyle: .body)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        titleLabel.text = localized("Saving to Neo Apps…")
        detailLabel.text = localized("Keep this sheet open while the files are copied.")

        doneButton.configuration = .filled()
        doneButton.setTitle(localized("Done"), for: .normal)
        doneButton.addTarget(self, action: #selector(finish), for: .touchUpInside)
        doneButton.isHidden = true
        cancelButton.configuration = .plain()
        cancelButton.setTitle(localized("Cancel"), for: .normal)
        cancelButton.addTarget(self, action: #selector(cancel), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, detailLabel, doneButton, cancelButton])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 28),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -56),
            doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            cancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        spinner.startAnimating()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStart else { return }
        didStart = true
        saveTask = Task { await saveAttachments() }
    }

    private func saveAttachments() async {
        var saved: [URL] = []
        do {
            let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
            let providers = items.flatMap { $0.attachments ?? [] }
            guard !providers.isEmpty, providers.count <= 10 else { throw NeoAppSharedInbox.InboxError.unsupportedFile }
            for provider in providers {
                try Task.checkCancellation()
                let type: UTType
                if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) { type = .pdf }
                else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) { type = .plainText }
                else { throw NeoAppSharedInbox.InboxError.unsupportedFile }
                let url = try await copyFile(from: provider, type: type)
                saved.append(url)
                try Task.checkCancellation()
            }
            spinner.stopAnimating()
            titleLabel.text = localized("Saved for Neo Apps")
            detailLabel.text = localized("Open OmniVox Neo and unlock your account to choose an app. Your files will be waiting to import.")
            doneButton.isHidden = false
            cancelButton.isHidden = true
            UIAccessibility.post(notification: .announcement, argument: titleLabel.text)
        } catch {
            for url in saved { try? NeoAppSharedInbox.remove(url) }
            guard !Task.isCancelled else { return }
            spinner.stopAnimating()
            titleLabel.text = localized("Couldn’t Save the Files")
            detailLabel.text = error.localizedDescription
            cancelButton.setTitle(localized("Close"), for: .normal)
        }
    }

    private func copyFile(from provider: NSItemProvider, type: UTType) async throws -> URL {
        let suggestedName = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                if let error { continuation.resume(throwing: error); return }
                guard let url else { continuation.resume(throwing: NeoAppSharedInbox.InboxError.invalidFile); return }
                // Item provider URLs expire when this callback returns.
                do {
                    let copy = try NeoAppSharedInbox.stage(from: url, contentType: type, suggestedName: suggestedName)
                    continuation.resume(returning: copy)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }

    @objc private func cancel() {
        saveTask?.cancel()
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, comment: "Neo Apps share extension")
    }
}
