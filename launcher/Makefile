TARGET = bin/arona-launcher
SRCS = ../control_hub/Theme.swift LauncherEngine.swift main.swift
SWIFTC = swiftc
SWIFTFLAGS = -O -module-cache-path bin/ModuleCache -framework AppKit -framework QuartzCore

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	@mkdir -p bin/ModuleCache
	$(SWIFTC) $(SWIFTFLAGS) -warnings-as-errors -o $@ $(SRCS)
	@echo "Build complete: $(TARGET)"

install: $(TARGET)
	@mkdir -p "$(HOME)/.local/bin"
	cp $(TARGET) "$(HOME)/.local/bin/arona-launcher"
	@chmod +x "$(HOME)/.local/bin/arona-launcher"
	@echo "Installed ~/.local/bin/arona-launcher"

clean:
	rm -rf bin/

.PHONY: all install clean
