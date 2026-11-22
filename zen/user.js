// Zen Browser configuration — smoky macOS HUD vibrancy + Multiple Toolbars layout
// Managed in dotfiles (zen/user.js) and applied via zen/apply.sh

// 1. Layout: Multiple Toolbars (top horizontal URL bar + always-visible collapsed left sidebar)
user_pref("zen.view.use-single-toolbar", false);
user_pref("zen.view.sidebar-expanded", false);
user_pref("zen.tabs.vertical", true);
user_pref("zen.tabs.vertical.right-side", false);
user_pref("zen.view.compact.enable-at-startup", false);
user_pref("zen.view.compact.hide-tabbar", false);
user_pref("zen.view.compact.hide-toolbar", false);
user_pref("zen.view.mac.show-three-dot-menu", false);
user_pref("zen.theme.content-element-separation", 0);
user_pref("zen.theme.hide-unified-extensions-button", false);
user_pref("zen.theme.acrylic-urlbar", true);
user_pref("zen.watermark.enabled", false);

// Hide bookmarks toolbar and keep new tab blank/transparent
user_pref("browser.toolbars.bookmarks.visibility", "never");
user_pref("browser.newtabpage.enabled", false);
user_pref("zen.urlbar.replace-newtab", false);
user_pref("browser.newtabpage.activity-stream.feeds.topsites", false);
user_pref("browser.newtabpage.activity-stream.feeds.section.topstories", false);
user_pref("browser.newtabpage.activity-stream.showSearch", false);
user_pref("browser.newtabpage.activity-stream.showWeather", false);
user_pref("browser.newtabpage.activity-stream.showSponsoredTopSites", false);
user_pref("browser.newtabpage.activity-stream.showSponsored", false);
user_pref("browser.newtabpage.activity-stream.asrouter.userprefs.cfr.addons", false);
user_pref("browser.newtabpage.activity-stream.asrouter.userprefs.cfr.features", false);

// 2. Dark scheme & macOS HUDWindow smoky vibrancy (even if macOS is in Light mode)
user_pref("zen.view.window.scheme", 0);
user_pref("browser.theme.content-theme", 0);
user_pref("browser.theme.toolbar-theme", 0);
user_pref("layout.css.prefers-color-scheme.content-override", 0);
user_pref("ui.systemUsesDarkTheme", 1);

user_pref("zen.widget.macos.window-vibrancy", true);
// NSVisualEffectMaterial: 1 = hudWindow (dark smoky blur matching reference screenshots)
user_pref("zen.widget.macos.window-material", 1);
user_pref("zen.view.grey-out-inactive-windows", false);

// 3. Transparency & rendering pipeline
user_pref("browser.tabs.allow_transparent_browser", true);
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
user_pref("layout.css.backdrop-filter.enabled", true);
user_pref("gfx.webrender.all", true);
user_pref("extensions.autoDisableScopes", 0);

// 4. Transparent Zen mod tuning (keep tabs/images/text crisp and opaque)
user_pref("mod.sameerasw.zen_bg_color_enabled", false);
user_pref("mod.sameerasw_zen_light_tint", false);
user_pref("mod.sameerasw.zen_no_shadow", true);
user_pref("mod.sameerasw.zen_tab_switch_anim", false);
