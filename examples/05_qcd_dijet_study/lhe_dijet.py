#!/usr/bin/env python3
"""Parton-level m_jj and leading/subleading pT from an MG5 LHE file.

Usage: lhe_dijet.py SAMPLE EVENTS.lhe.gz OUTPUT.csv
For these 2->2 processes m_jj of the two outgoing partons equals sqrt(shat).
One row per event, so the row count is also the number of generated events.
"""
import csv
import gzip
import math
import sys


def events(path):
    parts, inside, header = [], False, False
    with gzip.open(path, "rt", errors="replace") as fh:
        for line in fh:
            s = line.strip()
            if s.startswith("<event"):
                parts, inside, header = [], True, True
                continue
            if s.startswith("</event"):
                inside = False
                yield [p for p in parts if p[0] == 1]
                continue
            if not inside or not s or s.startswith(("<", "#")):
                continue
            if header:
                header = False
                continue
            f = s.split()
            parts.append((int(f[1]), float(f[6]), float(f[7]), float(f[8]), float(f[9])))


def main():
    sample, lhe, dest = sys.argv[1:4]
    n = 0
    with open(dest, "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(["sample", "event", "mjj", "pt1", "pt2"])
        for n, fin in enumerate(events(lhe), 1):
            px = sum(p[1] for p in fin); py = sum(p[2] for p in fin)
            pz = sum(p[3] for p in fin); e = sum(p[4] for p in fin)
            pts = sorted((math.hypot(p[1], p[2]) for p in fin), reverse=True)
            w.writerow([sample, n, "%.6f" % math.sqrt(abs(e*e - px*px - py*py - pz*pz)),
                        "%.6f" % pts[0], "%.6f" % pts[1]])
    print(f"{sample}: {n} parton-level events")


if __name__ == "__main__":
    main()
