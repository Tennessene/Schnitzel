#!/bin/bash
#
# watchdog.sh: runs a build command, records what the machine is doing every 30 seconds, and
# stops the command if it takes too long, so a hung build fails with evidence instead of
# taking the CI runner down with it (see SCHNITZEL_PLAN.md, M7).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: watchdog.sh MINUTES LOG_FILE COMMAND [ARGUMENTS...]
#   Exits with the command's status, or 124 if it was stopped after MINUTES.
#   LOG_FILE gets, every 30 s: memory (vm_stat), free disk, and the processes using the most CPU
#   and memory. When the time is up it adds the whole process tree of the command, then stops it.

set -u
minutes=${1:?usage: watchdog.sh MINUTES LOG_FILE COMMAND [ARGUMENTS...]}
log=${2:?usage: watchdog.sh MINUTES LOG_FILE COMMAND [ARGUMENTS...]}
shift 2
[[ $# -gt 0 ]] || { echo "usage: watchdog.sh MINUTES LOG_FILE COMMAND [ARGUMENTS...]" >&2; exit 2; }
mkdir -p "$(dirname "$log")"
: > "$log"

snapshot() {
    echo "=== $(date -u +%H:%M:%S) ($(( $(date +%s) - start )) s) $1"
    vm_stat | awk '/Pages (free|active|inactive|wired down|occupied by compressor)|Swapouts/ {print "    " $0}'
    df -h "$PWD" | awk 'NR==2 {print "    disk free: " $4}'
    echo "    most CPU:"
    ps -axo pid=,ppid=,%cpu=,rss=,etime=,command= | sort -k3 -rn | awk 'NR<=6 {printf "      %s\n", substr($0, 1, 220)}'
    echo "    most memory:"
    ps -axo pid=,ppid=,%cpu=,rss=,etime=,command= | sort -k4 -rn | awk 'NR<=6 {printf "      %s\n", substr($0, 1, 220)}'
}

# descendants PID: PID and every process below it.
descendants() {
    local child
    echo "$1"
    for child in $(pgrep -P "$1"); do
        descendants "$child"
    done
}

start=$(date +%s)
"$@" &
command_pid=$!
while kill -0 "$command_pid" 2>/dev/null; do
    if (( $(date +%s) - start >= minutes * 60 )); then
        {
            snapshot "time is up after $minutes minutes; the command's processes:"
            ps -o pid=,ppid=,%cpu=,rss=,etime=,command= -p "$(descendants "$command_pid" | paste -sd, -)" \
                | awk '{printf "      %s\n", substr($0, 1, 400)}'
        } >> "$log"
        echo "error: stopped after $minutes minutes; see $log" >&2
        # The tree is recorded once: a parent that exits on TERM hands its children to launchd,
        # and a second lookup would no longer find them. Nothing is left running when the job
        # uploads its logs.
        pids=$(descendants "$command_pid")
        echo "$pids" | xargs kill -TERM 2>/dev/null
        sleep 5
        { echo "$pids"; descendants "$command_pid"; } | sort -u | xargs kill -KILL 2>/dev/null
        wait "$command_pid" 2>/dev/null
        exit 124
    fi
    if (( ($(date +%s) - start) % 30 < 5 )); then
        snapshot "running" >> "$log"
    fi
    sleep 5
done
wait "$command_pid"
status=$?
snapshot "finished with status $status" >> "$log"
exit "$status"
