```bash
# get private key from local
scp -i ~/.ssh/cloudlab ~/.ssh/cloudlab X@er011.utah.cloudlab.us:~/.ssh/cloudlab
# try
ssh -i ~/.ssh/cloudlab X@er016.utah.cloudlab.us


sudo ./testing/multinode/vm-vm/run_all.sh 64
# or, with VM_COUNTS="1 8 16 32 48 64" in .env, no argument:
sudo ./testing/multinode/vm-vm/run_all.sh
# FaaS (TEST=faas-tls / faas-quic / faas-tcp): every VM count boots once and the
# client VMs loop over FAAS_RATES (FAAS_SLOT s each); results per report dir:
# per_vm.csv, summary.csv, aggregated.csv (for testing/plot_reports/faas)
# if you run dpdk network, kill umanet process on both nodes before switching to other network
sudo bash -c "ps aux | grep umanet | grep -v grep | awk '{print \$2}' | xargs kill -9"

# export plots (run from local machine)
scp -i ~/.ssh/cloudlab -r X@er011.utah.cloudlab.us:~/code/umanet/testing/plot_reports ./plots
```