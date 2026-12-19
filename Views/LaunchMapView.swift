import SwiftUI
import UIKit

struct LaunchMapView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let blue = Color(red: 57 / 255, green: 154 / 255, blue: 218 / 255)

    var body: some View {
        ZStack {
            blue.ignoresSafeArea()
            LaunchMapCanvas(reduceMotion: reduceMotion)
                .frame(width: 240, height: 240)
        }
        .accessibilityLabel("MapAnNai 正在启动")
    }
}

/// Drives the launch curve with Core Animation (`CAShapeLayer.strokeEnd`) on the render server
/// so concurrent main-thread startup work never drops frames during the opening animation.
private struct LaunchMapCanvas: UIViewRepresentable {
    let reduceMotion: Bool

    func makeUIView(context: Context) -> CanvasView {
        CanvasView(reduceMotion: reduceMotion)
    }

    func updateUIView(_ uiView: CanvasView, context: Context) {}

    final class CanvasView: UIView {
        private let reduceMotion: Bool
        private let blueColor = UIColor(red: 57 / 255, green: 154 / 255, blue: 218 / 255, alpha: 1)
        private let paperColor = UIColor(red: 239 / 255, green: 249 / 255, blue: 1, alpha: 1)
        private let foldColor = UIColor(red: 202 / 255, green: 231 / 255, blue: 249 / 255, alpha: 1)

        private let baseLayer = CAShapeLayer()
        private let foldLayer = CAShapeLayer()
        private let creasesLayer = CAShapeLayer()
        private let routeLayer = CAShapeLayer()
        private let pinLayers = [CAShapeLayer(), CAShapeLayer()]
        private let pinCoreLayers = [CAShapeLayer(), CAShapeLayer()]
        private var configuredSize = CGSize.zero
        private var animated = false

        init(reduceMotion: Bool) {
            self.reduceMotion = reduceMotion
            super.init(frame: .zero)
            backgroundColor = .clear
            isUserInteractionEnabled = false

            baseLayer.fillColor = paperColor.cgColor
            foldLayer.fillColor = foldColor.cgColor
            creasesLayer.fillColor = nil
            creasesLayer.strokeColor = blueColor.cgColor

            routeLayer.fillColor = nil
            routeLayer.strokeColor = blueColor.cgColor
            routeLayer.lineCap = .round
            routeLayer.strokeEnd = reduceMotion ? 1 : 0

            layer.addSublayer(baseLayer)
            layer.addSublayer(foldLayer)
            layer.addSublayer(creasesLayer)
            layer.addSublayer(routeLayer)
            for i in 0..<2 {
                pinLayers[i].fillColor = blueColor.cgColor
                pinCoreLayers[i].fillColor = UIColor.white.cgColor
                layer.addSublayer(pinLayers[i])
                layer.addSublayer(pinCoreLayers[i])
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.size != configuredSize else { return }
            configuredSize = bounds.size
            let scale = bounds.width / 1024

            let basePath = UIBezierPath()
            let basePoints: [CGPoint] = [
                .init(x: 180, y: 290), .init(x: 395, y: 210), .init(x: 630, y: 290), .init(x: 845, y: 210),
                .init(x: 845, y: 734), .init(x: 630, y: 814), .init(x: 395, y: 734), .init(x: 180, y: 814)
            ]
            for (idx, p) in basePoints.enumerated() {
                let pt = CGPoint(x: p.x * scale, y: p.y * scale)
                if idx == 0 { basePath.move(to: pt) } else { basePath.addLine(to: pt) }
            }
            basePath.close()
            baseLayer.path = basePath.cgPath

            let foldPath = UIBezierPath()
            let foldPoints: [CGPoint] = [
                .init(x: 395, y: 210), .init(x: 630, y: 290), .init(x: 630, y: 814), .init(x: 395, y: 734)
            ]
            for (idx, p) in foldPoints.enumerated() {
                let pt = CGPoint(x: p.x * scale, y: p.y * scale)
                if idx == 0 { foldPath.move(to: pt) } else { foldPath.addLine(to: pt) }
            }
            foldPath.close()
            foldLayer.path = foldPath.cgPath

            let creasePath = UIBezierPath()
            creasePath.move(to: CGPoint(x: 395 * scale, y: 245 * scale))
            creasePath.addLine(to: CGPoint(x: 395 * scale, y: 700 * scale))
            creasePath.move(to: CGPoint(x: 630 * scale, y: 323 * scale))
            creasePath.addLine(to: CGPoint(x: 630 * scale, y: 780 * scale))
            creasesLayer.lineWidth = 10 * scale
            creasesLayer.path = creasePath.cgPath

            let routePath = UIBezierPath()
            routePath.move(to: CGPoint(x: 280 * scale, y: 620 * scale))
            routePath.addQuadCurve(
                to: CGPoint(x: 741 * scale, y: 430 * scale),
                controlPoint: CGPoint(x: 470 * scale, y: 240 * scale)
            )
            routeLayer.lineWidth = 30 * scale
            routeLayer.path = routePath.cgPath

            let centers: [CGPoint] = [.init(x: 280 * scale, y: 620 * scale), .init(x: 741 * scale, y: 430 * scale)]
            let outerRadius = 47 * scale
            let innerRadius = 20 * scale
            for i in 0..<2 {
                let c = centers[i]
                pinLayers[i].path = UIBezierPath(ovalIn: CGRect(x: c.x - outerRadius, y: c.y - outerRadius, width: outerRadius * 2, height: outerRadius * 2)).cgPath
                pinCoreLayers[i].path = UIBezierPath(ovalIn: CGRect(x: c.x - innerRadius, y: c.y - innerRadius, width: innerRadius * 2, height: innerRadius * 2)).cgPath
            }

            if !animated && !reduceMotion {
                animated = true
                let anim = CABasicAnimation(keyPath: "strokeEnd")
                anim.fromValue = 0
                anim.toValue = 1
                anim.beginTime = CACurrentMediaTime() + 0.15
                anim.duration = 0.65
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                anim.fillMode = .backwards
                routeLayer.strokeEnd = 1
                routeLayer.add(anim, forKey: "connect-route")
            }
        }
    }
}
