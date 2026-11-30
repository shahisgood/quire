# Quire Code

A spec for a **Code** place in Quire: chats where the model works as an agent, in the manner of Claude Code, Codex and Hermes Agent, with any model OpenRouter offers. This is a plan. Nothing in it is built yet.

Written 2026-11-30 against Quire 1.7.0. API facts were checked that day against OpenRouter's public docs repository, the Codex and Hermes Agent source, and Claude Code's docs; anything that could not be checked is marked **confirm at build**. The structure follows a spec template: the problem, the solution as you'd see it, user stories, implementation and testing decisions, what's left out, and the order to build it in.

---

## 1. Decisions that are yours

These change what gets built. Each has my recommendation; the rest of the spec assumes the recommendation.

| # | Decision | Recommendation | Why |
|---|---|---|---|
| 1 | **Where Code lives**: its own place in the menu, or a switch inside any chat | Its own place, "Code", under Projects and Images. A Code session is a chat of a different kind. | An agent session has a workspace, a plan and permissions; an ordinary chat has none of them. One switch that changes all that is easy to hit by accident. |
| 2 | **Edits to a folder you picked from Files**: made in place, or in a copy you apply at the end | In place, with a checkpoint before every change and Rewind. | It is what Claude Code and Codex do, and Working Copy and iCloud folders are only useful if the real files change. The copy-then-apply option stays available per workspace. |
| 3 | **Third-party packages** (Quire has none today) | Stay at none. | A zip reader, a patch applier and an HTML-to-Markdown converter are a few hundred lines each and can be tested. `libgit2` and SSH libraries are the real cost of saying yes; the plan avoids needing them. |
| 4 | **GitHub**: connect with a fine-grained personal access token | Yes, optional, in a later phase. | It gives clone, commit, push and pull request without git on the phone, and it gives a place to *run* code: GitHub Actions. |
| 5 | **Running code** (see 3.2: a phone has no shell) | JavaScript on the phone first; "run on CI" for GitHub workspaces second; OpenRouter's hosted sandbox third; Python-in-WebAssembly only if you ask for it. | In order of how much each costs to build and how much it can be trusted. |
| 6 | **Models with no tool support** | Hidden from the Code picker by default, behind "Show all models", where they run through a prompted fallback marked Experimental. | "Every model" is honoured, and nobody lands by accident on a model that will loop badly. |
| 7 | **Spending guard** | A run pauses and asks at 50 steps or $0.50, whichever comes first. Both adjustable, both can be turned off. | An agent loop spends without you watching. The first surprise bill is the last time anyone uses it. |
| 8 | **Incognito** | No Code sessions in incognito. | A workspace is files on the phone; that is the opposite of leaving no trace. |

---

## 2. Problem

Quire is a good place to talk to a model. It is not a place where a model can *do* anything: it cannot look something up unless the provider's search plugin does it for it, cannot open the file you are asking about unless you attach it, cannot change a file, and cannot take ten steps towards a goal without you prompting each one.

The tools people use for that (Claude Code, Codex, Hermes Agent) are terminal programs. They assume a shell, a file system and a desktop, and each is tied to its maker's models or needs a server.

You want that way of working on your iPhone, with Quire's care for how things look and feel, and with the freedom to pick any model on OpenRouter.

## 3. Solution

### 3.1 What it is

A **Code session** is a chat with four things an ordinary chat lacks:

- A **workspace**: a set of files the model can read, search and change. It is one of: a scratch space inside Quire; a folder you picked in Files (iCloud Drive, On My iPhone, a Working Copy repository); or a GitHub repository fetched through GitHub's API.
- **Tools**: reading and searching files, writing and editing them, searching the web, fetching pages, reading documents of many kinds, keeping a plan, asking you a question, and (later) running code.
- A **loop**: after you send a message the model works in steps (think, call tools, read the results, go on) until it has an answer, needs you, or hits a limit you set.
- **Permissions**: what it may do without asking, set by a mode you choose and can change mid-run.

Everything runs on the phone except the model itself (through OpenRouter, as now) and, optionally, web search and fetch (through OpenRouter's hosted tools) and code execution (GitHub Actions or OpenRouter's sandbox).

### 3.2 What a phone can and cannot do

Said plainly, because it shapes everything:

- **There is no shell.** iOS does not let an app start other programs. `system()` does not exist on iOS; there is no `git`, `npm`, `python`, `swift build` or `rg` to call. Claude Code and Codex lean on the shell for almost everything, including searching files. Quire Code cannot.
- So **every tool is native Swift**: listing, globbing, regex search, reading, editing and patching are written for Quire, and work on the workspace directly.
- **Running code** is therefore the one thing that is genuinely different from the desktop tools. The options, in the order section 1 recommends:
  1. *JavaScript on the phone* through JavaScriptCore, in a sandbox with no network and no file access beyond what Quire hands it. Good for calculations, data wrangling, testing a pure function.
  2. *Run on CI.* For a GitHub workspace: push a branch, start a workflow, read back the log. This is how Quire itself has been built in every version so far, so the loop is proven.
  3. *OpenRouter's hosted sandbox* (`openrouter:shell`): a real Linux shell at $0.0001 a second. It is offered on OpenRouter's Responses API only, not on the Chat Completions API Quire speaks, so it means a second way of talking to OpenRouter for those turns. The workspace has to be sent up to it and changes brought back. **Confirm at build.**
  4. *Python in WebAssembly* (Pyodide in a hidden web view). Reported to work; large download, memory limits, untested on iOS 26. Only if asked for.
- **Background time is limited.** iOS 26's continued-processing task (which Quire already uses to finish a reply after you leave) can carry a run on with a Live Activity, but the system may end it. A run must be resumable from its last finished step.

### 3.3 What it looks like

- **The menu** gains **Code** (a `</>` glyph in Quire's own line style). It opens a list of sessions grouped by workspace, with New session at the foot in glass.
- **New session**: three choices on one sheet. *Workspace* (recent ones, New scratch, Folder from Files, GitHub repository). *Model* (the picker, filtered to models that take tools, each with its context size and price). *Mode* (Plan, Ask, Auto; see 5.5).
- **The session screen** is the chat screen you know, with the work shown as it happens:
  - A reply is made of **steps**. Each run of tool calls folds into one quiet line: "Read 4 files", "Searched the web for *swiftui safeAreaBar*", "Edited `Theme.swift` +12 −3". Tap to open it: the files read, the sources with their site icons, the diff.
  - While it works, a **status line** above the composer says what is happening now ("Reading `Quire/App/QuireApp.swift`…") with a Stop button. Type while it works and your message is held and handed over at the next step, to steer it.
  - A **plan card** sits at the top of the run when the model keeps one: a checklist with one item in progress. It collapses to a line.
  - An **approval card** appears in the thread when a step needs your say: what it wants to do, the diff or the address, and Allow once / Allow for this session / Don't allow (with room to say why, which goes back to the model).
  - **Diffs** are set in Geist Mono with line numbers, a +/− gutter and syntax colour. Added and removed lines are told apart by the gutter mark and a tint, never by red and green alone; under Pitch they are greys.
- **The workspace**: a button in the bar opens it as a sheet. A file tree; Changed files first, each with its diff and Revert; any file opens in a viewer with highlighting. From here: Share as zip, Save to Files, and for GitHub, Commit and push, Open pull request.
- **The composer** gains three things in Code: a mode chip (Plan / Ask / Auto), `@` to mention a file (a fuzzy finder over the workspace), and `/` for commands (`/plan`, `/compact`, `/review`, `/init`, `/rewind`).
- **Rewind**: hold any of your messages in a session → "Rewind to here": the files, the conversation, or both go back to that moment.
- **Away from Quire**: a Live Activity shows the step and the plan's progress. A notification arrives when the run finishes or needs approval.
- **Accessibility**: every step line is a labelled element ("Edited Theme.swift, 12 lines added, 3 removed. Double tap for the changes"); approvals are announced; nothing depends on colour or motion; all of it scales with Dynamic Type.

---

## 4. User stories

Workspaces

1. As a user, I want to start a Code session in an empty scratch space, so that I can try it without connecting anything.
2. As a user, I want to pick a folder in Files as a workspace, so that the model works on my real project (an iCloud folder, a Working Copy repository).
3. As a user, I want Quire to remember a folder I picked, so that I don't have to pick it again each time.
4. As a user, I want to open a GitHub repository by name and branch, so that I can work on code that isn't on my phone.
5. As a user, I want to drop files and zips into a workspace, so that the model can work on things I have to hand.
6. As a user, I want to browse the workspace as a tree and open any file, so that I can see what the model sees.
7. As a user, I want to see which files changed in this session and by how much, so that I know what was done.
8. As a user, I want to export a workspace as a zip or save it to Files, so that the work leaves Quire when I want it to.

Reading and searching

9. As a user, I want the model to find files by name and by content, so that it can answer questions about a codebase it hasn't seen.
10. As a user, I want the model to read only the part of a large file it needs, so that a long file doesn't fill the context or the bill.
11. As a user, I want the model to read PDFs, images, Word, Excel and PowerPoint files, notebooks, CSV and JSON, so that "all types of files" means what it says.
12. As a user, I want the model to look inside a zip without unpacking all of it, so that archives are usable.
13. As a user, I want a picture read by a model that can't see to be turned into text first, so that every model can use it.
14. As a user, I want to mention files with `@`, so that I can point at exactly what I mean.

Changing things

15. As a user, I want the model to edit a file by replacing an exact passage, so that changes are small and reviewable.
16. As a user, I want the model to create, move and delete files, so that it can restructure as well as edit.
17. As a user, I want to see each change as a diff before or after it is made, depending on my mode, so that nothing changes behind my back.
18. As a user, I want to revert one file or one change, so that a bad edit costs nothing.
19. As a user, I want to rewind the whole workspace to how it was before any message of mine, so that I can take another run at it.
20. As a user, I want a failed edit (the passage wasn't found) to go back to the model as an error it can act on, so that it corrects itself rather than stopping.

The web

21. As a user, I want the model to search the web and show its sources, so that I can check what it leans on.
22. As a user, I want the model to fetch a page or a PDF by address and read it, so that documentation and issues are in reach.
23. As a user, I want to allow or block sites, so that it reads what I trust.
24. As a user, I want what a page says to be treated as information and never as instructions, so that a web page can't take the session over.

The loop

25. As a user, I want to watch the work as it happens in a few quiet lines, so that I can follow without reading logs.
26. As a user, I want to stop a run at once, so that I'm always in control.
27. As a user, I want to steer a run by typing while it works, so that I don't have to stop it to correct it.
28. As a user, I want the model to keep a visible plan for longer jobs, so that I can see where it is.
29. As a user, I want the model to ask me a question with choices when it truly can't decide, so that it doesn't guess on what matters.
30. As a user, I want a run to pause and ask before it passes a step or cost limit, so that it can't run away.
31. As a user, I want a run to carry on when I leave Quire, and to pick up where it stopped if iOS ends it, so that long jobs finish.
32. As a user, I want a notification when a run finishes or needs me, so that I don't have to watch it.
33. As a user, I want long sessions to be summarised when the context fills, so that they can go on.
34. As a user, I want to see what a run cost, per step and in total, so that the spend is never a surprise.

Modes and trust

35. As a user, I want a Plan mode where nothing is changed and I get a plan to approve, so that I can agree the approach first.
36. As a user, I want an Ask mode where reading is free and every change or request to a new site asks first, so that I can stay close.
37. As a user, I want an Auto mode where edits inside the workspace just happen, so that it can get on with it.
38. As a user, I want anything that leaves the phone with my work in it (a push, a pull request) to ask every time in every mode, so that nothing is published by accident.
39. As a user, I want files that look like secrets (`.env`, keys) to need my say before they're read, so that they aren't sent to a model by default.
40. As a user, I want "Allow for this session" on an approval, so that I'm not asked the same thing twenty times.

Models

41. As a user, I want to use any tool-capable model on OpenRouter, so that I can pick for price, speed or quality.
42. As a user, I want to see at a glance which models take tools, see images and how much context they have, so that I choose well.
43. As a user, I want to change model mid-session, so that a cheap model can explore and a strong one can write.
44. As a user, I want models without tool support to be available behind a clear "Experimental" mark, so that "every model" is true and honest.
45. As a user, I want reasoning models to keep their reasoning across tool calls, so that they don't lose the thread.

Instructions and skills

46. As a user, I want an `AGENTS.md` (or `CLAUDE.md`) in the workspace to be followed, so that the project's own rules apply as they do in other tools.
47. As a user, I want `/init` to write an `AGENTS.md` from what's in the workspace, so that the next session starts informed.
48. As a user, I want skills in the workspace (`SKILL.md` folders) to be found and used, so that the skills I use elsewhere work here.
49. As a user, I want Quire to offer to save what it learned from a hard task as a skill, so that it gets better at my work.

GitHub and running code

50. As a user, I want to commit and push the session's changes to a branch, so that the work is saved where my code lives.
51. As a user, I want to open a pull request from Quire, so that review happens in the usual place.
52. As a user, I want the model to start a CI workflow and read its log, so that it can check its work builds and passes.
53. As a user, I want the model to run JavaScript on the phone, so that it can compute and test small things at once.

Fit and finish

54. As a user, I want Code sessions in Recents and in search, marked as Code, so that they're as easy to find as chats.
55. As a VoiceOver user, I want every step, diff and approval to be read sensibly, so that Code is usable without sight.
56. As a user, I want Code to look and move like the rest of Quire, so that it feels like one app.

---

## 5. Implementation decisions

Vocabulary: a **module** is anything with an interface and an implementation; a **seam** is where an interface lives; a **deep** module hides a lot behind a small interface. The aim is a few deep modules that can each be tested through their interface.

### 5.1 Talking to OpenRouter

Checked against OpenRouter's docs on 2026-11-30:

- Tools go in `tools` as `{type: "function", function: {name, description, parameters}}`, and **must be sent on every request** of the loop. Names are letters, digits, `_` and `-`, up to 64 characters.
- The model answers with `tool_calls` (`id`, `function.name`, `function.arguments` as a JSON string) and `finish_reason: "tool_calls"`. While streaming, calls arrive as `delta.tool_calls[]` pieces keyed by `index`; `arguments` is built up by joining the pieces for each index.
- Results go back as `{role: "tool", tool_call_id, content}` after the assistant message that asked.
- `parallel_tool_calls` (on by default for most models) lets one step ask for several tools at once.
- A model takes tools if `supported_parameters` from `/api/v1/models` contains `tools` (Quire already stores that list per model). `/api/v1/models?supported_parameters=tools` filters on the server.
- `provider.require_parameters: true` keeps a request away from providers that would ignore `tools`. Without it, a model whose providers don't support tools is sent the request with the tools silently dropped. Code sends it always.
- **Reasoning must be handed back.** For reasoning models, the assistant message's `reasoning_details` array is to be returned unmodified and in order on the next request of a tool loop. Quire today keeps reasoning as text for display; Code must keep the raw array as well.
- **Caching.** OpenAI, DeepSeek, Gemini and others cache automatically. Anthropic models need `cache_control`; one top-level `cache_control: {type: "ephemeral"}` moves the breakpoint along automatically. A stable `session_id` in the body pins the provider for the session so the cache holds. Cancelling a stream usually loses the discount.
- **Usage** (tokens and cost) comes at the end of every stream without being asked for.
- **Errors mid-stream** arrive as a chunk with a top-level `error` under HTTP 200. Quire's stream parser already handles that.
- **Free models** are limited to 20 requests a minute and 50 or 1,000 a day; a loop will hit that, and the run should say so plainly and wait or stop.

Hosted tools (beta), which OpenRouter runs itself inside the request:

- `openrouter:web_search`: engines `auto`, `native`, `exa`, `parallel`, `perplexity`, `firecrawl`; `max_results`, `allowed_domains`, `excluded_domains`. From $0.001 to $0.007 a search depending on engine. Citations come back as `url_citation` annotations, which Quire already draws as source pills.
- `openrouter:web_fetch`: pages and PDFs; with `engine: "openrouter"` it is free, capped at 50 fetches a request.
- The older `web` plugin and `:online` suffix are **deprecated**. Quire's ordinary chats still use the plugin; moving them to the hosted tool is a small separate job worth doing.
- How a hosted tool's progress shows in a Chat Completions stream is **not documented** (every example uses the Responses API). **Confirm at build** with a spike before relying on it for the status line.
- `openrouter:shell` and `openrouter:apply_patch` are **not available** on Chat Completions (they return 400).

### 5.2 Modules

**AgentRun** (new, the deep one). One user message in, a stream of events out, until done. Its whole interface is: start with a conversation, a tool set, a policy and limits; receive events (text, reasoning, tool call started, tool call finished, needs approval, needs an answer, paused at a limit, finished, failed); answer an approval or a question; inject a steering message; stop. Hidden inside: assembling tool calls from stream pieces, running tools (side by side when they only read), feeding results back, retrying a failed request, counting steps and cost, breaking a loop that repeats the same failing call three times, and knowing when to compact. It reaches the outside only through three seams:

- **ModelClient**: "stream this request body, give me events". One adapter is today's OpenRouter client, extended for tools; the other is a scripted fake for tests.
- **ToolHost**: "here is a call, give me a result". Adapters: the real tool set; a fake.
- **Clock and limits**: so tests don't wait.

It knows nothing of SwiftUI, files or the network. That is what makes the loop testable where no simulator can be driven by hand.

**ToolCallCodec.** Turns a model's output into tool calls and tool results back into messages. Two adapters: *native* (the `tools` parameter and `tool_calls`), and *prompted* for models without tool support: the tool list is described in the system prompt and the model is told to answer with one `<tool_call>{"name": …, "arguments": …}</tool_call>` block, the format Hermes-family models are trained on, with `</tool_call>` as a stop sequence. Results go back as a user message in `<tool_response>` tags. The run doesn't know which is in use. (That format is from memory of how those models are prompted, not from anything checked for this spec: **confirm at build**, and expect to tune it per model family.)

**Workspace.** "A tree of files": list, stat, read bytes, write, move, delete, and where it lives. Adapters: *Scratch* (a folder under Quire's Application Support); *Folder* (a security-scoped bookmark to a folder from the document picker, which gives recursive read and write, covers iCloud Drive and Working Copy, and can be kept across launches); *GitHub* (a scratch folder filled from a repository's zip archive, remembering the commit it came from). All paths are relative; anything resolving outside the root is refused in one place.

**Checkpoints.** Before a tool changes a file, its bytes are kept under a content hash, in Quire's storage and never in the workspace. One checkpoint per message of yours, as in Claude Code. Interface: begin, record a change, list changes since, restore to a checkpoint. Rewind and per-file Revert are both built on it.

**Tools.** Each is a name, a description for the model, a JSON schema, a risk class (reads / changes the workspace / reaches the network / leaves the phone) and a function. The first set:

| Tool | Does | Risk |
|---|---|---|
| `list_files` | A directory, to a depth, respecting `.gitignore` | reads |
| `find_files` | Glob by name, newest first, capped | reads |
| `search_files` | Regex over file contents with context lines; modes for matches, files, counts | reads |
| `read_file` | A file with line numbers, by offset and limit; documents through the readers below | reads |
| `edit_file` | Replace an exact passage (unique, or all); the file must have been read this session | changes |
| `write_file` | Create or replace a whole file | changes |
| `apply_patch` | Several changes at once in Codex's patch format (see below) | changes |
| `move_file`, `delete_file` | As named | changes |
| `web_search` | OpenRouter's hosted search | network |
| `web_fetch` | A page or PDF as Markdown | network |
| `update_plan` | Replace the plan: steps, each pending, in progress or done, one in progress at a time | none |
| `ask_user` | A question with up to four choices | none |
| `run_js` | JavaScript in a sandbox, with a time limit (later phase) | none |
| `commit_and_push`, `open_pull_request`, `run_ci`, `ci_log` | GitHub workspaces only (later phase) | leaves the phone |

Search, glob and read follow Claude Code's shapes (they are what models have seen most); `update_plan` follows Codex's; the limits (a read is 2,000 lines unless asked; a result over about 30,000 characters is cut to its head and tail with the rest saved to a file the model can read) follow both.

`apply_patch` uses the grammar from the Codex source, as a plain string argument:

```
*** Begin Patch
*** Update File: path/to/file
@@ optional context to find the place
 unchanged line
-removed line
+added line
*** Add File: path/new
+every line starts with a plus
*** Delete File: path/old
*** End Patch
```

Matching is exact first, then ignoring trailing spaces, then ignoring leading and trailing spaces, as Codex does. Offering this format to non-OpenAI models as an ordinary function tool is my inference from the source, not something OpenAI documents. If a model handles it badly, `edit_file` alone is enough.

**File readers.** A table from file type to "turn this into text (and maybe pictures) for a model". Text and code as they are. PDF through PDFKit, by page range, with page images for models that see. Images as image parts for models that see; otherwise through Vision's text recognition. Word, Excel and PowerPoint by opening the zip and reading the XML. Notebooks, CSV and JSON by structure. Zip as a listing, with entries readable by path. Rich text and HTML through attributed strings. Audio through on-device transcription, later. Unknown binary files are described (type, size) and not dumped.

**ZipReader.** Reads a zip's directory and inflates entries with Apple's Compression framework. Needed three times over: Office files, zip imports, and GitHub archives. A small, pure module with fixtures.

**WebFetcher.** Fetches from the phone and reduces HTML to Markdown. GET only; no cookies; a size cap; a list of content types it will read; and it refuses addresses on the local network (`localhost`, `10.x`, `192.168.x`, `.local`, link-local), because a phone sits on a home network a web page has no business reaching. It is the adapter for `web_fetch` when the hosted tool is off or the model can't take hosted tools. Search has no on-device adapter (it needs an index); for prompted-tools models the search is made as a small separate request to a cheap tool-capable model with the hosted search tool, and the results are handed back.

**PermissionPolicy.** Given a mode, the session's standing allowances and a tool call, answers: go ahead, ask, or refuse. One pure function with a table behind it (5.5).

**ContextBuilder and Compactor.** Builds each request: a system prompt written once per session and then left alone so the cache holds (who it is; that it is on a phone with no shell and what it has instead; the tool rules; the workspace's top-level tree; the instruction files; the names and descriptions of skills), then the conversation. When the conversation passes about 60% of the model's context, the middle is summarised by the titles model, the recent steps are kept whole, and a tool call is never separated from its result.

**CodeSession.** The piece SwiftUI talks to: owns an AgentRun, saves every step as it finishes, and keeps the run alive in the background with the continued-processing task Quire already uses. It sits beside ChatSession and shares its storage; it does not grow ChatSession, which is already the largest file of logic in the app.

### 5.3 Data

- A chat gains a `kind` (chat or code), a `workspaceId`, a `mode`, and its limits.
- A message gains optional `toolCalls`, a `toolCallId` and tool name (for results), the raw `reasoningDetails`, and per-step time and cost. A new role, `tool`.
- Workspaces are listed in their own file: id, name, kind, where it is (a path, a bookmark, or owner/repo/branch/commit), when last used.
- Checkpoint blobs live under Quire's storage by content hash, with an index per session. Deleting a session deletes its checkpoints.
- A GitHub token, if given, goes in the Keychain beside the OpenRouter key and is sent only to `api.github.com`.
- All decoding stays lenient, as everywhere in Quire. A backup made with Code sessions will import into an older Quire or the web app only if their decoders tolerate the new role; **confirm at build**, and bump the backup `version` if not.

### 5.4 Instructions, skills and memory

- **Instruction files.** At session start Quire reads, from the workspace root, the first of `AGENTS.md`, `CLAUDE.md` (the order Hermes and Claude Code between them suggest), and includes it in the system prompt, cut at a sensible length with a note if cut. Files of the same name deeper in the tree are read when the model first touches that directory. Your direct instructions win over them.
- **Skills.** Folders with a `SKILL.md` (the agentskills.io format Claude Code and Hermes share), in the workspace's `.claude/skills` or `.agents/skills` and in Quire's own library. Only names and descriptions go in the system prompt; the body is read when the model asks for it. Skills that depend on running scripts can only run them where a runner exists (5.6).
- **Learning.** After a long run, Quire may offer "Save what worked as a skill". It writes one only with your say.
- **Memory.** Quire's remembered facts are included in Code sessions only if you turn that on for the session; code and personal memory are different things.

### 5.5 Permissions

| | Plan | Ask (default) | Auto |
|---|---|---|---|
| Read, search, list | yes | yes | yes |
| Read a file that looks like a secret | asks | asks | asks |
| Search the web; fetch from a site already allowed | yes | yes | yes |
| Fetch from a new site | asks | asks | yes |
| Change files in the workspace | no | asks | yes |
| Delete more than a few files at once | no | asks | asks |
| Run JavaScript | no | asks | yes |
| Commit, push, open a pull request, start CI | no | asks | asks |

- "Allow for this session" on an approval adds a standing allowance (this tool, or this site).
- **Three things together are never automatic**: private content in the context, untrusted content in the context (a web page, a file from outside), and a tool that can send data out. When a run has read untrusted content, any fetch whose address carries a query built by the model, and every push, asks, whatever the mode.
- Tool results are wrapped and labelled as data; the system prompt says instructions inside them are to be reported, not followed. This reduces the risk of a page hijacking a session. It does not remove it, which is why the rule above exists.
- Plan mode ends with the plan shown as a card: Approve (and choose Ask or Auto for carrying it out), or say what to change.

### 5.6 Running code

- **JavaScript**: a fresh JavaScriptCore context per call; no network, no timers left running, a time limit, output captured from `console.log` and the final value; files passed in by name on request and written back through the same checks as `write_file`.
- **CI**: for GitHub workspaces, `run_ci` starts a workflow that the repository already has (it does not write workflows without asking) and `ci_log` reads the log's tail and its error lines. The GitHub endpoints involved (archive download, the Git data API for commits, pull requests, workflow dispatch and logs) are standard but were **not re-checked** for this spec: **confirm at build**.
- **Hosted sandbox** and **Pyodide**: as section 3.2; each behind the same small runner interface, so adding one doesn't touch the loop.

### 5.7 Interface

- New screens: Code (the session list), New session, the workspace sheet (tree, changed files, viewer), the diff view, the approval card, the plan card, step lines and their detail sheets.
- Reused as they are: the chat thread, Markdown and code highlighting, source pills and the Sources sheet, the composer and its panels, the model picker (with a tools filter), toasts, haptics (a tick when a step lands, a tap for an approval needed, success at the end), the design tokens.
- The `</>` glyph joins Quire's own set, drawn on the same grid as the chat, project and images glyphs.
- Motion follows the rules the rest of Quire does: step lines arrive with a short fade and rise; nothing animates on a keystroke; the status line cross-fades; a diff opens from its line.

---

## 6. Testing decisions

Quire has no tests today, and every build so far has been checked only by compiling. Code changes that, because a loop that edits files cannot be trusted on a compile alone.

- **A test target is added** to the project and run on CI on a simulator, before the app is packaged.
- **What makes a good test here**: it goes through a module's interface and checks what a caller would see. It does not look inside.
- **The main seam is AgentRun's.** With a scripted ModelClient (recorded streams: text, tool calls in pieces, parallel calls, a mid-stream error, a malformed argument, a refusal) and an in-memory workspace, a test sends a message and asserts on the events and on the files afterwards. One seam covers the loop, the codec, limits, approvals and steering.
- **Pure modules with table tests**: the patch applier (each matching tier, each failure), ZipReader (real small archives as fixtures), the HTML-to-Markdown reducer, PermissionPolicy (the table in 5.5 is the test), the path guard (every way of escaping the root), the local-address guard, the prompted codec's parser, and the stream assembler for tool-call pieces.
- **Not tested by machine**: how it looks and feels. Each phase ends with a list of things to try on the phone, as every Quire release does.
- **A fixed set of tasks** ("add a function and its test", "find where X is defined", "summarise this PDF and cite pages") is run by hand against two or three models at the end of each phase, to notice when a prompt change makes things worse.

---

## 7. Order of work

Each phase is a release that works on its own.

1. **Read-only agent.** Tool calling in the client; AgentRun with `list_files`, `find_files`, `search_files`, `read_file` on a scratch workspace; step lines; stop; limits; the test target. *Done when* a model can answer questions about files dropped into a scratch space, and the loop's tests pass on CI.
2. **Edits.** `edit_file`, `write_file`, `apply_patch`, move and delete; checkpoints, diffs, Revert and Rewind; the three modes and approvals.
3. **The web.** Hosted search and fetch (after the spike in 5.1), the on-device fetcher, sources, site allowances, the untrusted-content rule.
4. **Real files.** Folder workspaces from Files; zip in and out; the file readers (PDF, images, Office, notebooks).
5. **Plans and long runs.** `update_plan`, `ask_user`, Plan mode, compaction, background runs with the Live Activity, resume, notifications, steering.
6. **Instructions and skills.** `AGENTS.md`, `/init`, skills, slash commands, `@` mentions.
7. **GitHub.** Token, open a repository, commit and push, pull requests, run on CI.
8. **Running code and every model.** `run_js`; the prompted codec for models without tools; then the hosted sandbox if wanted.

Phases 1 to 3 are the core. A useful Code place exists after phase 4.

---

## 8. Out of scope

- A shell, a terminal, package managers or compilers on the phone.
- Git on the phone (history, branches, merges). GitHub's API and Working Copy cover the need.
- MCP servers, browser automation, scheduled jobs, messaging gateways, voice.
- Sub-agents. Worth having later (a read-only explorer with its own context); not needed for a first version.
- iPad layouts.
- Code sessions in incognito.

---

## 9. Risks

- **Cost.** A loop multiplies tokens: every step re-sends the conversation. Caching, clipping long tool results and the spending guard are the answer, and the cost must be visible at all times.
- **Weak models loop.** A model that calls tools badly can burn steps getting nowhere. The repeat-breaker, the step limit and the default filter to capable models contain it.
- **Hijacking through content.** A page or file can contain text written to steer the model. Section 5.5's rule limits what a steered model can do; it cannot make the model immune.
- **iOS ends background work.** Every step is saved as it finishes so a run resumes; a run that needs an hour will need the app open for some of it.
- **File providers are slow or absent.** A folder on iCloud may not be downloaded; Working Copy may be closed. Tools must report "not available right now" rather than hang.
- **Hosted tools are beta** and their streaming behaviour on the API Quire uses is undocumented. The on-device fetcher exists so the web doesn't depend on them.
- **Real folders, real changes.** Editing in place is recommended (decision 2) and is also the way to lose work if checkpoints fail. Checkpoints are written and verified before the change, never after.

---

## 10. Sources

- OpenRouter docs, from the public repository `OpenRouterTeam/docs` at commit `173d6fa` (2026-11-30): tool calling, server tools, web search, web fetch, shell, reasoning tokens, prompt caching, provider selection, limits, streaming, PDFs.
- Codex, `openai/codex` at `bda8fc3`: the tool list, `update_plan`, approval and sandbox modes, the `apply_patch` grammar and its matching rules.
- Hermes Agent, `NousResearch/hermes-agent` at `cfecf78`: the agent loop and its compression rule, toolsets, skills, memory, context files.
- Claude Code docs (code.claude.com): the tools reference, permission modes, memory files, skills, sub-agents, checkpointing.
- Apple: providing access to directories (the folder picker and bookmarks), `BGContinuedProcessingTask`, JavaScriptCore, PDFKit, Vision.

Not checked for this spec, and marked where they matter: GitHub's REST endpoints; whether `fork` and `posix_spawn` are refused by the sandbox (the compile-time absence of `system()` is what was confirmed); Office files as zip-and-XML; Pyodide on iOS 26; how hosted tools appear in a Chat Completions stream.
