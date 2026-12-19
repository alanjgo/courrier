# Contributing to Courrier

On macOS, start with `./demo.sh`. Courrier uses Swift Package Manager to fetch the pinned Sparkle framework. The package manifest requires Swift 5.10 or later. The local checks were developed using Swift 6.4.4 on Apple silicon.

## Make and test your changes

- Find the main views in `Sources/Courrier/CourrierApp.swift` and the account and folder logic in `Sources/Courrier/Mailbox.swift`.
- Use the mock Gmail responses in `Tests/PrototypeChecks.swift`. For caches and drafts, use a temporary directory as shown in `Tests/CacheDisplayChecks.swift`.
- Include a regression test with each bug fix. For visual changes, check both light and dark mode.

Run the checks and build the optimized app from a graphical macOS session.

```sh
./Tests/verifier.sh
swift build -c release --build-system native --product Courrier
```

The script builds a dedicated test executable that uses WebKit, SwiftUI, and Vision. You don't need a Google account. If the performance test fails, include your Mac model, Swift version, and measured result in your report.

## Submit a change

Review `git diff --cached` before submitting. Describe the problem, your solution, and the checks you ran. Use only sample data. Document the source and license of any new assets. Code contributions are submitted under the [MIT license](LICENSE).

To report a vulnerability, follow the [private reporting instructions](SECURITY.md).

## Build profiles and local configuration

Both profiles use the same Swift target. The launcher writes the storage identifier to both `Info.plist` files so the app and notification helper can share Keychain access. The demo, tests, and unregistered checkouts use the community profile.

The personal profile applies only to the directory whose physical path is recorded in `~/.config/courrier/project-path`. It preserves the preview build's identity. Only in that directory does the launcher bundle the OAuth client from `~/.config/courrier/credentials.json` or the file specified by `COURRIER_GOOGLE_CREDENTIALS`. It also loads the optional `feedback` and `google-sign-in.png` files from the same configuration directory.

Run `./lancer.sh --public` to use the community profile even in the registered directory.

**Do not distribute the personal build.** If you move the project, update the registered path before launching it again.

## Git hooks and local archives

Review the scripts in `.githooks` first. If you don't already use other hooks, run these commands in the repository to enable them.

```sh
git config --local core.hooksPath .githooks
git config --local courrier.archive true
```

The pre-commit hook checks staged files for common credential patterns. Review the files manually as well. With `courrier.archive` enabled, the post-commit and post-merge hooks rebuild `Courrier-MIT.zip` at the repository root from `HEAD` after commits and successful merges, including fast-forward pulls. The archive excludes uncommitted changes. None of the hooks publish anything.

To rebuild the archive manually after switching branches or checking out another revision, run

```sh
git archive --format=zip --prefix=Courrier-MIT/ -o Courrier-MIT.zip HEAD
```
