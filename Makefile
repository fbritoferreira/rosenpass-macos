SHELL := /bin/bash
ROSENPASS_VERSION ?= v0.2.3
BUILD_DIR := .build
APP_BUILD := app/build
# xcodebuild needs full Xcode; a machine can have CLT selected instead.
XCODE_DEV := $(shell [ -d /Applications/Xcode.app/Contents/Developer ] && echo /Applications/Xcode.app/Contents/Developer)

.PHONY: deps build test lint install-agent uninstall-agent app clean

deps:
	brew install libsodium cmake llvm wireguard-tools wireguard-go xcodegen

build:
	./scripts/build-rosenpass.sh $(ROSENPASS_VERSION)

test: build
	./scripts/test.sh

lint:
	shellcheck scripts/*.sh

install-agent:
	@test "$$(id -u)" = "0" || { echo "run with sudo"; exit 1; }
	./scripts/install-agent.sh

uninstall-agent:
	@test "$$(id -u)" = "0" || { echo "run with sudo"; exit 1; }
	./scripts/uninstall-agent.sh

app:
	cd app && xcodegen generate
	cd app && DEVELOPER_DIR="$(if $(XCODE_DEV),$(XCODE_DEV),$$(xcode-select -p))" xcodebuild \
		-project RosenpassMenuBar.xcodeproj \
		-scheme RosenpassMenuBar \
		-configuration Release \
		-derivedDataPath "$(CURDIR)/$(APP_BUILD)" \
		CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
		build

clean:
	rm -rf $(BUILD_DIR) $(APP_BUILD) app/RosenpassMenuBar.xcodeproj
