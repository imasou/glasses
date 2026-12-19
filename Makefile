# glasses — dwm-like window manager for the stream compositor (Nim + Guile)
#   make            build ./glasses
#   make install    install binary and Scheme files under $(PREFIX)
#   make check      headless test under Xvfb (needs stream in $(STREAM_DIR))

NIM      ?= nim
PREFIX   ?= /usr/local
BINDIR   ?= $(PREFIX)/bin
DATADIR  ?= $(PREFIX)/share/glasses
STREAM_DIR ?= ../stream

PKGS     = guile-3.0 xcb xcb-util xcb-keysyms xcb-cursor xcb-randr xkbcommon cairo-xcb pangocairo
CFLAGS  := $(shell pkg-config --cflags $(PKGS))
LIBS    := $(shell pkg-config --libs $(PKGS))
NIMFLAGS ?= -d:release --opt:speed
NIMFLAGS += --mm:orc --threads:off --hints:off --nimcache:build \
            --passC:"$(CFLAGS)" --passL:"$(LIBS)"

SRCS = $(wildcard src/*.nim)

.PHONY: all clean install uninstall check

all: glasses

glasses: $(SRCS)
	$(NIM) c $(NIMFLAGS) -o:$@ src/glasses.nim

install: glasses
	install -Dm0755 glasses $(DESTDIR)$(BINDIR)/glasses
	install -Dm0644 scm/glasses.scm $(DESTDIR)$(DATADIR)/glasses.scm
	install -Dm0644 scm/config.scm $(DESTDIR)$(DATADIR)/config.scm

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/glasses
	rm -rf $(DESTDIR)$(DATADIR)

check: glasses
	$(MAKE) -C $(STREAM_DIR)
	STREAM_DIR=$(STREAM_DIR) scripts/test-headless.py

clean:
	rm -rf build glasses
