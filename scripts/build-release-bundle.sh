#!/usr/bin/env bash
# ============================================================================
#  build-release-bundle.sh — assemble the PUBLISHED artifact from this tree.
#
#  WHY THIS EXISTS
#
#    The repository tree is not what a customer gets. v0.1.1 shipped assets that
#    could not run: install.sh resolves vendor/upstream-install-and-test.sh and
#    scripts/upstream-launcher.sha256 next to itself, and the release carried
#    neither path (it shipped a flat upstream-launcher.sh instead), so
#
#        sh ./install.sh
#
#    died with "ERROR: pinned launcher missing". It also shipped no brand input,
#    so even a fixed path would have installed DE-BRANDED. Both were invisible to
#    every gate in this repo, because the gates test the tree and the tree HAS
#    vendor/ and brand/. `tests/shell/test-release-bundle.sh` is the gate that
#    closes that gap; this script is what makes it pass.
#
#  WHAT IT DOES, AND WHAT IT DELIBERATELY DOES NOT DO
#
#    It COPIES. It does not edit, generate or rewrite any file it ships. The
#    bundle's install.sh is byte-identical to the tree's — asserted by the gate,
#    so a release can never again be a stale copy of a different script. There is
#    no templating and no per-release substitution here: anything that needs to
#    differ between tree and bundle is a defect in the tree, not a step to add.
#
#    One consequence, stated so nobody "fixes" it later: the brand input is
#    copied whole (brand/active, the descriptor, assets/). A release of a BRANDED
#    shell must carry its brand, exactly as the tree does. `--brand none` remains
#    available at run time for anyone who wants upstream's naming.
#
#  usage: scripts/build-release-bundle.sh [outdir]
#  default outdir: dist/
#  exit 0 = built and verified
# ============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-${REPO_ROOT}/dist}"

die() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }
say() { printf '%s\n' "$1"; }

cd "$REPO_ROOT"

# --- preconditions: every input must exist before anything is written -------
# The brand is DATA: it is named by brand/active, never spelled here. Same rule
# as install.sh — tests/shell/test-debrand-passthrough.sh scans this directory.
BRAND="$(tr -d '\n\r' < brand/active)"
[ -n "$BRAND" ] || die "brand/active is empty — a branded release must name a brand"

for f in install.sh pins.tsv LICENSE NOTICE \
         vendor/upstream-install-and-test.sh \
         scripts/upstream-launcher.sha256 \
         brand/active "brand/${BRAND}.json"; do
    [ -f "$f" ] || die "required input missing: $f"
done
[ -d brand/assets ] || die "required input missing: brand/assets/"

# The pin record and the vendored launcher must already agree, or the bundle
# would ship bytes its own verifier rejects at run time.
WANT="$(awk '/^sha256/ {print $2; exit}' scripts/upstream-launcher.sha256)"
GOT="$(sha256sum vendor/upstream-install-and-test.sh | awk '{print $1}')"
[ -n "$WANT" ] || die "scripts/upstream-launcher.sha256 carries no sha256"
[ "$WANT" = "$GOT" ] || die "vendored launcher does not match its pin: pin=$WANT got=$GOT"

# --- assemble -----------------------------------------------------------------
# Refuse to merge into an existing tree: a stale file left over from a previous
# layout is exactly how v0.1.1 shipped a path install.sh does not read.
if [ -e "$OUT" ]; then
    die "$OUT already exists — remove it first so the bundle cannot inherit stale files"
fi

say "== assembling release bundle into $OUT"
install -d "$OUT/vendor" "$OUT/scripts" "$OUT/brand"

install -m 0644 install.sh                             "$OUT/install.sh"
install -m 0644 pins.tsv                               "$OUT/pins.tsv"
install -m 0644 LICENSE                                "$OUT/LICENSE"
install -m 0644 NOTICE                                 "$OUT/NOTICE"
install -m 0644 vendor/upstream-install-and-test.sh    "$OUT/vendor/upstream-install-and-test.sh"
install -m 0644 scripts/upstream-launcher.sha256       "$OUT/scripts/upstream-launcher.sha256"
install -m 0644 brand/active                           "$OUT/brand/active"
install -m 0644 "brand/${BRAND}.json"                  "$OUT/brand/${BRAND}.json"
cp -R brand/assets                                     "$OUT/brand/assets"

# --- manifest -----------------------------------------------------------------
# Written LAST, in the bundle's own directory, relative paths, so it verifies
# with a plain `cd bundle && sha256sum -c SHA256SUMS`. Every shipped file except
# the manifest itself is listed; the gate re-derives that set and fails on any
# omission, so this cannot drift out of sync silently.
say "== writing SHA256SUMS"
( cd "$OUT" && find . -type f ! -name SHA256SUMS -print0 \
    | sort -z \
    | xargs -0 sha256sum | sed 's|  \./|  |' > SHA256SUMS )

# --- self-check ---------------------------------------------------------------
say "== verifying"
( cd "$OUT" && sha256sum -c SHA256SUMS >/dev/null ) || die "SHA256SUMS does not verify"

if ! ( cd "$OUT" && sh ./install.sh --print-brand-mode 2>/dev/null | grep -q "brand=${BRAND} " ); then
    die "the bundle does not resolve brand=${BRAND} when run from its own directory"
fi

say "ok   - $OUT runs from its own directory and resolves brand=${BRAND}"
say "ok   - SHA256SUMS covers $(grep -c . "$OUT/SHA256SUMS") files and verifies"
