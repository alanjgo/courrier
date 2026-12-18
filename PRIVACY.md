# Data and privacy

## Data stored on your Mac

The community build uses the Keychain service `local.courrier.community` for your Google session and, if enabled, notifications. Courrier stores OAuth credentials and the refresh token in Keychain when macOS allows it. If access is denied, the session is temporary.

| Location | Contents |
| --- | --- |
| `~/Library/Caches/local.courrier.community/` | Per-account summaries, sync cursors, pagination data, and quotas |
| `~/Library/Application Support/local.courrier.community/Drafts/` | Per-account drafts, including quoted text and attachments |
| `~/Library/Application Support/local.courrier.community/notification-checkpoint.json` | Latest notification checkpoint |

Courrier does not apply its own encryption to these files. It stores settings, including any public Logo.dev API key, in macOS preferences.

## Network access and notifications

Website releases use Sparkle to check `courrier.alanjego.com/telecharger/appcast.xml` periodically. The server sees the network address and update request, including the app version. Update checks do not send email, Gmail credentials or a system profile. Clicking **Update** downloads the signed release from the same host. Local development builds and the command-line demo skip these checks.

- **Google** receives authorization requests, profile requests, and Gmail API calls. Courrier requests OpenID access, access to your Google profile, and permission to read, send, and modify messages. Opening a conversation may mark it as read.
- **HTML messages** appear in WebKit with sender scripts disabled. Remote images load automatically over HTTPS. Image hosts can see your IP address and when you open the message.
- **Company logos** are optional. If you enable them, Logo.dev receives eligible sender or recipient domains. To turn off logos, clear the key in **Settings → Logos** and click **Disable**.
- **Notifications** are optional. When enabled, the background helper checks Gmail every 30 minutes, even after you quit Courrier. Banners may show the sender and subject.
- **Feedback** is disabled by default. If a build enables the feedback form, it shows the recipient before you send feedback from your Gmail account.

## Revoke access and delete local data

Turn off notifications and logos in Settings, sign out of Courrier, then revoke access in your [Google Account connections](https://myaccount.google.com/connections). Signing out leaves drafts and caches on your Mac.

To delete the data listed above, quit Courrier and back up any drafts you want to keep. In **Finder → Go → Go to Folder**, open each parent directory and move the corresponding `local.courrier.community` folder to the Trash.

**Deleting both folders removes local data for every account in this build, including demo drafts.** Your messages remain in Gmail.
