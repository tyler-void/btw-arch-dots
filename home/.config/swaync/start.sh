#!/bin/sh
# Start swaync with per-machine overrides (wayfire.ini [autostart] runs this).
#
#   config.<hostname>.json  keys merged over config.json (objects merge, the rest replaces),
#                           written to $XDG_RUNTIME_DIR/swaync-config.json
#   style.<hostname>.css    loaded instead of style.css; it @imports style.css and adds on top
#
# A machine with neither file (GloriousArch) gets plain `swaync`, exactly as before.
# After editing config.json or an override, restart swaync with this script;
# `swaync-client --reload-config` reloads the merged copy, not the sources.

dir="$HOME/.config/swaync"
host=$(cat /etc/hostname 2>/dev/null)
set --

if [ -n "$host" ] && [ -f "$dir/config.$host.json" ]; then
  merged="${XDG_RUNTIME_DIR:-/tmp}/swaync-config.json"
  if python3 - "$dir/config.json" "$dir/config.$host.json" "$merged" <<'EOF'
import json, sys

def merge(base, over):
    for key, value in over.items():
        if key.startswith("//"):
            continue
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            merge(base[key], value)
        else:
            base[key] = value
    return base

base_path, over_path, out_path = sys.argv[1:]
with open(base_path) as f:
    base = json.load(f)
with open(over_path) as f:
    over = json.load(f)
with open(out_path, "w") as f:
    json.dump(merge(base, over), f, indent=2)
EOF
  then
    set -- -c "$merged"
  fi
fi

if [ -n "$host" ] && [ -f "$dir/style.$host.css" ]; then
  set -- "$@" -s "$dir/style.$host.css"
fi

exec swaync "$@"
