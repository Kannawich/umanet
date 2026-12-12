"""FaaS tests (faas-tls / faas-quic / faas-tcp): parse the FAAS_RESULT lines that
setup/faas/vm/faas-client.sh prints into each client VM's console log.

Writes into the report directory:
  per_vm.csv      one row per client VM per rate (every FAAS_RESULT field)
  summary.csv     one row per rate: totals and latency across VMs
  aggregated.csv  name,R,p,type,value (ms), the format of
                  testing/plot_reports/faas/plot_faas.py:
                  R = target rate per VM, p = 0.5/0.9/0.99,
                  type = mean/median of the per-VM percentile across VMs
"""
import csv
import re
import statistics
from collections import defaultdict
from pathlib import Path
from typing import Dict, List

# plot_faas.py maps these names to UMANet / Linux / OVS-DPDK
PLOT_NAME = {"dpdk": "dpdk", "tap": "nginx", "ovs-dpdk": "ovsdpdk"}

INT_FIELDS = ["rate", "exit", "total", "started", "done", "succeeded", "failed", "errored",
              "timeout", "s2xx", "s3xx", "s4xx", "s5xx", "udp_sent", "udp_recv", "n_lat",
              "p50_us", "p90_us", "p99_us", "max_us"]
FLOAT_FIELDS = ["rps", "late_s", "mean_us"]
PER_VM_COLUMNS = ["vm", "test", "rate", "rps", "late_s", "exit", "total", "started", "done",
                  "succeeded", "failed", "errored", "timeout", "s2xx", "s3xx", "s4xx", "s5xx",
                  "udp_sent", "udp_recv", "n_lat", "mean_us", "p50_us", "p90_us", "p99_us", "max_us"]

RESULT_RE = re.compile(r"FAAS_RESULT (.*)$")


def parse_value(key: str, value: str):
    if value == "na":
        return None
    if key in INT_FIELDS:
        return int(value)
    if key in FLOAT_FIELDS:
        return float(value)
    return value


def load_results(logs_dir: Path) -> List[dict]:
    """One dict per (vm, rate); a later FAAS_RESULT for the same rate wins."""
    rows = {}
    for log_file in sorted(logs_dir.glob("vm*.log"), key=lambda p: int(p.stem[2:])):
        vm = log_file.stem
        found = 0
        for line in log_file.read_text(errors="replace").splitlines():
            m = RESULT_RE.search(line)
            if not m:
                continue
            fields = dict(kv.split("=", 1) for kv in m.group(1).split() if "=" in kv)
            try:
                row = {k: parse_value(k, v) for k, v in fields.items()}
            except ValueError:
                print(f"⚠️  {vm}: unreadable FAAS_RESULT line: {line.strip()}")
                continue
            row["vm"] = vm
            rows[(vm, row["rate"])] = row
            found += 1
        if found == 0:
            print(f"⚠️  {vm}: no FAAS_RESULT lines in {log_file}")
    return list(rows.values())


def mean_or_none(values):
    values = [v for v in values if v is not None]
    return statistics.mean(values) if values else None


def median_or_none(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def sum_or_none(values):
    values = [v for v in values if v is not None]
    return sum(values) if values else None


def write_csv(path: Path, columns: List[str], rows: List[dict]):
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=columns, extrasaction="ignore")
        w.writeheader()
        for row in rows:
            w.writerow({k: ("" if row.get(k) is None else row.get(k)) for k in columns})


def process_h2load_results(logs_dir: Path, reports_dir: Path, mode: str, network: str):
    if mode != "vm-client":
        print(f"ERROR: FaaS tests only support vm-client mode (got {mode})")
        return

    rows = load_results(logs_dir)
    if not rows:
        print("ERROR: no FAAS_RESULT lines found")
        return

    num_vms = len({r["vm"] for r in rows})
    by_rate: Dict[int, List[dict]] = defaultdict(list)
    for r in rows:
        by_rate[r["rate"]].append(r)

    write_csv(reports_dir / "per_vm.csv", PER_VM_COLUMNS,
              sorted(rows, key=lambda r: (r["rate"], int(r["vm"][2:]))))

    summary, aggregated = [], []
    name = f"{PLOT_NAME.get(network, network)}{num_vms}vm"
    for rate in sorted(by_rate):
        rs = by_rate[rate]
        s = {
            "rate": rate,
            "vms": len(rs),
            "target_total_rps": rate * len(rs),
            "achieved_total_rps": sum_or_none(r.get("rps") for r in rs),
            "succeeded": sum_or_none(r.get("succeeded") for r in rs),
            "failed": sum_or_none(r.get("failed") for r in rs),
            "errored": sum_or_none(r.get("errored") for r in rs),
            "timeout": sum_or_none(r.get("timeout") for r in rs),
            "udp_sent": sum_or_none(r.get("udp_sent") for r in rs),
            "udp_recv": sum_or_none(r.get("udp_recv") for r in rs),
            "max_late_s": max((r.get("late_s") or 0) for r in rs),
        }
        for p in ("p50", "p90", "p99"):
            vals = [r.get(f"{p}_us") for r in rs]
            s[f"{p}_ms_mean"] = mean_or_none(vals) / 1000 if mean_or_none(vals) is not None else None
            s[f"{p}_ms_median"] = median_or_none(vals) / 1000 if median_or_none(vals) is not None else None
        summary.append(s)

        for p, q in (("p50", "0.5"), ("p90", "0.9"), ("p99", "0.99")):
            for agg in ("mean", "median"):
                v = s[f"{p}_ms_{agg}"]
                if v is not None:
                    aggregated.append({"name": name, "R": rate, "p": q, "type": agg, "value": f"{v:.4f}"})

    summary_cols = list(summary[0].keys())
    write_csv(reports_dir / "summary.csv", summary_cols, summary)
    write_csv(reports_dir / "aggregated.csv", ["name", "R", "p", "type", "value"], aggregated)

    print(f"{num_vms} client VMs, {len(by_rate)} rates")
    print(f"{'rate/VM':>8} {'VMs':>4} {'target':>9} {'achieved':>9} {'fail+err+to':>11} "
          f"{'p50 ms':>8} {'p90 ms':>8} {'p99 ms':>8} {'late s':>7}")
    for s in summary:
        bad = sum(v for v in (s["failed"], s["errored"], s["timeout"]) if v is not None)
        fmt = lambda v: f"{v:8.3f}" if v is not None else f"{'-':>8}"
        ach = f"{s['achieved_total_rps']:9.0f}" if s["achieved_total_rps"] is not None else f"{'-':>9}"
        print(f"{s['rate']:>8} {s['vms']:>4} {s['target_total_rps']:>9} {ach} {bad:>11} "
              f"{fmt(s['p50_ms_mean'])} {fmt(s['p90_ms_mean'])} {fmt(s['p99_ms_mean'])} {s['max_late_s']:7.1f}")
    print(f"✅ wrote per_vm.csv, summary.csv, aggregated.csv to {reports_dir}")
