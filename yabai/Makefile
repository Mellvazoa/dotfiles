MODULE_CACHE := bin/ModuleCache
SWIFT_FLAGS := -O -warnings-as-errors -module-cache-path $(MODULE_CACHE)

.PHONY: all clean

all: bin/win_animd

bin/win_animd: win_animd.swift
	@mkdir -p bin $(MODULE_CACHE)
	swiftc $(SWIFT_FLAGS) $< -o $@ -framework AppKit -framework CoreGraphics -framework QuartzCore

clean:
	rm -rf bin
