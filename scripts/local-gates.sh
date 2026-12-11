#!/usr/bin/env bash
# Local gate runner — used during development to run every gate and report.
#
# The tests are BASH, not POSIX: running them under `sh` produces spurious
# failures ("Bad substitution") because several use bash-only constructs. CI
# invokes them with `bash`; so does this runner.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# The release-bundle gate asserts a BUILT artifact, not the tree, so the bundle
# has to exist first. Build it here as well as in CI so a local run and CI run the
# same thing; a gate that silently skips locally is a gate nobody trusts.
#
# Rebuild UNCONDITIONALLY rather than reusing an existing dist/. Reusing it was a
# real hole: dist/ is gitignored, so one left over from an older commit survives
# `git checkout`, and the gate would then validate an artifact the current tree
# never produced. The build script refuses to merge into an existing tree, so the
# old one is removed first — a bundle is a pure function of the tree and must be
# rebuilt from it, always.
RC_BUILD=0
if [ -e dist ]; then
    rm -rf dist || RC_BUILD=1
fi
if [ "$RC_BUILD" -eq 0 ]; then
    bash scripts/build-release-bundle.sh >/dev/null 2>&1 || RC_BUILD=1
fi
printf '%-42s rc=%-2s\n' "build-release-bundle.sh" "$RC_BUILD"

rc_all=$RC_BUILD
for t in tests/shell/test-*.sh; do
    log="$(mktemp)"
    bash "$t" > "$log" 2>&1
    rc=$?
    [ "$rc" -ne 0 ] && rc_all=1
    printf '%-42s rc=%-2s ok=%-3s FAIL=%-2s\n' \
        "$(basename "$t")" "$rc" \
        "$(grep -c '^ok' "$log")" "$(grep -c '^FAIL' "$log")"
    grep '^FAIL' "$log" || true
done

echo
echo "=== live run-time notice (stderr on an introspection mode) ==="
bash install.sh --print-launcher-path 2>&1 >/dev/null | head -3
echo
echo "=== live run: --help reaches upstream ==="
bash install.sh --help 2>&1 | head -4

exit "$rc_all"
