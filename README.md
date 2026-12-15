# Quire for iPhone

A native SwiftUI version of [Quire](https://github.com/shahisgood/quire), the single-user OpenRouter chat client, with everything the web app does. No backend, no accounts, no analytics. Your chats are stored only on the phone and the key lives in the Keychain. Network traffic goes to `openrouter.ai` (or the API base URL you set yourself), and, unless you turn Site icons off, to DuckDuckGo's icon service, which is told only the domain of a site a reply cites. Links you tap open in Safari inside Quire.

Requires **iOS 26**, and runs in portrait. Built on GitHub's macOS runners, so you don't need a Mac.

## What's in it

**Chat**
- Streaming replies with a live accent cursor, reasoning traces that open while the model thinks and fold away when it answers, and automatic retry with a countdown when the server is busy (429, 408, 502, 503, 504).
- Stop, continue, retry, regenerate (or regenerate with another model), and **edit and resend**. Every version is kept as a branch, with a ‹ 2/3 › switcher. A Claude reply is continued by asking it for the rest, from its last whole word, the way Claude models take it. A Claude reply that comes back blank (a model can decline a request this way) is shown as failed, with Retry and another model on offer; a continued one keeps what it had.
- Branch any message into a new chat, duplicate a chat, share it as Markdown or JSON.
- Web sources the way an answer engine shows them: a citation in a reply becomes a small pill with the site's icon and name, and a Sources button under the reply (its icons stacked) lists every page with its title and a line of what it said. Links open in Safari inside Quire. Icons come from DuckDuckGo's icon service and can be turned off (Settings → Appearance → Site icons).
- **Export a chat as a PDF**: the conversation typeset on white A4 (or US Letter) pages in your typeface and theme colours, your messages in tinted panels, replies in the reading face with their headings, lists, tables, quotes and coloured code, images inline, and page numbers at the foot when there is more than one page. It opens as a page-by-page preview first, with times and reasoning to include or leave out, then shares to Files, Mail, AirDrop or Print. From a message's menu, Chat settings, or a chat's Export menu in the list.
- Markdown rendered natively: headings, lists, task lists, tables, quotes, rules, and code blocks with syntax colouring and a copy button. Display math is shown as TeX. Emphasis the strict rules would leave as stray asterisks (a passage in `*…*` with a word set upright inside it by switching italics off and on) is read the way a person reads it, while asterisks that aren't emphasis (`*args`, a footnote star, `x ** 2`) stay as they are, and your own messages show their *italics*, **bold**, `code` and links too.
- Attachments from Photos, the camera, Files or the clipboard. Tap + for a glass list: Camera, Photos, Files, Paste (when there's a picture to paste), the chat's project (with the projects a page away), then this chat's own switches for Web search and Memory, and More for the rest of its settings. Photos opens Quire's own grid under the box, in the keyboard's place: three across and edge to edge, as in Photos, each photo you tick going into the message at once (numbered, in the order you tick them, and still ticked whenever the grid or the strip opens again) and coming out if you untick it. Pull its handle up for more of the screen, or down to put it away; its magnifier opens Apple's own picker, which can search your photos by what's in them. Hold + instead and your latest photos rise above the box in a strip, large, the box staying just as it was beneath them, keyboard and all; tick a few and tap anywhere else to put them in, or slide from + straight up onto one and let go to add it in one movement. All photos, at the end of the strip, opens the grid. Quire asks to see your photos only when you tap Allow in the strip or the grid; share only some and a tile lets you choose more, or share none and Apple's picker still works from there. Up to ten photos go in at once. Images are resized to 1600 px, as in the web app. Text files (Markdown, CSV, code) go to the model as text, so every model reads them, and open to read from your message.
- Images the model draws (for models that output images) are kept on the reply. Tap any image in a chat to see it full screen and swipe through all of them, with pinch and double-tap zoom and swipe down to close.
- A composer after Claude's: at rest a single line beside the chat's circle, as tall as the circle and down by the home indicator; tapped, the keyboard starts up on the same tap, the circle steps down out of the way and the box widens as it rises with the keyboard, settling without overshoot, the chat above riding the keyboard's own curve, and the model arrives as it opens. Open, it carries +, the model's name and how hard it thinks. The name opens your favourite models two across, the one in use lit, with every model and the chat's settings beneath them (and your last three models too, if you turn on Recent models in Settings → Appearance). How hard it thinks is a small dial beside the level's name, filled as far round as the level goes (Auto, first in the menu, leaves a model that always thinks to its own level): tapped, it opens a menu of the model's levels, each with its own little dial and a few words on what it costs, and the dial sweeps round to the one you pick. Quire's windows grow out of their buttons and fold back into them, and everything inside them is concentric with their corners. A send button appears once there's something to send; what you send rises out of the box from the send corner. Offline is detected and your draft waits. Past a few lines an expand button opens the message on the whole screen, after ChatGPT's: room to write at length, set large with wide margins, with words, characters and an estimate of tokens underneath (counted as you pause) and Send at the top. It's iOS's own text view, so holding the space bar moves the caret, a selection can be pulled down the page as the text scrolls under it, and the edit menu, Find, Writing Tools, dictation and the three-finger gestures work as they do anywhere else. It opens with the caret where it was in the box, Command-Return sends from a keyboard, and it closes from its button. While you type in the box, it keeps the caret in view at once, however fast you press Return.
- A chat with a message you started and didn't send shows it in Chats: "Draft:" and its first words.
- Windows can be caught on their way: tap again as one opens or folds and it turns round from wherever it is; open another while one is up and the two pass each other; let go of one you're dragging and it carries on at your finger's speed; and a tap meant for what's under a window as it folds, or under Search as it fades, goes straight through.
- The context window, when it's on (Settings → Appearance → Context window; off by default): once a chat has begun, a ring in the top corner, in a circle of its own beside New chat, with how full the chat is written inside it as a share, opens a window that sets the context out as a hundred squares in the colours of what fills them (instructions, memory, your messages, replies, images and files, what's not sent yet), with the figures, the provider's own count of the last prompt, and a way into a fresh chat when it's nearly full.
- Replies carry on after you leave Quire: a reply asks iOS for a continued-processing task as it starts, so it keeps going in the background with a progress card on the Lock Screen and in the Dynamic Island, where you can stop it. Optionally (Settings → Appearance → Tell me when a reply is done), a notification when one finishes while you're away; tap it to open the chat.
- Quote in Reply: select a passage of any message (Select text) and choose Quote in Reply; it waits above the message box, goes out as a quote in front of your question, and shows as one in your message and in PDFs.
- The screen stays on while a reply is being written, so a long one isn't cut off by the phone locking; it sleeps as usual the moment none is.
- Quire opens on a fresh chat after you close it. Reopen within 30 seconds of leaving a chat and you're back in it. Switching away and back never moves you, and if iOS ends Quire in the background to free memory, you come back exactly where you were.
- Swipe down or tap anywhere on a chat to put the keyboard away.
- Long chats open at their last line at once and scroll smoothly all the way up and back, with nothing to load or tap for more: only the messages on screen are built, each placed under the one before it, so none is ever drawn over another.
- A greeting on every new chat that follows the time of day, always on one clean line.
- Chats are named from their opening exchange (Settings → Models → Name new chats), and a chat that missed its name (offline, a failed first reply) gets one when you next open it.
- Home Screen quick actions: press and hold the icon for New chat, Incognito chat, or one of your two most recent chats.
- Press and hold a reply's words and they're selected in place, as in Claude, with Copy, Look Up, Share and Quote in Reply. A selection runs across the whole reply (paragraphs, headings, lists, quotes, citations), broken only by code blocks, tables and math. Take a handle near the top or the foot of what's showing and the chat scrolls on under it, the selection going with it, faster the further you go; the highlight keeps to the lines themselves, never running on into the space below a paragraph. Everything else a reply offers (copy, copy as plain text, regenerate, regenerate with another model, branch, export, details, delete) is under ··· at its foot. Copy keeps the reply's Markdown. Long-press your own message for copy, edit, branch, details and delete.
- Toasts drop in under the Dynamic Island with a ring that runs down the time left to Undo. Drag one to hold it, flick it up to throw it off at the speed you flicked; the clock waits while Quire is in the background; Undo confirms itself.

**Memory**
- Facts are extracted from your chats after replies (batched, never on the critical path) and injected into requests within a character budget: pinned first, then the most relevant, then the newest.
- A memory manager with categories, search, inline editing, pin, disable, jump to source, add your own, and a typed "clear" confirmation.
- Incognito chats, after Claude's: never saved on this iPhone, never named, never reading or adding to memory, and gone once you leave them (a new chat, another chat, a place in the island), with a word to say so. They wear Quire's ghost: turn one on with the ghost in a new chat's bar, and it flies out of the corner into the middle of the chat while an X spins into its place to turn it off again; or hold New chat. While one is in front, the app switcher shows a plain page with the ghost instead of it.
- With Memory off in Settings, chats are ordinary chats that simply don't use it; each chat's own memory switch waits until Memory is on.

**Prompts and personas**
- Global system prompt, per-chat prompt overrides, and personas: icon, name, prompt, optional pinned model, and their own generation settings. Hold New chat to start a chat from one. Import and export personas as JSON.

**Models and settings**
- A model picker over the live OpenRouter catalogue, set out like the rest of Quire: the chosen model as a headline, one strip of chips (Vision/Files/Tools/Reasoning/JSON and New) with Filters opening provider, price bands, context sizes and an order (A to Z, newest, cheapest, longest context), then the models in cards of rows, each with its maker, price, context and abilities; fuzzy search at the bottom, favourites, recents, and a full model card.
- A generation editor that only shows what the model supports, in cards: sampling (with Precise, Balanced and Creative styles), repetition, output, reasoning, web search and routing. Sliders are Quire's own, filling from their neutral point with a tick at the inherited value; every setting's (i) opens its explanation in place. It covers every sampling parameter, seed, max tokens, stop sequences, reasoning effort or budget per model family (a model that always thinks has no Off; on one that refuses to be asked not to, such as Claude Opus 5.5, an Off chosen earlier runs at its lowest level, and the picker shows that level), provider routing, fallback models, web search and middle-out trimming. It works at three levels (global, persona, chat), with an Inherit button and a dot on anything set at that level.
- **The island**, after Claude's: Chats, Projects and Images at the foot of the screen, with a lens of glass behind the place you're in and New chat beside them as an accent circle, the page softening away beneath. Touch it and the place's name rises above your finger; slide along it and the lens follows, felt as it passes each place, and letting go opens the one under it; tap the place you're already in to go back to its top; hold a place still and its recent items rise over the island (your latest chats, your projects with a way to a new one, or the newest pictures). Read on down a place and the island tucks itself into a circle at the left holding the place you're in; scroll back up, or tap the circle, and it opens out again. A chat slides in over the place it came from, and as it comes the island folds into a circle at the left while New chat stretches into the message box beside it. Tap the circle to go back, hold it for your recent chats, or swipe right from anywhere on the chat: it follows your finger and carries on at its speed, the keyboard or the photo grid going as it starts. A dot on the circle says a reply has come in to another chat. Quire's own marks, drawn as a set, are filled in the island; the place you're in takes the accent.
- Each place has a gear at its top left, for Settings, and a magnifier at its top right, both in circles of glass, with the place's name large at the top of its page; scroll it under and the name shows small between them, a tap on it taking you back to the top. **Search** is the magnifier tapped, or the list pulled down past its top: a ring closes round the magnifier as you pull, with words beside it saying what letting go will do, and let go once it has closed and the magnifier stretches left into the search field with the keyboard up. Before you type it shows your latest chats; then everything that matches, wherever it is: projects by name, chats by title (archived ones too), and words inside messages, each opening its chat at the match (on whichever version of the conversation holds it). The words themselves can start a new chat. The ✕ where the magnifier stood puts you back.
- **Chats** lists every chat quietly under small glass pills that say when (Pinned, Today, Yesterday, This week, Earlier): what kind it is (a project's in that project's colour), its title and its time (in the accent, with a dot, for a reply you haven't read), and a line of it, a draft, or a reply being written. The backup reminder sits at the top when it's due. Swipe left to archive (with Undo), pin or delete; hold for everything else, including Select, which ticks rows for a bar of actions (move, archive, export, pin, delete) where the island was. The archive is a page of its own at the foot of the list.
- Projects is a shelf of cards two across, the last one a new project in the colour it will take; Images is everything the models have drawn in your chats (never what you sent), three across in rounded tiles: tap for full screen, hold to open its chat, share or copy.
- Swipes that work from anywhere, not just the edge: right on a chat to go back to the place under it, and right on a project's page or the archive to go back; Settings rises from a place's gear as a sheet and goes back down with a swipe. Each is felt as it commits. Sliders, switches, code blocks that scroll sideways and text you're selecting keep their own swipes.
- Projects: homes for related chats, each with its own symbol and colour. A project opens on a headline card in its colour (how many chats, when last active, its model, its instructions set like a pull quote, New chat and Add chats, which brings in chats you already have, several at a time), with a search once it holds more than a few, and is made or edited on one page: its card, large, as it will stand on the shelf, with its name typed straight into it, then its colour, its icon and its instructions (typed in place, or on a page of their own), and the model its new chats start with. Opened from a card on the shelf, the page grows out of the card. Give one instructions and every chat in it follows them (added after the system prompt), or leave it as a plain group. A project can also choose the model its new chats start with. Hold a project's card to start a chat in it, edit it, or delete it (keeping its chats or not, with Undo for the first); chats move in and out from their menu or in bulk. Stored as the web app's folders, so backups still round-trip.
- Costs: every message sends the whole conversation so far (models keep nothing between replies), so a short message in a long chat is a long prompt. Each chat's turns are kept on one provider, so the start of the conversation can be read back from that provider's cache for less; a message's info shows how many of its tokens came from cache. Claude models, and the `-latest` Claude aliases, cache only when asked (Routing → Cache the conversation: off by default, or kept for 5 minutes or an hour; five minutes pays in a quick back-and-forth, an hour costs more to save and pays when you answer within the hour, from the third reply on). While a chat is cached, it keeps the memories it was first sent with (picked by how it began), so the start of each request stays the same and is read back rather than saved again; a fact noted later reaches new chats, and one you delete or turn off leaves cached chats at once (one you pin joins them at once), at the price of saving the conversation once more. A live estimate while streaming, replaced by OpenRouter's authoritative figure a few seconds later. Settings → Spending shows today's figure on its row and opens the breakdown, which charts cost, tokens or replies over 7 days to all time, stacked by model (each model keeps its colour), with a model table, the token mix and the costliest chats.
- Appearance: four themes (Quire's ink, paper and periwinkle; Velvet's obsidian, velvet and almond; Amethyst's noir, amethyst and steel; and Pitch, true black and white for OLED screens, where everything that carries a colour elsewhere (settings icons, code, charts, projects, warnings, swipe actions, switches) turns to greys; only site icons in links keep theirs), each in light, dark or auto, and the whole app re-colours as you pick; a typeface for the whole app, picked from four specimens (Geist, the default, then Allo, New York and SF Pro), with replies following it or set apart; Allo, Josh Puckett's friendly sans for screens, sets titles, replies and what you type, and carries into exported PDFs; Geist, Vercel's family, comes in four cuts from a menu (Geist Sans by default, Geist Serif, Geist Mono, and Geist Pixel for titles), sets code in Geist Mono, and carries into exported PDFs; reply size on top of Dynamic Type; comfortable or compact; text strength; haptics.
- About opens on a dictionary entry for the word, then what you've gathered (chats, messages, remembered facts, replies week by week, the room it takes), where everything is kept, and a colophon of how your copy is set.
- Backups in the web app's format, so you can move between the two in either direction. A reminder appears after 200 messages or 30 days.

Accessibility: Dynamic Type throughout, VoiceOver labels and custom actions on messages, spoken "reply finished", Reduce Motion honoured everywhere (motion becomes a crossfade, though the chat still slides with the keyboard, which moves either way), and 44 pt touch targets.

## Get it onto your iPhone (from Windows)

### 1. Put this folder in a GitHub repository

Create a new repository on GitHub (public is simplest; see the note on minutes below) and upload everything in this folder, including the hidden `.github` folder. With Git:

```sh
git init
git add .
git commit -m "Quire for iPhone"
git branch -M main
git remote add origin https://github.com/<you>/<repo>.git
git push -u origin main
```

### 2. Let GitHub build it

Pushing to `main` starts the **Build IPA** workflow (Actions tab). It takes about 5–10 minutes. When it goes green, open the run and download the **Quire-ipa** artifact, a zip containing `Quire.ipa`.

If the build fails, open the run, expand the **Compiler errors** step, and paste what it shows back to Claude. The **build-log** artifact has the full log.

> **Minutes:** builds on a public repo are free. On a private repo, macOS minutes count 10× against your monthly allowance (2,000 free minutes ≈ 200 macOS minutes ≈ 25 builds).

### 3. Sign and install

The IPA is unsigned, and iOS only runs signed apps, so sign it with your Apple ID using one of these on Windows:

- **[Sideloadly](https://sideloadly.io)**: install iTunes and iCloud (the non-Store versions it links to), plug in the iPhone, drag in `Quire.ipa`, enter your Apple ID, press Start.
- **[AltStore](https://altstore.io)** or **[SideStore](https://sidestore.io)**: AltServer runs on Windows; SideStore can refresh on the phone itself after the first setup.

Then on the phone:

1. **Settings → General → VPN & Device Management**: trust your Apple ID's developer profile.
2. **Settings → Privacy & Security → Developer Mode**: turn it on (the phone restarts).

With a **free Apple ID** the app stops opening after **7 days** and needs re-signing (AltStore and SideStore can do it automatically), and you can have at most 3 sideloaded apps. A paid Apple Developer account ($99/year) signs for a year.

### 4. First run

Open Quire, then Settings → Connection: paste a key from [openrouter.ai/keys](https://openrouter.ai/keys), or use **Sign in with OpenRouter**, which shows you a code on openrouter.ai to paste back. To bring your web-app chats, memory and personas across, export a backup there (Settings → Data) and import it under Settings → Data & backup.

## Working on it

The Xcode project is generated from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen), so there's no `.xcodeproj` in the repo. On a Mac: `brew install xcodegen && xcodegen generate && open Quire.xcodeproj`.

```
Quire/
  App/        entry point, navigation root, toasts
  Models/     data types (mirroring the web app's) and JSONValue
  Core/       OpenRouter client and SSE parsing, request builder, memory logic, storage,
              Keychain, attachments, formatting, connectivity, haptics
  State/      AppModel (settings, catalogue, chats, personas, memory, projects, costs),
              ChatSession (one thread and its stream engine), memory extraction, backups
  Markdown/   block parser, native renderer, code highlighter
  Design/     palette, type, motion tokens, shared components
  Views/      every screen and sheet; Thread/ is the chat's thread (a UIKit collection
              view of SwiftUI messages, with its own layout)
```

## Fonts

Geist Sans, Geist Mono, Geist Serif and Geist Pixel are by Vercel and ship under the SIL Open Font License 1.1 (`Quire/Resources/Fonts/Geist-OFL.txt`). Geist Sans and Mono are the `geist` npm package's own files (1.9.2); Geist Serif and Pixel are the TrueType files from `vercel/geist-font`. All unchanged, byte for byte. Allo is by Josh Puckett and ships under the SIL Open Font License 1.1 (`Quire/Resources/Fonts/Allo-OFL.txt`): the static OpenType cuts from Allo 1.0.1 (Regular, Medium, SemiBold and Bold, with obliques), unchanged.
