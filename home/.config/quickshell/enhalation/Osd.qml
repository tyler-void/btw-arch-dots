import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// On-screen display for the volume, mute, mic and brightness keys. actions.sh sends the value it
// has just set (`osd flash <kind> <value> <muted>`, in the background, so a key never waits on
// IPC); this only draws it. A press while it is up updates it in place and restarts the timer.
// Overlay layer, bottom centre of the compositor's chosen output, no keyboard focus, and an empty
// input region: it can never catch a click.
PanelWindow {
    id: win

    property string kind: "volume"           // volume | mic | brightness
    property int value: 0                    // 0-100
    property bool muted: false
    property bool up: false

    readonly property string glyph: kind === "brightness" ? Theme.gBrightness
        : kind === "mic" ? (muted ? Theme.gMicOff : Theme.gMic)
        : (muted || value === 0 ? Theme.gVolumeOff : Theme.gVolume)
    readonly property string label: muted ? "muted" : value + "%"

    anchors { bottom: true }
    margins { bottom: 72 }
    implicitWidth: 360 + 2 * 48               // glass-float room on both sides
    implicitHeight: 64 + 48
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "enhalation-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    visible: up || pill.opacity > 0.01

    function flash(k, v, m) {
        kind = ["volume", "mic", "brightness"].includes(k) ? k : "volume";
        value = Math.max(0, Math.min(100, v));
        muted = !!m;
        up = true;
        hide.restart();
    }

    Timer { id: hide; interval: 1200; onTriggered: win.up = false }

    GlassPanel {
        id: pill
        width: 360
        height: 64
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        radius: height / 2
        opacity: win.up ? 1 : 0
        transform: Translate { y: win.up ? 0 : 10 }
        Behavior on opacity {
            NumberAnimation { duration: win.up ? Theme.durEnter : Theme.durExit
                              easing.type: Easing.OutCubic }
        }

        Row {
            anchors.fill: parent
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            spacing: 16

            Text {
                width: 26
                height: parent.height
                text: win.glyph
                color: win.muted ? Theme.inkMuted : Theme.ink
                font.family: Theme.font
                font.pixelSize: 20
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }

            Rectangle {                              // the well trough, accent fill
                width: parent.width - 26 - 64 - 2 * parent.spacing
                height: 10
                anchors.verticalCenter: parent.verticalCenter
                radius: height / 2
                color: Theme.well
                opacity: win.muted ? Theme.opacityDisabled : 1

                Rectangle {
                    width: Math.max(parent.height, parent.width * win.value / 100)
                    height: parent.height
                    radius: parent.radius
                    color: Theme.accent
                    visible: win.value > 0
                    Behavior on width {
                        NumberAnimation { duration: Theme.durHover; easing.type: Easing.OutCubic }
                    }
                }
            }

            Text {
                width: 64
                height: parent.height
                text: win.label
                color: win.muted ? Theme.inkMuted : Theme.ink
                font.family: Theme.font
                font.pixelSize: 15
                horizontalAlignment: Text.AlignRight
                verticalAlignment: Text.AlignVCenter
            }
        }
    }

    IpcHandler {
        target: "osd"
        // Not `show`: no IPC function may share a name with a `qs ipc` subcommand.
        function flash(kind: string, value: int, muted: bool): void { win.flash(kind, value, muted); }
        function state(): string {
            return JSON.stringify({ up: win.up, kind: win.kind, value: win.value, muted: win.muted });
        }
    }
}
