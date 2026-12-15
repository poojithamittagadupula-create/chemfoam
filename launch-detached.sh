#!/usr/bin/env bash
# Starts ChemFoam fully detached from the calling terminal (own session, no controlling TTY),
# so the Terminal window that launched it can close immediately without stopping anything.
# Used by the ⌃⌥⌘R shortcut: launching through Terminal lets ChemFoam use Terminal's
# Screen Recording / Accessibility permissions.
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
: > /tmp/chemfoam-launch.log
# Double fork: the grandchild is never a process-group leader, so setsid() always succeeds,
# and SIGHUP is ignored in case the window closes before it detaches.
/usr/bin/perl -MPOSIX -e '$SIG{HUP}="IGNORE"; exit 0 if fork; POSIX::setsid() or die "setsid: $!"; exit 0 if fork; exec @ARGV' \
  /bin/bash "$DIR/start.sh" </dev/null >>/tmp/chemfoam-launch.log 2>&1
