#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

fail() { echo "$*" >&2; exit 1; }
dry=false
local_test=false
if [[ ${1:-} == --local-test ]]; then
    [[ $# == 1 ]] || fail "Usage: ./release.sh --local-test"
    local_test=true
    dry=true
    set -- 1.0.1
fi
if [[ ${1:-} == --dry-run ]]; then dry=true; shift; fi
[[ $# == 1 && $1 =~ ^(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)$ ]] ||
    fail "Usage: ./release.sh [--dry-run] MAJOR.MINOR.PATCH (9999.99.99 max)"
version=$1
build=$((BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + BASH_REMATCH[3]))
(( build > 1 )) || fail "Version trop ancienne."
base=https://courrier.alanjego.com/telecharger
downloads=public/telecharger
name="Courrier-$version.dmg"
tools=.build/artifacts/sparkle/Sparkle/bin
work=$(mktemp -d "${TMPDIR:-/tmp}/courrier-release.XXXXXX")
server=""
cleanup() {
    if [[ -n $server ]]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
feed="$work/appcast.xml"
dmg="$work/$name"
mkdir "$work/image"
unset COURRIER_DEVELOPER_ID
notarize=false

if $dry; then
    # A disposable key keeps rehearsals independent of the production Keychain.
    public_key=$(swift -e '
        import CryptoKit
        import Foundation
        let key = Curve25519.Signing.PrivateKey()
        try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        print(key.publicKey.rawRepresentation.base64EncodedString())
    ' "$work/key")
    signing=(--ed-key-file "$work/key")
    base=https://example.invalid/telecharger
else
    identity=$(security find-identity -v -p codesigning | awk -F '"' -v id="${COURRIER_RELEASE_IDENTITY:-}" '
        $2 ~ /^Developer ID Application: / {
            split($1, fields, " ")
            if (id == "" || toupper(id) == fields[2]) print fields[2]
        }')
    if [[ -z $identity && -z ${COURRIER_RELEASE_IDENTITY:-} ]]; then
        # lancer.sh selects the Apple Development certificate in this mode.
        echo "Apple Development : publication sans notarisation. macOS peut bloquer l’ouverture de Courrier." >&2
    else
        [[ $identity =~ ^[[:xdigit:]]{40}$ ]] ||
            fail "Sélectionne un certificat Developer ID Application valide avec COURRIER_RELEASE_IDENTITY."
        export COURRIER_DEVELOPER_ID="$identity"
        profile=${COURRIER_NOTARY_PROFILE:-courrier}
        xcrun notarytool history --keychain-profile "$profile" >/dev/null
        notarize=true
    fi
    [[ -d site/.git && $(git -C site branch --show-current) == main && -z $(git -C site status --porcelain) ]] ||
        fail "Le dépôt site doit être propre sur main."
    git -C site fetch origin main
    revision=$(git -C site rev-parse HEAD)
    [[ $revision == "$(git -C site rev-parse FETCH_HEAD)" ]] || fail "Synchronise site avec origin/main."
    swift package resolve
    signing=(--account courrier)
    previous="site/$downloads/appcast.xml"
    # generate_keys reuses the existing Keychain entry. Never create a replacement
    # when clients already trust the public key from a previous release.
    if [[ ! -f $previous ]]; then
        "$tools/generate_keys" "${signing[@]}"
    fi
    public_key=$("$tools/generate_keys" "${signing[@]}" -p) || fail "Restaure la clé Sparkle courrier dans le Trousseau."
    if [[ -f $previous ]]; then
        "$tools/sign_update" "${signing[@]}" --verify "$previous"
        last=$(xmllint --xpath 'string(//item/*[local-name()="version"])' "$previous")
        [[ $last =~ ^[0-9]+$ && $build -gt $last ]] || fail "La version doit dépasser celle déjà publiée."
    fi
    [[ ! -e site/$downloads/$name ]] || fail "DMG déjà publié."
fi

bundle_id=local.email.nosync.courrier
if $local_test; then
    mkdir "$work/www" "$work/initial"
    python3 Tests/update_server.py "$work/www" "$work/port" &
    server=$!
    for attempt in {1..100}; do
        [[ -s $work/port ]] && break
        kill -0 "$server" 2>/dev/null || fail "Serveur local indisponible."
        sleep 0.1
    done
    [[ -s $work/port ]] || fail "Délai dépassé au démarrage du serveur."
    base="http://127.0.0.1:$(cat "$work/port")"
    bundle_id="local.courrier.updatetest.$(uuidgen | tr '[:upper:]' '[:lower:]')"
    export COURRIER_TEST_ID="$bundle_id"
    COURRIER_PACKAGE_DIR="$work/initial" COURRIER_VERSION=1.0.0 COURRIER_BUILD=10000 \
        COURRIER_FEED="$base/appcast.xml" COURRIER_PUBLIC_KEY="$public_key" ./lancer.sh --package
else
    unset COURRIER_TEST_ID
fi

[[ $public_key =~ ^[A-Za-z0-9+/]{43}=$ ]] || fail "Clé publique Sparkle invalide."
COURRIER_PACKAGE_DIR="$work" COURRIER_VERSION="$version" COURRIER_BUILD="$build" \
    COURRIER_FEED="$base/appcast.xml" COURRIER_PUBLIC_KEY="$public_key" ./lancer.sh --package
app="$work/image/Courrier.app"
mv "$work/Courrier.app" "$app"
architectures=$(lipo -archs "$app/Contents/MacOS/Courrier")
[[ $architectures == *arm64* && $architectures == *x86_64* ]] || fail "Binaire universel requis."
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -volname Courrier -srcfolder "$work/image" -format UDZO "$dmg"
if $notarize; then
    codesign --timestamp --sign "$identity" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
signature=$("$tools/sign_update" "${signing[@]}" -p "$dmg")
"$tools/sign_update" "${signing[@]}" --verify "$dmg" "$signature"
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Courrier</title>
    <sparkle:bundleIdentifier>$bundle_id</sparkle:bundleIdentifier>
    <item>
      <title>Courrier $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure url="$base/$name" length="$(stat -f %z "$dmg")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
"$tools/sign_update" "${signing[@]}" "$feed"
"$tools/sign_update" "${signing[@]}" --verify "$feed"
xmllint --noout "$feed"

if $local_test; then
    mv "$dmg" "$feed" "$work/www/"
    mkdir -p "$HOME/Applications"
    folder=$(mktemp -d "$HOME/Applications/Courrier-Test.XXXXXX")
    installed="$folder/Courrier.app"
    mv "$work/initial/Courrier.app" "$installed"
    echo "Copie isolée : $installed"
    echo "Sur l’écran d’accueil, clique sur Update en haut à droite. Inutile de connecter Gmail."
    echo "Garde ce terminal ouvert jusqu’à la relance. Ctrl+C arrête le serveur."
    open -n "$installed"
    while ! [[ $(plutil -extract CFBundleVersion raw -o - "$installed/Contents/Info.plist" 2>/dev/null || true) == "$build" ]]; do
        kill -0 "$server" 2>/dev/null || fail "Serveur local arrêté."
        sleep 1
    done
    codesign --verify --deep --strict "$installed"
    echo "Courrier $version installé et signature vérifiée. Vérifie la relance dans À propos de Courrier."
    echo "Après avoir quitté la copie de test, tu peux supprimer $folder"
    exit 0
fi

if $dry; then
    output=$(mktemp -d "$PWD/.build/rehearsal.XXXXXX")
    mv "$dmg" "$feed" "$output/"
    echo "Test local sans publication ni notarisation : $output"
    exit 0
fi

[[ $(git -C site rev-parse HEAD) == "$revision" && -z $(git -C site status --porcelain) ]] ||
    fail "Le dépôt site a changé pendant la compilation."
cp "$dmg" "site/$downloads/Courrier.dmg"
cp "$dmg" "$feed" "site/$downloads/"
git -C site add -- "$downloads/Courrier.dmg" "$downloads/$name" "$downloads/appcast.xml"
git -C site commit -m "Release Courrier $version" -- "$downloads/Courrier.dmg" "$downloads/$name" "$downloads/appcast.xml"
git -C site push origin HEAD:main
for attempt in {1..30}; do
    if curl -fsS --max-time 15 "$base/appcast.xml" -o "$work/live.xml" && cmp -s "$feed" "$work/live.xml"; then
        for file in "$name" Courrier.dmg; do
            curl -fsS --max-time 120 "$base/$file" -o "$work/live.dmg"
            cmp "$dmg" "$work/live.dmg"
        done
        echo "Courrier $version publié et vérifié."
        exit 0
    fi
    sleep 10
done
fail "Push effectué, déploiement non confirmé. Vérifie Vercel avant toute nouvelle publication."
