#!/usr/bin/env bash
set -e
source env.sh

# VM counts: VM_COUNTS from .env (e.g. "1 8 16 32 48 64"), else 1..<num_vms>
if [ -n "${VM_COUNTS:-}" ]; then
  VM_LIST=$VM_COUNTS
elif [ "$#" -eq 1 ]; then
  VM_LIST=$(seq 1 "$1")
else
  echo "Usage: $0 <num_vms>   (or set VM_COUNTS in .env and pass no argument)"
  exit 1
fi
MULTINODE_DIR=${BASE_DIR}/testing/multinode/vm-vm
TEST_LOG_DIR=${BASE_DIR}/testing/$NETWORK/$TEST/vm-client
LOG_DIR=$MULTINODE_DIR/log
mkdir -p $LOG_DIR
rm -rf $MULTINODE_DIR/log/*

log() {
    local ts
    ts=$(date +"%Y-%m-%d %H:%M:%S")
    echo "[$ts] $*"
}

if [ "$TEST" = "iperf" ] || [ "$TEST" = "iperf-udp" ]; then
    TEST_CMD="iperf3 $IPERF_CLIENT_OPTIONS"
elif [ "$TEST" = "sockperf" ]; then
    TEST_CMD="sockperf $SOCKPERF_CLIENT_OPTIONS"
elif [[ "$TEST" == faas-* ]]; then
    # same defaults as setup/vm/spawn_vms.sh
    FAAS_RATES=${FAAS_RATES:-"100 500 1000 2000 4000 8000 13500"}
    FAAS_SLOT=${FAAS_SLOT:-30}
    FAAS_BOOT_WAIT=${FAAS_BOOT_WAIT:-90}
    NUM_RATES=$(wc -w <<< "$FAAS_RATES")
    TEST_CMD="${FAAS_H2LOAD:-h2load} ${FAAS_CLIENT_OPTIONS:-} rates=[$FAAS_RATES] slot=${FAAS_SLOT}s"
fi

ssh -i ~/.ssh/cloudlab "$USER@$NODE1" "cd $BASE_DIR && bash -s" < ${MULTINODE_DIR}/init_node.sh \
  "$BASE_DIR" "$NETWORK" &>> "$LOG_DIR/node1.log"
log "⭐️ node 1 initialized"

${MULTINODE_DIR}/init_node.sh "$BASE_DIR" "$NETWORK" &>> "$LOG_DIR/node0.log"
log "⭐️ node 0 initialized"

ITERATION=1
log "======= TEST: $TEST_CMD (network: $NETWORK) ======="
for VMS in $VM_LIST; do
  log "Running test: $VMS VMs"

  REPORT_DIR="$TEST_LOG_DIR/report-${VMS}vm"
  if [[ -d "$REPORT_DIR" ]] && [[ "$(ls -A "$REPORT_DIR")" ]]; then
      log "  Test result already exists, skipping"
      continue
  fi

  ssh -i ~/.ssh/cloudlab "$USER@$NODE1" "cd $BASE_DIR && bash -s" < ${MULTINODE_DIR}/run_node1.sh \
    "$BASE_DIR" "$NETWORK" "$VMS" "$ITERATION" &>> "$LOG_DIR/node1.log"
  log "  started $VMS VMs on node 1"
  sleep 5

  if [[ "$TEST" == faas-* ]]; then
    # Every client VM starts rate k at FAAS_START_AT + k * FAAS_SLOT, so all VMs
    # load the network together; wait until the last rate has finished.
    export FAAS_START_AT=$(( $(date +%s) + FAAS_BOOT_WAIT ))
    ${MULTINODE_DIR}/run_node0.sh "$BASE_DIR" "$NETWORK" "$VMS" "$ITERATION" &>> "$LOG_DIR/node0.log"
    FAAS_END=$(( FAAS_START_AT + NUM_RATES * FAAS_SLOT + 15 ))
    log "  started $VMS VMs on node 0; first rate at $(date -d "@$FAAS_START_AT" +%H:%M:%S), done at $(date -d "@$FAAS_END" +%H:%M:%S)"
    sleep $(( FAAS_END - $(date +%s) > 0 ? FAAS_END - $(date +%s) : 0 ))
    unset FAAS_START_AT
  else
    ${MULTINODE_DIR}/run_node0.sh "$BASE_DIR" "$NETWORK" "$VMS" "$ITERATION" &>> "$LOG_DIR/node0.log"
    log "  started $VMS VMs on node 0"
    sleep 45
  fi

  python testing/process_logs/main.py $NETWORK vm-client $VMS &>> "$LOG_DIR/report.log"
  log "  processed logs"

  ITERATION=$((ITERATION + 1))
done
