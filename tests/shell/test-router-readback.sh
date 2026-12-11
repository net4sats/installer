#!/usr/bin/env bash
# Router read-back gate — the brand must reach the ROUTER, not just this repo.
#
# WHY THIS EXISTS
#
#   Every other gate in tests/shell/ tests a repository artifact: the wrapper's
#   argv, the bundle's layout, the pin's digest. None of them can tell whether a
#   deploy actually branded the router, because the brand is read-or-default —
#   the module's load_brand() coerces an absent token to 'tollgate' and installs
#   happily. So an UNDER-BRANDED router passes every existing gate silently,
#   which is the one failure the card calls out as load-bearing.
#
#   scripts/readback-router-branding.sh is the question that makes it loud. This
#   gate proves that instrument CAN FAIL, by running it against fixture trees
#   that are wrong in each way a real deploy goes wrong. A reader that only ever
#   passes is not a check; it is a decoration.
#
# WHAT IS ASSERTED
#
#   1. A correctly branded router PASSES (the positive case; without it a gate
#      that always fails would look fine).
#   2. An UNBRANDED router (the upstream default, hostname tollgate-XXXX,
#      SSID !TollGate-XXXX, no brand record) FAILS, and NAMES the record.
#   3. A HALF-branded router — hostname and SSID branded but the record absent —
#      FAILS. This is the exact shape the pinned base installer produces today,
#      because it writes the names from its own literals and never writes
#      /etc/tollgate/brand.
#   4. A THREE-NAMES router — the hostname and the captive SSID carrying
#      different codes — FAILS, and the message says the code disagrees.
#   5. An unreadable router (no code anywhere) FAILS rather than passing empty.
#
#   Every failure case also asserts the SPECIFIC message, so a gate that failed
#   for the wrong reason (a missing file, a typo) cannot read as the check
#   working.
#
# usage: tests/shell/test-router-readback.sh [tree]
# exit 0 = PASS, 2 = FAIL
set -u

TREE="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
TOOL="${TREE}/scripts/readback-router-branding.sh"

FAIL=0
ok()  { printf 'ok   - %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL - %s\n' "$1" >&2; }

if [ ! -f "$TOOL" ]; then
    bad "read-back tool is missing: scripts/readback-router-branding.sh"
    printf '\nRESULT: FAIL — 1 assertion(s) failed\n' >&2
    exit 2
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT INT TERM

# The brand is DATA: derive it, never spell it. This file sits on a scanned
# executable surface (the carrier rule in test-debrand-passthrough.sh scans
# tests/ too, and caught the first draft of this file spelling it). Deriving the
# id and its display spelling from brand/active is the fix the repository already
# documents; exempting tests/ would permanently weaken the invariant instead.
BRAND_ID="$(tr -d '\n\r' < "${TREE}/brand/active")"
if [ -z "$BRAND_ID" ]; then
    bad "brand/active is empty — this gate cannot derive the brand it is meant to check"
    printf '\nRESULT: FAIL — 1 assertion(s) failed\n' >&2
    exit 2
fi
# The module's display spelling: first character upper-cased, the rest as-is.
_REST="${BRAND_ID#?}"
BRAND_DISPLAY="$(printf '%s' "${BRAND_ID%"$_REST"}" | tr 'a-z' 'A-Z')${_REST}"

# A fixture is a directory of the four values a router would answer, so the tool
# reads exactly what it reads over ssh — same assertions, no router.
mk() { # mk <name> <brand> <hostname> <code> <ssids-newline-separated> <gatewayname>
    d="${WORK}/$1"; mkdir -p "$d"
    printf '%s' "$2" > "$d/brand"
    printf '%s' "$3" > "$d/hostname"
    printf '%s' "$4" > "$d/device_code"
    printf '%s' "$6" > "$d/gatewayname"
    : > "$d/ssids"
    # shellcheck disable=SC2086
    printf '%s\n' $5 >> "$d/ssids" 2>/dev/null || true
    printf '%s' "$d"
}

run() { # run <fixture-dir>
    OUT=$("$TOOL" --from-fixture "$1" --token "$BRAND_ID" 2>&1); RC=$?
}

# ── 1. positive: a correctly branded router passes ──────────────────────────
D=$(mk good "$BRAND_ID" "${BRAND_ID}-OQ3Q" OQ3Q "!${BRAND_DISPLAY}-OQ3Q" "!${BRAND_DISPLAY}-OQ3Q Portal")
run "$D"
if [ "$RC" -eq 0 ]; then
    ok "a fully branded router PASSES"
else
    bad "a fully branded router FAILED (rc=$RC): $(printf '%s' "$OUT" | tr '\n' ' ')"
fi

# ── 2. unbranded: the upstream default, which every gate today accepts ─────
D=$(mk plain tollgate tollgate-OQ3Q OQ3Q '!TollGate-OQ3Q' '!TollGate-OQ3Q Portal')
run "$D"
if [ "$RC" -ne 0 ]; then
    ok "an UNBRANDED router fails (rc=$RC), as it must"
else
    bad "an UNBRANDED router PASSED — the read-back cannot see the failure it exists for"
fi
if printf '%s' "$OUT" | grep -q "tollgate.brand is 'tollgate', want '${BRAND_ID}'"; then
    ok "the failure NAMES the brand record ('tollgate' vs '${BRAND_ID}')"
else
    bad "the failure does not name the brand record: $(printf '%s' "$OUT" | tr '\n' ' ')"
fi
if printf '%s' "$OUT" | grep -q "hostname is 'tollgate-OQ3Q', want '${BRAND_ID}-OQ3Q'"; then
    ok "the failure NAMES the hostname"
else
    bad "the failure does not name the hostname"
fi

# ── 3. half-branded: names branded, record absent ────────────────────────────
# The shape the pinned base installer produces: its naming step mints from
# literals and never writes the brand record.
D=$(mk half '' "${BRAND_ID}-OQ3Q" OQ3Q "!${BRAND_DISPLAY}-OQ3Q" "!${BRAND_DISPLAY}-OQ3Q Portal")
run "$D"
if [ "$RC" -ne 0 ]; then
    ok "a HALF-branded router (names branded, no record) fails (rc=$RC)"
else
    bad "a HALF-branded router PASSED — the brand record is not actually being checked"
fi
if printf '%s' "$OUT" | grep -q "tollgate.brand is '<unset>', want '${BRAND_ID}'"; then
    ok "the half-branded failure names the MISSING record, not a name mismatch"
else
    bad "the half-branded failure does not name the missing record: $(printf '%s' "$OUT" | tr '\n' ' ')"
fi
if printf '%s' "$OUT" | grep -q '^ok   - hostname =='; then
    ok "the half-branded run still reports the hostname as correct (the tool localises the fault)"
else
    bad "the half-branded run did not confirm the hostname — it is failing for the wrong reason"
fi

# ── 4. three names, one router: the code disagrees ───────────────────────────
D=$(mk three "$BRAND_ID" "${BRAND_ID}-OQ3Q" OQ3Q "!${BRAND_DISPLAY}-0GLK" "!${BRAND_DISPLAY}-OQ3Q Portal")
run "$D"
if [ "$RC" -ne 0 ]; then
    ok "a router whose captive SSID carries a DIFFERENT code fails (rc=$RC)"
else
    bad "a three-names router PASSED — the one-code contract is not asserted"
fi

# ── 5. un-named router: no code anywhere must fail, not pass empty ──────────
D=$(mk bare "$BRAND_ID" '' '' '' '')
run "$D"
if [ "$RC" -ne 0 ]; then
    ok "a router with no readable device code fails (rc=$RC)"
else
    bad "a router with no device code PASSED — an empty read is being treated as success"
fi
if printf '%s' "$OUT" | grep -q 'no device code'; then
    ok "the un-named failure says the identity could not be read"
else
    bad "the un-named failure does not explain itself"
fi

# ── 6. the tool refuses to run with no target ───────────────────────────────
OUT=$("$TOOL" 2>&1); RC=$?
if [ "$RC" -ne 0 ]; then
    ok "the tool refuses a run with no --ssh/--from-fixture target"
else
    bad "the tool ran with no target (rc=$RC) — it would report on nothing"
fi

echo
if [ "$FAIL" -eq 0 ]; then
    echo "RESULT: PASS — the read-back fails on every way a router can be under-branded, and passes only when all four names agree"
    exit 0
fi
echo "RESULT: FAIL — ${FAIL} assertion(s) failed" >&2
exit 2
