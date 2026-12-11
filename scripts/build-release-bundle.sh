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
#  PORTABILITY
#
#    macOS is a supported dev host for this repo (see tests/shell/test-macos-shasum.sh),
#    and it has no coreutils `sha256sum` and no `sort -z`. So this script does not
#    use either: hashing goes through the same sha256sum -> shasum -> openssl
#    ladder as install.sh, and the manifest is built in a deterministic file order
#    without a NUL-sorting pipeline.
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

# --- portability: sha256 on a host that may be Linux or macOS ---------------
# Order is deliberate and matches install.sh: sha256sum (Linux), shasum (macOS),
# openssl (last resort). Failing loudly beats emitting an empty digest that would
# then compare unequal for a reason nobody can see.
_sha256() { # _sha256 <file> -> hex digest on stdout
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$1" | awk '{print $NF}'
    else
        return 1
    fi
}

_hash_entry() { # _hash_entry <file> -> "<digest>  <file>", sha256sum's own format
    local d
    d="$(_sha256 "$1")" || return 1
    printf '%s  %s\n' "$d" "$1"
}

_sha256_check() { # _sha256_check <manifest> — verify in place, in the cwd
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum -c "$1" >/dev/null 2>&1
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 -c "$1" >/dev/null 2>&1
    else
        # No checker: verify field-by-field so the result is still real.
        local line want got f rc=0
        while IFS= read -r line; do
            case "$line" in ''|'#'*) continue ;; esac
            want="${line%%  *}"
            f="${line#*  }"
            got="$(_sha256 "$f")" || { rc=1; continue; }
            [ "$got" = "$want" ] || rc=1
        done < "$1"
        return $rc
    fi
}

command -v sha256sum >/dev/null 2>&1 \
    || command -v shasum >/dev/null 2>&1 \
    || command -v openssl >/dev/null 2>&1 \
    || die "no sha256 tool on PATH (need sha256sum, shasum or openssl)"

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
GOT="$(_sha256 vendor/upstream-install-and-test.sh)" \
    || die "could not hash the vendored launcher"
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

# install.sh keeps its executable bit: README documents `./install.sh <IP> <PW>
# <LN-ADDRESS>` as a supported path, and 0644 makes that fail with "permission
# denied" on a bundle a customer has just unpacked. The other shipped files are
# data and are 0644 so the bundle has one predictable mode for everything that is
# not the entry point.
install -m 0755 install.sh                             "$OUT/install.sh"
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
# with a plain `cd bundle && sha256sum -c SHA256SUMS` (or `shasum -a 256 -c` on a
# Mac). Every shipped file except the manifest itself is listed; the gate
# re-derives that set and fails on any omission, so this cannot drift silently.
#
# File order is LC_ALL=C sorted plain paths, not `find -print0 | sort -z`: BSD
# sort has no -z, so that pipeline would silently produce a different order (or
# fail) on macOS.
#
# A newline in a shipped filename would break the one-entry-per-line format, so
# it is rejected rather than silently mis-encoded. Detected by asking `find` for
# a name containing a newline directly. Two earlier attempts are recorded because
# both looked right and were wrong, and each was measured with a probe tree:
#   * `case "$_files" in *"<newline>"*)` matched on EVERY bundle — `$_files` is a
#     newline-SEPARATED list, so the pattern matched the separators. It blocked a
#     correct build outright.
#   * counting `find` lines against newline-separated entries cannot work either:
#     a filename with a newline becomes two lines, but so does the entry for the
#     following real file, so the counts stay equal.
# Two filename shapes the manifest format cannot represent unambiguously, and
# both of which fail SILENTLY rather than loudly if they reach a release:
#
#   * a NEWLINE breaks the one-entry-per-line format outright.
#   * a BACKSLASH makes GNU `sha256sum` treat the line as escaped: it writes a
#     leading `\` on a line it generates, and on `-c` it reports "improperly
#     formatted" and SKIPS the entry. Measured: a manifest listing
#     `ass/back\slash.png`, tampered afterwards, still exits **0** under
#     `sha256sum -c` on Linux — a shipped file that is never checked while
#     verification reports success. (`shasum -c` on macOS does catch it, which is
#     exactly why relying on one tool would have hidden this.)
#
# Rejecting both at build time is the only honest option: the alternative is a
# release whose own verifier quietly skips one of its files.
say "== checking shipped filenames the manifest cannot represent"
NL="$(printf '\nX')"
NL="${NL%X}"
_poison="$(cd "$OUT" && find . -type f \( -name "*${NL}*" -o -name '*\\*' \) -print -quit)"
[ -z "$_poison" ] \
    || die "a shipped path contains a newline or backslash — SHA256SUMS cannot represent it, and sha256sum -c would skip it silently: $_poison"

_files="$(cd "$OUT" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort)"
[ -n "$_files" ] || die "the bundle is empty — nothing to publish"

(
    cd "$OUT"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        _hash_entry "${f#./}" || exit 1
    done <<EOF
$_files
EOF
) > "$OUT/SHA256SUMS"

# --- self-check ---------------------------------------------------------------
say "== verifying"
( cd "$OUT" && _sha256_check SHA256SUMS ) || die "SHA256SUMS does not verify"

if ! ( cd "$OUT" && sh ./install.sh --print-brand-mode 2>/dev/null | grep -qF "brand=${BRAND} " ); then
    die "the bundle does not resolve brand=${BRAND} when run from its own directory"
fi

say "ok   - $OUT runs from its own directory and resolves brand=${BRAND}"
say "ok   - SHA256SUMS covers $(grep -c . "$OUT/SHA256SUMS") files and verifies"
