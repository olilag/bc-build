# make                          build musl, ncurses, readline and Python
# make install HELENOS=/path    copy Python into a HelenOS tree
# make clean                    remove build output, keep downloads
# make distclean                also remove downloads

MUSL_VERSION ?= 1.2.6
NCURSES_VERSION := 6.6
READLINE_VERSION := 8.3
JOBS ?= $(shell nproc)

BUILD := $(CURDIR)/build
SOURCES := $(CURDIR)/sources
STAMP := $(BUILD)/stamps
MUSL := $(BUILD)/musl-opteron
NCURSES := $(BUILD)/static/ncurses
READLINE := $(BUILD)/static/readline
DIST := $(CURDIR)/dist/python-2.7
MUSL_GCC := $(MUSL)/bin/musl-gcc

MUSL_SRC := musl-cross-make/musl-$(MUSL_VERSION)
PY_SRC := cpython-2.7
ARCH := -march=opteron -mtune=opteron

# Paths as seen from inside HelenOS
TERMINFO_DIR := /lib/terminfo

GNU := https://ftp.gnu.org/gnu
NCURSES_TARBALL := $(SOURCES)/ncurses-$(NCURSES_VERSION).tar.gz
READLINE_TARBALL := $(SOURCES)/readline-$(READLINE_VERSION).tar.gz

# $(call download,URL): save to the target file, only if complete
define download
	mkdir -p $(@D)
	curl -fL $1 -o $@.part
	mv $@.part $@
endef

# $(call extract,TARBALL)
define extract
	mkdir -p $(BUILD) $(STAMP)
	tar xf $1 -C $(BUILD)
endef

.PHONY: all musl ncurses readline python install clean-python clean distclean
all: python
musl: $(STAMP)/musl
ncurses: $(STAMP)/ncurses
readline: $(STAMP)/readline
python: $(STAMP)/python

musl-cross-make/Makefile $(PY_SRC)/configure:
	git submodule update --init $(@D)

$(NCURSES_TARBALL):
	$(call download,$(GNU)/ncurses/$(@F))

$(READLINE_TARBALL):
	$(call download,$(GNU)/readline/$(@F))

$(STAMP)/musl: | musl-cross-make/Makefile
	mkdir -p $(STAMP) $(SOURCES)
	$(MAKE) -C musl-cross-make musl-$(MUSL_VERSION)
	cd $(MUSL_SRC) && CFLAGS="-Os $(ARCH)" ./configure \
	    --prefix=$(MUSL) --disable-shared
	$(MAKE) -C $(MUSL_SRC) -j$(JOBS)
	$(MAKE) -C $(MUSL_SRC) install
	touch $@

$(STAMP)/ncurses: $(STAMP)/musl $(NCURSES_TARBALL)
	$(call extract,$(NCURSES_TARBALL))
	cd $(BUILD)/ncurses-$(NCURSES_VERSION) && CC=$(MUSL_GCC) ./configure \
	    --prefix=$(NCURSES) --with-normal --without-shared \
	    --enable-widec --disable-termcap --disable-db-install \
		--with-default-terminfo-dir=$(TERMINFO_DIR) \
		--with-terminfo-dirs=$(TERMINFO_DIR) CFLAGS="-O2 -fPIC $(ARCH)"
	$(MAKE) -C $(BUILD)/ncurses-$(NCURSES_VERSION) -j$(JOBS)
	$(MAKE) -C $(BUILD)/ncurses-$(NCURSES_VERSION) install
	touch $@

$(STAMP)/readline: $(STAMP)/ncurses $(READLINE_TARBALL)
	$(call extract,$(READLINE_TARBALL))
	cd $(BUILD)/readline-$(READLINE_VERSION) && \
	    CC=$(MUSL_GCC) CPPFLAGS="-I$(NCURSES)/include" LDFLAGS="-L$(NCURSES)/lib" \
	    ./configure --prefix=$(READLINE) --enable-static --disable-shared \
	    --with-curses CFLAGS="-O2 -fPIC $(ARCH)"
	$(MAKE) -C $(BUILD)/readline-$(READLINE_VERSION) -j$(JOBS)
	$(MAKE) -C $(BUILD)/readline-$(READLINE_VERSION) install
	touch $@

$(STAMP)/python: $(STAMP)/readline | $(PY_SRC)/configure
	cd $(PY_SRC) && \
	    CC=$(MUSL_GCC) CFLAGS="-std=c11 -static -no-pie $(ARCH)" \
	    LDFLAGS="-static -no-pie" LINKFORSHARED=" " \
	    ./configure --without-threads --without-ensurepip --disable-shared \
	    --prefix=/ --libdir=/lib --bindir=/app \
	    ac_cv_file__dev_ptmx=no ac_cv_file__dev_ptc=no \
	    ac_cv_have_long_long_format=yes ac_cv_sizeof_pid_t=4
	$(MAKE) -C $(PY_SRC) -j$(JOBS)
	$(MAKE) -C $(PY_SRC) install DESTDIR=$(DIST)
	touch $@

install: $(STAMP)/python
	@test -d "$(HELENOS)/uspace" || { echo "Usage: make install HELENOS=/path/to/helenos"; exit 1; }
	mkdir -p "$(HELENOS)/uspace/overlay/app" "$(HELENOS)/uspace/overlay/lib"
	cp $(DIST)/app/python2.7 "$(HELENOS)/uspace/overlay/app"
	cp -r $(DIST)/lib/python2.7 "$(HELENOS)/uspace/overlay/lib"
	mkdir -p "$(HELENOS)/uspace/overlay$(TERMINFO_DIR)" "$(HELENOS)/uspace/overlay/etc"
	$(NCURSES)/bin/tic -x -e dumb -o "$(HELENOS)/uspace/overlay$(TERMINFO_DIR)" \
		$(BUILD)/ncurses-$(NCURSES_VERSION)/misc/terminfo.src
	cp inputrc "$(HELENOS)/uspace/overlay/etc/inputrc"

clean-python:
	-test ! -f $(PY_SRC)/Makefile || $(MAKE) -C $(PY_SRC) distclean
	rm -f $(STAMP)/python

clean: clean-python
	$(MAKE) -C musl-cross-make clean
	rm -rf $(BUILD) $(CURDIR)/dist $(MUSL_SRC)

distclean: clean
	$(MAKE) -C musl-cross-make distclean
	rm -rf $(SOURCES)
