import SwiftUI
import ReplayKit

/// Wraps Apple's official `RPSystemBroadcastPickerView` targeting our embedded
/// `JP2ViBroadcastExtension`, with clean Vietnamese button styling layered around it.
struct BroadcastPickerRepresentable: UIViewRepresentable {
    var showsMicrophoneButton: Bool

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        picker.preferredExtension = AppGroupConfig.broadcastExtensionBundleID()
        picker.showsMicrophoneButton = showsMicrophoneButton

        for subview in picker.subviews {
            if let button = subview as? UIButton {
                button.frame = picker.bounds
                button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                button.tintColor = .clear
                button.setImage(nil, for: .normal)
            }
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = AppGroupConfig.broadcastExtensionBundleID()
        uiView.showsMicrophoneButton = showsMicrophoneButton
        for subview in uiView.subviews {
            if let button = subview as? UIButton {
                button.frame = uiView.bounds
                button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            }
        }
    }
}

struct BroadcastPickerCardButton: View {
    var showsMicrophoneButton: Bool
    var isConnected: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isConnected
                            ? [Color.green.opacity(0.88), Color.teal.opacity(0.88)]
                            : [Color.indigo, Color.blue],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

            HStack(spacing: 12) {
                Image(systemName: isConnected ? "waveform.circle.fill" : "record.circle.fill")
                    .font(.title2)
                    .foregroundColor(.white)

                VStack(alignment: .leading, spacing: 2) {
                    Text(isConnected ? "Đang thu Âm thanh Hệ thống" : "Bắt đầu thu Âm thanh Hệ thống")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text(isConnected ? "Nhấn để dừng hoặc chuyển nguồn" : "Chọn 'JP2Vi Live Audio' rồi nhấn Bắt đầu truyền phát")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.88))
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .allowsHitTesting(false)

            // Invisible full-area ReplayKit picker overlay so tapping anywhere opens Apple's sheet natively
            BroadcastPickerRepresentable(showsMicrophoneButton: showsMicrophoneButton)
                .opacity(0.02)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Color.indigo.opacity(0.25), radius: 8, y: 4)
    }
}
