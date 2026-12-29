# Quick Search

[简体中文](QuickSearch.zh-CN.md)

Quick Search combines open windows, installed applications and local file names.
The default shortcut is **Meta+Shift+Space**; existing custom key bindings are
preserved. Clipboard history remains a separate mode and is never included in
combined results.

Search floats above the foreground application, including fullscreen windows.
It opens on that application's display when available, falling back to the main
display. Stage keeps the current group in place. The panel stays out of the Dock
and the window switcher.

Press the search shortcut again, press **Esc**, or click outside the card to
dismiss it. KWin returns keyboard focus to the application. Switching to a
different window dismisses search and leaves focus on the new window.

## Searching and opening

- **Ctrl+0 / Ctrl+1 / Ctrl+2 / Ctrl+3** select all results, apps, files or windows.
  Switching among these modes preserves the query. Entering or leaving clipboard
  mode clears it.
- Use **Up / Down** in the list or all four arrow keys in the grid. In the grid,
  modified arrows stay with the text field. New file results preserve the selected item.
- **Enter** opens a result. For files, **Ctrl+Enter**
  shows the item in its folder and **Alt+Enter** opens native properties.
- File actions keep the palette open on reported failure, with a recovery message.
  A successful file-manager dispatch acknowledges the request, not that a native
  dialog has finished opening. Dolphin or another `FileManager1` provider is
  needed for reveal and properties.

File queries match names and paths case-insensitively. Words can match different
parts of a path; quotes group a phrase. Examples:

| Query | Meaning |
| --- | --- |
| `report ext:pdf` | PDF files whose name or path contains “report” |
| `path:"Annual Reports" size:>=1MiB` | Files at least 1 MiB in matching paths |
| `modified:7d` | Modified within the last seven days |
| `modified:today` / `modified:2026-01-31` | Modified on a local calendar day |
| `type:folder` / `type:file` | Folders only / regular files only |
| `~/Documents/report` | Match an explicit path prefix |

Size suffixes use binary units. A single plain term of 3–40 characters can also
use KDE's subsequence matcher on the basename. Exact names and meaningful name
matches rank ahead of path-only and fuzzy matches. Recent documents and choices
in the current Shell session break close relevance ties.

## Search folders and troubleshooting

Open **Settings → Launcher → Quick Search** to enable standard XDG folders,
add up to 32 additional folders, remove them, or disable file search by turning
off standard folders and leaving the list empty. Apps and windows remain usable.
The standard set is Desktop, Documents, Downloads, Pictures, Music and Videos;
there is no fixed project-directory name. Adding `~/Projects` requires selecting
that folder in Settings.

A selected root can live outside HOME, on another disk, or be a symbolic link to
a directory. Its canonical target is opened as the search boundary. Within each
root the scanner skips hidden entries, dependency/build folders, temporary
files, symbolic links and nested mount points. Select a nested mounted directory
as an additional root if it should be searched. Selecting the entire filesystem
or the entire home directory is deliberately rejected.

Expand **Search scope and status** to inspect the latest index count, unavailable
roots and watch limitations. **Refresh** reads status without starting an index.
A missing/disconnected folder, access failure or unsupported kernel is reported;
check the listed path, reconnect the disk or adjust the folder choices. Linux
`openat2` support is required. The palette also distinguishes partial coverage,
disabled file search and an older platform service lacking search capabilities.

## Ownership and privacy

`FileSearch` owns a bounded, in-memory metadata catalogue on one worker event
loop. It reads names, paths, size and modification time; it does not index file
contents. Changes are grouped for 70 ms and update affected entries/subtrees.
Limits are 300,000 entries, 30,000 directories, depth 48, 12 pending requests and
64 results per request. Inotify overflow rebuilds the catalogue. When capacity
or watch limits are reached, a later query may rebuild it after 30 seconds.

The platform writes only folder preferences to
`$XDG_CONFIG_HOME/NextKde/search.json`; the catalogue and queries are not saved.
KDE's existing recent-document list is read for ranking, never modified by the
searcher. Up to 128 choices are kept only in Shell memory. Baloo is not required;
these folder preferences govern this separate metadata index.

QML uses the versioned [platform contract](../shared/contracts/platform.v1.md).
It neither walks the filesystem nor constructs shell commands. On reconnect,
capabilities are probed before file search resumes. Older daemons retain app and
window search and show an update hint for the file provider.

## Validation

Run in the dedicated VM or CI as required by the
[development guide](Development.md). Relevant tests are
`kos-platform.file-search`, `kos-platform.file-search-protocol`,
`kos-platform.file-properties`, `kos-shell.search-ranking`,
`kos-ui.quicksearch`, and the Settings page contracts.

For a desktop acceptance pass, exercise Chinese IME composition, long and
space-containing paths, duplicate names, moved/replaced roots, another local
filesystem, unplugged media, denied folder access, low inotify limits and an
older daemon. Verify open/reveal/properties with a real file manager and confirm
that a failure remains visible. Run the full project suite before merging;
focused tests alone do not establish cross-distribution or hardware coverage.
