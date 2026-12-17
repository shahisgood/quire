<p align="center">
  <img src="Quire/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="112" alt="Quire's icon: three lines of text and a periwinkle cursor, on near-black.">
</p>

<h1 align="center">Quire</h1>

<p align="center">
  <b>Every AI model on OpenRouter, in one quiet iPhone app made for reading and writing.</b><br>
  Native SwiftUI · iOS 26 · Your chats stay on your iPhone
</p>

<p align="center">
  <a href="https://github.com/shahisgood/quire/releases/latest"><b>Download the latest release</b></a>
  ·
  <a href="#install">How to install</a>
  ·
  <a href="FEATURES.md">Everything it does</a>
</p>

---

Quire puts Claude, GPT, Gemini, DeepSeek and hundreds of other models in one app, through your own [OpenRouter](https://openrouter.ai) account. There's no Quire account, no server in between and no tracking: your chats are kept on your iPhone, your key in its Keychain, and you pay OpenRouter only for what you use.

## What you get

- **Any model, one key.** Choose from OpenRouter's whole catalogue, keep favourites a tap away, and switch model in the middle of a chat.
- **Made for reading.** Replies are set like the pages of a book, in Geist, Allo, New York or SF Pro, with four colour themes in light and dark.
- **Thinking you can watch and steer.** See a model reason as it works, and set how hard it thinks from a small dial beside the message box.
- **Memory.** Quire notes lasting things you mention and brings them into new chats. You can see, change or delete every fact.
- **Projects and personas.** Group related chats under shared instructions, and keep prompts with their own models and settings.
- **Nothing is lost.** Edit and resend, retry, or branch from any message; every version is kept.
- **Photos and files.** Attach pictures, PDFs and text files, and keep images the models draw.
- **Web search with sources.** Turn on search for a chat and see each page a reply drew on.
- **Costs in the open.** What every reply cost, and a spending page by day and model.
- **Incognito chats** that are never saved, and **backups** in one file you can restore any time.
- **A setup that gets you going.** On first launch Quire connects to OpenRouter with you and sets out its picks on one card: keep them or change them, then start.

The [full tour](FEATURES.md) goes through every feature in detail.

## Install

Quire isn't on the App Store. Each [release](https://github.com/shahisgood/quire/releases) comes with the app as a ready-made file, an **IPA**, which you install yourself and sign with your own Apple ID. This is called sideloading, and the first time takes about ten minutes.

### What you need

- An iPhone on **iOS 26**.
- A **Windows PC or a Mac**, and a cable for the first install.
- An **Apple ID**. A free one works, with [a few limits](#free-apple-id-limits).
- An **[OpenRouter](https://openrouter.ai) account**, with some credit, or for free models only. Quire can sign you in on first launch.

### 1. Download Quire

Open the [latest release](https://github.com/shahisgood/quire/releases/latest) and, under **Assets**, download `Quire-<version>.ipa`.

### 2. Install it with Sideloadly or AltStore

Use either one. Sideloadly is the quickest way in; AltStore can keep Quire signed on its own afterwards.

> [!NOTE]
> **SideStore** doesn't seem to install Quire at the moment (December 2026). Use Sideloadly or AltStore instead.

#### With Sideloadly (Windows or Mac)

1. Download **[Sideloadly](https://sideloadly.io)** and install it.
   On **Windows**, it needs the versions of **iTunes and iCloud from Apple's website**, which Sideloadly's page links to. If you have the Microsoft Store versions, uninstall them first.
2. Plug your iPhone into the computer, unlock it, and tap **Trust** if it asks.
3. Open Sideloadly, drag the Quire IPA into its window, check your iPhone is the device chosen, and enter your Apple ID.
4. Press **Start**, and sign in to your Apple ID when it asks (with a code from another of your devices if you use two-factor authentication). Wait until it says it's done.
5. Carry on with [Let your iPhone open it](#3-let-your-iphone-open-it).

#### With AltStore Classic (Windows 10 or later, or macOS 11 or later)

1. Download **AltServer** from **[altstore.io](https://altstore.io)** and install it.
   On **Windows**, AltStore's own guide has you install **iTunes from the Microsoft Store**, and iCloud isn't needed. (Sideloadly asks for the other kind of iTunes: follow the steps for the one you use.)
2. Plug your iPhone in, unlock it and trust the computer. Turn on syncing over Wi‑Fi for your iPhone, in iTunes on Windows or Finder on a Mac.
3. Click AltServer's icon (in the taskbar on Windows, the menu bar on a Mac), choose **Install AltStore**, pick your iPhone, and sign in with your Apple ID.
4. On the iPhone, [trust your Apple ID and turn on Developer Mode](#3-let-your-iphone-open-it), then open AltStore.
5. Download the Quire IPA on your iPhone (in Safari, so it's in Files). In AltStore, go to **My Apps**, tap **+**, and choose the IPA. Keep AltServer running on the computer, on the same Wi‑Fi, while it installs.

### 3. Let your iPhone open it

The first time you sideload with your Apple ID, iOS asks you to allow it, once:

1. **Settings → General → VPN & Device Management**: tap your Apple ID, then **Trust**.
2. **Settings → Privacy & Security → Developer Mode**: turn it on. The iPhone restarts; confirm when it asks.

### 4. Open Quire

Quire opens on its setup. Sign in with OpenRouter (it shows you a code to paste back) or paste a key from [openrouter.ai/keys](https://openrouter.ai/keys), then keep or change Quire's picks and start chatting. Coming from a backup, choose **Restore from a backup** on the welcome instead.

### Free Apple ID limits

- An app signed with a free Apple ID opens for **7 days**, then needs signing again. AltStore does it in the background while AltServer is running on the same Wi‑Fi (or tap **Refresh All** in My Apps). Sideloadly can do it too: turn on its automatic refresh when you sideload, and leave it running on the computer. Or simply install the IPA again.
- You can have at most **3** sideloaded apps at once, and make 10 app IDs a week.
- A paid Apple Developer account ($99 a year) signs apps for a year.

### Updating

Install the new release's IPA the same way, with the same Apple ID. It replaces Quire and keeps your chats. To be safe, make a backup first: **Settings → Data & backup → Export everything**.

## Privacy

- No Quire account, no server of Quire's own, no analytics.
- Chats, memory and settings are stored only on your iPhone. Your OpenRouter key is kept in the iPhone's Keychain and only ever sent to OpenRouter.
- Quire talks to `openrouter.ai` (or a server address you set yourself in Settings → Connection). Unless you turn **Site icons** off, it also asks DuckDuckGo's icon service for the icons of sites that replies cite, telling it only the site's domain.
- Incognito chats are never saved, never named and never added to memory.
- Backups are one JSON file that you keep, in the same format as the Quire web app, so they move between the two.

## Accessibility

Dynamic Type throughout, VoiceOver labels and actions on messages, a spoken notice when a reply finishes, Reduce Motion respected everywhere (movement becomes a cross-fade), and touch targets of at least 44 points.

## Under the hood

Quire is SwiftUI for iOS 26, with no third-party packages. Every release is built from this repository by GitHub Actions and published, IPA attached, on the [Releases](https://github.com/shahisgood/quire/releases) page. [DECISIONS.md](DECISIONS.md) explains why it works the way it does.

```
Quire/
  App/        entry point, navigation root, toasts
  Models/     data types (mirroring the web app's) and JSONValue
  Core/       OpenRouter client and SSE parsing, request builder, memory logic, storage,
              Keychain, attachments, formatting, connectivity, haptics, setup's picks
  State/      AppModel (settings, catalogue, chats, personas, memory, projects, costs),
              ChatSession (one thread and its stream engine), memory extraction, backups
  Markdown/   block parser, native renderer, code highlighter
  Design/     palette, type, motion tokens, shared components
  Views/      every screen and sheet; Thread/ is the chat's thread (a UIKit collection
              view of SwiftUI messages, with its own layout); Setup/ is the first launch
```

## Fonts

Geist Sans, Geist Mono, Geist Serif and Geist Pixel are by Vercel and ship under the SIL Open Font License 1.1 (`Quire/Resources/Fonts/Geist-OFL.txt`). Geist Sans and Mono are the `geist` npm package's own files (1.9.2); Geist Serif and Pixel are the TrueType files from `vercel/geist-font`. All unchanged, byte for byte. Allo is by Josh Puckett and ships under the SIL Open Font License 1.1 (`Quire/Resources/Fonts/Allo-OFL.txt`): the static OpenType cuts from Allo 1.0.1 (Regular, Medium, SemiBold and Bold, with obliques), unchanged.
