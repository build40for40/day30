# Architecture

How Day 30's app is put together, and why. Agreed on 11 December 2026. Repo layout, commands and CI are covered in `AGENTS.md`.

## Principles

- **The app is for capturing footage.** It plans the shots, reminds the creator to film them, and keeps the takes organised. There's no editing or stitching anywhere: creators finish the video in a real editor (CapCut first), so we hand the clips over instead.
- **The phone owns the data.** Projects, shot lists, labels and the agent's memory live in SQLite on the phone. There's no remote database.
- **The camera roll holds the media.** We store references to the creator's videos, never copies, and keep our labels beside them.
- **The Worker holds no data.** It keeps the keys, checks who's calling, serves the formats and runs the AI. Everything it returns, the app keeps.
- **One creator, one phone.** No sharing or collaboration for now.

```mermaid
flowchart LR
  subgraph Phone["Phone (Flutter)"]
    DB[("SQLite (drift)<br/>projects, shots, takes,<br/>labels, memory")]
    Roll[("Camera roll<br/>the videos")]
    Notif["Local notifications<br/>shot reminders"]
    App["App"]
    App --- DB
    App --- Roll
    App --- Notif
  end

  subgraph Worker["Worker: day30-api"]
    Auth["WorkOS token check"]
    Formats["Formats (JSON in the repo)"]
    AI["Claude + Whisper"]
  end

  WorkOS["WorkOS AuthKit"]
  Editors["CapCut, TikTok,<br/>other editors"]

  App -- "sign in (PKCE)" --> WorkOS
  App -- "bearer token" --> Auth
  Auth --> Formats
  Auth --> AI
  Roll -- "album, Share Kit, share sheet" --> Editors
```

## On the phone

### Storage

SQLite through [`drift`](https://pub.dev/packages/drift): typed tables, migrations, and queries that rebuild the UI when the data changes. Each signed-in creator gets their own database file, named after their WorkOS user id, so signing in as someone else on the same phone never mixes their data. The file is `creators/<user id>.sqlite` in the app's support directory, opened on sign-in and closed on sign-out (`lib/data/creator_database.dart`). The tables are in `lib/data/tables.dart`, and the repositories beside them hold the queries the screens use.

| Table | What it holds |
| --- | --- |
| `formats` | The formats the Worker served, with their version, cached so the app works offline. |
| `projects` | One video: its format and format version, title, idea, script, shoot date and status (planning, shooting, ready, handed off). |
| `shots` | A project's shot list in order: title, description, target duration, time anchor (hook, middle, ending), basket tags (static or motion, indoor or outdoor), reminder time with its nudge, and status (to do, filmed, skipped). |
| `takes` | A shot's takes, each pointing at an asset, with the chosen take marked and an optional note. A shot has at most one chosen take, and its first take is chosen until the creator picks another. |
| `assets` | A camera roll video we know about: its platform id, a fingerprint (creation time, duration, size, file name) and whether it can still be found. |
| `folders`, `asset_folders` | Folders the creator sorts assets into, like a CapCut media library. Folders can nest. |
| `tags`, `asset_tags` | Free labels on assets. |
| `sessions` | Each conversation with the agent: its kind (planning a video, turning a voice dump into a script), the project it belongs to, and the transcript. |
| `memories` | What the agent has learned about the creator: their channels, audience, style, preferences. Each memory records the session it came from. |
| `ideas` | Content ideas the agent or the creator noted down, with a status. |

### Media

The camera roll is the only place the videos live. [`photo_manager`](https://pub.dev/packages/photo_manager) gives each video a stable id (`localIdentifier` on iOS, the MediaStore `_id` on Android), and its docs say storing that id is the intended way to remember an asset. Everything we add (takes, folders, tags, the chosen take) is a row in SQLite that points at the id.

- **Filming in the app:** a new take is saved to the camera roll first and then recorded by id, so filmed and imported clips are handled the same way.
- **Importing:** the creator picks from the camera roll, and we record the ids.
- **Missing assets:** `AssetEntity.fromId` returns null when a video was deleted or access was narrowed. The asset is marked missing and its takes show it, rather than failing.
- **Re-matching:** the Android id is likely to change after a backup restore or a move to a new phone. When an id stops resolving, the app tries to find the video again by its fingerprint. It looks for videos taken within a second of it with about the same length, and takes the one whose whole fingerprint matches.
- **iOS limited access:** with "selected photos only", the app can't see the rest of the library. We ask for full access and explain why.
- **iCloud:** an original may only be in iCloud. Anything that needs the file (a handoff) downloads it first, with progress.
- **Labels stay in the app.** Other apps never see our folders or tags. Camera roll albums are the one label that travels, which is why the handoff uses them.

### Reminders

Each shot can have a reminder time, booked as a local notification on the phone (through `clock.onPhone(...)`, see `AGENTS.md`). A reminder carries the shot's nudge, like "go to the window for good light and take your tripod", and opens straight to that shot. Nothing needs a server, so reminders fire offline.

## On the Worker

`day30-api` at `day30.build40for40.com/api/v1`. Every route but sign-in needs a WorkOS access token, and the token's `sub` (the WorkOS user id) is the creator's id. Rate limits are keyed by it, since the AI routes spend our credits.

| Route | What it does |
| --- | --- |
| `GET /me` | Who the token belongs to. Already live. |
| `GET /formats` | The format definitions, with a version so the app knows when its cache is stale. |
| `POST /plan` | Takes a format, the creator's memories and an idea, and returns a shot list tailored to them (Claude). |
| `POST /script` | Takes a voice dump, transcribes it with Workers AI Whisper (`whisper-large-v3-turbo`), and returns an editable script built on known hooks (Claude). |
| `POST /memory` | Takes a finished session and the current memories, and returns the changes to make: memories to add, update or forget. |

- **Formats are JSON files in the Worker's code.** Defining them is the most valuable work of the day, so changes go through PRs and can be reviewed live on stream. Moving them to KV or D1 only makes sense if someone needs to edit them without a deploy.
- **The Worker stores nothing.** The app sends what each call needs (memories, the format, the transcript) and keeps the result.

## Agent memory

There's no onboarding for now: the agent learns from each session.

1. The creator has a session with the agent, like planning a video or turning a voice dump into a script.
2. When it ends, the app sends the transcript and its current memories to `POST /memory`.
3. The Worker returns a list of changes, and the app applies them to `memories` in SQLite.
4. Every later AI call sends the memories along, so the agent knows the creator's channels, audience and style.

Memories are a few KB, so sending them with every call is cheap. The cost is that they only exist on the phone, and reinstalling the app wipes them. Since every creator signs in, moving memory to the server later is straightforward: a Durable Object per creator with its own SQLite, or Cloudflare's Agent Memory.

## Handing off to editors

Once every shot has a chosen take, the creator hands the project to an editor.

**CapCut has no way in for other apps.** There's no public API, SDK, URL scheme or developer programme, and the mobile app can't import a project file ([CapCut help](https://www.capcut.com/help/import-a-previous-project-into-the-current-project)). The direct integrations that do exist (CapCut in ChatGPT, Google Photos' "Edit in CapCut") are partnerships. So we hand over the clips and make finding them in CapCut easy, rather than building a CapCut project.

In the order we'll build them:

1. **An album per project.** The chosen takes go, in shot order, into a camera roll album named after the project, like "Day in the life, 11 Dec". The app then opens CapCut and shows a checklist of shot names, durations and the script, with the script copied to the clipboard. CapCut's picker may sort by creation date rather than album order, which only matches when the takes were filmed in shot order. This works on both platforms with no approvals.
2. **The share sheet.** Sends every chosen take, in order, through `share_plus` (`ACTION_SEND_MULTIPLE` on Android), to whichever app the creator picks. It's unproven whether CapCut accepts several videos this way. On Android, TikTok documents this same intent aimed at its package: it takes the videos and stitches them into one to edit in TikTok, with no SDK or developer app ([TikTok Share Kit, Android](https://developers.tiktok.com/doc/share-kit-android-quickstart-v2)).
3. **A CapCut template per format.** We can't preload clips, but approved creators can publish templates through CapCut's [Template Creator Program](https://www.capcut.com/partners/template-creator-gb), and a template link opens straight into CapCut on the phone, where "Use template" lets the creator drop in a clip per slot. Since we define the formats, each one could have a matching template, with its slots matching the shot list. The app's effort is a link. The catches are that approval takes time and that slot durations are fixed, so it's worth applying early.
4. **TikTok Share Kit SDK, later.** The only way to send several videos into TikTok on iOS (up to 12, passed as camera roll ids, which suits us). It needs a platform channel, a Universal Link, and TikTok's app review, which may want the app on the App Store first ([TikTok Share Kit, iOS](https://developers.tiktok.com/doc/share-kit-ios-quickstart-v2)).

We're skipping:
- **Writing CapCut draft files:** the format is reverse-engineered, desktop only, encrypted in newer versions, and CapCut's [terms](https://www.capcut.com/clause/terms-of-service) forbid it.
- **BytePlus Video Editor SDK:** it puts a full editor in the app, which we're not doing, and it's licensed through sales.
- **TikTok Content Posting API:** it needs a server upload and takes one video at a time.

## What we're not using, and why

| Option | Why not now | When it would come in |
| --- | --- | --- |
| Supabase (Postgres) | All the data lives on the phone, and we already have Cloudflare. Supersedes the brief's decision. | If we need data on the server, D1 or a Durable Object per creator fits the stack better. |
| R2 | Clips never have to leave the phone. | Backups, a second device, or AI that has to see the footage (auto-tagging). The phone would upload straight to R2 with signed URLs, since Workers cap request bodies at about 100 MB. |
| Cloudflare Stream | It's for hosting and playing video, and we don't host the final video. | Only if we start playing videos back from a link. |
| Media Transformations | Cuts frames and audio from video in R2, but nothing lives in R2. Its input also has to be an H.264 MP4 under 100 MB, and iPhones record HEVC by default. | With R2, to pull frames for AI auto-tagging. |
| Containers with ffmpeg | No editing on the server. | Only if editing on the server comes back. |

## To check on a real phone

- `AssetEntity.fromId` still finds a take after the app restarts, and after the video is edited in Photos.
- A video's file name and size come back the same after a restore, so re-matching by fingerprint finds it.
- What iOS limited access lets us see, including takes the app saved itself.
- Whether CapCut's media picker keeps an album's order, and whether CapCut takes several videos from the share sheet (on Android, `adb shell pm query-activities -a android.intent.action.SEND_MULTIPLE -t video/mp4` lists who does).
- Whether TikTok keeps the order of videos shared to it.
- Downloading an iCloud-only original before a handoff.
- Reminders still fire after the phone restarts and when the app has been closed.
