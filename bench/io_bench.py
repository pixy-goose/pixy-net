"""Verify and time equivalent Windows completion loops. Standard library only."""
import argparse
import csv
import statistics
import subprocess
from pathlib import Path

BUILD = Path(__file__).resolve().parents[1] / "build"
CLIENTS = {"PIXY": "io_bench", "C": "io_bench", "C++": "io_cpp", "Rust": "io_rust"}
ROUNDS = 4096


def run(method, size, depth, corrupt):
    cmd = [BUILD / (CLIENTS[method] + ".exe"), method, str(size), str(depth),
           "bad" if corrupt else "good"]
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=20)
    if corrupt:
        if p.returncode != 1 or p.stdout.strip() != "corrupt payload":
            raise RuntimeError(f"Corruption check failed {p}")
        return
    p.check_returncode()
    elapsed, calls = map(int, p.stdout.strip().split(","))
    if elapsed <= 0 or not ROUNDS // depth <= calls <= 2 * ROUNDS:
        raise RuntimeError(f"Invalid batch {p}")
    return elapsed, calls


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--trials", type=int, choices=range(1, 33), default=8)
    parser.add_argument("--supplemental", action="store_true")
    args = parser.parse_args()
    methods = list(CLIENTS) if args.supplemental else ["PIXY", "C"]
    cases = [(size, depth) for size in (64, 1200) for depth in (1, 8)]
    for size, depth in cases:
        for method in methods:
            run(method, size, depth, True)
    print(len(cases) * len(methods), "corruption checks passed")
    file = BUILD / ("io-supplemental.csv" if args.supplemental else "io.csv")
    with file.open("w", newline="", encoding="ascii") as out:
        rows = csv.writer(out, lineterminator="\n")
        rows.writerow(["Bytes", "Depth", "Trial", "Method", "Datagrams", "ElapsedUs", "Polls"])
        times = {case: {m: [] for m in methods} for case in cases}
        for trial in range(args.trials):
            first = trial % len(cases)
            for size, depth in cases[first:] + cases[:first]:
                start = trial % len(methods)
                for method in methods[start:] + methods[:start]:
                    us, polls = run(method, size, depth, False)
                    rows.writerow([size, depth, trial + 1, method, ROUNDS, us, polls])
                    times[size, depth][method].append(us / ROUNDS)
        for case, series in times.items():
            print(case, "median us/datagram",
                  {m: round(statistics.median(t), 3) for m, t in series.items()})
    print(file)


if __name__ == "__main__":
    main()
