TARGET = bin/menu_guard
SRC = main.swift
SWIFTC = swiftc
SWIFTFLAGS = -O -module-cache-path bin/ModuleCache -framework CoreGraphics -framework Foundation

all: $(TARGET)

$(TARGET): $(SRC) Makefile
	@mkdir -p bin/ModuleCache
	$(SWIFTC) $(SWIFTFLAGS) -warnings-as-errors -o $@ $(SRC)
	@echo "Build complete: $(TARGET)"

install: $(TARGET)
	@mkdir -p "$(HOME)/.local/bin"
	cp $(TARGET) "$(HOME)/.local/bin/menu_guard"
	@chmod +x "$(HOME)/.local/bin/menu_guard"
	@echo "Installed ~/.local/bin/menu_guard"

clean:
	rm -rf bin/

.PHONY: all install clean
