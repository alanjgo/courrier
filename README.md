# Courrier

Courrier is a Gmail client for macOS 14 and later, built with Swift and SwiftUI. Read, search, archive, send and draft your emails. 
This client is fully open-source.

See more on the [Website](https://courrier.alanjego.com) 

## Why Courrier
It is easier than ever to create your own software and use it only yourself. Email client is one such exemple, Courrier is built on the frustration of using only 20% of Gmail features.

It still requires a lot of back and forth to start from scratch. The goal is to let you focus on the best part, **customize your email app**.
The mandatory pieces are already here, you can build on top of Courrier.

A few examples : 
- change the typography and colors to create a custom theme
- build you own keyboard shortcuts to go even faster
- create a new display mode to see your emails

## Features
With Courrier, you can: 
- connect your gmail account
- read all your emails
- modify their status (unread / read / archive). It is synced with Gmail account.
- write, reply and forward emails
- search among your emails
- select your layout (compact or sidepeak)
- visualize the company with the logo of the domain
- get macOS notifications for each email


[MIT license](LICENSE) · [Contributing](CONTRIBUTING.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

## Try the demo

Install Xcode or Apple's Command Line Tools with the macOS SDK and Swift 5.10 or later. From the project root, run

```sh
./demo.sh
```

The demo opens a sample inbox. You don't need a Gmail account, an API key, or an Apple signing certificate. The demo ignores saved sessions and disables sign-in, remote logos, and background notifications.

## Use Gmail

By default, Courrier uses the identifier `local.courrier.community`. Builds with the same identifier share accounts and drafts, so review the code before running a modified copy.

### Build and launch the app

Courrier and its notification helper require an **Apple Development** certificate. To create one, sign in with your Apple Account in **Xcode → Settings → Accounts → Manage Certificates…**. A free personal team is enough for local use.

From the project root, run

```sh
./lancer.sh
```

If you have multiple signing certificates, run `security find-identity -v -p codesigning` to list their fingerprints. Replace `FINGERPRINT` with the one you want to use.

```sh
COURRIER_SIGNING_IDENTITY=FINGERPRINT ./lancer.sh
```

Check the app's identity before granting Keychain access. Courrier may restore a saved session at launch.

Run `./lancer.sh --verify` to check the build and signature without opening or replacing the app.

### Set up a personal OAuth client

1. Open [Google's personal OAuth setup](https://console.cloud.google.com/auth/overview/personal) with the Gmail account you want to use. Create a **Desktop app** client. See [Google's setup guide](https://support.google.com/cloud/answer/15544987) for details.
2. Enable the [Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com) in the same Google Cloud project.
3. Download the OAuth client JSON file and keep it outside the repository.
4. In Courrier, click **Connect your Gmail account**, select the JSON file, and grant access in your browser. Return to Courrier to open your inbox.

The first time you sign in, Courrier requests access to your Google profile and permission to read, send, and modify email. The JSON file stays outside the app bundle. See [Privacy](PRIVACY.md) for details on local storage, remote images, and revoking access.

## Read and organize email

To preview an attachment with Quick Look, click its name below the message. Try **Bread recipe** in the demo.

Courrier marks a conversation as read in Gmail once its messages load. Hover over a conversation to mark it as read or unread. In **Inbox** and **Unread**, you can also archive conversations directly from the list. The same actions are available from the context menu and the reading pane. Find archived conversations under **Archive** in the sidebar.

If you're already signed in and see **Allow changes** in the account menu, select it and grant the requested permission in Google.

### Sync and Gmail quotas

Each refresh fetches conversations that have changed since the folder last synced. If the sync cursor has expired, Courrier reloads the first page.

Courrier tracks Gmail API calls, including individual reads in each batch, over a rolling 60-second window. It shares a local budget of 6,000 units across requests and reserves 600 units for reading. The budget and any retry delays imposed by Gmail persist across restarts. See [Gmail API quotas](https://developers.google.com/workspace/gmail/api/guides/quotas).

## Resume a draft

Courrier saves a local draft as soon as you enter a recipient, subject, or message, or add an attachment. You can close the compose window or quit the app. Open **Drafts** in the sidebar to resume a new message, reply, or forward.

Click the trash icon to delete a draft. Courrier removes the draft after a successful send and hides **Drafts** when the last draft is gone.

Drafts are stored separately for each account in `~/Library/Application Support/local.courrier.community/Drafts/`. They stay on your Mac after sign-out and don't sync with Gmail.

## Reply and forward

Write your reply at the bottom of a conversation. Hover over the sender's name to see their email address, then click the address to copy it. When available, a logo appears next to the sender's name.

Click **…** to add Cc or Bcc recipients or forward the message. Start typing a name or email address in either field to see suggestions. **Reply all** appears when a conversation has multiple participants. It includes visible recipients and excludes your own address and hidden recipients. Try **Photos from the coast** in the demo.

You can also click **Forward** at the top right of a conversation. To forward a specific message, open its context menu. Courrier copies the subject. Changing it starts a separate Gmail conversation. The forwarded message is attached as an `.eml` file with its original attachments.

If sending is unavailable, click **Allow sending** in the reply area or forwarding window and grant the requested permission in Google. Courrier reuses your saved OAuth client.

## Get notifications after quitting Courrier

With Gmail connected, open **Settings → Notifications** from the account menu, turn on notifications, and approve the macOS prompt.

**Courrier Notifications** checks your inbox every **30 minutes**, even after you quit with ⌘Q. The first check establishes a baseline. Checks resume when you log in or wake your Mac.

Manage banners in **System Settings → Notifications → Courrier Notifications**. To stop the helper and remove its access to your account, turn off notifications in Courrier's settings.

## Show company logos

Open **Settings → Logos** from the account menu or press ⌘, and select **Logos**. Setup instructions appear below the API key field.

1. Create a key for Courrier under [API keys on Logo.dev](https://www.logo.dev/dashboard/api-keys). Leave **Allowed domains only** turned off for this key. See [Logo.dev's guide for native apps](https://www.logo.dev/docs/platform/api-keys#native-and-mobile-apps).
2. Paste the public key (`pk_…`) into Courrier and click **Save**.
3. To change the key, replace it and click **Save** again. To turn off logos, clear the field and click **Disable**.

Courrier uses the sender's domain for incoming messages. In **Sent**, a logo appears when all **To** recipients share a domain. Courrier skips common personal email providers and sends only the domain portion of the email address to Logo.dev. Logos are visual cues and do not verify a sender's identity.

## Run the checks

From a graphical macOS session, run

```sh
./Tests/verifier.sh
```

The checks launch the SwiftUI inbox in 20 fresh processes using sample data, verify all 50 subject lines with text recognition, and measure the 95th percentile of display time. They simulate Gmail requests and OAuth authorization and check batch costs, the read reserve, recovery after rate limiting, and sync requests.
