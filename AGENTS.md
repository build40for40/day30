# Day 30

Day 30 of 40 for 40, built live on Twitch on Friday 11 December 2026. It's a guest day with Ghita, Enterprise AI Expert, and the problem is creators who don't know what to film, or forget to. Work is tracked on the Superthread `day30` board and the "Day 30" page.

- **Form factor:** a Flutter phone app for iOS and Android, plus the Cloudflare Worker it talks to.
- **Live at:** https://build40for40.com/day30/ (landing page) and https://day30.build40for40.com/api (the app's API, on its own subdomain).
- **Licence:** MIT (`LICENSE`).

Shared 40 for 40 context, services and rules live in `../AGENTS.md`. How the app and Worker fit together, and why, is in [`ARCHITECTURE.md`](ARCHITECTURE.md): read it before adding storage, routes or media handling.

**Brand:** the app is called Shotlist for now, and its look is the "Matcha Run" direction. Read `brand/brand.json` before building any UI or writing anything users will see. Web pages use `brand/tokens.css` (copy it into `apps/landing/public/day30/`, since only that folder is served); the Flutter app takes the same values from `brand.json` into its theme. The readable copy is the "Brand guidelines: Matcha Run" card on the `day30` board, so change both together. `brand/guidelines.html` is the same guidelines as one page, published as the "Shotlist brand guidelines" artifact.

**Requirements:** what the app has to do, screen by screen, with wireframes and the build order, is in [`REQUIREMENTS.md`](REQUIREMENTS.md). Read it before building a screen or a flow, and build the slices in its order.

## Layout

A pnpm workspace, so the day can add artifacts without restructuring.

- `apps/landing`: the landing page. Plain HTML in `public/day30/`, served as static assets by a Cloudflare Worker named `day30`. The folder is named after the URL path so the files match it.
- `apps/mobile`: the Flutter app. Run Flutter commands from there. It isn't a pnpm package.
- `workers/api`: the Worker the app talks to, named `day30-api` and served at `day30.build40for40.com`, a Worker custom domain that deploying creates. Run its scripts from there with pnpm.
- `scripts/android-keystore.sh`: makes the Android release keystore and sets its repo secrets.
- `packages/`: shared code, when a second Worker or workstream needs the same shapes.

`pnpm-workspace.yaml` lists the packages, the only lockfile is the root `pnpm-lock.yaml`, and the pnpm version is pinned in the root `package.json`. Run `pnpm install` from the root and `pnpm --filter <package> add <dep>` to add a dependency. Never npm or yarn, and never a `package-lock.json`. A new dependency with an install script needs an entry under `allowBuilds` in `pnpm-workspace.yaml`.

## Commands

- `pnpm dev`: the landing page at http://localhost:8787/day30/.
- `cd workers/api && pnpm dev`: the API on :8787. Then `cd apps/mobile && flutter run --dart-define=API_BASE=http://localhost:8787/api/v1`.
- `cd workers/api && pnpm test && pnpm typecheck`; `pnpm types` after changing its `wrangler.jsonc`.
- `cd apps/mobile && dart format . && flutter analyze && flutter test`. CI fails on unformatted Dart.
- `cd apps/mobile && dart run build_runner build` after changing the tables in `lib/data/`. Commit the generated `database.g.dart`: CI regenerates it and fails if the committed copy is out of date. A schema change bumps `schemaVersion` in `lib/data/database.dart` and adds an `onUpgrade` step for it.
- Run wrangler as `pnpm --filter <package> wrangler <args>`, never `npx wrangler`.

## How this repo works

- **Keys stay on the server.** Model and API keys are Worker secrets (`.dev.vars` locally, Cloudflare secrets in production). Nothing secret ships in the app.
- **One API base.** Every route lives under `day30.build40for40.com/api/v1`. The app reads its base from `lib/config.dart`, which defaults to production and takes `--dart-define=API_BASE=...` for local dev.
- **Every creator signs in.** The app uses the shared WorkOS AuthKit application's production client as a public client: hosted AuthKit in the system browser with PKCE, so no secret ships, and tokens in the Keychain or Keystore (`lib/auth/`, from Sous). WorkOS sends the browser back to `day30://auth/callback`, which is on the production client's redirect URIs. The Worker checks the access token against WorkOS's JWKS with `jose` (`src/workos.ts`) and uses its `sub`, the WorkOS user id, as the creator's id, so key anything per creator by it. Every route but sign-in needs the token.
- **Tests never reach the network.** The app's tests swap in `http`'s `MockClient`; the Worker's run in the Workers runtime through `@cloudflare/vitest-plugin`. App tests sit in `apps/mobile/test/`, mirroring `lib/`; Worker tests sit next to their source as `*.test.ts`.
- **Each creator has their own database.** SQLite through drift, in a file named after their WorkOS user id, opened on sign-in and closed on sign-out (`lib/data/`, see [`ARCHITECTURE.md`](ARCHITECTURE.md)). The camera roll sits behind `CameraRoll` (`lib/data/camera_roll.dart`), so tests use `FakeCameraRoll` and `NativeDatabase.memory()` instead of a phone.
- **The app's time comes from `lib/clock.dart`.** Never call `DateTime.now()` directly: the test panel (the bug icon, `lib/debug_panel.dart`) moves the clock ahead so timed things can be tried without waiting, and alarms booked with the phone go in at `clock.onPhone(...)`. `--dart-define=TEST_PANEL=false` leaves the panel out.
- **App ID:** `com.build40for40.day30` on both platforms, a placeholder until the app has a name. Confirm it before any store submission.
- **Real hardware is checked on a phone.** Anything using the mic, camera, sharing or background work can only be proven on a device, so say in the PR what was tried on which phone. Phone screenshots that show someone's account never get committed.

## CI and CD

`.github/workflows/ci.yml` runs on every PR and every push to `main`, and changes reach `main` only through PRs with auto-merge.

- **Every run:** `check` dry-runs the landing page deploy and, on PRs, comments a preview link for it. Only the landing page gets a preview, so the app on a preview still talks to the production API.
- **When `apps/mobile/` changes:** format check, analyze and tests, then an Android debug build and an iOS build without codesigning.
- **When `workers/api/` or the workspace files change:** typecheck and tests.
- **On `main`:** the API deploys first (only when it changed), then the landing page, so the page never points at a route that isn't live. Deploys use the `CLOUDFLARE_API_TOKEN` org secret, and pass the `ANTHROPIC_API_KEY` org secret to the API Worker when it's set.
- **`ci`** always runs and fails if any other job failed. It's the check `main` requires.
- **`app-build.yml`** runs on merges that touch `apps/mobile/`: one release APK per ABI and an AAB. Once `scripts/android-keystore.sh build40for40/day30` has set the `ANDROID_KEYSTORE_*` secrets, it signs them and publishes a GitHub Release; until then it keeps debug signed builds as workflow artifacts. Started by hand, it also builds an unsigned iOS `Runner.app`.

## The problem

Content creators forget to film, have no team, and juggle brand deals, shooting and editing alongside a day job. Knowing what to film is harder than editing: the ideas and scripts exist, but directing and actually capturing the footage is where it falls apart. The templates in tools like CapCut are poor, made by people who don't understand content.

## What we're building

A phone app that acts as an assistant director for early to mid tier creators (roughly 10k growing to 250k followers, for whom it's a side hustle). It turns a proven short-video format into a shot list, reminds the creator to film each clip through the day, and stitches the clips into a final video.

## From the brief and plan

From "Day 30 - plan & brief" on Superthread.

### MVP

- **A few opinionated formats:** day in the life, voice over and talking head. Possibly start with one specific format (a day in the life, winning a hackathon, a skincare routine).
- **The format is the product.** We define each format ourselves (the "cheat code"), so the app knows what footage is needed without any video analysis, which is a hard computer vision problem. Defining the formats is the most valuable step and where most of the time goes.
- **Shot list flow:** pick a format, which opens empty clip blocks, each with a plus button, a short description and a duration. Film each one (several takes allowed, or upload from the camera roll), the app moves to the next, and at the end it stitches them into one video.
- **Onboarding** asks what content the user makes, or takes a free text description.
- **Reminders through the day** to film the next shot, kept simple: a to-do style shot list (eight buttons, three time lapses, four buildings, three kinds of transport) and nudges like "go to the window for good light and take your tripod". Calendar or location awareness was judged too complex.
- **Talking head:** a teleprompter, and script generation from a voice dump, editable, built on known hooks.

### What a format is made of

- **Time anchors:** a hook in the first few seconds is the most important part and the most often forgotten.
- **A sentiment lens:** joy, sorrow, surprise and so on.
- **"Baskets" of shots:** a mix of static and motion, indoor and outdoor.
- **TikTok pacing:** quick, overlapping cuts that cut sentences off. A slow quiz-style video felt wrong.
- **Day in the life has a story problem:** the story of the day isn't known in the morning. Voice over versions mostly need reminders and clip lengths that match the script. An evergreen format (product comparison, educational) may script better.

### Decided

- **Flutter** for the app, compiled to native, using a camera library. Swift was raised and turned down.
- **Media stays in the camera roll**, labelled from the app. R2 only comes in if clips ever need to leave the phone. This replaces the brief's R2 bucket ([`ARCHITECTURE.md`](ARCHITECTURE.md)).
- **WorkOS** for sign-in, through the shared AuthKit application.
- **SQLite on the phone** for relational data, with no remote database. This replaces the brief's Supabase.
- **AI prompts** generate formats and scripts, and a content library holds the user's uploads.
- **No editing in the app.** It captures footage, joins the chosen takes into one video to share, and hands the clips to CapCut or another editor for anything more (see "Handing off" in [`ARCHITECTURE.md`](ARCHITECTURE.md)).

### Still open

- Beginners or advanced creators? The team leaned towards saving time for both, though advanced creators with their own system may not need it.
- One format or three for the MVP.
- Whether to apply to CapCut's Template Creator Program, so each format can have a matching template (see "Handing off to editors" in [`ARCHITECTURE.md`](ARCHITECTURE.md)).
- Someone for UX and branding (screens and skinning).

### Next steps

1. Define the three formats and their checklists, with quick research into the most viral formats.
2. Draw the architecture diagram (format prompts, script mode).
3. Build features in the afternoon, starting with reminders to capture footage.
4. Look into the video database and APIs, and set up Postgres.

### Stretch goals

Only if there's time and interest:

- AI analysis of about 30 short videos per format, tagged to extract formats.
- Upload footage and auto-tag it.
- Import favourite channels or videos to imitate.
- Post-editing on a server.
- "Edit in CapCut" handoff for finishing.
- A reminder to capture B-roll.
