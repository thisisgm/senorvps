#!/bin/bash
# all.sh: starts every agent test as two background jobs of the agent. Results are in ~/log-server/
mkdir -p ~/log-server; rm -f ~/log-server/done-*
run(){ systemd-run --user --quiet --collect --unit=bench-$1 bash -c "$2; touch ~/log-server/done-$1"; }
run one 'for g in a b c d; do bash /s/new/tasks.sh $g > ~/log-server/k-$g 2>&1; done'
run two 'for g in a b c d; do bash /s/new/t-apt.sh $g > ~/log-server/t-$g 2>&1; done; bash /s/new/t-random.sh 41 25 > ~/log-server/random 2>&1'
