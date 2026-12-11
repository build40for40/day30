# Day 30

Day 30 of 40 for 40, built live on Twitch on Friday 11 December 2026. It's a guest day with Ghita, Enterprise AI Expert, and the problem is TBC until the plan and brief land. Work is tracked on the Superthread `day30` board and the "Day 30" page.

- **Form factor:** a Flutter phone app for iOS and Android, plus the Cloudflare Worker it talks to.
- **Live at:** https://build40for40.com/day30/ (landing page) and https://build40for40.com/day30/api (the app's API).
- **Licence:** MIT (`LICENSE`).

Shared 40 for 40 context, services and rules live in `../AGENTS.md`.

## Layout

A pnpm workspace, so the day can add artifacts without restructuring.

- `apps/landing`: the landing page. Plain HTML in `public/day30/`, served as static assets by a Cloudflare Worker named `day30`. The folder is named after the URL path so the files match it.
- `apps/mobile`: the Flutter app. Run Flutter commands from there. It isn't a pnpm package.
- `workers/api`: the Worker the app talks to, named `day30-api` and served at `build40for40.com/day30/api`. Run its scripts from there with pnpm.
- `scripts/android-keystore.sh`: makes the Android release keystore and sets its repo secrets.
- `packages/`: shared code, when a second Worker or workstream needs the same shapes.

`pnpm-workspace.yaml` lists the packages, the only lockfile is the root `pnpm-lock.yaml`, and the pnpm version is pinned in the root `package.json`. Run `pnpm install` from the root and `pnpm --filter <package> add <dep>` to add a dependency. Never npm or yarn, and never a `package-lock.json`. A new dependency with an install script needs an entry under `allowBuilds` in `pnpm-workspace.yaml`.

## Commands

- `pnpm dev`: the landing page at http://localhost:8787/day30/.
- `cd workers/api && pnpm dev`: the API on :8787. Then `cd apps/mobile && flutter run --dart-define=API_BASE=http://localhost:8787/day30/api/v1`.
- `cd workers/api && pnpm test && pnpm typecheck`; `pnpm types` after changing its `wrangler.jsonc`.
- `cd apps/mobile && dart format . && flutter analyze && flutter test`. CI fails on unformatted Dart.
- Run wrangler as `pnpm --filter <package> wrangler <args>`, never `npx wrangler`.

## How this repo works

- **Keys stay on the server.** Model and API keys are Worker secrets (`.dev.vars` locally, Cloudflare secrets in production). Nothing secret ships in the app.
- **One API base.** Every route lives under `/day30/api/v1`. The app reads its base from `lib/config.dart`, which defaults to production and takes `--dart-define=API_BASE=...` for local dev.
- **Tests never reach the network.** The app's tests swap in `http`'s `MockClient`; the Worker's run in the Workers runtime through `@cloudflare/vitest-plugin`. App tests sit in `apps/mobile/test/`, mirroring `lib/`; Worker tests sit next to their source as `*.test.ts`.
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

TBC: the guest brings it on the day.

## What we're building

TBC, from the plan and brief.

## Decided

Don't record architecture, design or tech choices here until the team has made them.
