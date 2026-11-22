TARGET = bin/bar_popup
SRCS = ../control_hub/Theme.swift ../control_hub/Components.swift Services.swift Controls.swift PopupView.swift main.swift
SWIFTC = swiftc
SWIFTFLAGS = -O -module-cache-path bin/ModuleCache -framework AppKit -framework CoreAudio -framework AudioToolbox -framework IOKit -framework Carbon -framework QuartzCore

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	@mkdir -p bin/ModuleCache
	$(SWIFTC) $(SWIFTFLAGS) -warnings-as-errors -o $@ $(SRCS)
	@echo "Build complete: $(TARGET)"

install: $(TARGET)
	@mkdir -p "$(HOME)/.local/bin"
	cp $(TARGET) "$(HOME)/.local/bin/bar_popup"
	@chmod +x "$(HOME)/.local/bin/bar_popup"
	@echo "Installed ~/.local/bin/bar_popup"

clean:
	rm -rf bin/

.PHONY: all install clean
