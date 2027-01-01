import SwiftUI
import UIKit

// Drifting album colours, animated by the graphics chip, so it costs almost no processor time.
struct Aura: UIViewRepresentable {
    var colors: [Color]
    func makeUIView(context: Context) -> AuraView { AuraView() }
    func updateUIView(_ v: AuraView, context: Context) { v.paint(colors) }
}

final class AuraView: UIView {
    private let blobs = (0..<4).map { _ in CAGradientLayer() }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.04, green: 0.04, blue: 0.06, alpha: 1)
        for b in blobs { b.type = .radial; b.startPoint = CGPoint(x: 0.5, y: 0.5); b.endPoint = CGPoint(x: 1, y: 1); layer.addSublayer(b) }
    }
    required init?(coder: NSCoder) { fatalError() }
    func paint(_ colors: [Color]) {
        CATransaction.begin(); CATransaction.setAnimationDuration(1.6)
        for (b, c) in zip(blobs, colors) {
            let ui = UIColor(c)
            b.colors = [ui.withAlphaComponent(0.75).cgColor, ui.withAlphaComponent(0).cgColor]
        }
        CATransaction.commit()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        guard w > 0 else { return }
        let path = [(0.1, 0.1, 0.9, 0.35), (0.95, 0.3, 0.15, 0.55), (0.2, 0.8, 0.8, 0.65), (0.85, 0.95, 0.3, 0.85)]
        for (i, b) in blobs.enumerated() {
            let p = path[i]
            b.bounds = CGRect(x: 0, y: 0, width: w * 1.5, height: w * 1.5)
            b.position = CGPoint(x: w * p.0, y: h * p.1)
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = b.position; move.toValue = CGPoint(x: w * p.2, y: h * p.3)
            move.duration = 11 + Double(i) * 3; move.autoreverses = true; move.repeatCount = .infinity
            move.isRemovedOnCompletion = false
            b.add(move, forKey: "drift")
        }
    }
}
