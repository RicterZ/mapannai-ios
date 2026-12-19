import SwiftUI
import CoreLocation

struct DayMapStop: Identifiable {
    let id: String
    let marker: Marker
    let routeIndex: Int?
    let position: Int
    let visit: ChainStop?
    let leg: ChainLeg?
}
enum DayMapJourney {
    static func stops(day: TripDay, markers: [Marker]) -> [DayMapStop] {
        let lookup = Dictionary(markers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [DayMapStop] = []
        for (routeIndex, ids) in day.chains.enumerated() {
            let route = day.scheduledRoute(at: routeIndex)
            for (position, id) in ids.enumerated() {
                guard let marker = lookup[id] else { continue }
                result.append(DayMapStop(id: "\(routeIndex)/\(position)/\(id)", marker: marker,
                    routeIndex: routeIndex, position: position,
                    visit: route.flatMap { $0.stops.indices.contains(position) ? $0.stops[position] : nil }, leg: route?.leg(at: position)))
            }
        }
        let routed = Set(day.chains.flatMap { $0 })
        for id in day.markerIds where !routed.contains(id) {
            guard let marker = lookup[id] else { continue }
            result.append(DayMapStop(id: "unplanned/\(id)", marker: marker, routeIndex: nil,
                position: 0, visit: nil, leg: nil))
        }
        return result
    }
    static func distance(after stop: DayMapStop, next: DayMapStop?, day: TripDay, routes: [DisplayRoute]) -> String? {
        guard let next, let index = stop.routeIndex, next.routeIndex == index,
              next.position == stop.position + 1 else { return nil }
        if let route = routes.first(where: { $0.id == "\(day.id)|\(index)|\(next.position)|\(stop.marker.id)|\(next.marker.id)" }),
           route.isPlanned, !route.isDashed, let distance = route.distance, distance.isFinite, distance > 0 {
            return formattedDistance(distance)
        }
        let start = stop.marker.coordinates, end = next.marker.coordinates
        guard start.isValid, end.isValid else { return nil }
        let distance = CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        return "直线 " + formattedDistance(distance)
    }
    private static func formattedDistance(_ distance: Double) -> String {
        distance < 1000 ? "\(Int(distance.rounded())) m" : String(format: "%.1f km", distance / 1000)
    }
}

final class DayPagingProgress: ObservableObject {
    @Published var position: Double?
}

private struct DayDateFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

enum DayDateIndicator {
    static func center(position: Double, centers: [Double]) -> Double? {
        guard !centers.isEmpty, position.isFinite else { return nil }
        let clamped = min(Double(centers.count - 1), max(0, position))
        let lower = Int(clamped), upper = min(lower + 1, centers.count - 1)
        return centers[lower] + (centers[upper] - centers[lower]) * (clamped - Double(lower))
    }
}

struct DayMapDateStrip: View {
    @ObservedObject var store: AppStore
    let trip: Trip
    let day: TripDay
    var identifierPrefix = "day-map-date-"
    var compact = false
    @ObservedObject var pagingProgress = DayPagingProgress()
    @State private var dateFrames: [Int: CGRect] = [:]
    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()
    private static let dayNumberFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd"
        return formatter
    }()
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: compact ? 6 : 6) {
                    ForEach(Array(trip.days.sorted { $0.date < $1.date }.enumerated()), id: \.element.id) { index, date in
                        let selected = date.id == day.id
                        let parsed = Date.fromDay(date.date)
                        let tint = Theme.color(date.colorIndex ?? index)
                        let hasPlaces = !date.markerIds.isEmpty || !date.chains.isEmpty
                        Button {
                            guard date.id != day.id else { return }
                            store.select(trip: trip, day: date, focus: false)
                            store.beginDayMapBrowsing()
                        } label: {
                            Group {
                                if compact {
                                    HStack(spacing: 5) {
                                        if selected || hasPlaces {
                                            Circle()
                                                .fill(selected ? tint : tint.opacity(0.85))
                                                .frame(width: 5, height: 5)
                                        }
                                        Text("D\(index + 1) · \(Self.dayNumberFormatter.string(from: parsed))")
                                            .font(.caption.weight(selected ? .semibold : .medium).monospacedDigit())
                                    }
                                    .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color(uiColor: .secondaryLabel))
                                    .padding(.horizontal, 11)
                                    .frame(height: 28)
                                    .background(selected ? Color(uiColor: .label) : Color.clear, in: Capsule())
                                    .frame(height: 36)
                                } else {
                                    VStack(spacing: 2) {
                                        Text(Self.weekdayFormatter.string(from: parsed))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(selected ? Color(uiColor: .systemBackground).opacity(0.68) : Color(uiColor: .secondaryLabel))
                                        Text(Self.dayNumberFormatter.string(from: parsed))
                                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color(uiColor: .label))
                                        Circle()
                                            .fill(selected ? tint : (hasPlaces ? tint.opacity(0.85) : Color.clear))
                                            .frame(width: 4.5, height: 4.5)
                                            .padding(.top, 1)
                                    }
                                    .frame(width: 44, height: 54)
                                    .background {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(Color(uiColor: .label))
                                                .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
                                        }
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: DayDateFrames.self,
                                    value: [index: geometry.frame(in: .named(identifierPrefix))])
                            })
                        }.id(date.id).accessibilityIdentifier(identifierPrefix + date.id)
                            .accessibilityLabel("第\(index + 1)天 \(JourneyDayCardContent.dateFormatter.string(from: parsed))")
                    }
                }
                .padding(.horizontal, compact ? 0 : 4)
                .padding(.vertical, compact ? 0 : 9)
                .coordinateSpace(name: identifierPrefix)
                .onPreferenceChange(DayDateFrames.self) { dateFrames = $0 }
            }
            .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(day.id, anchor: .center) }
                .onChange(of: day.id) { _, id in proxy.scrollTo(id, anchor: .center) }
        }.frame(height: compact ? 36 : 72).buttonStyle(.plain)
    }
}

struct DayMapJourneyView: View {
    @ObservedObject var store: AppStore
    var showsGrabber = true
    let onClose: () -> Void
    @State private var scrolledID: String?
    @State private var ready = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    private var stops: [DayMapStop] { store.day.map { DayMapJourney.stops(day: $0, markers: store.markers) } ?? [] }
    var body: some View {
        VStack(spacing: 8) {
            if showsGrabber { Capsule().fill(Color(uiColor: .tertiaryLabel)).frame(width: 32, height: 4).padding(.top, 4) }
            HStack(spacing: 8) {
                if let trip = store.trip, let day = store.day {
                    DayMapDateStrip(store: store, trip: trip, day: day, compact: true)
                }
                Spacer(minLength: 0)
            }.foregroundStyle(.primary).buttonStyle(.plain).padding(.horizontal, 16)
            if let day = store.day, !stops.isEmpty {
                GeometryReader { geometry in
                    let cardWidth = min(332, max(258, geometry.size.width - 54))
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                                let next = index + 1 < stops.count ? stops[index + 1] : nil
                                placeCard(stop, next: next, day: day)
                                    .frame(width: cardWidth)
                                    .id(stop.id)
                            }
                        }.scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $scrolledID, anchor: .leading)
                    .accessibilityIdentifier("day-map-chain")
                    .onChange(of: scrolledID) { _, id in
                        guard ready, let stop = stops.first(where: { $0.id == id }) else { return }
                        store.focusDayMapMarker(stop.marker.id)
                    }
                    .task(id: day.id) {
                        scrolledID = stops.first(where: { $0.marker.id == store.dayMapFocusID })?.id ?? stops.first?.id
                        await Task.yield(); ready = true
                    }
                    .onChange(of: store.dayMapFocusID) { _, id in
                        guard let stop = stops.first(where: { $0.marker.id == id }), scrolledID != stop.id else { return }
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.28)) { scrolledID = stop.id }
                    }
                }.frame(height: 108)
            } else {
                Text("这一天还没有地点").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 108)
            }
        }.padding(.top, showsGrabber ? 0 : 8).padding(.bottom, 10)
            .frame(height: DayMapPresentation.contentHeight, alignment: .top)
            .background(Color(uiColor: .systemGroupedBackground))
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
            .accessibilityElement(children: .contain).accessibilityIdentifier("day-map-journey")
    }
    private func placeCard(_ stop: DayMapStop, next: DayMapStop?, day: TripDay) -> some View {
        let focused = scrolledID == stop.id || (scrolledID == nil && stop.id == stops.first?.id)
        let sortedDays = store.trip?.days.sorted { $0.date < $1.date } ?? []
        let dayIndex = sortedDays.firstIndex { $0.id == day.id } ?? 0
        let routeTint = Theme.color(day.colorIndex ?? dayIndex)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                store.openDayMapPlaceDetails(stop.marker.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 7) {
                        if stop.routeIndex != nil {
                            Text("\(stop.position + 1)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(routeTint)
                                .frame(width: 20, height: 20)
                                .background(routeTint.opacity(0.14), in: Circle())
                        } else {
                            PlaceIconView(emoji: stop.marker.icon.emoji, size: 16)
                                .frame(width: 20, height: 20)
                        }
                        Text(store.trip?.displayTitle(for: stop.marker) ?? stop.marker.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let visit = stop.visit, let start = visit.startTime, !start.isEmpty {
                            Text(start)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let address = stop.marker.content.address, !address.isEmpty {
                        Text(address)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 12).padding(.horizontal, 14).padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("day-map-stop-" + stop.marker.id)

            Divider().opacity(0.55).padding(.horizontal, 14)

            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    nextStopSummary(after: stop, next: next, day: day)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    var components = URLComponents(string: "https://maps.apple.com/")!
                    components.queryItems = [
                        URLQueryItem(name: "daddr", value: "\(stop.marker.coordinates.latitude),\(stop.marker.coordinates.longitude)"),
                        URLQueryItem(name: "q", value: stop.marker.title)
                    ]
                    if let url = components.url { openURL(url) }
                } label: {
                    Text("导航")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("导航到\(stop.marker.title)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity).frame(height: 104)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(focused ? 0.06 : 0.025), radius: focused ? 10 : 4, x: 0, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(focused ? 0.14 : 0.06), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
    @ViewBuilder private func nextStopSummary(after stop: DayMapStop, next: DayMapStop?, day: TripDay) -> some View {
        if let next, stop.routeIndex != nil, stop.routeIndex == next.routeIndex, next.position == stop.position + 1 {
            let nextTitle = store.trip?.displayTitle(for: next.marker) ?? next.marker.title
            if let leg = stop.leg {
                TransportArtwork(mode: leg.mode, size: 12)
                let detail = [leg.serviceNumber.flatMap { $0.isEmpty ? nil : $0 } ?? leg.mode.label,
                              leg.durationMinutes.map { RouteScheduleText.duration($0) } ?? DayMapJourney.distance(after: stop, next: next, day: day, routes: store.displayRoutes)]
                    .compactMap { $0 }.joined(separator: " · ")
                Text("\(detail) → \(nextTitle)").monospacedDigit()
            } else if let distance = DayMapJourney.distance(after: stop, next: next, day: day, routes: store.displayRoutes) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 10))
                Text("下一站 \(nextTitle) · \(distance)").monospacedDigit()
            } else {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 10))
                Text("下一站 \(nextTitle)")
            }
        } else if let next {
            Image(systemName: "flag").font(.system(size: 10))
            Text(next.routeIndex.map { "随后切换至路线 \($0 + 1)" } ?? "随后：未安排地点")
        } else {
            Image(systemName: "checkmark.circle").font(.system(size: 10))
            Text("当天最后一站")
        }
    }
}
