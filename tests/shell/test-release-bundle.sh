#!/usr/bin/env bash
# Release-bundle gate — the PUBLISHED artifact must work, not just the checkout.
#
# WHY THIS EXISTS
#
#   A release is what a customer downloads. Two defects were measured on the
#   published v0.1.1 assets, and neither was caught by any existing gate, because
#   every other gate tests the REPOSITORY TREE and the release is not the tree:
#
#     1. The bundle could not run from its own directory. install.sh resolves
#        vendor/upstream-install-and-test.sh and scripts/upstream-launcher.sha256
#        next to itself; the release shipped NEITHER path (it carried a flat
#        `upstream-launcher.sh` + `upstream-launcher.sha256` instead), so a
#        customer who unpacked the release and ran `sh ./install.sh` got:
#
#            ERROR: pinned launcher missing: <dir>/vendor/upstream-install-and-test.sh
#
#        The launcher WAS in the bundle, under a name install.sh never looks for.
#        A gate that only runs the tree cannot see this: the tree has vendor/.
#
#     2. The bundle carried no brand input. brand/active and the descriptor were
#        absent, so even with a correct launcher path the resolved brand was the
#        "none" sentinel — a customer installing from the release got upstream's
#        default naming while the repository's own default is a brand. Same
#        failure the de-brand gate exists to prevent, one artifact over: the
#        brand silently regressed to generic on the only copy anyone downloads.
#
#   This gate asserts the artifact a customer actually receives:
#
#     A. LAYOUT   — every path install.sh resolves at run time exists in the bundle.
#     B. RUN      — `sh ./install.sh` from INSIDE the bundle resolves the brand the
#                   bundle ships, and a real launcher file whose sha256 equals the
#                   recorded pin.
#     C. INTEGRITY— SHA256SUMS covers every shipped file and verifies clean, i.e.
#                   the manifest cannot silently omit a file the bundle needs.
#     D. IDENTITY — the bundle's install.sh is BYTE-IDENTICAL to the tree's, so a
#                   "release" can never be a stale copy again.
#
# usage: tests/shell/test-release-bundle.sh [tree] [bundle-dir]
#   bundle-dir defaults to <tree>/dist, which is where the build script writes it.
# exit 0 = PASS, 2 = FAIL
set -u

TREE="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
BUNDLE="${2:-${TREE}/dist}"
WRAPPER="install.sh"

# ── portability: this repo supports macOS dev hosts, which have no coreutils
# sha256sum. Same ladder as install.sh so the gate runs where the code runs.
_sha256() { # _sha256 <file> -> hex digest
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

_hash_entry() { # _hash_entry <file> -> "<digest>  <file>"
    local d
    d="$(_sha256 "$1")" || return 1
    printf '%s  %s\n' "$d" "$1"
}

_sha256_check() { # _sha256_check <manifest>, verified in the cwd
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum -c "$1" >/dev/null 2>&1
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 -c "$1" >/dev/null 2>&1
    else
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

FAIL=0
ok()  { printf 'ok   - %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL - %s\n' "$1" >&2; }

# ── negative controls ───────────────────────────────────────────────────────
# A gate that has never been seen to fail is not evidence. These prove the two
# properties this gate depends on actually fire:
#   1. a missing file IS detected as missing;
#   2. a manifest that omits a file IS detected as incomplete.
_ctrl_dir="$(mktemp -d)"
trap 'rm -rf "$_ctrl_dir"' EXIT INT TERM

: > "${_ctrl_dir}/present"
if [ -f "${_ctrl_dir}/present" ] && [ ! -f "${_ctrl_dir}/absent" ]; then
    ok "control: the presence check distinguishes a real file from a missing one"
else
    bad "control: the presence check is broken — it cannot tell present from absent"
fi

printf 'only-one\n' > "${_ctrl_dir}/one"
printf 'only-two\n' > "${_ctrl_dir}/two"
( cd "$_ctrl_dir" && _hash_entry one > SHA256SUMS.incomplete )
if ( cd "$_ctrl_dir" && _sha256_check SHA256SUMS.incomplete ); then
    : # a manifest listing only what exists does verify — expected
fi
if ( cd "$_ctrl_dir" && printf 'two\n' | while IFS= read -r f; do
        grep -q " $f\$" SHA256SUMS.incomplete || { exit 1; }
     done ) >/dev/null 2>&1; then
    bad "control: the completeness check passes on a manifest that omits a file — it is worthless"
else
    ok "control: the completeness check catches a manifest that omits a file"
fi

#   3. the newline-in-filename guard fires on a poisoned name and NOT on a clean
#      one. Both halves are asserted, because the first two forms of this guard
#      were wrong in opposite directions: a `case` pattern on the newline-
#      separated file list fired on every clean bundle (blocking correct builds),
#      and a line-count comparison never fired at all. A guard asserted only in
#      one direction would have shipped again.
NL="$(printf '\nX')"
NL="${NL%X}"
_poison_dir="$(mktemp -d)"
mkdir -p "${_poison_dir}/clean" "${_poison_dir}/dirty"
: > "${_poison_dir}/clean/alpha"
: > "${_poison_dir}/clean/beta"
: > "${_poison_dir}/dirty/alpha"
: > "${_poison_dir}/dirty/$(printf 'gam\nma')"
_c_clean="$(cd "${_poison_dir}/clean" && find . -type f -name "*${NL}*" -print -quit)"
_c_dirty="$(cd "${_poison_dir}/dirty" && find . -type f -name "*${NL}*" -print -quit)"
if [ -z "$_c_clean" ]; then
    ok "control: the newline guard does NOT fire on a clean tree (a false positive blocks real builds)"
else
    bad "control: the newline guard fires on a clean tree — it would block every build"
fi
if [ -n "$_c_dirty" ]; then
    ok "control: the newline guard DOES fire on a filename containing a newline"
else
    bad "control: the newline guard misses a filename containing a newline — the manifest would be mis-encoded"
fi
rm -rf "$_poison_dir"

# The control above asserts a REIMPLEMENTATION, so on its own it can drift from
# the script and still pass. Pin it to the script: the build script must contain
# the same `find -name "*${NL}*"` detector, and the superseded blanket `case`
# pattern must not come back. Both directions, because the previous form failed
# in one direction and the one before that failed in the other.
_build_script="${TREE}/scripts/build-release-bundle.sh"
if [ -f "$_build_script" ] && grep -q 'find . -type f -name "\*${NL}\*" -print -quit' "$_build_script"; then
    ok "the build script uses the same newline detector this control asserts"
else
    bad "the build script's newline detector has drifted from the one this gate asserts"
fi
if [ -f "$_build_script" ] && grep -q '^\s*case "\$_files" in$' "$_build_script"; then
    bad "the build script re-introduced the blanket case-pattern guard — it fires on EVERY bundle"
else
    ok "the build script does not use the blanket case-pattern guard (it fired on clean bundles)"
fi

# ── the bundle must exist at all ────────────────────────────────────────────
if [ ! -d "$BUNDLE" ]; then
    bad "no release bundle at ${BUNDLE} — nothing was built, so nothing was published"
    echo
    echo "RESULT: FAIL — 1 assertion failed (build it with scripts/build-release-bundle.sh)" >&2
    exit 2
fi
ok "release bundle exists at ${BUNDLE}"

# ── A. LAYOUT: the paths install.sh resolves at run time ────────────────────
# These are the ONLY paths install.sh reads next to itself. vendor/ and scripts/
# are not decoration: install.sh hard-codes them, so a bundle without them cannot
# start. brand/ is what makes the bundle branded rather than generic.
REQUIRED="
${WRAPPER}
vendor/upstream-install-and-test.sh
scripts/upstream-launcher.sha256
pins.tsv
LICENSE
NOTICE
SHA256SUMS
"
for rel in $REQUIRED; do
    if [ -f "${BUNDLE}/${rel}" ]; then
        ok "bundle carries ${rel}"
    else
        bad "bundle is missing ${rel} — install.sh resolves this path at run time"
    fi
done

SHIPPED_BRAND=""
if [ -f "${BUNDLE}/brand/active" ]; then
    SHIPPED_BRAND="$(tr -d '\n\r' < "${BUNDLE}/brand/active")"
    if [ -n "$SHIPPED_BRAND" ]; then
        ok "bundle ships a brand input (brand/active names '${SHIPPED_BRAND}')"
    else
        bad "bundle's brand/active is EMPTY — the bundle would resolve the de-branded path"
    fi
    if [ -f "${BUNDLE}/brand/${SHIPPED_BRAND}.json" ]; then
        ok "bundle carries the descriptor brand/${SHIPPED_BRAND}.json"
    else
        bad "bundle's brand/active names '${SHIPPED_BRAND}' but brand/${SHIPPED_BRAND}.json is absent"
    fi
else
    bad "bundle carries no brand/active — a release install would be DE-BRANDED"
fi

# ── D. IDENTITY: every shipped file IS the tree's ──────────────────────────
# Checked before the run assertions because a stale copy would make them
# meaningless: they would describe an artifact nobody built from this tree.
#
# This covers EVERY file the bundle ships, not just install.sh. An earlier
# version compared only the wrapper, which meant a bundle could carry an
# out-of-date vendored launcher (and its matching out-of-date pin) and still
# pass — the two "files" would agree with each other and with nothing else.
# A file that exists in the tree at the same relative path must be identical;
# bundle-only files (SHA256SUMS) are exempt because the tree has no such path.
STALE=""
while IFS= read -r f; do
    rel="${f#"${BUNDLE}"/}"
    [ "$rel" = "SHA256SUMS" ] && continue
    [ -f "${TREE}/${rel}" ] || continue
    bs="$(_sha256 "$f")" || { bad "could not hash bundle file: $rel"; continue; }
    ts="$(_sha256 "${TREE}/${rel}")" || { bad "could not hash tree file: $rel"; continue; }
    [ "$bs" = "$ts" ] || STALE="${STALE} ${rel}"
done <<EOF
$(find "$BUNDLE" -type f | LC_ALL=C sort)
EOF
if [ -z "$STALE" ]; then
    ok "every bundled file is byte-identical to the tree's (no stale release copy)"
else
    bad "bundled file(s) differ from the tree:${STALE} — STALE RELEASE"
fi

# ── B. RUN: the bundle, from inside the bundle, with no network ─────────────
run_in_bundle() { ( cd "$BUNDLE" && sh "./${WRAPPER}" "$@" 2>&1 ); }

MODE="$(run_in_bundle --print-brand-mode | sed -n 's/^brand=/brand=/p' | tail -1)"
case "${MODE:-}" in
    "brand=none descriptor=none")
        bad "the bundle resolves the DE-BRANDED path — a customer install would be unbranded" ;;
    "brand=${SHIPPED_BRAND} descriptor=${BUNDLE}/brand/${SHIPPED_BRAND}.json")
        ok "sh ./install.sh resolves the shipped brand from inside the bundle" ;;
    "")
        bad "sh ./install.sh produced no brand mode — it did not run (see stderr above)" ;;
    *)
        bad "unexpected brand mode from the bundle: '${MODE}'" ;;
esac

LP="$(run_in_bundle --print-launcher-path | tail -1)"
case "${LP:-}" in
    "")             bad "sh ./install.sh --print-launcher-path produced nothing" ;;
    /*)             LPATH="$LP" ;;
    *)              LPATH="${BUNDLE}/${LP}" ;;
esac
PINNED="$(awk '/^sha256/ {print $2; exit}' "${BUNDLE}/scripts/upstream-launcher.sha256" 2>/dev/null)"
if [ -z "${PINNED:-}" ]; then
    bad "the bundle's pin record carries no sha256"
elif [ ! -f "${LPATH:-/nonexistent}" ]; then
    bad "the bundle's launcher path does not resolve to a file: ${LPATH:-<empty>}"
else
    GOT="$(_sha256 "$LPATH")" || { bad "could not hash the bundle's launcher"; GOT=""; }
    if [ -n "$GOT" ] && [ "$GOT" = "$PINNED" ]; then
        ok "the bundle's launcher is the pinned bytes (verified from inside the bundle)"
    else
        bad "the bundle's launcher does not match its pin: pin=${PINNED:0:16}… got=${GOT:0:16}…"
    fi
fi

# The runnable path is `sh`, and macOS is a supported host: prove the wrapper is
# syntactically portable by parsing it with a POSIX-ish shell when one exists.
if command -v dash >/dev/null 2>&1; then
    if dash -n "${BUNDLE}/${WRAPPER}" 2>/dev/null; then
        ok "the bundled install.sh parses under dash (POSIX shape intact)"
    else
        bad "the bundled install.sh does not parse under dash"
    fi
else
    ok "dash not installed; POSIX parse check skipped (the tree gate covers it)"
fi

# ── C. INTEGRITY: SHA256SUMS covers every shipped file and verifies ─────────
SUMS="${BUNDLE}/SHA256SUMS"
if [ ! -f "$SUMS" ]; then
    bad "no SHA256SUMS in the bundle — a download cannot be verified"
else
    # (1) every file in the bundle (except the manifest itself) is listed
    MISSING_FROM_MANIFEST=""
    while IFS= read -r f; do
        rel="${f#"${BUNDLE}"/}"
        [ "$rel" = "SHA256SUMS" ] && continue
        if ! grep -q "  ${rel}\$" "$SUMS"; then
            MISSING_FROM_MANIFEST="${MISSING_FROM_MANIFEST} ${rel}"
        fi
    done <<EOF
$(find "$BUNDLE" -type f | sort)
EOF
    if [ -z "$MISSING_FROM_MANIFEST" ]; then
        ok "SHA256SUMS lists every file the bundle ships"
    else
        bad "SHA256SUMS omits:${MISSING_FROM_MANIFEST}"
    fi

    # (2) the manifest verifies, in place, with a portable tool
    if ( cd "$BUNDLE" && _sha256_check SHA256SUMS ); then
        ok "SHA256SUMS verifies clean inside the bundle"
    else
        bad "SHA256SUMS does not verify inside the bundle:"
        ( cd "$BUNDLE" && _sha256_check SHA256SUMS 2>&1 | grep -v ': OK$' | sed 's/^/        /' ) >&2 || true
    fi
fi

# ── report ──────────────────────────────────────────────────────────────────
echo
if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS — the published bundle runs from its own directory, branded, and verifies"
    exit 0
fi
echo "RESULT: FAIL — ${FAIL} assertion(s) failed" >&2
exit 2
