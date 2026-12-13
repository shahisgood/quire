import Photos
import SwiftUI

// The message box's windows, in place of system menus: the + list (what can go with the message,
// the chat's project, and this chat's own switches) and the model's favourites. The thinking
// menu is in Thinking.swift.

// MARK: - Attach

/// The + list: glass rising from +, a menu's width. What can go with the message first (the
/// camera, photos, files, and a picture on the clipboard), then the project the chat is in, then
/// this chat's own switches: web search, memory, and the rest of its settings.
struct AttachPanel: View {
    let session: ChatSession
    let panels: ChatPanels
    let openSettings: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.main

    private enum Page { case main, projects }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch page {
            case .main:
                main
                    // Going on, it leaves to the left; coming back, it returns from there.
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            case .projects:
                projects
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(6)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0), value: page)
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let m = session.model, !m.acceptsImages {
                Label("\(m.shortName) doesn't list image input", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(2)
                    .padding(.horizontal, Space.m)
                    .padding(.top, Space.xs)
                    .padding(.bottom, Space.xxs)
            }
            if CameraPicker.isAvailable {
                ListItem("Camera", symbol: "camera") { panels.ask(.camera) }
            }
            ListItem("Photos", symbol: "photo.on.rectangle") { panels.ask(.photos) }
            ListItem("Files", symbol: "doc") { panels.ask(.files) }
            if UIPasteboard.general.hasImages {
                ListItem("Paste", symbol: "doc.on.clipboard") { panels.ask(.paste) }
            }
            projectRow
            Rectangle()
                .fill(Color.qRule)
                .frame(height: 0.5)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.xs)
            webSearch
            memory
            ListItem("More", symbol: "ellipsis.circle", action: {
                panels.close()
                openSettings()
            }) {
                Text("Chat settings")
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
            }
            .accessibilityHint("Opens this chat's settings")
        }
    }

    /// The project this chat is in, in its colour, or the way into one.
    private var projectRow: some View {
        let project = session.project
        return ListItem(project?.name ?? "Add to project", symbol: project?.symbolName ?? "folder.badge.plus",
                        tint: project?.tintColor, action: { page = .projects }) {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.qInk2)
        }
        .accessibilityValue(project == nil ? "" : "This chat's project")
        .accessibilityHint("Shows your projects")
    }

    /// Web search for this chat, kept as its own setting, so other chats go on as they were.
    private var webSearch: some View {
        let on = session.effectiveSettings.webSearch?.enabled == true
        return ListSwitch("Web search", symbol: "globe", isOn: on) { now in
            var o = session.chat.settingsOverride ?? GenerationSettings()
            o.webSearch = WebSearchSettings(enabled: now, maxResults: session.effectiveSettings.webSearch?.maxResults ?? 5)
            session.setOverrides(o)
        }
    }

    /// Memory for this chat. An incognito chat never uses it, and with memory off in Settings no
    /// chat does: the switch says so and stays off.
    private var memory: some View {
        let incognito = session.chat.isIncognito
        let everywhere = app.settings.memory.enabled
        let title = incognito ? "Memory, off here" : (everywhere ? "Memory" : "Memory, off in Settings")
        return ListSwitch(title, symbol: "brain", isOn: !incognito && everywhere && session.chat.memoryEnabled) { now in
            session.setMemoryEnabled(now)
        }
        .disabled(incognito || !everywhere)
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { page = .main } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.qInk2)
                    Text("Projects")
                        .displayFont { .system(.headline, design: $0) }
                        .foregroundStyle(Color.qInk)
                }
                .padding(.horizontal, Space.m)
                .frame(minHeight: 40)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")

            if app.projects.isEmpty {
                Text("No projects yet. Make one in Projects, then put chats in it from here.")
                    .font(.footnote)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.m)
                    .padding(.bottom, Space.s)
            } else {
                ForEach(app.projects) { p in
                    let on = p.id == session.chat.folderId
                    ListItem(p.name, symbol: p.symbolName, tint: p.tintColor, action: { choose(p.id) }) {
                        if on {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.qAccent)
                        }
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if session.chat.folderId != nil {
                    ListItem("Take out of the project", symbol: "tray.and.arrow.up", tint: Color.qInk2) { choose(nil) }
                }
            }
        }
    }

    private func choose(_ id: String?) {
        guard id != session.chat.folderId else {
            panels.close()
            return
        }
        Haptics.selection()
        withAnimation(Motion.standard) { session.setProject(id) }
        panels.close()
        if let p = app.project(id) {
            app.toasts.show("In \(p.name)", symbol: p.symbolName)
        } else {
            app.toasts.show("Out of the project", symbol: "tray.and.arrow.up")
        }
    }
}

/// A row of a menu-like window: a symbol, its name, and anything at its end. It lights up under
/// the finger with corners concentric with the window's.
struct ListItem<Trailing: View>: View {
    let title: String
    let symbol: String
    var tint: Color? = nil
    let action: () -> Void
    @ViewBuilder var trailing: Trailing

    init(_ title: String, symbol: String, tint: Color? = nil, action: @escaping () -> Void,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(tint ?? Color.qInk)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                trailing
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PanelRowStyle())
    }
}

extension ListItem where Trailing == EmptyView {
    init(_ title: String, symbol: String, tint: Color? = nil, action: @escaping () -> Void) {
        self.init(title, symbol: symbol, tint: tint, action: action) { EmptyView() }
    }
}

/// A switch in a menu-like window, the whole row its own to tap.
struct ListSwitch: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let set: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, symbol: String, isOn: Bool, set: @escaping (Bool) -> Void) {
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.set = set
    }

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { now in
            Haptics.selection()
            withAnimation(Motion.quick) { set(now) }
        })) {
            HStack(spacing: 13) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.qInk)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .toggleStyle(.switch)
        .tint(Color.qAccent)
        .opacity(enabled ? 1 : 0.55)
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

// MARK: - Model

/// The model's window, from its name in the message box: your favourite models two across, the one
/// answering this chat lit, then every model and this chat's settings. A model you haven't starred
/// is still here while it's in use, at the front.
struct ModelPanel: View {
    let session: ChatSession
    let openModels: () -> Void
    let openSettings: () -> Void
    let panels: ChatPanels
    @Environment(AppModel.self) private var app

    /// The current model first if it isn't a favourite, then the favourites, then (with Recent
    /// models on) the last few used.
    private var cards: [ORModel] {
        var ids: [String] = []
        let favourites = app.settings.favouriteModelIds
        if !favourites.contains(session.chat.modelId) { ids.append(session.chat.modelId) }
        ids += favourites
        if app.settings.ui.recentModels { ids += app.settings.recentModelIds.prefix(3) }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.compactMap { app.model($0) }.prefix(8).map { $0 }
    }

    var body: some View {
        let cards = self.cards
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(app.settings.favouriteModelIds.isEmpty ? "Models" : "Favourites")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.qInk2)
                .padding(.horizontal, Space.s)
                .padding(.top, Space.xs)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s)], spacing: Space.s) {
                ForEach(cards, id: \.id) { m in card(m) }
            }
            if app.settings.favouriteModelIds.isEmpty {
                Text("Star the models you use most in All models, and they'll wait here.")
                    .font(.caption)
                    .foregroundStyle(Color.qInk2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.s)
                    .padding(.top, Space.xxs)
            }
            VStack(spacing: 2) {
                ListItem("All models", symbol: "square.grid.2x2", action: openModels) {
                    if !app.models.isEmpty {
                        Text("\(app.models.count.formatted()) on OpenRouter")
                            .font(.footnote)
                            .foregroundStyle(Color.qInk2)
                    }
                }
                ListItem("Chat settings", symbol: "slider.horizontal.3", action: openSettings) {
                    Text("Prompt, persona")
                        .font(.footnote)
                        .foregroundStyle(Color.qInk2)
                }
            }
            .padding(.top, Space.xs)
        }
        .padding(Space.s)
    }

    private func card(_ m: ORModel) -> some View {
        let on = m.id == session.chat.modelId
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            Haptics.selection()
            if !on { session.setModel(m.id) }
            panels.close()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(m.shortName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.qInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text("\(ProviderStyle.displayName(m.provider)) · \(Fmt.context(m.contextLength))")
                    .font(.caption)
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(1)
            }
            .padding(.horizontal, Space.m)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .background(on ? Color.qAccent.opacity(0.12) : Color.qInk.opacity(0.05), in: shape)
            .overlay { if on { shape.strokeBorder(Color.qAccent, lineWidth: 1.5) } }
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .accessibilityLabel(m.shortName)
        .accessibilityValue(on ? "In this chat" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

}

// MARK: - Recent photos

/// Your latest photos along the top of the attach window, each a tap from the message. Only once
/// you've let Quire see them: until then, a line offering to, and iOS asks only when that's
/// tapped, never because the window opened. Photos you've said no to, or a library Quire can't
/// see, leave nothing behind.
struct RecentPhotos: View {
    let pick: (String) -> Void
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    /// Fetched as the view is made, not on appear: with access given and nothing fetched yet the
    /// strip is empty, and an empty view never appears to fetch.
    @State private var assets: [PHAsset] = RecentPhotos.latest()

    var body: some View {
        Group {
            switch status {
            case .authorized, .limited:
                if !assets.isEmpty { strip }
            case .notDetermined:
                PanelRow("Show recent photos here", symbol: "photo.stack", detail: "Pick one in a tap, without opening Photos") {
                    Task {
                        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                        assets = Self.latest()
                    }
                }
            default:
                EmptyView()
            }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(assets, id: \.localIdentifier) { a in
                    Button { pick(a.localIdentifier) } label: {
                        AssetThumb(asset: a)
                    }
                    .buttonStyle(PressableStyle(scale: 0.95))
                    .accessibilityLabel(a.creationDate.map { "Photo from \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Photo")
                    .accessibilityHint("Attaches it")
                }
            }
        }
        .scrollClipDisabled()
    }

    /// The newest dozen photos Quire may see, or none.
    static func latest() -> [PHAsset] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 12
        let result = PHAsset.fetchAssets(with: .image, options: options)
        return result.count > 0 ? result.objects(at: IndexSet(integersIn: 0..<result.count)) : []
    }

    /// The photo itself, from the library (or iCloud, if it lives there), ready to attach. Off the
    /// main actor, since Photos calls back on a queue of its own.
    nonisolated static func data(for id: String) async throws -> Attachment {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw AttachmentMaker.Failure.unreadable("That photo")
        }
        let data: Data? = await withCheckedContinuation { c in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                c.resume(returning: data)
            }
        }
        guard let data else { throw AttachmentMaker.Failure.unreadable("That photo") }
        return try await AttachmentMaker.image(data, name: "photo.jpg")
    }
}

/// A square of one photo, filled in once its thumbnail has been made. Big enough to tell one
/// photo from the next at a glance: three across a phone's window, with the fourth showing at the
/// edge to say the row goes on.
private struct AssetThumb: View {
    let asset: PHAsset
    @State private var image: UIImage? = nil
    nonisolated static let side: CGFloat = 96

    var body: some View {
        Color.qInk.opacity(0.06)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(.rect(cornerRadius: Radius.panelInner, style: .continuous))
            .animation(.easeOut(duration: 0.2), value: image != nil)
            .task(id: asset.localIdentifier) { image = await Self.thumbnail(asset) }
    }

    nonisolated private static func thumbnail(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { c in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: Self.side * 3, height: Self.side * 3),
                                                  contentMode: .aspectFill, options: options) { image, _ in
                c.resume(returning: image)
            }
        }
    }
}
