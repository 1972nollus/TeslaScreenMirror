import ReplayKit
import SwiftUI

struct BroadcastPickerView: UIViewRepresentable {
    static let diameter: CGFloat = 56

    let extensionIdentifier: String

    static var installedExtensionIdentifier: String? {
        guard let extensionURL = Bundle.main.builtInPlugInsURL?
            .appendingPathComponent("BroadcastExtension.appex", isDirectory: true) else { return nil }
        return Bundle(url: extensionURL)?.bundleIdentifier
    }

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let bounds = CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter)
        let picker = RPSystemBroadcastPickerView(frame: bounds)
        picker.preferredExtension = extensionIdentifier
        picker.showsMicrophoneButton = false
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
