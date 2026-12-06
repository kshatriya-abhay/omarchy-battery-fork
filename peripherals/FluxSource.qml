import QtQuick
import Quickshell.Io

// Phones connected through Flux (fluxd, from the omarchy-flux package).
// `flux-cli watch` prints fluxd's whole state as one JSON line on every
// change; each paired phone that is online and has reported a charge becomes
// a device. fluxd may keep the last battery reading after the phone goes
// offline, so an offline phone is left out rather than shown stale.
// If fluxd isn't running, watch exits and is retried every 30 s. If flux-cli
// isn't installed, the source stays empty and quiet.
Item {
    id: src

    property var devices: []            // [{id, type, pct, state, model, charging}]

    // Every event carries the whole state (clipboard, agents, ...), so most
    // change nothing here; compare before assigning so the popup isn't
    // rebuilt for them.
    function update(list) {
        if (JSON.stringify(list) !== JSON.stringify(devices)) devices = list;
    }

    function phones(state) {
        var list = [];
        var all = state && state.devices ? state.devices : [];
        for (var i = 0; i < all.length; i++) {
            var d = all[i];
            var b = d.battery;
            if (d.type !== "phone" || !d.paired || !d.online || !b) continue;
            if (typeof b.charge !== "number" || b.charge < 0) continue;
            var state_ = b.charging ? (b.charge >= 100 ? "fully-charged" : "charging") : "discharging";
            list.push({id: "flux:" + d.id, type: "phone", pct: b.charge, state: state_,
                       model: d.name || "Phone", charging: !!b.charging});
        }
        return list;
    }

    Process {
        id: watch
        command: ["sh", "-c", "command -v flux-cli >/dev/null || exit 127; exec flux-cli watch"]
        running: true
        stdout: SplitParser {
            onRead: function (line) {
                var msg;
                try {
                    msg = JSON.parse(line);
                } catch (error) {
                    return;
                }
                if (msg.event === "state") src.update(src.phones(msg.data));
            }
        }
        onExited: function (code, status) {
            src.update([]);
            if (code !== 127) retry.start();   // 127: Flux isn't installed
        }
    }

    Timer {
        id: retry
        interval: 30000
        onTriggered: watch.running = true
    }
}
