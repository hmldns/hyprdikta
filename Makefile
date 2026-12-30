.DEFAULT_GOAL := build
# Install, verification and removal operate on the same per-user files.
.NOTPARALLEL:
.PHONY: build test install verify uninstall start stop restart status enable disable help

build verify uninstall:
	python3 scripts/install.py $@

# The release build always runs the Rust tests.
test: build

install: build
	python3 scripts/install.py install

ifeq ($(strip $(DESTDIR)),)
start stop restart status:
	systemctl --user $@ hyprdikta.service hyprdikta-ui.service

enable disable:
	systemctl --user $@ hyprdikta-ui.service
else
start stop restart status enable disable:
	@echo "Service control is unavailable with DESTDIR set." >&2
	@exit 1
endif

help:
	@echo "make build (default) or test  Prepare models, build and test"
	@echo "make install                 Build and install for the current user"
	@echo "make verify or uninstall     Check or remove the managed installation"
	@echo "make start, stop, restart or status  Control both user services"
	@echo "make enable or disable       Toggle startup at login"
