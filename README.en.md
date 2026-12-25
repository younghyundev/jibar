# Jibar

[한국어](README.md)

![The Jibar logo and a pink dinosaur standing on the search bar](assets/hero.png)

Jibar is a macOS app that lets you open a search bar with a keyboard shortcut, find Jira issues, and open them from any app. You can view notifications and your work from the menu bar, and read and write issues and comments. The app's interface is in Korean.

Unofficial app. Not affiliated with Atlassian.

## Screenshots

The main window shows notifications on the left, the issue body in the center, and details on the right.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/main-dark.png"><img src="assets/main-light.png" alt="Main window showing notifications, an issue, and its details" width="820"></picture>

Comments and replies appear in bubbles, with your own comments in blue.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/comments-dark.png"><img src="assets/comments-light.png" alt="Comments and replies in bubbles" width="620"></picture>

The menu bar window groups unread notifications into cards by ticket and has Notifications and My work tabs.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/menu-dark.png"><img src="assets/menu-light.png" alt="Menu bar window with notification cards grouped by ticket and two tabs" width="406"></picture>

## Installation

Jibar requires macOS 15 or later and supports Apple silicon and Intel Macs.

```sh
brew install --cask younghyundev/tap/jibar
```

The app is not notarized by Apple, so the cask removes the macOS quarantine flag during installation to allow the app to open. You can also update with the following command. You may see a prompt to allow keychain access again after updating.

```sh
brew upgrade --cask jibar
```

## Automatic updates

Starting with version 0.1.2, the app checks for new versions at launch and every six hours, then downloads them in the background. Click **Restart** (다시 시작) in the notice above the list or quit the app to install the update. You can turn off **Automatically update** (자동으로 업데이트) in the General (일반) tab of settings (`⌘,`). To check immediately, choose Jibar > **Check for updates…** (업데이트 확인…) from the menu. Apps built from source do not update automatically.

Update files come from releases in this GitHub repository. The app checks their SHA-256 values and code signatures. Because the app is not notarized, you may be asked to allow keychain access again after an update.

## Requirements

To build the app yourself, you need:

- macOS 15 or later
- Xcode 16 or later

## Build and run

Run these commands from the repository root:

```sh
scripts/build-app.sh
open "dist/Jibar.app"
```

The script builds and signs a release version of the app. It uses an available code signing certificate, or signs the app ad hoc if none is available.

## Distribution package

```sh
scripts/package.sh <version>
```

This creates `dist/release/Jibar-<version>.zip` and prints a checksum. It signs the package ad hoc instead of using a development certificate. Upload the zip to the GitHub release `v<version>` and update the version and sha256 in the tap's `Casks/jibar.rb`.

## Sign in

Enter your Jira site, account email, and regular API token on the sign-in screen. Click **Create** (만들기) next to the API token field to see the steps and the **Open Atlassian** (Atlassian 열기) button. Choose an expiration date when creating the token; tokens with scopes cannot be used. After your sign-in is verified, the token is stored in this Mac's keychain.

You may see a prompt to allow keychain access when you first open the app. Allow access to read saved sign-in information. The site and email are stored in the app's settings. You can enter your sign-in information again in the app's settings.

## Usage

Press `⌃⌘J` to open the search bar in the center of the screen, even while using another app. Use the arrow keys to select an issue and press Return to open it in the app window. Press esc to clear the text, then press it again to close the search bar. To change the shortcut, press the shortcut button in settings and then press the keys you want to use. You can also remove the shortcut or restore the default. You cannot choose keys used for typing, keys likely to conflict with other apps (such as ⌘C), or keys used by macOS.

When the search bar is empty, it shows recently viewed tickets. Ticket numbers and titles are stored in the app's settings on this Mac and remain after you restart the app. They do not appear when you sign in with another account.

When you open the search bar, up to three tickets you are working on appear at the top. Without choosing a folder, you see tickets assigned to you with an in-progress status in Jira under **My work in progress** (진행 중인 내 작업). If you choose a folder containing Git repositories in the Search bar (서치바) tab in settings, tickets from **Branches in progress** (작업 중인 브랜치) appear instead. If none are found, **My work in progress** (진행 중인 내 작업) appears. The app looks for ticket numbers in branch names such as `feature/ABC-123-login`, then in commit messages made on this Mac on that branch in the last 30 days if the name has none. It ignores merges and pulls and uses project keys from the Jira site you are signed in to. The app reads repositories up to three levels below the selected folder and their worktrees, showing branches committed to or switched to in the last 30 days, most recent first. It only reads files and sends neither branch names nor commit messages, asking Jira only for the ticket numbers it finds. The search bar shows up to eight current and recently viewed tickets combined.

Click the dinosaur in the menu bar to view unread notifications grouped into cards by ticket. Click the ticket title at the top of a card to open the ticket in the app window and mark all notifications on the card as read. Click a notification line to mark only that notification as read. You can also click **Open Jibar** (Jibar 열기) to open the app window. Closing the window leaves the app in the menu bar. To quit, choose **Quit Jibar** (Jibar 종료) from the ⋯ menu.

The left sidebar and menu bar window have Notifications (알림) and My work (내 작업) tabs. Notifications are grouped into cards by ticket. My work shows up to 100 of the most recently updated, unfinished issues assigned to you, grouped by status. Status cards also show days remaining or overdue. Select an item to open it in the app window.

Read notifications appear dimmed. The Dock icon also shows the number of unread notifications.

In the Notifications tab or menu bar window, click **Mark all as read** (모두 읽음) and confirm to mark notifications received up to that point as read in Jira too. The refresh button next to the Notifications and My work tabs reloads both the list and the open issue. `⌘R` does the same.

Select a notification in the main window to open its issue and comments. You can open the issue in a browser or mark the notification as read from its context menu. Enter a comment and click **Send** (보내기). If a message says the app could not confirm whether the comment was saved, refresh to check before sending it again.

Profile pictures appear next to names in notifications, comments, assignee and reporter fields, and people selection lists. If no picture is available, the first letter of the name appears. Pictures are fetched from public Atlassian and Gravatar URLs without an API token.

In the issue details on the right, you can change the status, assignee, reporter, priority, start date, due date, components, fix versions, and labels. Values shown as gray buttons can be changed. Use the + button to add or remove components, labels, and fix versions. Selections are saved to Jira immediately. Dates require you to click **Save** (저장). You cannot change fields without permission. Details show days remaining until the due date and a progress bar from the start date to the due date. Completed issues do not show days remaining. In a narrow window, use the details button in the toolbar to switch between the issue body and details. Status transitions that require additional input must be completed in a browser.

Comments appear in bubbles, with your own comments in blue. A date separator appears when the date changes. Replies appear indented below the original comment. Hover over a comment and click **Reply** (답글) next to the name to reply. If Jira does not accept it as a reply, it is posted as a new comment and the app notifies you. To mention someone in a comment, type @ followed by their name and select them from the list. An @name not selected from the list is plain text. A name inserted as a mention appears in the accent color in the text field. Editing the name turns it into plain text.

Hover over a comment to show the ⋯ button next to the name. The ⋯ menu on your own comments contains **Edit** (수정) and **Delete…** (삭제…). You can edit comments in the app if they contain only text, line breaks, links, and mentions. If a comment has formatting that would be lost when edited in the app, such as tables, images, or bold text, **Edit on web** (웹에서 수정) appears instead. If the comment has changed elsewhere in the meantime, the app does not save it and notifies you. Deletion requires confirmation and cannot be undone.

Use the search field at the top left to search by issue number or words in the title. Enter the full issue key or just the number. Words must match from the beginning. You can also paste an issue link. Press Return to go directly to the issue.

Right-click an issue in the list to use **Copy link** (링크 복사) or **Open in browser** (브라우저에서 열기).

Use the back and forward buttons in the toolbar or `⌘[` and `⌘]` to navigate through previously viewed issues.

You cannot edit the issue body in the app. Click **Edit body on web** (웹에서 본문 수정) below it to open a browser.

The app reads the original Jira document and displays the issue body similarly to the web view. If it contains elements the app cannot render, the app displays the HTML provided by Jira. It does not display profile pictures in mentions or titles of external links. Images from other sites are shown as links instead of being loaded. The issue body is displayed in separate boxes by heading. The body in Jira remains unchanged.

Use `⌘+`, `⌘-`, and `⌘0` to adjust the size of text and the issue body. The size persists when you reopen the app. The window can be reduced to approximately 560 x 410.

- `⌃⌘J`: Open the search bar
- `⇧⌘F`: Find an issue
- `⌘F`: Find text in the issue body and comments. If no issue is open, focus the issue search field
- `⌘G`, `⇧⌘G`: Find next or previous. Press esc to close
- `⇧⌘O`: Open in browser
- `⌥⌘I`: Show or hide details
- `⌘1`, `⌘2`: Open Notifications or My work
- `⌘[`, `⌘]`: Go back and forward through previously viewed issues
- `⌘R`: Refresh the list and open issue
- `⌘↩`: Send a comment
- `⇧⌘C`: Copy the link to the open ticket. The link button in the toolbar does the same thing.

Open settings with `⌘,` or the gear in the menu bar window. Settings has General (일반), Appearance (화면), Notifications (알림), and Search bar (서치바) tabs. In Appearance (화면), you can change the text size and choose the theme: System setting (시스템 설정), Light (라이트), or Dark (다크). The default is System setting (시스템 설정). You can also show unread notifications in the menu bar as a number or dot, or hide the indicator. The Dock icon still shows the unread count. In the Notifications (알림) tab, you can turn banners and sounds on or off, check macOS notification permissions, and send a test notification. You can also change your sign-in information. You can set the app to launch automatically when you sign in to your Mac. This is off by default. When launched automatically, the app appears only in the menu bar, without a window.

Under **Notifications to receive as banners** (배너로 받을 알림) in the Notifications tab, you can individually turn notifications on or off for mentions, comments, assignments, status and content changes, emoji reactions, and other events. You can also turn off notifications for issues you only watch. Mentions still produce notifications in that case. Notifications you turn off still appear in the list. If the app cannot read the notification inbox and shows recently updated issues instead, it cannot determine notification types and does not filter them.

If you allow system notifications, you can receive new notifications as banners. Under **Banner style** (배너 형식) in the Notifications (알림) tab, use the preview to choose Detailed (자세히), Brief (간단히), or Hide content (내용 숨김). Brief omits comment content, and Hide content only says there is a new notification. The default is Detailed. Under **Refresh interval** (새로고침 주기), choose 1, 5, or 10 minutes. The default is 1 minute. Banners arrive when the app refreshes. When you open the app or menu bar window, the list refreshes immediately if it was last read more than a minute ago. If notifications for the app are turned off in macOS, a message appears above the list. Click **Open settings** (설정 열기) to open System Settings.

## Tests and demo

```sh
swift test
"dist/Jibar.app/Contents/MacOS/JiraApp" --demo
```

Build the app before running the demo. If you start it with `swift run`, it exits because there is no app bundle. The demo displays the interface with fictional data and does not use the network or keychain.

## Limitations

- Official support for the notification inbox API is not guaranteed. If access is blocked, the app searches for and displays your recently updated issues instead, so some notifications may be missing.
- Only the 50 most recent comments are displayed.
- Only `atlassian.net` sites are supported.
- Image attachments are not yet supported.
- You cannot add emoji reactions with an API token, and existing reactions do not appear in the app. Click **Add emoji on web** (웹에서 이모지 달기) in the comment’s ⋯ menu to open that comment in a browser.

## Source structure

- `Sources/JiraCore`: Jira communication, sign-in information, app state, and issue body handling
- `Sources/JiraApp`: SwiftUI screens, menu bar, notifications, and demo data
- `scripts/build-app.sh`: Builds and signs the app bundle
- `scripts/package.sh`: Creates a distribution zip and prints its checksum

## License

[MIT](LICENSE)
