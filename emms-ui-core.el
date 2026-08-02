;;; emms-ui-core.el --- Shared data and helpers for emms-ui -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: emms-ui contributors
;; Keywords: multimedia, music
;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Shared library access, filtering, album aggregation, artwork loading,
;; playlist operations, and LRC parsing for emms-ui.

;;; Code:

(require 'button)
(require 'cl-lib)
(require 'emms)
(require 'emms-browser)
(require 'emms-cache)
(require 'emms-playing-time)
(require 'emms-playlist-sort)
(require 'seq)
(require 'subr-x)
(require 'svg)
(require 'text-property-search)

(defgroup emms-ui nil
  "An iTunes-inspired interface for EMMS."
  :group 'emms
  :prefix "emms-ui-")

(defface emms-ui-title
  '((t :inherit variable-pitch :height 1.45 :weight bold))
  "Face used for view titles."
  :group 'emms-ui)

(defface emms-ui-album-title
  '((t :inherit variable-pitch :weight semibold))
  "Face used for album titles."
  :group 'emms-ui)

(defface emms-ui-artist
  '((t :inherit shadow))
  "Face used for artist names."
  :group 'emms-ui)

(defface emms-ui-muted
  '((t :inherit shadow))
  "Face used for secondary information."
  :group 'emms-ui)

(defface emms-ui-accent
  '((t :inherit success :weight semibold))
  "Face used for active controls and status."
  :group 'emms-ui)

(defface emms-ui-button
  '((t :inherit button :weight semibold))
  "Face used for playback controls."
  :group 'emms-ui)

(defface emms-ui-progress-filled
  '((t :inherit success))
  "Face used for the played part of the progress bar."
  :group 'emms-ui)

(defface emms-ui-progress-empty
  '((t :inherit shadow))
  "Face used for the unplayed part of the progress bar."
  :group 'emms-ui)

(defface emms-ui-current-lyric
  '((t :inherit highlight :weight bold :extend t))
  "Face used for the current lyric line."
  :group 'emms-ui)

(defface emms-ui-current-track
  '((t :inherit highlight :weight semibold :extend t))
  "Face used for the current track."
  :group 'emms-ui)

(defcustom emms-ui-hide-missing-files t
  "Whether library views omit cached files that no longer exist."
  :type 'boolean
  :group 'emms-ui)

(defcustom emms-ui-cache-directory
  (expand-file-name "emms-ui/" emms-directory)
  "Directory in which EMMS UI stores generated artwork."
  :type 'directory
  :group 'emms-ui)

(defcustom emms-ui-auto-extract-covers t
  "Whether to extract missing embedded artwork asynchronously with FFmpeg."
  :type 'boolean
  :group 'emms-ui)

(defcustom emms-ui-ffmpeg-program "ffmpeg"
  "FFmpeg executable used to extract embedded artwork."
  :type 'string
  :group 'emms-ui)

(defcustom emms-ui-cover-extract-concurrency 2
  "Maximum number of simultaneous artwork extraction processes."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-cover-extract-size 900
  "Maximum width and height of extracted artwork, in pixels."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-filter-field-alist
  '(("title" . title)
    ("track" . title)
    ("artist" . artist)
    ("albumartist" . album-artist)
    ("album-artist" . album-artist)
    ("album" . album)
    ("genre" . genre)
    ("year" . year)
    ("path" . path)
    ("lyrics" . lyrics))
  "Names accepted before a colon in filter queries."
  :type '(alist :key-type string :value-type symbol)
  :group 'emms-ui)

(cl-defstruct (emms-ui-album
               (:constructor emms-ui--make-album))
  "An album aggregated from EMMS tracks."
  key title artist year genre tracks duration)

(cl-defstruct (emms-ui-lyric-line
               (:constructor emms-ui--make-lyric-line))
  "One parsed lyric line."
  time text)

(defvar-local emms-ui--refresh-function nil
  "Function used to refresh the current EMMS UI buffer.")

(defvar-local emms-ui--artwork-refresh-function nil
  "Function used for an artwork-only refresh of the current EMMS UI buffer.")

(defvar-local emms-ui--filter-query ""
  "Active filter query in the current EMMS UI buffer.")

(defvar-local emms-ui--filter-tokens nil
  "Parsed value of `emms-ui--filter-query'.")

(defvar emms-ui--cover-queue nil)
(defvar emms-ui--cover-active 0)
(defvar emms-ui--cover-pending (make-hash-table :test #'equal))
(defvar emms-ui--cover-failed (make-hash-table :test #'equal))
(defvar emms-ui--refresh-timer nil)
(defvar emms-ui--artwork-refresh-timer nil)

(defun emms-ui--string (value &optional fallback)
  "Return VALUE as a display string, or FALLBACK when it is empty."
  (let ((value (cond
                ((stringp value) value)
                ((numberp value) (number-to-string value))
                ((null value) nil)
                (t (format "%s" value)))))
    (if (and value (not (string-empty-p value)))
        value
      (or fallback ""))))

(defun emms-ui-track-title (track)
  "Return a useful title for TRACK."
  (emms-ui--string
   (emms-track-get track 'info-title)
   (file-name-base (emms-track-name track))))

(defun emms-ui-track-artist (track)
  "Return the artist for TRACK."
  (emms-ui--string (emms-track-get track 'info-artist) "Unknown Artist"))

(defun emms-ui-track-album (track)
  "Return the album name for TRACK."
  (emms-ui--string (emms-track-get track 'info-album) "Unknown Album"))

(defun emms-ui-library-tracks ()
  "Return file tracks from the active EMMS cache in deterministic order."
  (when (and (= (hash-table-count emms-cache-db) 0)
             (file-readable-p emms-cache-file))
    (emms-cache-restore))
  (seq-sort
   #'emms-sort-track-name-less-p
   (seq-filter
    (lambda (track)
      (and (emms-track-p track)
           (or (not (emms-track-file-p track))
               (not emms-ui-hide-missing-files)
               (file-exists-p (emms-track-name track)))))
    (hash-table-values emms-cache-db))))

(defun emms-ui--album-key-for-track (track)
  "Return the album identity key for TRACK."
  (let* ((album (emms-ui-track-album track))
         (album-artist (emms-track-get track 'info-albumartist))
         (directory (and (eq (emms-track-type track) 'file)
                         (file-name-directory (emms-track-name track)))))
    (concat album "\0" (emms-ui--string (or album-artist directory)
                                        (emms-ui-track-artist track)))))

(defun emms-ui-build-albums (&optional tracks)
  "Aggregate TRACKS into `emms-ui-album' objects.

When TRACKS is nil, use `emms-ui-library-tracks'."
  (mapcar
   (lambda (group)
     (pcase-let* ((`(,key . ,group-tracks) group)
                  (track (car group-tracks))
                  (album-tracks
                   (seq-sort #'emms-sort-natural-order-less-p group-tracks))
                  (album-artist
                   (emms-ui--string
                    (emms-track-get track 'info-albumartist)))
                  (artists
                   (and (string-empty-p album-artist)
                        (seq-uniq
                         (mapcar #'emms-ui-track-artist album-tracks)))))
       (emms-ui--make-album
        :key key
        :title (emms-ui-track-album track)
        :artist (if (string-empty-p album-artist)
                    (if (cdr artists) "Various Artists" (car artists))
                  album-artist)
        :year (emms-ui--string (emms-track-get-year track))
        :genre (emms-ui--string (emms-track-get track 'info-genre))
        :tracks album-tracks
        :duration (cl-loop for item in album-tracks
                           sum (emms-track-get item 'info-playing-time 0)))))
   (seq-group-by #'emms-ui--album-key-for-track
                 (or tracks (emms-ui-library-tracks)))))

(defun emms-ui-album-for-track (track &optional tracks)
  "Return the album containing TRACK.

TRACKS can provide a smaller library scope."
  (let ((key (emms-ui--album-key-for-track track)))
    (seq-find (lambda (album)
                (equal key (emms-ui-album-key album)))
              (emms-ui-build-albums (or tracks (emms-ui-library-tracks))))))

(defun emms-ui-parse-filter (query)
  "Parse field-aware filter QUERY.

Terms are ANDed.  Prefix a term with `-' to negate it.  Quoted values
are accepted, for example `artist:Aimer album:\"Brave Shine\"'."
  (mapcar
   (lambda (raw)
     (let* ((negative (and (> (length raw) 1)
                           (string-prefix-p "-" raw)))
            (term (if negative (substring raw 1) raw))
            field value)
       (if (string-match (rx string-start
                             (group (+ (not (any ":")))) ":"
                             (group (* nonl)) string-end)
                         term)
           (let ((candidate
                  (alist-get (downcase (match-string 1 term))
                             emms-ui-filter-field-alist nil nil #'string=)))
             (if candidate
                 (setq field candidate
                       value (match-string 2 term))
               (setq value term)))
         (setq value term))
       (list :negative negative
             :field field
             :value (downcase value))))
   (split-string-shell-command (or query ""))))

(defun emms-ui-matches-filter-p (item tokens)
  "Return non-nil when track or album ITEM satisfies parsed filter TOKENS."
  (let* ((album-p (emms-ui-album-p item))
         (album-tracks (and album-p (emms-ui-album-tracks item))))
    (cl-every
     (lambda (token)
       (let* ((field (plist-get token :field))
              (needle (plist-get token :value))
              (values
               (if album-p
                   (pcase field
                     ('title (mapcar #'emms-ui-track-title album-tracks))
                     ((or 'artist 'album-artist)
                      (list (emms-ui-album-artist item)))
                     ('album (list (emms-ui-album-title item)))
                     ('genre (list (emms-ui-album-genre item)))
                     ('year (list (emms-ui-album-year item)))
                     ('path (mapcar #'emms-track-name album-tracks))
                     ('lyrics
                      (mapcar (lambda (track)
                                (emms-track-get track 'info-lyrics))
                              album-tracks))
                     (_ (append
                         (list (emms-ui-album-title item)
                               (emms-ui-album-artist item)
                               (emms-ui-album-genre item)
                               (emms-ui-album-year item))
                         (mapcar #'emms-ui-track-title
                                 album-tracks))))
                 (pcase field
                   ('title (list (emms-ui-track-title item)))
                   ('artist (list (emms-track-get item 'info-artist)
                                  (emms-track-get item 'info-albumartist)))
                   ('album-artist
                    (list (emms-track-get item 'info-albumartist)))
                   ('album (list (emms-track-get item 'info-album)))
                   ('genre (list (emms-track-get item 'info-genre)))
                   ('year (list (emms-track-get-year item)))
                   ('path (list (emms-track-name item)))
                   ('lyrics (list (emms-track-get item 'info-lyrics)))
                   (_ (list (emms-ui-track-title item)
                            (emms-track-get item 'info-artist)
                            (emms-track-get item 'info-albumartist)
                            (emms-track-get item 'info-album)
                            (emms-track-get item 'info-genre)
                            (emms-track-get-year item)
                            (emms-track-name item))))))
              (matched
               (seq-some
                (lambda (value)
                  (and value
                       (string-search needle
                                      (downcase (emms-ui--string value)))))
                values)))
         (if (plist-get token :negative) (not matched) matched)))
     tokens)))

(defun emms-ui--album-sort-value (album field)
  "Return ALBUM's sortable value for FIELD."
  (pcase field
    ('artist (emms-ui-album-artist album))
    ('year (string-to-number (emms-ui-album-year album)))
    ('tracks (length (emms-ui-album-tracks album)))
    ('duration (emms-ui-album-duration album))
    (_ (emms-ui-album-title album))))

(defun emms-ui-sort-albums (albums field &optional descending)
  "Return ALBUMS sorted by FIELD, optionally DESCENDING."
  (seq-sort
   (lambda (a b)
     (let* ((raw-a (emms-ui--album-sort-value a field))
            (raw-b (emms-ui--album-sort-value b field))
            (numeric (and (numberp raw-a) (numberp raw-b)))
            (value-a (if numeric raw-a
                       (emms-ui--string raw-a)))
            (value-b (if numeric raw-b
                       (emms-ui--string raw-b))))
       (if (equal value-a value-b)
           (emms-string<
            (concat (emms-ui-album-title a) (emms-ui-album-artist a))
            (concat (emms-ui-album-title b) (emms-ui-album-artist b)))
         (if numeric
             (if descending (< value-b value-a) (< value-a value-b))
           (if descending
               (emms-string< value-b value-a)
             (emms-string< value-a value-b))))))
   albums))

(defun emms-ui--cover-cache-file (album)
  "Return the generated artwork filename for ALBUM."
  (expand-file-name
   (concat (md5 (emms-ui-album-key album)) ".jpg")
   (expand-file-name "covers/" emms-ui-cache-directory)))

(defun emms-ui-cover-for-album (album)
  "Return generated or EMMS Browser artwork for ALBUM."
  (or (let ((file (emms-ui--cover-cache-file album)))
        (and (file-readable-p file) file))
      (when-let* ((track (seq-find #'emms-track-file-p
                                   (emms-ui-album-tracks album)))
                  (path (emms-track-name track)))
        (or (emms-browser-get-cover-from-path path 'medium)
            (let ((emms-browser-covers-file-extensions
                   (cons "webp" emms-browser-covers-file-extensions)))
              (car (funcall emms-browser-thumbnail-filter
                            (file-name-directory path))))))))

(defun emms-ui--schedule-refresh (&optional artwork)
  "Coalesce refreshes of visible EMMS UI buffers.

When ARTWORK is non-nil, use their artwork-only refresh functions."
  (let ((timer-variable (if artwork
                            'emms-ui--artwork-refresh-timer
                          'emms-ui--refresh-timer))
        (function-variable (if artwork
                               'emms-ui--artwork-refresh-function
                             'emms-ui--refresh-function)))
    (unless (timerp (symbol-value timer-variable))
      (set timer-variable
           (run-with-idle-timer
            0.15 nil
            (lambda ()
              (set timer-variable nil)
              (dolist (buffer (buffer-list))
                (when (get-buffer-window buffer t)
                  (when-let* ((function
                               (buffer-local-value function-variable buffer)))
                    (with-current-buffer buffer
                      (funcall function t)))))))))))

(defun emms-ui--cover-process-finished (process key output temporary error-buffer)
  "Handle artwork PROCESS completion for KEY and OUTPUT.

TEMPORARY is the partial image and ERROR-BUFFER captured FFmpeg errors."
  (cl-decf emms-ui--cover-active)
  (remhash key emms-ui--cover-pending)
  (let ((success (and (= (process-exit-status process) 0)
                      (file-exists-p temporary)
                      (> (file-attribute-size (file-attributes temporary)) 0))))
    (if success
        (progn
          (rename-file temporary output t)
          (remhash key emms-ui--cover-failed)
          (emms-ui--schedule-refresh t))
      (puthash key t emms-ui--cover-failed)
      (when (file-exists-p temporary)
        (delete-file temporary))))
  (when (buffer-live-p error-buffer)
    (kill-buffer error-buffer))
  (emms-ui--pump-cover-queue))

(defun emms-ui--start-cover-process (album)
  "Start extracting embedded artwork for ALBUM."
  (let* ((key (emms-ui-album-key album))
         (track (seq-find
                 (lambda (candidate)
                   (and (emms-track-file-p candidate)
                        (file-readable-p (emms-track-name candidate))))
                 (emms-ui-album-tracks album)))
         (output (emms-ui--cover-cache-file album))
         (temporary (concat (file-name-sans-extension output) ".part.jpg"))
         (program (executable-find emms-ui-ffmpeg-program)))
    (if (not (and track program))
        (progn
          (remhash key emms-ui--cover-pending)
          (puthash key t emms-ui--cover-failed))
      (make-directory (file-name-directory output) t)
      (let* ((error-buffer (generate-new-buffer " *emms-ui-ffmpeg-error*"))
             (command
              (list program "-nostdin" "-v" "error" "-y"
                    "-i" (emms-track-name track)
                    "-map" "0:v:0" "-frames:v" "1" "-update" "1"
                    "-vf" (format "scale='min(%d,iw)':'min(%d,ih)':force_original_aspect_ratio=decrease"
                                  emms-ui-cover-extract-size
                                  emms-ui-cover-extract-size)
                    temporary))
             (process
              (make-process
               :name (format "emms-ui-cover-%s" (substring (md5 key) 0 8))
               :buffer nil
               :stderr error-buffer
               :command command
               :noquery t
               :sentinel
               (lambda (process _event)
                 (when (memq (process-status process) '(exit signal))
                   (emms-ui--cover-process-finished
                    process key output temporary error-buffer))))))
        (cl-incf emms-ui--cover-active)
        (puthash key process emms-ui--cover-pending)))))

(defun emms-ui--pump-cover-queue ()
  "Start queued artwork jobs up to the configured concurrency limit."
  (while (and emms-ui--cover-queue
              (< emms-ui--cover-active
                 (max 1 emms-ui-cover-extract-concurrency)))
    (emms-ui--start-cover-process (pop emms-ui--cover-queue))))

(defun emms-ui-queue-cover (album)
  "Queue extraction of missing embedded artwork for ALBUM."
  (let ((key (emms-ui-album-key album)))
    (when (and emms-ui-auto-extract-covers
               (not (emms-ui-cover-for-album album))
               (not (gethash key emms-ui--cover-pending))
               (not (gethash key emms-ui--cover-failed))
               (executable-find emms-ui-ffmpeg-program))
      (puthash key 'queued emms-ui--cover-pending)
      (setq emms-ui--cover-queue
            (nconc emms-ui--cover-queue (list album)))
      (emms-ui--pump-cover-queue))))

(defun emms-ui--face-color (face attribute fallback)
  "Return FACE ATTRIBUTE, or FALLBACK if it is unspecified."
  (let ((value (face-attribute face attribute nil t)))
    (if (or (not (stringp value))
            (string-prefix-p "unspecified" value))
        fallback
      value)))

(defun emms-ui--placeholder-image (size)
  "Create a theme-aware square placeholder image of SIZE pixels."
  (when (and (display-graphic-p)
             (image-type-available-p 'svg))
    (let* ((background (emms-ui--face-color 'default :background "#20242d"))
           (foreground (emms-ui--face-color 'shadow :foreground "#858b98"))
           (svg (svg-create size size)))
      (svg-rectangle svg 0 0 size size :rx 12 :ry 12 :fill background)
      (svg-circle svg (/ size 2) (/ size 2) (* size 0.27)
                  :fill "none" :stroke foreground
                  :stroke-width (max 2 (/ size 45)))
      (svg-circle svg (/ size 2) (/ size 2) (* size 0.07)
                  :fill foreground)
      (svg-path svg
                (format "M %g %g L %g %g"
                        (* size 0.52) (* size 0.27)
                        (* size 0.72) (* size 0.19))
                :stroke foreground :stroke-width (max 3 (/ size 35)))
      (svg-image svg :ascent 'center))))

(defun emms-ui-image-for-album (album size)
  "Return an image spec for ALBUM at square pixel SIZE."
  (when (display-graphic-p)
    (if-let* ((cover (emms-ui-cover-for-album album)))
        (create-image cover nil nil :width size :height size :ascent 'center)
      (emms-ui--placeholder-image size))))

(defun emms-ui-toggle-repeat ()
  "Cycle repeat mode through off, playlist, and current track."
  (interactive)
  (with-current-emms-playlist
    (cond (emms-repeat-track (emms-toggle-repeat-track))
          (emms-repeat-playlist
           (emms-toggle-repeat-playlist)
           (emms-toggle-repeat-track))
          (t (emms-toggle-repeat-playlist))))
  (emms-ui--schedule-refresh))

(defun emms-ui-parse-lrc (text)
  "Parse LRC or plain lyric TEXT into `emms-ui-lyric-line' objects."
  (let* ((lines (string-lines (or text "")))
         (offset-regexp
          (rx string-start "[offset:"
              (group (? (any "+-")) (+ digit)) "]"))
         (offset
          (or (cl-loop for line in lines
                       when (string-match offset-regexp line)
                       return (/ (string-to-number (match-string 1 line))
                                 1000.0))
              0.0))
         (timestamp-regexp
          (rx "[" (group (+ digit)) ":"
              (group (+ digit) (? "." (+ digit))) "]")))
    (cl-loop
     for line in lines
     append
     (let* ((position 0)
            (times
             (cl-loop while (string-match timestamp-regexp line position)
                      collect (+ (* 60 (string-to-number
                                        (match-string 1 line)))
                                 (string-to-number (match-string 2 line))
                                 offset)
                      do (setq position (match-end 0)))))
       (cond
        (times
         (let ((content
                (string-trim-left
                 (replace-regexp-in-string
                  (rx (or (seq "[" (+ digit) ":"
                               (+ digit) (? "." (+ digit)) "]")
                          (seq "<" (+ digit) ":"
                               (+ digit) (? "." (+ digit)) ">")))
                  "" line))))
           (mapcar (lambda (time)
                     (emms-ui--make-lyric-line :time time :text content))
                   times)))
        ((string-match-p (rx string-start "["
                             (+ (or alpha "-")) ":" (* nonl) "]"
                             (* blank) string-end)
                         line)
         nil)
        (t
         (list (emms-ui--make-lyric-line :time nil :text line))))))))

(defun emms-ui-current-lyric-index (lyrics time)
  "Return the index of the last timed lyric in LYRICS at TIME."
  (cl-position-if
   (lambda (line)
     (and (numberp (emms-ui-lyric-line-time line))
          (<= (emms-ui-lyric-line-time line) time)))
   lyrics :from-end t))

(defun emms-ui-filter (query)
  "Set the current view's filter to QUERY and refresh it."
  (interactive
   (list (read-string "Filter (field:value, -term, quoted values): "
                      emms-ui--filter-query)))
  (setq emms-ui--filter-query query
        emms-ui--filter-tokens (emms-ui-parse-filter query))
  (emms-ui-refresh))

(defun emms-ui-clear-filter ()
  "Clear the current view's filter."
  (interactive)
  (setq emms-ui--filter-query ""
        emms-ui--filter-tokens nil)
  (emms-ui-refresh))

(defun emms-ui-refresh (&optional preserve-position)
  "Refresh the current EMMS UI view.

PRESERVE-POSITION is forwarded to its renderer."
  (interactive (list t))
  (unless (functionp emms-ui--refresh-function)
    (user-error "This buffer has no emms-ui refresh function"))
  (funcall emms-ui--refresh-function preserve-position))

(defun emms-ui-next-item (&optional count)
  "Move to the next EMMS UI item COUNT times."
  (interactive "p")
  (let ((count (or count 1)))
    (if (< count 0)
        (emms-ui-previous-item (- count))
      (dotimes (_ count)
        (when-let* ((match
                     (text-property-search-forward
                      'emms-ui-item nil nil t)))
          (goto-char (prop-match-beginning match)))))))

(defun emms-ui-previous-item (&optional count)
  "Move to the previous EMMS UI item COUNT times."
  (interactive "p")
  (let ((count (or count 1)))
    (if (< count 0)
        (emms-ui-next-item (- count))
      (dotimes (_ count)
        (when-let* ((match
                     (text-property-search-backward
                      'emms-ui-item nil nil t)))
          (goto-char (prop-match-beginning match)))))))

(defun emms-ui-quit-buffer ()
  "Quit the current emms-ui buffer."
  (interactive)
  (quit-window t))

(provide 'emms-ui-core)

;;; emms-ui-core.el ends here
