#!/usr/bin/env bash
# Live probe: fm-spawn a real Droid scout from a parent carrying CLAUDECODE=1
# and verify neither the droid process nor its Execute tool child sees it.
set -u
ROOT=$1
REAL_HOME=$HOME
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-cc-probe.XXXXXX"); LAB=$(cd "$LAB" && pwd -P)
SOCKET="fm-cc-probe-$$"
id="droid-cc-$$"
cleanup() {
  HOME="$LAB/home" FM_HOME="$LAB/fleet" TREEHOUSE_ROOT="$LAB/pool" "$ROOT/bin/fm-teardown.sh" "$id" >/dev/null 2>&1 || true
  tmux -L "$SOCKET" kill-server >/dev/null 2>&1 || true
  rm -f "$LAB/home/Library/Keychains"; chmod -R u+w "$LAB" 2>/dev/null; rm -rf -- "$LAB"
}
trap cleanup EXIT
mkdir -p "$LAB/home/.factory" "$LAB/workspace"; chmod 700 "$LAB/home" "$LAB/home/.factory"
for n in settings.json config.json auth.encrypted auth.v2.file auth.v2.key auth.v2.loginkeychain; do
  [ ! -f "$REAL_HOME/.factory/$n" ] || cp "$REAL_HOME/.factory/$n" "$LAB/home/.factory/$n"; done
mkdir -p "$LAB/home/Library"; ln -s "$REAL_HOME/Library/Keychains" "$LAB/home/Library/Keychains"
jq 'del(.hooks,.trustedFolders,.enabledPlugins)' "$LAB/home/.factory/settings.json" > "$LAB/s.json" && mv "$LAB/s.json" "$LAB/home/.factory/settings.json"
git -C "$LAB/workspace" init -q -b main
git -C "$LAB/workspace" -c user.name=g -c user.email=g@l commit -q --allow-empty -m init
"$ROOT/bin/fm-lab-home.sh" create "$LAB/fleet" >/dev/null
git clone -q "$LAB/workspace" "$LAB/project"
printf 'tmux\n' > "$LAB/fleet/config/backend"; printf 'manual\n' > "$LAB/fleet/config/backlog-backend"
mkdir -p "$LAB/fleet/data/$id"; report="$LAB/fleet/data/$id/report.md"
printf '# Task\nUse Execute to run exactly: sh -c '\''printf "%%s\\n" "CLAUDECODE=${CLAUDECODE-<unset>}"'\'' > %s\nThen reply done. Do not perform other tasks.\n' "$report" > "$LAB/fleet/data/$id/brief.md"
export HOME="$LAB/home" FM_HOME="$LAB/fleet" TREEHOUSE_ROOT="$LAB/pool" SHELL=/bin/bash CLAUDECODE=1
unset FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS
tmux -L "$SOCKET" new-session -d -s firstmate -x 140 -y 45 -c "$LAB/project" /bin/bash --noprofile --norc
tmux -L "$SOCKET" set-option -g default-shell /bin/bash
echo "parent env: CLAUDECODE=$CLAUDECODE"
echo "lab tmux global env: $(tmux -L "$SOCKET" show-environment -g CLAUDECODE 2>&1)"
export TMUX; TMUX=$(tmux -L "$SOCKET" display-message -p -t firstmate '#{socket_path},#{pid},0')
"$ROOT/bin/fm-spawn.sh" "$id" "$LAB/project" --scout --harness droid || { echo "SPAWN FAILED"; exit 1; }
for _ in $(seq 1 120); do
  pid=$(tmux -L "$SOCKET" list-panes -t "firstmate:fm-$id" -F '#{pane_pid}' 2>/dev/null | head -1)
  dpid=$(pgrep -P "$pid" -x droid 2>/dev/null | head -1); [ -z "$dpid" ] && dpid=$(pgrep -f "droid --settings $LAB" | head -1)
  [ -n "$dpid" ] && break; sleep 1; done
echo "droid pid: ${dpid:-none}"
if [ -n "${dpid:-}" ]; then
  if ps eww -p "$dpid" | tr ' ' '\n' | grep -q '^CLAUDECODE='; then echo "droid process env: CLAUDECODE PRESENT (LEAK)"; else echo "droid process env: CLAUDECODE absent"; fi
fi
for _ in $(seq 1 240); do [ -s "$report" ] && break; sleep 1; done
echo "Execute tool child reported: $(cat "$report" 2>/dev/null || echo '<no report>')"
grep -q 'CLAUDECODE=<unset>' "$report" 2>/dev/null && echo "RESULT pass" || echo "RESULT fail"
