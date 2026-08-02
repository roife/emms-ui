;;; emms-ui.el --- An iTunes-inspired interface for EMMS -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: emms-ui contributors
;; Version: 0.1.0
;; Keywords: multimedia, music
;; Package-Requires: ((emacs "29.1") (emms "26") (image-slice "0.1.0"))

;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; emms-ui adds three visual library and playback views to EMMS:
;;
;; - a responsive album-art grid;
;; - a configurable, sortable track table;
;; - a single-page Now Playing view with side-by-side sliced artwork,
;;   synchronized lyrics, metadata, playlist, progress, and controls.
;;
;; Start with M-x emms-ui, M-x emms-ui-tracks, or
;; M-x emms-ui-now-playing.  The optional global `emms-ui-mode' binds these
;; and common playback commands below C-c e.

;;; Code:

(require 'emms-ui-albums)
(require 'emms-ui-tracks)
(require 'emms-ui-now-playing)

(defvar-keymap emms-ui-command-map
  :doc "Prefix map for emms-ui commands."
  "a" #'emms-ui-albums
  "t" #'emms-ui-tracks
  "n" #'emms-ui-now-playing
  "SPC" #'emms-pause
  ">" #'emms-next
  "<" #'emms-previous
  "r" #'emms-toggle-random-playlist
  "R" #'emms-ui-toggle-repeat)

(defvar emms-ui-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c e") emms-ui-command-map)
    map)
  "Keymap used by `emms-ui-mode'.")

;;;###autoload
(define-minor-mode emms-ui-mode
  "Globally bind the EMMS UI command map below `C-c e'."
  :global t
  :group 'emms-ui
  :lighter ""
  :keymap emms-ui-mode-map)

;;;###autoload
(defalias 'emms-ui #'emms-ui-albums "Open the primary EMMS UI album view.")

(provide 'emms-ui)

;;; emms-ui.el ends here
