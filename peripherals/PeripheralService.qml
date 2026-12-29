import QtQuick
import Quickshell
import Quickshell.Io


// Headless peripheral battery source, adapted from hl.peripheral_battery's
// BatteryService. Mounted once by the shell as this plugin's service entry
// point; every monitor's Panel.qml reads `devices` from this one instance.
// The laptop battery is left to the stock power panel, so it's always hidden.
Item {
    id: svc

    // --- Public API -------------------------------------------------------
    property var  devices: []          // [{id, type, pct, state, model, charging}]
    property int  lowThreshold: 20     // wired from Widget settings
    property int  criticalThreshold: 10
    property bool notifyOnLow: true
    property int  notifyRepeatMinutes: 0   // 0 = notify once per dip (no repeat)
    readonly property bool hideLaptopBattery: true
    property var  deviceTypes: DeviceIcons.known   // filter set; overridden by Panel.qml
    property bool useUPower: false

    // Devices UPower doesn't expose, read by native hidraw helpers that run
    // alongside either UPower path and are merged at publish time.
    HelperSource {
        id: steamController     // Steam Controller 2 (2026)
        name: "steam_controller_battery"
        onDeviceChanged: svc.publish()
    }
    HelperSource {
        id: aetherMouse         // Cosmic Byte Aether, 2.4 GHz dongle or cable
        name: "cosmic_byte_aether_battery"
        persistent: true        // event-driven: no per-poll process
        onDeviceChanged: svc.publish()
    }
    FluxSource {
        id: flux                // phones, through fluxd
        onDevicesChanged: svc.publish()
    }

    // --- PATH B: parse the `upower` CLI ----------------------------------
    // upower -e         -> device object paths (one per line)
    // upower -i <path>  -> "key: value" block (percentage, state, model, power supply, type)
    property var _pending: []           // paths still to detail this cycle
    property var _collected: []         // parsed devices this cycle

    Process {
        id: enumerate
        command: ["upower", "-e"]
        stdout: SplitParser {
            onRead: function (line) {
                if (line.includes("DisplayDevice") || line.includes("/line_power_")) return;

                _pending.push(line.trim());
            }
        }
        onExited: function (code, status) {
            if (_pending.length == 0) {
                publish();
                return;
            }

            nextDetail();
        }
    }

    Process {
        id: detail
        // command set dynamically to ["upower", "-i", <path>] before running
        property string _path: ""   // path currently being detailed
        // StdioCollector buffers the whole `-i` block; text is ready at exit.
        stdout: StdioCollector { id: detailOut }
        onExited: function (code, status) {
            var device = parseDevice(detailOut.text, detail._path);
            if (device) _collected.push(device);
            nextDetail();
        }
    }

    Timer {
        id: poll
        interval: 30000                // 30s safety net.
        repeat: true
        running: true
        // UPower.devices.valuesChanged only fires when a device is added or
        // removed, not when an existing device's percentage/state changes —
        // so PATH A needs periodic re-publishing too, not just PATH B's CLI scan.
        onTriggered: {
            steamController.refresh();
            if (svc.useUPower) { if (svc._upower) svc._upower.rebuild(); }
            else refresh();
        }
    }

    // PATH A wrapper, instantiated only if Quickshell.Services.UPower resolves.
    property var _upower: null

    Component.onCompleted: {
        var c = Qt.createComponent("UPowerSource.qml");
        if (c.status === Component.Ready) {
            console.log("PATH A: UPower module OK");
            useUPower = true;
            _upower = c.createObject(svc, {
                hideLaptopBattery: Qt.binding(function () { return svc.hideLaptopBattery; }),
                deviceTypes:       Qt.binding(function () { return svc.deviceTypes; })
            });
            // reactive: republish whenever UPower's device set/values change
            _upower.devicesChanged.connect(function () {
                svc.publish();
            });
            svc.publish();
        } else {
            console.log("PATH B: UPower unavailable ->", c.errorString());
            refresh();
        }
    }

    function refresh() {
        if (useUPower) return;         // path A owns the data; ignore poll
        _pending = [];
        _collected = [];
        enumerate.running = true;
    }

    // Parse one `upower -i` block into a device object (or null to drop it).
    function parseDevice(block, path) {
        //   type:         -> normalize to mouse|keyboard|headset|gamepad|pen|other
        //   percentage:   -> "82%" -> 82 (int)
        //   state:        -> discharging|charging|fully-charged
        //   model:        -> string
        //   power supply: -> "yes" means laptop/UPS -> drop when hideLaptopBattery
        // Filters:
        //   - drop if power-supply and hideLaptopBattery
        //   - drop if normalized type not in deviceTypes
        // Return {id: path, type, pct, state, model, charging} or null.
        function field(re) {
            var m = block.match(re);
            return m ? m[1].trim() : "";
        }

        // `upower -i` has NO `type:` key — the type is a bare section-header line
        // (e.g. "  headset") sitting above the indented percentage/state block.
        // Header vocabulary is centralized in DeviceIcons.parseHeaders.
        var headers = DeviceIcons.parseHeaders.join("|");
        var typeMatch = block.match(new RegExp("^[ \\t]+(" + headers + ")\\b[ \\t]*$", "mi"));
        var type = DeviceIcons.normalizeType(typeMatch ? typeMatch[1] : "");

        var pctStr    = field(/percentage:\s*([0-9]+)/);
        var state     = field(/\bstate:\s*(\S+)/);   // peripherals often omit this
        var model     = field(/model:\s*(.+)/);
        var powerSup  = field(/power supply:\s*(\S+)/);

        if (powerSup === "yes" && hideLaptopBattery) return null;
        if (!deviceTypes.includes(type)) return null;

        var pct = parseInt(pctStr, 10);
        if (isNaN(pct)) return null;
        return {id: path, type: type, pct: pct, state: state || "unknown", model: model,
                charging: state === "charging" || state === "fully-charged"};
    }

    function publish() {
        var source = useUPower && _upower ? _upower.devices : _collected;
        var merged = source ? source.slice() : [];

        // Avoid a duplicate if a future kernel/UPower version gains native
        // Steam Controller 2 support while this compatibility path still runs.
        var hasNativeSteamController = false;
        for (var i = 0; i < merged.length; i++) {
            var model = String(merged[i].model || "").toLowerCase();
            if (merged[i].type === "gamepad" && model.includes("steam controller")) {
                hasNativeSteamController = true;
                break;
            }
        }
        var steam = steamController.device;
        if (steam && deviceTypes.includes(steam.type) && !hasNativeSteamController)
            merged.push(steam);
        var aether = aetherMouse.device;
        if (aether && deviceTypes.includes(aether.type))
            merged.push(aether);
        for (var j = 0; j < flux.devices.length; j++)
            if (deviceTypes.includes(flux.devices[j].type)) merged.push(flux.devices[j]);

        devices = merged;
        checkLow(merged);
    }

    // --- Low-battery notify: escalate by tier, re-arm on recharge ---------
    // Per device: { tier, ts } while at warning (1) or critical (2). Re-notify
    // when the tier increases (1 -> 2), or after notifyRepeatMinutes elapses
    // at the same tier (0 = disabled, the original once-per-dip behavior).
    // Once the device charges, its card is taken off the screen, and so is
    // the card of a device that reconnects no longer low. Devices are known
    // by DeviceIcons.pinKey: UPower's object path can change on a reconnect.
    readonly property int fluxLowPercent: 15   // where Flux warns about a phone
    property var _notified: ({})
    property var _phoneCharging: ({})
    property var _present: ({})
    function checkLow(list) {
        var present = {};
        for (var i = 0; i < list.length; i++) {
            var d = list[i];
            var key = DeviceIcons.pinKey(d);
            var appeared = !_present[key];
            present[key] = true;

            // Flux already warns at 15% on its own, with no way to turn it
            // off; a second warning at 20% would only double up. Its card
            // stays until dismissed, so take it down when the phone charges,
            // or reconnects above 15%.
            if (d.type === "phone") {
                if ((d.charging && (appeared || !_phoneCharging[key]))
                    || (appeared && typeof d.pct === "number" && d.pct > fluxLowPercent))
                    dismiss(d.model + " battery is low");
                _phoneCharging[key] = d.charging;
                continue;
            }

            var t = DeviceIcons.tier(d.pct, d.state, lowThreshold, criticalThreshold);
            var entry = _notified[key];

            if (t === 0 && (entry || appeared)) {
                // Charging (tier() is 0 while it charges), back above the
                // threshold, or back after a while and no longer low: a card
                // from before may still be up, even one from before a restart
                // of the shell.
                dismiss(cardPrefix(d));
                delete _notified[key];
            } else if (t > 0 && notifyOnLow) {
                var now = Date.now();
                var escalated = entry && t > entry.tier;
                var dueForRepeat = entry && notifyRepeatMinutes > 0
                    && (now - entry.ts) >= notifyRepeatMinutes * 60000;
                if (!entry || escalated || dueForRepeat) {
                    notify(d, t);
                    _notified[key] = {tier: t, ts: now};
                }
            }
        }
        _present = present;
    }

    function nextDetail() {
        if (_pending.length === 0) { publish(); return; }
        var path = _pending.shift();
        detail._path = path;
        detail.command = ["upower", "-i", path];
        detail.running = true;            // StdioCollector resets per run
    }


    // One process per command, so two devices going low together don't
    // overwrite each other's.
    Component {
        id: oneShot
        Process {
            running: true
            onExited: destroy()
        }
    }
    function run(args) {
        oneShot.createObject(svc, {command: args});
    }

    // Cards are found by a substring of their title (Omarchy's
    // `notifications dismiss`), so every title starts with the device's name.
    function cardPrefix(d) {
        return (d.model || d.type) + ": ";
    }

    // Takes cards off the screen. Omarchy keeps a card it already shows when
    // its sender closes it over D-Bus, so this goes through its IPC instead.
    function dismiss(titlePart) {
        run(["omarchy-shell", "notifications", "dismiss", titlePart]);
    }

    // Any earlier card for the device (a warning now critical, or a repeat)
    // goes first, so they don't stack up.
    function notify(d, tier) {
        var urgency = tier >= 2 ? "critical" : "normal";
        var title = cardPrefix(d) + (tier >= 2 ? "critical battery" : "low battery");
        run(["sh", "-c", 'omarchy-shell notifications dismiss "$1" >/dev/null 2>&1; exec notify-send -u "$2" "$3" "$4"',
             "sh", cardPrefix(d), urgency, title, d.pct + "% left"]);
    }
}
