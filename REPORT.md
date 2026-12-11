# REPORT — WP-B `net4sats/installer`: duplicate-dispatch verification + one repair

**Card:** `t_wpb_shell` (board `net4sats-mvp-v2`)
**Dispatched:** "Create `net4sats/installer` (the repo does not exist — 404)"
**Date:** 2026-10-23
**Worktree:** `/home/c03rad0r/worktrees/WP-B-installer-verify`
**Branch:** `worker-base/WP-B-installer-verify` @ `a1b0007f` (pushed, observed)
**PR:** https://github.com/net4sats/installer/pull/9 — CI **pass**

---

## 0. Headline: the dispatch premise is false

The card says the repo does not exist. **It exists**, and has since
2026-10-16T21:03Z — seven days before this dispatch:

```
$ gh api repos/net4sats/installer → created_at 2026-10-16T21:03:38Z, pushed_at 2026-10-20T16:26:01Z
  size 537 KB, license GPL-3.0, default_branch main, 20 commits
$ gh api repos/net4sats/installer/tags → v0.1.0, v0.1.1
$ gh api repos/net4sats/installer/releases → v0.1.1, assets=7
```

The card body was never updated after the 2026-10-16 delivery. So this pass is a
**duplicate-dispatch verification** — independently re-measure every claim, fix
only what is genuinely broken, and record the divergence — not a build-from-scratch.
Declining silently is what causes the same card to be re-queued forever, so the
findings are recorded in the repo (`PROGRESS.md` on the branch).

---

## 1. What I re-verified independently (not quoted from the repo's own report)

I did **not** trust `REPORT.md`'s assertions. Each was re-measured from primary
sources this pass:

### 1.1 The build model — pins are data, never `main`

`pins.tsv` carries all four pins exactly as recorded in
`hermes-orchestration docs/plans/2026-10-16-net4sats-UPSTREAM-PINS.md`:

```
b042a2396425…  felixfelix-bot/tollgate-installer     net4sats-pin/installer-comfast          base
a72a4f6698f7…  felixfelix-bot/tollgate-installer     net4sats-pin/installer-gateway-domain   cherry
049b68918684…  felixfelix-bot/tollgate-installer     net4sats-pin/installer-rebrand-gutter   cherry
41ada96054bd…  felixfelix-bot/tollgate-module-basic-go net4sats-pin/module-ssid-bang         module
```

I re-fetched all three installer pins **from the remote this pass** into a fresh
`/dev/shm` repo — each resolved to the recorded SHA. No tag moved, no pin
re-pointed. `scripts/build-pinned-upstream.sh` refuses to build on a manifest/remote
mismatch, and reads pin names as DATA rather than spelling them.

### 1.2 The independence trap — re-measured, zero assumptions

The plan's VERIFIED TRAP says the three installer pins are mutually independent.
Re-ran `git merge-base --is-ancestor` over **all 6 ordered pairs**:

```
ANCESTOR lines emitted: 0
```

⇒ mutually independent, as claimed. This matters because composing them is a real
cherry-pick, not a fast-forward.

### 1.3 The de-brand default — the property the card singles out

`test-debrand-passthrough.sh`: **21 assertions, 0 FAIL**, including

```
ok   - vendored launcher is BYTE-IDENTICAL to the pinned upstream bytes
ok   - forwarded argv is exactly: bash <launcher> --one --two=three 'four five'
ok   - the brand flag is consumed here, so argv is byte-identical to the no-brand case
ok   - the token containing a space survived argv forwarding verbatim
ok   - no brand literal on any scanned executable surface (13 files)
```

The argv hazard the skill documents is genuinely handled: the brand travels in the
**environment**, not in argv, because upstream's loop ends in
`*) POSITIONAL+=("$1")` and the first positional is the router IP — appending
`--brand foo` would make upstream read `foo` as a **deploy target**.

### 1.4 All gates

```
test-busybox-tr.sh                 rc=0  ok=1   FAIL=0
test-debrand-passthrough.sh        rc=0  ok=21  FAIL=0
test-documented-urls-resolve.sh    rc=0  ok=4   FAIL=0
test-landing-page.sh               rc=0  ok=8   FAIL=0
test-licence-attribution.sh        rc=0  ok=17  FAIL=0
test-macos-shasum.sh               rc=0  ok=2   FAIL=0
test-piped-brand.sh                rc=0  ok=1   FAIL=0
test-piped-descriptor.sh           rc=0  ok=6   FAIL=0   ← added this pass
test-portal-skin-contract.sh       rc=0  ok=9   FAIL=0
test-posix-invocation.sh           rc=0  ok=8   FAIL=0
                                           77 ok, 0 FAIL
shellcheck --severity=error  →  clean
```

> **Harness note worth carrying:** these tests are **bash**, not POSIX. Running
> them under `sh` produces nine spurious failures ("Bad substitution"). I hit that
> first and wasted a cycle on it. `scripts/local-gates.sh` now documents it.

---

## 2. The repair: piped introspection reported a phantom path

### 2.1 The defect

```
$ curl -fsSL https://raw.githubusercontent.com/net4sats/installer/main/install.sh \
    | N4S_REPO_SLUG=net4sats/installer sh -s -- --print-brand-mode
brand=net4sats descriptor=/net4sats.json
```

`/net4sats.json` is a path at the **root of the caller's machine**. When the shell
is piped, `ROOT` is empty so `BRAND_DIR` is `""`, and `${BRAND_DIR}/${BRAND}.json`
collapses. The path does not exist, and it is not what the piped path reads (that
path fetches `brand/active` from `_RAW_BASE`). An operator debugging a failed brand
resolution was pointed at a phantom file — a small bug with a real misdiagnosis cost.

### 2.2 TDD — RED observed before the change

`tests/shell/test-piped-descriptor.sh` was written **first**:

```
RED:   FAIL - piped descriptor is a ragged/absent filesystem path [/net4sats.json]
       pass=3 fail=1     (rc=1)

fix:   7 lines in the mode) branch

GREEN: ok - piped descriptor is anchored to the base the piped path reads […/brand/net4sats.json]
       ok - piped descriptor names brand/net4sats.json
       ok - the reported piped descriptor URL actually RESOLVES to a real descriptor
       ok - control: the piped path still resolves brand=net4sats (fix did not de-brand it)
       ok - control: --brand none over the pipe is still 'brand=none descriptor=none'
       ok - from-disk descriptor is unchanged: the real absolute path under brand/
       pass=6 fail=0     (rc=0)
```

| invocation | before | after |
|---|---|---|
| piped | `descriptor=/net4sats.json` | `descriptor=<base>/brand/net4sats.json` |
| from disk | `…/brand/net4sats.json` | **unchanged** (asserted) |
| `--brand none` | `brand=none descriptor=none` | **unchanged** (asserted) |

The from-disk value is asserted so the fix cannot "solve" the piped case by
degrading the on-disk one.

### 2.3 Proven over the real network, with `main` shown defective alongside

```
--- piped from the FIXED branch ---
brand=net4sats descriptor=https://raw.githubusercontent.com/net4sats/installer/worker-base/WP-B-installer-verify/brand/net4sats.json

--- piped from MAIN (production defect, same run) ---
brand=net4sats descriptor=/net4sats.json
```

### 2.4 The carrier rule caught my own test — and I fixed it the right way

My first draft spelled the brand in an `N4S_REPO_SLUG` default. The gate failed it:

```
FAIL - brand literal on an executable surface: tests/shell/test-piped-descriptor.sh
```

I fixed it by **deriving** the id and slug from `brand/active`, **not** by
exempting `tests/` from the scan. An allowlist entry for `tests/` would permanently
weaken an invariant whose job is to protect source surfaces.

---

## 3. Two gate-coverage gaps closed

### 3.1 The new gate was not in CI

The first PR CI run executed only 4 steps — the new gate was not wired, so it could
never have caught a regression. I made it **hermetic** (defaults the fetch base to
`file://$PWD`, no network; `curl -fsSL` resolves `file://` identically) and added it
as a CI step. GitHub's clean runner now reports:

```
1. Set up job                                                      success
2. Run actions/checkout@v4                                         success
3. de-brand regression (no-brand path byte-identical, argv verbatim) success
4. licence attribution (GPL-3.0 obligations)                        success
5. piped descriptor location is truthful (hermetic, no network)     success  ← new
6. shellcheck (advisory on style, fatal on error)                   success
7. the vendored launcher is the pinned bytes                        success
```

Passing on GitHub's runner is itself the proof of hermeticity.

Hermeticity bought a **stronger** assertion too: the gate now proves the reported
descriptor URL actually **resolves** to a real descriptor file, not merely that the
string looks well-formed.

### 3.2 The local runner under-ran the suite

`scripts/local-gates.sh` ran 2 of the 10 tests by hardcoded name — it had been
silently under-covering as tests were added, and did not exit non-zero. It now
iterates every `tests/shell/test-*.sh`, prints ok/FAIL counts, and exits non-zero.

---

## 4. The load-bearing finding: the brand is INERT at the pin

The card calls the router read-back load-bearing because *"the brand is
read-or-default and never asserted, so an under-branded router passes every other
gate silently."* Verification confirms exactly that, and the cause is upstream:

At the composed base pin `b042a239`:

```
git grep -l 'TOLLGATE_BRAND|TOLLGATE_NO_BRAND' refs/pins/installer-comfast -- '*.go'
  → (no output)                                   # 0 hits

os.Getenv calls in internal/app/deploy.go:
  214: if p := strings.TrimSpace(os.Getenv(credentialFileEnv));  ← the only one

nodeName construction (hardcoded):
  779:  Hostname:    "tollgate-" + code
  858:  "uci -q set nodogsplash.@nodogsplash[0].gatewayname='" + id.SSID + "'"
```

So `TOLLGATE_BRAND` is **forwarded but inert**. Upstream's step 7 *called* "brand"
is hardcoded to upstream's own name — the classic same-named-feature trap. A
shell-only change cannot make the router read `tollgate.brand == net4sats`; that
requires the WP-A' upstream change to the installer's brand step and the module.

**`docs/VALIDATION.md` §3 already discloses this accurately**, unprompted:

> `TOLLGATE_BRAND` is **forwarded and inert**: it is the correct *shape* for the
> brand-write path, but upstream does not yet consume it. […] The **branded** path's
> effect on the *deployed router* … is **not wired end-to-end by this shell** and is
> not claimed. Wiring it is WP-A'.

There is nothing to correct here — the repository understates nothing and
overclaims nothing. I am re-confirming it because it is the finding that decides
whether the card's router read-back criterion can pass at all.

---

## 5. Open finding — release assets are stale (NOT fixed here)

Release **v0.1.1** (2026-10-16T23:59Z) predates **6 commits** on `main`. Measured
this pass by downloading the release assets:

| | v0.1.1 asset | `main` |
|---|---|---|
| `install.sh` | 8043 B | 9524 B |
| `_PIPED_BRAND` occurrences | 0 | 2 |
| portable `_sha256` / `shasum` path | 0 | 2 |
| embedded launcher pin | `7cd397a4…` | `6595640e…` |
| launcher bytes | 39492 B | 39712 B |

Consequence: installing from the **v0.1.1 release assets** still installs
**de-branded** over a pipe (fixed on `main` by `a7169666`) and still **fails on
macOS** (fixed by `1be5b2a6`). The **documented one-liner** points at
`raw.githubusercontent.com/net4sats/installer/main/install.sh`, so the *advertised
command* is correct — only the release artifacts lag.

**I did not cut a release.** The card forbids pushing to `main`, and re-cutting a
release is an operator decision about what version the review club is holding.
Recommendation: after PR #9 merges, cut v0.1.2 from `main` and verify the three
post-tag fixes are present in the assets.

---

## 6. Acceptance criteria — honest status

| Criterion | Status | Evidence / blocker |
|---|---|---|
| Repo exists, tagged, binaries published | **MET** | exists, v0.1.0/v0.1.1 tagged, release with 7 assets — but assets stale (§5) |
| Vanilla OpenWrt deploys using ONLY this + upstream feed | **NOT EXERCISED** | needs hardware; also blocked by §4 |
| Router read-back: `tollgate.brand`, hostname, SSID, NDS gatewayname | **NOT EXERCISED — BLOCKED** | needs hardware **and** the brand is inert upstream (§4). WP-A' is the unblocker |
| Real payment e2e on hardware (Cashu or LN) | **NOT EXERCISED** | needs hardware |
| `curl -sL one-liner \| sh` on clean macOS AND Linux | **PARTIAL** | Linux: exercised live (A–H matrix below). macOS: **not exercised** — no Mac host; the macOS fix is present and unit-gated (`test-macos-shasum.sh`, CI) but not run on real macOS |
| Portal renders net4sats skin, zero app-logic diff | **PARTIAL — as scoped** | admin half shipped as `portal-skin/` overlay, contract-gated (9 assertions); guest portal explicitly out of scope per the card |
| De-brand default not regressed by changes | **MET — PROVEN** | 21 assertions; argv byte-identical with and without a brand |

### Live invocation matrix (Linux, this pass, observed)

| shape | result |
|---|---|
| `bash install.sh --print-brand-mode` | `brand=net4sats descriptor=<abs path>` rc=0 |
| `sh install.sh …` | same, rc=0 |
| `dash install.sh …` | same, rc=0 |
| documented `curl … \| sh` (+slug) | `brand=net4sats`, rc=0 |
| piped **without** slug | fails **loudly**, rc=1, actionable message (not the old silent no-op) |
| piped `--brand none` | `brand=none descriptor=none`, rc=0 |
| `install.sh --help` | reaches **upstream's own** usage text, rc=0 |
| `--print-command --one 'four five'` | argv forwarded verbatim incl. the space |

**Not exercised:** an actual deploy, an actual flash, an actual payment. No router
was touched; no SSH/reboot/power-cycle was performed.

---

## 7. Deliverables on the branch

Commits (both pushed; remote ref observed to equal local HEAD `a1b0007f`):

```
8c2b624e  fix(install): report the TRUTHFUL descriptor location when piped
a1b0007f  test(gates): make the piped-descriptor gate hermetic and wire it into CI
```

Files changed: `install.sh` (+9/−1), `tests/shell/test-piped-descriptor.sh` (new),
`.github/workflows/gates.yml` (+3), `scripts/local-gates.sh` (rewritten),
`PROGRESS.md`, `REPORT.md`.

Zero business logic added. No discovery, SSH/trust, deploy, feed resolution,
flashing, identity derivation or pricing was touched or re-implemented. No pin was
moved. No tag was force-pushed or re-pointed. Nothing was pushed to `main`.

---

## 8. What a follow-up pass should do (in order)

1. Merge PR #9 (CI green, mergeable=MERGEABLE).
2. **Cut v0.1.2 from `main`** and verify the assets carry the 3 post-tag fixes (§5).
3. **WP-A'** — the real unblocker for the card's router read-back: wire the brand
   token through the installer's brand step + the module's UCI record. Until then
   the router cannot report `tollgate.brand == net4sats` no matter what the shell does.
4. Hardware pass: deploy a vanilla OpenWrt router using only this shell + the
   upstream feed, and read back UCI / hostname / SSID / NDS gatewayname **from the
   router** — the assertion that makes under-branding loud.
5. A real macOS box for the clean-macOS leg of the one-liner criterion.
6. Guest-portal branding (separate work package, explicitly out of scope here).

This report is a **snapshot**, and it cannot contain the SHA of the commit that
adds it — the hash does not exist until the commit is written. The commit that
first added this file is `6669715bcad37c3e7878c27c356f25cfe199c2d7`, and the
observed push and CI results recorded in §2a and §2b were added by the commit
immediately after it, once those results had actually happened. No figure in this
report was written ahead of the observation it describes.

---

# Pin re-cut `-3` — fold in upstream `298c8d2` so `§6` can go green

**Card:** `t_9789e7ef` (parent `t_e718b7b0`) · **Date:** 2026-10-26 · **Host:** x280
**Scope:** the base pin the shell builds from, the launcher pin record, `vendor/`,
the digest embedded in `install.sh`, and the docs that describe them. No
`internal/app/*` change — this repository implements no business logic.

Appended rather than replacing the document above: the WP-B report is a dated
record and rewriting it would have destroyed it. Every figure below is an
observation from tool output on this host.

## R1. Result

| Item | Value |
|---|---|
| New tag | `net4sats-pin/installer-comfast-3` → `9efbd13b45406f6189ed00d9cb9a9e62b757a926` |
| Tag kind | lightweight (`git cat-file -t` = `commit`), same as the other four pins |
| Base | `336f51c` (= `installer-comfast-2`) + **one** cherry-pick of upstream `298c8d2`, picked with `-x` so the origin is recorded |
| Files the pick touched | `install-and-test.sh`, `tests/shell/test-launcher-platform-detection.sh` |
| Launcher digest | `4e97751a19e5dc1e3e89adcd5871eeeca10da64177da10c75ad9aa60724e9183` |
| Old tags | `installer-comfast` → `b042a23`, `installer-comfast-2` → `336f51c` — **not moved** (`git ls-remote` before/after; the two listings differ only by the added `-3` row) |
| Gate | `scripts/build-pinned-upstream.sh` **exit 0**, `§6` green (R4) |

The pick is faithful, not merely conflict-free: `git patch-id --stable` on
`9efbd13 -- install-and-test.sh` and on `298c8d2 -- install-and-test.sh` returns
the **same** id, `c66d01e5a18735aa8250040dd610cc3c30999354`. The tag's launcher
carries `tr 'A-Z' 'a-z'` (grep count 1) and no longer the character-class form.

`298c8d2` is **not** an ancestor of the new tag, and that is correct: the tag is a
cherry-pick onto the pin lineage, not a merge of upstream `main`. "The sha comes
from a tree containing `298c8d2`" holds by content and patch-id, not by ancestry —
claiming ancestry would be false.

## R2. Why it was needed — and one inherited claim corrected

`§6` compares three digests; on `-2` they could never agree:

```
pinned tree : 7cd397a4102dd9cc…   (-2's install-and-test.sh)
pin record  : 6595640e29e439c6…
vendored    : 6595640e29e439c6…
```

The shell vendored the busybox-`tr` fix **itself** in `93a0ce4` (2026-10-20);
upstream shipped its own version as `298c8d2` (2026-10-24, PR #154) after every pin
tag had been cut. Same *fix*, different *bytes* — each commit carries a different
comment block — so the digests could never match, and re-recording `vendor/` alone
could not have closed `§6` honestly, because the composed tree did not contain the
fix at all.

**Corrected:** the parent card describes the delta as "exactly that one hunk"
(`tr '[:upper:]'…` → `tr 'A-Z'…`). Measured here, the two files differ in that hunk
**plus its comment**: 4 comment lines on the pinned side vs 3 on the vendored side,
with different wording. Semantically one line; by bytes (what `§6` compares) not.
That is precisely why only folding the upstream commit in could close the gate.

## R3. Changes in this commit

| File | Change |
|---|---|
| `pins.tsv` | base row → `-3`; new "WHY THE BASE PIN IS NOW SUFFIXED -3" note (the `-2` note stays — it still explains that re-cut) |
| `docs/PINS.md` | pins table → `-3`; new "Why the base pin is now `-3`"; merge-base table → `336f51c`; recipe uses `-3`; **new `-3` observed-result block** (verbatim gate output); `-2` block kept and marked historical; the "resolution is a separate re-cut" paragraph now says it was done |
| `docs/VALIDATION.md` | both dated notes record the `-2` **and** `-3` re-cuts |
| `scripts/upstream-launcher.sha256` | → `4e97751a…` |
| `vendor/upstream-install-and-test.sh` | **verbatim upstream bytes** from the `-3` tag |
| `install.sh` | `LAUNCHER_SHA_EMBEDDED` → `4e97751a…`; comment now names the test that actually enforces it |
| `tests/shell/test-debrand-passthrough.sh` | **new §A assertion**: the digest embedded in `install.sh` must equal the pin record |
| `README.md` | the example mismatch message shows the current digest prefix |
| `scripts/build-pinned-upstream.sh` | comment only: §4's mint-copy cargo described as inherited from `-2` |

Why the new assertion: `install.sh`'s own comment claimed the embedded digest is
"asserted equal to the file's by `tests/shell/test-posix-invocation.sh`". No such
assertion existed (`grep -n EMBEDDED tests/shell/*.sh` → nothing). A re-record that
updated the sha file and `vendor/` but missed the constant would therefore ship a
**broken documented one-liner** with every existing gate green — on this branch it
does exactly that, which is how the gap surfaced. The check was falsified before
being trusted: with the constant set back to `6595640e…` the gate fails

```
FAIL - embedded launcher digest differs from the pin record: embedded=6595640e29e439c6… pin=4e97751a19e5dc1e…
RESULT: FAIL — 1 assertion(s) failed          (rc=2)
```

and passes with the correct value.

## R4. Gate output — literal (`evidence/build-pinned-upstream-pin3-FINAL.log`)

```
== 0. every pinned tag still resolves to its recorded commit on the remote
ok   - pin net4sats-pin/installer-comfast-3 == 9efbd13b4540… on felixfelix-bot/tollgate-installer (role=base)
ok   - pin net4sats-pin/installer-gateway-domain == a72a4f6698f7… on felixfelix-bot/tollgate-installer (role=cherry)
ok   - pin net4sats-pin/installer-rebrand-gutter == 049b68918684… on felixfelix-bot/tollgate-installer (role=cherry)
ok   - pin net4sats-pin/module-ssid-bang == 41ada96054bd… on felixfelix-bot/tollgate-module-basic-go (role=module)

== 1. cold fetch (this is the shell's own cold path: the repository starts empty)
ok   - fetched refs/pins/net4sats-pin/installer-comfast-3 -> 9efbd13b4540…
ok   - fetched refs/pins/net4sats-pin/installer-gateway-domain -> a72a4f6698f7…
ok   - fetched refs/pins/net4sats-pin/installer-rebrand-gutter -> 049b68918684…

== 2. the installer pins are mutually independent (neither direction contains the other)
ok   - net4sats-pin/installer-comfast-3 is not an ancestor of net4sats-pin/installer-gateway-domain
ok   - net4sats-pin/installer-comfast-3 is not an ancestor of net4sats-pin/installer-rebrand-gutter
       net4sats-pin/installer-comfast-3           base=336f51c
ok   - net4sats-pin/installer-gateway-domain is not an ancestor of net4sats-pin/installer-comfast-3
ok   - net4sats-pin/installer-gateway-domain is not an ancestor of net4sats-pin/installer-rebrand-gutter
       net4sats-pin/installer-gateway-domain      base=346e473
ok   - net4sats-pin/installer-rebrand-gutter is not an ancestor of net4sats-pin/installer-comfast-3
ok   - net4sats-pin/installer-rebrand-gutter is not an ancestor of net4sats-pin/installer-gateway-domain
       net4sats-pin/installer-rebrand-gutter      base=b26c2b9

== 3. compose all installer pins onto release/pinned-upstream
ok   - based on net4sats-pin/installer-comfast-3 (9efbd13b4540)
ok   - cherry-picked 346e47362147..refs/pins/net4sats-pin/installer-gateway-domain -> bd301431be37
ok   - cherry-picked b26c2b96aa18..refs/pins/net4sats-pin/installer-rebrand-gutter -> 5184f6f84e2d

== 4. the composed tree still carries every pinned fix
ok   - gatewaydomainname re-arm ABSENT from internal/app/deploy.go (want 0, got 0)
ok   - cf-wr632ax present in internal/app/images.go (want >0, got 5)
ok   - the rebrand-literal gutter test is present in the composed tree (1 file)
ok   - no vendor-specific mint copy / DLEQ narrative in internal/app (want 0 files, got 0)
ok   - the mint selector hint is the neutral one-liner (1 occurrence)
ok   - the mint-copy regression guards are present in the composed tree

== 5. go build + go test on the composed tree
ok   - go build ./... exit 0
ok   - go test ./... -count=1 exit 0 — whole suite green
       ok  github.com/OpenTollGate/tollgate-installer/internal/app  39.442s

== 6. vendored launcher == the launcher in the composed pinned tree
       pinned tree : 4e97751a19e5dc1e3e89adcd5871eeeca10da64177da10c75ad9aa60724e9183
       pin record  : 4e97751a19e5dc1e3e89adcd5871eeeca10da64177da10c75ad9aa60724e9183
       vendored    : 4e97751a19e5dc1e3e89adcd5871eeeca10da64177da10c75ad9aa60724e9183
ok   - all three agree — the vendored launcher IS the pinned tree's launcher

== result
PASS — composed 5184f6f84e2d8a8b0e30d65484db3179b3344ffb from 3 independent pins; all fixes present; build+test green; launcher verified
```

`§4`'s cargo assertions are byte-for-byte the ones `d876129` added — none was
weakened; only the comment above them changed.

Re-run once more at the pushed PR head (`31a3bac`, the report-only follow-up) to
confirm the tree that CI sees is the tree that was gated: **exit 0**, same `§0`–`§6`
results, `PASS — composed 4108aa1797c366f8… from 3 independent pins`
(`evidence/build-pinned-upstream-31a3bac.log`). The composed commit sha differs
between runs because cherry-pick commits carry a fresh timestamp; every assertion,
digest and test result is identical.

## R5. The shell suite and the two product gates

| Gate | Result |
|---|---|
| `tests/shell/test-debrand-passthrough.sh` | **PASS**, rc=0 — no-brand path byte-identical, argv verbatim, all three digest copies agree |
| `tests/shell/test-licence-attribution.sh` | **PASS**, rc=0 — GPL-3.0 verbatim, upstream copyright intact, attribution visible at run time |
| `tests/shell/test-busybox-tr.sh` | PASS — busybox `tr` yields `linux-arm64` |
| `tests/shell/test-documented-urls-resolve.sh` | PASS |
| `tests/shell/test-landing-page.sh` | PASS |
| `tests/shell/test-macos-shasum.sh` | PASS |
| `tests/shell/test-piped-brand.sh` | PASS |
| `tests/shell/test-portal-skin-contract.sh` | PASS |
| `tests/shell/test-posix-invocation.sh` | PASS **with `N4S_REPO_URL` pointed at a local server** (7/7); FAIL 3/7 against the default GitHub base — see R6 |
| `shellcheck --severity=error install.sh scripts/*.sh tests/shell/*.sh` | rc=0 |

Inside the composed tree: `tests/shell/test-launcher-platform-detection.sh` PASS
including its new busybox case, and `tests/shell/test-rebrand-literal-gutter.sh`
PASS.

The busybox behaviour the pin exists to fix was observed both ways on the same
test file: RED on `336f51c` (`Detected platform: Linlx-arm64`, rc=2) and GREEN on
`-3` (`linux-arm64`, rc=0). That is a real RED→GREEN, not an assertion that only
ever passes.

## R6. Limits — stated, not papered over

- **Nothing was pushed to `net4sats/installer`'s `main`** (hard rule). The change
  is branch `pin3/fold-in-298c8d2` → **PR
  https://github.com/net4sats/installer/pull/11**, OPEN, `MERGEABLE`,
  `mergeStateStatus: CLEAN`, both `shell-gates` checks `pass` (run ids
  40349063815 / 40349083835), left unmerged. PR #10 (the `-2` pin) is still OPEN
  and independent of this one.
- **The `-3` tag is a tag, not an upstream PR.** `298c8d2` is already in upstream
  `main` (merged as PR #154), so there is nothing to upstream-propose; the pin
  simply predates it.
- **`test-posix-invocation.sh` fails on any branch** because its piped cases fetch
  from the default GitHub base (`raw.githubusercontent.com/net4sats/installer/main`)
  and compare those remote bytes with the local pin. Measured: default base → 3
  FAIL with `got 6595640e…`; `N4S_REPO_URL=http://127.0.0.1:8765` serving the
  worktree → 7/7 PASS. The pre-change tree (`d876129`) passes the default-base run
  only because its pin happens to equal what `main` serves today — the test is
  remote-coupled, not pin-coupled. Property of the test, not of this change; noted
  rather than hidden.
- **The composed Go suite contains a LIVE test** (`TestLivePackageDigestRejects…`)
  that cross-checks the feed's `SHA256SUMS` against `api.github.com`. Anonymous
  quota on this host was exhausted mid-run (`rate_limit` → `remaining: 0`), which
  made it fail *in isolation* — and the gate, correctly, calls that a real failure.
  With `TOLLGATE_GITHUB_TOKEN` set (the token only raises the rate limit;
  `pkgverify.go`: "it is never required for a public release") the same tree is
  green — R4 is that run. Both runs are kept in `evidence/`.
- No router, no binary download, no portal work: out of scope for this card.

---

# 2026-12-11 — run 1543: recovered a crashed pass, fixed three build-path defects

**Card:** `t_wpb_shell` · **Branch:** `worker-base/WP-B-release-bundle` @ `30a1013`
(pushed, observed) · **PR:** https://github.com/net4sats/installer/pull/20 (OPEN,
MERGEABLE, CI `shell-gates` pass)

Appended rather than replacing: the sections above are dated records and rewriting them
would destroy them.

## 0. The card's premise is stale

The card still says *"Create `net4sats/installer` (the repo does not exist — 404)"*. It
exists and has since 2026-10-16T21:03Z, with tags and a release. Re-measured from the API
this run. This is the third dispatch against a repo that is already built.

## 1. What this pass was

Recovering the previous run's uncommitted work after it was OOM-killed mid-flight,
mid-way through a macOS-portability change. The uncommitted diff **did not build**. This
pass fixed it, strengthened the gate, pushed, and verified CI.

## 2. De-brand: proven by identity, not by assertion

```
$ git diff origin/main..HEAD --name-only
.github/workflows/gates.yml
.gitignore
README.md
docs/VALIDATION.md
scripts/build-release-bundle.sh
scripts/local-gates.sh
tests/shell/test-release-bundle.sh

$ git diff origin/main..HEAD -- install.sh      # (empty)
$ git show origin/main:install.sh | sha256sum
ab869c393f806371d98f687fc5de126a785c315538d35488a9da96ad5f634606  -
$ sha256sum install.sh
ab869c393f806371d98f687fc5de126a785c315538d35488a9da96ad5f634606  install.sh
```

`install.sh`, `brand/active`, `vendor/upstream-install-and-test.sh`,
`scripts/upstream-launcher.sha256` and `pins.tsv` are untouched — never in the diff. The
de-brand gate still passes, 22 assertions, rc=0.

## 3. Three defects fixed (each with a RED observed first)

### 3.1 The bundle build could not run on macOS

`sha256sum`, `sha256sum -c` and `find -print0 | sort -z | xargs -0` are all unavailable on
a stock Mac, on a repo that declares macOS a supported dev host
(`tests/shell/test-macos-shasum.sh` exists for exactly this reason). Fixed with
`install.sh`'s own `sha256sum` → `shasum` → `openssl` ladder and an explicit
`LC_ALL=C sort` + `while read` manifest loop.

### 3.2 The newline-in-filename guard was wrong twice, in opposite directions

| Form | Clean tree | Poisoned tree | Verdict |
|---|---|---|---|
| `case "$_files" in *"<newline>"*)` | **fires** | fires | wrong — `$_files` is the newline-**separated** list; matched the separators. Blocked **every** build. |
| `find` line-count vs entry-count | clean | **clean** | wrong — a poisoned name adds a line but so does the next entry. Never fires. |

Observed against the real script:

```
ERROR: a shipped path contains a newline — cannot be represented in SHA256SUMS
build rc=1
```

Fixed by asking `find` for the poisoned name directly, measured `clean` / `CAUGHT`.

### 3.3 The identity assertion covered only `install.sh`

A bundle could ship an older vendored launcher **and the older pin that matches it** and
pass — the two agree with each other and with nothing else. The launcher is the only file
that executes. Now every shipped file is compared to the tree at the same relative path.

## 4. Gate strengthened 18 → 22 assertions, and the new ones were falsified

The newline control is asserted in four directions: no false positive on a clean tree, a
true positive on a poisoned name, the script still contains the detector, and the blanket
`case` pattern has not returned. Reverting the guard in a copy of the script makes the
drift assertions RED:

```
FAIL - the build script's newline detector has drifted from the one this gate asserts
FAIL - the build script re-introduced the blanket case-pattern guard — it fires on EVERY bundle
```

An independent probe suite (written separately from the repo's gate) also verified C1–C4.
Its first cut **false-positived** on `sort -z` by matching the *comments* explaining why
`sort -z` is not used — the same class of defect as the guard that fired on clean trees.
Recorded rather than quietly fixed.

## 5. Gates, observed

```
build-release-bundle.sh                    rc=0
test-debrand-passthrough.sh                rc=0  ok=22  FAIL=0
test-licence-attribution.sh                rc=0  ok=22  FAIL=0
test-release-bundle.sh                     rc=0  ok=22  FAIL=0
  … all 13 gates rc=0
shellcheck --severity=error …              rc=0
```

CI at the pushed head `30a1013`: `shell-gates` **pass** on both the push run
(48698008466) and the pull_request run (48698014201).

## 6. The blocker, re-measured: the brand seam upstream is dead code

```
upstream main = 866608bc91df80ef1c53dc9354abbdbf39998a65
  os.Getenv("TOLLGATE_BRAND")  → 0 hits
  TOLLGATE_BRAND               → 1 hit, a comment
  SetBrandToken                → definition + test only
  brandTokenCommands           → definition + test only
  brandedDeviceIdentity        → definition + test only
  brandedHTML                  → definition + test only

base pin = 9efbd13b45406f6189ed00d9cb9a9e62b757a926
  /etc/tollgate/brand          → 0 hits
  TOLLGATE_BRAND               → 0 hits
```

The merged seam is callable-but-uncalled; `brand_assets.go:106`'s comment describes a flag
and an env read that do not exist. The card's router read-back therefore **cannot pass by
any change in this repository** — it needs WP-A' upstream. Recorded, not worked around.

## 7. Limits

- **No release cut.** v0.1.1's published assets are still the broken ones.
- **No router touched.** No SSH, flash, deploy or payment.
- **No macOS host here** — the fix is portability by construction, not a Mac run.
- **PR #20 is OPEN.** Nothing pushed to `main`.

## 8. Next, in order

1. WP-A' (upstream brand wiring) — the single blocker.
2. Merge PR #20, cut v0.1.2, verify the published assets run and resolve `brand=net4sats`.
3. Hardware read-back on a vanilla OpenWrt router.
4. A real Mac for the macOS leg.
5. Guest portal (separate work package).

---

# 2026-12-11 — run 1545: the previous pass's new control was vacuous

**Card:** `t_wpb_shell` · **Branch:** `worker-base/WP-B-release-bundle` · **PR:**
https://github.com/net4sats/installer/pull/20

This pass recovered the uncommitted tail of run 1543 (it was OOM-killed mid-write),
verified it, and found that one of the two controls it added **could not fail**.

## 1. What run 1543 left uncommitted

Two real hardening changes, both sound:

- `build-release-bundle.sh` refuses shipped names containing a **backslash**, not just a
  newline. Sound: measured on this host, a bundle shipping `brand/assets/back\slash.png`
  produces a `SHA256SUMS` line GNU `sha256sum -c` reports as *"1 line is improperly
  formatted"* and **skips** — while still exiting **0**. Tampering with that file then
  still verified clean at rc=0. A release whose own verifier skips one of its files.
- `test-release-bundle.sh` no longer exempts bundle files that have no counterpart in the
  tree. Sound: the old `[ -f "${TREE}/${rel}" ] || continue` made the "byte-identical"
  assertion vacuous for every foreign file.

## 2. The defect this pass found: control (c) was unfalsifiable

Run 1543's step (c) asserted the backslash refusal like this:

```
printf 'x\n' > "${_scratch}/tree/brand/assets/back\\slash.png"
if bash …build-release-bundle.sh "${_scratch}/out-bslash" …; then
    bad "…ships a backslash filename…"
elif grep -qi 'backslash' "${_scratch}/bslash.log"; then     # ← passes either way
    ok  "…REFUSES a backslash filename…"
```

Two independent reasons it always passed:

1. **Shared, already-poisoned tree.** Step (b) had just written a *newline* filename into
   the same `${_scratch}/tree`. The builder therefore aborted on the newline before it
   ever looked at the backslash.
2. **The message matches both poisons.** The guard's message is *"a shipped path contains
   a newline **or backslash**"*, so `grep -qi 'backslash'` matched the newline failure.
   The `else bad "…unrelated reason"` branch was dead code.

**Measured, not reasoned:** deleting the backslash detector from
`build-release-bundle.sh` entirely (`find . -type f -name "*${NL}*"`, backslash clause
removed) and re-running the gate gave `ok - …REFUSES a backslash filename`, RESULT: PASS.
The control certified the opposite of the truth.

This is the same class of defect the file's own comment warns about — *"a control that
only re-implements the detector can also certify dead code"* — reintroduced by the fix
for it. Recorded because it is exactly how a green gate lies.

## 3. Fix, with RED observed first

`stage_tree()` now stages a **fresh minimal tree per step**, so no step can be decided by
a sibling's poison, and each step asserts its own message. Then, against the builder with
the backslash clause still deleted:

```
ok   - control: the builder SUCCEEDS on a clean tree (the guard has no false positive)
ok   - control: the builder REFUSES a newline filename, with a message naming the reason
FAIL - control: the builder ships a backslash filename, which sha256sum -c skips silently while exiting 0
RESULT: FAIL — 1 assertion(s) failed
```

RED observed at the mutated builder. With the real builder restored, the same gate:

```
test-release-bundle.sh    rc=0  ok=24  FAIL=0
```

## 4. Both new controls mutation-tested

| Detector removed | Control that must go red | Observed |
|---|---|---|
| backslash clause in `find` | "REFUSES a backslash filename" | **RED**, then GREEN restored |
| `FOREIGN=` accumulation | "identity check REJECTS a bundle-only file" | **RED**, then GREEN restored |

The foreign-file mutation was checked the same way: reverting `FOREIGN="${FOREIGN} ${rel}"`
to `continue` in a scratch copy produced
`FAIL - control: the identity check PASSED a bundle carrying a file the tree does not have`.

## 5. Full gate run, observed

```
build-release-bundle.sh                      rc=0
test-busybox-tr.sh                           rc=0  ok=1   FAIL=0
test-debrand-passthrough.sh                  rc=0  ok=22  FAIL=0
test-documented-urls-resolve.sh              rc=0  ok=4   FAIL=0
test-landing-page.sh                         rc=0  ok=8   FAIL=0
test-licence-attribution.sh                  rc=0  ok=22  FAIL=0
test-macos-shasum.sh                         rc=0  ok=2   FAIL=0
test-piped-brand.sh                          rc=0  ok=1   FAIL=0
test-piped-descriptor.sh                     rc=0  ok=6   FAIL=0
test-portal-feature-guard.sh                 rc=0  ok=10  FAIL=0
test-portal-skin-contract.sh                 rc=0  ok=9   FAIL=0
test-posix-invocation.sh                     rc=0  ok=8   FAIL=0
test-release-bundle.sh                       rc=0  ok=25  FAIL=0
```

## 6. De-brand default still byte-identical

`install.sh` is not in the branch diff and hashes identically to `origin/main`:

```
$ git diff origin/main..HEAD -- install.sh        # (empty)
ab869c393f806371d98f687fc5de126a785c315538d35488a9da96ad5f634606  install.sh
ab869c393f806371d98f687fc5de126a785c315538d35488a9da96ad5f634606  (origin/main:install.sh)
```

The 22-assertion de-brand passthrough gate is green. Unbranded behaviour is unchanged.

## 7. Limits (unchanged)

- **No release cut.** v0.1.1's assets are still the stale ones; that is an operator call.
- **No router, no payment, no macOS host.** Not exercised.
- **PR #20 is OPEN.** Nothing pushed to `main`.
- The card's headline premise ("repo does not exist — 404") remains wrong; the repo has
  existed since 2026-10-16. Third dispatch against it.

---

# 2026-12-11 — run 1545, part 2: the cold review's three findings, closed

**Head at the time of writing:** `3e5cadb` (pushed, observed), PR #20.

A cold cross-family review of `30a1013` (independent model family, its own scratch
copies, no write access to the worktree — full text in
`cache/scratch/review/REVIEW-KIMI.md`) returned **REQUEST CHANGES** with three findings.
All three were real. What follows is what each one was and what closed it.

## Finding 1 [MAJOR] — the universal byte-identity claim was false

The reviewer added four different bundle-only files (a brand asset, `LICENSE.old`,
`vendor/old-launcher.sh`, an arbitrary `.txt`), regenerated a valid `SHA256SUMS` each
time, and got rc=0 with `every bundled file is byte-identical` printed.

The exemption had already been narrowed in this run (`5eac679`): only the root
`SHA256SUMS` is exempt, any other bundle file with no tree counterpart now fails. But
reproducing the reviewer's fixture showed a **second, independent** defect was left:

```
FAIL - bundle ships file(s) with no counterpart in the tree: LICENSE.old brand/assets/stale.png …
ok   - every bundled file is byte-identical to the tree's (no stale release copy)
RESULT: FAIL — 1 assertion(s) failed
```

The run both rejected the file and claimed every file was identical. The claim was true
of the files the loop compared and silent about the one it had skipped — a reader has to
notice the FAIL above it and know which files the `ok` covers.

Closed in `3e5cadb`: the claim is emitted only when the bundle is exactly the tree plus
the root manifest. A new control pins its **absence** — a foreign-file bundle that still
prints the claim fails:

```
RED (suppression neutered: `elif [ -n "$FOREIGN" ]` -> `elif false`)
  FAIL - control: a bundle with a foreign file still printed 'every bundled file is
         byte-identical' — the claim covers files the loop skipped
GREEN (real code)                                     rc=0  ok=25  FAIL=0
```

## Finding 2 [MINOR] — the newline control tested source text, not behaviour

This one was already closed by `5eac679` before the review landed: the control now runs
the **real builder** against a freshly staged scratch tree per step, and the backslash
step has its own tree rather than inheriting the newline poison. The reviewer's exact
critique — "inert detector code keeps every grep assertion green" — is what motivated
that change; it was reproduced as RED and then fixed. Cross-checked in this pass by
deleting the backslash clause and re-running (§2 above).

## Finding 3 [MINOR] — two documentation errors

Both real, both fixed in `3e5cadb`:

- `docs/VALIDATION.md` §9.1 cited `main` at `9b9defe` as the tree carrying the
  non-portable builder. `git show 9b9defe:scripts/build-release-bundle.sh` exits **128**
  — the file is not in that commit. It arrived in `f8fe4cf`. The defect was real; the
  attribution was not. §9.1 now cites `f8fe4cf` and says so.
- §9.6 recorded `13/13` and `20 ok / 0 FAIL`. Ambiguous (13 lines = 1 build + 12 tests)
  and stale (the gate is now 25 assertions). Both corrected with the arithmetic shown.

## What the review verified independently (not taken on trust)

- Fallback ladder: builds with `sha256sum` absent, and with only `openssl`, both rc=0 and
  produced manifests that verified under an independent `sha256sum -c`. No digest tool →
  rc=1, loud.
- `cd dist && sha256sum -c SHA256SUMS` → 0, all entries OK, every path relative.
- `local-gates.sh` deletes a pre-existing `dist/` and an injected failing test propagates
  to a non-zero runner exit.
- De-brand: `install.sh`, launcher, pin and brand blobs identical between base and HEAD;
  22-assertion gate green; explicit `--brand none --print-command` probe preserved argv.

## Still not verified by anyone

- **No macOS host.** Fallback branches exercised on Linux with restricted PATHs; Apple
  grep/regex source inspected for the `\s` pattern. That is not a Mac run.
- **No router, no deploy, no payment.** Out of scope for this card as written, and the
  router read-back remains blocked upstream (§6 of the prior section).
- **No release cut.** v0.1.1's assets are still stale.

## Gate state at `3e5cadb`

```
build-release-bundle.sh       rc=0
test-release-bundle.sh        rc=0  ok=25  FAIL=0
… all 12 test scripts         rc=0
shellcheck --severity=error   rc=0
CI shell-gates (push + PR)    SUCCESS, both runs on this head
```

---

# 2026-12-11 — run 1545, part 3: a second cold review found the same class again

**Head:** `c3265f6` (pushed, observed), PR #20. CI `shell-gates` SUCCESS on the push
and the pull_request run; mergeable, mergeStateStatus CLEAN.

A **second, independent** cold review (`worker-reviewer-glm`, a different model family
from the first reviewer, its own scratch tree, no write access) ran the full mutation
matrix. It confirmed the three earlier findings were genuinely closed — then found a
**fourth instance of the same defect class**, plus two smaller ones. All were real.

## Finding 4 [MAJOR] — the completeness control never ran the completeness check

This is the sharpest finding of the three rounds, because it is the control that
replaced an earlier control which failed for the same reason.

Measured by the reviewer, and reproduced here:

```
bundle whose SHA256SUMS omits pins.tsv (a real shipped file)
  + real gate                                 -> FAIL - SHA256SUMS omits: pins.tsv
  + gate with `if ! manifest_lists` -> `if false`
                                              -> RESULT: PASS — the published
                                                 bundle runs from its own
                                                 directory, branded, and verifies
```

No control in the gate noticed. The old control built its own two-line manifest and
checked it with its own `grep " $f\$"` loop — it exercised a copy of the logic, never
the assertion, so it could not observe that assertion dying.

Fixed the same way the identity control already worked: re-invoke the whole gate on a
bundle with a deliberately omitted entry. RED at the neutered gate:

```
FAIL - control: the gate PASSED a bundle whose SHA256SUMS omits a shipped file —
       the completeness assertion is dead or vacuous
```

## Finding 5 [MINOR] — the bundle's entry point was not executable

`install.sh` was shipped `0644` while README documents `./install.sh <IP> <PW>
<LN-ADDRESS>`. A customer who unpacks the release and runs it that way gets
*permission denied*. `sh ./install.sh` and `curl | sh` both work, which is precisely
why nothing caught it. Builder now installs `0755`; an assertion pins it, RED observed
by reverting to `0644`:

```
FAIL - bundle's install.sh is NOT executable — './install.sh' from README would
       fail with permission denied
```

## Finding 6 [MINOR] — §9.3 described assertions the gate no longer has

`docs/VALIDATION.md` §9.3 still listed the two source-text assertions removed by
`5eac679`, crediting the gate with checks it does not carry. Rewritten to describe the
behavioural controls and to record that both text-based forms were falsified.

## The pattern, stated plainly

Three rounds, four defects, one cause: **a control that re-implements or greps the
detector instead of executing it can certify dead code.** Each instance passed a gate
that printed green while the guarded property was absent:

| Round | Control | Passed with | What was actually broken |
|---|---|---|---|
| 1 | backslash refusal | detector deleted | shared poisoned tree + message matched both poisons |
| 2 | byte-identity claim | foreign files skipped | universal claim covered only compared files |
| 3 | manifest completeness | `manifest_lists` neutered | control re-implemented the check inline |
| 3 | exec bit | — (no assertion existed) | documented `./install.sh` failed |

Every one is now a control that invokes the real code path and asserts the message
names the specific poison.

## Gate state at `c3265f6`

```
build-release-bundle.sh       rc=0
test-release-bundle.sh        rc=0  ok=26  FAIL=0
… all 12 test scripts         rc=0
shellcheck --severity=error   rc=0
CI shell-gates (push + PR)    SUCCESS, both runs on this head
```

De-brand unchanged: `install.sh` hashes `ab869c39…`, identical to `origin/main`; the
22-assertion passthrough gate is green.

## Honest limits, again

- **No macOS host, no router, no payment, no release cut.** Unchanged.
- The reviewer could not reach a final write-up in one pass: the provider (z.ai/GLM)
  returned HTTP 503 "all providers exhausted" after ~52 minutes of tool work. The
  mutations above were extracted from its transcript; I re-ran the decisive ones
  myself to confirm them rather than take its word. Say so if this matters for the
  PR record: the review is *evidenced by reproduced measurement*, not by a signed
  report.

---

# 2026-12-11 — run 1546: four gate defects, one of which was corrupting the tree

**Card:** `t_wpb_shell` · **Branch:** `worker-base/WP-B-release-bundle` ·
**PR:** https://github.com/net4sats/installer/pull/20

Appended rather than replacing. The sections above are dated records; rewriting them
would destroy the evidence that these gates were green while being wrong.

## 0. What this pass changed, in one line

`install.sh` was already correct. **Four of the gates that claim to prove it were
not.** All four are fixed, each with a RED observed first; CI now runs all 12 gates
instead of 4; the de-brand invariant is untouched (`install.sh` byte-identical to
`main`).

## 1. The dispatch premise is still stale

The card says *"Create `net4sats/installer` (the repo does not exist — 404)"*. It was
created 2026-10-16T21:03Z. Re-measured from the API this run. Fourth dispatch against
a repo that already exists.

## 2. Defect A — the macOS gate certified a failed install

The card names "installs on a clean macOS" as an acceptance criterion. That criterion
rests on `tests/shell/test-macos-shasum.sh`, whose success assertion was

```sh
OUT="$(… bash ./install.sh --print-launcher-path 2>&1 || true)"
if printf '%s' "$OUT" | grep -q 'vendor/upstream-install-and-test.sh'; then ok …
```

`install.sh`'s **failure** messages name that same path, and `|| true` erased the exit
status. So the assertion matches a failed install.

Measured: `_sha256()` pinned back to coreutils `sha256sum` only — the exact pre-fix
defect the gate exists to catch — in a scratch copy, unmodified gate run against it:

```
ok   - verification succeeds without sha256sum (fallback engaged)
pass=2 fail=0   GATE_RC=0
```

while the mutated wrapper actually printed `ERROR: sha256 tool produced an empty
digest for …` and exited 1.

Worse, the gate's own `shasum` on a host without one was broken twice over:
`printf 'exec %s' "$real_shasum"` referenced the **wrong variable** (so `exec` got an
empty command), and even corrected, `exec sha256sum "$@"` cannot emulate
`shasum -a 256` because coreutils rejects `-a`:

```
$ …/shasum -a 256 pr
…/sha256sum: invalid option -- 'a'
```

So on exactly the hosts the blind assertion was hiding, the gate tested nothing.

## 3. Defect B — the release gate wrote poison files into the tracked tree

`stage_tree()` copied the tree with `tar -cf - | tar -xf`. `tar` **preserves symlinks**.
When `$TREE` is built of symlinks, the staged `brand/` is a link back to the real one,
so the gate's negative controls' `printf 'x' > …/brand/assets/<poison>` wrote **into the
repository**. Observed: two files appeared in the tracked tree —

```
brand/assets/gam<newline>ma.png
brand/assets/back\slash.png
```

— left behind after a run that printed PASS. The next `git add -A` would ship names
that `SHA256SUMS` cannot represent.

Fixed: stage a real copy (`cp -p` per file, `cp -Rp <dir>/.` per directory) and assert
the property — the staged tree must contain no symlink back to `$TREE`, and a file
written into the staged `brand/assets` must not appear in `$TREE`. Both controls
falsified by restoring the `tar` pipeline:

```
FAIL - control: the staged tree carries symlink(s) back into $TREE: brand vendor
FAIL - control: a file written to the staged brand/assets appeared in $TREE
```

## 4. Defect C — the de-brand gate asserted a copy of the argv, not the argv

The gate single out by the card (STEP 4). Its argv assertions all read
`install.sh --print-command`, a **separate branch** from the line that actually runs.
Appending `--brand "$BRAND"` to the real exec line only left the gate at `rc=0` with
`ok - the forwarded argv carries no --brand token`, while executing the wrapper gave

```
$ ./install.sh 192.168.1.1 pw ln@x
  argv[0]=192.168.1.1   argv[1]=pw   argv[2]=ln@x   argv[3]=--brand   argv[4]=net4sats
```

— the exact hazard the file's own header describes (upstream's `*) POSITIONAL+=("$1")`).
Closed by asserting the exec lines directly (`$ARGS` and nothing after it, plus
`TOLLGATE_BRAND=` in the environment). Falsified with the same mutation:

```
FAIL - the exec path forwards more than $ARGS (brand would reach the launcher):
       TOLLGATE_BRAND="$BRAND" eval "exec bash \"$LAUNCHER\" $ARGS --brand \"$BRAND\""
```

`install.sh` was not changed. The gate was less correct than the code it guarded, and
green about it.

## 5. Defect D — CI ran 4 gates of 12

`.github/workflows/gates.yml` hardcoded four invocations. Eight never ran in CI on this
branch — including the macOS gate (defect A) and `test-posix-invocation.sh` (the
documented one-liner under `sh`/`bash`/`dash`). The workflow now iterates
`tests/shell/test-*.sh` and **asserts how many it executed**, so a new gate cannot be
silently unwired:

```
gates on disk: 12   executed in this step: 8   failed: 0
```

`N4S_REPO_URL=file://${{ github.workspace }}` makes the piped-shape gate test the tree
under CI rather than fetching `main`. The only network gate runs last.

## 6. De-brand invariant, proven unchanged

```
$ git diff origin/main -- install.sh          # (empty)
ab869c393f806371d98f687fc5de126a785c315538d35488a9da96ad5f634606  install.sh
ab869c393f806371d98f687fc5de126a785c315538d35488a9da96ad5f634606  (origin/main:install.sh)
```

`brand/`, `vendor/`, `pins.tsv`, `scripts/upstream-launcher.sha256` untouched. No pin
moved; no tag force-pushed or retargeted. `test-debrand-passthrough.sh` is now 24
assertions (was 22) — the two new ones are the exec-path checks in §4.

## 7. Full gate run, observed this pass

```
build-release-bundle.sh                    rc=0
test-busybox-tr.sh                         rc=0  ok=1   FAIL=0
test-debrand-passthrough.sh                rc=0  ok=24  FAIL=0
test-documented-urls-resolve.sh            rc=0  ok=4   FAIL=0
test-landing-page.sh                       rc=0  ok=8   FAIL=0
test-licence-attribution.sh                rc=0  ok=22  FAIL=0
test-macos-shasum.sh                       rc=0  ok=8   FAIL=0
test-piped-brand.sh                        rc=0  ok=1   FAIL=0
test-piped-descriptor.sh                   rc=0  ok=6   FAIL=0
test-portal-feature-guard.sh               rc=0  ok=10  FAIL=0
test-portal-skin-contract.sh               rc=0  ok=9   FAIL=0
test-posix-invocation.sh                   rc=0  ok=8   FAIL=0
test-release-bundle.sh                     rc=0  ok=28  FAIL=0
                                           129 assertions, 0 FAIL
shellcheck --severity=error …              rc=0
```

Also exercised this pass, outside the suite: the rebuilt `dist/` bundle verified with an
independent `sha256sum -c` (all entries OK), and a live piped install of the real
`main` one-liner in a clean `debian:stable-slim` container resolved
`brand=net4sats descriptor=https://raw.githubusercontent.com/net4sats/installer/main/brand/net4sats.json`, rc=0.

## 8. The pattern, now five instances

Every defect this file records is the same class: **an assertion that cannot fail.**
Four rounds of cold review found four; this pass found four more, two of them by
running the gate's own negative control against a mutant instead of reading it.

| Instance | Assertion looked like | What it actually accepted |
|---|---|---|
| backslash refusal | builder refuses | shared poisoned tree; message matched both poisons |
| byte-identity claim | every file identical | loop had skipped the foreign file |
| manifest completeness | control checked it | control re-implemented the check |
| macOS fallback | output mentions launcher | **a failed install; and a broken shim** |
| de-brand argv | `--print-command` shows no brand | **the real exec line did carry it** |

## 9. Limits — unchanged, stated plainly

- **No macOS host.** The ladder and its failure modes are gated. Still not a Mac run.
- **No router, no deploy, no payment.** The card's router read-back cannot pass by any
  change in this repository: the brand seam is callable-but-uncalled at the pinned base
  (§6 of the 2026-12-11 run-1545 section above). It needs WP-A'.
- **No release cut.** v0.1.1's published assets remain the stale ones. That is an
  operator call, and the card forbids pushing to `main`.
- Penetration/hardware acceptance criteria are out of scope for this card as written.

## 11. What a follow-up should do, in order

1. WP-A' (upstream brand wiring) — still the single blocker on the router read-back.
2. Merge PR #20; cut v0.1.2 and verify the published assets run and resolve a brand.
3. Hardware: deploy a vanilla OpenWrt router, read back UCI/hostname/SSID/NDS **from the
   router**.
4. A real Mac for the macOS leg.
5. Guest portal (separate work package).

---

# 2026-12-11 — run 1547: the load-bearing criterion had no instrument

**Card:** `t_wpb_shell` · **Branch:** `worker-base/WP-B-release-bundle` ·
**Commit:** `b030f09` (pushed; remote ref observed equal to local HEAD) ·
**PR:** https://github.com/net4sats/installer/pull/20

Appended, not replacing. The sections above are dated records.

## 0. In one line

Five dispatches reported "all gates green" while the ONE criterion the card calls
load-bearing — reading the brand back out of the router — had **no instrument in this
repository at all**. This pass built it, gated it, falsified it, and re-measured the
blocker per sub-assertion.

## 1. The gap: `grep -l 'ssh\|uci -q get' scripts/*.sh tests/shell/*.sh` → nothing

Every gate here tests a repository artifact: the wrapper's argv, the bundle's layout,
the pin's digest. None can see a router. The brand is read-or-default, so an
under-branded router deploys, boots and takes payments identically to a correct one and
passes all thirteen. That is precisely what the card says makes the read-back
load-bearing — and there was nothing to run.

A missing gate is worse than a wrong gate: a wrong gate at least runs.

## 2. What was built

| File | What |
|---|---|
| `scripts/readback-router-branding.sh` | read-only read-back, `--ssh <host>` and `--from-fixture <dir>` over ONE assertion block |
| `tests/shell/test-router-readback.sh` | 11 assertions; five fixtures that are wrong the five ways a deploy goes wrong |

The two-reader design is deliberate: a fixture reader with its own weaker check would
certify nothing, which is the defect class §10 of VALIDATION records five instances of.

## 3. Falsified

Disabling only the brand-record assertion in the tool:

```
FAIL - a HALF-branded router PASSED — the brand record is not actually being checked
RESULT: FAIL — 3 assertion(s) failed   (rc=2)
```

Restored → rc=0. The `--ssh` branch (unreachable from a fixture) was exercised against
a stub `ssh`+`uci`: branded router PASS rc=0; upstream-default router FAIL rc=2 with all
four names named.

## 4. Observed gate state (this pass)

```
13 gates, 140 assertions, 0 FAIL
test-router-readback.sh                   rc=0  ok=11  FAIL=0   ← new
test-debrand-passthrough.sh               rc=0  ok=24  FAIL=0
install.sh sha256 ab869c39… == origin/main:install.sh            ← de-brand path untouched
shellcheck --severity=error …             rc=0
CI count assertion: 13 on disk, 9 in the iterating step, expected 9
scripts/build-pinned-upstream.sh          exit 0 (3 pins composed, go build+test green,
                                          all three launcher digests agree)
```

Also observed live in a clean `debian:stable-slim`: the documented piped one-liner
returns `brand=net4sats`, rc=0.

## 5. The blocker, narrowed (VALIDATION §11.5)

`#170 eae34a3` (merged into upstream main 2026-11-02) made `deviceIdentityScript` read
`/etc/tollgate/brand` and derive all three names. It is in no pin. But
`uci set tollgate.brand` still has **0 hits** in both the installer pin and the module
pin — so the card's `UCI tollgate.brand == net4sats` sub-assertion genuinely needs WP-A',
while the other three names are reachable given a brand file present at first boot.

The shell must not write that file (the plan's rejected ssh bridge: a late file cannot
retro-brand and renames a router the installer just branded). Recorded, not worked
around.

## 6. Limits — unchanged

No router, no deploy, no payment, no macOS host, no release cut. The stub proves the
code path discriminates; it does not satisfy the hardware criterion. PR #20 remains
OPEN and unmerged.

