import SwiftUI
import UIKit

// The island's other places, each under its own header with the gear and the magnifier (see
// `PlaceHeader`) and its name large at the top of its page: Projects, as a shelf of cards two
// across, and Images, everything the models have drawn, as a gallery. (Chats is `ChatListView`.)

// MARK: - Projects

struct ProjectsHomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(SearchPull.self) private var pull
    @State private var sheets = ListSheets()
    /// The cards, for the editor to grow out of the one it's opened from.
    @Namespace private var shelf

    private let columns = [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)]

    var body: some View {
        Group {
            if app.projects.isEmpty {
                PlaceEmpty(title: "Projects") {
                    EmptyState(title: "No projects yet",
                               message: "A project keeps chats that belong together, with instructions every chat in it follows.",
                               showMark: false) {
                        Button { sheets.editor = ProjectEditorRequest(openAfterCreate: true, from: Self.newID) } label: {
                            Label("New project", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.glassProminent)
                        .matchedTransitionSource(id: Self.newID, in: shelf)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        PlaceTitle(text: "Projects")
                            .padding(.horizontal, PlaceTitle.inset)
                        LazyVGrid(columns: columns, spacing: Space.m) {
                            ForEach(app.projects) { p in card(p) }
                            newCard
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.top, Space.s)
                        .padding(.bottom, Space.l)
                    }
                }
                .scrollBounceBehavior(.always, axes: .vertical)
                .pullsToSearch(pull) { app.openSearch() }
            }
        }
        .background(Color.qBase.ignoresSafeArea())
        // Named for a project's way back, though its own bar is hidden.
        .navigationTitle("Projects")
        .placeHeader { PlaceHeader(title: "Projects") }
        .clearsIsland()
        .listSheets(sheets)
        .onAppear { sheets.shelf = shelf }
        // Asked for from the island (holding Projects): a new project, as the last card makes one.
        .onChange(of: app.newProjectAsked, initial: true) { _, asked in
            guard asked else { return }
            app.newProjectAsked = false
            sheets.editor = ProjectEditorRequest(openAfterCreate: true)
        }
    }

    /// The new project's card, as the editor knows it to grow out of.
    private static let newID = "new-project"

    private func card(_ p: Project) -> some View {
        Button { app.push(.project(p.id)) } label: {
            ProjectGridCard(project: p)
                .contentShape(.rect(cornerRadius: ProjectGridCard.radius, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .matchedTransitionSource(id: p.id, in: shelf)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: ProjectGridCard.radius, style: .continuous))
        .contextMenu {
            Button { app.push(.project(p.id)); app.startNewChat(projectId: p.id) } label: {
                Label("New chat", systemImage: "square.and.pencil")
            }
            Button { sheets.editor = ProjectEditorRequest(project: p, from: p.id) } label: { Label("Edit project", systemImage: "pencil") }
            Button { sheets.instructionsFor = p } label: {
                Label(p.hasInstructions ? "Edit instructions" : "Add instructions", systemImage: "text.quote")
            }
            Button { sheets.addingChatsTo = p } label: { Label("Add chats…", systemImage: "plus.bubble") }
            Divider()
            Button(role: .danger) { sheets.deletingProject = p } label: { Label("Delete project…", systemImage: "trash") }
        }
        .accessibilityHint("Hold for a new chat, editing and deleting")
    }

    /// The last card on the shelf makes a new project: a dashed outline round a plus washed in the
    /// colour the new project will take, so the shelf shows what comes next.
    private var newCard: some View {
        let next = ProjectTint.suggested(after: app.folders.count).color
        let shape = RoundedRectangle(cornerRadius: ProjectGridCard.radius, style: .continuous)
        return Button {
            Haptics.tap()
            sheets.editor = ProjectEditorRequest(openAfterCreate: true, from: Self.newID)
        } label: {
            VStack(spacing: Space.s) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(next)
                    .frame(width: 44, height: 44)
                    .background(next.opacity(0.14), in: .circle)
                    .padding(.bottom, Space.xxs)
                Text("New project")
                    .displayFont { .system(.subheadline, weight: .semibold, design: $0) }
                    .foregroundStyle(Color.qInk)
                Text("Chats that belong together")
                    .font(.caption)
                    .foregroundStyle(Color.qInk2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, minHeight: ProjectGridCard.height)
            .overlay {
                shape.strokeBorder(Color.qInk2.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .matchedTransitionSource(id: Self.newID, in: shelf)
        .accessibilityLabel("New project")
    }
}

/// A project on the Projects shelf: its tile, its name over two lines if it needs them, how many
/// chats and when, and in the corner a live dot, an unread dot, or the mark of its instructions.
struct ProjectGridCard: View {
    let project: Project
    @Environment(AppModel.self) private var app

    /// Concentric with the tile in its corner, which sits the card's padding in.
    static let radius = ProjectTile.radius(40) + Space.l
    /// A little taller than wide is short, so the name sits low with room above it, as a book's does.
    static let height: CGFloat = 150

    var body: some View {
        let chats = app.chats(inProject: project.id)
        let writing = chats.contains { app.sessions[$0.id]?.generating == true }
        let unread = chats.contains { $0.unread == true }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                ProjectTile(project: project, size: 40)
                Spacer(minLength: 4)
                Group {
                    if writing {
                        LiveDot(size: 7)
                    } else if unread {
                        Circle().fill(Color.qAccent).frame(width: 8, height: 8)
                    } else if project.hasInstructions {
                        Image(systemName: "text.quote")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(project.tintColor)
                    }
                }
                .padding(.top, Space.xs)
            }
            Spacer(minLength: Space.l)
            Text(project.name)
                .displayFont { .system(.subheadline, weight: .semibold, design: $0) }
                .foregroundStyle(Color.qInk)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(writing ? "Writing…" : ProjectCard.summary(chats))
                .font(.caption)
                .foregroundStyle(writing ? Color.qAccent : Color.qInk2)
                .lineLimit(1)
                .padding(.top, Space.xxs)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .topLeading)
        .background(CardSurface(radius: Self.radius, tint: project.tintColor))
        .accessibilityElement(children: .combine)
        .accessibilityValue(unread ? "New replies" : (project.hasInstructions ? "Has instructions" : ""))
    }
}

// MARK: - Images

/// One image a model drew, and where: enough to show it in the gallery and open its chat. The
/// picture itself stays in the chat; only a small thumbnail is kept here.
nonisolated struct DrawnImage: Identifiable, Hashable, Sendable {
    /// The chat's and the picture's ids together: a branched or duplicated chat keeps its pictures'
    /// ids, so the picture's alone can turn up twice.
    var id: String { "\(chatId)/\(attachmentId)" }
    let attachmentId: String
    let chatId: String
    let createdAt: Double
    let modelId: String?
}

/// Reads every chat's messages off the main thread for the images in its replies (never the ones
/// you sent), and makes each a small thumbnail as it goes, so the gallery never holds the pictures
/// themselves.
nonisolated enum DrawnImageScan {
    nonisolated private struct LiteAttachment: Decodable {
        let id: String
        let kind: String?
        let dataUrl: String?
    }

    nonisolated private struct LiteMessage: Decodable {
        let chatId: String?
        let role: String?
        let modelId: String?
        let createdAt: Double?
        let attachments: [LiteAttachment]?
    }

    @concurrent
    static func run(in dir: URL, chats: Set<String>, thumbnail: CGFloat) async -> [(DrawnImage, UIImage?)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        var out: [(DrawnImage, UIImage?)] = []
        var seen = Set<String>()
        for f in files where f.pathExtension == "json" {
            if Task.isCancelled { return [] }
            guard let data = try? Data(contentsOf: f), let msgs = try? decoder.decode([LiteMessage].self, from: data) else { continue }
            for m in msgs where m.role == "assistant" {
                guard let chatId = m.chatId, chats.contains(chatId) else { continue }
                for a in m.attachments ?? [] where a.kind == "image" {
                    guard let url = a.dataUrl else { continue }
                    let image = DrawnImage(attachmentId: a.id, chatId: chatId, createdAt: m.createdAt ?? 0, modelId: m.modelId)
                    // The same picture kept in two branches of a chat shows once.
                    guard seen.insert(image.id).inserted else { continue }
                    let thumb = await ThumbnailMaker.make(dataUrl: url, maxPixel: thumbnail)
                    out.append((image, thumb))
                }
            }
        }
        return out.sorted { $0.0.createdAt > $1.0.createdAt }
    }
}

/// Everything the models have drawn, newest first, three across in rounded tiles. Tap one to see it
/// full screen with the rest of its chat's; hold it to open its chat, share it or copy it.
struct ImagesView: View {
    @Environment(AppModel.self) private var app
    @Environment(SearchPull.self) private var pull
    @State private var items: [DrawnImage] = []
    @State private var thumbs: [String: UIImage] = [:]
    @State private var loaded = false
    @State private var viewing: GalleryRequest? = nil
    @State private var share: SharedFile? = nil

    private struct GalleryRequest: Identifiable {
        let id = UUID()
        let images: [Attachment]
        let start: String
    }

    private static let gap: CGFloat = 6
    /// Concentric with the screen's corners, near enough, at the size three across makes them.
    private static let tileRadius: CGFloat = 18
    private let columns = Array(repeating: GridItem(.flexible(), spacing: gap), count: 3)

    var body: some View {
        Group {
            if !loaded || items.isEmpty {
                // One page for the wait and for nothing found, so the title holds still between them.
                PlaceEmpty(title: "Images") {
                    if !loaded {
                        ProgressView()
                    } else {
                        EmptyState(title: "No images yet",
                                   message: "When a model draws something in one of your chats, it's kept here as well as in the chat.",
                                   showMark: false) { EmptyView() }
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        PlaceTitle(text: "Images")
                            .padding(.horizontal, PlaceTitle.inset)
                        VStack(alignment: .leading, spacing: Space.m) {
                            Text("\(items.count.formatted()) \(items.count == 1 ? "image" : "images") from \(Set(items.map(\.chatId)).count.formatted()) \(Set(items.map(\.chatId)).count == 1 ? "chat" : "chats")")
                                .font(.footnote)
                                .foregroundStyle(Color.qInk2)
                                .padding(.horizontal, PlaceTitle.inset - Space.l)
                            LazyVGrid(columns: columns, spacing: Self.gap) {
                                ForEach(items) { item in tile(item) }
                            }
                        }
                        .padding(.horizontal, Space.l)
                        .padding(.top, Space.xs)
                        .padding(.bottom, Space.l)
                    }
                }
                .scrollBounceBehavior(.always, axes: .vertical)
                .pullsToSearch(pull) { app.openSearch() }
            }
        }
        .background(Color.qBase.ignoresSafeArea())
        .navigationTitle("Images")
        .placeHeader { PlaceHeader(title: "Images") }
        .clearsIsland()
        .task { await load() }
        .fullScreenCover(item: $viewing) { r in ImageGallery(images: r.images, startId: r.start) }
        .sheet(item: $share) { f in ShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
    }

    private func tile(_ item: DrawnImage) -> some View {
        Button { open(item) } label: {
            Color.qSunken
                .aspectRatio(1, contentMode: .fill)
                .overlay {
                    if let img = thumbs[item.id] {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .clipShape(.rect(cornerRadius: Self.tileRadius, style: .continuous))
                .contentShape(.rect(cornerRadius: Self.tileRadius, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .contentShape(.contextMenuPreview, .rect(cornerRadius: Self.tileRadius, style: .continuous))
        .contextMenu {
            Button { app.openChat(item.chatId) } label: { Label("Open chat", systemImage: "text.bubble") }
            Button { shareImage(item) } label: { Label("Share", systemImage: "square.and.arrow.up") }
            Button { copyImage(item) } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
        .accessibilityLabel("Image from \(app.chat(item.chatId)?.title ?? "a chat")\(item.modelId.map { ", by \(app.modelName($0))" } ?? "")")
        .accessibilityHint("Opens it full screen. Hold to open its chat or share it")
    }

    private func load() async {
        let ids = Set(app.chats.map(\.id))
        await app.store.flush()
        let found = await DrawnImageScan.run(in: app.store.messagesDir, chats: ids, thumbnail: 360)
        guard !Task.isCancelled else { return }
        var t: [String: UIImage] = [:]
        for (item, img) in found { if let img { t[item.id] = img } }
        thumbs = t
        items = found.map(\.0)
        // The island's hold on Images shows the newest of these, read once here for both.
        RecentImages.shared.take(found)
        withAnimation(Motion.quick) { loaded = true }
    }

    /// The images of that one's chat, its replies' only, with the full pictures read now.
    private func chatImages(_ item: DrawnImage) -> [Attachment] {
        app.allMessages(item.chatId)
            .filter { $0.role == .assistant }
            .flatMap { ($0.attachments ?? []).filter { $0.kind == .image } }
    }

    private func open(_ item: DrawnImage) {
        let images = chatImages(item)
        guard images.contains(where: { $0.id == item.attachmentId }) else { return }
        viewing = GalleryRequest(images: images, start: item.attachmentId)
    }

    private func picture(_ item: DrawnImage) -> UIImage? {
        chatImages(item).first(where: { $0.id == item.attachmentId }).flatMap { ThumbnailCache.image(for: $0) }
    }

    private func shareImage(_ item: DrawnImage) {
        guard let img = picture(item), let data = img.pngData() else { return }
        do {
            share = SharedFile(url: try Exports.write(data, named: "Quire image \(item.attachmentId.prefix(6)).png"))
        } catch {
            app.toasts.show("Couldn't share that image", symbol: "exclamationmark.triangle")
        }
    }

    private func copyImage(_ item: DrawnImage) {
        guard let img = picture(item) else { return }
        UIPasteboard.general.image = img
        Haptics.tap()
        app.toasts.show("Image copied", symbol: "doc.on.doc")
    }
}
