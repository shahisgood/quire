import SwiftUI
import UIKit
import SafariServices

// Links a reply cites, the way a well-made answer engine shows them: in the text, a small pill
// with the site's icon and name in place of the bare address; under the reply, a Sources button
// with the icons stacked, opening the list. Every link opens in Safari inside Quire, so you come
// straight back to the conversation.

// MARK: - Sites

nonisolated enum Site {
    /// "https://www.nytimes.com/…" → "nytimes.com".
    static func host(_ url: URL) -> String? {
        guard let h = url.host()?.lowercased(), !h.isEmpty else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// The name a pill shows: the site's own part of the address. "en.wikipedia.org" is
    /// "wikipedia", "bbc.co.uk" is "bbc".
    static func name(_ host: String) -> String {
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return host }
        let shared: Set<String> = ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or", "go", "gob", "nic"]
        if parts.count >= 3, let last = parts.last, last.count == 2, shared.contains(parts[parts.count - 2]) {
            return parts[parts.count - 3]
        }
        return parts[parts.count - 2]
    }

    /// The part of a host that someone registered: "en.wikipedia.org" is "wikipedia.org",
    /// "news.bbc.co.uk" is "bbc.co.uk". Icons are asked for by this and nothing longer, so nothing
    /// a reply might have been steered into putting in front of a real domain is ever sent on.
    static func registrable(_ host: String) -> String {
        let parts = host.split(separator: ".").map(String.init)
        // A bare name, or an address in numbers, as it is.
        guard parts.count > 2, !parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return host }
        let shared: Set<String> = ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or", "go", "gob", "nic"]
        let keep = (parts.last?.count == 2 && shared.contains(parts[parts.count - 2])) ? 3 : 2
        return parts.suffix(keep).joined(separator: ".")
    }

    /// Whether a link is a citation rather than words in a sentence: its text is the site's name,
    /// its address, or a reference number. A link whose text is prose ("the official guide",
    /// "HTTP/2 explained", a year) stays as it is, so nothing the model wrote goes missing.
    static func isCitation(_ text: String, host: String) -> Bool {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.isEmpty { return true }
        // A reference number: "1", "[12]", "^3". Up to three digits, so a year isn't one.
        let digits = t.filter { $0 != "[" && $0 != "]" && $0 != "^" }
        if !digits.isEmpty, digits.count <= 3, digits.allSatisfy(\.isNumber) { return true }
        // An address written out.
        var address = false
        for prefix in ["https://", "http://", "www."] where t.hasPrefix(prefix) {
            t.removeFirst(prefix.count)
            address = true
        }
        if address { return true }
        while t.hasSuffix("/") { t.removeLast() }
        if t == host || t.hasPrefix(host + "/") { return true }
        // "wikipedia.org" for en.wikipedia.org; never a bare ending such as "ai" or "com".
        if t.contains("."), host.hasSuffix("." + t) { return true }
        if t.contains("/") && t.contains(".") && !t.contains(" ") { return true }
        let site = name(host)
        return t == site || t.replacingOccurrences(of: " ", with: "") == site
    }

    /// The citation-style links in a piece of Markdown, in order, each once.
    static func citedLinks(in markdown: String) -> [URL] {
        guard markdown.contains("](http"), let re = try? NSRegularExpression(pattern: #"\[([^\]\n]{0,80})\]\((https?://(?:[^()\s]|\([^()\s]*\))+)\)"#) else { return [] }
        let ns = markdown as NSString
        var out: [URL] = []
        for m in re.matches(in: markdown, range: NSRange(location: 0, length: ns.length)) {
            let label = ns.substring(with: m.range(at: 1))
            guard let url = URL(string: ns.substring(with: m.range(at: 2))), let host = host(url),
                  isCitation(label, host: host), !out.contains(url) else { continue }
            out.append(url)
        }
        return out
    }
}

/// A reply's sources: what web search returned, or failing that the citation links in its text.
nonisolated struct Source: Identifiable, Hashable, Sendable {
    let url: URL
    let host: String
    var title: String?
    var snippet: String?
    var id: String { url.absoluteString }

    static func of(_ message: Message) -> [Source] {
        var out: [Source] = []
        for c in message.citations ?? [] {
            guard let url = URL(string: c.url), let host = Site.host(url), !out.contains(where: { $0.url == url }) else { continue }
            out.append(Source(url: url, host: host, title: c.title, snippet: c.snippet))
        }
        if out.isEmpty {
            for url in Site.citedLinks(in: message.content) {
                guard let host = Site.host(url) else { continue }
                out.append(Source(url: url, host: host))
            }
        }
        return out
    }
}

// MARK: - Icons

/// Each site's icon, fetched once from DuckDuckGo's icon service (which is told the site's name
/// and nothing else), kept on disk, and drawn small with softened corners. Off in Settings, no
/// icon is ever asked for, and the ones kept are thrown away. While an incognito chat is in front
/// (`quiet`), nothing is asked for and nothing is kept: an icon already here is shown, a site
/// that isn't gets the globe, so the chat's sources leave no trace here or there.
@Observable
final class Favicons {
    static let shared = Favicons()

    /// Settings → Appearance → Site icons.
    var enabled = true
    /// An incognito chat is in front: no fetching, no keeping.
    @ObservationIgnored var quiet = false
    private(set) var icons: [String: UIImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    /// When a fetch last failed, so a site that couldn't be reached is tried again later rather
    /// than never (or on every redraw).
    @ObservationIgnored private var failed: [String: Date] = [:]

    /// The icon if it's here; otherwise asks for it, and whoever read this redraws when it comes.
    func icon(_ host: String) -> UIImage? {
        guard enabled else { return nil }
        let host = Site.registrable(host)
        if let i = icons[host] { return i }
        if let at = failed[host], Date().timeIntervalSince(at) > 60 {
            failed[host] = nil
            asked.remove(host)
        }
        if !asked.contains(host) {
            asked.insert(host)
            let quiet = self.quiet
            Task { await load(host, quiet: quiet) }
        }
        return nil
    }

    /// Forgets every icon, in memory and on disk: when Site icons is turned off, and when
    /// everything is erased.
    func clear() {
        icons = [:]
        asked = []
        failed = [:]
        if let dir = Self.folder { try? FileManager.default.removeItem(at: dir) }
    }

    private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Favicons", isDirectory: true)
    }

    private static func file(_ host: String) -> URL? {
        let safe = host.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        return safe.isEmpty ? nil : folder?.appendingPathComponent(safe + ".png")
    }

    private func load(_ host: String, quiet: Bool) async {
        if let f = Self.file(host), let data = try? Data(contentsOf: f), let img = UIImage(data: data) {
            icons[host] = img
            return
        }
        // Incognito: what's already here and no more. Asked again once it's over.
        guard !quiet else {
            asked.remove(host)
            return
        }
        guard enabled, let url = URL(string: "https://icons.duckduckgo.com/ip3/\(host).ico") else { return }
        guard let fetched = try? await URLSession.shared.data(from: url),
              (fetched.1 as? HTTPURLResponse)?.statusCode == 200,
              let raw = UIImage(data: fetched.0), let icon = Self.prepare(raw) else {
            failed[host] = Date()
            return
        }
        // Turned off, or gone incognito, while it was on its way: shown from memory at most.
        guard enabled else { return }
        icons[host] = icon
        guard !self.quiet, let f = Self.file(host), let png = icon.pngData() else { return }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: f, options: .atomic)
    }

    /// Small and square, its corners softened, at the screen's scale.
    private static func prepare(_ image: UIImage) -> UIImage? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let side: CGFloat = 32
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            UIBezierPath(roundedRect: rect, cornerRadius: side * 0.24).addClip()
            let scale = min(side / image.size.width, side / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }
}

/// A site's icon as a view: the fetched icon, or a quiet globe while it comes (or if it can't).
struct SiteIcon: View {
    let host: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let icon = Favicons.shared.icon(host) {
                Image(uiImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .transition(.opacity)
            } else {
                Image(systemName: "globe")
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.medium)
                    .foregroundStyle(Color.qInk2)
                    .padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.24, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Pills in the text

/// Marks the stretch of a paragraph that is a citation pill.
nonisolated struct LinkPill: TextAttribute {
    let host: String
}

/// Draws each pill's capsule, and its site icon in the room left for it, under the text.
nonisolated struct PillRenderer: TextRenderer {
    let fill: Color
    let tint: Color
    let icons: [String: Image]
    let showIcons: Bool

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let pill = run[LinkPill.self] else {
                    ctx.draw(run)
                    continue
                }
                let bounds = run.typographicBounds.rect
                let capsule = bounds.insetBy(dx: 0, dy: -1.5)
                ctx.fill(Path(roundedRect: capsule, cornerRadius: capsule.height / 2), with: .color(fill))
                if showIcons {
                    // The two figure spaces after the opening space are the icon's room.
                    let slices = Array(run)
                    let slot = slices.count > 3
                        ? slices[1].typographicBounds.rect.union(slices[2].typographicBounds.rect)
                        : CGRect(x: bounds.minX, y: bounds.minY, width: bounds.height, height: bounds.height)
                    let side = min(slot.width, capsule.height - 5)
                    let rect = CGRect(x: slot.midX - side / 2, y: capsule.midY - side / 2, width: side, height: side)
                    if let icon = icons[pill.host] {
                        ctx.draw(icon, in: rect)
                    } else {
                        var globe = ctx.resolve(Image(systemName: "globe"))
                        globe.shading = .color(tint)
                        ctx.draw(globe, in: rect.insetBy(dx: side * 0.06, dy: side * 0.06))
                    }
                }
                ctx.draw(run)
            }
        }
    }
}

/// Turns the citation links in a paragraph into pills. Nil when there are none, so ordinary
/// paragraphs stay a single plain text.
enum LinkPills {
    struct Composed {
        let text: Text
        let hosts: [String]
    }

    static func compose(_ a: AttributedString, icons: Bool) -> Composed? {
        let runs = Array(a.runs)
        guard runs.contains(where: { $0.link != nil }) else { return nil }
        var out: Text? = nil
        var hosts: [String] = []
        var plain = AttributedString()
        var k = 0
        while k < runs.count {
            guard let url = runs[k].link else {
                plain.append(a[runs[k].range])
                k += 1
                continue
            }
            // The whole link: bold or code inside it splits it into several runs.
            var end = k
            var label = String(a[runs[k].range].characters)
            while end + 1 < runs.count, runs[end + 1].link == url {
                end += 1
                label += String(a[runs[end].range].characters)
            }
            if let host = Site.host(url), Site.isCitation(label, host: host) {
                if !plain.characters.isEmpty { out = join(out, Text(plain)) }
                plain = AttributedString()
                out = join(out, pill(host: host, url: url, icons: icons))
                if !hosts.contains(host) { hosts.append(host) }
            } else {
                for j in k...end { plain.append(a[runs[j].range]) }
            }
            k = end + 1
        }
        guard !hosts.isEmpty else { return nil }
        if !plain.characters.isEmpty { out = join(out, Text(plain)) }
        return out.map { Composed(text: $0, hosts: hosts) }
    }

    private static func join(_ a: Text?, _ b: Text) -> Text {
        guard let a else { return b }
        return Text("\(a)\(b)")
    }

    /// The site's name between narrow no-break spaces, with room at the start for its icon,
    /// so a pill never breaks across a line. Tapping anywhere on it opens the source.
    private static func pill(host: String, url: URL, icons: Bool) -> Text {
        let name = Site.name(host).replacingOccurrences(of: " ", with: "\u{00A0}")
        let open = icons ? "\u{202F}\u{2007}\u{2007}\u{202F}" : "\u{202F}\u{202F}"
        var s = AttributedString(open + name + "\u{202F}\u{202F}")
        s.link = url
        s[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = Font.footnote.weight(.medium)
        s[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.qInk2
        return Text(s).customAttribute(LinkPill(host: host))
    }
}

/// A paragraph with its citations as pills, drawn by `PillRenderer`. Redraws as icons arrive.
struct PilledText: View {
    let composed: LinkPills.Composed

    var body: some View {
        composed.text
            .textRenderer(PillRenderer(fill: Color.qInk.opacity(0.075), tint: Color.qInk2,
                                       icons: icons, showIcons: Favicons.shared.enabled))
    }

    /// The icons that have come so far. Reading them is what redraws the text as more arrive.
    private var icons: [String: Image] {
        var out: [String: Image] = [:]
        for host in composed.hosts {
            if let ui = Favicons.shared.icon(host) { out[host] = Image(uiImage: ui) }
        }
        return out
    }
}

// MARK: - Sources

/// Under a reply that cites the web: its sources' icons, stacked, and a word. Opens the list.
struct SourcesButton: View {
    let sources: [Source]
    /// Set in the thread, whose rows can't present a sheet: the chat screen shows the list.
    var onOpen: (([Source]) -> Void)? = nil
    @State private var open = false

    var body: some View {
        Button {
            Haptics.tap()
            if let onOpen { onOpen(sources) } else { open = true }
        } label: {
            HStack(spacing: Space.s) {
                if Favicons.shared.enabled {
                    HStack(spacing: -5) {
                        ForEach(Array(sources.prefix(3).enumerated()), id: \.element.id) { i, s in
                            SiteIcon(host: s.host, size: 16)
                                .padding(1.5)
                                .background(Color.qBase, in: .rect(cornerRadius: Radius.xs, style: .continuous))
                                .zIndex(Double(3 - i))
                        }
                    }
                }
                Text("Sources")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.qInk)
                Text("\(sources.count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.qInk2)
            }
            .padding(.leading, Favicons.shared.enabled ? Space.s : Space.m)
            .padding(.trailing, Space.m)
            .frame(minHeight: 32)
            .background(Color.qInk.opacity(0.06), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Sources, \(sources.count)")
        .accessibilityHint("Lists the pages this reply drew on")
        .sheet(isPresented: $open) { SourcesSheet(sources: sources) }
    }
}

/// Every source a reply drew on: its icon and site, the page's title, and a little of what it
/// said. A row opens the page in Safari, inside Quire.
struct SourcesSheet: View {
    let sources: [Source]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(sources.enumerated()), id: \.element.id) { i, s in
                        if i > 0 {
                            Rectangle().fill(Color.qRule).frame(height: 1 / 3).padding(.leading, 50)
                        }
                        row(s)
                    }
                }
                .padding(.horizontal, Space.l)
                .card(radius: Radius.l)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
            }
            .background(Color.qBase)
            .navigationTitle("Sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func row(_ s: Source) -> some View {
        Button {
            Haptics.tap()
            InAppBrowser.open(s.url)
        } label: {
            HStack(alignment: .top, spacing: Space.m) {
                SiteIcon(host: s.host, size: 22)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(s.host)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.qInk2)
                        .lineLimit(1)
                    Text(s.title ?? s.url.absoluteString)
                        .displayFont { .system(.subheadline, weight: .semibold, design: $0) }
                        .foregroundStyle(Color.qInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let snippet = s.snippet {
                        Text(snippet)
                            .font(.footnote)
                            .foregroundStyle(Color.qInk2)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.qInk2)
                    .padding(.top, Space.xs)
            }
            .padding(.vertical, Space.m)
            .contentShape(.rect)
        }
        .buttonStyle(.row)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the page")
    }
}

// MARK: - Opening links

/// Opens web links in Safari inside Quire, over whatever is on screen, sheets included.
enum InAppBrowser {
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let top = topController() else { return false }
        let config = SFSafariViewController.Configuration()
        config.barCollapsingEnabled = true
        let safari = SFSafariViewController(url: url, configuration: config)
        safari.dismissButtonStyle = .close
        top.present(safari, animated: true)
        return true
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
}

extension View {
    /// Links tapped in here open in Safari inside Quire. A link to write an email or call a number
    /// goes to the system, which asks first. Anything else (another app's own kind of link, a
    /// shortcut to run) is not followed: a reply is the model's words, or a web page's passed on,
    /// and a tap on one shouldn't be able to set something off elsewhere on the phone.
    func opensLinksInApp() -> some View { modifier(InAppLinks()) }
}

private struct InAppLinks: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            if InAppBrowser.open(url) {
                Haptics.tap()
                return .handled
            }
            switch url.scheme?.lowercased() {
            case "mailto", "tel":
                return .systemAction
            default:
                app.toasts.show("Quire only opens web links", symbol: "link")
                return .discarded
            }
        })
    }
}
