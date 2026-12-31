#!/bin/bash
# Plays Spotify through the Windows version of Soloist, in the full Wine next to this script.
# Everything stays in this folder.  To undo it, delete the folder.
cd "$(dirname "$0")" || exit 1
HERE=$PWD
WINE=$HERE/wine/bin/wine
ZIP=soloist_release_windows_x86_64.zip
URL=https://soloist-builds.spotifycdn.com/$ZIP
fail() { echo; echo "Stopped: $1"; exit 1; }

if pgrep -x Moz > /dev/null; then fail "please quit Moz first."; fi
mkdir -p files/data files/cache || fail "could not write in this folder."
cd files || exit 1
if [ ! -f soloist.exe ]; then
    [ -f "$HOME/Downloads/$ZIP" ] && cp "$HOME/Downloads/$ZIP" .
    # These certificates are newer than those of 10.9.
    [ -f "$ZIP" ] || curl -f --cacert "$HERE/cacert.pem" -O "$URL" || curl -f -O "$URL" || {
        rm -f "$ZIP"
        fail "could not download Soloist. Open this in your browser, leave the file in Downloads, and run this again: $URL"
    }
    unzip -qo "$ZIP" soloist.exe || fail "could not unpack Soloist."
fi
export WINEPREFIX=$HERE/files/windows WINEDEBUG=err+all,fixme-all
export WINEDLLOVERRIDES="mscoree=;mshtml=;winemenubuilder.exe=d"
export GST_REGISTRY=$HERE/files/plugins.bin
export DYLD_FALLBACK_LIBRARY_PATH=$HERE/wine/lib:/usr/lib

echo "Preparing Wine, this can take a few minutes the first time..."
"$WINE" wineboot -i > wine.log 2>&1
"$HERE/wine/bin/wineserver" -k
"$HERE/wine/bin/wineserver" -w
"$WINE" soloist.exe --version 2>> wine.log || { tail -n 20 wine.log; fail "Wine could not run Soloist."; }
if [ ! -f key-is-set ]; then
    echo
    echo "Paste your Soloist API key, and press Return. It is not shown, and only Soloist gets it."
    read -rs KEY
    printf '%s\n' "$KEY" | "$WINE" soloist.exe setup-api-key --data-dir data 2>> wine.log ||
        fail "Soloist did not take the key."
    unset KEY
    touch key-is-set
fi
echo
echo "Now choose \"Full Wine Test\" as the device in Spotify on your phone, and play some songs."
echo "Press Control-C here to stop."
# How much all of it takes, for the end.
usage() {
    while sleep 5; do
        ps -axo pcpu,rss,args | grep -E '[.]exe|[w]ineserver' | grep -v grep |
            awk '{ cpu += $1; memory += $2 } END { printf "%.0f %% of one core, %d MB\n", cpu, memory / 1024 }' >> usage.txt
    done
}
rm -f usage.txt
usage &
USAGE=$!
trap 'echo' INT
"$WINE" soloist.exe -n "Full Wine Test" --data-dir data --cache-dir cache -v > log.txt 2>&1
trap - INT
kill $USAGE 2> /dev/null
"$HERE/wine/bin/wineserver" -k 2> /dev/null
echo
echo "== Problems"
grep -a -i -E 'decompressor|playback_error|certificate|expired|could not|failed to|err:|unhandled' log.txt | cut -c 1-160 | tail -n 20
echo "== Processor and memory, every five seconds"
tail -n 12 usage.txt
echo "The whole log is $HERE/files/log.txt"
