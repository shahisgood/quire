import SwiftUI
import Photos
import UIKit

// Quire's own photos, drawn from the library once you've let Quire see it: the strip that rises
// above the box while + is held, and the grid that takes the keyboard's place from the attach
// window's Photos, three across as Photos lays a library out. Apple's own picker is still there
// behind the grid's magnifier, for its search, and for anyone who'd rather not let Quire see
// their photos at all.

// MARK: - The library

/// The photos Quire may show, newest first, and how much of the library it may see. Nothing is
/// read until you've said Quire may, and iOS asks only when Allow is tapped, never because the
/// strip or the grid opened.
@Observable
final class PhotoLibrary {
    static let shared = PhotoLibrary()

    enum Access { case undecided, full, limited, denied }

    private(set) var access: Access = .undecided
    /// The pictures, newest first: a list Photos fills in as it's read, so a library of thousands
    /// costs nothing until it's shown.
    private(set) var assets: PHFetchResult<PHAsset>? = nil
    @ObservationIgnored private var watcher: LibraryWatcher? = nil

    private init() { refresh() }

    var readable: Bool { access == .full || access == .limited }
    var count: Int { assets?.count ?? 0 }

    func asset(at i: Int) -> PHAsset? {
        guard let assets, i >= 0, i < assets.count else { return nil }
        return assets.object(at: i)
    }

    /// Where things stand, read again: when the strip or the grid opens, after you've answered,
    /// and whenever what Quire may see changes.
    func refresh() {
        access = Self.current
        guard readable else {
            if assets != nil { assets = nil }
            return
        }
        if watcher == nil {
            let w = LibraryWatcher()
            PHPhotoLibrary.shared().register(w)
            watcher = w
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        assets = PHAsset.fetchAssets(with: .image, options: options)
    }

    /// Asks iOS, once you've tapped Allow.
    func ask() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
    }

    private static var current: Access {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .undecided
        default: .denied
        }
    }

    /// iOS's own sheet for picking which photos Quire may see, when it may see only some.
    static func chooseMore() {
        guard let top = topController() else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
    }

    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private static func topController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .filter { !($0 is ToastWindow) }
        var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// A small square of a photo, for the strip and the grid. Off the main actor's own work, since
    /// Photos calls back on a queue of its own, and only once for the quality asked.
    nonisolated static func thumbnail(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        await withCheckedContinuation { c in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFill, options: options) { image, _ in
                c.resume(returning: image)
            }
        }
    }

    /// The photo itself, from the library (or iCloud, if it lives there), ready to attach.
    nonisolated static func attachment(for id: String) async throws -> Attachment {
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

    static func label(for asset: PHAsset) -> String {
        asset.creationDate.map { "Photo from \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Photo"
    }
}

/// Hears from Photos when the library changes (a new photo, or a change to which ones Quire may
/// see), on a queue of Photos' own, and reads the library again on the main one.
private final class LibraryWatcher: NSObject, PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { PhotoLibrary.shared.refresh() }
    }
}

// MARK: - Pieces

/// One photo, square, filled in once its thumbnail has been made.
struct PhotoSquare: View {
    let asset: PHAsset
    let side: CGFloat
    @State private var image: UIImage? = nil
    /// The photo the image was made from. A square in the grid is given another photo when the
    /// library changes under it, and mustn't show the last one's picture under the new one's tick.
    @State private var madeFrom: String? = nil
    @Environment(\.displayScale) private var scale

    var body: some View {
        Color.qInk.opacity(0.06)
            .frame(width: side, height: side)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .transition(.opacity)
                }
            }
            .clipped()
            .animation(.easeOut(duration: 0.18), value: image != nil)
            .task(id: asset.localIdentifier) {
                let id = asset.localIdentifier
                if madeFrom != id { image = nil }
                let made = await PhotoLibrary.thumbnail(asset, side: side * scale)
                // Given another photo meanwhile, this one's picture is no longer wanted.
                guard !Task.isCancelled else { return }
                image = made
                madeFrom = id
            }
    }
}

/// A photo that's been picked: a white ring just inside its edge and its number, in the order
/// picked, on an accent drop in its corner.
struct PickedMark<S: Shape>: View {
    let number: Int
    let shape: S

    var body: some View {
        // Stroked a point in from the edge, so the whole of the ring lies on the photo.
        shape
            .stroke(.white, lineWidth: 2)
            .padding(1)
            .overlay(alignment: .topTrailing) {
                Text(number.formatted())
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(Color.qAccent, in: .circle)
                    .background(Circle().fill(.white).padding(-2))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .padding(7)
                    .contentTransition(.numericText())
            }
            .allowsHitTesting(false)
            .transition(.scale(scale: 0.85).combined(with: .opacity))
    }
}

/// Where the photos would be, before Quire may see them: a line saying what's on offer, and the
/// way to it. Undecided, Allow asks iOS; said no to, Apple's own picker still works, as does
/// changing your mind in Settings.
struct PhotoAccessPrompt: View {
    let undecided: Bool
    let pickFromPhotos: () -> Void

    var body: some View {
        VStack(spacing: Space.s) {
            Image(systemName: "photo.stack")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color.qInk2)
                .accessibilityHidden(true)
            Text(undecided ? "Show your recent photos here" : "Quire can't see your photos")
                .displayFont { .system(.callout, weight: .semibold, design: $0) }
                .foregroundStyle(Color.qInk)
                .multilineTextAlignment(.center)
            // Side by side, or one above the other at the largest text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) { pills }
                VStack(spacing: Space.s) { pills }
            }
            .padding(.top, Space.xxs)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.l)
    }

    @ViewBuilder
    private var pills: some View {
        if undecided {
            pill("Allow", prominent: true) { Task { await PhotoLibrary.shared.ask() } }
            pill("Pick from Photos", prominent: false, action: pickFromPhotos)
        } else {
            pill("Pick from Photos", prominent: false, action: pickFromPhotos)
            pill("Settings", prominent: false) { PhotoLibrary.openSettings() }
        }
    }

    /// A pill filled rather than glass, since it sits on glass already.
    private func pill(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(prominent ? Color.qOnAccent : Color.qInk)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.xs)
                .frame(minHeight: 34)
                .background(prominent ? Color.qAccent : Color.qInk.opacity(0.09), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
    }
}

/// Seeing only some photos, a tile for choosing more, in iOS's own sheet.
private struct ChooseMoreTile<S: Shape>: View {
    let side: CGFloat
    let shape: S

    var body: some View {
        Button {
            Haptics.selection()
            PhotoLibrary.chooseMore()
        } label: {
            VStack(spacing: Space.xs) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                Text("Choose more")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.qInk)
            .frame(width: side, height: side)
            .overlay {
                shape.stroke(Color.qInk.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .padding(4)
            }
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .accessibilityLabel("Choose more photos")
        .accessibilityHint("Quire sees only the photos you've chosen. Opens the list to change them")
    }
}

// MARK: - The strip

/// Where each photo in the strip is on the screen, for a finger sliding up from + to find the one
/// it's over. Not watched: it changes with every frame the strip scrolls, and nothing is redrawn
/// for it.
final class StripFrames {
    private var frames: [String: CGRect] = [:]
    /// The strip itself, so a photo scrolled out of sight under its edge can't be found.
    var bounds: CGRect = .zero

    func set(_ id: String, _ frame: CGRect) { frames[id] = frame }
    func remove(_ id: String) { frames[id] = nil }
    func clear() { frames = [:] }

    func photo(at point: CGPoint) -> String? {
        guard bounds.contains(point) else { return nil }
        return frames.first { $0.value.contains(point) }?.key
    }
}

/// The strip that rises above the box while + is held: your latest photos, large, in a tray of
/// glass, to tick in a tap, or to slide onto from + and let go. What's ticked goes into the message
/// as the strip goes. At its end, the way to all of them in the grid.
struct PhotoStrip: View {
    let picked: [String]
    /// The photo under a finger sliding up from +.
    let lifted: String?
    let frames: StripFrames
    let toggle: (PHAsset) -> Void
    let pickFromPhotos: () -> Void
    let allPhotos: () -> Void
    private let library = PhotoLibrary.shared
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let side: CGFloat = 112
    private static let pad: CGFloat = 6
    private static let radius: CGFloat = 30
    /// Its newest photos: the rest are a tap away in the grid.
    private static let limit = 40

    var body: some View {
        Group {
            if !library.readable {
                PhotoAccessPrompt(undecided: library.access == .undecided, pickFromPhotos: pickFromPhotos)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 132)
            } else if library.count == 0 && library.access == .full {
                Text("No photos yet")
                    .font(.subheadline)
                    .foregroundStyle(Color.qInk2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
            } else {
                row
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: Self.radius, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.bounds = $0 }
        .onAppear { shown = true }
        .onDisappear { frames.clear() }
    }

    private var row: some View {
        let limited = library.access == .limited
        // Each tile is its photo's, so a photo arriving while the strip is up moves the others
        // along, and where each one is on screen moves with it (see `StripFrames`).
        let assets = (0..<min(library.count, Self.limit)).compactMap { library.asset(at: $0) }
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 4) {
                if limited {
                    ChooseMoreTile(side: Self.side, shape: shape(first: true, last: false))
                }
                ForEach(Array(assets.enumerated()), id: \.element.localIdentifier) { i, asset in
                    tile(asset, index: i, shape: shape(first: i == 0 && !limited, last: false))
                }
                allTile
            }
            .padding(Self.pad)
        }
        .frame(height: Self.side + 2 * Self.pad)
        .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
    }

    /// Concentric with the tray at its two ends, a little rounded between.
    private func shape(first: Bool, last: Bool) -> UnevenRoundedRectangle {
        let outer = Self.radius - Self.pad
        let inner: CGFloat = 10
        return UnevenRoundedRectangle(topLeadingRadius: first ? outer : inner, bottomLeadingRadius: first ? outer : inner,
                                      bottomTrailingRadius: last ? outer : inner, topTrailingRadius: last ? outer : inner,
                                      style: .continuous)
    }

    private func tile(_ asset: PHAsset, index i: Int, shape: UnevenRoundedRectangle) -> some View {
        let id = asset.localIdentifier
        let n = picked.firstIndex(of: id).map { $0 + 1 }
        let up = lifted == id
        return Button { toggle(asset) } label: {
            PhotoSquare(asset: asset, side: Self.side)
                .clipShape(shape)
                .overlay { if let n { PickedMark(number: n, shape: shape) } }
                .contentShape(shape)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        // Under a finger sliding up from +, the photo rises to meet it.
        .scaleEffect(up ? 1.05 : 1)
        .brightness(up ? 0.06 : 0)
        .animation(.spring(duration: 0.24, bounce: 0.3), value: up)
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.2), value: n)
        .opacity(shown ? 1 : 0)
        .offset(x: shown || reduceMotion ? 0 : 18)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.44, bounce: 0.16).delay(Double(min(i, 6)) * 0.03), value: shown)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.set(id, $0) }
        .onDisappear { frames.remove(id) }
        .accessibilityLabel(PhotoLibrary.label(for: asset))
        .accessibilityValue(n.map { "Picked, \($0)" } ?? "")
        .accessibilityAddTraits(n != nil ? .isSelected : [])
        .accessibilityHint("Goes in or comes out of the message as the strip goes")
    }

    /// The last tile: every photo, in the grid.
    private var allTile: some View {
        let end = shape(first: false, last: true)
        return Button {
            Haptics.selection()
            allPhotos()
        } label: {
            VStack(spacing: Space.xs) {
                Image(systemName: "square.grid.3x3")
                    .font(.system(size: 20, weight: .regular))
                Text("All photos")
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.qInk)
            .frame(width: Self.side * 0.8, height: Self.side)
            .background(Color.qInk.opacity(0.06), in: end)
            .contentShape(end)
        }
        .buttonStyle(PressableStyle(scale: 0.95))
        .opacity(shown ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .easeOut(duration: 0.3).delay(0.2), value: shown)
        .accessibilityLabel("All photos")
        .accessibilityHint("Opens the grid of every photo")
    }
}

// MARK: - The grid

/// The photo grid under the box, in the keyboard's place: Quire's own, three across and edge to
/// edge, as Photos lays out a library, with its corners rounded at the top and its photos running
/// down under the home indicator. Each photo ticked goes into the message at once and comes out
/// when unticked. Its ✕, or pulling its handle down, puts it away; pulling the handle up gives it
/// more of the screen, the box riding up on top. Its magnifier hands over to Apple's own picker,
/// which can search photos by what's in them.
struct PhotoGridPanel: View {
    @Binding var tall: Bool
    let restHeight: CGFloat
    let tallHeight: CGFloat
    /// The home indicator's inset, which the grid runs on down into.
    let bottomInset: CGFloat
    let picked: [String]
    /// As many picked as a message takes at once.
    let full: Bool
    let toggle: (PHAsset) -> Void
    let close: () -> Void
    let searchPhotos: () -> Void
    private let library = PhotoLibrary.shared
    /// How far the handle has been pulled, up being negative.
    @State private var pulled: CGFloat = 0
    /// A finger is on the handle; and, once it's off, whether it lifted rather than the system
    /// taking the touch away, which leaves the handle to settle by itself.
    @GestureState private var dragging = false
    @State private var letGo = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let radius: CGFloat = 34
    private static let gap: CGFloat = 2

    private var height: CGFloat {
        let h = (tall ? tallHeight : restHeight) - pulled
        // Past its tallest it gives only a little, as a sheet does.
        if h > tallHeight { return tallHeight + (h - tallHeight) * 0.25 }
        return max(60, h)
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: Self.radius, topTrailingRadius: Self.radius, style: .continuous)
        ZStack(alignment: .top) {
            Group {
                if library.readable {
                    grid
                } else {
                    PhotoAccessPrompt(undecided: library.access == .undecided, pickFromPhotos: searchPhotos)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.bottom, bottomInset)
                }
            }
            controls
        }
        .frame(height: height + bottomInset, alignment: .top)
        .background(Color.qBase)
        .clipShape(shape)
        .overlay {
            shape.stroke(Color.qInk.opacity(0.08), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .background {
            shape.fill(Color.qBase)
                .shadow(color: .black.opacity(0.16), radius: 18, y: -4)
        }
        .padding(.horizontal, 6)
        // Down to the screen's edge, as the keyboard it stands in for is.
        .padding(.bottom, -bottomInset)
        .onChange(of: dragging) { _, now in
            guard !now else { return }
            if !letGo, pulled != 0 { withAnimation(resize) { pulled = 0 } }
            letGo = false
        }
    }

    private var grid: some View {
        GeometryReader { geo in
            let side = ((geo.size.width - 2 * Self.gap) / 3).rounded(.down)
            let columns = Array(repeating: GridItem(.fixed(side), spacing: Self.gap), count: 3)
            ScrollView {
                LazyVGrid(columns: columns, spacing: Self.gap) {
                    if library.access == .limited {
                        ChooseMoreTile(side: side, shape: Rectangle())
                    }
                    ForEach(0..<library.count, id: \.self) { i in
                        if let asset = library.asset(at: i) { tile(asset, side: side) }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, bottomInset + Space.l)
            }
            .scrollIndicators(.hidden)
            .overlay {
                if library.count == 0 && library.access == .full {
                    Text("No photos yet")
                        .font(.subheadline)
                        .foregroundStyle(Color.qInk2)
                }
            }
        }
    }

    private func tile(_ asset: PHAsset, side: CGFloat) -> some View {
        let id = asset.localIdentifier
        let n = picked.firstIndex(of: id).map { $0 + 1 }
        return Button { toggle(asset) } label: {
            PhotoSquare(asset: asset, side: side)
                .overlay { if let n { PickedMark(number: n, shape: Rectangle()) } }
                .contentShape(.rect)
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        // Ten picked, the rest wait their turn.
        .opacity(full && n == nil ? 0.45 : 1)
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.2), value: n)
        .animation(.easeOut(duration: 0.2), value: full)
        .accessibilityLabel(PhotoLibrary.label(for: asset))
        .accessibilityValue(n.map { "Picked, \($0)" } ?? "")
        .accessibilityAddTraits(n != nil ? .isSelected : [])
    }

    /// The handle at the top, the ✕ at the top left and the magnifier low at the right, over the
    /// photos.
    private var controls: some View {
        ZStack(alignment: .top) {
            Capsule()
                .fill(library.readable && library.count > 0 ? Color.white : Color.qInk2.opacity(0.35))
                .frame(width: 40, height: 5)
                .shadow(color: .black.opacity(library.readable ? 0.3 : 0), radius: 2, y: 1)
                .frame(width: 120, height: 30)
                .contentShape(.rect)
                .gesture(handle)
                .onTapGesture {
                    Haptics.selection()
                    withAnimation(resize) { tall.toggle() }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tall ? "Make the photos smaller" : "More photos")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { withAnimation(resize) { tall.toggle() } }
            HStack {
                Button {
                    Haptics.selection()
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        // A drop of dark glass, legible over light and dark photos alike.
                        .background(.black.opacity(0.32), in: .circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close photos")
                Spacer(minLength: 0)
            }
            .padding(.leading, Space.m)
            .padding(.top, 14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottomTrailing) {
            if library.readable {
                Button {
                    Haptics.selection()
                    searchPhotos()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.qInk)
                        .frame(width: 50, height: 50)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .padding(.trailing, Space.m)
                .padding(.bottom, bottomInset + Space.m)
                .accessibilityLabel("Search photos")
                .accessibilityHint("Opens the Photos picker, which can search by what's in a photo")
            }
        }
    }

    private var resize: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.42, bounce: 0.1)
    }

    /// The handle follows the finger. Let go, it settles at the nearer of its two heights, by where
    /// the flick was heading; pulled well down from the shorter, or dragged down past it from the
    /// taller, the grid goes. A flick down from the taller only brings it back to the shorter.
    private var handle: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($dragging) { _, now, _ in now = true }
            .onChanged { v in pulled = v.translation.height }
            .onEnded { v in
                letGo = true
                let base = tall ? tallHeight : restHeight
                let now = base - v.translation.height
                let heading = base - v.predictedEndTranslation.height
                if now < restHeight - 60 || (!tall && heading < restHeight - 180) {
                    Haptics.selection()
                    close()
                    return
                }
                let toTall = abs(heading - tallHeight) < abs(heading - restHeight)
                if toTall != tall { Haptics.selection() }
                withAnimation(resize) {
                    tall = toTall
                    pulled = 0
                }
            }
    }
}
