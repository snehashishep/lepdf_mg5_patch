#!/usr/bin/env python3
"""Print the 10 TeV column of draft Table 12 next to this run's cross sections.

Usage: xsec_table.py OUT_DIR [CHANNEL ...]
Reads sigma and its MC error from the <init> block of each
OUT_DIR/procs/<channel>/Events/run_01/unweighted_events.lhe.gz.
"""
import gzip
import math
import sys
from pathlib import Path

# tag, label, draft Table 12 sigma at 10 TeV [fb]. q qbar -> g g is a single
# beam ordering (q from the mu- beam), matching the table.
CHANNELS = [
    ("qq_qq",             "q q       -> q q",       74.0),
    ("qqbar_qqbar",       "q qbar    -> q qbar",    158.0),
    ("qbarqbar_qbarqbar", "qbar qbar -> qbar qbar", 74.0),
    ("qqbar_gg",          "q qbar    -> g g",       2.5),
    ("gq_gq",             "g q       -> g q",       530.0),
    ("gqbar_gqbar",       "g qbar    -> g qbar",    530.0),
    ("gg_qqbar",          "g g       -> q qbar",    30.0),
    ("gg_gg",             "g g       -> g g",       827.0),
]


def init_xsec_pb(path):
    """Sum of XSECUP and quadrature sum of XERRUP over the <init> block."""
    rows, inside = [], False
    with gzip.open(path, "rt", errors="replace") as fh:
        for line in fh:
            s = line.strip()
            if s.startswith("<init"):
                inside = True
                continue
            if inside and s.startswith("</init"):
                break
            if inside and s and not s.startswith(("#", "<")):
                rows.append(s.split("#")[0].split())
    nprup = int(rows[0][9])
    procs = rows[1:1 + nprup]
    sigma = sum(float(r[0]) for r in procs)
    error = math.sqrt(sum(float(r[1]) ** 2 for r in procs))
    return sigma, error


def main():
    out = Path(sys.argv[1])
    wanted = set(sys.argv[2:]) or {c[0] for c in CHANNELS}
    print("QCD dijets from the muon's hadronic content, mu+ mu- at 10 TeV")
    print("LePDF 6FS, mu_F = mu_R = sqrt(shat)/2, pT(j) > 20 GeV, |eta(j)| < 2.44\n")
    print(f"{'process':<24}{'this run [fb]':>20}{'draft [fb]':>12}{'ratio':>8}")
    print("-" * 64)
    tot = tot_err2 = tot_ref = 0.0
    for tag, label, ref in CHANNELS:
        if tag not in wanted:
            continue
        lhe = out / "procs" / tag / "Events" / "run_01" / "unweighted_events.lhe.gz"
        if not lhe.exists():
            print(f"{label:<24}{'(not generated)':>20}{ref:>12.1f}")
            continue
        sigma_pb, err_pb = init_xsec_pb(lhe)
        sigma, err = 1e3 * sigma_pb, 1e3 * err_pb
        tot += sigma
        tot_err2 += err ** 2
        tot_ref += ref
        cell = f"{sigma:.4g} +- {err:.2g}"
        print(f"{label:<24}{cell:>20}{ref:>12.1f}{sigma / ref:>8.3f}")
    print("-" * 64)
    cell = f"{tot:.5g} +- {math.sqrt(tot_err2):.2g}"
    ratio = f"{tot / tot_ref:.3f}" if tot_ref else ""
    print(f"{'Total':<24}{cell:>20}{tot_ref:>12.1f}{ratio:>8}")


if __name__ == "__main__":
    main()
