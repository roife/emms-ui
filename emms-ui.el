;;; emms-ui.el --- iTunes-like views for EMMS -*- lexical-binding: t; -*-

;; Copyright (C) 2026
;; Author: emms-ui contributors
;; Version: 0.2.0
;; Keywords: multimedia, music
;; Package-Requires: ((emacs "29.1") (emms "26"))

;; This file is not part of GNU Emacs.

;;; Commentary:

;; This package presents EMMS data in a responsive album grid, a configurable
;; song list, and a full-page Now Playing view.  EMMS remains responsible
;; for the library, filters, covers, lyrics, playlists, playback, and timing.

;;; Code:

(require 'button)
(require 'cl-lib)
(require 'emms-browser)
(require 'emms-cache)
(require 'emms-info)
(require 'emms-last-played)
(require 'emms-lyrics)
(require 'emms-playing-time)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)
(defgroup emms-ui nil
  "Graphical library views for EMMS."
  :group 'emms)
(defcustom emms-ui-album-cover-size 190
  "Square album cover size in pixels."
  :type 'integer)
(defcustom emms-ui-album-focus-width 5
  "Width in pixels of the focus border around album covers."
  :type 'natnum)
(defface emms-ui-album-focus
  '((t (:inherit cursor)))
  "Face used for the focused album cover's border."
  :group 'emms-ui)
(defface emms-ui-now-playing-active
  '((t (:inverse-video t)))
  "Face used for active Now Playing mode controls."
  :group 'emms-ui)
(defcustom emms-ui-track-columns
  '(info-tracknumber status info-title info-playing-time
                     info-artist info-album info-genre)
  "EMMS properties displayed in the song list, in display order."
  :type '(repeat symbol))

(defcustom emms-ui-music-directory
  (expand-file-name "Music/Music/Media.localized/Music/" "~")
  "Root directory in which edited audio files are organized.
The expected layout below this directory is ARTIST/ALBUM/TRACK TITLE.EXT.
Set this to nil to disable automatic file organization."
  :type '(choice (const :tag "Do not organize files" nil) directory))

(defcustom emms-ui-exiftool-program "exiftool"
  "Program used to write tags to MPEG-4 audio files."
  :type 'string)

(defvar emms-info-exiftool-field-map)
(defvar emms-tag-editor-formats)
(defvar emms-tag-editor-log-buffer)
(defvar emms-tag-editor-tagfile-functions)
(defvar emms-tag-editor-tags)
(declare-function emms-tag-editor-apply "emms-tag-editor" (tracks))
(declare-function emms-tag-editor-edit-track "emms-tag-editor"
                  (track &optional edit-anyway))
(declare-function emms-tag-editor-make-format "emms-tag-editor" (tags))
(declare-function emms-tag-editor--tagfile-function "emms-tag-editor" (track))
(with-eval-after-load 'emms-info-exiftool
  ;; Recent EMMS display code understands release and original dates, but the
  ;; ExifTool reader's default map only includes the legacy Year field.
  (dolist (mapping '((info-date . ContentCreateDate)
                     (info-originaldate . OriginalDate)
                     (info-originalyear . OriginalYear)
                     (info-discnumber . DiskNumber)
                     (info-compilation . Compilation)))
    (add-to-list 'emms-info-exiftool-field-map mapping)))
(defcustom emms-ui-now-playing-default-view 'cover
  "Initial Now Playing view."
  :type '(choice (const cover) (const metadata)
                 (const lyrics) (const playlist)))
(defcustom emms-ui-now-playing-cover-max-size 560
  "Maximum Now Playing cover size in pixels."
  :type 'integer)
(defcustom emms-ui-now-playing-metadata
  '(("Title" . info-title) ("Artist" . info-artist)
    ("Album artist" . info-albumartist) ("Album" . info-album)
    ("Track" . info-tracknumber) ("Disc" . info-discnumber)
    ("Year" . info-year) ("Genre" . info-genre)
    ("Composer" . info-composer) ("Duration" . info-playing-time)
    ("Plays" . play-count) ("Last played" . last-played)
    ("File" . name))
  "EMMS properties displayed by the metadata view."
  :type '(alist :key-type string :value-type symbol))

(defconst emms-ui-albums-buffer-name "*EMMS UI Albums*")
(defconst emms-ui-list-buffer-name "*EMMS UI List*")
(defconst emms-ui-now-playing-buffer-name "*EMMS UI Now Playing*")
(defconst emms-ui--filter-fields
  '(info-title info-artist info-albumartist info-album info-genre name))
(defvar-local emms-ui--filter "")
(defvar-local emms-ui--filter-function nil)
(defvar-local emms-ui--refresh-function nil)
(defun emms-ui--date-year (date)
  "Return DATE's year as display text, accepting numeric years."
  (cond ((numberp date) (number-to-string date))
        ((stringp date) (emms-format-date-to-year date))))
(defun emms-ui--track-year (track)
  "Return TRACK's preferred release year as display text."
  (or (emms-ui--date-year (emms-track-get track 'info-date))
      (emms-ui--date-year (emms-track-get track 'info-originaldate))
      (when-let* ((year (emms-track-get track 'info-year)))
        (format "%s" year))
      (when-let* ((year (emms-track-get track 'info-originalyear)))
        (format "%s" year))
      ""))
(defun emms-ui--field (track property)
  "Return TRACK's PROPERTY as display text."
  (format "%s"
          (pcase property
            ('status
             (if (eq track (emms-playlist-current-selected-track))
                 (if emms-player-paused-p "⏸" "▶") ""))
            ('name (emms-track-name track))
            ('info-year (emms-ui--track-year track))
            ('info-playing-time
             (emms-playing-time-format-time
              (or (emms-track-get track property) 0)))
            ('last-played
             (if-let* ((time (emms-track-get track property)))
                 (emms-last-played-format-date time) ""))
            (_ (emms-track-get track property "")))))
(defun emms-ui-filter (regexp)
  "Filter the current view with EMMS field search REGEXP."
  (interactive (list (read-regexp "Filter: " emms-ui--filter)))
  (setq emms-ui--filter regexp
        emms-ui--filter-function
        (unless (string-empty-p regexp)
          (emms-filters-make-filter-fields-search
           emms-ui--filter-fields regexp)))
  (emms-ui-refresh))
(defun emms-ui-clear-filter ()
  "Clear the current view's filter."
  (interactive)
  (setq emms-ui--filter "" emms-ui--filter-function nil)
  (emms-ui-refresh))
(defun emms-ui-clear-filter-at-event (event)
  "Clear the filter in the mode-line window clicked by mouse EVENT."
  (interactive "e")
  (with-current-buffer
      (window-buffer (posn-window (event-start event)))
    (emms-ui-clear-filter)))
(defvar-keymap emms-ui-filter-mode-line-map
  :doc "Keymap for clearing an EMMS UI filter from the mode line."
  "<mode-line> <down-mouse-1>" #'ignore
  "<mode-line> <mouse-1>" #'emms-ui-clear-filter-at-event
  "<follow-link>" 'mouse-face)
(defun emms-ui--filter-mode-line ()
  "Return the clickable current filter for `mode-line-process', or nil."
  (unless (string-empty-p emms-ui--filter)
    (propertize (concat "/" emms-ui--filter)
                'help-echo "Click to clear filter"
                'mouse-face 'mode-line-highlight
                'keymap emms-ui-filter-mode-line-map
                'local-map emms-ui-filter-mode-line-map)))
(defun emms-ui-refresh (&optional preserve-position)
  "Refresh the current view, preserving position when PRESERVE-POSITION is non-nil."
  (interactive (list t))
  (setq-local mode-line-process (emms-ui--filter-mode-line))
  (force-mode-line-update)
  (funcall emms-ui--refresh-function preserve-position))
(defun emms-ui--window-resized (_frame)
  "Redraw the current view after its frame's windows change size."
  (emms-ui-refresh t))
;;;; Albums

(defvar-local emms-ui-albums--columns 1)
(defvar-local emms-ui-albums--sort 'album)
(defvar-local emms-ui-albums--descending nil)
(defun emms-ui-albums--year-or-name< (a b)
  "Return non-nil when album entry A sorts before B by year and name."
  (let ((a-track (cadr a))
        (b-track (cadr b)))
    (string< (concat (emms-ui--track-year a-track)
                     (emms-track-get a-track 'info-album "misc"))
             (concat (emms-ui--track-year b-track)
                     (emms-track-get b-track 'info-album "misc")))))
(defun emms-ui-albums--sort-by-year-or-name (albums)
  "Sort album entries ALBUMS by year and name."
  (sort albums #'emms-ui-albums--year-or-name<))
(defun emms-ui-albums--data ()
  "Return albums grouped and naturally ordered by EMMS."
  (let ((emms-browser-album-sort-function
         #'emms-ui-albums--sort-by-year-or-name))
    (mapcar
     (lambda (album)
       (cons (car album)
             (sort (cdr album) #'emms-sort-natural-order-less-p)))
     (emms-browser-make-sorted-alist
      'info-album
      (hash-table-values (emms-filters-last-search-cache))))))
(defun emms-ui-albums--sort (albums)
  "Sort ALBUMS according to the current album view."
  (let ((result
         (if (eq emms-ui-albums--sort 'album)
             albums
           (seq-sort-by
            (lambda (album)
              (let ((track (cadr album)))
                (pcase emms-ui-albums--sort
                  ('artist (emms-ui--field track 'info-artist))
                  ('year (emms-ui--field track 'info-year)))))
            #'emms-string< albums))))
    (if emms-ui-albums--descending (reverse result) result)))
(defun emms-ui-albums--visible ()
  "Return albums accepted by the current EMMS filter."
  (let ((albums (emms-ui-albums--data)))
    (emms-ui-albums--sort
     (if emms-ui--filter-function
         (seq-filter
          (lambda (album)
            (seq-some emms-ui--filter-function (cdr album)))
          albums)
       albums))))

(defun emms-ui-albums--cover (album)
  "Return an Emacs image for ALBUM, using EMMS Browser artwork."
  (when (display-graphic-p)
    (when-let* ((file (emms-browser-get-cover-from-path
                       (emms-track-name (cadr album)) 'large)))
      (create-image file nil nil
                    :width emms-ui-album-cover-size
                    :height emms-ui-album-cover-size
                    :margin emms-ui-album-focus-width
                    :ascent 'center))))

(define-button-type 'emms-ui-album-button
  'face 'default
  'cursor-face 'emms-ui-album-focus
  'follow-link t
  'action #'emms-ui-albums-show-list)

(defun emms-ui-albums--spacing (index cell-width)
  "Return display space aligning INDEX within CELL-WIDTH."
  (propertize " " 'display
              `(space :align-to ,(+ 2 (* index cell-width)))))

(defun emms-ui-albums--insert-row (albums cell-width text-width)
  "Insert ALBUMS using CELL-WIDTH and TEXT-WIDTH."
  (cl-loop for album in albums for index from 0
           for image = (emms-ui-albums--cover album)
           do (insert (emms-ui-albums--spacing index cell-width))
           do (insert-text-button
               (if image " " "[No cover]")
               'type 'emms-ui-album-button
               'emms-ui-album (cdr album)
               'emms-ui-track (cadr album)
               'display image))
  (insert "\n")
  (dolist (property '(info-album info-artist))
    (cl-loop for album in albums for index from 0
             for track = (cadr album)
             for value = (if (eq property 'info-album)
                             (car album)
                           (emms-ui--field track property))
             do (insert (emms-ui-albums--spacing index cell-width))
             do (insert
                 (propertize
                  (truncate-string-to-width value text-width nil nil "…")
                  'face (if (eq property 'info-album) 'bold 'shadow)
                  'emms-ui-album (cdr album)
                  'emms-ui-track track)))
    (insert "\n"))
  (insert "\n"))

(defun emms-ui-albums--album-at-point ()
  "Return the album at point."
  (or (get-text-property (point) 'emms-ui-album)
      (user-error "No album at point")))

(defun emms-ui-albums-play ()
  "Play the album at point through EMMS."
  (interactive)
  (emms-source-play #'mapc #'emms-playlist-insert-track
                    (emms-ui-albums--album-at-point)))

(defun emms-ui-albums-add ()
  "Add the album at point to the EMMS playlist."
  (interactive)
  (emms-source-add #'mapc #'emms-playlist-insert-track
                   (emms-ui-albums--album-at-point)))

(defun emms-ui-albums-show-list (&optional button)
  "Show the album at point or BUTTON as a filter in the song list."
  (interactive)
  (let* ((tracks (if button (button-get button 'emms-ui-album)
                   (emms-ui-albums--album-at-point)))
         (album (emms-ui--field (car tracks) 'info-album)))
    (emms-ui-list
     album (emms-filters-make-filter-fields-search
            '(info-album) (concat "\\`" (regexp-quote album) "\\'")))))

(defun emms-ui-albums-sort ()
  "Choose how to sort the album grid."
  (interactive)
  (setq emms-ui-albums--sort
        (intern (completing-read "Sort albums by: "
                                 '(album artist year) nil t)))
  (emms-ui-refresh))

(defun emms-ui-albums-reverse-sort ()
  "Reverse the album grid's sort direction."
  (interactive)
  (setq emms-ui-albums--descending (not emms-ui-albums--descending))
  (emms-ui-refresh))

(defun emms-ui-albums-reverse-sort-at-event (event)
  "Reverse sorting in the Albums header-line window clicked by mouse EVENT."
  (interactive "e")
  (with-current-buffer
      (window-buffer (posn-window (event-start event)))
    (emms-ui-albums-reverse-sort)))

(defvar-keymap emms-ui-albums-sort-header-map
  :doc "Keymap for reversing Albums sorting from the header line."
  "<header-line> <down-mouse-1>" #'ignore
  "<header-line> <mouse-1>" #'emms-ui-albums-reverse-sort-at-event
  "<follow-link>" 'mouse-face)

(defun emms-ui-albums-next (&optional count)
  "Move forward COUNT albums without wrapping."
  (interactive "p")
  (forward-button (or count 1) nil t t))

(defun emms-ui-albums-previous (&optional count)
  "Move backward COUNT albums without wrapping."
  (interactive "p")
  (backward-button (or count 1) nil t t))

(defun emms-ui-albums--move-row (count)
  "Move COUNT rows in the album grid."
  (let ((step (* count emms-ui-albums--columns)))
    (if (> step 0)
        (forward-button step nil t t)
      (backward-button (- step) nil t t))))

(defun emms-ui-albums-down (&optional count)
  "Move down COUNT rows in the album grid without wrapping."
  (interactive "p")
  (emms-ui-albums--move-row (or count 1)))

(defun emms-ui-albums-up (&optional count)
  "Move up COUNT rows in the album grid without wrapping."
  (interactive "p")
  (emms-ui-albums--move-row (- (or count 1))))

(defun emms-ui-albums--header (count)
  "Return the Albums header for COUNT visible albums."
  (concat (format " Albums (%d " count)
          (propertize (if emms-ui-albums--descending "▼" "▲")
                      'help-echo "Click to reverse sorting"
                      'mouse-face 'header-line-highlight
                      'keymap emms-ui-albums-sort-header-map
                      'local-map emms-ui-albums-sort-header-map)
          ")"))

(defun emms-ui-albums--render (&optional preserve-position)
  "Render the album grid, preserving point when PRESERVE-POSITION is non-nil."
  (let* ((window (get-buffer-window (current-buffer) t))
         (char-width (frame-char-width (window-frame window)))
         (gap (* 3 char-width))
         (cover-size (+ emms-ui-album-cover-size
                        (* 2 emms-ui-album-focus-width)))
         (columns (max 1 (/ (+ (window-body-width window t) gap)
                            (+ cover-size gap))))
         (text-width (ceiling cover-size char-width))
         (cell-width (+ text-width 3))
         (albums (emms-ui-albums--visible))
         (track (and preserve-position
                     (get-text-property (point) 'emms-ui-track)))
         (inhibit-read-only t))
    (setq emms-ui-albums--columns columns
          header-line-format
          (emms-ui-albums--header (length albums)))
    (erase-buffer)
    (if albums
        (dolist (row (seq-partition albums columns))
          (emms-ui-albums--insert-row row cell-width text-width))
      (insert "\n  No matching albums in the current EMMS cache.\n"))
    (goto-char (or (and track
                        (text-property-any (point-min) (point-max)
                                           'emms-ui-track track))
                   (point-min)))
    (unless (button-at (point)) (forward-button 1 t t t))))

(defvar-keymap emms-ui-albums-mode-map
  :parent special-mode-map
  "<header-line> <down-mouse-1>" #'ignore
  "RET" #'emms-ui-albums-play
  "n" #'emms-ui-albums-next "p" #'emms-ui-albums-previous
  "<right>" #'emms-ui-albums-next "<left>" #'emms-ui-albums-previous
  "<down>" #'emms-ui-albums-down "<up>" #'emms-ui-albums-up
  "a" #'emms-ui-albums-add "v" #'emms-ui-albums-show-list
  "e" #'emms-ui-edit-metadata
  "/" #'emms-ui-filter "C-c C-k" #'emms-ui-clear-filter
  "s" #'emms-ui-albums-sort "S" #'emms-ui-albums-reverse-sort
  "l" #'emms-ui-list "N" #'emms-ui-now-playing
  "g" #'emms-ui-refresh "q" #'quit-window)

(define-derived-mode emms-ui-albums-mode special-mode "EMMS-Albums"
  "Major mode for the responsive EMMS album grid."
  (setq-local truncate-lines t
              cursor-type nil
              cursor-in-non-selected-windows nil
              ;; A cover row is much taller than a normal text row.  Keep
              ;; point motion from recentering the window or reserving the
              ;; user's global text-line scroll margin around that row.
              scroll-margin 0
              scroll-conservatively 101
              scroll-up-aggressively nil
              scroll-down-aggressively nil
              auto-window-vscroll t
              emms-ui--refresh-function #'emms-ui-albums--render)
  (cursor-face-highlight-mode 1)
  (add-hook 'window-size-change-functions #'emms-ui--window-resized nil t))

;;;###autoload
(defun emms-ui-albums ()
  "Open the responsive EMMS album grid."
  (interactive)
  (switch-to-buffer (get-buffer-create emms-ui-albums-buffer-name))
  (unless (derived-mode-p 'emms-ui-albums-mode) (emms-ui-albums-mode))
  (emms-ui-refresh))

;;;; List

(defconst emms-ui--column-specs
  '((status "" 2) (info-title "Title" 30)
    (info-playing-time "Time" 7) (info-artist "Artist" 22)
    (info-albumartist "Album Artist" 22) (info-album "Album" 28)
    (info-genre "Genre" 14) (info-year "Year" 6)
    (info-tracknumber "#" 5) (info-discnumber "Disc" 5)
    (info-composer "Composer" 22) (play-count "Plays" 7)
    (last-played "Last Played" 13) (name "Path" 45)))
(defvar-local emms-ui-list--visible nil)
(defvar-local emms-ui-list--columns nil)

(define-button-type 'emms-ui-list-track-button
  'face 'default
  'follow-link t
  'help-echo "Play track"
  'action #'emms-ui-list-play-button)

(defun emms-ui-list--less (property a b)
  "Compare table entries A and B by PROPERTY."
  (if (memq property '(info-playing-time info-tracknumber
                                          info-discnumber play-count))
      (< (string-to-number
          (format "%s" (emms-track-get (car a) property 0)))
         (string-to-number
          (format "%s" (emms-track-get (car b) property 0))))
    (emms-string< (emms-ui--field (car a) property)
                  (emms-ui--field (car b) property))))

(defun emms-ui-list--format (property)
  "Return one `tabulated-list-format' entry for PROPERTY."
  (pcase-let ((`(,_ ,label ,width)
               (or (assq property emms-ui--column-specs)
                   (list property
                         (capitalize
                          (string-replace
                           "-" " " (string-remove-prefix
                                    "info-" (symbol-name property))))
                         18))))
    (list label width
          (unless (eq property 'status)
            (apply-partially #'emms-ui-list--less property)))))

(defun emms-ui-list--refresh (&optional preserve-position)
  "Refresh the song list, preserving its row when PRESERVE-POSITION is non-nil."
  (let* ((tracks (hash-table-values (emms-filters-last-search-cache)))
         (tracks (if emms-ui--filter-function
                     (seq-filter emms-ui--filter-function tracks)
                   tracks))
         (columns emms-ui-list--columns)
         (selected (emms-playlist-current-selected-track)))
    (setq emms-ui-list--visible tracks
          tabulated-list-format
          (vconcat (mapcar #'emms-ui-list--format
                           columns))
          tabulated-list-entries
          (mapcar
           (lambda (track)
             (list track
                   (vconcat
                    (mapcar
                     (lambda (property)
                       (let ((value (emms-ui--field track property)))
                         (when (eq track selected)
                           (setq value (propertize value 'face 'bold)))
                         (if (and (eq property 'info-title)
                                  (not (string-empty-p value)))
                             (list value 'type 'emms-ui-list-track-button)
                           value)))
                     columns))))
           tracks))
    (tabulated-list-init-header)
    (tabulated-list-print preserve-position)))

(defun emms-ui-list-play ()
  "Play the table row at point in the displayed order."
  (interactive)
  (let ((track (tabulated-list-get-id)))
    (emms-stop)
    (emms-playlist-current-clear)
    (emms-playlist-current-insert-source
     #'mapc #'emms-playlist-insert-track
     (mapcar #'car tabulated-list-entries))
    (with-current-emms-playlist
      (emms-playlist-select
       (text-property-any (point-min) (point-max) 'emms-track track)))
    (emms-start)))

(defun emms-ui-list-play-button (button)
  "Play the List row containing text BUTTON."
  (goto-char (button-start button))
  (emms-ui-list-play))

(defun emms-ui-list-add ()
  "Add the table row at point to the EMMS playlist."
  (interactive)
  (emms-source-add #'mapc #'emms-playlist-insert-track
                   (list (tabulated-list-get-id))))

(defun emms-ui-list-play-album ()
  "Play the album containing the table row at point."
  (interactive)
  (let* ((track (tabulated-list-get-id))
         (album (seq-find (lambda (item) (memq track (cdr item)))
                          (emms-ui-albums--data))))
    (emms-source-play #'mapc #'emms-playlist-insert-track (cdr album))))

(defun emms-ui-list-configure-columns ()
  "Choose the current table's EMMS property columns."
  (interactive)
  (let ((properties
         (delete-dups
          (append (mapcar #'car emms-ui--column-specs)
                  (cl-mapcan (lambda (track) (mapcar #'car (cdr track)))
                             emms-ui-list--visible)))))
    (setq emms-ui-list--columns
          (mapcar #'intern
                  (completing-read-multiple
                   "Columns: " properties nil t nil nil
                   (mapconcat #'symbol-name emms-ui-list--columns ","))))
    (emms-ui-refresh)))

(defun emms-ui-list--metadata-missing-p (track)
  "Return non-nil when TRACK lacks metadata for a displayed column."
  (seq-some
   (lambda (property)
     (and (string-prefix-p "info-" (symbol-name property))
          (string-empty-p (emms-ui--field track property))))
   emms-ui-list--columns))

(defun emms-ui-list--sync-metadata (force)
  "Sync List metadata, rereading every cached track when FORCE is non-nil."
  (emms-cache-sync force)
  (unless force
    (dolist (track (hash-table-values (emms-filters-last-search-cache)))
      (when (and (emms-track-file-p track)
                 (emms-ui-list--metadata-missing-p track))
        (emms-info-initialize-track track t)))))

(defun emms-ui--track-at-point ()
  "Return the track represented at point in an EMMS UI view."
  (or (cond
       ((derived-mode-p 'emms-ui-list-mode) (tabulated-list-get-id))
       ((derived-mode-p 'emms-ui-albums-mode)
        (get-text-property (point) 'emms-ui-track))
       ((derived-mode-p 'emms-ui-now-playing-mode)
        (emms-playlist-current-selected-track)))
      (user-error "No track at point")))

(defun emms-ui-edit-metadata (&optional track)
  "Edit metadata for TRACK, or for the track represented at point.
After the tag editor writes the changes, the file is organized below
`emms-ui-music-directory' when that option is non-nil."
  (interactive)
  (require 'emms-tag-editor)
  (let* ((original (or track (emms-ui--track-at-point)))
         (editable (copy-tree original)))
    (emms-track-set editable 'orig-track
                    (or (emms-track-get original 'orig-track) original))
    ;; The default EMMS parser compares buffer contents with `string=', even
    ;; though metadata readers may return numeric values (notably dates).
    ;; Keep the original track intact, but give the editor the strings it
    ;; expects so submitting a numeric tag does not signal a type error.
    (dolist (tag emms-tag-editor-tags)
      (when-let* ((property (car tag))
                  (value (emms-track-get editable property))
                  ((numberp value)))
        (emms-track-set editable property (number-to-string value))))
    (emms-tag-editor-edit-track editable)))

(defvar-keymap emms-ui-list-mode-map
  :parent tabulated-list-mode-map
  "RET" #'emms-ui-list-play "a" #'emms-ui-list-add
  "A" #'emms-ui-list-play-album
  "e" #'emms-ui-edit-metadata
  "/" #'emms-ui-filter "C-c C-k" #'emms-ui-clear-filter
  "s" #'tabulated-list-sort "C" #'emms-ui-list-configure-columns
  "N" #'emms-ui-now-playing "g" #'emms-ui-refresh "q" #'quit-window)

(define-derived-mode emms-ui-list-mode tabulated-list-mode "EMMS-List"
  "Major mode for the configurable EMMS song list."
  (setq-local emms-ui--refresh-function #'emms-ui-list--refresh
              emms-ui-list--columns emms-ui-track-columns
              tabulated-list-padding 1))

;;;###autoload
(defun emms-ui-list (&optional filter-label filter-function force-metadata)
  "Open the song list, optionally applying FILTER-FUNCTION labeled FILTER-LABEL.
Sync missing or stale track metadata before displaying the list.  When
FORCE-METADATA is non-nil, reread metadata for every cached track."
  (interactive (list nil nil current-prefix-arg))
  (switch-to-buffer (get-buffer-create emms-ui-list-buffer-name))
  (unless (derived-mode-p 'emms-ui-list-mode) (emms-ui-list-mode))
  (when filter-function
    (setq emms-ui--filter filter-label
          emms-ui--filter-function filter-function))
  (emms-ui-list--sync-metadata force-metadata)
  (emms-ui-refresh))

;;;; Now Playing

(defvar-local emms-ui-now--view 'cover)
(defvar-local emms-ui-now--progress-start nil)
(defvar-local emms-ui-now--progress-end nil)
(defvar-local emms-ui-now--timer nil)
(defvar-local emms-ui-now--track nil)
(defvar-local emms-ui-now--lyrics nil)
(defvar-local emms-ui-now--lyric-index nil)
(defvar emms-ui-now-progress-map)

(define-button-type 'emms-ui-button
  'follow-link t
  'action (lambda (button)
            (let ((command (button-get button 'emms-ui-command))
                  (argument (button-get button 'emms-ui-argument)))
              (if argument (funcall command argument)
                (call-interactively command)))))

(defun emms-ui-now--center (text width &optional face)
  "Center TEXT in WIDTH, optionally applying FACE."
  (let ((text (if face (propertize text 'face face) text)))
    (concat (make-string (max 0 (/ (- width (string-width text)) 2)) ?\s)
            text)))

(defun emms-ui-now-playing-view (view)
  "Switch Now Playing to VIEW."
  (interactive
   (list (cond
          ((memq last-command-event '(cover metadata lyrics playlist))
           last-command-event)
          ((alist-get last-command-event
                      '((?c . cover) (?m . metadata)
                        (?l . lyrics) (?p . playlist))))
          (t (intern (completing-read
                      "View: " '(cover metadata lyrics playlist) nil t))))))
  (setq emms-ui-now--view view)
  (emms-ui-refresh))

(defconst emms-ui-now-view-menu
  '("Now Playing"
    ("View" ("Cover" . cover) ("Metadata" . metadata)
     ("Lyrics" . lyrics) ("Playlist" . playlist)))
  "Popup menu for choosing the Now Playing view.")

(defvar-keymap emms-ui-now-header-map
  :doc "Keymap for the Now Playing header line."
  "<header-line> <down-mouse-1>" #'ignore
  "<header-line> <mouse-1>" #'emms-ui-now-playing-menu
  "<follow-link>" 'mouse-face)

(defun emms-ui-now-playing-menu (event)
  "Show the Now Playing view menu at mouse EVENT."
  (interactive "e")
  (let* ((window (posn-window (event-start event)))
         (view (x-popup-menu event emms-ui-now-view-menu)))
    (when view
      (with-current-buffer (window-buffer window)
        (emms-ui-now-playing-view view)))))

(defun emms-ui-now--header ()
  "Return the clickable header for the current Now Playing view."
  (propertize
   (format " Now Playing · %s" (capitalize (symbol-name emms-ui-now--view)))
   'help-echo "Click to switch view"
   'mouse-face 'header-line-highlight
   'keymap emms-ui-now-header-map
   'local-map emms-ui-now-header-map))

(defun emms-ui-now--metadata (track)
  "Insert TRACK metadata from EMMS into the current buffer."
  (insert "\n\n")
  (dolist (entry emms-ui-now-playing-metadata)
    (when (emms-track-get track (cdr entry))
      (insert (propertize (concat (car entry) ": ") 'face 'shadow)
              (emms-ui--field track (cdr entry))
              "\n"))))

(defun emms-ui-now--lyrics (track)
  "Return TRACK lyrics parsed by EMMS."
  (unless (eq track emms-ui-now--track)
    (let ((emms-lyrics-alist nil))
      (emms-lyrics-read-file
       (concat (file-name-base (emms-track-name track)) ".lrc"))
      (setq emms-ui-now--track track
            emms-ui-now--lyrics emms-lyrics-alist)))
  emms-ui-now--lyrics)

(defun emms-ui-now--insert-lyrics (track)
  "Insert complete EMMS lyrics for TRACK."
  (let* ((lyrics (emms-ui-now--lyrics track))
         (current (cl-position-if
                   (lambda (line) (<= (car line) emms-playing-time))
                   lyrics :from-end t)))
    (setq emms-ui-now--lyric-index current)
    (insert (propertize
             (format "%s\n%s\n\n"
                     (emms-ui--field track 'info-title)
                     (emms-ui--field track 'info-artist))
             'face 'bold))
    (if lyrics
        (cl-loop for line in lyrics for index from 0
                 do (insert
                     (propertize
                      (format "%s%s\n" (if (eq index current) "> " "  ")
                              (cdr line))
                      'face (cond ((eq index current) 'bold)
                                  ((and current (< index current)) 'shadow))
                      'emms-ui-current-lyric (eq index current))))
      (insert (propertize "No lyrics found by EMMS.\n" 'face 'shadow)))))

(defun emms-ui-now-playing-play-position (position)
  "Select and play the EMMS playlist entry at POSITION."
  (emms-stop)
  (with-current-emms-playlist (emms-playlist-select position))
  (emms-start))

(defun emms-ui-now--playlist ()
  "Insert the current EMMS playlist."
  (let ((current (emms-playlist-current-selected-track)) entries)
    (with-current-emms-playlist
      (goto-char (point-min))
      (emms-walk-tracks
        (push (cons (point) (emms-playlist-track-at)) entries)))
    (insert (propertize "Playlist\n\n" 'face 'bold))
    (cl-loop for (position . track) in (nreverse entries) for index from 1
             do (insert-text-button
                 (format "%3s  %s — %s"
                         (if (eq track current) "▶" index)
                         (emms-ui--field track 'info-title)
                         (emms-ui--field track 'info-artist))
                 'type 'emms-ui-button
                 'emms-ui-command #'emms-ui-now-playing-play-position
                 'emms-ui-argument position
                 'face (and (eq track current) 'bold))
             do (insert "\n"))))

(defun emms-ui-now--cover (track window width max-rows)
  "Return centered TRACK artwork fitting MAX-ROWS in WIDTH of WINDOW."
  (when (display-graphic-p)
    (when-let* ((file (emms-browser-get-cover-from-path
                       (emms-track-name track) 'large)))
      (let* ((char-width (frame-char-width (window-frame window)))
             (row-height (window-default-font-height window))
             (size (max 1
                        (min emms-ui-now-playing-cover-max-size
                             (* (max 1 (- width 2)) char-width)
                             (* (max 1 max-rows) row-height))))
             (image (create-image file nil nil :width size :height size))
             (prefix (make-string
                      (max 0 (/ (- width (ceiling (* (image-compute-scaling-factor) size) char-width)) 2))
                      ?\s)))
        (concat prefix (propertize " " 'display image))))))

(defun emms-ui-now--progress (track width)
  "Return TRACK's interactive progress bar in WIDTH."
  (let* ((duration (or (emms-track-get track 'info-playing-time) 0))
         (time (min duration (max 0 (floor emms-playing-time))))
         (bar-width (max 8 (- width 16)))
         (playhead (if (> duration 0)
                       (round (* (1- bar-width) time) duration) 0)))
    (concat
     (emms-playing-time-format-time time) " "
     (apply #'concat
            (cl-loop for index from 0 below bar-width
                     collect
                     (propertize
                      (cond ((< index playhead) "━")
                            ((= index playhead) "|")
                            (t "─"))
                      'face (if (<= index playhead) 'success 'shadow)
                      'mouse-face 'highlight
                      'keymap emms-ui-now-progress-map
                      'emms-ui-seek-fraction
                      (/ (float index) (1- bar-width)))))
     " " (emms-playing-time-format-time duration))))

(defun emms-ui-now-playing-seek ()
  "Seek to the progress position at point."
  (interactive)
  (let* ((track (emms-playlist-current-selected-track))
         (fraction (get-text-property (point) 'emms-ui-seek-fraction)))
    (emms-seek-to (* fraction (emms-track-get track 'info-playing-time)))))

(defun emms-ui-now-playing-toggle-random ()
  "Toggle EMMS random playlist mode and redraw."
  (interactive)
  (emms-toggle-random-playlist)
  (emms-ui-refresh t))

(defun emms-ui-now-playing-toggle-repeat ()
  "Toggle EMMS playlist repeat mode and redraw."
  (interactive)
  (emms-toggle-repeat-playlist)
  (when emms-repeat-playlist
    (with-current-emms-playlist (setq emms-repeat-track nil)))
  (emms-ui-refresh t))

(defun emms-ui-now-playing-toggle-repeat-track ()
  "Toggle EMMS current-track repeat mode and redraw."
  (interactive)
  (with-current-emms-playlist
    (emms-toggle-repeat-track)
    (when emms-repeat-track (setq emms-repeat-playlist nil)))
  (emms-ui-refresh t))

(defun emms-ui-now--repeat-track-p ()
  "Return non-nil when the current EMMS playlist repeats its track."
  (and (buffer-live-p emms-playlist-buffer)
       (buffer-local-value 'emms-repeat-track emms-playlist-buffer)))

(defvar-keymap emms-ui-now-progress-map
  "RET" #'emms-ui-now-playing-seek
  "<mouse-1>" (lambda (event)
                (interactive "e")
                (mouse-set-point event)
                (emms-ui-now-playing-seek)))

(defun emms-ui-now--controls (width)
  "Return centered EMMS playback controls in WIDTH."
  (with-temp-buffer
    (insert (make-string (max 0 (/ (- width 21) 2)) ?\s))
    (dolist (control
             `(("⤨" ,#'emms-ui-now-playing-toggle-random
                ,(and emms-random-playlist 'emms-ui-now-playing-active))
               ("◀" ,#'emms-previous nil)
               (,(if (and emms-player-playing-p (not emms-player-paused-p))
                     "⏸" "▶") ,#'emms-pause bold)
               ("▶" ,#'emms-next nil)
               ("↻" ,#'emms-ui-now-playing-toggle-repeat
                ,(and emms-repeat-playlist 'emms-ui-now-playing-active))
               ("↻¹" ,#'emms-ui-now-playing-toggle-repeat-track
                ,(and (emms-ui-now--repeat-track-p)
                      'emms-ui-now-playing-active))))
      (insert-text-button
       (car control) 'type 'emms-ui-button
       'emms-ui-command (cadr control)
       'face (caddr control))
      (insert "  "))
    (buffer-string)))

(defun emms-ui-now--cover-lines (track width)
  "Return song information and controls for TRACK in WIDTH."
  (append
   (cl-loop for (property face)
            in '((info-title bold) (info-album nil) (info-artist shadow))
            append
            (mapcar (lambda (line) (emms-ui-now--center line width face))
                    (string-lines
                     (string-fill (emms-ui--field track property) width))))
   '(:progress)
   (list (emms-ui-now--controls width))))

(defun emms-ui-now--render (&optional preserve-position)
  "Render Now Playing, preserving point when PRESERVE-POSITION is non-nil."
  (let* ((window (get-buffer-window (current-buffer) t))
         (width (window-body-width window))
         (track (emms-playlist-current-selected-track))
         (position (and preserve-position (point)))
         (inhibit-read-only t))
    (erase-buffer)
    (setq header-line-format (emms-ui-now--header)
          emms-ui-now--progress-start nil emms-ui-now--progress-end nil)
    (if (or track (eq emms-ui-now--view 'playlist))
        (pcase emms-ui-now--view
          ('cover
           (let* ((lines (emms-ui-now--cover-lines track width))
                  (cover (emms-ui-now--cover
                          track window width
                          (max 1 (- (window-body-height window)
                                    (length lines))))))
             (if cover
                 (insert cover "\n")
               (insert (emms-ui-now--center "[No cover]" width 'shadow) "\n"))
             (dolist (line lines)
               (if (eq line :progress)
                   (progn
                     (setq emms-ui-now--progress-start (copy-marker (point)))
                     (insert (emms-ui-now--progress track width))
                     (setq emms-ui-now--progress-end (copy-marker (point))))
                 (insert line))
               (insert "\n"))))
          ('metadata (emms-ui-now--metadata track))
          ('lyrics (emms-ui-now--insert-lyrics track))
          ('playlist (emms-ui-now--playlist)))
      (insert "Nothing is selected.\n"))
    (goto-char (min (or position (point-min)) (point-max)))))

(defun emms-ui-now--update-progress ()
  "Update only the Now Playing progress bar."
  (when (markerp emms-ui-now--progress-start)
    (let ((inhibit-read-only t))
      (save-excursion
        (delete-region emms-ui-now--progress-start emms-ui-now--progress-end)
        (goto-char emms-ui-now--progress-start)
        (insert (emms-ui-now--progress
                 (emms-playlist-current-selected-track)
                 (window-body-width
                  (get-buffer-window (current-buffer) t))))
        (set-marker emms-ui-now--progress-end (point))))))

(defun emms-ui-now--tick (buffer)
  "Update progress and lyric highlighting in BUFFER."
  (when (get-buffer-window buffer t)
    (with-current-buffer buffer
      (emms-ui-now--update-progress)
      (when (and (eq emms-ui-now--view 'lyrics) emms-ui-now--lyrics
                 (not (eq emms-ui-now--lyric-index
                          (cl-position-if
                           (lambda (line)
                             (<= (car line) emms-playing-time))
                           emms-ui-now--lyrics :from-end t))))
        (emms-ui-refresh t)))))

(defun emms-ui-now--cancel-timer ()
  "Cancel the Now Playing update timer."
  (when (timerp emms-ui-now--timer) (cancel-timer emms-ui-now--timer)))

(defun emms-ui-now-playing-quit ()
  "Close Now Playing."
  (interactive)
  (emms-ui-now--cancel-timer)
  (setq emms-ui-now--timer nil)
  (quit-window))

(defvar-keymap emms-ui-now-playing-mode-map
  :parent special-mode-map
  "<header-line> <down-mouse-1>" #'ignore
  "RET" #'push-button "SPC" #'emms-pause
  "<left>" #'emms-seek-backward "<right>" #'emms-seek-forward
  "[" #'emms-seek-backward "]" #'emms-seek-forward
  "<" #'emms-previous ">" #'emms-next
  "r" #'emms-ui-now-playing-toggle-random
  "R" #'emms-ui-now-playing-toggle-repeat
  "t" #'emms-ui-now-playing-toggle-repeat-track
  "e" #'emms-ui-edit-metadata
  "c" #'emms-ui-now-playing-view "m" #'emms-ui-now-playing-view
  "l" #'emms-ui-now-playing-view "p" #'emms-ui-now-playing-view
  "g" #'emms-ui-refresh "q" #'emms-ui-now-playing-quit)

(define-derived-mode emms-ui-now-playing-mode special-mode "EMMS-Now"
  "Major mode for the EMMS Now Playing page."
  (setq-local truncate-lines nil line-spacing 0
              scroll-margin 0
              scroll-conservatively 101
              scroll-up-aggressively nil
              scroll-down-aggressively nil
              auto-window-vscroll t
              header-line-format (emms-ui-now--header)
              emms-ui--refresh-function #'emms-ui-now--render)
  (add-hook 'window-size-change-functions #'emms-ui--window-resized nil t)
  (add-hook 'kill-buffer-hook #'emms-ui-now--cancel-timer nil t))

;;;###autoload
(defun emms-ui-now-playing ()
  "Open the EMMS Now Playing page."
  (interactive)
  (emms-playing-time-mode 1)
  (switch-to-buffer (get-buffer-create emms-ui-now-playing-buffer-name))
  (unless (derived-mode-p 'emms-ui-now-playing-mode)
    (emms-ui-now-playing-mode))
  (setq emms-ui-now--view emms-ui-now-playing-default-view)
  (emms-ui-refresh)
  (unless (timerp emms-ui-now--timer)
    (setq emms-ui-now--timer
          (run-at-time 1 1 #'emms-ui-now--tick (current-buffer)))))

(defun emms-ui--player-event (&rest _)
  "Refresh visible views after an EMMS playback event."
  (dolist (name (list emms-ui-list-buffer-name
                      emms-ui-now-playing-buffer-name))
    (when-let* ((buffer (get-buffer name))
                ((get-buffer-window buffer t)))
      (with-current-buffer buffer (emms-ui-refresh t)))))

(defun emms-ui--metadata-event (&rest _)
  "Refresh visible views after EMMS finishes loading track metadata."
  (dolist (name (list emms-ui-albums-buffer-name
                      emms-ui-list-buffer-name
                      emms-ui-now-playing-buffer-name))
    (when-let* ((buffer (get-buffer name))
                ((get-buffer-window buffer t)))
      (with-current-buffer buffer (emms-ui-refresh t)))))

;;;; Metadata writing and Apple Music-style organization

(defconst emms-ui--m4a-tag-map
  '((info-artist . "ItemList:Artist")
    (info-albumartist . "ItemList:AlbumArtist")
    (info-composer . "ItemList:Composer")
    (info-title . "ItemList:Title")
    (info-album . "ItemList:Album")
    (info-tracknumber . "ItemList:TrackNumber")
    (info-discnumber . "ItemList:DiskNumber")
    (info-date . "ItemList:ContentCreateDate#")
    (info-genre . "ItemList:Genre")
    (info-compilation . "ItemList:Compilation")
    (info-note . "ItemList:Comment"))
  "ExifTool fields used when writing MPEG-4 audio metadata.")

(defconst emms-ui--unsafe-path-character-regexp
  "[[:cntrl:]\"*/:<>?|\\\\]"
  "Regexp matching characters replaced in organized path components.")

(defun emms-ui--tag-m4a (track)
  "Write TRACK metadata to an MPEG-4 audio file with ExifTool."
  (let ((program (executable-find emms-ui-exiftool-program)) arguments)
    (unless program
      (error "Cannot find %s" emms-ui-exiftool-program))
    (dolist (mapping emms-ui--m4a-tag-map)
      (when-let* ((value (emms-track-get track (car mapping))))
        (push (format "-%s=%s" (cdr mapping) value) arguments)))
    (if (null arguments)
        0
      (apply #'call-process program nil
             (get-buffer-create emms-tag-editor-log-buffer) nil
             (append (list "-quiet" "-overwrite_original_in_place")
                     (nreverse arguments)
                     (list (emms-track-name track)))))))

(defun emms-ui--safe-path-component (value fallback)
  "Return VALUE made safe for one path component, or FALLBACK when empty.
Apple Music replaces characters that are unsafe or ambiguous in portable
filenames with underscores."
  (let* ((value (string-trim (format "%s" (or value ""))))
         (value (replace-regexp-in-string
                 emms-ui--unsafe-path-character-regexp "_" value))
         (value (string-trim-right value "[ .]+")))
    (if (member value '("" "." "..")) fallback value)))

(defun emms-ui--metadata-numbers (value)
  "Return all integers encoded in metadata VALUE."
  (when value
    (mapcar #'string-to-number
            (split-string (format "%s" value) "[^[:digit:]]+" t))))

(defun emms-ui--truthy-metadata-p (value)
  "Return non-nil when metadata VALUE denotes true."
  (and value
       (not (memq value '(json-false :json-false)))
       (not (member (downcase (format "%s" value))
                    '("" "0" "false" "no" "nil")))))

(defun emms-ui--compilation-p (track source root)
  "Return non-nil when TRACK at SOURCE belongs below Compilations in ROOT."
  (or (emms-ui--truthy-metadata-p
       (emms-track-get track 'info-compilation))
      (string-prefix-p
       "Compilations/" (file-relative-name source root))))

(defun emms-ui--organized-file-name (track source root)
  "Return the Apple Music-style destination for TRACK at SOURCE below ROOT."
  (let* ((compilation (emms-ui--compilation-p track source root))
         (artist (emms-ui--safe-path-component
                  (or (emms-track-get track 'info-albumartist)
                      (emms-track-get track 'info-artist))
                  "Unknown Artist"))
         (album (emms-ui--safe-path-component
                 (emms-track-get track 'info-album) "Unknown Album"))
         (title (emms-ui--safe-path-component
                 (emms-track-get track 'info-title)
                 (file-name-base source)))
         (track-number (car (emms-ui--metadata-numbers
                             (emms-track-get track 'info-tracknumber))))
         (disc-numbers (emms-ui--metadata-numbers
                        (emms-track-get track 'info-discnumber)))
         (disc-number (car disc-numbers))
         (disc-count (cadr disc-numbers))
         (prefix (cond
                  ((and track-number disc-number
                        (or (> disc-number 1) (> (or disc-count 0) 1)))
                   (format "%d-%02d " disc-number track-number))
                  (track-number (format "%02d " track-number))
                  (t "")))
         (extension (file-name-extension source t)))
    (expand-file-name
     (concat (file-name-as-directory
              (if compilation "Compilations" artist))
             (file-name-as-directory album)
             prefix title extension)
     root)))

(defun emms-ui--cache-tables ()
  "Return live EMMS cache tables, including filtered and stashed caches."
  (delete-dups
   (seq-filter
    #'hash-table-p
    (append (list emms-cache-db)
            (mapcar #'cdr (and (boundp 'emms-filters-search-caches)
                               emms-filters-search-caches))
            (mapcar (lambda (entry)
                      (let ((cache (cdr entry)))
                        (if (and (symbolp cache) (boundp cache))
                            (symbol-value cache) cache)))
                    (and (boundp 'emms-filters-cache-stash)
                         emms-filters-cache-stash))))))

(defun emms-ui--update-cache-path (old-name new-name original-track)
  "Replace OLD-NAME by NEW-NAME in EMMS caches using ORIGINAL-TRACK."
  (let ((missing (make-symbol "missing")))
    (dolist (cache (delq emms-cache-db (emms-ui--cache-tables)))
      (let ((cached (gethash old-name cache missing)))
        (unless (eq cached missing)
          (remhash old-name cache)
          (emms-track-set cached 'name new-name)
          (puthash new-name cached cache)))))
  (emms-cache-del old-name)
  (emms-track-set original-track 'name new-name)
  (emms-cache-set 'file new-name original-track))

(defun emms-ui--update-playlist-paths (old-name new-name)
  "Replace OLD-NAME by NEW-NAME in tracks held by live playlist buffers."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (bound-and-true-p emms-playlist-buffer-p)
        (let ((position (point-min)))
          (while (< position (point-max))
            (when-let* ((track (get-text-property position 'emms-track)))
              (when (equal (emms-track-name track) old-name)
                (emms-track-set track 'name new-name)))
            (setq position
                  (or (next-single-property-change
                       position 'emms-track nil (point-max))
                      (point-max)))))))))

(defun emms-ui--move-organized-track (track source root)
  "Move edited TRACK from SOURCE into its organized location below ROOT."
  (let ((destination (emms-ui--organized-file-name track source root)))
    (unless (equal source destination)
      (cond
       ((not (file-exists-p source))
        (message "Cannot organize missing file: %s" source)
        nil)
       ((file-exists-p destination)
        (message "Cannot organize %s: destination exists: %s"
                 source destination)
        nil)
       (t
        (make-directory (file-name-directory destination) t)
        (rename-file source destination)
        (let ((original (or (emms-track-get track 'orig-track) track)))
          (emms-track-set track 'name destination)
          (emms-ui--update-cache-path source destination original)
          (emms-ui--update-playlist-paths source destination))
        destination)))))

(defun emms-ui--refresh-library ()
  "Refresh EMMS caches and visible UI after organized files have moved."
  (emms-cache-sync nil)
  (when (and (boundp 'emms-browser--cache-hash)
             (hash-table-p emms-browser--cache-hash))
    (emms-browser-clear-cache-hash))
  (emms-ui--metadata-event))

(defun emms-ui--tag-write-failed-p (source log-start)
  "Return non-nil when the tag editor logged a failure for SOURCE.
Only inspect log text added after LOG-START."
  (when-let* ((buffer (and (boundp 'emms-tag-editor-log-buffer)
                           (get-buffer emms-tag-editor-log-buffer))))
    (with-current-buffer buffer
      (save-excursion
        (goto-char (min log-start (point-max)))
        (re-search-forward
         (concat "^Changing tags of " (regexp-quote source)
                 " failed with exit value")
         nil t)))))

(defun emms-ui--tag-editor-apply-advice (apply-function tracks)
  "Run APPLY-FUNCTION on TRACKS, then organize successfully written files."
  (let* ((root (and emms-ui-music-directory
                    (file-name-as-directory
                     (expand-file-name emms-ui-music-directory))))
         (log-start (if-let* ((buffer (and (boundp 'emms-tag-editor-log-buffer)
                                           (get-buffer emms-tag-editor-log-buffer))))
                        (with-current-buffer buffer (point-max))
                      1))
         (candidates
          (and root
               (seq-keep
                (lambda (track)
                  (let ((source (emms-track-name track)))
                    (when (and (emms-track-get track 'tag-modified)
                               (not (emms-track-get track 'newname))
                               (emms-track-file-p track)
                               (file-writable-p source)
                               (emms-tag-editor--tagfile-function track)
                               (file-in-directory-p source root))
                      (cons track source))))
                tracks))))
    (prog1 (funcall apply-function tracks)
      (let (moved)
        (dolist (candidate candidates)
          (unless (emms-ui--tag-write-failed-p (cdr candidate) log-start)
            (condition-case error-data
                (when (emms-ui--move-organized-track
                       (car candidate) (cdr candidate) root)
                  (setq moved t))
              (error
               (message "Cannot organize %s: %s"
                        (cdr candidate)
                        (error-message-string error-data))))))
        (if moved
            (emms-ui--refresh-library)
          (emms-ui--metadata-event))))))

(defun emms-ui--setup-tag-editor ()
  "Configure EMMS tag editing integration."
  (add-to-list 'emms-tag-editor-tags '(info-discnumber . "D") t)
  (add-to-list 'emms-tag-editor-tags '(info-compilation . "i") t)
  (let ((format (emms-tag-editor-make-format
                 '(info-artist info-albumartist info-composer info-title
                   info-album info-tracknumber info-discnumber info-date
                   info-genre info-compilation info-note))))
    (unless (assoc "m4a" emms-tag-editor-formats)
      (add-to-list 'emms-tag-editor-formats (cons "m4a" format))))
  (unless (assoc "m4a" emms-tag-editor-tagfile-functions)
    (add-to-list 'emms-tag-editor-tagfile-functions
                 '("m4a" . emms-ui--tag-m4a)))
  (unless (advice-member-p #'emms-ui--tag-editor-apply-advice
                           #'emms-tag-editor-apply)
    (advice-add 'emms-tag-editor-apply :around
                #'emms-ui--tag-editor-apply-advice)))

(with-eval-after-load 'emms-tag-editor
  (emms-ui--setup-tag-editor))

(dolist (hook '(emms-player-started-hook emms-player-paused-hook
                emms-player-stopped-hook emms-player-finished-hook
                emms-playlist-selection-changed-hook))
  (add-hook hook #'emms-ui--player-event))
(add-hook 'emms-info-init-done-hook #'emms-ui--metadata-event)

;;;###autoload
(defalias 'emms-ui #'emms-ui-albums "Open the primary EMMS album view.")

(provide 'emms-ui)
;;; emms-ui.el ends here
