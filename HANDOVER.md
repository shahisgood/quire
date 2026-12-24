# Handover

Written on 24 December 2026 for an agent starting fresh. It covers the work from 13 to 17 December (versions 2.0 to 2.0.8), and the state of the project as checked on 24 December.

**Snapshot:** `main` and `claude/zen-lovelace-qacrlw` both point at `0b32ef1`. That commit is the published release **v2.0.8**. The working tree was clean, nothing was pushed after 17 December, and no other branches exist on the remote.

Read `CLAUDE.md` first: it holds the project's standing rules, and this file doesn't repeat them all. `DECISIONS.md` explains why things are the way they are. Its **Not verified** section is the honest list of what nobody has checked.

---

## 1. Overview

**What it is.** Quire is an iPhone chat client for [OpenRouter](https://openrouter.ai), giving one app for every model on it. It's written in SwiftUI for **iOS 26 only**, portrait only, with no third-party packages. It began as a web app (a PWA, also called "the web app"). The native app keeps that app's data model and its backup format, so backups move between the two.

**Who it's for.** People install it themselves. Each release carries an unsigned IPA, which they sideload with their own Apple ID: the README recommends Sideloadly or AltStore. The owner (GitHub `shahisgood`) plans to share it with a small community soon, so the README is written for strangers finding the repository. The owner tests every release on their own iPhone.

**The goal.** A quiet app for reading and writing, with careful design and motion. The owner's touchstones are the Claude iPhone app and Emil Kowalski's design-engineering principles (see §6). OpenRouter is the only provider for now; support for other providers was planned and then deferred (see §5).

**Stack:**
- Swift 5 language mode, with main-actor isolation by default and approachable concurrency.
- SwiftUI, plus UIKit wherever SwiftUI falls short: the chat thread, text views and gesture recognisers.
- Liquid Glass (`glassEffect`).
- Apple frameworks only: Charts, PDFKit, WebKit, PhotosUI, BackgroundTasks, UserNotifications, Security and CryptoKit.
- The Xcode project is generated from `project.yml` by XcodeGen and isn't committed.
- GitHub Actions is the only compiler: macOS 26 runners with Xcode 26.6.
- Data is JSON files on the device, and the OpenRouter key is in the Keychain.

**Repository:** `github.com/shahisgood/quire`. It's **public**, so anything committed, this file included, is public.

---

## 2. Current state

### Git
- `main` = `claude/zen-lovelace-qacrlw` = `0b32ef1` "A README for anyone who finds Quire". Its parent is `d961f61`, "2.0.8: a first-launch setup, with Quire's picks".
- No uncommitted changes, apart from this file, which I haven't committed.
- `claude/zen-lovelace-qacrlw` was the previous session's branch. A new session should work on whatever branch its own task names, starting from `main` (CLAUDE.md, "Branches").
- An old second checkout, `quire-ios` (stuck at 2.0.6), may sit beside this one in some containers. Ignore it.

### Verified
These were checked by me, by CI or against GitHub, not on a phone:
- **v2.0.8 is published** as Latest, with `Quire-2.0.8.ipa` (6,163,231 bytes).
  - The asset's sha256 matches the artifact from main build 50130210424, and the app inside reports version 2.0.8 (checked 17 December).
  - The release list was checked again on 24 December: v2.0.8, v2.0.7 and v2.0.6 are all there.
- **That main build is green and its log is clean.** It has 716 lines, and the only warnings or notes are the expected ones listed in CLAUDE.md.
- **Pure-logic tests pass on Linux against the current code**, rerun on 24 December:
  - 23 checks on `QuirePicks` (apply, round-trip, falling back when a pick disappears) and `SetupRecord.decide` (when setup opens);
  - 12 checks on setup's thinking choice (`SetupThinking`).
  - These tests live outside the repository (see §8).
- **Every model setup picks is in OpenRouter's live catalogue** as of 24 December (489 models), and so are the two older built-in defaults.
- **Auto changes nothing else** (17 December). A before-and-after harness ran every reasoning setting against all 372 thinking models of that day's catalogue. Every setting other than Auto produced identical request payloads and dial positions, and Auto sends no `reasoning` field.

### Unverified
Nobody has run these on a phone:
- **The whole 2.0.8 first-launch setup:**
  - how it looks, and its spring, swipe back, staggered entrances and the lift onto the chat;
  - the mark writing itself out, the keyboard on the Connect step, and the Paste button;
  - the restore path, and the notifications prompt.
- **The Auto thinking level in real chats.** In particular, no model that always thinks has been sent a request with Auto, which leaves out the reasoning field (see DECISIONS, Not verified).
- **The README's Sideloadly and AltStore steps.** They were written from each tool's own guide. The owner installs with a paid certificate through FlareStore, so their testing doesn't cover these steps either.
- **The 2.0.7 import fix.** The owner had reported that importing a backup did nothing. 2.0.7 removed every cause that could be found, but the owner hasn't said whether it now works.
- **Most 2.0.x interaction work** beyond what the owner confirmed (see §3). DECISIONS → Not verified lists each item and where to look.

### Half-finished
- **The 2.1.0 plan.** It covers multi-provider support and a fuller first launch, on a planning board at https://claude.ai/artifact/SJEVyHjMjwpoqvM9DCa5iJ (a claude.ai artifact on the owner's account).
  - The owner approved the first-launch half, which became 2.0.8 (OpenRouter only).
  - The providers half is parked until users ask for it.
- **The owner's feedback on 2.0.8 hasn't come in.** The last session ended right after publishing it.

### Broken, or known not to be right
- **Selecting text in a reply is still partly broken**, by the owner's report after 2.0.5.
  - Their complaints were: selection stopping while scrolling, the view not scrolling with the finger, and the highlight running past the text.
  - 2.0.5 fixed some of it. The owner said not everything was fixed, but **asked to leave it alone for now**. Don't start on it without their go-ahead.
- **Possible: delete and reinstall skips setup.** I found this by reading the code; it hasn't been reproduced.
  - iOS usually keeps Keychain items after an app is deleted. `SetupRecord.decide` then sees no setup record, a key and no chats, and marks setup done.
  - So a reinstall lands in an empty Quire on the built-in defaults: `DefaultModels` in `Types.swift`, which are older models and a Dark theme, not Quire's picks.
  - To test a real first launch, use **Settings → Data & backup → Erase everything** instead.
- **Stale comment:** the header comment in `.github/workflows/build.yml` still mentions SideStore, which the README no longer recommends.

---

## 3. What was done (2.0 → 2.0.8)

Earlier history (1.x) is in `git log`. Every feature is described in `FEATURES.md`, and each choice in `DECISIONS.md`.

| Version | What changed | Main files |
|---|---|---|
| 2.0 (13 Dec) | The glass **island**, a floating bar at the foot with the three "places" (Chats, Projects, Images). New chat becomes the message box. The thinking dial, the + list, favourites, and a swipe back from anywhere. | `Views/Island.swift`, `App/QuireApp.swift`, `Views/ComposerView.swift`, `Views/Thinking.swift`, `Design/Swipes.swift` |
| 2.0.1 ("2.0H1" in the owner's words; four commits) | The places' own header, which collapses as you scroll. Titles set in the real cuts of the typeface. The island shows only a lens, with no pill behind it. Quire draws its own photo grid, three across. A steadier hold on +. The incognito ghost's flight. Projects made on their own card. | `Views/PlaceHeader.swift`, `Views/Photos.swift`, `Views/IncognitoFlight.swift`, `Views/ProjectViews.swift` |
| 2.0.2 / 2.0.3 | The island had been showing over the message box everywhere, which the owner called critical; it now folds into every chat. **2.0.3 is the owner's own fix**, which I reviewed and shipped: a chat's move is stepped by Quire's own display link (`ChatStage`), so the island folds in step. The owner confirmed it fixed the bug. | `App/QuireApp.swift` (`ChatStage`), `Views/Island.swift` |
| 2.0.4 | Holding a place on the island should raise its recent chats sooner: a shorter hold timer. **The owner said it didn't help.** | `Views/Island.swift` |
| 2.0.5 | Eight fixes, listed after this table. | `ContextPanel.swift`, `QuireApp.swift`, `Swipes.swift`, `ReplyText.swift`, `Thread/ThreadViewController.swift`, `ComposerView.swift`, `Island.swift`, `IncognitoFlight.swift` |
| 2.0.6 | 2.0.5 left a hard dark band across the top of chats, which the owner disliked strongly. The ring went back into the bar's shared glass at 23 pt, and the thread's top edge effect was set to soft. The owner didn't raise it again. | `Views/ContextPanel.swift`, `Views/Thread/ThreadViewController.swift` (`topEdgeEffect`) |
| Releases (16 Dec) | Every new version on `main` is published as a GitHub release with its IPA. A separate `release` job runs on Ubuntu with a write token, while the build job stays read-only. The notes are the commit messages since the last tag, with trailers stripped. | `.github/workflows/build.yml`, `.github/release.py` |
| 2.0.7 | Backup import reworked. Before, picking a file did nothing on the owner's phone. Now the file is read off the main thread through a file coordinator, so iCloud files are fetched first. Files iOS doesn't call JSON are accepted. Each list is read entry by entry, so one bad chat doesn't sink the file. What's in the file is shown inline on the Data page, with Merge / Replace / Don't import, instead of a dialog that iOS could drop. | `State/Backup.swift` (`PickedFile`, `BackupBundle`, `importBackup`), `Models/Types.swift` (`Lossy`, `lossyList`), `Views/SettingsView.swift` (Data & backup) |
| 2.0.8 | **First-launch setup** and the **Auto thinking level**; see below. | listed below |
| Docs (2.0.8) | README rewritten for visitors: no build-it-yourself steps, Sideloadly and AltStore steps, and a note that SideStore doesn't install Quire at the moment. The long feature tour moved to the new `FEATURES.md`. DECISIONS and CLAUDE.md updated. | `README.md`, `FEATURES.md`, `DECISIONS.md`, `CLAUDE.md` |

The eight 2.0.5 fixes:
- The context ring is a true circle.
- A chat's move is faster (0.38 s from a tap, 0.34 s from a swipe), and catching it mid-move no longer freezes the screen (`ChatStage.reconcile`).
- Reply selection: trimmed highlight rects and autoscroll near the edges. This was only partly successful; see §2.
- The photo grid closes cleanly.
- Holding + no longer collapses an open message box.
- The island's hold is timed by a UIKit recogniser from the moment of touch (`IslandFinger`, `FingerRecognizer`) instead of a SwiftUI drag gesture.
- Incognito ghost flight: a clean start and end.

### 2.0.8 in detail
- **Setup** (new folder `Quire/Views/Setup/`):
  - `SetupView.swift`: the three steps (welcome → connect → picks) side by side, moved by one interruptible spring (`go(_:velocity:)`).
    - Swipe right anywhere to go back, through `SidewaysPan` in `Design/SettingsKit.swift`: let go a third of the way across, or faster than 300 pt/s, to commit; otherwise it resists and springs back.
    - A glass back button and step marks. The lift away at the end grows 4% as it fades and blurs.
  - `SetupPages.swift` holds the three pages:
    - The welcome: the mark writes itself out. "Restore from a backup" appears only when Quire is empty.
    - Connect: sign in with OpenRouter, which shows a code to paste back (a PKCE flow), or paste a key. The key is checked at once and the page shows its credit and model count; "Connect later" goes on without one.
    - "Ready when you are": one card of eight rows, each opening a small page. Start chatting.
  - `SetupChoices.swift`: the small pages (model, favourites, thinking, memory, titles, search, look, notifications) and `SetupThinking`.
- **Quire's picks** (`Core/QuirePicks.swift`):
  - The picks:
    - main model DeepSeek V4.1 Flash (1214);
    - favourites: that model, Claude Opus 5.5, GPT-6.3 Astra, Gemini 4 Hydrogen and GLM 5.4;
    - titles and memory model Ling 3.1 Flash, one model for both;
    - thinking Auto, memory on, chat names Smart, look following the phone.
  - `reconcile` swaps a pick that OpenRouter drops for the newest model matching its pattern.
  - `SetupRecord` keeps where setup stands in UserDefaults under the key `quire.setup`, and `decide` chooses whether setup opens.
- **Wiring:**
  - `State/AppModel.swift`: `beginSetupIfNew()` (run at launch), `runSetupAgain()` and `finishSetup()`, plus `isEmpty`.
  - `App/QuireApp.swift`: setup is an overlay in `RootView`, and `finishSetup()` starts a fresh chat under it before lifting.
  - `State/Backup.swift`: `wipeEverything()` clears the record so setup returns.
  - `Views/SettingsView.swift`: About → "Run setup again".
  - `Design/Components.swift`: `QuireMark` gained `writesOnAppear` and `active`.
- **Auto thinking:**
  - `Models/Types.swift` adds `ReasoningSettings.auto: Bool?` and `isAuto`.
  - `Core/Params.swift`: Auto sends no `reasoning` field, only `{"exclude": true}` when the trace is hidden.
  - `Views/Thinking.swift`: Auto is a dial-menu row after Off wherever a model has more than one level.
  - `State/ChatSession.swift` adds `setThinkingAuto()`; `Views/ParamsEditor.swift` puts Auto in the Settings → Models strip; `Views/MessageSheets.swift` shows "Reasoning: Auto" in a message's info.
  - 2.0 already showed an "Auto" for models that can't be told not to think; 2.0.8 makes it a stored choice for any model.

---

## 4. What didn't work, and what I couldn't do

- **The island hold stayed slow through two attempts.**
  - The owner reported it after 2.0.1 and again after 2.0.4. 2.0.4 shortened the hold timer from 0.45 s to 0.3 s, which changed nothing, so the timer wasn't the cause.
  - 2.0.5 replaced the SwiftUI gesture with a UIKit recogniser timed from touch-down. **Whether that fixed it is unconfirmed.**
  - Next to try: iOS may delay touches near the home indicator while it watches for the swipe home. Raise the island, or defer the system gesture there (DECISIONS → Not verified, "Why the island's hold was slow").
- **Reply text selection** is only partly fixed (see §2). It's parked at the owner's request.
- **The 2.0.5 ring styling caused a hard band.** Hiding the bar item's shared glass to draw a custom glass ring hardened the scroll-edge effect into a dark band, and 2.0.6 reverted it. Why iOS did that wasn't investigated.
- **The current text of Emil Kowalski's skills couldn't be checked.**
  - The owner asked to use "Emil's skills" and check they're up to date. Adding the `emilkowalski/skills` repository to the session was refused by the permission system, and a request to fetch one of his posts on X was also refused. Don't retry either route.
  - From public listings: interrupt-ui v1.0.2 matched the copy used. emil-design-eng was updated on 2 November 2026, but its new text couldn't be read, so the older copy plus the rules his blog states were used.
  - Next time, ask the owner to add the repository to the session or paste the skill.
- **Cloud sessions can't create, edit or delete GitHub releases** (HTTP 403). Only the workflow's `release` job publishes them, and only the owner can change notes afterwards. So a release's notes are fixed at publish, which is why commit messages are written for installers.
- **GitHub GraphQL and `gh` porcelain are refused** in cloud sessions: `gh pr`, `gh release list`, `gh repo view` and the like. Use `gh api` REST.
- **GitHub's macOS runners were short of capacity.** On 17 December, five build attempts failed with "The job was not acquired by Runner of type hosted even after multiple attempts" after about 15 minutes in the queue, before any step ran. That's not a code failure: rerun the same run (`POST …/runs/ID/rerun`), and don't dispatch a second run on the same ref (see §8).
- **No UI can be seen from a cloud session:** there's no Xcode, simulator or screenshot. Everything visual was written from code and reasoning alone, and the owner is the only one who has seen it.
- **The cause of the original import failure was never observed** (2.0.7). There was no log from the owner's phone, so every likely cause was removed instead.
- **The advisor tool often timed out** in the old session. When it does, carry on.

---

## 5. Decisions

Each is the choice, then its reason. DECISIONS.md has many more; these are the ones a newcomer most needs.

- **Multi-provider support is deferred** (owner, 17 December). The board planned direct keys for Anthropic, OpenAI, DeepSeek, Moonshot and others, alongside OpenRouter. The owner wants to wait until users ask, since the first audience is a small community. The board still holds the design: connections, dialect adapters, and how model identity maps across providers.
- **Setup's shape: "connect, then one card"** (option B on the board), chosen by the owner. Rejected were A, guided pages with a fast lane, and C, setup asked as a chat (slower to scan, awkward to go back in, harder with VoiceOver).
- **Setup's picks are applied when setup first opens, not as a draft at the end.** The card then shows real settings, and a change takes effect as it does in Settings, with no draft to lose. This differs from the board, which described a draft applied at Start chatting.
- **One model for titles and memory**, not two (owner's pick).
- **Thinking defaults to Auto, stored as a separate optional `auto` flag** rather than a fourth mode. Older builds and the web app read it as plain settings. A backup with Auto read by 2.0.7 comes out as Off rather than failing, and settings without Auto encode byte-for-byte as before.
- **Setup's state lives in UserDefaults, not in settings.** A backup never carries it, and Replace doesn't undo it.
- **Setup opens by itself only on a Quire with no key and no chats.** An existing install that updates is marked done. "Run setup again" reopens it over the current settings.
- **Restore from the welcome only into an empty Quire.** It replaces without the typed "replace" confirmation that Settings asks for.
- **A key is checked at once.** A 401 or 403 isn't kept; one that can't be checked offline is kept.
- **Notifications are asked for only when the user turns them on.**
- **Sign-in uses OpenRouter's code-display PKCE flow, not a URL scheme.** OpenRouter's docs don't cover custom schemes.
- **README for visitors, with no build steps** (owner): every release carries the IPA. It recommends Sideloadly and AltStore; SideStore wasn't installing Quire in December 2026.
- **Every version is a published GitHub release** (owner, 16 December). Artifacts expire after 30 days; releases stay.
- **A green branch build comes before fast-forwarding `main`** (my process). A green main build publishes the release at once, and it can't be edited from a session.
- **Docs-only commits ride with the next version** instead of going to `main` alone. A push to `main` costs a full macOS build, and the owner questioned an extra one. Its message would also become a heading in the next release's notes. For 2.0.8, an internal docs commit was folded into the README commit for that reason.

---

## 6. The owner's preferences

### Design and behaviour
- **Precision, polish and natural feel.** The owner's own words are "with precision", "seamless, functional and aesthetic", "naturally, obviously", and "that's not natural/awkward" about anything that jumps or behaves oddly. Motion and gestures matter as much as function.
- **The Claude iPhone app is the reference.** Examples: no background pill behind the island's tabs, "like how Claude does it"; a photo picker like Claude's expanded photos view, three across. Earlier design boards (claude.ai artifacts) set the look: "Quire redesign, part two" at https://claude.ai/artifact/AG6KpRqL3u3cw9SBx9UvRH. Match what the boards showed, typography included.
- **Emil Kowalski's principles** for motion:
  - ease-out entrances;
  - springs that start from where things are, so they can be interrupted;
  - never make the user wait for an animation;
  - state changes on the tap;
  - momentum and resistance on drags;
  - a press scale of about 0.97;
  - never animate from scale 0;
  - Reduce Motion becomes a cross-fade;
  - hit areas of 44 pt or more;
  - exits faster than entrances;
  - staggers of 30–80 ms.
- **Speed matters.** The owner noticed chats opening slower than before 2.0, and a hold that "takes way too long".
- **Add sensible small improvements unasked, and say what they're for.** The 2.0.1 request: "Any natural QOLs that make sense, add and let me know what they are for."

### Workflow
- **When asked to plan, plan only:** no Swift code. Plans go in an artifact board of choices the owner can tick, as was done for 2.0 and 2.1.0.
- **Ship as numbered versions** that the owner names (2.0.5, 2.0.8…). The owner tests from the published release.
- **Standing permission to push to `main`**, by fast-forward only. Always `git fetch`, check `git merge-base --is-ancestor origin/main <sha>`, then `git push origin <sha>:refs/heads/main`. **Never open pull requests.**
- **Commit messages become release notes**, so write them for the person installing: what changed, in plain words, and how to see it.
- **Finish every change with a short list of what to try on the phone** (CLAUDE.md).
- **Report back clearly, including what wasn't fixed or verified.** When the owner sends their own code changes, review them, say what you think, then ship.
- **Don't waste CI runs.** The owner asked why an IPA was being built "for the README". Explain builds briefly when they happen.
- **CLAUDE.md voice:** comments, README and DECISIONS say why, in plain full sentences with British spelling. App prompts are written plainly.

### Corrections the owner had to repeat
1. **The island hold is too slow.** Raised after 2.0.1, again after 2.0.4, and again in the 2.0.5 request. See §4.
2. **Reply text selection is broken.** Raised in the 2.0.5 request, and again after 2.0.5 ("not everything was fixed"), then parked.
3. **The island showing over every screen.** Reported as critical, and "It still was not fixed" after the first attempt, at which point the owner wrote the fix themselves (2.0.3).
4. **Typography not matching the board:** the "Chats" and "Projects" titles were in the default font in 2.0. Fixed in 2.0.1.

---

## 7. Code map

All paths are under `Quire/`, about 34,000 lines of Swift.

**App**
- `App/QuireApp.swift`:
  - `RootView`: the navigation root, the overlays (setup, toasts, the launch cover) and the chat "stage".
  - `ChatStage`: steps the slide of a chat in and out on a display link, and `reconcile` makes sure a chat is always in front at rest.
- `App/QuickActions.swift`: Home Screen quick actions, and the app and scene delegates.

**State** (the heart)
- `State/AppModel.swift`: the `@Observable` model for settings, catalogue, chats, personas, memory, projects, costs, routes and setup state. Views read it from the environment.
- `State/ChatSession.swift`: one chat thread. It assembles requests (`requestMessages`), runs the stream, and handles retry, branch and the thinking setters. It talks to `Core/OpenRouter.swift` through `Core/Params.swift`.
- `State/Backup.swift`: export, import (`PickedFile`, `BackupBundle`, `importBackup`) and `wipeEverything`.
- `State/MemoryExtractor.swift` and `State/SpendAnalytics.swift`.

**Core**
- `Core/OpenRouter.swift`: the HTTP client, SSE parsing, the catalogue, key details and sign-in (`authURL`, `exchange`).
- `Core/Params.swift`:
  - `RequestBuilder` assembles the request body; `isClaude` is the only Claude check.
  - `ReasoningStyle` is the per-model-family table of thinking controls.
- `Core/Store.swift`: the JSON files on disk, with writes coalesced for 300 ms by an actor `DiskWriter`, plus search.
- `Core/Memory.swift`: the memory prompts and logic. The extraction parser reads the prompt's exact operation names.
- `Core/QuirePicks.swift`: setup's picks, and `SetupRecord`.
- `Core/Keychain.swift`, `Attachments.swift`, `BackgroundReplies.swift`, `ReplyNotices.swift`, `ChatPDF.swift`, `Format.swift`, `Services.swift` (Haptics, Connectivity, ToastCenter).

**Models**
- `Models/Types.swift`: every saved type, each decoding field by field with `c.lenient(...)` (a CLAUDE.md rule); `DefaultModels`; `ReasoningSettings`.
- `Models/JSONValue.swift`.

**Design**
- `Design/Theme.swift`: the palette, `ThemeStore`, typefaces, the `Motion` tokens and spacing.
- `Design/Flair.swift`: `.entrance(...)`, the staggered arrivals, and `ContextRing`.
- `Design/SettingsKit.swift`: settings building blocks, and `SidewaysPan`.
- `Design/Components.swift`: `QuireMark`, `MeterBar`, `TypedConfirmSheet` and more.
- `Design/Swipes.swift`: back from anywhere, keyboard swipes.
- `Design/Panels.swift`, `Design/Toasts.swift`, `Design/Marks.swift`.

**Views**
- `Views/Island.swift`: the floating glass bar with the places, its hold for recent chats (`IslandFinger`), and `ChromeMetrics`.
- `Views/ChatView.swift`: a chat screen, hosting the thread and the composer.
- `Views/Thread/`: the thread itself, a UIKit collection view of SwiftUI message cells.
  - `ThreadViewController.swift`: layout, the autoscroll follow rule, keyboard insets and the selection autoscroll.
  - `ThreadLayout.swift` and `ChatThread.swift`.
  - The DECISIONS entry "Autoscroll follows new text…" explains how it works.
- `Markdown/`: the parser, the native renderer, and `ReplyText.swift`, where `ReplyUITextView` handles reply text and selection.
- `Views/ComposerView.swift`, `ComposerTextView.swift` and `ComposerPanels.swift`: "the box", meaning the message box, with the + hold, the photo strip and grid, and the attach and model windows.
- Other views:
  - `Views/Thinking.swift`: the thinking dial and menu.
  - `Views/ParamsEditor.swift`: Settings → Models.
  - `Views/SettingsView.swift` (the largest file): all of Settings.
  - `Views/Setup/`: first launch.
  - `Views/ModelPickerView.swift`, `ChatListView.swift`, `ProjectViews.swift`, `Photos.swift`, `IncognitoFlight.swift`, `PlaceHeader.swift`, `PullToSearch.swift`, `SearchScreen.swift`, `MemoryView.swift`, `SpendingViews.swift`, `WritingSpace.swift` and the rest.

**Build and release**
- `project.yml`: the XcodeGen spec, version (`MARKETING_VERSION`), Info.plist keys and fonts.
- `.github/workflows/build.yml`: the `build` job (macOS) and the `release` job (Ubuntu, `main` only).
- `.github/release.py`: reads the IPA's version and writes the notes.
- `Support/`: Info.plist is generated there, and it's git-ignored.

**How a message flows:**
1. `ComposerView` sends to `ChatSession`.
2. `ChatSession` builds the request with `RequestBuilder` (Params) and streams it through `OpenRouterClient`.
3. Events update the `Message` in `ChatSession`, which `ThreadViewController` renders through the `Markdown/` views.
4. `AppModel` persists everything through `Store`.

---

## 8. How to run it

**There's no local build in a cloud session.** GitHub Actions is the compiler.

**On a Mac with Xcode 26.6** (I haven't run this myself, but CI runs exactly these steps):
```sh
brew install xcodegen
xcodegen generate
open Quire.xcodeproj          # or build as CI does:
xcodebuild -project Quire.xcodeproj -scheme Quire -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

**From a cloud session, using GitHub's REST API only:**
```sh
# Build a branch (pushes to non-main branches don't build by themselves):
gh api -X POST repos/shahisgood/quire/actions/workflows/build.yml/dispatches -f ref=<branch>
# Watch runs, jobs and logs:
gh api 'repos/shahisgood/quire/actions/runs?per_page=5' --jq '.workflow_runs[]|[.id,.status,.conclusion,.head_branch,.head_sha[0:7]]|@tsv'
gh api repos/shahisgood/quire/actions/runs/<RUN>/jobs --jq '.jobs[]|[.id,.name,.status,.conclusion]|@tsv'
gh api repos/shahisgood/quire/actions/jobs/<JOB>/logs > build.log
# A job cancelled with "not acquired" (no runner) — rerun the same run:
gh api -X POST repos/shahisgood/quire/actions/runs/<RUN>/rerun
gh api repos/shahisgood/quire/check-runs/<JOB>/annotations   # shows the reason
```

How runs behave:
- The workflow's concurrency group is per ref and has `cancel-in-progress`, so a new run on the same ref cancels the running one. A push to the same branch does too, if that push triggers the workflow, and only `main` pushes do.
- Waiting for a macOS runner can take 15 minutes or more.
- A clean build log is about 716 lines. Read all of it: CLAUDE.md lists the only acceptable warnings, plus some notes: three "note: Emplaced", the codesigning-identity note and the dependency-graph notes. Any other warning needs fixing.

**Releasing:**
1. Bump `MARKETING_VERSION` in `project.yml`, and update README, FEATURES and DECISIONS.
2. Get a green branch build with a clean log.
3. Fast-forward `main`.
4. The main build's `release` job publishes `v<version>` with `Quire-<version>.ipa` (it skips if that tag already has a release).

To verify a release:
```sh
gh api repos/shahisgood/quire/releases/tags/v<X> --jq '{tag_name,draft,target_commitish,assets:[.assets[]|{name,size,digest}]}'
gh api repos/shahisgood/quire/releases/latest --jq .tag_name
python3 .github/release.py notes v<previous>..HEAD    # preview notes locally before pushing main
```
To compare the asset with the build, download the run's `Quire-ipa` artifact (`/actions/runs/<RUN>/artifacts`, then `/actions/artifacts/<ID>/zip`). Compare its `Quire.ipa` sha256 with the asset's `digest`, and run `python3 .github/release.py version Quire.ipa`.

**Tests:**
- There's no test target. The owner tests on the phone.
- The old session also type-checked and ran pure-logic Swift on Linux. With a Swift 6.3 Linux toolchain from swift.org (check its signature), compile files that don't import SwiftUI together with a `main.swift` of checks. Those files are `Models/Types.swift`, `Models/JSONValue.swift`, `Core/Format.swift`, `Core/Params.swift` and `Core/QuirePicks.swift`. Use these flags:
  ```
  -swift-version 5 -default-isolation MainActor -strict-concurrency=minimal
  -enable-upcoming-feature NonisolatedNonsendingByDefault -enable-upcoming-feature InferIsolatedConformances
  -enable-upcoming-feature InferSendableFromCaptures -enable-upcoming-feature GlobalActorIsolatedTypesUsability
  -enable-upcoming-feature DisableOutwardActorInference
  ```
- Those harnesses lived in the old session's scratch space and **aren't in the repository**.
  - The picks test took a saved copy of OpenRouter's `/api/v1/models` as its argument.
  - It checked `QuirePicks.apply`, the settings round-trip, `reconcile` fallbacks, own choices kept, an empty catalogue, and the truth table of `SetupRecord.decide`.
  - Rewrite them if needed.
- `curl https://openrouter.ai/api/v1/models` needs no key. CLAUDE.md requires checking it before changing request fields.

**Environment variables (names only):**
- The app needs none: the OpenRouter key is entered in the app and kept in the Keychain.
- The release job sets `GH_TOKEN` and `GH_REPO` itself from the workflow's own token and repository name, and uses the Actions built-ins `GITHUB_RUN_ID` and `GITHUB_SHA`.
- The repository holds no secrets.

**Installing:** download the IPA from the latest release and follow README → Install.

---

## 9. Known bugs and risks

**Known or likely bugs**
- Reply text selection is only partly fixed (parked; see §2).
- Delete and reinstall may skip setup and land on older defaults (§2). This comes from reading code, not from a reproduction.
- If a user connects a key and iOS closes Quire before Start chatting, setup won't reopen (decided by design in `SetupRecord.decide`). The picks are already applied, but the user never saw the card. Minor.
- Web search uses OpenRouter's `web` plugin, which OpenRouter has marked deprecated in favour of the `openrouter:web_search` tool.

**Fragile code: read the DECISIONS entry before touching any of these**
- `Views/Thread/ThreadViewController.swift`, which owns the layout, follow rule, keyboard insets and selection autoscroll. Many on-device-only behaviours depend on its timing.
- `Views/Island.swift` and `ChatStage` in `App/QuireApp.swift`. The island's fold is tied to the stage's display-link spring through `Island.fold`, `stretchStart`, `morph`, `BoxArrival.handover` and `ChromeMetrics`. The island-over-everything bug came from here.
- `Design/Swipes.swift`: back from anywhere reads UIKit's private wiring of the pop gesture, and falls back to the system's own swipe if that wiring changes.
- `Views/ComposerView.swift`: the + hold, the photo strip and grid, and keyboard hand-offs (`ComposerUITextView.active`).
- `Markdown/ReplyText.swift`: `ReplyUITextView`'s selection overrides (`selectionRects(for:)`, `caretRect(for:)`).
- `Views/Setup/SetupView.swift`: `SidewaysPan` makes page scrolling wait a few points to see which way a finger is going. If scrolling in setup feels sticky, look there.
- **Saved-data compatibility.** Every field of user data decodes leniently with a default, and backups must round-trip in the web app's format (CLAUDE.md). Adding a field the plain-`Codable` way breaks old files.
- **Release notes are permanent.** Once published, only the owner can edit them, so check `release.py notes` locally before pushing `main`.

**Process risks**
- macOS runner shortages can stall a release for an hour or more.
- No automated tests: every change rests on careful reading plus the owner's phone.
- `project.yml` still says to switch `SWIFT_VERSION` to 6.0 once the log is clean (it is clean). That's a large change and needs several builds.

---

## 10. Next steps

### Fixes, in order
1. **Get the owner's results from testing 2.0.8 and fix what they find.** Start with DECISIONS → Not verified, then the 2.0.8 entries and `Views/Setup/`. The test plan given to the owner:
   - Update over 2.0.7: nothing should change.
   - Settings → About → Run setup again: look, gestures, and interrupting the motion.
   - Export with "Include the API key" on, then Erase everything: setup appears with the picks. Sign in, check Auto thinks on DeepSeek, and Start chatting.
   - Erase again, then use "Restore from a backup" on the welcome.
2. **Ask whether the island hold is fast enough now** (2.0.5). If not, start at `Island.swift` (`IslandFinger`, `FingerRecognizer`) and the DECISIONS note about the home indicator.
3. **Ask whether backup import works on the owner's phone** (2.0.7). If not, get the toast's wording or a screenshot first. Start at `State/Backup.swift` (`PickedFile`) and the Data & backup page in `SettingsView.swift`.
4. **Decide with the owner about the reinstall case** (§2). One option: open setup when there's no record and no chats, even with a key. Start at `SetupRecord.decide` in `Core/QuirePicks.swift` and `beginSetupIfNew` in `AppModel.swift`.
5. **Reply text selection**, only when the owner says to resume. Start at `Markdown/ReplyText.swift` and the selection code in `ThreadViewController.swift`, then DECISIONS (the selection entries).
6. Small, to ride with the next version: remove the SideStore mention from the header comment in `build.yml`.

### Enhancements
1. **Move web search to `openrouter:web_search`.** Check OpenRouter's docs and catalogue first (CLAUDE.md, Models). The plugin is added in `RequestBuilder` (`Core/Params.swift`, look for `body["plugins"]`).
2. **Multi-provider support (the rest of 2.1.0), only when the owner asks.** The design is on the board at https://claude.ai/artifact/SJEVyHjMjwpoqvM9DCa5iJ:
   - connections, each with its own Keychain item;
   - dialect adapters for Anthropic Messages, OpenAI Responses and OpenAI-compatible chat;
   - model ids mapped to OpenRouter-style ids;
   - costs estimated from catalogue prices;
   - fixed base URLs for known providers, never taken from a backup.

   Start at `Core/OpenRouter.swift`, `Core/Params.swift` and `State/ChatSession.swift`. Setup's Connect step is where the choice of provider would go.
3. **Swift 6 language mode** (`project.yml`). Plan for several CI rounds of fixes.
4. **A test target, or a small Linux-checkable package of pure logic** (Params, QuirePicks, backup decoding), to stop relying on harnesses kept outside the repository. Ask the owner first.

---

## 11. Start here

1. Read **`CLAUDE.md`**, then this file.
2. Read **`DECISIONS.md`**, especially **Interface** (the 2.0.8 entries near the top of the list) and **Not verified**.
3. Read **`README.md`** and **`FEATURES.md`** to know the app as a user does.
4. Then the code, in this order:
   1. `App/QuireApp.swift` (RootView and ChatStage);
   2. `State/AppModel.swift`;
   3. `State/ChatSession.swift`;
   4. `Core/Params.swift`;
   5. `Views/Setup/SetupView.swift`.

**First task:** ask the owner how 2.0.8 went on their phone. Cover setup, Auto, the island hold and backup import, as in §10, fixes 1–3. Don't start new features until that's answered. When changes are made, ship them as the next version the owner names: version bump, docs, green branch build, read the full log, fast-forward `main`, check the release, then give the owner a list of what to try on the phone.
