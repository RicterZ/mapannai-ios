import CryptoKit
import Foundation
import MapKit
import UIKit

/// Canonical preview card sizes so background preloads and live cards share identical cache keys.
enum JourneyGuidePreviewBucket: String, Sendable, Hashable {
    case compact
    case wide
    case column

    var renderSize: CGSize {
        switch self {
        case .compact: CGSize(width: 368, height: 176)
        case .wide: CGSize(width: 624, height: 176)
        case .column: CGSize(width: 362, height: 204)
        }
    }

    static func forCard(size: CGSize) -> JourneyGuidePreviewBucket {
        if size.height >= 190 { return .column }
        return size.width >= 460 ? .wide : .compact
    }

    static func forArchiveViewport(size: CGSize, usesIPadArchive: Bool) -> JourneyGuidePreviewBucket {
        if usesIPadArchive { return .wide }
        return size.width >= 492 ? .wide : .compact
    }
}

/// Manages memory + disk caching and deduplicated rendering for whole-trip static map previews.
actor JourneyGuidePreviewCache {
    static let shared = JourneyGuidePreviewCache()

    private static let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    private let directory: URL
    private let maxDiskFiles: Int
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var didPruneDisk = false

    init(
        directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JourneyGuidePreviews", isDirectory: true),
        maxDiskFiles: Int = 60
    ) {
        self.directory = directory
        self.maxDiskFiles = maxDiskFiles
    }

    nonisolated static func memoryImage(forKey key: String) -> UIImage? {
        memoryCache.object(forKey: key as NSString)
    }

    nonisolated static func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    nonisolated static func contentSignature(trip: Trip, markers: [Marker]) -> String {
        let days = trip.days.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        let lookup = Dictionary(markers.filter(\.coordinates.isValid).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let dayPart = days.map { day in
            let color = day.colorIndex.map(String.init) ?? "-"
            let members = day.markerIds.joined(separator: ",")
            let chains = day.chains.map { $0.joined(separator: "-") }.joined(separator: ";")
            return "\(day.id):\(color):\(members)|\(chains)"
        }.joined(separator: "/")
        let coordPart = trip.referencedMarkerIDs.sorted().compactMap { id -> String? in
            guard let marker = lookup[id] else { return nil }
            return String(format: "%@:%.5f,%.5f", id, marker.coordinates.latitude, marker.coordinates.longitude)
        }.joined(separator: ",")
        let destPart: String
        if let dest = trip.destinations?.first(where: { $0.isValid }) ?? (trip.destination?.isValid == true ? trip.destination : nil) {
            destPart = String(format: "%.4f,%.4f", dest.latitude, dest.longitude)
        } else {
            destPart = ""
        }
        return "\(trip.id)#\(dayPart)#\((trip.markerIds ?? []).sorted().joined(separator: ","))#\(coordPart)#\(destPart)"
    }

    nonisolated static func cacheKey(
        trip: Trip,
        markers: [Marker],
        bucket: JourneyGuidePreviewBucket,
        scale: CGFloat,
        dark: Bool
    ) -> String {
        let sig = contentSignature(trip: trip, markers: markers)
        let roundedScale = max(1, Int(scale.rounded()))
        let scheme = dark ? "dark" : "light"
        return "\(sig)|\(bucket.rawValue)|\(scheme)|\(roundedScale)x"
    }

    nonisolated static func diskFilename(forKey key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return digest + ".jpg"
    }

    /// Loads an existing disk snapshot into memory without triggering MapKit rendering.
    func cachedImage(forKey key: String, scale: CGFloat) -> UIImage? {
        if let hit = Self.memoryCache.object(forKey: key as NSString) {
            return hit
        }
        let url = fileURL(forKey: key)
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data, scale: max(1, scale)) else {
            return nil
        }
        Self.memoryCache.setObject(image, forKey: key as NSString)
        return image
    }

    /// Stores an already-rendered snapshot into memory and disk cache.
    func store(_ image: UIImage, forKey key: String) {
        Self.memoryCache.setObject(image, forKey: key as NSString)
        persist(image, forKey: key)
    }

    /// Returns a cached snapshot from memory/disk, or renders and caches one with request deduplication.
    func image(
        for trip: Trip,
        markers: [Marker],
        routes: [DisplayRoute],
        bucket: JourneyGuidePreviewBucket,
        scale: CGFloat,
        dark: Bool
    ) async -> UIImage? {
        let key = Self.cacheKey(trip: trip, markers: markers, bucket: bucket, scale: scale, dark: dark)
        if let hit = cachedImage(forKey: key, scale: scale) {
            return hit
        }
        if let existing = inFlight[key] {
            return await existing.value
        }
        let task = Task<UIImage?, Never> {
            await Self.renderSnapshot(
                trip: trip,
                markers: markers,
                routes: routes,
                size: bucket.renderSize,
                scale: max(1, scale),
                dark: dark
            )
        }
        inFlight[key] = task
        let rendered = await task.value
        if inFlight[key] == task {
            inFlight[key] = nil
        }
        if let rendered {
            store(rendered, forKey: key)
        }
        return rendered
    }

    /// Hydrates disk-cached previews into memory first, then serially pre-renders uncached trips.
    func preload(
        trips: [Trip],
        markers: [Marker],
        bucket: JourneyGuidePreviewBucket,
        scale: CGFloat,
        dark: Bool,
        maxPreRenderCount: Int = 12,
        resolveRoutes: @escaping @Sendable (Trip) async -> [DisplayRoute]
    ) async {
        var missing: [Trip] = []
        for trip in trips {
            guard !Task.isCancelled else { return }
            let key = Self.cacheKey(trip: trip, markers: markers, bucket: bucket, scale: scale, dark: dark)
            if cachedImage(forKey: key, scale: scale) == nil {
                missing.append(trip)
            }
        }
        guard !missing.isEmpty else { return }
        // Let initial archive layout and transitions settle before starting MapKit snapshotters.
        try? await Task.sleep(for: .milliseconds(150))
        for trip in missing.prefix(maxPreRenderCount) {
            guard !Task.isCancelled else { return }
            let key = Self.cacheKey(trip: trip, markers: markers, bucket: bucket, scale: scale, dark: dark)
            if cachedImage(forKey: key, scale: scale) != nil { continue }
            let routes = await resolveRoutes(trip)
            guard !Task.isCancelled else { return }
            _ = await image(for: trip, markers: markers, routes: routes, bucket: bucket, scale: scale, dark: dark)
        }
    }

    private func fileURL(forKey key: String) -> URL {
        directory.appendingPathComponent(Self.diskFilename(forKey: key))
    }

    private func persist(_ image: UIImage, forKey key: String) {
        guard let data = image.jpegData(compressionQuality: 0.88) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(forKey: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        if !didPruneDisk {
            didPruneDisk = true
            pruneDiskCache()
        }
    }

    private func pruneDiskCache() {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ), files.count > maxDiskFiles else { return }
        let sorted = files.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for stale in sorted.dropFirst(maxDiskFiles) {
            try? FileManager.default.removeItem(at: stale)
        }
    }

    @MainActor
    private static func renderSnapshot(
        trip: Trip,
        markers: [Marker],
        routes: [DisplayRoute],
        size: CGSize,
        scale: CGFloat,
        dark: Bool
    ) async -> UIImage? {
        let days = trip.days.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        let lookup = Dictionary(markers.filter(\.coordinates.isValid).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var pinColors: [String: UIColor] = [:]
        for (index, day) in days.enumerated() {
            let color = RouteLineAppearance.color(day.colorIndex ?? index)
            for id in day.markerIds + day.chains.flatMap({ $0 }) where pinColors[id] == nil {
                pinColors[id] = color
            }
        }
        let places = trip.referencedMarkerIDs.compactMap { lookup[$0] }
        var fit = MKMapRect.null
        var pins: [(coordinate: CLLocationCoordinate2D, color: UIColor)] = []
        for place in places {
            let gcj = Coordinates.gcj(place.coordinates)
            let coord = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
            pins.append((coord, pinColors[place.id] ?? UIColor.label))
            let pt = MKMapPoint(coord)
            fit = fit.union(MKMapRect(x: pt.x, y: pt.y, width: 1, height: 1))
        }

        var polylines: [(coordinates: [CLLocationCoordinate2D], color: UIColor)] = []
        if !routes.isEmpty {
            for route in routes {
                let coords = route.points.filter(\.isValid).map { point -> CLLocationCoordinate2D in
                    let gcj = Coordinates.gcj(point)
                    return CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
                }
                guard coords.count > 1 else { continue }
                polylines.append((coords, RouteLineAppearance.color(route.colorIndex)))
                for coord in coords {
                    let pt = MKMapPoint(coord)
                    fit = fit.union(MKMapRect(x: pt.x, y: pt.y, width: 1, height: 1))
                }
            }
        } else {
            for (index, day) in days.enumerated() {
                let color = RouteLineAppearance.color(day.colorIndex ?? index)
                for chain in day.chains {
                    let coords = chain.compactMap { lookup[$0]?.coordinates }.map { point -> CLLocationCoordinate2D in
                        let gcj = Coordinates.gcj(point)
                        return CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
                    }
                    guard coords.count > 1 else { continue }
                    polylines.append((coords, color))
                }
            }
        }

        let options = MKMapSnapshotter.Options()
        options.size = size
        options.scale = scale
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)

        if !fit.isNull {
            if places.count == 1 && routes.isEmpty, let only = places.first {
                let gcj = Coordinates.gcj(only.coordinates)
                let center = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
                options.region = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 0.016, longitudeDelta: 0.016))
            } else {
                let padX = max(fit.size.width * 0.28, 1200)
                let padY = max(fit.size.height * 0.34, 1200)
                let padded = fit.insetBy(dx: -padX, dy: -padY)
                options.mapRect = padded
            }
        } else if let destination = trip.destinations?.first(where: { $0.isValid }) ?? (trip.destination?.isValid == true ? trip.destination : nil) {
            let gcj = Coordinates.gcj(Coordinate(latitude: destination.latitude, longitude: destination.longitude))
            let center = CLLocationCoordinate2D(latitude: gcj.latitude, longitude: gcj.longitude)
            options.region = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: 0.18, longitudeDelta: 0.18))
        }

        let snapshotter = MKMapSnapshotter(options: options)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                snapshotter.start { snapshot, _ in
                    guard let snapshot else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = scale
                    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                        snapshot.image.draw(at: .zero)
                        let cg = context.cgContext
                        cg.setLineCap(.round)
                        cg.setLineJoin(.round)
                        cg.setLineWidth(3.0)
                        for line in polylines {
                            cg.setStrokeColor(line.color.withAlphaComponent(0.9).cgColor)
                            cg.beginPath()
                            for (idx, coord) in line.coordinates.enumerated() {
                                let pt = snapshot.point(for: coord)
                                if idx == 0 { cg.move(to: pt) } else { cg.addLine(to: pt) }
                            }
                            cg.strokePath()
                        }
                        for pin in pins {
                            let pt = snapshot.point(for: pin.coordinate)
                            let rect = CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)
                            cg.saveGState()
                            cg.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.22).cgColor)
                            cg.setFillColor(pin.color.cgColor)
                            cg.fillEllipse(in: rect)
                            cg.restoreGState()
                            cg.setStrokeColor(UIColor.white.cgColor)
                            cg.setLineWidth(2.0)
                            cg.strokeEllipse(in: rect.insetBy(dx: 1, dy: 1))
                        }
                    }
                    continuation.resume(returning: image)
                }
            }
        } onCancel: {
            snapshotter.cancel()
        }
    }
}
