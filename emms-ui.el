;;; emms-ui.el --- iTunes-like views for EMMS -*- lexical-binding: t; -*-

;; Copyright (C) 2026
;; Author: emms-ui contributors
;; Version: 0.2.0
;; Keywords: multimedia, music
;; Package-Requires: ((emacs "29.1") (emms "26") (image-slice "0.1.0"))

;; This file is not part of GNU Emacs.

;;; Commentary:

;; This package presents EMMS data in a responsive album grid, a configurable
;; track table, and a full-page Now Playing view.  EMMS remains responsible
;; for the library, filters, covers, lyrics, playlists, playback, and timing.

;;; Code:

(require 'button)
(require 'cl-lib)
(require 'emms-browser)
(require 'emms-last-played)
(require 'emms-lyrics)
(require 'emms-playing-time)
(require 'image-slice)
(require 'seq)
(require 'subr-x)
(require 'tabulated-list)
(defgroup emms-ui nil
  "Graphical library views for EMMS."
  :group 'emms)
(defcustom emms-ui-album-cover-size 190
  "Square album cover size in pixels."
  :type 'integer)
(defcustom emms-ui-track-columns
  '(status info-title info-playing-time info-artist info-album info-genre)
  "EMMS properties displayed in the track table."
  :type '(repeat symbol))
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
(defconst emms-ui-tracks-buffer-name "*EMMS UI Tracks*")
(defconst emms-ui-now-playing-buffer-name "*EMMS UI Now Playing*")
(defconst emms-ui--filter-fields
  '(info-title info-artist info-albumartist info-album info-genre name))
(defvar-local emms-ui--filter "")
(defvar-local emms-ui--filter-function nil)
(defvar-local emms-ui--refresh-function nil)
(defun emms-ui--field (track property)
  "Return TRACK's PROPERTY as display text."
  (format "%s"
          (pcase property
            ('name (emms-track-name track))
            ('info-year (or (emms-track-get-year track) ""))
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
(defun emms-ui-refresh (&optional preserve-position)
  "Refresh the current view, preserving position when PRESERVE-POSITION is non-nil."
  (interactive (list t))
  (funcall emms-ui--refresh-function preserve-position))
(defun emms-ui--window-resized (_window)
  "Redraw the current view after its window changes size."
  (emms-ui-refresh t))
;;;; Albums

(defvar-local emms-ui-albums--columns 1)
(defvar-local emms-ui-albums--sort 'album)
(defvar-local emms-ui-albums--descending nil)
(defun emms-ui-albums--data ()
  "Return albums grouped and naturally ordered by EMMS."
  (mapcar
   (lambda (album)
     (cons (car album)
           (sort (cdr album) #'emms-sort-natural-order-less-p)))
   (emms-browser-make-sorted-alist
    'info-album
    (hash-table-values (emms-filters-last-search-cache)))))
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
                    :ascent 'center))))

(define-button-type 'emms-ui-album-button
  'follow-link t
  'action #'emms-ui-albums-show-tracks)

(defun emms-ui-albums--insert-row (albums cell-width text-width)
  "Insert ALBUMS using CELL-WIDTH and TEXT-WIDTH."
  (cl-loop for album in albums for index from 0
           for image = (emms-ui-albums--cover album)
           do (insert
               (propertize
                " " 'display
                `(space :align-to ,(+ 2 (* index cell-width)))))
           do (insert-text-button
               (if image " " "[No cover]")
               'type 'emms-ui-album-button
               'emms-ui-album (cdr album)
               'emms-ui-track (cadr album)
               'display image
               'help-echo (format "Open tracks: %s" (car album))))
  (insert "\n")
  (dolist (property '(info-album info-artist))
    (cl-loop for album in albums for index from 0
             for track = (cadr album)
             for value = (if (eq property 'info-album)
                             (car album)
                           (emms-ui--field track property))
             do (insert
                 (propertize
                  " " 'display
                  `(space :align-to ,(+ 2 (* index cell-width)))))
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

(defun emms-ui-albums-show-tracks (&optional button)
  "Show the album at point or BUTTON as a filter in the track table."
  (interactive)
  (let* ((tracks (if button (button-get button 'emms-ui-album)
                   (emms-ui-albums--album-at-point)))
         (album (emms-ui--field (car tracks) 'info-album)))
    (emms-ui-tracks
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

(defun emms-ui-albums--move-row (count)
  "Move COUNT rows in the album grid."
  (let ((step (* count emms-ui-albums--columns)))
    (if (> step 0)
        (forward-button step t t)
      (backward-button (- step) t t))))

(defun emms-ui-albums--render (&optional preserve-position)
  "Render the album grid, preserving point when PRESERVE-POSITION is non-nil."
  (let* ((window (get-buffer-window (current-buffer) t))
         (char-width (frame-char-width (window-frame window)))
         (gap (* 3 char-width))
         (columns (max 1 (/ (+ (window-body-width window t) gap)
                            (+ emms-ui-album-cover-size gap))))
         (text-width (ceiling emms-ui-album-cover-size char-width))
         (cell-width (+ text-width 3))
         (albums (emms-ui-albums--visible))
         (track (and preserve-position
                     (get-text-property (point) 'emms-ui-track)))
         (inhibit-read-only t))
    (setq emms-ui-albums--columns columns
          header-line-format
          (format " Albums · %d · %s%s%s    / filter  s sort  RET play  v tracks  N now"
                  (length albums) emms-ui-albums--sort
                  (if emms-ui-albums--descending " ↓" " ↑")
                  (if (string-empty-p emms-ui--filter)
                      "" (format " · %s" emms-ui--filter))))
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
  "RET" #'emms-ui-albums-play
  "n" #'forward-button "p" #'backward-button
  "<right>" #'forward-button "<left>" #'backward-button
  "<down>" (lambda () (interactive) (emms-ui-albums--move-row 1))
  "<up>" (lambda () (interactive) (emms-ui-albums--move-row -1))
  "a" #'emms-ui-albums-add "v" #'emms-ui-albums-show-tracks
  "/" #'emms-ui-filter "C-c C-k" #'emms-ui-clear-filter
  "s" #'emms-ui-albums-sort "S" #'emms-ui-albums-reverse-sort
  "t" #'emms-ui-tracks "N" #'emms-ui-now-playing
  "g" #'emms-ui-refresh "q" #'quit-window)

(define-derived-mode emms-ui-albums-mode special-mode "EMMS-Albums"
  "Major mode for the responsive EMMS album grid."
  (setq-local truncate-lines t
              emms-ui--refresh-function #'emms-ui-albums--render)
  (add-hook 'window-size-change-functions #'emms-ui--window-resized nil t))

;;;###autoload
(defun emms-ui-albums ()
  "Open the responsive EMMS album grid."
  (interactive)
  (switch-to-buffer (get-buffer-create emms-ui-albums-buffer-name))
  (unless (derived-mode-p 'emms-ui-albums-mode) (emms-ui-albums-mode))
  (emms-ui-refresh))

;;;; Tracks

(defconst emms-ui--column-specs
  '((status "" 2) (info-title "Title" 30)
    (info-playing-time "Time" 7) (info-artist "Artist" 22)
    (info-albumartist "Album Artist" 22) (info-album "Album" 28)
    (info-genre "Genre" 14) (info-year "Year" 6)
    (info-tracknumber "#" 5) (info-discnumber "Disc" 5)
    (info-composer "Composer" 22) (play-count "Plays" 7)
    (last-played "Last Played" 13) (name "Path" 45)))
(defvar-local emms-ui-tracks--visible nil)
(defvar-local emms-ui-tracks--columns nil)

(defun emms-ui-tracks--display-value (track property)
  "Format TRACK's PROPERTY for the table."
  (pcase property
    ('status (if (eq track (emms-playlist-current-selected-track))
                 (if emms-player-paused-p "⏸" "▶") ""))
    ('info-playing-time
     (emms-playing-time-format-time
      (or (emms-track-get track property) 0)))
    ('last-played
     (if-let* ((time (emms-track-get track property)))
         (emms-last-played-format-date time) ""))
    (_ (emms-ui--field track property))))

(defun emms-ui-tracks--less (property a b)
  "Compare table entries A and B by PROPERTY."
  (if (memq property '(info-playing-time info-tracknumber
                                          info-discnumber play-count))
      (< (string-to-number
          (format "%s" (emms-track-get (car a) property 0)))
         (string-to-number
          (format "%s" (emms-track-get (car b) property 0))))
    (emms-string< (emms-ui--field (car a) property)
                  (emms-ui--field (car b) property))))

(defun emms-ui-tracks--format (property)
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
            (apply-partially #'emms-ui-tracks--less property)))))

(defun emms-ui-tracks--refresh (&optional preserve-position)
  "Refresh the track table, preserving its row when PRESERVE-POSITION is non-nil."
  (let* ((tracks (hash-table-values (emms-filters-last-search-cache)))
         (tracks (if emms-ui--filter-function
                     (seq-filter emms-ui--filter-function tracks)
                   tracks))
         (selected (emms-playlist-current-selected-track)))
    (setq emms-ui-tracks--visible tracks
          tabulated-list-format
          (vconcat (mapcar #'emms-ui-tracks--format
                           emms-ui-tracks--columns))
          tabulated-list-entries
          (mapcar
           (lambda (track)
             (list track
                   (vconcat
                    (mapcar
                     (lambda (property)
                       (let ((value (emms-ui-tracks--display-value
                                     track property)))
                         (if (eq track selected)
                             (propertize value 'face 'bold)
                           value)))
                     emms-ui-tracks--columns))))
           tracks)
          header-line-format
          (format " %s · %d songs%s    / filter  s sort  C columns  RET play  N now"
                  "Songs" (length tracks)
                  (if (string-empty-p emms-ui--filter)
                      "" (format " · %s" emms-ui--filter))))
    (tabulated-list-init-header)
    (tabulated-list-print preserve-position)))

(defun emms-ui-tracks-play ()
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

(defun emms-ui-tracks-add ()
  "Add the table row at point to the EMMS playlist."
  (interactive)
  (emms-source-add #'mapc #'emms-playlist-insert-track
                   (list (tabulated-list-get-id))))

(defun emms-ui-tracks-play-album ()
  "Play the album containing the table row at point."
  (interactive)
  (let* ((track (tabulated-list-get-id))
         (album (seq-find (lambda (item) (memq track (cdr item)))
                          (emms-ui-albums--data))))
    (emms-source-play #'mapc #'emms-playlist-insert-track (cdr album))))

(defun emms-ui-tracks-configure-columns ()
  "Choose the current table's EMMS property columns."
  (interactive)
  (let ((properties
         (delete-dups
          (append (mapcar #'car emms-ui--column-specs)
                  (cl-mapcan (lambda (track) (mapcar #'car (cdr track)))
                             emms-ui-tracks--visible)))))
    (setq emms-ui-tracks--columns
          (mapcar #'intern
                  (completing-read-multiple
                   "Columns: " properties nil t nil nil
                   (mapconcat #'symbol-name emms-ui-tracks--columns ","))))
    (emms-ui-refresh)))

(defvar-keymap emms-ui-tracks-mode-map
  :parent tabulated-list-mode-map
  "RET" #'emms-ui-tracks-play "a" #'emms-ui-tracks-add
  "A" #'emms-ui-tracks-play-album
  "/" #'emms-ui-filter "C-c C-k" #'emms-ui-clear-filter
  "s" #'tabulated-list-sort "C" #'emms-ui-tracks-configure-columns
  "N" #'emms-ui-now-playing "g" #'emms-ui-refresh "q" #'quit-window)

(define-derived-mode emms-ui-tracks-mode tabulated-list-mode "EMMS-Tracks"
  "Major mode for the configurable EMMS track table."
  (setq-local emms-ui--refresh-function #'emms-ui-tracks--refresh
              emms-ui-tracks--columns emms-ui-track-columns
              tabulated-list-padding 1))

;;;###autoload
(defun emms-ui-tracks (&optional filter-label filter-function)
  "Open the track table, optionally applying FILTER-FUNCTION labeled FILTER-LABEL."
  (interactive)
  (switch-to-buffer (get-buffer-create emms-ui-tracks-buffer-name))
  (unless (derived-mode-p 'emms-ui-tracks-mode) (emms-ui-tracks-mode))
  (when filter-function
    (setq emms-ui--filter filter-label
          emms-ui--filter-function filter-function))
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
   (list (or (alist-get last-command-event
                        '((?c . cover) (?m . metadata)
                          (?l . lyrics) (?p . playlist)))
             (intern (completing-read
                      "View: " '(cover metadata lyrics playlist) nil t)))))
  (setq emms-ui-now--view view)
  (emms-ui-refresh))

(defun emms-ui-now--metadata (track)
  "Insert TRACK metadata from EMMS into the current buffer."
  (insert (propertize "Metadata\n\n" 'face 'bold))
  (dolist (entry emms-ui-now-playing-metadata)
    (when-let* ((raw (emms-track-get track (cdr entry))))
      (insert (propertize (concat (car entry) ": ") 'face 'shadow)
              (pcase (cdr entry)
                ('info-playing-time (emms-playing-time-format-time raw))
                ('last-played (emms-last-played-format-date raw))
                (_ (format "%s" raw)))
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
  "Return TRACK artwork spanning at most MAX-ROWS in WIDTH of WINDOW."
  (when (display-graphic-p)
    (when-let* ((file (emms-browser-get-cover-from-path
                       (emms-track-name track) 'large)))
      (let* ((char-width (frame-char-width (window-frame window)))
             (row-height (image-slice-default-font-height window))
             (target (min emms-ui-now-playing-cover-max-size
                          (* (- width 2) char-width)
                          (* max-rows row-height)))
             (count (max 1 (min max-rows
                                (round target row-height))))
             (rows (make-list count ""))
             (layout (image-slice-measure-row-metrics
                      rows row-height window))
             (size (image-slice-source-height layout))
             (image (create-image file nil nil :width size :height size))
             (prefix (make-string
                      (max 0 (/ (- width (ceiling size char-width)) 2))
                      ?\s)))
        (cons prefix (image-slice-rows image layout))))))

(defun emms-ui-now--progress (track width)
  "Return TRACK's interactive progress bar in WIDTH."
  (let* ((duration (or (emms-track-get track 'info-playing-time) 0))
         (time (min duration (max 0 (floor emms-playing-time))))
         (bar-width (max 8 (- width 16)))
         (filled (if (> duration 0)
                     (round (* bar-width time) duration) 0)))
    (concat
     (emms-playing-time-format-time time) " "
     (apply #'concat
            (cl-loop for index from 0 below bar-width
                     collect
                     (propertize
                      (if (< index filled) "━" "─")
                      'face (if (< index filled) 'success 'shadow)
                      'mouse-face 'highlight
                      'keymap emms-ui-now-progress-map
                      'emms-ui-seek-fraction (/ (float (1+ index)) bar-width))))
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
  (emms-ui-refresh t))

(defvar-keymap emms-ui-now-progress-map
  "RET" #'emms-ui-now-playing-seek
  "<mouse-1>" (lambda (event)
                (interactive "e")
                (mouse-set-point event)
                (emms-ui-now-playing-seek)))

(defun emms-ui-now--controls (width)
  "Return centered EMMS playback controls in WIDTH."
  (with-temp-buffer
    (insert (make-string (max 0 (/ (- width 17) 2)) ?\s))
    (dolist (control
             `(("⤨" ,#'emms-ui-now-playing-toggle-random ,emms-random-playlist)
               ("◀" ,#'emms-previous nil)
               (,(if (and emms-player-playing-p (not emms-player-paused-p))
                     "⏸" "▶") ,#'emms-pause t)
               ("▶" ,#'emms-next nil)
               ("↻" ,#'emms-ui-now-playing-toggle-repeat
                ,emms-repeat-playlist)))
      (insert-text-button
       (car control) 'type 'emms-ui-button
       'emms-ui-command (cadr control)
       'face (and (caddr control) 'bold))
      (insert "  "))
    (buffer-string)))

(defun emms-ui-now--cover-lines (track width)
  "Return song information and controls for TRACK in WIDTH."
  (append
   (mapcar (lambda (line) (emms-ui-now--center line width 'bold))
           (string-lines
            (string-fill (emms-ui--field track 'info-title) width)))
   (mapcar (lambda (line) (emms-ui-now--center line width))
           (string-lines
            (string-fill (emms-ui--field track 'info-album) width)))
   (mapcar (lambda (line) (emms-ui-now--center line width 'shadow))
           (string-lines
            (string-fill (emms-ui--field track 'info-artist) width)))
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
    (insert (propertize
             "Now Playing    [c cover] [m metadata] [l lyrics] [p playlist] [q quit]\n\n"
             'face 'shadow))
    (setq emms-ui-now--progress-start nil emms-ui-now--progress-end nil)
    (pcase emms-ui-now--view
      ('cover
       (if track
           (let* ((lines (emms-ui-now--cover-lines track width))
                  (cover (emms-ui-now--cover
                          track window width
                          (max 1 (- (window-body-height window)
                                    2 (length lines))))))
             (if cover
                 (dolist (slice (cdr cover))
                   (insert (car cover) slice (image-slice-newline)))
               (insert (emms-ui-now--center "[No cover]" width 'shadow) "\n"))
             (dolist (line lines)
               (if (eq line :progress)
                   (progn
                     (setq emms-ui-now--progress-start (copy-marker (point)))
                     (insert (emms-ui-now--progress track width))
                     (setq emms-ui-now--progress-end (copy-marker (point))))
                 (insert line))
               (insert "\n")))
         (insert "Nothing is selected.\n")))
      ('metadata
       (if track (emms-ui-now--metadata track)
         (insert "Nothing is selected.\n")))
      ('lyrics
       (if track (emms-ui-now--insert-lyrics track)
         (insert "Nothing is selected.\n")))
      ('playlist (emms-ui-now--playlist)))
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
  "RET" #'push-button "SPC" #'emms-pause
  "<left>" #'emms-seek-backward "<right>" #'emms-seek-forward
  "[" #'emms-seek-backward "]" #'emms-seek-forward
  "<" #'emms-previous ">" #'emms-next
  "r" #'emms-ui-now-playing-toggle-random
  "R" #'emms-ui-now-playing-toggle-repeat
  "c" #'emms-ui-now-playing-view "m" #'emms-ui-now-playing-view
  "l" #'emms-ui-now-playing-view "p" #'emms-ui-now-playing-view
  "g" #'emms-ui-refresh "q" #'emms-ui-now-playing-quit)

(define-derived-mode emms-ui-now-playing-mode special-mode "EMMS-Now"
  "Major mode for the EMMS Now Playing page."
  (setq-local truncate-lines nil line-spacing 0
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
  (dolist (name (list emms-ui-tracks-buffer-name
                      emms-ui-now-playing-buffer-name))
    (when-let* ((buffer (get-buffer name))
                ((get-buffer-window buffer t)))
      (with-current-buffer buffer (emms-ui-refresh t)))))

(dolist (hook '(emms-player-started-hook emms-player-paused-hook
					                     emms-player-stopped-hook emms-player-finished-hook
					                     emms-playlist-selection-changed-hook))
  (add-hook hook #'emms-ui--player-event))

(defvar-keymap emms-ui-command-map
  "a" #'emms-ui-albums "t" #'emms-ui-tracks
  "n" #'emms-ui-now-playing "SPC" #'emms-pause
  ">" #'emms-next "<" #'emms-previous
  "r" #'emms-toggle-random-playlist "R" #'emms-toggle-repeat-playlist)

(defvar emms-ui-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c e") emms-ui-command-map)
    map)
  "Keymap used by `emms-ui-mode'.")

;;;###autoload
(define-minor-mode emms-ui-mode
  "Globally bind the `emms-ui' command map below `C-c e'."
  :global t :group 'emms-ui :lighter "" :keymap emms-ui-mode-map)

;;;###autoload
(defalias 'emms-ui #'emms-ui-albums "Open the primary EMMS album view.")

(provide 'emms-ui)
;;; emms-ui.el ends here
