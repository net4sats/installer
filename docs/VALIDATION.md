# VALIDATION — what was measured, and what was not

Honesty section first, because a validation document that overstates is worse
than none. Everything below is an observation made on 2026-10-16 on the build
host; nothing is projected.

## Status

| Item | State |
|---|---|
| Repository exists at `net4sats/installer` | ✅ created public, default branch `main` |
| Wrapper, pin, brand inputs, tests, docs | ✅ complete on `main` |
| De-brand regression test | ✅ written RED first, now PASS (21 assertions) |
| Licence-attribution test | ✅ PASS (17 assertions) |
| Pin-based build + composition | ✅ executed; `go build` exit 0; all fixes present |
| Push, and proof by `ls-remote` | ✅ pushed; remote tip == local HEAD, verified by `ls-remote` and by the API |
| CI | ✅ two runs, both `success` — `38970271526`, `38970376425` |

### The repo, and the rights to push to it

`net4sats/installer` was created public with `main` as the default branch, and the
account pushing here holds admin on it. Verified from the API, not from a note:

```
$ gh api user -q .login
felixfelix-bot

$ gh api repos/net4sats/installer -q '"\(.full_name) private=\(.private) default=\(.default_branch) created=\(.created_at)"'
net4sats/installer private=false default=main created=2026-10-16T21:03:38Z

$ gh api repos/net4sats/installer -q '"admin=\(.permissions.admin) push=\(.permissions.push) pull=\(.permissions.pull)"'
admin=true push=true pull=true

$ gh api user/memberships/orgs/net4sats -q '"state=\(.state) role=\(.role)"'
state=active role=member
```

**An earlier revision of this document recorded a blocker.** It is kept here
because it is part of the record, not because it still holds: at the time,
`gh repo create net4sats/installer` failed and every existing `net4sats` repo
reported `push:false` for this account, so this document said the repository could
not be created and nothing was pushed. It was later created, this account was
added to the organisation as an active member (the org sets
`members_can_create_repositories=true`, so member rights suffice — owner was not
required), and the tree pushed. **The stale claim is corrected above rather than
quietly deleted**, because a validation document that silently rewrites its own
history is worth less than one that shows what changed.

## What WAS measured

### The pins are live and unmoved

```
net4sats-pin/installer-comfast          b042a23964256e65e83a22c19949117bd5210926
net4sats-pin/installer-gateway-domain   a72a4f6698f77fa1b0637723867b02316ab0d13d
net4sats-pin/installer-rebrand-gutter   049b68918684d640bb4d464869c29369b62a50d2
net4sats-pin/module-ssid-bang           41ada96054bd5394718240d6ec9b43f39a909c12
```

Every one resolves on the remote and matches `pins.tsv`. Verified by
`git ls-remote --tags`, cold, against an empty repository.

**Updated 2026-10-26:** the base pin was re-cut as `net4sats-pin/installer-comfast-2`
→ `336f51cac2db75b39ef84f9237c8e596384b8a4c` (= `b042a23` + the brand-neutral Cashu
mint-copy backport of upstream `70ee7fc`), and then re-cut AGAIN as
`net4sats-pin/installer-comfast-3` → `9efbd13b45406f6189ed00d9cb9a9e62b757a926`
(= `336f51c` + one cherry-pick of upstream `298c8d2`, the busybox-`tr` launcher fix,
so `§6`'s three-way launcher comparison can agree). The rows above are the state this
document measured on 2026-10-16 and are kept as the dated record; `pins.tsv` and
`docs/PINS.md` are authoritative for what the shell builds now. No old tag was moved.

### The independence trap is real and is re-checked, not assumed

The three installer pins are mutually independent, and do not share a base:

| Pin | base |
|---|---|
| `installer-comfast` | `5df4c9c` |
| `installer-gateway-domain` | `346e473` |
| `installer-rebrand-gutter` | `b26c2b9` |

(As measured 2026-10-16. After the `-2` re-cut the base row was
`installer-comfast-2` (base `b042a23`), and after the `-3` re-cut it is
`installer-comfast-3` (base `336f51c`, itself `b042a23` + the mint-copy backport);
the independence result is unchanged and was re-measured 2026-10-26 for both —
see `docs/PINS.md`.)

`git merge-base --is-ancestor` was run in **both directions for all six ordered
pairs**: all six report "not an ancestor". So no pin contains another, and
composing them is a genuine cherry-pick rather than a fast-forward.

### Composition succeeds with no conflicts, and the composed tree carries every fix

```
== 3. compose all installer pins onto release/pinned-upstream
ok   - based on installer-comfast (b042a2396425)
ok   - cherry-picked 346e47362147..installer-gateway-domain -> 8abff3696a36
ok   - cherry-picked b26c2b96aa18..installer-rebrand-gutter -> 45836a5b0bc4

== 4. the composed tree still carries every pinned fix
ok   - gatewaydomainname re-arm ABSENT from internal/app/deploy.go (want 0, got 0)
ok   - cf-wr632ax present in internal/app/images.go (want >0, got 5)
ok   - the rebrand-literal gutter test is present in the composed tree (1 file)

== 5. go build ./... exit 0
```

`go build ./...` observed at **exit 0**. Both cherry-picks applied clean.

### `go test` is FLAKY upstream — and that is measured, not excused

| Run | Tree | Result |
|---|---|---|
| 1 | composed | `go test ./... -count=1` **exit 0** — whole suite green in 145 s |
| 2 | composed | FAIL: `TestTrustPreflightSequenceOverHTTP` (HTTP context deadline exceeded) |
| — | composed, that test alone, `-count=4` | **exit 0** |
| — | **BASE PIN alone**, unmodified, full suite | FAIL: `TestPrivateBridgeMoveNeverDialsTheRelocatedBridgeAddress` |

The failing file `internal/app/deploy_trust_preflight_test.go` is
**byte-identical** (`6fe4260cf8bddc37`) at all three pins *and* in the composed
tree, and is **untouched by either composition commit**. The base pin failing a
*different* test under the same load is what rules out composition as the cause.

Consequence, and it is a design decision rather than a caveat: the build script
treats a suite failure as fatal **only if the failing test also fails in
isolation**. A test that passes alone but fails in the suite is reported as a load
flake. The flake is upstream's, and re-pointing a pin is not a fix for it.

### The no-brand path, asserted rather than asserted-by-eye

`tests/shell/test-debrand-passthrough.sh` — **21 assertions, PASS**. It was
written **RED first**, and the RED runs are kept as evidence of what it catches:

1. With `install.sh` absent: `RESULT: FAIL (missing artifacts…)`, rc=2.
2. With a deliberately-branded stub (brand as a code literal, `--brand foo`
   appended to argv): **13 assertions failed**, including
   `the brand reached the forwarded argv — upstream would read it as the ROUTER IP`
   and `brand literal on an executable surface: install.sh`.

A first draft of the test also failed its own negative control
(`scan pattern does NOT match a real literal`) — a `printf` format-string bug in
the control, caught by the control. That is recorded here because it is the
argument for having the control: a tree-scan that matches nothing is
indistinguishable from a clean tree.

What the test proves, positively:

- the vendored launcher, the recorded pin and `--print-launcher-path` all agree
  on one sha256;
- the forwarded argv is `bash <launcher> --one --two=three 'four five'` — argv[0]
  is `bash`, order preserved, and a token containing a space survives verbatim;
- **selecting a brand leaves that argv byte-identical**, and it carries no
  `--brand` token — the hazard guard for upstream's positional parser;
- controls: `TOLLGATE_NO_BRAND=1` resolves `brand=none`; an explicit `--brand` is
  observed; the probe brand genuinely has no descriptor (so the default-mode
  result is not a fallback); `--brand` with no value fails loudly;
- the launcher is the pinned artifact in **all three** modes;
- **zero brand literals** on any scanned executable surface, while `brand/active`
  still names a brand that resolves to a real descriptor (so the rule passed by
  moving a literal into data, not by deleting the brand).

### Live end-to-end, not just introspection

The wrapper was run for real against the vendored launcher:

- `bash install.sh --help` → upstream's **own** usage text, exit 0 (so the exec
  really reaches upstream, with an unmodified argv).
- `TOLLGATE_TEST_PLATFORM_ONLY=1 bash install.sh --installer-tag v9.9.9-probe` →
  `Detected platform: linux-amd64` + a fully-resolved asset URL, exit 0. Hermetic:
  no network, because upstream's launcher provides a test seam for exactly this.
- The same in `--brand none` mode → same argv, de-branded naming.

### Licence obligations are gated, not merely written

`tests/shell/test-licence-attribution.sh` — PASS. `LICENSE` is the FSF GPL-3.0
text **verbatim**, pinned by sha256
`3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986`; no project
copyright line is grafted into it; `NOTICE` carries "built on TollGate" plus the
intact upstream copyright and the upstream source for every project consumed;
the installer **prints the attribution on every run** (asserted by running it);
`README.md` carries it too; and the redistributed launcher is declared and
matches its recorded pin.

## What was NOT measured

Stated plainly, because these are the gaps a reviewer should not have to find:

1. **CI has run exactly once, and passed.** Run `38970271526` on `main`, job
   `shell-gates`, every step `success` — de-brand regression, licence attribution,
   shellcheck (`--severity=error`), and the vendored-launcher-vs-pin hash check. The
   only output was two benign notices (the Node 20 → 24 action deprecation and an
   `ubuntu-latest` migration note). What is *not* measured: a CI run on a pull
   request, or on any failure path — the workflow has never been seen to *fail*,
   so its failure reporting is unproven. The gates' failure behaviour was observed
   locally instead (the RED runs in §6 of REPORT.md).
2. **No router install.** No binary was downloaded and no router was touched —
   deliberately, and out of scope for this work package. `README.md`'s one-liner
   advertises `https://net4sats.com/install.sh`, which **404s today**; publishing
   that path is WP-F's landing-page work, not done here.
3. **The brand input does not yet reach the router.** This is the most important
   gap, and it is stated in full because it would be easy to over-read the rest of
   this document.

   Upstream's launcher and wizard read no brand environment variable at all.
   Grepping the pinned composed tree for `TOLLGATE_BRAND` / `TOLLGATE_NO_BRAND`
   returns **nothing**. The only environment variables the wizard reads are:

   ```
   GITHUB_TOKEN                          internal/app/arch.go:255
   TOLLGATE_ALLOW_GITHUB_FALLBACK        internal/app/arch.go:393
   TOLLGATE_CREDENTIAL_FILE              internal/app/deploy.go:205
   TOLLGATE_KNOWN_HOSTS                  internal/app/hostkey.go:43
   TOLLGATE_TRUST_HOST_KEY               internal/app/hostkey.go:47
   ```

   There is also no `--brand` flag upstream; `grep` finds the string only in a
   test's step-name list and in one deploy step whose description is hardcoded to
   upstream's own project name (`{Name: "brand", Desc: "Branding captive portal as
   TollGate..."}`, `internal/app/deploy.go:921`).

   Consequences, stated plainly:
   - `TOLLGATE_BRAND` is **forwarded and inert**: it is the correct *shape* for the
     brand-write path, but upstream does not yet consume it.
   - The **de-branded path is fully real today**, because it is defined by the
     ABSENCE of a brand — which is exactly what upstream does with no input. This
     is the property the regression test protects.
   - The **branded** path's effect on the *deployed router* (SSID, portal
     branding) is **not wired end-to-end by this shell** and is not claimed.
     Wiring it is WP-A' — an upstream change to the installer's brand step and the
     module — and this shell must not pre-empt it with a local bypass.
   - What IS verified for the branded path here: that a brand is selected, that it
     resolves to a real descriptor under `brand/`, that selecting it leaves the
     forwarded argv byte-identical, and that the brand string is carried as data
     rather than as code.
4. **No guest-portal work.** Out of scope by instruction.
5. **Windows/macOS host behaviour.** Only Linux/amd64 was exercised. Upstream's
   launcher advertises both; the shell adds no platform logic, so the risk is
   upstream's, but it was not measured here.

---

## 7. The PUBLISHED bundle — a measured defect, and the gate that closes it

**Measured 2026-12-11** against the release assets themselves
(`gh release download v0.1.1 -R net4sats/installer`), not against the tree. This
section exists because every gate above tests the *repository*, and the release is
not the repository. Both defects below were invisible to all of them.

### D1 — the bundle could not run from its own directory

`install.sh` reads exactly two paths next to itself:

```
vendor/upstream-install-and-test.sh      the launcher it executes
scripts/upstream-launcher.sha256         the digest it verifies that launcher against
```

The v0.1.1 assets shipped **neither**. They carried a flat `upstream-launcher.sh`
and `upstream-launcher.sha256` — the right bytes under names `install.sh` never
looks for. Observed, in a directory holding exactly the released files:

```
$ sh ./install.sh --print-launcher-path
Built on TollGate — Copyright (C) the OpenTollGate contributors. GPL-3.0. See LICENSE and NOTICE.
ERROR: pinned launcher missing: …/vendor/upstream-install-and-test.sh
```

So the published artifact could not start at all. The tree could: the tree has
`vendor/`.

### D2 — the bundle carried no brand input

`brand/active` and the descriptor were absent from the assets. `brand_id()` reads
`${BRAND_DIR}/active` when we have a repo on disk, and falls through to the `none`
sentinel when it does not — so a customer running the release from disk would, even
with D1 fixed by hand, get upstream's default naming. That is the exact failure the
de-brand gate exists to prevent, one artifact over: the brand regressed to generic
on the only copy anyone downloads, silently.

### What changed

- `scripts/build-release-bundle.sh` assembles `dist/` with the layout `install.sh`
  actually resolves (`vendor/`, `scripts/`, `brand/`), copies the brand input
  whole, writes `SHA256SUMS` last over every shipped file, refuses to merge into an
  existing tree, and self-checks that the result runs and resolves the brand.
- `tests/shell/test-release-bundle.sh` is the gate. It runs **from inside the built
  bundle** and asserts layout, run, integrity and identity, with negative controls
  so a scan that cannot fail is not mistaken for a pass. (Superseded in part by
  §9: the identity assertion originally covered only `install.sh`, and the
  newline control was written twice before it was correct.)
- `.github/workflows/gates.yml` builds the bundle and runs the gate on every push,
  so a published asset that regresses cannot do so behind a green tree.
- `dist/` is gitignored: it is a build result. The tree stays the source of truth,
  and the identity assertion (every bundled file byte-identical to the tree's) is
  what makes a stale release impossible rather than merely unlikely.

### Observed results

RED, against a `dist/` reproducing the published v0.1.1 layout:

```
FAIL - bundle is missing vendor/upstream-install-and-test.sh — install.sh resolves this path at run time
FAIL - bundle is missing scripts/upstream-launcher.sha256 — install.sh resolves this path at run time
FAIL - bundle carries no brand/active — a release install would be DE-BRANDED
FAIL - the bundle resolves the DE-BRANDED path — a customer install would be unbranded
FAIL - the bundle's pin record carries no sha256
FAIL - SHA256SUMS omits: upstream-launcher.sha256
RESULT: FAIL — 6 assertion(s) failed
```

GREEN, after `scripts/build-release-bundle.sh`:

```
ok   - bundle ships a brand input (brand/active names 'net4sats')
ok   - the bundled install.sh is byte-identical to the tree's (no stale release copy)
ok   - sh ./install.sh resolves the shipped brand from inside the bundle
ok   - the bundle's launcher is the pinned bytes (verified from inside the bundle)
ok   - SHA256SUMS lists every file the bundle ships
ok   - SHA256SUMS verifies clean inside the bundle
RESULT: PASS — the published bundle runs from its own directory, branded, and verifies
```

Negative control, re-introducing the flat layout into a *built* bundle:

```
FAIL - bundle is missing vendor/upstream-install-and-test.sh — install.sh resolves this path at run time
FAIL - the bundle's launcher path does not resolve to a file: …/ERROR: pinned launcher missing: …
FAIL - SHA256SUMS omits: upstream-launcher2.sh
FAIL - SHA256SUMS does not verify inside the bundle:
RESULT: FAIL — 4 assertion(s) failed
```

### What this does NOT fix

**No release was cut.** The gate makes the artifact correct and reproducible; cutting
a tag and uploading `dist/` is a release action, and the published v0.1.1 assets are
still the old, broken ones until one is cut. See `REPORT.md` §"not done".

`dist/` is now gitignored, and `.gitignore` did not previously ignore it — the
`dist/` directory present in earlier working trees was untracked build output, which
is why it could drift six commits behind `main` without anything noticing.

---

## 8. Re-measured 2026-12-11 — the brand seam upstream merged is DEAD CODE

§3 above records that `TOLLGATE_BRAND` is *forwarded and inert* at the pinned base
pin. That is still true, and it is now **sharper than "not yet wired"**: the brand
machinery was merged upstream on 2026-10-24 and **nothing calls it**.

Measured on upstream `main` at `866608b` (a fresh `--depth 1` clone):

| Identifier | Non-test callers |
|---|---|
| `SetBrandToken` | **0** (definition only) |
| `brandTokenCommands` | **0** (definition only) |
| `brandedDeviceIdentity` | **0** (definition only) |
| `brandedHTML` | **0** (definition only) |
| `--brand` flag registration | **none** — the string appears only in a comment |
| `TOLLGATE_BRAND` env read | **none** — the string appears only in a comment |

The comment at `internal/app/brand_assets.go:106` says *"`brandEnvValue` is set from
the `--brand` flag or `TOLLGATE_BRAND` at startup"*. No flag is registered and no
`os.Getenv("TOLLGATE_BRAND")` exists, so both halves of that sentence describe code
that was never added. `SetBrandToken` has exactly one caller in the whole tree, and it
is `brand_assets_test.go`.

The pinned tree is weaker still: `grep -rn '/etc/tollgate/brand' --include=*.go`
returns **nothing** at `879710e`, so the pinned installer neither reads nor writes the
brand file.

### The resulting chain, end to end

```
shell exports TOLLGATE_BRAND=<brand>
      -> upstream installer binary reads no such variable        (measured: 0 reads)
      -> /etc/tollgate/brand is never written                    (measured: 0 live writers)
      -> module load_brand() finds no file, coerces to default    (by design: read-or-default)
      -> router comes up with the DEFAULT naming
```

**Every other gate passes.** That is the exact silent under-branding the plan's MVP
criterion #2 exists to make loud, and it is not fixed.

### Consequence for this card's acceptance criteria

The router read-back (`tollgate.brand == <brand>`, `<brand>-<code>`, `!<Brand>-<code>`,
NDS `"<SSID> Portal"`) **cannot pass** by any change made in this repository. The brand
has to be written on the router by something the deploy path calls. The three
candidate writers, and why none is available today:

1. **The installer binary** — needs the upstream wiring above (`--brand` flag ->
   `brandTokenCommands` at the pre-package step). That is WP-A', an upstream change.
2. **The module** — `load_brand()` is deliberately *read-or-default*, so it writes
   nothing when no file exists. Changing that is an upstream contract change.
3. **This shell** — writing the token file over SSH was considered and rejected in the
   plan as the late-file/multi-writer hazard. It is still rejected: it cannot
   retro-brand a router the module has already named, and on a redeploy it arrives
   after `load_brand()`'s one-shot run.

**Filing note.** This is the gap the plan records as "the hard gap (one real build
item)" (§0.1) and it remains the single blocker between this shell and a branded
router. It is an upstream work package, not a defect in this repository, and this
repository must not paper over it with a local bypass.


---

## 9. Re-measured 2026-12-11 — the bundle was still unbuildable on macOS, and
##    the newline guard blocked the build on Linux

§7 records the release-bundle defect and the gate that closes it. This section
records two more defects found and fixed in the **same** build path on 2026-12-11.

### 9.1 `scripts/build-release-bundle.sh` could not run on macOS

The repo declares macOS a supported dev host (`tests/shell/test-macos-shasum.sh`
exists precisely because `install.sh` needed a portable digest ladder). The build
script did not follow that rule. Measured by reading the script at the commit that
introduced it, `f8fe4cf`. (An earlier draft of this section cited `main` at
`9b9defe`; that commit does not carry the builder at all — `git show
9b9defe:scripts/build-release-bundle.sh` exits 128. The construct was real, but
the attribution was wrong, and cold review caught it.)

| Construct | Linux | macOS |
|---|---|---|
| `sha256sum <file>` | present | **absent** (coreutils not installed by default) |
| `sha256sum -c SHA256SUMS` | present | **absent** |
| `find -print0 \| sort -z \| xargs -0` | present | **`sort` has no `-z`** |

So the build step that produces the published artifact — and the CI step that runs
it — could only succeed on Linux, on a repository that advertises macOS support. A
Mac developer could not build the release they were asked to test.

**Fixed** by using the same ladder `install.sh` already uses, in the same order:
`sha256sum` → `shasum -a 256` → `openssl dgst -sha256` for both hashing and
verification, and an explicit `while read` loop over `LC_ALL=C sort` output for the
manifest instead of the NUL pipeline. A host with none of the three tools now fails
loudly instead of emitting an empty digest.

### 9.2 The newline guard was written twice, and both forms were wrong

The manifest is one entry per line, so a shipped filename containing a newline would
mis-encode it. Two successive guards were added to reject that, and **both were
measured wrong** with a probe tree (a clean directory and one containing
`gam\nma`):

| Form | Clean tree | Poisoned tree | Verdict |
|---|---|---|---|
| `case "$_files" in *"<newline>"*)` | **fires** | fires | **wrong** — `$_files` is the newline-**separated** list, so the pattern matches the separators. It blocked *every* build. |
| `find` line count vs newline-entry count | clean | clean | **wrong** — a name with a newline adds a line, but so does the following file's entry. Counts stay equal. Never fires. |

The first form is the one that mattered in practice: on this host it turned a
correct tree into

```
ERROR: a shipped path contains a newline — cannot be represented in SHA256SUMS
build rc=1
```

**Fixed** by asking `find` for the poisoned name directly —
`find . -type f -name "*${NL}*" -print -quit` — which was measured `clean` on the
clean tree and `CAUGHT` on the poisoned one.

### 9.3 The gate now asserts the guard in both directions, by running the builder

A control that only ever passes is not evidence, and a control that re-implements
the thing it guards can drift away from it. `tests/shell/test-release-bundle.sh`
therefore runs the **real builder** — not a copy of its logic, and not a grep of
its source text — once per poison, each against its own fresh staged tree:

1. a clean tree builds (a false positive blocks every real release);
2. a filename containing a **newline** is refused, and the message names the newline;
3. a filename containing a **backslash** is refused, and the message names the backslash;
4. a manifest that **omits** a shipped file is caught by the gate's own completeness
   assertion (the whole gate is re-invoked on such a bundle).

An intermediate form asserted (3) and (4) by grepping the builder's *source text*
for the detector. That was falsified twice — first as a control that re-implemented
the detector inline, then as one that only matched its text — and both times the
gate stayed green with the detector deleted. Those two text assertions are gone;
the behavioural ones replaced them. Measured at HEAD:

```
deleting the backslash clause   -> FAIL - the builder ships a backslash filename …
neutering `if ! manifest_lists` -> FAIL - the gate PASSED a bundle whose SHA256SUMS omits a shipped file
```

and restoring the code makes both pass again.

### 9.4 The identity assertion covered only `install.sh`

§7's gate compared the bundle's `install.sh` to the tree's and called the bundle
"not stale". It did not compare `vendor/upstream-install-and-test.sh` or
`scripts/upstream-launcher.sha256`. A bundle could therefore ship an **older
vendored launcher together with the older pin that matches it** and pass: the two
files would agree with each other and with nothing else. Since the launcher is the
only thing that executes, that is the file where staleness is most dangerous.

**Fixed**: the gate now hashes every file the bundle ships and requires each to be
byte-identical to the tree at the same relative path (`SHA256SUMS`, which exists
only in the bundle, is exempt).

### 9.5 `scripts/local-gates.sh` reused a stale `dist/`

It skipped the build entirely when `dist/` existed. `dist/` is gitignored, so one
built at an older commit survives `git checkout`, and the gate would then validate
an artifact the current tree never produced — the §7 defect, reintroduced through
the test harness. It now rebuilds unconditionally.

### 9.6 Observed results, this pass

`build-release-bundle.sh` → rc=0; `local-gates.sh` → build + 12 gates, all rc=0
(`test-release-bundle.sh` 24 ok / 0 FAIL as of the 2026-12-11 run-1545 pass);
`shellcheck --severity=error` → rc=0.

(The counts in an earlier draft — "13/13", "20 ok" — were ambiguous and stale. The
runner prints one line per build plus one per test script: 13 lines, 12 of them
test scripts. `test-release-bundle.sh` was 20 assertions when §9 was first written,
22 after the identity hardening, 24 after the per-step `stage_tree()` fix.)

### 9.7 What this still does NOT do

No release was cut (§7 stands). No router was touched. The router read-back is still
blocked by §8, which is an upstream work package.
