;;; visual-smoke.el --- Manual visual fixture for emms-ui -*- lexical-binding: t; -*-

;; Run with:
;; emacs -Q -L /path/to/emms -L /path/to/image-slice -L . \
;;   -l tests/visual-smoke.el

(add-to-list 'load-path
             (file-name-directory
              (directory-file-name
               (file-name-directory (or load-file-name buffer-file-name)))))
(add-to-list 'load-path
             (expand-file-name ".emacs.d/straight/build/emms/" "~"))
(add-to-list 'load-path (expand-file-name "code/image-slice/" "~"))

(setq emms-directory (expand-file-name ".emacs.d/var/emms/" "~")
      emms-cache-file (expand-file-name "cache" emms-directory)
      emms-ui-cache-directory
      (expand-file-name "emms-ui-visual-smoke/" temporary-file-directory)
      frame-title-format "EMMS UI Visual QA")

(require 'emms-setup)
(emms-all)
(require 'emms-ui)
(emms-cache-restore)

(let ((tracks (seq-take (emms-ui-library-tracks) 24)))
  (emms-playlist-current-clear)
  (with-current-emms-playlist
    (goto-char (point-max))
    (dolist (track tracks)
      (emms-playlist-insert-track track))
    (goto-char (point-min))
    (emms-playlist-first)
    (emms-playlist-select (point)))
  (setq emms-playing-time 72))

(let ((buffer (get-buffer-create emms-ui-albums-buffer-name)))
  (switch-to-buffer buffer)
  (emms-ui-albums-mode)
  ;; Keep the accessibility tree compact enough for automated visual QA.
  (setq emms-ui-albums--all
        (seq-take
         (emms-ui-sort-albums (emms-ui-build-albums) 'album)
         18))
  (emms-ui-albums--render))

;;; visual-smoke.el ends here
