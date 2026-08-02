;;; emms-ui-now-playing.el --- One-page Now Playing view for emms-ui -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: emms-ui contributors
;; Keywords: multimedia, music

;; This file is not part of GNU Emacs.

;;; Commentary:

;; A single-buffer Now Playing page.  Album-art slices, song information,
;; progress, and controls occupy the left column.  Metadata, synchronized
;; lyrics, or the playlist occupy the right column on the same logical rows.

;;; Code:

(require 'emms-playing-time)
(require 'emms-last-played)
(require 'emms-lyrics)
(require 'image-slice)
(require 'emms-ui-core)

(defcustom emms-ui-now-playing-buffer-name "*EMMS UI Now Playing*"
  "Name of the Now Playing buffer."
  :type 'string
  :group 'emms-ui)

(defcustom emms-ui-now-playing-default-details 'lyrics
  "Details shown in the right column when opening Now Playing."
  :type '(choice (const :tag "Closed" closed)
                 (const :tag "Metadata" metadata)
                 (const :tag "Lyrics" lyrics)
                 (const :tag "Playlist" playlist))
  :group 'emms-ui)

(defcustom emms-ui-now-playing-cover-max-size 560
  "Maximum square artwork size in pixels."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-now-playing-cover-height-ratio 0.64
  "Maximum fraction of the page height occupied by artwork."
  :type 'number
  :group 'emms-ui)

(defcustom emms-ui-now-playing-details-ratio 0.42
  "Fraction of the page width assigned to the right column."
  :type 'number
  :group 'emms-ui)

(defcustom emms-ui-now-playing-progress-width 54
  "Maximum progress bar width in character cells."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-now-playing-center-current-lyric t
  "Whether to keep the current lyric near the window center."
  :type 'boolean
  :group 'emms-ui)

(defcustom emms-ui-now-playing-metadata-properties
  '(("Title" . info-title)
    ("Artist" . info-artist)
    ("Album artist" . info-albumartist)
    ("Album" . info-album)
    ("Track" . info-tracknumber)
    ("Disc" . info-discnumber)
    ("Year" . info-year)
    ("Genre" . info-genre)
    ("Composer" . info-composer)
    ("Duration" . info-playing-time)
    ("Play count" . play-count)
    ("Last played" . last-played)
    ("File" . name))
  "Metadata fields displayed in the right column."
  :type '(alist :key-type string :value-type symbol)
  :group 'emms-ui)

(defcustom emms-ui-now-playing-hidden-metadata-properties
  '(info-lyrics info-mtime info-playing-time-min info-playing-time-sec)
  "Internal metadata omitted from the metadata view."
  :type '(repeat symbol)
  :group 'emms-ui)

(defvar-local emms-ui-now-playing--saved-configuration nil)
(defvar-local emms-ui-now-playing--details-view 'lyrics)
(defvar-local emms-ui-now-playing--progress-start nil)
(defvar-local emms-ui-now-playing--progress-end nil)
(defvar-local emms-ui-now-playing--left-width 0)
(defvar-local emms-ui-now-playing--tick-timer nil)
(defvar-local emms-ui-now-playing--resize-timer nil)
(defvar-local emms-ui-now-playing--last-window-size nil)
(defvar-local emms-ui-now-playing--track-name nil)
(defvar-local emms-ui-now-playing--album nil)
(defvar-local emms-ui-now-playing--lyrics nil)
(defvar-local emms-ui-now-playing--lyrics-track nil)
(defvar-local emms-ui-now-playing--current-lyric-index nil)

(defun emms-ui-now-playing--center-string (text width &optional face)
  "Return TEXT centered in WIDTH columns with optional FACE."
  (let* ((text (if face (propertize text 'face face) text))
         (padding (max 0 (/ (- width (string-width text)) 2))))
    (concat (make-string padding ?\s) text)))

(defun emms-ui-now-playing--wrap-line (line width)
  "Wrap one propertized LINE into strings no wider than WIDTH."
  (if (string-empty-p line)
      (list "")
    (cl-loop with row = ""
             with row-width = 0
             with rows
             for glyph in (string-glyph-split line)
             for glyph-width = (string-width glyph)
             if (and (> row-width 0)
                     (> (+ row-width glyph-width) width))
             do (push row rows)
             and do (setq row glyph
                          row-width glyph-width)
             else do (setq row (concat row glyph)
                          row-width (+ row-width glyph-width))
             finally return (nreverse (cons row rows)))))

(defun emms-ui-now-playing--wrap-lines (string width)
  "Return the propertized lines of STRING wrapped to WIDTH."
  (cl-mapcan (lambda (line)
               (emms-ui-now-playing--wrap-line line width))
             (string-lines string)))

(defun emms-ui-now-playing--center-lines (text width face)
  "Return TEXT wrapped and centered in WIDTH with FACE."
  (mapcar (lambda (line)
            (emms-ui-now-playing--center-string line width face))
          (emms-ui-now-playing--wrap-line text width)))

(defun emms-ui-now-playing-seek-at-point ()
  "Seek to the progress fraction at point."
  (interactive)
  (let ((fraction (get-text-property (point) 'emms-ui-seek-fraction))
        (duration (emms-track-get
                   (emms-playlist-current-selected-track)
                   'info-playing-time 0)))
    (unless (and fraction (> duration 0))
      (user-error "Point is not on the progress bar"))
    (emms-seek-to (* fraction duration))))

(defun emms-ui-now-playing-mouse-seek (event)
  "Seek to the progress position clicked by mouse EVENT."
  (interactive "e")
  (mouse-set-point event)
  (emms-ui-now-playing-seek-at-point))

(defvar-keymap emms-ui-now-playing-progress-map
  :doc "Keymap installed on the Now Playing progress bar."
  "RET" #'emms-ui-now-playing-seek-at-point
  "<mouse-1>" #'emms-ui-now-playing-mouse-seek)

(defun emms-ui-now-playing--progress-string (track width)
  "Return TRACK's interactive progress line for WIDTH columns."
  (let* ((duration (emms-track-get track 'info-playing-time 0))
         (time (min duration (max 0 emms-playing-time)))
         (time-text (emms-playing-time-format-time time))
         (duration-text (emms-playing-time-format-time duration))
         (bar-width
          (max 8 (min emms-ui-now-playing-progress-width
                      (- width (string-width time-text)
                         (string-width duration-text) 4))))
         (fraction (if (> duration 0) (/ (float time) duration) 0.0))
         (filled (round (* bar-width fraction))))
    (with-temp-buffer
      (insert (make-string
               (max 0 (/ (- width bar-width
                            (string-width time-text)
                            (string-width duration-text) 2)
                         2))
               ?\s))
      (insert (propertize time-text 'face 'emms-ui-muted) " ")
      (dotimes (index bar-width)
        (insert
         (propertize
          (if (< index filled) "━" "─")
          'face (if (< index filled)
                    'emms-ui-progress-filled
                  'emms-ui-progress-empty)
          'mouse-face 'highlight
          'help-echo "mouse-1 or RET: seek here"
          'keymap emms-ui-now-playing-progress-map
          'emms-ui-seek-fraction (/ (float (1+ index)) bar-width))))
      (insert " " (propertize duration-text 'face 'emms-ui-muted))
      (buffer-string))))

(define-button-type 'emms-ui-control-button
  'follow-link t
  'action (lambda (button)
            (call-interactively (button-get button 'emms-ui-command))
            (emms-ui--schedule-refresh)))

(defun emms-ui-now-playing--insert-control
    (label command help &optional active)
  "Insert control LABEL invoking COMMAND with HELP text.

ACTIVE gives the control the accent face."
  (insert-text-button
   label
   'type 'emms-ui-control-button
   'emms-ui-command command
   'face (if active 'emms-ui-accent 'emms-ui-button)
   'help-echo help))

(defun emms-ui-now-playing--controls-string (width)
  "Return the centered playback controls for WIDTH columns."
  (let* ((pause-label (if (and emms-player-playing-p
                               (not emms-player-paused-p))
                          "❚❚" "▶"))
         (labels (list "⤨" "◀" pause-label "▶" "↻"))
         (control-width (+ (apply #'+ (mapcar #'string-width labels)) 8)))
    (with-temp-buffer
      (insert (make-string (max 0 (/ (- width control-width) 2)) ?\s))
      (emms-ui-now-playing--insert-control
       "⤨" #'emms-toggle-random-playlist "Toggle shuffle"
       emms-random-playlist)
      (insert "  ")
      (emms-ui-now-playing--insert-control
       "◀" #'emms-previous "Previous track")
      (insert "  ")
      (emms-ui-now-playing--insert-control
       pause-label #'emms-pause "Play or pause" t)
      (insert "  ")
      (emms-ui-now-playing--insert-control
       "▶" #'emms-next "Next track")
      (insert "  ")
      (emms-ui-now-playing--insert-control
       "↻" #'emms-ui-toggle-repeat "Cycle repeat mode"
       (or emms-repeat-playlist
           (with-current-emms-playlist emms-repeat-track)))
      (buffer-string))))

(define-button-type 'emms-ui-details-tab
  'follow-link t
  'action (lambda (button)
            (emms-ui-now-playing--show-details
             (button-get button 'emms-ui-details-view))))

(defun emms-ui-now-playing--insert-details-tab (label view)
  "Insert details tab LABEL for VIEW."
  (insert-text-button
   label
   'type 'emms-ui-details-tab
   'emms-ui-details-view view
   'face (if (eq view emms-ui-now-playing--details-view)
             'emms-ui-accent
           'emms-ui-button)))

(defun emms-ui-now-playing--insert-details-header (width)
  "Insert the details switcher and a separator of WIDTH columns."
  (emms-ui-now-playing--insert-details-tab "× Close" 'closed)
  (insert "   ")
  (emms-ui-now-playing--insert-details-tab "Metadata" 'metadata)
  (insert "   ")
  (emms-ui-now-playing--insert-details-tab "Lyrics" 'lyrics)
  (insert "   ")
  (emms-ui-now-playing--insert-details-tab "Playlist" 'playlist)
  (insert "\n" (propertize (make-string width ?─) 'face 'emms-ui-muted)
          "\n\n"))

(defun emms-ui-now-playing--insert-metadata (track)
  "Insert configured metadata for TRACK."
  (insert (propertize "Metadata\n\n" 'face 'emms-ui-title))
  (dolist (entry emms-ui-now-playing-metadata-properties)
    (let* ((property (cdr entry))
           (raw (emms-track-get track property))
           (value
            (emms-ui--string
             (pcase property
               ('info-playing-time
                (and raw (emms-playing-time-format-time raw)))
               ('last-played
                (and raw (emms-last-played-format-date raw)))
               (_ raw)))))
      (unless (string-empty-p value)
        (insert (propertize (concat (car entry) ": ") 'face 'emms-ui-muted)
                value "\n"))))
  (let* ((known (mapcar #'cdr emms-ui-now-playing-metadata-properties))
         (excluded (append emms-ui-now-playing-hidden-metadata-properties
                           known))
         (other
          (cl-loop for entry in (cdr track)
                   for property = (car-safe entry)
                   when (and (symbolp property)
                             (string-prefix-p "info-" (symbol-name property))
                             (not (memq property excluded))
                             (cdr entry))
                   collect entry)))
    (when other
      (insert "\n" (propertize "Other metadata\n\n"
                                'face 'emms-ui-album-title))
      (dolist (entry (seq-sort-by
                      (lambda (item) (symbol-name (car item)))
                      #'string-lessp other))
        (insert
         (propertize
          (concat
           (capitalize
            (string-replace
             "-" " "
             (string-remove-prefix "info-" (symbol-name (car entry)))))
           ": ")
          'face 'emms-ui-muted)
         (emms-ui--string (cdr entry)) "\n")))))

(defun emms-ui-now-playing--lyrics-for-track (track)
  "Return parsed lyrics for TRACK from the page cache."
  (let ((name (emms-track-name track)))
    (unless (equal name emms-ui-now-playing--lyrics-track)
      (setq emms-ui-now-playing--lyrics-track name
            emms-ui-now-playing--lyrics
            (emms-ui-parse-lrc
             (or (let ((lyrics (emms-track-get track 'info-lyrics)))
                   (and (stringp lyrics)
                        (not (string-empty-p lyrics))
                        lyrics))
                 (when-let* ((file
                              (funcall
                               emms-lyrics-find-lyric-function
                               (concat
                                (file-name-base (emms-track-name track))
                                ".lrc"))))
                   (with-temp-buffer
                     (emms-insert-file-contents file)
                     (buffer-string)))
                 ""))))
    emms-ui-now-playing--lyrics))

(defun emms-ui-now-playing--insert-lyrics (track lyrics current)
  "Insert TRACK's full LYRICS and mark CURRENT line."
  (insert (propertize
           (format "%s\n%s\n\n"
                   (emms-ui-track-title track)
                   (emms-ui-track-artist track))
           'face 'emms-ui-album-title))
  (if (null lyrics)
      (insert (propertize "No lyrics found for this track.\n"
                          'face 'emms-ui-muted))
    (cl-loop for line in lyrics
             for index from 0
             for is-current = (eq index current)
             for start = (point)
             do (insert (if is-current "> " "  ")
                        (emms-ui-lyric-line-text line) "\n")
             do (add-text-properties
                 start (point)
                 (list 'emms-ui-lyric-index index
                       'emms-ui-current-lyric is-current
                       'face (cond (is-current 'emms-ui-current-lyric)
                                   ((and current (< index current))
                                    'emms-ui-muted)))))))

(define-button-type 'emms-ui-playlist-button
  'follow-link t
  'action (lambda (button)
            (emms-ui-now-playing-play-position
             (button-get button 'emms-ui-playlist-position))))

(defun emms-ui-now-playing--insert-playlist ()
  "Insert the current EMMS playlist."
  (let ((entries
         (when (buffer-live-p emms-playlist-buffer)
           (with-current-buffer emms-playlist-buffer
             (save-excursion
               (goto-char (point-min))
               (let (entries)
                 (emms-walk-tracks
                   (push (cons (point) (emms-playlist-track-at)) entries))
                 (nreverse entries))))))
        (current (emms-playlist-current-selected-track)))
    (insert (propertize "Playlist\n\n" 'face 'emms-ui-title))
    (if (null entries)
        (insert (propertize "The current playlist is empty.\n"
                            'face 'emms-ui-muted))
      (cl-loop for (position . track) in entries
               for index from 1
               for selected = (equal current track)
               do (insert-text-button
                   (format "%3s  %s — %s"
                           (if selected "▶" (number-to-string index))
                           (emms-ui-track-title track)
                           (emms-ui-track-artist track))
                   'type 'emms-ui-playlist-button
                   'emms-ui-playlist-position position
                   'emms-ui-item (emms-track-name track)
                   'emms-ui-track track
                   'face (if selected 'emms-ui-current-track nil))
               do (insert "\n")))))

(defun emms-ui-now-playing--details-string (track width)
  "Return the right-column string for TRACK within WIDTH."
  (let* ((view emms-ui-now-playing--details-view)
         (lyrics (and track (eq view 'lyrics)
                      (emms-ui-now-playing--lyrics-for-track track)))
         (current (and lyrics
                       (emms-ui-current-lyric-index
                        lyrics (max 0 emms-playing-time)))))
    (setq emms-ui-now-playing--current-lyric-index current)
    (with-temp-buffer
      (let ((emms-ui-now-playing--details-view view))
        (emms-ui-now-playing--insert-details-header width)
        (if (null track)
            (insert (propertize "Nothing is selected.\n" 'face 'emms-ui-muted))
          (pcase view
            ('metadata (emms-ui-now-playing--insert-metadata track))
            ('playlist (emms-ui-now-playing--insert-playlist))
            (_ (emms-ui-now-playing--insert-lyrics
                track lyrics current))))
        (buffer-string)))))

(defun emms-ui-now-playing--cover-data
    (track window left-width right-lines)
  "Return (PREFIX . SLICES) for TRACK beside RIGHT-LINES.

WINDOW and LEFT-WIDTH define the available album-art area."
  (let ((album (or emms-ui-now-playing--album
                   (setq emms-ui-now-playing--album
                         (emms-ui-album-for-track track)))))
    (when album
      (let* ((frame (window-frame window))
             (char-width (frame-char-width frame))
             (size
              (max 64
                   (min emms-ui-now-playing-cover-max-size
                        (- (* left-width char-width) (* 4 char-width))
                        (floor
                         (* (window-body-height window t)
                            emms-ui-now-playing-cover-height-ratio)))))
             (row-height (image-slice-default-font-height window))
             (row-count (round (/ (float size) row-height)))
             (row-layout
              (image-slice-measure-row-metrics
               (cl-loop repeat row-count
                        collect (or (pop right-lines) ""))
               row-height window))
             (source-height (image-slice-source-height row-layout))
             (cover (emms-ui-cover-for-album album))
             (image (emms-ui-image-for-album album source-height)))
        (unless cover
          (emms-ui-queue-cover album))
        (when image
          (let ((properties
                 (list 'emms-ui-item (emms-track-name track)
                       'emms-ui-track track))
                (prefix
                 (make-string
                  (max 0
                       (/ (- left-width
                             (ceiling
                              (/ (float source-height)
                                 (frame-char-width (window-frame window)))))
                          2))
                  ?\s))
                (slices (image-slice-rows image row-layout)))
            (dolist (slice slices)
              (add-text-properties 0 1 properties slice))
            (cons prefix slices)))))))

(defun emms-ui-now-playing--left-lines (track width has-cover)
  "Return the non-artwork left-column rows for TRACK in WIDTH.

HAS-COVER is non-nil when artwork rows precede the result."
  (if (null track)
      (append
       (emms-ui-now-playing--center-lines
        "Nothing is selected in the EMMS playlist" width 'emms-ui-title)
       (emms-ui-now-playing--center-lines
        "Choose a song from Albums or Songs first." width 'emms-ui-muted))
    (append
     (unless has-cover
       (list (emms-ui-now-playing--center-string
              "[No artwork]" width 'emms-ui-muted)))
     '("")
     (emms-ui-now-playing--center-lines
      (emms-ui-track-title track) width 'emms-ui-title)
     (emms-ui-now-playing--center-lines
      (emms-ui-track-album track) width 'emms-ui-album-title)
     (emms-ui-now-playing--center-lines
      (emms-ui-track-artist track) width 'emms-ui-artist)
     '("" :progress "")
     (list (emms-ui-now-playing--controls-string width)))))

(defun emms-ui-now-playing--focus-current-lyric ()
  "Move the visible window to the current lyric."
  (when (and emms-ui-now-playing-center-current-lyric
             (eq emms-ui-now-playing--details-view 'lyrics))
    (when-let* ((position
                 (text-property-any
                  (point-min) (point-max) 'emms-ui-current-lyric t))
                (window
                 (get-buffer-window emms-ui-now-playing-buffer-name t)))
      (set-window-point window position)
      (save-selected-window
        (select-window window)
        (goto-char position)
        (recenter)))))

(defun emms-ui-now-playing--render (&optional preserve-position)
  "Render the one-page Now Playing view.

When PRESERVE-POSITION is non-nil, retain point where possible."
  (let* ((window (get-buffer-window emms-ui-now-playing-buffer-name t))
         (body-width (window-body-width window))
         (details-open (not (eq emms-ui-now-playing--details-view 'closed)))
         (right-width
          (and details-open
               (floor (* body-width emms-ui-now-playing-details-ratio))))
         (left-width (if details-open (- body-width right-width 3) body-width))
         (right-column (+ left-width 1))
         (track (emms-playlist-current-selected-track))
         (track-name (and track (emms-track-name track)))
         (position (and preserve-position (point))))
    (unless (equal track-name emms-ui-now-playing--track-name)
      (setq emms-ui-now-playing--album nil
            emms-ui-now-playing--lyrics nil
            emms-ui-now-playing--lyrics-track nil))
    (setq emms-ui-now-playing--track-name track-name
          emms-ui-now-playing--left-width left-width
          emms-ui-now-playing--last-window-size
          (cons (window-body-width window) (window-body-height window)))
    (let* ((right-lines
            (and details-open
                 (emms-ui-now-playing--wrap-lines
                  (emms-ui-now-playing--details-string track right-width)
                  right-width)))
           (cover-data
            (and track
                 (emms-ui-now-playing--cover-data
                  track window left-width right-lines)))
           (cover-prefix (car cover-data))
           (cover-slices (cdr cover-data))
           (left-lines
            (emms-ui-now-playing--left-lines
             track left-width (consp cover-slices)))
           (inhibit-read-only t))
      (erase-buffer)
      (insert (propertize
               "Now Playing    [m metadata] [l lyrics] [p playlist] [0 close details] [q quit]\n\n"
               'face 'emms-ui-muted))
      (setq emms-ui-now-playing--progress-start nil
            emms-ui-now-playing--progress-end nil)
      (cl-loop while (or cover-slices left-lines right-lines)
               for cover-row = (consp cover-slices)
               for slice = (pop cover-slices)
               for left = (unless cover-row (pop left-lines))
               for right = (pop right-lines)
               do
          (if cover-row
              (insert cover-prefix slice)
            (if (eq left :progress)
                (progn
                  (setq emms-ui-now-playing--progress-start
                        (copy-marker (point)))
                  (insert (emms-ui-now-playing--progress-string
                           track left-width))
                  (setq emms-ui-now-playing--progress-end
                        (copy-marker (point) t)))
              (when left
                (insert left))))
          (when right
            (insert (propertize
                     " " 'display `(space :align-to ,right-column))
                    (propertize "│ " 'face 'emms-ui-muted)
                    right))
          (insert (if cover-row (image-slice-newline) "\n")))
      (goto-char (min (point-max) (or position (point-min)))))
    (emms-ui-now-playing--focus-current-lyric)))

(defun emms-ui-now-playing--update-progress ()
  "Update the progress portion of the page."
  (when (and (markerp emms-ui-now-playing--progress-start)
             (markerp emms-ui-now-playing--progress-end))
    (let ((track (emms-playlist-current-selected-track))
          (inhibit-read-only t)
          (position (point)))
      (delete-region emms-ui-now-playing--progress-start
                     emms-ui-now-playing--progress-end)
      (goto-char emms-ui-now-playing--progress-start)
      (insert (emms-ui-now-playing--progress-string
               track emms-ui-now-playing--left-width))
      (set-marker emms-ui-now-playing--progress-end (point))
      (goto-char (min position (point-max))))))

(defun emms-ui-now-playing--show-details (view)
  "Switch the right column to VIEW."
  (with-current-buffer emms-ui-now-playing-buffer-name
    (setq emms-ui-now-playing--details-view view)
    (emms-ui-now-playing--render t)))

(defun emms-ui-now-playing-close-details ()
  "Close the right column."
  (interactive)
  (emms-ui-now-playing--show-details 'closed))

(defun emms-ui-now-playing-show-metadata ()
  "Show metadata in the right column."
  (interactive)
  (emms-ui-now-playing--show-details 'metadata))

(defun emms-ui-now-playing-show-lyrics ()
  "Show synchronized lyrics in the right column."
  (interactive)
  (emms-ui-now-playing--show-details 'lyrics))

(defun emms-ui-now-playing-show-playlist ()
  "Show the current playlist in the right column."
  (interactive)
  (emms-ui-now-playing--show-details 'playlist))

(defun emms-ui-now-playing-play-position (position)
  "Select and play the current playlist entry at POSITION."
  (interactive)
  (emms-stop)
  (with-current-emms-playlist
    (emms-playlist-select position))
  (emms-start)
  (emms-ui-now-playing--player-event))

(defun emms-ui-now-playing--tick (buffer)
  "Update progress and lyrics in Now Playing BUFFER."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (emms-ui-now-playing--update-progress)
      (when (and (eq emms-ui-now-playing--details-view 'lyrics)
                 emms-ui-now-playing--lyrics)
        (let ((current
               (emms-ui-current-lyric-index
                emms-ui-now-playing--lyrics
                (max 0 emms-playing-time))))
          (unless (eq current emms-ui-now-playing--current-lyric-index)
            (emms-ui-now-playing--render t)))))))

(defun emms-ui-now-playing--stop-timers ()
  "Stop the page timers."
  (when (timerp emms-ui-now-playing--tick-timer)
    (cancel-timer emms-ui-now-playing--tick-timer)
    (setq emms-ui-now-playing--tick-timer nil))
  (when (timerp emms-ui-now-playing--resize-timer)
    (cancel-timer emms-ui-now-playing--resize-timer)
    (setq emms-ui-now-playing--resize-timer nil)))

(defun emms-ui-now-playing--window-resized (window)
  "Rebuild the page after its WINDOW changes size."
  (when (and (window-live-p window)
             (eq (window-buffer window) (current-buffer)))
    (let ((size (cons (window-body-width window)
                      (window-body-height window))))
      (unless (equal size emms-ui-now-playing--last-window-size)
        (when (timerp emms-ui-now-playing--resize-timer)
          (cancel-timer emms-ui-now-playing--resize-timer))
        (setq emms-ui-now-playing--resize-timer
              (run-at-time
               0.1 nil
               (lambda (buffer)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq emms-ui-now-playing--resize-timer nil)
                     (emms-ui-now-playing--render t))))
               (current-buffer)))))))

(defun emms-ui-now-playing--player-event (&rest _)
  "Refresh the visible Now Playing page after an EMMS event."
  (when-let* ((buffer (get-buffer emms-ui-now-playing-buffer-name))
              ((get-buffer-window buffer t)))
    (with-current-buffer buffer
      (emms-ui-now-playing--render t))))

(defun emms-ui-now-playing-quit ()
  "Close Now Playing and restore the previous window layout."
  (interactive)
  (let ((configuration emms-ui-now-playing--saved-configuration))
    (emms-ui-now-playing--stop-timers)
    (setq emms-ui-now-playing--saved-configuration nil)
    (if (window-configuration-p configuration)
        (set-window-configuration configuration)
      (quit-window))
    (bury-buffer)))

(defvar-keymap emms-ui-now-playing-mode-map
  :doc "Keymap for `emms-ui-now-playing-mode'."
  :parent special-mode-map
  "RET" #'push-button
  "SPC" #'emms-pause
  "<left>" #'emms-seek-backward
  "<right>" #'emms-seek-forward
  "[" #'emms-seek-backward
  "]" #'emms-seek-forward
  "<" #'emms-previous
  ">" #'emms-next
  "r" (lambda ()
        (interactive)
        (emms-toggle-random-playlist)
        (emms-ui--schedule-refresh))
  "R" #'emms-ui-toggle-repeat
  "0" #'emms-ui-now-playing-close-details
  "m" #'emms-ui-now-playing-show-metadata
  "l" #'emms-ui-now-playing-show-lyrics
  "p" #'emms-ui-now-playing-show-playlist
  "g" #'emms-ui-refresh
  "q" #'emms-ui-now-playing-quit)

(define-derived-mode emms-ui-now-playing-mode special-mode "EMMS-Now"
  "Major mode for the one-page emms-ui Now Playing view."
  (setq-local truncate-lines t
              line-spacing 0
              emms-ui--refresh-function #'emms-ui-now-playing--render
              emms-ui--artwork-refresh-function #'emms-ui-now-playing--render)
  (add-hook 'window-size-change-functions
            #'emms-ui-now-playing--window-resized nil t)
  (add-hook 'kill-buffer-hook #'emms-ui-now-playing--stop-timers nil t))

;;;###autoload
(defun emms-ui-now-playing ()
  "Open the single-buffer EMMS Now Playing page."
  (interactive)
  (unless emms-playing-time-mode
    (emms-playing-time-mode 1))
  (let* ((configuration (current-window-configuration))
         (buffer (get-buffer-create emms-ui-now-playing-buffer-name))
         (already-visible (get-buffer-window buffer t)))
    (delete-other-windows)
    (set-window-buffer (selected-window) buffer)
    (with-current-buffer buffer
      (unless (derived-mode-p 'emms-ui-now-playing-mode)
        (emms-ui-now-playing-mode))
      (unless already-visible
        (setq emms-ui-now-playing--saved-configuration configuration))
      (setq emms-ui-now-playing--details-view
            emms-ui-now-playing-default-details)
      (emms-ui-now-playing--render)
      (unless (timerp emms-ui-now-playing--tick-timer)
        (setq emms-ui-now-playing--tick-timer
              (run-at-time 0 1 #'emms-ui-now-playing--tick buffer))))
    (select-window (get-buffer-window buffer t))))

(dolist (hook '(emms-player-started-hook
                emms-player-paused-hook
                emms-player-stopped-hook
                emms-player-finished-hook
                emms-playlist-selection-changed-hook
                emms-player-seeked-functions
                emms-player-time-set-functions))
  (add-hook hook #'emms-ui-now-playing--player-event))

(provide 'emms-ui-now-playing)

;;; emms-ui-now-playing.el ends here
