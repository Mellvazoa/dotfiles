APP = bin/DualSenseCtrl.app
BIN = $(APP)/Contents/MacOS/DualSenseCtrl
SRCS = Config.swift ActionDiagnostics.swift InputSynthesizer.swift SystemActions.swift DualSenseFeedback.swift HudOverlay.swift ControllerEngine.swift main.swift
SWIFTC = swiftc
SWIFTFLAGS = -O -module-cache-path bin/ModuleCache -framework AppKit -framework CoreGraphics -framework ApplicationServices -framework GameController -framework CoreHaptics -framework QuartzCore

UID := $(shell id -u)
PLIST_DEST = $(HOME)/Library/LaunchAgents/com.mellvazoa.dualsense-ctrl.plist
APP_DEST = /Applications/DualSenseCtrl.app
LEGACY_APP = $(HOME)/Applications/DualSenseCtrl.app

TEST_BIN = bin/dualsense_ctrl_tests
TEST_SRCS = Config.swift ActionDiagnostics.swift InputSynthesizer.swift DualSenseFeedback.swift Tests.swift

SIGN_IDENTITY := $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development:/ {print $$2; exit}')
ifeq ($(SIGN_IDENTITY),)
SIGN_IDENTITY := -
endif

all: $(BIN)

test: $(TEST_BIN)
	./$(TEST_BIN)

$(TEST_BIN): $(TEST_SRCS) Makefile
	@mkdir -p bin
	$(SWIFTC) $(SWIFTFLAGS) -parse-as-library -warnings-as-errors -o $@ $(TEST_SRCS)

$(BIN): $(SRCS) Info.plist Makefile
	@mkdir -p $(APP)/Contents/MacOS
	$(SWIFTC) $(SWIFTFLAGS) -warnings-as-errors -o $@ $(SRCS)
	cp Info.plist $(APP)/Contents/Info.plist
	codesign --force --deep --sign "$(SIGN_IDENTITY)" --identifier com.mellvazoa.dualsense-ctrl $(APP)
	@echo "Build complete: $(APP) (signed with $(SIGN_IDENTITY))"

install: $(BIN)
	@mkdir -p /Applications "$(HOME)/.local/bin" "$(HOME)/Library/LaunchAgents"
	@launchctl bootout gui/$(UID)/com.mellvazoa.dualsense-ctrl >/dev/null 2>&1 || true
	rm -rf "$(APP_DEST)"
	cp -R "$(APP)" "$(APP_DEST)"
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$(CURDIR)/$(APP)" >/dev/null 2>&1 || true
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$(APP_DEST)" >/dev/null 2>&1 || true
	@if [ -e "$(LEGACY_APP)" ] || [ -L "$(LEGACY_APP)" ]; then \
		tccutil reset Accessibility com.mellvazoa.dualsense-ctrl && rm -rf "$(LEGACY_APP)"; \
	fi
	ln -sf "$(APP_DEST)/Contents/MacOS/DualSenseCtrl" "$(HOME)/.local/bin/dualsense_ctrl"
	sed -e "s|__HOME__|$(HOME)|g" -e "s|__APP_PATH__|$(APP_DEST)|g" com.mellvazoa.dualsense-ctrl.plist.template > "$(PLIST_DEST)"
	launchctl bootstrap gui/$(UID) "$(PLIST_DEST)"
	@echo "Installed $(APP_DEST), ~/.local/bin/dualsense_ctrl, and started LaunchAgent"

clean:
	rm -rf bin/

.PHONY: all install clean test
