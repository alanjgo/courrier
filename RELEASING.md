# Website updates

Website releases check for updates with [Sparkle](https://sparkle-project.org/). When a release is available, click the download icon marked **Update** next to Refresh or on the sign-in screen. Courrier downloads the signed update, installs it and relaunches. Finish sending any messages first. Older builds without Sparkle need one manual install. Local builds from `lancer.sh` and the command-line demo do not check for website releases.

## Try a complete update locally

Run `./release.sh --local-test` with Python 3 and an Apple Development certificate. Keep the terminal open. The script starts a server on 127.0.0.1, builds versions 1.0.0 and 1.0.1 with the same temporary Sparkle key and opens a separate copy of Courrier in `~/Applications/Courrier-Test.*/`. Each run uses its own bundle identifier and data directory. Only the signed feed and DMG are served. Nothing is pushed to the website.

On the welcome screen, click **Update** in the top right without signing in to Gmail. After the app relaunches, check **Courrier → About Courrier** for version 1.0.1. The terminal verifies the installed signature and stops the server. To cancel, press Control-C. Quit the test copy before removing the folder printed by the script. This test does not reproduce Gatekeeper checks on an app downloaded from the internet.

## Prepare a release

Run `./release.sh --dry-run 1.1.0` with an Apple Development certificate to rehearse packaging. It creates a universal DMG and verifies the signatures of the DMG and feed in a new `.build/rehearsal.*` directory. It uses a disposable key and an invalid feed host. Never distribute these files.

Without a Developer ID, the script signs the app with **Apple Development** and skips notarization. Set `COURRIER_SIGNING_IDENTITY` to the certificate fingerprint if several are available. macOS may block the first launch or a subsequent update. Test on a separate Mac before distributing widely.

If a **Developer ID Application** certificate is present, the script uses it and requires notarization. Configure it once with `xcrun notarytool store-credentials courrier`. Set `COURRIER_RELEASE_IDENTITY` to select a Developer ID fingerprint and `COURRIER_NOTARY_PROFILE` to use another notary profile. An invalid selection or a notarization failure stops the release.

Both modes sign the DMG and feed with Sparkle.
