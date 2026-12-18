#!/bin/sh
set -eu

cd "$(dirname "$0")"

version=0.1
build=1
package=""
timestamp=--timestamp=none
# Only an explicitly registered checkout can use the private configuration.
config="$HOME/.config/courrier"
profile=local.courrier.community
product=Courrier-public
oauth_credentials=""
feedback=""
mark=""
public=false
verify=false
for option in "$@"; do
    case "$option" in
        --package) package=${COURRIER_PACKAGE_DIR:?}; public=true; verify=true ;;
        --public) public=true ;;
        --verify) verify=true ;;
        *) echo "Usage: ./lancer.sh [--public] [--verify]" >&2; exit 2 ;;
    esac
done
if [ -n "$package" ] && [ -n "${COURRIER_DEVELOPER_ID:-}" ]; then
    signing_identity="$COURRIER_DEVELOPER_ID"
    timestamp=--timestamp
else
    signing_identity="$(security find-identity -v -p codesigning | awk -F '"' -v preferred="${COURRIER_SIGNING_IDENTITY:-}" '
        $0 ~ /^[[:space:]]*[0-9]+\)/ && $2 ~ /^Apple Development: / {
            split($1, fields, " ")
            if (preferred == "" || fields[2] == toupper(preferred)) {
                identity = fields[2]
                count++
            }
        }
        END { if (count == 1) print identity }
    ')"
    if [ -z "$signing_identity" ]; then
        printf '%s\n' "Une identité de signature Apple Development valide est requise." \
            "Utilise security find-identity -v -p codesigning pour lister les identités." \
            "Si tu en as plusieurs, indique l’empreinte voulue dans COURRIER_SIGNING_IDENTITY." >&2
        exit 1
    fi
fi

if [ "$public" = false ] && [ -f "$config/project-path" ] && [ "$(cat "$config/project-path")" = "$(pwd -P)" ]; then
    profile=local.email.nosync.courrier
    product=Courrier
    oauth_credentials="${COURRIER_GOOGLE_CREDENTIALS:-$config/credentials.json}"
    if [ -f "$config/feedback" ]; then feedback="$(cat "$config/feedback")"; fi
    if [ -f "$config/google-sign-in.png" ]; then mark="$config/google-sign-in.png"; fi
fi
if [ -n "$oauth_credentials" ]; then
    case "$(/usr/bin/plutil -extract installed.client_id raw -o - -- "$oauth_credentials" 2>/dev/null)" in
        ?*.apps.googleusercontent.com) ;;
        *)
            printf '%s\n' "Le fichier OAuth doit être le JSON d’un client Google de type Application de bureau." >&2
            exit 1
            ;;
    esac
fi

if [ -n "$package" ]; then
    # Keep the existing website DMG's data identifier without bundling private files.
    profile=local.email.nosync.courrier
    case "${COURRIER_TEST_ID:-}" in
        local.courrier.updatetest.*) profile="$COURRIER_TEST_ID" ;;
    esac
    version="${COURRIER_VERSION:?}"
    build="${COURRIER_BUILD:?}"
    for arch in arm64 x86_64; do
        swift build --build-system native -c release --arch "$arch" --product Courrier
        bin_path="$(swift build --build-system native -c release --arch "$arch" --show-bin-path)"
        cp "$bin_path/Courrier" "$package/$arch"
    done
    binary="$package/Courrier"
    lipo -create "$package/arm64" "$package/x86_64" -output "$binary"
else
    swift build --build-system native --product Courrier
    bin_path="$(swift build --build-system native --show-bin-path)"
    binary="$bin_path/Courrier"
fi
resources="$bin_path/Courrier_Courrier.bundle"
icon="$PWD/Design/App Icon/courrier-envelope.png"
app="$PWD/.build/$product.app"
stamp="$PWD/.build/$product.checksums"
checksums="$signing_identity
$profile
$feedback
$(shasum -a 256 "$binary" lancer.sh Package.resolved "$icon" "$resources"/Icons/* "$resources"/DemoPreviews/*)"
if [ -n "$oauth_credentials" ]; then
    checksums="$checksums
$(shasum -a 256 < "$oauth_credentials")"
fi
if [ -n "$mark" ]; then
    checksums="$checksums
$(shasum -a 256 < "$mark")"
fi
if [ "$verify" = false ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$checksums" ] && codesign --verify --deep "$app" 2>/dev/null; then
    open "$app"
    exit
fi

# Stage outside Desktop so File Provider cannot reattach Finder metadata during signing.
staging="$(mktemp -d "${TMPDIR:-/tmp}/courrier.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
prepared="$staging/Courrier.app"
helper="$prepared/Contents/Library/LoginItems/Courrier Notifications.app"
mkdir -p "$prepared/Contents/MacOS" "$prepared/Contents/Resources" "$helper/Contents/MacOS" "$helper/Contents/Resources"
cp -X "$binary" "$prepared/Contents/MacOS/Courrier"
cp -X "$binary" "$helper/Contents/MacOS/CourrierNotify"
framework="$prepared/Contents/Frameworks/Sparkle.framework"
mkdir "$prepared/Contents/Frameworks"
cp -RX "$bin_path/Sparkle.framework" "$framework"
cp -X .build/artifacts/sparkle/Sparkle/LICENSE "$prepared/Contents/Resources/Sparkle-LICENSE"
install_name_tool -add_rpath @executable_path/../Frameworks "$prepared/Contents/MacOS/Courrier"
# The login item uses the same executable and loads the parent app's framework.
install_name_tool -add_rpath @executable_path/../../../../../Frameworks "$helper/Contents/MacOS/CourrierNotify"
# Copy only declared resources. An incremental SwiftPM build can retain old files.
bundle="$prepared/Contents/Resources/Courrier_Courrier.bundle"
mkdir "$bundle"
cp -RX "$resources/Icons" "$resources/DemoPreviews" "$bundle/"
if [ -n "$mark" ]; then cp -X "$mark" "$prepared/Contents/Resources/google-sign-in.png"; fi
if [ -n "$oauth_credentials" ]; then
    cp -X "$oauth_credentials" "$prepared/Contents/Resources/GoogleOAuthClient.json"
fi

iconset="$staging/Courrier.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    double_size=$((size * 2))
    sips -z "$double_size" "$double_size" "$icon" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$prepared/Contents/Resources/Courrier.icns"
cp -X "$prepared/Contents/Resources/Courrier.icns" "$helper/Contents/Resources/Courrier.icns"

cat > "$helper/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>CourrierNotify</string>
    <key>CFBundleIdentifier</key><string>$profile.notifications</string>
    <key>CourrierDataIdentifier</key><string>$profile</string>
    <key>CFBundleName</key><string>Courrier Notifications</string>
    <key>CFBundleIconFile</key><string>Courrier.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$build</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

cat > "$prepared/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Courrier</string>
    <key>CFBundleIdentifier</key><string>$profile</string>
    <key>CourrierDataIdentifier</key><string>$profile</string>
    <key>CFBundleName</key><string>Courrier</string>
    <key>CFBundleIconFile</key><string>Courrier.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$build</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [ -n "$feedback" ]; then
    plutil -insert CourrierFeedbackRecipient -string "$feedback" "$prepared/Contents/Info.plist"
fi

if [ -n "$package" ]; then
    plist="$prepared/Contents/Info.plist"
    if [ -n "${COURRIER_TEST_ID:-}" ]; then
        plutil -insert NSAppTransportSecurity -xml '<dict><key>NSAllowsLocalNetworking</key><true/></dict>' "$plist"
    fi
    plutil -insert SUFeedURL -string "${COURRIER_FEED:?}" "$plist"
    plutil -insert SUPublicEDKey -string "${COURRIER_PUBLIC_KEY:?}" "$plist"
    plutil -insert SURequireSignedFeed -bool YES "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
    plutil -insert SURequireFeedBundleIdentifier -bool YES "$plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
    plutil -insert SUAllowsAutomaticUpdates -bool NO "$plist"
fi

# Finder metadata added to the staged bundle makes codesign reject it.
xattr -dr com.apple.FinderInfo "$prepared"
sign_code() {
    codesign --force --sign "$signing_identity" "$timestamp" --options runtime "$1"
}
sparkle="$framework/Versions/Current"
for component in "$sparkle"/XPCServices/*.xpc "$sparkle/Autoupdate" "$sparkle/Updater.app" "$framework" "$helper"; do
    sign_code "$component"
done
# The notification keychain entry tracks the helper's identity across builds.
helper_requirements="$(codesign -d -r- "$helper" 2>&1)"
helper_requirement="$(printf '%s\n' "$helper_requirements" | sed -n 's/^designated => //p')"
test -n "$helper_requirement"
revision="$(printf '%s' "$helper_requirement" | shasum -a 256 | cut -d ' ' -f 1)"
/usr/libexec/PlistBuddy -c "Add :CourrierNotificationRevision string $revision" "$prepared/Contents/Info.plist"
sign_code "$prepared"
codesign --verify --deep --strict "$prepared"

if [ "$verify" = true ]; then
    for target in "$prepared" "$helper"; do
        test "$(plutil -extract CourrierDataIdentifier raw -o - "$target/Contents/Info.plist")" = "$profile"
    done
    if [ -n "$oauth_credentials" ]; then
        cmp "$oauth_credentials" "$prepared/Contents/Resources/GoogleOAuthClient.json"
    else
        test -z "$(find "$prepared" \( -iname '*oauth*.json' -o -iname 'google-sign-in.png' \) -print)"
    fi
    if [ -n "$package" ]; then
        mv "$prepared" "$package/Courrier.app"
    fi
    echo "Signature et configuration vérifiées pour $profile"
    exit 0
fi

stop_running() {
    name="$1"
    executable="$2"
    for pid in $(pgrep -x "$name" || true); do
        if [ "$(ps -p "$pid" -o comm=)" = "$executable" ]; then
            kill -TERM "$pid" 2>/dev/null || continue
            attempts=0
            while kill -0 "$pid" 2>/dev/null; do
                if [ "$attempts" -ge 30 ]; then
                    printf '%s\n' "$name est encore ouvert. Quitte-le puis relance ./lancer.sh." >&2
                    exit 1
                fi
                attempts=$((attempts + 1))
                sleep 0.1
            done
        fi
    done
}
if [ -d "$app" ]; then
    stop_running Courrier "$app/Contents/MacOS/Courrier"
    stop_running CourrierNotify "$app/Contents/Library/LoginItems/Courrier Notifications.app/Contents/MacOS/CourrierNotify"
    mv "$app" "$staging/previous.app"
fi
mv "$prepared" "$app"
printf '%s\n' "$checksums" > "$stamp"
open "$app"
