# DualSenseCtrl permissions and LaunchAgent diagnostics

Build and test with `make test && make`. Both compilations reject warnings.
The compiler module cache lives in `bin/ModuleCache` so builds work inside the
workspace sandbox. Signing prefers an available Apple Development identity and
falls back to `-` (ad-hoc) when none is available to the build process.

Run `make install` from your normal user session outside the sandbox. It installs
`/Applications/DualSenseCtrl.app`, updates the CLI symlink, and starts a user
LaunchAgent that executes the bundle's binary directly. Only when the old
`~/Applications/DualSenseCtrl.app` exists does installation reset Accessibility
for `com.mellvazoa.dualsense-ctrl` and remove that old copy. A failed reset stops
installation and preserves the old copy for retry. Subsequent installs without
the old copy leave TCC untouched. Do not run the whole install as root: the
LaunchAgent, home paths, and TCC reset belong to the logged-in user.

After migration, enable the `/Applications` copy in System Settings > Privacy &
Security > Accessibility. If the running process still reports denied, restart
it with `launchctl kickstart -k gui/$(id -u)/com.mellvazoa.dualsense-ctrl` and
recheck the daemon's status. Rebuilding with ad-hoc signing or switching between
ad-hoc and Apple Development signing can invalidate an existing grant. Prefer a
consistent Apple Development identity for installed builds; check the identity
printed by `make`.

`/tmp/dualsense_ctrl.status.json` contains the daemon's `accessibilityTrusted`
(AX), `postEventAccess` (CG), `appPath`, `executablePath`, `parentPid`, and
`lastAction`. Input synthesis requires both permission checks. The historical
`blockedByAccessibilityCount` field counts attempts blocked by either preflight,
not events rejected by macOS or independent TCC failures. `lastAction` identifies
the latest attempted input or external command, including a blocked permission
pair, missing executable, spawn failure, or nonzero child exit. A permitted
preflight is not proof that a posted event reached its target.

Startup and permission changes log both checks and paths to stderr. Child stderr,
spawn failures, and nonzero exits also reach `/tmp/dualsense_ctrl.err.log` under
the supplied LaunchAgent. Python is resolved through an explicit PATH; yabai
uses its per-user socket with a CLI fallback, and audio_vol uses an absolute
executable path. Toasts from background actions are dispatched to the main queue.

## Findings on macOS 15.7.1

The observed agent ran the bundle in `~/Applications` (parent mode `0700`), while
`/Applications` was `0775` and had no DualSenseCtrl copy. Controller callbacks and
ticks increased while AX returned false. The installed copy was already signed
with Apple Development; a previous ad-hoc grant was not verified. A signature
verification from the sandbox returned `CSSMERR_TP_NOT_TRUSTED`; repeat
`codesign --verify --strict --verbose=2 /Applications/DualSenseCtrl.app` outside
the sandbox to distinguish a real signing/trust problem from sandbox restrictions.

The private parent directory is a reason to standardize the location, not proof
of why TCC denied this user-owned process. A Settings toggle does not establish
that the running binary matches the identity stored with the permission. Apple
recommends stable signing identities when investigating TCC churn:
[Apple DTS guidance](https://developer.apple.com/forums/thread/730043).
The stored TCC requirement and an outside-sandbox launch comparison were not
available in this investigation, so neither a stale grant nor launch attribution
is established as the sole cause.

## Compare direct LaunchAgent execution with LaunchServices

Do this after installation and granting permission, outside the sandbox, with the
same installed build and without resetting TCC or changing signing between runs.
The production plist stays on direct execution so launchd owns the actual daemon
and its stderr. The temporary variant below runs `open -W -n -a` from launchd,
rather than from a Terminal that might have its own Accessibility grant.

1. With the normal agent running, move a stick, wait five seconds, and save
   `cp /tmp/dualsense_ctrl.status.json /tmp/dualsense-direct.json`.
2. Generate and start an alternate plist using the same label and environment:

   ```sh
   python3 - <<'PY'
   import pathlib, plistlib
   original = pathlib.Path.home() / "Library/LaunchAgents/com.mellvazoa.dualsense-ctrl.plist"
   job = plistlib.loads(original.read_bytes())
   job["ProgramArguments"] = [
       "/usr/bin/open", "-W", "-n", "-a", "/Applications/DualSenseCtrl.app",
       "--stdout", "/tmp/dualsense_ctrl.out.log",
       "--stderr", "/tmp/dualsense_ctrl.err.log",
   ]
   pathlib.Path("/tmp/dualsense-open.plist").write_bytes(plistlib.dumps(job))
   PY
   launchctl bootout "gui/$(id -u)/com.mellvazoa.dualsense-ctrl"
   launchctl bootstrap "gui/$(id -u)" /tmp/dualsense-open.plist
   ```

3. Move a stick again, wait five seconds, and save
   `cp /tmp/dualsense_ctrl.status.json /tmp/dualsense-open.json`.
   Compare both grants, paths, PID/parent PID, blocked count, and last action.
   Counts are per-process; compare whether new actions are blocked, not totals.
   Collect TCC attribution with
   `log stream --debug --predicate 'subsystem == "com.apple.TCC"'` if the grants
   differ. Bundle path alone does not prove identical TCC responsibility.
4. Restore the production agent (also do this if the comparison fails):

   ```sh
   launchctl bootout "gui/$(id -u)/com.mellvazoa.dualsense-ctrl"
   # Ensure the open-launched child has exited before restoring direct execution.
   /usr/bin/pkill -x DualSenseCtrl || true
   launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.mellvazoa.dualsense-ctrl.plist"
   ```

If only the `open` variant succeeds on the identical bundle, investigate launch
attribution. If both fail, investigate the stored grant and signature. If both
succeed after migration/regrant, the old install/grant combination was involved,
but those combined changes alone cannot identify which factor caused the denial.

## Validation limits

The sandbox build and all five unit test suites passed with zero warnings. A
rendered production plist passed `plutil -lint`. Under a minimal LaunchAgent-style
environment, launcher syntax, Python/choose resolution, and `audio_vol get`
succeeded; the read-only yabai query could not connect to its socket. No GUI menu,
volume-changing command, install, TCC reset, or live LaunchAgent A/B comparison was
run in the sandbox. Verify touchpad launcher toggling, window focus, and L2 + right
stick volume actions in the installed session and inspect stderr on failure.
