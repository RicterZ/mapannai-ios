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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        let sortedDays = trip.days.sorted { $0.date < $1.date }
        let selectedIndex = sortedDays.firstIndex { $0.id == day.id } ?? 0
        let activePosition = pagingProgress.position ?? Double(selectedIndex)
        let nearestIndex = sortedDays.isEmpty ? 0 : min(max(0, Int(activePosition.rounded())), sortedDays.count - 1)
        let framesReady = !sortedDays.isEmpty && sortedDays.indices.allSatisfy { dateFrames[$0] != nil }
        let centers = framesReady ? sortedDays.indices.compactMap { dateFrames[$0].map { Double($0.midX) } } : []
        let widths = framesReady ? sortedDays.indices.compactMap { dateFrames[$0].map { Double($0.width) } } : []
        let indicatorCenter = DayDateIndicator.center(position: activePosition, centers: centers)
        let indicatorWidth = DayDateIndicator.center(position: activePosition, centers: widths)

        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: compact ? 6 : 6) {
                    ForEach(Array(sortedDays.enumerated()), id: \.element.id) { index, date in
                        let selected = date.id == day.id
                        let highlighted = framesReady ? abs(activePosition - Double(index)) < 0.5 : selected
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
                                        if highlighted || hasPlaces {
                                            Circle()
                                                .fill(highlighted ? tint : tint.opacity(0.85))
                                                .frame(width: 5, height: 5)
                                        }
                                        Text("D\(index + 1) · \(Self.dayNumberFormatter.string(from: parsed))")
                                            .font(.caption.weight(highlighted ? .semibold : .medium).monospacedDigit())
                                    }
                                    .foregroundStyle(highlighted ? Color(uiColor: .systemBackground) : Color(uiColor: .secondaryLabel))
                                    .padding(.horizontal, 11)
                                    .frame(height: 28)
                                    .background(!framesReady && selected ? Color(uiColor: .label) : Color.clear, in: Capsule())
                                    .frame(height: 36)
                                } else {
                                    VStack(spacing: 2) {
                                        Text(Self.weekdayFormatter.string(from: parsed))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(highlighted ? Color(uiColor: .systemBackground).opacity(0.68) : Color(uiColor: .secondaryLabel))
                                        Text(Self.dayNumberFormatter.string(from: parsed))
                                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(highlighted ? Color(uiColor: .systemBackground) : Color(uiColor: .label))
                                        Circle()
                                            .fill(highlighted ? tint : (hasPlaces ? tint.opacity(0.85) : Color.clear))
                                            .frame(width: 4.5, height: 4.5)
                                            .padding(.top, 1)
                                    }
                                    .frame(width: 44, height: 54)
                                    .background {
                                        if !framesReady && selected {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(Color(uiColor: .label))
                                                .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
                                        }
                                    }
                                }
                            }
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: highlighted)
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
                .background(alignment: .topLeading) {
                    if let center = indicatorCenter {
                        if compact, let width = indicatorWidth {
                            Capsule()
                                .fill(Color(uiColor: .label))
                                .frame(width: width, height: 28)
                                .offset(x: center - width / 2, y: 4)
                                .animation(pagingProgress.position == nil && !reduceMotion ? .spring(response: 0.28, dampingFraction: 0.86) : nil, value: selectedIndex)
                        } else if !compact {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color(uiColor: .label))
                                .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
                                .frame(width: 44, height: 54)
                                .offset(x: center - 22, y: 9)
                                .animation(pagingProgress.position == nil && !reduceMotion ? .spring(response: 0.28, dampingFraction: 0.86) : nil, value: selectedIndex)
                        }
                    }
                }
                .coordinateSpace(name: identifierPrefix)
                .onPreferenceChange(DayDateFrames.self) { dateFrames = $0 }
            }
            .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(day.id, anchor: .center) }
                .onChange(of: day.id) { _, id in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
                .onChange(of: nearestIndex) { _, target in
                    guard sortedDays.indices.contains(target) else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo(sortedDays[target].id, anchor: .center)
                    }
                }
        }.frame(height: compact ? 36 : 72).buttonStyle(.plain)
    }
}

struct DayMapJourneyView: View {
    @ObservedObject var store: AppStore
    var showsGrabber = true
    var onExpand: () -> Void = {}
    let onClose: () -> Void
    @State private var activeIndex = 0
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    private var stops: [DayMapStop] { store.day.map { DayMapJourney.stops(day: $0, markers: store.markers) } ?? [] }
    private var clampedIndex: Int {
        guard !stops.isEmpty else { return 0 }
        return min(max(0, activeIndex), stops.count - 1)
    }
    var body: some View {
        VStack(spacing: 0) {
            if let trip = store.trip, let day = store.day {
                let sortedDays = trip.days.sorted { $0.date < $1.date }
                let dayIndex = sortedDays.firstIndex { $0.id == day.id } ?? 0
                let routeTint = Theme.color(day.colorIndex ?? dayIndex)
                if !stops.isEmpty {
                    if horizontalSizeClass == .regular {
                        wideRouteChainCard(trip: trip, day: day, sortedDays: sortedDays, dayIndex: dayIndex, routeTint: routeTint)
                    } else {
                        let current = stops[clampedIndex]
                        let next = clampedIndex + 1 < stops.count ? stops[clampedIndex + 1] : nil
                        groundedRouteCard(trip: trip, day: day, sortedDays: sortedDays, dayIndex: dayIndex,
                                          routeTint: routeTint, stop: current, next: next)
                    }
                } else {
                    emptyGroundedCard(trip: trip, day: day, sortedDays: sortedDays, dayIndex: dayIndex, routeTint: routeTint)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, showsGrabber ? 6 : 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: DayMapPresentation.contentHeight, alignment: .top)
        .background(Color(uiColor: .systemBackground))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day-map-journey")
        .onAppear { syncIndexFromStore() }
        .onChange(of: store.day?.id) { _, _ in syncIndexFromStore() }
        .onChange(of: store.dayMapFocusID) { _, _ in syncIndexFromStore() }
    }

    private func syncIndexFromStore() {
        if let focusID = store.dayMapFocusID,
           let idx = stops.firstIndex(where: { $0.marker.id == focusID }) {
            activeIndex = idx
        } else {
            activeIndex = 0
        }
    }

    private func selectStop(at index: Int) {
        guard stops.indices.contains(index) else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
            activeIndex = index
        }
        store.focusDayMapMarker(stops[index].marker.id)
    }

    private func dayPickerMenu(trip: Trip, day: TripDay, sortedDays: [TripDay], dayIndex: Int, routeTint: Color, stationText: String?) -> some View {
        Menu {
            ForEach(Array(sortedDays.enumerated()), id: \.element.id) { index, candidate in
                Button {
                    guard candidate.id != day.id else { return }
                    store.select(trip: trip, day: candidate, focus: false)
                    store.beginDayMapBrowsing()
                } label: {
                    let dateStr = JourneyDayCardContent.dateFormatter.string(from: Date.fromDay(candidate.date))
                    if candidate.id == day.id {
                        Label("第\(index + 1)天 · \(dateStr)", systemImage: "checkmark")
                    } else {
                        Text("第\(index + 1)天 · \(dateStr)")
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(routeTint)
                    .frame(width: 6, height: 6)
                let dayTag = String(format: "DAY %02d", dayIndex + 1)
                Text(stationText.map { "\(dayTag) · \($0)" } ?? dayTag)
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(routeTint)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(routeTint.opacity(0.75))
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("day-map-date-\(day.id)")
        .accessibilityLabel("切换日期，当前第\(dayIndex + 1)天")
    }

    private var expandIconButton: some View {
        Button(action: onExpand) {
            HStack(spacing: 4) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 11, weight: .semibold))
                Text("行程")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Color(uiColor: .label))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("展开全天行程")
        .accessibilityIdentifier("day-map-expand")
    }

    private var stopStepperPill: some View {
        HStack(spacing: 0) {
            Button {
                selectStop(at: clampedIndex - 1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(clampedIndex > 0 ? Color(uiColor: .label) : Color(uiColor: .quaternaryLabel))
                    .frame(width: 30, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(clampedIndex <= 0)
            .accessibilityLabel("上一站")
            .accessibilityIdentifier("day-map-prev-stop")

            Rectangle()
                .fill(Color(uiColor: .separator).opacity(0.35))
                .frame(width: 0.5, height: 14)

            Button {
                selectStop(at: clampedIndex + 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(clampedIndex + 1 < stops.count ? Color(uiColor: .label) : Color(uiColor: .quaternaryLabel))
                    .frame(width: 30, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(clampedIndex + 1 >= stops.count)
            .accessibilityLabel("下一站")
            .accessibilityIdentifier("day-map-next-stop")
        }
        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
    }

    private func emptyGroundedCard(trip: Trip, day: TripDay, sortedDays: [TripDay], dayIndex: Int, routeTint: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                dayPickerMenu(trip: trip, day: day, sortedDays: sortedDays, dayIndex: dayIndex, routeTint: routeTint, stationText: nil)
                Spacer(minLength: 8)
                expandIconButton
            }
            Text("这一天还没有地点")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wideRouteChainCard(trip: Trip, day: TripDay, sortedDays: [TripDay], dayIndex: Int, routeTint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                dayPickerMenu(trip: trip, day: day, sortedDays: sortedDays, dayIndex: dayIndex,
                              routeTint: routeTint, stationText: "\(stops.count) 个地点")
                Spacer(minLength: 8)
                expandIconButton
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                            let selected = index == clampedIndex
                            let next = index + 1 < stops.count ? stops[index + 1] : nil
                            Button {
                                if selected {
                                    store.openDayMapPlaceDetails(stop.marker.id)
                                } else {
                                    selectStop(at: index)
                                }
                            } label: {
                                HStack(spacing: 9) {
                                    if stop.routeIndex != nil {
                                        Text("\(stop.position + 1)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(selected ? Color.white : routeTint)
                                            .frame(width: 22, height: 22)
                                            .background(selected ? routeTint : routeTint.opacity(0.15), in: Circle())
                                    } else {
                                        PlaceIconView(emoji: stop.marker.icon.emoji, size: 16)
                                            .frame(width: 22, height: 22)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(trip.displayTitle(for: stop.marker))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(selected ? Color(uiColor: .systemBackground) : Color(uiColor: .label))
                                            .lineLimit(1)
                                        Text(stop.visit?.startTime ?? (stop.routeIndex == nil ? "未安排" : "第 \(stop.position + 1) 站"))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(selected ? Color(uiColor: .systemBackground).opacity(0.72) : Color(uiColor: .secondaryLabel))
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 10)
                                .frame(maxWidth: 210, alignment: .leading)
                                .background(selected ? Color(uiColor: .label) : Color(uiColor: .secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .shadow(color: selected ? Color.black.opacity(0.12) : .clear, radius: 6, x: 0, y: 2)
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .accessibilityIdentifier("day-map-stop-" + stop.marker.id)

                            if let next {
                                HStack(spacing: 5) {
                                    Rectangle()
                                        .fill(routeTint.opacity(0.35))
                                        .frame(width: 12, height: 1.5)
                                    if let badge = legBadgeText(after: stop, next: next, day: day) {
                                        HStack(spacing: 3) {
                                            if let leg = stop.leg {
                                                TransportArtwork(mode: leg.mode, size: 11)
                                            } else {
                                                Image(systemName: "figure.walk")
                                                    .font(.system(size: 10, weight: .semibold))
                                            }
                                            Text(badge)
                                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        }
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
                                    }
                                    Rectangle()
                                        .fill(routeTint.opacity(0.35))
                                        .frame(width: 12, height: 1.5)
                                }
                                .padding(.horizontal, 6)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .onChange(of: clampedIndex) { _, target in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
            .accessibilityIdentifier("day-map-chain")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func groundedRouteCard(trip: Trip, day: TripDay, sortedDays: [TripDay], dayIndex: Int,
                                   routeTint: Color, stop: DayMapStop, next: DayMapStop?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                dayPickerMenu(trip: trip, day: day, sortedDays: sortedDays, dayIndex: dayIndex,
                              routeTint: routeTint, stationText: "第 \(clampedIndex + 1) / \(stops.count) 站")
                Spacer(minLength: 6)
                if stops.count > 1 {
                    stopStepperPill
                }
                expandIconButton
            }
            .padding(.bottom, 6)

            Button {
                store.openDayMapPlaceDetails(stop.marker.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(trip.displayTitle(for: stop.marker))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(stopSubtitle(stop))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("day-map-stop-" + stop.marker.id)
            .padding(.bottom, 10)

            legFooter(trip: trip, day: day, routeTint: routeTint, stop: stop, next: next)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day-map-chain")
        .simultaneousGesture(
            DragGesture(minimumDistance: 28, coordinateSpace: .local)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                    if value.translation.width < -32, clampedIndex + 1 < stops.count {
                        selectStop(at: clampedIndex + 1)
                    } else if value.translation.width > 32, clampedIndex > 0 {
                        selectStop(at: clampedIndex - 1)
                    }
                }
        )
    }

    private func stopSubtitle(_ stop: DayMapStop) -> String {
        if let visit = stop.visit, !visit.summary.isEmpty {
            return visit.summary
        }
        if let address = stop.marker.content.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
            return address
        }
        return stop.marker.icon.label
    }

    @ViewBuilder private func legFooter(trip: Trip, day: TripDay, routeTint: Color, stop: DayMapStop, next: DayMapStop?) -> some View {
        if let next {
            let nextTitle = trip.displayTitle(for: next.marker)
            Button {
                selectStop(at: clampedIndex + 1)
            } label: {
                HStack(spacing: 6) {
                    if let badge = legBadgeText(after: stop, next: next, day: day) {
                        HStack(spacing: 4) {
                            if let leg = stop.leg {
                                TransportArtwork(mode: leg.mode, size: 11)
                            } else {
                                Image(systemName: "figure.walk")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            Text(badge)
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(routeTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(routeTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .fixedSize()
                    }
                    Text("前往")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Text(nextTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("下一站 \(nextTitle)")
        } else {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(routeTint)
                Text("当天最后一站")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if stops.count > 1 {
                    Button {
                        selectStop(at: clampedIndex - 1)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("上一站")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func legBadgeText(after stop: DayMapStop, next: DayMapStop, day: TripDay) -> String? {
        let sameRoute = stop.routeIndex != nil && stop.routeIndex == next.routeIndex && next.position == stop.position + 1
        guard sameRoute else { return nil }
        if let leg = stop.leg {
            let primary = leg.serviceNumber.flatMap { $0.isEmpty ? nil : $0 } ?? leg.mode.label
            let detail = leg.durationMinutes.map { RouteScheduleText.duration($0) }
                ?? DayMapJourney.distance(after: stop, next: next, day: day, routes: store.displayRoutes)
            return [primary, detail].compactMap { $0 }.joined(separator: " · ")
        }
        return DayMapJourney.distance(after: stop, next: next, day: day, routes: store.displayRoutes)
    }
}
