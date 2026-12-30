#!/bin/sh
# Write a report about the Soloist that Moz is running right now.  Only looks,
# and changes nothing.
#
# usage: status.sh [SOLOIST_HOME]
SOLOIST=${1:-$HOME/Library/Application Support/Moz/Soloist}
REPORT=$HOME/Desktop/moz-status.txt

# Keys, tokens and account names must not get into the report.
hide_secrets() {
    # Long words of only small letters are names of settings and errors.
    MOZ_HOME=$HOME perl -pe '
        s/\Q$ENV{MOZ_HOME}\E/~/g;
        s/[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+/<hidden>/g;
        s/((user|account|login)[ _]?(name|id)?"?[:=] *)[^ ,;]+/$1<hidden>/gi;
        s/[A-Za-z0-9_=+-]{16,}/$& =~ m{^[a-z_]+=?$} ? $& : "<hidden>"/ge'
}

ANNOUNCEMENT=$(mktemp "${TMPDIR:-/tmp}/moz-status.XXXXXX") || exit 1
SAMPLE=$ANNOUNCEMENT.sample
trap 'rm -f "${ANNOUNCEMENT:?}" "${SAMPLE:?}"' EXIT

echo "Looking, this takes a few seconds..."
{
    date
    echo "== Processes"
    ps -axww -o pid= -o ppid= -o etime= -o time= -o stat= -o command= |
        grep -e 'Moz[^/]*\.app' -e '/blink -L' | grep -v -e 'grep ' -e 'status\.sh'
    echo "== Listening"
    lsof -nP -a -c blink -i | awk '{ print $1, $2, $8, $9, $10 }'
    echo "== Files"
    ls -la "$SOLOIST" "$SOLOIST/data" "$SOLOIST/data/credentials"
    echo "== Announcement"
    dns-sd -Z _spotify-connect._tcp local > "$ANNOUNCEMENT" &
    browser=$!
    sleep 4
    kill "$browser"
    grep SRV "$ANNOUNCEMENT"
    for pid in $(ps -axww -o pid= -o command= | awk '/\/blink -L/ && !/awk/ && !/\/bin\/sh/ { print $1 }'); do
        echo "== Threads of $pid"
        ps -M -p "$pid" | cut -c 1-90
        # Makes the translator write its latest system calls to its log.
        kill -INFO "$pid"
        sleep 2
        kill -INFO "$pid"
    done
    sleep 1
    echo "== moz.log"
    cat "$SOLOIST/moz.log"
    for log in soloist.old.log soloist.log; do
        echo "== $log, about playing"
        grep -a -i -E 'track|key|cdn|stream|fail|error|stuck|audio|sink|underrun|seek' "$SOLOIST/$log" | cut -c 1-400 | tail -n 250
    done
    for log in soloist.log set-up.log; do
        echo "== $log"
        tail -n 150 "$SOLOIST/$log" | cut -c 1-400
    done
    echo "== translator.old.log"
    grep -a -v ' recent: ' "$SOLOIST/translator.old.log" | tail -n 60
    echo "== translator.log"
    grep -v ' recent: ' "$SOLOIST/translator.log" | tail -n 60
    grep ' recent: ' "$SOLOIST/translator.log" | tail -n 300
} 2>&1 | hide_secrets > "$REPORT" || exit 1
# These have long names that would look like secrets, but contain none.
ps -axww -o pid= -o command= | awk '/\/blink -L/ && !/awk/ && !/\/bin\/sh/ { print $1 }' |
    while read -r pid; do
        echo "== Sample of $pid"
        sample "$pid" 3 -mayDie -file "$SAMPLE" > /dev/null 2>&1
        sed -e '/^Binary Images/,$d' -e "s|$HOME|~|g" "$SAMPLE"
    done >> "$REPORT"
if [ -d "$(dirname "$0")/checks" ]; then
    echo "Checking the translator, this takes half a minute..."
    {
        echo "== Checks of the translator"
        "$(dirname "$0")/checks/check.sh" 2>&1 | sed "s|$HOME|~|g"
    } >> "$REPORT"
fi
echo "Done. The report is moz-status.txt on your Desktop."
