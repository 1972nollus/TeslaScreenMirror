import Foundation
import Network

@MainActor
final class LocalNetworkAuthorizer: ObservableObject {
    @Published var status = "Nog niet voorbereid"
    private var browser: NWBrowser?

    func request() {
        status = "Toestemming aanvragen…"
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_teslamirror._tcp", domain: nil), using: parameters)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    self?.status = "Lokaal netwerk beschikbaar"
                case .waiting(let error):
                    self?.status = "Wachten op toestemming: \(error.localizedDescription)"
                case .failed(let error):
                    self?.status = "Netwerkfout: \(error.localizedDescription)"
                case .cancelled:
                    break
                default:
                    break
                }
            }
        }
        browser.start(queue: DispatchQueue(label: "TeslaScreenMirror.Permission"))
    }

    deinit {
        browser?.cancel()
    }
}

