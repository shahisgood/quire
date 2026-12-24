# Quire

Quire is an iPhone chat client for OpenRouter, written in SwiftUI for iOS 26. Each person installs it on their own phone from an unsigned IPA. README.md says what the app is and how to install it, FEATURES.md goes through everything it does, and DECISIONS.md says why it works the way it does and lists what hasn't been checked. Read the DECISIONS.md section for any area before changing it.

## Branches

Work on the branch your task names. The owner also runs other agents on their own branches, so leave branches you weren't given alone. The Build IPA workflow runs only on a push to `main` or when started by hand from the Actions tab; work on any other branch isn't built until someone does one of those.

## Building and checking

- There is no local Xcode in a cloud session. The project is generated from `project.yml` by XcodeGen on GitHub Actions (`.github/workflows/build.yml`), and that build is the only compiler. Read your diff closely before pushing: a failed build costs a full run.
- A new push to the same branch cancels a build that's still running.
- When a build fails, the **Compiler errors** step lists the errors, and the **build-log** artifact holds the whole log. A finished build uploads **Quire-ipa**.
- Read the whole build log, not only the result. Expected and harmless:
  - the App Intents line "Metadata extraction skipped. No AppIntents.framework dependency found.";
  - git's `hint:` lines;
  - actool's `--warnings` flags;
  - the upload step finding no `errors.txt` on a build that succeeded.
  
  Any other warning is something to fix.
- The Tests workflow (`.github/workflows/test.yml`) runs on every push to a `claude/` branch: it builds Quire for a simulated iPhone, runs the unit tests in `Tests/`, and drives Quire by touch in `UITests/`. Which tests a push runs, and which only run when the workflow is started by hand, is in `.github/test-parts.py`. Each part's log and pictures are kept with the run (`saw-<part>`). `Quire/App/TestRig.swift` gives the tests a Quire of their own, with made-up chats and stand-in models, and is only in debug builds. A new push cancels a run still going.
- A simulator can't show how something feels. The owner tests on the phone, so finish each change with a short list of what to try there.

## Code

- **Swift settings:** Swift 5 language mode, main actor by default. Value types are marked `nonisolated`.
- **Saved data:** every type that holds the user's own data (chats, messages, settings, memory, personas, folders, costs) decodes each field with `c.lenient(...)` and a default. Files saved by older builds, and backups from the web app, must keep loading, and backups must round-trip in the web app's format. Add new fields the same way. The model catalogue and the key's details are fetched again from OpenRouter and use plain `Codable`; a field added to one of those is an optional.
- **Comments:** they say why, in plain full sentences, and so do README and DECISIONS. Match that voice, including the British spelling.
- **Releases:**
  - bump `MARKETING_VERSION` in `project.yml`;
  - update README and FEATURES for anything a user would notice;
  - update DECISIONS for any choice with a reason;
  - once a build of `main` with the new version goes green, it publishes a GitHub release whose notes are the commit messages since the last release. A cloud session isn't permitted to create or edit a release (the request is refused with a 403), and only the owner can change the notes afterwards, so write those messages for the person installing it.
- **Where things live:**
  - The OpenRouter client is in `Quire/Core/OpenRouter.swift`.
  - Request settings are in `Quire/Core/Params.swift`: `RequestBuilder`, and `ReasoningStyle`, the thinking levels OpenRouter lists for a model and how a chat's setting comes out on them.
  - The record each reply keeps of its request is in `Quire/Core/RequestRecord.swift`.
  - Request assembly and streaming are in `Quire/State/ChatSession.swift`.
  - The memory prompts are in `Quire/Core/Memory.swift`.
  - The chat thread is in `Quire/Views/Thread`. The thread's DECISIONS entry ("Autoscroll follows new text…") explains its layout and its follow rule.

## Models

- Requests go through OpenRouter's chat API to many providers, and what a model accepts changes with each release.
- Before adding or changing a request field, check the live catalogue at `https://openrouter.ai/api/v1/models`:
  - `supported_parameters`;
  - the per-model `reasoning` object, including whether thinking is `mandatory`.
- Also check OpenRouter's migration guide for that model family, listed in `https://openrouter.ai/docs/llms.txt`.
- Claude-specific handling goes through `RequestBuilder.isClaude`, which takes the `anthropic/` prefix and OpenRouter's `~anthropic/…-latest` aliases.

## Prompts the app sends

The app writes a few prompts of its own: the memory block, the memory-extraction prompt, the title prompt, and the request that continues a Claude reply. Write them plainly:
- Say what you want.
- Keep a real constraint once, with its reason.
- Leave out emphasis such as capitals or "MUST".
- Leave out lists of things not to do.

The extraction parser reads the operation names and JSON shape exactly as the prompt states them, so keep those unchanged.
