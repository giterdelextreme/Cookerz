import CookerzCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share sheet entry "Cookerz": saves the shared web link in the App Group queue
/// (`PendingLinks`). The app fetches the page and imports the recipe next time it opens.
final class ShareViewController: UIViewController {

    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(state: state) { [weak self] in self?.close() })
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        Task { await saveSharedLink() }
    }

    private func saveSharedLink() async {
        guard let url = await sharedURL() else {
            state.phase = .failed(String(localized: "No web link found in what you shared."))
            return
        }
        do {
            guard let queue = PendingLinks.shared() else { throw CocoaError(.fileWriteNoPermission) }
            try queue.append(url)
            state.phase = .saved(url.host() ?? url.absoluteString)
            try? await Task.sleep(for: .seconds(1.4))
            close()
        } catch {
            state.phase = .failed(String(localized: "Could not save the link: \(error.localizedDescription)"))
        }
    }

    /// The first web URL among the shared items: a URL attachment, or a link inside shared text.
    private func sharedURL() async -> URL? {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL,
               url.scheme == "http" || url.scheme == "https" {
                return url
            }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let url = WebRecipeImporter.firstWebURL(in: text) {
                return url
            }
        }
        // Some apps put the link in the item's text rather than in an attachment.
        for item in extensionContext?.inputItems as? [NSExtensionItem] ?? [] {
            if let text = item.attributedContentText?.string, let url = WebRecipeImporter.firstWebURL(in: text) {
                return url
            }
        }
        return nil
    }

    private func close() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}

@Observable
private final class ShareState {
    enum Phase {
        case working
        case saved(String)
        case failed(String)
    }
    var phase = Phase.working
}

/// Small card over the host app: progress, then "Saved" (closes by itself) or an error.
private struct ShareCard: View {
    let state: ShareState
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            switch state.phase {
            case .working:
                ProgressView()
                    .controlSize(.large)
                Text("Saving…")
                    .foregroundStyle(.secondary)
            case .saved(let site):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                Text("Saved to Cookerz")
                    .font(.headline)
                Text("The recipe from \(site) will be imported next time you open Cookerz.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
                Text(message)
                    .multilineTextAlignment(.center)
                Button("Close", action: onClose)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(maxWidth: 300)
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.25))
        .onTapGesture {
            if case .saved = state.phase { onClose() }
        }
    }
}
