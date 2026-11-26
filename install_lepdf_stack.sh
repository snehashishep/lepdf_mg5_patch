#!/usr/bin/env bash
# ============================================================================
# install_lepdf_stack.sh
#
# Interactive installer for the LePDF-patched MadGraph5_aMC@NLO / Pythia8
# stack. Checks build dependencies up front, tells you what you can and
# can't do with what's currently on the system, then asks which of two
# things you want to install:
#
#   [1] LePDF MadGraph patch only
#       Patches an existing MG5_aMC install so it can generate LHE files
#       with resolved lepton beams. No compiler needed at all -- this is
#       pure file-copying plus a small download of public grid data.
#       Showering/hadronizing those LHE files with Pythia8 is then a
#       separate step (option 2, or elsewhere).
#
#   [2] Full stack (MadGraph + Pythia8, wired together)
#       Everything in [1], plus a from-source build of HepMC2/HepMC3/
#       patched Pythia8.317 and the MG5aMC_PY8_interface (with the
#       numberOfEvents/PYTHIA8DATA autofixes), and the MG5 config changes
#       needed so `launch ... shower=Pythia8` works with zero manual steps,
#       generating a single showered/hadronized HepMC event file per run.
#
# This script does NOT download build dependencies (compilers, cmake,
# etc.) itself -- it checks for them and tells you what to install if
# anything is missing, rather than silently apt-get installing things.
# For everything else (source packages, public LePDF grid data), it shows
# you the full list of what's needed and where each comes from, then asks
# whether you want to fetch them yourself or have the installer do it.
#
# ----------------------------------------------------------------------
# WORK DIRECTORY
#
# By default the work directory (where source packages are looked for and
# downloaded to) is the directory this script itself lives in -- so the
# simplest usage is: drop this script next to your downloaded packages
# (or an empty folder) and just run it. Override with --workdir if you
# want the packages to live somewhere else.
#
# ----------------------------------------------------------------------
# SOURCE PACKAGES -- shown in full, with sources, in the pre-flight package
# list every run (see show_package_list()). Briefly:
#
#   HepMC3 3.3.1 source              auto -- gitlab.cern.ch
#   HepMC2 2.06.09 source             auto -- hepmc.web.cern.ch / gitlab.cern.ch
#   Pythia 8.317 source               auto -- pythia.org / thep.lu.se / gitlab.com
#   MG5aMC_PY8_interface v1.3         auto -- madgraph.mi.infn.it
#   LePDF public grid data (v1.2)     auto -- github.com/DavidMarzocca/LePDF
#   LePDF MadGraph patch              shipped in this repository, patches/mg5/
#   LePDF Pythia8.317 beam-remnant    shipped in this repository,
#     patch                           patches/pythia8317/
#   (a *lepdf*mg5*patch*.tar.gz / *lepdf*pythia*8317*patch*.tar.gz placed in
#    the work directory is still accepted as a fallback)
#
# ----------------------------------------------------------------------
# USAGE
#   ./install_lepdf_stack.sh                    (fully interactive)
#   ./install_lepdf_stack.sh --workdir DIR       (override the work dir)
#   ./install_lepdf_stack.sh --option {1,2} --mg5dir DIR
#   ./install_lepdf_stack.sh --jobs N            (parallel make jobs, default 4)
#   ./install_lepdf_stack.sh --force             (rebuild stages that already exist)
#   ./install_lepdf_stack.sh --fetch {ask,auto,self}   (skip the fetch-mode prompt)
#
# --option/--mg5dir/--fetch let you skip the interactive prompts for
# scripted use; anything not given on the command line is still asked for
# interactively.
# ============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# 0. Argument parsing
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKDIR=""
OPTION=""
MG5DIR=""
JOBS=4
FORCE=0
FETCH_MODE=""   # "auto" (installer downloads) or "self" (user provides everything)

while [[ $# -gt 0 ]]; do
  case "$1" in
    --workdir) WORKDIR="$2"; shift 2 ;;
    --option)  OPTION="$2"; shift 2 ;;
    --mg5dir)  MG5DIR="$2"; shift 2 ;;
    --jobs)    JOBS="$2"; shift 2 ;;
    --force)   FORCE=1; shift ;;
    --fetch)   FETCH_MODE="$2"; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -n "$WORKDIR" ]] || WORKDIR="$SCRIPT_DIR"
WORKDIR="$(cd "$WORKDIR" && pwd)"
BUILD="$WORKDIR/.lepdf_build"
mkdir -p "$BUILD"

log()  { echo -e "\n\033[1;34m==>\033[0m $*" >&2; }
warn() { echo -e "\033[1;33mWARNING:\033[0m $*" >&2; }
die()  { echo -e "\033[1;31mERROR:\033[0m $*" >&2; exit 1; }

# Pin the build toolchain to the system compilers, not whatever a conda/venv
# environment happens to have prepended onto PATH -- a conda environment
# activated for other work commonly ships its own gcc/binutils, deliberately
# targeting an older glibc baseline for portability, which produces
# glibc-symbol-version link errors when mixed with system-toolchain-built
# libraries partway through a build.
if [[ -x /usr/bin/gcc && -x /usr/bin/g++ ]]; then
  export PATH="/usr/bin:/bin:$PATH"
  export CC=/usr/bin/gcc
  export CXX=/usr/bin/g++
fi

# ---------------------------------------------------------------------------
# Helpers: find a local package, or download one, by pattern.
# ---------------------------------------------------------------------------
find_pkg_optional() {
  local f
  for pat in "$@"; do
    f=$(find "$WORKDIR" -maxdepth 1 -type f -iname "$pat" 2>/dev/null | head -1)
    if [[ -n "$f" ]]; then echo "$f"; return 0; fi
  done
  return 1
}

download_file() {
  local desc="$1" dest="$2"; shift 2
  if [[ "$FETCH_MODE" == "self" ]]; then
    return 1
  fi
  local url
  for url in "$@"; do
    log "  Downloading $desc from $url"
    rm -f "$dest"
    if command -v curl >/dev/null 2>&1; then
      curl -fL --retry 3 --connect-timeout 20 -o "$dest" "$url" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
      wget -q --tries=3 --timeout=20 -O "$dest" "$url"
    else
      die "Neither curl nor wget is available to download $desc."
    fi
    if [[ -s "$dest" ]]; then echo "$dest"; return 0; fi
    warn "  Download from $url failed or was empty, trying the next mirror if any."
    rm -f "$dest"
  done
  return 1
}

# get_pkg <description> <destination filename> <local glob patterns...> -- <download URLs...>
get_pkg() {
  local desc="$1" destname="$2"; shift 2
  local patterns=() urls=() past_sep=0 a
  for a in "$@"; do
    if [[ "$a" == "--" ]]; then past_sep=1; continue; fi
    if [[ "$past_sep" -eq 0 ]]; then patterns+=("$a"); else urls+=("$a"); fi
  done
  local f
  if f=$(find_pkg_optional "${patterns[@]}"); then echo "$f"; return 0; fi
  log "$desc not found locally, downloading it"
  download_file "$desc" "$WORKDIR/$destname" "${urls[@]}"
}

# ---------------------------------------------------------------------------
# Version checks -- the two LePDF patches were developed and validated
# against these exact versions. Applying them to a different version may
# fail to apply, fail to compile, or (worse) silently apply cleanly while
# producing wrong physics. Both checks warn and ask for confirmation on a
# mismatch rather than silently proceeding or hard-failing, since a close
# version might still be fine and it's the user's call.
# ---------------------------------------------------------------------------
EXPECTED_MG5_VERSION="3.5.16"
EXPECTED_PYTHIA_VERSION="8.317"

check_mg5_version() {
  local mg5dir="$1"
  local vfile="$mg5dir/VERSION"
  if [[ ! -f "$vfile" ]]; then
    warn "No VERSION file found at $mg5dir -- cannot confirm this MG5 install's version."
    return
  fi
  local ver
  ver=$(grep -m1 '^version' "$vfile" | sed 's/.*=[[:space:]]*//' | tr -d ' \r\n')
  if [[ "$ver" != "$EXPECTED_MG5_VERSION" ]]; then
    warn "This MG5_aMC install reports version $ver, but the LePDF patches were developed and validated against version $EXPECTED_MG5_VERSION. Applying them to a different version may fail outright, or apply cleanly while silently producing incorrect physics."
    local ans; ans=$(ask "Continue anyway? [y/N]" "N")
    [[ "$ans" =~ ^[Yy]$ ]] || die "Aborted -- install MG5_aMC v$EXPECTED_MG5_VERSION and re-run, or supply a patch package matching this version."
  else
    log "  MG5_aMC version $ver matches what the patches were developed for ($EXPECTED_MG5_VERSION). Good."
  fi
}

check_pythia8_version() {
  local pysrc="$1"
  local hfile="$pysrc/include/Pythia8/Pythia.h"
  if [[ ! -f "$hfile" ]]; then
    warn "Could not find $hfile -- cannot confirm this Pythia8 source's version."
    return
  fi
  local ver
  ver=$(grep -m1 '#define PYTHIA_VERSION ' "$hfile" | awk '{print $3}')
  if [[ "$ver" != "$EXPECTED_PYTHIA_VERSION" ]]; then
    warn "This Pythia8 source reports version $ver, but the LePDF beam-remnant patch was developed and validated against version $EXPECTED_PYTHIA_VERSION. Applying it to a different version may fail to apply, fail to compile, or silently produce incorrect physics."
    local ans; ans=$(ask "Continue anyway? [y/N]" "N")
    [[ "$ans" =~ ^[Yy]$ ]] || die "Aborted -- obtain Pythia $EXPECTED_PYTHIA_VERSION source and re-run, or supply a beam-remnant patch matching this version."
  else
    log "  Pythia8 source version $ver matches what the patch was developed for ($EXPECTED_PYTHIA_VERSION). Good."
  fi
}

# ---------------------------------------------------------------------------
# 1. Dependency check -- report-only, never auto-installs. Tells the user
#    exactly what's missing and which of the three install options each
#    missing tool blocks, so e.g. a system with no compiler at all can
#    still be told "option 1 will work fine, options 2/3 won't yet."
# ---------------------------------------------------------------------------
# Tools needed to build HepMC2/HepMC3/Pythia8 (options 2 and 3). Option 1
# (just copying the MG5 patch files) needs none of these.
PYTHIA_STACK_TOOLS=(gcc g++ make cmake autoconf automake libtool rsync unzip tar)

check_dependencies() {
  log "Checking build dependencies"
  local missing=() bin
  for bin in "${PYTHIA_STACK_TOOLS[@]}"; do
    local check="$bin"
    [[ "$bin" == "libtool" ]] && check="libtoolize"
    command -v "$check" >/dev/null 2>&1 || missing+=("$bin")
  done
  command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || missing+=("curl-or-wget")
  [[ -f /usr/include/zlib.h ]] || missing+=("zlib1g-dev")

  OPTION1_OK=1   # MG5 patch only -- never blocked by build tools
  OPTION2_OK=1
  if [[ ${#missing[@]} -gt 0 ]]; then
    OPTION2_OK=0
    warn "Missing: ${missing[*]}"
    echo "" >&2
    echo "  [1] LePDF MadGraph patch only  -- OK, needs no build tools." >&2
    echo "  [2] Full stack (MG5 + Pythia8) -- BLOCKED until the above are installed." >&2
    echo "" >&2
    echo "  Install them first, e.g. on Debian/Ubuntu:" >&2
    echo "    sudo apt-get install -y gcc g++ make cmake autoconf automake libtool rsync unzip curl zlib1g-dev" >&2
    echo "  Then re-run this script." >&2
    echo "" >&2
  else
    log "All build dependencies found -- both install options are available."
  fi
}

# ---------------------------------------------------------------------------
# 2. LePDF MadGraph patch (option 1, also used by option 3) -- pure file
#    copying, no compiler needed.
# ---------------------------------------------------------------------------
apply_mg5_lepdf_patch() {
  local mg5dir="$1"
  log "Applying the full LePDF MadGraph patch to $mg5dir"
  [[ -d "$mg5dir/Template" ]] \
    || die "$mg5dir does not look like an MG5_aMC install (no Template/ subdirectory)."
  local pkg staging
  staging="$BUILD/mg5_lepdf_patch_staging"
  rm -rf "$staging"; mkdir -p "$staging"
  if [[ -d "$SCRIPT_DIR/patches/mg5/Template" ]]; then
    log "  Using the patch tree shipped with this repository: $SCRIPT_DIR/patches/mg5"
    cp -a "$SCRIPT_DIR/patches/mg5/." "$staging/"
  else
    pkg=$(find_pkg_optional "*lepdf*mg5*patch*tar.gz" "*lepdf*madgraph*patch*tar.gz") \
      || die "Could not find the LePDF MadGraph patch: neither $SCRIPT_DIR/patches/mg5 nor a *lepdf*mg5*patch*.tar.gz in $WORKDIR."
    tar xf "$pkg" -C "$staging" 2>/dev/null || true
  fi

  # Some patch packages wrap everything in a single top-level directory
  # (e.g. "lepdf_mg5_patch_package/madgraph/...", "lepdf_mg5_patch_package/
  # Template/...") rather than extracting "madgraph/" and "Template/"
  # directly into the archive root. Detect that by content (not by
  # assuming any particular wrapper name) and unwrap it, rather than
  # silently copying zero files or copying them to the wrong place.
  local root="$staging"
  if [[ ! -d "$root/madgraph" && ! -d "$root/Template" ]]; then
    local cand
    cand=$(find "$staging" -mindepth 1 -maxdepth 1 -type d | head -1)
    if [[ -n "$cand" && ( -d "$cand/madgraph" || -d "$cand/Template" ) ]]; then
      root="$cand"
    fi
  fi

  # Only files that belong in the MG5 tree may be copied. Two kinds of file
  # at the patch root must never be: older patch tarballs carried the patch
  # notes as CHANGELOG_v*.md, which would overwrite MG5's own changelogs,
  # and this repository's patches/mg5 carries LICENSE and MODIFICATIONS.md,
  # which would overwrite MG5's own LICENSE -- i.e. delete the MadTeam's
  # copyright notice, which their license requires us to retain.
  local -a patch_filter=(-type f ! -name '.*'
                         ! -path './CHANGELOG_v*.md'
                         ! -path './LICENSE'
                         ! -path './MODIFICATIONS.md')
  ( cd "$root" && find . "${patch_filter[@]}" ) | while read -r rel; do
    rel="${rel#./}"
    mkdir -p "$mg5dir/$(dirname "$rel")"
    cp "$root/$rel" "$mg5dir/$rel"
  done
  local nfiles
  nfiles=$(cd "$root" && find . "${patch_filter[@]}" | wc -l)
  log "  Applied $nfiles files."

  grep -q "lepdf1" "$mg5dir/Template/LO/Cards/run_card.dat" \
    || die "run_card.dat does not mention lepdf1 after patching -- patch package looks incomplete."

  download_lepdf_grids "$mg5dir"
  log "  Done. This MG5 install can now generate resolved-lepton-beam LHE files."
}

# ---------------------------------------------------------------------------
# The public LePDF grid data (the actual PDF grids + .info files) is NOT
# part of the LePDF MadGraph patch package -- it's fetched separately from
# the LePDF authors' own public repository, https://github.com/DavidMarzocca/
# LePDF (pinned to release tag v1.2 for reproducibility, rather than a
# floating branch that could change under you later). The numeric catalog
# (lepdf_pdfsets.index, mapping lepdf_id1/2 to a grid filename) is specific
# to this patch and not part of the public release, so it's generated
# directly here rather than fetched from anywhere.
# ---------------------------------------------------------------------------
download_lepdf_grids() {
  local mg5dir="$1"
  local subprocesses_dir="$mg5dir/Template/LO/SubProcesses"
  log "Fetching the public LePDF grid data (v1.2) from github.com/DavidMarzocca/LePDF"

  if [[ -f "$subprocesses_dir/LePDF_mu_6FS_0000.dat" && "$FORCE" -eq 0 ]]; then
    log "  Grid data already present, skipping (use --force to re-fetch)."
  else
    local pkg
    pkg=$(get_pkg "LePDF public grid data (v1.2)" "LePDF-v1.2.tar.gz" \
          "LePDF-v1.2*tar.gz" "LePDF-1.2*tar.gz" "LePDF*v1.2*tar.gz" -- \
          "https://codeload.github.com/DavidMarzocca/LePDF/tar.gz/refs/tags/v1.2" \
          "https://github.com/DavidMarzocca/LePDF/archive/refs/tags/v1.2.tar.gz") \
      || die "Could not obtain the LePDF grid data. Download it yourself from https://github.com/DavidMarzocca/LePDF (release tag v1.2) and place the tarball in $WORKDIR, or place an already-extracted directory containing a 'LePDF' subfolder (with the LePDF_*_0000.dat and .info files) directly in $WORKDIR."

    local staging="$BUILD/lepdf_grids_staging"
    rm -rf "$staging"; mkdir -p "$staging"
    tar xf "$pkg" -C "$staging" 2>/dev/null || true

    local griddir
    griddir=$(find "$staging" -maxdepth 2 -type d -iname "LePDF" | head -1)
    [[ -n "$griddir" ]] || die "Could not find the LePDF/ grid subdirectory inside the downloaded archive -- check its layout, or fetch it manually."

    mkdir -p "$subprocesses_dir"
    cp "$griddir"/LePDF_*_0000.dat "$subprocesses_dir/"
    cp "$griddir"/LePDF_*.info "$subprocesses_dir/"
  fi

  cat > "$subprocesses_dir/lepdf_pdfsets.index" << 'INDEXEOF'
# LePDF grid catalog
# ------------------
# Maps a small integer (run_card: lepdf_id1 / lepdf_id2) to a grid filename.
# Looked up by LEPDF_CATALOG_LOOKUP (lepdf_interface.f) only when the
# corresponding lepdf_fileN run_card entry is left blank.
#
# 6FS = 6-flavor scheme (top included as a dynamical flavor above its
#       threshold); 5FS = 5-flavor scheme (top excluded). Use 6FS unless
#       you have a specific reason to match a 5FS-based comparison.
#
# id   filename                       beam        scheme
1      LePDF_mu_6FS_0000.dat        # mu-         6FS  (default muon choice)
2      LePDF_mub_6FS_0000.dat       # mu+         6FS  (default antimuon choice)
3      LePDF_mu_5FS_0000.dat        # mu-         5FS
4      LePDF_mub_5FS_0000.dat       # mu+         5FS
5      LePDF_e_6FS_0000.dat         # e-          6FS  (default electron choice)
6      LePDF_eb_6FS_0000.dat        # e+          6FS  (default positron choice)
7      LePDF_e_5FS_0000.dat         # e-          5FS
8      LePDF_eb_5FS_0000.dat        # e+          5FS
INDEXEOF

  find "$subprocesses_dir" -iname "LePDF_*_0000.dat" | grep -q . \
    || die "No LePDF_*_0000.dat grid files found after fetching -- something went wrong."
  log "  Done: 8 grids + .info files + catalog placed in $subprocesses_dir."
}


# ---------------------------------------------------------------------------
# Auto-populate the LEPDF: beam-remnant settings for a resolved-lepton run,
# correctly timed: patches madgraph/interface/madevent_interface.py's
# do_pythia8(), right where it builds the in-memory PY8_Card object that
# gets written to THIS run's .cmd file. This fires fresh on every single
# shower invocation, reading self.run_card -- the same, already-parsed
# object MG5 itself uses for the actual survey/generation step -- so it
# always reflects the truly final run_card.dat state no matter when or how
# the user last edited it (including via the interactive card-editing
# prompt that comes up *after* selecting shower=Pythia8, which an earlier,
# now-removed version of this patch -- hooked into common_run_interface.py's
# keep_cards(), a one-shot, file-creation-time-only call -- could miss).
#
# Handles every beam combination independently and correctly, since beam A
# and beam B are each resolved (or not) from their own run_card entries:
#   - both beams resolved, opposite charge (each side its own catalog/file
#     lookup, e.g. mu- and mu+)
#   - both beams resolved, same charge (each side its own lookup; they
#     simply happen to resolve to the same grid file)
#   - only one beam resolved, the other an ordinary hadron beam (the
#     untouched beam is never given a LEPDF:resolvedBeamX = on, so
#     Pythia8's normal hadron-PDF handling applies to it unmodified)
#   - neither beam resolved (does nothing at all -- zero side effects for
#     an ordinary run)
# Never writes to any file on disk -- purely an in-memory addition to the
# PY8_Card object that was about to be written to the per-run .cmd file
# anyway, so it can never leave a stale or duplicated LEPDF: block behind.
# ---------------------------------------------------------------------------
apply_lepdf_pythia8_card_patch() {
  local mg5dir="$1"
  local target="$mg5dir/madgraph/interface/madevent_interface.py"
  log "Patching madevent_interface.py to auto-populate the Pythia8 shower card for resolved-lepton runs"
  [[ -f "$target" ]] || { log "  $target not found, skipping."; return; }

  python3 - "$target" << 'PYEOF'
import sys
path = sys.argv[1]
with open(path, 'rb') as f:
    content = f.read()

MARKER = b'LEPDF/MG5 PYTHIA8 LIVE-CARD PATCH'
if MARKER in content:
    print("  Already applied, skipping (idempotent).")
    sys.exit(0)

NL = b'\r\n' if b'\r\n' in content else b'\n'
def L(s):
    return s.encode() + NL

anchor = (
    b"        PY8_Card.read(pjoin(self.me_dir, 'Cards', 'pythia8_card.dat')," + NL +
    b"                                                                  setter='user')" + NL
)
if content.count(anchor) != 1:
    print("  ERROR: could not find a unique PY8_Card.read() anchor in do_pythia8() -- "
          "madevent_interface.py has an unexpected shape, skipping.", file=sys.stderr)
    sys.exit(1)

hook = b"".join([
    L(''),
    L('        # ------------------------------------------------------------------'),
    L('        # LEPDF/MG5 PYTHIA8 LIVE-CARD PATCH: add the LEPDF: beam-remnant'),
    L('        # settings to the in-memory PY8_Card for this run, from the final'),
    L('        # run_card. The grid is resolved as LEPDF_RESOLVE_AND_LOAD does in'),
    L('        # lepdf_interface.f (lepdf_fileN > lepdf_idN > sign of lppN) and is'),
    L('        # passed to Pythia8 as an absolute path. A grid that cannot be found'),
    L('        # stops the shower step instead of letting Pythia8 fall back to the'),
    L('        # Weizsacker-Williams photon. Does nothing for a non-LePDF run.'),
    L('        def _lepdf_resolve_grid(beam):'),
    L('            subproc = pjoin(self.me_dir, "SubProcesses")'),
    L('            file_val = self.run_card["lepdf_file%d" % beam].strip()'),
    L('            id_val = self.run_card["lepdf_id%d" % beam]'),
    L('            lpp_val = self.run_card["lpp%d" % beam]'),
    L('            if file_val:'),
    L('                name = file_val'),
    L('                for cand in (file_val, pjoin(subproc, file_val)):'),
    L('                    if os.path.isabs(cand) and os.path.exists(cand):'),
    L('                        return cand'),
    L('            elif id_val:'),
    L('                name = None'),
    L('                catalog_path = pjoin(subproc, "lepdf_pdfsets.index")'),
    L('                if os.path.exists(catalog_path):'),
    L('                    with open(catalog_path) as _f:'),
    L('                        for _line in _f:'),
    L('                            _parts = _line.split("#", 1)[0].split()'),
    L('                            if len(_parts) >= 2 and _parts[0] == str(id_val):'),
    L('                                name = _parts[1]'),
    L('                                break'),
    L('                if name is None:'),
    L('                    raise self.InvalidCmd("LePDF: lepdf_id%d = %s is not in %s."'),
    L('                                          % (beam, id_val, catalog_path))'),
    L('            else:'),
    L('                species = "e" if abs(lpp_val) == 3 else "mu"'),
    L('                name = "LePDF_%s%s_6FS_0000.dat" % (species, "" if lpp_val > 0 else "b")'),
    L('            path = pjoin(subproc, name)'),
    L('            if not os.path.exists(path):'),
    L('                raise self.InvalidCmd("LePDF: grid file %s for beam %d not found "'),
    L('                                      "(looked in %s)." % (name, beam, subproc))'),
    L('            return os.path.realpath(path)'),
    L(''),
    L('        if self.run_card["lepdf1"] or self.run_card["lepdf2"]:'),
    L('            for _beam, _tag in ((1, "A"), (2, "B")):'),
    L('                if self.run_card["lepdf%d" % _beam]:'),
    L('                    PY8_Card["LEPDF:resolvedBeam%s" % _tag] = "on"'),
    L('                    PY8_Card["LEPDF:photonGrid%s" % _tag] = _lepdf_resolve_grid(_beam)'),
    L('            PY8_Card["PartonLevel:MPI"] = "off"'),
    L('            PY8_Card["PartonLevel:ISR"] = "off"'),
    L('            PY8_Card["Check:beams"] = "off"'),
    L('            logger.info("Detected a resolved-lepton-beam run_card "'),
    L('                        "(lepdf1/lepdf2); added the matching LEPDF: "'),
    L('                        "settings for this run.", "$MG:BOLD")'),
    L('        # ------------------------------------------------------------------'),
    L(''),
])

content = content.replace(anchor, anchor + hook, 1)
with open(path, 'wb') as f:
    f.write(content)
print("  Applied.")
PYEOF

  log "Patching madevent_interface.py to refuse grouped output on LePDF runs"
  python3 - "$target" << 'PYEOF'
import sys
path = sys.argv[1]
with open(path, 'rb') as f:
    content = f.read()

MARKER = b'LEPDF/MG5 GROUPING CHECK'
if MARKER in content:
    print("  Already applied, skipping (idempotent).")
    sys.exit(0)

NL = b'\r\n' if b'\r\n' in content else b'\n'
def L(s):
    return s.encode() + NL

anchor = (
    b"        self.configure_directory()" + NL +
    b"        # Save original random number" + NL
)
if content.count(anchor) != 1:
    print("  ERROR: could not find a unique configure_directory() anchor in do_survey() -- "
          "madevent_interface.py has an unexpected shape, skipping.", file=sys.stderr)
    sys.exit(1)

check = b"".join([
    L('        # LEPDF/MG5 GROUPING CHECK: the LePDF fold uses the PDG codes and'),
    L('        # beam indices of one process per subprocess group, so grouped'),
    L('        # output gives wrong rates when processes share a matrix element'),
    L('        # or are mirrored. Refuse it instead of running silently wrong.'),
    L("        if (self.run_card['lepdf1'] or self.run_card['lepdf2']) and \\"),
    L("                self.get_characteristics()['grouped_matrix']:"),
    L('            raise self.InvalidCmd("LePDF (lepdf1/lepdf2) needs ungrouped output: "'),
    L('                "regenerate the process with \'set group_subprocesses False\' "'),
    L('                "before \'generate\'.")'),
])

content = content.replace(anchor, anchor.split(NL)[0] + NL + check +
                          b"        # Save original random number" + NL, 1)
with open(path, 'wb') as f:
    f.write(content)
print("  Applied.")
PYEOF
}

# ---------------------------------------------------------------------------
# 3. zlib shim (point Pythia8's --with-gzip at the system zlib).
# ---------------------------------------------------------------------------
setup_zlib_shim() {
  local prefix="$1"
  local shim="$prefix/zlib_shim"
  mkdir -p "$shim/include" "$shim/lib"
  cp /usr/include/zlib.h /usr/include/zconf.h "$shim/include/"
  local libz
  libz=$(ldconfig -p 2>/dev/null | grep -m1 'libz\.so' | awk '{print $NF}') \
    || libz=$(find /usr/lib -iname 'libz.so*' | head -1)
  [[ -n "$libz" ]] || die "Could not locate a system libz.so; install zlib1g-dev."
  local libdir; libdir="$(dirname "$libz")"
  cp -a "$libdir"/libz.so* "$shim/lib/" 2>/dev/null || true
  echo "$shim"
}

# ---------------------------------------------------------------------------
# 4. HepMC3 -- built directly via its own cmake, independent of any MG5
#    install (unlike earlier versions of this script, which relied on
#    MG5's bundled OfflineHEPToolsInstaller.tar.gz for this step).
# ---------------------------------------------------------------------------
build_hepmc3() {
  local prefix="$1"
  log "Building HepMC3"
  if [[ -f "$prefix/hepmc3/lib/libHepMC3.so" && "$FORCE" -eq 0 ]]; then
    log "  Already built, skipping."
    return
  fi
  local pkg
  pkg=$(get_pkg "HepMC3 source tarball" "HepMC3-3.3.1.tar.gz" \
        "*hepmc3*3*3*1*tar.gz" "*HepMC3-3.3.1*tar.gz" -- \
        "https://gitlab.cern.ch/hepmc/HepMC3/-/archive/3.3.1/HepMC3-3.3.1.tar.gz") \
    || die "Could not obtain HepMC3 source. Place HepMC3-3.3.1.tar.gz in $WORKDIR and re-run."

  local src="$BUILD/hepmc3_src"
  rm -rf "$src"; mkdir -p "$src"
  tar xf "$pkg" -C "$src" 2>/dev/null || true
  local topdir; topdir=$(find "$src" -maxdepth 1 -mindepth 1 -type d | head -1)
  [[ -n "$topdir" ]] || die "HepMC3 extraction did not produce a source directory."

  mkdir -p "$prefix/hepmc3"
  ( cd "$topdir" && \
    cmake -DHEPMC3_ENABLE_ROOTIO=OFF -DHEPMC3_ENABLE_PYTHON=OFF \
          -DCMAKE_INSTALL_PREFIX="$prefix/hepmc3" ./ && \
    make -j"$JOBS" install )
  [[ -d "$prefix/hepmc3/lib" ]] || ln -s lib64 "$prefix/hepmc3/lib" 2>/dev/null || true
  [[ -f "$prefix/hepmc3/lib/libHepMC3.so" ]] || die "HepMC3 build did not produce libHepMC3.so."
}

# ---------------------------------------------------------------------------
# 5. HepMC2 (autotools build against the system zlib; needs autoreconf
#    since the public release tarballs don't ship a pre-generated configure).
#    Its WeightContainer.cc/.h override normally comes from MG5's own
#    HEPToolsInstallers bundle; we carry a copy so this stays MG5-independent.
# ---------------------------------------------------------------------------
build_hepmc2() {
  local prefix="$1"
  log "Building HepMC2"
  if [[ -f "$prefix/hepmc2/lib/libHepMC.a" && "$FORCE" -eq 0 ]]; then
    log "  Already built, skipping."
    return
  fi
  local pkg
  pkg=$(get_pkg "HepMC2 source tarball" "hepmc2.06.09.tar.gz" \
        "*hepmc*2*06*09*tar.gz" "*hepmc2.06.09*tgz" -- \
        "https://hepmc.web.cern.ch/hepmc/releases/hepmc2.06.09.tgz" \
        "https://gitlab.cern.ch/hepmc/HepMC/-/archive/HEPMC_02_06_09/HepMC-HEPMC_02_06_09.tar.gz") \
    || die "Could not obtain HepMC2 source. Place hepmc2.06.09.tar.gz in $WORKDIR and re-run."

  local src="$BUILD/hepmc2_src"
  rm -rf "$src"; mkdir -p "$src"
  tar xf "$pkg" -C "$src" 2>/dev/null || true
  local topdir; topdir=$(find "$src" -maxdepth 1 -mindepth 1 -type d | head -1)
  if [[ "$(basename "$topdir")" != "hepmc2.06.09" ]]; then
    mv "$topdir" "$src/hepmc2.06.09"
  fi
  src="$src/hepmc2.06.09"

  # The two files below patch HepMC2's named-weight handling to match what
  # Pythia8/MG5 expect. Carried inline so this build doesn't depend on
  # MG5's HEPToolsInstallers bundle being available.
  local wc_dir; wc_dir=$(find_pkg_optional "WeightContainer.cc" 2>/dev/null || true)
  if [[ -z "$wc_dir" ]]; then
    # Not found as a loose file -- try pulling it from an MG5 install if
    # one happens to be around (harmless if not; HepMC2 builds fine
    # without this override too, just without named-weight support).
    local guess
    for guess in "$MG5DIR" "$WORKDIR"/MG5_aMC*; do
      [[ -f "$guess/HEPTools/HEPToolsInstallers/WeightContainer.cc" ]] || continue
      cp "$guess/HEPTools/HEPToolsInstallers/WeightContainer.cc" "$src/src/WeightContainer.cc"
      cp "$guess/HEPTools/HEPToolsInstallers/WeightContainer.h"  "$src/HepMC/WeightContainer.h"
      break
    done
  fi

  ( cd "$src" && autoreconf -i >/dev/null 2>&1 )
  mkdir -p "$prefix/hepmc2"
  ( cd "$src" && \
    ./configure --prefix="$prefix/hepmc2" --with-momentum=GEV --with-length=MM && \
    make -j"$JOBS" && make install )
  [[ -d "$prefix/hepmc2/lib" ]] || ln -s lib64 "$prefix/hepmc2/lib" 2>/dev/null || true
  [[ -f "$prefix/hepmc2/lib/libHepMC.a" ]] || die "HepMC2 build did not produce libHepMC.a."
}

# ---------------------------------------------------------------------------
# 6. LePDF Pythia8.317 beam-remnant patch.
# ---------------------------------------------------------------------------
apply_pythia_lepdf_patch() {
  local pysrc="$1"
  log "Applying the LePDF Pythia8.317 beam-remnant patch"
  local pkg staging root
  staging="$BUILD/pythia_lepdf_patch_staging"
  rm -rf "$staging"; mkdir -p "$staging"
  if [[ -f "$SCRIPT_DIR/patches/pythia8317/src/BeamRemnants.cc" ]]; then
    log "  Using the patch tree shipped with this repository: $SCRIPT_DIR/patches/pythia8317"
    cp -a "$SCRIPT_DIR/patches/pythia8317/." "$staging/"
  else
    pkg=$(find_pkg_optional "*lepdf*pythia*8317*patch*tar.gz" "*lepdf*pythia*patch*bugfixed*tar.gz") \
      || die "Could not find the LePDF Pythia8.317 patch: neither $SCRIPT_DIR/patches/pythia8317 nor a *lepdf*pythia*8317*patch*.tar.gz in $WORKDIR."
    tar xf "$pkg" -C "$staging" 2>/dev/null || true
  fi
  root=$(find "$staging" -iname "BeamRemnants.cc" -path "*/src/*" -exec dirname {} \; | head -1)
  [[ -n "$root" ]] || die "Could not locate src/BeamRemnants.cc under the extracted patch package."
  root="$(dirname "$root")"

  for rel in src/BeamRemnants.cc src/BeamSetup.cc src/BeamParticle.cc \
             share/Pythia8/xmldoc/BeamRemnants.xml \
             include/Pythia8/BeamRemnants.h include/Pythia8/BeamParticle.h; do
    [[ -f "$root/$rel" ]] || die "LePDF Pythia patch is missing $rel -- package looks incomplete."
    cp "$root/$rel" "$pysrc/$rel"
  done
  grep -q "LEPDF:resolvedBeamA" "$pysrc/share/Pythia8/xmldoc/BeamRemnants.xml" \
    || die "BeamRemnants.xml does not define LEPDF:resolvedBeamA after patching."
  log "  Applied all 6 files."
}

# ---------------------------------------------------------------------------
# 7. Pythia 8.317, patched, linked against both HepMC2 and HepMC3.
# ---------------------------------------------------------------------------
build_pythia8() {
  local prefix="$1" zlibshim="$2"
  log "Building Pythia 8.317 (HepMC2 + HepMC3 + LePDF beam-remnant patch)"
  if [[ -f "$prefix/pythia8/lib/libpythia8.so" && "$FORCE" -eq 0 ]]; then
    log "  Already built, skipping (delete $prefix/pythia8 and re-run with --force to rebuild)."
    return
  fi

  local pkg
  pkg=$(find_pkg_optional "pythia*8317*tgz" "pythia*8317*tar.gz" "pythia*8317*zip") || pkg=""
  if [[ -z "$pkg" ]]; then
    log "Pythia 8.317 source package not found locally, downloading it"
    pkg=$(download_file "Pythia 8.317 source package" "$WORKDIR/pythia8317.tgz" \
          "https://pythia.org/download/pythia83/pythia8317.tgz" \
          "https://particle.thep.lu.se/releases/pythia8317.tgz" \
          "https://gitlab.com/Pythia8/releases/-/archive/pythia8317/releases-pythia8317.tar.gz") \
      || pkg=""
  fi
  local pysrc="$BUILD/pythia8317"
  rm -rf "$pysrc"

  if [[ -n "$pkg" ]]; then
    case "$pkg" in
      *zip) ( cd "$BUILD" && unzip -q "$pkg" ) ;;
      *)    tar xf "$pkg" -C "$BUILD" 2>/dev/null || true ;;
    esac
    if [[ ! -d "$pysrc" ]]; then
      local d cand=""
      for d in "$BUILD"/*/; do
        d="${d%/}"
        [[ -f "$d/configure" && -f "$d/src/BeamRemnants.cc" ]] || continue
        cand="$d"; break
      done
      [[ -n "$cand" ]] && mv "$cand" "$pysrc"
    fi
  fi
  if [[ ! -d "$pysrc" ]]; then
    local srcdir
    srcdir=$(find "$WORKDIR" -maxdepth 1 -mindepth 1 -type d -iname "*pythia*8317*" 2>/dev/null | head -1)
    if [[ -n "$srcdir" && -f "$srcdir/configure" && -f "$srcdir/src/BeamRemnants.cc" ]]; then
      log "  Using the already-extracted Pythia8.317 source directory $srcdir."
      cp -a "$srcdir" "$pysrc"
    fi
  fi
  [[ -d "$pysrc" ]] || die "Could not obtain the Pythia 8.317 source. Place pythia8317.tgz -- or a directory from 'git clone --branch pythia8317 https://gitlab.com/Pythia8/releases.git' -- directly in $WORKDIR and re-run."

  check_pythia8_version "$pysrc"
  apply_pythia_lepdf_patch "$pysrc"

  mkdir -p "$prefix/pythia8"
  ( cd "$pysrc" && \
    ./configure --prefix="$prefix/pythia8/" \
      --with-hepmc2="$prefix/hepmc2" --with-hepmc2-include="$prefix/hepmc2/include" \
      --with-hepmc3="$prefix/hepmc3" --with-hepmc3-include="$prefix/hepmc3/include" \
      --with-gzip="$zlibshim" \
      --cxx-common='-ldl -fPIC -lstdc++ -std=c++11 -O2 -pthread' && \
    make -j"$JOBS" && make install )

  ( cd "$prefix/pythia8/share/Pythia8/examples" && make main164 >/dev/null )
  local cfg="$prefix/pythia8/bin/pythia8-config"
  sed -i 's/OUT+=" -ld"/OUT+=" -ldl"/' "$cfg" 2>/dev/null || true
  chmod ug+x "$cfg"
  cp "$pysrc/Makefile.inc" "$prefix/pythia8/"

  [[ -f "$prefix/pythia8/lib/libpythia8.so" ]] || die "Pythia8 build did not produce libpythia8.so."
}

# ---------------------------------------------------------------------------
# 8. MG5aMC_PY8_interface, with the numberOfEvents and PYTHIA8DATA autofixes.
#    Only used by option 3 (needs a real MG5 install to pair with).
# ---------------------------------------------------------------------------
autofix_interface_source() {
  python3 - "$1" << 'PYEOF'
import sys
path = sys.argv[1]
with open(path, 'rb') as f:
    content = f.read()

MARKER1 = b'LEPDF/MG5 AUTOFIX PATCH'
MARKER2 = b'LEPDF/MG5 PYTHIA8DATA AUTOFIX'
have1 = MARKER1 in content
have2 = MARKER2 in content
if have1 and have2:
    print("  Both autofixes already present, skipping (idempotent).")
    sys.exit(0)

CRLF = b'\r\n' if b'\r\n' in content else b'\n'

def L(s):
    return s.encode() + CRLF

if not have1:
    anchor1 = b'  Pythia pythia;' + CRLF
    if content.count(anchor1) != 1:
        print("  ERROR: could not find a unique 'Pythia pythia;' anchor -- "
              "interface source has an unexpected shape, skipping the "
              "numberOfEvents autofix.", file=sys.stderr)
        sys.exit(1)

    preprocess_block = b"".join([
        L('  // ------------------------------------------------------------------'),
        L('  // LEPDF/MG5 AUTOFIX PATCH: work around a Pythia8 settings-validation'),
        L('  // change. MG5 always writes "Main:numberOfEvents = -1" as a sentinel'),
        L('  // meaning "use every event in the input LHE file". Older Pythia8'),
        L('  // tolerated this; Pythia 8.317 declares Main:numberOfEvents with'),
        L('  // min=0 in MainProgramSettings.xml, and Pythia::init() now hard-'),
        L('  // aborts the moment ANY out-of-range setting is read anywhere in the'),
        L("  // file -- and this interface never checked init()'s return value, so"),
        L('  // it silently continued with a bogus event count instead of the'),
        L('  // intended LHEF auto-count. Fix: strip any out-of-range'),
        L('  // Main:numberOfEvents line from the .cmd file BEFORE Pythia8 ever'),
        L('  // parses it, remembering locally that an auto-count was requested,'),
        L('  // and force nEvent to -1 by hand at both points below where it is'),
        L('  // read back out. This reproduces the original "-1 means count the'),
        L("  // LHEF\" behaviour exactly, without ever handing Pythia8's Settings"),
        L('  // database an invalid value.'),
        L('  string cmdFileName = argv[1];'),
        L('  bool forceAutoNumEvents = false;'),
        L('  {'),
        L('    ifstream cmdIn(argv[1]);'),
        L('    if (cmdIn.good()) {'),
        L('      ostringstream buffer;'),
        L('      string line;'),
        L('      while (getline(cmdIn, line)) {'),
        L('        size_t start = line.find_first_not_of(" \\t\\r\\n");'),
        L("        if (start != string::npos && line[start] != '!') {"),
        L('          string lower = line;'),
        L('          for (size_t i = 0; i < lower.size(); ++i)'),
        L('            lower[i] = tolower(lower[i]);'),
        L('          size_t keyPos = lower.find("main:numberofevents");'),
        L("          size_t eqPos  = lower.find('=');"),
        L('          if (keyPos != string::npos && eqPos != string::npos'),
        L('              && keyPos < eqPos) {'),
        L('            istringstream valStream(line.substr(eqPos + 1));'),
        L('            long val = 0;'),
        L('            if ((valStream >> val) && val < 1) {'),
        L('              forceAutoNumEvents = true;'),
        L('              buffer << "! [auto-patched, was: " << line << "]" << "\\n";'),
        L('              continue;'),
        L('            }'),
        L('          }'),
        L('        }'),
        L('        buffer << line << "\\n";'),
        L('      }'),
        L('      cmdIn.close();'),
        L('      cmdFileName = string(argv[1]) + ".autofix";'),
        L('      ofstream cmdOut(cmdFileName.c_str());'),
        L('      cmdOut << buffer.str();'),
        L('      cmdOut.close();'),
        L('    }'),
        L('  }'),
        L('  if (forceAutoNumEvents)'),
        L('    cout << "MG5aMC_PY8_interface: Main:numberOfEvents was auto (-1);"'),
        L('         << " counting events in the input LHEF directly instead of"'),
        L("         << \" relying on Pythia8's own settings validation for this\""),
        L('         << " sentinel value." << endl;'),
        L('  // ------------------------------------------------------------------'),
        CRLF,
    ])
    content = content.replace(anchor1, preprocess_block + anchor1, 1)
    content = content.replace(b'pythia.readFile(argv[1],0);', b'pythia.readFile(cmdFileName,0);')
    content = content.replace(b'pythia.readFile(argv[1], iRun);', b'pythia.readFile(cmdFileName, iRun);')
    content = content.replace(
        b'int nEvent = pythia.settings.mode("Main:numberOfEvents");',
        b'int nEvent = forceAutoNumEvents ? -1 : pythia.settings.mode("Main:numberOfEvents");'
    )
    old_init = b'    // Initialise.' + CRLF + b'    pythia.init();' + CRLF
    new_init = b"".join([
        L('    // Initialise.'),
        L('    if (!pythia.init()) {'),
        L('      cerr << "MG5aMC_PY8_interface: Pythia8 initialization failed"'),
        L('           << " (see the PYTHIA Abort message above for the specific"'),
        L('           << " setting). Program stopped." << endl;'),
        L('      return 1;'),
        L('    }'),
    ])
    if content.count(old_init) > 0:
        content = content.replace(old_init, new_init)
    anchor_inc = b'#include "Pythia8/Pythia.h"' + CRLF
    if content.count(anchor_inc) == 1 and b'#include <fstream>' not in content:
        content = content.replace(
            anchor_inc,
            anchor_inc + L('#include <fstream>') + L('#include <sstream>') + L('#include <cctype>')
        )
    print("  numberOfEvents autofix applied.")

if not have2:
    anchor_main = b'int main( int argc, char* argv[] ){' + CRLF
    if content.count(anchor_main) != 1:
        print("  ERROR: could not find a unique 'int main(...)' anchor -- "
              "interface source has an unexpected shape, skipping the "
              "PYTHIA8DATA autofix.", file=sys.stderr)
        sys.exit(1)
    env_block = b"".join([
        L('  // ------------------------------------------------------------------'),
        L('  // LEPDF/MG5 PYTHIA8DATA AUTOFIX: Pythia8 gives the PYTHIA8DATA'),
        L('  // environment variable precedence over the xmldoc path this binary'),
        L('  // was actually compiled and linked against (see Pythia::Pythia() in'),
        L('  // Pythia.cc: "Environment variable takes precedence, then'),
        L('  // constructor input, and finally the pre-processor constant'),
        L('  // XMLDIR"). If the calling shell has PYTHIA8DATA set -- e.g. from a'),
        L('  // conda/pip environment with its own separate Pythia8 install --'),
        L("  // Pythia8 silently loads THAT xmldoc instead of this interface's own"),
        L('  // patched one, so none of the LEPDF: settings exist, checkVersion()'),
        L('  // aborts on the version mismatch, and the run silently proceeds with'),
        L('  // an empty/default configuration (0 events, 0 cross section) rather'),
        L('  // than failing loudly. Unset it before constructing Pythia so this'),
        L("  // interface always uses its own compiled-in XMLDIR, regardless of"),
        L('  // whatever environment it happens to be launched from.'),
        L('  unsetenv("PYTHIA8DATA");'),
        L('  // ------------------------------------------------------------------'),
        CRLF,
    ])
    content = content.replace(anchor_main, anchor_main + env_block, 1)
    anchor_inc2 = b'#include "Pythia8/Pythia.h"' + CRLF
    if content.count(anchor_inc2) == 1 and b'#include <cstdlib>' not in content:
        content = content.replace(anchor_inc2, anchor_inc2 + L('#include <cstdlib>'))
    print("  PYTHIA8DATA autofix applied.")

with open(path, 'wb') as f:
    f.write(content)
PYEOF
}

build_interface() {
  local mg5dir="$1" prefix="$2"
  log "Building MG5aMC_PY8_interface (with the numberOfEvents/PYTHIA8DATA autofixes)"
  local pkg dest
  pkg=$(get_pkg "MG5aMC_PY8_interface package" "MG5aMC_PY8_interface_V1.3.tar.gz" \
        "*MG5aMC_PY8_interface*tar.gz" -- \
        "https://madgraph.mi.infn.it/Downloads/MG5aMC_PY8_interface/MG5aMC_PY8_interface_V1.3.tar.gz") \
    || die "Could not obtain the MG5aMC_PY8_interface package. Place it in $WORKDIR and re-run."
  dest="$prefix/MG5aMC_PY8_interface"
  mkdir -p "$dest"
  tar xf "$pkg" -C "$dest" 2>/dev/null || true

  autofix_interface_source "$dest/MG5aMC_PY8_interface.cc"

  ( cd "$dest" && python3 compile.py "$prefix/pythia8" "$mg5dir" )
  [[ -x "$dest/MG5aMC_PY8_interface" ]] || die "Interface build did not produce an executable."
}

# ---------------------------------------------------------------------------
# 9. Fix stock MG5 v3.5.16's own pythia8_path default-resolution bug (see
#    the long comment inline) so `launch ... shower=Pythia8` shows Pythia8
#    as available instead of "Not Avail." Option 3 only.
# ---------------------------------------------------------------------------
configure_mg5_paths() {
  local mg5dir="$1" prefix="$2"
  log "Pointing MG5's global config at the installed Pythia8/interface"
  local cfg="$mg5dir/input/mg5_configuration.txt"
  [[ -f "$cfg" ]] || { log "  $cfg not found, skipping."; return; }
  python3 - "$cfg" "$prefix/pythia8" "$prefix/MG5aMC_PY8_interface" << 'PYEOF'
import re, sys
cfg, py8, iface = sys.argv[1], sys.argv[2], sys.argv[3]
with open(cfg) as f:
    text = f.read()
def set_or_add(text, key, value):
    pattern = re.compile(r'^#?\s*' + re.escape(key) + r'\s*=.*$', re.MULTILINE)
    line = f'{key} = {value}'
    if pattern.search(text):
        return pattern.sub(line, text, count=1)
    return text.rstrip('\n') + '\n' + line + '\n'
text = set_or_add(text, 'pythia8_path', py8)
text = set_or_add(text, 'mg5amc_py8_interface_path', iface)
with open(cfg, 'w') as f:
    f.write(text)
print(f"  Set pythia8_path = {py8}")
print(f"  Set mg5amc_py8_interface_path = {iface}")
PYEOF
}

finalize_symlinks() {
  local prefix="$1"
  log "Finalizing symlinks under $prefix/{bin,include,lib}"
  mkdir -p "$prefix/bin" "$prefix/include" "$prefix/lib"
  for tool in hepmc2 hepmc3 pythia8; do
    for kind in bin include lib; do
      [[ -d "$prefix/$tool/$kind" ]] || continue
      for f in "$prefix/$tool/$kind"/*; do
        [[ -e "$f" ]] || continue
        ln -sf "$(realpath --relative-to="$prefix/$kind" "$f")" \
               "$prefix/$kind/$(basename "$f")"
      done
    done
  done
  if [[ -x "$prefix/MG5aMC_PY8_interface/MG5aMC_PY8_interface" ]]; then
    ln -sf "$(realpath --relative-to="$prefix/bin" "$prefix/MG5aMC_PY8_interface/MG5aMC_PY8_interface")" \
           "$prefix/bin/MG5aMC_PY8_interface"
  fi
}

# ---------------------------------------------------------------------------
# 10. Interactive menu
# ---------------------------------------------------------------------------
ask() {
  local prompt="$1" default="${2:-}" ans
  if [[ -n "$default" ]]; then
    read -r -p "$prompt [$default]: " ans
    echo "${ans:-$default}"
  else
    read -r -p "$prompt: " ans
    echo "$ans"
  fi
}

show_menu() {
  cat >&2 << EOF

Which would you like to install?

  1) LePDF MadGraph patch only
     -- Patch an existing MG5_aMC install to generate resolved-lepton-beam
        LHE files. No compiler needed. Shower them with Pythia8 separately.
  2) Full stack: MadGraph + Pythia8, wired together
     -- Everything: LePDF MG5 patch, a from-source build of patched
        Pythia8.317 (+ HepMC2/HepMC3), and the interface, so a single
        'launch ... shower=Pythia8' run produces a showered HepMC event
        file with no manual steps.
EOF
}

# ---------------------------------------------------------------------------
# Pre-flight: show exactly what's needed for the chosen option -- which
# packages are auto-downloadable (and from where) and which ship with this
# repository -- then ask whether you want to
# fetch the auto-downloadable ones yourself or have the installer do it.
# Runs before anything is downloaded.
# ---------------------------------------------------------------------------
show_package_list() {
  local option="$1"
  cat >&2 << EOF

The following packages are needed for option $option:

  * LePDF MadGraph patch
      shipped with this repository: $SCRIPT_DIR/patches/mg5

  * LePDF public grid data (release v1.2) -- auto-downloadable
      https://github.com/DavidMarzocca/LePDF (tag v1.2)
EOF
  if [[ "$option" == "2" ]]; then
    cat >&2 << EOF

  * LePDF Pythia8.317 beam-remnant patch
      shipped with this repository: $SCRIPT_DIR/patches/pythia8317

  * HepMC3 3.3.1 source -- auto-downloadable
      https://gitlab.cern.ch/hepmc/HepMC3/-/archive/3.3.1/HepMC3-3.3.1.tar.gz

  * HepMC2 2.06.09 source -- auto-downloadable
      https://hepmc.web.cern.ch/hepmc/releases/hepmc2.06.09.tgz
      (fallback: https://gitlab.cern.ch/hepmc/HepMC/-/archive/HEPMC_02_06_09/HepMC-HEPMC_02_06_09.tar.gz)

  * Pythia 8.317 source -- auto-downloadable
      https://pythia.org/download/pythia83/pythia8317.tgz
      (fallback: https://particle.thep.lu.se/releases/pythia8317.tgz)
      (fallback: https://gitlab.com/Pythia8/releases, tag pythia8317)

  * MG5aMC_PY8_interface v1.3 -- auto-downloadable
      https://madgraph.mi.infn.it/Downloads/MG5aMC_PY8_interface/MG5aMC_PY8_interface_V1.3.tar.gz
EOF
  fi
  cat >&2 << EOF

This installer applies modified copies of MG5_aMC and (option 2) Pythia 8
files to the official releases. The modified Pythia files are GPL
v2-or-later; the modified MG5_aMC files keep the MadGraph5_aMC@NLO license;
the installer and examples are MIT. See $SCRIPT_DIR/LICENSE,
$SCRIPT_DIR/licenses/ and patches/*/MODIFICATIONS.md. Neither patch is
endorsed by the MG5_aMC or Pythia developers.
EOF
  echo "" >&2
}

ask_fetch_mode() {
  local option="$1"
  show_package_list "$option"
  if [[ -n "$FETCH_MODE" ]]; then
    log "Fetch mode: $FETCH_MODE (from --fetch)"
    return
  fi
  while true; do
    local ans
    ans=$(ask "Download the auto-downloadable packages yourself and place them in $WORKDIR, or let this installer download them for you now? [self/auto]" "auto")
    case "$ans" in
      self|s|Self) FETCH_MODE="self"; break ;;
      auto|a|Auto) FETCH_MODE="auto"; break ;;
      *) echo "Please answer 'self' or 'auto'." >&2 ;;
    esac
  done
  if [[ "$FETCH_MODE" == "self" ]]; then
    log "OK. Fetch the auto-downloadable packages above yourself and place them in $WORKDIR, then re-run this script."
    exit 0
  fi
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  check_dependencies

  if [[ -z "$OPTION" ]]; then
    show_menu
    while true; do
      OPTION=$(ask "Enter 1 or 2")
      [[ "$OPTION" =~ ^[12]$ ]] && break
      echo "Please enter 1 or 2." >&2
    done
  fi

  if [[ "$OPTION" == "2" && "$OPTION2_OK" -eq 0 ]]; then
    die "Option 2 needs the missing build dependencies listed above. Install them and re-run."
  fi

  ask_fetch_mode "$OPTION"

  case "$OPTION" in
    1)
      [[ -n "$MG5DIR" ]] || MG5DIR=$(ask "Path to your existing MG5_aMC install")
      MG5DIR="$(cd "$MG5DIR" 2>/dev/null && pwd)" || die "No such directory: $MG5DIR"
      [[ -d "$MG5DIR/Template" ]] \
        || die "$MG5DIR does not look like an MG5_aMC install (no Template/ subdirectory)."
      check_mg5_version "$MG5DIR"

      apply_mg5_lepdf_patch "$MG5DIR"
      apply_lepdf_pythia8_card_patch "$MG5DIR"
      log "Done. $MG5DIR can now generate resolved-lepton-beam LHE files (set lepdf1/lepdf2 etc. in run_card.dat)."
      ;;

    2)
      [[ -n "$MG5DIR" ]] || MG5DIR=$(ask "Path to your existing MG5_aMC install")
      MG5DIR="$(cd "$MG5DIR" 2>/dev/null && pwd)" || die "No such directory: $MG5DIR"
      [[ -d "$MG5DIR/Template" ]] \
        || die "$MG5DIR does not look like an MG5_aMC install (no Template/ subdirectory)."
      check_mg5_version "$MG5DIR"

      apply_mg5_lepdf_patch "$MG5DIR"
      apply_lepdf_pythia8_card_patch "$MG5DIR"

      local prefix="$MG5DIR/HEPTools"
      mkdir -p "$prefix"
      local zlibshim; zlibshim=$(setup_zlib_shim "$prefix")
      build_hepmc3 "$prefix"
      build_hepmc2 "$prefix"
      build_pythia8 "$prefix" "$zlibshim"
      build_interface "$MG5DIR" "$prefix"
      finalize_symlinks "$prefix"
      configure_mg5_paths "$MG5DIR" "$prefix"

      log "Done."
      cat << EOF

  MG5_aMC (LePDF-patched):          $MG5DIR
  Pythia 8.317 (LePDF-patched):     $prefix/pythia8
  MG5aMC_PY8_interface (autofixed): $prefix/MG5aMC_PY8_interface

  Ready to use:
    cd $MG5DIR && ./bin/mg5_aMC
    MG5_aMC> generate mu- mu+ > mu- mu+
    MG5_aMC> output my_proc --hel_recycling=False
    MG5_aMC> launch my_proc
    (edit Cards/run_card.dat: lepdf1/lepdf2, lpp1/lpp2, pdlabel)
    shower=Pythia8
    0

  No pythia8_card.dat or .cmd-file editing needed -- both the LEPDF: beam-
  remnant settings and the Main:numberOfEvents sentinel are handled
  automatically.
EOF
      ;;
  esac
}

main
