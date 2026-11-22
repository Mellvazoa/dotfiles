APP = bin/AronaControl.app
BIN = $(APP)/Contents/MacOS/AronaControl
SRCS = Theme.swift NetworkServices.swift Components.swift ControlHubView.swift main.swift
SWIFTC = swiftc
SWIFTFLAGS = -O -module-cache-path bin/ModuleCache -framework AppKit -framework CoreWLAN -framework CoreLocation -framework IOBluetooth -framework SystemConfiguration -framework QuartzCore

APP_DEST = /Applications/AronaControl.app
SIGN_IDENTITY := $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development:/ {print $$2; exit}')
ifeq ($(SIGN_IDENTITY),)
SIGN_IDENTITY := -
endif

all: $(BIN)

$(BIN): $(SRCS) Info.plist Makefile
	@mkdir -p $(APP)/Contents/MacOS bin/ModuleCache
	$(SWIFTC) $(SWIFTFLAGS) -warnings-as-errors -o $@ $(SRCS)
	cp Info.plist $(APP)/Contents/Info.plist
	codesign --force --deep --sign "$(SIGN_IDENTITY)" --identifier com.mellvazoa.arona-control $(APP)
	@echo "Build complete: $(APP) (signed with $(SIGN_IDENTITY))"

install: $(BIN) arona-control.sh
	@mkdir -p /Applications "$(HOME)/.local/bin"
	rm -rf "$(APP_DEST)"
	cp -R "$(APP)" "$(APP_DEST)"
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$(APP_DEST)" >/dev/null 2>&1 || true
	ln -sf "$(APP_DEST)/Contents/MacOS/AronaControl" "$(HOME)/.local/bin/control_hub"
	cp arona-control.sh "$(HOME)/.local/bin/arona-control"
	chmod +x "$(HOME)/.local/bin/arona-control"
	@echo "Installed $(APP_DEST), ~/.local/bin/control_hub, and ~/.local/bin/arona-control"

clean:
	rm -rf bin/

.PHONY: all install clean
