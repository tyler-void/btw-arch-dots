#!/usr/bin/python3
"""Keep the kinda-mid window on the workspace of the app that is playing audio.

Every second: find the newest uncorked PipeWire playback stream (pactl), the window that
belongs to its process (Wayfire IPC, matched by pid, the tab title breaking ties), and
if that window is on another workspace, move the meter there at the same spot it held on
its own workspace. Your screen never switches; only the meter moves.

Leaves the meter alone while it has focus (you may be dragging it), while it is
minimized, and while nothing is playing.
"""

import json
import os
import subprocess
import sys
import time

from wayfire import WayfireSocket

METER_APP_ID = "kinda-mid"
# Streams that are not "the music": the meter itself, the effects host, test tools.
IGNORED_APPS = {"kinda-mid", "openmeters", "easyeffects", "pw-play", "pw-cat", "speech-dispatcher"}
INTERVAL_S = 1.0


def playing_streams():
    """(process id, media name) of each uncorked playback stream, newest first."""
    try:
        out = subprocess.run(
            ["pactl", "-f", "json", "list", "sink-inputs"],
            capture_output=True, text=True, timeout=3, check=True,
        ).stdout
    except (subprocess.SubprocessError, OSError):
        return []
    streams = []
    for stream in json.loads(out or "[]"):
        props = stream.get("properties", {})
        app = (props.get("application.name") or "").lower()
        pid = props.get("application.process.id")
        if stream.get("corked") or not pid or app in IGNORED_APPS:
            continue
        streams.append((stream["index"], int(pid), props.get("media.name") or ""))
    streams.sort(reverse=True)
    return [(pid, name) for _, pid, name in streams]


def workspace_of(view, output, current):
    """Grid coordinates of the workspace holding the view's centre."""
    g, o = view["geometry"], output["geometry"]
    cx = g["x"] + g["width"] / 2
    cy = g["y"] + g["height"] / 2
    return (current["x"] + int(cx // o["width"]), current["y"] + int(cy // o["height"]))


def source_window(views, pid, media):
    candidates = [v for v in views if v.get("pid") == pid and v.get("role") == "toplevel"
                  and v.get("mapped") and not v.get("minimized")]
    if not candidates:
        return None
    # A browser has one process for all its windows; the tab title tells them apart.
    stem = media.split(" - ")[0].strip().lower()
    titled = [v for v in candidates if stem and stem in (v.get("title") or "").lower()]
    return (titled or candidates)[0]


def follow_once(sock):
    streams = playing_streams()
    if not streams:
        return
    views = sock.list_views()
    meters = [v for v in views if v.get("app-id") == METER_APP_ID and v.get("role") == "toplevel"]
    if not meters:
        return
    meter = meters[0]
    focused = sock.get_focused_view()
    if meter.get("minimized") or (focused and focused.get("id") == meter["id"]):
        return
    for pid, media in streams:
        source = source_window(views, pid, media)
        if source is None:
            continue
        if source.get("output-id") != meter.get("output-id"):
            return  # another monitor: leave placement across outputs to the user
        output = sock.get_output(meter["output-id"])
        current = output["workspace"]
        target = workspace_of(source, output, current)
        if target == workspace_of(meter, output, current):
            return
        width, height = output["geometry"]["width"], output["geometry"]["height"]
        g = meter["geometry"]
        # The meter keeps its spot within a workspace; only the workspace changes.
        x = (target[0] - current["x"]) * width + g["x"] % width
        y = (target[1] - current["y"]) * height + g["y"] % height
        sock.configure_view(meter["id"], int(x), int(y), int(g["width"]), int(g["height"]))
        return


def main():
    while True:
        try:
            sock = WayfireSocket()
            while True:
                follow_once(sock)
                time.sleep(INTERVAL_S)
        except (OSError, ConnectionError, json.JSONDecodeError, KeyError) as error:
            print(f"kinda-mid-follow: {error}; reconnecting", file=sys.stderr)
            time.sleep(3)


if __name__ == "__main__":
    if os.environ.get("WAYLAND_DISPLAY") is None and os.environ.get("WAYFIRE_SOCKET") is None:
        sys.exit("kinda-mid-follow: run inside the Wayfire session")
    main()
