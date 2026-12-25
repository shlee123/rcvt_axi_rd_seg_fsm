#!/usr/bin/env python3
"""Gate the functional coverage plan using only fully passed transactions."""
import argparse
import csv
import itertools
import re
from collections import Counter
from pathlib import Path

CONFIGS = {0: (1024, 4096), 1: (128, 128), 2: (256, 128),
           3: (1024, 32), 4: (8, 4096)}
FIELDS = ("case", "phase", "txn", "bl8", "kind", "size", "unaligned",
          "rsp", "cache", "max_stall", "last_stall", "beats", "blocks",
          "delayed_rsp", "first")
SOURCE = ("RSP", "Cache", "Mixed")
STALL = ("none", "short(1-11)", "long(>=12)")


def hit(row):
    source = 2 if row["rsp"] and row["cache"] else int(bool(row["cache"]))
    stall = 0 if row["max_stall"] == 0 else (1 if row["max_stall"] < 12 else 2)
    return (row["case"], row["bl8"], row["kind"], row["size"],
            row["unaligned"], source, stall)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("log", type=Path)
    ap.add_argument("--out", type=Path, default=Path("build"))
    args = ap.parse_args()
    log = args.log.read_text(encoding="utf-8")
    if "FUNCTIONAL CHECK PASS (all configurations)" not in log:
        raise SystemExit("No completed functional regression.")
    rows = [dict(zip(FIELDS, map(int, line.split()[1:]), strict=True))
            for line in log.splitlines() if line.startswith("COV ")]
    identities = {(r["case"], r["txn"]) for r in rows}
    if len(identities) != len(rows):
        raise SystemExit("Duplicate coverage transaction IDs.")
    if any(r["case"] not in CONFIGS or r["blocks"] != r["rsp"] + r["cache"]
           or r["blocks"] < 1 or r["beats"] < 1 for r in rows):
        raise SystemExit("Malformed coverage event.")
    if set(r["case"] for r in rows) != set(CONFIGS):
        raise SystemExit("Missing configuration.")
    expected = set()
    for case, (axi, _) in CONFIGS.items():
        alog = (axi // 8).bit_length() - 1
        for bl, kind, size, align, source, stall in itertools.product(
                range(2), (1, 2), range(alog+1), range(2), range(3), range(3)):
            if align and (kind == 2 or size == 0):
                continue
            expected.add((case, bl, kind, size, align, source, stall))
    baseline = Counter(hit(r) for r in rows if r["phase"] == 0)
    targeted = Counter(hit(r) for r in rows if r["phase"] == 1)
    all_hits = Counter(hit(r) for r in rows)
    missing = expected - targeted.keys()
    unexpected = targeted.keys() - expected
    last_expected = set(itertools.product(CONFIGS, range(2), range(3)))
    last_hits = {(r["case"], r["bl8"], hit(r)[5]) for r in rows
                 if r["phase"] == 2 and r["last_stall"] >= 3}
    length_expected = {(case, bl, kind, length)
                       for case, bl, kind in itertools.product(CONFIGS, range(2), (1, 2))
                       for length in ((1, 2, 255, 256) if kind == 1 else (2, 4, 8, 16))}
    length_hits = {(r["case"], r["bl8"], r["kind"], r["beats"])
                   for r in rows if r["phase"] == 3 and
                   (r["kind"] == 2 or (r["size"] == 0 and
                    (r["first"]+r["beats"]) % 4096 == 0))}
    padding_expected = set(itertools.product(CONFIGS, range(2), range(3)))
    padding_hits = {(r["case"], (r["first"] // (CONFIGS[r["case"]][1]//8)) % 2, hit(r)[5])
                    for r in rows if r["phase"] == 4 and r["bl8"] == 1 and
                    r["kind"] == 1 and r["size"] == 0 and r["beats"] == 1 and r["blocks"] == 2}
    reset_cases = {int(x) for x in re.findall(r"CASE (\d+) async reset while stalled PASS", log)}
    delayed_cases = {r["case"] for r in rows if r["delayed_rsp"] > 0}
    errors = []
    if missing: errors.append(f"missing cross bins: {sorted(missing)}")
    if unexpected: errors.append(f"unexpected cross bins: {sorted(unexpected)}")
    if last_expected - last_hits: errors.append(f"missing LAST stall: {sorted(last_expected-last_hits)}")
    if length_expected - length_hits: errors.append(f"missing length/boundary: {sorted(length_expected-length_hits)}")
    if padding_expected - padding_hits: errors.append(f"missing BL8 padding: {sorted(padding_expected-padding_hits)}")
    if set(CONFIGS) - reset_cases: errors.append("missing stalled reset case")
    if set(CONFIGS) - delayed_cases: errors.append("missing delayed RSP ACK in a configuration")
    args.out.mkdir(parents=True, exist_ok=True)
    with (args.out / "functional_coverage.csv").open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(("case","AXI_width","DRAM_burst_width","BL","ARBURST","ARSIZE",
                    "alignment","actual_source","observed_stall","baseline_hits",
                    "targeted_hits","total_hits","status"))
        for key in sorted(expected):
            case, bl, kind, size, align, source, stall = key
            w.writerow((case,*CONFIGS[case],8 if bl else 4,"INCR" if kind==1 else "WRAP",
                        size,"unaligned" if align else "aligned",SOURCE[source],STALL[stall],
                        baseline[key],targeted[key],all_hits[key],"PASS" if targeted[key] else "MISS"))
    total_rows = len(rows)
    sums = {k: sum(r[k] for r in rows) for k in ("beats","blocks","rsp","cache","delayed_rsp")}
    baseline_count = len(expected & baseline.keys())
    targeted_count = len(expected & targeted.keys())
    report = [
        "# Functional Coverage Matrix",
        "",
        f"**{'FAIL' if errors else 'PASS'}**; input: {args.log.name}.",
        "",
        "Coverage samples are emitted after all data/handshake/retire checks pass. "
        "Actual source comes from completed RSP/Cache ACK counts; stall bins use the "
        "longest observed consecutive RVALID && !RREADY interval.",
        "",
        "| AXI bits | DRAM BL4 bits | Baseline hit | Required | Targeted hit | Completed AR | R beats | DRAM blocks | RSP ACK | Cache ACK |",
        "|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for case,(a,d) in CONFIGS.items():
        req = {k for k in expected if k[0]==case}
        cr = [r for r in rows if r["case"]==case]
        report.append(f"| {a} | {d} | {len(req & baseline.keys())} | {len(req)} | "
                      f"{len(req & targeted.keys())} | {len(cr)} | "
                      f"{sum(r['beats'] for r in cr)} | {sum(r['blocks'] for r in cr)} | "
                      f"{sum(r['rsp'] for r in cr)} | {sum(r['cache'] for r in cr)} |")
    report.extend([
        f"| **Total** | | **{baseline_count}** | **{len(expected)}** | **{targeted_count}** | "
        f"**{total_rows}** | **{sums['beats']}** | **{sums['blocks']}** | **{sums['rsp']}** | **{sums['cache']}** |",
        "",
        f"- Baseline (original directed/random tests): {baseline_count}/{len(expected)} ({100*baseline_count/len(expected):.2f}%).",
        f"- Targeted cross: {targeted_count}/{len(expected)} ({100*targeted_count/len(expected):.2f}%).",
        f"- LAST stall >=3 cycles: {len(last_hits & last_expected)}/{len(last_expected)} (BL x actual source x config).",
        f"- Length / 4 KiB end boundary: {len(length_hits & length_expected)}/{len(length_expected)} (BL x config x kind x length).",
        f"- BL8 unused-half drain, delayed second block by 20 cycles: {len(padding_hits & padding_expected)}/{len(padding_expected)} (lower/upper x actual source x config).",
        f"- Async reset while output stalled: {len(reset_cases & CONFIGS.keys())}/{len(CONFIGS)} configs.",
        f"- Delayed RSP ACK: {len(delayed_cases)}/{len(CONFIGS)} configs, {sums['delayed_rsp']} observed requests (completed AR only).",
        "",
        "## Scope and exclusions",
        "",
        "- Primary cross: configuration x BL4/BL8 x INCR/WRAP x every legal ARSIZE "
        "x size alignment x actual data source x observed R_FIFO stall duration.",
        "- Unaligned WRAP and unaligned one-byte transfers are excluded as illegal/impossible. "
        "FIXED/invalid AR are outside the agreed upstream contract. WRAP tests use nonzero start offset.",
        "- Targeted short/long stalls force 2/35 cycles; actual bins are zero, 1-11, >=12. "
        "The dedicated LAST tests force three cycles and verify held payload.",
        "- Additional length bins: WRAP 2/4/8/16; INCR 1/2/255/256 one-byte beats ending at a 4 KiB boundary.",
        "- Each case keeps burst_mode fixed while out of reset, reinitializing between modes.",
        "- This is plan-specific functional coverage, not line/branch/toggle/FSM coverage, "
        "proof of all legal address patterns/parameters, formal verification, parent integration or STA. "
        "High 32-bit address region, all timing interleavings and all possible cross dimensions remain unclosed.",
        "",
        "Detailed per-bin hit counts: functional_coverage.csv.",
    ])
    if errors: report.extend(["", "## Errors", *("- " + error for error in errors)])
    (args.out / "functional_coverage.md").write_text("\n".join(report)+"\n", encoding="utf-8")
    print(f"COVERAGE {'FAIL' if errors else 'PASS'}: baseline {baseline_count}/{len(expected)}, "
          f"targeted {targeted_count}/{len(expected)}, LAST {len(last_hits & last_expected)}/{len(last_expected)}, "
          f"length/boundary {len(length_hits & length_expected)}/{len(length_expected)}, "
          f"BL8 unused-half {len(padding_hits & padding_expected)}/{len(padding_expected)}, "
          f"AR {total_rows}, R beats {sums['beats']}, DRAM blocks {sums['blocks']}")
    if errors:
        raise SystemExit("\n".join(errors))


if __name__ == "__main__":
    main()
