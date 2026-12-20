import SwiftUI
import GoogleMaps
import CoreLocation

@MainActor struct GoogleMapRendererFactory: MapRendererFactory {
    let kind: MapRendererKind = .google
    func makeMap(store: AppStore, settings: Settings, onOpenSettings: @escaping () -> Void) -> AnyView {
        guard GoogleMapBootstrap.configure() else { return AnyView(AppleMapRenderer(store: store)) }
        return AnyView(GoogleMapRenderer(store: store))
    }
}
@MainActor enum GoogleMapBootstrap {
    private static var initialized = false
    static func configure() -> Bool {
        guard !AppConfiguration.googleMapsKey.isEmpty else { return false }
        if !initialized { initialized = GMSServices.provideAPIKey(AppConfiguration.googleMapsKey) }
        return initialized
    }
}

struct GoogleMapRenderer: UIViewRepresentable {
    @ObservedObject var store: AppStore
    func makeCoordinator() -> Coordinator { Coordinator(store) }
    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        options.camera = GMSCameraPosition(latitude: 31.2304, longitude: 121.4737, zoom: 13)
        let map = GMSMapView(options: options)
        map.delegate = context.coordinator; map.isMyLocationEnabled = true
        map.settings.compassButton = false; map.settings.myLocationButton = false
        return map
    }
    func updateUIView(_ map: GMSMapView, context: Context) { context.coordinator.update(map) }
    static func dismantleUIView(_ map: GMSMapView, coordinator: Coordinator) {
        coordinator.tapArbiter.cancel(); coordinator.userDirection.stop(); coordinator.stopHeading(); coordinator.locationObservation = nil; map.delegate = nil; map.isMyLocationEnabled = false
    }
    @MainActor final class Coordinator: NSObject, GMSMapViewDelegate, CLLocationManagerDelegate {
        let store: AppStore
        let tapArbiter = MapTapArbiter()
        var arrowZoom: Float?
        private var lastCompact: Bool?
        private var lastDayNumbers: [String: Int] = [:]
        private var lastRouteDayID: String?
        private var lastSearchPresented: Bool?
        let userDirection = UserDirectionIndicator()
        let navigationGestures = MapNavigationGestures()
        var locationAnimationUntil = Date.distantPast
        var poiInfoMarker: GMSMarker?
        var poiDraftID: UUID?
        private let headingManager = CLLocationManager()
        var markers: [String: GMSMarker] = [:]
        var lines: [String: GMSPolyline] = [:]
        var casings: [String: GMSPolyline] = [:]
        var overviewLines: [GMSPolyline] = []
        var geometries: [RouteOverlayGeometry] = []
        var lastCamera: UUID?
        var lastLocate: UUID?
        var pendingLocate = false
        weak var map: GMSMapView?
        var locationObservation: NSKeyValueObservation?
        init(_ store: AppStore) { self.store = store; super.init(); headingManager.delegate = self }
        static func coordinate(_ point: Coordinate) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
        }
        func update(_ map: GMSMapView) {
            self.map = map
            navigationGestures.onTransformInteraction = { [weak self] in self?.store.noteDayMapTransform() }
            navigationGestures.observe(map) { [weak self] in self?.store.noteMapInteraction() }
            userDirection.attach(to: map, project: { [weak map] in
                guard let map, let location = map.myLocation else { return nil }
                return map.projection.point(for: location.coordinate)
            }, bearing: { [weak map] in map?.camera.bearing ?? 0 })
            userDirection.onHeading = { [weak self, weak map] _ in
                guard let self, let map, self.store.locationMode == .heading, !self.navigationGestures.isInteracting, Date() >= self.locationAnimationUntil else { return }
                self.centerUser(map, animated: false, followsHeading: true)
            }
            if locationObservation == nil {
                locationObservation = map.observe(\.myLocation, options: [.new]) { [weak self, weak map] _, _ in
                    Task { @MainActor in
                        guard let self, let map else { return }
                        self.locate(map); self.userDirection.refresh()
                    }
                }
            }
            var desired: [String: (Coordinate, String, Marker?)] = [:]
            for marker in store.mapMarkers { desired["saved/" + marker.id] = (marker.coordinates, marker.title, marker) }
            for place in store.visibleSearchPlaces { desired["search/" + place.id] = (place.coordinates, place.name, nil) }
            if poiInfoMarker != nil, store.draft?.id != poiDraftID {
                poiInfoMarker?.map = nil; poiInfoMarker = nil; poiDraftID = nil
            }
            if let draft = store.draft, poiInfoMarker == nil { desired["draft"] = (draft.coordinates, draft.title, nil) }
            for key in Array(markers.keys) where desired[key] == nil {
                guard let marker = markers.removeValue(forKey: key) else { continue }
                if key == "draft" { MapInteractionFeedback.disappear(marker.iconView) { marker.map = nil } }
                else { marker.map = nil }
            }
            let dayNumbers = store.dayMapNumbers
            lastDayNumbers = dayNumbers
            let compact = MapZoomPresentation.isCompact(Double(map.camera.zoom))
            lastCompact = compact
            for (key, value) in desired {
                let marker = markers[key] ?? GMSMarker()
                let coord = Self.coordinate(value.0)
                if marker.position.latitude != coord.latitude || marker.position.longitude != coord.longitude {
                    marker.position = coord
                }
                if marker.title != value.1 { marker.title = value.1 }
                marker.userData = key
                let anchor = CGPoint(x: 0.5, y: key == "draft" ? 42.0/48.0 : value.2 == nil ? 54.0/64.0 : 0.5)
                if marker.groundAnchor != anchor { marker.groundAnchor = anchor }
                let zIndex: Int32 = key == "draft" ? 1000 : value.2 != nil && store.mapHighlightedMarkerID == value.2?.id ? 3 : key.hasPrefix("saved/") ? 2 : 999
                if marker.zIndex != zIndex { marker.zIndex = zIndex }
                let desiredIcon: UIImage
                if let saved = value.2 {
                    desiredIcon = dayNumbers[saved.id].map { MapMarkerAppearance.dayImage(number: $0, focused: store.mapHighlightedMarkerID == saved.id) }
                        ?? MapMarkerAppearance.image(icon: saved.icon, compact: compact, selected: store.mapHighlightedMarkerID == saved.id)
                } else if key == "draft" { desiredIcon = MapMarkerAppearance.draftImage(icon: store.draft?.icon ?? .location) }
                else { desiredIcon = SearchPinAppearance.image(name: value.1) }
                if marker.icon !== desiredIcon { marker.icon = desiredIcon }
                if key == "draft" {
                    let first = marker.iconView == nil
                    let view = (marker.iconView as? UIImageView) ?? UIImageView()
                    if view.image !== desiredIcon { view.image = desiredIcon }
                    view.bounds.size = CGSize(width: 44, height: 48)
                    marker.iconView = view
                    marker.tracksViewChanges = first
                    if first {
                        MapInteractionFeedback.appear(view)
                        DispatchQueue.main.asyncAfter(deadline: .now() + MapInteractionFeedback.duration) { [weak marker] in marker?.tracksViewChanges = false }
                    }
                }
                if marker.map !== map { marker.map = map }
                markers[key] = marker
            }
            let snapshot = store.mapDisplayRoutes.map(RouteOverlayGeometry.init)
            var routesChanged = false
            if snapshot != geometries {
                routesChanged = true
                overviewLines.forEach { $0.map = nil }
                overviewLines = store.mapDisplayRoutes.map { route in
                    let path = GMSMutablePath()
                    MapZoomPresentation.overviewCurve(route).forEach { path.add(Self.coordinate($0)) }
                    let line = GMSPolyline(path:path)
                    line.strokeWidth = 1; line.strokeColor = RouteLineAppearance.overviewColor
                    line.isTappable = false; line.zIndex = 0
                    return line
                }
                geometries = snapshot
                for line in Array(lines.values) + Array(casings.values) { line.map = nil }; lines = [:]; casings = [:]
                for geometry in snapshot {
                    let path = GMSMutablePath()
                    for point in geometry.points { path.add(Self.coordinate(point)) }
                    let casing = GMSPolyline(path: path)
                    casing.strokeWidth = RouteLineAppearance.outlineWidth(selected: false, dashed: geometry.isDashed)
                    casing.strokeColor = RouteLineAppearance.outline(geometry.colorIndex); casing.isTappable = false; casing.zIndex = 0
                    casing.map = map; casings[geometry.id] = casing
                    let line = GMSPolyline(path: path)
                    line.zIndex = 1
                    line.strokeWidth = RouteLineAppearance.width(selected: false, dashed: geometry.isDashed); line.strokeColor = RouteLineAppearance.color(geometry.colorIndex)
                    line.userData = geometry.id; line.isTappable = !store.placeSearchPresented
                    line.map = map; lines[geometry.id] = line
                }
            }
            updateRoutePresentation(map, zoom: map.camera.zoom, force: routesChanged || lastRouteDayID != store.dayID || lastSearchPresented != store.placeSearchPresented)
            if !map.isBuildingsEnabled { map.isBuildingsEnabled = true }
            if let command = store.camera, command.id != lastCamera, map.bounds.width > 1, map.bounds.height > 1 { lastCamera = command.id; focus(map, command) }
            headingManager.stopUpdatingHeading()
            if lastLocate == nil { lastLocate = store.locating }
            else if lastLocate != store.locating {
                lastLocate = store.locating; pendingLocate = true; map.isMyLocationEnabled = true; locate(map)
            }
        }
        func focus(_ map: GMSMapView, _ command: CameraCommand) {
            guard let first = command.points.first else { return }
            let insets = command.viewportInsets(base: store.mapViewportInsets, height: map.bounds.height, width: map.bounds.width,
                bottomSafeArea: map.safeAreaInsets.bottom, bottomSheet: UIDevice.current.userInterfaceIdiom != .pad)
            map.padding = UIEdgeInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
            if command.revealDraft {
                let screen = map.projection.point(for: Self.coordinate(first))
                let padding = UIEdgeInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
                let target = MapInteractionFeedback.revealTarget(screen, bounds: map.bounds, insets: padding)
                let update = GMSCameraUpdate.scrollBy(x: screen.x - target.x, y: screen.y - target.y)
                if UIAccessibility.isReduceMotionEnabled { map.moveCamera(update) } else { map.animate(with: update) }
                return
            }
            if command.points.count == 1 {
                let camera = GMSCameraPosition(target: Self.coordinate(first), zoom: command.revealDraft ? map.camera.zoom : Float(command.singlePointZoom))
                if !command.animated || UIAccessibility.isReduceMotionEnabled { map.camera = camera } else { map.animate(to: camera) }
            } else {
                var bounds = GMSCoordinateBounds(coordinate: Self.coordinate(first), coordinate: Self.coordinate(first))
                for point in command.points.dropFirst() { bounds = bounds.includingCoordinate(Self.coordinate(point)) }
                let update = GMSCameraUpdate.fit(bounds, withPadding: 20)
                if !command.animated || UIAccessibility.isReduceMotionEnabled { map.moveCamera(update) } else { map.animate(with: update) }
            }
        }
        func locate(_ map: GMSMapView) {
            guard pendingLocate, let location = map.myLocation, location.horizontalAccuracy >= 0 else { return }
            pendingLocate = false
            centerUser(map, animated: !UIAccessibility.isReduceMotionEnabled)
        }
        private func centerUser(_ map: GMSMapView, animated: Bool, followsHeading: Bool = false) {
            guard let location = map.myLocation else { return }
            let insets = store.mapViewportInsets
            map.padding = UIEdgeInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right)
            let camera = GMSCameraPosition(target: location.coordinate, zoom: followsHeading ? map.camera.zoom : 15,
                bearing: store.locationMode == .heading ? (userDirection.heading ?? map.camera.bearing) : 0, viewingAngle: 0)
            if animated { locationAnimationUntil = Date().addingTimeInterval(1.4); map.animate(to: camera) } else { map.camera = camera }
            userDirection.refresh()
        }
        func stopHeading() { headingManager.stopUpdatingHeading() }
        func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
            store.noteMapInteraction(); tapArbiter.claim()
            guard let key = marker.userData as? String else { return true }
            if key.hasPrefix("saved/"), let value = store.mapMarkers.first(where: { "saved/" + $0.id == key }) { store.selectMapMarker(value) }
            else if key.hasPrefix("search/"), let place = store.searchResults.first(where: { "search/" + $0.id == key }) { store.choose(place, fromMap: true) }
            return true
        }
        func mapView(_ mapView: GMSMapView, didLongPressAt coordinate: CLLocationCoordinate2D) {
            poiInfoMarker?.map = nil; poiInfoMarker = nil; poiDraftID = nil
            store.noteMapInteraction(); store.create(at: Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        func mapView(_ mapView: GMSMapView, didTapPOIWithPlaceID placeID: String, name: String, location: CLLocationCoordinate2D) {
            guard store.draft?.marker == nil else { return }
            let point = mapView.projection.point(for: location)
            if let saved = store.mapMarkers.first(where: { marker in
                let screen = mapView.projection.point(for: Self.coordinate(marker.coordinates))
                return abs(screen.x - point.x) <= 22 && abs(screen.y - point.y) <= 22
            }) {
                tapArbiter.claim(); store.selectMapMarker(saved); return
            }
            tapArbiter.claim()
            store.noteMapInteraction(); store.create(at: Coordinate(latitude: location.latitude, longitude: location.longitude), poiName: name, placeReferences: PlaceReferences(google: PlaceReference(placeId: placeID)))
            poiInfoMarker?.map = nil
            let info = GMSMarker(position: location)
            info.title = name
            info.icon = UIImage() // Google's documented POI info-window pattern.
            info.map = mapView; mapView.selectedMarker = info
            poiInfoMarker = info; poiDraftID = store.draft?.id
        }
        func mapView(_ mapView: GMSMapView, didTap overlay: GMSOverlay) {
            guard !store.placeSearchPresented, let id = overlay.userData as? String, let route = store.mapDisplayRoutes.first(where: { $0.id == id }) else { return }
            store.noteMapInteraction()
            tapArbiter.scheduleRoute { [weak self] in self?.store.selectRoute(route) }
        }
        private func updateRoutePresentation(_ map: GMSMapView, zoom: Float, force: Bool) {
            let compact = MapZoomPresentation.isCompact(Double(zoom))
            let compactChanged = lastCompact != compact
            let zoomStepChanged = arrowZoom == nil || abs(zoom - arrowZoom!) >= 0.125
            guard force || compactChanged || zoomStepChanged else { return }
            lastCompact = compact
            lastRouteDayID = store.dayID
            lastSearchPresented = store.placeSearchPresented
            arrowZoom = zoom
            if compactChanged {
                for saved in store.mapMarkers {
                    guard let marker = markers["saved/" + saved.id] else { continue }
                    let desiredIcon = lastDayNumbers[saved.id].map { MapMarkerAppearance.dayImage(number: $0, focused: store.mapHighlightedMarkerID == saved.id) }
                        ?? MapMarkerAppearance.image(icon: saved.icon, compact: compact, selected: store.mapHighlightedMarkerID == saved.id)
                    if marker.icon !== desiredIcon { marker.icon = desiredIcon }
                }
            }
            for line in overviewLines {
                let targetMap: GMSMapView? = compact ? map : nil
                if line.map !== targetMap { line.map = targetMap }
            }
            let selectedIDs = Set(store.mapDisplayRoutes.filter { $0.dayID == store.dayID }.map(\.id))
            let dashedByID = Dictionary(uniqueKeysWithValues: geometries.map { ($0.id, $0.isDashed) })
            let unit = 2 / (256 * pow(2, Double(zoom)))
            for (id, line) in lines {
                let targetMap: GMSMapView? = compact ? nil : map
                if line.map !== targetMap { line.map = targetMap }
                line.isTappable = !store.placeSearchPresented
                let dashed = dashedByID[id] == true
                line.strokeWidth = RouteLineAppearance.width(selected: selectedIDs.contains(id), dashed: dashed)
                if let casing = casings[id] {
                    casing.strokeWidth = RouteLineAppearance.outlineWidth(selected: selectedIDs.contains(id), dashed: dashed)
                    if casing.map !== targetMap { casing.map = targetMap }
                }
                guard !compact else { continue }
                if dashed, let path = line.path {
                    let lengths = [NSNumber(value: 8 * unit), NSNumber(value: 6 * unit)]
                    line.spans = GMSStyleSpans(path, [GMSStrokeStyle.solidColor(line.strokeColor), GMSStrokeStyle.solidColor(.clear)], lengths, .projected)
                    if let casing = casings[id] {
                        casing.spans = GMSStyleSpans(path, [GMSStrokeStyle.solidColor(casing.strokeColor), GMSStrokeStyle.solidColor(.clear)], lengths, .projected)
                    }
                } else if selectedIDs.contains(id) && !store.placeSearchPresented, let path = line.path {
                    let style = GMSStrokeStyle.solidColor(line.strokeColor)
                    style.stampStyle = GMSTextureStyle(image: RouteMotionOverlay.texture(color: nil, google: true))
                    let plain = GMSStrokeStyle.solidColor(line.strokeColor)
                    line.spans = GMSStyleSpansOffset(path, [style, plain], [NSNumber(value: 6 * unit), NSNumber(value: 84 * unit)], .projected, 48 * unit)
                } else if line.spans != nil { line.spans = nil }
            }
        }
        func mapView(_ mapView: GMSMapView, willMove gesture: Bool) {
            if gesture { navigationGestures.observe(mapView) { [weak self] in self?.store.noteMapInteraction() } }
        }
        func mapView(_ mapView: GMSMapView, didChange position: GMSCameraPosition) {
            userDirection.refresh()
            updateRoutePresentation(mapView, zoom: position.zoom, force: false)
        }
        func mapView(_ mapView: GMSMapView, idleAt position: GMSCameraPosition) {
            updateRoutePresentation(mapView, zoom: position.zoom, force: false)
            let region = mapView.projection.visibleRegion()
            let points = [region.farLeft, region.farRight, region.nearLeft, region.nearRight]
            store.bounds = SearchBounds(west: points.map(\.longitude).min()!, south: points.map(\.latitude).min()!, east: points.map(\.longitude).max()!, north: points.map(\.latitude).max()!)
        }
    }
}
