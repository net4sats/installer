#!/usr/bin/env bash
# RED: the launcher checksum must verify on macOS, which does not ship sha256sum.
#
# macOS has `shasum -a 256` (perl) and `openssl dgst -sha256`, but NOT coreutils'
# sha256sum. install.sh calls sha256sum unconditionally, so a piped install on a Mac
# fails INSIDE verify_launcher with "sha256sum: command not found" — and because the
# failure happens inside a $( ), the script's own error handling shows only a confusing
# checksum mismatch, not the real cause.
#
# WHAT THIS GATE ASSERTS, AND WHY IT ASSERTS IT TWICE
#
#   The property is "the wrapper VERIFIES the launcher and SUCCEEDS on a host with no
#   sha256sum". Two independent facts have to hold for that, and either one alone is
#   satisfiable by a broken wrapper:
#
#     (1) exit status 0, and
#     (2) stdout is exactly the pinned launcher path.
#
#   An earlier revision asserted only that the combined stdout+stderr CONTAINED the
#   string `vendor/upstream-install-and-test.sh`. install.sh's own FAILURE messages
#   name that same path ("pinned launcher missing: <path>", "empty digest for <path>"),
#   so the gate printed `ok - verification succeeds without sha256sum` for a wrapper
#   that had exited 1. Measured: with _sha256() pinned back to `sha256sum | awk` — the
#   exact pre-fix defect this file exists to catch — the old assertion still passed.
#   Both facts are now asserted separately, and §3 re-checks them against mutants, so
#   the assertions cannot quietly become unfalsifiable again.
#
#   The sandbox is also asserted to be a REAL macOS shape: `shasum` on it must produce
#   a real digest. An earlier revision's emulation branch (for a Linux host with no
#   shasum) wrote `exec %s "$@"` with an EMPTY command — it referenced $real_shasum
#   while defining $real_sum — so the sandbox `shasum` was a shim that failed with
#   `exec: -a: not found`. install.sh then exited 1 and the gate passed anyway (see
#   above). Both halves of that are now controlled.
#
# usage: tests/shell/test-macos-shasum.sh [tree]
# exit 0 = PASS, 1 = FAIL
set -u
TREE="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
TREE="$(cd "$TREE" && pwd)"

pass=0; fail=0; skipped=0
say()   { printf '%s\n' "$*"; }
ok()    { pass=$((pass+1)); say "ok   - $*"; }
not_ok(){ fail=$((fail+1)); say "not_ok - $*"; }
# A shape the host physically cannot build is not a pass and not a failure. It is
# reported loudly, because a silent skip is how a gate comes to assert nothing.
skip()  { skipped=$((skipped+1)); say "SKIP - $*"; }

LAUNCHER_REL="vendor/upstream-install-and-test.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM

# ── sandbox construction ────────────────────────────────────────────────────
# make_sandbox <dir> <which-digest-tools-to-expose: shasum|openssl|both|none>
# Core tools only; the digest tools are the variable under test.
make_sandbox() {
    local dir="$1" expose="$2" t src
    mkdir -p "$dir"
    for t in sh bash cat curl tr awk grep sed mktemp printf dirname ln rm chmod; do
        src="$(command -v "$t" 2>/dev/null)" && ln -sf "$src" "$dir/$t"
    done
    case "$expose" in
        shasum)
            # macOS: perl shasum present; NO sha256sum, NO openssl on PATH.
            _link_shasum "$dir"
            ;;
        openssl)
            # Minimal container: openssl only.
            src="$(command -v openssl 2>/dev/null)" && ln -sf "$src" "$dir/openssl"
            ;;
        both)
            _link_shasum "$dir"
            src="$(command -v openssl 2>/dev/null)" && ln -sf "$src" "$dir/openssl"
            ;;
        none) ;;
    esac
}

# A shasum that produces sha256sum's field layout. Preferred: the host's own shasum
# (that is literally what macOS runs). Fallback for a host without one: a shim over
# sha256sum — and that shim's CONTENT is asserted by §2, because a shim that does not
# run is how this gate previously certified a failed install.
#
# The shim must emulate the CALL SHAPE, not just forward argv: install.sh invokes
# `shasum -a 256 <file>`, and coreutils `sha256sum` rejects `-a` ("invalid option").
# An earlier revision wrote `exec %s "$@"` with the wrong variable AND without this
# translation, so on a shasum-less host the sandbox `shasum` failed no matter what.
_link_shasum() {
    local dir="$1" real_shasum real_sum
    real_shasum="$(command -v shasum 2>/dev/null || true)"
    if [ -n "$real_shasum" ]; then
        ln -sf "$real_shasum" "$dir/shasum"
        return 0
    fi
    real_sum="$(command -v sha256sum 2>/dev/null || true)"
    if [ -z "$real_sum" ]; then
        return 1
    fi
    {
        printf '#!/bin/sh\n'
        printf '# emulates `shasum -a 256 [file...]` using coreutils sha256sum\n'
        printf '[ "${1:-}" = "-a" ] && shift 2\n'
        printf 'exec %s "$@"\n' "$real_sum"
    } > "$dir/shasum"
    chmod +x "$dir/shasum"
}

# ── the assertion under test, as a FUNCTION so §3 can falsify it ────────────
# verdict <tree> <sandbox>  -> 0 only when the wrapper succeeded AND printed only
# the launcher path. Prints the observed stdout/rc so a failure is diagnosable.
verdict() {
    local tree="$1" sand="$2" out rc
    out="$(cd "$tree" && PATH="$sand" bash ./install.sh --print-launcher-path 2>"$WORK/err")"
    rc=$?
    [ -s "$WORK/err" ] || : > "$WORK/err"
    if [ "$rc" -ne 0 ]; then
        return 1
    fi
    # stdout must be EXACTLY the launcher path: no error text, no extra lines.
    [ "$out" = "${tree}/${LAUNCHER_REL}" ] || return 1
    return 0
}
last_failure_note() {
    local rc_line
    rc_line="$(tail -1 "$WORK/err" 2>/dev/null || true)"
    printf 'rc_nonzero or stdout not exactly %s; stderr tail: %s' \
        "$LAUNCHER_REL" "${rc_line:-<empty>}"
}

# ── §1 sandboxes really are the shapes they claim ───────────────────────────
S_MAC="$WORK/sand-mac";     make_sandbox "$S_MAC" shasum
S_SSL="$WORK/sand-openssl"; make_sandbox "$S_SSL" openssl
S_NONE="$WORK/sand-none";   make_sandbox "$S_NONE" none

# A sandbox can only exist if the underlying tool does. Record which shapes this
# host can actually build, so an unbuildable one is reported rather than passed.
HAVE_SHASUM_SANDBOX=0
PATH="$S_MAC" command -v shasum >/dev/null 2>&1 && [ -e "$S_MAC/shasum" ] && HAVE_SHASUM_SANDBOX=1
HAVE_OPENSSL_SANDBOX=0
[ -e "$S_SSL/openssl" ] && HAVE_OPENSSL_SANDBOX=1

for pair in "macOS-shape:$S_MAC" "container-shape:$S_SSL"; do
    label="${pair%%:*}"; sand="${pair#*:}"
    if PATH="$sand" command -v sha256sum >/dev/null 2>&1; then
        not_ok "$label sandbox still exposes sha256sum — the test would be vacuous"
    else
        ok "$label sandbox hides sha256sum"
    fi
done

# The macOS sandbox must expose a WORKING shasum. This is the assertion that catches
# a shim built from the wrong variable, which is precisely what a silent green hid.
if printf 'probe\n' > "$WORK/digest-probe"; then
    digest="$(PATH="$S_MAC" shasum -a 256 "$WORK/digest-probe" 2>/dev/null | awk '{print $1}')"
    case "$digest" in
        ????????????????????????????????????????????????????????????????) ;;
        *) digest="" ;;
    esac
    if [ -n "$digest" ] && [ "${#digest}" -eq 64 ]; then
        ok "the macOS sandbox's shasum really produces a sha256 digest (${digest%"${digest#????????}"}…)"
    else
        not_ok "the macOS sandbox's shasum does NOT work — got [${digest}] (a broken shim here makes every assertion below meaningless)"
    fi
else
    not_ok "could not write the digest probe file"
fi

# ── §2 the property, on the real tree ──────────────────────────────────────
if [ "$HAVE_SHASUM_SANDBOX" -eq 1 ]; then
    if verdict "$TREE" "$S_MAC"; then
        ok "macOS shape (shasum only): verification succeeds without sha256sum"
    else
        not_ok "macOS shape (shasum only): $(last_failure_note)"
    fi
else
    skip "macOS shape (shasum only): this host has neither shasum nor sha256sum to build the sandbox with"
fi
if [ "$HAVE_OPENSSL_SANDBOX" -eq 1 ]; then
    if verdict "$TREE" "$S_SSL"; then
        ok "container shape (openssl only): verification succeeds without sha256sum"
    else
        not_ok "container shape (openssl only): $(last_failure_note)"
    fi
else
    skip "container shape (openssl only): no openssl on this host to build the sandbox with"
fi
# No digest tool at all must FAIL LOUDLY — never a silent pass into unverified bytes.
(cd "$TREE" && PATH="$S_NONE" bash ./install.sh --print-launcher-path >"$WORK/none.out" 2>"$WORK/none.err")
rc_none=$?
if [ "$rc_none" -ne 0 ] && grep -q 'no sha256 tool' "$WORK/none.err"; then
    ok "no digest tool at all: refuses to run and says why (rc=$rc_none)"
else
    not_ok "no digest tool at all: expected a loud refusal naming the missing tool (rc=$rc_none)"
fi

# At least ONE positive shape must have been exercised on every host. This gate
# exists to prove the fallback works; a run where every shape skipped proves nothing
# and must not report success.
if [ "$HAVE_SHASUM_SANDBOX" -eq 0 ] && [ "$HAVE_OPENSSL_SANDBOX" -eq 0 ]; then
    not_ok "no positive digest shape could be built on this host — the gate exercised nothing"
fi

# ── §3 the assertions above must be FALSIFIABLE ────────────────────────────
# Both mutants are derived from the real wrapper, so they stay in step with it.
mutant() { # mutant <name> <awk mutation>  -> writes $WORK/<name>/ tree, echoes path
    local name prog dir
    name="$1"
    prog="$2"
    dir="$WORK/$name"
    mkdir -p "$dir"
    for e in "$TREE"/* "$TREE"/.[!.]*; do
        [ -e "$e" ] || continue
        [ "$(basename "$e")" = "install.sh" ] && continue
        ln -s "$e" "$dir/$(basename "$e")"
    done
    awk "$prog" "$TREE/install.sh" > "$dir/install.sh"
    chmod +x "$dir/install.sh"
    printf '%s\n' "$dir"
}

# M1: the pre-fix defect itself — _sha256 pinned to coreutils sha256sum, unconditionally.
M1="$(mutant m1 '/^verify_launcher\(\) \{/ && !done {
        print "_sha256() { sha256sum \"$1\" | awk '\''{print $1}'\''; }"
        done=1
     }
     { print }')"
if grep -q '^_sha256() { sha256sum' "$M1/install.sh"; then
    if verdict "$M1" "$S_MAC"; then
        not_ok "control: the gate ACCEPTED a wrapper pinned to sha256sum-only — its assertions are dead (this is the defect the file exists to catch)"
    else
        ok "control: a sha256sum-only wrapper is REJECTED on the macOS shape"
    fi
else
    not_ok "control: mutation M1 did not apply — the control proves nothing"
fi

# M2: the vacuity shape — a wrapper that FAILS while naming the launcher path in its
# error text. The old substring assertion called this a success.
M2="$WORK/m2"; mkdir -p "$M2"
for e in "$TREE"/* "$TREE"/.[!.]*; do
    [ -e "$e" ] || continue
    [ "$(basename "$e")" = "install.sh" ] && continue
    ln -s "$e" "$M2/$(basename "$e")"
done
cat > "$M2/install.sh" <<'MUT'
#!/bin/sh
echo 'Built on TollGate — Copyright (C) the OpenTollGate contributors. GPL-3.0. See LICENSE and NOTICE.' >&2
echo "ERROR: pinned launcher missing: ${0%/*}/vendor/upstream-install-and-test.sh" >&2
exit 1
MUT
chmod +x "$M2/install.sh"
if verdict "$M2" "$S_MAC"; then
    not_ok "control: the gate ACCEPTED a wrapper that exits 1 while printing the launcher path — the assertion is a substring match, not a success check"
else
    ok "control: a wrapper that fails while naming the launcher path is REJECTED"
fi

say ""
say "pass=${pass} skip=${skipped} fail=${fail}"
[ "$fail" -eq 0 ]
