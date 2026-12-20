import SwiftUI
import ImageIO

struct JourneyDayPhoto: Identifiable, Equatable {
    let url: URL
    let title: String
    var id: URL { url }
}

/// Read-only presentation: routes provide order; membership alone does not.
struct JourneyDaySummary {
    struct Place: Equatable {
        let id: String
        let title: String
        let headerImage: String?
        init(_ marker: Marker, trip: Trip? = nil) {
            id = marker.id; title = trip?.displayTitle(for: marker) ?? marker.title; headerImage = PlaceImage.image(marker: marker, trips: trip.map { [$0] } ?? [], tripID: trip?.id)
        }
    }
    let theme: String?
    let places: String
    let routePreviews: [[String]]
    let unplannedPlaces: [String]
    let timing: String?
    var displayTiming: String? {
        guard let timing, !timing.isEmpty, timing != "0项时间安排" else { return nil }
        return timing
    }
    let transport: String?
    let count: Int
    let photos: [JourneyDayPhoto]
    var coverURL: URL? { photos.first?.url }
    var coverTitle: String? { photos.first?.title }

    init(day: TripDay, index: Int, markers: [Marker], excludingPhotos: Set<URL> = [], trip: Trip? = nil) {
        self.init(day: day, index: index, lookup: Self.lookup(markers.map { Place($0, trip: trip) }), excludingPhotos: excludingPhotos)
    }

    private init(day: TripDay, index: Int, lookup: [String: Place], excludingPhotos: Set<URL>) {
        let title = day.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        theme = title.isEmpty || title.replacingOccurrences(of: " ", with: "") == "第\(index + 1)天" || title == day.date ? nil : title
        count = Set(day.markerIds + day.chains.flatMap { $0 }).filter { lookup[$0] != nil }.count
        let routes = day.chains.filter { !$0.isEmpty }
        let routed = Set(routes.flatMap { $0 })
        let extra = day.markerIds.filter { !routed.contains($0) && lookup[$0] != nil }
        routePreviews = routes.map { $0.compactMap { lookup[$0]?.title } }.filter { !$0.isEmpty }
        unplannedPlaces = extra.compactMap { lookup[$0]?.title }
        if routes.isEmpty {
            places = day.markerIds.compactMap { lookup[$0]?.title }.joined(separator: " · ")
        } else {
            var lines = routes.map { $0.compactMap { lookup[$0]?.title }.joined(separator: " → ") }.filter { !$0.isEmpty }
            if !extra.isEmpty { lines.append("另有\(extra.count)个地点") }
            places = lines.joined(separator: "\n")
        }
        let schedules = day.chains.indices.compactMap { day.scheduledRoute(at: $0) }
        let firstRouteIndex = day.chains.firstIndex { !$0.isEmpty }
        if let firstRouteIndex, let time = day.scheduledRoute(at: firstRouteIndex)?.stops.first?.startTime, !time.isEmpty {
            timing = time + " 首站"
        } else {
            let visits = schedules.flatMap(\.stops).filter { $0.startTime?.isEmpty == false || ($0.durationMinutes ?? 0) > 0 }.count
            let legs = schedules.flatMap { route in route.stops.indices.dropLast().compactMap { route.leg(at: $0) } }
            let transfers = legs.filter { $0.startTime?.isEmpty == false || ($0.durationMinutes ?? 0) > 0 }.count
            timing = "\(visits + transfers)项时间安排"
        }
        var modes: [TransportMode] = []
        for route in schedules {
            for position in route.stops.indices.dropLast() {
                if let mode = route.leg(at: position)?.mode, !modes.contains(mode) { modes.append(mode) }
            }
        }
        transport = modes.isEmpty ? nil : modes.prefix(2).map(\.label).joined(separator: "·") + (modes.count > 2 ? "等\(modes.count)种交通" : "")
        var used = excludingPhotos
        photos = (routes.flatMap { $0 } + day.markerIds).compactMap { id in
            guard let marker = lookup[id], let url = marker.headerImage.flatMap(imageURL),
                  used.insert(url).inserted else { return nil }
            return JourneyDayPhoto(url: url, title: marker.title)
        }
    }

    // Assign in display order, not image-load or scroll order.
    static func chapters(days: [TripDay], markers: [Marker], excludingPhotos: Set<URL> = [], trip: Trip? = nil) -> [JourneyDaySummary] {
        chapters(days: days, lookup: lookup(markers.map { Place($0, trip: trip) }), excludingPhotos: excludingPhotos)
    }

    fileprivate static func chapters(days: [TripDay], lookup: [String: Place], excludingPhotos: Set<URL>) -> [JourneyDaySummary] {
        var used = excludingPhotos
        return days.enumerated().map { index, day in
            let summary = JourneyDaySummary(day: day, index: index, lookup: lookup, excludingPhotos: used)
            used.formUnion(summary.photos.map(\.url))
            return summary
        }
    }

    static func cover(trip: Trip, markers: [Marker]) -> URL? {
        cover(trip: trip, lookup: lookup(markers.map { Place($0, trip: trip) }))
    }
    fileprivate static func lookup(_ places: [Place]) -> [String: Place] {
        Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
    fileprivate static func cover(trip: Trip, lookup: [String: Place]) -> URL? {
        if let selected = trip.coverImage.flatMap(imageURL) { return selected }
        let ids = trip.days.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
            .flatMap { $0.chains.flatMap { $0 } + $0.markerIds } + (trip.markerIds ?? [])
        return ids.lazy.compactMap { lookup[$0]?.headerImage.flatMap(imageURL) }.first
    }
}

// UI state (photos, geometry, transitions) must not rebuild chapter presentation data.
@MainActor final class JourneyChapterCache: ObservableObject {
    final class Snapshot {
        let days: [TripDay]
        let coverURL: URL?
        let summaries: [JourneyDaySummary]
        init(trip: Trip, places: [JourneyDaySummary.Place]) {
            days = trip.days.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
            let lookup = JourneyDaySummary.lookup(places)
            coverURL = JourneyDaySummary.cover(trip: trip, lookup: lookup)
            summaries = JourneyDaySummary.chapters(days: days, lookup: lookup,
                excludingPhotos: [])
        }
    }
    private struct Entry {
        let trip: Trip
        let places: [JourneyDaySummary.Place]
        let snapshot: Snapshot
    }
    private var entries: [String: Entry] = [:]

    func snapshot(trip: Trip, markers: [Marker]) -> Snapshot {
        let places = markers.map { JourneyDaySummary.Place($0, trip: trip) }
        if let entry = entries[trip.id], entry.trip == trip, entry.places == places { return entry.snapshot }
        let snapshot = Snapshot(trip: trip, places: places)
        if entries.count >= 64 { entries.removeAll(keepingCapacity: true) }
        entries[trip.id] = Entry(trip: trip, places: places, snapshot: snapshot)
        return snapshot
    }
}

// Decode off the main actor; share the same pixels with the archive's ImageRenderer.
actor JourneyPhotoCache {
    static let shared = JourneyPhotoCache()
    private static let imageCache = NSCache<NSURL, UIImage>()
    nonisolated static func cachedImage(for url: URL) -> UIImage? { imageCache.object(forKey: url as NSURL) }
    private let cache = JourneyPhotoCache.imageCache
    private var requests: [URL: Task<UIImage?, Never>] = [:]
    init() { cache.totalCostLimit = 32 * 1024 * 1024 }
    func image(for url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        if let request = requests[url] { return await request.value }
        let request = Task { () -> UIImage? in
            do {
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
                guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1000,
                        kCGImageSourceShouldCacheImmediately: true
                      ] as CFDictionary) else { return nil }
                return UIImage(cgImage: thumbnail)
            } catch { return nil }
        }
        requests[url] = request
        let image = await request.value
        requests[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)) }
        return image
    }
}

private struct JourneyPhotoCarousel: View {
    let photos: [JourneyDayPhoto]
    let loadPhotos: Bool
    @Binding var selectedIndex: Int
    @State private var settledPage = 0
    @State private var position: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var currentIndex: Int { min(max(selectedIndex, 0), photos.count - 1) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            GeometryReader { geometry in
                JourneyPhotoStack(photos: photos, loadPhotos: loadPhotos, position: position,
                                  size: geometry.size)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("照片轮播")
                .accessibilityValue(photos[currentIndex].title)
                .simultaneousGesture(DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                        let step = geometry.size.width * 0.65
                        position = CGFloat(settledPage) - max(-1, min(value.translation.width / step, 1))
                    }
                    .onEnded { value in
                        let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                        let projected = value.predictedEndTranslation.width / (geometry.size.width * 0.65)
                        let change = horizontal && abs(projected) > 0.25 ? (projected < 0 ? 1 : -1) : 0
                        let next = settledPage + change
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                            position = CGFloat(next)
                            settledPage = next
                            selectedIndex = ((next % photos.count) + photos.count) % photos.count
                        }
                    })
                .accessibilityIdentifier("journey-photo-carousel")
            }
            .aspectRatio(2.2, contentMode: .fit)
            Text(photos[currentIndex].title)
                .font(.caption2).foregroundStyle(.secondary)
                .accessibilityIdentifier("journey-photo-caption")
        }.onChange(of: photos) { _, updated in
            selectedIndex = min(selectedIndex, updated.count - 1)
        }
        .onAppear { selectedIndex = min(selectedIndex, photos.count - 1) }
    }
}

// Blend the two occlusion orders rather than abruptly swapping zIndex halfway through.
private struct JourneyPhotoStack: View, Animatable {
    let photos: [JourneyDayPhoto]
    let loadPhotos: Bool
    var position: CGFloat
    let size: CGSize
    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let basePage = Int(floor(position))
        let fraction = position - CGFloat(basePage)
        let blend = max(0, min(1, (fraction - 0.35) / 0.3))
        let easedBlend = blend * blend * (3 - 2 * blend)
        let cardWidth = size.width * 0.8064
        let rearOffset = (size.width - cardWidth * 0.9) / 2
        ZStack {
            ForEach(0..<2) { order in
                ZStack {
                    ForEach((basePage - 2)...(basePage + 3), id: \.self) { page in
                        card(page: page, front: basePage + order, width: cardWidth, rearOffset: rearOffset)
                    }
                }
                .compositingGroup()
                .opacity(order == 0 ? 1 : easedBlend)
            }
        }
    }

    private func card(page: Int, front: Int, width: CGFloat, rearOffset: CGFloat) -> some View {
        let distance: CGFloat = CGFloat(page) - position
        let depth: CGFloat = min(abs(distance), 1)
        let photoIndex: Int = ((page % photos.count) + photos.count) % photos.count
        let shadowOpacity: Double = 0.16 - Double(depth) * 0.08
        let shadowRadius: CGFloat = 6 - depth * 2
        let offset: CGFloat = max(-1, min(distance, 1)) * rearOffset
        let opacity: CGFloat = max(0, min(1, 2 - abs(distance)))
        let layer: Double = -Double(abs(page - front))
        return JourneyCarouselPhoto(photo: photos[photoIndex], loadPhotos: loadPhotos)
            .id(photos[photoIndex].url)
            .frame(width: width, height: size.height)
            .scaleEffect(1 - depth * 0.1)
            .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, x: 0, y: 2)
            .offset(x: offset)
            .opacity(opacity)
            .zIndex(layer)
    }
}

private struct JourneyCarouselPhoto: View {
    let photo: JourneyDayPhoto
    let loadPhotos: Bool
    @State private var image: UIImage?
    var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .overlay {
                if let image = image ?? JourneyPhotoCache.cachedImage(for: photo.url) {
                    GeometryReader { geometry in
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(photo.title)
            .task(id: loadPhotos) {
                guard loadPhotos else { return }
                let loaded = await JourneyPhotoCache.shared.image(for: photo.url)
                guard !Task.isCancelled else { return }
                image = loaded
            }
    }
}

struct JourneyDayCardContent: View {
    let day: TripDay
    let index: Int
    let summary: JourneyDaySummary
    var loadPhotos = true
    var maximumCardHeight: CGFloat? = nil
    var expandsRoutePreview = false
    var onChapterHeaderHeight: (CGFloat) -> Void = { _ in }
    var onPhotoSelection: (String) -> Void = { _ in }
    var weatherPoints: [TripWeatherLocation.Point] = []
    var loadWeather = true
    var sharing = false
    var sharePhotos: [URL: UIImage] = [:]
    var shareWeather: TripDayWeather? = nil
    #if DEBUG
    var reviewWeather: TripDayWeather? = nil
    #endif
    @State private var dayWeather: TripDayWeather?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var photo: UIImage?
    @State private var loadedURL: URL?
    @State private var selectedPhotoIndex = 0
    private struct WeatherRequest: Equatable {
        let date: String
        let points: [TripWeatherLocation.Point]
        let enabled: Bool
    }

    var body: some View {
        let cachedPhoto = summary.coverURL.flatMap(JourneyPhotoCache.cachedImage(for:))
        let displayPhoto = photo ?? cachedPhoto
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { dayTitle; dateRule; date }
                    VStack(alignment: .leading, spacing: 4) { dayTitle; date }
                }
                Spacer(minLength: 6)
                temperature
                Color.clear.frame(width: 40, height: 34).accessibilityHidden(true)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                onChapterHeaderHeight(height + 12)
            }
            VStack(alignment: .leading, spacing: 14) {
            if let theme = summary.theme {
                Text(theme).font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
            if sharing {
                JourneyShareGallery(photos: summary.photos, images: sharePhotos, dayIndex: index)
            } else if summary.photos.count > 1 {
                JourneyPhotoCarousel(photos: summary.photos, loadPhotos: loadPhotos, selectedIndex: $selectedPhotoIndex)
            } else if summary.coverURL != nil {
                VStack(alignment: .trailing, spacing: 6) {
                    Color.clear.aspectRatio(2.2, contentMode: .fit)
                        .overlay {
                            if let photo = displayPhoto, loadedURL == summary.coverURL || cachedPhoto != nil {
                                GeometryReader { geometry in
                                    let inset: CGFloat = 8
                                    Image(uiImage: photo).resizable().scaledToFill()
                                        .frame(width: max(1, geometry.size.width - inset * 2),
                                               height: max(1, geometry.size.height - inset * 2))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .shadow(color: .black.opacity(0.16), radius: 6, x: 0, y: 2)
                                        .frame(width: geometry.size.width, height: geometry.size.height)
                                }
                            }
                        }
                        .accessibilityHidden(true)
                    Text(summary.coverTitle ?? "").font(.caption2).foregroundStyle(.secondary)
                        .opacity(displayPhoto != nil && (loadedURL == summary.coverURL || cachedPhoto != nil) ? 1 : 0)
                }
            }
            }
            .anchorPreference(key: WeatherPhotoBounds.self, value: .bounds) {
                summary.coverURL != nil || summary.photos.count > 1 ? $0 : nil
            }
            if summary.count == 0 {
                Text("还没有安排地点").font(.subheadline).foregroundStyle(.secondary)
            } else {
                JourneyRoutePreview(summary: summary, expanded: sharing || expandsRoutePreview,
                    scheduledDay: day,
                    accentColor: Color(uiColor: RouteLineAppearance.color(day.colorIndex ?? index)))
            }
            if maximumCardHeight == nil { cardFooter }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .modifier(JourneyCardHeightLimit(maximumHeight: maximumCardHeight, footer: cardFooter))
            .backgroundPreferenceValue(WeatherPhotoBounds.self) { bounds in
                GeometryReader { geometry in
                    if let code = (shareWeather ?? dayWeather)?.weatherCode, let style = JourneyWeatherStyle(code: code) {
                        JourneyWeatherBackground(style: style, skyTop: bounds.map { geometry[$0].maxY } ?? 0)
                    } else { Color(uiColor: .secondarySystemBackground) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .onChange(of: selectedPhotoIndex) { _, selected in
            guard summary.photos.indices.contains(selected) else { return }
            onPhotoSelection(summary.photos[selected].title)
        }
        .onAppear {
            if summary.photos.count > 1, summary.photos.indices.contains(selectedPhotoIndex) {
                onPhotoSelection(summary.photos[selectedPhotoIndex].title)
            }
        }
        .task(id: WeatherRequest(date: day.date, points: weatherPoints, enabled: loadWeather)) {
            #if DEBUG
            if let reviewWeather { dayWeather = reviewWeather; return }
            #endif
            dayWeather = nil
            guard loadWeather else { return }
            let location = await TripWeatherLocationCache.shared.representative(weatherPoints)
            guard !Task.isCancelled, let coordinate = location else { return }
            let cached = await TripWeatherService.shared.cachedWeather(for: day.date, at: coordinate)
            guard !Task.isCancelled else { return }
            dayWeather = cached
            // Skip distant future dates; uncached past dates can use the historical API.
            let nearWindow = [-86400.0, 0, 86400].contains {
                TripWeatherService.isInForecastWindow(day.date, now: Date.now.addingTimeInterval($0), timeZone: .current)
            }
            guard nearWindow || day.date < JourneyArchiveOrdering.localDay(at: .now, timeZone: .current) else { return }
            do {
                let result = try await TripWeatherService.shared.forecast(for: day.date, at: coordinate)
                try Task.checkCancellation()
                if let result, result != dayWeather { dayWeather = result }
            } catch { /* Weather is optional; leave the original white card on failure. */ }
        }
        .task(id: loadPhotos ? summary.coverURL : nil) {
            guard loadPhotos, let url = summary.coverURL else { return }
            let image = await JourneyPhotoCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) { photo = image; loadedURL = url }
        }
    }
    private var placeCount: some View {
        let parts: [String] = [
            "\(summary.count) 个地点",
            sharing ? nil : summary.displayTiming
        ].compactMap { $0 }
        return Text(parts.joined(separator: " · "))
            .font(.caption.weight(.medium)).monospacedDigit()
            .foregroundStyle(Color(uiColor: .label).opacity(0.62))
            .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private var temperature: some View {
        if let weather = shareWeather ?? dayWeather, weather.conditionName != nil || weather.temperatureRange != nil {
            HStack(spacing: 5) {
                if let condition = weather.conditionName {
                    Text(condition).foregroundStyle(.secondary)
                }
                if let range = weather.temperatureRange {
                    Text(range).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityLabel("最低到最高气温，" + range + "摄氏度")
                }
            }
            .font(.caption).fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("day-weather-temperature")
        }
    }
    private var cardFooter: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            placeCount
            Spacer(minLength: 0)
            if !sharing {
                HStack(spacing: 3) {
                    Text("详情")
                        .font(.caption.weight(.medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color(uiColor: .secondaryLabel))
                .accessibilityHidden(true)
            }
        }
    }

    private var dayTitle: some View {
        Text(String(format: "%02d", index + 1))
            .font(.largeTitle.weight(.regular)).monospacedDigit()
            .accessibilityLabel("第\(index + 1)天")
    }
    private var dateRule: some View {
        Rectangle().fill(.tertiary).frame(width: 20, height: 0.5).accessibilityHidden(true)
    }
    private var date: some View {
        Text(Self.chapterDateFormatter.string(from: Date.fromDay(day.date)))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private static let chapterDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "M月d日 · EEE"
        return formatter
    }()
    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "MM/dd·EEE"
        return formatter
    }()
}

private struct WeatherPhotoBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

/// A preview, not a second full itinerary: keep separate routes and unordered members distinct.
private struct JourneyRoutePreview: View {
    let summary: JourneyDaySummary
    var expanded = false
    var scheduledDay: TripDay? = nil
    var accentColor: Color = Color(uiColor: .secondaryLabel)
    @Environment(\.dynamicTypeSize) private var typeSize

    private func stopTiming(_ stop: ChainStop?) -> some View {
        let text = expanded
            ? RouteScheduleText.summary(time: stop?.startTime, duration: stop?.durationMinutes.flatMap { $0 > 0 ? $0 : nil })
            : (stop?.startTime ?? "")
        return Text(text)
            .font(expanded ? .footnote : .caption.weight(.medium)).monospacedDigit()
            .foregroundStyle(expanded ? .primary : .secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 16 : 12) {
            ForEach(Array(summary.routePreviews.prefix(expanded ? summary.routePreviews.count : 2).enumerated()), id: \.offset) { routeIndex, names in
                VStack(alignment: .leading, spacing: 0) {
                    if summary.routePreviews.count > 1 {
                        Text("路线 \(routeIndex + 1)").font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                    }
                    let shown = Array(names.prefix(expanded ? names.count : 3))
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, name in
                        HStack(alignment: .top, spacing: 12) {
                            let visit = scheduledDay?.scheduledRoute(at: routeIndex)?.stops
                            let stop = visit.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                            VStack(spacing: 0) {
                                Circle()
                                    .fill(accentColor)
                                    .frame(width: stop?.isHighlight == true ? 8.5 : 7, height: stop?.isHighlight == true ? 8.5 : 7)
                                    .padding(.top, 5.5)
                                Rectangle().fill(accentColor.opacity(0.28)).frame(width: 1.5)
                                    .opacity(index < shown.count - 1 || names.count > shown.count ? 1 : 0)
                            }.frame(width: 10).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: expanded ? 9 : 6) {
                                let timing = expanded
                                    ? RouteScheduleText.summary(time: stop?.startTime, duration: stop?.durationMinutes.flatMap { $0 > 0 ? $0 : nil })
                                    : (stop?.startTime ?? "")
                                ViewThatFits(in: .horizontal) {
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text(name).font(.subheadline.weight(stop?.isHighlight == true ? .semibold : .regular)).foregroundStyle(.primary)
                                            .fixedSize(horizontal: true, vertical: false)
                                        Spacer(minLength: 0)
                                        if !timing.isEmpty { stopTiming(stop).fixedSize(horizontal: true, vertical: false) }
                                    }
                                    .frame(maxWidth: .infinity)
                                    .fixedSize(horizontal: false, vertical: true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(name).font(.subheadline.weight(stop?.isHighlight == true ? .semibold : .regular)).foregroundStyle(.primary)
                                            .lineLimit(expanded || typeSize.isAccessibilitySize ? nil : 2)
                                        if !timing.isEmpty {
                                            stopTiming(stop)
                                                .frame(maxWidth: .infinity, alignment: .trailing)
                                        }
                                    }
                                }
                                if expanded, let leg = scheduledDay?.scheduledRoute(at: routeIndex)?.leg(at: index) {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: leg.mode.symbol)
                                        let transport = [leg.mode.label, leg.serviceNumber]
                                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                                        ViewThatFits(in: .horizontal) {
                                            Text([transport, leg.summary].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .fixedSize(horizontal: true, vertical: false)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(transport).fixedSize(horizontal: false, vertical: true)
                                                if !leg.summary.isEmpty {
                                                    Text(leg.summary).fixedSize(horizontal: false, vertical: true)
                                                }
                                            }
                                        }
                                    }.font(.footnote).foregroundStyle(.secondary)
                                        .padding(.vertical, 6)
                                }
                            }
                            .padding(.bottom, index < shown.count - 1 || names.count > shown.count ? (expanded ? 16 : 12) : 0)
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                    if names.count > shown.count {
                        Text("还有 \(names.count - shown.count) 站")
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 22)
                    }
                }
            }
            if !expanded && summary.routePreviews.count > 2 {
                Text("还有 \(summary.routePreviews.count - 2) 条路线").font(.caption).foregroundStyle(.secondary)
            }
            if !summary.unplannedPlaces.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("未编排 · \(summary.unplannedPlaces.count) 个地点")
                        .font(.caption).foregroundStyle(.secondary)
                    if expanded || summary.routePreviews.isEmpty {
                        Text(summary.unplannedPlaces.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(expanded || typeSize.isAccessibilitySize ? nil : 2)
                    }
                }.padding(.top, summary.routePreviews.isEmpty ? 0 : 2)
            }
        }
    }
}

/// Only landscape tablet chapters cap their body; the date heading stays outside.
private struct JourneyCardHeightLimit<Footer: View>: ViewModifier {
    let maximumHeight: CGFloat?
    let footer: Footer

    @ViewBuilder func body(content: Content) -> some View {
        if let maximumHeight {
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                }
                .scrollBounceBehavior(.basedOnSize)
                footer.padding(16)
            }
            .frame(height: maximumHeight)
        } else {
            content
        }
    }
}
