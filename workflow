herename: Build APK from ZIP

# HOW TO USE: upload your project ZIP to this repository (Add file > Upload files),
# tap "Commit changes", and GitHub builds the APK by itself (about 10 minutes).
# Get the APK from the "Releases" page of the repository.

on:
  push:
    paths:
      - '*.zip'
      - '**/*.zip'
      - '.github/workflows/build.yml'
  workflow_dispatch:

permissions:
  contents: write

jobs:
  find-zip:
    runs-on: ubuntu-latest
    outputs:
      zip: ${{ steps.pick.outputs.zip }}
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0

      - name: Pick the newest ZIP in the repository
        id: pick
        run: |
          BEST=""
          BEST_TIME=0
          while IFS= read -r -d '' f; do
            t=$(git log -1 --format=%ct -- "$f")
            if [ "${t:-0}" -ge "$BEST_TIME" ]; then
              BEST_TIME="${t:-0}"
              BEST="$f"
            fi
          done < <(git ls-files -z -- '*.zip')
          echo "zip=$BEST" >> "$GITHUB_OUTPUT"
          if [ -z "$BEST" ]; then
            echo "No ZIP found yet. Upload your project ZIP and tap Commit changes." >> "$GITHUB_STEP_SUMMARY"
          else
            echo "Building from: $BEST" >> "$GITHUB_STEP_SUMMARY"
          fi

  build:
    needs: find-zip
    if: needs.find-zip.outputs.zip != ''
    runs-on: ubuntu-latest
    timeout-minutes: 45
    env:
      ZIP_FILE: ${{ needs.find-zip.outputs.zip }}
    steps:
      - uses: actions/checkout@v4

      - name: Unpack the project
        run: |
          mkdir -p "$RUNNER_TEMP/project"
          unzip -q "$ZIP_FILE" -d "$RUNNER_TEMP/project"
          SETTINGS=$(find "$RUNNER_TEMP/project" -maxdepth 4 \( -name 'settings.gradle.kts' -o -name 'settings.gradle' \) | head -n 1)
          if [ -z "$SETTINGS" ]; then
            echo "This ZIP has no Android project inside (settings.gradle.kts is missing)."
            exit 1
          fi
          echo "PROJECT_DIR=$(dirname "$SETTINGS")" >> "$GITHUB_ENV"

      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'

      - uses: android-actions/setup-android@v3

      - uses: gradle/actions/setup-gradle@v4
        with:
          gradle-version: '8.9'

      - name: Build the debug APK
        run: |
          set -o pipefail
          cd "$PROJECT_DIR"
          gradle assembleDebug --stacktrace 2>&1 | tee "$RUNNER_TEMP/build.log"

      - name: Show the main errors
        if: failure()
        run: |
          LOG="$RUNNER_TEMP/build.log"
          {
            echo "## Build failed"
            echo "Copy the lines below and send them to Claude."
            echo '```'
            if [ -f "$LOG" ]; then
              grep -E -A2 '^e: |error:|What went wrong|FAILURE: ' "$LOG" | head -n 120 || true
            else
              echo "The build did not start. Open the failed step above to see why."
            fi
            echo '```'
          } >> "$GITHUB_STEP_SUMMARY"

      - name: Keep the full build log
        if: failure()
        uses: actions/upload-artifact@v4
        with:
          name: build-log
          path: ${{ runner.temp }}/build.log
          if-no-files-found: ignore

      - name: Find the APK
        run: |
          APK=$(find "$PROJECT_DIR" -path '*/build/outputs/apk/debug/*.apk' | head -n 1)
          if [ -z "$APK" ]; then
            echo "The build finished but no APK was found."
            exit 1
          fi
          echo "APK_PATH=$APK" >> "$GITHUB_ENV"

      - name: Save the APK as a build artifact
        uses: actions/upload-artifact@v4
        with:
          name: my-words-debug-apk
          path: ${{ env.APK_PATH }}

      - name: Put the APK on the Releases page
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          TAG="build-${{ github.run_number }}-${{ github.run_attempt }}"
          NAME="MyWords-debug-${{ github.run_number }}.apk"
          cp "$APK_PATH" "$RUNNER_TEMP/$NAME"
          gh release create "$TAG" "$RUNNER_TEMP/$NAME" \
            --repo "$GITHUB_REPOSITORY" \
            --title "Build ${{ github.run_number }}" \
            --notes "Debug APK built from $ZIP_FILE"
          {
            echo "## APK is ready"
            echo "Download: https://github.com/$GITHUB_REPOSITORY/releases/tag/$TAG"
          } >> "$GITHUB_STEP_SUMMARY"
