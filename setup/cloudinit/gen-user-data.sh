#!/usr/bin/env bash
set -ex

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- FaaS workload (faas-tls / faas-quic / faas-tcp) -------------------------
# The three watchdogs and the QFaaS test certificate come from one pinned commit
# of github.com/qfaas-project/of-watchdog; they share the same upstream base
# (of-watchdog 9f89d2be), so only the transport differs.
QFAAS_WATCHDOG_URL=https://raw.githubusercontent.com/qfaas-project/of-watchdog/647d00a29a0e55b581175cbb46797e887de64170
# h2load with HTTP/3 over QUIC draft-29, built by setup/faas/h2load/build.sh and
# uploaded as a GitHub Release asset. Update both values after a rebuild.
FAAS_H2LOAD_URL=${FAAS_H2LOAD_URL:-https://github.com/Kannawich/umanet/releases/download/faas-h2load-v1/h2load-faas-noble-x86_64.tar.gz}
FAAS_H2LOAD_SHA256=${FAAS_H2LOAD_SHA256:-8a19171dac8adefb5c4d8cdbd054116e80309e17a5cb80659892aa382e28380b}

# Scripts run inside the VMs (setup/faas/vm), embedded base64 so they need no escaping.
FAAS_VM_DIR="$SCRIPT_DIR/../faas/vm"
b64() { base64 -w0 "$1"; }

rm -f "$SCRIPT_DIR/user-datas/user-data-vm"*
mkdir -p "$SCRIPT_DIR/user-datas"
cat > "$SCRIPT_DIR/user-datas/user-data-vm" <<EOF
#cloud-config
packages:
  - iperf
  - iperf3
  - sockperf
users:
  - name: cloud
    passwd: \$6\$IwCereKq.VkDH2vr\$Kq.L80VAg5jMynEKwz61pcAjImBSAsE7AwwTiGe4qq.lmFzkOakSk4.BmbZ4ypCVALXwpVDlFpTN73TQ0jzXW. 
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: false
    inactive: false
    shell: /bin/bash

ssh_pwauth: true
chpasswd:
  expire: false

write_files:
  - path: /etc/systemd/resolved.conf.d/dns.conf
    content: |
      [Resolve]
      DNS=8.8.8.8 8.8.4.4
    permissions: '0644'

  # UDP buffers for QUIC (same values as the qfaas-cloudlab VMs)
  - path: /etc/sysctl.d/99-faas.conf
    permissions: '0644'
    content: |
      net.core.rmem_max = 26214400
      net.core.wmem_max = 26214400
      net.ipv4.ip_local_port_range = 1024 65535

  # Installs the FaaS tools once, on first boot (TAP mode, which has internet):
  #   /opt/faas/qfaas/of-watchdog (+ cert/)  QFaaS watchdog, HTTP/3 over QUIC draft-29
  #   /opt/faas/tls/of-watchdog   (+ cert/)  OpenFaaS watchdog, HTTP/1.1 over TLS 1.3
  #   /opt/faas/tcp/of-watchdog              OpenFaaS watchdog, HTTP/1.1 over TCP
  #   /usr/local/bin/h2load, h2load-pad      load generator (see setup/faas/h2load)
  #   /opt/faas/hello.txt                    request body
  - path: /usr/local/bin/install-faas.sh
    permissions: '0755'
    content: |
      #!/bin/bash
      set -euo pipefail
      fetch() {  # <url> <sha256> <dest>
          curl -fsSL --retry 5 --retry-delay 3 -o "\$3" "\$1"
          echo "\$2  \$3" | sha256sum -c -
      }
      mkdir -p /opt/faas/qfaas/cert /opt/faas/tls/cert /opt/faas/tcp
      fetch ${QFAAS_WATCHDOG_URL}/qfaas/of-watchdog 13e185efe4601d96da5594089b4245fe8a4724098488bd07d6ed58f9f2f7c649 /opt/faas/qfaas/of-watchdog
      fetch ${QFAAS_WATCHDOG_URL}/qfaas/cert/cert.pem 18a8cac169219bfd894e15281eac67232b9a173c67383d139ed58af1323e3efc /opt/faas/qfaas/cert/cert.pem
      fetch ${QFAAS_WATCHDOG_URL}/qfaas/cert/priv.key 15301ef4ea06581f6ed3371f659107790c88feead259886f1bb4028a8dc961fa /opt/faas/qfaas/cert/priv.key
      fetch ${QFAAS_WATCHDOG_URL}/openfaas-tcp/of-watchdog f366f8b4c9be4f4ac2d584cc9362e2f1497fa83c432cae53aa5d35c9c11fbb72 /opt/faas/tcp/of-watchdog
      fetch ${QFAAS_WATCHDOG_URL}/openfaas-tls/of-watchdog b9387bf3b3c975c71d72dd5fb9d6de0402f89c048eae43838dac976af1e25365 /opt/faas/tls/of-watchdog
      # openfaas-tls/cert in the repo is the same certificate as qfaas/cert
      cp /opt/faas/qfaas/cert/cert.pem /opt/faas/qfaas/cert/priv.key /opt/faas/tls/cert/
      chmod 0755 /opt/faas/qfaas/of-watchdog /opt/faas/tls/of-watchdog /opt/faas/tcp/of-watchdog
      fetch ${FAAS_H2LOAD_URL} ${FAAS_H2LOAD_SHA256} /tmp/h2load-faas.tar.gz
      rm -rf /opt/h2load-faas
      tar -C /opt -xzf /tmp/h2load-faas.tar.gz
      rm -f /tmp/h2load-faas.tar.gz
      ln -sf /opt/h2load-faas/bin/h2load /usr/local/bin/h2load
      ln -sf /opt/h2load-faas/bin/h2load-pad /usr/local/bin/h2load-pad
      printf hello > /opt/faas/hello.txt
      h2load --version
      echo "install-faas: done"

  # FaaS test commands (spawn_vms.sh passes them on the kernel command line)
  - path: /usr/local/bin/faas-server.sh
    permissions: '0755'
    encoding: b64
    content: $(b64 "$FAAS_VM_DIR/faas-server.sh")
  - path: /usr/local/bin/faas-client.sh
    permissions: '0755'
    encoding: b64
    content: $(b64 "$FAAS_VM_DIR/faas-client.sh")
  - path: /usr/local/bin/faas-summary.py
    permissions: '0755'
    encoding: b64
    content: $(b64 "$FAAS_VM_DIR/faas-summary.py")

  - path: /etc/systemd/system/test.service
    permissions: '0644'
    content: |
      [Unit]
      Description=test service
      After=network-online.target
      Wants=network-online.target

      [Service]
      Type=simple
      ExecStart=/usr/local/bin/start-test.sh
      Restart=no
      StandardOutput=journal+console
      StandardError=journal+console

      [Install]
      WantedBy=multi-user.target

  - path: /etc/systemd/system/ping.service
    permissions: '0644'
    content: |
      [Unit]
      Description=ping dpdk switch test
      After=network-online.target
      Wants=network-online.target

      [Service]
      Type=oneshot
      ExecStart=/bin/ping -c 3 192.168.10${NODE_ID}.1
      StandardOutput=journal+console
      StandardError=journal+console

      [Install]
      WantedBy=multi-user.target

  - path: /usr/local/bin/start-test.sh
    permissions: '0755'
    content: |
      #!/bin/bash
      # Parse kernel command-line parameters
      for param in \$(cat /proc/cmdline); do
          case \$param in
              ROLE=*) export ROLE="\${param#ROLE=}";;
              TEST_COMMAND_B64=*) export TEST_COMMAND_B64="\${param#TEST_COMMAND_B64=}";;
          esac
      done
      
      # Decode the base64-encoded command
      if [ -n "\$TEST_COMMAND_B64" ]; then
          export TEST_COMMAND=\$(echo -n "\$TEST_COMMAND_B64" | base64 -d)
      fi
      
      log() {
          echo "[\$(date '+%Y-%m-%d %H:%M:%S')] vm: \$1"
      }

      if [ "\$ROLE" = "iperf-client" ]; then
          log "starting iperf client: \$TEST_COMMAND"
          
          # Run iperf test normally (shows progress in logs) and capture JSON output
          log "running iperf3 test..."
          IPERF_OUTPUT=\$( /bin/bash -c "\$TEST_COMMAND" 2>&1 )
          IPERF_EXIT=\$?
          
          if [ \$IPERF_EXIT -ne 0 ]; then
              log "ERROR: iperf3 failed with exit code \$IPERF_EXIT"
              log "iperf3 output: \$IPERF_OUTPUT"
              exit 1
          fi
          
          # Display summary from JSON output
          log "iperf3 test completed successfully"
          if command -v jq >/dev/null 2>&1; then
              SUMMARY=\$(echo "\$IPERF_OUTPUT" | jq -r '
                  "  Throughput: " + (.end.sum_sent.bits_per_second / 1e9 | tostring) + " Gbps | " +
                  "Bytes: " + (.end.sum_sent.bytes / 1e9 | tostring) + " GB | " +
                  "Retransmits: " + (.end.sum_sent.retransmits | tostring) + " | " +
                  "CPU (host): " + (.end.cpu_utilization_percent.host_total | tostring) + "% | " +
                  "CPU (remote): " + (.end.cpu_utilization_percent.remote_total | tostring) + "%"
              ' 2>/dev/null || echo "  (summary unavailable)")
              log "\$SUMMARY"
              
              # Log throughput per second for timeseries graph
              log "iperf3 intervals (throughput per second):"
              echo "\$IPERF_OUTPUT" | jq -r '.intervals[] | "  [" + (.sum.start | tostring) + "-" + (.sum.end | tostring) + "s] " + (.sum.bits_per_second / 1e9 | tostring) + " Gbps"' 2>/dev/null || true
          fi
          
          log "finished iperf client"
      else
          log "starting test: \$TEST_COMMAND"
          exec /bin/bash -c "\$TEST_COMMAND"
      fi

# Fix sudoers issues
runcmd:
  - rm -f /etc/sudoers.d/README
  - |
    # Remove null bytes from sudoers files
    for f in /etc/sudoers.d/*; do
      [ -f "\$f" ] && sed -i 's/\x00//g' "\$f"
    done
  - systemctl restart systemd-resolved
  - sysctl --system
  - /usr/local/bin/install-faas.sh >> /var/log/install-faas.log 2>&1 || echo "install-faas FAILED, see /var/log/install-faas.log"
  - systemctl daemon-reexec
  - systemctl daemon-reload
  - systemctl enable ping
  - systemctl start ping
  - systemctl enable test
  - systemctl start test

EOF
