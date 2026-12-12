#!/bin/bash
# Runs inside a server VM (vm-server role): one FaaS watchdog on port 8080.
#   usage: faas-server.sh <faas-quic|faas-tls|faas-tcp>
# The function is `cat` in streaming mode (echoes the request body), the same
# for every transport, so only the transport differs between the tests.
set -uo pipefail

case "${1:-}" in
  faas-quic) dir=/opt/faas/qfaas; ss_proto=-u ;;  # HTTP/3 over QUIC draft-29
  faas-tls)  dir=/opt/faas/tls;   ss_proto=-t ;;  # HTTP/1.1 over TLS 1.3
  faas-tcp)  dir=/opt/faas/tcp;   ss_proto=-t ;;  # HTTP/1.1 over TCP
  *) echo "usage: $0 faas-quic|faas-tls|faas-tcp" >&2; exit 1 ;;
esac

# The watchdogs read cert/ relative to the working directory.
cd "$dir" || { echo "FAAS_SERVER error: $dir missing (did install-faas.sh run?)"; exit 1; }

# The watchdog logs a line per request. At thousands of req/s that would flood
# the serial console and eat the VM's only vCPU, so its output is discarded.
# It also always binds metrics on 8081, so only one watchdog can run per VM.
port=8080 mode=streaming fprocess=cat ./of-watchdog > /dev/null 2>&1 &
pid=$!

for _ in $(seq 100); do
  if ss -Hln "$ss_proto" 'sport = :8080' | grep -q .; then
    echo "FAAS_SERVER test=$1 ready pid=$pid"
    break
  fi
  sleep 0.1
done
kill -0 "$pid" 2>/dev/null || echo "FAAS_SERVER error: watchdog exited during startup"

wait "$pid"
echo "FAAS_SERVER exited code=$?"
