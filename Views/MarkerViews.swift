import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// The cover belongs to this membership, so changing the note scope never inserts a banner.
private struct MarkerMembershipRow: View {
    let membership: MarkerTripMembership
    let marker: Marker
    let selected: Bool
    var onSelect: () -> Void
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var cover: URL? { PlaceImage.note(membership.trip.note(for: marker.id)).flatMap(imageURL) }
    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                PlaceIconView(emoji: membership.trip.emoji ?? "✈️", size: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(membership.trip.name).font(.subheadline.weight(.medium))
                    Text(membership.label).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.trailing, cover == nil ? 0 : width * 0.30)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(alignment: .trailing) {
                if let cover {
                    GeometryReader { proxy in
                        AsyncImage(url: cover) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { Color(uiColor: .secondarySystemFill) }
                        }
                        .frame(width: proxy.size.width * 0.46, height: proxy.size.height)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                            .init(color: .black, location: 0.65), .init(color: .black, location: 1)],
                            startPoint: .leading, endPoint: .trailing))
                        .opacity(selected ? 1 : 0.6)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .background(selected ? Color(uiColor: .tertiarySystemFill) : Color(uiColor: .secondarySystemBackground))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selected)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(selected ? 0.35 : 0.16), lineWidth: selected ? 0.75 : 0.5)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain).foregroundStyle(.primary)
            .accessibilityIdentifier("marker-membership-" + membership.id)
            .accessibilityValue(cover == nil ? "无旅行封面" : "有旅行封面")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MarkerDetailView: View {
    @ObservedObject var store: AppStore
    let marker: Marker
    var edgeAttached = false
    var embedded = false
    var compact = false
    var usesDayContext = true
    var noteTripID: String? = nil
    var onExpand: () -> Void = {}
    var onConfirmationHeight: (CGFloat?) -> Void = { _ in }
    var onContentHeight: (CGFloat) -> Void = { _ in }
    var searchPlace: Place?
    var onClose: () -> Void
    var onNavigateItinerary: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var navigationUnavailable = false
    @State private var editing = false
    @State private var noteSelection = MarkerNoteSelection()
    @State private var confirmationHeight: CGFloat?
    @State private var deleting = false
    @State private var removingFromDay = false
    @State private var deletionTarget: Marker?
    @State private var removalTarget: (day: TripDay, markerID: String)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var previewImage: NoteImageSelection?
    @State private var noteHeight: CGFloat = 1
    @State private var measuredContentHeight: CGFloat = 240
    @State private var activeStopID: String?
    @State private var editingStopSchedule = false
    @State private var stopTimeEnabled = false
    @State private var stopTime = Date.now
    @State private var stopDurationDraft = ""
    @State private var stopNoteDraft = ""
    @State private var stopHighlightDraft = false
    @State private var stopScheduleSaving = false
    @State private var stopScheduleError: String?
    private var usesInlineActions: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    @ScaledMetric(relativeTo: .title3) private var identityIconSize: CGFloat = 48
    private var current: Marker {
        (!embedded ? store.selectedMarker : nil) ?? store.markers.first(where: { $0.id == marker.id }) ?? marker
    }
    private var targetDay: TripDay? {
        guard usesDayContext else { return nil }
        guard embedded else {
            if let id = store.itineraryEditingDayID,
               let target = store.trips.flatMap(\.days).first(where: { $0.id == id }) { return target }
            return store.day
        }
        guard let target = store.addPlaceDay else { return nil }
        return store.trips.first(where: { $0.id == target.tripId })?.days.first(where: { $0.id == target.id })
    }
    private var memberships: [MarkerTripMembership] { MarkerPresentation.memberships(for: current.id, trips: store.trips) }
    private var requestedNoteTripID: String? {
        noteTripID ?? (usesDayContext ? (embedded ? (store.addPlaceDay?.tripId ?? store.addPlaceTripID) : (targetDay?.tripId ?? store.tripID)) : nil)
    }
    private var defaultNoteTripID: String? {
        MarkerPresentation.noteTripID(for: current.id, requested: requestedNoteTripID, trips: store.trips)
    }
    private var contextTripID: String? {
        MarkerPresentation.noteTripID(for: current.id, requested: noteSelection.initialized ? noteSelection.tripID : defaultNoteTripID, trips: store.trips)
    }
    private struct DayStopMatch: Identifiable, Equatable {
        let id: String
        let routeIndex: Int
        let position: Int
        let route: RouteChain
        let stop: ChainStop
    }
    private var dayStopMatches: [DayStopMatch] {
        guard searchPlace == nil, let day = targetDay else { return [] }
        var result: [DayStopMatch] = []
        for routeIndex in day.chains.indices {
            guard let route = day.scheduledRoute(at: routeIndex) else { continue }
            for (position, stop) in route.stops.enumerated() where stop.markerId == current.id {
                result.append(DayStopMatch(id: stop.id, routeIndex: routeIndex, position: position, route: route, stop: stop))
            }
        }
        return result
    }
    private var activeDayStop: DayStopMatch? {
        let matches = dayStopMatches
        if let activeStopID, let found = matches.first(where: { $0.id == activeStopID }) { return found }
        if let preferred = store.selectedStopID, let found = matches.first(where: { $0.id == preferred }) { return found }
        return matches.first
    }
    private var activeDayTint: Color {
        guard let day = targetDay,
              let trip = store.trips.first(where: { $0.id == day.tripId }) else { return Theme.color(0) }
        let sortedDays = trip.days.sorted { $0.date < $1.date }
        let idx = sortedDays.firstIndex { $0.id == day.id } ?? 0
        return Theme.color(day.colorIndex ?? idx)
    }
    var body: some View {
        detailContent
            .fullScreenCover(item: $previewImage) { NoteImagePreview(url: $0.url) }
            .appAlert(isPresented: $navigationUnavailable, title: "无法打开高德地图", symbol: "map", message: "请确认已安装高德地图。也可以使用系统地图打开此地点。", actions: [
                AppAlertAction(title: "取消") { navigationUnavailable = false },
                AppAlertAction(title: "系统地图") {
                    navigationUnavailable = false
                    Task { await MarkerPresentation.openAppleMaps(for: current, selectedItem: store.appleMapItem(for: current)) }
                }
            ])
    }
    private var detailContent: some View {
        Group {
            if embedded { detailPage }
            else { NavigationStack { detailPage } }
        }
            .opacity(compact ? 0 : 1)
            .allowsHitTesting(!compact)
            .accessibilityHidden(compact)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay {
                if compact {
                    compactContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .ignoresSafeArea(.container, edges: .bottom)
                }
            }
            .onChange(of: deleting || removingFromDay) { _, active in
                if !active { confirmationHeight = nil; onConfirmationHeight(nil) }
            }
            .onDisappear { onConfirmationHeight(nil) }
            .onAppear {
                noteSelection.initialize(defaultNoteTripID)
                activeStopID = store.selectedStopID
            }
            .onChange(of: current.id) { _, _ in
                noteSelection.reset(defaultNoteTripID)
                editingStopSchedule = false
                stopScheduleError = nil
                activeStopID = store.selectedStopID
            }
            .onChange(of: store.selectedStopID) { _, id in
                editingStopSchedule = false
                stopScheduleError = nil
                activeStopID = id
            }
            .onChange(of: requestedNoteTripID) { _, _ in noteSelection.reset(defaultNoteTripID) }
            .task(id: current.id) { await store.refreshSelectedMarker(current.id) }
            .modifier(MarkerDetailPresentation(edgeAttached: edgeAttached, embedded: embedded, onClose: onClose, confirmationHeight: confirmationHeight))
    }
    private var compactContent: some View {
                    Button(action: onExpand) {
                        HStack(spacing: 11) {
                            PlaceIconView(emoji: current.icon.emoji, size: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(current.title).font(.body.weight(.semibold)).lineLimit(1)
                                if let address = current.content.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
                                    Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.up").font(.subheadline).foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                        }.padding(.horizontal, 20).frame(height: 66)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.primary)
                        .accessibilityLabel("展开地点详情").accessibilityIdentifier("marker-compact-expand")
    }

    private var detailPage: some View {
            ZStack(alignment: .top) {
                detailScroll
                    .opacity(deleting || removingFromDay ? 0 : 1)
                    .allowsHitTesting(!deleting && !removingFromDay)
                    .accessibilityHidden(deleting || removingFromDay)
                if deleting || removingFromDay { inlineDeletion }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: deleting || removingFromDay)
            .toolbar(.hidden, for: .navigationBar)

            .sheet(isPresented: $editing) {
                MarkerScopeEditorView(store: store, marker: current, defaultTripID: contextTripID)
            }

    }

    private var inlineDeletion: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 30, height: 30)
                    .background(Color.red.opacity(0.10), in: Circle())
                Text("移除行程").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            Text(removingFromDay ? "从今日行程移除" : "删除地点").font(.title3.weight(.semibold))
            Text(removingFromDay ? "仅从当前日期和当天所有路线中移除，地点收藏及其他日期的安排会保留。" : "删除收藏、全部旅行笔记（\(store.trips.reduce(0) { $0 + $1.notes.filter { $0.markerId == current.id }.count })份），并从所有每日行程和路线中移除这个地点。")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button {
                    deleting = false; removingFromDay = false
                    deletionTarget = nil; removalTarget = nil
                } label: {
                    Text("取消").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.primary)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("cancel-delete-marker")
                Button(role: .destructive) {
                    let accepted: Bool
                    if removingFromDay, let target = removalTarget {
                        accepted = store.removeDayPlacesInBackground([target.markerID], from: target.day)
                    } else if let target = deletionTarget {
                        accepted = store.deleteMarker(target)
                    } else { accepted = false }
                    if accepted { onClose() }
                } label: {
                    Text(removingFromDay ? "移除" : "删除地点").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white).background(Color.red, in: Capsule())
                }.buttonStyle(.plain).disabled(store.saving)
                    .accessibilityIdentifier("confirm-delete-marker")
            }
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { confirmationHeight = proxy.size.height; onConfirmationHeight(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, height in confirmationHeight = height; onConfirmationHeight(height) }
        })
        .background(Color(uiColor: .systemBackground))
        .transition(.opacity)
    }

    private var coverPhotoURL: URL? {
        PlaceImage.image(marker: current, trips: store.trips, tripID: contextTripID).flatMap(imageURL)
    }

    private func membershipTint(_ membership: MarkerTripMembership) -> Color {
        let sortedDays = membership.trip.days.sorted { $0.date < $1.date }
        if let idx = sortedDays.firstIndex(where: { $0.markerIds.contains(current.id) || $0.chains.contains { $0.contains(current.id) } }) {
            return Theme.color(sortedDays[idx].colorIndex ?? idx)
        }
        return Theme.color(0)
    }

    private var detailScroll: some View {
            ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // 顶栏：左侧类别胶囊，右侧 ··· 与 ✕
                    HStack(alignment: .center, spacing: 8) {
                        HStack(spacing: 5) {
                            PlaceIconView(emoji: current.icon.emoji, size: 15)
                            Text(current.icon.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())

                        Spacer(minLength: 8)

                        Menu {
                            if searchPlace == nil, let day = targetDay, day.markerIds.contains(current.id) {
                                Button {
                                    removalTarget = (day, current.id); removingFromDay = true
                                } label: {
                                    Label("从今日移除", systemImage: "calendar.badge.minus")
                                }
                                .disabled(store.saving)
                            }
                            if searchPlace == nil, let day = targetDay, day.chains.contains(where: { $0.contains(current.id) }) {
                                ForEach(Array(day.chains.enumerated()), id: \.offset) { index, chain in
                                    Button {
                                        guard chain.last != current.id else { return }
                                        var updated = day
                                        var orders = day.chains
                                        orders[index].append(current.id)
                                        updated.setRouteOrders(orders)
                                        if store.saveDayInBackground(updated) { onClose() }
                                    } label: {
                                        Label("再次附加到路线 \(index + 1)", systemImage: "plus")
                                    }
                                    .disabled(!store.canEditItinerary || chain.last == current.id)
                                }
                            }
                            Divider()
                            Button(role: .destructive) {
                                deletionTarget = current; deleting = true
                            } label: {
                                Label("删除地点", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 34, height: 34)
                                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("更多操作")
                        .accessibilityIdentifier("marker-delete")

                        Button { onClose() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, height: 34)
                                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭地点详情")
                        .accessibilityIdentifier(embedded ? "search-detail-back" : "close-marker-detail")
                    }
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                    // 标题与地址
                    Text(current.title)
                        .font(.system(size: usesInlineActions ? 21 : 25, weight: .bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let address = current.content.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
                        Text(address)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 5)
                    }

                    // 所属行程胶囊 + 加入今日
                    let canAddSearch = searchPlace != nil && !store.isPlaceAdded(searchPlace!)
                    let canAddToday = searchPlace == nil && targetDay != nil && !(targetDay?.markerIds.contains(current.id) ?? true)
                    if !memberships.isEmpty || canAddSearch || canAddToday {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(memberships) { membership in
                                    let tint = membershipTint(membership)
                                    let selected = contextTripID == membership.id
                                    Button {
                                        noteSelection.select(membership.id)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle().fill(tint).frame(width: 6, height: 6)
                                            Text("\(membership.trip.name) · \(membership.label)")
                                                .font(.caption.weight(.semibold))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(selected ? tint : Color(uiColor: .secondaryLabel))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(selected ? tint.opacity(0.13) : Color(uiColor: .secondarySystemBackground), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                                if let searchPlace, !store.isPlaceAdded(searchPlace) {
                                    Button { store.prepareSearchPlaceAddition(searchPlace) } label: {
                                        Label(targetDay.map(addDayLabel) ?? (store.addPlaceTripID != nil ? "加入旅行" : "保存地点"), systemImage: "plus")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(store.saving)
                                    .accessibilityIdentifier("search-detail-add")
                                } else if searchPlace == nil, let day = targetDay, !day.markerIds.contains(current.id) {
                                    Button {
                                        if store.addMarkerInBackground(current, to: day) { onClose() }
                                    } label: {
                                        Label("加入今日", systemImage: "plus")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(store.saving)
                                    .accessibilityIdentifier("add-marker-to-current-day")
                                    .accessibilityLabel(addDayLabel(day))
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .padding(.top, usesInlineActions ? 12 : 14)
                    }

                    // iPad 端内联紧凑操作条（紧跟头部，避免大段留白）
                    if usesInlineActions {
                        inlineActionRow
                            .padding(.top, 14)
                    }

                    // 融合当日站点安排（时间 / 停留时长 / 站点备注），同窗直接查看与编辑
                    dayScheduleSection

                    // 可选 16:9 大圆角封面图（无图时完全省略，零占位）
                    if let url = coverPhotoURL {
                        MarkerCoverBanner {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                                else { Color(uiColor: .secondarySystemBackground) }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .onTapGesture { previewImage = NoteImageSelection(url: url) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("预览地点封面")
                        .accessibilityIdentifier("marker-detail-cover")
                        .padding(.top, 16)
                    }

                    // 富文本笔记区（无笔记时不创建区域）
                    unifiedNoteSection
                }
                .padding(.horizontal, usesInlineActions ? 18 : 20)
                .padding(.bottom, usesInlineActions ? 18 : 24)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    measuredContentHeight = height
                    onContentHeight(height)
                }
            }
            .id(current.id)
            .transition(reduceMotion ? .identity : .opacity)
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: current.id)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !usesInlineActions {
                    bottomActionDock
                }
            }
            .accessibilityIdentifier("marker-detail-content")
            .ignoresSafeArea(.container, edges: usesInlineActions ? [] : .top)
    }

    private var inlineActionRow: some View {
        HStack(spacing: 8) {
            Button(action: navigate) {
                Label("导航", systemImage: "location.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(Color(uiColor: .label), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!current.coordinates.isValid)
            .opacity(current.coordinates.isValid ? 1 : 0.35)
            .accessibilityIdentifier("marker-navigate")

            Button { editing = true } label: {
                Label("编辑", systemImage: "square.and.pencil")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 38)
                    .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑地点")
            .accessibilityIdentifier("edit-marker-detail")
        }
    }

    @ViewBuilder private var dayScheduleSection: some View {
        let matches = dayStopMatches
        if let active = activeDayStop, let day = targetDay {
            let stop = active.stop
            let hasSchedule = stop.startTime != nil || stop.durationMinutes != nil || stop.isHighlight == true || !(stop.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if hasSchedule || store.canEditItinerary {
                VStack(alignment: .leading, spacing: 10) {
                    if matches.count > 1 {
                        ScrollView(.horizontal) {
                            HStack(spacing: 6) {
                                ForEach(Array(matches.enumerated()), id: \.element.id) { idx, match in
                                    let isCurrent = match.id == active.id
                                    Button {
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                            activeStopID = match.id
                                            editingStopSchedule = false
                                            stopScheduleError = nil
                                        }
                                    } label: {
                                        Text(match.stop.startTime.map { "第 \(idx + 1) 次 · \($0)" } ?? "第 \(idx + 1) 次")
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(isCurrent ? activeDayTint : Color(uiColor: .secondaryLabel))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(isCurrent ? activeDayTint.opacity(0.13) : Color(uiColor: .secondarySystemBackground), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }

                    if editingStopSchedule {
                        inlineStopScheduleEditor(day: day, match: active)
                    } else if hasSchedule {
                        Button {
                            guard store.canEditItinerary else { return }
                            beginInlineStopScheduleEdit(stop)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(activeDayTint)
                                    if let start = stop.startTime {
                                        Text(start)
                                            .font(.subheadline.weight(.bold))
                                            .monospacedDigit()
                                            .foregroundStyle(.primary)
                                    }
                                    if let mins = stop.durationMinutes {
                                        if stop.startTime != nil {
                                            Text("·").font(.caption).foregroundStyle(.tertiary)
                                        }
                                        Text(RouteScheduleText.duration(mins))
                                            .font(.caption.weight(.medium))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                    if stop.startTime == nil && stop.durationMinutes == nil {
                                        Text("当日备注")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    if stop.isHighlight == true {
                                        Text("重点")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(activeDayTint)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(activeDayTint.opacity(0.12), in: Capsule())
                                    }
                                    Spacer(minLength: 4)
                                    if store.canEditItinerary {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                if let note = stop.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                                    Text(LinkedNoteText.attributed(note))
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .tint(.blue)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("marker-day-schedule-card")
                    } else if store.canEditItinerary {
                        Button {
                            beginInlineStopScheduleEdit(stop)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "clock.badge.plus")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(activeDayTint)
                                Text("添加当日时间与备注")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 13)
                            .frame(minHeight: 40)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("marker-day-schedule-add")
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    private func inlineStopScheduleEditor(day: TripDay, match: DayStopMatch) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("游览时间")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if stopTimeEnabled {
                    DatePicker("时间", selection: $stopTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                    Button {
                        stopTimeEnabled = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除时间")
                } else {
                    Button {
                        stopTimeEnabled = true
                    } label: {
                        Text("设置时间")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(uiColor: .systemBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().opacity(0.5)

            HStack(spacing: 8) {
                Text("游玩时长")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    ForEach([30, 60, 120], id: \.self) { preset in
                        let active = stopDurationDraft == "\(preset)"
                        Button {
                            stopDurationDraft = active ? "" : "\(preset)"
                        } label: {
                            Text(preset < 60 ? "\(preset)分" : "\(preset / 60)小时")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(active ? Color(uiColor: .systemBackground) : Color(uiColor: .secondaryLabel))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(active ? Color(uiColor: .label) : Color(uiColor: .systemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                TextField("分钟", text: $stopDurationDraft)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.caption.monospacedDigit())
                    .frame(width: 44)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Divider().opacity(0.5)

            TextField("入口、预约或其他当日提醒", text: $stopNoteDraft, axis: .vertical)
                .font(.subheadline)
                .lineLimit(2...5)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityIdentifier("marker-inline-stop-note")

            if let stopScheduleError {
                Text(stopScheduleError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 8) {
                Toggle(isOn: $stopHighlightDraft) {
                    Text("重点")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.button)
                .tint(activeDayTint)
                .controlSize(.small)

                Spacer(minLength: 4)

                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                        editingStopSchedule = false
                        stopScheduleError = nil
                    }
                } label: {
                    Text("取消")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(Color(uiColor: .systemBackground), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(stopScheduleSaving)

                Button {
                    saveInlineStopSchedule(day: day, match: match)
                } label: {
                    Text(stopScheduleSaving ? "保存中…" : "保存")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 32)
                        .background(Color(uiColor: .label), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(stopScheduleSaving || store.saving)
                .accessibilityIdentifier("marker-inline-stop-save")
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(stopScheduleSaving)
    }

    private func beginInlineStopScheduleEdit(_ stop: ChainStop) {
        stopTimeEnabled = stop.startTime != nil
        if let start = stop.startTime {
            let parts = start.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 {
                stopTime = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now) ?? .now
            }
        }
        stopDurationDraft = stop.durationMinutes.map(String.init) ?? ""
        stopNoteDraft = stop.note ?? ""
        stopHighlightDraft = stop.isHighlight == true
        stopScheduleError = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            editingStopSchedule = true
        }
    }

    private func saveInlineStopSchedule(day: TripDay, match: DayStopMatch) {
        let cleanedDuration = stopDurationDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanedDuration.isEmpty || (Int(cleanedDuration).map { $0 >= 0 } == true) else {
            stopScheduleError = "请填写有效的整数分钟数"
            return
        }
        guard stopNoteDraft.count <= 4000 else {
            stopScheduleError = "备注最多 4000 字"
            return
        }
        let components = Calendar.current.dateComponents([.hour, .minute], from: stopTime)
        let clock = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
        let trimmedNote = stopNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let null = NSNull()
        let fields: [String: Any] = [
            "stopId": match.stop.id,
            "isHighlight": stopHighlightDraft,
            "startTime": stopTimeEnabled ? clock as Any : null,
            "durationMinutes": Int(cleanedDuration).map { $0 as Any } ?? null,
            "note": trimmedNote.isEmpty ? null : trimmedNote as Any
        ]
        let request = RouteScheduleRequest(day: day, route: match.route, position: match.position, isTransport: false,
                                           fromTitle: current.title, toTitle: nil)
        stopScheduleSaving = true
        stopScheduleError = nil
        Task {
            let ok = await store.saveRouteSchedule(request, patch: ["stops": [fields]])
            stopScheduleSaving = false
            if ok {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    editingStopSchedule = false
                }
            } else {
                stopScheduleError = store.errorMessage ?? "保存失败，请重试"
            }
        }
    }

    @ViewBuilder private var unifiedNoteSection: some View {
        let activeTrip = contextTripID.flatMap { id in store.trips.first { $0.id == id } }
        let tripNote = activeTrip?.note(for: current.id)
        let hasTripTitle = !(tripNote?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasTripBody = NoteContent.hasContent(tripNote?.content ?? "")
        let hasTripNote = hasTripTitle || hasTripBody

        if hasTripNote {
            VStack(alignment: .leading, spacing: 12) {
                Divider().opacity(0.55).padding(.top, 18)
                Text("行程笔记")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    if let title = tripNote?.title.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                        Text(title).font(.headline).foregroundStyle(.primary)
                    }
                    if let content = tripNote?.content, NoteContent.hasContent(content) {
                        HTMLReader(html: content, contentHeight: $noteHeight, onImage: { previewImage = NoteImageSelection(url: $0) })
                            .frame(height: noteHeight)
                    }
                }
                .accessibilityIdentifier("trip-note-reading")
            }
        }
    }

    private var bottomActionDock: some View {
        HStack(spacing: 10) {
            Button(action: navigate) {
                Label("导航", systemImage: "location.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color(uiColor: .label), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!current.coordinates.isValid)
            .opacity(current.coordinates.isValid ? 1 : 0.35)
            .accessibilityIdentifier("marker-navigate")

            Button { editing = true } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑地点")
            .accessibilityIdentifier("edit-marker-detail")
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background {
            LinearGradient(
                stops: [
                    .init(color: Color(uiColor: .systemBackground).opacity(0), location: 0),
                    .init(color: Color(uiColor: .systemBackground), location: 0.32),
                    .init(color: Color(uiColor: .systemBackground), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    private var markerActionLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
    }

    private var actionBar: some View {

                VStack(alignment: .leading, spacing: 10) {
                    if let searchPlace, !store.isPlaceAdded(searchPlace) {
                        markerActionLayout {
                            Button { store.prepareSearchPlaceAddition(searchPlace) } label: {
                                Label(targetDay.map(addDayLabel) ?? (store.addPlaceTripID != nil ? "加入旅行" : "保存地点"), systemImage: "plus")
                            }.disabled(store.saving).accessibilityIdentifier("search-detail-add")
                        }
                    } else if searchPlace == nil, let day = targetDay, !day.markerIds.contains(current.id) {
                        markerActionLayout {
                            Button {
                                if store.addMarkerInBackground(current, to: day) { onClose() }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "calendar.badge.plus")
                                        .font(.title3.weight(.medium))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(addDayLabel(day).components(separatedBy: " · ").first ?? "加入行程")
                                            .font(.body.weight(.semibold))
                                        Text(day.date.replacingOccurrences(of: "-", with: "/"))
                                            .font(.caption).opacity(0.85)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "plus").font(.body.weight(.semibold))
                                }
                                .padding(.horizontal, 16).padding(.vertical, 12)
                                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                                .foregroundStyle(Color(uiColor: .systemBackground))
                                .background(Color(uiColor: .label), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                                .disabled(store.saving).accessibilityIdentifier("add-marker-to-current-day")
                                .accessibilityLabel(addDayLabel(day))
                        }
                    }
                    if searchPlace == nil, let day = targetDay, day.chains.contains(where: { $0.contains(current.id) }) {
                        ForEach(Array(day.chains.enumerated()), id: \.offset) { index, chain in
                            Button {
                                guard chain.last != current.id else { return }
                                var updated = day
                                var orders = day.chains
                                orders[index].append(current.id)
                                updated.setRouteOrders(orders)
                                if store.saveDayInBackground(updated) { onClose() }
                            } label: {
                                Label("再次附加到路线 \(index + 1) 中", systemImage: "plus")
                                    .font(.footnote.weight(.medium)).foregroundStyle(Color(uiColor: .systemBackground))
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(Color(uiColor: .label), in: Capsule())
                                    .contentShape(Capsule())
                            }.disabled(!store.canEditItinerary || chain.last == current.id)
                                .accessibilityIdentifier("append-repeat-visit-\(index)")
                        }
                    }
                    markerActionLayout {
                        Button(action: navigate) {
                            Label("导航", systemImage: "location")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 42)
                                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .accessibilityIdentifier("marker-navigate").disabled(!current.coordinates.isValid)
                        if let day = targetDay, day.markerIds.contains(current.id) {
                            Button {
                                removalTarget = (day, current.id); removingFromDay = true
                            } label: {
                                Label("从今日移除", systemImage: "calendar.badge.minus")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 42)
                                    .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .disabled(store.saving).accessibilityIdentifier("remove-marker-from-current-day")
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Button(role: .destructive) { deletionTarget = current; deleting = true } label: {
                            Label("删除", systemImage: "trash")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 42)
                                .background(Color.red.opacity(0.08), in: Capsule())
                                .contentShape(Capsule())
                        }.accessibilityLabel("删除地点").accessibilityIdentifier("marker-delete")
                    }
                }.buttonStyle(.plain).font(.subheadline)
                    .padding(.top, 4).padding(.bottom, 6)
                }

    private func addDayLabel(_ day: TripDay) -> String {
        let days = store.trips.first(where: { $0.id == day.tripId })?.days.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        } ?? []
        let number = (days.firstIndex(where: { $0.id == day.id }) ?? 0) + 1
        return "加入第\(number)天 · " + day.date.replacingOccurrences(of: "-", with: "/")
    }

    private func navigate() {
        if store.settings.navigationMapApp == .amap, let url = MarkerPresentation.amapNavigationURL(for: current) {
            UIApplication.shared.open(url, options: [:]) { opened in
                Task { @MainActor in navigationUnavailable = !opened }
            }
        } else if store.settings.navigationMapApp == .google, let url = MarkerPresentation.googleNavigationURL(for: current) {
            UIApplication.shared.open(url)
        } else {
            Task { await MarkerPresentation.openAppleMaps(for: current, selectedItem: store.appleMapItem(for: current)) }
        }
    }

}
func imageURL(_ raw: String) -> URL? {
    guard var parts = URLComponents(string: raw), parts.scheme == "https" || parts.scheme == "http" else { return nil }
    if parts.host?.contains("myqcloud.com") == true && parts.query == nil { parts.percentEncodedQuery = "imageMogr2/thumbnail/1200x/quality/80" }
    return parts.url
}
struct MarkerEditorView: View {
    @ObservedObject var store: AppStore
    let initial: MarkerDraft
    var onSaved: () -> Void = {}
    var embedded = false
    var onClosed: () -> Void = {}
    var scopeManaged = false
    var onDraftChange: (MarkerDraft) -> Void = { _ in }
    var onBusyChange: (Bool) -> Void = { _ in }
    @State private var editorClient: APIClient
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MarkerDraft
    @StateObject private var rich = RichEditorController()
    @State private var photo: PhotosPickerItem?
    @State private var uploading = false
    @State private var uploadedPreview: UIImage?
    @State private var localError: String?
    @State private var noteEditorPresented = false
    @State private var confirmDiscard = false
    @State private var iconPickerVisible = false
    @FocusState private var fieldsFocused: Bool
    init(store: AppStore, initial: MarkerDraft, embedded: Bool = false, onSaved: @escaping () -> Void = {}, onClosed: @escaping () -> Void = {}, scopeManaged: Bool = false, onDraftChange: @escaping (MarkerDraft) -> Void = { _ in }, onBusyChange: @escaping (Bool) -> Void = { _ in }) {
        self.store = store; self.initial = initial; self.embedded = embedded; self.onSaved = onSaved; self.onClosed = onClosed
        self.scopeManaged = scopeManaged; self.onDraftChange = onDraftChange; self.onBusyChange = onBusyChange
        _editorClient = State(initialValue: store.api)
        var frozen = initial
        if initial.marker == nil, frozen.noteTripID == nil { frozen.noteTripID = store.addPlaceDay?.tripId ?? store.addPlaceTripID ?? store.day?.tripId }
        if frozen.noteScope == nil { frozen.noteScope = MarkerRepository.scope(store.api) }
        _draft = State(initialValue: frozen)
    }
    private var editorFields: some View {
        Group {
            HStack(spacing: 12) {
                Button { fieldsFocused = false; iconPickerVisible = true } label: {
                    HStack(spacing: 4) {
                        PlaceIconView(emoji: draft.icon.emoji, size: 26)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: 56, minHeight: 44)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(.plain).accessibilityLabel("地点类型：\(draft.icon.label)")
                    .accessibilityIdentifier("marker-icon-picker")
                    .popover(isPresented: $iconPickerVisible, arrowEdge: .top) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
                            ForEach(MarkerIcon.allCases) { icon in
                                Button {
                                    draft.icon = icon; iconPickerVisible = false
                                    if store.draft?.id == initial.id { store.draft?.icon = icon }
                                } label: {
                                    VStack(spacing: 8) {
                                        PlaceIconView(emoji: icon.emoji, size: 26)
                                        Text(icon.label).font(.caption2)
                                    }.foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 64)
                                        .background(draft.icon == icon ? Color(uiColor: .quaternarySystemFill) : .clear,
                                            in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain).accessibilityIdentifier("marker-icon-option-\(icon.rawValue)")
                                    .accessibilityAddTraits(draft.icon == icon ? .isSelected : [])
                            }
                        }.padding(12).frame(width: 320)
                            .presentationBackground(Color(uiColor: .systemBackground))
                            .presentationCompactAdaptation(.popover)
                    }
                TextField("地点名称", text: $draft.title).font(.system(size: 20, weight: .medium))
                    .focused($fieldsFocused).submitLabel(.done).onSubmit { fieldsFocused = false }
                    .accessibilityIdentifier("marker-name-field")
            }.transaction { $0.animation = nil }
            if store.draft?.id == initial.id && store.draft?.resolvingPlace == true {
                HStack { ProgressView(); Text("获取地点信息…").foregroundStyle(.secondary) }
            }
            if store.draft?.id == initial.id && store.draft?.placeLookupFailed == true {
                Text("未获取到地点信息，可手动填写。").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private var locationFields: some View {
        Text(draft.address).font(.body).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var coverPicker: some View {
        PhotosPicker(selection: $photo, matching: .images) {
            MarkerCoverBanner {
                if uploading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在保存照片").font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                } else if let uploadedPreview {
                    Image(uiImage: uploadedPreview).resizable().scaledToFill()
                } else if let url = imageURL(draft.headerImage) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { coverPlaceholder(replacing: true) }
                    }
                } else {
                    coverPlaceholder(replacing: false)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .disabled(uploading || store.saving)
            .accessibilityLabel(draft.headerImage.isEmpty && uploadedPreview == nil ? "上传封面图" : "重新上传封面图")
            .accessibilityIdentifier("marker-cover-upload")
    }
    private func coverPlaceholder(replacing: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color(uiColor: .secondaryLabel).opacity(0.7))
            VStack(spacing: 5) {
                Text(replacing ? "更换封面照片" : "选一张封面照片")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                Text("从相册中选择").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
    }
    var body: some View {
        Group {
            if embedded { editorContent }
            else { NavigationStack { editorContent }.modifier(IPadMarkerDialogPresentation(allowsBackgroundInteraction: initial.marker == nil)) }
        }.tint(Color(uiColor: .label))
    }
    private var editorContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("地点名称").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 10) { editorFields }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                }
                if !draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("位置").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                        locationFields
                            .padding(.horizontal, 16).padding(.vertical, 14)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                                    .allowsHitTesting(false)
                            }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("封面").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                    coverPicker
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                                .allowsHitTesting(false)
                        }
                }
                if draft.noteTripID != nil {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本次旅行正文")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).accessibilityAddTraits(.isHeader)
                        Button { fieldsFocused = false; noteEditorPresented = true } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(NoteContent.hasContent(draft.html) ? "编辑笔记" : "编写笔记")
                                        .font(.body.weight(.medium))
                                    Text(NoteContent.hasContent(draft.html) ? "继续整理这个地点的记录" : "记录预约、攻略和旅行见闻")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 14)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                                    .allowsHitTesting(false)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .foregroundStyle(.primary)
                        }.buttonStyle(.plain).accessibilityIdentifier("marker-note-editor")
                    }
                }
                if let localError { Text(localError).foregroundStyle(.red).font(.footnote).padding(.horizontal, 6) }
            }.padding(.horizontal, 16).padding(.vertical, 20)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("marker-editor-scroll")
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            JourneyEditorSubmit(title: initial.marker == nil ? "添加地点" : "保存地点",
                enabled: !store.saving && !uploading && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                identifier: "save-marker-editor", background: Color(uiColor: .systemBackground), action: save)
        }
        .navigationTitle(initial.marker == nil ? "添加地点" : "编辑地点").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !scopeManaged { ToolbarItem(placement: .cancellationAction) {
                Button {
                    if embedded && hasChanges { confirmDiscard = true }
                    else { closeEditor() }
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .regular))
                        .foregroundStyle(Color(uiColor: .label))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .disabled(store.saving || uploading).accessibilityLabel("取消")
                    .accessibilityIdentifier("cancel-marker-editor")
            }.journeyBareBackground }
        }
        .fullScreenCover(isPresented: $noteEditorPresented) {
            NoteComposerPreview(placeName: draft.title, address: draft.address,
                initialHTML: draft.html, preview: false,
                uploadPhoto: { data in
                    let client = scopeManaged ? editorClient : store.api
                    guard !scopeManaged || MarkerRepository.scope(client) == MarkerRepository.scope(store.api) else { throw CancellationError() }
                    return try await client.uploadImage(data)
                },
                onSave: { html in draft.html = html })
        }
        .navigationBarBackButtonHidden(embedded)
        .appAlert(isPresented: $confirmDiscard, title: "放弃这次修改？", symbol: "square.and.pencil", message: "尚未保存的内容将被丢弃。已保存的地点和行程不会改变。", actions: [
            AppAlertAction(title: "继续编辑") { confirmDiscard = false },
            AppAlertAction(title: "放弃修改", destructive: true) { confirmDiscard = false; closeEditor() }
        ])
        .onChange(of: draft) { _, value in if scopeManaged { onDraftChange(value) } }
        .onChange(of: uploading) { _, value in if scopeManaged { onBusyChange(value) } }
        .onDisappear {
            if scopeManaged { onDraftChange(draft) }
            if !scopeManaged, embedded, store.draft?.id == initial.id {
                draft.html = rich.exportHTML(original: draft.html)
                store.draft = draft
            }
        }
        .onAppear {
            if let latest = store.draft, latest.id == initial.id {
                if draft.title.isEmpty { draft.title = latest.title }
                if draft.address.isEmpty { draft.address = latest.address }
            }
        }
        .onChange(of: store.draft?.coordinates) { _, coordinate in
            guard let latest = store.draft, latest.id == initial.id, let coordinate,
                  coordinate != draft.coordinates else { return }
            draft.coordinates = coordinate
            draft.title = latest.title
            draft.address = latest.address
        }
        .onChange(of: store.draft?.title) { _, value in
            guard store.draft?.id == initial.id, draft.title.isEmpty, let value else { return }
            draft.title = value
        }
        .onChange(of: store.draft?.address) { _, value in
            guard store.draft?.id == initial.id, draft.address.isEmpty, let value else { return }
            draft.address = value
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                uploading = true; localError = nil; defer { uploading = false; photo = nil }
                do {
                    guard let bytes = try await item.loadTransferable(type: Data.self) else { throw AppError.message("无法读取图片") }
                    let data = try await Task.detached(priority: .userInitiated) {
                        try MarkerImageCompression.jpeg(from: bytes)
                    }.value
                    if store.demo {
                        uploadedPreview = UIImage(data: data)
                    } else {
                        let client = scopeManaged ? editorClient : store.api
                        guard !scopeManaged || MarkerRepository.scope(client) == MarkerRepository.scope(store.api) else { throw CancellationError() }
                        let url = try await client.uploadImage(data)
                        guard !scopeManaged || MarkerRepository.scope(client) == MarkerRepository.scope(store.api) else { throw CancellationError() }
                        draft.headerImage = url
                        uploadedPreview = UIImage(data: data)
                    }
                } catch { localError = error.localizedDescription }
            }
        }.interactiveDismissDisabled(scopeManaged || store.saving || uploading)
    }
    private func save() {
        fieldsFocused = false
        draft.html = rich.exportHTML(original: draft.html)
        if scopeManaged {
            if store.saveMarkerInBackground(draft, using: editorClient) { onSaved() }
            else { localError = store.errorMessage }
        } else if embedded, let place = store.searchResults.first(where: { $0.id == store.editingSearchPlaceID }) {
            if store.addSearchPlaceInBackground(place, edited: draft) { onSaved(); closeEditor(restoringMap: false) }
            else { localError = store.addPlaceError ?? store.errorMessage }
        } else if store.saveMarkerInBackground(draft) { onSaved(); if embedded { closeEditor(restoringMap: false) } else { dismiss() } }
        else { localError = store.errorMessage }
    }
    private var hasChanges: Bool {
        draft.title != initial.title || draft.icon != initial.icon || draft.headerImage != initial.headerImage || draft.html != initial.html
            || rich.changed || draft.coordinates != initial.coordinates
    }
    private func closeEditor(restoringMap: Bool = true) {
        if scopeManaged { onClosed() }
        else if embedded { store.closeSearchDraft(restoringMap: restoringMap); onClosed() }
        else { dismiss() }
    }
}

struct IPadMarkerDialogPresentation: ViewModifier {
    var allowsBackgroundInteraction = false
    @ViewBuilder func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            if #available(iOS 18.0, *) {
                content.presentationSizing(.form)
                    .presentationDragIndicator(.hidden)
                    .presentationBackgroundInteraction(allowsBackgroundInteraction ? .enabled : .disabled)
                    .interactiveDismissDisabled()
            } else {
                // Without detents, iOS 17 uses its centered iPad form presentation.
                content.presentationDragIndicator(.hidden)
                    .presentationBackgroundInteraction(allowsBackgroundInteraction ? .enabled : .disabled)
                    .interactiveDismissDisabled()
            }
        } else {
            content
        }
    }
}

private struct MarkerDetailPresentation: ViewModifier {
    let edgeAttached: Bool
    var embedded = false
    let onClose: () -> Void
    var confirmationHeight: CGFloat? = nil
    @ViewBuilder func body(content: Content) -> some View {
        if embedded { content.background(Color(uiColor: .systemBackground)) }
        else if UIDevice.current.userInterfaceIdiom == .pad {
            content.modifier(IPadMarkerDialogPresentation(allowsBackgroundInteraction: true))
        } else if edgeAttached { content.background(Color(uiColor: .systemBackground)) }
        else {
            content
                .presentationDetents(confirmationHeight.map { [.height($0)] } ?? [.large])
                .animation(.easeInOut(duration: 0.22), value: confirmationHeight)
                .presentationBackground(Color(uiColor: .systemBackground))
                .presentationDragIndicator(.visible)
        }
    }
}

/// The cover always fills the available width; source images are cropped, never stretched.
struct MarkerCoverBanner<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    content().frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }
            }
            .frame(maxWidth: .infinity)
            .clipped()
    }
}

/// Native note composer. Sample content is only enabled by the debug preview entry.
struct NoteComposerPreview: View {
    let placeName: String
    let address: String
    var initialHTML = ""
    var preview = true
    var uploadPhoto: ((Data) async throws -> String)?
    var onSave: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var editor = RichEditorController()
    @State private var selection: [PhotosPickerItem] = []
    @State private var photos: [UIImage] = []
    @State private var photoURLs: [String] = []
    @State private var loadingPhotos = false
    @State private var discard = false
    @State private var photoError: String?
    private let sampleHTML = "<p><b>武康路散步记录</b></p><p>午后漫步武康路，在街角喝一杯咖啡。</p><p>• 上午光线柔和，适合拍照<br>• 附近的小店值得慢慢逛</p><p>下次再留一个不赶时间的下午。</p>"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                RichEditor(controller: editor, initialHTML: preview ? sampleHTML : initialHTML)
                    .accessibilityIdentifier("note-composer-text")
                    .padding(.horizontal, 14)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(photos.enumerated()), id: \.offset) { index, image in
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 92, height: 92).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        photos.remove(at: index)
                                        if photoURLs.indices.contains(index) { photoURLs.remove(at: index) }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.55))
                                            .frame(width: 32, height: 32)
                                    }.accessibilityLabel("移除第\(index + 1)张图片")
                                }
                        }
                        PhotosPicker(selection: $selection, maxSelectionCount: max(1, 9 - photos.count), matching: .images) {
                            Image(systemName: "plus").font(.system(size: 28, weight: .light))
                                .foregroundStyle(.secondary).frame(width: 92, height: 92)
                                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))

                        }.disabled(photos.count >= 9 || loadingPhotos).accessibilityLabel("添加图片，可多选")
                    }.padding(.horizontal, 16).padding(.vertical, 12)
                }.scrollIndicators(.hidden)
                if let photoError { Text(photoError).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16) }
                HStack {
                    Label {
                        Text(placeName)
                    } icon: {
                        NoteLocationPin().fill(style: FillStyle(eoFill: true))
                            .frame(width: 14, height: 19)
                    }
                        .font(.subheadline).foregroundStyle(.secondary)
                        .padding(.vertical, 7)
                        .accessibilityLabel("当前地点：\(placeName)，\(address)")
                    Spacer()
                }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
            }
            .background(Color(uiColor: .systemBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 0) {
                        formatButton("粗体", symbol: "bold") { editor.toggleBold() }
                        formatButton("斜体", symbol: "italic") { editor.toggleItalic() }
                        Menu {
                            Button("标题", systemImage: "textformat.size.larger") { editor.setHeading(true) }
                            Button("正文", systemImage: "textformat") { editor.setHeading(false) }
                        } label: { Image(systemName: "textformat.size").frame(maxWidth: .infinity, minHeight: 48) }
                            .accessibilityLabel("标题与正文")
                        formatButton("下划线", symbol: "underline") { editor.toggleUnderline() }
                        formatButton("项目列表", symbol: "list.bullet") { editor.insertBullet() }
                        formatButton("编号列表", symbol: "list.number") { editor.insertNumberedItem() }
                    }.font(.system(size: 20)).tint(Color(uiColor: .label)).buttonStyle(.plain)
                        .padding(.horizontal, 8)
                }.background(Color(uiColor: .systemBackground))
            }
            .navigationTitle("编写笔记").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { if editor.changed || !photos.isEmpty { discard = true } else { dismiss() } } label: {
                        Image(systemName: "xmark").font(.system(size: 18, weight: .regular))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color(uiColor: .label))
                        .disabled(loadingPhotos).accessibilityLabel("退出笔记编辑")
                }.journeyBareBackground
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        var html = editor.exportHTML(original: preview ? sampleHTML : initialHTML)
                        let images = photoURLs.map { "<p><img src=\"\($0.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;"))\" /></p>" }.joined()
                        if let end = html.range(of: "</body>", options: .caseInsensitive) {
                            html.insert(contentsOf: images, at: end.lowerBound)
                        } else { html += images }
                        onSave?(html)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark").font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Color(uiColor: .label))
                        .disabled(loadingPhotos).accessibilityLabel("保存笔记")
                }.journeyBareBackground
            }
            .interactiveDismissDisabled(loadingPhotos)
            .appAlert(isPresented: $discard, title: "放弃这次修改？", symbol: "square.and.pencil", message: "尚未保存的笔记将被丢弃。已保存的内容不会改变。", actions: [
                AppAlertAction(title: "继续编辑") { discard = false },
                AppAlertAction(title: "放弃修改", destructive: true) { discard = false; dismiss() }
            ])
            .task {
                if preview { photos = [samplePhoto(alternate: false), samplePhoto(alternate: true)] }
                try? await Task.sleep(for: .milliseconds(400))
                editor.textView?.becomeFirstResponder()
            }
            .onChange(of: selection) { _, items in
                Task {
                    guard !items.isEmpty, !loadingPhotos else { return }
                    loadingPhotos = true
                    defer { loadingPhotos = false; selection = [] }
                    photoError = nil
                    for item in items {
                        do {
                            if let data = try await item.loadTransferable(type: Data.self) {
                                let compressed = try await Task.detached(priority: .userInitiated) {
                                    try MarkerImageCompression.jpeg(from: data)
                                }.value
                                if let image = UIImage(data: compressed), photos.count < 9 {
                                    if !preview, let uploadPhoto {
                                        let url = try await uploadPhoto(compressed)
                                        photoURLs.append(url)
                                    }
                                    photos.append(image)
                                }
                            }
                        } catch { photoError = "部分图片未能添加：\(error.localizedDescription)" }
                    }
                    selection = []
                }
            }
        }
    }
    private func formatButton(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 48) }
            .accessibilityLabel(label)
    }
    private func samplePhoto(alternate: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240)).image { context in
            let cg = context.cgContext
            UIColor(red: 0.80, green: 0.88, blue: 0.91, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
            UIColor(red: 0.82, green: 0.76, blue: 0.65, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 190, width: 240, height: 50))
            for column in 0..<4 {
                let x = CGFloat(column * 60)
                UIColor(red: alternate ? 0.68 : 0.74, green: 0.57, blue: 0.44, alpha: 1).setFill()
                cg.fill(CGRect(x: x + 4, y: 55 + CGFloat(column * 8), width: 54, height: 135))
                UIColor(red: 0.25, green: 0.32, blue: 0.35, alpha: 1).setFill()
                for row in 0..<4 {
                    cg.fill(CGRect(x: x + 13, y: 70 + CGFloat(row * 28 + column * 8), width: 12, height: 18))
                    cg.fill(CGRect(x: x + 37, y: 70 + CGFloat(row * 28 + column * 8), width: 12, height: 18))
                }
            }
            UIColor(red: 0.32, green: 0.47, blue: 0.32, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: alternate ? 145 : -20, y: -25, width: 115, height: 140))
        }
    }
}


private struct NoteLocationPin: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: w / 2, y: h))
        path.addCurve(to: CGPoint(x: 0, y: h * 0.37),
                      control1: CGPoint(x: w * 0.38, y: h * 0.83),
                      control2: CGPoint(x: 0, y: h * 0.62))
        path.addCurve(to: CGPoint(x: w / 2, y: 0),
                      control1: CGPoint(x: 0, y: h * 0.16),
                      control2: CGPoint(x: w * 0.22, y: 0))
        path.addCurve(to: CGPoint(x: w, y: h * 0.37),
                      control1: CGPoint(x: w * 0.78, y: 0),
                      control2: CGPoint(x: w, y: h * 0.16))
        path.addCurve(to: CGPoint(x: w / 2, y: h),
                      control1: CGPoint(x: w, y: h * 0.62),
                      control2: CGPoint(x: w * 0.62, y: h * 0.83))
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: w * 0.29, y: h * 0.20, width: w * 0.42, height: w * 0.42))
        return path
    }
}
