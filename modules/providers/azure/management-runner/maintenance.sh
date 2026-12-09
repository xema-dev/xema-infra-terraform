#!/usr/bin/env bash
# Idle-only maintenance: applies the restarts OS updates leave pending, never
# while a GitHub Actions job runs. Run by xema-maintenance.service (stdout is the
# journal, tag xema-maintenance). Outcome is also written to the status file.
set -u

WINDOW_MINUTES="${WINDOW_MINUTES:-180}"
RECHECK_SECONDS="${RECHECK_SECONDS:-300}"
STATUS_DIR="${STATUS_DIR:-/var/lib/xema-maintenance}"
STATUS_FILE="$STATUS_DIR/last.json"

log() { echo "xema-maintenance: $*"; }

restarted=()
kernel_status=""

write_status() { # outcome
  local outcome="$1" at list="" u
  at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for u in "${restarted[@]+"${restarted[@]}"}"; do
    list="${list:+$list,}\"${u//\"/}\""
  done
  mkdir -p "$STATUS_DIR"
  printf '{"at":"%s","outcome":"%s","restarted":[%s],"kernel_status":"%s"}\n' \
    "$at" "$outcome" "$list" "$kernel_status" >"$STATUS_FILE.tmp" && mv "$STATUS_FILE.tmp" "$STATUS_FILE"
}

# A job is running iff a Runner.Worker process exists; no runner installed is idle.
busy() { pgrep -f Runner.Worker >/dev/null 2>&1; }

deadline=$(( $(date +%s) + WINDOW_MINUTES * 60 ))
while busy; do
  now=$(date +%s)
  if [ $(( now + RECHECK_SECONDS )) -gt "$deadline" ]; then
    log "skipped: busy until window end"
    write_status skipped-busy
    exit 0
  fi
  log "job running; recheck in ${RECHECK_SECONDS}s"
  sleep "$RECHECK_SECONDS"
done

if ! command -v needrestart >/dev/null 2>&1; then
  log "needrestart is not installed; nothing to do"
  write_status error
  exit 0
fi

out="$(needrestart -b 2>&1)" || log "needrestart exited non-zero"
kernel_status="$(printf '%s\n' "$out" | sed -n 's/^NEEDRESTART-KSTA: *//p' | head -n1)"

if [ "$kernel_status" = "2" ] || [ "$kernel_status" = "3" ]; then
  log "kernel update pending (status $kernel_status); rebooting"
  write_status rebooted
  systemctl reboot
  exit 0
fi

failed=0
while IFS= read -r unit; do
  [ -n "$unit" ] || continue
  if systemctl restart "$unit"; then
    log "restarted $unit"
    restarted+=("$unit")
  else
    log "failed to restart $unit"
    failed=1
  fi
done < <(printf '%s\n' "$out" | sed -n 's/^NEEDRESTART-SVC: *//p')

if [ "$failed" = 1 ]; then
  write_status error
elif [ "${#restarted[@]}" -gt 0 ]; then
  write_status restarted
else
  log "nothing pending"
  write_status nothing-pending
fi
exit 0
