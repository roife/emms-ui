;;; emms-ui-tests.el --- Tests for emms-ui -*- lexical-binding: t; -*-

;;; Code:

(require 'ert)
(require 'emms-ui)

(defun emms-ui-test--track (path &rest properties)
  "Create a file track at PATH with PROPERTIES for a test."
  (let ((emms-cache-get-function nil)
        (emms-cache-set-function nil)
        (emms-track-initialize-functions nil)
        (track (emms-track 'file path)))
    (while properties
      (emms-track-set track (pop properties) (pop properties)))
    track))

(ert-deftest emms-ui-filter-supports-fields-quotes-and-negation ()
  (let ((track (emms-ui-test--track
                "/music/La La Land/City of Stars.m4a"
                'info-title "City of Stars"
                'info-artist "Emma Stone"
                'info-album "La La Land"
                'info-genre "Soundtrack"
                'info-year "2016")))
    (should
     (emms-ui-matches-filter-p
      track
      (emms-ui-parse-filter
       "artist:\"Emma Stone\" album:\"La La Land\" -genre:Anime")))
    (should
     (emms-ui-matches-filter-p
      track (emms-ui-parse-filter "stars soundtrack")))
    (should-not
     (emms-ui-matches-filter-p
      track (emms-ui-parse-filter "artist:Aimer")))
    (should-not
     (emms-ui-matches-filter-p
      track (emms-ui-parse-filter "-album:\"La La Land\"")))))

(ert-deftest emms-ui-build-albums-groups-and-orders-tracks ()
  (let* ((second (emms-ui-test--track
                  "/music/Compilation/02 B.m4a"
                  'info-title "B" 'info-artist "Artist B"
                  'info-album "Compilation" 'info-tracknumber "2 of 2"
                  'info-playing-time 80))
         (first (emms-ui-test--track
                 "/music/Compilation/01 A.m4a"
                 'info-title "A" 'info-artist "Artist A"
                 'info-album "Compilation" 'info-tracknumber "1 of 2"
                 'info-playing-time 100))
         (other (emms-ui-test--track
                 "/music/Other/01 C.m4a"
                 'info-title "C" 'info-artist "Artist C"
                 'info-album "Other" 'info-tracknumber "1"
                 'info-playing-time 60))
         (albums (emms-ui-build-albums (list second other first)))
         (compilation
          (seq-find (lambda (album)
                      (equal (emms-ui-album-title album) "Compilation"))
                    albums)))
    (should (= (length albums) 2))
    (should (equal (emms-ui-album-artist compilation) "Various Artists"))
    (should (= (emms-ui-album-duration compilation) 180))
    (should
     (equal (mapcar #'emms-ui-track-title
                    (emms-ui-album-tracks compilation))
            '("A" "B")))))

(ert-deftest emms-ui-sort-albums-handles-numeric-fields-and-direction ()
  (let* ((short (emms-ui--make-album
                 :key "short" :title "Short" :artist "B"
                 :tracks '(one) :duration 60))
         (long (emms-ui--make-album
                :key "long" :title "Long" :artist "A"
                :tracks '(one two) :duration 180))
         (albums (list short long)))
    (should
     (equal (mapcar #'emms-ui-album-title
                    (emms-ui-sort-albums albums 'duration))
            '("Short" "Long")))
    (should
     (equal (mapcar #'emms-ui-album-title
                    (emms-ui-sort-albums albums 'tracks t))
            '("Long" "Short")))))

(ert-deftest emms-ui-parse-lrc-preserves-lines-and-applies-offset ()
  (let* ((lyrics
          (emms-ui-parse-lrc
           (concat "[ar:Example]\n[offset:500]\n"
                   "[00:01.00]First\n\n"
                   "[00:02.50]<00:02.50>Second")))
         (first (nth 0 lyrics))
         (blank (nth 1 lyrics))
         (second (nth 2 lyrics)))
    (should (= (length lyrics) 3))
    (should (= (emms-ui-lyric-line-time first) 1.5))
    (should (equal (emms-ui-lyric-line-text first) "First"))
    (should (null (emms-ui-lyric-line-time blank)))
    (should (equal (emms-ui-lyric-line-text blank) ""))
    (should (= (emms-ui-lyric-line-time second) 3.0))
    (should (equal (emms-ui-lyric-line-text second) "Second"))
    (should (= (emms-ui-current-lyric-index lyrics 2.0) 0))
    (should (= (emms-ui-current-lyric-index lyrics 3.0) 2))))

(ert-deftest emms-ui-album-grid-column-count-is-responsive ()
  (should (= (emms-ui-albums-column-count 1030 190 30) 4))
  (should (= (emms-ui-albums-column-count 190 190 30) 1))
  (should (= (emms-ui-albums-column-count 0 190 30) 1)))

(ert-deftest emms-ui-track-table-allows-raw-emms-properties ()
  (let ((track (emms-ui-test--track
                "/music/Test.m4a" 'info-composer "Joe Hisaishi")))
    (should
     (equal (emms-ui-tracks--display-value track 'info-composer)
            "Joe Hisaishi"))
    (should
     (equal (plist-get
             (emms-ui-tracks--column-definition 'info-composer) :label)
            "Composer"))))

(ert-deftest emms-ui-repeat-cycle-updates-the-playlist-local-state ()
  (let ((playlist (generate-new-buffer " *emms-ui-repeat-test*"))
        (emms-repeat-playlist nil))
    (unwind-protect
        (progn
          (with-current-buffer playlist
            (setq emms-playlist-buffer-p t
                  emms-repeat-track nil))
          (let ((emms-playlist-buffer playlist))
            (cl-letf (((symbol-function 'emms-ui--schedule-refresh)
                       #'ignore))
              (emms-ui-toggle-repeat)
              (should emms-repeat-playlist)
              (should-not (buffer-local-value 'emms-repeat-track playlist))
              (emms-ui-toggle-repeat)
              (should-not emms-repeat-playlist)
              (should (buffer-local-value 'emms-repeat-track playlist))
              (emms-ui-toggle-repeat)
              (should-not emms-repeat-playlist)
              (should-not
               (buffer-local-value 'emms-repeat-track playlist)))))
      (kill-buffer playlist))))

(ert-deftest emms-ui-details-marks-the-current-lyric-with-chevron ()
  (let ((track (emms-ui-test--track
                "/music/Test.m4a"
                'info-title "Test" 'info-artist "Tester"
                'info-lyrics "[00:01.00]First\n[00:02.00]Second"))
        (emms-playing-time 2.2))
    (with-temp-buffer
      (emms-ui-now-playing-mode)
      (setq emms-ui-now-playing--details-view 'lyrics)
      (let* ((details (emms-ui-now-playing--details-string track 80))
             (position (string-match "> Second" details)))
        (should position)
        (should (eq (get-text-property position 'face details)
                    'emms-ui-current-lyric)))
      (setq emms-playing-time 0)
      (should-not
       (string-match "> "
                     (emms-ui-now-playing--details-string track 80))))))

(ert-deftest emms-ui-now-playing-preserves-blank-detail-rows ()
  (should (equal (emms-ui-now-playing--wrap-lines "one\n\nthree\n" 20)
                 '("one" "" "three"))))

(ert-deftest emms-ui-now-playing-composes-both-columns-on-one-line ()
  (let ((track (emms-ui-test--track
                "/music/Test.m4a" 'info-title "Test")))
    (cl-letf (((symbol-function 'window-body-width)
               (lambda (&rest _) 80))
              ((symbol-function 'window-body-height)
               (lambda (&rest _) 40))
              ((symbol-function 'emms-playlist-current-selected-track)
               (lambda () track))
              ((symbol-function 'emms-ui-now-playing--details-string)
               (lambda (&rest _) "Right\n"))
              ((symbol-function 'emms-ui-now-playing--cover-data)
               (lambda (&rest _)
                 (cons "" (list (propertize " " 'display 'cover-slice)))))
              ((symbol-function 'emms-ui-now-playing--left-lines)
               (lambda (&rest _) '("Info")))
              ((symbol-function 'emms-ui-now-playing--focus-current-lyric)
               #'ignore))
      (with-temp-buffer
        (emms-ui-now-playing-mode)
        (setq emms-ui-now-playing--details-view 'lyrics)
        (emms-ui-now-playing--render)
        (goto-char (point-min))
        (forward-line 2)
        (let ((end (line-end-position)))
          (should (text-property-any (point) end 'display 'cover-slice))
          (should (search-forward "│ Right" end t)))))))

(provide 'emms-ui-tests)

;;; emms-ui-tests.el ends here
