import SwiftUI
import UniformTypeIdentifiers
import UIKit
import Combine

struct TripEditorView: View {
    @ObservedObject var store: AppStore
    let trip: Trip?
    var initial: TripSaveDraft? = nil
    var body: some View { TripCreationView(store: store, trip: trip, initial: initial) }
}
/// Shared page for archive navigation and the expanded map panel.
struct DayDetailPage: View {
    @ObservedObject var store: AppStore
    let trip: Trip
    let day: TripDay
    var showsNavigation = true
    var sidebarNavigation = false
    var closeIdentifier = "archive-day-close"
    var mapIdentifier = "archive-day-map"
    let onClose: () -> Void
    let onMap: () -> Void
    @State private var editingPlaces = false
    @State private var newChainRequest: ChainEditRequest?
    @State private var showingGuide = false
    @State private var pagingDayID: String?
    @State private var cachedDistances: [String: Double] = [:]
    // Only the date strip observes frame-by-frame progress, not the paged lists.
    @State private var pagingProgress = DayPagingProgress()
    private var days: [TripDay] { trip.days.sorted { $0.date < $1.date } }
    private var selectedDay: Binding<String> {
        Binding(get: { pagingDayID ?? day.id }, set: { id in
            guard !editingPlaces else { return }
            pagingDayID = id
        })
    }
    var body: some View {
        VStack(spacing: 0) {
            if !showsNavigation || sidebarNavigation {
                HStack(spacing: 8) {
                    DayMapDateStrip(store: store, trip: trip, day: day, identifierPrefix: "day-detail-date-", pagingProgress: pagingProgress)
                        .opacity(editingPlaces ? 0.42 : 1)
                        .disabled(editingPlaces)
                    if editingPlaces {
                        DayEditingDoneButton(editing: $editingPlaces)
                    } else {
                        HStack(spacing: 6) {
                            if !sidebarNavigation {
                                Button(action: onMap) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "map")
                                            .font(.system(size: 13, weight: .semibold))
                                        Text("地图")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .fixedSize()
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 11)
                                    .frame(height: 32)
                                    .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("查看单日地图")
                                .accessibilityIdentifier(mapIdentifier)
                            }
                            if store.canEditItinerary {
                                Button { store.beginAddingPlace(to: day) } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .frame(width: 32, height: 32)
                                        .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                                        .frame(width: 36, height: 44)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityLabel("添加地点")
                                    .accessibilityIdentifier("day-search-add-place")
                            }
                            Menu {
                                Button("全程导览", systemImage: "map") {
                                    showingGuide = true
                                }
                                if store.canEditItinerary {
                                    Divider()
                                    Button("整理与排序", systemImage: "arrow.up.arrow.down") {
                                        withAnimation(AppMotion.listMutation(reduceMotion: UIAccessibility.isReduceMotionEnabled)) {
                                            editingPlaces = true
                                        }
                                    }
                                    Button("新建路线", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                                        newChainRequest = ChainEditRequest(day: day, index: nil, ids: [])
                                    }
                                    Button("编辑当日标题", systemImage: "pencil") {
                                        store.beginDayEditor(trip: trip, day: day)
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .frame(width: 32, height: 32)
                                    .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                                    .frame(width: 36, height: 44)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel("当日行程操作")
                                .accessibilityIdentifier("day-top-more")
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 4)
                    .background(Color(uiColor: .systemBackground))
            }
            TabView(selection: selectedDay) {
                ForEach(days) { date in
                    VStack(spacing: 0) {
                        DayContentsView(store: store, day: date, cachedDistances: cachedDistances, showsDaySummary: true, showsEditingAction: false, showsEditingDone: false, editingPlaces: $editingPlaces)
                            .listStyle(.plain).scrollContentBackground(.hidden)
                            .ignoresSafeArea(.container, edges: .bottom)
                            .background(Color(uiColor: .systemBackground))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .accessibilityIdentifier("day-detail-page-" + date.id)
                    .accessibilityHidden(date.id != day.id)
                    .tag(date.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(.container, edges: .bottom)
            .sheet(item: $newChainRequest) { ChainEditorView(store: store, request: $0) }
            .fullScreenCover(isPresented: $showingGuide) {
                JourneyGuideView(store: store, trip: trip, markers: store.markers) { target in
                    pagingDayID = target.id
                    store.select(trip: trip, day: target, focus: false)
                    if !sidebarNavigation {
                        store.beginDayMapBrowsing()
                    }
                }
            }
            .sheet(item: Binding(
                get: { (store.dayMapBrowsing || sidebarNavigation) && store.dayEditorDraft?.tripID == trip.id ? store.dayEditorDraft : nil },
                set: { if $0 == nil, store.dayEditorDraft?.tripID == trip.id { store.dayEditorDraft = nil } }
            )) { draft in
                JourneyDayEditor(store: store, draft: draft)
            }
            .background(DayPagingInteraction(enabled: !editingPlaces, progress: pagingProgress, dayIndex: days.firstIndex { $0.id == day.id } ?? 0) { targetIndex in
                let clamped = min(max(0, targetIndex), max(0, days.count - 1))
                guard !editingPlaces, days.indices.contains(clamped) else {
                    pagingProgress.position = nil
                    return
                }
                let next = days[clamped]
                guard next.id != day.id else {
                    pagingProgress.position = nil
                    return
                }
                pagingDayID = next.id
                store.select(trip: trip, day: next)
            })
        }
            .onChange(of: day.id) { _, id in
                pagingDayID = id
                pagingProgress.position = nil
            }
            .task(id: distanceSnapshotID) {
                cachedDistances = [:]
                let distances = try? await store.cachedRouteDistances(for: days)
                guard !Task.isCancelled else { return }
                cachedDistances = distances ?? [:]
            }
            .onReceive(store.$displayRoutes) { routes in
                for route in routes {
                    if route.isPlanned, !route.isDashed,
                       let distance = route.distance, distance.isFinite, distance >= 0 {
                        cachedDistances[route.id] = distance
                    } else {
                        cachedDistances[route.id] = nil
                    }
                }
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("第\((trip.days.sorted { $0.date < $1.date }.firstIndex { $0.id == day.id } ?? 0) + 1)天")
            .navigationBarTitleDisplayMode(.inline).navigationBarBackButtonHidden()
            .toolbar(showsNavigation ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: sidebarNavigation ? "chevron.left" : "xmark").font(.system(size: 20, weight: .regular)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(sidebarNavigation ? "返回旅途" : "关闭日详情").accessibilityIdentifier(closeIdentifier)
                }.journeyBareBackground
                ToolbarItem(placement: .topBarTrailing) {
                    if editingPlaces { DayEditingDoneButton(editing: $editingPlaces) }
                    else if showsNavigation && !sidebarNavigation {
                        Button(action: onMap) {
                            Image(systemName: "map")
                                .font(.system(size: 20, weight: .regular)).foregroundStyle(Color(uiColor: .label))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("地图")
                            .accessibilityIdentifier(mapIdentifier).buttonStyle(.plain)
                    }
                }.journeyBareBackground
            }
    }
    private struct DistanceSnapshotID: Hashable {
        let days: [TripDay]
        let markers: [Marker]
        let server: String
        let provider: MapServiceProvider
    }
    private var distanceSnapshotID: DistanceSnapshotID {
        DistanceSnapshotID(days: days, markers: store.markers, server: store.settings.baseURL,
            provider: store.mapConfiguration.directionsProvider)
    }
}

/// Disable only the horizontal page scroll during place sorting, not the vertical lists.
private struct DayPagingInteraction: UIViewRepresentable {
    let enabled: Bool
    let progress: DayPagingProgress
    let dayIndex: Int
    let onSettled: (Int) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var pending: DispatchWorkItem?
        var observation: NSKeyValueObservation?
        weak var observedScroll: UIScrollView?
        var idleOffset: CGFloat?
        var origin: (offset: CGFloat, index: Int)?
        var dayIndex = 0
        var progress: DayPagingProgress?
        var onSettled: (Int) -> Void = { _ in }
        func track(_ scroll: UIScrollView) {
            guard observedScroll !== scroll else { return }
            observedScroll = scroll; idleOffset = scroll.contentOffset.x
            observation = scroll.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
                guard let self, scroll.bounds.width > 0 else { return }
                if scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                    if self.origin == nil { self.origin = (self.idleOffset ?? scroll.contentOffset.x, self.dayIndex) }
                    if let origin = self.origin {
                        self.progress?.position = Double(origin.index) + Double((scroll.contentOffset.x - origin.offset) / scroll.bounds.width)
                    }
                    self.observe(scroll, onSettled: self.onSettled)
                } else { self.idleOffset = scroll.contentOffset.x }
            }
        }
        deinit { pending?.cancel() }
        func observe(_ scroll: UIScrollView, onSettled: @escaping (Int) -> Void) {
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak scroll] in
                guard let self, let scroll else { return }
                if scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
                    self.observe(scroll, onSettled: onSettled)
                } else {
                    let settledPosition = self.progress?.position
                    self.origin = nil; self.idleOffset = scroll.contentOffset.x
                    if let settledPosition {
                        let target = Int(settledPosition.rounded())
                        if target != self.dayIndex {
                            // Keep position pinned at target until day.id updates so the date indicator never snaps back.
                            self.progress?.position = Double(target)
                            onSettled(target)
                            return
                        }
                    }
                    self.progress?.position = nil
                }
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: work)
        }
    }
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async {
            guard view.window != nil else { return }
            var ancestor = view.superview
            while let parent = ancestor {
                if let scroll = pagingScroll(in: parent) {
                    scroll.isScrollEnabled = enabled
                    context.coordinator.progress = progress
                    context.coordinator.dayIndex = dayIndex
                    context.coordinator.onSettled = onSettled
                    context.coordinator.track(scroll)
                    context.coordinator.observe(scroll, onSettled: onSettled)
                    return
                }
                ancestor = parent.superview
            }
        }
    }
    private func pagingScroll(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.isPagingEnabled { return scroll }
        for child in view.subviews {
            if let scroll = pagingScroll(in: child) { return scroll }
        }
        return nil
    }
}

/// Cover first; category artwork only when no cover is available.
struct DayPlaceArtwork: View {
    let marker: Marker
    var fallbackBackground = Color(uiColor: .secondarySystemBackground)
    var trips: [Trip] = []
    var tripID: String? = nil
    @State private var photo: UIImage?
    private var url: URL? { PlaceImage.image(marker: marker, trips: trips, tripID: tripID).flatMap(imageURL) }
    var body: some View {
        Group {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                PlaceIconView(emoji: marker.icon.emoji, size: 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(fallbackBackground)
            }
        }.task(id: url) {
            photo = nil
            guard let url else { return }
            let loaded = await JourneyPhotoCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            photo = loaded
        }
    }
}

struct DayEditingDoneButton: View {
    @Binding var editing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button {
            withAnimation(AppMotion.listMutation(reduceMotion: reduceMotion)) { editing = false }
        } label: {
            Text("完成")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Color(uiColor: .label), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("完成编辑").accessibilityIdentifier("day-edit-done")
    }
}

struct DayContentsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var dayTitleSize: CGFloat = 24
    @ObservedObject var store: AppStore
    let day: TripDay
    var cachedDistances: [String: Double] = [:]
    var showsDaySummary = false
    var showsEditingAction = true
    var showsEditingDone = true
    @Environment(\.colorScheme) private var colorScheme
    @State private var chainEditor: ChainEditRequest?
    @State private var scheduleEditor: RouteScheduleRequest?
    @State private var deletingDay = false
    @State private var deletingChain: Int?
    @State private var collapsedRoutes: Set<Int> = []
    @Binding var editingPlaces: Bool
    @State private var selectedPlaces: Set<DayPlaceReference> = []
    @State private var transferRequest: DayPlaceTransferRequest?
    @State private var deletingPlaces: Set<DayPlaceReference> = []
    private var summaryHeader: some View {
        let trimmedTitle = day.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trip = store.trips.first { $0.id == day.tripId }
        let sortedDays = trip?.days.sorted { $0.date < $1.date } ?? []
        let dayIndex = (sortedDays.firstIndex { $0.id == day.id } ?? 0) + 1
        let dayNumberText = String(format: "%02d", dayIndex)
        let firstStart = day.chains.indices.compactMap { day.scheduledRoute(at: $0)?.stops.first?.startTime }.first { !$0.isEmpty }
        let subtitleParts = [
            "\(day.markerIds.count) 个地点",
            day.chains.count > 1 ? "\(day.chains.count) 条路线" : nil,
            firstStart.map { "\($0) 出发" }
        ].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(editingPlaces ? "整理与排序" : "DAY \(dayNumberText)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(routeTint)
                        if !editingPlaces {
                            Text("·")
                                .font(.caption2)
                                .foregroundStyle(.quaternary)
                            Text(JourneyDayCardContent.dateFormatter.string(from: Date.fromDay(day.date)))
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        if let trip, store.canEditItinerary, !editingPlaces { store.beginDayEditor(trip: trip, day: day) }
                    } label: {
                        Text(trimmedTitle.isEmpty ? "第 \(dayIndex) 天" : trimmedTitle)
                            .font(.system(size: dayTitleSize, weight: .bold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                    Text(editingPlaces ? "拖动右侧 ≡ 调整顺序 · 勾选可批量移动或删除" : subtitleParts)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.top, 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !editingPlaces {
                    Text(dayNumberText)
                        .font(.system(size: 32, weight: .light).monospacedDigit())
                        .foregroundStyle(Color(uiColor: .label).opacity(0.11))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 12)
            Divider().opacity(0.55)
        }
        .accessibilityIdentifier("day-detail-summary")
    }
    var body: some View {
        List {
            if showsDaySummary {
                Section {
                    summaryHeader
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
                    .deleteDisabled(true)
                    .moveDisabled(true)
                }
            }
            Group {

            ForEach(Array(day.chains.enumerated()), id: \.offset) { index, chain in
                Section {
                    if day.chains.count > 1 {
                        routeHeader(index: index, chain: chain)
                            .deleteDisabled(true)
                            .moveDisabled(true)
                    }
                    if editingPlaces || !collapsedRoutes.contains(index) {
                        ForEach(chain.enumerated().map { RoutePlaceSlot(markerID: $0.element, position: $0.offset, visitID: day.visitID(route: index, position: $0.offset)) }) { slot in
                            let id = slot.markerID
                            let position = slot.position
                            let reference = DayPlaceReference(markerID: id, routeIndex: index, visitID: slot.visitID)
                            if let marker = store.markers.first(where: { $0.id == id }) {
                                let scheduledRoute = day.scheduledRoute(at: index)
                                VStack(spacing: 0) {
                                    RoutePlaceSelectionButton(store: store, dayID: day.id, routeIndex: index, marker: marker, tint: routeTint,
                                        editing: editingPlaces,
                                        selected: selectedPlaces.contains(reference),
                                        toggleSelection: { toggleSelection(reference) },
                                        stop: scheduledRoute?.stops[position], editPlaces: { beginPlaceEditing() },
                                        editSchedule: {
                                            if let scheduledRoute { openSchedule(scheduledRoute, position: position, transport: false) }
                                        })
                                    .padding(.top, position == 0 && !editingPlaces ? 12 : 0)
                                    .padding(.bottom, (!editingPlaces && position == chain.count - 1) ? 14 : 0)
                                    if !editingPlaces && position + 1 < chain.count {
                                        transportRow(chain: chain, index: index, position: position)
                                    }
                                }
                                .background {
                                    if !editingPlaces && chain.count > 1 {
                                        RouteSequenceLine(first: position == 0, last: position == chain.count - 1)
                                            .stroke(routeTint.opacity(0.45), lineWidth: 1.5)
                                            .allowsHitTesting(false).accessibilityHidden(true)
                                    }
                                }
                                .listRowBackground(Color(uiColor: .systemBackground))
                                .listRowSeparator(editingPlaces ? .visible : .hidden, edges: .bottom)
                                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                                .deleteDisabled(true)
                                .moveDisabled(!store.canEditItinerary)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if !editingPlaces && store.canEditItinerary {
                                        Button(role: .destructive) {
                                            deletingPlaces = [reference]
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                        Button {
                                            makeDayPlaceUnplanned(id, from: index, visitID: reference.visitID)
                                        } label: {
                                            Label("移出路线", systemImage: "arrow.uturn.left")
                                        }.tint(.orange)
                                    }
                                }
                                .contextMenu {
                                    if !editingPlaces && store.canEditItinerary {
                                        if let scheduledRoute {
                                            Button("编辑时间与备注", systemImage: "clock") {
                                                openSchedule(scheduledRoute, position: position, transport: false)
                                            }
                                        }
                                        Button("移到其他天", systemImage: "arrow.right") {
                                            transferRequest = DayPlaceTransferRequest(source: day, ids: [id], references: [reference], copy: false)
                                        }
                                        Button("复制到其他天", systemImage: "square.on.square") {
                                            transferRequest = DayPlaceTransferRequest(source: day, ids: [id], references: [reference], copy: true)
                                        }
                                        Button("移出路线", systemImage: "arrow.uturn.left") {
                                            makeDayPlaceUnplanned(id, from: index, visitID: reference.visitID)
                                        }
                                        Divider()
                                        DestructiveMenuButton(title: "从今日删除", systemImage: "trash") {
                                            deletingPlaces = [reference]
                                        }
                                    }
                                }
                                .accessibilityAction(named: "移出路线") { makeDayPlaceUnplanned(id, from: index, visitID: reference.visitID) }
                            }
                        }
                        .onMove { from, to in
                            reorderRoute(index: index, from: from, to: to)
                        }
                    }

                }
            }
            let available = Set(store.markers.map(\.id))
            let unlinked = store.unplannedVisits(for: day).filter { available.contains($0.markerId) }
            if !unlinked.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    Divider().opacity(0.55).padding(.bottom, 12)
                    Text("未收入路线 · \(unlinked.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("day-unplanned-heading")
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))
                .listRowSeparator(.hidden)
                .deleteDisabled(true)
                .moveDisabled(true)
                    ForEach(unlinked) { visit in
                        let id = visit.markerId
                        let reference = DayPlaceReference(markerID: id, routeIndex: nil, visitID: visit.id)
                        if let marker = store.markers.first(where: { $0.id == id }) {
                            RoutePlaceSelectionButton(store: store, dayID: day.id, routeIndex: nil,
                                marker: marker, tint: .secondary,
                                editing: editingPlaces,
                                selected: selectedPlaces.contains(reference),
                                toggleSelection: { toggleSelection(reference) },
                                editPlaces: { beginPlaceEditing() },
                                quickAddToRoute: (!day.chains.isEmpty && store.canEditItinerary) ? {
                                    appendUnplanned(markerID: id, visitID: visit.id, toRoute: 0)
                                } : nil)
                                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                                .listRowSeparator(.visible, edges: .bottom)
                                .deleteDisabled(true)
                                .moveDisabled(true)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    if !editingPlaces && store.canEditItinerary {
                                        Button(role: .destructive) {
                                            Task { await store.removeMarker(id, from: day, animated: !reduceMotion) }
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                                }
                                .contextMenu {
                                    if !editingPlaces && store.canEditItinerary {
                                        if !day.chains.isEmpty {
                                            Button("加入路线 1", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                                                appendUnplanned(markerID: id, visitID: visit.id, toRoute: 0)
                                            }
                                        } else {
                                            Button("以此创建路线", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                                                chainEditor = ChainEditRequest(day: day, index: nil, ids: [id])
                                            }
                                        }
                                        Button("移到其他天", systemImage: "arrow.right") {
                                            transferRequest = DayPlaceTransferRequest(source: day, ids: [id], references: [reference], copy: false)
                                        }
                                        Button("复制到其他天", systemImage: "square.on.square") {
                                            transferRequest = DayPlaceTransferRequest(source: day, ids: [id], references: [reference], copy: true)
                                        }
                                        Divider()
                                        DestructiveMenuButton(title: "从今日移除", systemImage: "trash") {
                                            Task { await store.removeMarker(id, from: day, animated: !reduceMotion) }
                                        }
                                    }
                                }
                                .accessibilityAction(named: "从当天移除") {
                                    Task { await store.removeMarker(id, from: day, animated: !reduceMotion) }
                                }

                        }
                    }
            }
            } else if day.chains.isEmpty && !editingPlaces {
                Section {
                    VStack(spacing: 12) {
                        Text("今天还没有安排地点")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if store.canEditItinerary {
                            Button { store.beginAddingPlace(to: day) } label: {
                                Label("添加地点", systemImage: "plus")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 16).frame(height: 38)
                                    .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .deleteDisabled(true)
                    .moveDisabled(true)
                }
            }
            }.listRowBackground(Color(uiColor: .systemBackground))
                .listRowSeparator(.hidden)

        }
        .listSectionSpacing(0)
        .environment(\.defaultMinListRowHeight, 0)
        .environment(\.editMode, Binding(get: { editingPlaces ? .active : .inactive }, set: { editingPlaces = $0.isEditing }))
        .animation(AppMotion.listMutation(reduceMotion: reduceMotion), value: editingPlaces)
        .onChange(of: editingPlaces) { _, editing in
            if editing { collapsedRoutes = [] }
            else { selectedPlaces = [] }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if editingPlaces && showsEditingDone {
                HStack { Spacer(); DayEditingDoneButton(editing: $editingPlaces) }
                    .padding(.horizontal, 16).background(Color(uiColor: .systemBackground))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if editingPlaces { placeEditingBar }
        }
        .edgeAttachedPanel(isPresented: Binding(get: { transferRequest != nil }, set: { if !$0 { transferRequest = nil } }), dimsBackground: true) {
            if let request = transferRequest {
                DayPlaceTransferPicker(store: store, request: request, onCancel: { transferRequest = nil }) {
                    selectedPlaces = []; editingPlaces = false; transferRequest = nil
                }
            }
        }
        .sheet(isPresented: Binding(get: { !deletingPlaces.isEmpty }, set: { if !$0 { deletingPlaces = [] } })) {
            let ids = deletingPlaces
            let sourceDay = day
            let submit: (TripDay) -> Void = { updated in
                deletingPlaces = []
                guard store.trips.first(where: { $0.id == sourceDay.tripId })?.days.first(where: { $0.id == sourceDay.id }) == sourceDay else {
                    store.errorMessage = "行程已更新，请重新选择地点。"
                    return
                }
                if store.saveDayInBackground(updated) { selectedPlaces.subtract(ids) }
            }
            let choices = [DeletionConfirmationChoice(id: "today", title: "从今天删除") {
                guard store.trips.flatMap(\.days).contains(sourceDay) else {
                    store.errorMessage = "行程已更新，请重新选择地点。"; return
                }
                let pending = store.unplannedVisits(for: sourceDay)
                let pendingIDs = Set(ids.compactMap(\.visitID))
                let remainingPending = pending.filter { !pendingIDs.contains($0.id) }
                var updated = sourceDay.removingReferences(ids)
                for visit in remainingPending where !updated.markerIds.contains(visit.markerId) { updated.markerIds.append(visit.markerId) }
                if store.saveDayInBackground(updated, pendingVisits: remainingPending) {
                    deletingPlaces = []; selectedPlaces.subtract(ids)
                }
            }] + sourceDay.chains.indices.filter { index in
                ids.contains { $0.routeIndex == index }
            }.map { index in
                DeletionConfirmationChoice(id: "route-\(index)", title: "从路线\(index + 1)删除") {
                    let references = Set(ids.filter { $0.routeIndex == index })
                    submit(sourceDay.removingReferences(references, keepMembership: true))
                }
            }
            DeletionConfirmationView(store: store, title: "删除地点", message: "仅移除选中的访问，不影响同一地点的其他访问。移出路线会保留当天地点，收藏和其他日期不受影响。", kind: "day-places", offersExclusiveMarkers: false, choices: choices) { _ in }

        }
        .onChange(of: day.placeReferences) { _, _ in selectedPlaces = [] }
        .onChange(of: day.chains) { _, _ in selectedPlaces = [] }
        .onChange(of: day.id) { _, _ in selectedPlaces = []; editingPlaces = false }
        .sheet(item: $chainEditor) { ChainEditorView(store: store, request: $0) }
        .sheet(item: $scheduleEditor) {
            RouteScheduleEditor(store: store, request: $0)
        }
        .sheet(isPresented: $deletingDay) { DayDeletionView(store: store, day: day) }
        .sheet(isPresented: Binding(get: { deletingChain != nil }, set: { if !$0 { deletingChain = nil } })) {
            if let index = deletingChain {
                let sourceDay = day
                DeletionConfirmationView(store: store, title: "删除路线", message: "删除路线\(index + 1)的访问顺序，保留当天地点、收藏和其他路线。", kind: "route", offersExclusiveMarkers: false, allowsQueuedWrites: true) { _ in
                    deletingChain = nil
                    guard var latest = store.trips.first(where: { $0.id == sourceDay.tripId })?.days.first(where: { $0.id == sourceDay.id }),
                          latest == sourceDay, latest.chains.indices.contains(index) else {
                        store.errorMessage = "行程已更新，请重新选择路线。"
                        return
                    }
                    latest.removeRoute(at: index)
                    if store.saveDayInBackground(latest, animated: !reduceMotion) {
                        collapsedRoutes = Set(collapsedRoutes.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
                    }
                }
            }
        }
    }
    private func beginPlaceEditing(_ id: String? = nil) {
        guard store.canEditItinerary else { return }
        withAnimation(AppMotion.listMutation(reduceMotion: reduceMotion)) {
            editingPlaces = true
            if let id { selectedPlaces.insert(DayPlaceReference(markerID: id, routeIndex: nil)) }
        }
    }
    private func toggleSelection(_ reference: DayPlaceReference) {
        if selectedPlaces.contains(reference) { selectedPlaces.remove(reference) }
        else { selectedPlaces.insert(reference) }
    }
    private func reorderRoute(index: Int, from: IndexSet, to: Int) {
        guard store.canEditItinerary,
              let ti = store.trips.firstIndex(where: { $0.id == day.tripId }),
              let di = store.trips[ti].days.firstIndex(where: { $0.id == day.id }) else { return }
        var current = store.trips[ti].days[di]
        guard current == day, current.chains.indices.contains(index) else { return }
        var orders = current.chains.enumerated().map { r, ids in
            ids.indices.map { current.visit(route: r, position: $0) }
        }
        orders[index].move(fromOffsets: from, toOffset: to)
        guard TripDay.allowsVisitOrder(orders[index].map(\.markerId)) else {
            store.errorMessage = "同一地点不能连续出现。"
            return
        }
        current.setVisitOrders(orders)
        _ = store.saveDayInBackground(current, animated: false)
    }
    private func appendUnplanned(markerID: String, visitID: String, toRoute routeIndex: Int) {
        guard store.canEditItinerary,
              let ti = store.trips.firstIndex(where: { $0.id == day.tripId }),
              let di = store.trips[ti].days.firstIndex(where: { $0.id == day.id }) else { return }
        var current = store.trips[ti].days[di]
        guard current == day, current.chains.indices.contains(routeIndex) else { return }
        guard current.chains[routeIndex].last != markerID else { return }
        var orders = current.chains.enumerated().map { r, ids in
            ids.indices.map { current.visit(route: r, position: $0) }
        }
        orders[routeIndex].append(ChainStop(id: "stop_" + UUID().uuidString, markerId: markerID))
        current.setVisitOrders(orders)
        let remaining = store.unplannedVisits(for: day).filter { $0.id != visitID }
        _ = store.saveDayInBackground(current, animated: !reduceMotion, pendingVisits: remaining)
    }
    private var placeEditingBar: some View {
        let hasSelection = !selectedPlaces.isEmpty && store.canEditItinerary
        return HStack(spacing: 16) {
            Button {
                selectedPlaces = selectedPlaces.count == day.placeReferences.count ? [] : day.placeReferences
            } label: {
                HStack(spacing: 4) {
                    Text(selectedPlaces.count == day.placeReferences.count ? "取消全选" : "全选")
                    if !selectedPlaces.isEmpty {
                        Text("(\(selectedPlaces.count))")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(day.markerIds.isEmpty)
            .accessibilityIdentifier("day-select-all")

            Spacer(minLength: 8)

            HStack(spacing: 20) {
                Button {
                    transferRequest = DayPlaceTransferRequest(source: day, ids: Set(selectedPlaces.map(\.markerID)), references: selectedPlaces, copy: false)
                } label: {
                    Label("移动", systemImage: "arrow.right")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .opacity(hasSelection ? 1 : 0.3)
                .disabled(!hasSelection)
                .accessibilityIdentifier("day-selection-move")

                Button {
                    transferRequest = DayPlaceTransferRequest(source: day, ids: Set(selectedPlaces.map(\.markerID)), references: selectedPlaces, copy: true)
                } label: {
                    Label("复制", systemImage: "square.on.square")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .opacity(hasSelection ? 1 : 0.3)
                .disabled(!hasSelection)
                .accessibilityIdentifier("day-selection-copy")

                Button(role: .destructive) {
                    deletingPlaces = selectedPlaces
                } label: {
                    Label("删除", systemImage: "trash")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.red)
                .opacity(hasSelection ? 1 : 0.3)
                .disabled(!hasSelection)
                .accessibilityIdentifier("day-selection-delete")
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day-place-editing-bar")
    }
    private var routeTint: Color {
        let sortedDays = store.trips.first { $0.id == day.tripId }?.days.sorted { $0.date < $1.date } ?? []
        let dayIndex = sortedDays.firstIndex { $0.id == day.id } ?? 0
        return Theme.color(day.colorIndex ?? dayIndex)
    }
    private var daySummary: String {
        let days = store.trips.first { $0.id == day.tripId }?.days.sorted { $0.date < $1.date } ?? []
        let index = days.firstIndex { $0.id == day.id } ?? 0
        let summary = JourneyDaySummary(day: day, index: index, markers: store.markers, trip: store.trips.first { $0.id == day.tripId })
        return summary.theme ?? "\(summary.count) 个地点 · \(day.chains.count) 条路线"
    }
    private func makeDayPlaceUnplanned(_ id: String, from source: Int?, visitID: String? = nil, animated: Bool = true) {
        guard let ti = store.trips.firstIndex(where: { $0.id == day.tripId }),
              let di = store.trips[ti].days.firstIndex(where: { $0.id == day.id }),
              store.canEditItinerary else { return }
        var current = store.trips[ti].days[di]
        guard current == day, let source, current.chains.indices.contains(source) else { return }
        commitDay(current.removingReferences([DayPlaceReference(markerID: id, routeIndex: source, visitID: visitID)], keepMembership: true),
            animated: animated && !reduceMotion)
    }

    /// Preview data has no backend, so it is edited in place.
    @discardableResult private func commitDay(_ updated: TripDay, animated: Bool) -> Bool {
        guard store.tripPlacesPreview,
              let ti = store.trips.firstIndex(where: { $0.id == updated.tripId }),
              let di = store.trips[ti].days.firstIndex(where: { $0.id == updated.id }) else {
            return store.saveDayInBackground(updated, animated: animated)
        }
        withAnimation(animated ? AppMotion.listMutation(reduceMotion: reduceMotion) : nil) { store.trips[ti].days[di] = updated }
        store.rebuildRoutes(preservingPlannedGeometry: true)
        return true
    }

    private func routeHeader(index: Int, chain: [String]) -> some View {
                    VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        HStack(alignment: .center, spacing: 9) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(routeTint)
                                .accessibilityHidden(true)
                            Text("路线 \(index + 1)")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                                .fixedSize()
                            Spacer(minLength: 8)
                            if !editingPlaces {
                                Text("\(chain.count) 个地点")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .padding(.leading, 16)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("route-heading-\(index)")
                        if !editingPlaces { Button {
                            withAnimation(AppMotion.disclosure(reduceMotion: reduceMotion)) {
                                if collapsedRoutes.contains(index) { collapsedRoutes.remove(index) }
                                else { collapsedRoutes.insert(index) }
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .rotationEffect(.degrees(collapsedRoutes.contains(index) ? 0 : 90))
                                .frame(width: 38, height: 46)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: true)
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("\(collapsedRoutes.contains(index) ? "展开" : "收起")路线 \(index + 1)")
                        .accessibilityValue(collapsedRoutes.contains(index) ? "已收起" : "已展开")
                        .accessibilityIdentifier("route-toggle-\(index)") }
                        if !editingPlaces {
                            Menu {
                                Button("整理与排序", systemImage: "arrow.up.arrow.down") { beginPlaceEditing() }
                                    .foregroundStyle(Color(uiColor: .label)).tint(Color(uiColor: .label))
                                Button("删除路线", systemImage: "trash", role: .destructive) { deletingChain = index }
                                    .disabled(!store.canEditItinerary)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 14, weight: .medium))
                                    .frame(width: 36, height: 46)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.borderless).foregroundStyle(.tertiary)
                                .padding(.trailing, 8)
                                .accessibilityLabel("路线操作").accessibilityIdentifier("route-actions-\(index)")
                        }
                    }
                    if editingPlaces || !collapsedRoutes.contains(index) {
                        Divider().padding(.leading, 16)
                    }
                    }
                    .accessibilityAction(named: "编辑行程") { beginPlaceEditing() }
                    .selectionDisabled()
                    .font(.body)
                    .listRowBackground(Color(uiColor: .systemBackground))
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    @ViewBuilder private func transportRow(chain: [String], index: Int, position: Int) -> some View {
        if let route = day.scheduledRoute(at: index) {
            RouteTransportRow(leg: route.leg(at: position),
                distance: routeDistance(chain: chain, index: index, position: position + 1),
                tint: routeTint, editing: editingPlaces, interactive: store.canEditItinerary) {
                    openSchedule(route, position: position, transport: true)
                }
                .padding(.leading, 88)
                .padding(.trailing, 16)
                .accessibilityIdentifier("route-\(index)-transport-\(position)")
        } else if let distance = routeDistance(chain: chain, index: index, position: position + 1) {
            RouteTransportRow(leg: nil, distance: distance, tint: routeTint, editing: editingPlaces, interactive: false) {}
                .padding(.leading, 88)
                .padding(.trailing, 16)
        }
    }

    private func openSchedule(_ route: RouteChain, position: Int, transport: Bool) {
        guard store.canEditItinerary,
              let currentDay = store.trips.first(where: { $0.id == day.tripId })?.days.first(where: { $0.id == day.id }),
              let currentRoute = currentDay.routeChains?.first(where: { $0.id == route.id }),
              route.stops.indices.contains(position),
              let currentPosition = currentRoute.stops.firstIndex(where: { $0.id == route.stops[position].id }),
              !transport || currentRoute.stops.indices.contains(currentPosition + 1) else { return }
        let names = Dictionary(store.markers.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        scheduleEditor = RouteScheduleRequest(day: currentDay, route: currentRoute, position: currentPosition, isTransport: transport,
            fromTitle: names[currentRoute.stops[currentPosition].markerId] ?? "地点",
            toTitle: transport ? names[currentRoute.stops[currentPosition + 1].markerId] ?? "地点" : nil)
    }
    private func routeDistance(chain: [String], index: Int, position: Int) -> String? {
        #if DEBUG
        if store.demo, ProcessInfo.processInfo.arguments.contains("--route-distance-preview"), position > 0, position < chain.count {
            return position == 1 ? "850 m" : "1.2 km"
        }
        #endif
        guard position > 0, position < chain.count else { return nil }
        let id = "\(day.id)|\(index)|\(position)|\(chain[position - 1])|\(chain[position])"
        let route = store.displayRoutes.first { $0.id == id }
        guard let distance = route.flatMap({ $0.isPlanned && !$0.isDashed ? $0.distance : nil }) ?? cachedDistances[id],
              distance.isFinite, distance >= 0 else { return nil }
        return distance < 1000 ? "\(Int(distance.rounded())) m" : String(format: "%.1f km", distance / 1000)
    }

}
/// Observe optimistic local membership directly, independently of the parent
/// row's captured position and later route geometry/distance publications.
private struct RoutePlaceSelectionButton: View {
    @ObservedObject var store: AppStore
    let dayID: String
    let routeIndex: Int?
    let marker: Marker
    let tint: Color
    var editing = false
    var selected = false
    var toggleSelection: () -> Void = {}
    var stop: ChainStop? = nil
    var editPlaces: () -> Void = {}
    var editSchedule: () -> Void = {}
    var quickAddToRoute: (() -> Void)? = nil
    private var owningTrip: Trip? { store.trips.first { $0.days.contains { $0.id == dayID } } }
    private var scopedTitle: String {
        store.trips.first { $0.days.contains { $0.id == dayID } }?.displayTitle(for: marker) ?? marker.title
    }
    private var ordinal: String {
        guard let routeIndex, let day = store.trips.lazy.flatMap(\.days).first(where: { $0.id == dayID }),
              day.chains.indices.contains(routeIndex),
              let position = stop.flatMap({ stop in day.scheduledRoute(at: routeIndex)?.stops.firstIndex(where: { $0.id == stop.id }) }) ?? day.chains[routeIndex].firstIndex(of: marker.id) else { return "" }
        return String(position + 1)
    }
    private var accessibilityPrefix: String {
        routeIndex.map { "route-\($0)" } ?? "day"
    }
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Group {
            if editing {
                HStack(alignment: .center, spacing: 8) {
                    Button(action: toggleSelection) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 21, weight: .regular))
                            .foregroundStyle(selected ? Color(uiColor: .label) : Color(uiColor: .tertiaryLabel))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }.buttonStyle(DayPlaceUnhighlightedButtonStyle())
                        .accessibilityLabel(selected ? "取消选择地点" : "选择地点")
                        .accessibilityIdentifier("\(accessibilityPrefix)-select-\(marker.id)")
                        .accessibilityValue(selected ? "已选中" : "未选中")
                    Button(action: toggleSelection) {
                        HStack(alignment: .center, spacing: 8) {
                            PlaceIconView(emoji: marker.icon.emoji, size: 19)
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(scopedTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1).truncationMode(.tail)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityIdentifier("\(accessibilityPrefix)-marker-\(marker.id)").accessibilityValue(ordinal)
                                if let stop, !stop.summary.isEmpty {
                                    Text(stop.summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.contentShape(Rectangle())
                    }.buttonStyle(DayPlaceUnhighlightedButtonStyle())
                    if let quickAddToRoute {
                        Button(action: quickAddToRoute) {
                            Text("+ 加入路线")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
            } else if routeIndex != nil {
                HStack(alignment: .top, spacing: 0) {
                    scheduleColumn
                        .frame(width: 44, alignment: .trailing)
                    ZStack {
                        Circle()
                            .fill(tint.opacity(0.16))
                            .frame(width: 17, height: 17)
                        Circle()
                            .fill(tint)
                            .frame(width: 10, height: 10)
                    }
                    .frame(width: 14, alignment: .center)
                    .padding(.top, 2)
                    .padding(.leading, 6)
                    .padding(.trailing, 8)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Button { store.selectMapMarker(marker, stopID: stop?.id) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .center, spacing: 6) {
                                    PlaceIconView(emoji: marker.icon.emoji, size: 17)
                                        .frame(width: 19, height: 19)
                                    Text(scopedTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1).truncationMode(.tail)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityAddTraits(.isButton)
                                        .accessibilityIdentifier("\(accessibilityPrefix)-marker-\(marker.id)").accessibilityValue(ordinal)
                                        .accessibilityAction(named: "编辑行程", editPlaces)
                                }
                                if let address = marker.content.address, !address.isEmpty {
                                    Text(address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.tail)
                                        .accessibilityIdentifier("\(accessibilityPrefix)-address-\(marker.id)")
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(DayPlaceUnhighlightedButtonStyle())

                        if let note = stop?.note, !note.isEmpty {
                            ItineraryNote(text: note, allowsExpansion: false, collapsedLineLimit: 3)
                                .padding(.top, 1)
                        }
                        if PlaceImage.image(marker: marker, trips: store.trips, tripID: owningTrip?.id) != nil {
                            Button { store.selectMapMarker(marker, stopID: stop?.id) } label: {
                                Color.clear.frame(height: 118)
                                    .accessibilityElement()
                                    .accessibilityLabel("地点照片")
                                    .accessibilityIdentifier("\(accessibilityPrefix)-cover-\(marker.id)")
                                    .background {
                                        GeometryReader { geometry in
                                            DayPlaceArtwork(marker: marker, trips: store.trips, tripID: owningTrip?.id)
                                                .frame(width: geometry.size.width, height: geometry.size.height)
                                                .clipped().allowsHitTesting(false)
                                        }.allowsHitTesting(false)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }.buttonStyle(DayPlaceUnhighlightedButtonStyle())
                                .padding(.top, 4)
                        }
                    }
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 16)
                .padding(.trailing, 16)
            } else {
                HStack(alignment: .center, spacing: 10) {
                    Button { store.selectMapMarker(marker) } label: {
                        HStack(alignment: .center, spacing: 9) {
                            PlaceIconView(emoji: marker.icon.emoji, size: 19)
                                .frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(scopedTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1).truncationMode(.tail)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityIdentifier("\(accessibilityPrefix)-marker-\(marker.id)").accessibilityValue(ordinal)
                                    .accessibilityAction(named: "编辑行程", editPlaces)
                                if let address = marker.content.address, !address.isEmpty {
                                    Text(address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.tail)
                                        .accessibilityIdentifier("\(accessibilityPrefix)-address-\(marker.id)")
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.contentShape(Rectangle())
                    }.buttonStyle(DayPlaceUnhighlightedButtonStyle())
                    if let quickAddToRoute {
                        Button(action: quickAddToRoute) {
                            Text("+ 加入路线")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityAddTraits(editing && selected ? [.isSelected] : [])
    }
    @ViewBuilder private var scheduleColumn: some View {
        if let stop, !stop.summary.isEmpty {
            Button(action: editSchedule) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(stop.startTime ?? "--:--")
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if let duration = stop.durationMinutes {
                        Text(RouteScheduleText.duration(duration))
                            .font(.system(size: 10, weight: .regular).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!store.canEditItinerary)
            .accessibilityLabel("游览安排")
            .accessibilityIdentifier("\(accessibilityPrefix)-schedule-\(marker.id)")
            .accessibilityValue(stop.summary)
        } else if store.canEditItinerary && stop != nil {
            Button(action: editSchedule) {
                Text(Int(ordinal).map { String(format: "%02d", $0) } ?? "--")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("安排游览时间")
            .accessibilityIdentifier("\(accessibilityPrefix)-schedule-\(marker.id)")
        } else {
            Text(Int(ordinal).map { String(format: "%02d", $0) } ?? "")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

private struct DayPlaceUnhighlightedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct RouteSequenceLine: Shape {
    let first: Bool
    let last: Bool
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 73, y: first ? 22 : 0))
            path.addLine(to: CGPoint(x: 73, y: last ? 10 : rect.height))
        }
    }
}

struct DayPlaceIdentity: View {
    let marker: Marker
    var trips: [Trip] = []
    var tripID: String? = nil
    var editing = false
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            DayPlaceArtwork(marker: marker, trips: trips, tripID: tripID).frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(marker.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.tail)
                if !editing, let address = marker.content.address, !address.isEmpty {
                    Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxWidth: .infinity, minHeight: editing ? 48 : 44, alignment: .leading).padding(.vertical, editing ? 10 : 6)
    }
}

private struct DayEditingActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? 1 : 0.35)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// Keep day identity while lowering saturation only in the itinerary's decorative axis.
enum DayRouteTint {
    static func color(_ index: Int) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(Theme.color(index)).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return Color(uiColor: UIColor { traits in
            UIColor(hue: hue, saturation: saturation * 0.42,
                    brightness: traits.userInterfaceStyle == .dark ? 0.78 : 0.53, alpha: 1)
        })
    }
}

/// The dragged cell may stay retained by UIKit while SwiftUI moves its hosting
/// row. Bind the actual numeral to the local snapshot, not to a later host redraw.
private struct RouteOrdinalLabel: UIViewRepresentable {
    let store: AppStore
    let dayID: String
    let routeIndex: Int
    let markerID: String
    let visitID: String?
    let tint: Color
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.accessibilityIdentifier = "route-\(routeIndex)-ordinal-\(markerID)"
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        label.textColor = UIColor(tint)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        context.coordinator.subscription = store.$trips.sink { [weak label] trips in
            guard let label else { return }
            let day = trips.lazy.flatMap(\.days).first { $0.id == dayID }
            let position = day.flatMap { day in
                visitID.flatMap { id in day.scheduledRoute(at: routeIndex)?.stops.firstIndex(where: { $0.id == id }) }
                    ?? (day.chains.indices.contains(routeIndex) ? day.chains[routeIndex].firstIndex(of: markerID) : nil)
            }
            label.text = position.map { String($0 + 1) } ?? ""
            label.invalidateIntrinsicContentSize()
        }
    }
    static func dismantleUIView(_ label: UILabel, coordinator: Coordinator) { coordinator.subscription?.cancel() }
    final class Coordinator { var subscription: AnyCancellable? }
}

/// A slot changes identity when its contents or ordinal change. Native list drag
/// snapshots must not retain the old content/number at a newly occupied position.
private struct RoutePlaceSlot: Identifiable {
    let markerID: String
    let position: Int
    let visitID: String
    var id: String { visitID }
}

struct ChainEditRequest: Identifiable { var id = UUID(); var day: TripDay; var index: Int?; var ids: [String] }
struct ChainEditorView: View {
    @ObservedObject var store: AppStore
    let request: ChainEditRequest
    @Environment(\.dismiss) private var dismiss
    @State private var visits: [ChainStop] = []
    private var ids: [String] { visits.map(\.markerId) }
    @State private var error: String?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private var candidates: [Marker] {
        let members = Set(request.day.markerIds)
        return store.markers.filter {
            members.contains($0.id) && ids.last != $0.id &&
            (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ($0.content.address ?? "").localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if ids.isEmpty {
                        Text("从下方添加地点，按访问顺序排列。")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
                            .deleteDisabled(true).moveDisabled(true)
                    }
                    ForEach(Array(visits.enumerated()), id: \.element.id) { index, visit in
                        let id = visit.markerId
                        if let marker = store.markers.first(where: { $0.id == id }) {
                            HStack(spacing: 12) {
                                Text(String(format: "%02d", index + 1)).font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary).frame(width: 24)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(marker.title).font(.body.weight(.medium))
                                    if let address = marker.content.address, !address.isEmpty {
                                        Text(address).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }.padding(.vertical, 8)
                            }.accessibilityIdentifier("chain-selected-" + id)
                        }
                    }.onMove { from, to in
                        var next = visits; next.move(fromOffsets: from, toOffset: to)
                        if TripDay.allowsVisitOrder(next.map(\.markerId)) { visits = next }
                    }.onDelete { offsets in
                        var next = visits; next.remove(atOffsets: offsets)
                        if TripDay.allowsVisitOrder(next.map(\.markerId)) { visits = next }
                    }
                } header: {
                    HStack {
                        JourneyEditorHeading(title: "访问顺序")
                        Spacer()
                        Text("\(ids.count) 个地点").font(.footnote).foregroundStyle(.secondary)
                    }.textCase(nil).padding(.bottom, 8)
                } footer: {
                    Text("拖动右侧手柄调整顺序；移除仅影响这条路线。")
                        .font(.footnote).padding(.top, 4)
                }
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索当天地点", text: $query).focused($searchFocused)
                            .accessibilityIdentifier("chain-candidate-search")
                    }.padding(.horizontal, 12).padding(.vertical, 10)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5))
                        .padding(.vertical, 4).deleteDisabled(true).moveDisabled(true)
                    ForEach(candidates) { marker in
                        Button { visits.append(ChainStop(id: "stop_" + UUID().uuidString, markerId: marker.id)); searchFocused = false } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(marker.title).font(.body.weight(.medium))
                                    if let address = marker.content.address, !address.isEmpty {
                                        Text(address).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
                                    .frame(width: 34, height: 34)
                                    .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                                    .overlay(Circle().strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5))
                            }.foregroundStyle(.primary).padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain).deleteDisabled(true).moveDisabled(true)
                            .accessibilityIdentifier("chain-add-marker-\(marker.id)")
                    }
                    if candidates.isEmpty {
                        Text(query.isEmpty ? "当天地点已全部在路线中" : "没有匹配的地点")
                            .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8)
                            .deleteDisabled(true).moveDisabled(true)
                    }
                } header: {
                    JourneyEditorHeading(title: "添加地点").textCase(nil).padding(.bottom, 8)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                        .listRowBackground(Color.clear).deleteDisabled(true).moveDisabled(true)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
            .scrollDismissesKeyboard(.interactively)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemBackground))
            .accessibilityIdentifier("chain-editor-list")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                JourneyEditorSubmit(title: request.index == nil ? "创建路线" : "保存路线",
                    enabled: store.canEditItinerary && (request.index != nil || !ids.isEmpty),
                    identifier: "save-chain-editor", background: Color(uiColor: .systemBackground), action: save)
            }
            .navigationTitle(request.index == nil ? "新的路线" : "编辑路线").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).foregroundStyle(Color(uiColor: .label))
                        .accessibilityLabel("取消").accessibilityIdentifier("cancel-chain-editor")
                }.journeyBareBackground
            }
        }.tint(Color(uiColor: .label)).onAppear { visits = request.index.flatMap { request.day.scheduledRoute(at: $0)?.stops } ?? request.ids.map { ChainStop(id: "stop_" + UUID().uuidString, markerId: $0) } }.interactiveDismissDisabled(false)
    }
    private func save() {
        searchFocused = false
        do {
            guard let latest = store.trips.first(where: { $0.id == request.day.tripId })?.days.first(where: { $0.id == request.day.id }), latest == request.day else {
                throw AppError.message("路线已更新，请关闭后重新编辑")
            }
            var updated = try RouteEditSession(day: request.day, index: request.index, ids: ids).applying(to: latest)
            if !visits.isEmpty {
                let slot = request.index ?? request.day.chains.count
                if updated.routeChains?.indices.contains(slot) == true {
                    let original = request.index.flatMap { request.day.scheduledRoute(at: $0) } ?? RouteChain(id: updated.routeChains![slot].id, stops: [], legs: [])
                    updated.routeChains?[slot] = original.reordered(stops: visits)
                }
            }
            guard ids.allSatisfy({ id in store.markers.contains(where: { $0.id == id }) }) else { throw AppError.message("部分地点已被删除，请重新选择") }
            if updated == latest { dismiss(); return }
            if store.saveDayInBackground(updated) { dismiss() } else { error = store.errorMessage }
        } catch { self.error = error.localizedDescription }
    }
}
struct PlaceSelectionRow: View {
    let marker: Marker
    var body: some View {
        HStack(spacing: 12) {
            MapMarkerCircle(icon: marker.icon).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 5) {
                Text(marker.title).font(.body).foregroundStyle(.primary)
                if let address = marker.content.address, !address.isEmpty {
                    Text(address).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 6).contentShape(Rectangle())
    }
}
struct DayMarkerPicker: View {
    @ObservedObject var store: AppStore
    let day: TripDay?
    var compact = false
    var onExpand: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searched = false
    var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button { store.endAddingPlace() } label: {
                        Image(systemName: "arrow.left").font(.system(size: 21, weight: .medium))
                            .frame(width: 44, height: 56).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("返回旅途")
                        .accessibilityIdentifier("close-place-picker")
                NativePlaceSearchBar(text: $store.searchText, searching: store.searching, onSearch: {
                    searched = true
                    onExpand()
                    Task { await store.search() }
                }, onClear: { store.clearSearch(); searched = false }, onBeginEditing: onExpand)
                .frame(height: 56)
                .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.top, compact ? 24 : 0)
                .padding(.bottom, compact ? 0 : 12)
                if compact { Spacer(minLength: 0) }
                if !compact {
                HStack {
                    Text(store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "附近已保存地点" : "搜索结果")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !store.searching && !store.searchResults.isEmpty {
                        Text("\(store.searchResults.count) 个地点").font(.caption).foregroundStyle(.tertiary)
                    }
                }.padding(.horizontal, 24).padding(.bottom, 10)
                ScrollViewReader { reader in
                List {
                    if let error = store.searchError {
                        Section {
                            Text(error).foregroundStyle(.secondary)
                            Button("重试搜索") { Task { await store.search() } }
                        }
                    } else if searched && !store.searching && store.searchResults.isEmpty {
                        ContentUnavailableView.search(text: store.searchText)
                    }
                    Section {
                    ForEach(store.searchResults) { place in
                        VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 12) {
                            Button { store.choose(place, fromMap: true) } label: {
                                HStack(spacing: 12) {
                                    if let marker = store.savedMarker(for: place) {
                                        PlaceIconView(emoji: marker.icon.emoji, size: 22)
                                            .frame(width: 34, height: 34)
                                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            .accessibilityHidden(true)
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text(place.name).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                                            if store.savedMarker(for: place) != nil {
                                                Text("已保存")
                                                    .font(.caption2.weight(.medium))
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                                                    .fixedSize()
                                            }
                                        }
                                        if !place.address.isEmpty { Text(place.address).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("add-place-result-\(place.id)")
                            addButton(place)
                        }
                        }.padding(.vertical, 8).id(place.id)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        .listRowSeparator(.visible)
                        .listRowSeparatorTint(Color(uiColor: .separator).opacity(0.45))
                        .listRowInsets(EdgeInsets(top: 8, leading: 24, bottom: 8, trailing: 20))
                        .listRowBackground(Color(uiColor: .systemBackground))
                    }
                    SearchPaginationFooter(store: store)
                    }
                }.listStyle(.plain).scrollContentBackground(.hidden).contentMargins(.top, 0, for: .scrollContent)
                    .scrollDismissesKeyboard(.interactively)
                    .overlay {
                        if store.searching && store.searchResults.isEmpty {
                            VStack(spacing: 10) {
                                ProgressView()
                                Text("搜索中…").font(.footnote).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                                .accessibilityIdentifier("place-search-loading")
                        }
                    }
                    .accessibilityIdentifier("add-place-results")
                    .onChange(of: store.selectedSearchPlaceID) { _, id in
                        if let id { withAnimation(AppMotion.scroll(reduceMotion: reduceMotion)) { reader.scrollTo(id) } }
                    }
                }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let error = store.addPlaceError {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
                }
            }
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .animation(AppMotion.presentation(reduceMotion: reduceMotion), value: compact)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $store.searchDetailPlace) { place in
                SearchPlaceDetail(store: store, place: place)
                    .onAppear {
                        store.camera = CameraCommand(points: [place.coordinates], singlePointZoom: 15, bottomSheetFraction: 0.5)
                    }
            }
            .navigationDestination(isPresented: Binding(get: { store.searchDetailPlace == nil && store.draft != nil }, set: {
                if !$0 && store.searchDetailPlace == nil { store.closeSearchDraft() }
            })) {
                if let draft = store.draft {
                    MarkerEditorView(store: store, initial: draft, embedded: true)
                        .toolbar(.visible, for: .navigationBar)
                        .id(draft.id)
                }
            }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("add-place-search-panel")
    }
    @ViewBuilder private func addButton(_ place: Place) -> some View {
        if store.savedMarker(for: place) != nil && store.addPlaceDay == nil && store.addPlaceTripID == nil {
            Button {
                Task { await store.activateSavedSearchPlace(place) }
            } label: {
                Image(systemName: "arrow.up.right").font(.system(size: 18, weight: .regular)).frame(width: 44, height: 44)
            }.buttonStyle(.borderless)
                .accessibilityLabel("查看地点：\(place.name)")
        } else if store.isPlaceAdded(place) {
            Label(day == nil ? "已保存" : "已加入", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("place-added-\(place.id)")
        } else {
            Button {
                store.choose(place); store.prepareSearchPlaceAddition(place)
            } label: {
                if store.addingPlaceID == place.id { ProgressView().frame(width: 44, height: 44) }
                else {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                        .overlay(Circle().strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                }
            }.buttonStyle(.plain).disabled(store.saving)
                .accessibilityLabel(store.addPlaceDay != nil ? "加入今日行程：\(place.name)" : store.addPlaceTripID != nil ? "加入当前旅行：\(place.name)" : "保存地点：\(place.name)")
                .accessibilityIdentifier("add-search-place-\(place.id)")
        }
    }
}

/// Keep in-app drag data available synchronously; loading the provider can wait
/// until after UIKit's landing animation, leaving the destination briefly empty.
final class NativePlaceItemProvider: NSItemProvider {
    let payload: String
    init(payload: String) {
        self.payload = payload
        super.init()
        suggestedName = payload
        registerObject(NSString(string: payload), visibility: .all)
    }
}

/// Attach UIKit drop handling to the native list, whose SwiftUI rows are reused.
struct NativePlaceListDrop: UIViewRepresentable {
    let frames: () -> [String: CGRect]
    let prefix: String
    var onTarget: (String?) -> Void = { _ in }
    let accept: (String, String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        DispatchQueue.main.async {
            var ancestor: UIView? = view
            while let current = ancestor {
                if let list = context.coordinator.findList(current) {
                    context.coordinator.attach(list); break
                }
                ancestor = current.superview
            }
        }
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.detach() }
    final class Coordinator: NSObject, UIDropInteractionDelegate, UICollectionViewDropDelegate {
        var parent: NativePlaceListDrop
        weak var host: UIView?
        private var publishedTarget: String?
        var interaction: UIDropInteraction?
        weak var originalDropDelegate: (any UICollectionViewDropDelegate)?
        init(_ parent: NativePlaceListDrop) { self.parent = parent }
        func findList(_ view: UIView) -> UIView? {
            if view is UICollectionView || view is UITableView { return view }
            for child in view.subviews { if let found = findList(child) { return found } }
            return nil
        }
        func attach(_ view: UIView) {
            guard host !== view else { return }
            detach()
            if let list = view as? UICollectionView {
                originalDropDelegate = list.dropDelegate
                list.dropDelegate = self; host = list
                return
            }
            let interaction = UIDropInteraction(delegate: self)
            view.addInteraction(interaction); host = view; self.interaction = interaction
        }
        func detach() {
            if let list = host as? UICollectionView, list.dropDelegate === self { list.dropDelegate = originalDropDelegate }
            if let interaction { host?.removeInteraction(interaction) }
            interaction = nil; host = nil
        }
        func target(_ session: UIDropSession) -> String? {
            guard let window = host?.window else { return nil }
            let point = session.location(in: window)
            return parent.frames().first { $0.value.contains(point) }?.key
        }
        private func canHandle(_ session: UIDropSession) -> Bool {
            session.localDragSession != nil && session.canLoadObjects(ofClass: NSString.self)
        }
        func collectionView(_ collectionView: UICollectionView, canHandle session: UIDropSession) -> Bool { canHandle(session) }
        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool { canHandle(session) }
        func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                            withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
            let target = target(session)
            publishTarget(target)
            return UICollectionViewDropProposal(operation: target == nil ? .cancel : .move, intent: .insertIntoDestinationIndexPath)
        }
        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            let target = target(session)
            publishTarget(target)
            return UIDropProposal(operation: target == nil ? .cancel : .move)
        }
        func collectionView(_ collectionView: UICollectionView, dropSessionDidEnd session: UIDropSession) {
            originalDropDelegate?.collectionView?(collectionView, dropSessionDidEnd: session)
            publishTarget(nil)
        }
        func collectionView(_ collectionView: UICollectionView, dropSessionDidExit session: UIDropSession) { publishTarget(nil) }
        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) { publishTarget(nil) }
        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) { publishTarget(nil) }
        func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
            guard let target = target(coordinator.session) else { return }
            publishTarget(nil)
            acceptDrop(coordinator.session, target: target)
            if let destination = coordinator.destinationIndexPath,
               let attributes = collectionView.layoutAttributesForItem(at: destination) {
                for item in coordinator.items {
                    coordinator.drop(item.dragItem, to: UIDragPreviewTarget(container: collectionView, center: attributes.center))
                }
            }
        }
        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            guard let target = publishedTarget else { return }
            publishTarget(nil)
            acceptDrop(session, target: target)
        }
        private func publishTarget(_ target: String?) {
            guard publishedTarget != target else { return }
            publishedTarget = target
            DispatchQueue.main.async { self.parent.onTarget(target) }
        }
        private func acceptDrop(_ session: UIDropSession, target: String) {
            let prefix = parent.prefix, accept = parent.accept
            if let item = session.items.first,
               let payload = (item.localObject as? String) ?? (item.itemProvider as? NativePlaceItemProvider)?.payload ?? item.itemProvider.suggestedName,
               payload.hasPrefix(prefix) {
                accept(String(payload.dropFirst(prefix.count)), target)
                return
            }
            session.loadObjects(ofClass: NSString.self) { objects in
                guard let text = objects.first as? String, text.hasPrefix(prefix) else { return }
                accept(String(text.dropFirst(prefix.count)), target)
            }
        }
    }
}

struct SearchPlaceDetail: View {
    @ObservedObject var store: AppStore
    let place: Place
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private var marker: Marker? { store.savedMarker(for: place) }
    var body: some View {
        Group {
            if let marker {
                MarkerDetailView(store: store, marker: marker, edgeAttached: true, embedded: true, searchPlace: place,
                    onClose: close, onNavigateItinerary: { store.endAddingPlace() })
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("search-place-detail")
            } else { unsavedContent }
        }
    }
    private func close() {
        withAnimation(AppMotion.crossfade(reduceMotion: UIAccessibility.isReduceMotionEnabled)) { store.searchDetailPlace = nil }
    }
    private var categoryColor: Color {
        MarkerIcon.allCases.first(where: { $0.label == place.categoryLabel })?.themeColor ?? Color(uiColor: .secondaryLabel)
    }
    private var unsavedContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Text(place.name)
                        .font(.title2.weight(.bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("关闭地点详情").accessibilityIdentifier("search-detail-back")
                }
                if place.categoryLabel != nil || (place.rating ?? 0) > 0 {
                    HStack(spacing: 8) {
                        if let category = place.categoryLabel {
                            Text(category).font(.caption.weight(.medium))
                                .foregroundStyle(categoryColor)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(categoryColor.opacity(0.12), in: Capsule())
                        }
                        if let rating = place.rating, rating > 0 {
                            Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }
                    }
                }
                if !place.address.isEmpty || !(place.phone ?? "").isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if !place.address.isEmpty {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "mappin.and.ellipse")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                Text(place.address)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let phone = place.phone, !phone.isEmpty {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "phone")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                Text(phone)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5))
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: -20) {
            HStack(spacing: 10) {
                if store.isPlaceAdded(place) {
                    Label(store.addPlaceDay != nil || store.addPlaceTripID != nil ? "已加入" : "已保存", systemImage: "checkmark")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                } else {
                    Button {
                        store.prepareSearchPlaceAddition(place)
                    } label: {
                        Label(store.addPlaceDay != nil ? "加入当天" : store.addPlaceTripID != nil ? "加入旅行" : "保存地点", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(uiColor: .systemBackground))
                            .padding(.horizontal, 16).frame(height: 40)
                            .background(Color(uiColor: .label), in: Capsule())
                    }.buttonStyle(.plain).disabled(store.saving).accessibilityIdentifier("search-detail-add")
                }
                Button {
                    var url = URLComponents(string: "https://maps.apple.com/")!
                    url.queryItems = [URLQueryItem(name: "daddr", value: "\(place.coordinates.latitude),\(place.coordinates.longitude)"), URLQueryItem(name: "q", value: place.name)]
                    if let url = url.url { openURL(url) }
                } label: {
                    Label("导航", systemImage: "location")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16).frame(height: 40)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5))
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
            }
                .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
                .background {
                    LinearGradient(stops: [.init(color: Color(uiColor: .systemBackground).opacity(0), location: 0),
                        .init(color: Color(uiColor: .systemBackground), location: 0.3),
                        .init(color: Color(uiColor: .systemBackground), location: 1)], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
                }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(get: { store.draft != nil }, set: { if !$0 { store.draft = nil; store.editingSearchPlaceID = nil } })) {
            if let draft = store.draft {
                MarkerEditorView(store: store, initial: draft, embedded: true)
                    .toolbar(.visible, for: .navigationBar)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-place-detail")
    }
}

struct DayPlaceTransferRequest: Identifiable {
    let id = UUID()
    let source: TripDay
    let ids: Set<String>
    var references: Set<DayPlaceReference>? = nil
    let copy: Bool
}
struct DayPlaceTransferPicker: View {
    @ObservedObject var store: AppStore
    let request: DayPlaceTransferRequest
    let onCancel: () -> Void
    let onSubmitted: () -> Void
    @State private var destinationID: String?
    private var days: [TripDay] {
        store.trips.first(where: { $0.id == request.source.tripId })?.days.sorted { $0.date < $1.date } ?? []
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center) {
                        JourneyEditorHeading(title: "选择日期")
                        Spacer()
                        Button(action: onCancel) {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                                .frame(width: 44, height: 44)
                        }
                            .buttonStyle(.plain).accessibilityLabel("取消").accessibilityIdentifier("transfer-day-cancel")
                    }
                    Text("\(request.references?.count ?? request.ids.count) 次访问 · \(request.copy ? "保留原日期的安排" : "移出原日期的安排")")
                        .font(.footnote).foregroundStyle(.secondary)
                    if days.count < 2 && !request.copy {
                        Text("旅途只有一天，延长旅途后可选择其他日期。")
                            .font(.body).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        if request.copy || day.id != request.source.id {
                            let selected = destinationID == day.id
                            Button { destinationID = day.id } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.title3).foregroundStyle(selected ? Color(uiColor: .label) : Color(uiColor: .tertiaryLabel))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("第\(index + 1)天 · \(JourneyDayCardContent.dateFormatter.string(from: Date.fromDay(day.date)))")
                                            .font(.body.weight(.medium))
                                        if let title = day.title, !title.isEmpty { Text(title).font(.footnote).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color(uiColor: .label).opacity(0.35) : Color(uiColor: .separator).opacity(0.18), lineWidth: selected ? 1 : 0.5))
                                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }.buttonStyle(.plain).accessibilityIdentifier("transfer-day-" + day.id)
                                .accessibilityValue(selected ? "已选择" : "未选择")
                        }
                    }
                    }
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                JourneyEditorSubmit(title: request.copy ? "复制到这一天" : "移动到这一天",
                    enabled: destinationID != nil && store.canEditItinerary, identifier: "transfer-day-submit", background: Color(uiColor: .systemBackground)) {
                    guard let destination = days.first(where: { $0.id == destinationID }) else { return }
                    if store.transferDayPlaces(request.ids, from: request.source, to: destination, copy: request.copy, references: request.references) {
                        onSubmitted()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }.tint(Color(uiColor: .label))
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
