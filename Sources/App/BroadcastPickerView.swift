import ReplayKit
import SwiftUI

struct BroadcastPickerView: UIViewRepresentable {
    let extensionIdentifier: String

    static var installedExtensionIdentifier: String? {
        guard let extensionURL = Bundle.main.builtInPlugInsURL?
            .appendingPathComponent("BroadcastExtension.appex", isDirectory: true) else { return nil }
        return Bundle(url: extensionURL)?.bundleIdentifier
    }

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: .zero)
        picker.preferredExtension = extensionIdentifier
        picker.showsMicrophoneButton = false
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
