# CommonFind

CommonFind is a local macOS launcher. Search applications, folders, filenames, words inside files and optional clipboard text in one list. The index is built directly from the filesystem without Spotlight.

<p>
  <img src="docs/launcher.png" width="49%" alt="CommonFind launcher with sample recent files">
  <img src="docs/content-search.png" width="49%" alt="Search results showing matching excerpts from sample documents">
</p>

## Download

[Download CommonFind v0.5.1 for macOS](https://github.com/ahmedfathy21/CommonFind/releases/download/v0.5.1/CommonFind-0.5.1-macOS-universal.zip) · [Release notes and checksum](https://github.com/ahmedfathy21/CommonFind/releases/latest) · [Report an issue](https://github.com/ahmedfathy21/CommonFind/issues/new)

Requires macOS 14 or later. The universal app includes Apple silicon and Intel builds. This release is ad hoc signed and has not been notarized by Apple. macOS may block the downloaded app. You can also build it locally from the source below.

1. If upgrading, quit CommonFind from the menu bar. Unzip the download and move CommonFind.app to Applications, replacing the previous version.
2. Launch CommonFind and press **Control–Option–Space**. Look for the circled magnifying glass in the menu bar.
3. Click **Add folder** to include your own files. Use **⌘Y** to preview a selected file.

**Upgrading from an earlier release?** Content search starts automatically for previously added folders. Use the sliders menu to turn off **Search file contents** or remove a folder. Spoken-word search is optional and starts off.

## Build and run

Use macOS 14 or later with Swift 5.9 or newer and a macOS SDK. Install Apple's Command Line Tools with `xcode-select --install` if needed.

```sh
git clone https://github.com/ahmedfathy21/CommonFind.git
cd CommonFind
swift run SearchCoreTests
./scripts/build-app.sh
open dist/CommonFind.app
```

The script builds for your Mac and signs the bundle locally. You can copy it to Applications. The bundle is not notarized for public distribution.

## Background mode and login

CommonFind starts quietly with a magnifying glass in a circle in the menu bar. It has no Dock icon. Click the icon and choose **Search CommonFind** or use the global shortcut. Closing the search window leaves the index and keyboard shortcut running. Choose **Quit CommonFind** to stop them for this session.

To start automatically, copy the app to a permanent location such as `~/Applications` first. Quit any development copy, launch the installed app and select **Settings → Launch CommonFind at login** from the menu bar. Approve the login item in System Settings if prompted. Uncheck the toggle to disable startup. The setting uses macOS Service Management for the current account. The optional install command `open -g ~/Applications/CommonFind.app --args --enable-login` enables it when the app is stopped. Normal launches respect the system setting.

## Bring up search from anywhere

Press **Control–Option–Space** (⌃⌥Space) while CommonFind is running to bring the search window forward and start a fresh query. Open **Settings** from the menu bar icon to choose modifiers and a key, then click **Apply**. Letter and number labels use US keyboard positions. If registration fails, your previous binding stays active. Avoid shortcuts used for everyday editing in other apps.

To use ⌘Space, first free that combination in macOS keyboard shortcut settings, then select ⌘ and Space in CommonFind. CommonFind leaves system preferences alone. Use **Disable** to release the shortcut. Quitting the app stops both the shortcut and indexing.

## Live updates

CommonFind watches the Applications folders and added folders with macOS FSEvents. It batches changes, rescans each affected search root in the background and updates active results. The previous index stays available during scans. Large folders can take longer. Content changes trigger a rescan. CommonFind reuses extracted text for files with unchanged size and modification time. If a watcher fails to start, the app checks every 30 seconds. If you move an added root itself, add its new path.

## Search inside files

Choose **Add folder** on the home screen. Content search is enabled by default for folders you choose, including previously added folders. Search while indexing or wait for the “with text” counter to settle. A **Contents** result shows an excerpt. All query words must match within the text, in any order, and can be word prefixes. Filename matching still supports typos. The home screen shows up to 12 recently modified files. Click **View all** to browse everything.

| Local source | Searchable information |
| --- | --- |
| Documents | Text, Markdown, RTF, CSV, HTML, JSON, common code files, PDF, DOCX, XLSX, PPTX, ODT, ODS and ODP |
| Mail, chat and contacts | Local EML and EMLX messages, basic MBOX text, exported chat logs, VCF, CSV and calendar files. Common text MIME parts support base64 and quoted-printable. No direct access to accounts or app databases. |
| Pictures and scans | On-device text recognition in common images and the first five PDF pages when they lack text |
| Audio and video | Readable media tags and matching .srt, .vtt or .txt files beside the recording with the same base name. MOV, MP4 and M4V also sample three frames for visible text. |
| Speech | Optional on-device recognition in the current system language. Open the sliders menu and enable spoken-word search. Requires the packaged app, macOS permission and a supported on-device recognizer. No microphone input or server fallback. Long recordings or unsupported formats may have partial or missing transcripts. |

Use the sliders menu to switch off **Search file contents** and clear the in-memory content index. Extracted text can contain sensitive data and appears in result excerpts. CommonFind builds a temporary SQLite FTS5 index at launch. It indexes up to 256 KiB of text per file and about 64 MiB of extracted text in total. Documents and images over 64 MiB are skipped, PDF reading stops at 150 pages, and Office XML extraction stops at 1 MiB. Some encoded messages, attachments and password-protected documents are not searchable. Files remain discoverable by name.

## Fuzzy search and previews

Try `reprot` for Report.pdf, `qbr` for Quarterly Budget Review, or `cafe reprot` for a report in a Café folder. Exact names and prefixes rank first. Two or more leading initials match names, so `VS`, `VS Code`, and `VSCode` all find Visual Studio Code. Word boundaries include spaces, punctuation and lowercase-to-uppercase transitions. File extensions are excluded from initials. Terms of 3–48 characters can also match nearby letters in order. Starting at four characters, a term can have a missing, extra, substituted or transposed letter at a word prefix. Clipboard text, parent paths and terms containing a slash use literal matching.

Press **⌘Y**, click the preview button beside the search field, or right-click a result and choose **Preview**. Use ↑ and ↓ to change the preview while the search field has focus. Files use macOS Quick Look, so available formats depend on the installed preview providers. Folders and apps show an icon and path. The clipboard row shows its text when enabled. Press Escape to hide the pane. The pane starts closed each time you open the search window.

## First search

The first result is selected automatically. Use ↑ and ↓ while typing to move the highlight. If you press Return before a search finishes, CommonFind waits for that query’s results. Editing the query cancels the pending action.

1. CommonFind scans /Applications and /System/Applications on launch. Choose **Add folder…** to include a project or your Downloads folder. Start with a small folder while trying the app.
2. Type a query anywhere in the search field. For example, `cafe report` finds a file called Report.pdf inside a folder named Café. Exact names come first, followed by prefixes, initials, substrings, and path matches. Results are capped at 200 while searching.
3. Double-click a folder to browse it. Typing searches across all indexed locations again. Clear the field to return to browsing. Right-click a result to copy its path or reveal it in Finder.
4. Open the sliders menu beside the search box, select the folder and choose **Remove from search**. This leaves files untouched. A folder inside another indexed location stays searchable through that parent.

| Shortcut | Action |
| --- | --- |
| ⌃⌥Space | Show or dismiss the focused launcher (default) |
| ⌘, | Configure the shortcut |
| ⌘F | Focus search |
| ⌘O | Add a folder |
| ↑ / ↓ | Move selection while searching |
| Return / keypad Enter | Open the highlighted app or file and dismiss the launcher, browse a folder or copy clipboard text |
| ⌘Return | Reveal the highlighted item in Finder |
| ⌘Y | Toggle the preview pane |
| Escape | Hide preview, then clear search, then close the window |
| ⌘R | Force a full rebuild |

## Privacy and limitations

The app saves selected folder paths and the shortcut choice in local preferences. The index lives in memory. It skips hidden items and package interiors and does not parse design layers. Large trees can take time and memory. Access depends on macOS permissions.

Clipboard text is off at launch. When enabled with an active query, the app reads current text and checks for changes once a second. Matching text may appear on screen, including sensitive material. Turn it off before copying secrets. There is no clipboard history, network service or telemetry.

See [the plan](PLAN.md) and [contribution guide](CONTRIBUTING.md). Licensed under [MIT](LICENSE).
