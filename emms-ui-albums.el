;;; emms-ui-albums.el --- Responsive album grid for emms-ui -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: emms-ui contributors
;; Keywords: multimedia, music
;; This file is not part of GNU Emacs.

;;; Commentary:

;; A responsive, image-capable album grid backed by the EMMS cache.

;;; Code:

(require 'emms-ui-core)

(autoload 'emms-ui-now-playing "emms-ui-now-playing" nil t)
(autoload 'emms-ui-tracks "emms-ui-tracks" nil t)

(defcustom emms-ui-albums-buffer-name "*EMMS UI Albums*"
  "Name of the album grid buffer."
  :type 'string
  :group 'emms-ui)

(defcustom emms-ui-album-cover-size 190
  "Square album cover size in pixels."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-album-grid-gap 3
  "Horizontal gap between album cells, measured in character columns."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-album-grid-margin 2
  "Left margin of the album grid, measured in character columns."
  :type 'integer
  :group 'emms-ui)

(defcustom emms-ui-album-sort-field 'album
  "Default field by which the album grid is sorted."
  :type '(choice (const album) (const artist) (const year)
                 (const tracks) (const duration))
  :group 'emms-ui)

(defvar-local emms-ui-albums--all nil)
(defvar-local emms-ui-albums--columns 1)
(defvar-local emms-ui-albums--sort-field nil)
(defvar-local emms-ui-albums--sort-descending nil)
(defvar-local emms-ui-albums--resize-timer nil)

(defvar emms-ui-albums-sort-fields
  '(("Album" . album)
    ("Artist" . artist)
    ("Year" . year)
    ("Track count" . tracks)
    ("Duration" . duration))
  "Fields available to `emms-ui-albums-sort'.")

(defun emms-ui-albums-column-count (pixel-width cover-size gap-pixels)
  "Return how many COVER-SIZE cells fit in PIXEL-WIDTH with GAP-PIXELS."
  (max 1 (/ (max 1 (+ pixel-width gap-pixels))
            (max 1 (+ cover-size gap-pixels)))))

(defun emms-ui-albums--layout (window)
  "Return (COLUMNS CELL-CHARS COVER-CHARS) for WINDOW."
  (let* ((char-width (frame-char-width (window-frame window)))
         (pixel-width (window-body-width window t))
         (gap-pixels (* emms-ui-album-grid-gap char-width))
         (cover-chars (max 8 (ceiling (/ (float emms-ui-album-cover-size)
                                         char-width))))
         (cell-chars (+ cover-chars emms-ui-album-grid-gap))
         (usable-width (max 1 (- pixel-width
                                 (* emms-ui-album-grid-margin char-width))))
         (columns (emms-ui-albums-column-count
                   usable-width emms-ui-album-cover-size gap-pixels)))
    (list columns cell-chars cover-chars)))

(defun emms-ui-albums--align-to-cell (index cell-width)
  "Move display to album cell INDEX of CELL-WIDTH columns."
  (if (= index 0)
      (insert (make-string emms-ui-album-grid-margin ?\s))
    (insert (propertize
             " " 'display
             `(space :align-to
                     ,(+ emms-ui-album-grid-margin (* index cell-width)))))))

(define-button-type 'emms-ui-album-button
  'follow-link t
  'face nil
  'action (lambda (button)
            (when-let* ((album (button-get button 'emms-ui-album)))
              (emms-ui-albums-show-tracks album))))

(defun emms-ui-albums--insert-row (albums cell-width cover-width)
  "Insert one grid row containing ALBUMS.

CELL-WIDTH controls alignment and COVER-WIDTH limits metadata text."
  (cl-loop for album in albums
           for index from 0
           do (emms-ui-albums--align-to-cell index cell-width)
           do (let ((image
                     (emms-ui-image-for-album
                      album emms-ui-album-cover-size)))
                (apply
                 #'insert-text-button
                 (if image " " "[no artwork]")
                 'type 'emms-ui-album-button
                 (append
                  (and image (list 'display image))
                  (list
                   'emms-ui-item (emms-ui-album-key album)
                   'emms-ui-album album
                   'mouse-face 'highlight
                   'help-echo (format "%s — %s"
                                      (emms-ui-album-title album)
                                      (emms-ui-album-artist album)))))))
  (insert "\n")
  (dolist (kind '(title artist detail))
    (cl-loop for album in albums
             for index from 0
             do (emms-ui-albums--align-to-cell index cell-width)
             do (let* ((value
                        (pcase kind
                          ('title (emms-ui-album-title album))
                          ('artist (emms-ui-album-artist album))
                          (_ (let ((count
                                    (length (emms-ui-album-tracks album))))
                               (format "%d track%s · %s"
                                       count (if (= count 1) "" "s")
                                       (emms-playing-time-format-time
                                        (emms-ui-album-duration album)))))))
                       (face (pcase kind
                               ('title 'emms-ui-album-title)
                               ('artist 'emms-ui-artist)
                               (_ 'emms-ui-muted))))
                  (insert
                   (propertize
                    (truncate-string-to-width value cover-width nil nil "…")
                    'face face
                    'emms-ui-item (emms-ui-album-key album)
                    'emms-ui-album album
                    'mouse-face 'highlight
                    'help-echo value))))
    (insert "\n"))
  (insert "\n"))

(defun emms-ui-albums--render (&optional preserve-position)
  "Render the responsive album grid.

When PRESERVE-POSITION is non-nil, retain the selected and top album."
  (let* ((window (get-buffer-window (current-buffer) t))
         (point-key (and preserve-position
                         (get-text-property (point) 'emms-ui-item)))
         (start-key
          (and preserve-position
               (save-excursion
                 (goto-char (window-start window))
                 (when-let* ((match
                              (text-property-search-forward
                               'emms-ui-item)))
                   (prop-match-value match)))))
         (layout (emms-ui-albums--layout window))
         (columns (nth 0 layout))
         (cell-width (nth 1 layout))
         (cover-width (nth 2 layout))
         (albums (emms-ui-sort-albums
                  (if (null emms-ui--filter-tokens)
                      emms-ui-albums--all
                    (seq-filter
                     (lambda (album)
                       (emms-ui-matches-filter-p
                        album emms-ui--filter-tokens))
                     emms-ui-albums--all))
                  emms-ui-albums--sort-field
                  emms-ui-albums--sort-descending)))
    (setq emms-ui-albums--columns columns
          header-line-format
          (concat
           (propertize " Albums " 'face 'emms-ui-title)
           (propertize
            (format "%d albums · %s %s"
                    (length albums)
                    (or (car (rassq emms-ui-albums--sort-field
                                    emms-ui-albums-sort-fields))
                        "Album")
                    (if emms-ui-albums--sort-descending "↓" "↑"))
            'face 'emms-ui-muted)
           (unless (string-empty-p emms-ui--filter-query)
             (propertize (format " · Filter: %s" emms-ui--filter-query)
                         'face 'emms-ui-accent))
           (propertize
            "    / filter   s sort   RET play   v tracks   N now playing"
            'face 'shadow)))
    (let ((inhibit-read-only t))
      (erase-buffer)
      (if (null albums)
          (insert (propertize
                   (if (string-empty-p emms-ui--filter-query)
                       "\n  No albums in the EMMS cache.  Press g to refresh.\n"
                     "\n  No albums match the current filter.\n")
                   'face 'emms-ui-muted))
        (dolist (row (seq-partition albums columns))
          (emms-ui-albums--insert-row row cell-width cover-width)))
      (goto-char (point-min)))
    (let ((point-position
           (and point-key
                (text-property-any (point-min) (point-max)
                                   'emms-ui-item point-key)))
          (start-position
           (and start-key
                (text-property-any (point-min) (point-max)
                                   'emms-ui-item start-key))))
      (if point-position
          (goto-char point-position)
        (goto-char (point-min))
        (emms-ui-next-item))
      (when start-position
        (set-window-start window start-position t)))
    (run-at-time 0 nil #'emms-ui-albums--queue-visible
                 (current-buffer) window)))

(defun emms-ui-albums--queue-visible (buffer window)
  "Queue missing covers visible in BUFFER's WINDOW."
  (when (and (buffer-live-p buffer) (window-live-p window)
             (eq (window-buffer window) buffer))
    (with-current-buffer buffer
      (save-restriction
        (narrow-to-region (window-start window) (window-end window t))
        (goto-char (point-min))
        (cl-loop for match = (text-property-search-forward 'emms-ui-album)
                 while match
                 do (emms-ui-queue-cover (prop-match-value match)))))))

(defun emms-ui-albums--window-resized (window)
  "Reflow the album grid when WINDOW changes column capacity."
  (when (and (window-live-p window)
             (eq (window-buffer window) (current-buffer)))
    (let ((columns (car (emms-ui-albums--layout window))))
      (when (/= columns emms-ui-albums--columns)
        (when (timerp emms-ui-albums--resize-timer)
          (cancel-timer emms-ui-albums--resize-timer))
        (setq emms-ui-albums--resize-timer
              (run-at-time
               0.08 nil
               (lambda (buffer)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (setq emms-ui-albums--resize-timer nil)
                     (emms-ui-albums--render t))))
               (current-buffer)))))))

(defun emms-ui-albums--album-at-point ()
  "Return the album represented at point."
  (or (get-text-property (point) 'emms-ui-album)
      (when-let* ((button (button-at (point))))
        (button-get button 'emms-ui-album))))

(defun emms-ui-albums-play ()
  "Play the album at point in its displayed track order."
  (interactive)
  (if-let* ((album (emms-ui-albums--album-at-point)))
      (emms-source-play
       #'mapc #'emms-playlist-insert-track (emms-ui-album-tracks album))
    (user-error "No album at point")))

(defun emms-ui-albums-add ()
  "Append the album at point to the current playlist."
  (interactive)
  (if-let* ((album (emms-ui-albums--album-at-point)))
      (emms-source-add
       #'mapc #'emms-playlist-insert-track (emms-ui-album-tracks album))
    (user-error "No album at point")))

(defun emms-ui-albums-show-tracks (&optional album)
  "Open the track table for ALBUM at point."
  (interactive)
  (let ((album (or album (emms-ui-albums--album-at-point))))
    (unless album
      (user-error "No album at point"))
    (emms-ui-tracks
     (emms-ui-album-tracks album)
     (format "%s — %s"
             (emms-ui-album-title album)
             (emms-ui-album-artist album)))))

(defun emms-ui-albums-sort (field)
  "Sort albums by FIELD, toggling direction when already active."
  (interactive
   (list
    (let* ((choice
            (completing-read "Sort albums by: "
                             emms-ui-albums-sort-fields nil t))
           (field (alist-get choice emms-ui-albums-sort-fields
                             nil nil #'string=)))
      field)))
  (if (eq field emms-ui-albums--sort-field)
      (setq emms-ui-albums--sort-descending
            (not emms-ui-albums--sort-descending))
    (setq emms-ui-albums--sort-field field
          emms-ui-albums--sort-descending nil))
  (emms-ui-albums--render t))

(defun emms-ui-albums-reverse-sort ()
  "Reverse the current album sort order."
  (interactive)
  (setq emms-ui-albums--sort-descending
        (not emms-ui-albums--sort-descending))
  (emms-ui-albums--render t))

(defun emms-ui-albums-move-row (count)
  "Move COUNT visual rows through the album grid."
  (interactive "p")
  (emms-ui-next-item (* count emms-ui-albums--columns)))

(defvar-keymap emms-ui-albums-mode-map
  :doc "Keymap for `emms-ui-albums-mode'."
  :parent special-mode-map
  "n" #'emms-ui-next-item
  "p" #'emms-ui-previous-item
  "<right>" #'emms-ui-next-item
  "<left>" #'emms-ui-previous-item
  "<down>" #'emms-ui-albums-move-row
  "<up>" (lambda () (interactive) (emms-ui-albums-move-row -1))
  "RET" #'emms-ui-albums-play
  "v" #'emms-ui-albums-show-tracks
  "a" #'emms-ui-albums-add
  "t" #'emms-ui-tracks
  "/" #'emms-ui-filter
  "C-c C-k" #'emms-ui-clear-filter
  "s" #'emms-ui-albums-sort
  "S" #'emms-ui-albums-reverse-sort
  "g" #'emms-ui-refresh
  "N" #'emms-ui-now-playing
  "q" #'emms-ui-quit-buffer)

(define-derived-mode emms-ui-albums-mode special-mode "EMMS-Albums"
  "Major mode for browsing the EMMS library as a responsive album grid."
  (setq-local truncate-lines t)
  (setq-local emms-ui--refresh-function #'emms-ui-albums--refresh)
  (setq-local emms-ui--artwork-refresh-function
              #'emms-ui-albums--render)
  (setq-local emms-ui-albums--sort-field emms-ui-album-sort-field)
  (add-hook 'window-size-change-functions
            #'emms-ui-albums--window-resized nil t)
  (add-hook 'window-scroll-functions
            (lambda (window _start)
              (emms-ui-albums--queue-visible (current-buffer) window))
            nil t)
  (add-hook 'kill-buffer-hook
            (lambda ()
              (when (timerp emms-ui-albums--resize-timer)
                (cancel-timer emms-ui-albums--resize-timer)))
            nil t))

(defun emms-ui-albums--refresh (&optional preserve-position)
  "Reload albums and render them.

When PRESERVE-POSITION is non-nil, retain the current album."
  (setq emms-ui-albums--all (emms-ui-build-albums))
  (emms-ui-albums--render preserve-position))

;;;###autoload
(defun emms-ui-albums ()
  "Open the responsive EMMS album grid."
  (interactive)
  (let ((buffer (get-buffer-create emms-ui-albums-buffer-name)))
    (pop-to-buffer-same-window buffer)
    (unless (derived-mode-p 'emms-ui-albums-mode)
      (emms-ui-albums-mode))
    (emms-ui-albums--refresh t)))

(provide 'emms-ui-albums)

;;; emms-ui-albums.el ends here
