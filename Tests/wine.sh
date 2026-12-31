#!/bin/bash
# Checks that the Windows version of Soloist starts in the Wine at $1, and waits for a login,
# and with the program at $2 that Wine can decode AAC.
WINE=$(cd "$1" && pwd)
DECODER=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
WORK=$(mktemp -d)
cd "$WORK" || exit 1
curl -fsSLO https://soloist-builds.spotifycdn.com/soloist_release_windows_x86_64.zip &&
    unzip -q soloist_release_windows_x86_64.zip soloist.exe || exit 1
export WINEPREFIX=$WORK/windows WINEDLLOVERRIDES="mscoree=;mshtml=;winemenubuilder.exe=d"
export DYLD_FALLBACK_LIBRARY_PATH=$WINE/lib:/usr/lib WINEDEBUG=${WINEDEBUG:-err+all,fixme-all}
time "$WINE/bin/wine" wineboot -i 2>&1 | tail -n 30
export GST_REGISTRY=$WORK/plugins.bin
if "$WINE/bin/wine" "$DECODER"; then echo "ok: decodes AAC"; else echo "FAILED: decodes AAC"; FAILED=1; fi
"$WINE/bin/wineserver" -k
"$WINE/bin/wineserver" -w
"$WINE/bin/wine" soloist.exe --version
mkdir data cache
"$WINE/bin/wine" soloist.exe -n Test --ws 127.0.0.1:19990 -k none --data-dir data --cache-dir cache -v > log.txt 2>&1 &
for _ in $(seq 40); do
    sleep 1
    if grep -q 'waiting for login' log.txt; then STARTED=1; break; fi
done
ps -axo time,rss,args | grep -i -E 'wine|\.exe' | grep -v grep | cut -c 1-150
"$WINE/bin/wineserver" -k
du -sh windows
if [ -z "$STARTED" ]; then echo "Soloist did not start:"; cut -c 1-200 log.txt | tail -n 60; exit 1; fi
echo "Soloist started."
exit ${FAILED:-0}
