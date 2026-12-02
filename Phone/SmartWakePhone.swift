import SwiftUI
import WatchConnectivity

@main
struct SmartWakePhone: App {
    @StateObject private var connection = WatchConnection()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section("Apple Watch") {
                        Label(connection.status, systemImage: "applewatch")
                        Text(connection.detail)
                    }
                }.navigationTitle("Smart Wake")
            }
        }
    }
}

final class WatchConnection: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var status = "Checking your watch…"
    @Published private(set) var detail = "Checking the paired Apple Watch for Smart Wake."

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            if let error {
                self.status = "Watch connection unavailable"
                self.detail = error.localizedDescription
            } else if state == .activated {
                self.refresh(session)
            }
        }
    }

    private func refresh(_ session: WCSession) {
        let installed = session.isWatchAppInstalled
        let paired = session.isPaired
        status = installed ? "Installed on Apple Watch" : (paired ? "Waiting for installation" : "No paired Apple Watch")
        detail = installed ? "Open Smart Wake on your watch to connect Health and choose a wake window." :
            (paired ? "In the Watch app on this iPhone, open My Watch, scroll to Available Apps and tap Install beside Smart Wake." : "Pair your Apple Watch with this iPhone to install Smart Wake.")
        print("Smart Wake watch status: paired=\(paired) installed=\(installed)")
        fflush(stdout)
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.refresh(session) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
