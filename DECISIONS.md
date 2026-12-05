# Decisions

Choices made in porting Quire from the PWA to native SwiftUI, one line of reasoning each. Behaviour not mentioned here was ported as the PWA's own `DECISIONS.md` and `CHANGELOG.md` describe it: the reasoning-family table, cost reconciliation, memory extraction and injection, title generation, default-model hints, the backup format.

## Platform and build

- **iOS 26 only**, as requested. Navigation bars, toolbars and sheets get Liquid Glass from the system; the composer, toasts, the jump-to-latest pill and primary buttons use `glassEffect` and the glass button styles explicitly.
- **XcodeGen instead of a committed `.xcodeproj`.** The project is generated in CI from `project.yml`, so it can't drift or be hand-edited wrong.
- **Built on GitHub Actions (`macos-26`), unsigned.** Signing happens at install time with Sideloadly, AltStore or SideStore and the user's own Apple ID, so no certificates or secrets live in the repo.
- **Swift 5 language mode, main-actor-by-default, approachable concurrency.** The code was written where no Swift compiler could be installed, so Swift 5 mode keeps concurrency diagnostics as warnings for the first builds. Value types are marked `nonisolated` so their Codable/Hashable conformances can be used anywhere. **Flip `SWIFT_VERSION` to `6.0` once a build log is clean.**
- **No third-party packages.** Everything is Apple's own frameworks: Foundation, SwiftUI, UIKit, ImageIO, Network, Charts, WebKit and PDFKit (PDF export), Photos (recent photos in the attach window), BackgroundTasks and UserNotifications (replies that finish while you're away), Security and CryptoKit (the Keychain and sign-in).
- **Bundled fonts are byte-identical to their publishers' files.** Allo from `joshpuckett/allo`; Geist Sans and Mono from the `geist` npm package (1.9.2); Geist Serif and Pixel from `vercel/geist-font`. Checked by hash in 1.7.0.

## Data

- **JSON files, not SwiftData.** The on-disk format is the PWA's backup format split into files (`chats.json`, `messages/<chatId>.json`, `presets.json`, `memory.json`, `folders.json`…), so import and export are a straight copy with no migration layer.
- **Lenient decoding everywhere.** A missing or mistyped field falls back to a default instead of failing the file, because the other side of an import may be an older or newer build of either app. A list with one unreadable entry keeps the rest. A file that can't be read at all is copied aside (`*.damaged-<time>`) before anything can be saved over it, and you're told.
- **Writes are coalesced per file for 300 ms**, then encoded and written off the main thread in order. Dragging a slider or streaming a reply never rewrites a file dozens of times a second. Everything is flushed before export, search and backgrounding.
- **Per-chat export carries only those chats** and the personas they use, never memory or settings. That includes the copy of the exact request each reply keeps (which holds the system prompt and any memory sent with it): it is stripped from a per-chat export. The PWA put everything into a single-chat export; sharing a chat shouldn't share what you've told the app about yourself. Full backups are unchanged.
- **Files made for sharing are thrown away.** Exports are written under one temporary folder, removed when the share sheet is done with them, and swept at the next launch.
- **Import merge rules are the PWA's:** chats, messages, folders and personas by id; memory added only when the text is new; day costs only for days not already present. "Replace" asks you to type "replace".
- **An imported file never changes where requests go or which key is used.** Merging leaves settings alone entirely. Replacing takes the file's settings except the API base URL, which is never read from a file, and the key, which is taken only when this iPhone has none. A backup file is data from outside; it must not be able to send your key to a server of its choosing.

## Security

- **The API key lives in the Keychain** (`AfterFirstUnlockThisDeviceOnly`), never in the settings file. Backups include it only if you switch on "Include API key". Requests use a network session that keeps no cache and no cookies on disk.
- **Links in replies open only the web.** `http` and `https` open in Safari inside Quire; `mailto` and `tel` go to the system, which asks; any other kind of link is not followed, since a reply's text can come from a web page.
- **Site icons are asked for by registered domain only** (`wikipedia.org`, never `en.wikipedia.org`), and not at all in an incognito chat.
- **Sign in with OpenRouter uses the code-display PKCE flow**, where openrouter.ai shows a code to paste back. OpenRouter's docs don't mention custom URL schemes, so a `quire://` callback could fail in ways that are hard to diagnose.
- **`HTTP-Referer`** is the Quire GitHub repository, so requests are attributed to Quire on the OpenRouter activity page.

## Streaming and lifecycle

- **One stream engine per chat (`ChatSession`), kept alive while it streams.** You can open the menu, another chat or settings mid-reply. Idle sessions are dropped when another chat opens.
- **The live reply is published at most 20 times a second** and persisted every 1.5 s and at the end. Inline Markdown is cached per paragraph, so a long reply only re-parses the paragraph that's still growing.
- **A reply carries on after you leave.** It asks iOS 26 for a continued-processing task as it starts, shown as a card you can stop it from; without one it still gets the half-minute iOS allows, and only if that runs out is the reply cancelled and kept as "interrupted".
- **A chat's turns stay with one provider.** Each request carries the chat's id as OpenRouter's `session_id`, so its turns go to the same provider and the conversation's start can be read from that provider's cache (OpenAI, DeepSeek, Gemini and others cache by themselves). Not for incognito chats, whose turns are left unlinked. Memory facts are set out in a fixed order so the system message doesn't change from turn to turn. Claude's explicit cache is a setting, off by default, because each write costs 25% more and only a reply within five minutes reads it back.
- **Costs are counted once, from what was billed.** A request that fails before anything comes back counts nothing. A continued reply adds to what the message already cost. OpenRouter's own figure replaces the estimate a few seconds later, even if you've moved to another chat. The small calls that name a chat and look for facts to remember are counted with the day, and are routed by the same provider rules as chats.
- **Autoscroll follows new text only while you're near the bottom.** Scrolling up to read stops the follow; a glass "Latest" pill brings it back. A long chat loads whole, with nothing to tap for more: its last 20,000 or so characters (four to thirty messages) are laid out in full, so it opens at its true bottom and a streaming reply never moves what you're reading, and everything older sits above in a lazy stack, built as you scroll up to it. The price is that the scroll bar can shift a little as older messages are first built. Each message is skipped on a redraw unless it changed itself, and the words of a streaming reply are watched by a view of their own, so neither scrolling nor streaming redraws the thread. The last few chats opened stay loaded, so going back to one is instant.

## Interface

- **The reading object, made native.** Replies are typeset in New York (or SF, if you choose Sans) under a small-caps folio line with the model's name and a hairline rule; your messages are raised hairline cards. Large titles throughout use the serif. One periwinkle accent marks what's alive: the streaming cursor (the same mark as the app icon), the send button, current selections.
- **The chat is home; everything else is beside it.** A menu pulled in from the leading edge holds search, Projects, Images, recent chats and the way to all of them; Settings rises from it as a sheet. Settings is groups of plain rows, each showing how it stands; spending has a page of its own.
- **Incognito leaves nothing that was said.** An incognito chat is never written to storage, never named, uses no memory, and is cleared when you leave it. What its replies cost is still added to the day's spending, as an amount only.
- **Help is one tap away.** Every generation control has an (i) that reveals what it does, in the PWA's words.
- **Destructive actions are tiered.** Archive is instant with Undo; deleting a chat or message asks once; erasing everything, replacing on import, and clearing memory ask you to type a word.
- **Text size follows Dynamic Type**, and "Reply size" shifts replies relative to it rather than overriding it.
- **Haptics are on by default.** The PWA's toggle couldn't work in iOS Safari; here it does. Importing a PWA backup keeps this device's haptics setting.
- **Emphasis is mended, not trusted.** Markdown's flanking rules leave asterisks on the page when a writer toggles italics inside an italic passage (`*…it was* growing*. Still…*`). When the parser leaves an asterisk in plain text, the paragraph is read again with each `*` and `**` as a switch, in order. A switch has a direction: one turning emphasis on has no space after it, one turning it off no space before, so `*args and *kwargs`, footnote stars and `x ** 2` are left alone, as is anything unpaired (bold left open shows its asterisks until it's closed). Asterisks in code, links, URLs or between numbers are never marks. A paragraph that parsed cleanly is untouched (`Emphasis.swift`).
- **Corners are concentric.** A thing set a padding in from a rounded edge takes that edge's radius less the padding (`Radius.panelInner`, `Radius.composerInner`), and the message box's windows take the box's own span and radius, so a window reads as the box grown upward.
- **Text files go as text.** Text-like files are sent inline in a `<document>` tag rather than as file parts, so no model needs OpenRouter's file parser to read them. A paste always goes into the box as it is, however long: turning long pastes into files (as Claude does) was tried in 1.7.2 and taken out.
- **Math is shown as TeX source** in a labelled card, copyable. Native math typesetting would need a third-party renderer; it's the most visible gap left.
- **A reply's text is selected in place.** SwiftUI's text can only be copied whole, so a finished reply's running text (headings, paragraphs, lists, quotes, rules and citation pills) is set as one read-only UIKit text view (TextKit 1), in the same face and size, with no long-press menu on the reply to fight it. A selection runs from paragraph to paragraph to the end of the reply; only code blocks, tables and math break it (a list or quote holding one keeps its shape, its text selectable in runs). Pills, quote bars and rules are drawn by the text's own layout manager. Copy gives plain words (a pill as its site's name, a task as [x]). A selection is let go of when the text view is, so tapping back on old text never brings an old selection back. "Select text" under ··· still opens the whole reply in a sheet. While a reply streams it stays SwiftUI text.

## Not verified

- **Never run by its author.** Quire is written where no Swift compiler or simulator is available. Every version is compiled on GitHub Actions and its build log read in full, but how it looks, feels and behaves on a phone has only ever been checked by the person using it. Each release note lists what to try.
- **No tests.** There is no test target yet.
- **Going back from anywhere relies on UIKit's internals.** The swipe-from-anywhere back gesture reads how the navigation controller's own pop gesture is wired, which Apple can change in any release. Each step is checked, and if the wiring differs the system's own back swipe is used instead (`Swipes.swift`).
- **Default model ids** (`deepseek/deepseek-v4-flash-0731`, `z-ai/glm-5.3-flash`) are the PWA's guesses, resolved against the live catalogue by name pattern exactly as in the PWA.
- **Web search still uses OpenRouter's `web` plugin**, which OpenRouter now marks as deprecated in favour of its `openrouter:web_search` tool. It works today; moving over is the next step for search.
