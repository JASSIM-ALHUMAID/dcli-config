# Terminal Variant Registry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make terminal-theme variant names one declarative table, promote the alt-v2 greetings to `main`, give caelestia/cykler the alt dashboard as their main, and keep the old main configs as a `legacy` layer.

**Architecture:** A new `scripts/lib/terminal-variants.sh` owns one table of variant metadata (directory, flag, env var, state file, precedence, prompt source, render prefix, aliases) plus a per-shell source-override table. `terminal-theme.sh`, the applier, the previewer, doctor and smoke read through its small interface instead of spelling names themselves; old tokens resolve as aliases. Directory moves and the `{{shell}}` template token are separate tasks so each change has its own test cycle.

**Tech Stack:** Bash 5.3.20, jq 1.8.2, shellcheck 0.11 (`.shellcheckrc`), fastfetch 2.70, starship 1.27, Node 24 docs build.

**Spec:** `docs/superpowers/specs/2026-11-25-terminal-variant-registry-design.md`

## Global Constraints

- Bash 5.3.20; scripts start `#!/bin/bash`; callers own `set -euo pipefail`.
- shellcheck 0.11 with `.shellcheckrc`; zero warnings. `bash -n` on every changed script.
- jq 1.8.2 for palette/table parsing; do not add new runtime dependencies.
- Reuse existing helpers (`ensure_symlink`, `kill_matching`, `palette_for`); no second copy of any resolver.
- Files with 2+ concerns get `# ── label ──` section banners; comments are *why* comments only.
- Every poll count, sleep, lock FD and exit code is a named constant co-located with use.
- Live docs (`AGENTS.md`, `docs/ARCHITECTURE.md`, `docs/shells/cykler.md`, `devfiles/doc/*.md`) change in the same task as behavior; regenerate HTML with `node devfiles/tools/build-docs.mjs`.
- Never touch git worktrees (`.worktrees/terminal-themes` etc.), Hyprland config, GRUB, or SDDM. Never rewrite dated specs/plans under `docs/superpowers/` except this new pair.
- Commits carry no Claude attribution.
- `tests/variant-registry.sh` (new focused gate) must pass after every task; full `tests/smoke.sh` is the gate at Task 6.

## Review Focus

- A saved `prefer-alt-v2` must still select the new `main` after the rename — alias resolution (Task 1).
- A one-shot `--alt` must still beat a standing `prefer-pixel` — channel beats rank (Task 1).
- Caelestia/cykler `main` must render the alt dashboard with each shell's own name into `render/main/<shell>/` (Task 2).
- An existing symlink under `render/alt-v3/` must still refresh after the prefix becomes `pixel` (Task 3).
- `--use upstream` must still force the checkout now that `main` covers all 11 shells (Task 4).

---

### Task 1: Variant registry module

**Files:**
- Create: `scripts/lib/terminal-variants.sh`
- Create: `tests/variant-registry.sh`
- Modify: `tests/smoke.sh` (call the focused gate)

**Interfaces:**
- Consumes: `TERMINAL_STATE_DIR` (overridable by fixtures), `terminal_theme_exists` from `terminal-theme.sh` for name validation.
- Produces: `terminal_variant_list`, `terminal_variant_field <id> <field>`, `terminal_variant_resolve <token>`, `terminal_variant_selected`, `terminal_variant_theme_name [--quiet]`, `terminal_variant_source <id> <tool> <shell>` (prints `<source>\t<render-identity>`), `terminal_variant_render_shell <render-path>`, `terminal_variant_default`. Canonical ids: `upstream theme pixel main alt legacy`. Fields: `dir flag env state rank prompt-from render-prefix aliases`.

- [ ] **Step 1: Write the failing focused test**

Create `tests/variant-registry.sh` (bash, own fixture `TERMINAL_STATE_DIR` via `mktemp -d`, `trap` cleanup, `ok`/`bad` style copied from `tests/smoke.sh`). Assert:
  - `terminal_variant_list` prints exactly `upstream theme pixel main alt legacy`.
  - `terminal_variant_resolve` maps `alt-v2`, `--alt-v2`, `prefer-alt-v2`, `TERMINAL_PREFER_ALT_V2` → `main`; `alt-v3`/`--alt-v3` → `pixel`; `theme:transit` → `theme`; unknown token → exit 1.
  - `terminal_variant_field pixel prompt-from` → `main`; `terminal_variant_field main render-prefix` → `main`.
  - With `TERMINAL_PREFER_PIXEL=1` and a saved `prefer-alt` file, `terminal_variant_selected` → `pixel` (one-shot wins); with no env and saved `prefer-pixel` + `prefer-alt`, → `pixel` (lower rank); with `TERMINAL_PREFER_ALT=1` and saved `prefer-pixel`, → `alt`.
  - `TERMINAL_THEME=transit terminal_variant_theme_name` → `transit`; a bogus name → empty.

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash tests/variant-registry.sh`
Expected: FAIL — module not found / functions undefined.

- [ ] **Step 3: Implement `scripts/lib/terminal-variants.sh`**

One colon- or pipe-delimited array of rows per the spec table, plus the per-shell override rows (`main|caelestia|_alt/caelestia|main/caelestia`, `main|cykler|...`). Put resolution in two steps: choose one-shot env channel else saved state channel else default, then pick lowest rank in that channel. Keep alias normalization in `terminal_variant_resolve` only. `terminal_variant_theme_name` reads the env/state, validates via `terminal_theme_exists`, and warns once for a vanished saved theme. Use `# ── Table ──` / `# ── Interface ──` banners.

- [ ] **Step 4: Run the test to verify it passes**

Run: `bash tests/variant-registry.sh`
Expected: PASS, all assertions green.

- [ ] **Step 5: Add the gate to smoke and verify**

Modify `tests/smoke.sh` near the terminal section to call `bash "$REPO_DIR/tests/variant-registry.sh"` and propagate its status. Run: `bash -n scripts/lib/terminal-variants.sh tests/variant-registry.sh && shellcheck scripts/lib/terminal-variants.sh tests/variant-registry.sh && bash tests/variant-registry.sh`
Expected: PASS (full smoke may still be green because the module is unused).

- [ ] **Step 6: Commit**

```bash
git add scripts/lib/terminal-variants.sh tests/variant-registry.sh tests/smoke.sh
git commit -m "feat(terminal): add declarative variant registry module"
```

### Task 2: Layout moves and the caelestia/cykler source override

**Files:**
- Move: `dotfiles/terminal/_alt-v2/<shell>/` → `dotfiles/terminal/<shell>/` (11 shells; the 6 old main configs move first — see below)
- Move: `dotfiles/terminal/_alt-v3/` → `dotfiles/terminal/_pixel/`
- Move: old `dotfiles/terminal/<shell>/{fastfetch,starship.toml}` → `dotfiles/terminal/_legacy/<shell>/` (6 shells; keep upstream fallback for end4/end4pc prompts)
- Modify: `dotfiles/terminal/_alt/caelestia/fastfetch/config.jsonc`, `scripts/lib/terminal-theme.sh` (`terminal_render`)

**Interfaces:**
- Consumes: `terminal_variant_source main <tool> <shell>` from Task 1.
- Produces: new directory layout; `{{shell}}` substitution in `terminal_render`; render identity `main/<shell>` for both caelestia and cykler.

- [ ] **Step 1: Add failing assertions to `tests/variant-registry.sh`**

Assert for every registry shell: `dotfiles/terminal/<shell>/fastfetch/config.jsonc` and `starship.toml` exist; `_pixel/<shell>/fastfetch/config.jsonc` exists; for the 6 old shells `_legacy/<shell>/fastfetch/config.jsonc` exists. Assert `_alt/caelestia/fastfetch/config.jsonc` contains `{{shell}}`. Assert `terminal_variant_source main fastfetch caelestia` returns `_alt/caelestia/fastfetch` and render identity `main/caelestia`; same for cykler.

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash tests/variant-registry.sh`
Expected: FAIL on missing new paths.

- [ ] **Step 3: Move the directories**

Use `git mv` so history follows: old main configs → `_legacy/` first, then `_alt-v2/*` → bare shell dirs, then `_alt-v3` → `_pixel`. Update the first-line `//` description in each moved config (`alt-v2` → main concept; `alt-v3` → pixel greeting; legacy configs keep their original description with a `legacy` note). Do not edit any config's modules or colours.

- [ ] **Step 4: Add `{{shell}}` to the dashboard and the renderer**

In `_alt/caelestia/fastfetch/config.jsonc`, replace the literal `caelestia` in the signature `custom` line with `{{shell}}`. In `terminal_render()`, add `-e "s/{{shell}}/$shell/g"` to `sed_args` and include `shell=$shell` in the signature input. Do not change the `{{live}}` or palette paths.

- [ ] **Step 5: Run the test to verify it passes**

Run: `bash tests/variant-registry.sh && bash -n scripts/lib/terminal-theme.sh`
Expected: PASS. (Other smoke fixtures still reference old names and are rewired in Tasks 3–6.)

- [ ] **Step 6: Commit**

```bash
git add -A dotfiles/terminal scripts/lib/terminal-theme.sh tests/variant-registry.sh
git commit -m "feat(terminal): promote alt-v2 greetings to main, keep legacy backup"
```

### Task 3: Rewire the resolver and rendered paths

**Files:**
- Modify: `scripts/lib/terminal-theme.sh` (replace hardcoded variant logic with registry calls)

**Interfaces:**
- Consumes: all Task 1 functions; new layout from Task 2.
- Produces: `terminal_source`, `terminal_target`, `terminal_rendered_path`, `terminal_themes`, `terminal_live_art` unchanged in signature; `terminal_alt_choice` etc. removed or reduced to registry lookups.

- [ ] **Step 1: Add failing assertions to `tests/variant-registry.sh`**

Using a fixture `TERMINAL_STATE_DIR`, assert `terminal_source starship xenon` resolves under `dotfiles/terminal/xenon/` by default; with `TERMINAL_PREFER_ALT_V2=1` it still resolves to main (alias); with `TERMINAL_PREFER_ALT_V3=1` the greeting resolves under `_pixel/` and the prompt under `main/`; with `TERMINAL_PREFER_LEGACY=1` the greeting resolves under `_legacy/xenon/`. Assert `terminal_source fastfetch caelestia` and `terminal_source fastfetch cykler` both resolve to `_alt/caelestia/fastfetch`, and `terminal_rendered_path` maps them to `render/main/<shell>/fastfetch`. Assert `terminal_variant_render_shell` maps `pixel/xenon/starship.toml` and `alt-v3/xenon/starship.toml` → `xenon`.

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash tests/variant-registry.sh`
Expected: FAIL — resolver still uses old directory names.

- [ ] **Step 3: Replace the hardcoded chains**

Rewrite `terminal_alt_oneshot`, `terminal_theme_choice`, `terminal_alt_choice`, `terminal_prefers_alt*`, `terminal_source`, `terminal_rendered_path` to call the registry. Keep `UPSTREAM_STARSHIP`/`UPSTREAM_FASTFETCH` and `terminal_compose_fastfetch` as-is. Preserve the default → `UPSTREAM_*` fallback and the "one-shot beats saved" channel rule. Add `# ── Resolver ──` banner if absent.

- [ ] **Step 4: Run the test to verify it passes**

Run: `bash tests/variant-registry.sh && bash -n scripts/lib/terminal-theme.sh && shellcheck scripts/lib/terminal-theme.sh`
Expected: PASS with zero shellcheck warnings.

- [ ] **Step 5: Commit**

```bash
git add scripts/lib/terminal-theme.sh tests/variant-registry.sh
git commit -m "refactor(terminal): resolve variants through the registry"
```

### Task 4: Rewire the applier and the previewer

**Files:**
- Modify: `scripts/apply-terminal-theme.sh`, `scripts/preview-terminal-themes.sh`

**Interfaces:**
- Consumes: `terminal_variant_list`, `terminal_variant_field`, `terminal_variant_resolve`, `terminal_variant_theme_name`, `terminal_variant_source`, `terminal_variant_render_shell` from Tasks 1 and 3.
- Produces: same CLI flags plus `--upstream`, `--legacy`, `--pixel`, `--main` aliases; `--use` accepts every canonical id and old token.

- [ ] **Step 1: Add failing assertions to `tests/variant-registry.sh`**

Using the fixture home/state and `apply-terminal-theme.sh`: assert `--dry-run --alt-v2 xenon` prints `render/main/xenon/...`; `--dry-run --alt-v3 caelestia` prints `render/main/caelestia/starship.toml` and `render/pixel/caelestia/fastfetch`; `--use legacy` creates `prefer-legacy` and links `render/legacy/...`; `--use main` clears every saved state file; `--use upstream` creates `prefer-upstream` and, for caelestia, resolves to the upstream checkout path. Assert `preview-terminal-themes.sh --variant main --help` lists all canonical variants and that `--variant alt-v2` is accepted as an alias for main.

- [ ] **Step 2: Run the test to verify it fails**

Run: `bash tests/variant-registry.sh`
Expected: FAIL — old flags/state files still in use.

- [ ] **Step 3: Rewire argument parsing, `--use` and `--refresh`**

In `apply-terminal-theme.sh`: build `usage()` and the flag list from `terminal_variant_list`/`terminal_variant_field`; normalize tokens with `terminal_variant_resolve`; write/clear state files from the table; make `--use main` clear all saved state; make `--use upstream` write `prefer-upstream`; make `--refresh` map rendered paths back to templates through `terminal_variant_render_shell` (accepting the legacy `alt-v3` prefix). In `preview-terminal-themes.sh`: derive the variant list and default (`main`) from the registry, resolve sources through `terminal_variant_source`, and inherit the prompt from `prompt-from`. Keep the live links untouched.

- [ ] **Step 4: Run the test to verify it passes**

Run: `bash tests/variant-registry.sh && bash -n scripts/apply-terminal-theme.sh scripts/preview-terminal-themes.sh && shellcheck scripts/apply-terminal-theme.sh scripts/preview-terminal-themes.sh`
Expected: PASS with zero warnings.

- [ ] **Step 5: Commit**

```bash
git add scripts/apply-terminal-theme.sh scripts/preview-terminal-themes.sh tests/variant-registry.sh
git commit -m "feat(terminal): drive apply and preview flags from the registry"
```

### Task 5: Update doctor and the smoke fixtures

**Files:**
- Modify: `scripts/doctor.sh`, `tests/smoke.sh`

**Interfaces:**
- Consumes: registry interface and new layout.
- Produces: `check_terminal_theme` reports canonical ids; smoke's structural and drift checks use new paths.

- [ ] **Step 1: Update smoke assertions first**

In `tests/smoke.sh`: change `_alt-v2` → bare dirs and `_alt-v3` → `_pixel` in the structural/rendering checks; change the "pixel matches main" drift check to skip caelestia and cykler with a comment explaining the dashboard override; rename the caelestia banner probe to main; keep one-shot-over-saved assertions using `--pixel` plus the `--alt-v2` alias; add an assertion that a `render/alt-v3/` link still refreshes.

- [ ] **Step 2: Run smoke to verify the new assertions fail**

Run: `bash tests/smoke.sh`
Expected: FAIL in the sections still using old doctor/variant names.

- [ ] **Step 3: Rewire `doctor.sh`**

Replace the `TERMINAL_PREFER_ALT*` probes in `check_terminal_theme` with a loop over `terminal_variant_list` using the table's env vars; report canonical ids in the `ok` messages. Keep WARN-only behavior for missing checkouts.

- [ ] **Step 4: Run the full gate**

Run: `bash tests/smoke.sh`
Expected: PASS — this is the superset gate.

- [ ] **Step 5: Commit**

```bash
git add scripts/doctor.sh tests/smoke.sh
git commit -m "chore(terminal): align doctor and smoke with the variant registry"
```

### Task 6: Live docs and generated pages

**Files:**
- Modify: `AGENTS.md`, `docs/ARCHITECTURE.md` (13. Terminal), `docs/shells/cykler.md`, `devfiles/doc/project-structure.md`, `devfiles/doc/ui-ux-design.md`, `devfiles/doc/workflow.md`
- Modify (generated): `devfiles/doc/*.html` via the build tool

**Interfaces:**
- Consumes: final registry ids, flags and directory layout from Tasks 1–5.
- Produces: docs that name the registry as the single edit point for renames.

- [ ] **Step 1: Update prose**

In `docs/ARCHITECTURE.md` item 13 replace the `_alt-v2` / `_alt-v3` narrative with: `main` is the default 11-shell layer, `_alt` is the opt-in alternates, `_pixel` is the pixel-art set, `_legacy` is the temporary backup of the old main, themes are shell-independent; name `scripts/lib/terminal-variants.sh` as the one table to edit; note caelestia/cykler main uses the alt dashboard with `{{shell}}`; list flags `--main|--pixel|--alt|--legacy|--theme|--upstream` and their `--use` forms and old aliases; update the preview example. Update the other named docs' command/flag tables the same way. Do not modify dated specs/plans.

- [ ] **Step 2: Verify text references**

Run: `grep -rn --exclude-dir=.git --exclude-dir=.worktrees --exclude-dir=state --exclude-dir=superpowers 'alt-v2\|_alt-v3' AGENTS.md docs/ARCHITECTURE.md docs/shells/cykler.md devfiles/doc/*.md`
Expected: only alias notes remain.

- [ ] **Step 3: Rebuild generated docs**

Run: `node devfiles/tools/build-docs.mjs`
Expected: exit 0, `devfiles/doc/*.html` regenerated without error.

- [ ] **Step 4: Run both gates and commit**

Run: `bash tests/smoke.sh && node devfiles/tools/build-docs.mjs`
Expected: PASS. Then commit (note: `AGENTS.md` and `devfiles/` are git-ignored local tooling — edit them, but do not stage them):

```bash
git add docs/ARCHITECTURE.md docs/shells/cykler.md docs/superpowers/specs/2026-11-25-terminal-variant-registry-design.md docs/superpowers/plans/2026-11-25-terminal-variant-registry.md
git commit -m "docs(terminal): document the variant registry and renamed layers"
```
