import SwiftUI
import UIKit

// MARK: - A message in the thread

/// One message, whole: what you sent, or a reply with its reasoning, text, notices and actions.
/// Equal while it shows the same message the same way (its actions, closures, aside), so the
/// thread can skip it when something else changes.
nonisolated struct MessageView: View, Equatable {
    let session: ChatSession
    let message: Message
    var highlighted = false
    let actions: MessageActions

    static func == (a: MessageView, b: MessageView) -> Bool {
        a.session === b.session && a.highlighted == b.highlighted && a.message == b.message
    }

    var body: some View {
        Group {
            if message.role == .user {
                UserMessageView(session: session, message: message, actions: actions)
            } else if message.role == .assistant {
                AssistantMessageView(session: session, message: message, actions: actions)
            }
        }
        .background {
            // A search result, washed in accent for a moment so the eye finds it.
            RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                .fill(Color.qAccentSoft)
                .padding(-8)
                .opacity(highlighted ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - The user's own messages: a raised hairline card, right-aligned, in the UI sans.

struct UserMessageView: View {
    let session: ChatSession
    let message: Message
    let actions: MessageActions

    var body: some View {
        HStack(alignment: .bottom) {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: Space.s) {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let atts = message.attachments, !atts.isEmpty {
                        AttachmentStrip(attachments: atts, onTap: actions.viewImage, onRead: actions.viewText)
                    }
                    if !message.content.isEmpty {
                        let parts = LeadingQuote.split(message.content)
                        let face = session.app.settings.ui.typedFace
                        if let quote = parts.quote {
                            QuotedPassage(text: quote, face: face)
                        }
                        if !parts.body.isEmpty {
                            // Your own words read as you wrote them: *actions* in italics, **bold**,
                            // `code` and links, as the replies do; line breaks kept.
                            ChunkedText(text: parts.body, markdown: true)
                                .font(.system(.body, design: face))
                                .foregroundStyle(Color.qInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .card(radius: Radius.l)
                .contentShape(.contextMenuPreview, .rect(cornerRadius: Radius.l))
                .contextMenu { menu }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityText)
                .accessibilityActions {
                    Button("Copy") { copy() }
                    Button("Edit and resend") { actions.edit(message) }
                }

                HStack(spacing: Space.m) {
                    if message.editedFrom != nil {
                        Text("edited")
                            .font(.caption2)
                            .foregroundStyle(Color.qInk2)
                    }
                    SiblingSwitcher(session: session, messageId: message.id)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var accessibilityText: String {
        let images = message.attachments?.filter { $0.kind == .image }.count ?? 0
        let lead = images == 0 ? "You" : "You, with \(images) \(images == 1 ? "image" : "images")"
        return message.content.isEmpty ? lead : "\(lead): \(message.content)"
    }

    @ViewBuilder
    private var menu: some View {
        Button(action: copy) { Label("Copy", systemImage: "square.on.square") }
        Button { actions.selectText(message) } label: { Label("Select text", systemImage: "selection.pin.in.out") }
        Button { actions.edit(message) } label: { Label("Edit and resend", systemImage: "pencil") }
            .disabled(session.generating)
        // An incognito chat is never saved, so it can't be copied into one that is.
        if !session.chat.isIncognito {
            Button { actions.branch(message) } label: { Label("Branch into a new chat", systemImage: "arrow.triangle.branch") }
                .disabled(!session.persisted)
        }
        Divider()
        Button(role: .danger) { actions.delete(message) } label: { Label("Delete from here", systemImage: "trash") }
            .disabled(session.generating)
    }

    private func copy() {
        UIPasteboard.general.string = message.content
        Haptics.tap()
    }
}

/// A passage quoted from the chat, at the head of your message: under a rule, quieter than what
/// you wrote about it, and cut short past a few lines (the whole of it is in the message's menu).
private struct QuotedPassage: View {
    let text: String
    let face: Face

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Capsule()
                .fill(Color.qInk2.opacity(0.5))
                .frame(width: 3)
            Text(text)
                .font(.system(.subheadline, design: face))
                .foregroundStyle(Color.qInk2)
                .lineLimit(6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Quoting: \(text)")
    }
}

private struct AttachmentStrip: View {
    let attachments: [Attachment]
    let onTap: (Attachment) -> Void
    /// A text file opened to read (a long paste, notes, code), by the chat screen: a row in the
    /// thread can't present a sheet of its own.
    let onRead: (Attachment) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(attachments) { a in
                    if a.kind == .image {
                        Button { onTap(a) } label: { AttachmentThumb(attachment: a) }
                            .buttonStyle(.pressable)
                            .accessibilityLabel("Image \(a.name)")
                            .accessibilityHint("Opens it full screen")
                    } else if a.isTextual {
                        Button { onRead(a) } label: { FileCard(attachment: a) }
                            .buttonStyle(.pressable)
                            .accessibilityHint("Opens it to read")
                    } else {
                        FileCard(attachment: a)
                    }
                }
            }
        }
        .scrollDisabled(attachments.count < 2)
    }
}

/// A file in a message: a tile of its kind, its name, and what it is and how big.
struct FileCard: View {
    let attachment: Attachment

    var body: some View {
        let a = attachment
        let ext = (a.name as NSString).pathExtension.uppercased()
        HStack(spacing: Space.s) {
            Image(systemName: a.mime == "application/pdf" ? "doc.richtext" : "doc.text")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.qAccent)
                .frame(width: 34, height: 34)
                .background(Color.qAccent.opacity(0.14), in: .rect(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(a.name)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([ext.isEmpty ? nil : ext, Fmt.bytes(a.size)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
            .frame(maxWidth: 160, alignment: .leading)
        }
        // Concentric: the tile sits 7pt in, so the card's corner is the tile's plus that.
        .padding(7)
        .padding(.trailing, Space.s)
        .background(Color.qSunken, in: .rect(cornerRadius: 15, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.qInk.opacity(0.06), lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// A text file, to read and copy from.
struct TextAttachmentSheet: View {
    let attachment: Attachment
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        let text = attachment.inlineText ?? ""
        NavigationStack {
            ScrollView {
                // In pieces, as a long message is: one Text of a long paste would be slow to lay out.
                ChunkedText(text: text)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Color.qInk)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.l)
            }
            .background(Color.qBase)
            .navigationTitle(attachment.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        UIPasteboard.general.string = text
                        Haptics.success()
                        withAnimation(Motion.quick) { copied = true }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(copied ? "Copied" : "Copy")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// An image in a message: a fixed square from the first frame, so the message never changes
/// height, filled by a thumbnail decoded and downsized off the main thread.
private struct AttachmentThumb: View {
    let attachment: Attachment
    var side: CGFloat = 120
    @State private var image: UIImage? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: side > 160 ? 16 : 12, style: .continuous)
            .fill(Color.qSunken)
            .frame(width: side, height: side)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipShape(.rect(cornerRadius: side > 160 ? 16 : 12, style: .continuous))
            .task(id: attachment.id) {
                let px: CGFloat = side > 160 ? 840 : 360
                if image == nil, let hit = ThumbnailCache.cachedThumbnail(for: attachment, maxPixel: px) {
                    image = hit
                    return
                }
                let made = await ThumbnailCache.thumbnail(for: attachment, maxPixel: px)
                withAnimation(Motion.quick) { image = made }
            }
    }
}

// MARK: - The model's reply: full width, in the reading face, under a small-caps folio line.

private struct AssistantMessageView: View {
    let session: ChatSession
    let message: Message
    let actions: MessageActions
    @Environment(AppModel.self) private var app
    @State private var justCopied = false

    private var isStreaming: Bool { session.streamingId == message.id }
    private var content: String { isStreaming ? session.streamContent : message.content }
    private var reasoning: String { isStreaming ? session.streamReasoning : (message.reasoning ?? "") }
    private var design: Face { app.settings.ui.replyFace }
    private var modelId: String { message.modelId ?? session.chat.modelId }
    /// Images the model made for this reply.
    private var drawn: [Attachment] { message.attachments?.filter { $0.kind == .image } ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            folio

            if !reasoning.isEmpty || reasoningTokens > 0 {
                ReasoningView(text: reasoning,
                              thinking: isStreaming && content.isEmpty,
                              streaming: isStreaming,
                              tokens: reasoningTokens,
                              cost: reasoningCost,
                              expandedByDefault: app.settings.ui.showReasoningByDefault,
                              session: session,
                              messageId: message.id)
            }

            if isStreaming && content.isEmpty && reasoning.isEmpty && drawn.isEmpty {
                WaitingIndicator(retryAt: session.retryAt, reason: session.retryReason)
            }

            if !drawn.isEmpty {
                ReplyImages(images: drawn, onTap: actions.viewImage)
            }

            if !content.isEmpty {
                ReplyBody(blocks: MarkdownCache.blocks(content, live: isStreaming, key: message.id),
                          design: design, streaming: isStreaming, ink: app.settings.ui.textStrength,
                          key: "\(message.id)#\(content.utf8.count)")
            }

            if !isStreaming { statusBlock }

            if !isStreaming {
                let sources = Source.of(message)
                if !sources.isEmpty {
                    SourcesButton(sources: sources, onOpen: actions.showSources)
                        .transition(.opacity)
                }
            }

            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // No menu on a long press: that starts selecting the words instead, as in Claude. What a
        // menu held (copy, regenerate, branch, details…) is under ··· at the reply's foot. A
        // passage selected can be quoted straight into the message box.
        .environment(\.quoteInReply, session)
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            Button("Copy") { copyPlain() }
            if !session.generating {
                Button("Regenerate") { session.regenerate(message.id) }
            }
            Button("Message details") { actions.info(message) }
        }
    }

    // MARK: Folio line: MODEL NAME ———— 2m

    private var folio: some View {
        HStack(spacing: Space.m) {
            Text(app.modelName(modelId).uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(1.2)
                .foregroundStyle(isStreaming ? Color.qAccent : Color.qInk2)
                .lineLimit(1)
            Rectangle()
                .fill(Color.qRule)
                .frame(height: 1)
                .accessibilityHidden(true)
            if !isStreaming {
                Text(Fmt.relative(message.createdAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .animation(Motion.quick, value: isStreaming)
    }

    private var reasoningTokens: Int {
        if isStreaming { return session.streamReasoningTokens }
        return message.usage?.reasoningTokens ?? 0
    }

    private var reasoningCost: Double? {
        guard let m = app.model(modelId), reasoningTokens > 0 else { return nil }
        let p = Pricing.parse(m.pricing.internalReasoning)
        let rate = p > 0 ? p : Pricing.parse(m.pricing.completion)
        return Double(reasoningTokens) * rate
    }

    // MARK: Errors and interruptions

    @ViewBuilder
    private var statusBlock: some View {
        if message.status == .error {
            ErrorCard(message: message,
                      onRetry: { session.retry(message.id) },
                      onModel: { actions.regenerateWith(message) },
                      onKey: actions.fixKey,
                      onRouting: actions.openChatSettings,
                      busy: session.generating)
        } else if message.status == .interrupted {
            InlineNotice(text: message.error?.message ?? "Interrupted") {
                Button("Continue") { session.continueReply(message.id) }
                Button("Regenerate") { session.regenerate(message.id) }
            }
            .disabled(session.generating)
        } else if message.error?.code == "length" {
            InlineNotice(text: "Hit the output limit") {
                Button("Continue") { session.continueReply(message.id) }
            }
            .disabled(session.generating)
        }
    }

    // MARK: Footer

    @ViewBuilder
    private var footer: some View {
        if isStreaming {
            if app.settings.ui.showCosts && session.streamCompletionTokens > 0 {
                Text("\(Fmt.tokens(session.streamCompletionTokens)) tokens · \(Fmt.usd(session.streamEstCost, estimate: true))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
        } else if message.status != .error || !message.content.isEmpty {
            HStack(spacing: Space.xs) {
                SiblingSwitcher(session: session, messageId: message.id)
                if app.settings.ui.showCosts, let u = message.usage {
                    Button { actions.info(message) } label: {
                        Text(usageText(u))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Color.qInk2)
                            .contentTransition(.numericText())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Usage: \(usageText(u)). Shows details")
                }
                Spacer(minLength: 8)
                FooterButton(symbol: justCopied ? "checkmark" : "square.on.square", label: justCopied ? "Copied" : "Copy",
                             tint: justCopied ? Color.qAccent : Color.qInk2, action: copyPlain)
                FooterButton(symbol: "arrow.clockwise", label: "Regenerate") {
                    Haptics.tap()
                    session.regenerate(message.id)
                }
                    .disabled(session.generating)
                moreMenu
            }
            .animation(Motion.quick, value: message.usage)
        } else {
            // A reply that failed before any words came still has its details and Delete.
            HStack {
                Spacer(minLength: 0)
                moreMenu
            }
        }
    }

    /// Everything a reply offers, at its foot.
    private var moreMenu: some View {
        Menu { ReplyMenuItems(session: session, message: message, actions: actions) } label: {
            Image(systemName: "ellipsis")
                .font(.footnote.weight(.semibold))
                .frame(width: 36, height: 32)
                .contentShape(.rect)
        }
        .foregroundStyle(Color.qInk2)
        .accessibilityLabel("More actions")
    }

    private func usageText(_ u: Usage) -> String {
        "\(Fmt.tokens(u.completionTokens)) tokens · \(Fmt.usd(u.costUsd, estimate: u.authoritative != true))"
    }

    /// The reply as the model wrote it, Markdown and all: headings, lists, tables, emphasis, links
    /// and code fences come across whole. The button itself confirms (a checkmark for a moment)
    /// rather than a toast over the chat.
    private func copyPlain() {
        UIPasteboard.general.string = message.content
        Haptics.tap()
        withAnimation(Motion.quick) { justCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(Motion.quick) { justCopied = false }
        }
    }
}

/// Images a model made: one large, or two to a row. Each is a fixed square, so the reply's height is
/// known before they load. Tap one to see it full screen and swipe through the rest.
private struct ReplyImages: View {
    let images: [Attachment]
    let onTap: (Attachment) -> Void

    var body: some View {
        if images.count == 1, let a = images.first {
            tile(a, side: 260)
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(Array(stride(from: 0, to: images.count, by: 2)), id: \.self) { i in
                    HStack(spacing: Space.s) {
                        tile(images[i], side: 136)
                        if i + 1 < images.count { tile(images[i + 1], side: 136) }
                    }
                }
            }
        }
    }

    private func tile(_ a: Attachment, side: CGFloat) -> some View {
        Button { onTap(a) } label: { AttachmentThumb(attachment: a, side: side) }
            .buttonStyle(.pressable)
            .accessibilityLabel("Image the model made")
            .accessibilityHint("Opens it full screen")
    }
}

/// A reply's text as one column of blocks. Each block is Equatable, so while a reply streams only
/// the block still being written is redrawn; enormous paragraphs are drawn in pieces, so no single
/// text view grows taller than the GPU will draw.
private struct ReplyBody: View {
    let blocks: [MDBlock]
    let design: Face
    let streaming: Bool
    let ink: Double
    /// The message and its length, which name its text in the caches.
    let key: String

    var body: some View {
        if streaming {
            let pieces = Self.pieces(blocks)
            VStack(alignment: .leading, spacing: Space.l) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { i, block in
                    MarkdownBlockView(block: block, design: design,
                                      caret: i == pieces.count - 1 && block.takesCaret, ink: ink)
                        .equatable()
                }
                if !(pieces.last?.takesCaret ?? false) {
                    StreamCaret()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Finished: its running text is selectable in place, across paragraphs.
            ReplyFlow(blocks: blocks, key: key, design: design, ink: ink)
        }
    }

    private static func pieces(_ blocks: [MDBlock]) -> [MDBlock] {
        guard blocks.contains(where: { if case .paragraph(let t) = $0 { return t.utf8.count > 2500 } else { return false } }) else {
            return blocks
        }
        var out: [MDBlock] = []
        for b in blocks {
            if case .paragraph(let t) = b, t.utf8.count > 2500 {
                out += TextChunks.split(t, maxChars: 2500).map { MDBlock.paragraph($0) }
            } else {
                out.append(b)
            }
        }
        return out
    }
}

private struct ReplyMenuItems: View {
    let session: ChatSession
    let message: Message
    let actions: MessageActions

    var body: some View {
        Section {
            Button {
                UIPasteboard.general.string = message.content
                Haptics.tap()
            } label: { Label("Copy", systemImage: "square.on.square") }
            Button {
                UIPasteboard.general.string = PlainText.from(markdown: message.content)
                Haptics.tap()
            } label: { Label("Copy as plain text", systemImage: "textformat") }
            Button { actions.selectText(message) } label: { Label("Select text", systemImage: "selection.pin.in.out") }
        }
        Section {
            Button { session.regenerate(message.id) } label: { Label("Regenerate", systemImage: "arrow.clockwise") }
                .disabled(session.generating)
            Button { actions.regenerateWith(message) } label: { Label("Regenerate with…", systemImage: "cpu") }
                .disabled(session.generating)
            if message.status == .interrupted || message.error?.code == "length" {
                Button { session.continueReply(message.id) } label: { Label("Continue", systemImage: "text.append") }
                    .disabled(session.generating)
            }
            if !session.chat.isIncognito {
                Button { actions.branch(message) } label: { Label("Branch into a new chat", systemImage: "arrow.triangle.branch") }
                    .disabled(!session.persisted)
                Button(action: actions.exportPDF) { Label("Export as PDF", systemImage: "doc.richtext") }
                    .disabled(!session.persisted)
            }
            Button(action: actions.shareThread) { Label("Share as Markdown", systemImage: "square.and.arrow.up") }
        }
        Section {
            Button { actions.info(message) } label: { Label("Tokens, cost & request", systemImage: "info.circle") }
            Button(role: .danger) { actions.delete(message) } label: { Label("Delete", systemImage: "trash") }
                .disabled(session.generating)
        }
    }
}

private struct FooterButton: View {
    let symbol: String
    let label: String
    var tint: Color = .qInk2
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote.weight(.medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .foregroundStyle(tint)
        .accessibilityLabel(label)
    }
}

/// ‹ 2/3 › between regenerated replies or edited prompts, shown only when there is more than one.
struct SiblingSwitcher: View {
    let session: ChatSession
    let messageId: String

    var body: some View {
        let info = session.siblingInfo(messageId)
        if info.count > 1 {
            HStack(spacing: Space.xxs) {
                Button {
                    Haptics.selection()
                    withAnimation(Motion.quick) { session.switchBranch(messageId, by: -1) }
                } label: {
                    Image(systemName: "chevron.left").frame(width: 28, height: 28).contentShape(.rect)
                }
                .disabled(info.index == 0 || session.generating)
                .accessibilityLabel("Previous version")
                Text("\(info.index + 1)/\(info.count)")
                    .font(.caption.monospacedDigit())
                    .contentTransition(.numericText())
                Button {
                    Haptics.selection()
                    withAnimation(Motion.quick) { session.switchBranch(messageId, by: 1) }
                } label: {
                    Image(systemName: "chevron.right").frame(width: 28, height: 28).contentShape(.rect)
                }
                .disabled(info.index >= info.count - 1 || session.generating)
                .accessibilityLabel("Next version")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.qInk2)
            .buttonStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Version \(info.index + 1) of \(info.count)")
        }
    }
}

// MARK: - Reasoning

private struct ReasoningView: View {
    let text: String
    let thinking: Bool
    let streaming: Bool
    let tokens: Int
    let cost: Double?
    let expandedByDefault: Bool
    /// Where a choice made by hand is kept, so the trace comes back as it was left when the reply
    /// is built again (scrolled away and back).
    let session: ChatSession
    let messageId: String
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var userChoice: Bool?

    init(text: String, thinking: Bool, streaming: Bool, tokens: Int, cost: Double?,
         expandedByDefault: Bool, session: ChatSession, messageId: String) {
        self.text = text
        self.thinking = thinking
        self.streaming = streaming
        self.tokens = tokens
        self.cost = cost
        self.expandedByDefault = expandedByDefault
        self.session = session
        self.messageId = messageId
        _userChoice = State(initialValue: session.reasoningOpen[messageId])
    }

    var body: some View {
        // Open while the model is thinking; once the answer starts it folds away unless the user
        // prefers traces open. A tap overrides both.
        let isOpen = userChoice ?? (thinking || expandedByDefault)
        VStack(alignment: .leading, spacing: Space.s) {
            if text.isEmpty {
                Label("Reasoned with \(Fmt.tokens(tokens)) tokens · the provider didn't return the trace", systemImage: "brain")
                    .font(.caption)
                    .foregroundStyle(Color.qInk2)
            } else {
                Button {
                    // In one step, not animated: the row's cell takes its new height in the same
                    // frame, so the trace never slides against a cell that has already changed size.
                    // Only the chevron turns.
                    userChoice = !isOpen
                    session.reasoningOpen[messageId] = !isOpen
                    Haptics.selection()
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "brain")
                            .symbolEffect(.pulse, options: .repeating, isActive: thinking && !reduceMotion)
                        Text(thinking ? "Thinking" : "Reasoning")
                            .fontWeight(.medium)
                        if tokens > 0 {
                            Text("· \(Fmt.tokens(tokens)) tokens\(costSuffix)")
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .animation(reduceMotion ? nil : Motion.quick, value: isOpen)
                    }
                    .font(.footnote)
                    .foregroundStyle(thinking ? Color.qAccent : Color.qInk2)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")

                if isOpen {
                    ChunkedText(text: shown)
                        .font(.footnote)
                        .lineSpacing(2)
                        .foregroundStyle(Color.qInk2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, Space.m)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(thinking ? Color.qAccent.opacity(0.6) : Color.qRule).frame(width: 2)
                        }
                        .transition(.opacity)
                }
            }
        }
        .onChange(of: streaming) { _, nowStreaming in
            if nowStreaming {
                userChoice = nil
                session.reasoningOpen[messageId] = nil
            }
        }
    }

    /// While the model is still thinking, the trace shows its latest stretch, like a window onto it;
    /// redrawing the whole of a long trace many times a second is what made scrolling stutter. All
    /// of it is there once the reply is done.
    private var shown: String {
        guard streaming, text.utf8.count > 2400 else { return text }
        return "…" + String(text.suffix(2000))
    }

    private var costSuffix: String {
        guard app.settings.ui.showCosts, let cost, cost > 0 else { return "" }
        return " · \(Fmt.usd(cost))"
    }
}

/// Before the first token: the Quire cursor, breathing; or a retry countdown.
private struct WaitingIndicator: View {
    let retryAt: Double?
    let reason: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let retryAt {
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                let s = max(0, Int(((retryAt - ctx.date.timeIntervalSince1970 * 1000) / 1000).rounded(.up)))
                let suffix = reason.map { " · " + String($0.prefix(80)) } ?? ""
                Label {
                    Text("Retrying in \(s)s" + suffix)
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "arrow.clockwise")
                }
                .font(.footnote)
                .foregroundStyle(Color.qAccent)
            }
        } else {
            // Pulses on a loop of its own, so the pulse can't catch the thread moving around it.
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.qAccent)
                .frame(width: 8, height: 18)
                .phaseAnimator(reduceMotion ? [false] : [false, true]) { view, dimmed in
                    view.opacity(dimmed ? 0.25 : 1)
                } animation: { _ in .easeInOut(duration: 0.6) }
                .accessibilityLabel("Waiting for the first token")
        }
    }
}

// MARK: - Notices

private struct InlineNotice<Actions: View>: View {
    let text: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: Space.m) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.qInk2)
            HStack(spacing: Space.s) { actions() }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }
}

private struct ErrorCard: View {
    let message: Message
    let onRetry: () -> Void
    let onModel: () -> Void
    let onKey: () -> Void
    let onRouting: () -> Void
    let busy: Bool

    private var code: String { message.error?.code ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Label {
                Text(code.isEmpty || code == "unknown" ? "Request failed" : "Request failed (\(code))")
                    .fontWeight(.semibold)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.subheadline)
            .foregroundStyle(Color.qDanger)

            Text(message.error?.message ?? "Something went wrong.")
                .font(.footnote)
                .foregroundStyle(Color.qInk)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Space.s) {
                if code == "401" {
                    Button("Fix API key", action: onKey).buttonStyle(.borderedProminent)
                }
                if code == "402" {
                    Link("Add credits", destination: URL(string: "https://openrouter.ai/settings/credits")!)
                        .buttonStyle(.borderedProminent)
                }
                if code != "401" && code != "403" {
                    Button("Retry", action: onRetry).buttonStyle(.bordered).disabled(busy)
                }
                if code != "401" && code != "402" {
                    Button("Different model", action: onModel).buttonStyle(.bordered).disabled(busy)
                }
                if ["502", "408", "504", "503"].contains(code) {
                    Button("Routing", action: onRouting).buttonStyle(.bordered)
                }
            }
            .font(.footnote.weight(.semibold))
            .controlSize(.small)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: Radius.m)
    }
}
