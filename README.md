# emms-ui

`emms-ui` provides album, song-list, and Now Playing views for [EMMS](https://www.gnu.org/software/emms/).

## Requirements

- Emacs 29.1 or later
- EMMS 26 or later
- An EMMS setup with its cache, Browser, and player configured
- A cover backend that can return a `large` cover image

Cover images require a graphical Emacs session. The album and song-list views also work in a terminal Emacs session.

## Installation

Add the checkout to your load path and load the package:

```elisp
(add-to-list 'load-path (expand-file-name "~/code/emms-ui"))
(require 'emms-ui)
```

With `use-package`:

```elisp
(use-package emms-ui
  :load-path "~/code/emms-ui"
  :after emms
  :commands (emms-ui emms-ui-albums emms-ui-list
                     emms-ui-now-playing))
```

The package does not install global key bindings or a global minor mode.

## Commands

| Command | Description |
|---|---|
| `M-x emms-ui` | Open the Albums view. |
| `M-x emms-ui-albums` | Open the Albums view. |
| `M-x emms-ui-list` | Open the song list. |
| `M-x emms-ui-now-playing` | Open the Now Playing view. |

All views use the current window. Use `q` to quit the current view and `g` to refresh it.

## Filtering

In the Albums and song-list views:

- Press `/` and enter an Emacs regular expression to filter the library.
- Filters match the title, artist, album artist, album, genre, and file name fields.
- Press `C-c C-k` to clear the filter.
- The active filter appears as `/filter` after the mode name in the mode line;
  click it to clear the filter.

## Albums view

| Key | Action |
|---|---|
| `n` / `p`, arrow keys | Move the focused album. |
| Click an album cover | Open the song list filtered to that album. |
| `RET` | Play the album. |
| `a` | Add the album to the playlist. |
| `v` | Open the song list filtered to the selected album. |
| `e` | Edit the focused track's metadata. |
| `s` | Choose the sort field. |
| `S` | Reverse the current sort order. |
| `l` | Open the song list. |
| `N` | Open Now Playing. |

Click the `▲` or `▼` indicator in the header line to reverse the sort order.

## Song list

| Key | Action |
|---|---|
| Click a song title | Play the song and use the visible list order as the playlist. |
| `RET` | Play the selected song and use the visible list order as the playlist. |
| `a` | Add the selected song to the playlist. |
| `A` | Play the album containing the selected song. |
| `e` | Edit the selected song's metadata. |
| `s` | Sort by the current column. |
| `C` | Choose the columns for the current list. |
| `N` | Open Now Playing. |

The initial columns and their left-to-right order are controlled by
`emms-ui-track-columns`.  The track number (`info-tracknumber`) is shown first
by default.

Opening the song list loads metadata missing from its displayed columns and
updates stale files, while retaining valid cached metadata.  Use
`C-u M-x emms-ui-list` to force metadata to be reread for every cached track.

## Metadata editing and file organization

Press `e` in the Albums, song-list, or Now Playing view to edit a track with
the EMMS tag editor.  After the edited tags have been written successfully,
`emms-ui` organizes files already inside `emms-ui-music-directory` using the
same layout as Apple Music:

```text
Album Artist/Album/01 Title.m4a
Album Artist/Album/2-01 Title.m4a   # multi-disc releases
Compilations/Album/01 Title.m4a     # compilations
```

The default root is `~/Music/Music/Media.localized/Music/`.  `/`, `:`, `?`,
and other filename-unsafe characters are replaced by `_`, matching Apple
Music's filenames.  Existing destination files are never overwritten.  The
EMMS cache, active filtered caches, playlists, cover cache, and visible
`emms-ui` views are refreshed after a move.

MPEG-4 audio (`.m4a`) tags are written with ExifTool.  Set
`emms-ui-exiftool-program` if it is not available as `exiftool`, or disable
automatic organization with:

```elisp
(setq emms-ui-music-directory nil)
```

## Now Playing

| Key | Action |
|---|---|
| `SPC` | Play or pause. |
| `<` / `>` | Previous or next track. |
| `[` / `]`, left/right arrow keys | Seek backward or forward. |
| `r` | Toggle random playback. |
| `R` | Toggle playlist repeat. |
| `t` | Toggle current-track repeat. |
| `e` | Edit the current track's metadata. |
| `c` | Show the cover view. |
| `m` | Show track metadata. |
| `l` | Show lyrics. |
| `p` | Show the current playlist. |
| `q` | Quit Now Playing. |

Click the Now Playing header line to choose Cover, Metadata, Lyrics, or Playlist.

## Configuration

Customize the package with `M-x customize-group RET emms-ui RET`, or set the options directly:

```elisp
(setq emms-ui-album-cover-size 220
      emms-ui-album-focus-width 5
      emms-ui-music-directory "~/Music/Music/Media.localized/Music/"
      emms-ui-track-columns
      '(info-tracknumber status info-title info-playing-time info-artist
               info-album info-genre)
      emms-ui-now-playing-cover-max-size 640
      emms-ui-now-playing-default-view 'cover)
```

`emms-ui-now-playing-metadata` controls the fields shown by the Metadata view. It is an alist of display labels and EMMS track properties:

```elisp
(setq emms-ui-now-playing-metadata
      '(("Title" . info-title)
        ("Artist" . info-artist)
        ("Album" . info-album)
        ("Year" . info-year)
        ("Genre" . info-genre)
        ("File" . name)))
```
