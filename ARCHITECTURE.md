# Architecture

How Day 30's app is put together, and why. Agreed on 11 December 2026. Repo layout, commands and CI are covered in `AGENTS.md`.

## Principles

- **The app is for capturing footage.** It plans the shots, reminds the creator to film them, and keeps the takes organised. Its one piece of video work is joining the chosen takes into a single video to share. Anything more (captions, music, effects) happens in a real editor, CapCut first, so we hand the clips over too.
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
  Editors["TikTok, Instagram, YouTube,<br/>CapCut, Files, Dropbox"]

  App -- "sign in (PKCE)" --> WorkOS
  App -- "bearer token" --> Auth
  Auth --> Formats
  Auth --> AI
  Roll -- "share sheet: one stitched video,<br/>or every clip" --> Editors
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
- **Importing:** when the creator taps a recent clip, we record its id. The + tile opens the phone's photo and video picker. It saves the selected video, or a still video made from the selected photo at the shot's duration, as a new camera roll take. The original stays where it is.
- **Missing assets:** `AssetEntity.fromId` returns null when a video was deleted or access was narrowed. The asset is marked missing and its takes show it, rather than failing.
- **Re-matching:** the Android id is likely to change after a backup restore or a move to a new phone. When an id stops resolving, the app tries to find the video again by its fingerprint. It looks for videos taken within a second of it with about the same length, and takes the one whose whole fingerprint matches.
- **iOS limited access:** with "selected photos only", the app can't see the rest of the library. We ask for full access and explain why.
- **iCloud:** an original may only be in iCloud. Anything that needs the file (a handoff) downloads it first, with progress.
- **Labels stay in the app.** Other apps never see our folders or tags. Export clips carries the shot order out in the file names instead.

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

## Handing off

Once every shot has a chosen take, the hand off screen has two buttons. Both go through the system share sheet (`share_plus`), so the creator picks the app, and we need no SDK, app review or developer account.

| Button | What it sends | What it's for |
| --- | --- | --- |
| **Share video** (primary) | One MP4: the chosen takes joined in grid order | Posting to TikTok, Instagram, YouTube or WhatsApp |
| **Export clips** | On iOS, a Photos album of the chosen takes first. Then every chosen take as its own file, numbered in grid order | Editing or keeping them: CapCut, Photos, Files, Dropbox, Google Drive, AirDrop |

The app never posts anything itself. The other app opens with the video, and the creator posts from there.

### Share video: stitching on the phone

The chosen takes are joined on the phone by each platform's own video framework, behind a platform channel. The Dart side is a `VideoStitcher` interface, so tests use a fake.

- **iOS:** `AVMutableComposition`, with an `AVMutableVideoComposition` for the framing, exported by `AVAssetExportSession`.
- **Android:** Media3 `Transformer`, with the takes as one `EditedMediaItemSequence` in a `Composition`, and `Presentation.createForWidthAndHeight(1080, 1920, LAYOUT_SCALE_TO_FIT_WITH_CROP)` for the framing.

Both are hardware accelerated and add nothing to the app's size. Each take is:

- **cut to its shot's duration,** from the start of the take, so a 3 second hook stays 3 seconds,
- **cropped to fill 1080 by 1920,** since clips from the camera roll come in any size and rotation,
- **encoded as H.264 at 30fps,** which every app accepts. iPhones record HEVC by default. On iOS the video composition renders every take at 30fps. On Android a `FrameDropEffect` brings 60fps takes down to 30, but can't add frames, so a 24fps take stays 24.
- **tone mapped to SDR,** since iPhones film HDR and H.264 here is SDR: Rec. 709 colour on the iOS video composition, `HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL` on Android.

Sound is kept, with a `withAudio` flag to drop it if Share video goes silent for voice overs. A take without sound gets silence on Android, and a gap in the sound track on iOS.

The channel is `day30/video_stitcher`. Dart calls `stitch` with `id` (an int naming the job), `clips` (a list of `{path, seconds}`, where `seconds` is null to keep the whole take), `outputPath` and `withAudio`, and gets the output path back, or a `stitch_failed` error. While it works, native calls `progress` with `{id, fraction}`, from 0 to 1.

The `ShareVideo` service (`lib/media/share_video.dart`) takes the chosen takes in grid order from the hand off screen, loads each original through `CameraRoll.file`, stitches into the temporary folder, saves the result with `photo_manager` and shares it with `share_plus`. A take gone from the camera roll stops it before anything is stitched, and the screen marks that shot's clip as missing. The screen reaches both buttons through `HandOffTargets` (`lib/data/hand_off_targets.dart`), so its tests use a fake, and `PhoneHandOffTargets` hands them to `ShareVideo` and `ExportClips`.

iCloud-only originals are downloaded first, with progress. The finished video is saved to the camera roll and then shared, so it's still there if the creator closes the share sheet. It's the one video the app makes rather than points at.

We're skipping:
- **FFmpeg (`ffmpeg_kit_flutter`):** its author retired it in 2025. The forks add 30 MB or more to the app and bring GPL or LGPL obligations.
- **Stitching on a server:** the clips would have to leave the phone (R2, upload time, cost) for a job the phone does in seconds.

### Export clips: an album on iOS, then the share sheet

Export clips gets the chosen takes out as separate clips, in grid order. It's `ExportClips` in `lib/media/`. The album step is `ProjectAlbum` on its own, so any hand off flow can call it, and Photos and the share sheet sit behind small interfaces (`PhotoAlbums`, `ClipSharer`) so tests use fakes.

**First, on iOS only, a Photos album.** The chosen takes go in an album named after the project, like "Shotlist: Day in the life, 11 Dec", in grid order. A Photos album holds references, not copies, so it costs no storage, and it shows up in every app's picker, CapCut's and Instagram's included. It's made with photo_manager's Darwin editor (`createAlbum`, then `copyAssetToPath`, which on iOS adds the existing video to the album rather than copying it), so there's no platform channel of our own.

- **Exporting again reuses the album.** If it already holds exactly the chosen takes, it's left alone. If the creator has picked other takes since, it's emptied and refilled in grid order, since adding only appends. Taking a video out of an album leaves it in the camera roll.
- **Limited photo access skips it.** iOS won't let the app make or change albums then, so Export clips carries on to the share sheet without it. So does any other error from Photos.
- **No album on Android.** There are no system albums there. Gallery apps (Google Photos, Samsung Gallery and the rest) show folders as albums, so an album would mean copying every take into a folder like `Movies/Shotlist/<project>/` and doubling the storage. Google Photos' own albums live in its cloud, and its API only reaches media the app uploaded itself.

**Then, on both, the share sheet.** Every chosen take is copied out of the camera roll into a temporary folder, iCloud-only originals downloaded first with progress (`CameraRoll.file`), named after its place and shot, like `01 Hook, today's promise.mov`, and the files go to the share sheet together (`ACTION_SEND_MULTIPLE` on Android). The temporary folder is emptied once the share sheet closes. If a take is no longer in the camera roll, nothing happens and the creator is told which shots are missing.

- **The file names carry the order.** Files, Dropbox and Google Drive sort by name, so the clips land in grid order. Titles are cleaned up for file systems (`clipName`): a colon becomes a comma, and slashes and characters like `?` and `*` go. Each clip keeps its own extension, `.mov` from an iPhone and `.mp4` from most Android phones.
- **What the sheet offers depends on the phone.** iOS shows Save Videos, Save to Files and AirDrop, plus Dropbox, Google Drive or CapCut when they're installed and accept several videos. Android lists every app that takes several videos, Google Photos, Drive and Dropbox among them.
- **Saving to Photos makes copies.** The takes are already in the camera roll, and on iOS in the album too, so Save Videos duplicates them. That's the creator's call, and the reason this button isn't called "Save".

### CapCut and TikTok

**CapCut has no way in for other apps.** There's no public API, SDK, URL scheme or developer programme, and the mobile app can't import a project file ([CapCut help](https://www.capcut.com/help/import-a-previous-project-into-the-current-project)). The direct integrations that do exist (CapCut in ChatGPT, Google Photos' "Edit in CapCut") are partnerships. So creators get the clips into CapCut from the project's album on iOS, through Export clips' share sheet if CapCut takes several videos from it, or by picking them from the camera roll, where the takes already are.

- **A CapCut template per format.** We can't preload clips, but approved creators can publish templates through CapCut's [Template Creator Program](https://www.capcut.com/partners/template-creator-gb), and a template link opens straight into CapCut on the phone, where "Use template" lets the creator drop in a clip per slot. Since we define the formats, each one could have a matching template, with its slots matching the shot list. The app's effort is a link. The catches are that approval takes time and that slot durations are fixed, so it's worth applying early.
- **TikTok Share Kit SDK, later.** Share video already gets one finished video into TikTok. Share Kit only matters if creators want the separate clips in TikTok's editor on iOS (up to 12, passed as camera roll ids). It needs a platform channel, a Universal Link, and TikTok's app review, which may want the app on the App Store first ([TikTok Share Kit, iOS](https://developers.tiktok.com/doc/share-kit-ios-quickstart-v2)). On Android the multi-video intent needs no SDK ([TikTok Share Kit, Android](https://developers.tiktok.com/doc/share-kit-android-quickstart-v2)), so TikTok can show up in Export clips' share sheet there.

We're skipping:
- **Writing CapCut draft files:** the format is reverse-engineered, desktop only, encrypted in newer versions, and CapCut's [terms](https://www.capcut.com/clause/terms-of-service) forbid it.
- **BytePlus Video Editor SDK:** it puts a full editor in the app, which we're not doing, and it's licensed through sales.
- **TikTok Content Posting API:** it needs a server upload, and the app posts nothing itself.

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
- Which apps take several videos from the share sheet, CapCut above all (on Android, `adb shell pm query-activities -a android.intent.action.SEND_MULTIPLE -t video/mp4` lists who does).
- Whether TikTok shows up in the iOS share sheet for one video, and where Instagram and YouTube send it (Reels, Shorts or a chooser).
- On an iPad, both share sheets open, pointing at the button that was tapped.
- How long stitching nine takes takes on an older phone, and how big the result is.
- Downloading an iCloud-only original before a handoff.
- The project's album on iOS: it shows the takes in grid order in Photos and in CapCut's picker, exporting twice leaves one album, and refilling it asks the creator nothing.
- Reminders still fire after the phone restarts and when the app has been closed.
