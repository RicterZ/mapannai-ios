import SwiftUI

/// Clock components remain local to the itinerary day; no timezone conversion.
struct RouteScheduleEditor: View {
    @ObservedObject var store: AppStore
    let request: RouteScheduleRequest
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var landscapeEditor = false
    @State private var mode: TransportMode = .walking
    @State private var serviceNumber = ""
    @State private var timeEnabled = false
    @State private var time = Date.now
    @State private var duration = ""
    @State private var note = ""
    @State private var isHighlight = false
    @State private var error: String?
    @State private var submitting = false
    private var leg: ChainLeg? { request.isTransport ? request.route.leg(at: request.position) : nil }
    private var stop: ChainStop { request.route.stops[request.position] }
    var body: some View {
        Group {
            if embedded { editorContent }
            else { NavigationStack { editorContent } }
        }.interactiveDismissDisabled(submitting)
    }
    private var editorContent: some View {
        editorScroll
            .navigationTitle(request.isTransport ? "交通安排" : "游览安排")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { scheduleToolbar }
            .onAppear(perform: loadSchedule)
            .interactiveDismissDisabled(submitting)
    }
    private var editorScroll: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    endpoints
                    let layout = landscapeEditor && !typeSize.isAccessibilitySize ? AnyLayout(HStackLayout(alignment: .top, spacing: 48)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
                    layout {
                    scheduleFields
                    scheduleNotes
                    }
                }.font(.subheadline).padding(.horizontal, 24).padding(.vertical, 16)
                    .frame(maxWidth: landscapeEditor && !typeSize.isAccessibilitySize ? 1040 : 560).frame(maxWidth: .infinity)
            }
            .onGeometryChange(for: Bool.self) { geometry in
                let size = geometry.size
                return UIDevice.current.userInterfaceIdiom == .pad && size.width >= 900 && size.width > size.height
            } action: { landscapeEditor = $0 }
            .accessibilityIdentifier("schedule-editor-scroll")
            .background(Color(uiColor: .systemBackground))
            .scrollDismissesKeyboard(.interactively)
            .disabled(submitting)
    }
    @ToolbarContentBuilder private var scheduleToolbar: some ToolbarContent {
                ToolbarItem(placement: .topBarLeading) {
                    Button { goBack() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(Color(uiColor: .label))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("返回").accessibilityIdentifier("schedule-cancel").disabled(submitting)
                }.journeyBareBackground
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.itineraryDraftOnly ? "完成" : "保存") { save(clear: false) }
                        .buttonStyle(.plain).foregroundStyle(Color(uiColor: .label)).tint(Color(uiColor: .label))
                        .disabled(submitting || store.saving)
                        .accessibilityIdentifier("schedule-save")
                }.journeyBareBackground
    }
    private func loadSchedule() {
                mode = leg?.mode ?? .walking; serviceNumber = leg?.serviceNumber ?? ""
                let start = request.isTransport ? leg?.startTime : stop.startTime
                let minutes = request.isTransport ? leg?.durationMinutes : stop.durationMinutes
                note = (request.isTransport ? leg?.note : stop.note) ?? ""
                isHighlight = (request.isTransport ? leg?.isHighlight : stop.isHighlight) == true
                duration = minutes.map(String.init) ?? ""
                timeEnabled = start != nil
                if let start {
                    let parts = start.split(separator: ":").compactMap { Int($0) }
                    if parts.count == 2 { time = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now) ?? .now }
                }
    }
    private var scheduleFields: some View {
        VStack(alignment: .leading, spacing: 18) {
        if request.isTransport {
            VStack(alignment: .leading, spacing: 14) {
                transportModes
                Divider()
                HStack(spacing: 16) {
                    Text("线路 / 车次")
                    TextField("选填", text: $serviceNumber)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("schedule-service")
                }.frame(minHeight: 40)
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        VStack(spacing: 0) {
            Toggle(request.isTransport ? "重点行程" : "重点地点", isOn: $isHighlight)
                .frame(minHeight: 48)
                .accessibilityIdentifier("schedule-highlight")
            Divider()
            HStack(spacing: 12) {
                Text(request.isTransport ? "出发时间" : "游览时间")
                Spacer(minLength: 0)
                if timeEnabled {
                    DatePicker("时间", selection: $time, displayedComponents: .hourAndMinute)
                        .labelsHidden().environment(\.locale, Locale(identifier: "zh_CN"))
                        .accessibilityIdentifier("schedule-time")
                } else {
                    Button("未设置") { timeEnabled = true }.foregroundStyle(.secondary)
                        .accessibilityIdentifier("schedule-time-toggle")
                }
                Menu {
                    Button(timeEnabled ? "清除时间" : "设置时间") { timeEnabled.toggle() }
                } label: { Image(systemName: "clock").font(.footnote).foregroundStyle(.secondary) }
                    .accessibilityLabel("时间选项")
            }.frame(minHeight: 52)
            Divider()
            HStack(spacing: 8) {
                Text(request.isTransport ? "预计时长" : "游玩时长")
                Spacer(minLength: 12)
                TextField("选填", text: $duration).keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing).frame(width: 72)
                    .accessibilityIdentifier("schedule-duration")
                Text("分钟").foregroundStyle(.secondary)
            }.frame(minHeight: 52)
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    private var scheduleNotes: some View {
        VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 10) {
            Text("备注").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 4)
            TextField(request.isTransport ? "站台、集合点或其他提醒" : "入口、预约或其他提醒", text: $note, axis: .vertical)
                .lineLimit(5...8)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("schedule-note")
        }
        Text("按行程当天的当地时间填写")
            .font(.caption).foregroundStyle(.tertiary).padding(.horizontal, 4)
        if let error { Text(error).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("schedule-error") }
        if leg != nil || (!request.isTransport && (!stop.summary.isEmpty || stop.note != nil || stop.isHighlight == true)) {
            Button("清除安排", role: .destructive) { save(clear: true) }
                .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
                .background(Color.red.opacity(0.08), in: Capsule())
                .accessibilityIdentifier("schedule-clear")
        }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    private func goBack() {
        dismiss()
    }
    private var endpoints: some View {
        HStack(spacing: 16) {
            Text(request.fromTitle)
            if let to = request.toTitle {
                Image(systemName: "arrow.right").font(.subheadline.weight(.regular))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
                Text(to)
            }
        }.font(request.isTransport ? .headline : .title2.weight(.semibold))
            .lineLimit(2).frame(maxWidth: .infinity, alignment: request.isTransport ? .center : .leading).padding(.vertical, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(request.toTitle.map { "从\(request.fromTitle)到\($0)" } ?? request.fromTitle)
    }
    private var transportModes: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : 5), spacing: 8) {
            ForEach(TransportMode.allCases) { option in
                Button { mode = option } label: {
                    VStack(spacing: 7) {
                        Image(systemName: option.symbol).font(.system(size: 20, weight: .regular))
                            .frame(height: 24)
                        Text(option.label).font(.caption.weight(mode == option ? .semibold : .regular))
                    }.frame(maxWidth: .infinity, minHeight: 62)
                        .foregroundStyle(mode == option ? Color(uiColor: .label) : Color(uiColor: .secondaryLabel))
                        .background(mode == option ? Color(uiColor: .systemBackground) : .clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            if mode == option {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color(uiColor: .separator).opacity(0.28), lineWidth: 0.75)
                            }
                        }
                        .shadow(color: mode == option ? .black.opacity(0.06) : .clear, radius: 4, y: 1)
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.buttonStyle(.plain).accessibilityLabel(option.label)
                    .accessibilityAddTraits(mode == option ? .isSelected : [])
                    .accessibilityIdentifier("schedule-mode-\(option.rawValue)")
            }
        }.accessibilityIdentifier("schedule-mode")
    }
    private func save(clear: Bool) {
        let cleanedDuration = duration.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clear || cleanedDuration.isEmpty || (Int(cleanedDuration).map { $0 >= 0 } == true) else {
            error = "请填写有效的整数分钟数"; return
        }
        guard clear || (serviceNumber.count <= 120 && note.count <= 4000) else {
            error = "线路 / 车次号最多120字，备注最多4000字"; return
        }
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        let clock = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
        let null = NSNull()
        var fields: [String: Any] = [
            "isHighlight": !clear && isHighlight,
            "startTime": !clear && timeEnabled ? clock as Any : null,
            "durationMinutes": !clear ? Int(cleanedDuration).map { $0 as Any } ?? null : null,
            "note": !clear && !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? note.trimmingCharacters(in: .whitespacesAndNewlines) as Any : null
        ]
        let key: String
        if request.isTransport {
            key = "legs"
            if clear { fields = ["remove": true] }
            else { fields["mode"] = mode.rawValue; fields["serviceNumber"] = serviceNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? null : serviceNumber.trimmingCharacters(in: .whitespacesAndNewlines) as Any }
            fields["fromStopId"] = stop.id; fields["toStopId"] = request.route.stops[request.position + 1].id
        } else { key = "stops"; fields["stopId"] = stop.id }
        submitting = true
        Task {
            if await store.saveRouteSchedule(request, patch: [key: [fields]]) { goBack() }
            else { error = store.errorMessage ?? "保存失败，请重试" }
            submitting = false
        }
    }
}

struct TransportArtwork: View {
    let mode: TransportMode
    var size: CGFloat = 21
    private var emoji: String? {
        switch mode {
        case .train: "🚞"
        case .subway: "🚉"
        case .driving, .taxi: "🚗"
        case .flight: "✈️"
        case .ferry: "🚢"
        case .cycling: "🚲"
        default: nil
        }
    }
    var body: some View {
        if let emoji { PlaceIconView(emoji: emoji, size: size) }
        else { Image(systemName: mode.symbol).font(.system(size: size * 0.8)).frame(width: size, height: size).accessibilityHidden(true) }
    }
}

struct ItineraryNote: View {
    let text: String
    var allowsExpansion = true
    var collapsedLineLimit = 2
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LinkedNoteText.attributed(text)).font(.footnote).foregroundStyle(.secondary).tint(.blue).lineLimit(!allowsExpansion || expanded ? nil : collapsedLineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                        .hidden().accessibilityHidden(true)
                }
                .background {
                    Text(text).font(.footnote).lineLimit(collapsedLineLimit).fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
                        .hidden().accessibilityHidden(true)
                }
            if allowsExpansion && fullHeight > collapsedHeight + 1 {
                Button(expanded ? "收起备注" : "展开备注") { expanded.toggle() }
                    .font(.caption).foregroundStyle(.secondary).buttonStyle(.plain)
            }
        }.onChange(of: text) { _, _ in expanded = false }
    }
}

struct RouteTransportRow: View {
    let leg: ChainLeg?
    let distance: String?
    let tint: Color
    var editing = true
    var interactive = false
    let action: () -> Void
    private var canTap: Bool { editing || interactive }
    private var isRichLeg: Bool {
        guard let leg else { return false }
        let hasService = !(leg.serviceNumber?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasNote = !(leg.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasService || hasNote || leg.mode != .walking
    }
    var body: some View {
        Group {
            if editing || leg != nil || distance != nil || interactive {
                Button(action: { if canTap { action() } }) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .center, spacing: 6) {
                            if let leg {
                                TransportArtwork(mode: leg.mode, size: 14)
                                Text(leg.mode.label)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(isRichLeg ? .primary : .secondary)
                                if let service = leg.serviceNumber, !service.isEmpty {
                                    Text(service)
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .foregroundStyle(leg.mode.itineraryColor)
                                        .background(leg.mode.itineraryColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .accessibilityIdentifier("transport-service-tag")
                                }
                                if let distance, !distance.isEmpty, !isRichLeg {
                                    Text("· \(distance)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            } else {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                Text(distance ?? "添加交通")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .monospacedDigit()
                            }
                            Spacer(minLength: 6)
                            let trailingMeta = [leg?.startTime, leg?.durationMinutes.map { RouteScheduleText.duration($0) }]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                            if !trailingMeta.isEmpty {
                                Text(trailingMeta)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            if canTap {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.quaternary)
                            }
                        }
                        if isRichLeg {
                            let detail = [distance, leg?.note?.trimmingCharacters(in: .whitespacesAndNewlines)]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                            if !detail.isEmpty {
                                Text(detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .padding(.leading, 20)
                            }
                        }
                    }
                    .padding(.horizontal, isRichLeg ? 10 : 0)
                    .padding(.vertical, isRichLeg ? 7 : 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isRichLeg ? Color(uiColor: .secondarySystemBackground).opacity(0.85) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canTap)
            }
        }
        .accessibilityLabel(canTap ? "编辑交通安排" : "交通安排")
        .accessibilityIdentifier("transport-edit")
        .accessibilityAction(named: "编辑交通安排") { if canTap { action() } }
        .padding(.bottom, 10)
    }
}

extension TransportMode {
    var itineraryColor: Color {
        switch self {
        case .walking: .green
        case .cycling: .mint
        case .driving: .blue
        case .taxi: .orange
        case .bus: .teal
        case .subway: .indigo
        case .train: .brown
        case .flight: .cyan
        case .ferry: .purple
        case .other: .gray
        }
    }
}
