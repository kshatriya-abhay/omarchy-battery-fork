# omarchy-battery-fork

My fork of Omarchy's built-in `omarchy.power` bar widget (laptop battery, power
profiles, system stats), installed as `abhay.power`. It adds peripheral
batteries (mouse, keyboard, headset, controllers), adapted from
`hl.peripheral_battery` (source: `/data/Projects/omarchy-peripheral-battery`).

## Layout

- `Panel.qml`, `Model.js`, `manifest.json`: the stock plugin files, edited.
  Keep changes to these small, so upstream merges stay easy.
- `peripherals/`: everything new. `PeripheralService.qml` is the shell service
  entry point (one instance shared by every monitor), `PeripheralSection.qml`
  is the popup section, `DeviceIcons.qml` is a singleton registered in
  `peripherals/qmldir`.
- Devices UPower doesn't expose are read by small C helpers over hidraw
  (`steam_controller_battery.c`, `cosmic_byte_aether_battery.c`). Each one is
  a `HelperSource` in `PeripheralService.qml`, compiled on first use by
  `build_helper.sh <name>` into `~/.cache/abhay-power-peripherals/`. Every
  line a helper prints is the device's state (`{id, type, pct, state, model,
  charging}`, pct may be null) or `{"absent": true}`. The Steam one is
  one-shot: it runs on the 30 s poll and prints nothing when the controller is
  absent. The Aether one is `persistent: true`: it runs for the life of the
  shell and prints a line only when the reading changes.
- Phones come from Flux (the `omarchy-flux` package's fluxd), through
  `FluxSource.qml`: it runs `flux-cli watch` for the life of the shell, which
  prints fluxd's whole state as one JSON line per change, and keeps each paired
  phone that is `online` with a `battery.charge`. fluxd may keep the last reading
  after the phone disconnects, so an offline phone is hidden, not shown stale.
  If fluxd is down, watch exits and is retried every 30 s. Phones never get the
  plugin's low-battery notification: Flux already sends its own at 15% and
  can't be told not to.
- Low-battery cards are titled `<device>: low battery` (or `critical
  battery`), and taken off the screen once the device charges (or is back
  above the threshold), when it reconnects (or the shell starts) no longer
  low, or before a newer card for the same device. Devices are tracked by
  `pinKey`, since UPower's object path can change on a reconnect. That
  goes through Omarchy's `omarchy-shell notifications dismiss <title
  substring>`: a D-Bus `CloseNotification` doesn't work, because Omarchy keeps
  a card it already shows when its sender closes it. Flux's own card for a
  phone (`<phone> battery is low`) is dismissed the same way when the phone
  starts charging, or reconnects above Flux's 15%.
- Pins: the pin on a popup row adds the device's `DeviceIcons.pinKey`
  (`type:model`, stable across reconnects, unlike UPower's object path) to
  the `pinnedPeripherals` setting. Right-click on the bar icon (`cycleDisplay`)
  cycles icon, icon + percentage (`showPercentage`), and icon + the connected
  pinned devices (`showPeripherals`), skipping the last while none is
  connected. That mode draws `PeripheralBarStrip.qml` (one pill per device)
  left of the stock BarIconButton, which is pushed right by `stripWidth`; the
  widget's width and `openPanelIndicatorWidth` add `stripWidth` too. It's
  items, not the button's `labelText`, because the bar font is monospaced:
  text can't make the gap inside a device narrower than the gap between two.
- The Aether helper is event-driven to stay cheap: inotify on `/dev` for
  hotplug, no requests at all on the cable, and on the dongle one reading
  every 5 min, sent only after the mouse sends some input (so a sleeping
  mouse is never asked). Build it with `-DAETHER_TRACE` to log its activity
  to stderr.
- Cosmic Byte Aether protocol (from the Orbit web configurator's
  `AetherDriver.js`): SET_FEATURE `09 81 01 00…` on the `0xFF05` interface,
  reply is input report `09 <battery%> …`. Once asked, the mouse pushes its
  state every 5 s on its own and ignores requests in between, so the helper
  re-sends every second for up to 6 s, then closes the node until the next
  reading. The first report after the radio link comes up (dongle plugged
  in, boot, or the mouse waking from sleep) is a placeholder (seen: 0 and 50,
  every other byte identical). A wake can't be told from ordinary movement,
  so every reading skips the first report and takes the next, 5 s later.
  On the cable
  it always reads 100, so the wired PID (`0x5B49`) alone means charging and
  the helper prints `"pct": null`; the popup then shows "Charging", no bar.

## Branches

- `upstream`: the stock files from `/usr/share/omarchy/shell/plugins/panels/power/`,
  exactly as shipped, one commit per Omarchy version.
- `main`: `upstream` plus my changes.

To take a new stock version, run `./sync-upstream.sh` on a clean `main`. It
copies the installed stock plugin onto `upstream` and commits it as "sync with
upstream omarchy <version>" if anything changed, then cherry-picks that onto
`main`. On success it copies the plugin into place and restarts the shell.
Pushing both branches to `origin` is off by default; this clone turns it on
with `git config sync-upstream.push true` (or pass `--push`). On a
conflict it aborts, puts `upstream` back so the next run retries, and prints
the commands to resolve it by hand. It always exits 0. It runs after every `omarchy update` through the symlink
`~/.config/omarchy/hooks/post-update.d/omarchy-battery-fork-sync.hook`.

## After every change

1. **Copy the code into the installed plugin.** The shell runs the copy in
   `~/.config/omarchy/plugins/abhay.power/`, not this repo:
   ```bash
   rsync -a --delete --exclude .git --exclude CLAUDE.md --exclude sync-upstream.sh \
     /data/Projects/omarchy-battery-fork/ ~/.config/omarchy/plugins/abhay.power/
   ```
2. **Restart the shell** so the changes apply (the service and the qmldir
   singleton aren't reliably picked up by hot-reload):
   ```bash
   omarchy restart shell
   ```
3. Check the shell log for QML errors mentioning `abhay.power` or `peripherals/`:
   `quickshell log -p /usr/share/omarchy/shell | grep -iE 'abhay.power/|peripherals/|Error'`

To test without clicking: `omarchy-shell omarchy.power open|close|cycleDisplay`
(the clone keeps the built-in IPC target), then screenshot with `grim`.

Never edit `/usr/share/omarchy/`; it belongs to the omarchy package.
