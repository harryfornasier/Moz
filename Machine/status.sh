#!/bin/sh
# Writes a report about the machine that Moz is running right now.  Only looks, and
# changes nothing.
#
# usage: status.sh HOME_DIRECTORY [COMMAND_PORT]
HOME_DIRECTORY=$1
PORT=$2
REPORT=$HOME/Desktop/moz-status.txt

# Keys, tokens, addresses and account names must not get into the report.
hide_secrets() {
    # Long words of only small letters are names of settings and errors.
    MOZ_HOME=$HOME perl -pe '
        s/\Q$ENV{MOZ_HOME}\E/~/g;
        s/[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+/<hidden>/g;
        s/((user|account|login)[ _]?(name|id)?"?[:=] *)[^ ,;\n]+/$1<hidden>/gi;
        s/logged in as .*/logged in as <hidden>/;
        s/(spotify:(track|episode|playlist|album|artist|user):)\w+/$1<hidden>/g;
        s/[A-Za-z0-9_=+-]{16,}/$& =~ m{^[a-z_]+=?$} ? $& : "<hidden>"/ge'
}

{
    date
    sw_vers
    echo "== VirtualBox"
    /usr/local/bin/VBoxManage --version
    kextstat | awk '/virtualbox/ { print $6, $7 }'
    # Memory in kilobytes, and time of the processor.
    ps -axww -o pid= -o rss= -o %cpu= -o time= -o etime= -o command= | grep -e '[V]Box' -e '[M]oz.app/Contents/MacOS'
    echo "== Files"
    ls -la "$HOME_DIRECTORY"
    echo "== machine.log"
    tail -n 80 "$HOME_DIRECTORY/machine.log"
    if [ -n "$PORT" ]; then
        echo "== Inside"
        printf 'status\nreport\n\n' | nc -w 10 127.0.0.1 "$PORT"
    fi
    echo "== moz.log"
    cat "$HOME_DIRECTORY/moz.log"
    for log in linux.old.log linux.log; do
        echo "== $log"
        tail -n 200 "$HOME_DIRECTORY/$log" | cut -c 1-400
    done
    for log in "$HOME_DIRECTORY"/VirtualBox/Machines/Moz/Logs/VBox.log; do
        echo "== The end of VBox.log"
        tail -n 80 "$log" | cut -c 1-300
    done
} 2>&1 | hide_secrets > "$REPORT"
