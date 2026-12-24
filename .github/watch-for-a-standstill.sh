#!/bin/bash
# Runs beside the tests. When one finds that Quire has stopped answering it leaves a note, and this
# takes a sample of the running app: what its main thread is stuck in.
mkdir -p stuck
n=0
while sleep 0.3; do
  [ -e /tmp/quire-test/standstill ] || continue
  rm -f /tmp/quire-test/standstill
  n=$((n+1))
  sudo sample "$(pgrep -n -x Quire)" 3 -mayDie -file "stuck/$n.txt" > /dev/null 2>&1 || echo "no sample" > "stuck/$n.txt"
  sudo chmod a+r "stuck/$n.txt"
  touch /tmp/quire-test/sampled
done
