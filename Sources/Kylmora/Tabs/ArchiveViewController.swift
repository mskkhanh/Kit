import AppKit
import Combine

@MainActor
final class ArchiveViewController: NSViewController {
    private let session: BrowserSession
    private let archive = ArchiveListView()
    private var observation: AnyCancellable?

    init(session: BrowserSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("ArchiveViewController is created in code only")
    }

    override func loadView() {
        view = NSView()
        view.addSubview(archive)
        NSLayoutConstraint.activate([
            archive.topAnchor.constraint(equalTo: view.topAnchor),
            archive.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            archive.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            archive.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        archive.onRestore = { [weak self] record in
            self?.session.restoreArchived(record)
            self?.reload()
        }
        archive.onRestoreAll = { [weak self] in
            guard let self else { return }
            if !session.restoreAllArchived(in: session.activeSpace).isEmpty {
                view.window?.close()
            }
        }
        archive.onForget = { [weak self] record in
            self?.confirmRemoval("Remove “\(record.title)” from the archive?") { [weak self] in
                self?.session.forgetArchived(record)
            }
        }
        archive.onClear = { [weak self] in
            guard let self else { return }
            let space = session.activeSpace
            confirmRemoval("Clear the tab archive?") { [weak self] in
                self?.session.clearArchive(in: space)
            }
        }
        observation = session.changes.sink { [weak self] change in
            switch change {
            case .spaces, .structure, .tabs: self?.reload()
            default: break
            }
        }
        reload()
    }

    private func reload() {
        archive.show(
            session.archivedTabs(in: session.activeSpace).map { .init(record: $0, spaceName: nil) },
            isArchivingEnabled: Settings.shared.tabArchiveDelay != nil
        )
    }

    private func confirmRemoval(_ title: String, remove: @escaping () -> Void) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "Removed tabs cannot be restored from the archive."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { remove() }
        }
    }
}
