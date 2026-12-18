import AppKit
import Sparkle
import Combine

@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUserDriver {
    @Published private(set) var available = false
    @Published private(set) var installing = false
    private var updater: SPUUpdater?
    private var pending: ((SPUUserUpdateChoice) -> Void)?

    func start() {
        guard updater == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              !CommandLine.arguments.contains("--demo") else { return }
        let service = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
        do {
            try service.start()
            updater = service
        } catch {
            NSLog("Sparkle: %@", error.localizedDescription)
        }
    }

    func install() {
        guard let reply = pending else { return }
        pending = nil
        available = false
        installing = true
        reply(.install)
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !item.isInformationOnlyUpdate else { return reply(.dismiss) }
        offerUpdate(reply)
    }

    func offerUpdate(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        pending = reply
        available = true
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(.install)
    }

    func dismissUpdateInstallation() {
        pending = nil
        available = false
        installing = false
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        if installing {
            NSAlert(error: error).runModal()
        } else {
            NSLog("Sparkle: %@", error.localizedDescription)
        }
        acknowledgement()
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication retry: @escaping () -> Void) {
        // Sparkle sends the quit event and waits for macOS to finish termination.
    }

    func show(_ request: SPUUpdatePermissionRequest,
              reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
}
