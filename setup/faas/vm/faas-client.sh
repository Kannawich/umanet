#!/bin/bash
# Runs inside a client VM (vm-client role): open-loop h2load against one server
# VM, one run per rate. Rate k starts at <start_at> + k * <slot> seconds, so all
# client VMs load the network at the same time.
#   usage: faas-client.sh <test> <server_ip> <start_at_epoch> "<rates>" <h2load|h2load-pad> <slot_s> <h2load options...>
#   e.g.   faas-client.sh faas-quic 192.168.101.2 1797011500 "100 500" h2load 30 -c 1 -t 1 -m 1 -D 20 --warm-up-time=5
# Per rate it prints "### FAAS RATE=<r> START ###", the h2load output, one
# FAAS_RESULT line (faas-summary.py) and "### FAAS RATE=<r> END ###".
set -uo pipefail

if [ "$#" -lt 6 ]; then
  echo "usage: $0 <test> <server_ip> <start_at> \"<rates>\" <h2load> <slot_s> <h2load options...>" >&2
  exit 1
fi
TEST=$1 SERVER=$2 START_AT=$3 RATES=$4 H2LOAD=$5 SLOT=$6
shift 6
OPTS=("$@")

case "$TEST" in
  faas-quic) url="https://$SERVER:8080/"; proto=(--alpn-list=h3-29) ;;  # QFaaS: quic-go v0.19 has no QUIC v1
  faas-tls)  url="https://$SERVER:8080/"; proto=(--h1) ;;
  faas-tcp)  url="http://$SERVER:8080/";  proto=(--h1) ;;
  *) echo "FAAS_CLIENT error: unknown test $TEST"; exit 1 ;;
esac

echo "FAAS_CLIENT test=$TEST server=$SERVER h2load=$H2LOAD start_at=$START_AT slot=${SLOT}s rates=\"$RATES\" options=\"${OPTS[*]}\""

reqlog=/tmp/faas-requests.log
k=0
for rate in $RATES; do
  t=$((START_AT + k * SLOT))
  # sleep until t (sub-second); late = how far past t this run starts
  late=$(awk -v t="$t" -v n="$(date +%s.%N)" 'BEGIN { printf "%.3f", n - t }')
  awk -v l="$late" 'BEGIN { exit !(l < 0) }' && sleep "${late#-}"
  late=$(awk -v t="$t" -v n="$(date +%s.%N)" 'BEGIN { d = n - t; printf "%.3f", (d > 0 ? d : 0) }')

  echo "### FAAS RATE=$rate START ###"
  rm -f "$reqlog"
  out=$("$H2LOAD" "${proto[@]}" "${OPTS[@]}" --rps="$rate" \
        -d /opt/faas/hello.txt --log-file="$reqlog" "$url" 2>&1)
  rc=$?
  printf '%s\n' "$out"
  printf '%s\n' "$out" | python3 /usr/local/bin/faas-summary.py \
    --test "$TEST" --rate "$rate" --log "$reqlog" --exit-code "$rc" --late "$late"
  echo "### FAAS RATE=$rate END ###"
  k=$((k + 1))
done
echo "### FAAS DONE ###"
