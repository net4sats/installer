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

# manifest_lists <manifest> <name> -> 0 if the manifest has an entry for exactly
# <name>. Split out so a control can exercise it directly with adversarial names.
# A filename is not a regex and not a substring: `brack[1].png`, `star*.png` and
# `back\slash.png` are all legal shipped names, and `a.png` must not be satisfied
# by an entry for `ba.png`.
manifest_lists() {
    awk 'NF>=2 { sub(/^[^ ]+  /, ""); print }' "$1" 2>/dev/null \
        | grep -qxF -- "$2"
}

# ── negative controls ───────────────────────────────────────────────────────
# A gate that has never been seen to fail is not evidence. These prove the two
# properties this gate depends on actually fire:
#   1. a missing file IS detected as missing;
#   2. a manifest that omits a file IS detected as incomplete.
_ctrl_dir="$(mktemp -d)"
_scratch=""
trap 'rm -rf "$_ctrl_dir" ${_scratch:+"$_scratch"}' EXIT INT TERM

: > "${_ctrl_dir}/present"
if [ -f "${_ctrl_dir}/present" ] && [ ! -f "${_ctrl_dir}/absent" ]; then
    ok "control: the presence check distinguishes a real file from a missing one"
else
    bad "control: the presence check is broken — it cannot tell present from absent"
fi

#   2. a manifest that omits a file IS detected as incomplete — and detected by
#      the REAL completeness assertion (section C), not by a private copy of its
#      logic. The first version of this control re-implemented the check with its
#      own `grep " $f\$"` loop; cold review measured that neutering the real
#      assertion (`if ! manifest_lists` -> `if false`) left the whole gate at
#      RESULT: PASS on a bundle whose SHA256SUMS omitted pins.tsv, because the
#      control kept exercising its own copy. That is exactly the "a control that
#      re-implements the detector can certify dead code" shape this file warns
#      about. So this control now re-invokes the whole gate on a bundle with a
#      deliberately omitted manifest entry and requires it to go red naming that
#      entry. WB_NO_RECURSE marks the inner run so the control cannot recurse.
#
# (The presence control above stays: it is a one-line sanity check that `[ -f ]`
# distinguishes present from absent, and it is cheap.)
if [ "${WB_NO_RECURSE:-0}" != "1" ] && [ -d "$BUNDLE" ]; then
    _omit="$(mktemp -d)"
    cp -R "$BUNDLE"/. "$_omit"/
    # Drop a real shipped file's entry. `pins.tsv` is chosen because it is small,
    # required, and never itself the subject of another assertion here.
    if grep -q '  pins\.tsv$' "${_omit}/SHA256SUMS"; then
        ( cd "$_omit" && grep -v '  pins\.tsv$' SHA256SUMS > .s && mv .s SHA256SUMS )
        if WB_NO_RECURSE=1 bash "$0" "$TREE" "$_omit" >"${_omit}.log" 2>&1; then
            bad "control: the gate PASSED a bundle whose SHA256SUMS omits a shipped file — the completeness assertion is dead or vacuous"
        elif grep -q 'SHA256SUMS omits' "${_omit}.log"; then
            ok "control: the REAL completeness assertion catches a manifest that omits a shipped file"
        else
            bad "control: an omitted-entry bundle was rejected, but not by the completeness assertion: $(grep 'FAIL' "${_omit}.log" | head -1)"
        fi
    else
        bad "control: could not stage an omitted manifest entry (pins.tsv not listed) — the completeness control did not run"
    fi
    rm -rf "$_omit" "${_omit}.log"
fi

#   3. the filename guard fires on a poisoned name and NOT on a clean one — and,
#      crucially, is exercised by running the REAL BUILDER, not a copy of its
#      logic. The first two forms of this guard were wrong in opposite
#      directions: a `case` pattern on the newline-separated file list fired on
#      every clean bundle (blocking correct builds), and a line-count comparison
#      never fired at all. A control that only re-implements the detector can
#      also certify dead code: cold review showed that leaving the detector text
#      in the script while making it inert kept every grep-based assertion green.
#      So the builder itself is run, three times, each against its OWN fresh copy
#      of the tree. One shared tree is not enough: with step (b)'s newline file
#      still present, step (c) fails for the newline reason and its assertion
#      passes even when the backslash detector has been deleted outright —
#      measured, by deleting it. Each step therefore stages its own tree, and
#      each asserts the message names ITS poison, not merely that the build
#      refused something.
stage_tree() {   # stage_tree <dir> -> a minimal buildable copy of the tree
    # A REAL COPY, not a tar archive of $TREE. This gate's negative controls write
    # poison filenames into the staged tree's brand/assets, and `tar -cf - | tar -xf`
    # PRESERVES symlinks: if anything under $TREE is a symlink (an operator's scratch
    # tree, or a probe tree built out of symlinks to the checkout), the poison is
    # written THROUGH it into the real repository. That happened on this host —
    # `brand/assets/gam<newline>ma.png` and `back\slash.png` appeared in the tracked
    # tree while the gate reported PASS. Copy the referenced files as files, and
    # dereference brand/ explicitly so a symlinked input cannot redirect a write.
    local dest="$1"
    mkdir -p "$dest"
    local f
    for f in install.sh pins.tsv LICENSE NOTICE scripts/upstream-launcher.sha256 \
             scripts/build-release-bundle.sh; do
        [ -f "${TREE}/${f}" ] || return 1
        mkdir -p "${dest}/$(dirname "$f")"
        cp -p "${TREE}/${f}" "${dest}/${f}" || return 1
    done
    for f in vendor scripts brand; do
        [ -e "${TREE}/${f}" ] || return 1
        mkdir -p "${dest}/${f}"
        # `cp -R <dir>/.` copies the CONTENTS, so a symlinked source directory is
        # dereferenced once here instead of becoming a symlink writing back to $TREE.
        cp -Rp "${TREE}/${f}/." "${dest}/${f}/" || return 1
    done
    # The staged brand must be a REAL directory tree, never a link back to $TREE.
    [ ! -L "${dest}/brand" ] || return 1
    [ -d "${dest}/brand/assets" ] || return 1
    [ -f "${dest}/scripts/build-release-bundle.sh" ]
}
_build_script="${TREE}/scripts/build-release-bundle.sh"
NL="$(printf '\nX')"
NL="${NL%X}"

_scratch="$(mktemp -d)"
# `brand/active` is read by the builder; a staged tree missing it is unusable.
if stage_tree "${_scratch}/clean"; then
    # (0) THE STAGED TREE MUST NOT LINK BACK TO $TREE. This gate writes poison
    #     filenames into the staged brand/assets; if staging produced a symlink,
    #     those writes land in the REAL repository. Observed on this host: staging
    #     via `tar` preserved a symlinked brand/, and the two poison names below
    #     appeared in the tracked tree while the gate still reported PASS.
    escapes=""
    for f in brand brand/assets scripts vendor; do
        [ -L "${_scratch}/clean/${f}" ] && escapes="$escapes $f"
    done
    if [ -z "$escapes" ]; then
        ok "control: the staged tree is real files — the poison controls cannot write into \$TREE"
    else
        bad "control: the staged tree carries symlink(s) back into \$TREE:$escapes — poison writes would corrupt the tracked tree"
    fi
    # And the staged brand must be an independent copy: adding a file to it must not
    # appear in $TREE. That is the property, measured, not inferred from `-L`.
    _probe="stage-probe-$$.png"
    printf 'x' > "${_scratch}/clean/brand/assets/${_probe}" 2>/dev/null || true
    if [ -e "${TREE}/brand/assets/${_probe}" ]; then
        bad "control: a file written to the staged brand/assets appeared in \$TREE — staging aliases the real tree"
        rm -f -- "${TREE}/brand/assets/${_probe}"
    else
        ok "control: a file written to the staged brand/assets does NOT appear in \$TREE"
    fi
    rm -f -- "${_scratch}/clean/brand/assets/${_probe}"

    # (a) clean tree -> the builder MUST succeed. A false positive here blocks
    #     every real release, which is what the superseded `case` form did.
    if bash "${_scratch}/clean/scripts/build-release-bundle.sh" "${_scratch}/out-clean" >/dev/null 2>&1; then
        ok "control: the builder SUCCEEDS on a clean tree (the guard has no false positive)"
    else
        bad "control: the builder FAILS on a clean tree — the guard fires when it should not"
    fi
else
    bad "could not stage a scratch tree to exercise the builder"
fi

# (b) newline in a shipped name -> must be refused, naming the newline.
if stage_tree "${_scratch}/nl"; then
    printf 'x\n' > "${_scratch}/nl/brand/assets/$(printf 'gam\nma').png"
    if bash "${_scratch}/nl/scripts/build-release-bundle.sh" "${_scratch}/out-nl" >"${_scratch}/nl.log" 2>&1; then
        bad "control: the builder SUCCEEDS with a newline in a shipped filename — the manifest would be mis-encoded"
    elif grep -qi 'newline' "${_scratch}/nl.log"; then
        ok "control: the builder REFUSES a newline filename, with a message naming the reason"
    else
        bad "control: the builder failed on a newline filename for an unrelated reason: $(tail -1 "${_scratch}/nl.log")"
    fi
fi

# (c) backslash in a shipped name -> must also be refused, naming the backslash.
#     GNU `sha256sum -c` reports "improperly formatted" and SKIPS the entry while
#     still exiting 0, so shipping one means shipping a file that is never
#     verified and a release that claims to verify. Measured on this host: a
#     tampered `back\slash.png` still verified clean, rc=0.
if stage_tree "${_scratch}/bs"; then
    printf 'x\n' > "${_scratch}/bs/brand/assets/back\\slash.png"
    if bash "${_scratch}/bs/scripts/build-release-bundle.sh" "${_scratch}/out-bs" >"${_scratch}/bs.log" 2>&1; then
        bad "control: the builder ships a backslash filename, which sha256sum -c skips silently while exiting 0"
    elif grep -qi 'backslash' "${_scratch}/bs.log"; then
        ok "control: the builder REFUSES a backslash filename (sha256sum -c would skip it silently)"
    else
        bad "control: a backslash filename was refused for an unrelated reason: $(tail -1 "${_scratch}/bs.log")"
    fi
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

# The entry point must stay EXECUTABLE. README documents `./install.sh <IP> <PW>
# <LN-ADDRESS>`; a 0644 bundle fails that with "permission denied" the moment a
# customer unpacks it. `sh ./install.sh` and `curl | sh` still work either way,
# which is exactly why this could regress unnoticed.
if [ -x "${BUNDLE}/${WRAPPER}" ]; then
    ok "bundle's ${WRAPPER} is executable (./install.sh works, as README documents)"
else
    bad "bundle's ${WRAPPER} is NOT executable — './install.sh' from README would fail with permission denied"
fi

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
#
# A file with no counterpart in the tree is NOT exempt. An earlier version did
# `[ -f "${TREE}/${rel}" ] || continue`, which silently skipped every
# bundle-only file and let four kinds of stale extra (a brand asset, an old
# LICENSE, an old launcher, an arbitrary .txt) through with the gate printing
# "every bundled file is byte-identical" — a false universal claim, independently
# reproduced by cold review. Exactly one bundle-only path is legitimate: the root
# SHA256SUMS, which the tree never has because it describes the bundle.
FOREIGN=""
STALE=""
while IFS= read -r f; do
    rel="${f#"${BUNDLE}"/}"
    if [ ! -f "${TREE}/${rel}" ]; then
        [ "$rel" = "SHA256SUMS" ] || FOREIGN="${FOREIGN} ${rel}"
        continue
    fi
    bs="$(_sha256 "$f")" || { bad "could not hash bundle file: $rel"; continue; }
    ts="$(_sha256 "${TREE}/${rel}")" || { bad "could not hash tree file: $rel"; continue; }
    [ "$bs" = "$ts" ] || STALE="${STALE} ${rel}"
done <<EOF
$(find "$BUNDLE" -type f | LC_ALL=C sort)
EOF
if [ -n "$FOREIGN" ]; then
    bad "bundle ships file(s) with no counterpart in the tree:${FOREIGN} — not a product of this tree"
fi
if [ -n "$STALE" ]; then
    bad "bundled file(s) differ from the tree:${STALE} — STALE RELEASE"
elif [ -n "$FOREIGN" ]; then
    # The universal claim below is only true when the bundle is EXACTLY the tree
    # plus the root manifest. Printing it while foreign files are present was a
    # false green in an earlier form of this gate (cold review reproduced it with
    # four kinds of stale extra), so it is suppressed here rather than left to
    # read as if it covered files this loop skipped.
    :
else
    ok "every bundled file is byte-identical to the tree's (no stale release copy)"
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
    MISSING_FROM_MANIFEST=""
    while IFS= read -r f; do
        rel="${f#"${BUNDLE}"/}"
        [ "$rel" = "SHA256SUMS" ] && continue
        if ! manifest_lists "$SUMS" "$rel"; then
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

# ── D. the manifest check must not treat a filename as a regex ────────────────
# `manifest_lists` is the single point the completeness assertion depends on, so
# exercise it with names that are legal on disk and hostile to a naive matcher.
# A regex form reports the first two "omitted" while they are listed (a false
# red), and an unanchored `grep -F` form accepts the third (a false green —
# the dangerous direction, because it silently passes a manifest that omits a
# real file). Mutation-tested: reverting to `grep -q "  ${rel}\$"` turns these red.
_mf="$(mktemp)"
printf '%s  %s\n' aaaa 'brack[1].png' > "$_mf"
printf '%s  %s\n' bbbb 'star*.png'     >> "$_mf"
printf '%s  %s\n' cccc 'ba.png'        >> "$_mf"
_mf_ok=1
manifest_lists "$_mf" 'brack[1].png' || _mf_ok=0
manifest_lists "$_mf" 'star*.png'    || _mf_ok=0
manifest_lists "$_mf" 'ba.png'       || _mf_ok=0
if [ "$_mf_ok" -eq 1 ]; then
    ok "control: a listed name with regex metacharacters is recognised as listed"
else
    bad "control: a listed name containing [ ] or * was reported OMITTED — the name is being used as a regex"
fi
if manifest_lists "$_mf" 'a.png'; then
    bad "control: 'a.png' matched an entry for 'ba.png' — the comparison is not anchored"
else
    ok "control: a name that is a suffix of a listed name is NOT treated as listed"
fi
rm -f "$_mf"

# ── E. the identity check actually rejects a foreign file (negative control) ──
# Cold review found that the previous `[ -f "${TREE}/${rel}" ] || continue` made
# the "every bundled file is byte-identical" assertion vacuous for any file the
# tree did not have — four kinds of stale extra passed while the gate printed a
# universal claim. This control pins the fix: a bundle carrying a file the tree
# does not have, with a manifest that legitimately covers it, MUST go red/red
# rather than green. Run against a disposable copy so the real bundle is untouched.
#
# The control re-invokes this script against a synthetic bundle, so it must not
# re-enter itself: WB_NO_RECURSE marks the inner run.
if [ "${WB_NO_RECURSE:-0}" != "1" ] && [ -d "$BUNDLE" ]; then
    _ecopy="$(mktemp -d)"
    cp -R "$BUNDLE"/. "$_ecopy"/
    printf 'stale from a previous release\n' > "${_ecopy}/brand/assets/stale.png"
    ( cd "$_ecopy" && { grep -v '  brand/assets/stale.png$' SHA256SUMS 2>/dev/null || true; } > .s && mv .s SHA256SUMS
      printf '%s  %s\n' "$(_sha256 brand/assets/stale.png)" 'brand/assets/stale.png' >> SHA256SUMS )
    if WB_NO_RECURSE=1 bash "$0" "$TREE" "$_ecopy" >"${_ecopy}.log" 2>&1; then
        bad "control: the identity check PASSED a bundle carrying a file the tree does not have — it is vacuous for foreign files"
    elif grep -q 'no counterpart in the tree' "${_ecopy}.log"; then
        ok "control: the identity check REJECTS a bundle-only file the tree does not have"
    else
        bad "control: a foreign-file bundle was rejected, but not by the identity assertion: $(grep 'FAIL' "${_ecopy}.log" | head -1)"
    fi
    # …and it must not ALSO print the universal claim. The first version of the
    # fix emitted the foreign-file failure and then "every bundled file is
    # byte-identical" in the same run, which reads as a pass over the very file
    # it just rejected. Asserted in the opposite direction: the claim's absence
    # is the property, so a run that prints it fails here.
    if grep -q 'every bundled file is byte-identical' "${_ecopy}.log"; then
        bad "control: a bundle with a foreign file still printed 'every bundled file is byte-identical' — the claim covers files the loop skipped"
    else
        ok "control: the universal byte-identity claim is suppressed when a foreign file is present"
    fi
    rm -rf "$_ecopy" "${_ecopy}.log"
fi

# ── report ──────────────────────────────────────────────────────────────────
echo
if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS — the published bundle runs from its own directory, branded, and verifies"
    exit 0
fi
echo "RESULT: FAIL — ${FAIL} assertion(s) failed" >&2
exit 2
