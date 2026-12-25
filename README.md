# CommonFind

CommonFind is a local macOS launcher. Search applications, folders, filenames, words inside files and optional clipboard text in one list. The index is built directly from the filesystem without Spotlight.

<p>
  <img src="docs/launcher.png" width="49%" alt="CommonFind launcher with sample recent files">
  <img src="docs/content-search.png" width="49%" alt="Search results showing matching excerpts from sample documents">
</p>

## Download

[Download CommonFind v0.10.1 for macOS](https://github.com/ahmedfathy21/CommonFind/releases/download/v0.10.1/CommonFind-0.10.1-macOS-universal.zip) · [Release notes and checksum](https://github.com/ahmedfathy21/CommonFind/releases/latest) · [Report an issue](https://github.com/ahmedfathy21/CommonFind/issues/new)

Requires macOS 14 or later. The universal app includes Apple silicon and Intel builds. This release is ad hoc signed and has not been notarized by Apple. macOS may block the downloaded app. You can also build it locally from the source below.

1. If upgrading, quit CommonFind from the menu bar. Unzip the download and move CommonFind.app to Applications, replacing the previous version.
2. Launch CommonFind and press **Control–Option–Space**. Look for the circled magnifying glass in the menu bar.
3. Type **Documents** and press Return to open it in Finder, or click **Files** to browse your home folder. Use **⌘Y** to preview a selected file.

**New in 0.10.1** — Press Return or keypad Enter to open the selected folder directly in Finder. Double-clicking does the same. Use ⌥Return to browse inside CommonFind or ⌘Return to reveal the folder in its parent directory.

### Customize your background

CommonFind uses your Mac wallpaper when available and falls back to a dark gradient. Click the photo icon next to the settings gear and select **Choose background image…** to pin your own picture. CommonFind saves a local copy at `~/Library/Application Support/CommonFind/.appearance/background` so you can move the original. Choose **Use Mac wallpaper** to delete that copy and follow your desktop again.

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

CommonFind builds and saves a local catalog the first time you launch the packaged app. Later launches load it and ask macOS FSEvents for changes since each folder’s last saved checkpoint. CommonFind commits each batch and its checkpoint together. Unfinished extraction jobs resume after launch.

Ordinary edits, additions, deletions and renames update just the changed paths. Moving in a directory indexes its contents. Adding another search folder keeps the existing folders. A manual refresh (⌘R), lost event history, a replaced root or inaccessible folders can require a recovery scan. When a watcher cannot start, CommonFind checks the affected folder every 30 seconds for added folders or every 60 seconds for automatic Home search. If you move an added root itself, add its new location.

Test executables and unbundled development runs also default to memory so they do not alter the installed app’s index.

## Search inside files

Choose **Add folder** on the home screen. Content search is enabled by default for folders you choose, including previously added folders. Search while indexing or wait for the “with text” counter to settle. A **Contents** result shows an excerpt. All query words must match within the text, in any order, and can be word prefixes. Filename matching still supports typos. The home screen shows up to 12 recently modified files. Click **View all** to browse everything.

| Local source | Searchable information |
| --- | --- |
| Documents | Text, Markdown, RTF, CSV, HTML, JSON, common code files, PDF, DOCX, XLSX, PPTX, ODT, ODS and ODP |
| Mail, chat and contacts | Local EML and EMLX messages, basic MBOX text, exported chat logs, VCF, CSV and calendar files. Common text MIME parts support base64 and quoted-printable. No direct access to accounts or app databases. |
| Pictures and scans | On-device text recognition in common images and the first five PDF pages when they lack text |
| Audio and video | Readable media tags and matching .srt, .vtt or .txt files beside the recording with the same base name. MOV, MP4 and M4V also sample three frames for visible text. |
| Speech | Optional on-device recognition in the current system language. Open the sliders menu and enable spoken-word search. Requires the packaged app, macOS permission and a supported on-device recognizer. No microphone input or server fallback. Long recordings or unsupported formats may have partial or missing transcripts. |

Use the sliders menu to switch off **Search file contents** and clear indexed text while keeping filenames searchable. Extracted text can contain sensitive data and appears in result excerpts. CommonFind uses SQLite FTS5 for text search. It indexes up to 256 KiB of text per file and about 64 MiB of extracted text in total. Documents and images over 64 MiB are skipped, PDF reading stops at 150 pages, and Office XML extraction stops at 1 MiB. Some encoded messages, attachments and password-protected documents are not searchable. Files remain discoverable by name.

## Personalized ranking

CommonFind learns from indexed apps and files you successfully open through the launcher. Open one of several similar matches, then search again to see it move up. Exact names stay first. The app keeps content, path and fuzzy matches below literal name matches. Personalization only reorders matching items and leaves the home screen sorted by modification time.

Each successful open adds one to the item's score. Each contribution loses half its influence every 14 days. CommonFind saves the indexed path, a running score and the most recent open time in the existing local database. It does not save queries, individual launch logs or clipboard usage, and it does not monitor other apps. Editing a file at the same path keeps its score. Deleting, moving or removing it from the index drops that score.

Learning is on by default. In the sliders menu, uncheck **Learn from apps and files I open** to stop recording and using scores. Re-enable it to resume. Choose **Reset personalized ranking…** to erase scores without clearing your files or search index.

## Fuzzy search and previews

Try `reprot` for Report.pdf, `qbr` for Quarterly Budget Review, or `cafe reprot` for a report in a Café folder. Standard ranking prioritizes exact names and prefixes. Two or more leading initials match names, so `VS`, `VS Code`, and `VSCode` all find Visual Studio Code. Word boundaries include spaces, punctuation and lowercase-to-uppercase transitions. File extensions are excluded from initials. Terms of 3–48 characters can also match nearby letters in order. Starting at four characters, a term can have a missing, extra, substituted or transposed letter at a word prefix. Clipboard text, parent paths and terms containing a slash use literal matching.

Press **⌘Y**, click the preview button beside the search field, or right-click a result and choose **Preview**. Use ↑ and ↓ to change the preview while the search field has focus. Files use macOS Quick Look, so available formats depend on the installed preview providers. Folders and apps show an icon and path. The clipboard row shows its text when enabled. Press Escape to hide the pane. The pane starts closed each time you open the search window.

## First search

The first result is selected automatically. Use ↑ and ↓ while typing to move the highlight. If you press Return before a search finishes, CommonFind waits for that query’s results. Editing the query cancels the pending action.

1. CommonFind automatically searches apps and visible file and folder names under your home folder. Standard folders such as Documents, Downloads and Desktop are available while the background scan runs. Choose **Add folder** for other locations, including external drives, or to search inside supported files.
2. Type a query anywhere in the search field. For example, `cafe report` finds a file called Report.pdf inside a folder named Café. Standard ranking puts exact names first, followed by prefixes, initials, substrings, and path matches. Results are capped at 200 while searching.
3. Double-click a folder to open it in Finder. To browse inside CommonFind, press ⌥Return or right-click and choose **Browse in CommonFind**. Typing searches across all indexed locations again. Clear the field to return to browsing. Right-click a result to copy its path or reveal it in Finder.
4. Open the sliders menu beside the search box, select the folder and choose **Remove from search**. This leaves files untouched. Names covered by Home or another selected folder stay searchable. Turn off **Search names in Home** in the sliders menu to clear the automatic index.

| Shortcut | Action |
| --- | --- |
| ⌃⌥Space | Show or dismiss the focused launcher (default) |
| ⌘, | Configure the shortcut |
| ⌘F | Focus search |
| ⌘O | Add a folder |
| ↑ / ↓ | Move selection while searching |
| Return / keypad Enter | Open the selected folder in Finder, launch an app or file, or copy clipboard text |
| ⌥Return | Browse the selected folder inside CommonFind |
| ⌘Return | Reveal the highlighted item in Finder |
| ⌘Y | Toggle the preview pane |
| Escape | Hide preview, then clear search, then close the window |
| ⌘R | Rescan folders and reuse unchanged text |

## Privacy and limitations

Automatic Home search stores names, paths, metadata and usage locally in `~/Library/Application Support/CommonFind/.index/home-names-v1.sqlite`. It skips hidden items, package interiors, the top-level Library and directories named `node_modules`, `venv`, `DerivedData` and `Pods`. Only explicitly added folders enable content extraction. If macOS denies access, check Files and Folders in Privacy & Security and refresh with ⌘R.

The app saves selected folder paths and the shortcut choice in local preferences. The packaged app stores filenames, paths, metadata, event checkpoints, usage scores, last open times and enabled text extractions in `~/Library/Application Support/CommonFind/.index/catalog-v1.sqlite`. The directory and database are restricted to the current user. The app does not encrypt the database separately. Local backups may include it. Clipboard text is never stored in this index. Remove a folder through the sliders menu to drop its entries, except where another selected folder still covers them. To reset the entire cache, quit CommonFind and delete only its `.index` directory. A fresh scan runs on next launch. It skips hidden items and package interiors and does not parse design layers. Large trees can take time and memory. Access depends on macOS permissions.

Clipboard text is off at launch. When enabled with an active query, the app reads current text and checks for changes once a second. Matching text may appear on screen, including sensitive material. Turn it off before copying secrets. There is no clipboard history, network service or telemetry.

See [the plan](PLAN.md) and [contribution guide](CONTRIBUTING.md). Licensed under [MIT](LICENSE).
