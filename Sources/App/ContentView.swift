import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var authorizer = LocalNetworkAuthorizer()
    @StateObject private var inAppStream = InAppStreamController()
    @State private var addresses: [LocalAddress] = []

    private var primaryURL: URL? { addresses.first?.url }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "iphone.and.arrow.forward.outward")
                        .font(.system(size: 54))
                        .foregroundStyle(.red)

                    Text("Tesla Screen Mirror")
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)

                    Text("Stream het scherm van deze iPhone via een lokaal webadres. Gebruik video alleen wanneer de auto veilig geparkeerd staat.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)

                    statusCard
                    addressCard
                    broadcastCard
                    liveContainerCard
                    instructions
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .onAppear(perform: refreshAddresses)
            .navigationTitle("Mirror")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Lokaal netwerk", systemImage: "network")
                .font(.headline)
            Text(authorizer.status)
                .foregroundStyle(.secondary)
            Button("Netwerk voorbereiden") {
                authorizer.request()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: refreshAddresses)
            }
            .buttonStyle(.borderedProminent)
        }
        .cardStyle()
    }

    private var addressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Adres voor de Tesla", systemImage: "safari")
                .font(.headline)

            if addresses.isEmpty {
                Text("Nog geen privé-IP-adres gevonden. Verbind de Tesla met de iPhone-hotspot of hetzelfde wifi-netwerk.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(addresses) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("http://\(item.address):8080")
                            .font(.system(.body, design: .monospaced).bold())
                            .textSelection(.enabled)
                        Text("Interface: \(item.interface)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Button("Vernieuwen", action: refreshAddresses)
                    .buttonStyle(.bordered)
                Button("Kopieer adres") {
                    if let string = primaryURL?.absoluteString {
                        UIPasteboard.general.string = string
                    }
                }
                .buttonStyle(.bordered)
                .disabled(primaryURL == nil)
            }
        }
        .cardStyle()
    }

    private var broadcastCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Start schermuitzending", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
            if let extensionIdentifier = BroadcastPickerView.installedExtensionIdentifier {
                HStack {
                    BroadcastPickerView(extensionIdentifier: extensionIdentifier)
                        .frame(width: BroadcastPickerView.diameter, height: BroadcastPickerView.diameter)
                        .overlay {
                            ZStack {
                                Circle().fill(.blue)
                                Image(systemName: "record.circle")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    Text("Tik op de opnameknop en kies ‘Start uitzending’.")
                        .foregroundStyle(.secondary)
                }
                Text("Je kunt ook ‘Schermopname’ ingedrukt houden in het Bedieningspaneel en daar Tesla Screen Mirror kiezen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("De uitzendextensie ontbreekt. Installeer de IPA via SideStore opnieuw en kies ‘Keep App Extensions (Register App ID for Each Extension)’.")
                    .foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    private var liveContainerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("LiveContainer testmodus", systemImage: "shippingbox")
                .font(.headline)
            Text("Start de lokale server vanuit de hoofdapp. Deze beperkte modus kan alleen Tesla Screen Mirror zelf opnemen; andere apps en het iOS-beginscherm blijven door iOS afgeschermd.")
                .foregroundStyle(.secondary)
            Text(inAppStream.status)
                .font(.footnote)
                .foregroundStyle(inAppStream.isStreaming ? Color.green : Color.secondary)
            Button(inAppStream.isStreaming ? "Stop testmodus" : "Start beperkte testmodus") {
                inAppStream.toggle()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: refreshAddresses)
            }
            .buttonStyle(.borderedProminent)
            .tint(inAppStream.isStreaming ? .red : .orange)
            Text("Gebruik deze knop niet tegelijk met de normale schermuitzending; beide gebruiken poort 8080.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Stappen").font(.headline)
            Text("1. Zet Persoonlijke hotspot aan.")
            Text("2. Verbind de Tesla met de hotspot.")
            Text("3. Bereid het lokale netwerk voor.")
            Text("4. Start de schermuitzending.")
            Text("5. Open het getoonde adres in de Tesla-browser.")
            Text("LiveContainer: gebruik in plaats van stap 4 de beperkte testmodus en houd deze app zichtbaar.")
                .font(.footnote)
                .foregroundStyle(.orange)
            Text("Beeld wordt via MJPEG verzonden. Tik in de browser op ‘Start geluid’ om app-audio af te spelen.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func refreshAddresses() {
        addresses = NetworkInfo.privateIPv4Addresses()
    }
}

private extension View {
    func cardStyle() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
