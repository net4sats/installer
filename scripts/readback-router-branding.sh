#!/bin/sh
# ============================================================================
#  Router read-back: does the router actually carry the brand?
#
#  WHY THIS EXISTS
#  ---------------
#  The brand is READ-OR-DEFAULT everywhere it is consumed: the module's
#  load_brand() falls back to 'tollgate' when nothing supplies a token, and the
#  installer's naming step writes whatever identity it resolved. So an
#  UNDER-BRANDED router — one deployed by this shell but still called
#  TollGate-XXXX — passes every other check silently: it boots, it serves a
#  portal, it takes a payment. Nothing in the deploy says "the brand did not
#  land", because nothing ever asked the router what it is called.
#
#  This is that question, and the only place the answer is asserted.
#
#  It reads four values FROM the router and compares each against the names the
#  brand token implies:
#
#      UCI   tollgate.brand                     == <token>          (the record)
#      UCI   system.@system[0].hostname        == <token>-<CODE>
#      UCI   wireless.<guest-iface>.ssid       == !<Display>-<CODE>
#      UCI   nodogsplash.@nodogsplash[0].gatewayname
#                                              == !<Display>-<CODE> Portal
#
#  and that the ONE device code names all three (the module's one-device-code
#  contract). A router where the code disagrees between names is exactly the
#  bench MT3000 failure: three names, one router.
#
#  ZERO BUSINESS LOGIC. This derives nothing about pricing, feeds, flashing or
#  identity; it re-states the naming contract that upstream already owns so that
#  a deploy can be checked against it. It writes nothing to the router.
#
#  TWO READERS, ONE SET OF ASSERTIONS
#  ----------------------------------
#    --ssh <host>          read the four values off a real router (read-only)
#    --from-fixture <dir>  read the same four values from files, so the
#                          assertions can be falsified on a machine with no
#                          router (tests/shell/test-router-readback.sh)
#
#  The assertions are one function run over whichever reader supplied the
#  values, so a passing fixture run proves the same code that judges a real
#  router. A fixture reader that made its own weaker check would certify
#  nothing — that is the defect class this repository has already paid for.
#
#  Usage:
#      scripts/readback-router-branding.sh --ssh 192.168.8.1
#      scripts/readback-router-branding.sh --from-fixture <dir>
#      scripts/readback-router-branding.sh --ssh 192.168.8.1 --token <id>
#
#  exit 0 = every name matches the brand; 2 = at least one does not.
#
#  TollGate is GPL-3.0. See LICENSE and NOTICE.
# ============================================================================
set -u

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "${SELF_DIR}/.." && pwd)

READER=""
TARGET=""
TOKEN=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --ssh)          READER=ssh;          TARGET="${2:-}"; shift 2 ;;
        --from-fixture) READER=fixture;      TARGET="${2:-}"; shift 2 ;;
        --token)        TOKEN="${2:-}";      shift 2 ;;
        -h|--help)
            printf 'usage: %s (--ssh <host> | --from-fixture <dir>) [--token <id>]\n' "$0"
            exit "${1:+0}" 2>/dev/null || exit 0 ;;
        *)
            printf 'ERROR: unknown argument: %s\n' "$1" >&2
            exit 1 ;;
    esac
done

if [ -z "$READER" ] || [ -z "$TARGET" ]; then
    printf 'ERROR: one of --ssh <host> or --from-fixture <dir> is required.\n' >&2
    exit 1
fi

# The brand token is DATA, never a literal in this file: brand/active is the one
# place the shipped default lives (the same rule install.sh follows). An explicit
# --token overrides it, which is how a non-default brand is checked.
if [ -z "$TOKEN" ]; then
    if [ -f "${ROOT}/brand/active" ]; then
        TOKEN=$(tr -d '\n\r' < "${ROOT}/brand/active")
    fi
fi
if [ -z "$TOKEN" ]; then
    printf 'ERROR: no brand token: pass --token <id>, or run from a clone with brand/active.\n' >&2
    exit 1
fi

# The module's display spelling, reproduced so this tool and the router agree on
# what a brand looks like without sharing code: first character upper-cased, the
# rest as given (module: load_brand -> BRAND_HOSTNAME).
_display() { # _display <token>
    _rest=${1#?}
    printf '%s%s' "$(printf '%s' "${1%"$_rest"}" | tr 'a-z' 'A-Z')" "$_rest"
}
DISPLAY=$(_display "$TOKEN")
TOKEN_LC=$(printf '%s' "$TOKEN" | tr 'A-Z' 'a-z')

# ── readers: each fills BRAND_UCI, HOSTNAME, SSIDS, GATEWAYNAME, DEVICE_CODE ──
read_ssh() { # read_ssh <host>
    # One round trip, tagged lines. Read-only: no uci commit, no service restart.
    _out=$(ssh -o ConnectTimeout=10 -o BatchMode=yes "root@$1" '
        printf "BRAND=%s\n"        "$(uci -q get tollgate.brand 2>/dev/null)"
        printf "HOSTNAME=%s\n"     "$(uci -q get system.@system[0].hostname 2>/dev/null)"
        printf "CODE=%s\n"         "$(uci -q get tollgate.device.code 2>/dev/null)"
        printf "GATEWAYNAME=%s\n"  "$(uci -q get nodogsplash.@nodogsplash[0].gatewayname 2>/dev/null)"
        for i in $(uci -q show wireless 2>/dev/null | sed -n "s/^\(wireless\.[A-Za-z0-9_]*\)=wifi-iface$/\1/p"); do
            [ "$(uci -q get "$i.mode" 2>/dev/null)" = "sta" ] && continue
            s=$(uci -q get "$i.ssid" 2>/dev/null)
            [ -n "$s" ] && printf "SSID=%s\n" "$s"
        done
    ' 2>/dev/null) || {
        printf 'ERROR: could not read from router root@%s (ssh failed, read-only)\n' "$1" >&2
        return 1
    }
    BRAND_UCI=$(printf '%s\n' "$_out" | sed -n 's/^BRAND=//p')
    HOSTNAME=$(printf '%s\n' "$_out" | sed -n 's/^HOSTNAME=//p')
    DEVICE_CODE=$(printf '%s\n' "$_out" | sed -n 's/^CODE=//p')
    GATEWAYNAME=$(printf '%s\n' "$_out" | sed -n 's/^GATEWAYNAME=//p')
    SSIDS=$(printf '%s\n' "$_out" | sed -n 's/^SSID=//p')
    return 0
}

read_fixture() { # read_fixture <dir>
    _d=$1
    [ -d "$_d" ] || { printf 'ERROR: fixture directory does not exist: %s\n' "$_d" >&2; return 1; }
    _f() { [ -f "$_d/$1" ] && cat "$_d/$1" || true; }
    BRAND_UCI=$(_f brand)
    HOSTNAME=$(_f hostname)
    DEVICE_CODE=$(_f device_code)
    GATEWAYNAME=$(_f gatewayname)
    [ -f "$_d/ssids" ] && SSIDS=$(cat "$_d/ssids") || SSIDS=""
    return 0
}

if [ "$READER" = ssh ]; then
    read_ssh "$TARGET" || exit 1
else
    read_fixture "$TARGET" || exit 1
fi

# ── assertions: the ONE place the naming contract is judged ─────────────────
FAIL=0
ok()  { printf 'ok   - %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL - %s\n' "$1" >&2; }

# The device code. It is the anchor for all three names, so if it cannot be read
# the read-back cannot say anything useful — say so rather than passing vacuously.
CODE="$DEVICE_CODE"
if [ -z "$CODE" ]; then
    # Fall back to the code the hostname carries, so a router with no
    # /etc/config/tollgate record still yields a checkable code.
    case "$HOSTNAME" in
        *-[A-Z0-9][A-Z0-9][A-Z0-9][A-Z0-9]) CODE=${HOSTNAME##*-} ;;
    esac
fi
if [ -z "$CODE" ]; then
    bad "no device code: neither tollgate.device.code nor a <name>-XXXX hostname is present — the router is un-named"
    printf '\nRESULT: FAIL — the router carries no readable device identity\n' >&2
    exit 2
fi

WANT_HOST="${TOKEN_LC}-${CODE}"
WANT_SSID="!${DISPLAY}-${CODE}"
WANT_GW="${WANT_SSID} Portal"

# 1. The record. This is the value the plan makes canonical (UCI tollgate.brand),
#    and it is the one the pinned base installer does not yet write — so on a
#    router deployed at the current pin this assertion is the loud one.
if [ "$BRAND_UCI" = "$TOKEN" ]; then
    ok "tollgate.brand == '${TOKEN}'"
else
    bad "tollgate.brand is '${BRAND_UCI:-<unset>}', want '${TOKEN}' — the brand record did not land"
fi

# 2. Hostname, lowercased brand prefix (RFC-1123) + the same code.
if [ "$HOSTNAME" = "$WANT_HOST" ]; then
    ok "hostname == '${WANT_HOST}'"
else
    bad "hostname is '${HOSTNAME:-<unset>}', want '${WANT_HOST}' — router is not named for the brand"
fi

# 3. Captive SSID. The writer emits exactly one such name; require it to be
#    present, and refuse a guest SSID that carries a DIFFERENT brand prefix
#    (the '!TollGate-XXXX' an unbranded deploy leaves behind).
if printf '%s\n' "$SSIDS" | grep -qxF "$WANT_SSID"; then
    ok "captive SSID '${WANT_SSID}' is present"
else
    bad "no captive SSID '${WANT_SSID}'; the router advertises: $(printf '%s' "${SSIDS:-<none>}" | tr '\n' ' ')"
fi

# 4. NDS banner: the SSID with its " Portal" suffix (the module's own shape).
if [ "$GATEWAYNAME" = "$WANT_GW" ]; then
    ok "nodogsplash gatewayname == '${WANT_GW}'"
else
    bad "nodogsplash gatewayname is '${GATEWAYNAME:-<unset>}', want '${WANT_GW}'"
fi

# 5. ONE code names all three. A mismatch here is the three-names-one-router
#    failure, and it is invisible without comparing across the three names.
case "$HOSTNAME" in
    "${TOKEN_LC}-${CODE}") _host_code=$CODE ;;
    *-*)                   _host_code=${HOSTNAME##*-} ;;
    *)                     _host_code="" ;;
esac
case "$WANT_SSID" in
    *"-$CODE") _ssid_code=$CODE ;;
    *)         _ssid_code="" ;;
esac
if [ "$_host_code" = "$CODE" ] && [ "$_ssid_code" = "$CODE" ]; then
    ok "one device code (${CODE}) names the hostname and the captive SSID"
else
    bad "the device code disagrees across names: hostname '${HOSTNAME:-<unset>}', captive SSID '${WANT_SSID}'"
fi

echo
if [ "$FAIL" -eq 0 ]; then
    printf 'RESULT: PASS — the router carries brand %s on every name (code %s)\n' "$TOKEN" "$CODE"
    exit 0
fi
printf 'RESULT: FAIL — %s assertion(s) failed: this router is not branded %s\n' "$FAIL" "$TOKEN" >&2
exit 2
