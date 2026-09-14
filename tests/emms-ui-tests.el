;;; emms-ui-tests.el --- Tests for emms-ui -*- lexical-binding: t; -*-
(require 'ert)
(require 'emms-ui)
(require 'emms-tag-editor)
(defun emms-ui-test-track (name &rest properties)
  "Return an isolated EMMS track named NAME with PROPERTIES."
  (let* ((emms-cache-get-function nil) (emms-cache-set-function nil)
         (emms-track-initialize-functions nil) (track (emms-track 'file name)))
    (while properties (emms-track-set track (pop properties) (pop properties)))
    track))
(defun emms-ui-test-write-file (file contents)
  "Create FILE and write CONTENTS to it."
  (make-directory (file-name-directory file) t)
  (with-temp-file file (insert contents)))
(defun emms-ui-test-read-file (file)
  "Return FILE contents as a string."
  (with-temp-buffer
    (insert-file-contents file)
    (buffer-string)))
(defmacro emms-ui-test-with-temp-directory (variable prefix &rest body)
  "Bind VARIABLE to a temporary directory named with PREFIX while running BODY."
  (declare (indent 2))
  `(let ((,variable (file-name-as-directory (make-temp-file ,prefix t))))
     (unwind-protect
         (progn ,@body)
       (delete-directory ,variable t))))
(defun emms-ui-test-make-m4a (file)
  "Create a short silent M4A audio FILE with FFmpeg."
  (make-directory (file-name-directory file) t)
  (call-process (executable-find "ffmpeg") nil nil nil
                "-nostdin" "-v" "error" "-f" "lavfi"
                "-i" "anullsrc=r=44100:cl=mono" "-t" "0.1"
                "-c:a" "aac" "-y" file))
(defun emms-ui-test-exiftool-value (file tag)
  "Return ExifTool TAG from FILE without its display label."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8)
          (status (call-process (executable-find emms-ui-exiftool-program)
                                nil t nil "-s3" (concat "-" tag) file)))
      (unless (zerop status)
        (error "ExifTool failed for %s" tag))
      (string-trim (buffer-string)))))
(ert-deftest emms-ui-list-replaces-the-tracks-command ()
  (should (fboundp 'emms-ui-list))
  (should-not (fboundp 'emms-ui-tracks))
  (should (equal emms-ui-list-buffer-name "*EMMS UI List*"))
  (should (eq (car emms-ui-track-columns) 'info-tracknumber)))
(ert-deftest emms-ui-groups-albums-with-emms-natural-order ()
  (let* ((two (emms-ui-test-track "/m/02" 'info-album "Album"
                                  'info-title "Two" 'info-tracknumber "2"))
         (one (emms-ui-test-track "/m/01" 'info-album "Album"
                                  'info-title "One" 'info-tracknumber "1"))
         (cache (make-hash-table :test #'equal)))
    (puthash "/m/02" two cache)
    (puthash "/m/01" one cache)
    (cl-letf (((symbol-function 'emms-filters-last-search-cache)
               (lambda () cache)))
      (let ((album (car (emms-ui-albums--data))))
        (should (equal (car album) "Album"))
        (should (equal (mapcar (lambda (track)
                                (emms-track-get track 'info-title))
                              (cdr album))
                       '("One" "Two")))))))
(ert-deftest emms-ui-requests-large-covers-everywhere ()
  (let ((track (emms-ui-test-track "/music/Test.mp3")) sizes)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'emms-browser-get-cover-from-path)
               (lambda (_path size) (push size sizes) nil)))
      (emms-ui-albums--cover (list "Album" track))
      (emms-ui-now--cover track (selected-window) 80 10))
    (should (equal sizes '(large large)))))
(ert-deftest emms-ui-now-cover-uses-one-native-image ()
  (let ((track (emms-ui-test-track "/music/Test.mp3")) image-properties)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'emms-browser-get-cover-from-path)
               (lambda (&rest _) "/cover.jpg"))
              ((symbol-function 'frame-char-width) (lambda (&rest _) 10))
              ((symbol-function 'window-default-font-height)
               (lambda (&rest _) 20))
              ((symbol-function 'create-image)
               (lambda (_file &optional _type _data-p &rest properties)
                 (setq image-properties properties)
                 'native-cover)))
      (let ((cover (emms-ui-now--cover track (selected-window) 80 10)))
        (should (eq (get-text-property (1- (length cover)) 'display cover)
                    'native-cover))
        (should (= (plist-get image-properties :width) 200))
        (should (= (plist-get image-properties :height) 200))))))
(ert-deftest emms-ui-album-focus-uses-native-cursor-face ()
  (with-temp-buffer
    (emms-ui-albums-mode)
    (let ((inhibit-read-only t))
      (insert-text-button "Album" 'type 'emms-ui-album-button))
    (should cursor-face-highlight-mode)
    (should-not cursor-type)
    (should (zerop scroll-margin))
    (should (> scroll-conservatively 100))
    (should-not scroll-up-aggressively)
    (should-not scroll-down-aggressively)
    (should auto-window-vscroll)
    (should (eq (get-text-property (point-min) 'cursor-face)
                'emms-ui-album-focus))))
(ert-deftest emms-ui-album-selection-does-not-wrap ()
  (with-temp-buffer
    (emms-ui-albums-mode)
    (let ((inhibit-read-only t))
      (insert-text-button "First" 'type 'emms-ui-album-button)
      (insert " ")
      (insert-text-button "Last" 'type 'emms-ui-album-button))
    (goto-char (point-min))
    (emms-ui-albums-previous)
    (should (equal (button-label (button-at (point))) "First"))
    (emms-ui-albums-next)
    (should (equal (button-label (button-at (point))) "Last"))
    (emms-ui-albums-next)
    (should (equal (button-label (button-at (point))) "Last"))))
(ert-deftest emms-ui-album-arrow-keys-use-named-row-commands ()
  (should (eq (keymap-lookup emms-ui-albums-mode-map "<down>")
              #'emms-ui-albums-down))
  (should (eq (keymap-lookup emms-ui-albums-mode-map "<up>")
              #'emms-ui-albums-up)))
(ert-deftest emms-ui-headers-show-state-without-key-hints ()
  (with-temp-buffer
    (setq emms-ui-albums--descending nil emms-ui--filter "")
    (let ((header (emms-ui-albums--header 166)))
      (should (equal (substring-no-properties header) " Albums (166 ▲)"))
      (should (eq (get-text-property
                   (string-match-p "▲" header) 'keymap header)
                  emms-ui-albums-sort-header-map)))
    (setq emms-ui--filter "ambient")
    (let ((header (emms-ui-albums--header 12)))
      (should (equal (substring-no-properties header)
                     " Albums (12 ▲)")))))
(ert-deftest emms-ui-filter-mode-line-click-clears-the-clicked-buffer ()
  (let ((target (generate-new-buffer " *emms-ui-filter-click*")))
    (unwind-protect
        (save-window-excursion
          (set-window-buffer (selected-window) target)
          (with-current-buffer target
            (setq-local emms-ui--filter "ambient"
                        emms-ui--filter-function #'identity))
          (cl-letf (((symbol-function 'event-start) #'ignore)
                    ((symbol-function 'posn-window)
                     (lambda (_) (selected-window)))
                    ((symbol-function 'emms-ui-refresh) #'ignore))
            (emms-ui-clear-filter-at-event nil))
          (with-current-buffer target
            (should (string-empty-p emms-ui--filter))
            (should-not emms-ui--filter-function)))
      (kill-buffer target)))
  (should (eq (lookup-key emms-ui-filter-mode-line-map
                          [mode-line down-mouse-1])
              'ignore))
  (should (eq (lookup-key emms-ui-filter-mode-line-map
                          [mode-line mouse-1])
              #'emms-ui-clear-filter-at-event)))
(ert-deftest emms-ui-albums-header-click-reverses-the-clicked-buffer ()
  (let ((target (generate-new-buffer " *emms-ui-sort-click*")))
    (unwind-protect
        (save-window-excursion
          (set-window-buffer (selected-window) target)
          (with-current-buffer target
            (setq-local emms-ui-albums--descending nil))
          (cl-letf (((symbol-function 'event-start) #'ignore)
                    ((symbol-function 'posn-window)
                     (lambda (_) (selected-window)))
                    ((symbol-function 'emms-ui-refresh) #'ignore))
            (emms-ui-albums-reverse-sort-at-event nil))
          (with-current-buffer target
            (should emms-ui-albums--descending)))
      (kill-buffer target))))
(ert-deftest emms-ui-now-header-menu-switches-the-clicked-buffer ()
  (let ((target (generate-new-buffer " *emms-ui-now-menu*")))
    (unwind-protect
        (save-window-excursion
          (set-window-buffer (selected-window) target)
          (with-current-buffer target
            (setq-local emms-ui-now--view 'cover))
          (cl-letf (((symbol-function 'event-start) #'ignore)
                    ((symbol-function 'posn-window)
                     (lambda (_) (selected-window)))
                    ((symbol-function 'x-popup-menu)
                     (lambda (_event menu)
                       (should (eq menu emms-ui-now-view-menu))
                       'metadata))
                    ((symbol-function 'emms-ui-refresh) #'ignore))
            (emms-ui-now-playing-menu nil))
          (with-current-buffer target
            (should (eq emms-ui-now--view 'metadata))))
      (kill-buffer target))))
(ert-deftest emms-ui-grid-album-filter-and-columns ()
  (let ((track (emms-ui-test-track "/a" 'info-title "One Summer's Day"
                                   'info-album "Spirited Away"
                                   'info-composer "Joe Hisaishi"))
        (cache (make-hash-table :test #'equal))
        filter)
    (puthash "/a" track cache)
    (should (equal (emms-ui--field track 'info-composer) "Joe Hisaishi"))
    (cl-letf (((symbol-function 'emms-ui-list)
               (lambda (label predicate) (setq filter (list label predicate)))))
      (with-temp-buffer
        (insert-text-button "Album" 'type 'emms-ui-album-button
                            'emms-ui-album (list track))
        (button-activate (button-at (point-min)))))
    (should (equal (car filter) "Spirited Away"))
    (should (funcall (cadr filter) track))
    (should-not (funcall (cadr filter) (emms-ui-test-track
                                        "/b" 'info-title "Spirited Away" 'info-album "Other")))
    (let ((emms-ui-track-columns '(info-title info-album)))
      (cl-letf (((symbol-function 'emms-filters-last-search-cache)
                 (lambda () cache)))
        (with-temp-buffer
          (emms-ui-list-mode)
          (emms-ui-list--refresh)
          (should (equal emms-ui-list--columns '(info-title info-album)))
          (let ((button (next-button (point-min))))
            (should button)
            (should (eq (button-type button) 'emms-ui-list-track-button)))
          (should (equal (aref (cadar tabulated-list-entries) 1)
                         "Spirited Away"))
          (setq emms-ui--filter "Spirited Away"
                emms-ui--filter-function
                (emms-filters-make-filter-fields-search
                 '(info-album) "Spirited Away"))
          (emms-ui-refresh)
          (let ((header (nth 2 header-line-format)))
            (should-not (string-match-p "Spirited Away" header))
            (should-not (string-match-p "∀" header)))
          (should (equal (substring-no-properties mode-line-process)
                         "/Spirited Away"))
          (should (eq (get-text-property 0 'keymap mode-line-process)
                      emms-ui-filter-mode-line-map))
          (emms-ui-clear-filter)
          (should-not mode-line-process))))))
(ert-deftest emms-ui-metadata-completion-refreshes-visible-views ()
  (let* ((names (list emms-ui-albums-buffer-name
                      emms-ui-list-buffer-name
                      emms-ui-now-playing-buffer-name))
         (buffers (mapcar #'get-buffer-create names))
         refreshed)
    (unwind-protect
        (cl-letf (((symbol-function 'get-buffer-window)
                   (lambda (&rest _) (selected-window)))
                  ((symbol-function 'emms-ui-refresh)
                   (lambda (preserve-position)
                     (push (cons (buffer-name) preserve-position) refreshed))))
          (emms-ui--metadata-event)
          (should (equal (nreverse refreshed)
                         (mapcar (lambda (name) (cons name t)) names)))
          (should (memq #'emms-ui--metadata-event
                        emms-info-init-done-hook)))
      (mapc #'kill-buffer buffers))))
(ert-deftest emms-ui-list-syncs-metadata-and-honors-force ()
  (let ((track (emms-ui-test-track "/missing" 'info-title "Title"))
        (cache (make-hash-table :test #'equal))
        sync-arguments initialized)
    (puthash "/missing" track cache)
    (unwind-protect
        (save-window-excursion
          (cl-letf (((symbol-function 'emms-cache-sync)
                     (lambda (force) (push force sync-arguments)))
                    ((symbol-function 'emms-filters-last-search-cache)
                     (lambda () cache))
                    ((symbol-function 'emms-info-initialize-track)
                     (lambda (item force) (push (list item force) initialized)))
                    ((symbol-function 'emms-ui-refresh) #'ignore))
            (let ((emms-ui-track-columns '(info-title info-year)))
              (emms-ui-list)
              (should (equal initialized (list (list track t))))
              (setq initialized nil)
              (emms-ui-list nil nil t)
              (should-not initialized)
              (should (equal (reverse sync-arguments) '(nil t))))))
      (when-let* ((buffer (get-buffer emms-ui-list-buffer-name)))
        (kill-buffer buffer)))))
(ert-deftest emms-ui-exiftool-maps-modern-date-fields ()
  (require 'emms-info-exiftool)
  (dolist (mapping '((info-date . ContentCreateDate)
                     (info-originaldate . OriginalDate)
                     (info-originalyear . OriginalYear)
                     (info-discnumber . DiskNumber)
                     (info-compilation . Compilation)))
    (should (member mapping emms-info-exiftool-field-map))))
(ert-deftest emms-ui-formats-numeric-track-dates-as-years ()
  (dolist (property '(info-date info-originaldate
                      info-year info-originalyear))
    (let ((track (emms-ui-test-track "/numeric-date" property 2022)))
      (should (equal (emms-ui--field track 'info-year) "2022")))))
(ert-deftest emms-ui-groups-albums-with-numeric-dates ()
  (let ((cache (make-hash-table :test #'equal)))
    (dolist (spec '(("/new" "New" 2022) ("/old" "Old" 2021)))
      (let ((track (emms-ui-test-track
                    (car spec) 'info-album (cadr spec)
                    'info-date (caddr spec))))
        (puthash (car spec) track cache)))
    (cl-letf (((symbol-function 'emms-filters-last-search-cache)
               (lambda () cache)))
      (should (equal (mapcar #'car (emms-ui-albums--data))
                     '("Old" "New"))))))
(ert-deftest emms-ui-lyrics-delegates-parsing-to-emms ()
  (let ((track (emms-ui-test-track "/music/Test.mp3"))
        emms-ui-now--track emms-ui-now--lyrics)
    (cl-letf (((symbol-function 'emms-lyrics-read-file)
               (lambda (_file) (setq emms-lyrics-alist '((1 . "Line"))))))
      (should (equal (emms-ui-now--lyrics track) '((1 . "Line")))))
    (with-temp-buffer (emms-ui-now-playing-mode)
      (let ((inhibit-read-only t)) (emms-ui-now--metadata track))
      (should (string-prefix-p "\n\n" (buffer-string)))
      (should-not (string-match-p "Metadata" (buffer-string)))
      (cl-letf (((symbol-function 'emms-ui-refresh) #'ignore))
        (dolist (binding '((?c . cover) (?m . metadata)
                           (?l . lyrics) (?p . playlist)))
          (let ((last-command-event (car binding)))
            (call-interactively
             (keymap-lookup emms-ui-now-playing-mode-map
                            (char-to-string last-command-event)))
            (should (eq emms-ui-now--view (cdr binding)))))))))
(ert-deftest emms-ui-now-playing-renders-cover-and-preserves-controls ()
  (let ((track (emms-ui-test-track "/music/Test.mp3" 'info-title "Test")))
    (cl-letf (((symbol-function 'get-buffer-window) (lambda (&rest _) (selected-window)))
              ((symbol-function 'window-body-width) (lambda (&rest _) 80))
              ((symbol-function 'window-body-height) (lambda (&rest _) 20))
              ((symbol-function 'emms-playlist-current-selected-track) (lambda () track))
              ((symbol-function 'emms-ui-now--cover)
               (lambda (&rest _) (propertize " " 'display 'cover)))
              ((symbol-function 'emms-ui-now--cover-lines)
               (lambda (&rest _) '(:progress "Controls")))
              ((symbol-function 'emms-ui-now--metadata)
               (lambda (_) (insert "Metadata view")))
              ((symbol-function 'emms-ui-now--insert-lyrics)
               (lambda (_) (insert "Lyrics view")))
              ((symbol-function 'emms-ui-now--playlist)
               (lambda () (insert "Playlist view"))))
      (with-temp-buffer
        (emms-ui-now-playing-mode)
        (should (zerop scroll-margin))
        (should (> scroll-conservatively 100))
        (should-not scroll-up-aggressively)
        (should-not scroll-down-aggressively)
        (should auto-window-vscroll)
        (setq emms-ui-now--view 'cover)
        (emms-ui-now--render)
        (goto-char (point-min))
        (should (equal (substring-no-properties header-line-format)
                       " Now Playing · Cover"))
        (should (eq (get-text-property 1 'keymap header-line-format)
                    emms-ui-now-header-map))
        (should-not (string-match-p "Now Playing" (buffer-string)))
        (should (text-property-any (point) (line-end-position) 'display 'cover))
        (should-not (string-match-p "│" (buffer-string)))
        (emms-ui-now--update-progress)
        (should (string-match-p "Controls" (buffer-string)))
        (dolist (view '((metadata . "Metadata view") (lyrics . "Lyrics view")
                        (playlist . "Playlist view")))
          (setq emms-ui-now--view (car view))
          (emms-ui-now--render)
          (should (string-suffix-p
                   (capitalize (symbol-name (car view)))
                   (substring-no-properties header-line-format)))
          (should (string-match-p (cdr view) (buffer-string))))))))
(ert-deftest emms-ui-progress-renders-an-interactive-playhead ()
  (let ((track (emms-ui-test-track "/music/Test.mp3"
                                   'info-playing-time 100)))
    (let* ((emms-playing-time 50)
           (progress (emms-ui-now--progress track 32))
           (bar-start (string-match "[━|─]+" progress)))
      (should (string-match-p "━━━━━━━━|───────" progress))
      (should (= (get-text-property bar-start 'emms-ui-seek-fraction progress)
                 0.0))
      (should (= (get-text-property (+ bar-start 15)
                                    'emms-ui-seek-fraction progress)
                 1.0)))
    (let ((emms-playing-time 0))
      (should (string-match-p "|───────────────"
                              (emms-ui-now--progress track 32))))
    (let ((emms-playing-time 100))
      (should (string-match-p "━━━━━━━━━━━━━━━|"
                              (emms-ui-now--progress track 32))))))
(ert-deftest emms-ui-now-playing-repeat-modes-are-exclusive ()
  (let ((playlist (generate-new-buffer " *emms-ui-repeat-test*"))
        (emms-repeat-playlist t))
    (unwind-protect
        (let ((emms-playlist-buffer playlist))
          (with-current-buffer playlist (setq-local emms-repeat-track nil))
          (cl-letf (((symbol-function 'emms-ui-refresh) #'ignore))
            (emms-ui-now-playing-toggle-repeat-track)
            (should (emms-ui-now--repeat-track-p))
            (should-not emms-repeat-playlist)
            (emms-ui-now-playing-toggle-repeat)
            (should emms-repeat-playlist)
            (should-not (emms-ui-now--repeat-track-p))))
      (kill-buffer playlist))))
(ert-deftest emms-ui-now-playing-binds-repeat-track ()
  (should (eq (keymap-lookup emms-ui-now-playing-mode-map "t")
              #'emms-ui-now-playing-toggle-repeat-track)))
(ert-deftest emms-ui-now-playing-active-modes-use-inverse-video ()
  (let ((playlist (generate-new-buffer " *emms-ui-active-modes-test*"))
        (emms-random-playlist t)
        (emms-repeat-playlist t))
    (unwind-protect
        (let ((emms-playlist-buffer playlist))
          (with-current-buffer playlist (setq-local emms-repeat-track t))
          (let ((controls (emms-ui-now--controls 80)))
            (dolist (label '("⤨" "↻" "↻¹"))
              (let ((position (string-match-p label controls)))
                (should position)
                (should (eq (get-text-property position 'face controls)
                            'emms-ui-now-playing-active))))))
      (kill-buffer playlist)))
  (should (eq (face-attribute 'emms-ui-now-playing-active
                              :inverse-video nil t)
              t)))
(ert-deftest emms-ui-builds-apple-music-style-paths ()
  (let ((root "/music/"))
    (let ((track (emms-ui-test-track
                  "/music/Old/Old/file.m4a"
                  'info-albumartist "Artist"
                  'info-artist "Guest"
                  'info-album "Album: Deluxe"
                  'info-title "Who are you?"
                  'info-tracknumber "1 of 12"
                  'info-discnumber "1 of 1")))
      (should
       (equal (emms-ui--organized-file-name
               track (emms-track-name track) root)
              "/music/Artist/Album_ Deluxe/01 Who are you_.m4a")))
    (let ((track (emms-ui-test-track
                  "/music/Old/Old/file.m4a"
                  'info-albumartist "Artist"
                  'info-album "Album"
                  'info-title "Finale"
                  'info-tracknumber "18 of 18"
                  'info-discnumber "2 of 2")))
      (should
       (equal (emms-ui--organized-file-name
               track (emms-track-name track) root)
              "/music/Artist/Album/2-18 Finale.m4a")))
    (let ((track (emms-ui-test-track
                  "/music/Old/Old/file.m4a"
                  'info-artist "Several Artists"
                  'info-album "Soundtrack"
                  'info-title "Theme"
                  'info-tracknumber "2"
                  'info-compilation "Yes")))
      (should
       (equal (emms-ui--organized-file-name
               track (emms-track-name track) root)
              "/music/Compilations/Soundtrack/02 Theme.m4a")))))
(ert-deftest emms-ui-preserves-the-compilations-directory-from-the-source ()
  (let* ((root "/music/")
         (source "/music/Compilations/Old/file.mp3")
         (track (emms-ui-test-track
                 source 'info-artist "Artist" 'info-album "New"
                 'info-title "Title")))
    (should (equal (emms-ui--organized-file-name track source root)
                   "/music/Compilations/New/Title.mp3"))))
(ert-deftest emms-ui-uses-apple-style-fallbacks-and-number-prefixes ()
  (let ((root "/music/"))
    (dolist
        (case
         '((nil nil nil nil nil
                "/music/Unknown Artist/Unknown Album/original.flac")
           ("Artist" nil "Album" "Song" 7
                     "/music/Artist/Album/07 Song.flac")
           ("Artist" nil "Album" "Song" "7 of 11"
                     "/music/Artist/Album/07 Song.flac")
           ("Artist" "1/2" "Album" "Song" "7/11"
                     "/music/Artist/Album/1-07 Song.flac")
           ("Artist" "2" "Album" "Song" "7"
                     "/music/Artist/Album/2-07 Song.flac")))
      (pcase-let ((`(,artist ,disc ,album ,title ,number ,expected) case))
        (let ((track (emms-ui-test-track
                      "/music/Incoming/original.flac"
                      'info-artist artist 'info-discnumber disc
                      'info-album album 'info-title title
                      'info-tracknumber number)))
          (should (equal (emms-ui--organized-file-name
                          track (emms-track-name track) root)
                         expected)))))))
(ert-deftest emms-ui-sanitizes-every-portable-filename-reserved-character ()
  (should
   (equal (emms-ui--safe-path-component
           "  A/B:C?D*E\"F<G>H|I\\J.  " "fallback")
          "A_B_C_D_E_F_G_H_I_J"))
  (dolist (value '(nil "" "." ".." "  .  "))
    (should (equal (emms-ui--safe-path-component value "fallback")
                   "fallback"))))
(ert-deftest emms-ui-prefers-album-artist-and-respects-false-compilation ()
  (let* ((root "/music/")
         (source "/music/Incoming/file.m4a")
         (track (emms-ui-test-track
                 source 'info-artist "Track Artist"
                 'info-albumartist "Album Artist"
                 'info-album "Album" 'info-title "Title"
                 'info-compilation "No")))
    (should (equal (emms-ui--organized-file-name track source root)
                   "/music/Album Artist/Album/Title.m4a"))))
(ert-deftest emms-ui-refuses-to-overwrite-an-existing-destination ()
  (emms-ui-test-with-temp-directory root "emms-ui-collision-"
    (let* ((source (expand-file-name "Incoming/source.m4a" root))
           (destination (expand-file-name "Artist/Album/01 Title.m4a" root))
           (track (emms-ui-test-track
                   source 'info-artist "Artist" 'info-album "Album"
                   'info-title "Title" 'info-tracknumber "1"))
           (emms-cache-db (make-hash-table :test #'equal))
           (emms-cache-modified-function nil))
      (emms-ui-test-write-file source "source audio")
      (emms-ui-test-write-file destination "existing audio")
      (puthash source track emms-cache-db)
      (should-not (emms-ui--move-organized-track track source root))
      (should (equal (emms-track-name track) source))
      (should (equal (emms-ui-test-read-file source) "source audio"))
      (should (equal (emms-ui-test-read-file destination) "existing audio"))
      (should (eq (gethash source emms-cache-db) track))
      (should-not (gethash destination emms-cache-db)))))
(ert-deftest emms-ui-does-not-move-files-outside-the-configured-root ()
  (emms-ui-test-with-temp-directory root "emms-ui-root-"
    (let* ((outside (make-temp-file "emms-ui-outside-" nil ".m4a" "audio"))
           (track (emms-ui-test-track
                   outside 'info-artist "Artist" 'info-album "Album"
                   'info-title "Title" 'tag-modified t))
           (emms-ui-music-directory root)
           (metadata-events 0))
      (unwind-protect
          (cl-letf (((symbol-function 'emms-ui--refresh-library)
                     (lambda () (ert-fail "library refresh should not run")))
                    ((symbol-function 'emms-ui--metadata-event)
                     (lambda (&rest _) (cl-incf metadata-events))))
            (emms-ui--tag-editor-apply-advice
             (lambda (tracks)
               (emms-track-set (car tracks) 'tag-modified nil))
             (list track))
            (should (file-exists-p outside))
            (should (= metadata-events 1)))
        (when (file-exists-p outside) (delete-file outside))))))
(ert-deftest emms-ui-respects-disabled-automatic-organization ()
  (emms-ui-test-with-temp-directory root "emms-ui-disabled-"
    (let* ((source (expand-file-name "Incoming/source.m4a" root))
           (track (emms-ui-test-track
                   source 'info-artist "Artist" 'info-album "Album"
                   'info-title "Title" 'tag-modified t))
           (emms-ui-music-directory nil)
           (metadata-events 0))
      (emms-ui-test-write-file source "audio")
      (cl-letf (((symbol-function 'emms-ui--refresh-library)
                 (lambda () (ert-fail "library refresh should not run")))
                ((symbol-function 'emms-ui--metadata-event)
                 (lambda (&rest _) (cl-incf metadata-events))))
        (emms-ui--tag-editor-apply-advice
         (lambda (tracks)
           (emms-track-set (car tracks) 'tag-modified nil))
         (list track)))
      (should (file-exists-p source))
      (should (= metadata-events 1)))))
(ert-deftest emms-ui-updates-distinct-cache-and-playlist-track-objects ()
  (emms-ui-test-with-temp-directory root "emms-ui-references-"
    (let* ((source (expand-file-name "Incoming/source.mp3" root))
           (destination (expand-file-name "Artist/Album/05 Title.mp3" root))
           (original (emms-ui-test-track source))
           (edited (emms-ui-test-track
                    source 'info-artist "Artist" 'info-album "Album"
                    'info-title "Title" 'info-tracknumber "5"
                    'orig-track original))
           (filtered-track (emms-ui-test-track source))
           (stashed-track (emms-ui-test-track source))
           (playlist-track (emms-ui-test-track source))
           (emms-cache-db (make-hash-table :test #'equal))
           (filtered (make-hash-table :test #'equal))
           (stashed (make-hash-table :test #'equal))
           (emms-filters-search-caches (list (cons "filtered" filtered)))
           (emms-filters-cache-stash (list (cons "stashed" stashed)))
           (emms-cache-modified-function nil)
           (playlist (generate-new-buffer " *emms-ui-path-playlist*")))
      (unwind-protect
          (progn
            (emms-ui-test-write-file source "audio")
            (puthash source original emms-cache-db)
            (puthash source filtered-track filtered)
            (puthash source stashed-track stashed)
            (with-current-buffer playlist
              (setq-local emms-playlist-buffer-p t)
              (insert (propertize "Track\n" 'emms-track playlist-track)))
            (should (equal (emms-ui--move-organized-track edited source root)
                           destination))
            (should (file-exists-p destination))
            (dolist (track (list original edited filtered-track
                                 stashed-track playlist-track))
              (should (equal (emms-track-name track) destination)))
            (should (eq (gethash destination emms-cache-db) original))
            (should (eq (gethash destination filtered) filtered-track))
            (should (eq (gethash destination stashed) stashed-track))
            (dolist (cache (list emms-cache-db filtered stashed))
              (should-not (gethash source cache))))
        (kill-buffer playlist)))))
(ert-deftest emms-ui-organizes-batch-edits-with-one-library-refresh ()
  (emms-ui-test-with-temp-directory root "emms-ui-batch-"
    (let* ((sources (mapcar (lambda (name)
                              (expand-file-name
                               (concat "Incoming/" name ".m4a") root))
                            '("one" "two")))
           (tracks
            (cl-loop for source in sources
                     for number from 1
                     collect (emms-ui-test-track
                              source 'info-albumartist "Artist"
                              'info-album "Album"
                              'info-title (capitalize (file-name-base source))
                              'info-tracknumber (number-to-string number)
                              'tag-modified t)))
           (emms-ui-music-directory root)
           (emms-cache-db (make-hash-table :test #'equal))
           (emms-cache-modified-function nil)
           (refresh-count 0))
      (dolist (source sources) (emms-ui-test-write-file source "audio"))
      (cl-letf (((symbol-function 'emms-ui--refresh-library)
                 (lambda () (cl-incf refresh-count))))
        (emms-ui--tag-editor-apply-advice
         (lambda (items)
           (dolist (track items)
             (emms-track-set track 'tag-modified nil)))
         tracks))
      (should (= refresh-count 1))
      (should (file-exists-p
               (expand-file-name "Artist/Album/01 One.m4a" root)))
      (should (file-exists-p
               (expand-file-name "Artist/Album/02 Two.m4a" root)))
      (dolist (source sources) (should-not (file-exists-p source))))))
(ert-deftest emms-ui-organizes-only-after-tags-have-been-written ()
  (emms-ui-test-with-temp-directory root "emms-ui-organize-"
    (let* ((source (expand-file-name "Old/Album/old.m4a" root))
           (destination (expand-file-name
                         "Artist/New Album/03 New Title.m4a" root))
           (original (emms-ui-test-track source))
           (edited (copy-sequence original))
           (emms-cache-db (make-hash-table :test #'equal))
           (filtered (make-hash-table :test #'equal))
           (emms-filters-search-caches (list (cons "filtered" filtered)))
           (emms-cache-modified-function nil)
           (emms-ui-music-directory root)
           written refreshed)
      (emms-ui-test-write-file source "audio")
      (dolist (property '((info-albumartist . "Artist")
                          (info-album . "New Album")
                          (info-title . "New Title")
                          (info-tracknumber . "3")
                          (tag-modified . t)))
        (emms-track-set edited (car property) (cdr property)))
      (emms-track-set edited 'orig-track original)
      (puthash source original emms-cache-db)
      (puthash source original filtered)
      (cl-letf (((symbol-function 'emms-ui--refresh-library)
                 (lambda () (setq refreshed t))))
        (should
         (eq (emms-ui--tag-editor-apply-advice
              (lambda (tracks)
                (should (file-exists-p source))
                (setq written t)
                (emms-track-set (car tracks) 'tag-modified nil)
                'applied)
              (list edited))
             'applied)))
      (should written)
      (should refreshed)
      (should-not (file-exists-p source))
      (should (file-exists-p destination))
      (should (equal (emms-track-name original) destination))
      (should (eq (gethash destination emms-cache-db) original))
      (should-not (gethash source emms-cache-db))
      (should (eq (gethash destination filtered) original))
      (should-not (gethash source filtered)))))
(ert-deftest emms-ui-does-not-move-a-file-when-tag-writing-fails ()
  (emms-ui-test-with-temp-directory root "emms-ui-write-failure-"
    (let* ((source (expand-file-name "Incoming/source.m4a" root))
           (destination (expand-file-name "Artist/Album/01 Title.m4a" root))
           (track (emms-ui-test-track
                   source 'info-artist "Artist" 'info-album "Album"
                   'info-title "Title" 'info-tracknumber "1"
                   'tag-modified t))
           (emms-ui-music-directory root)
           (emms-tag-editor-log-buffer " *emms-ui-write-failure-log*")
           (metadata-events 0))
      (unwind-protect
          (progn
            (emms-ui-test-write-file source "audio")
            (cl-letf (((symbol-function 'emms-ui--refresh-library)
                       (lambda () (ert-fail "library refresh should not run")))
                      ((symbol-function 'emms-ui--metadata-event)
                       (lambda (&rest _) (cl-incf metadata-events))))
              (emms-ui--tag-editor-apply-advice
               (lambda (_tracks)
                 (emms-tag-editor-log
                  "Changing tags of %s failed with exit value 1" source))
               (list track)))
            (should (file-exists-p source))
            (should-not (file-exists-p destination))
            (should (= metadata-events 1)))
        (when-let* ((buffer (get-buffer emms-tag-editor-log-buffer)))
          (kill-buffer buffer))))))
(ert-deftest emms-ui-m4a-writer-passes-flat-exiftool-arguments ()
  (let ((track (emms-ui-test-track
                "/music/file.m4a" 'info-title "Title"
                'info-album "Album"))
        arguments)
    (cl-letf (((symbol-function 'executable-find) (lambda (_) "/bin/exiftool"))
              ((symbol-function 'call-process)
               (lambda (&rest args) (setq arguments args) 0)))
      (should (zerop (emms-ui--tag-m4a track))))
    (should (equal (append (seq-take arguments 2)
                           (list (buffer-name (nth 2 arguments)))
                           (nthcdr 3 arguments))
                   '("/bin/exiftool" nil "*EMMS-LOG*" nil
                     "-quiet" "-overwrite_original_in_place"
                     "-ItemList:Title=Title" "-ItemList:Album=Album"
                     "/music/file.m4a")))))
(ert-deftest emms-ui-writes-tags-and-organizes-a-real-m4a-file ()
  (skip-unless (and (executable-find "ffmpeg")
                    (executable-find emms-ui-exiftool-program)))
  (emms-ui-test-with-temp-directory root "emms-ui-real-m4a-"
    (let* ((source (expand-file-name "Incoming/source.m4a" root))
           (destination
            (expand-file-name
             "測試_Artist/Album_ Live/1-04 Who_Now_.m4a" root))
           (original (emms-ui-test-track source))
           (edited (emms-ui-test-track
                    source 'info-artist "測試/Artist"
                    'info-album "Album: Live" 'info-title "Who/Now?"
                    'info-tracknumber "4 of 8" 'info-discnumber "1 of 2"
                    'info-date "2026:09:11" 'info-compilation "No"
                    'tag-modified t 'orig-track original))
           (emms-ui-music-directory root)
           (emms-tag-editor-tagfile-functions
            '(("m4a" . emms-ui--tag-m4a)))
           (emms-tag-editor-log-buffer " *emms-ui-real-m4a-log*")
           (emms-cache-db (make-hash-table :test #'equal))
           (emms-cache-modified-function nil)
           (refresh-count 0))
      (unwind-protect
          (progn
            (should (zerop (emms-ui-test-make-m4a source)))
            (puthash source original emms-cache-db)
            (cl-letf (((symbol-function 'emms-ui--refresh-library)
                       (lambda () (cl-incf refresh-count))))
              (emms-tag-editor-apply (list edited)))
            (should (= refresh-count 1))
            (should-not (file-exists-p source))
            (should (file-exists-p destination))
            (should-not (file-exists-p (concat destination "_original")))
            (dolist (expected '((Artist . "測試/Artist")
                                (Album . "Album: Live")
                                (Title . "Who/Now?")
                                (TrackNumber . "4 of 8")
                                (DiskNumber . "1 of 2")
                                (ContentCreateDate . "2026:09:11")
                                (Compilation . "No")))
              (should
               (equal (emms-ui-test-exiftool-value
                       destination (format "ItemList:%s" (car expected)))
                      (cdr expected))))
            (should (eq (gethash destination emms-cache-db) original))
            (should-not (gethash source emms-cache-db)))
        (when-let* ((buffer (get-buffer emms-tag-editor-log-buffer)))
          (kill-buffer buffer))))))
(ert-deftest emms-ui-tag-editor-setup-preserves-custom-m4a-handlers ()
  (let ((custom-format "custom format")
        (custom-writer #'ignore)
        (emms-tag-editor-formats nil)
        (emms-tag-editor-tagfile-functions nil)
        (emms-tag-editor-tags nil))
    (push (cons "m4a" custom-format) emms-tag-editor-formats)
    (push (cons "m4a" custom-writer) emms-tag-editor-tagfile-functions)
    (emms-ui--setup-tag-editor)
    (should (equal (cdr (assoc "m4a" emms-tag-editor-formats))
                   custom-format))
    (should (eq (cdr (assoc "m4a" emms-tag-editor-tagfile-functions))
                custom-writer))))
(ert-deftest emms-ui-edit-metadata-retains-the-original-track ()
  (let ((original (emms-ui-test-track "/music/file.m4a"
                                      'info-date 2025))
        editable)
    (cl-letf (((symbol-function 'emms-tag-editor-edit-track)
               (lambda (track &optional _) (setq editable track))))
      (emms-ui-edit-metadata original))
    (should-not (eq editable original))
    (should (eq (emms-track-get editable 'orig-track) original))
    (should (equal (emms-track-get editable 'info-date) "2025"))
    (should (= (emms-track-get original 'info-date) 2025))))
(ert-deftest emms-ui-binds-metadata-editing-in-every-view ()
  (dolist (map (list emms-ui-albums-mode-map emms-ui-list-mode-map
                     emms-ui-now-playing-mode-map))
    (should (eq (keymap-lookup map "e") #'emms-ui-edit-metadata))))
(provide 'emms-ui-tests)
;;; emms-ui-tests.el ends here
