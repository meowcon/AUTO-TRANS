import SwiftUI
import UIKit
import AVFoundation

final class PiPHostingUIView: UIView {
    private weak var embeddedDisplayLayer: AVSampleBufferDisplayLayer?

    func attach(layer displayLayer: AVSampleBufferDisplayLayer) {
        guard embeddedDisplayLayer !== displayLayer else { return }
        embeddedDisplayLayer?.removeFromSuperlayer()
        displayLayer.frame = bounds
        layer.addSublayer(displayLayer)
        embeddedDisplayLayer = displayLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        embeddedDisplayLayer?.frame = bounds
        CATransaction.commit()
    }
}

/// Persistent invisible/subtle anchor view mounted at the root view hierarchy so
/// `AVSampleBufferDisplayLayer` stays alive in a live window across all tab switches.
struct PiPAnchorView: UIViewRepresentable {
    @ObservedObject var controller: PiPSubtitleController

    func makeUIView(context: Context) -> PiPHostingUIView {
        let view = PiPHostingUIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.attach(layer: controller.displayLayer)
        return view
    }

    func updateUIView(_ uiView: PiPHostingUIView, context: Context) {
        uiView.attach(layer: controller.displayLayer)
    }
}
