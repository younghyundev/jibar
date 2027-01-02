# Jibar

[한국어](README.md)

![A pink dinosaur inside a magnifying glass and the Jibar logo on a light purple background](assets/hero.png)

Jibar is a macOS app that lets you open a search bar with a keyboard shortcut, find Jira tickets, and open them from any app. You can view notifications and your work from the menu bar, and read tickets, change their details, and write comments. When matching the system, the interface uses whichever of Korean or English comes first in the macOS language list.

On the [landing page](https://jibar.younghyun.dev/en/), you can scroll through a demo of the app and try the search bar with fictional tickets.

Unofficial app. Not affiliated with Atlassian.

## Screenshots

The main window shows notifications on the left, the ticket body in the center, and details on the right.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/en/main-dark.png"><img src="assets/en/main-light.png" alt="Main window showing notifications, a ticket, and its details" width="820"></picture>

Comments and replies appear in bubbles, with your own comments in blue.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/en/comments-dark.png"><img src="assets/en/comments-light.png" alt="Comments and replies in bubbles" width="620"></picture>

Hover over a linked ticket to preview it. Click a name or photo in a comment to open a teammate’s profile.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/en/profile-dark.png"><img src="assets/en/profile-light.png" alt="Main window showing a linked ticket preview card and a teammate’s profile on the right" width="820"></picture>

The menu bar window groups unread notifications into cards by ticket and has Notifications and My Work tabs.

<picture><source media="(prefers-color-scheme: dark)" srcset="assets/en/menu-dark.png"><img src="assets/en/menu-light.png" alt="Menu bar window with notification cards grouped by ticket and two tabs" width="406"></picture>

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

Starting with version 0.1.2, the app checks for new versions at launch and every six hours, then downloads them in the background. Click **Restart** in the notice above the list to install the update. Quitting also installs it when **Update automatically** is on. You can turn off **Update automatically** in the General tab of settings (`⌘,`). To check immediately, choose Jibar > **Check for Updates…** from the menu. The result appears in a small window. If an update is ready, the window shows what changed and lets you click **Restart** to install it. When automatic updates are off, you must click **Restart**. Apps built with `scripts/build-app.sh` do not update automatically.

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

The landing page source is in `site/`. Run `pnpm install` and `pnpm dev` in that folder, then open http://localhost:5180/ to view it. When `site/` changes on `main`, GitHub Actions deploys it to GitHub Pages.

## Distribution package

```sh
scripts/package.sh <version>
```

This creates `dist/release/Jibar-<version>.zip` and prints a checksum. It signs the package ad hoc instead of using a development certificate. Upload the zip to the GitHub release `v<version>` and update the version and sha256 in the tap's `Casks/jibar.rb`.

## Sign in

Enter your Jira site, account email, and regular API token on the sign-in screen. For the Jira site, enter only the company name from `companyname.atlassian.net`. The `.atlassian.net` suffix is fixed after the field. If you paste a full address or ticket link, only the company name remains. Only addresses ending in `atlassian.net` can be used. Click **Create a Token** next to the API token field to see the steps and the **Open Atlassian** button. Choose an expiration date when creating the token; tokens with scopes cannot be used. After your sign-in is verified, the token is stored in this Mac's keychain.

You may see a prompt to allow keychain access when you first open the app. Allow access to read saved sign-in information. The site and email are stored in the app's settings. You can enter your sign-in information again in the app's settings.

## Usage

### Search bar

Press `⌃⌘J` to open the search bar at the top center of the screen, even while using another app. Use the arrow keys to select a ticket and press Return to open it in the app window. Press esc to clear the text, then press it again to close the search bar. To change the shortcut, press the shortcut button in settings and then press the keys you want to use. You can also remove the shortcut or restore the default. You cannot choose keys used for typing, keys likely to conflict with other apps (such as ⌘C), or keys used by macOS.

When the search bar is empty, it shows recently viewed tickets. Ticket numbers and titles are stored in the app's settings on this Mac and remain after you restart the app. They do not appear when you sign in with another account.

When you open the search bar, up to three tickets you are working on appear at the top. Without choosing a folder, you see tickets assigned to you with an in-progress status in Jira under **My tickets in progress**. If you choose a folder containing Git repositories in the Search Bar tab in settings, tickets from **Branches in progress** appear instead. If none are found, **My tickets in progress** appears. The app looks for ticket numbers in branch names such as `feature/ABC-123-login`, then in commit messages made on this Mac on that branch in the last 30 days if the name has none. When searching commit messages, it ignores merges and pulls and uses project keys from the Jira site you are signed in to. The app reads repositories up to three levels below the selected folder and their worktrees, showing currently checked-out branches used in the last 30 days, most recently used first. It only reads files and sends neither branch names nor commit messages, asking Jira only for the ticket numbers it finds. The search bar shows up to eight current and recently viewed tickets combined.

### Menu bar window

Click the dinosaur in the menu bar to view unread notifications grouped into cards by ticket. Click the ticket title at the top of a card to open the ticket in the app window and mark all notifications on the card as read. Click a notification line to mark only that notification as read. You can also click **Open Jibar** to open the app window. Closing the window leaves the app in the menu bar. To quit, choose **Quit Jibar** from the ⋯ menu.

### Notifications and My Work

The left sidebar and menu bar window have Notifications and My Work tabs. Notifications are grouped into cards by ticket. My Work shows up to 100 of the most recently updated, unfinished tickets assigned to you, grouped into cards by parent. Each card header shows the parent title, number, and status, even when the parent is not assigned to you. Click the header to open the parent. Tickets without a parent are grouped in the **No parent** card. Within each card, tickets are grouped by status, with the status name shown as a colored tag alongside the count in each group header. If a ticket has a due date, its row also shows the days remaining or overdue. Use the **By parent** menu above the list to switch to **By status**. The main window and the menu bar window share the same selection. Select an item to open it in the app window. When you have no unread notifications but have tickets in progress, the menu bar window shows a button with the count. Click it to open My Work.

When someone else changes a ticket, the notification list on the left and the menu bar window show each change on its own line. A notification shows up to three changes, such as **Due date Dec 24 → Dec 31** or **Status In Progress → In Review**, followed by a count like **and 2 more** if there are more. For long text such as the Description, it only says **Description edited**; for a title change, it shows only the new title.

The titles and names of read notifications appear dimmed, while their times and numbers remain unchanged. The Dock icon also shows the number of unread notifications.

In the Notifications tab or menu bar window, click **Mark All as Read** and confirm to mark notifications received up to that point as read in Jira too. In the main window, the refresh button next to the Notifications and My Work tabs reloads both the list and the open ticket, and `⌘R` does the same. In the menu bar window, it reloads only the list. While searching, `⌘R` also runs the search again.

If a search, ticket, or list fails to load, a message in the center explains what went wrong and what to do, and you can click **Try Again**. When a ticket fails to open, you can also choose **Open in Browser**; the assignee and label pickers also have **Try Again**.

### Tickets and descriptions

Select a notification in the main window to open its ticket and comments. You can open the ticket in a browser or mark the notification as read from its context menu. Enter a comment and click **Send**. The text moves up from the input field into its comment bubble. The comment field is translucent, so the description and comments show through as they pass behind it; it becomes opaque when Reduce Transparency is enabled in macOS. If a message says the app could not confirm whether the comment was saved, refresh to check before sending it again.

If the ticket has a parent, its title, number, and status appear above the ticket title, with a line connecting the titles. Click it to open the parent. **Child Items** appear separately below the ticket title and above linked tickets. The header shows completed and total counts and a progress bar. Up to six child items are shown. With seven or more, five appear with a button showing the remaining count, such as **Show 2 More**. Completed items appear last. When an epic has 100 or more child items, only the first 100 created are shown and the completed count does not appear. Linked tickets are grouped by relationship. They show the title and status, and the ticket number when the window is wide enough. Each row in both lists shows the assignee's photo and name, or **Unassigned** if there is no assignee. In a narrow window, only the photo appears; hover over it to see the name. Assignees may appear shortly after the list. Up to six linked tickets are shown. With seven or more, five appear with a button showing the remaining count, such as **Show 2 More**. Completed tickets appear last within each group. Click an item to open it. You cannot create new tickets here.

Click + next to **Linked Tickets** below the ticket title to open a small window. The heading and + appear even when there are no linked tickets. The relationship button on the left starts with **relates to** selected; click it to choose a blocking, waiting, duplicate, clone, cause and effect, or site-defined relationship, each shown with a different colored icon. The search field on the right shows recently viewed tickets when empty; search by number or title and click a ticket, or select it with the arrow keys and Return, to link it immediately. Tickets already linked with that relationship appear dimmed and marked **Already linked**; press Esc to close the window. Hover over a linked ticket row and click the × outside its right edge, then confirm to unlink it without deleting the ticket. To change a relationship, unlink the ticket and link it again. The + and × do not appear if you do not have permission to link tickets.

Hover briefly over a ticket link in the body or comments, a parent, a child item, or a linked ticket to show a card. The card shows the parent, title, status, number, assignee, days remaining until the due date, and the beginning of the body. Missing fields do not appear, and **Unassigned** appears if there is no assignee. Move the pointer onto the card and use the buttons at the top right to open the ticket or copy its link. Cards do not appear for tickets you do not have permission to view or tickets on another site. If a link in the body or comments points to the ticket you are viewing, a small **You’re viewing this ticket** indicator appears instead of a card. Click it to move to the title and highlight it briefly. A link to a comment on this ticket shows **Comment on this ticket**; click it to move to and highlight the comment. Hover briefly over a link in the body or comments that opens in a browser to give the link a pale blue background and show its destination address in small text. The site name appears in bold within the address. The address does not appear for attachment links, and the app does not access the page.

If you have permission to change the title, hover over it in the ticket body to show a pencil button. Click it to edit the title in place, then press Return to save or esc to cancel. Titles can be up to 255 characters. If someone else changes the title in the meantime, the app does not save your change and notifies you.

You cannot edit the ticket body in the app. Click **Edit description on the web** below it to open a browser.

The app reads the original Jira document and displays the ticket body similarly to the web view. If it contains elements the app cannot render, the app displays the HTML provided by Jira. It does not display profile pictures in mentions or titles of external links. Images from other sites are shown as links instead of being loaded. The ticket body is split into boxes by top-level headings; smaller headings stay inside those boxes. The body in Jira remains unchanged.

### Details and teammate profiles

In the ticket details on the right, you can change the status, assignee, reporter, priority, start date, due date, components, fix versions, and labels. Values shown as gray buttons can be changed. If there is no value yet, click a button such as **Add**, **Add date**, or **Set assignee**. Click the version name in a fix version card to change it. Click its progress to see the tickets in that version grouped by status in the right panel. For an unreleased version with a release date, the card shows the days remaining or overdue; released versions show **Released**. Selections are saved to Jira immediately. Click the start date or due date to open the app’s calendar. Choose **Today**, **Tomorrow**, **Next Monday**, or a date on the calendar to save it immediately, or click **Clear** to remove it. Dots mark dates when your other unfinished assigned tickets are due, and the tickets due on the selected date or the date under the pointer appear below the calendar. You cannot change fields without permission. Details show days remaining until the due date and a progress bar from the start date to the due date. Completed tickets do not show days remaining. In a narrow window, use the details button in the toolbar to switch between the ticket body and details. Status transitions that require additional input must be completed in a browser.

Click **History** at the bottom of the details on the right to see who changed what and when in the same panel, grouped by date with the newest first. It shows up to the most recent 100 changes. For long text such as the description, it only says that the text changed; for titles, it shows both the old and new title. Press esc or click × to close it.

Hover briefly over a name or profile picture in a comment, or an @mention in the ticket body or a comment, to see a small card with the person’s photo and name. Click it to open the profile in place of the details on the right. In comments brought into Jira from Slack, an @name with a Jira profile link also appears like an @mention with a photo and name; click it to open the profile. Names without links appear as plain text. For an assignee or reporter in the details, choose **View Profile** from the context menu. The profile shows a large photo and name. **In This Ticket** shows whether the person is the assignee or reporter and their recent comments on the ticket. Up to three recent comments are shown; click a button showing the remaining count, such as **Show 2 More**, to expand the list. Click a comment to go to it in the ticket body. **Other Tickets** shows the person’s incomplete assigned tickets. At first, it shows only counts by status and the number overdue. Click it to expand the tickets in order of urgency. It shows up to 100 recently changed tickets that you have permission to view. Click a ticket to open it. Click the close button or press Esc to return to the previous view. The profile also closes when you open another ticket. In a narrow window, the profile appears in place of the ticket body. Click **View Profile on the Web** to open the profile in a browser.

Profile pictures appear next to names in notifications, comments, assignee and reporter fields, and people selection lists. If no picture is available, the first letter of the name appears. Pictures are fetched from public Atlassian and Gravatar URLs without an API token.

### Comments

Comments appear in bubbles, with your own comments in blue. Comments brought in from Slack keep their line breaks, and if one was sent with an app such as Claude, the app name appears next to the author. Attachments appear as file names below the comment. Click a file to open it in Slack. When Jira provides the original Slack message URL, Slack appears after the comment time; click it to open the original message in your browser. It does not appear if Jira does not provide the URL, even for comments brought in from Slack. A date separator appears when the date changes. Replies appear indented below the original comment. Hover over a comment and click **Reply** next to the name to reply. If Jira does not accept it as a reply, it is posted as a new comment and the app notifies you. To mention someone in a comment, type @ followed by their name and select them from the list. An @name not selected from the list is plain text. A name inserted as a mention appears in the accent color in the text field. Editing the name turns it into plain text.

You can format comments as you type. Formatting appears immediately in the field and is posted as shown. At the start of a line, `- ` creates a bulleted list, `1. ` a numbered list, `> ` a quote, and `` ``` `` a code block. `**bold**`, `_italic_`, `~~strikethrough~~`, `` `code` ``, and `[text](https://address)` become formatted when you type the closing marker. In a list, use Tab and ⇧Tab to change the level, or press Return on an empty item to move it up a level, or to end the list at the top level. Press ⌘Z to undo an immediate conversion and keep the typed markers. Markers in pasted text do not change. Select text to show bold, italic, strikethrough, code, and link buttons above the field.

Paste an image into the comment field with ⌘V or drag in an image file; thumbnails appear below the text, and you can click × to remove one. You can add up to 10 images at a time, each up to 20MB, and send images without text or add them to replies and edits to your own comments. When you click **Send**, the images are uploaded as ticket attachments and appear below the comment text; HEIC photos are converted to JPEG. An image in a restricted comment may still be visible among the ticket's attachments to anyone who can view the ticket. If sending fails, the text and images remain in the field, and images already uploaded are not uploaded again when you retry. An image whose upload could not be confirmed is uploaded again, so the same file may be attached twice. Comments containing images cannot be edited in the app after posting; edit them on the web.

Hover over a comment to show the ⋯ button next to the name. The ⋯ menu on your own comments contains **Edit** and **Delete…**. You can edit formatted comments in the app. If a comment contains content that would be lost when edited in the app, such as tables, images, headings, or text colors, **Edit on the Web** appears. If the comment has changed elsewhere in the meantime, the app does not save it and notifies you. Deletion requires confirmation and cannot be undone.

### Search and navigation

Use the search field at the top left to search by ticket number or words in the title. Enter the full ticket key or just the number. Words must match from the beginning. You can also paste a ticket link. Press Return to go directly to the ticket.

Right-click a ticket in the list to use **Copy Link** or **Open in Browser**.

Use the back and forward buttons in the toolbar or `⌘[` and `⌘]` to navigate through previously viewed tickets.

### Text size and shortcuts

Use `⌘+`, `⌘-`, and `⌘0` to adjust the size of text and the ticket body. The size persists when you reopen the app. The window can be reduced to approximately 560 x 410. When Reduce Motion is enabled in macOS, the app does not show animations.

- `⌃⌘J`: Open the search bar
- `⇧⌘F`: Find a ticket
- `⌘F`: Find text in the ticket body and comments. If no ticket is open, focus the ticket search field
- `⌘G`, `⇧⌘G`: Find next or previous. Press esc to close
- `⇧⌘O`: Open in browser
- `⌥⌘I`: Show or hide details
- `⌘1`, `⌘2`: Open Notifications or My Work
- `⌘[`, `⌘]`: Go back and forward through previously viewed tickets
- `Tab`: Move between links and reply buttons in the body
- `⌘R`: Refresh the list and open ticket
- `⌘↩`: Send a comment
- `⌘B`, `⌘I`, `⌘K`, `⇧⌘S`, `⇧⌘M`: Bold, italic, link, strikethrough, and code in comments
- `⇧⌘7`, `⇧⌘8`, `⇧⌘9`: Numbered list, bulleted list, and quote in comments
- `⇧⌘C`: Copy the link to the open ticket. The link button in the toolbar does the same thing.

### Settings

Open settings with `⌘,` or the gear in the menu bar window. In the General tab, choose **Match System** (the default), **한국어** (Korean), or **English** under **Language**, then restart the app to apply the change. When matching the system, the app uses whichever of Korean or English comes first in the macOS language list. You can also change the app language in macOS System Settings. Ticket content, notification text sent by Jira, and status names are not translated. Settings has General, Appearance, Notifications, Search Bar, and Experimental tabs. In Appearance, you can change the text size and choose the theme: System, Light, or Dark. The default is System. You can also show unread notifications in the menu bar as a number or dot, or hide the indicator. The Dock icon still shows the unread count. In the Notifications tab, you can turn banners and sounds on or off, check macOS notification permissions, and send a test notification. You can also change your sign-in information. You can set the app to launch automatically when you sign in to your Mac. This is off by default. When launched automatically, the app appears only in the menu bar, without a window.

### Notification banners and refresh

Under **Show banners for** in the Notifications tab, you can individually turn notifications on or off for mentions, comments, assignments, status and content changes, emoji reactions, and other events. You can also turn off notifications for tickets you only watch. Mentions still produce notifications in that case. Notifications you turn off still appear in the list. If the app cannot read the notification inbox and shows recently updated tickets instead, it cannot determine notification types and does not filter them.

If you allow system notifications, you can receive new notifications as banners. Under **Banner style** in the Notifications tab, use the preview to choose Detailed, Brief, or Hide content. Detailed also shows what changed, while Brief omits both comment content and changes. Hide content only says there is a new notification. The default is Detailed. Under **Refresh every**, choose 1, 5, or 10 minutes. The default is 1 minute. When the window is visible, the open ticket also refreshes at this interval. New comments appear without changing your reading position. Banners arrive when the app refreshes. When you open the app or menu bar window, the list refreshes immediately if it was last read more than a minute ago. If notifications for the app are turned off in macOS, a message appears above the list. Click **Open Settings** to open System Settings.

Turn on **Reply and mark as read from banners** in the Experimental tab in settings to show **Reply** and **Mark as Read** for comment notifications, or **Mark as Read** for other notifications, when you hover over a new banner. The switch is off by default. This experimental feature has not been fully tested and may not work correctly. Replies are posted below the original comment and the notification is marked as read. If sending fails, you receive another notification and the text stays above the ticket’s comment field until the app quits. Click **Continue Writing** to put it in the field and send it again. Buttons are unavailable with Hide content or when recently updated tickets are shown because the notification inbox cannot be read.

## Tests and demo

```sh
swift test
"dist/Jibar.app/Contents/MacOS/JiraApp" --demo
```

Build the app before running the demo. If you start it with `swift run`, it exits because there is no app bundle. The demo displays the interface with fictional data and does not use the network or keychain.

## Limitations

- Official support for the notification inbox API is not guaranteed. If access is blocked, the app searches for and displays your recently updated tickets instead, so some notifications may be missing.
- Notifications do not include the changes, so the app looks for changes made by the same person at the same time in the Jira change history. If it cannot find them, it shows the original message from Jira.
- Only the 50 most recent comments are displayed.
- Only `atlassian.net` sites are supported.
- You cannot attach files other than images to comments. Existing images are visible.
- The names and pictures of people who reacted appear below comment bubbles. Jira does not tell API tokens which emoji was used, so the emoji itself does not appear. The app reads reactions through a feature Atlassian is testing, so they may not always appear. Click a reaction notification to open the comment it refers to. You cannot add emoji reactions with an API token. Click **React on the Web** in the comment’s ⋯ menu to open that comment in a browser.

## Source structure

- `Sources/JiraCore`: Jira communication, sign-in information, app state, and ticket body handling
- `Sources/JiraApp`: SwiftUI screens, menu bar, notifications, and demo data
- `Resources/en.lproj`: English strings
- `scripts/write-korean.py`: Creates the Korean strings file included in the app at build time
- `scripts/check-words.py`: Finds missing and unused English strings
- `scripts/build-app.sh`: Builds and signs the app bundle
- `scripts/package.sh`: Runs `scripts/check-words.py`, creates a distribution zip, and prints its checksum

## License

[MIT](LICENSE)
