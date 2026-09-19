#!/usr/bin/env python3
"""Parton-level vs showered m_jj and jet pT for the QCD dijet channels of Table 12.

Usage: plot.py OUT_DIR [CHANNEL ...]
    OUT_DIR holds procs/, csv/ (showered, from analyze.cc) and csv_parton/
    (from lhe_dijet.py); figures are written to OUT_DIR/plots.

One figure per observable (mjj.png, ptj1.png, ptj2.png), parton level on the
left and Pythia8 shower + hadronisation on the right, on a shared y axis.
Every event carries weight sigma/N_generated, with sigma from the LHE <init>
block, so the showered curves keep their jet-selection loss rather than being
renormalised. Parton level: the two outgoing partons of the 2->2 process.
Showered: anti-kt R=0.4 on stable visible particles, two leading jets with
pT>20 GeV and |eta|<2.44.
"""
import csv
import os
import sys
from pathlib import Path

os.environ.setdefault("MPLCONFIGDIR", "/tmp/lepdf-qcd-matplotlib")
import matplotlib as mpl
mpl.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from xsec_table import init_xsec_pb  # noqa: E402

STYLE = {
    "font.family": "serif",
    "font.serif": ["STIXGeneral", "DejaVu Serif"],
    "mathtext.fontset": "stix",
}

# Channels are drawn in four groups, fixed colour order, with a line style as
# a second cue so the groups stay distinguishable without colour.
GROUPS = [
    (r"$qq,\ q\bar q,\ \bar q\bar q \to$ quarks",
     ["qq_qq", "qqbar_qqbar", "qbarqbar_qbarqbar"], "#2a78d6", "-"),
    (r"$gq + g\bar q$", ["gq_gq", "gqbar_gqbar"], "#eb6834", "--"),
    (r"$gg\to gg$", ["gg_gg"], "#1baf7a", "-."),
    (r"$gg\to q\bar q,\ q\bar q\to gg$", ["gg_qqbar", "qqbar_gg"], "#eda100", ":"),
]
INK = "#1f1f1f"


def load(out, tag):
    """Return (showered rows, parton rows, per-event weight in fb)."""
    lhe = out / "procs" / tag / "Events" / "run_01" / "unweighted_events.lhe.gz"
    sigma_fb = 1e3 * init_xsec_pb(lhe)[0]
    shower = list(csv.DictReader(open(out / "csv" / f"{tag}.csv")))
    parton = list(csv.DictReader(open(out / "csv_parton" / f"{tag}.csv")))
    return shower, parton, sigma_fb / len(parton)


def hist(rows, key, weight, edges):
    values = np.array([float(r[key]) for r in rows])
    h, _ = np.histogram(values, edges, weights=np.full(values.size, weight))
    return h / np.diff(edges)


def side_by_side(out, data, key, edges, xlabel, ylabel, fname):
    fig, (axl, axr) = plt.subplots(1, 2, figsize=(13.2, 5.6), sharey=True,
                                   constrained_layout=True)
    top, low = 0.0, np.inf
    for ax, idx in ((axl, 1), (axr, 0)):          # 1 = parton rows, 0 = showered
        total = np.zeros(len(edges) - 1)
        for label, tags, colour, style in GROUPS:
            tags = [t for t in tags if t in data]
            if not tags:
                continue
            h = sum(hist(data[t][idx], key, data[t][2], edges) for t in tags)
            total += h
            ax.stairs(h, edges, color=colour, linestyle=style, linewidth=1.7,
                      label=label, zorder=3)
        ax.stairs(total, edges, color=INK, linewidth=2.2, label="total", zorder=4)
        top = max(top, total.max())
        if (total > 0).any():
            low = min(low, total[total > 0].min())
        ax.set_yscale("log")
        ax.set_xlim(edges[0], edges[-1])
        ax.set_xlabel(xlabel, fontsize=18)
        ax.grid(alpha=0.25, linewidth=0.5, zorder=0)
    axl.set_ylim(0.3 * low, 5 * top)
    axl.set_ylabel(ylabel, fontsize=18)
    axl.set_title("Parton level", fontsize=16)
    axr.set_title(r"Pythia8 shower + hadronisation, anti-$k_t$ $R=0.4$", fontsize=16)
    axl.legend(fontsize=12, frameon=False, loc="upper right")
    fig.suptitle(r"LePDF $\mu^+\mu^-$ 10 TeV, $\mu_F=\sqrt{\hat s}/2$, QCD dijets",
                 fontsize=18)
    path = out / "plots" / fname
    fig.savefig(path, dpi=300)
    plt.close(fig)
    print("wrote", path)


def main():
    out = Path(sys.argv[1]).resolve()
    tags = sys.argv[2:] or [t for _, ts, _, _ in GROUPS for t in ts]
    data = {t: load(out, t) for t in tags}
    edges_m = np.arange(0.0, 1000.0 + 10.0, 10.0)
    edges_pt = np.arange(0.0, 500.0 + 10.0, 10.0)
    side_by_side(out, data, "mjj", edges_m, r"$m_{jj}$ [GeV]",
                 r"$d\sigma/dm_{jj}$ [fb/GeV]", "mjj.png")
    side_by_side(out, data, "pt1", edges_pt, r"$p_T(j_1)$ [GeV]",
                 r"$d\sigma/dp_T(j_1)$ [fb/GeV]", "ptj1.png")
    side_by_side(out, data, "pt2", edges_pt, r"$p_T(j_2)$ [GeV]",
                 r"$d\sigma/dp_T(j_2)$ [fb/GeV]", "ptj2.png")


if __name__ == "__main__":
    with mpl.rc_context(STYLE):
        main()
