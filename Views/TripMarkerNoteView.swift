import SwiftUI
import PhotosUI

struct TripNoteHTML: View {
    let html: String
    @State private var height: CGFloat = 1
    @State private var preview: NoteImageSelection?
    var body: some View {
        HTMLReader(html: html, contentHeight: $height, onImage: { preview = NoteImageSelection(url: $0) })
            .frame(height: height)
            .fullScreenCover(item: $preview) { NoteImagePreview(url: $0.url) }
    }
}

struct TripMarkerNoteSection: View {
    let trip: Trip
    let marker: Marker
    private var note: TripMarkerNote? { trip.note(for: marker.id) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider().padding(.vertical, 4)
            Text("行程笔记").font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                PlaceIconView(emoji: trip.emoji ?? "✈️", size: 18)
                Text(trip.name).font(.caption).lineLimit(1)
            }.padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            if let title = note?.title, !title.isEmpty { Text(title).font(.headline) }
            if let content = note?.content, NoteContent.hasContent(content) {
                TripNoteHTML(html: content)
            } else if note?.title.isEmpty != false {
                Text("这次旅行还没有笔记，可点右上角编辑添加").font(.footnote).foregroundStyle(.secondary)
            }
        }.accessibilityIdentifier("trip-note-reading")
    }
}

/// Shared notes stay available below the selected trip without changing the map context.
struct GeneralMarkerNoteSection: View {
    let marker: Marker
    @State private var expanded = false
    @State private var preview: NoteImageSelection?
    private var content: String { NoteContent.hasContent(marker.content.markdownContent) ? marker.content.markdownContent : "" }
    private var cover: String? { PlaceImage.general(marker) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider().padding(.vertical, 4)
            if content.isEmpty && cover == nil {
                JourneyEditorHeading(title: "通用笔记")
                Text("还没有通用笔记").font(.footnote).foregroundStyle(.secondary)
            } else {
                DisclosureGroup(isExpanded: $expanded) {
                    if let cover, let url = imageURL(cover) {
                        MarkerCoverBanner {
                            AsyncImage(url: url) { phase in
                                if let image = phase.image { image.resizable().scaledToFill() }
                                else { Color(uiColor: .secondarySystemBackground) }
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 8))
                            .onTapGesture { preview = NoteImageSelection(url: url) }
                            .accessibilityLabel("预览通用封面").accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("marker-general-cover")
                    }
                    if !content.isEmpty { TripNoteHTML(html: content).accessibilityIdentifier("marker-general-note") }
                } label: {
                    HStack(spacing: 12) {
                        if !expanded, let cover, let url = imageURL(cover) {
                            AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                                placeholder: { Color(uiColor: .secondarySystemBackground) }
                                .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("通用笔记").font(.subheadline.weight(.medium))
                            if !expanded, !NoteContent.excerpt(content).isEmpty {
                                Text(NoteContent.excerpt(content)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }.padding(.vertical, 4)
                }.tint(.secondary).accessibilityIdentifier("marker-general-disclosure")
            }
        }.fullScreenCover(item: $preview) { NoteImagePreview(url: $0.url) }
    }
}

/// One sheet owns every scope, so switching never replaces a draft or its opening version.
struct MarkerScopeEditorView: View {
    @ObservedObject var store: AppStore
    private struct Context {
        let marker: Marker
        let trips: [Trip]
        let client: APIClient
        let scope: String
    }
    @State private var context: Context
    @State private var selected: String
    @State private var globalDraft: MarkerDraft
    @State private var globalBaseline: MarkerDraft
    @State private var notes: [String: TripNoteEditDraft] = [:]
    @State private var loadErrors: [String: String] = [:]
    @State private var busy = false
    @State private var uploadingCover = false
    @State private var globalBusy = false
    @State private var composerScope: String?
    @State private var discard = false
    @State private var status: String?
    @State private var coverPhoto: PhotosPickerItem?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(store: AppStore, marker: Marker, defaultTripID: String?) {
        self.store = store
        let trips = MarkerPresentation.memberships(for: marker.id, trips: store.trips).map(\.trip)
        let scope = MarkerRepository.scope(store.api)
        _context = State(initialValue: Context(marker: marker, trips: trips, client: store.api, scope: scope))
        _selected = State(initialValue: trips.first { $0.id == defaultTripID }?.id ?? "")
        var draft = MarkerDraft(marker: marker); draft.noteScope = scope
        _globalDraft = State(initialValue: draft); _globalBaseline = State(initialValue: draft)
    }
    private var connectionMatches: Bool { context.scope == MarkerRepository.scope(store.api) }
    private var working: Bool { busy || uploadingCover || globalBusy || store.saving }
    private var globalChanged: Bool { globalDraft != globalBaseline }
    private var changed: Bool { globalChanged || notes.values.contains(where: \.changed) }
    private var canSaveTripNote: Bool {
        guard !selected.isEmpty, !working, connectionMatches, let draft = notes[selected] else { return false }
        return !draft.mustRefresh && draft.title.count <= 200 && draft.content.count <= 500_000
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !context.trips.isEmpty {
                    scopeBar
                    Divider()
                }
                if !connectionMatches {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.footnote)
                        Text("连接已切换，请关闭后重新打开。草稿不会发送到其他服务器。").font(.footnote)
                    }
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(Color.red.opacity(0.08))
                }
                if let status {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").font(.footnote).foregroundStyle(.secondary)
                        Text(status).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 2)
                }
                ZStack {
                    MarkerEditorView(store: store, initial: globalDraft, embedded: true,
                        onSaved: { globalBaseline = globalDraft; status = "通用资料已提交" }, scopeManaged: true,
                        onDraftChange: { updated in
                            if updated != globalDraft { status = nil }
                            globalDraft = updated
                        }, onBusyChange: { globalBusy = $0 })
                        .opacity(selected.isEmpty ? 1 : 0)
                        .allowsHitTesting(selected.isEmpty && connectionMatches)
                        .accessibilityHidden(!selected.isEmpty)
                    if !selected.isEmpty { noteForm }
                }
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("编辑地点").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if changed { discard = true } else { dismiss() } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(Color(uiColor: .label))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(working)
                    .accessibilityLabel("取消")
                    .accessibilityIdentifier("cancel-marker-scope-editor")
                }.journeyBareBackground
            }
            .task(id: selected) { if !selected.isEmpty, notes[selected] == nil { await load(selected, preservingDraft: false) } }
            .interactiveDismissDisabled(changed || working)
            .appAlert(isPresented: $discard, title: "放弃未保存的修改？", symbol: "square.and.pencil",
                      message: "尚未保存的内容将被丢弃。已保存的地点和旅行笔记不会改变。", actions: [
                        AppAlertAction(title: "继续编辑") { discard = false },
                        AppAlertAction(title: "放弃修改", destructive: true) { discard = false; dismiss() }
                      ])
            .fullScreenCover(isPresented: Binding(get: { composerScope != nil }, set: { if !$0 { composerScope = nil } })) {
                if let id = composerScope, let draft = notes[id] {
                    NoteComposerPreview(placeName: draft.title.isEmpty ? context.marker.title : draft.title,
                        address: context.marker.title, initialHTML: draft.content, preview: false,
                        uploadPhoto: { data in
                            guard connectionMatches else { throw CancellationError() }
                            guard !store.demo else { throw AppError.message("只读示例不上传照片") }
                            let url = try await context.client.uploadImage(data)
                            guard connectionMatches else { throw CancellationError() }
                            return url
                        }, onSave: {
                            notes[id]?.content = $0
                            status = nil
                        })
                }
            }
        }
        .tint(Color(uiColor: .label))
        .modifier(IPadMarkerDialogPresentation(allowsBackgroundInteraction: false))
    }

    private var scopeBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    scopePill(id: "", title: "通用资料", emoji: nil, hasDraft: globalChanged, identifier: "edit-scope-general")
                    ForEach(context.trips) { trip in
                        scopePill(id: trip.id, title: trip.name, emoji: trip.emoji ?? "✈️",
                                  hasDraft: notes[trip.id]?.changed == true, identifier: "edit-scope-" + trip.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("marker-edit-scope")
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, target in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
        .disabled(working || !connectionMatches)
    }

    private func scopePill(id: String, title: String, emoji: String?, hasDraft: Bool, identifier: String) -> some View {
        let isSelected = selected == id
        return Button {
            guard selected != id else { return }
            titleFocused = false
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                selected = id
                status = nil
            }
        } label: {
            HStack(spacing: 6) {
                if let emoji {
                    PlaceIconView(emoji: emoji, size: 16)
                } else {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 13, weight: .medium))
                }
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                if hasDraft {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel("有未保存修改")
                }
            }
            .foregroundStyle(isSelected ? Color(uiColor: .systemBackground) : Color(uiColor: .label))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isSelected ? Color(uiColor: .label) : Color(uiColor: .secondarySystemBackground), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(id)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var noteForm: some View {
        let id = selected
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let draft = notes[id] {
                    VStack(alignment: .leading, spacing: 14) {
                        JourneyEditorHeading(title: "本次旅行标题")
                        TextField("本次旅行显示标题（可选）", text: Binding(
                            get: { notes[id]?.title ?? "" },
                            set: { notes[id]?.title = $0; status = nil }
                        ))
                        .font(.system(size: 20, weight: .medium))
                        .focused($titleFocused)
                        .submitLabel(.done)
                        .onSubmit { titleFocused = false }
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("trip-note-title")
                        Divider()
                        Text("留空则显示原地点名：\(context.marker.title)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        JourneyEditorHeading(title: "旅行封面")
                        ZStack(alignment: .topTrailing) {
                            PhotosPicker(selection: $coverPhoto, matching: .images) {
                                MarkerCoverBanner {
                                    if uploadingCover {
                                        VStack(spacing: 12) {
                                            ProgressView()
                                            Text("正在保存照片").font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color(uiColor: .secondarySystemBackground))
                                    } else if let raw = draft.headerImage, let url = imageURL(raw) {
                                        AsyncImage(url: url) { phase in
                                            if let image = phase.image {
                                                image.resizable().scaledToFill()
                                            } else if phase.error != nil {
                                                VStack(spacing: 8) {
                                                    Image(systemName: "photo").font(.system(size: 26, weight: .light))
                                                    Text("轻点更换旅行封面").font(.caption)
                                                }
                                                .foregroundStyle(.secondary)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                .background(Color(uiColor: .secondarySystemBackground))
                                            } else {
                                                Color(uiColor: .secondarySystemBackground)
                                                    .overlay(ProgressView())
                                            }
                                        }
                                    } else {
                                        VStack(spacing: 12) {
                                            Image(systemName: "photo.badge.plus")
                                                .font(.system(size: 28, weight: .light))
                                                .foregroundStyle(Color(uiColor: .secondaryLabel).opacity(0.7))
                                            VStack(spacing: 5) {
                                                Text("选一张旅行封面")
                                                    .font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                                Text("从相册中选择").font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color(uiColor: .secondarySystemBackground))
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(working || !connectionMatches)
                            .accessibilityIdentifier("trip-note-cover")
                            if draft.headerImage?.isEmpty == false && !uploadingCover {
                                Button(role: .destructive) {
                                    notes[id]?.headerImage = nil
                                    status = nil
                                } label: {
                                    Label("移除", systemImage: "trash")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(.black.opacity(0.62), in: Capsule())
                                        .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(10)
                                .accessibilityLabel("移除旅行封面")
                                .accessibilityIdentifier("trip-note-cover-remove")
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        JourneyEditorHeading(title: "旅行正文")
                        Button { titleFocused = false; composerScope = id } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(NoteContent.hasContent(draft.content) ? "编辑本次正文" : "编写本次正文")
                                        .font(.body.weight(.medium))
                                    let excerpt = NoteContent.excerpt(draft.content)
                                    Text(!excerpt.isEmpty ? excerpt : (NoteContent.hasContent(draft.content) ? "继续整理这次旅行的专属记录" : "记录这次旅行的预约、心得和特别安排"))
                                        .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("trip-note-content")
                        let copyDisabled = draft.changed || draft.mustRefresh || NoteContent.hasContent(draft.content)
                        Button { write(copy: true) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.on.doc").font(.subheadline)
                                Text("复制通用攻略到本次正文").font(.subheadline.weight(.medium))
                            }
                            .foregroundStyle(copyDisabled ? Color(uiColor: .tertiaryLabel) : Color(uiColor: .label))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(copyDisabled)
                    }
                    if let error = draft.error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    if draft.mustRefresh {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("服务器内容已更新，请先核对最新版本再继续保存。")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button { Task { await load(id, preservingDraft: true) } } label: {
                                Text("刷新服务器版本（保留草稿）")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color(uiColor: .label))
                                    .padding(.horizontal, 14).frame(minHeight: 40)
                                    .background(Color(uiColor: .systemBackground), in: Capsule())
                            }.buttonStyle(.plain)
                            if draft.hasLatest {
                                Divider()
                                Text("服务器标题：" + (draft.latest?.title.isEmpty == false ? (draft.latest?.title ?? "") : "无"))
                                    .font(.subheadline.weight(.medium))
                                if let image = draft.latest?.headerImage, let url = imageURL(image) {
                                    AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { ProgressView() }
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                if let content = draft.latest?.content, NoteContent.hasContent(content) {
                                    TripNoteHTML(html: content)
                                } else {
                                    Text("无正文").font(.footnote).foregroundStyle(.secondary)
                                }
                                Button {
                                    notes[id]?.version = draft.latest?.updatedAt
                                    notes[id]?.hasLatest = false; notes[id]?.mustRefresh = false; notes[id]?.error = nil
                                } label: {
                                    Text("已核对，以此版本继续编辑")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color(uiColor: .systemBackground))
                                        .padding(.horizontal, 16).frame(minHeight: 40)
                                        .background(Color(uiColor: .label), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    }
                } else if let error = loadErrors[id] {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button { Task { await load(id, preservingDraft: false) } } label: {
                            Text("加载旅行笔记")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color(uiColor: .label))
                                .padding(.horizontal, 16).frame(minHeight: 40)
                                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载旅行笔记…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 24)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .id(id)
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemBackground))
        .disabled(busy || !connectionMatches)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            JourneyEditorSubmit(title: "保存旅行笔记", enabled: canSaveTripNote,
                                identifier: "save-trip-note", background: Color(uiColor: .systemBackground)) {
                titleFocused = false
                write(copy: false)
            }
        }
        .onChange(of: coverPhoto) { _, item in
            guard let item else { return }
            let scopeID = id
            uploadingCover = true
            Task {
                defer { uploadingCover = false; coverPhoto = nil }
                do {
                    guard connectionMatches, let bytes = try await item.loadTransferable(type: Data.self) else { throw CancellationError() }
                    let data = try await Task.detached { try MarkerImageCompression.jpeg(from: bytes) }.value
                    guard connectionMatches else { throw CancellationError() }
                    guard !store.demo else { throw AppError.message("只读示例不上传照片") }
                    let url = try await context.client.uploadImage(data)
                    guard connectionMatches else { return }
                    notes[scopeID]?.headerImage = url
                    status = nil
                } catch { notes[scopeID]?.error = error.localizedDescription }
            }
        }
    }
    private func load(_ id: String, preservingDraft: Bool) async {
        guard connectionMatches, !busy else { return }
        busy = true; defer { busy = false }
        do {
            let note = try await store.loadTripNote(tripID: id, markerID: context.marker.id, using: context.client)
            guard connectionMatches else { return }
            if preservingDraft { notes[id]?.latest = note; notes[id]?.hasLatest = true }
            else { notes[id] = TripNoteEditDraft(note: note); loadErrors[id] = nil }
        } catch { loadErrors[id] = error.localizedDescription; notes[id]?.error = error.localizedDescription }
    }
    private func write(copy: Bool) {
        let id = selected
        guard connectionMatches, !working, let draft = notes[id], !draft.mustRefresh else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let note = try await store.writeTripNote(tripID: id, markerID: context.marker.id, title: draft.title,
                    content: draft.content, version: draft.version, copy: copy, headerImage: draft.coverPatch, using: context.client)
                guard connectionMatches else { return }
                notes[id] = TripNoteEditDraft(note: note); status = copy ? "已复制到本次旅行" : "旅行笔记已保存"
            } catch { notes[id]?.error = error.localizedDescription; notes[id]?.mustRefresh = true }
        }
    }
}
