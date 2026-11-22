#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ZEN_SUPPORT_DIR="$HOME/Library/Application Support/zen"
PROFILES_INI="$ZEN_SUPPORT_DIR/profiles.ini"

if [ ! -f "$PROFILES_INI" ]; then
    echo "[!] Zen profiles.ini not found at $PROFILES_INI — launch Zen once first."
    exit 1
fi

PROFILE_DIR="$(python3 - "$PROFILES_INI" "$ZEN_SUPPORT_DIR" <<'PY'
import configparser
import os
import sys

ini_path, base_dir = sys.argv[1], sys.argv[2]
cp = configparser.ConfigParser(interpolation=None)
cp.read(ini_path, encoding="utf-8")

selected = None
for sec in cp.sections():
    if sec.startswith("Install") and "Default" in cp[sec]:
        selected = os.path.join(base_dir, cp[sec]["Default"])
        break

if not selected:
    for sec in cp.sections():
        if sec.startswith("Profile") and cp[sec].get("Default") == "1":
            p = cp[sec].get("Path", "")
            is_rel = cp[sec].get("IsRelative", "1") == "1"
            selected = os.path.join(base_dir, p) if is_rel else p
            break

if not selected:
    for sec in cp.sections():
        if sec.startswith("Profile") and "Path" in cp[sec]:
            p = cp[sec]["Path"]
            is_rel = cp[sec].get("IsRelative", "1") == "1"
            selected = os.path.join(base_dir, p) if is_rel else p
            break

if selected:
    print(selected)
PY
)"

if [ -z "$PROFILE_DIR" ] || [ ! -d "$PROFILE_DIR" ]; then
    echo "[!] Could not resolve active Zen profile directory."
    exit 1
fi

echo "[*] Applying Zen config to profile: $PROFILE_DIR"
mkdir -p "$PROFILE_DIR/chrome"

# Copy rather than symlink across macOS TCC-protected ~/Documents so sandboxed
# content processes can always read userContent.css reliably (remove any old symlink first).
rm -f "$PROFILE_DIR/user.js" "$PROFILE_DIR/chrome/userChrome.css" "$PROFILE_DIR/chrome/userContent.css"
cp "$SCRIPT_DIR/user.js" "$PROFILE_DIR/user.js"
cp "$SCRIPT_DIR/chrome/userChrome.css" "$PROFILE_DIR/chrome/userChrome.css"
cp "$SCRIPT_DIR/chrome/userContent.css" "$PROFILE_DIR/chrome/userContent.css"

if pgrep -f "/Applications/Zen.app/Contents/MacOS/zen" >/dev/null 2>&1; then
    echo "[!] Zen is currently running — skipped xulstore.json and prefs.js cleanup."
    echo "    Quit Zen and re-run $0 so user.js prefs take full effect."
    exit 0
fi

python3 - "$PROFILE_DIR" <<'PY'
import json
import os
import re
import sys

profile_dir = sys.argv[1]

# 1. Remove stale compact/hidden sidebar transform persisted in xulstore.json
xulstore_path = os.path.join(profile_dir, "xulstore.json")
if os.path.isfile(xulstore_path):
    with open(xulstore_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    browser_xul = data.get("chrome://browser/content/browser.xhtml", {})
    if "navigator-toolbox" in browser_xul:
        del browser_xul["navigator-toolbox"]
        with open(xulstore_path, "w", encoding="utf-8") as f:
            json.dump(data, f, separators=(",", ":"))

# 2. Strip runtime prefs in prefs.js that override user.js defaults
prefs_path = os.path.join(profile_dir, "prefs.js")
managed_prefixes = (
    '"zen.view.use-single-toolbar"',
    '"zen.view.sidebar-expanded"',
    '"zen.tabs.vertical"',
    '"zen.tabs.vertical.right-side"',
    '"zen.view.compact.enable-at-startup"',
    '"zen.view.compact.hide-tabbar"',
    '"zen.view.compact.hide-toolbar"',
    '"zen.view.window.scheme"',
    '"zen.widget.macos.window-vibrancy"',
    '"zen.widget.macos.window-material"',
    '"zen.view.grey-out-inactive-windows"',
    '"zen.theme.content-element-separation"',
    '"zen.theme.acrylic-urlbar"',
    '"zen.view.mac.show-three-dot-menu"',
    '"zen.watermark.enabled"',
    '"zen.urlbar.replace-newtab"',
    '"browser.newtabpage.enabled"',
    '"browser.toolbars.bookmarks.visibility"',
    '"browser.theme.content-theme"',
    '"browser.theme.toolbar-theme"',
    '"layout.css.prefers-color-scheme.content-override"',
    '"ui.systemUsesDarkTheme"',
    '"browser.tabs.allow_transparent_browser"',
    '"mod.sameerasw.zen_bg_color_enabled"',
    '"mod.sameerasw_zen_light_tint"',
    '"mod.sameerasw.zen_no_shadow"',
    '"mod.sameerasw.zen_tab_switch_anim"',
)
if os.path.isfile(prefs_path):
    with open(prefs_path, "r", encoding="utf-8") as f:
        lines = f.readlines()
    filtered = [
        line for line in lines
        if not any(pref in line for pref in managed_prefixes)
    ]
    if len(filtered) != len(lines):
        with open(prefs_path, "w", encoding="utf-8") as f:
            f.writelines(filtered)

# 3. Ensure Transparent Zen mod remains enabled in zen-themes.json and zen-themes.css
MOD_ID = "642854b5-88b4-4c40-b256-e035532109df"
themes_json_path = os.path.join(profile_dir, "zen-themes.json")
if os.path.isfile(themes_json_path):
    with open(themes_json_path, "r", encoding="utf-8") as f:
        themes = json.load(f)
    if MOD_ID in themes and not themes[MOD_ID].get("enabled", True):
        themes[MOD_ID]["enabled"] = True
        with open(themes_json_path, "w", encoding="utf-8") as f:
            json.dump(themes, f, indent=2)

themes_css_path = os.path.join(profile_dir, "chrome", "zen-themes.css")
import_line = f'@import url("zen-themes/{MOD_ID}/chrome.css");'
if os.path.isdir(os.path.join(profile_dir, "chrome", "zen-themes", MOD_ID)):
    existing = ""
    if os.path.isfile(themes_css_path):
        with open(themes_css_path, "r", encoding="utf-8") as f:
            existing = f.read()
    if MOD_ID not in existing:
        with open(themes_css_path, "a", encoding="utf-8") as f:
            if existing and not existing.endswith("\n"):
                f.write("\n")
            f.write(import_line + "\n")
PY

echo "[+] Zen configuration linked and cleaned."
