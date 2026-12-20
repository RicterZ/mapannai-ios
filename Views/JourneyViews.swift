import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct JourneyDaysContents: View {
    @StateObject private var chapterCache = JourneyChapterCache()
    @ObservedObject var store: AppStore
    let trip: Trip
    var onSelectDay: ((TripDay) -> Void)? = nil
    var landscapeLayout = false
    var archiveColorIndex: Int? = nil
    var archiveNumber: Int? = nil
    var archiveHeaderVisible = true
    var archiveContentVisible = true
    var initialDayID: String? = nil
    var initialDayScrollReady = false
    var archivePhoto: UIImage? = nil
    var onOpenGuide: (() -> Void)? = nil
    var onArchiveHeaderFrame: (CGRect) -> Void = { _ in }
    private var unscheduledPlaces: [Marker] {
        if store.tripPlacesPreview { return store.previewTripPlaces[trip.id] ?? [] }
        let ids = Set(trip.markerIds ?? [])
        return store.markers.filter { ids.contains($0.id) }
    }
    @State private var dayFrameStore = NativeDayFrameStore()
    @State private var photoTitles: [String: String] = [:]
    @State private var landscapeAvailableHeight: CGFloat = 500
    @State private var landscapeHeaderHeight: CGFloat = 57
    @State private var targetedDayID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum ActiveCover: String, Identifiable {
        case guide, edit
        var id: String { rawValue }
    }
    @State private var activeCover: ActiveCover?
    @State private var pendingGuideDay: TripDay?
    @State private var deletion: TripDay?
    @State private var pendingInitialDayID: String?
    @State private var initialDayScrollInitialized = false
    var body: some View {
        let chapters = chapterCache.snapshot(trip: trip, markers: store.markers)
        let days = chapters.days
        let summaries = chapters.summaries
        ScrollViewReader { reader in
        Group {
        if landscapeLayout {
            landscapeContents(days: days, summaries: summaries)
        } else {
        List {
            Section {
                VStack(spacing: 14) {
                    if let archiveColorIndex {
                        JourneyArchiveCard(trip: trip, colorIndex: archiveColorIndex, number: archiveNumber, photo: archivePhoto)
                            .frame(height: 204)
                            .allowsHitTesting(false)
                            .opacity(archiveHeaderVisible ? 1 : 0)
                            // The snapshot owns motion; the live header must hand off without a cross-fade.
                            .transaction { transaction in
                                transaction.animation = nil
                                transaction.disablesAnimations = true
                            }
                            .accessibilityIdentifier("archive-detail-card")
                            .id("archive-header")
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ArchiveHeaderFrame.self,
                                    value: proxy.frame(in: .global))
                            })
                            .zIndex(1)
                    }
                    JourneyGuideMapCard(store: store, trip: trip, markers: store.markers, height: 176) {
                        if let onOpenGuide { onOpenGuide() } else { activeCover = .guide }
                    }
                    .opacity(archiveContentVisible ? 1 : 0)
                    .offset(y: archiveContentVisible || reduceMotion ? 0 : -28)
                    .animation(reduceMotion ? .linear(duration: 0.15) :
                        (archiveContentVisible ? .easeOut(duration: 0.28) :
                            .timingCurve(0.16, 0.86, 0.28, 1, duration: 0.24)), value: archiveContentVisible)
                    .zIndex(0)
                }
                .background(UnclipListCellShadow())
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Group {
            Section {
                JourneyActionGroup(compact: true) {
                    Button { store.beginDayEditor(trip: trip) } label: { Label("添加一天", systemImage: "plus") }
                        .buttonStyle(JourneyActionStyle(compact: true, primary: true))
                        .disabled(store.saving).accessibilityIdentifier("journey-add-day")
                    Button { activeCover = .edit } label: { Label("编辑旅途", systemImage: "pencil") }
                        .accessibilityIdentifier("journey-edit-trip")
                }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
            }
            if days.count > 1 {
                Section {
                    quickDayStrip(days: days) { target in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                            reader.scrollTo(target.id, anchor: .top)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                }
            }

            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                Section {
                ZStack(alignment: .topTrailing) {
                Button {
                    pendingInitialDayID = nil
                    if let onSelectDay { onSelectDay(day) }
                    else { store.select(trip: trip, day: day); store.beginDayMapBrowsing() }
                } label: {
                    dayRow(day, index: index, summary: summaries[index]) { photoTitles[day.id] = $0 }
                        .contentShape(Rectangle())
                        .background {
                            if !unscheduledPlaces.isEmpty {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: NativeDayFrames.self, value: [day.id: geometry.frame(in: .global)])
                                }
                            }
                        }
                }.buttonStyle(.plain).disabled(day.id.hasPrefix("pending-day-"))
                    .accessibilityIdentifier("journey-day-\(day.id)")
                    .accessibilityValue(photoTitles[day.id] ?? "")
                Menu { dayActions(day) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.medium))
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .frame(width: 44, height: 40).contentShape(Rectangle())
                }
                .tint(Color(uiColor: .secondaryLabel))
                .buttonStyle(.borderless)
                .accessibilityLabel("第\(index + 1)天的操作")
                .accessibilityIdentifier("journey-day-menu-\(day.id)")
                }

                    .id(day.id)

                    .listRowInsets(EdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(uiColor: .tertiarySystemFill).opacity(targetedDayID == day.id ? 1 : 0))
                    .animation(reduceMotion ? nil : .default, value: targetedDayID == day.id)


                }
            }
            if !unscheduledPlaces.isEmpty {
                Section {
                    JourneyPlaceGroupHeading(title: "未安排日期", count: unscheduledPlaces.count)
                    ForEach(unscheduledPlaces) { marker in
                        VStack(alignment: .leading) {
                            DayPlaceIdentity(marker: marker, trips: store.trips, tripID: trip.id)
                            if let title = trip.note(for: marker.id)?.title, !title.isEmpty { Text(title).font(.subheadline) }
                        }
                            .listRowBackground(Color(uiColor: .systemBackground))
                            .listRowSeparator(.hidden)
                            .contentShape(Rectangle())
                            .onTapGesture { store.select(trip: trip, focus: false); store.focus(marker) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("trip-unscheduled-\(marker.id)")
                            .onDrag {
                                guard !store.saving else { return NSItemProvider() }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                return NativePlaceItemProvider(payload: "trip-place/" + trip.id + "/" + marker.id)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    if store.tripPlacesPreview { store.previewTripPlaces[trip.id]?.removeAll { $0.id == marker.id } }
                                    else { _ = store.removeTripPlaceInBackground(marker.id, from: trip.id) }
                                } label: { Image(systemName: "minus.circle") }
                                .tint(.red).accessibilityLabel("从旅行移除").disabled(store.saving)
                            }
                    }
                }
            }

            }
            .opacity(archiveContentVisible ? 1 : 0)
            .background {
                if archiveColorIndex != nil {
                    ArchiveCellMotion(visible: archiveContentVisible, entering: !archiveHeaderVisible, reduceMotion: reduceMotion)
                }
            }
            .animation(reduceMotion ? .linear(duration: 0.15) :
                (archiveContentVisible ? .easeOut(duration: 0.28) :
                    .timingCurve(0.16, 0.86, 0.28, 1, duration: 0.24)), value: archiveContentVisible)
        }
            .onPreferenceChange(ArchiveHeaderFrame.self) { if !$0.isEmpty { onArchiveHeaderFrame($0) } }
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .background(archiveColorIndex == nil ? Color(uiColor: .systemBackground) : Color.clear)
            .listSectionSpacing(6)
            .onPreferenceChange(NativeDayFrames.self) {
                dayFrameStore.frames = $0
            }
            .onAppear {
                guard !initialDayScrollInitialized else { return }
                initialDayScrollInitialized = true
                pendingInitialDayID = initialDayID
            }
            .onChange(of: initialDayScrollReady) { _, ready in
                guard ready, let target = pendingInitialDayID else { return }
                pendingInitialDayID = nil
                // The card handoff follows layout; List resolves lazy rows by their stable IDs.
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { reader.scrollTo(target, anchor: .top) }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in
                pendingInitialDayID = nil
            })
            .sensoryFeedback(.selection, trigger: targetedDayID) { _, newValue in newValue != nil }
            .background(NativePlaceListDrop(frames: { dayFrameStore.frames }, prefix: "trip-place/" + trip.id + "/", onTarget: { targetedDayID = $0 }) { id, dayID in
                if let day = trip.days.first(where: { $0.id == dayID }) {
                    _ = assignPreviewPlaces(["trip-place/" + trip.id + "/" + id], to: day)
                }
            })
        }
        }
            .fullScreenCover(item: $activeCover, onDismiss: {
                if let target = pendingGuideDay {
                    pendingGuideDay = nil
                    if let onSelectDay { onSelectDay(target) }
                    else { store.select(trip: trip, day: target); store.beginDayMapBrowsing() }
                }
            }) { cover in
                switch cover {
                case .guide:
                    JourneyGuideView(store: store, trip: trip, markers: store.markers) { day in
                        pendingGuideDay = day
                        activeCover = nil
                    }
                case .edit:
                    TripEditorView(store: store, trip: trip).presentationDragIndicator(.visible)
                }
            }
            .sheet(item: Binding(get: { !store.dayMapBrowsing && archiveColorIndex != nil && store.dayEditorDraft?.tripID == trip.id ? store.dayEditorDraft : nil },
                set: { if $0 == nil, !store.dayMapBrowsing, archiveColorIndex != nil, store.dayEditorDraft?.tripID == trip.id { store.dayEditorDraft = nil } })) { draft in
                JourneyDayEditor(store: store, draft: draft)
            }
            .sheet(item: $deletion) { day in
                DayDeletionView(store: store, day: day)
            }
        }
    }
    private func landscapeContents(days: [TripDay], summaries: [JourneyDaySummary]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 28) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if let archiveColorIndex {
                            JourneyArchiveCard(trip: trip, colorIndex: archiveColorIndex,
                                number: archiveNumber, photo: archivePhoto)
                                .frame(height: 204)
                                .opacity(archiveHeaderVisible ? 1 : 0)
                                .transaction { $0.disablesAnimations = true }
                                .accessibilityIdentifier("archive-detail-card")
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: ArchiveHeaderFrame.self,
                                        value: proxy.frame(in: .global))
                                })
                        }
                        JourneyGuideMapCard(store: store, trip: trip, markers: store.markers, height: 204) {
                            if let onOpenGuide { onOpenGuide() } else { activeCover = .guide }
                        }
                        ViewThatFits(in: .horizontal) {
                            landscapeActions
                            VStack(alignment: .leading, spacing: 10) { landscapeActionButtons }
                        }.buttonStyle(JourneyActionStyle(compact: true))
                        if !unscheduledPlaces.isEmpty {
                            JourneyPlaceGroupHeading(title: "未安排日期", count: unscheduledPlaces.count)
                            ForEach(unscheduledPlaces) { marker in
                                Button { store.select(trip: trip, focus: false); store.focus(marker) } label: {
                                    VStack(alignment: .leading) {
                                        DayPlaceIdentity(marker: marker, trips: store.trips, tripID: trip.id)
                                        if let title = trip.note(for: marker.id)?.title, !title.isEmpty { Text(title).font(.subheadline) }
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, landscapeHeaderHeight)
                }
                .contentMargins(.top, 0, for: .scrollContent)
                .scrollIndicators(.hidden)
                .frame(width: 362, alignment: .top)
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        VStack(alignment: .leading, spacing: 0) {
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    if let onSelectDay { onSelectDay(day) }
                                    else { store.select(trip: trip, day: day); store.beginDayMapBrowsing() }
                                } label: {
                                    dayRow(day, index: index, summary: summaries[index]) {
                                        photoTitles[day.id] = $0
                                    }
                                }.buttonStyle(.plain)
                                    .disabled(day.id.hasPrefix("pending-day-"))
                                    .accessibilityIdentifier("journey-day-\(day.id)")
                                Menu { dayActions(day) } label: {
                                    Image(systemName: "ellipsis").font(.body.weight(.medium))
                                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                                        .frame(width: 44, height: 40).contentShape(Rectangle())
                                }
                                .tint(Color(uiColor: .secondaryLabel))
                                .buttonStyle(.borderless)
                                    .accessibilityLabel("第\(index + 1)天的操作")
                                    .accessibilityIdentifier("journey-day-menu-\(day.id)")
                            }
                        }
                        .contentMargins(.top, 0, for: .scrollContent)
                        .frame(width: 390, alignment: .top).id(day.id)
                    }
            }
            .scrollTargetLayout()
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden, axes: .horizontal)
        .accessibilityIdentifier("ipad-journey-horizontal-days")
        .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 24)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { landscapeAvailableHeight = $0 }
        .opacity(archiveContentVisible ? 1 : 0)
        .onPreferenceChange(ArchiveHeaderFrame.self) { if !$0.isEmpty { onArchiveHeaderFrame($0) } }
    }

    private func quickDayStrip(days: [TripDay], onJump: @escaping (TripDay) -> Void) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    Button { onJump(day) } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(uiColor: RouteLineAppearance.color(day.colorIndex ?? index)))
                                .frame(width: 6, height: 6)
                            Text("D\(index + 1)")
                                .font(.caption.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(.primary)
                            Text(JourneyDayCardContent.dateFormatter.string(from: Date.fromDay(day.date)))
                                .font(.caption2).monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("跳转到第\(index + 1)天")
                    .accessibilityIdentifier("journey-quick-day-\(day.id)")
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("journey-quick-day-strip")
    }

    private var landscapeActions: some View {
        HStack(spacing: 10) { landscapeActionButtons }
    }

    @ViewBuilder private var landscapeActionButtons: some View {
        Button { activeCover = .edit } label: { Label("编辑旅途", systemImage: "pencil") }
            .accessibilityIdentifier("journey-edit-trip")
        Button { store.beginDayEditor(trip: trip) } label: { Label("添加一天", systemImage: "plus") }
            .disabled(store.saving).accessibilityIdentifier("journey-add-day")
    }

    @ViewBuilder private func dayActions(_ day: TripDay) -> some View {
        Button("编辑", systemImage: "pencil") {
            store.beginDayEditor(trip: trip, day: day)
        }.disabled(store.saving)
        DestructiveMenuButton(title: "删除", systemImage: "trash") { deletion = day }
            .disabled(trip.days.count <= 1 || store.saving)
    }

    /// The day membership endpoint atomically removes the trip-only membership.
    private func assignPreviewPlaces(_ payloads: [String], to day: TripDay) -> Bool {
        let prefix = "trip-place/" + trip.id + "/"
        let ids = Set(payloads.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
        let places = unscheduledPlaces.filter { ids.contains($0.id) }
        guard !places.isEmpty,
              let ti = store.trips.firstIndex(where: { $0.id == trip.id }),
              let di = store.trips[ti].days.firstIndex(where: { $0.id == day.id }) else { return false }
        if !store.tripPlacesPreview {
            guard places.count == 1 else { return false }
            return store.addMarkerInBackground(places[0], to: day)
        }
        withAnimation(AppMotion.listMutation(reduceMotion: reduceMotion)) {
            for marker in places {
                if !store.markers.contains(where: { $0.id == marker.id }) { store.markers.append(marker) }
                if !store.trips[ti].days[di].markerIds.contains(marker.id) {
                    store.trips[ti].days[di].markerIds.append(marker.id)
                }
            }
            store.previewTripPlaces[trip.id]?.removeAll { ids.contains($0.id) }
        }
        store.rebuildRoutes(preservingPlannedGeometry: true)
        return true
    }

    private func dayRow(_ day: TripDay, index: Int, summary: JourneyDaySummary, onPhotoSelection: @escaping (String) -> Void) -> some View {
        return JourneyDayCardContent(day: day, index: index, summary: summary,
            loadPhotos: archiveColorIndex == nil || archiveHeaderVisible,
            maximumCardHeight: landscapeLayout ? max(1, landscapeAvailableHeight - 40 - landscapeHeaderHeight) : nil,
            expandsRoutePreview: landscapeLayout,
            onChapterHeaderHeight: { height in
                if landscapeLayout && index == 0 && abs(landscapeHeaderHeight - height) > 0.5 {
                    landscapeHeaderHeight = height
                }
            }, onPhotoSelection: onPhotoSelection,
            weatherPoints: TripWeatherLocation.points(day: day, trip: trip, markers: store.markers),
            loadWeather: !store.demo)
            .contentShape(Rectangle())
    }

}

private final class NativeDayFrameStore {
    var frames: [String: CGRect] = [:]
}

private struct NativeDayFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $0.union($1) })
    }
}

struct JourneyArchiveView: View {
    @StateObject private var chapterCache = JourneyChapterCache()
    @ObservedObject var store: AppStore
    let planner: AIPlannerStore
    @Binding var path: [JourneyDestination]
    let mapVisible: Bool
    var onOpenSettings: () -> Void
    var onOpenGuide: ((Trip) -> Void)? = nil
    var onSelect: (Trip, TripDay?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var savedPlacesHeadingSize = 24
    @State private var openedID: String?
    @State private var openingFrame = CGRect.zero
    @State private var openingIndex = 0
    @State private var slotViewportHeight: CGFloat?
    @State private var detailVisible = false
    @State private var cardInList = false
    @State private var closing = false
    @State private var transitionStarted = false
    @State private var separatorFrame = CGRect.zero
    @State private var transferSeparatorFrame = CGRect.zero
    @State private var destinationFrame = CGRect.zero
    @State private var headerGeometry = ArchiveHeaderGeometry()
    @State private var cardFrames: [String: CGRect] = [:]
    @State private var transferCards: [ArchiveTransferCard] = []
    @State private var dividerFrames: [Int: CGRect] = [:]
    @State private var transferDividers: [ArchiveTransferDivider] = []
    @State private var photos: [URL: UIImage] = [:]
    @State private var archiveHeadingFrame = CGRect.zero
    @State private var chatEntryFrame = CGRect.zero
    @State private var transferHeading: ArchiveTransferHeading?
    @State private var initialDayID: String?
    @State private var activeCover: ArchiveCover?
    @State private var pendingGuideSelection: (trip: Trip, day: TripDay)?
    @State private var sharing: Trip?
    @State private var deleting: Trip?
    @State private var independentDetail: Marker?
    @State private var expandedYear: Int?
    @State private var yearLayout = ArchiveYearLayout()
    @State private var yearReady = false
    @State private var yearMotion: ArchiveYearMotion?
    @State private var yearViewportSize = CGSize.zero
    @State private var yearScreenTop: CGFloat = 0
    @State private var ipadArchiveActive = false
    @State private var ipadLandscapeWalletActive = false
    @State private var archiveViewportSize = CGSize.zero
    @State private var ipadFocusedTripID: String?
    @State private var ipadStageTripID: String?
    @State private var recallScrollX: CGFloat = 0
    @State private var horizontalPoseStore = ArchiveHorizontalPoseStore()

    private var openedTrip: Trip? { trips.first { $0.id == openedID } }
    private var independent: [Marker] {
        let assigned = Set(store.trips.flatMap { Array($0.referencedMarkerIDs) })
        return store.markers.filter { !assigned.contains($0.id) }
    }
    private var trips: [Trip] {
        JourneyArchiveOrdering.sorted(store.trips, today: Date.now.dayString)
    }
    private var photoURLs: [URL] {
        var urls: [URL] = []
        for trip in trips {
            let chapters = chapterCache.snapshot(trip: trip, markers: store.markers)
            if let url = chapters.coverURL { urls.append(url) }
            urls.append(contentsOf: chapters.summaries.compactMap(\.coverURL))
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }
    private func number(for trip: Trip) -> Int {
        JourneyArchiveOrdering.numberedIDs(store.trips).firstIndex(of: trip.id).map { $0 + 1 } ?? 1
    }
    private func coverPhoto(_ trip: Trip) -> UIImage? {
        chapterCache.snapshot(trip: trip, markers: store.markers).coverURL.flatMap { photos[$0] }
    }
    private var guidePreviewBucket: JourneyGuidePreviewBucket {
        JourneyGuidePreviewBucket.forArchiveViewport(size: archiveViewportSize, usesIPadArchive: ipadArchiveActive)
    }
    private var guidePreviewPreloadKey: String {
        let tripPart = trips.map { JourneyGuidePreviewCache.contentSignature(trip: $0, markers: store.markers) }.joined(separator: "||")
        let scheme = colorScheme == .dark ? "dark" : "light"
        return "\(tripPart)|\(guidePreviewBucket.rawValue)|\(scheme)|\(Int(displayScale.rounded()))"
    }
    private var yearGroups: [Int: JourneyArchiveYearGroup] {
        JourneyArchiveOrdering.yearGroups(trips, today: Date.now.dayString)
    }
    private var awaitingInitialCache: Bool {
        trips.isEmpty && !store.hasLoadedJourneySnapshot && store.isInitialSnapshotLoading && !store.hasCheckedInitialCache
    }
    private var showingInitialSkeleton: Bool {
        trips.isEmpty && !store.hasLoadedJourneySnapshot && store.isInitialSnapshotLoading && store.hasCheckedInitialCache
    }

    private enum ArchiveCover: Identifiable {
        case create
        case edit(Trip)
        case guide(Trip)
        case recoverEdit(TripSaveDraft)
        case recoverCreate(TripSaveDraft)
        var id: String {
            switch self {
            case .create: "create"
            case .edit(let trip): "edit-\(trip.id)"
            case .guide(let trip): "guide-\(trip.id)"
            case .recoverEdit(let draft): "recover-edit-\(draft.id)"
            case .recoverCreate(let draft): "recover-create-\(draft.id)"
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            archiveStage(geometry: geometry)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { archiveViewportSize = $0 }
        .onGeometryChange(for: Bool.self) { usesIPadArchive($0.size) } action: { ipadArchiveActive = $0 }
        .onGeometryChange(for: Bool.self) { usesIPadArchive($0.size) && $0.size.width > $0.size.height && $0.size.width >= 960 } action: { landscapeWallet in
            ipadLandscapeWalletActive = landscapeWallet
            if landscapeWallet, let currentOpened = openedID {
                ipadFocusedTripID = currentOpened
                ipadStageTripID = currentOpened
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) {
                    openedID = nil
                    detailVisible = false
                    cardInList = false
                    transitionStarted = false
                    closing = false
                    slotViewportHeight = nil
                }
            }
        }
        .overlay(alignment: .bottomTrailing) { createFloatingButton }
        .background { Theme.archiveCanvas.ignoresSafeArea() }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Visibility.hidden, for: .navigationBar)
        .tint(Color(uiColor: .label))
        .toolbar { archiveToolbar }
        .task(id: photoURLs) {
            let urls = photoURLs
            for url in urls where photos[url] == nil {
                let image = await JourneyPhotoCache.shared.image(for: url)
                guard !Task.isCancelled else { return }
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { photos[url] = image }
            }
            photos = photos.filter { urls.contains($0.key) }
        }
        .task(id: guidePreviewPreloadKey) {
            let currentTrips = trips
            guard !currentTrips.isEmpty else { return }
            let currentMarkers = store.markers
            let bucket = guidePreviewBucket
            let scale = displayScale
            let dark = colorScheme == .dark
            await JourneyGuidePreviewCache.shared.preload(
                trips: currentTrips,
                markers: currentMarkers,
                bucket: bucket,
                scale: scale,
                dark: dark
            ) { trip in
                (try? await store.guideRoutes(trip: trip, markers: currentMarkers)) ?? []
            }
        }
        .onPreferenceChange(ArchiveChatFrame.self) { if expandedYear == nil, !$0.isEmpty { chatEntryFrame = $0 } }
        .onPreferenceChange(ArchiveYearLayout.self) { value in
            if openedID == nil, expandedYear != nil, !value.cards.isEmpty { yearLayout = value }
        }
        .onPreferenceChange(ArchiveHorizontalPoses.self) { if openedID == nil { horizontalPoseStore.poses = $0 } }
        .onPreferenceChange(ArchiveCardFrames.self) { if openedID == nil { cardFrames = $0 } }
        .onPreferenceChange(ArchiveSeparatorFrame.self) { if openedID == nil { separatorFrame = $0 } }
        .onPreferenceChange(ArchiveHeadingFrame.self) { if openedID == nil, !$0.isEmpty { archiveHeadingFrame = $0 } }
        .onPreferenceChange(ArchiveDividerFrames.self) { if openedID == nil { dividerFrames = $0 } }
        .onChange(of: store.selectedMarker?.id) { _, id in
            if id != nil, !mapVisible, independentDetail == nil, let trip = openedTrip { onSelect(trip, nil) }
        }
        .onChange(of: trips.map(\.id)) { _, ids in
            if let openedID, !ids.contains(openedID) { close() }
        }
        .sheet(item: $independentDetail, onDismiss: { store.selectedMarker = nil }) { marker in
            MarkerDetailView(store: store, marker: marker, usesDayContext: false, onClose: { independentDetail = nil }, onNavigateItinerary: {
                if let trip = store.trip {
                    let day = store.day
                    independentDetail = nil
                    onSelect(trip, day)
                }
            })
        }
        .sheet(item: $sharing) { JourneyShareView(trip: $0, markers: store.markers) }
        .sheet(item: $deleting) { TripDeletionView(store: store, trip: $0) }
        .onChange(of: store.tripSaveRecovery?.id) { _, _ in
            guard !mapVisible, activeCover == nil, let draft = store.tripSaveRecovery else { return }
            activeCover = draft.trip != nil ? .recoverEdit(draft) : .recoverCreate(draft)
        }
        .fullScreenCover(item: $activeCover, onDismiss: {
            if !mapVisible, store.tripSaveRecovery != nil { store.tripSaveRecovery = nil }
            if let pending = pendingGuideSelection {
                pendingGuideSelection = nil
                onSelect(pending.trip, pending.day)
            }
        }) { cover in
            switch cover {
            case .create:
                TripEditorView(store: store, trip: nil)
            case .edit(let trip):
                TripEditorView(store: store, trip: trip)
            case .guide(let trip):
                JourneyGuideView(store: store, trip: trip, markers: store.markers) { day in
                    pendingGuideSelection = (trip, day)
                    activeCover = nil
                }
            case .recoverEdit(let draft):
                TripEditorView(store: store, trip: draft.trip, initial: draft)
            case .recoverCreate(let draft):
                TripCreationView(store: store, initial: draft)
            }
        }
        .journeyError(store: store, enabled: !mapVisible && store.dayEditorDraft == nil)
    }

    private func archiveStage(geometry: GeometryProxy) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                if usesIPadArchive(geometry.size) {
                    ipadArchive(size: geometry.size)
                } else {
                    archive(height: slotViewportHeight ?? geometry.size.height)
                }
            }
            .opacity(openedID != nil && cardInList && !closing ? 0 : (yearMotion == nil && (expandedYear == nil || !yearReady) ? 1 : 0))
            .allowsHitTesting(openedID == nil && expandedYear == nil && yearMotion == nil)
            .disabled(expandedYear != nil || openedID != nil || yearMotion != nil)
            .accessibilityHidden(openedID != nil || expandedYear != nil)
            if let year = expandedYear {
                yearArchive(year, height: geometry.size.height)
                    .zIndex(1)
                    .opacity(yearReady && yearMotion == nil ? 1 : 0)
                    .allowsHitTesting(yearReady && yearMotion == nil && openedID == nil)
                    .accessibilityHidden(!yearReady || yearMotion != nil || openedID != nil)
                    .task(id: year) {
                        await prepareYearOpening(year, size: geometry.size,
                            screenTop: -geometry.frame(in: .global).minY)
                    }
            }
            if let motion = yearMotion {
                ArchiveYearTransition(motion: motion, reduceMotion: reduceMotion) {
                    var transaction = Transaction(); transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        if motion.returning { expandedYear = nil; yearReady = false; yearLayout = ArchiveYearLayout() }
                        yearMotion = nil
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .allowsHitTesting(false).accessibilityHidden(true)
                .zIndex(50)
            }
            if let trip = openedTrip {
                openedDetailOverlay(trip: trip, geometry: geometry)
            }
        }
        .coordinateSpace(name: "journey-archive")
        .mask(alignment: .top) {
            Rectangle().ignoresSafeArea(.container)
        }
    }

    private func openedDetailOverlay(trip: Trip, geometry: GeometryProxy) -> some View {
        let isPadLandscape = UIDevice.current.userInterfaceIdiom == .pad && geometry.size.width > geometry.size.height
        return ZStack(alignment: .topLeading) {
            ArchiveDetailDragShell(
                enabled: cardInList && !closing,
                reduceMotion: reduceMotion,
                onCommit: { close() },
                content: JourneyDaysContents(store: store, trip: trip, onSelectDay: { onSelect(trip, $0) }, landscapeLayout: isPadLandscape, archiveColorIndex: openingIndex, archiveNumber: number(for: trip),
                    archiveHeaderVisible: cardInList,
                    archiveContentVisible: detailVisible,
                    initialDayID: initialDayID,
                    initialDayScrollReady: cardInList && !closing,
                    archivePhoto: coverPhoto(trip) ?? transferCards.first { $0.id == trip.id }?.photo,
                    onOpenGuide: {
                        if let onOpenGuide { onOpenGuide(trip) } else { activeCover = .guide(trip) }
                    },
                    onArchiveHeaderFrame: {
                        let origin = geometry.frame(in: .global).origin
                        headerGeometry.frame = $0.offsetBy(dx: -origin.x, dy: -origin.y)
                    })
                    .id(trip.id)
                    .listStyle(.insetGrouped)
                    .contentMargins(.top, 16, for: .scrollContent)
                    .scrollClipDisabled()
                    .modifier(ArchiveDetailScrollEdges())
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: isPadLandscape ? .infinity : 640).frame(maxWidth: .infinity)
                    .background(cardInList && !closing ? Theme.archiveCanvas.ignoresSafeArea() : Color.clear.ignoresSafeArea())
                    .allowsHitTesting(detailVisible && !closing)
            )
            .zIndex(Double(openingIndex))
            .task(id: trip.id) { await beginTransition(trip) }
            if transitionStarted {
                ArchiveCardTransition(heading: transferHeading, separatorFrame: transferSeparatorFrame, cards: transferCards, dividers: transferDividers, selectedID: trip.id,
                    destination: destinationFrame, height: slotViewportHeight ?? geometry.size.height, width: geometry.size.width,
                    expanded: detailVisible, handedOff: cardInList, reduceMotion: reduceMotion, gridMode: ipadArchiveActive) {
                        if detailVisible && !closing {
                            cardInList = true
                        } else if closing {
                            var transaction = Transaction(); transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                transitionStarted = false
                                openedID = nil
                                slotViewportHeight = nil
                                closing = false
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(100)
            }
        }
        .zIndex(100)
    }

    @ViewBuilder
    private var createFloatingButton: some View {
        let createVisible = (openedID == nil || closing) &&
            (expandedYear == nil || yearMotion?.returning == true)
        if !trips.isEmpty && !ipadArchiveActive {
            Button { activeCover = .create } label: {
                Image(systemName: "plus").font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .frame(width: 54, height: 54)
                    .background(Color(uiColor: .label), in: Circle())
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                    .contentShape(Circle())
            }.buttonStyle(.plain).accessibilityLabel("创建旅行").accessibilityIdentifier("archive-create")
                .padding(.trailing, 24).padding(.bottom, 16)
                .offset(x: createVisible || reduceMotion ? 0 : 100)
                .opacity(createVisible ? 1 : 0)
                .allowsHitTesting(createVisible && yearMotion == nil && !closing)
                .accessibilityHidden(!createVisible)
                .animation(reduceMotion ? .linear(duration: 0.15) : .easeInOut(duration: 0.35), value: createVisible)
        }
    }

    @ToolbarContentBuilder
    private var archiveToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Group {
                if openedID != nil && !closing {
                    Button(action: close) {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .regular))
                            .foregroundStyle(Color(uiColor: .label))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }.accessibilityLabel("返回我的旅途")
                        .accessibilityIdentifier("archive-detail-close").buttonStyle(.plain)
                } else if expandedYear != nil {
                    Button {
                        guard yearMotion == nil, yearReady else { return }
                        yearMotion = makeYearMotion(returning: true)
                    } label: {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .regular))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("返回我的旅途")
                        .accessibilityIdentifier("archive-year-close")
                        .disabled(yearMotion != nil || !yearReady)
                } else {
                    // Preserve navigation geometry without leaving a hidden UIKit button.
                    Color.clear.frame(width: 44, height: 44).allowsHitTesting(false).accessibilityHidden(true)
                }
            }.transaction { $0.animation = nil }
        }.journeyBareBackground
        ToolbarItem(placement: .topBarTrailing) {
            if let trip = openedTrip, !closing {
                Button { sharing = trip } label: {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .regular))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color(uiColor: .label)).tint(Color(uiColor: .label))
                    .accessibilityLabel("分享旅途").accessibilityIdentifier("journey-share-image")
            }
        }.journeyBareBackground
    }

    private func usesIPadArchive(_ size: CGSize) -> Bool {
        UIDevice.current.userInterfaceIdiom == .pad && !typeSize.isAccessibilitySize && size.width >= 680
    }

    private func ipadRecallYearGroups(from recalls: [(offset: Int, element: Trip)]) -> [(year: Int, items: [(offset: Int, element: Trip)])] {
        var groups: [(year: Int, items: [(offset: Int, element: Trip)])] = []
        for entry in recalls {
            let year = Int(entry.element.startDate.prefix(4)) ?? 0
            if let last = groups.indices.last, groups[last].year == year {
                groups[last].items.append(entry)
            } else {
                groups.append((year: year, items: [entry]))
            }
        }
        return groups
    }

    private var ipadFocusedTrip: (index: Int, trip: Trip)? {
        let entries = Array(trips.enumerated())
        let targetID = ipadStageTripID ?? ipadFocusedTripID
        if let id = targetID, let found = entries.first(where: { $0.element.id == id }) {
            return (found.offset, found.element)
        }
        return entries.first.map { ($0.offset, $0.element) }
    }

    private func ipadArchive(size: CGSize) -> some View {
        let isLandscape = size.width > size.height && size.width >= 960
        let today = Date.now.dayString
        let topIDs = Set(JourneyArchiveOrdering.topTrips(store.trips, today: today).map(\.id))
        let entries = Array(trips.enumerated())
        let tops = entries.filter { topIDs.contains($0.element.id) }
        let recalls = entries.filter { !topIDs.contains($0.element.id) }
        let recallYears = ipadRecallYearGroups(from: recalls)
        return Group {
            if isLandscape {
                ipadLandscapeWalletStage(size: size, tops: tops, recalls: recalls, topIDs: topIDs)
            } else {
                ipadPortraitWalletDecks(size: size, today: today, tops: tops, recallYears: recallYears)
            }
        }
    }

    private func ipadLandscapeWalletStage(size: CGSize,
                                          tops: [(offset: Int, element: Trip)],
                                          recalls: [(offset: Int, element: Trip)],
                                          topIDs: Set<String>) -> some View {
        let focused = ipadFocusedTrip
        let activeRailID = ipadFocusedTripID ?? focused?.trip.id
        let railWidth = min(400, max(352, size.width * 0.35))
        return HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("我的旅途")
                                .font(.system(size: 28, weight: .bold))
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("archive-page-title")
                            Text("旅の目的地は、まだ見ぬ地平線の向こうに")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if !trips.isEmpty {
                            Button { activeCover = .create } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color(uiColor: .systemBackground))
                                    .frame(width: 36, height: 36)
                                    .background(Color(uiColor: .label), in: Circle())
                                    .frame(width: 44, height: 44).contentShape(Circle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel("创建旅行")
                                .accessibilityIdentifier("archive-create")
                        }
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 17, weight: .regular))
                                .foregroundStyle(Color(uiColor: .label))
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .systemBackground), in: Circle())
                                .overlay { Circle().strokeBorder(Color(uiColor: .separator).opacity(0.16), lineWidth: 0.75) }
                                .frame(width: 44, height: 44).contentShape(Circle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel("设置")
                            .accessibilityIdentifier("archive-settings")
                    }

                    if awaitingInitialCache {
                        Color.clear.frame(height: 1)
                    } else if showingInitialSkeleton {
                        ArchiveLoadingSkeleton(compact: true)
                    } else if trips.isEmpty {
                        ipadEmptyState
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(tops.enumerated()), id: \.element.element.id) { idx, item in
                                let isSelected = item.element.id == activeRailID
                                walletRailCard(item.element, index: item.offset, selected: isSelected)
                                    .padding(.bottom, idx < tops.count - 1 ? 14 : 0)
                                    .zIndex(isSelected ? 50 : Double(item.offset))
                            }
                            if !tops.isEmpty && !recalls.isEmpty {
                                Capsule().fill(Color(uiColor: .tertiaryLabel))
                                    .frame(width: 38, height: 2)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 20)
                                    .accessibilityHidden(true)
                            }
                            ForEach(Array(recalls.enumerated()), id: \.element.element.id) { pos, item in
                                let isSelected = item.element.id == activeRailID
                                let isLast = pos == recalls.count - 1
                                if let group = yearGroups[item.offset] {
                                    JourneyArchiveYearCard(year: group.year, count: group.count)
                                        .frame(height: 204)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 26)
                                                .fill(Theme.archiveCanvas.opacity(0.22))
                                                .allowsHitTesting(false)
                                        }
                                        .scaleEffect(0.985)
                                        .shadow(color: .black.opacity(0.05), radius: 6, y: -2)
                                        .frame(height: 76, alignment: .top)
                                        .zIndex(Double(item.offset) - 0.5)
                                }
                                walletRailCard(item.element, index: item.offset, selected: isSelected)
                                    .frame(height: isLast ? 204 : 84, alignment: .top)
                                    .zIndex(Double(item.offset))
                            }
                        }
                    }

                    if !awaitingInitialCache && !showingInitialSkeleton {
                        VStack(spacing: 0) {
                            if !trips.isEmpty {
                                Capsule().fill(Color(uiColor: .tertiaryLabel))
                                    .frame(width: 38, height: 2)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 20)
                                    .accessibilityHidden(true)
                            }
                            ArchiveChatEntry(planner: planner, store: store, mapVisible: mapVisible)
                                .id("archive-chat-entry")
                        }
                        .padding(.top, !trips.isEmpty ? -20 : 0)
                        ipadSavedPlacesRail
                    }
                }
                .background(ArchiveKeyboardDismissal())
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refresh(force: true) }
            .accessibilityIdentifier("archive-trip-list")
            .frame(width: railWidth)
            .background(Theme.archiveCanvas)

            Divider()

            ZStack(alignment: .topTrailing) {
                if let focused {
                    JourneyDaysContents(store: store, trip: focused.trip, onSelectDay: { onSelect(focused.trip, $0) },
                        landscapeLayout: false, archiveColorIndex: focused.index, archiveNumber: number(for: focused.trip),
                        archiveHeaderVisible: true, archiveContentVisible: true,
                        archivePhoto: coverPhoto(focused.trip),
                        onOpenGuide: {
                            if let onOpenGuide { onOpenGuide(focused.trip) } else { activeCover = .guide(focused.trip) }
                        })
                        .id(focused.trip.id)
                        .listStyle(.insetGrouped)
                        .contentMargins(.top, 16, for: .scrollContent)
                        .scrollContentBackground(.hidden)
                        .frame(maxWidth: 700).frame(maxWidth: .infinity)
                        .accessibilityIdentifier("ipad-wallet-stage")
                    Button { sharing = focused.trip } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(Color(uiColor: .label))
                            .frame(width: 40, height: 40)
                            .background(.regularMaterial, in: Circle())
                            .overlay { Circle().strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.75) }
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 16).padding(.trailing, 20)
                    .accessibilityLabel("分享旅途")
                    .accessibilityIdentifier("journey-share-image")
                } else if awaitingInitialCache {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if showingInitialSkeleton {
                    IPadLandscapeStageSkeleton()
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "map")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("开启你的第一段旅途")
                            .font(.title3.weight(.semibold))
                        Text("在左侧创建旅途，或直接聊聊下一程。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.archiveCanvas)
        }
    }

    private func walletRailCard(_ trip: Trip, index: Int, selected: Bool) -> some View {
        Button {
            guard ipadFocusedTripID != trip.id else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.05)) {
                ipadFocusedTripID = trip.id
            }
            // Let the GPU focus lift start cleanly before swapping the heavy detail List + Map.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                guard ipadFocusedTripID == trip.id else { return }
                ipadStageTripID = trip.id
            }
        } label: {
            JourneyArchiveCard(trip: trip, colorIndex: index, number: number(for: trip), photo: coverPhoto(trip))
                .frame(height: 204)
                .overlay {
                    RoundedRectangle(cornerRadius: 26)
                        .fill(Theme.archiveCanvas.opacity(selected ? 0 : 0.34))
                        .allowsHitTesting(false)
                }
                .scaleEffect(selected ? 1.018 : 0.985)
                .offset(y: selected ? -5 : 0)
                .shadow(color: .black.opacity(selected ? 0.14 : 0.06), radius: selected ? 16 : 6, y: selected ? 6 : -2)
                .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.05), value: selected)
        }
        .buttonStyle(ArchiveCardButtonStyle())
        .contentShape(RoundedRectangle(cornerRadius: 26))
        .contextMenu {
            Button("编辑旅途", systemImage: "pencil") { activeCover = .edit(trip) }
            DestructiveMenuButton(title: "删除旅途", systemImage: "trash") { deleting = trip }
        }
        .accessibilityIdentifier("archive-trip-\(trip.id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "编辑旅途") { activeCover = .edit(trip) }
        .accessibilityAction(named: "删除旅途") { deleting = trip }
    }

    private func ipadPortraitWalletDecks(size: CGSize,
                                         today: String,
                                         tops: [(offset: Int, element: Trip)],
                                         recallYears: [(year: Int, items: [(offset: Int, element: Trip)])]) -> some View {
        let leftYears = recallYears.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        let rightYears = recallYears.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ArchiveHeading(onOpenSettings: onOpenSettings, onCreateTrip: trips.isEmpty ? nil : { activeCover = .create })
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ArchiveHeadingFrame.self,
                            value: proxy.frame(in: .named("journey-archive")))
                    })
                    .opacity(openedID == nil || !transitionStarted ? 1 : 0)

                if awaitingInitialCache {
                    Color.clear.frame(height: 1)
                } else if showingInitialSkeleton {
                    ArchiveLoadingSkeleton(columns: 2)
                } else if trips.isEmpty {
                    ipadEmptyState
                    ArchiveChatEntry(planner: planner, store: store, mapVisible: mapVisible)
                        .id("archive-chat-entry")
                        .opacity(detailVisible ? 0 : 1)
                        .allowsHitTesting(openedID == nil)
                } else {
                    HStack(alignment: .top, spacing: 20) {
                        // Left Wallet column: primary pass + even-indexed Year Wallet Stacks
                        VStack(alignment: .leading, spacing: 22) {
                            ForEach(Array(tops.enumerated()), id: \.element.element.id) { idx, item in
                                if tops.count == 1 || idx % 2 == 0 {
                                    ipadCard(item.element, index: item.offset, size: size, height: 204)
                                        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
                                }
                            }
                            ForEach(leftYears, id: \.year) { group in
                                ipadYearWalletStack(year: group.year, items: group.items, size: size)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)

                        // Right Wallet column: secondary top passes + AI companion + odd-indexed Year Wallet Stacks
                        VStack(alignment: .leading, spacing: 22) {
                            if tops.count > 1 {
                                ForEach(Array(tops.enumerated()), id: \.element.element.id) { idx, item in
                                    if idx % 2 == 1 {
                                        ipadCard(item.element, index: item.offset, size: size, height: 204)
                                            .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
                                    }
                                }
                            }
                            ArchiveChatEntry(planner: planner, store: store, mapVisible: mapVisible)
                                .id("archive-chat-entry")
                                .opacity(detailVisible ? 0 : 1)
                                .allowsHitTesting(openedID == nil)
                            ForEach(rightYears, id: \.year) { group in
                                ipadYearWalletStack(year: group.year, items: group.items, size: size)
                            }
                            if !independent.isEmpty && rightYears.isEmpty {
                                ipadSavedPlacesRail
                                    .opacity(detailVisible ? 0 : 1)
                                    .allowsHitTesting(openedID == nil)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }

                    if !independent.isEmpty && !rightYears.isEmpty {
                        ipadSavedPlacesHorizontal
                    }
                }
            }
            .background(ArchiveKeyboardDismissal())
            .padding(.horizontal, 28)
            .padding(.top, 16)
            .padding(.bottom, 36)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .modifier(ArchiveDetailScrollEdges())
        .scrollDismissesKeyboard(.interactively)
        .scrollDisabled(openedID != nil || expandedYear != nil || yearMotion != nil)
        .refreshable { await store.refresh(force: true) }
        .accessibilityIdentifier("archive-trip-list")
    }

    private func ipadYearWalletStack(year: Int, items: [(offset: Int, element: Trip)], size: CGSize) -> some View {
        VStack(spacing: 0) {
            if year > 0, let firstOffset = items.first?.offset {
                JourneyArchiveYearCard(year: year, count: items.count)
                    .frame(height: 204)
                    .shadow(color: .black.opacity(0.06), radius: 8, y: -2)
                    .frame(height: 76, alignment: .top)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ArchiveDividerFrames.self,
                            value: [firstOffset: proxy.frame(in: .named("journey-archive"))])
                    })
                    .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                    .zIndex(0)
            }
            ForEach(Array(items.enumerated()), id: \.element.element.id) { pos, item in
                let isLast = pos == items.count - 1
                ipadCard(item.element, index: item.offset, size: size, height: 204)
                    .shadow(color: .black.opacity(0.08), radius: 10, y: -3)
                    .frame(height: isLast ? 204 : 78, alignment: .top)
                    .zIndex(Double(pos + 1))
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func ipadTripsColumn(tops: [(offset: Int, element: Trip)],
                                 recallYears: [(year: Int, items: [(offset: Int, element: Trip)])],
                                 size: CGSize, heroHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            if trips.isEmpty {
                ipadEmptyState
            } else {
                if !tops.isEmpty {
                    let today = Date.now.dayString
                    let topTitle = tops.contains(where: { JourneyArchiveOrdering.isOngoing($0.element, today: today) }) ? "正在进行"
                        : tops.contains(where: { $0.element.startDate > today }) ? "即将出发" : "最近旅途"
                    VStack(alignment: .leading, spacing: 14) {
                        ipadSectionHeader(title: topTitle, count: tops.count > 1 ? tops.count : nil)
                        if tops.count == 1, let first = tops.first {
                            ipadCard(first.element, index: first.offset, size: size, height: heroHeight)
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                                ForEach(tops, id: \.element.id) { index, trip in
                                    ipadCard(trip, index: index, size: size, height: 204)
                                }
                            }
                        }
                    }
                }
                if !recallYears.isEmpty {
                    ipadMemoriesSection(recallYears: recallYears, size: size)
                }
            }
        }
    }

    private func ipadMemoriesSection(recallYears: [(year: Int, items: [(offset: Int, element: Trip)])], size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(recallYears, id: \.year) { group in
                VStack(alignment: .leading, spacing: 14) {
                    ipadSectionHeader(title: group.year > 0 ? String(group.year) : "旅途回忆", count: group.items.count, unit: "次旅途")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                        ForEach(group.items, id: \.element.id) { index, trip in
                            ipadCard(trip, index: index, size: size, height: 204)
                        }
                    }
                }
            }
        }
    }

    private func ipadSectionHeader(title: String, count: Int?, unit: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.bold)).monospacedDigit()
                .foregroundStyle(.primary)
            if let count {
                Text(unit.isEmpty ? "\(count)" : "\(count) \(unit)")
                    .font(.caption.weight(.medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .opacity(detailVisible ? 0 : 1)
    }

    private func ipadCard(_ trip: Trip, index: Int, size: CGSize, height: CGFloat) -> some View {
        Button { open(trip, index: index, viewportHeight: size.height) } label: {
            JourneyArchiveCard(trip: trip, colorIndex: index, number: number(for: trip), photo: coverPhoto(trip))
                .frame(height: height)
        }
        .buttonStyle(ArchiveCardButtonStyle())
        .contentShape(RoundedRectangle(cornerRadius: 26))
        .background(GeometryReader { proxy in
            Color.clear.preference(key: ArchiveCardFrames.self,
                value: [trip.id: proxy.frame(in: .named("journey-archive"))])
        })
        .opacity(openedID == nil || !transitionStarted ? 1 : 0)
        .contextMenu {
            Button("编辑旅途", systemImage: "pencil") { activeCover = .edit(trip) }
            DestructiveMenuButton(title: "删除旅途", systemImage: "trash") { deleting = trip }
        }
        .accessibilityIdentifier("archive-trip-\(trip.id)")
        .accessibilityAction(named: "编辑旅途") { activeCover = .edit(trip) }
        .accessibilityAction(named: "删除旅途") { deleting = trip }
    }

    private var ipadEmptyState: some View {
        VStack(alignment: .leading, spacing: 24) {
            ZStack(alignment: .top) {
                ForEach(0..<3) { index in
                    JourneyArchiveCard(trip: Trip(id: "empty-archive-\(index)", name: "第一程",
                        startDate: "", endDate: "", days: []), colorIndex: index, isPlaceholder: true)
                        .frame(height: 204)
                        .padding(.horizontal, CGFloat(2 - index) * 8)
                        .compositingGroup()
                        .shadow(color: .black.opacity(index == 2 ? 0.09 : 0.06),
                                radius: index == 2 ? 12 : 8, y: 5)
                        .offset(y: CGFloat(2 - index) * 18)
                        .accessibilityHidden(index != 2)
                        .accessibilityIdentifier("empty-archive-card-\(index)")
                }
            }.frame(height: 240).allowsHitTesting(false)
            Button { activeCover = .create } label: {
                Label("创建旅途", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: 280, minHeight: 48)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .background(Color(uiColor: .label), in: Capsule())
            }.buttonStyle(.plain)
                .accessibilityIdentifier("empty-archive-create")
        }
    }

    private var ipadSavedPlacesRail: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("收藏地点").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("archive-saved-places-heading")
                if !independent.isEmpty {
                    Text("\(independent.count)")
                        .font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            if independent.isEmpty {
                Text("在地图上长按即可收藏地点")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(independent.enumerated()), id: \.element.id) { idx, marker in
                        Button { store.selectedMarker = marker; independentDetail = marker } label: {
                            HStack(spacing: 12) {
                                DayPlaceArtwork(marker: marker, fallbackBackground: Color(uiColor: .secondarySystemBackground), trips: store.trips)
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        PlaceIconView(emoji: marker.icon.emoji, size: 16)
                                        Text(marker.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                    }
                                    if let address = marker.content.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
                                        Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("independent-marker-\(marker.id)")
                        if idx < independent.count - 1 {
                            Divider().padding(.leading, 74)
                        }
                    }
                }
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityIdentifier("archive-saved-places")
            }
        }
    }

    private var ipadSavedPlacesHorizontal: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("收藏地点").font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("archive-saved-places-heading")
                Text("\(independent.count)")
                    .font(.caption.weight(.medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                Spacer(minLength: 0)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(independent) { marker in
                        Button { store.selectedMarker = marker; independentDetail = marker } label: {
                            ArchiveSavedPlaceCard(marker: marker, trips: store.trips)
                        }.buttonStyle(.plain).accessibilityIdentifier("independent-marker-\(marker.id)")
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("archive-saved-places")
        }
        .opacity(detailVisible ? 0 : 1)
        .allowsHitTesting(openedID == nil)
    }

    private func archive(height: CGFloat) -> some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ArchiveHeading(onOpenSettings: onOpenSettings)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ArchiveHeadingFrame.self,
                            value: proxy.frame(in: .named("journey-archive")))
                    })
                    .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                if awaitingInitialCache {
                    Color.clear.frame(height: 1)
                } else if showingInitialSkeleton {
                    ArchiveLoadingSkeleton()
                        .transition(.opacity)
                } else if trips.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .top) {
                            ForEach(0..<3) { index in
                                JourneyArchiveCard(trip: Trip(id: "empty-archive-\(index)", name: "第一程",
                                    startDate: "", endDate: "", days: []), colorIndex: index,
                                    isPlaceholder: true)
                                    .frame(height: 204)
                                    .padding(.horizontal, CGFloat(2 - index) * 7)
                                    .compositingGroup()
                                    .shadow(color: .black.opacity(index == 2 ? 0.09 : 0.06),
                                            radius: index == 2 ? 12 : 8, y: 5)
                                    .offset(y: CGFloat(2 - index) * 18)
                                    .accessibilityHidden(index != 2)
                                    .accessibilityIdentifier("empty-archive-card-\(index)")
                            }
                        }.frame(height: 240).allowsHitTesting(false)
                        Button { activeCover = .create } label: {
                            Label("创建旅途", systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .foregroundStyle(Color(uiColor: .systemBackground))
                                .background(Color(uiColor: .label), in: Capsule())
                        }.buttonStyle(.plain).padding(.top, 48)
                            .accessibilityIdentifier("empty-archive-create")
                    }.padding(.horizontal, 8)
                }
                VStack(spacing: 0) {
                    let topIDs = Set(JourneyArchiveOrdering.topTrips(store.trips, today: Date.now.dayString).map(\.id))
                    ForEach(Array(trips.enumerated()), id: \.element.id) { index, trip in
                        if index > 0, !topIDs.contains(trip.id), topIDs.contains(trips[index - 1].id) {
                            Capsule().fill(Color(uiColor: .tertiaryLabel))
                                .frame(width: 40, height: 2).frame(maxWidth: .infinity)
                                .frame(height: 56)
                                .padding(.bottom, ArchiveStorage.packingReserve(viewportHeight: height,
                                    enabled: !typeSize.isAccessibilitySize && !reduceMotion))
                                .allowsHitTesting(false).accessibilityHidden(true)
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: ArchiveSeparatorFrame.self,
                                        value: proxy.frame(in: .named("journey-archive")))
                                })
                                .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                        }
                        let storageSlot = max(0, index - topIDs.count) + yearGroups.keys.filter { $0 < index }.count
                        if let group = yearGroups[index] {
                            Button {
                                guard expandedYear == nil, yearMotion == nil else { return }
                                independentDetail = nil
                                store.selectedMarker = nil
                                yearLayout = ArchiveYearLayout()
                                yearReady = false
                                expandedYear = group.year
                            } label: {
                                JourneyArchiveYearCard(year: group.year, count: group.count)
                            }
                            .buttonStyle(.plain)
                                .accessibilityIdentifier("archive-year-\(group.year)")
                                .accessibilityHint("展开这一年的旅途")
                                .frame(height: 204)
                                .contentShape(RoundedRectangle(cornerRadius: 26))
                                .modifier(ArchiveCardTransform(viewportHeight: height, slot: storageSlot,
                                    enabled: !typeSize.isAccessibilitySize && !reduceMotion))
                                .frame(height: typeSize.isAccessibilitySize ? 204 : 88, alignment: .top)
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: ArchiveDividerFrames.self,
                                        value: [index: proxy.frame(in: .named("journey-archive"))])
                                })
                                .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                                .zIndex(Double(index) - 0.5)
                        }
                        let isTop = topIDs.contains(trip.id)
                        let compact = !isTop && index != trips.count - 1 && !typeSize.isAccessibilitySize
                        let beforeStorage = isTop && index + 1 < trips.count && !topIDs.contains(trips[index + 1].id)
                        Button { open(trip, index: index, viewportHeight: height) } label: {
                            JourneyArchiveCard(trip: trip, colorIndex: index, number: number(for: trip), photo: coverPhoto(trip))
                                .frame(height: 204)
                        }
                        .buttonStyle(ArchiveCardButtonStyle())
                        .contentShape(RoundedRectangle(cornerRadius: 26))
                        .overlay {
                            ArchiveContextInteraction(preview: JourneyArchiveCard(trip: trip, colorIndex: index, number: number(for: trip), photo: coverPhoto(trip))
                                    .frame(width: min(608, max(1, cardFrames[trip.id]?.width ?? 340)), height: 204),
                                onOpen: { open(trip, index: index, viewportHeight: height) },
                                onEdit: { activeCover = .edit(trip) }, onDelete: { deleting = trip })
                                .clipShape(RoundedRectangle(cornerRadius: 26))
                                .accessibilityHidden(true)
                        }
                        .modifier(ArchiveCardTransform(viewportHeight: height,
                            slot: storageSlot + (yearGroups[index] == nil ? 0 : 1),
                            enabled: !isTop && !typeSize.isAccessibilitySize && !reduceMotion))
                        .frame(height: compact ? 88 : 204, alignment: .top)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ArchiveCardFrames.self, value: [trip.id: proxy.frame(in: .named("journey-archive"))])
                        })
                        .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                        .zIndex(Double(index))
                        .accessibilityIdentifier("archive-trip-\(trip.id)")
                        .accessibilityHint(isTop ? "置顶旅途，打开旅行详情" : "打开旅行详情")
                        .accessibilityAction(named: "编辑旅途") { activeCover = .edit(trip) }
                        .accessibilityAction(named: "删除旅途") { deleting = trip }
                        .padding(.bottom, isTop && index + 1 < trips.count
                            ? (beforeStorage ? 0 : 24) : 0)
                    }
                }
                if !independent.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("收藏地点").font(.system(size: savedPlacesHeadingSize, weight: .semibold))
                                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("archive-saved-places-heading")
                            Text("\(independent.count)")
                                .font(.caption.weight(.medium)).monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                            Spacer(minLength: 0)
                        }
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(independent) { marker in
                                    Button { store.selectedMarker = marker; independentDetail = marker } label: {
                                        ArchiveSavedPlaceCard(marker: marker, trips: store.trips)
                                    }.buttonStyle(.plain).accessibilityIdentifier("independent-marker-\(marker.id)")
                                }
                            }
                            .padding(.vertical, 4)
                        }.scrollIndicators(.hidden)
                            .accessibilityIdentifier("archive-saved-places")
                    }
                    .padding(.top, trips.isEmpty ? 4 : 20)
                    .opacity(detailVisible ? 0 : 1)
                    .allowsHitTesting(openedID == nil)
                }
                if !awaitingInitialCache && !showingInitialSkeleton {
                    let topIDs = Set(JourneyArchiveOrdering.topTrips(store.trips, today: Date.now.dayString).map(\.id))
                    let followsRecallStack = independent.isEmpty && trips.contains { !topIDs.contains($0.id) }
                    let liftCompensation = followsRecallStack
                        ? ArchiveStorage.packingReserve(viewportHeight: height,
                            enabled: !typeSize.isAccessibilitySize && !reduceMotion)
                        : 0
                    VStack(spacing: 0) {
                        if !trips.isEmpty || !independent.isEmpty {
                            Capsule().fill(Color(uiColor: .tertiaryLabel))
                                .frame(width: 40, height: 2).frame(maxWidth: .infinity)
                                .frame(height: 56)
                                .allowsHitTesting(false).accessibilityHidden(true)
                                .opacity(detailVisible ? 0 : 1)
                        }
                        ArchiveChatEntry(planner: planner, store: store, mapVisible: mapVisible)
                            .id("archive-chat-entry")
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ArchiveChatFrame.self,
                                    value: proxy.frame(in: .named("journey-archive")))
                            })
                            .opacity(detailVisible ? 0 : 1)
                            .allowsHitTesting(openedID == nil)
                    }
                    .padding(.top, (!trips.isEmpty || !independent.isEmpty) ? -(24 + liftCompensation) : 4)
                }
                Color.clear.frame(height: trips.isEmpty ? 20 : 80).accessibilityHidden(true)
            }.background(ArchiveKeyboardDismissal())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: showingInitialSkeleton)
                .frame(minHeight: max(0, height - 44), alignment: .top)
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 24).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }.modifier(ArchiveDetailScrollEdges())
            .scrollDismissesKeyboard(.interactively)
            .scrollDisabled(openedID != nil || expandedYear != nil || yearMotion != nil)
            .refreshable { await store.refresh(force: true) }
            .accessibilityIdentifier("archive-trip-list")
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                guard openedID == nil, !mapVisible else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    scroll.scrollTo("archive-chat-input-area", anchor: .center)
                }
            }
        }
    }

    private func yearTrips(_ year: Int) -> [Trip] {
        JourneyArchiveOrdering.trips(in: year, from: store.trips)
    }

    private func yearArchive(_ year: Int, height: CGFloat) -> some View {
        let values = yearTrips(year)
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ArchiveHeading()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ArchiveYearLayout.self,
                            value: ArchiveYearLayout(heading: proxy.frame(in: .named("journey-archive"))))
                    })
                    .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                VStack(spacing: 24) {
                    JourneyArchiveYearCard(year: year, count: values.count).frame(height: 204)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ArchiveYearLayout.self,
                                value: ArchiveYearLayout(year: proxy.frame(in: .named("journey-archive"))))
                        })
                    Capsule().fill(Color(uiColor: .tertiaryLabel)).frame(width: 40, height: 2)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ArchiveYearLayout.self,
                                value: ArchiveYearLayout(separator: proxy.frame(in: .named("journey-archive"))))
                        })
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                    ForEach(values) { trip in
                        let index = trips.firstIndex { $0.id == trip.id } ?? 0
                        Button { open(trip, index: index, viewportHeight: height) } label: {
                            JourneyArchiveCard(trip: trip, colorIndex: index, number: number(for: trip), photo: coverPhoto(trip))
                                .frame(height: 204)
                        }
                        .buttonStyle(ArchiveCardButtonStyle())
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ArchiveYearLayout.self,
                                value: ArchiveYearLayout(cards: [trip.id: proxy.frame(in: .named("journey-archive"))]))
                        })
                        .contentShape(RoundedRectangle(cornerRadius: 26))
                        .contextMenu {
                            Button("编辑旅途", systemImage: "pencil") { activeCover = .edit(trip) }
                            Button("删除旅途", systemImage: "trash", role: .destructive) { deleting = trip }
                        }
                        .accessibilityIdentifier("archive-trip-\(trip.id)")
                        .accessibilityAction(named: "编辑旅途") { activeCover = .edit(trip) }
                        .accessibilityAction(named: "删除旅途") { deleting = trip }
                    }
                }
                .opacity(openedID == nil || !transitionStarted ? 1 : 0)
                Spacer(minLength: 40)
            }
            .frame(minHeight: max(0, height - 44), alignment: .top)
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 24)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .modifier(ArchiveDetailScrollEdges())
        .refreshable { await store.refresh(force: true) }
        .accessibilityIdentifier("archive-year-list")
    }

    @MainActor private func prepareYearOpening(_ year: Int, size: CGSize, screenTop: CGFloat) async {
        yearViewportSize = size
        yearScreenTop = screenTop
        var previous = ArchiveYearLayout()
        var stableFrames = 0
        // Wait for real destination layout, not for an estimated scroll offset or a fixed delay.
        for _ in 0..<120 {
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            guard expandedYear == year, !yearReady else { return }
            let current = yearLayout
            if current.isReady(for: Set(yearTrips(year).map(\.id))) && current == previous { stableFrames += 1 }
            else { stableFrames = 0 }
            previous = current
            if stableFrames >= 2 {
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) {
                    yearMotion = makeYearMotion(returning: false)
                    yearReady = true
                }
                return
            }
        }
        expandedYear = nil
    }

    @MainActor private func archiveImage<Content: View>(_ content: Content, width: CGFloat, height: CGFloat) -> UIImage? {
        let renderer = ImageRenderer(content: content.frame(width: width, height: height)
            .environment(\.colorScheme, colorScheme).environment(\.dynamicTypeSize, typeSize))
        renderer.scale = displayScale
        return renderer.uiImage
    }

    private func makeYearMotion(returning: Bool) -> ArchiveYearMotion? {
        guard let year = expandedYear, !archiveHeadingFrame.isEmpty, !yearLayout.heading.isEmpty else { return nil }
        let height = yearViewportSize.height
        let topIDs = Set(JourneyArchiveOrdering.topTrips(store.trips, today: Date.now.dayString).map(\.id))
        let baseMidY = (dividerFrames.values.map(\.minY) + trips.filter { !topIDs.contains($0.id) }.compactMap { cardFrames[$0.id]?.minY })
            .min().map { $0 + 102 }
        let perspective = !reduceMotion && !typeSize.isAccessibilitySize
        var tiles: [ArchiveYearMotion.Tile] = []
        func tile(id: String, image: UIImage, targetImage: UIImage? = nil, home: ArchiveYearPose, flat: ArchiveYearPose, order: Double, cardShadowOpacity: Float = 0) {
            tiles.append(ArchiveYearMotion.Tile(id: id, image: returning ? (targetImage ?? image) : image,
                targetImage: returning ? image : (targetImage ?? image),
                source: returning ? flat : home, destination: returning ? home : flat, order: order, cardShadowOpacity: cardShadowOpacity))
        }
        let cardShadowOpacity: Float = colorScheme == .dark ? 0.28 : 0.08
        for (index, trip) in trips.enumerated() {
            guard let slot = cardFrames[trip.id] else { continue }
            let target = yearLayout.cards[trip.id]
            // Rasterize only cards that can enter this viewport during the transition.
            let homeVisible = slot.minY < height + 204 && slot.minY + 408 > 0
            let targetVisible = target.map { $0.minY < height + 204 && $0.maxY > 0 } ?? false
            guard homeVisible || targetVisible else { continue }
            guard let image = archiveImage(
                JourneyArchiveCard(trip: trip, colorIndex: index, number: number(for: trip), photo: coverPhoto(trip), showsShadow: false), width: slot.width, height: 204) else { continue }
            let home = ArchiveYearPose(slot: slot, transform: ArchiveStorage.transform(
                enabled: perspective && !topIDs.contains(trip.id), midY: slot.minY + 102, viewportHeight: height, baseMidY: baseMidY))
            let flat = yearLayout.cards[trip.id].map { ArchiveYearPose(slot: $0) }
                ?? ArchiveYearPose(slot: slot, transform: home.transform, opacity: 0)
            tile(id: trip.id, image: image, home: home, flat: flat, order: Double(index) + 1, cardShadowOpacity: cardShadowOpacity)
        }
        if !chatEntryFrame.isEmpty,
           let image = archiveImage(ArchiveChatEntry(planner: planner, store: store, mapVisible: mapVisible, snapshotOnly: true),
               width: chatEntryFrame.width, height: chatEntryFrame.height) {
            let home = ArchiveYearPose(frame: chatEntryFrame)
            let below = chatEntryFrame.offsetBy(dx: 0, dy: max(0, height - chatEntryFrame.minY + 24))
            tile(id: "chat-entry", image: image, home: home,
                flat: ArchiveYearPose(frame: below), order: Double(trips.count + yearGroups.count + 1))
        }
        for (index, group) in yearGroups {
            guard let slot = dividerFrames[index], let image = archiveImage(
                JourneyArchiveYearCard(year: group.year, count: group.count), width: slot.width, height: 204) else { continue }
            let home = ArchiveYearPose(slot: slot, transform: ArchiveStorage.transform(enabled: perspective,
                midY: slot.minY + 102, viewportHeight: height, baseMidY: baseMidY))
            let selected = group.year == year
            let flat = selected ? ArchiveYearPose(slot: yearLayout.year) : ArchiveYearPose(slot: slot, transform: home.transform, opacity: 0)
            let targetImage = selected ? archiveImage(JourneyArchiveYearCard(year: year, count: yearTrips(year).count),
                width: slot.width, height: 204) : nil
            tile(id: "year-\(group.year)", image: image, targetImage: targetImage, home: home, flat: flat, order: Double(index) + 0.5)
        }
        guard let heading = archiveImage(ArchiveHeading(showsSettings: true), width: archiveHeadingFrame.width, height: archiveHeadingFrame.height) else { return nil }
        let homeHeading = ArchiveYearMotion.visibleHeading(archiveHeadingFrame, screenTop: yearScreenTop)
        let flatHeading = ArchiveYearMotion.visibleHeading(yearLayout.heading, screenTop: yearScreenTop)
        return ArchiveYearMotion(size: yearViewportSize, tiles: tiles, heading: heading,
            sourceHeading: returning ? flatHeading : homeHeading,
            destinationHeading: returning ? homeHeading : flatHeading,
            sourceSeparator: returning ? yearLayout.separator : CGRect(x: separatorFrame.midX - 20, y: separatorFrame.minY + 27, width: 40, height: 2),
            destinationSeparator: returning ? CGRect(x: separatorFrame.midX - 20, y: separatorFrame.minY + 27, width: 40, height: 2) : yearLayout.separator,
            returning: returning)
    }

    private func open(_ trip: Trip, index: Int, viewportHeight: CGFloat) {
        let activeFrames = expandedYear == nil ? cardFrames : yearLayout.cards
        let headingFrame = expandedYear == nil ? archiveHeadingFrame : yearLayout.heading
        guard openedID == nil else {
            return
        }
        guard yearMotion == nil else {
            return
        }
        guard let frame = activeFrames[trip.id] else {
            return
        }
        independentDetail = nil
        store.selectedMarker = nil
        // Browsing the archive is local; selecting a day prepares the map in HomeView.
        transferSeparatorFrame = expandedYear == nil && !ipadArchiveActive ? separatorFrame : .zero
        openingFrame = frame
        slotViewportHeight = viewportHeight
        let topIDs = Set(JourneyArchiveOrdering.topTrips(store.trips, today: Date.now.dayString).map(\.id))
        transferCards = trips.enumerated().compactMap { position, value in
            guard expandedYear == nil || Int(value.startDate.prefix(4)) == expandedYear else { return nil }
            return activeFrames[value.id].map { ArchiveTransferCard(trip: value, index: position, number: number(for: value), frame: $0,
                photo: coverPhoto(value), isTop: ipadArchiveActive || expandedYear != nil || topIDs.contains(value.id)) }
        }
        if let expandedYear, !yearLayout.year.isEmpty {
            let frame = yearLayout.year
            transferDividers = [ArchiveTransferDivider(index: 0, frame: frame, year: expandedYear,
                count: transferCards.count, isFlat: true)]
        } else {
            transferDividers = dividerFrames.compactMap { position, frame in
                yearGroups[position].map { group in
                    ArchiveTransferDivider(index: position, frame: frame, year: group.year, count: group.count,
                        isFlat: ipadArchiveActive)
                }
            }
        }
        assert(!headingFrame.isEmpty, "Archive heading geometry must be ready before opening a card")
        let renderer = ImageRenderer(content: ArchiveHeading(showsSettings: expandedYear == nil, showsCreate: expandedYear == nil && ipadArchiveActive && !trips.isEmpty)
            .frame(width: headingFrame.width)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, typeSize))
        renderer.scale = displayScale
        transferHeading = renderer.uiImage.map { ArchiveTransferHeading(image: $0, frame: headingFrame) }
        openingIndex = index
        initialDayID = JourneyArchiveOrdering.initialDayID(for: trip, today: JourneyArchiveOrdering.localDay())
        closing = false
        transitionStarted = true
        cardInList = false
        destinationFrame = openingFrame
        headerGeometry.frame = .zero
        openedID = trip.id
    }
    @MainActor private func beginTransition(_ trip: Trip) async {
        guard !detailVisible else { return }
        var previous = headerGeometry.frame
        var stableFrames = 0
        for _ in 0..<90 {
            if stableFrames >= 2 { break }
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            guard openedID == trip.id, !closing else { return }
            let current = headerGeometry.frame
            if !current.isEmpty && abs(current.minX - previous.minX) < 1 && abs(current.minY - previous.minY) < 1 && abs(current.width - previous.width) < 1 && abs(current.height - previous.height) < 1 { stableFrames += 1 }
            else { stableFrames = 0 }
            previous = current
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            destinationFrame = previous.isEmpty ? openingFrame : previous
        }
        detailVisible = true
    }

    private func close() {
        guard openedID != nil, !closing else { return }
        closing = true
        path = []
        destinationFrame = headerGeometry.frame
        cardInList = false
        detailVisible = false
        initialDayID = nil
    }
}

private struct JourneyArchiveYearCard: View {
    let year: Int
    let count: Int
    @Environment(\.colorScheme) private var colorScheme
    private var seed: UInt64 { UInt64(max(0, year)) &* 2_654_435_761 }
    private var tint: Color { Color(hue: Double(seed % 360) / 360, saturation: 0.44, brightness: colorScheme == .dark ? 0.88 : 0.40) }
    private var paper: Color { Color(hue: Double(seed % 360) / 360, saturation: colorScheme == .dark ? 0.38 : 0.22, brightness: colorScheme == .dark ? 0.30 : 0.92) }
    var body: some View {
        HStack(spacing: 12) {
            Text(String(year)).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text("\(count) 次旅途").font(.caption.weight(.medium))
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(tint.opacity(0.10), in: Capsule())
        }
        .foregroundStyle(tint)
        .frame(height: 38).padding(22)
        .frame(maxWidth: .infinity, minHeight: 204, maxHeight: 204, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 26).fill(paper)
                .overlay {
                    Canvas { context, size in
                        let variant = Int(seed % 3)
                        for index in 0..<7 {
                            let x = size.width * Double((seed &+ UInt64(index * 73)) % 100) / 100
                            let y = 102 + Double((seed &+ UInt64(index * 29)) % 84)
                            let radius = 22 + Double((seed &+ UInt64(index * 11)) % 44)
                            var path = Path()
                            if variant == 0 {
                                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                            } else if variant == 1 {
                                path.move(to: CGPoint(x: x - radius, y: y))
                                path.addQuadCurve(to: CGPoint(x: x + radius * 2, y: y - 32), control: CGPoint(x: x, y: y - 72))
                            } else {
                                path.move(to: CGPoint(x: x - radius, y: y + radius))
                                path.addLine(to: CGPoint(x: x, y: y - radius))
                                path.addLine(to: CGPoint(x: x + radius, y: y + radius))
                            }
                            context.stroke(path, with: .color(tint.opacity(0.12)), lineWidth: 1)
                        }
                        var arc = Path()
                        arc.move(to: CGPoint(x: size.width * 0.45, y: 50))
                        arc.addQuadCurve(to: CGPoint(x: size.width + 30, y: 100),
                            control: CGPoint(x: size.width * 0.7, y: Double(seed % 40) + 16))
                        context.stroke(arc, with: .color(tint.opacity(0.13)), lineWidth: 1)
                    }.accessibilityHidden(true)
                }.clipShape(RoundedRectangle(cornerRadius: 26))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26)
                .strokeBorder(tint.opacity(0.18), lineWidth: 0.75)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("archive-year-\(year)")
    }
}

private struct ArchiveSavedPlaceCard: View {
    let marker: Marker
    var trips: [Trip] = []
    @ScaledMetric(relativeTo: .body) private var width = 188
    private var artworkBackground: Color {
        let palette: [Color] = [.blue, .green, .orange, .pink, .teal, .yellow]
        let seed = marker.id.utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) }
        return palette[Int(seed % UInt64(palette.count))].opacity(0.14)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 116)
                .overlay {
                    GeometryReader { geometry in
                        DayPlaceArtwork(marker: marker, fallbackBackground: artworkBackground, trips: trips)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    }
                }
                .overlay(alignment: .topLeading) {
                    PlaceIconView(emoji: marker.icon.emoji, size: 20)
                        .frame(width: 32, height: 32)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(10)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(marker.title)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                if let address = marker.content.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
                    Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(width: min(width, 280))
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ArchiveHeading: View {
    var showsSettings = false
    var showsCreate = false
    var onOpenSettings: (() -> Void)? = nil
    var onCreateTrip: (() -> Void)? = nil
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 34
    private var displaysSettings: Bool { showsSettings || onOpenSettings != nil }
    private var displaysCreate: Bool { showsCreate || onCreateTrip != nil }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("我的旅途").font(.system(size: titleSize, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("archive-page-title")
                Text("旅の目的地は、まだ見ぬ地平線の向こうに")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if displaysCreate {
                    if let onCreateTrip {
                        Button(action: onCreateTrip) {
                            createPill
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("创建旅行")
                        .accessibilityIdentifier("archive-create")
                    } else {
                        createPill.accessibilityHidden(true)
                    }
                }
                if displaysSettings {
                    if let onOpenSettings {
                        Button(action: onOpenSettings) {
                            settingsIcon
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("设置")
                        .accessibilityIdentifier("archive-settings")
                    } else {
                        settingsIcon.accessibilityHidden(true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var createPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
            Text("新建旅途").font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(Color(uiColor: .systemBackground))
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(Color(uiColor: .label), in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .frame(minHeight: 44)
        .contentShape(Capsule())
    }

    private var settingsIcon: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(Color(uiColor: .label))
            .frame(width: 40, height: 40)
            .background(Color(uiColor: .secondarySystemBackground), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

struct ArchiveSeparatorFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

private struct ArchiveHeadingFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

private struct ArchiveTransferHeading {
    let image: UIImage
    let frame: CGRect
}

private struct ArchiveDividerFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ArchiveTransferDivider {
    let index: Int
    let frame: CGRect
    let year: Int
    let count: Int
    var isFlat = false
    var horizontalPose: ArchiveHorizontalPose? = nil
}

private struct ArchiveCardFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ArchiveContextInteraction<Preview: View>: UIViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let preview: Preview
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.open)))

        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
        view.isUserInteractionEnabled = isEnabled
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var parent: ArchiveContextInteraction
        init(_ parent: ArchiveContextInteraction) { self.parent = parent }
        @objc func open() {
            parent.onOpen()
        }
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            UIContextMenuConfiguration(identifier: nil, previewProvider: { [self] in
                let controller = UIHostingController(rootView: parent.preview)
                controller.view.backgroundColor = .clear
                controller.preferredContentSize = CGSize(width: interaction.view?.bounds.width ?? 340, height: 204)
                return controller
            }, actionProvider: { [self] _ in
                UIMenu(children: [
                    UIAction(title: "编辑旅途", image: UIImage(systemName: "pencil")) { [self] _ in parent.onEdit() },
                    UIAction(title: "删除旅途", image: UIImage(systemName: "trash"), attributes: .destructive) { [self] _ in parent.onDelete() }
                ])
            })
        }
        // Snapshot the card itself, not the transparent, projected interaction plane.
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
            targetedPreview(interaction)
        }
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
            targetedPreview(interaction)
        }
        private func targetedPreview(_ interaction: UIContextMenuInteraction) -> UITargetedPreview? {
            guard let view = interaction.view, let window = view.window else { return nil }
            let size = CGSize(width: view.bounds.width, height: 204)
            guard size.width > 0 else { return nil }
            let renderer = ImageRenderer(content: parent.preview.frame(width: size.width, height: size.height))
            renderer.scale = window.screen.scale
            guard let image = renderer.uiImage else { return nil }
            let preview = UIImageView(image: image)
            preview.frame = CGRect(origin: .zero, size: size)
            preview.layer.cornerRadius = 26
            preview.clipsToBounds = true
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(roundedRect: preview.bounds, cornerRadius: 26)
            parameters.shadowPath = UIBezierPath()
            let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
            return UITargetedPreview(view: preview, parameters: parameters,
                target: UIPreviewTarget(container: window, center: center))
        }
    }
}

// Apply the projection to the interaction layer too, not just its rendered contents.
private struct ArchiveCardTransform: ViewModifier {
    let viewportHeight: CGFloat
    let slot: Int
    let enabled: Bool
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.radians(ArchiveStorage.angle(midY: frame.midY,
                viewportHeight: viewportHeight, baseMidY: frame.midY - CGFloat(slot) * 88,
                enabled: enabled)), axis: (x: 1, y: 0, z: 0), perspective: frame.width / 1000)
            .offset(y: ArchiveStorage.packingOffset(midY: frame.midY,
                viewportHeight: viewportHeight, enabled: enabled))
            .background {
                GeometryReader { proxy in
                    Color.clear.onGeometryChange(for: CGRect.self) { _ in
                        proxy.frame(in: .named("journey-archive"))
                    } action: { frame = $0 }
                }
                .allowsHitTesting(false)
            }
    }
}

private struct ArchiveCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

enum ArchiveStorage {
    static func horizontalTransform(midX: CGFloat, viewportWidth: CGFloat, size: CGSize, enabled: Bool) -> CATransform3D {
        guard enabled else { return CATransform3DIdentity }
        var perspective = CATransform3DIdentity
        perspective.m34 = -0.362 / max(1, max(size.width, size.height))
        let rotation = CATransform3DRotate(perspective,
            -ArchiveStorage.angle(midY: midX, viewportHeight: viewportWidth) * 25 / 60, 0, 1, 0)
        return CATransform3DConcat(rotation, CATransform3DMakeTranslation(
            ArchiveStorage.packingOffset(midY: midX, viewportHeight: viewportWidth), 0, 0))
    }

    static func packingReserve(viewportHeight: CGFloat, enabled: Bool = true) -> CGFloat {
        enabled ? max(0, min(48, viewportHeight * 0.12)) : 0
    }
    static func packingOffset(midY: CGFloat, viewportHeight: CGFloat, enabled: Bool = true) -> CGFloat {
        guard enabled, viewportHeight > 0 else { return 0 }
        let boundary = viewportHeight / 2
        let progress = max(0, min(1, midY / boundary))
        // Integrate a linear spacing gradient: tighter above, unchanged below the midpoint.
        let lift = packingReserve(viewportHeight: viewportHeight)
        return -lift * progress * (2 - progress)
    }
    static func angle(midY: CGFloat, viewportHeight: CGFloat, baseMidY: CGFloat? = nil, enabled: Bool = true) -> Double {
        guard enabled, viewportHeight > 0 else { return 0 }
        let flatBoundary = max(viewportHeight / 2, baseMidY ?? 0)
        // Reach full tilt above the bottom controls, linearly from the flat upper half.
        let tiltBoundary = max(flatBoundary + 1, viewportHeight - 84)
        let progress = max(0, min(1, (midY - flatBoundary) / (tiltBoundary - flatBoundary)))
        return -60 * Double(progress) * .pi / 180
    }
    static func transform(enabled: Bool, midY: CGFloat, viewportHeight: CGFloat, baseMidY: CGFloat? = nil) -> CATransform3D {
        guard enabled else { return CATransform3DIdentity }
        var transform = CATransform3DIdentity
        transform.m34 = -1 / 1000
        return CATransform3DConcat(
            CATransform3DRotate(transform, angle(midY: midY, viewportHeight: viewportHeight, baseMidY: baseMidY), 1, 0, 0),
            CATransform3DMakeTranslation(0, packingOffset(midY: midY, viewportHeight: viewportHeight), 0))
    }
}

private struct JourneyArchiveCard: View {
    let trip: Trip
    let colorIndex: Int
    var number: Int? = nil
    var photo: UIImage? = nil
    var isPlaceholder = false
    var showsShadow = true
    @Environment(\.colorScheme) private var colorScheme
    private static func formattedRange(start: String, end: String) -> String {
        let s = start.replacingOccurrences(of: "-", with: ".")
        let e = end.replacingOccurrences(of: "-", with: ".")
        if s.isEmpty { return "" }
        if e.isEmpty || s == e { return s }
        if s.prefix(4) == e.prefix(4) {
            return "\(s) – \(e.dropFirst(5))"
        }
        return "\(s) – \(e)"
    }
    var body: some View {
        let today = Date.now.dayString
        let ongoing = !isPlaceholder && JourneyArchiveOrdering.isOngoing(trip, today: today)
        let status = trip.startDate > today ? "即将出发" : trip.endDate < today ? "旅行回忆" : "旅行中"
        let accent = Theme.color(colorIndex)
        let liveGreen = Color(red: 0.22, green: 0.68, blue: 0.44)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PlaceIconView(emoji: trip.emoji ?? "✈️", size: 22)
                    .frame(width: 38, height: 38)
                    .background(Color(uiColor: .secondarySystemBackground).opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(trip.name).font(.title3.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
                    Text(isPlaceholder ? "从一个想去的地方开始。" : Self.formattedRange(start: trip.startDate, end: trip.endDate))
                        .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(Color(uiColor: .label).opacity(0.62))
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 5) {
                    if ongoing {
                        Circle().fill(liveGreen).frame(width: 6, height: 6)
                    }
                    Text(isPlaceholder ? "旅途档案" : ongoing ? "旅途中" : status)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(ongoing ? liveGreen : Color(uiColor: .label).opacity(0.72))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background {
                    Capsule().fill(ongoing ? liveGreen.opacity(0.14) : Color(uiColor: .secondaryLabel).opacity(0.08))
                        .overlay { if !ongoing { Capsule().fill(accent.opacity(0.10)) } }
                }
                .accessibilityIdentifier(ongoing ? "archive-ongoing-\(trip.id)" : "archive-status-\(trip.id)")
                if !isPlaceholder {
                    Text("\(trip.days.count) 天 · \(trip.referencedMarkerIDs.count) 处")
                        .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Color(uiColor: .label).opacity(0.62))
                }
                Spacer(minLength: 0)
                Text(String(format: "No. %03d", isPlaceholder ? 1 : (number ?? colorIndex + 1)))
                    .font(.caption2.monospaced().weight(.medium)).tracking(1.2).foregroundStyle(Color(uiColor: .label).opacity(0.55))
                    .accessibilityIdentifier("archive-number-\(trip.id)")
            }
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geometry in
                let base = Color(uiColor: .systemBackground)
                ZStack {
                    base
                    LinearGradient(colors: [accent.opacity(colorScheme == .dark ? 0.22 : 0.16), accent.opacity(colorScheme == .dark ? 0.06 : 0.05)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .saturation(0.76)
                        LinearGradient(stops: [
                            .init(color: base, location: 0),
                            .init(color: base.opacity(0.97), location: 0.44),
                            .init(color: base.opacity(0.82), location: 0.68),
                            .init(color: base.opacity(0.26), location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                        LinearGradient(stops: [
                            .init(color: base.opacity(0.55), location: 0),
                            .init(color: .clear, location: 0.45),
                            .init(color: base.opacity(0.82), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .allowsHitTesting(false)
        }
        .background {
            if showsShadow {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color(uiColor: .systemBackground))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.12), radius: 12, y: 4)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.30 : 0.24), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ArchiveLoadingSkeleton: View {
    var columns = 1
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    private var barOpacity: Double {
        reduceMotion ? 0.65 : (pulsing ? 0.42 : 0.82)
    }

    var body: some View {
        Group {
            if columns > 1 {
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 0) {
                        ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: 148, secondaryWidth: 102)
                            .padding(.bottom, 22)
                        ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: 120, secondaryWidth: 84, muted: true)
                            .frame(height: 82, alignment: .top)
                        ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: 136, secondaryWidth: 92)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)

                    VStack(spacing: 22) {
                        ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: 132, secondaryWidth: 96)
                        ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: 112, secondaryWidth: 78, muted: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            } else {
                VStack(spacing: 0) {
                    ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: compact ? 132 : 156, secondaryWidth: compact ? 92 : 112)
                    Capsule()
                        .fill(Color(uiColor: .tertiaryLabel).opacity(0.45))
                        .frame(width: 40, height: 2)
                        .frame(maxWidth: .infinity)
                        .frame(height: compact ? 40 : 56)
                    ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: compact ? 116 : 136, secondaryWidth: compact ? 76 : 94, muted: true)
                        .frame(height: compact ? 80 : 88, alignment: .top)
                    ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: compact ? 128 : 144, secondaryWidth: compact ? 86 : 100)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载旅途")
        .accessibilityIdentifier("archive-loading-skeleton")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }
}

private struct ArchiveSkeletonCard: View {
    let barOpacity: Double
    let primaryWidth: CGFloat
    let secondaryWidth: CGFloat
    var muted = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let barFill = Color(uiColor: .tertiarySystemFill)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(barFill.opacity(barOpacity))
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 8) {
                    Capsule()
                        .fill(barFill.opacity(barOpacity))
                        .frame(width: primaryWidth, height: 18)
                    Capsule()
                        .fill(barFill.opacity(barOpacity * 0.78))
                        .frame(width: secondaryWidth, height: 12)
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 8) {
                Capsule()
                    .fill(barFill.opacity(barOpacity * 0.85))
                    .frame(width: 58, height: 22)
                Capsule()
                    .fill(barFill.opacity(barOpacity * 0.65))
                    .frame(width: 72, height: 12)
                Spacer(minLength: 0)
                Capsule()
                    .fill(barFill.opacity(barOpacity * 0.55))
                    .frame(width: 44, height: 10)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 204, maxHeight: 204, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(muted ? Color(uiColor: .secondarySystemBackground) : Color(uiColor: .systemBackground))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.08), radius: 10, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.24 : 0.18), lineWidth: 0.75)
        }
    }
}

private struct IPadLandscapeStageSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    private var barOpacity: Double {
        reduceMotion ? 0.65 : (pulsing ? 0.42 : 0.82)
    }

    var body: some View {
        let barFill = Color(uiColor: .tertiarySystemFill)
        VStack(alignment: .leading, spacing: 18) {
            ArchiveSkeletonCard(barOpacity: barOpacity, primaryWidth: 180, secondaryWidth: 124)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground).opacity(barOpacity))
                .frame(height: 176)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<2, id: \.self) { index in
                    HStack(spacing: 12) {
                        Capsule()
                            .fill(barFill.opacity(barOpacity))
                            .frame(width: 34, height: 22)
                        VStack(alignment: .leading, spacing: 6) {
                            Capsule()
                                .fill(barFill.opacity(barOpacity))
                                .frame(width: index == 0 ? 150 : 128, height: 15)
                            Capsule()
                                .fill(barFill.opacity(barOpacity * 0.75))
                                .frame(width: index == 0 ? 220 : 180, height: 12)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .frame(maxWidth: 700, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在加载旅途")
        .accessibilityIdentifier("archive-stage-loading-skeleton")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }
}

/// Allows elevated cards inside insetGrouped Lists to cast their drop shadow outside cell bounds.
private struct UnclipListCellShadow: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async {
            var current: UIView? = view.superview
            while let node = current {
                node.clipsToBounds = false
                node.layer.masksToBounds = false
                if node is UICollectionViewCell || node is UITableViewCell {
                    break
                }
                current = node.superview
            }
        }
    }
}

// Scrolling updates geometry without invalidating the archive and its card stack.
private final class ArchiveHeaderGeometry {
    var frame = CGRect.zero
}

private final class ArchiveHorizontalPoseStore {
    var poses: [String: ArchiveHorizontalPose] = [:]
}

private struct ArchiveHeaderFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

private struct ArchiveTransferCard: Identifiable {
    let trip: Trip
    let index: Int
    let number: Int
    let frame: CGRect
    let photo: UIImage?
    let isTop: Bool
    var horizontalPose: ArchiveHorizontalPose? = nil
    var id: String { trip.id }
}

// UIKit animates cached pixels; SwiftUI/List do no layout or blur work per frame.
private struct ArchiveCardTransition: UIViewRepresentable {
    let heading: ArchiveTransferHeading?
    let separatorFrame: CGRect
    let cards: [ArchiveTransferCard]
    let dividers: [ArchiveTransferDivider]
    let selectedID: String
    let destination: CGRect
    let height: CGFloat
    let width: CGFloat
    let expanded: Bool
    let handedOff: Bool
    let reduceMotion: Bool
    var gridMode = false
    let onCompletion: () -> Void
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize

    private var baseMidY: CGFloat? {
        (dividers.map { $0.frame.minY } + cards.filter { !$0.isTop }.map { $0.frame.minY }).min().map { $0 + 102 }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        // The shared SwiftUI mask owns clipping, including the bottom safe-area strip.
        for card in cards where card.trip.id == selectedID ||
            (card.frame.minY < height + 204 && card.frame.minY + 408 > 0) {
            let cardHeight = (gridMode || card.horizontalPose != nil) ? card.frame.height : 204
            let renderer = ImageRenderer(content: JourneyArchiveCard(trip: card.trip, colorIndex: card.index, number: card.number, photo: card.photo, showsShadow: false)
                .frame(width: card.frame.width, height: cardHeight)
                .environment(\.colorScheme, colorScheme)
                .environment(\.dynamicTypeSize, typeSize))
            renderer.scale = displayScale
            guard let image = renderer.uiImage else { continue }
            let view: UIView
            if card.id == selectedID {
                let host = UIView(frame: CGRect(x: card.frame.minX, y: card.frame.minY, width: card.frame.width, height: cardHeight))
                host.backgroundColor = .clear
                host.clipsToBounds = false
                host.layer.shadowColor = UIColor.black.cgColor
                host.layer.shadowOpacity = colorScheme == .dark ? 0.32 : 0.12
                host.layer.shadowRadius = 12
                host.layer.shadowOffset = CGSize(width: 0, height: 4)
                if abs(destination.width - card.frame.width) <= 1 && abs(destination.height - cardHeight) <= 1 {
                    host.layer.shadowPath = UIBezierPath(roundedRect: host.bounds, cornerRadius: 26).cgPath
                }
                let clipView = UIView(frame: host.bounds)
                clipView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                clipView.backgroundColor = .clear
                clipView.clipsToBounds = true
                clipView.layer.cornerRadius = 26
                clipView.layer.cornerCurve = .continuous
                let sourceView = UIImageView(image: image)
                sourceView.frame = CGRect(origin: .zero, size: CGSize(width: card.frame.width, height: cardHeight))
                clipView.addSubview(sourceView)
                host.addSubview(clipView)
                context.coordinator.selectedClipView = clipView
                context.coordinator.selectedSourceView = sourceView
                view = host
            } else {
                let imageView = UIImageView(image: image)
                imageView.frame = CGRect(x: card.frame.minX, y: card.frame.minY, width: card.frame.width, height: cardHeight)
                imageView.layer.shadowColor = UIColor.black.cgColor
                imageView.layer.shadowOpacity = colorScheme == .dark ? 0.32 : 0.12
                imageView.layer.shadowRadius = 12
                imageView.layer.shadowOffset = CGSize(width: 0, height: 4)
                imageView.layer.shadowPath = UIBezierPath(roundedRect: imageView.bounds, cornerRadius: 26).cgPath
                view = imageView
            }
            let plane = UIView(frame: CGRect(x: 0, y: 0, width: card.frame.maxX, height: height))
            plane.layer.zPosition = CGFloat(card.index) + 1
            container.addSubview(plane)
            plane.addSubview(view)
            context.coordinator.planes[card.id] = plane
            view.layer.transform = card.horizontalPose?.transform ?? ArchiveStorage.transform(enabled: !card.isTop && !typeSize.isAccessibilitySize && !reduceMotion, midY: card.frame.minY + 102, viewportHeight: height, baseMidY: baseMidY)
            context.coordinator.views[card.id] = view
            // The absent card retains its original slot pose throughout the round trip.
            if card.id == selectedID {
                context.coordinator.slotBounds = view.bounds
                context.coordinator.slotPosition = view.layer.position
                context.coordinator.slotTransform = view.layer.transform
            }

        }
        for divider in dividers where divider.frame.minY < height + 204 && divider.frame.minY + 408 > 0 {
            let renderer = ImageRenderer(content: JourneyArchiveYearCard(year: divider.year, count: divider.count)
                .frame(width: divider.frame.width, height: divider.horizontalPose == nil ? 204 : divider.frame.height)
                .environment(\.colorScheme, colorScheme)
                .environment(\.dynamicTypeSize, typeSize))
            renderer.scale = displayScale
            if let image = renderer.uiImage {
                let view = UIImageView(image: image)
                view.frame = CGRect(x: divider.frame.minX, y: divider.frame.minY, width: divider.frame.width, height: divider.horizontalPose == nil ? 204 : divider.frame.height)
                let plane = UIView(frame: CGRect(x: 0, y: 0, width: divider.frame.maxX, height: height))
                plane.layer.zPosition = CGFloat(divider.index) + 0.5
                container.addSubview(plane)
                plane.addSubview(view)
                context.coordinator.dividerPlanes[divider.index] = plane
                view.layer.transform = divider.horizontalPose?.transform ?? ArchiveStorage.transform(enabled: !divider.isFlat && !typeSize.isAccessibilitySize && !reduceMotion, midY: divider.frame.minY + 102, viewportHeight: height, baseMidY: baseMidY)
                context.coordinator.dividerViews[divider.index] = view
            }
        }
        if !separatorFrame.isEmpty {
            let line = UIView(frame: CGRect(x: separatorFrame.midX - 20, y: separatorFrame.minY + 27, width: 40, height: 2))
            line.backgroundColor = .tertiaryLabel
            line.layer.cornerRadius = 1
            container.addSubview(line)
            context.coordinator.separatorView = line
        }
        if let heading {
            let view = UIImageView(image: heading.image)
            view.frame = heading.frame
            view.layer.zPosition = CGFloat((cards.map(\.index).max() ?? 0) + 2)
            container.addSubview(view)
            context.coordinator.headingView = view
        }
        return container
    }
    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        guard let selected = coordinator.views[selectedID] else { return }
        if coordinator.expanded == expanded {
            selected.isHidden = handedOff
            return
        }
        let currentLayer = selected.layer.presentation()
        let currentBounds = currentLayer?.bounds ?? selected.bounds
        let currentPosition = currentLayer?.position ?? selected.layer.position
        let currentTransform = currentLayer?.transform ?? selected.layer.transform
        let snapshots = Array(coordinator.views.values) + Array(coordinator.dividerViews.values) + [coordinator.headingView, coordinator.separatorView, coordinator.selectedSourceView].compactMap { $0 }
        let planes = Array(coordinator.planes.values) + Array(coordinator.dividerPlanes.values) + [coordinator.headingView, coordinator.separatorView].compactMap { $0 }
        let planeTransforms = planes.map { $0.layer.presentation()?.transform ?? $0.layer.transform }
        let currentAlphas = snapshots.map { CGFloat($0.layer.presentation()?.opacity ?? $0.layer.opacity) }
        coordinator.animator?.stopAnimation(true)
        for (snapshot, alpha) in zip(snapshots, currentAlphas) { snapshot.alpha = alpha }
        for (plane, transform) in zip(planes, planeTransforms) { plane.layer.transform = transform }
        if selected.isHidden {
            selected.layer.transform = CATransform3DIdentity
            selected.frame = destination
        } else {
            selected.bounds = currentBounds
            selected.layer.position = currentPosition
            selected.layer.transform = currentTransform
        }
        selected.isHidden = false
        if reduceMotion && expanded {
            selected.layer.transform = CATransform3DIdentity
            selected.frame = destination
            selected.alpha = 0
        }
        coordinator.expanded = expanded
        guard let card = cards.first(where: { $0.id == selectedID }) else { return }
        if expanded,
           coordinator.selectedDestinationView == nil,
           let sourceView = coordinator.selectedSourceView,
           (abs(destination.width - coordinator.slotBounds.width) > 1 || abs(destination.height - coordinator.slotBounds.height) > 1) {
            let renderer = ImageRenderer(content: JourneyArchiveCard(trip: card.trip, colorIndex: card.index, number: card.number, photo: card.photo, showsShadow: false)
                .frame(width: destination.width, height: destination.height)
                .environment(\.colorScheme, colorScheme)
                .environment(\.dynamicTypeSize, typeSize))
            renderer.scale = displayScale
            if let destImage = renderer.uiImage {
                let destView = UIImageView(image: destImage)
                destView.frame = CGRect(origin: .zero, size: destination.size)
                (coordinator.selectedClipView ?? selected).insertSubview(destView, belowSubview: sourceView)
                coordinator.selectedDestinationView = destView
            }
        }
        let source = CGRect(x: coordinator.slotPosition.x - coordinator.slotBounds.width / 2,
            y: coordinator.slotPosition.y - coordinator.slotBounds.height / 2,
            width: coordinator.slotBounds.width, height: coordinator.slotBounds.height)
        let sourceTransform = coordinator.slotTransform
        let upperBottom = max(cards.filter { $0.index < card.index }.map { $0.frame.maxY + 204 }.max() ?? 0,
            dividers.filter { $0.index <= card.index }.map { $0.frame.minY + 204 }.max() ?? 0)
        let lowerTop = min(cards.filter { $0.index > card.index }.map { $0.frame.minY }.min() ?? height,
            dividers.filter { $0.index > card.index }.map { $0.frame.minY }.min() ?? height)
        // The shared mask extends above the viewport into the top safe area.
        let upperExit = -max(0, upperBottom) - 252
        let animator: UIViewPropertyAnimator
        if reduceMotion {
            animator = UIViewPropertyAnimator(duration: 0.15, curve: .linear)
        } else if expanded {
            animator = UIViewPropertyAnimator(duration: 0.45,
                timingParameters: UISpringTimingParameters(dampingRatio: 0.90))
        } else {
            animator = UIViewPropertyAnimator(duration: 0.30,
                timingParameters: UICubicTimingParameters(
                    controlPoint1: CGPoint(x: 0.18, y: 0.88),
                    controlPoint2: CGPoint(x: 0.28, y: 1)))
        }
        animator.addAnimations {
            if reduceMotion {
                selected.alpha = expanded ? 1 : 0
                if coordinator.selectedDestinationView != nil {
                    coordinator.selectedSourceView?.alpha = expanded ? 0 : 1
                }
            } else {
                let target = expanded ? destination : source
                selected.bounds = CGRect(origin: .zero, size: target.size)
                selected.center = CGPoint(x: target.midX, y: target.midY)
                selected.layer.transform = expanded ? CATransform3DIdentity : sourceTransform
                if coordinator.selectedDestinationView != nil {
                    coordinator.selectedSourceView?.alpha = expanded ? 0 : 1
                }
            }
        }
        let horizontal = card.horizontalPose != nil
        func rackTranslation(before: Bool) -> CGAffineTransform {
            guard expanded && !reduceMotion else { return .identity }
            if horizontal {
                return CGAffineTransform(translationX: before ? -width - 300 : width + 300, y: 0)
            }
            return CGAffineTransform(translationX: 0, y: before ? upperExit : max(0, height - lowerTop) + 252)
        }
        let moveRack: () -> Void = {
            if gridMode {
                coordinator.headingView?.alpha = expanded ? 0 : 1
                for other in cards where other.id != selectedID {
                    coordinator.views[other.id]?.alpha = expanded ? 0 : 1
                    coordinator.views[other.id]?.transform = expanded && !reduceMotion
                        ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
                }
                for divider in dividers {
                    coordinator.dividerViews[divider.index]?.alpha = expanded ? 0 : 1
                    coordinator.dividerViews[divider.index]?.transform = expanded && !reduceMotion
                        ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
                }
                return
            }
            if let separator = coordinator.separatorView {
                separator.alpha = expanded ? 0 : 1
                separator.transform = CGAffineTransform(translationX: 0,
                    y: expanded && !reduceMotion ? (separatorFrame.midY < card.frame.midY ? upperExit : max(0, height - lowerTop) + 252) : 0)
            }
            if heading != nil {
                coordinator.headingView?.alpha = expanded ? 0 : 1
                coordinator.headingView?.transform = CGAffineTransform(translationX: 0,
                    y: expanded && !reduceMotion ? upperExit : 0)
            }
            for other in cards where other.id != selectedID {
                coordinator.views[other.id]?.alpha = expanded ? (reduceMotion ? 0 : 0.15) : 1
                coordinator.planes[other.id]?.transform = rackTranslation(before: other.index < card.index)
            }
            for divider in dividers {
                coordinator.dividerViews[divider.index]?.alpha = expanded ? (reduceMotion ? 0 : 0.15) : 1
                coordinator.dividerPlanes[divider.index]?.transform = rackTranslation(before: divider.index <= card.index)
            }
        }
        animator.addAnimations(moveRack)
        animator.addCompletion { position in
            guard position == .end else { return }
            onCompletion()
        }
        coordinator.animator = animator
        animator.startAnimation()
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.animator?.stopAnimation(true)
    }
    final class Coordinator {
        var headingView: UIImageView?
        var separatorView: UIView?
        var planes: [String: UIView] = [:]
        var dividerPlanes: [Int: UIView] = [:]
        var views: [String: UIView] = [:]
        var dividerViews: [Int: UIImageView] = [:]
        var selectedClipView: UIView?
        var selectedSourceView: UIImageView?
        var selectedDestinationView: UIImageView?
        var slotBounds = CGRect.zero
        var slotPosition = CGPoint.zero
        var slotTransform = CATransform3DIdentity
        var expanded: Bool = false
        var animator: UIViewPropertyAnimator?
    }
}


struct JourneyArchiveYearGroup: Equatable {
    let year: Int
    let count: Int
}

enum JourneyArchiveOrdering {
    static func trips(in year: Int, from trips: [Trip]) -> [Trip] {
        trips.filter { Int($0.startDate.prefix(4)) == year }.sorted {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate > $1.startDate
        }
    }
    static func localDay(at date: Date = .now, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func initialDayID(for trip: Trip, today: String) -> String? {
        trip.days.sorted { $0.id < $1.id }.first(where: { $0.date == today })?.id
    }

    static func numberedIDs(_ trips: [Trip]) -> [String] {
        trips.sorted { $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate }.map(\.id)
    }

    /// Receives the displayed order; top trips retain their own full-card group.
    static func yearGroups(_ trips: [Trip], today: String) -> [Int: JourneyArchiveYearGroup] {
        let topIDs = Set(topTrips(trips, today: today).map(\.id))
        let remaining = trips.enumerated().filter { !topIDs.contains($0.element.id) }
        let counts = Dictionary(grouping: remaining, by: { String($0.element.startDate.prefix(4)) })
        var groups: [Int: JourneyArchiveYearGroup] = [:]
        var previousYear: Int?
        for (index, trip) in remaining {
            guard let year = Int(trip.startDate.prefix(4)) else { continue }
            if year != previousYear { groups[index] = JourneyArchiveYearGroup(year: year, count: counts[String(year)]?.count ?? 0) }
            previousYear = year
        }
        return groups
    }
    static func isOngoing(_ trip: Trip, today: String) -> Bool {
        trip.startDate <= today && trip.endDate >= today
    }
    static func topTrips(_ trips: [Trip], today: String) -> [Trip] {
        let ongoing = trips.filter { isOngoing($0, today: today) }.sorted(by: newestFirst)
        if !ongoing.isEmpty { return ongoing }
        let top = trips.filter { $0.startDate > today }.min {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        } ?? nearest(trips, today: today)
        return top.map { [$0] } ?? []
    }
    private static func nearest(_ trips: [Trip], today: String) -> Trip? {
        let todayNumber = dayNumber(today) ?? 0
        var best: (trip: Trip, distance: Int)?
        for trip in trips {
            let distance = abs((dayNumber(trip.startDate) ?? todayNumber) - todayNumber)
            if let current = best, current.distance < distance || (current.distance == distance && current.trip.id < trip.id) { continue }
            best = (trip, distance)
        }
        return best?.trip
    }
    /// Parses `yyyy-MM-dd` without DateFormatter; formatter parsing is expensive enough on iOS 27 to stall body updates.
    static func dayNumber(_ value: String) -> Int? {
        let parts = value.split(separator: "-")
        guard parts.count == 3, var year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        if month <= 2 { year -= 1 }
        let era = (year >= 0 ? year : year - 399) / 400
        let yearOfEra = year - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
    static func sorted(_ trips: [Trip], today: String) -> [Trip] {
        let top = topTrips(trips, today: today)
        let topIDs = Set(top.map(\.id))
        let remainder = trips.filter { !topIDs.contains($0.id) }.sorted(by: newestFirst)
        return top + remainder
    }
    private static func newestFirst(_ a: Trip, _ b: Trip) -> Bool {
        a.startDate == b.startDate ? a.id < b.id : a.startDate > b.startDate
    }
}

private struct ArchiveDetailScrollEdges: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else { content }
    }
}

struct JourneyDayEditor: View {
    @ObservedObject var store: AppStore
    @State var draft: DayEditorDraft
    @Environment(\.dismiss) private var dismiss
    private var trip: Trip? { store.trips.first { $0.id == draft.tripID } }
    private var places: [Marker] { trip.map { store.tripPlaces($0) } ?? [] }
    private var dayNumber: Int {
        guard let trip else { return 1 }
        return draft.day.flatMap { day in trip.days.sorted { $0.date < $1.date }.firstIndex { $0.id == day.id }.map { $0 + 1 } } ?? (trip.days.count + 1)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 12) {
                        Text(String(format: "%02d", dayNumber)).font(.largeTitle).monospacedDigit()
                        Rectangle().fill(.tertiary).frame(width: 20, height: 0.5)
                        Text(draft.date).font(.subheadline).foregroundStyle(.secondary)
                    }.accessibilityElement(children: .combine)
                    VStack(alignment: .leading, spacing: 12) {
                        JourneyEditorHeading(title: "当日主题")
                        TextField("给这一天起个名字（可留空）", text: $draft.title, axis: .vertical)
                            .font(.title3).lineLimit(1...3).accessibilityIdentifier("day-editor-title")
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        JourneyEditorHeading(title: "旅途中的地点")
                        Text(places.isEmpty ? "本次旅途还没有地点，可先添加这一天。" : "从本次旅途已有地点中选择，也可以暂不选择。")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(places) { marker in
                            Button {
                                if draft.markerIDs.contains(marker.id) { draft.markerIDs.removeAll { $0 == marker.id } }
                                else { draft.markerIDs.append(marker.id) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: draft.markerIDs.contains(marker.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(draft.markerIDs.contains(marker.id) ? Color.primary : Color.secondary)
                                    Text(marker.title).foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityValue(draft.markerIDs.contains(marker.id) ? "已选" : "未选")
                                .accessibilityIdentifier("day-editor-place-\(marker.id)")
                            Divider()
                        }
                    }
                }.padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemBackground))
            .navigationTitle(draft.day == nil ? "添加一天" : "编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("取消")
                }
            }
            .safeAreaInset(edge: .bottom) {
                JourneyEditorSubmit(title: draft.day == nil ? "添加一天" : "保存当天", enabled: !store.saving,
                    identifier: "day-editor-submit", background: Color(uiColor: .systemBackground)) {
                    if store.submitDayEditor(draft) { dismiss() }
                }
            }
        }
        .journeyError(store: store)
        .presentationDetents([.large])
    }
}

// Animate the presentation layer explicitly; SwiftUI still owns the cell's layout.
private struct ArchiveCellMotion: UIViewRepresentable {
    let visible: Bool
    let entering: Bool
    let reduceMotion: Bool
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Probe, context: Context) {
        view.visible = visible
        view.entering = entering
        view.reduceMotion = reduceMotion
        view.applyWhenAttached()
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.reset() }
    final class Probe: UIView {
        private static let animationKey = "archive-content-translation"
        var visible = true
        var entering = false
        var reduceMotion = false
        weak var target: UIView?
        var appliedVisible: Bool?
        override func didMoveToWindow() { super.didMoveToWindow(); applyWhenAttached() }
        override func layoutSubviews() { super.layoutSubviews(); applyWhenAttached() }
        func reset() {
            target?.layer.removeAnimation(forKey: Self.animationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            target?.layer.setValue(0, forKeyPath: "transform.translation.y")
            CATransaction.commit()
            target = nil
            appliedVisible = nil
        }
        func applyWhenAttached() {
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor {
                if let cell = view as? UICollectionViewCell { apply(to: cell.contentView); return }
                if let cell = view as? UITableViewCell { apply(to: cell.contentView); return }
                ancestor = view.superview
            }
        }
        private func apply(to content: UIView) {
            if target !== content { reset(); target = content }
            guard appliedVisible != visible else { return }
            let first = appliedVisible == nil
            let from = (content.layer.presentation()?.value(forKeyPath: "transform.translation.y") as? NSNumber)?.doubleValue
                ?? (visible ? -28 : 0)
            appliedVisible = visible
            content.layer.removeAnimation(forKey: Self.animationKey)
            let destination = visible || reduceMotion ? 0.0 : -28.0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.layer.setValue(destination, forKeyPath: "transform.translation.y")
            CATransaction.commit()
            guard !reduceMotion, !first || (visible && entering) else { return }
            let animation = CABasicAnimation(keyPath: "transform.translation.y")
            animation.fromValue = first ? -28.0 : from
            animation.toValue = destination
            animation.duration = 0.3
            animation.timingFunction = visible ? CAMediaTimingFunction(name: .easeInEaseOut)
                : CAMediaTimingFunction(controlPoints: 0.16, 0.86, 0.28, 1)
            content.layer.add(animation, forKey: Self.animationKey)
        }
    }
}

private struct ArchiveChatFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

private struct ArchiveHorizontalPose: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.frame == rhs.frame && CATransform3DEqualToTransform(lhs.transform, rhs.transform)
    }
    let frame: CGRect
    let transform: CATransform3D
}

private struct ArchiveHorizontalPoses: PreferenceKey {
    static let defaultValue: [String: ArchiveHorizontalPose] = [:]
    static func reduce(value: inout [String: ArchiveHorizontalPose], nextValue: () -> [String: ArchiveHorizontalPose]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Measure the full, untransformed card, never its narrow stacking slot.
private struct HorizontalArchiveTransform: ViewModifier {
    let viewportWidth: CGFloat
    let enabled: Bool
    let poseID: String
    @State private var midX: CGFloat = 0
    @State private var cardSize = CGSize.zero


    func body(content: Content) -> some View {
        content
            .projectionEffect(ProjectionTransform(ArchiveStorage.horizontalTransform(midX: midX, viewportWidth: viewportWidth, size: cardSize, enabled: enabled)))
            .background(GeometryReader { proxy in
                let x = proxy.frame(in: .named("horizontal-archive")).midX
                Color.clear.preference(key: ArchiveHorizontalPoses.self, value: [poseID: ArchiveHorizontalPose(
                    frame: proxy.frame(in: .named("journey-archive")), transform: ArchiveStorage.horizontalTransform(midX: x, viewportWidth: viewportWidth, size: proxy.size, enabled: enabled))])
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSize = $0 }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("horizontal-archive")).midX } action: { midX = $0 }
            })
    }
}

/// Isolates edge-swipe drag state so dragging never re-evaluates JourneyArchiveView or JourneyDaysContents.
private struct ArchiveDetailDragShell<Content: View>: View {
    let enabled: Bool
    let reduceMotion: Bool
    let onCommit: () -> Void
    let content: Content
    @State private var dragProgress: CGFloat = 0

    var body: some View {
        content
            .scaleEffect(1 - dragProgress * 0.04, anchor: .center)
            .offset(x: dragProgress * 44)
            .opacity(1.0 - Double(dragProgress) * 0.18)
            .overlay {
                if enabled {
                    ArchiveEdgeSwipeBack(
                        onProgress: { progress in
                            dragProgress = progress
                        },
                        onCancel: {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.05)) {
                                dragProgress = 0
                            }
                        },
                        onCommit: {
                            var transaction = Transaction(); transaction.disablesAnimations = true
                            withTransaction(transaction) { dragProgress = 0 }
                            onCommit()
                        }
                    )
                }
            }
    }
}

private struct ArchiveEdgeSwipeBack: UIViewRepresentable {
    let onProgress: (CGFloat) -> Void
    let onCancel: () -> Void
    let onCommit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onProgress: onProgress, onCancel: onCancel, onCommit: onCommit) }

    func makeUIView(context: Context) -> EdgePassThroughView {
        let view = EdgePassThroughView()
        view.backgroundColor = .clear
        let pan = UIScreenEdgePanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        pan.edges = .left
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: EdgePassThroughView, context: Context) {
        context.coordinator.onProgress = onProgress
        context.coordinator.onCancel = onCancel
        context.coordinator.onCommit = onCommit
    }

    final class EdgePassThroughView: UIView {
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            point.x <= 28 && bounds.contains(point)
        }
    }

    final class Coordinator: NSObject {
        var onProgress: (CGFloat) -> Void
        var onCancel: () -> Void
        var onCommit: () -> Void
        init(onProgress: @escaping (CGFloat) -> Void, onCancel: @escaping () -> Void, onCommit: @escaping () -> Void) {
            self.onProgress = onProgress; self.onCancel = onCancel; self.onCommit = onCommit
        }
        @objc func handle(_ recognizer: UIScreenEdgePanGestureRecognizer) {
            let translation = max(0, recognizer.translation(in: recognizer.view).x)
            let progress = min(1, translation / 260)
            switch recognizer.state {
            case .began, .changed:
                onProgress(progress)
            case .ended:
                let velocity = recognizer.velocity(in: recognizer.view).x
                if progress > 0.28 || velocity > 550 { onCommit() }
                else { onCancel() }
            default:
                onCancel()
            }
        }
    }
}
