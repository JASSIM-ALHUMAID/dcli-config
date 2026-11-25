# Terminal variant registry — design

Date: 2026-11-25
Status: approved in conversation (the diagram shown to the human partner on 2026-11-25)

## Intent and why

The terminal-theme layer currently spells "which variant is which" in 31 files:
directory names under `dotfiles/terminal/`, the `--alt*` / `--use` flags,
`TERMINAL_PREFER_*` env vars, `state/terminal/prefer-*` files, the
`state/terminal/render/<variant>/` paths, four scripts, the smoke gate, and
committed docs. A rename means 31 coordinated edits; a missed one leaves a flag
or saved preference silently broken.

This change makes variant metadata one declarative table (a deep module with a
small interface). Every consumer reads from it. A future rename becomes one
table row plus a directory move plus a docs rebuild.

The concrete change requested on top of that seam:

1. The current `alt-v2` greetings become `main` — the default for every shell.
2. Caelestia and cykler (caelestia's extras fork) get the `alt` dashboard
   organization as their main greeting — date/time, now playing, then
   os / wm / cpu / memory / uptime, then the signature line.
3. The 6 current main configs are kept as a `legacy` backup layer for now.

## Goals

- One table owns: canonical id, source directory, flag, one-shot env var, saved
  state file, precedence, prompt source, rendered-path prefix, and aliases.
- Old tokens (`alt-v2`, `--alt-v2`, `prefer-alt-v2`, `TERMINAL_PREFER_ALT_V2`,
  `alt-v3` and friends) keep working as aliases, so saved preferences and
  existing command habits do not break.
- `main` is the default; `--use main` (and the `--alt-v2` alias) clears saved
  choices and returns to it.
- The renderer can render one shared template under different shell names.
- All gates pass and live docs regenerate.

## Non-goals

- No change to any greeting's visual design except the caelestia/cykler main
  source and the `{{shell}}` signature token.
- No change to the upstream checkout fallback logic (`UPSTREAM_*` tables stay
  in `terminal-theme.sh`).
- No change to Hyprland config, GRUB, or SDDM.
- No rewrite of dated specs/plans under `docs/superpowers/specs/` and
  `docs/superpowers/plans/` — they are a record of past work, not live docs.
- No touch of the `.worktrees/terminal-themes` or other git worktrees; they are
  separate branches.

## Constraints

- Stack is pinned (AGENTS.md): Bash 5.3, jq 1.8.2, shellcheck 0.11 with
  `.shellcheckrc`. Associative arrays and `declare -A` are in use already.
- `devfiles/doc/*.html` are generated from `devfiles/doc/*.md` by
  `node devfiles/tools/build-docs.mjs`; regenerate, never hand-edit HTML.
- `state/` is gitignored. `AGENTS.md` and `devfiles/` are git-ignored local
  tooling but are the project's instruction source and must stay accurate.
- Gates: `bash tests/smoke.sh`; `node devfiles/tools/build-docs.mjs`. Hyprland
  `--verify-config` is not needed (no Hyprland config changes).

## Approaches considered

- **A — One registry with aliases (chosen).** A single table is the source of
  truth; old names survive as aliases. Renames are cheap and nothing external
  breaks. Cost: one new module and alias tests.
- **B — One registry, clean break.** Same table, no aliases; saved `alt-v2`
  state is migrated once and external `--alt-v2` callers break. Rejected: the
  repo is used interactively and saved preferences matter.
- **C — Hand-edit all 31 files.** No new abstraction, larger noisy diff, and
  the next rename repeats the risk. Rejected: the problem being solved.

## The seam

New module `scripts/lib/terminal-variants.sh`, sourced by
`scripts/lib/terminal-theme.sh` before anything that needs it. It owns one
delimiter-joined table and exposes a small interface:

```
terminal_variant_list()                  -> canonical ids in precedence order
terminal_variant_field <id> <field>      -> dir|flag|env|state|rank|prompt-from|render-prefix|aliases
terminal_variant_resolve <token>         -> canonical id (aliases included), or 1
terminal_variant_selected                -> canonical id currently selected, or empty (= default)
terminal_variant_theme_name [--quiet]    -> theme name from env/state, validated; empty when none
terminal_variant_source <id> <tool> <shell> -> <source path>\t<render-identity>
terminal_variant_render_shell <render-path> -> shell name for --refresh reverse mapping
terminal_variant_default                 -> main
```

`terminal_variant_theme_name` owns reading `TERMINAL_THEME` / the theme state
file, rejecting names that are not installed themes, and the one-time warning
for a vanished saved theme. No theme-specific parsing stays in callers.

All variant-specific behavior is behind this interface: the resolver chain,
one-shot vs saved precedence, alias lookup, prompt-source inheritance, and the
per-shell source overrides. Callers pass ids; they never inspect the table.

### Table rows after the change

`id|dir|flag|env|state|rank|prompt-from|render-prefix|aliases`
(lower rank = higher precedence; empty env/state on main because it is the default)

| id | dir | flag | env | state | rank | prompt-from | render-prefix | aliases |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| upstream | *(none)* | `--upstream` | `TERMINAL_PREFER_UPSTREAM` | `prefer-upstream` | 0 | — | — | — |
| theme | `_themes` | `--theme` | `TERMINAL_THEME` | `theme` | 10 | — | theme | `theme:` |
| pixel | `_pixel` | `--pixel` | `TERMINAL_PREFER_PIXEL` | `prefer-pixel` | 20 | main | pixel | `alt-v3`, `--alt-v3`, `prefer-alt-v3`, `TERMINAL_PREFER_ALT_V3`, render prefix `alt-v3` |
| main | *(bare)* | `--main` | — | — | 30 | — | main | `alt-v2`, `--alt-v2`, `prefer-alt-v2`, `TERMINAL_PREFER_ALT_V2` |
| alt | `_alt` | `--alt` | `TERMINAL_PREFER_ALT` | `prefer-alt` | 40 | — | alt | — |
| legacy | `_legacy` | `--legacy` | `TERMINAL_PREFER_LEGACY` | `prefer-legacy` | 50 | — | legacy | — |

`--use theme:<name>` stays, with the name validated by `terminal_theme_exists`.

Resolution preserves current behavior and has two steps:

1. **Pick the channel.** Any one-shot flag (`TERMINAL_*` env set by `--alt*` /
   `--theme` / `--upstream`) selects the one-shot channel and ignores every
   saved preference; otherwise use the saved channel (state files); otherwise
   fall through to `main`. This is the existing "a one-shot beats a standing
   choice" rule — rank never lets a saved preference beat a one-shot.
2. **Pick the variant within the channel** by lowest rank. A `theme` name is
   resolved by `terminal_variant_theme_name`; `upstream` bypasses the dcli
   template tree entirely and resolves straight through the `UPSTREAM_*` tables
   (with `terminal_compose_fastfetch` for extras). If a selected variant has no
   source for a shell/tool, fall back to `main`, then to `UPSTREAM_*`, as today.

`--use main` (and its `--alt-v2` alias) clears all saved state, which returns to
the default; `--use upstream` writes `prefer-upstream` so the old meaning of the
flag — force the shell's own checkout — survives now that `main` covers all 11
shells.

### Per-shell source overrides (the caelestia/cykler exception)

A second small table in the same module:

```
# variant|shell|source-rel|render-as
main|caelestia|_alt/caelestia|main/caelestia
main|cykler|_alt/caelestia|main/cykler
```

Both shells' `main` reads the `_alt/caelestia` dashboard template (prompt and
greeting). `terminal_variant_source` returns the source path and the render
identity separately, so a template living in `_alt` renders into
`state/terminal/render/main/<shell>/` and `--refresh` maps it back correctly.

The dashboard template's signature line changes from a literal `caelestia` to
`{{shell}}`, and `terminal_render()` gains a `{{shell}}` substitution (the
renderer already receives the shell name; include `shell=$shell` in its
signature). Caelestia's `alt` variant remains the same template, so `--alt` on
caelestia is a harmless no-op rather than a second file that can drift.

### Decisions made by the designer (check these while reading)

- `alt-v3` is renamed to `pixel`, and its directory `_alt-v3` becomes `_pixel`.
  Its 11 greeting files are moved unchanged. Its description stops claiming to
  be "the pixel edition of alt-v2"; it is simply the pixel-art greeting set.
  Consequently caelestia/cykler's `pixel` still shows the old aurora/notch
  pixel art rather than a pixel dashboard — making a pixel dashboard would be
  extra artwork nobody asked for.
- The old rendered prefix `alt-v3` is accepted in the `--refresh` reverse map
  so an existing symlink into `render/alt-v3/` keeps refreshing; new renders use
  `pixel/`.
- The 6 current main configs move to `_legacy/<shell>/fastfetch/`, get a
  `terminal_rendered_path` entry under `legacy/`, and remain selectable via
  `--legacy` / `--use legacy`. Deleting them later is one table row plus one
  directory removal.
- `legacy` is a **full** variant: move both `fastfetch/` and `starship.toml`
  where they exist (ambxst, dms, noctalia, xenon), so `--legacy` reproduces the
  old main greeting *and* prompt; end4/end4pc keep their existing upstream
  prompt fallback.
- One-shot/saved precedence is a **channel** rule, not a rank rule (see
  Resolution). A saved `prefer-pixel` must never beat a one-shot `--alt`.
- `--use upstream` becomes a real bypass with its own state file so its meaning
  survives now that `main` has a config for every shell.
- Because caelestia/cykler's `main` is the dashboard, the smoke check that
  "every pixel greeting matches main apart from its pixel logo" must exempt
  those two shells; their pixel greetings intentionally keep the old aurora /
  notch art.

## Implementation outline (for the plan)

1. Add `scripts/lib/terminal-variants.sh` with both tables and the interface;
   source it from `terminal-theme.sh`; replace the hardcoded `terminal_alt_*`,
   `terminal_theme_choice`, `terminal_source`, `terminal_rendered_path`, and the
   flag/state constants with calls through the interface.
2. `git mv` the directories: `_alt-v2/*` to the bare shell dirs (overwriting the
   6 old main configs after they are moved), `_alt-v3` -> `_pixel`, and the old
   main `fastfetch/` plus `starship.toml` files -> `_legacy`. Update the
   first-line descriptions in moved configs.
3. Update the caelestia dashboard template with `{{shell}}`; add `{{shell}}` to
   `terminal_render()` and its signature.
4. Rewire `apply-terminal-theme.sh`: flag parsing and `usage()` from the table;
   `--use` writes/clears state via the table; `--refresh` reverse mapping via
   `terminal_variant_render_shell`. Keep `--theme`, `--use theme:` and
   `--use upstream` behavior.
5. Rewire `preview-terminal-themes.sh`: variant validation, default (`main`),
   source resolution and prompt-source inheritance from the table; remove the
   hardcoded `case` chains.
6. Update `scripts/doctor.sh` and `tests/smoke.sh` fixtures to use the table's
   directory/flag list, keep the one-shot-over-saved assertions, and exempt
   caelestia/cykler from the pixel-vs-main drift check.
7. Update live docs: `AGENTS.md`, `docs/ARCHITECTURE.md`,
   `docs/shells/cykler.md`, `devfiles/doc/project-structure.md`,
   `devfiles/doc/ui-ux-design.md`, `devfiles/doc/workflow.md`; add short prose
   describing the registry as the one place to edit. Rebuild the generated HTML.
8. Run the gates and a spot check of `--dry-run` / `--use` for main, pixel, alt,
   legacy and a theme, including one old alias.

## What the builder decides

- Exact bash representation of the table (delimiter, array shape) and function
  names inside the module, as long as the interface above holds.
- Whether alias normalization happens in `terminal_variant_resolve` alone or is
  shared with the `--use` parser; keep it in one place.
- Fixture details in `tests/smoke.sh`, provided the gate still covers every
  canonical id and at least one old alias.
