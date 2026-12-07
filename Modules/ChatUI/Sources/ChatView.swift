import AppKit
import Foundation
import Localization
import SwiftUI

/// AppKit-level plain-Return interception for the chat input: NSEvent local
/// monitors run before any responder (including the field editor), so this works
/// on every supported macOS version; only consumes when the action says it sent.
private struct PlainReturnCatcher: NSViewRepresentable {
    let action: @MainActor (NSTextView) -> Bool

    func makeNSView(context: Context) -> CatcherView {
        CatcherView(action: action)
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.action = action
    }

    final class CatcherView: NSView {
        var action: @MainActor (NSTextView) -> Bool
        private var monitor: Any?

        init(action: @escaping @MainActor (NSTextView) -> Bool) {
            self.action = action
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        private func install() {
            guard monitor == nil, window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self,
                      event.charactersIgnoringModifiers == "\r",
                      event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
                      event.window === self.window,
                      let textView = event.window?.firstResponder as? NSTextView,
                      !textView.hasMarkedText() else {
                    return event
                }
                return self.action(textView) ? nil : event
            }
        }

        private func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            uninstall()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }

        isolated deinit {
            uninstall()
        }
    }
}

@MainActor
public struct ChatView: View {
    @Bindable var viewModel: ChatViewModel
    @AppStorage("chat.showThinking") private var showThinking: Bool = true
    @State private var chatAppearance: ChatAppearanceSettings
    @FocusState private var isInputFocused: Bool
    private let onSaveChatAppearance: @MainActor (Bool, Double) -> Void
    private let onOpenSettings: @MainActor () -> Void

    public init(
        viewModel: ChatViewModel = ChatViewModel(),
        chatAppearance: ChatAppearanceSettings = ChatAppearanceSettings(),
        onSaveChatAppearance: @escaping @MainActor (Bool, Double) -> Void = { _, _ in },
        onOpenSettings: @escaping @MainActor () -> Void = {}
    ) {
        self.viewModel = viewModel
        _chatAppearance = State(initialValue: chatAppearance)
        self.onSaveChatAppearance = onSaveChatAppearance
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                headerCard

                if case .notConfigured = viewModel.aiStatus {
                    statusBanner(
                        text: L10n.chatStatusNotConfigured,
                        color: Color.orange.opacity(0.18),
                        borderColor: Color.orange.opacity(0.4)
                    )
                }

                messageSurface

                inputBar
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .frame(minWidth: 420, minHeight: 520)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button {
                showThinking.toggle()
            } label: {
                Image(systemName: showThinking ? "brain" : "brain.head.profile")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(showThinking ? Color.accentColor : Color.secondary)
                    .frame(width: 38, height: 38)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(showThinking ? L10n.chatHelpHideThinking : L10n.chatHelpShowThinking)

            TextField(inputPlaceholderText, text: $viewModel.inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1 ... 8)
                .focused($isInputFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
                }
                .disabled(sendDisabled)
                .onKeyPress(.return, phases: .down) { press in
                    // Plain Return sends; modifier combos fall through so
                    // multi-line input and the Cmd+Return shortcut still work.
                    guard press.modifiers.isEmpty,
                          !viewModel.isCurrentConversationStreaming,
                          !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    else { return .ignored }
                    viewModel.sendMessage()
                    return .handled
                }
                .background(
                    // On macOS 14/15 the vertical TextField's field editor swallows
                    // plain Return before onKeyPress; catch it at the NSEvent layer.
                    PlainReturnCatcher { textView in
                        guard textView.string == viewModel.inputText,
                              !viewModel.isCurrentConversationStreaming,
                              !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        else { return false }
                        viewModel.sendMessage()
                        return true
                    }
                )

            Button {
                if viewModel.isCurrentConversationStreaming {
                    viewModel.cancelStreaming()
                } else {
                    viewModel.sendMessage()
                }
            } label: {
                Image(systemName: viewModel.isCurrentConversationStreaming ? "stop.fill" : "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(sendActionEnabled ? Color.white : Color.secondary)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(
                                sendActionEnabled
                                    ? AnyShapeStyle(viewModel.isCurrentConversationStreaming ? Color.red : Color.accentColor)
                                    : AnyShapeStyle(Color.black.opacity(0.06))
                            )
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(!sendActionEnabled)
            .help(viewModel.isCurrentConversationStreaming ? "停止生成 (⌘⏎)" : L10n.chatSend + " (⏎)")
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var headerCard: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(conversationAccentColor.opacity(0.9))

                if currentConversationType == .group {
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                } else {
                    CatFaceGlyph(color: .white)
                        .frame(width: 24, height: 24)
                }
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(currentConversationTitle)
                    .font(.headline)
                    .lineLimit(1)
                Text(currentConversationSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            chatOpacityControl
            aiStatusBadge
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.8), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private var chatOpacityControl: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(chatAppearance.translucencyEnabled ? Color.accentColor : Color.secondary)

            Slider(
                value: Binding(
                    get: {
                        ChatAppearanceSettings.directOpacityControlValue(
                            translucencyEnabled: chatAppearance.translucencyEnabled,
                            opacity: chatAppearance.opacity
                        )
                    },
                    set: { newValue in
                        updateChatAppearanceFromDirectOpacityControl(newValue)
                    }
                ),
                in: ChatAppearanceSettings.minimumOpacity...ChatAppearanceSettings.maximumOpacity,
                step: 0.05
            )
            .controlSize(.small)
            .frame(width: 104)

            Text("\(Int((ChatAppearanceSettings.directOpacityControlValue(translucencyEnabled: chatAppearance.translucencyEnabled, opacity: chatAppearance.opacity) * 100).rounded()))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .help(L10n.chatHelpOpacity)
    }

    private var messageSurface: some View {
        ChatMessageSurface(
            viewModel: viewModel,
            onOpenSettings: onOpenSettings,
            onUsePrompt: { prompt in
                viewModel.inputText = prompt
                isInputFocused = true
            }
        )
    }

    @ViewBuilder
    private var aiStatusBadge: some View {
        let config = aiStatusVisual
        HStack(spacing: 8) {
            Circle()
                .fill(config.tint)
                .frame(width: 8, height: 8)
            Text(config.title)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(config.tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(config.background, in: Capsule())
    }

    private var aiStatusVisual: (title: String, tint: Color, background: Color) {
        switch viewModel.aiStatus {
        case .ready:
            return (L10n.settingsAIStatusReady, .green, Color.green.opacity(0.12))
        case .connecting:
            return (L10n.settingsAIStatusConnecting, .orange, Color.orange.opacity(0.12))
        case .error:
            return (L10n.settingsAIStatusError, .red, Color.red.opacity(0.12))
        case .notConfigured:
            return (L10n.settingsAIStatusNotConfigured, .orange, Color.orange.opacity(0.12))
        }
    }

    private var currentThread: ConversationThread? {
        viewModel.conversations.first { $0.id == viewModel.selectedConversationId }
    }

    private var currentConversationType: ConversationType {
        currentThread?.type ?? .single
    }

    private var currentConversationTitle: String {
        guard let currentThread else {
            return "VitaPet"
        }
        if currentThread.title.isEmpty {
            return currentThread.type == .group ? L10n.chatGroupChat : L10n.chatSingleChat
        }
        return currentThread.title
    }

    private var currentConversationSubtitle: String {
        let prefix = currentConversationType == .group ? L10n.chatSubtitleGroup : L10n.chatSubtitleSingle
        if viewModel.isCurrentConversationStreaming {
            return L10n.chatSubtitleReplying(prefix)
        }
        return L10n.chatSubtitleMessages(prefix, viewModel.messages.count)
    }

    private func updateChatAppearance(translucencyEnabled: Bool, opacity: Double) {
        let settings = ChatAppearanceSettings(
            translucencyEnabled: translucencyEnabled,
            opacity: opacity
        )
        chatAppearance = settings
        onSaveChatAppearance(settings.translucencyEnabled, settings.opacity)
    }

    private func updateChatAppearanceFromDirectOpacityControl(_ opacity: Double) {
        let settings = ChatAppearanceSettings.settingsFromDirectOpacityControl(opacity)
        updateChatAppearance(
            translucencyEnabled: settings.translucencyEnabled,
            opacity: settings.opacity
        )
    }

    private var sendDisabled: Bool { viewModel.isStreaming }

    private var sendButtonEnabled: Bool {
        !sendDisabled && !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sendActionEnabled: Bool {
        viewModel.isCurrentConversationStreaming || sendButtonEnabled
    }

    private var inputPlaceholderText: String {
        viewModel.isCurrentConversationStreaming ? L10n.chatStreamingPlaceholder : L10n.chatInputPlaceholder
    }

    private var conversationAccentColor: Color {
        currentConversationType == .group ? .orange : .blue
    }

    @ViewBuilder
    private func statusBanner(text: String, color: Color, borderColor: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        }
    }

}

@MainActor
private struct ChatMessageSurface: View {
    @Bindable var viewModel: ChatViewModel
    let onOpenSettings: @MainActor () -> Void
    let onUsePrompt: @MainActor (String) -> Void
    @State private var lastStreamingScrollAt: Date = .distantPast
    @State private var autoScrollPolicy = ChatAutoScrollPolicy()
    @State private var viewportHeight: CGFloat = 0
    @State private var bottomMaxY: CGFloat = 0

    private let bottomAnchorId = "chat-bottom-anchor"
    private let scrollCoordinateSpaceName = "chat-scroll-viewport"
    private let minStreamingScrollInterval: TimeInterval = 0.12

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if viewModel.messages.isEmpty {
                        emptyState
                            .frame(maxWidth: .infinity, minHeight: 320)
                    } else {
                        ForEach(viewModel.messages) { message in
                            let presentedMessage = presentedMessage(message)
                            MessageBubble(
                                message: presentedMessage,
                                isStreaming: isStreaming(message),
                                showsThinking: viewModel.showsThinking(for: message.id)
                            )
                            .equatable()
                            .id(message.id)
                        }
                        Color.clear
                            .frame(height: 4)
                            .id(bottomAnchorId)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: ChatBottomMaxYPreferenceKey.self,
                                        value: geometry.frame(in: .named(scrollCoordinateSpaceName)).maxY
                                    )
                                }
                            }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .background {
                    ChatScrollActivityMonitor(onUserScroll: userDidScroll)
                        .frame(width: 0, height: 0)
                }
            }
            .coordinateSpace(name: scrollCoordinateSpaceName)
            .contentMargins(.top, 12, for: .scrollContent)
            .contentMargins(.bottom, 8, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.92))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            }
            .overlay {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: ChatViewportHeightPreferenceKey.self,
                        value: geometry.size.height
                    )
                }
                .allowsHitTesting(false)
            }
            .onPreferenceChange(ChatViewportHeightPreferenceKey.self) { height in
                viewportHeight = height
                updateBottomProximity()
            }
            .onPreferenceChange(ChatBottomMaxYPreferenceKey.self) { maxY in
                bottomMaxY = maxY
                updateBottomProximity()
            }
            .onChange(of: viewModel.messages.count) { oldCount, newCount in
                if newCount < oldCount {
                    scrollToBottom(proxy: proxy, animated: false, requiresStreamingFollow: true)
                } else {
                    scrollToBottom(proxy: proxy, animated: !viewModel.isCurrentConversationStreaming)
                }
            }
            .onChange(of: viewModel.currentStreamingDraftContent) { _, _ in
                scrollToBottomForStreamingIfNeeded(proxy: proxy)
            }
            .onChange(of: viewModel.isCurrentConversationStreaming) { _, isStreaming in
                if isStreaming {
                    lastStreamingScrollAt = .distantPast
                } else if autoScrollPolicy.shouldFollowStreaming {
                    scrollToBottom(proxy: proxy, animated: false, requiresStreamingFollow: true)
                }
            }
            .onChange(of: viewModel.selectedConversationId) { _, _ in
                scrollToBottom(proxy: proxy, animated: false)
            }
            .onAppear {
                scrollToBottom(proxy: proxy, animated: false)
            }
        }
    }

    private func scrollToBottom(
        proxy: ScrollViewProxy,
        animated: Bool,
        requiresStreamingFollow: Bool = false
    ) {
        let target = AnyHashable(bottomAnchorId)
        DispatchQueue.main.async {
            guard !requiresStreamingFollow || autoScrollPolicy.shouldFollowStreaming else {
                return
            }
            if animated {
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(target, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(target, anchor: .bottom)
            }
        }
    }

    private func scrollToBottomForStreamingIfNeeded(proxy: ScrollViewProxy) {
        guard viewModel.isCurrentConversationStreaming else {
            return
        }
        let now = Date()
        guard now.timeIntervalSince(lastStreamingScrollAt) >= minStreamingScrollInterval else {
            return
        }
        lastStreamingScrollAt = now
        scrollToBottom(proxy: proxy, animated: false, requiresStreamingFollow: true)
    }

    private func presentedMessage(_ message: ChatMessage) -> ChatMessage {
        guard let conversationId = viewModel.selectedConversationId else {
            return message
        }
        return viewModel.presentedMessage(message, in: conversationId)
    }

    private func updateBottomProximity() {
        guard viewportHeight > 0, bottomMaxY > 0 else { return }
        let bottomDistance = max(0, bottomMaxY - viewportHeight)
        let isNearBottom = autoScrollPolicy.isNearBottom(bottomDistance: Double(bottomDistance))
        autoScrollPolicy.observeBottomProximity(isNearBottom: isNearBottom)
    }

    private func userDidScroll(bottomDistance: Double) {
        autoScrollPolicy.userDidScroll(bottomDistance: bottomDistance)
    }

    private func isStreaming(_ message: ChatMessage) -> Bool {
        guard message.role == .assistant,
              let conversationId = viewModel.selectedConversationId else {
            return false
        }
        return viewModel.isStreaming(messageId: message.id, in: conversationId)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.accentColor.opacity(0.88))
                .frame(width: 82, height: 82)
                .overlay {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }

            VStack(spacing: 6) {
                Text(L10n.chatEmptyStart)
                    .font(.title3.weight(.semibold))
                Text(emptyStateText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if case .notConfigured = viewModel.aiStatus {
                Button(action: onOpenSettings) {
                    Label(L10n.chatOpenSettings, systemImage: "gearshape")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
            } else {
                HStack(spacing: 10) {
                    emptyStateChip(
                        title: L10n.chatPromptSummarizeSchedule,
                        prompt: L10n.chatPromptSummarizeScheduleText,
                        symbolName: "calendar"
                    )
                    emptyStateChip(
                        title: L10n.chatPromptWriteStatus,
                        prompt: L10n.chatPromptWriteStatusText,
                        symbolName: "sparkles"
                    )
                    emptyStateChip(
                        title: L10n.chatPromptChatWithPet,
                        prompt: L10n.chatPromptChatWithPetText,
                        symbolName: "pawprint.fill"
                    )
                }
            }
        }
        .padding(.horizontal, 32)
    }

    private var emptyStateText: String {
        if case .notConfigured = viewModel.aiStatus {
            return L10n.chatEmptyNotConfigured
        }
        return L10n.chatEmptyNewConversation
    }

    private func emptyStateChip(title: String, prompt: String, symbolName: String) -> some View {
        Button {
            onUsePrompt(prompt)
        } label: {
            Label(title, systemImage: symbolName)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(prompt)
    }
}

private struct ChatViewportHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct ChatBottomMaxYPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct ChatScrollActivityMonitor: NSViewRepresentable {
    let onUserScroll: @MainActor (Double) -> Void

    func makeNSView(context: Context) -> ChatScrollObservationView {
        ChatScrollObservationView(onUserScroll: onUserScroll)
    }

    func updateNSView(_ nsView: ChatScrollObservationView, context: Context) {
        nsView.onUserScroll = onUserScroll
        nsView.attachToEnclosingScrollViewIfNeeded()
    }
}

@MainActor
private final class ChatScrollObservationView: NSView {
    var onUserScroll: @MainActor (Double) -> Void
    private weak var observedScrollView: NSScrollView?
    private var attachmentScheduled = false
    private var attachmentAttempts = 0

    init(onUserScroll: @escaping @MainActor (Double) -> Void) {
        self.onUserScroll = onUserScroll
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachmentAttempts = 0
        attachToEnclosingScrollViewIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attachmentAttempts = 0
        attachToEnclosingScrollViewIfNeeded()
    }

    func attachToEnclosingScrollViewIfNeeded() {
        guard let scrollView = enclosingScrollView else {
            guard !attachmentScheduled, attachmentAttempts < 3 else { return }
            attachmentAttempts += 1
            attachmentScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.attachmentScheduled = false
                self?.attachToEnclosingScrollViewIfNeeded()
            }
            return
        }
        attachmentAttempts = 0
        guard scrollView !== observedScrollView else { return }

        if let observedScrollView {
            NotificationCenter.default.removeObserver(
                self,
                name: NSScrollView.didLiveScrollNotification,
                object: observedScrollView
            )
            NotificationCenter.default.removeObserver(
                self,
                name: NSScrollView.didEndLiveScrollNotification,
                object: observedScrollView
            )
        }
        observedScrollView = scrollView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDidLiveScroll(_:)),
            name: NSScrollView.didLiveScrollNotification,
            object: scrollView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDidLiveScroll(_:)),
            name: NSScrollView.didEndLiveScrollNotification,
            object: scrollView
        )
    }

    @objc private func userDidLiveScroll(_ notification: Notification) {
        guard let documentView = observedScrollView?.documentView else { return }
        let documentBounds = documentView.bounds
        let visibleRect = documentView.visibleRect
        let geometry = ChatScrollViewportGeometry(
            documentMinY: Double(documentBounds.minY),
            documentMaxY: Double(documentBounds.maxY),
            visibleMinY: Double(visibleRect.minY),
            visibleMaxY: Double(visibleRect.maxY),
            isFlipped: documentView.isFlipped
        )
        onUserScroll(geometry.bottomDistance)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
