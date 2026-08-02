;;; emms-ui-tracks.el --- Configurable track table for emms-ui -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: emms-ui contributors
;; Keywords: multimedia, music
;; This file is not part of GNU Emacs.

;;; Commentary:

;; A filterable and sortable track table whose visible EMMS properties are
;; configurable globally or per buffer.

;;; Code:

(require 'tabulated-list)
(require 'emms-last-played)
(require 'emms-ui-core)

(autoload 'emms-ui-now-playing "emms-ui-now-playing" nil t)

(defcustom emms-ui-tracks-buffer-name "*EMMS UI Tracks*"
  "Name of the track table buffer."
  :type 'string
  :group 'emms-ui)

(defcustom emms-ui-track-columns
  '(status title duration artist album genre year)
  "Columns shown by default in the track table.

Entries can name a column in `emms-ui-track-column-definitions', or any
raw EMMS track property such as `info-composer'."
  :type '(repeat symbol)
  :group 'emms-ui)

(defcustom emms-ui-track-column-definitions
  '((status :label "" :width 2 :getter emms-ui-tracks--status :sort nil)
    (title :label "Title" :width 32 :getter emms-ui-track-title :sort string)
    (duration :label "Time" :width 8 :property info-playing-time
              :formatter emms-playing-time-format-time
              :sort number :right-align t)
    (artist :label "Artist" :width 24 :getter emms-ui-track-artist :sort string)
    (album-artist :label "Album Artist" :width 24
                  :getter (lambda (track)
                            (emms-browser-get-track-field track 'info-artist))
                  :sort string)
    (album :label "Album" :width 28 :getter emms-ui-track-album :sort string)
    (genre :label "Genre" :width 15 :property info-genre :sort string)
    (year :label "Year" :width 6 :getter emms-track-get-year
          :sort number :right-align t)
    (track-number :label "#" :width 5 :property info-tracknumber
                  :sort number :right-align t)
    (disc-number :label "Disc" :width 6 :property info-discnumber
                 :sort number :right-align t)
    (composer :label "Composer" :width 24 :property info-composer :sort string)
    (plays :label "Plays" :width 7 :property play-count
           :sort number :right-align t)
    (last-played :label "Last Played" :width 13 :property last-played
                 :formatter emms-last-played-format-date :sort time)
    (path :label "Path" :width 48 :getter emms-track-name :sort string))
  "Definitions of well-known track table columns.

Each value is a plist accepting `:label', `:width', `:getter' or
`:property', `:formatter', `:sort', and `:right-align'."
  :type '(alist :key-type symbol :value-type sexp)
  :group 'emms-ui)

(defvar-local emms-ui-tracks--scope nil)
(defvar-local emms-ui-tracks--title "Songs")
(defvar-local emms-ui-tracks--visible nil)
(defvar-local emms-ui-tracks--columns nil)
(defvar-local emms-ui-tracks--track-map nil)

(defun emms-ui-tracks--status (track)
  "Return a playback indicator for TRACK."
  (if (equal track (emms-playlist-current-selected-track))
      (if emms-player-paused-p "Ⅱ" "▶")
    ""))

(defun emms-ui-tracks--column-definition (column)
  "Return the definition plist for COLUMN."
  (or (alist-get column emms-ui-track-column-definitions)
      (list :label
            (capitalize
             (string-replace
              "-" " " (string-remove-prefix "info-" (symbol-name column))))
            :width 18 :property column :sort 'string)))

(defun emms-ui-tracks--raw-value (track column)
  "Return TRACK's raw value for COLUMN."
  (let* ((definition (emms-ui-tracks--column-definition column))
         (getter (plist-get definition :getter))
         (property (plist-get definition :property)))
    (cond ((functionp getter) (funcall getter track))
          (property (emms-track-get track property))
          (t nil))))

(defun emms-ui-tracks--display-value (track column)
  "Return TRACK's formatted display string for COLUMN."
  (let* ((definition (emms-ui-tracks--column-definition column))
         (formatter (plist-get definition :formatter))
         (raw (emms-ui-tracks--raw-value track column)))
    (emms-ui--string (if (and formatter raw)
                         (funcall formatter raw)
                       raw))))

(defun emms-ui-tracks--sort-value (track column type)
  "Normalize TRACK's COLUMN for sort TYPE."
  (let ((value (emms-ui-tracks--raw-value track column)))
    (pcase type
      ('number (cond ((numberp value) value)
                     ((stringp value) (string-to-number value))
                     (t 0)))
      ('time (if value (float-time value) 0))
      (_ (emms-ui--string value)))))

(defun emms-ui-tracks--entry-less-p (column type a b)
  "Compare table entries A and B by COLUMN of TYPE."
  (let* ((track-a (gethash (car a) emms-ui-tracks--track-map))
         (track-b (gethash (car b) emms-ui-tracks--track-map))
         (value-a (emms-ui-tracks--sort-value track-a column type))
         (value-b (emms-ui-tracks--sort-value track-b column type)))
    (cond ((equal value-a value-b) (string-lessp (car a) (car b)))
          ((numberp value-a) (< value-a value-b))
          (t (emms-string< value-a value-b)))))

(defun emms-ui-tracks--format-column (column)
  "Build one `tabulated-list-format' entry for COLUMN."
  (let* ((definition (emms-ui-tracks--column-definition column))
         (label (or (plist-get definition :label)
                    (symbol-name column)))
         (width (or (plist-get definition :width) 18))
         (sort-type (plist-get definition :sort))
         (sorter (and sort-type
                      (apply-partially #'emms-ui-tracks--entry-less-p
                                       column sort-type)))
         (properties
          (when (plist-get definition :right-align)
            (list :right-align t))))
    (append (list label width sorter) properties)))

(defun emms-ui-tracks--entry (track)
  "Return a tabulated-list entry for TRACK."
  (let* ((id (emms-track-name track))
         (face (and (equal track (emms-playlist-current-selected-track))
                    'emms-ui-current-track))
         (cells
          (mapcar
           (lambda (column)
             (let ((text (emms-ui-tracks--display-value track column)))
               (if face
                   (propertize text 'face face)
                 text)))
           emms-ui-tracks--columns)))
    (puthash id track emms-ui-tracks--track-map)
    (list id (vconcat cells))))

(defun emms-ui-tracks--default-sort-key ()
  "Return a sensible initial table sort key."
  (let* ((column (or (and (memq 'title emms-ui-tracks--columns) 'title)
                     (seq-find
                      (lambda (candidate)
                        (plist-get
                         (emms-ui-tracks--column-definition candidate)
                         :sort))
                      emms-ui-tracks--columns)))
         (definition (and column
                          (emms-ui-tracks--column-definition column))))
    (and definition (cons (plist-get definition :label) nil))))

(defun emms-ui-tracks--mode-line-status ()
  "Return status text for the track table's mode line."
  (concat
   (format "  %s · %d songs" emms-ui-tracks--title
           (length emms-ui-tracks--visible))
   (unless (string-empty-p emms-ui--filter-query)
     (format " · Filter: %s" emms-ui--filter-query))
   "  [/ filter · s sort · C columns · RET play · N now playing]"))

(defun emms-ui-tracks--refresh (&optional preserve-position)
  "Reload and print the track table.

When PRESERVE-POSITION is non-nil, retain the current row."
  (let* ((tracks (or emms-ui-tracks--scope
                     (emms-ui-library-tracks)))
         (visible (if (null emms-ui--filter-tokens)
                      tracks
                    (seq-filter
                     (lambda (track)
                       (emms-ui-matches-filter-p
                        track emms-ui--filter-tokens))
                     tracks)))
         (old-sort tabulated-list-sort-key))
    (setq emms-ui-tracks--visible visible
          emms-ui-tracks--track-map (make-hash-table :test #'equal)
          tabulated-list-format
          (vconcat (mapcar #'emms-ui-tracks--format-column
                           emms-ui-tracks--columns))
          tabulated-list-entries (mapcar #'emms-ui-tracks--entry visible)
          tabulated-list-sort-key
          (if (and old-sort
                   (seq-some
                    (lambda (column)
                      (let ((definition
                             (emms-ui-tracks--column-definition column)))
                        (and (plist-get definition :sort)
                             (equal (car old-sort)
                                    (plist-get definition :label)))))
                    emms-ui-tracks--columns))
              old-sort
            (emms-ui-tracks--default-sort-key))
          mode-line-process
          '((:eval (propertize (emms-ui-tracks--mode-line-status)
                               'face 'emms-ui-muted))))
    (tabulated-list-init-header)
    (tabulated-list-print preserve-position)))

(defun emms-ui-tracks--track-at-point ()
  "Return the EMMS track represented by the current row."
  (when-let* ((id (tabulated-list-get-id)))
    (gethash id emms-ui-tracks--track-map)))

(defun emms-ui-tracks--play (tracks selected)
  "Replace the playlist with TRACKS and play SELECTED."
  (emms-stop)
  (emms-playlist-current-clear)
  (emms-playlist-current-insert-source
   #'mapc #'emms-playlist-insert-track tracks)
  (with-current-emms-playlist
    (emms-playlist-select
     (text-property-any (point-min) (point-max) 'emms-track selected)))
  (emms-start))

(defun emms-ui-tracks-play ()
  "Play the track at point, preserving the visible table order as queue."
  (interactive)
  (if-let* ((track (emms-ui-tracks--track-at-point)))
      (emms-ui-tracks--play emms-ui-tracks--visible track)
    (user-error "No track at point")))

(defun emms-ui-tracks-add ()
  "Append the track at point to the current playlist."
  (interactive)
  (if-let* ((track (emms-ui-tracks--track-at-point)))
      (emms-source-add #'mapc #'emms-playlist-insert-track (list track))
    (user-error "No track at point")))

(defun emms-ui-tracks-play-album ()
  "Play the album containing the track at point."
  (interactive)
  (if-let* ((track (emms-ui-tracks--track-at-point))
            (album (emms-ui-album-for-track track)))
      (emms-ui-tracks--play (emms-ui-album-tracks album) track)
    (user-error "No album at point")))

(defun emms-ui-tracks--available-columns ()
  "Return known and currently observed EMMS properties."
  (seq-uniq
   (append
    (mapcar #'car emms-ui-track-column-definitions)
    (cl-loop for track in emms-ui-tracks--visible
             append (cl-loop for property in (cdr track)
                             for name = (car-safe property)
                             when (and (symbolp name)
                                       (not (memq name
                                                  '(type name info-lyrics))))
                             collect name)))))

(defun emms-ui-tracks-set-columns (columns)
  "Set visible track table COLUMNS in the current buffer."
  (interactive
   (list
    (let* ((available (mapcar #'symbol-name
                              (emms-ui-tracks--available-columns)))
           (initial (mapconcat #'symbol-name
                               emms-ui-tracks--columns ","))
           (selected
            (completing-read-multiple
             "Columns (in display order): " available nil t initial)))
      (mapcar #'intern selected))))
  (unless columns
    (user-error "At least one column is required"))
  (setq emms-ui-tracks--columns (delete-dups columns))
  (emms-ui-tracks--refresh t))

(defun emms-ui-tracks-sort (column)
  "Sort the table by COLUMN, toggling it when already active."
  (interactive
   (list
    (let* ((sortable
            (seq-filter
             (lambda (candidate)
               (plist-get (emms-ui-tracks--column-definition candidate)
                          :sort))
             emms-ui-tracks--columns))
           (names
            (mapcar
             (lambda (candidate)
               (cons (plist-get (emms-ui-tracks--column-definition candidate)
                                :label)
                     candidate))
             sortable))
           (choice (completing-read "Sort songs by: " names nil t)))
      (alist-get choice names nil nil #'string=))))
  (let* ((label (plist-get (emms-ui-tracks--column-definition column)
                           :label))
         (reverse (and tabulated-list-sort-key
                       (equal label (car tabulated-list-sort-key))
                       (not (cdr tabulated-list-sort-key)))))
    (setq tabulated-list-sort-key (cons label reverse))
    (tabulated-list-print t)))

(defun emms-ui-tracks-reverse-sort ()
  "Reverse the current table sort direction."
  (interactive)
  (unless tabulated-list-sort-key
    (setq tabulated-list-sort-key (emms-ui-tracks--default-sort-key)))
  (setcdr tabulated-list-sort-key (not (cdr tabulated-list-sort-key)))
  (tabulated-list-print t))

(defvar-keymap emms-ui-tracks-mode-map
  :doc "Keymap for `emms-ui-tracks-mode'."
  :parent tabulated-list-mode-map
  "RET" #'emms-ui-tracks-play
  "a" #'emms-ui-tracks-add
  "A" #'emms-ui-tracks-play-album
  "/" #'emms-ui-filter
  "C-c C-k" #'emms-ui-clear-filter
  "C" #'emms-ui-tracks-set-columns
  "s" #'emms-ui-tracks-sort
  "S" #'emms-ui-tracks-reverse-sort
  "g" #'emms-ui-refresh
  "N" #'emms-ui-now-playing
  "q" #'emms-ui-quit-buffer)

(define-derived-mode emms-ui-tracks-mode tabulated-list-mode "EMMS-Tracks"
  "Major mode for the configurable EMMS track table."
  (setq-local emms-ui--refresh-function #'emms-ui-tracks--refresh)
  (setq-local emms-ui-tracks--columns (copy-sequence emms-ui-track-columns))
  (setq-local tabulated-list-padding 1)
  (setq-local tabulated-list-use-header-line t)
  (setq-local truncate-lines t))

;;;###autoload
(defun emms-ui-tracks (&optional tracks title)
  "Open the EMMS track table.

When TRACKS is non-nil, restrict the table to them.  TITLE labels that
restricted view."
  (interactive)
  (let ((buffer (get-buffer-create emms-ui-tracks-buffer-name)))
    (pop-to-buffer-same-window buffer)
    (unless (derived-mode-p 'emms-ui-tracks-mode)
      (emms-ui-tracks-mode))
    (setq emms-ui-tracks--scope tracks
          emms-ui-tracks--title (or title "Songs")
          emms-ui--filter-query ""
          emms-ui--filter-tokens nil)
    (emms-ui-tracks--refresh t)))

(dolist (hook '(emms-player-started-hook
                emms-player-paused-hook
                emms-player-stopped-hook
                emms-player-finished-hook
                emms-playlist-selection-changed-hook))
  (add-hook hook #'emms-ui--schedule-refresh))

(provide 'emms-ui-tracks)

;;; emms-ui-tracks.el ends here
