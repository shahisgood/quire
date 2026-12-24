import SwiftUI
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// The message box, after Claude's. At rest it folds down to one line, attach, the prompt, and
/// (while a reply is coming) stop, beside the chat's circle and down by the home indicator.
/// Tap it and it opens out to the full width as it rises with the keyboard: the text on
/// top; underneath, attach, the model with its thinking level, and a send button that only arrives
/// once there's something to send. The same text view serves both, so
/// the tap that opens it is the tap that brings up the keyboard.
struct ComposerView: View {
    let session: ChatSession
    let openModels: () -> Void
    let openSettings: () -> Void
    let onFocus: () -> Void
    /// Quire's own windows, which the attach and model buttons open, shared with the chat screen
    /// that draws them.
    let panels: ChatPanels
    var onFocusChange: (Bool) -> Void = { _ in }
    /// The box's own height (not the room around it), whenever it changes.
    var onBoxHeight: (CGFloat) -> Void = { _ in }
    @Environment(AppModel.self) private var app
    @Environment(ChromeState.self) private var chrome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var text = ""
    @State private var attachments: [Attachment] = []
    /// The strip of photos that rises above the box while + is held, and what's ticked in it, by
    /// photo, in the order ticked: those go into the message as the strip goes, so the box doesn't
    /// grow under your finger.
    @State private var photoRow = false
    @State private var rowPicked: [String] = []
    /// Photos already in the message, unticked in the strip: they come out as the strip goes,
    /// for the same reason.
    @State private var rowDropped: [String] = []
    /// The photo in the strip under a finger that has slid up from + (see `attachMenu`).
    @State private var lifted: String? = nil
    @State private var stripFrames = StripFrames()
    /// When the strip last went, on the clock of `CACurrentMediaTime`: a tap on + that ends in the
    /// same moment is the hold's own lift, not a tap to open the list.
    @State private var rowClosed: TimeInterval = 0
    /// A finger is still on + after a hold, sliding: the box keeps hold of it until it lifts.
    @GestureState private var plusDown = false
    /// The photo grid under the box, in the keyboard's place: each photo ticked there goes into
    /// the message at once and comes out as it's unticked.
    @State private var photoGrid = false
    @State private var gridTall = false
    /// The photos from the library in the message, or on their way into it, by photo, in the
    /// order ticked in the strip or the grid. Kept for as long as they're in the message, so the
    /// grid and the strip show them ticked and numbered however often they're opened, and a photo
    /// already in goes in only once (see `PhotoPick`).
    @State private var photoOrder: [String] = []
    @State private var photoPicks: [String: PhotoPick] = [:]
    /// Apple's own picker, for its search, or for anyone who'd rather Quire didn't see their photos.
    @State private var applePicker = false
    @State private var appleItems: [PhotosPickerItem] = []
    /// The box's own height, for the grid to know how tall it may grow with the box riding on it.
    @State private var boxHeight: CGFloat = ChromeMetrics.height
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var attachNote: String? = nil
    @State private var loadingAttachments = 0
    @State private var focused = false
    /// Where VoiceOver goes once one of the box's windows closes: the button it came from.
    @AccessibilityFocusState private var windowButton: ChatPanel?
    /// The writing space is open: the box's own text field stands aside meanwhile.
    @State private var writing = false
    /// Where the caret was in the box as the writing space opened, for it to open there too.
    @State private var writingSelection: NSRange? = nil
    /// How many lines the text runs to, for the expand button.
    @State private var lines: CGFloat = 1
    @Namespace private var writingSpace
    /// The model, arriving a beat after the box starts to open (see `body`).
    @State private var controlsShown = false
    /// The home indicator's inset, which the box sits down into while the keyboard is away.
    @State private var homeInset = HomeIndicator.inset
    /// Synchronous access to the text view so tapping anywhere on the folded bar raises the
    /// keyboard on the same frame the box starts to open.
    @State private var textHandle = ComposerTextHandle()
    @Namespace private var bar

    private var trimmedEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSend: Bool { !session.generating && loadingAttachments == 0 && (!trimmedEmpty || !attachments.isEmpty) }
    private var model: ORModel? { session.model }
    /// The round button exists only while it has a job: sending what's typed, or stopping a reply.
    private var showsAction: Bool { session.generating || !trimmedEmpty || !attachments.isEmpty }
    /// The open box's inner margin: its corner radius less a round button's. Open, it's also the
    /// space either side of the box, so the box runs nearly edge to edge.
    private static let inset = Radius.composer - Size.control / 2

    /// Folded, the margin round the round buttons, so the bar stands exactly as tall as the
    /// circle beside it and the two read as one line.
    private static let foldedPad: CGFloat = (ChromeMetrics.height - Size.control) / 2

    /// The space under the box. Typing, it sits just above the keyboard. Otherwise, on a phone
    /// with a home indicator, it reaches down into that inset to stand level with the circle
    /// beside it; on one without (or in a window with nothing below), it keeps a small margin.
    private var bottomSpace: CGFloat {
        guard !wide, homeInset > ChromeMetrics.restBottom - Space.s else { return Space.s }
        return ChromeMetrics.restBottom - homeInset
    }

    /// The box takes the whole width while you type, and over the photo grid: the chat's circle
    /// steps down out of its way.
    private var wide: Bool { focused || photoGrid }

    /// Folded to one line: nothing typed, attached or quoted, nothing to say, and the keyboard away.
    private var collapsed: Bool {
        !focused && text.isEmpty && attachments.isEmpty && loadingAttachments == 0 && noteText == nil && session.quote == nil
            && panels.open != .model && panels.open != .levels
    }

    /// How the box opens out and folds, critically damped to match the keyboard's rise and
    /// slightly quicker on the way back down.
    static func focusAnimation(opening: Bool = true, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.18) }
        return opening ? Motion.morph : Motion.morphOut
    }

    private func focus(_ on: Bool) {
        guard focused != on else { return }
        withAnimation(Self.focusAnimation(opening: on, reduceMotion: reduceMotion)) { focused = on }
    }

    var body: some View {
        VStack(spacing: 0) {
            if photoRow {
                photoRowView
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .bottomLeading).combined(with: .opacity))
            }
            box
            if photoGrid {
                photoGridView
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.34, bounce: 0.1), value: photoRow)
        // The grid comes and goes on the box's own springs, the ones the chat above follows a
        // change of the box's height on, so the box rides the grid down and the chat comes with it
        // in step, rather than the chat landing first and the grid trailing after.
        .animation(reduceMotion ? .easeOut(duration: 0.15) : (photoGrid ? Motion.morph : Motion.morphOut), value: photoGrid)
        // Put away with a tap anywhere else (see `ChatView`), and with the chat.
        .onChange(of: photoRow) { _, up in chrome.photoRow = up }
        .onChange(of: chrome.photoRow) { _, up in if !up && photoRow { closeRow() } }
        .onChange(of: photoGrid) { _, up in chrome.photoGrid = up }
        .onChange(of: chrome.photoGrid) { _, up in if !up && photoGrid { closeGrid() } }
        .onDisappear { if photoRow { closeRow() } }
        // A touch on + that the system took away ends without a lift: no photo stays raised.
        .onChange(of: plusDown) { _, down in if !down, lifted != nil { lifted = nil } }
        // Typed into while the strip is up (the keyboard can stay), the strip goes.
        .onChange(of: text) { if photoRow { closeRow() } }
        .photosPicker(isPresented: $applePicker, selection: $appleItems, maxSelectionCount: 10,
                      selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .automatic)
        .onChange(of: appleItems) { _, items in
            guard !items.isEmpty else { return }
            appleItems = []
            Task { await loadPhotos(items) }
        }
    }

    @ViewBuilder
    private var box: some View {
        let layout = collapsed
            ? AnyLayout(HStackLayout(alignment: .center, spacing: Space.s))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        VStack(alignment: .leading, spacing: 0) {
            if !attachments.isEmpty || loadingAttachments > 0 {
                attachmentStrip
                    .padding(.bottom, Space.m)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if let note = noteText {
                noteRow(note)
                    .padding(.bottom, Space.s)
                    .transition(.opacity)
            }

            if let quote = session.quote {
                quoteRow(quote)
                    .padding(.bottom, Space.m)
                    .transition(.opacity)
            }

            layout {
                if collapsed {
                    attachMenu
                        .matchedGeometryEffect(id: "attach", in: bar)
                }
                textArea
                if collapsed {
                    if showsAction {
                        actionButton
                            .matchedGeometryEffect(id: "action", in: bar)
                            .transition(reduceMotion ? .opacity : .pop)
                    }
                } else {
                    // The row itself arrives as it is, so the attach and send buttons it carries
                    // travel down into it without dipping; the model inside it makes its own
                    // entrance. Folding, it all goes at once, and quickly.
                    controls
                        .transition(.asymmetric(insertion: .identity,
                                                removal: .opacity.animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.14))))
                }
            }
        }
        // Concentric with the box: open, the round buttons sit the box's radius less their own in
        // from its edge; folded, the box is a capsule around them.
        .padding(.horizontal, collapsed ? Self.foldedPad : Self.inset)
        .padding(.top, collapsed ? Self.foldedPad : Self.inset + Space.xs)
        .padding(.bottom, collapsed ? Self.foldedPad : Self.inset)
        // Folded, the glass answers a touch the moment it lands, as a native bar does.
        .glassEffect(.regular.interactive(collapsed), in: .rect(cornerRadius: Radius.composer, style: .continuous))
        .overlay {
            // A hairline that firms up while you're typing.
            RoundedRectangle(cornerRadius: Radius.composer, style: .continuous)
                .strokeBorder(Color.qInk.opacity(focused ? 0.16 : 0.07), lineWidth: 1)
                .allowsHitTesting(false)
        }
        // Folded, the whole bar is the place to tap, not just the line of text in it.
        .contentShape(.rect(cornerRadius: Radius.composer, style: .continuous))
        // Its span, for its windows to match: across only, so rising with the keyboard says nothing.
        .onGeometryChange(for: CGRect.self) { proxy in
            let f = proxy.frame(in: .named(ChatPanels.space))
            return CGRect(x: f.minX.rounded(), y: 0, width: f.width.rounded(), height: 0)
        } action: { panels.composer = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: {
            boxHeight = $0
            onBoxHeight($0)
        }
        // With one of its windows open, a tap anywhere on the box but its buttons closes the
        // window, as a tap on the chat does: the veil that takes those lies under the box.
        .gesture(TapGesture().onEnded {
            if panels.open != nil {
                panels.close()
                return
            }
            // The hold that raised the strip ends in a tap of its own: not one to open the box.
            guard !photoRow else { return }
            focus(true)
            if !writing { textHandle.focus() }
        }, including: collapsed || panels.open != nil ? .all : .subviews)
        // Away from the keyboard the box sits beside the chat's circle; typing, the circle steps
        // down and the box takes the whole width.
        // While the photo strip is up the box goes soft under it, and a tap on it (or anywhere
        // along the foot) puts the strip away.
        .blur(radius: photoRow && !reduceMotion ? 5 : 0)
        .opacity(photoRow ? 0.55 : 1)
        // Soft, the box takes a tap only to put the strip away, once the finger that raised the
        // strip has lifted. A cover does that rather than turning the box's touches off, which
        // took the keyboard with them and folded an open box down under the strip.
        .overlay {
            if photoRow && !plusDown {
                Color.clear
                    .contentShape(.rect(cornerRadius: Radius.composer, style: .continuous))
                    .onTapGesture { closeRow() }
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, wide ? Self.inset : ChromeMetrics.besideCircle)
        .padding(.trailing, wide ? Self.inset : ChromeMetrics.side)
        .padding(.bottom, bottomSpace)
        .background {
            if photoRow {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { closeRow() }
            }
        }
        .background { HomeIndicator.Probe(inset: $homeInset) }
        .animation(Self.focusAnimation(opening: !collapsed, reduceMotion: reduceMotion), value: collapsed)
        .animation(Self.focusAnimation(opening: focused, reduceMotion: reduceMotion), value: focused)
        .animation(reduceMotion ? nil : Motion.quick, value: attachments)
        .animation(reduceMotion ? nil : Motion.quick, value: noteText)
        .animation(reduceMotion ? nil : Motion.quick, value: session.quote)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Motion.bouncy, value: showsAction)
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                onFocus()
                // The keyboard takes the grid's place, and a window's.
                if photoGrid { closeGrid() }
                if panels.open != nil { panels.close() }
            }
        }
        .onChange(of: wide) { _, isWide in onFocusChange(isWide) }
        .onChange(of: collapsed) { _, folded in
            // The Arrival modifier drives its own short enter/exit curve so interrupting a fold or
            // open mid-way turns round immediately without a leftover delay.
            controlsShown = !folded
        }
        .onAppear {
            text = session.draft
            controlsShown = !collapsed
            // Said again whenever the box is seen, as after Camera or the writing space, which
            // cover the chat for a while.
            onFocusChange(wide)
        }
        // A passage quoted from a message: the box opens on it, ready for the question.
        .onChange(of: session.quote) { _, quote in
            if quote != nil { focus(true) }
        }
        // What the attach window asked for, once it has closed.
        .onChange(of: panels.request) { _, request in
            guard let request else { return }
            panels.request = nil
            switch request {
            case .photos: openGrid()
            case .camera: showCamera = true
            case .files: showFiles = true
            case .paste: pasteImage()
            }
        }
        // A window that closes hands VoiceOver back to the button that opened it, as a menu does.
        // One that gives way to another hands it on to that one instead (see `PanelCard`).
        .onChange(of: panels.open) { old, open in
            guard open == nil, let old, old != .context, UIAccessibility.isVoiceOverRunning else { return }
            Task {
                // A beat, so VoiceOver has let go of the window before focus moves.
                try? await Task.sleep(for: .milliseconds(120))
                guard panels.open == nil else { return }
                windowButton = old
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: allowedFileTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await loadFiles(urls) }
            case .failure(let e): attachNote = e.localizedDescription
            }
        }
        // Room to write at length, grown from the expand button.
        .fullScreenCover(isPresented: $writing, onDismiss: {
            // Back in the box, with the keyboard, at the end of what was written.
            focus(true)
        }) {
            WritingSpace(text: $text, placeholder: placeholder, face: typedFace, theme: app.settings.ui.colorTheme,
                         selection: writingSelection,
                         attachments: attachments.count, canSend: canSend,
                         onSend: {
                             send()
                             // Gone: the box is empty again, and the space closes.
                             guard trimmedEmpty && attachments.isEmpty else { return false }
                             writing = false
                             return true
                         },
                         onPasteImage: { img in
                             Task { await add { try await AttachmentMaker.image(img, name: "pasted.jpg") } }
                         },
                         onClose: { writing = false })
                .navigationTransition(.zoom(sourceID: "write", in: writingSpace))
                // The zoom brings its own swipe down and pinch to close, which can take drags
                // meant for the text (a selection pulled down the page, a held finger moving the
                // caret) and the three-finger pinches that copy and paste. The space closes from
                // its button instead.
                .interactiveDismissDisabled()
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                Task { await add { try await AttachmentMaker.image(img, name: "photo.jpg") } }
            }
            .ignoresSafeArea()
        }
    }

    /// The prompt and the text you type, one line folded, growing to eight open.
    private var textArea: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(.body, design: typedFace))
                    .foregroundStyle(Color.qInk2.opacity(0.85))
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // A hardware keyboard's Return sends (Shift+Return for a new line), like the PWA's
            // "send on Enter". The on-screen keyboard always inserts a line.
            ComposerTextView(text: $text, focused: $focused,
                             chatId: session.chat.id,
                             handle: textHandle,
                             sendOnHardwareReturn: app.settings.ui.sendOnEnter,
                             hint: placeholder,
                             face: typedFace,
                             theme: app.settings.ui.colorTheme,
                             onSend: send,
                             onPasteImage: { img in
                                 Task { await add { try await AttachmentMaker.image(img, name: "pasted.jpg") } }
                             },
                             onLines: { lines = $0 },
                             paused: writing,
                             // Open, a gutter is kept for the expand button whether it shows or
                             // not, so the text never re-wraps the moment it arrives; the view
                             // reaches on to the box's edge, so its scroll bar runs down that.
                             trailingRoom: collapsed ? 0 : Self.expandGutter + Self.reach,
                             indicatorTop: collapsed ? 0 : Self.expandGutter - Space.xs)
                .padding(.trailing, collapsed ? 0 : -Self.reach)
        }
        // Keeps the prompt and the text view moving as one piece while the box opens and folds.
        .geometryGroup()
        .overlay(alignment: .topTrailing) {
            // Always here, and faded rather than added, so it's there to grow the space out of.
            expandButton
                .opacity(expandable ? 1 : 0)
                .allowsHitTesting(expandable)
                .animation(reduceMotion ? nil : Motion.quick, value: expandable)
        }
        .overlay {
            // The text takes its own touches, so while a window is open something else stands over
            // it: a tap there closes the window and leaves the keyboard as it was.
            if panels.open != nil {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { panels.close() }
                    .accessibilityHidden(true)
            }
        }
        // Open, the text starts a standard space in from the box's edge.
        .padding(.horizontal, collapsed ? Space.xxs : Space.l - Self.inset)
        .padding(.bottom, collapsed ? 0 : Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: text) { _, new in session.saveDraft(new) }
    }

    /// The room kept beside the text for the expand button.
    private static let expandGutter: CGFloat = 30

    /// How far the open text view reaches past the text's margin: to just inside the box's edge,
    /// where a scroll bar belongs.
    private static let reach: CGFloat = (Space.l - inset) + inset - Space.xs

    /// A message long enough to want more room: past a couple of lines, with the box open.
    private var expandable: Bool { !collapsed && lines > 2.5 }

    /// Opens the writing space, after ChatGPT's: the same words, the whole screen.
    private var expandButton: some View {
        Button {
            Haptics.selection()
            panels.close()
            writingSelection = textHandle.view?.selectedRange
            focus(false)
            writing = true
        } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.qInk2)
                .frame(width: 30, height: 30)
                .reach(top: 8, leading: 6, bottom: 6, trailing: 8)
        }
        .buttonStyle(.plain)
        .matchedTransitionSource(id: "write", in: writingSpace)
        .padding(.top, -6)
        .padding(.trailing, -6)
        .accessibilityLabel("Write at length")
        .accessibilityHint("Opens the message on the whole screen")
    }

    /// What you type is set in Allo when that's the typeface; otherwise in SF Pro.
    private var typedFace: Face { app.settings.ui.typedFace }

    private var placeholder: String {
        if session.quote != nil { return "Ask about this…" }
        if session.chat.isIncognito { return "Incognito message" }
        return session.path.isEmpty ? "Ask anything" : "Reply…"
    }

    // MARK: Bottom row

    private var controls: some View {
        HStack(spacing: Space.s) {
            attachMenu
                .matchedGeometryEffect(id: "attach", in: bar)
            HStack(spacing: 6) {
                modelMenu
                levelsMenu
            }
            .modifier(Arrival(shown: controlsShown, reduceMotion: reduceMotion))
            Spacer(minLength: 4)
            if showsAction {
                actionButton
                    .matchedGeometryEffect(id: "action", in: bar)
                    .transition(reduceMotion ? .opacity : .pop)
            }
        }
    }

    // MARK: Attach

    /// Always here, and opens Quire's attach window. A model that doesn't list image input still
    /// gets the choice, with a note there saying so, rather than a button that silently disappears.
    /// The plus turns to a cross while the window is open, so the same button closes it.
    private var attachMenu: some View {
        let open = panels.open == .attach
        return Button {
            // The tap a hold ends in, with the strip up or gone as the finger lifted. Judged by the
            // strip rather than remembered from the hold, so nothing is left behind to swallow a
            // later tap.
            rigNote("+ tapped, strip \(photoRow), window \(panels.open.map { "\($0)" } ?? "none")")
            guard !photoRow, CACurrentMediaTime() - rowClosed > 0.25 else { return }
            Haptics.selection()
            panels.toggle(.attach)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.qInk)
                .rotationEffect(.degrees(open ? 45 : 0))
                .frame(width: Size.control, height: Size.control)
                .background(Color.qInk.opacity(open ? 0.14 : 0.08), in: .circle)
                .reach(top: 9, leading: 10, bottom: 10, trailing: collapsed ? 4 : 3)
                .animation(reduceMotion ? nil : (open ? .spring(duration: 0.34, bounce: 0.12) : .spring(duration: 0.24, bounce: 0)), value: open)
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        // Held, your latest photos rise above the box in a strip; slide up onto one and let go,
        // and it goes in. Alongside the button's own tap rather than in place of it, so a quick tap
        // is always the button's.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35)
                .onEnded { _ in holdPlus() }
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .updating($plusDown) { _, down, _ in down = true }
                .onChanged { value in
                    if case .second(true, let drag?) = value { slide(to: drag.location) }
                }
                .onEnded { value in
                    if case .second(true, _) = value { dropOnStrip() }
                }
        )
        // Where the attach window grows out of.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panels.origins[.attach] = $0 }
        .accessibilityLabel(open ? "Close attach" : "Attach")
        .accessibilityHint(open ? "" : "Photos, camera, files, the project, web search and memory. Hold for your latest photos, and slide onto one to add it")
        .accessibilityAction(named: Text("Latest photos")) { holdPlus() }
        .accessibilityFocused($windowButton, equals: .attach)
    }

    /// What's going with the message, along the top of the box. The row runs the box's whole
    /// width, so a long one scrolls out to its edges and fades there rather than stopping short at
    /// the margin; at rest, each piece sits the margin in, its corners concentric with the box's.
    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(attachments) { a in pendingChip(a) }
                if loadingAttachments > 0 {
                    ProgressView()
                        .frame(width: Self.chip, height: Self.chip)
                        .background(Color.qInk.opacity(0.06), in: .rect(cornerRadius: Radius.composerInner, style: .continuous))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .accessibilityLabel("Adding an attachment")
                }
            }
        }
        .contentMargins(.horizontal, Self.inset, for: .scrollContent)
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.inset)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.inset)
            }
        }
        .padding(.horizontal, -Self.inset)
    }

    /// An attachment's side, square: two round buttons' worth less a little.
    private static let chip: CGFloat = 64

    // MARK: Photos

    /// The strip that rises above the box while + is held: your latest photos, to tick, or to slide
    /// onto from + (see `PhotoStrip`). What's ticked goes into the message as the strip goes, with
    /// a tap anywhere else; meanwhile the box and the circle beside it go soft. Photos already in
    /// the message show ticked, and come out as the strip goes if they're unticked.
    private var photoRowView: some View {
        PhotoStrip(picked: photoOrder.filter { !rowDropped.contains($0) } + rowPicked, lifted: lifted,
                   frames: stripFrames, toggle: toggleRow,
                   pickFromPhotos: {
                       closeRow()
                       applePicker = true
                   },
                   allPhotos: {
                       closeRow()
                       openGrid()
                   })
            .padding(.horizontal, Self.inset)
            .padding(.bottom, Space.s)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Latest photos")
            .accessibilityAction(.escape) { closeRow() }
    }

    /// The photo grid under the box, in the keyboard's place (see `PhotoGridPanel`).
    private var photoGridView: some View {
        PhotoGridPanel(tall: $gridTall, restHeight: Self.gridHeight, tallHeight: gridTallHeight, bottomInset: homeInset,
                       picked: photoOrder, full: photoOrder.count >= Self.photoLimit,
                       toggle: toggleGrid, close: closeGrid, searchPhotos: { applePicker = true })
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Photos")
            .accessibilityAction(.escape) { closeGrid() }
    }

    /// About a keyboard's height, so the box sits where it would if you were typing.
    private static let gridHeight: CGFloat = 300
    /// As many photos as go in at once from the strip or the grid.
    private static let photoLimit = 10

    /// Pulled up, the grid stops where the box, riding on top of it, still sits clear of the
    /// chat's bar.
    private var gridTallHeight: CGFloat {
        let window = HomeIndicator.window
        let screen = window?.bounds.height ?? 800
        let top = window?.safeAreaInsets.top ?? 59
        return max(Self.gridHeight, screen - top - 64 - boxHeight - Space.s - homeInset)
    }

    /// + held: the strip of photos rises over the box, and the grid and any window give way. The
    /// box itself stays as it was, keyboard and all, so nothing under the finger moves.
    private func holdPlus() {
        rigNote("+ held")
        Haptics.tap()
        panels.close()
        if photoGrid { closeGrid() }
        rowPicked = []
        rowDropped = []
        lifted = nil
        PhotoLibrary.shared.refresh()
        photoRow = true
    }

    /// The strip goes, and what was ticked in it goes into the message, in the order ticked, and
    /// what was unticked comes out.
    private func closeRow() {
        lifted = nil
        guard photoRow else { return }
        rowClosed = CACurrentMediaTime()
        let ids = rowPicked
        let dropped = rowDropped
        rowPicked = []
        rowDropped = []
        photoRow = false
        for id in dropped { takeOut(id) }
        var loads: [(String, PhotoPick)] = []
        for id in ids where !photoOrder.contains(id) {
            photoOrder.append(id)
            if let pick = photoPicks[id] {
                // Unticked a moment ago and still on its way: simply wanted again.
                pick.wanted = true
            } else {
                let pick = PhotoPick()
                photoPicks[id] = pick
                loads.append((id, pick))
            }
        }
        guard !loads.isEmpty else { return }
        let queued = loads
        // One after another, so they arrive in the order ticked.
        Task {
            for (id, pick) in queued { await addPhoto(id, pick: pick) }
        }
    }

    /// How many photos the message will hold as the strip goes.
    private var stripCount: Int { photoOrder.count - rowDropped.count + rowPicked.count }

    /// A photo in the strip ticked or unticked, to go in or come out as the strip goes, so the box
    /// doesn't change under your finger.
    private func toggleRow(_ asset: PHAsset) {
        let id = asset.localIdentifier
        if let i = rowPicked.firstIndex(of: id) {
            rowPicked.remove(at: i)
        } else if photoOrder.contains(id), !rowDropped.contains(id) {
            rowDropped.append(id)
        } else if stripCount < Self.photoLimit {
            if let i = rowDropped.firstIndex(of: id) { rowDropped.remove(at: i) } else { rowPicked.append(id) }
        } else {
            atLimit()
            return
        }
        Haptics.selection()
    }

    /// A finger slid up from + after the hold: the photo under it rises to meet it.
    private func slide(to point: CGPoint) {
        guard photoRow else { return }
        let found = stripFrames.photo(at: point)
        guard found != lifted else { return }
        lifted = found
        if found != nil { Haptics.selection() }
    }

    /// The finger lifts. Over a photo, that photo goes in with any already ticked, and the strip
    /// goes; anywhere else, the strip stays up to be picked from.
    private func dropOnStrip() {
        guard photoRow, let id = lifted else {
            lifted = nil
            return
        }
        lifted = nil
        let ticked = rowPicked.contains(id) || (photoOrder.contains(id) && !rowDropped.contains(id))
        if !ticked {
            if stripCount < Self.photoLimit {
                if let i = rowDropped.firstIndex(of: id) { rowDropped.remove(at: i) } else { rowPicked.append(id) }
            } else {
                atLimit()
            }
        }
        closeRow()
    }

    private func openGrid() {
        focus(false)
        gridTall = false
        PhotoLibrary.shared.refresh()
        photoGrid = true
    }

    /// Put away, the grid leaves what was ticked in the message, ticked still for the next time
    /// it's opened. It goes at the height it had: made short again on its way out, it shrank as it
    /// fell. It opens short whatever it was (see `openGrid`).
    private func closeGrid() {
        guard photoGrid else { return }
        photoGrid = false
    }

    /// A photo in the grid ticked or unticked: ticked, it goes into the message at once; unticked,
    /// it comes out.
    private func toggleGrid(_ asset: PHAsset) {
        let id = asset.localIdentifier
        if photoOrder.contains(id) {
            Haptics.selection()
            takeOut(id)
            return
        }
        guard photoOrder.count < Self.photoLimit else {
            atLimit()
            return
        }
        withAnimation(reduceMotion ? nil : Motion.quick) { photoOrder.append(id) }
        if let pick = photoPicks[id] {
            // Unticked and ticked again before it had landed: simply wanted again.
            pick.wanted = true
            return
        }
        let pick = PhotoPick()
        photoPicks[id] = pick
        Task { await addPhoto(id, pick: pick) }
    }

    /// A photo unticked comes out of the message: at once if it has landed, or as it lands if it's
    /// still on its way, its record kept until then so that ticking it again meanwhile doesn't load
    /// it twice.
    private func takeOut(_ id: String) {
        withAnimation(reduceMotion ? nil : Motion.quick) { photoOrder.removeAll { $0 == id } }
        guard let pick = photoPicks[id] else { return }
        pick.wanted = false
        guard let aid = pick.attachment else { return }
        photoPicks[id] = nil
        withAnimation(reduceMotion ? nil : Motion.quick) { attachments.removeAll { $0.id == aid } }
    }

    /// A photo ticked in the strip or the grid, into the message, in its place among the others in
    /// the order ticked, however long each takes to load (from iCloud, say).
    private func addPhoto(_ id: String, pick: PhotoPick) async {
        let made = await add { try await PhotoLibrary.attachment(for: id) }
        // Still the record of this tick, as it should be while the photo is on its way.
        let current = photoPicks[id] === pick
        guard let made else {
            // It couldn't be read (the note says so): unticked, so the strip and the grid show
            // what's in the message.
            if current {
                photoPicks[id] = nil
                withAnimation(reduceMotion ? nil : Motion.quick) { photoOrder.removeAll { $0 == id } }
            }
            return
        }
        guard pick.wanted else {
            // Unticked while it loaded.
            if current { photoPicks[id] = nil }
            withAnimation(reduceMotion ? nil : Motion.quick) { attachments.removeAll { $0.id == made.id } }
            return
        }
        pick.attachment = made.id
        keepTickOrder()
    }

    /// Photos from the library sit in the message in the order they were ticked, as their numbers
    /// say: one that took longer to load than a photo ticked after it is put back in its place,
    /// and anything else in the message keeps its own.
    private func keepTickOrder() {
        var rank: [String: Int] = [:]
        for (i, id) in photoOrder.enumerated() {
            if let a = photoPicks[id]?.attachment { rank[a] = i }
        }
        let slots = attachments.indices.filter { rank[attachments[$0].id] != nil }
        let inOrder = slots.map { attachments[$0] }.sorted { rank[$0.id, default: 0] < rank[$1.id, default: 0] }
        guard zip(slots, inOrder).contains(where: { attachments[$0].id != $1.id }) else { return }
        withAnimation(reduceMotion ? nil : Motion.quick) {
            for (slot, a) in zip(slots, inOrder) { attachments[slot] = a }
        }
    }

    /// Ten at once: the rest wait for the next message.
    private func atLimit() {
        Haptics.warning()
        app.toasts.show("Up to \(Self.photoLimit) photos at a time", symbol: "photo.on.rectangle")
    }

    // MARK: Model and thinking

    /// The model by name. Opens your favourite models, with every model and the chat's settings
    /// beneath them.
    private var modelMenu: some View {
        let open = panels.open == .model
        return Button {
            Haptics.selection()
            panels.toggle(.model)
        } label: {
            HStack(spacing: Space.xs + 1) {
                Text(app.modelName(session.chat.modelId))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.qInk2)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, Space.m)
            .frame(height: Size.control)
            .modifier(PillSurface(open: open))
            .reach(top: 9, leading: 5, bottom: 10, trailing: 3)
            .animation(reduceMotion ? nil : (open ? .spring(duration: 0.34, bounce: 0.12) : .spring(duration: 0.24, bounce: 0)), value: open)
            .animation(Motion.quick, value: session.chat.modelId)
        }
        .buttonStyle(.pressable)
        // Where the model's window grows out of.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panels.origins[.model] = $0 }
        .accessibilityLabel("Model: \(app.modelName(session.chat.modelId))")
        .accessibilityHint("Your favourite models, every model, and this chat's settings")
        .accessibilityFocused($windowButton, equals: .model)
    }

    /// How hard the model thinks: a dial and the level's name (or the token budget it thinks to),
    /// for a model that thinks at all. Opens the thinking menu; a new level sweeps the dial round.
    @ViewBuilder
    private var levelsMenu: some View {
        if let t = ThinkingLevels(session: session) {
            let open = panels.open == .levels
            Button {
                Haptics.selection()
                panels.toggle(.levels)
            } label: {
                HStack(spacing: 5) {
                    if t.budget == nil {
                        ThinkingDial(fraction: t.fraction(of: t.selected), size: 18)
                    }
                    Text(t.word)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .contentTransition(.opacity)
                }
                .foregroundStyle(Color.qInk2)
                .padding(.horizontal, 10)
                .frame(height: Size.control)
                .modifier(PillSurface(open: open))
                .reach(top: 9, leading: 3, bottom: 10, trailing: 6)
                .animation(reduceMotion ? nil : (open ? .spring(duration: 0.34, bounce: 0.12) : .spring(duration: 0.24, bounce: 0)), value: open)
            }
            .buttonStyle(.pressable)
            // Where the thinking menu grows out of.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panels.origins[.levels] = $0 }
            .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
            .accessibilityLabel("Thinking")
            .accessibilityValue(t.budget.map { "\(Fmt.tokens($0)) token budget" } ?? t.selected?.name ?? "The model's own level")
            .accessibilityHint("Choose how hard it thinks")
            .accessibilityFocused($windowButton, equals: .levels)
        }
    }

    // MARK: Notes

    private var capabilityNote: String? {
        guard let m = model else { return nil }
        if attachments.contains(where: { $0.kind == .image }) && !m.acceptsImages { return "\(m.shortName) doesn't list image input; this will likely fail." }
        if attachments.contains(where: { $0.kind == .file && !$0.isTextual }) && !m.acceptsFiles { return "\(m.shortName) may not read files; OpenRouter's parser may be used and billed." }
        return nil
    }

    private var noteText: String? {
        if let attachNote { return attachNote }
        if let c = capabilityNote { return c }
        if !app.connectivity.online { return "You're offline. Your draft is kept." }
        return nil
    }

    private func noteRow(_ note: String) -> some View {
        let isError = attachNote != nil
        let isCapability = !isError && capabilityNote != nil
        return HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : (isCapability ? "info.circle.fill" : "wifi.slash"))
            Text(note)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if isCapability {
                Button(action: openModels) {
                    Text("Switch model")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.qAccent)
                        .reach(top: 14, leading: 8, bottom: 14, trailing: 8)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.caption)
        .foregroundStyle(isError ? Color.qDanger : Color.qWarn)
        .padding(.horizontal, Space.s)
    }

    // MARK: Quote

    /// The passage being quoted, as it will read in your message: under a rule, a few lines of
    /// it, with a way to take it back out.
    private func quoteRow(_ quote: String) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Capsule()
                .fill(Color.qAccent)
                .frame(width: 3)
            Text(quote)
                .font(.system(.subheadline, design: typedFace))
                .foregroundStyle(Color.qInk2)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                session.quote = nil
                Haptics.tap()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.qInk2)
                    .frame(width: 28, height: 28)
                    .reach(top: 8, leading: 8, bottom: 8, trailing: 8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove quote")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Space.l - Self.inset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quoting: \(quote)")
    }

    /// Markdown's quote: each line of the passage behind "> ", then a blank line.
    private static func quoted(_ passage: String) -> String {
        passage.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> \($0)" }
            .joined(separator: "\n") + "\n\n"
    }

    private var allowedFileTypes: [UTType] {
        var t: [UTType] = [.pdf, .plainText, .commaSeparatedText, .json, .sourceCode]
        if let md = UTType(filenameExtension: "md") { t.append(md) }
        t.append(.image)
        return t
    }

    /// A photo as itself; a file as a small card with what it is and how big. Either has its
    /// cross on it, on glass, rather than hanging off its corner.
    @ViewBuilder
    private func pendingChip(_ a: Attachment) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.composerInner, style: .continuous)
        Group {
            if a.kind == .image, let img = ThumbnailCache.image(for: a) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.chip, height: Self.chip)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(Color.qInk.opacity(0.08), lineWidth: 1) }
                    .overlay(alignment: .topTrailing) { removeButton(a, onGlass: true).padding(Space.xs) }
            } else {
                fileChip(a, shape: shape)
            }
        }
        .transition(.scale(scale: 0.85).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(a.name)
    }

    /// "Report.pdf / PDF · 240 KB", beside a tile of its kind.
    private func fileChip(_ a: Attachment, shape: RoundedRectangle) -> some View {
        let ext = (a.name as NSString).pathExtension.uppercased()
        // Concentric: the tile sits as far in from the chip's edge as the chip's radius exceeds its own.
        let pad = (Self.chip - 40) / 2
        return HStack(spacing: Space.s) {
            Image(systemName: a.kind == .image ? "photo" : (a.mime == "application/pdf" ? "doc.richtext" : "doc.text"))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.qAccent)
                .frame(width: 40, height: 40)
                .background(Color.qAccent.opacity(0.14), in: .rect(cornerRadius: max(6, Radius.composerInner - pad), style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(a.name)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([ext.isEmpty ? nil : ext, a.size > 0 ? Fmt.bytes(a.size) : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(1)
            }
            .frame(maxWidth: 132, alignment: .leading)
            removeButton(a, onGlass: false)
        }
        .padding(.leading, pad)
        .padding(.trailing, Space.s)
        .frame(height: Self.chip)
        .background(Color.qInk.opacity(0.06), in: shape)
        .overlay { shape.strokeBorder(Color.qInk.opacity(0.06), lineWidth: 1) }
    }

    private func removeButton(_ a: Attachment, onGlass: Bool) -> some View {
        Button {
            // In the box's short animation, as the strip goes.
            withAnimation(reduceMotion ? nil : Motion.quick) {
                attachments.removeAll { $0.id == a.id }
                attachNote = nil
            }
            // Taken out here, it's unticked in the strip and the grid too.
            if let pid = photoPicks.first(where: { $0.value.attachment == a.id })?.key {
                photoPicks[pid] = nil
                photoOrder.removeAll { $0 == pid }
            }
            Haptics.tap()
        } label: {
            let mark = Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 22, height: 22)
            Group {
                if onGlass {
                    // Over a photo: a drop of dark glass, legible on light and dark pictures alike.
                    mark
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.3), in: .circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                } else {
                    mark
                        .foregroundStyle(Color.qInk2)
                        .background(Color.qInk.opacity(0.08), in: .circle)
                }
            }
            // A bigger target than it looks: over a photo, down and in from its corner; in a
            // file's card, the end of the card.
            .reach(top: onGlass ? 4 : 21, leading: 14, bottom: onGlass ? 16 : 21, trailing: 8)
        }
        .buttonStyle(PressableStyle(scale: 0.85))
        .accessibilityLabel("Remove \(a.name)")
    }

    /// Each change here changes the box's height: the first, which may open out a folded box, in
    /// the box's own motion, the rest in its short one.
    @discardableResult
    private func add(_ make: () async throws -> Attachment) async -> Attachment? {
        let quick: Animation? = reduceMotion ? nil : Motion.quick
        withAnimation(Self.focusAnimation(reduceMotion: reduceMotion)) { loadingAttachments += 1 }
        defer { withAnimation(quick) { loadingAttachments -= 1 } }
        do {
            let a = try await make()
            withAnimation(quick) {
                attachments.append(a)
                attachNote = nil
            }
            Haptics.selection()
            return a
        } catch {
            withAnimation(quick) { attachNote = error.localizedDescription }
            return nil
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        for (n, item) in items.enumerated() {
            await add {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw AttachmentMaker.Failure.unreadable("That photo") }
                return try await AttachmentMaker.image(data, name: "image-\(n + 1).jpg")
            }
        }
    }

    private func loadFiles(_ urls: [URL]) async {
        for u in urls {
            await add { try await AttachmentMaker.file(at: u) }
        }
    }

    private func pasteImage() {
        guard let img = UIPasteboard.general.image else { return }
        Task { await add { try await AttachmentMaker.image(img, name: "pasted.jpg") } }
    }

    // MARK: Send / stop

    /// Accent, round, and only here while it has something to do; it springs in on the first
    /// character and becomes a stop button while a reply is coming.
    private var actionButton: some View {
        Button {
            if session.generating {
                session.stop()
                Haptics.tap()
            } else {
                send()
            }
        } label: {
            Image(systemName: session.generating ? "stop.fill" : "arrow.up")
                .font(.system(size: session.generating ? 13 : 16, weight: .bold))
                .foregroundStyle(Color.qOnAccent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Size.control, height: Size.control)
                .background(Color.qAccent.gradient, in: .circle)
                .reach(top: 9, leading: 8, bottom: 10, trailing: 10)
        }
        .buttonStyle(PressableStyle(scale: 0.9))
        .disabled(!session.generating && !canSend)
        .opacity(!session.generating && !canSend ? 0.5 : 1)
        .shadow(color: Color.qGlow.opacity(0.35), radius: 8, y: 2)
        .animation(Motion.quick, value: session.generating)
        .accessibilityLabel(session.generating ? "Stop" : "Send")
    }

    private func send() {
        // Photos ticked in the strip go in as it goes, which takes a moment: Return pressed on a
        // keyboard with the strip up puts them in, rather than sending without them.
        if photoRow {
            let ticked = !rowPicked.isEmpty
            closeRow()
            if ticked { return }
        }
        guard canSend else { return }
        guard app.connectivity.online else {
            app.toasts.show("You're offline. Your draft is saved.", symbol: "wifi.slash")
            Haptics.warning()
            return
        }
        Haptics.tap()
        panels.close()
        session.send(session.quote.map { Self.quoted($0) + text } ?? text, attachments: attachments)
        session.quote = nil
        text = ""
        attachments = []
        photoOrder = []
        photoPicks = [:]
        attachNote = nil
        if photoGrid { closeGrid() }
    }
}

/// How the model comes into the opening box: a brief rise out of a slight blur, finishing right as
/// the box and keyboard settle. Driven directly on `shown` so interrupting mid-open turns round at
/// once with no delay. Reduce Motion keeps the fade alone.
private struct Arrival: ViewModifier {
    let shown: Bool
    let reduceMotion: Bool

    private var curve: Animation {
        if reduceMotion { return .easeOut(duration: shown ? 0.16 : 0.12) }
        return shown ? .smooth(duration: 0.22).delay(0.03) : .easeOut(duration: 0.12)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 4)
            .blur(radius: shown || reduceMotion ? 0 : 1.5)
            .animation(curve, value: shown)
    }
}

/// The window's bottom safe-area inset: the home indicator's strip, or nothing on a phone with a
/// Home button. Read from the window, which the keyboard never changes, and kept current through
/// rotation by a probe view.
enum HomeIndicator {
    static var inset: CGFloat { window?.safeAreaInsets.bottom ?? 0 }

    /// The app's own window (not the one toasts float in).
    static var window: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .filter { !($0 is ToastWindow) }
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    struct Probe: UIViewRepresentable {
        @Binding var inset: CGFloat

        func makeUIView(context: Context) -> ProbeView {
            let v = ProbeView()
            v.isUserInteractionEnabled = false
            v.report = { new in if inset != new { inset = new } }
            return v
        }

        func updateUIView(_ v: ProbeView, context: Context) {
            v.report = { new in if inset != new { inset = new } }
        }
    }

    final class ProbeView: UIView {
        var report: (CGFloat) -> Void = { _ in }
        private var last: CGFloat = -1

        override func didMoveToWindow() {
            super.didMoveToWindow()
            send()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            send()
        }

        /// Outside the view update that laid this out, since it writes SwiftUI state.
        private func send() {
            guard let value = window?.safeAreaInsets.bottom, value != last else { return }
            last = value
            DispatchQueue.main.async { [weak self] in self?.report(value) }
        }
    }
}

/// The quiet capsule the model's name and its thinking sit in, a shade deeper while its window is
/// open.
private struct PillSurface: ViewModifier {
    let open: Bool

    func body(content: Content) -> some View {
        content
            .background(Color.qInk.opacity(open ? 0.13 : 0.07), in: .capsule)
            .overlay { Capsule().strokeBorder(Color.qInk.opacity(open ? 0.1 : 0.05), lineWidth: 1) }
    }
}

/// A photo from the library ticked in the strip or the grid, on its way into the message or in
/// it: wanted until it's unticked, and the attachment it became once loaded. Its load holds it
/// too, so the load knows as it lands whether the photo is still wanted: a quick untick and tick
/// again neither doubles a photo nor drops one.
private final class PhotoPick {
    var wanted = true
    var attachment: String? = nil
}
