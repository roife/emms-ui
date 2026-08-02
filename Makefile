EMACS ?= emacs
EMMS_DIR ?= $(HOME)/.emacs.d/straight/build/emms
IMAGE_SLICE_DIR ?= $(HOME)/code/image-slice
LOAD_PATH = -L . -L $(EMMS_DIR) -L $(IMAGE_SLICE_DIR)
SOURCES = emms-ui-core.el emms-ui-albums.el emms-ui-tracks.el emms-ui-now-playing.el emms-ui.el

.PHONY: test compile clean

test:
	$(EMACS) -Q --batch $(LOAD_PATH) -L tests \
	  -l tests/emms-ui-tests.el -f ert-run-tests-batch-and-exit

compile:
	$(EMACS) -Q --batch $(LOAD_PATH) \
	  --eval '(setq byte-compile-error-on-warn t)' \
	  -f batch-byte-compile $(SOURCES)

clean:
	$(RM) *.elc tests/*.elc
