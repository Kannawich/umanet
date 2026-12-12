#!/usr/bin/env python3
"""Summarise one h2load run as a single FAAS_RESULT line (runs inside the client VM).

stdin: h2load's output. --log: h2load --log-file, one line per request of the
measured period (warm-up excluded): <start_us> <status> <latency_us>.
Latency percentiles (nearest rank) use the 2xx requests only, like h2load's own
statistics. Fields that do not apply (UDP for TCP tests) are printed as "na".

testing/process_logs/process_h2load.py parses the FAAS_RESULT lines.
"""
import argparse
import math
import re
import sys


def percentile(sorted_values, p):
    if not sorted_values:
        return "na"
    rank = max(1, math.ceil(p * len(sorted_values)))
    return sorted_values[rank - 1]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--test", required=True)
    ap.add_argument("--rate", type=int, required=True)
    ap.add_argument("--log", required=True)
    ap.add_argument("--exit-code", type=int, default=0)
    ap.add_argument("--late", type=float, default=0.0)
    args = ap.parse_args()
    out = sys.stdin.read()

    r = {"test": args.test, "rate": args.rate, "exit": args.exit_code, "late_s": f"{args.late:.3f}"}

    m = re.search(r"finished in [^,]+, ([\d.]+) req/s", out)
    r["rps"] = m.group(1) if m else "na"

    keys = ["total", "started", "done", "succeeded", "failed", "errored", "timeout"]
    m = re.search(
        r"requests: (\d+) total, (\d+) started, (\d+) done, (\d+) succeeded, "
        r"(\d+) failed, (\d+) errored, (\d+) timeout", out)
    r.update(zip(keys, m.groups() if m else ["na"] * len(keys)))

    m = re.search(r"status codes: (\d+) 2xx, (\d+) 3xx, (\d+) 4xx, (\d+) 5xx", out)
    r.update(zip(["s2xx", "s3xx", "s4xx", "s5xx"], m.groups() if m else ["na"] * 4))

    m = re.search(r"UDP datagram: (\d+) sent, (\d+) received", out)
    r["udp_sent"], r["udp_recv"] = m.groups() if m else ("na", "na")

    lat = []
    try:
        with open(args.log) as f:
            for line in f:
                parts = line.split()
                if len(parts) == 3 and 200 <= int(parts[1]) < 300:
                    lat.append(int(parts[2]))
    except FileNotFoundError:
        pass
    lat.sort()
    r["n_lat"] = len(lat)
    r["mean_us"] = f"{sum(lat) / len(lat):.1f}" if lat else "na"
    r["p50_us"] = percentile(lat, 0.50)
    r["p90_us"] = percentile(lat, 0.90)
    r["p99_us"] = percentile(lat, 0.99)
    r["max_us"] = lat[-1] if lat else "na"

    print("FAAS_RESULT " + " ".join(f"{k}={v}" for k, v in r.items()), flush=True)


if __name__ == "__main__":
    main()
