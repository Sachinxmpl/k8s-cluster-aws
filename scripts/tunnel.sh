#!/usr/bin/env bash
# Forward 127.0.0.1:16443 on this laptop to the API server (port 6443) on the control plane, through Session Manager. 
# Usage: tunnel.sh start|stop|status

set -euo pipefail

cd "$(dirname "$0")/.."

state_dir=.klab
pid_file="$state_dir/tunnel.pid"
log_file="$state_dir/tunnel.log"
local_port=16443

is_running() {                                # the PID file exists and that process is alive
  [[ -f "$pid_file" ]] && kill -0 "$(<"$pid_file")" 2>/dev/null
}

port_open() {                                 # something accepts connections on the local port
  (exec 3<>"/dev/tcp/127.0.0.1/$local_port") 2>/dev/null
}

stop() {
  if is_running; then
    kill -- "-$(<"$pid_file")" 2>/dev/null || true   # minus sign: the whole process group
    echo "Tunnel stopped"
  else
    echo "No tunnel running"
  fi
  rm -f "$pid_file"
}

start() {
  if is_running && port_open; then
    echo "Tunnel already running (pid $(<"$pid_file"))"
    return 0
  fi
  stop >/dev/null                             # clear a half-dead tunnel, if any
  mkdir -p "$state_dir"

  local target
  target="$(terraform -chdir=terraform/cluster output -raw control_plane_id)"

  setsid aws ssm start-session --target "$target" \
    --document-name AWS-StartPortForwardingSession \
    --parameters "{\"portNumber\":[\"6443\"],\"localPortNumber\":[\"$local_port\"]}" \
    >"$log_file" 2>&1 </dev/null &
  echo "$!" >"$pid_file"                      # with setsid, this PID is also the group ID

  for _ in $(seq 1 30); do                    # wait up to 30 s for the port to answer
    if port_open; then
      echo "Tunnel up: https://127.0.0.1:$local_port -> $target:6443"
      return 0
    fi
    is_running || break                       # the session died: stop waiting
    sleep 1
  done

  echo "Tunnel did not come up. See $log_file" >&2
  stop >/dev/null
  return 1
}

status() {
  if is_running && port_open; then
    echo "Tunnel up (pid $(<"$pid_file")) on 127.0.0.1:$local_port"
  else
    echo "Tunnel down"
    return 1
  fi
}

case "${1:-}" in
  start) start ;;
  stop) stop ;;
  status) status ;;
  *) echo "Usage: $0 {start|stop|status}" >&2; exit 2 ;;
esac