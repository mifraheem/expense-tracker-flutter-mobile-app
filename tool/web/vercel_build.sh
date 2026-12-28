#!/usr/bin/env bash
# vercel_build.sh - the Vercel build for the web version (see vercel.json).
#
# Vercel's build image has no Flutter, so this fetches the pinned version first,
# then builds into build/web. Locally, set FLUTTER_DIR to keep the download
# somewhere else; it defaults to .flutter (git-ignored).
#
# Optional build settings come from the Vercel project's environment variables
# and are passed as --dart-define only when set: SUPABASE_URL,
# SUPABASE_ANON_KEY, GOOGLE_SERVER_CLIENT_ID.
set -euo pipefail

FLUTTER_VERSION=3.50.3
FLUTTER_DIR="${FLUTTER_DIR:-$PWD/.flutter}"

if [[ ! -x "$FLUTTER_DIR/bin/flutter" ]]; then
  git clone --depth 1 --branch "$FLUTTER_VERSION" \
    https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi
# Flutter unpacks its Dart SDK with unzip, which the Vercel image may lack.
if ! command -v unzip >/dev/null; then
  dnf install -y unzip
fi

export PATH="$FLUTTER_DIR/bin:$PATH"
flutter --disable-analytics >/dev/null
flutter --version

defines=()
for name in SUPABASE_URL SUPABASE_ANON_KEY GOOGLE_SERVER_CLIENT_ID; do
  if [[ -n "${!name:-}" ]]; then defines+=("--dart-define=$name=${!name}"); fi
done

flutter pub get
# Local CanvasKit (no CDN), so the app also opens offline.
flutter build web --release --no-web-resources-cdn ${defines[@]+"${defines[@]}"}
