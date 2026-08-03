;;; visual-smoke.el --- Manual visual fixture for emms-ui -*- lexical-binding: t; -*-
(add-to-list 'load-path (expand-file-name "code/emms-ui" "~"))
(add-to-list 'load-path (expand-file-name "code/image-slice" "~"))
(add-to-list 'load-path (expand-file-name ".emacs.d/straight/build/emms" "~"))
(setq emms-directory (expand-file-name ".emacs.d/var/emms" "~")
      emms-cache-file (expand-file-name "cache" emms-directory))
(require 'emms-setup)
(emms-all)
(require 'emms-ui)
(emms-cache-restore)
(emms-ui-albums)
;;; visual-smoke.el ends here
