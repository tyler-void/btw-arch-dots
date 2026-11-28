import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.UPower

// The battery card inside the swaync control centre. swaync 0.12.6 has no battery widget, so
// the machine's swaync override reserves an empty "label#battery" row at the top of the panel
// and this draws the live card over that slot while the panel is open.
//
// It only runs where that slot exists: swaync/start.sh writes the merged config to
// $XDG_RUNTIME_DIR/swaync-config.json only on a machine with config.<host>.json, and only
// think-arch-think puts label#battery in it. GloriousArch has neither, so this stays idle there.
// The geometry comes from the same file; the slot height (46) and the panel's inner padding (8)
// are in style.think-arch-think.css and must stay in step with cardH and boxPad below.
PanelWindow {
    id: card

    readonly property int cardH: 46
    readonly property int boxPad: 8                   // .control-center .widgets { padding }
    readonly property var dev: UPower.displayDevice

    property var cc: ({})                             // the merged swaync config
    readonly property bool enabled: (cc.widgets || []).includes("label#battery")
                                    && dev.ready && dev.isLaptopBattery
    property bool shown: false                        // swaync's control centre is open

    anchors { top: true; right: true }
    margins {
        top: (cc["control-center-margin-top"] || 0) + boxPad
        right: (cc["control-center-margin-right"] || 0) + boxPad
    }
    implicitWidth: (cc["control-center-width"] || 360) - 2 * boxPad
    implicitHeight: cardH
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay             // above swaync's "top" layer
    WlrLayershell.namespace: "enhalation-battery-card"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    visible: enabled && (shown || body.opacity > 0.01)

    FileView {
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/swaync-config.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: { try { card.cc = JSON.parse(text()); } catch (e) { card.cc = {}; } }
        onLoadFailed: card.cc = {}
    }

    // One JSON line per change: { "count": n, "dnd": b, "visible": b, "inhibited": b }.
    Process {
        id: sub
        command: ["swaync-client", "-s"]
        running: card.enabled
        stdout: SplitParser {
            onRead: line => { try { card.shown = JSON.parse(line).visible === true; } catch (e) {} }
        }
        onExited: { card.shown = false; if (card.enabled) retry.restart(); }   // swaync restarted
    }
    Timer { id: retry; interval: 2000; onTriggered: sub.running = card.enabled }

    function duration(seconds) {
        const m = Math.round(seconds / 60);
        if (m < 1) return "";
        if (m < 60) return m + " min";
        return Math.floor(m / 60) + " h " + String(m % 60).padStart(2, "0") + " min";
    }

    readonly property real level: dev.percentage
    readonly property bool charging: dev.state === UPowerDeviceState.Charging
    readonly property bool low: !UPower.onBattery ? false : level <= 0.15
    readonly property string status: {
        switch (dev.state) {
        case UPowerDeviceState.Charging: {
            const t = duration(dev.timeToFull);
            return "Charging" + (t ? " · " + t : "");
        }
        case UPowerDeviceState.Discharging: {
            const t = duration(dev.timeToEmpty);
            const w = dev.changeRate > 0 ? dev.changeRate.toFixed(1) + " W" : "";
            return [t ? t + " left" : "On battery", w].filter(s => s).join(" · ");
        }
        case UPowerDeviceState.FullyCharged: return "Full";
        case UPowerDeviceState.PendingCharge: return "Plugged in · holding charge";
        default: return UPower.onBattery ? "On battery" : "Plugged in";
        }
    }

    Item {
        id: body
        anchors.fill: parent
        opacity: card.shown ? 1 : 0
        transform: Translate { y: card.shown ? 0 : -6 }   // swaync's enh-panel-in, same timing

        Behavior on opacity {
            NumberAnimation {
                duration: card.shown ? Theme.durEnter : Theme.durExit
                easing.type: Easing.BezierSpline
                easing.bezierCurve: card.shown ? Theme.easeOutExpo : Theme.easeExit
            }
        }

        Rectangle {                                   // the same cell as .widget-dnd / .widget-volume
            anchors.fill: parent
            radius: 14
            color: Qt.alpha(Theme.ink, 0x0a / 255)
            Rectangle {                               // inset 0 1px 0: the lit top edge
                x: parent.radius; width: parent.width - 2 * parent.radius; height: 1
                color: Qt.alpha(Theme.glassEdge, 0x15 / 255)
            }
        }

        Row {
            anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            spacing: 10

            Item {                                    // drawn, so no glyph joins the GLYPHS table
                width: 27; height: 14
                anchors.verticalCenter: parent.verticalCenter
                Rectangle {
                    id: shell
                    width: 24; height: 14; radius: 3
                    color: "transparent"
                    border.width: 1.5
                    border.color: Theme.inkMuted
                    Rectangle {
                        x: 3; y: 3
                        height: parent.height - 6
                        width: Math.max(2, (parent.width - 6) * Math.min(1, card.level))
                        radius: 1.5
                        color: card.low ? Theme.danger : card.charging ? Theme.accent : Theme.spark
                    }
                }
                Rectangle {
                    anchors { left: shell.right; leftMargin: 1; verticalCenter: shell.verticalCenter }
                    width: 2; height: 6; radius: 1
                    color: Theme.inkMuted
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Math.round(card.level * 100) + "%"
                font { family: Theme.font; pixelSize: 13; weight: Font.DemiBold }
                color: card.low ? Theme.danger : Theme.ink
            }
        }

        Text {
            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            text: card.status
            font { family: Theme.font; pixelSize: 12 }
            color: Theme.inkMuted
        }
    }

    IpcHandler {
        target: "batterycard"
        function state(): string {
            return JSON.stringify({ enabled: card.enabled, shown: card.shown, level: card.level,
                                    status: card.status, width: card.implicitWidth,
                                    top: card.margins.top, right: card.margins.right });
        }
    }
}
