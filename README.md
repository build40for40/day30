# Day 30

A 40 for 40 phone app, built with guest Ghita. Day 30 of [40 for 40](https://build40for40.com), built live on Twitch from London. A Flutter app for iOS and Android, the Cloudflare Worker it talks to, and a landing page.

## Layout

```
apps/landing/         the landing page at build40for40.com/day30/
apps/mobile/          Flutter app with WorkOS sign-in, a template picker, Format Scraper, the creator's SQLite database, and a test clock
workers/api/          Worker at day30.build40for40.com with authenticated GET /api/v1/me, GET /api/v1/formats and POST /api/v1/plan routes
scripts/              android-keystore.sh: makes the release keystore and sets its repo secrets
```

## Setup

```sh
brew install pnpm                      # version pinned in package.json
brew install --cask flutter            # version pinned in apps/mobile/pubspec.yaml
pnpm install                           # every JS and TS package, from the repo root
(cd apps/mobile && flutter pub get)
cp workers/api/.dev.vars.example workers/api/.dev.vars
```

iOS builds need full Xcode (plus CocoaPods); Android builds need Android Studio or the Android SDK with Java 17. Without either, `flutter test` still runs and CI builds both platforms.

## Run it locally

```sh
pnpm dev                                                                  # the landing page, at http://localhost:8787/day30/
cd workers/api && pnpm dev                                                # the API, on :8787
cd apps/mobile && flutter run --dart-define=API_BASE=http://localhost:8787/api/v1
```

- **iOS simulator:** `localhost` reaches the Mac.
- **Android emulator:** use `10.0.2.2` instead of `localhost`.
- **A real phone on the same Wi-Fi:** run `pnpm dev --ip 0.0.0.0` and use the Mac's LAN address.

Without `API_BASE` the app talks to production. Sign-in always goes through the production WorkOS client, so a local API checks the same tokens.

## Format Scraper

Sign in and tap **Format Scraper** from the template picker. Choose **Best match** or a format, add your Reel idea, and tap **Build my Reel plan**. The plan gives you the opening line, the question it sets up, the script, and the shots in edit order. Tap a shot for its framing, audio, exact cut time and cue. Use **Copy plan** to take it into your editor.

Live generation uses the existing `ANTHROPIC_API_KEY` Worker secret. For local generation, put the key into `workers/api/.dev.vars`. The app sends the idea and format to the authenticated `POST /api/v1/plan` endpoint. If the format is omitted or set to `auto`, the planner selects a format. The explicit values are `talking-head`, `day-in-the-life`, `day-in-the-life-talking-head`, `voiceover` and `personal-brand`.

The Worker makes one structured Claude request with short format guides derived from the Reel study. It builds the script from the spoken shot lines and assigns adjacent cut times after allowing room for the words. [Instagram Reel research](docs/instagram-reels-format-research.md) · [Claude structured outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)

## Day-in-the-life reminders

Pick **Day in the life** and finish or skip the voice plan. You can also tap **Use these shots** on a Day-in-the-life Format Scraper plan. On the grid, open **Shot reminders**, choose the shoot date and the shots to be reminded about, and save. You can edit every suggested time. On the first save, allow notifications on the phone.

The phone schedules these alerts locally. Tapping one opens its shot, and filling a shot clears its pending reminder. Clear the checkboxes and save to remove the project's reminders. Signing out cancels the creator's pending alerts. Save the reminders again after signing back in to resume them.

## Deploy

Merging to `main` deploys the API (when it changed) and then the landing page, and every pull request gets a preview link for the landing page in a comment.

## Getting it on phones

- **Android:** open the latest GitHub Release and install `day30-<version>-arm64-v8a.apk` (allow installs from unknown sources). Each new release installs over the last.
- **Signing, once per repo:** `scripts/android-keystore.sh build40for40/day30` makes the release keystore in `~/.android/` and sets the four `ANDROID_*` repo secrets. Keep the file and its password in the team's password manager.
- **iOS:** the unsigned build only proves it compiles; it can't be installed. Signing and store upload aren't wired yet.

## Licence

[MIT](LICENSE). Use it, fork it, ship it.
