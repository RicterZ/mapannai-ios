import UIKit
import CoreLocation

/// Shared heading sensor and direction fan; map adapters only project the user position.
@MainActor final class UserDirectionIndicator: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private weak var host: UIView?
    private let fan = CALayer()
    private var project: (() -> CGPoint?)?
    private var bearing: (() -> Double)?
    private var annotationView: (() -> UIView?)?
    private var headingStarted = false
    private var lastHeadingOrientation: CLDeviceOrientation?
    private var lastPosition: CGPoint?
    private var lastAngle: CGFloat?
    private var lastHidden = true
    var onHeading: ((Double) -> Void)?
    private(set) var heading: Double?
    override init() {
        super.init(); manager.delegate = self
        // Radial fade matches a soft heading beam, without a hard arc or outline.
        let radius: CGFloat = 52
        let size = CGSize(width: radius * 2, height: radius * 2)
        let image = UIGraphicsImageRenderer(size: size).image { renderer in
            let context = renderer.cgContext
            let origin = CGPoint(x: radius, y: radius)
            let wedge = UIBezierPath(); wedge.move(to: origin)
            wedge.addArc(withCenter: origin, radius: radius, startAngle: -.pi / 2 - .pi / 7,
                         endAngle: -.pi / 2 + .pi / 7, clockwise: true)
            wedge.close(); context.addPath(wedge.cgPath); context.clip()
            let colors = [UIColor.systemBlue.withAlphaComponent(0.52).cgColor,
                          UIColor.systemBlue.withAlphaComponent(0.27).cgColor,
                          UIColor.systemBlue.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1]) {
                context.drawRadialGradient(gradient, startCenter: origin, startRadius: 5,
                                           endCenter: origin, endRadius: radius, options: [])
            }
        }
        fan.bounds = CGRect(origin: .zero, size: size)
        fan.contents = image.cgImage; fan.contentsScale = image.scale
        fan.zPosition = 900; fan.isHidden = true
    }
    func attach(to view: UIView, project: @escaping () -> CGPoint?, bearing: @escaping () -> Double) {
        if host !== view {
            fan.removeFromSuperlayer(); host = view; view.layer.addSublayer(fan)
            lastPosition = nil; lastAngle = nil; lastHidden = fan.isHidden
        }
        self.project = project; self.bearing = bearing
        startHeadingIfNeeded()
        refresh()
    }
    func attach(toAnnotation view: @escaping () -> UIView?, bearing: @escaping () -> Double) {
        annotationView = view
        self.bearing = bearing
        startHeadingIfNeeded()
        refresh()
    }
    private func startHeadingIfNeeded() {
        guard !headingStarted, CLLocationManager.headingAvailable() else { return }
        headingStarted = true
        manager.startUpdatingHeading()
    }
    private func setFanHidden(_ hidden: Bool) {
        guard lastHidden != hidden else { return }
        lastHidden = hidden
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fan.isHidden = hidden
        CATransaction.commit()
    }
    func refresh() {
        guard let heading else { setFanHidden(true); return }
        let point: CGPoint?
        if let annotationView {
            guard let view = annotationView() else { setFanHidden(true); return }
            if host !== view {
                fan.removeFromSuperlayer(); host = view; view.layer.insertSublayer(fan, at: 0)
                lastPosition = nil; lastAngle = nil; lastHidden = fan.isHidden
            }
            point = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        } else { point = project?() }
        guard let point, point.x.isFinite, point.y.isFinite else { setFanHidden(true); return }
        if let scene = host?.window?.windowScene {
            let orientation: CLDeviceOrientation
            switch scene.interfaceOrientation {
            case .landscapeLeft: orientation = .landscapeLeft
            case .landscapeRight: orientation = .landscapeRight
            case .portraitUpsideDown: orientation = .portraitUpsideDown
            default: orientation = .portrait
            }
            if lastHeadingOrientation != orientation {
                lastHeadingOrientation = orientation
                manager.headingOrientation = orientation
            }
        }
        let angle = CGFloat((heading - (bearing?() ?? 0)) * .pi / 180)
        if !lastHidden,
           let lastPosition, abs(lastPosition.x - point.x) < 0.25, abs(lastPosition.y - point.y) < 0.25,
           let lastAngle, abs(lastAngle - angle) < 0.001 {
            return
        }
        lastPosition = point; lastAngle = angle; lastHidden = false
        CATransaction.begin(); CATransaction.setDisableActions(true)
        fan.position = point; fan.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        fan.isHidden = false; CATransaction.commit()
    }
    func locationManager(_ manager: CLLocationManager, didUpdateHeading value: CLHeading) {
        guard value.headingAccuracy >= 0 else { return }
        heading = value.trueHeading >= 0 ? value.trueHeading : value.magneticHeading
        onHeading?(heading!); refresh()
    }
    func stop() {
        if headingStarted { manager.stopUpdatingHeading(); headingStarted = false }
        fan.removeFromSuperlayer(); host = nil
        lastHeadingOrientation = nil; lastPosition = nil; lastAngle = nil; lastHidden = true
    }
}
