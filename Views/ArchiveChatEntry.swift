import SwiftUI
import UIKit

struct ArchiveChatEntry: View {
    @ObservedObject var planner: AIPlannerStore
    @ObservedObject var store: AppStore
    let mapVisible: Bool
    var snapshotOnly = false
    @State private var text = ""
    @State private var historyPresented = false
    @State private var resumeAfterHistory = false
    @FocusState private var inputFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var headingSize = 19
    @ScaledMetric(relativeTo: .body) private var inputHeight = 44
    private var configurationReady: Bool { (try? planner.configuration.validated()) != nil }
    private var input: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        // ImageRenderer draws the panel's hosted UIKit presenter as a placeholder.
        if snapshotOnly { content } else {
            content.edgeAttachedPanel(isPresented: $historyPresented, dimsBackground: true, backgroundColor: .systemBackground, onDismiss: {
                if resumeAfterHistory { resumeAfterHistory = false; planner.presented = true }
            }) {
                AIConversationList(planner: planner, store: store, onClose: { historyPresented = false }) { resumeAfterHistory = true }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("聊聊下一程")
                            .font(.system(size: headingSize, weight: .semibold))
                    }
                    Spacer(minLength: 8)
                    if !planner.conversations.isEmpty {
                        Button { inputFocused = false; historyPresented = true } label: {
                            Label("会话记录", systemImage: "clock.arrow.circlepath")
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(Color(uiColor: .systemBackground), in: Capsule())
                                .overlay { Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5) }
                                .contentShape(Capsule())
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("archive-chat-history")
                    }
                }
                Text("目的地、想做的事，或一个想法。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if snapshotOnly {
                    Text(text.isEmpty ? "想去哪儿，或想怎么走？" : text)
                        .font(.subheadline).foregroundStyle(text.isEmpty ? .tertiary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("想去哪儿，或想怎么走？", text: $text)
                        .font(.subheadline).focused($inputFocused).submitLabel(.send)
                        .onSubmit(submit).accessibilityIdentifier("archive-chat-input")
                }
                if !input.isEmpty {
                    let canSend = planner.ready && !planner.busy
                    Button(action: submit) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(canSend ? Color(uiColor: .systemBackground) : Color(uiColor: .tertiaryLabel))
                            .frame(width: 30, height: 30)
                            .background(canSend ? Color(uiColor: .label) : Color(uiColor: .quaternarySystemFill), in: Circle())
                            .contentShape(Circle())
                    }.buttonStyle(.plain).disabled(!canSend)
                        .accessibilityLabel("发送").accessibilityIdentifier("archive-chat-send")
                }
            }
            .padding(.leading, 14).padding(.trailing, input.isEmpty ? 14 : 7)
            .frame(minHeight: inputHeight)
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.16), lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
            .id("archive-chat-input-area")
            Spacer(minLength: 0)
            if let recent = planner.busy ? planner.conversation : planner.conversations.first {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                    Button {
                        inputFocused = false
                        Task { @MainActor in
                            if !planner.busy { planner.activeID = recent.id; planner.error = nil }
                            planner.presented = true
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.text.bubble.right")
                                .font(.caption).foregroundStyle(.tertiary)
                            Text((planner.busy ? "正在回复 · " : "上次聊到 · ") + recent.title)
                                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("archive-chat-recent")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(height: typeSize.isAccessibilitySize ? nil : 204)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private func submit() {
        guard !input.isEmpty, planner.ready, !planner.busy else { return }
        guard configurationReady else {
            inputFocused = false
            planner.pendingConfigurationPrompt = input
            planner.presented = true
            return
        }
        // Do not append a home prompt to the previously viewed conversation.
        let previousID = planner.activeID
        planner.newConversation()
        guard planner.activeID != previousID else { return }
        inputFocused = false
        planner.send(input, store: store)
        planner.presented = true
        if planner.error == nil { text = "" }
    }
}

struct ArchiveKeyboardDismissal: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { UIView() }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            guard view.window != nil else { return }
            var ancestor = view.superview
            while let current = ancestor {
                if let scroll = current as? UIScrollView { coordinator.attach(to: scroll); break }
                ancestor = current.superview
            }
        }
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.detach() }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var host: UIView?
        private lazy var tap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            return tap
        }()
        func attach(to view: UIView) {
            guard host !== view else { return }
            detach(); host = view; view.addGestureRecognizer(tap)
        }
        func detach() { host?.removeGestureRecognizer(tap); host = nil }
        @objc private func dismissKeyboard() { host?.endEditing(true) }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView { return false }
                view = current.superview
            }
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}
