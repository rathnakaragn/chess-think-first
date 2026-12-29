set dotenv-load := true

# macOS task runner (see CLAUDE.md). Install `just`, then run `just` to list recipes.
# `just ci` is the pre-push gate: generate → build → test.

dest := "platform=macOS,arch=arm64"
app := "ManualAnalysis.app"

# list available recipes
default:
    @just --list

# CI gate — run before every push (generate → build → tests)
ci: generate build test

# regenerate ManualAnalysis.xcodeproj from project.yml (run after adding files)
generate:
    xcodegen generate

# build the Debug app (active architecture only)
build:
    xcodebuild -project ManualAnalysis.xcodeproj -scheme ManualAnalysis \
      -destination '{{ dest }}' -allowProvisioningUpdates -quiet build

# run the unit tests (ChessKit rules, PGN tree round-trips, game store)
test:
    xcodebuild -project ManualAnalysis.xcodeproj -scheme ManualAnalysis \
      -destination '{{ dest }}' -quiet test \
      -skip-testing:ManualAnalysisTests/SnapshotTests -skip-testing:ManualAnalysisTests/LiveSiteTests

# the same tests against the App Store variant (APPSTORE: no worldchess.com)
test-appstore:
    xcodebuild -project ManualAnalysis.xcodeproj -scheme ManualAnalysis \
      -destination '{{ dest }}' -quiet test STORE_FLAGS=APPSTORE \
      -skip-testing:ManualAnalysisTests/SnapshotTests -skip-testing:ManualAnalysisTests/LiveSiteTests

# render the screens to PNGs (see CLAUDE.md "Seeing the UI"); prints the file paths
snapshots:
    xcodebuild -project ManualAnalysis.xcodeproj -scheme ManualAnalysis \
      -destination '{{ dest }}' test -only-testing:ManualAnalysisTests/SnapshotTests 2>&1 | grep -E "SNAPSHOT|error:|TEST (SUCCEEDED|FAILED)"

# build and launch the app
run: build
    open "$(find ~/Library/Developer/Xcode/DerivedData/ManualAnalysis-*/Build/Products/Debug -maxdepth 1 -name {{ app }} | head -1)"

# Release build into ./dist
release: generate
    xcodebuild -project ManualAnalysis.xcodeproj -scheme ManualAnalysis -configuration Release \
      -destination '{{ dest }}' -allowProvisioningUpdates -quiet \
      CONFIGURATION_BUILD_DIR="$(pwd)/dist" build
    @echo "→ dist/{{ app }}"

# ---- distribution (mirrors ../ChessAnalysis) ----
# App Store Connect API key for notarization: put ASC_KEY_ID, ASC_ISSUER_ID and
# ASC_KEY_PATH in a .env file next to this justfile (gitignored); see CLAUDE.md.
asc_key_id := env_var_or_default("ASC_KEY_ID", "")
asc_issuer := env_var_or_default("ASC_ISSUER_ID", "")
asc_key := env_var_or_default("ASC_KEY_PATH", "")
archive := "/tmp/ManualAnalysis.xcarchive"
devid_dir := "/tmp/ManualAnalysis-devid"

# Release archive (universal), e.g. `just archive 1`
archive build_number: generate
    rm -rf {{ archive }}
    xcodebuild archive \
      -project ManualAnalysis.xcodeproj -scheme ManualAnalysis \
      -destination 'generic/platform=macOS' \
      -archivePath {{ archive }} \
      -allowProvisioningUpdates \
      CURRENT_PROJECT_VERSION={{ build_number }} \
      -quiet

# Developer ID build for direct download: export, notarize, staple, DMG, notarize
# and staple that too → dist/ManualAnalysis-<version>-<build>.dmg (Gatekeeper-clean).
notarize build_number: (archive build_number)
    rm -rf {{ devid_dir }} && mkdir -p {{ devid_dir }} dist
    xcodebuild -exportArchive \
      -archivePath {{ archive }} \
      -exportPath {{ devid_dir }} \
      -exportOptionsPlist ExportOptions-DeveloperID.plist \
      -allowProvisioningUpdates \
      -quiet
    ditto -c -k --keepParent {{ devid_dir }}/{{ app }} {{ devid_dir }}/app.zip
    xcrun notarytool submit {{ devid_dir }}/app.zip --key {{ asc_key }} \
      --key-id {{ asc_key_id }} --issuer {{ asc_issuer }} --wait
    xcrun stapler staple {{ devid_dir }}/{{ app }}
    just dmg-from {{ devid_dir }}/{{ app }} {{ build_number }}
    xcrun notarytool submit "$(ls -t dist/ManualAnalysis-*-{{ build_number }}.dmg | head -1)" --key {{ asc_key }} --key-id {{ asc_key_id }} --issuer {{ asc_issuer }} --wait
    xcrun stapler staple "$(ls -t dist/ManualAnalysis-*-{{ build_number }}.dmg | head -1)"
    # The DMG itself carries no code signature (the Developer ID identity is cloud-managed by
    # Xcode); Gatekeeper judges the app inside, which is signed, notarized and stapled.
    mnt="$(hdiutil attach -nobrowse -readonly "$(ls -t dist/ManualAnalysis-*-{{ build_number }}.dmg | head -1)" | grep -o '/Volumes/.*' | head -1)"; \
    spctl -a -vv -t exec "$mnt/{{ app }}" 2>&1 | tail -2; hdiutil detach "$mnt" -quiet

# ---- Mac App Store ----
appstore_dir := "/tmp/ManualAnalysis-appstore"

# Needs the same .env keys as `notarize`; Xcode creates the Apple Distribution
# certificate and the provisioning profile on first use. Nothing is uploaded.
# Mac App Store build (without worldchess.com): signed .pkg → /tmp/ManualAnalysis-appstore
appstore build_number: generate
    rm -rf {{ archive }} {{ appstore_dir }} && mkdir -p {{ appstore_dir }}
    xcodebuild archive \
      -project ManualAnalysis.xcodeproj -scheme ManualAnalysis \
      -destination 'generic/platform=macOS' \
      -archivePath {{ archive }} \
      -allowProvisioningUpdates \
      CURRENT_PROJECT_VERSION={{ build_number }} STORE_FLAGS=APPSTORE \
      -quiet
    xcodebuild -exportArchive \
      -archivePath {{ archive }} \
      -exportPath {{ appstore_dir }} \
      -exportOptionsPlist ExportOptions-AppStore.plist \
      -allowProvisioningUpdates \
      -authenticationKeyPath "$(eval echo {{ asc_key }})" \
      -authenticationKeyID {{ asc_key_id }} -authenticationKeyIssuerID {{ asc_issuer }} \
      -quiet
    @ls {{ appstore_dir }}/*.pkg

# Check the exported .pkg with App Store Connect without uploading it
appstore-validate:
    xcrun altool --validate-app -f "$(ls {{ appstore_dir }}/*.pkg | head -1)" -t macos \
      --apiKey {{ asc_key_id }} --apiIssuer {{ asc_issuer }}

# Submitting for review is done on the App Store Connect site afterwards.
# Upload the exported .pkg to App Store Connect
appstore-upload:
    xcrun altool --upload-app -f "$(ls {{ appstore_dir }}/*.pkg | head -1)" -t macos \
      --apiKey {{ asc_key_id }} --apiIssuer {{ asc_issuer }}

# Wrap an .app in a DMG with an Applications shortcut → dist/ManualAnalysis-<version>-<build>.dmg
dmg-from app_path build_number:
    rm -rf {{ devid_dir }}/dmg && mkdir -p {{ devid_dir }}/dmg dist
    cp -R "{{ app_path }}" {{ devid_dir }}/dmg/ && ln -s /Applications {{ devid_dir }}/dmg/Applications
    version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "{{ app_path }}/Contents/Info.plist")"; \
    dmg="dist/ManualAnalysis-$version-{{ build_number }}.dmg"; rm -f "$dmg"; \
    hdiutil create -volname "Think First" -srcfolder {{ devid_dir }}/dmg -ov -format UDZO "$dmg" -quiet; \
    echo "→ $dmg"

# Unsigned-for-distribution DMG from a Release build (opens on this Mac; elsewhere needs right-click → Open)
dmg build_number: release
    just dmg-from dist/{{ app }} {{ build_number }}
