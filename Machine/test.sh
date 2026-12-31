#!/bin/bash
# Runs the machine with machine.sh, but in QEMU instead of VirtualBox: Soloist has to get
# downloaded, take a key, wait for a login, and answer; and everything has to turn off.
# usage: test.sh [DISK_WITH_SOLOIST]
# shellcheck source=../Scripts/common.sh
. "$(dirname "$0")/../Scripts/common.sh"
WORK=$(mktemp -d)
FAILED=0
export MOZ_VBOXMANAGE=$ROOT/Tests/machine/VBoxManage
MOZ_QEMU="-cpu Haswell"
[ -w /dev/kvm ] && MOZ_QEMU="-enable-kvm -cpu host"
export MOZ_QEMU
[ -z "${1:-}" ] || qemu-img convert -O vdi "$1" "$WORK/disk.vdi"

check() {
    if grep -a -q "$2" <<< "$3"; then echo "ok: $1"; else echo "FAILED: $1"; echo "$3"; FAILED=1; fi
}
tell() {
    printf '%s\n' "$@" "" | python3 -c '
import socket, sys
try:
    s = socket.create_connection(("127.0.0.1", 19091), timeout=90)
    s.sendall(sys.stdin.buffer.read())
    while data := s.recv(4096): sys.stdout.buffer.write(data)
except OSError as error: print(error)'
}
# Waits until the answer to a command has some line.
wait_for() {
    for _ in $(seq 60); do
        ANSWER=$(tell "$1")
        grep -q -x "$2" <<< "$ANSWER" && return
        kill -0 $MACHINE 2> /dev/null || { cat "$WORK/machine.log"; exit 1; }
        sleep 1
    done
}

mkfifo "$WORK/moz"
"$ROOT/Machine/machine.sh" "$WORK" "$BUILD/moz-linux.iso" 19090 19091 19092 < "$WORK/moz" > "$WORK/machine.log" 2>&1 &
MACHINE=$!
exec 4> "$WORK/moz"
START=$(date +%s)
wait_for "normalization normal" ok
check "ready after $(($(date +%s) - START)) s" '^ok$' "$ANSWER"
[ -n "${1:-}" ] || check "downloads Soloist" '^soloist' "$(tell update)"
check "takes a key" '^ok$' "$(tell "key dummy-key-1")"
wait_for status running
check "runs Soloist" '^running$' "$ANSWER"
sleep 2
check "Soloist answers" auth_state "$(curl -s -m 3 -i -N -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
    -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==' http://127.0.0.1:19090/ | tr -d '\0')"
# Silence, but as much of it as expected: 88200 bytes per second.
check "sends the sound" '^enough$' "$(python3 -c '
import socket, time
s = socket.create_connection(("127.0.0.1", 19092), timeout=10)
count, end = 0, time.time() + 4
while time.time() < end and (data := s.recv(65536)): count += len(data)
print(count, "bytes")
if 250000 < count < 450000: print("enough")')"
check "changes a setting" '^ok$' "$(tell "normalization off")"
wait_for status running
check "runs Soloist again" '^running$' "$ANSWER"
# As if it had run in the translator of earlier versions.
mkdir -p "$WORK/old/credentials"
echo key > "$WORK/old/credentials/api_key"
check "imports" '^ok$' "$(tell import "$(tar -C "$WORK/old" -czf - . | base64)" . status)"
check "says what is wrong" '^failed' "$(tell nonsense)"
sleep 1
tell report | grep -a -E 'Mem:|/dev/sda'
exec 4>&-
wait $MACHINE
check "turns off" 'turning off' "$(cat "$WORK/linux.log")"
check "without force" '^stopping$' "$(tail -n 1 "$WORK/machine.log")"
echo "== machine.log"; cat "$WORK/machine.log"
echo "== linux.log"; cut -c 1-160 "$WORK/linux.log"
exit $FAILED
