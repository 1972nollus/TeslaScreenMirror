import Foundation
import Network

@MainActor
final class LocalNetworkAuthorizer: ObservableObject {
    @Published var status = "Nog niet voorbereid"
    private var browser: NWBrowser?

    func request() {
        browser?.cancel()
        status = "Toestemming aanvragen…"
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_teslamirror._tcp", domain: nil), using: parameters)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            Task { @MainActor in
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .ready:
                    self.status = "Lokaal netwerk beschikbaar"
                    self.browser = nil
                    browser.cancel()
                case .waiting(.dns(-65569)), .failed(.dns(-65569)):
                    // kDNSServiceErr_DefunctConnection: the one-shot check was interrupted.
                    self.status = "Netwerkcontrole onderbroken. Tik opnieuw op ‘Netwerk voorbereiden’."
                    self.browser = nil
                    browser.cancel()
                case .waiting(.dns(-65555)), .failed(.dns(-65555)):
                    // kDNSServiceErr_NoAuth: the process cannot browse this Bonjour service.
                    self.status = "Bonjour is niet beschikbaar. Gebruik in LiveContainer de beperkte testmodus en open het getoonde IP-adres."
                case .waiting(let error):
                    self.status = "Wachten op toestemming: \(error.localizedDescription)"
                case .failed(let error):
                    self.status = "Netwerkfout: \(error.localizedDescription)"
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

