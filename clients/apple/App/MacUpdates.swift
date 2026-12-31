#if os(macOS)
    import Sparkle
    import SwiftUI

    @MainActor
    final class MacUpdates: NSObject, ObservableObject, SPUUpdaterDelegate {
        enum Phase {
            case idle, checking, current
            case failed(title: String, reason: String)
            case available(String), downloading(String), preparing(String)
            case ready(String, install: () -> Void)
            case restarting
        }

        @Published private(set) var phase = Phase.idle
        @Published private(set) var canCheck = false
        private lazy var controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)

        override init() {
            super.init()
            let updater = controller.updater
            updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
            // Check once on launch, then let Sparkle schedule subsequent checks.
            if updater.automaticallyChecksForUpdates {
                updater.checkForUpdatesInBackground()
            }
        }

        func check() {
            guard controller.updater.canCheckForUpdates else { return }
            controller.checkForUpdates(nil)
        }

        func restart() {
            guard case .ready(_, let install) = phase else { return }
            phase = .restarting
            install()
        }

        func dismissConfirmation() {
            if case .current = phase { phase = .idle }
        }

        func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
            phase = .checking
        }

        func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
            phase = .available(item.displayVersionString)
        }

        func updater(
            _ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest
        ) {
            phase = .downloading(item.displayVersionString)
        }

        func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
            phase = .preparing(item.displayVersionString)
        }

        func updater(
            _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
            immediateInstallationBlock install: @escaping () -> Void
        ) -> Bool {
            // Only this callback guarantees a prepared installer. Sparkle still installs on normal quit.
            phase = .ready(item.displayVersionString, install: install)
            return true
        }

        func updater(
            _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?
        ) {
            guard let error = error as NSError? else {
                phase = .idle
                return
            }
            let code = error.domain == SUSparkleErrorDomain ? SUError(rawValue: Int32(error.code)) : nil
            switch code {
            case .noUpdateError: phase = .current
            case .installationCanceledError, .installationAuthorizeLaterError: phase = .idle
            default:
                let title: String
                if case .checking = phase { title = "Check failed" } else { title = "Update failed" }
                phase = .failed(title: title, reason: error.localizedDescription)
            }
        }
    }

    struct UpdateNotice: View {
        @EnvironmentObject private var updates: MacUpdates
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            if case .idle = updates.phase {
                EmptyView()
            } else {
                notice.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                    .planMaterial(Design.selection(scheme), in: RoundedRectangle(cornerRadius: Design.dayRadius), tint: 0.55)
                    .padding(.bottom, 6)
            }
        }

        private var notice: some View {
            VStack(alignment: .leading, spacing: 10) {
                switch updates.phase {
                case .idle:
                    EmptyView()
                case .checking:
                    status("Checking for updates…")
                case .current:
                    status(
                        "Up to date", version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                        icon: "checkmark.circle"
                    ).task {
                        do { try await Task.sleep(for: .seconds(4)) } catch { return }
                        updates.dismissConfirmation()
                    }
                case .failed(let title, let reason):
                    status(title, icon: "exclamationmark.circle").help(reason)
                    action("Try again", updates.check)
                case .available(let version):
                    status("Update available", version: version, icon: "arrow.down.circle")
                    if updates.canCheck { action("View update", updates.check) }
                case .downloading(let version):
                    status("Downloading…", version: version)
                case .preparing(let version):
                    if updates.canCheck {
                        // A manual download has its own Sparkle window for installation.
                        status("Downloaded", version: version, icon: "arrow.down.circle")
                        action("View update", updates.check)
                    } else {
                        status("Preparing…", version: version)
                    }
                case .ready(let version, _):
                    status("Update ready", version: version, icon: "checkmark.circle")
                    action("Restart to update", updates.restart)
                case .restarting:
                    status("Restarting…")
                }
            }
        }

        private func status(_ title: String, version: String? = nil, icon: String? = nil) -> some View {
            HStack(spacing: 9) {
                Group {
                    if let icon {
                        Image(systemName: icon).font(.title3).controlSymbol().foregroundStyle(.tint)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }.frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Design.sectionHeading).fixedSize(horizontal: false, vertical: true)
                    if let version {
                        Text("\(appName) \(version)").font(.subheadline).foregroundStyle(Design.muted(scheme))
                    }
                }
            }.accessibilityElement(children: .combine)
        }

        private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
            Button(action: perform) {
                Text(title).font(Design.actionLabel).frame(maxWidth: .infinity, minHeight: 32)
                    .foregroundStyle(.white).background(actionFill, in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(Press())
        }
    }
#endif
