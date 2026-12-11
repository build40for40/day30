# Day 30

A 40 for 40 phone app, built with guest Ghita. Day 30 of [40 for 40](https://build40for40.com), built live on Twitch from London. A Flutter app for iOS and Android, the Cloudflare Worker it talks to, and a landing page.

## Layout

```
apps/landing/         the landing page at build40for40.com/day30/
apps/mobile/          Flutter app: WorkOS sign-in, a template picker fed by the Worker, the creator's SQLite database, plus a test panel that moves the app's clock
workers/api/          Worker at day30.build40for40.com: GET /api/v1/me and GET /api/v1/formats (the templates, JSON files in src/formats/), for signed-in creators only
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

## Deploy

Merging to `main` deploys the API (when it changed) and then the landing page, and every pull request gets a preview link for the landing page in a comment.

## Getting it on phones

- **Android:** open the latest GitHub Release and install `day30-<version>-arm64-v8a.apk` (allow installs from unknown sources). Each new release installs over the last.
- **Signing, once per repo:** `scripts/android-keystore.sh build40for40/day30` makes the release keystore in `~/.android/` and sets the four `ANDROID_*` repo secrets. Keep the file and its password in the team's password manager.
- **iOS:** the unsigned build only proves it compiles; it can't be installed. Signing and store upload aren't wired yet.

## Licence

[MIT](LICENSE). Use it, fork it, ship it.
