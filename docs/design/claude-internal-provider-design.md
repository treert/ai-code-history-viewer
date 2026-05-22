# Claude Internal Provider Design

> **Status**: Implemented
> **Last updated**: 2026-05-22
> **Related code**:
> - Backend: `src-tauri/src/providers/claude_internal.rs`, `src-tauri/src/providers/mod.rs`, `src-tauri/src/commands/multi_provider.rs`, `src-tauri/src/commands/stats.rs`, `src-tauri/src/lib.rs`
> - Frontend: `src/types/core/session.ts`, `src/utils/providers.ts`, `src/services/analyticsApi.ts`, `src/store/slices/globalStatsSlice.ts`
> - i18n: `src/i18n/locales/{en,ja,ko,zh-CN,zh-TW}/common.json`, `src/i18n/types.generated.ts`

## 1. Background

The company maintains an internal fork of Claude Code, distributed under the binary name `claude-internal`. The fork is feature-equivalent to upstream Claude Code and writes session history in **the exact same JSONL format**, but persists everything under `~/.claude-internal/` instead of `~/.claude/`.

Goal: surface Claude Internal sessions in the History Viewer **as a first-class provider** — visually distinguishable, individually filterable, and statistically aggregated — **without duplicating** the Claude JSONL parser/scanner code.

## 2. Design Principles

| # | Principle | Why |
|---|-----------|-----|
| P1 | **Independent provider identity** at the multi-provider boundary | Users need to filter / hide / badge claude-internal independently in `ProjectTree`. |
| P2 | **Reuse Claude implementation** for JSONL parsing, scanning, search, watching | Format parity ⇒ branching here would create permanent maintenance debt. |
| P3 | **Path is the only switch** | The Claude vs Claude-Internal divergence reduces to `base_path` (`~/.claude` vs `~/.claude-internal`). All downstream logic stays unchanged. |
| P4 | **Stats fold into the Claude pipeline** | Same JSONL = same cost calculation; folding avoids duplicating the global stats scanner and enum-expanding `StatsProvider`. Project-name collisions are prevented with a `claude-internal:` key prefix. |
| P5 | **Zero impact on existing data flows** | If `~/.claude-internal/` does not exist, the provider self-disables (`is_available = false`) and contributes nothing to scans, watchers, or stats. |

## 3. Architecture Overview

```mermaid
flowchart LR
    subgraph FS["Filesystem"]
        DA["~/.claude/projects"]
        DB["~/.claude-internal/projects"]
    end

    subgraph Backend["Rust (Tauri commands)"]
        DET["providers::detect_providers"]
        MP["commands::multi_provider"]
        STATS["commands::stats::get_global_stats_summary"]
        WATCH["lib::collect_watch_paths"]
    end

    subgraph Shared["Shared Claude pipeline"]
        SCAN["project::scan_projects"]
        LOAD["session::load_*"]
        SEARCH["session::search_messages"]
    end

    subgraph Frontend["TypeScript"]
        UI["ProjectTree / Analytics UI"]
        STORE["store.providers + activeProviders"]
        API["analyticsApi.fetchGlobalStatsSummary"]
    end

    DA --> DET
    DB --> DET
    DET -->|ProviderInfo[]| STORE

    UI -->|active_providers| MP
    MP -->|claude branch, base=DA| SCAN
    MP -->|claude-internal branch, base=DB| SCAN
    SCAN --> LOAD
    LOAD --> UI

    UI --> API
    API -->|claudePath + claudeInternalPath| STATS
    STATS --> DA
    STATS --> DB

    DA --> WATCH
    DB --> WATCH
    WATCH -->|fs events| MP
```

The diagram captures the core invariant: **two filesystem roots → two `MP` branches → one shared parsing pipeline**.

## 4. Provider Identity

`ProviderId` (Rust enum and TypeScript union) is extended with `claude-internal`:

```rust
// src-tauri/src/providers/mod.rs
pub enum ProviderId {
    Aider,
    Claude,
    #[serde(rename = "claude-internal")]
    ClaudeInternal,
    Cline,
    // ...
}
```

```ts
// src/types/core/session.ts
export type ProviderId =
  | "aider" | "antigravity" | "claude" | "claude-internal"
  | "cline" | "codex" | "cursor" | "forgecode" | "gemini" | "opencode";
```

`detect()` (in `providers/claude_internal.rs`) reports availability based on whether `~/.claude-internal/projects` exists, mirroring `providers/claude.rs::detect()`.

## 5. Multi-Provider Pipeline

In `commands/multi_provider.rs`, four entry points each gain a dedicated `claude-internal` branch:

| Function | What it does | Reuse strategy |
|----------|--------------|----------------|
| `scan_all_projects` | Lists projects per provider | Calls `commands::project::scan_projects(base_path)` with the internal base path; tags each project with `provider = "claude-internal"`. |
| `load_provider_sessions` | Loads sessions for one project | Calls `commands::session::load_project_sessions(project_path, ...)` (path-based, no Claude assumption); overwrites session `provider` field unconditionally. |
| `load_provider_messages` | Loads messages for one session | Calls `commands::session::load_session_messages(session_path)`; overwrites message `provider` field unconditionally. |
| `search_all_providers` | Cross-provider search | Calls `commands::session::search_messages(internal_base, ...)` and tags results. |

> **Why overwrite, not "fill if None"** for claude-internal? The JSONL parser doesn't know which root a file came from, so messages emerge with `provider = Some("claude")` (the parser's default). For the Claude branch this is correct; for the claude-internal branch we must explicitly override after the fact.

The default `active_providers` list (used when the frontend doesn't filter) now includes `"claude-internal"`, so a fresh installation surfaces it automatically.

## 6. Stats Aggregation

### 6.1 Decision: fold, don't fork

The global stats command `get_global_stats_summary` (in `commands/stats.rs`) is the only stats entry point that takes an explicit `claude_path`. It uses an internal `StatsProvider` enum to dispatch JSONL parsing.

We considered adding `StatsProvider::ClaudeInternal` but **rejected it** because:

- The JSONL format and cost-calculation rules are identical to Claude.
- A new variant would require parallel branches in 4+ helper functions (`detect_session_provider`, project-name resolution, per-session `process_session_file_for_global_stats`, etc.) for zero behavioral gain.
- Stats consumers (analytics UI) display *aggregate* numbers; per-fork breakdown is out of scope.

### 6.2 Implementation

```rust
// commands/stats.rs (excerpt)
fn parse_active_stats_providers(active: Option<Vec<String>>) -> HashSet<StatsProvider> {
    // ... claude-internal collapses into StatsProvider::Claude
    "claude-internal" => Some(StatsProvider::Claude),
}

#[tauri::command]
pub async fn get_global_stats_summary(
    claude_path: String,
    claude_internal_path: Option<String>,   // NEW
    active_providers: Option<Vec<String>>,
    stats_mode: Option<String>,
    start_date: Option<String>,
    end_date: Option<String>,
) -> Result<GlobalStatsSummary, String> {
    let include_claude_internal = active_providers
        .as_ref()
        .map(|raw| raw.iter().any(|p| p == "claude-internal"))
        .unwrap_or(true);
    // ... scan ~/.claude/projects with project_name prefix "claude:"
    // ... if include_claude_internal: scan ~/.claude-internal/projects with prefix "claude-internal:"
    //     both contribute session_files to the same Claude pipeline
}
```

**Key decisions:**

- `claude_internal_path` is `Option<String>` so the command stays backward-compatible with any existing caller that doesn't supply it. When `None` we fall back to `claude_internal::get_base_path()`.
- `include_claude_internal` is computed from the **raw** `active_providers` strings *before* they collapse into `StatsProvider`, so the user's explicit choice (Claude only / Internal only / both) is preserved.
- Project names are stored with explicit prefixes (`claude:foo`, `claude-internal:foo`) in the `project_names` set to prevent collisions when both forks operate on the same workspace.

### 6.3 Frontend wiring

```ts
// src/store/slices/globalStatsSlice.ts
const claudeInternalPath = providers.find(
  (p) => p.id === "claude-internal" && p.is_available
)?.base_path;

await fetchGlobalStatsSummary(
  claudePath, "billing_total", activeProviders, startDate, endDate,
  claudeInternalPath,   // resolved from detected providers
);
```

The path is sourced from the `ProviderInfo[]` already populated by `detect_providers`. No new user-facing setting is required.

## 7. Filesystem Watching

`lib::collect_watch_paths` adds `~/.claude-internal/projects` next to `~/.claude/projects`. Existing `customClaudePaths` user settings continue to behave as Claude-side overrides — claude-internal does not currently read from them, since corporate installations are expected at the canonical path.

```rust
let claude_internal_projects = home.join(".claude-internal").join("projects");
if claude_internal_projects.is_dir() {
    paths.push(claude_internal_projects);
}
```

Live updates (new sessions, edits) propagate to the UI through the existing event pipeline with no additional changes.

## 8. UI Surface

### 8.1 Provider metadata (`src/utils/providers.ts`)

| Surface | Value for `claude-internal` |
|---------|---------------------------|
| `PROVIDER_TRANSLATIONS` | i18n key `common.provider.claude-internal`, fallback `Claude Code (Internal)` |
| `PROVIDER_SESSION_CAPABILITIES` | Identical to Claude — supports conversation breakdown, native rename, resume, deletion, archive |
| `getResumeCommand` | Returns `claude-internal --resume {sessionId}` |
| `PROVIDER_BADGE_STYLES` | Yellow (`bg-yellow-500/15 text-yellow-700`) — distinct from Claude's amber |

### 8.2 i18n strings

| Locale | Translation |
|--------|-------------|
| en | Claude Code (Internal) |
| ja | Claude Code (社内版) |
| ko | Claude Code (사내용) |
| zh-CN | Claude Code（内部版） |
| zh-TW | Claude Code（內部版） |

`src/i18n/types.generated.ts` lists the new key in both translation-key unions.

## 9. Backward Compatibility

| Scenario | Behavior |
|----------|----------|
| `~/.claude-internal/` does not exist | `detect()` returns `is_available = false`. Multi-provider scan / search / stats branches see no projects. UI does not surface the provider tab. |
| Existing user with only `~/.claude/` | Identical behavior to before this change. No new prompts, no new settings. |
| Old caller invoking `get_global_stats_summary` without `claudeInternalPath` | Backend resolves it from `claude_internal::get_base_path()`. If absent, the internal scan branch is skipped silently. |
| Sessions on disk authored before this change | No migration needed — provider tagging happens at read time. |

## 10. Trade-offs and Future Work

### 10.1 Accepted trade-offs

- **Stats can't break down "Claude vs Claude Internal" totals.** This is intentional (P4). If product later wants this, the path is to promote `StatsProvider::ClaudeInternal` to a real variant and route project_name prefixes through the dispatcher — most downstream code can stay shared via a `is_claude_family()` helper.
- **`customClaudePaths` does not extend to claude-internal.** If users start running multi-rooted internal installations, we'd add a parallel `customClaudeInternalPaths`.
- **Resume command assumes the binary is on `PATH` as `claude-internal`.** If the corporate fork uses a different binary name, this becomes a per-deployment config.

### 10.2 Possible follow-ups

1. Per-fork stats breakdown (see above) — gated on user demand.
2. Settings UI to override `~/.claude-internal` path (parallel to Custom Claude Paths).
3. Conversation export / archive paths currently key off `source_provider` as a string, which already works; if archive listings ever need a fork-aware filter, they can add an `is_claude_family` helper.

## 11. Files Changed (Reference Index)

### Backend (Rust)

- **NEW** `src-tauri/src/providers/claude_internal.rs` — mirrors `claude.rs` with `~/.claude-internal` base.
- `src-tauri/src/providers/mod.rs` — `ProviderId::ClaudeInternal` registration, `detect_providers` integration.
- `src-tauri/src/commands/multi_provider.rs` — four entry points (`scan_all_projects`, `load_provider_sessions`, `load_provider_messages`, `search_all_providers`) gain `claude-internal` branches.
- `src-tauri/src/commands/stats.rs` — `parse_active_stats_providers` accepts `claude-internal` (folds to Claude); `get_global_stats_summary` adds `claude_internal_path` and a parallel scan loop with `claude-internal:` project-name prefix.
- `src-tauri/src/lib.rs` — `collect_watch_paths` watches `~/.claude-internal/projects`.

### Frontend (TypeScript)

- `src/types/core/session.ts` — `ProviderId` union includes `"claude-internal"`.
- `src/utils/providers.ts` — `PROVIDER_IDS`, `PROVIDER_TRANSLATIONS`, `PROVIDER_SESSION_CAPABILITIES`, `getProviderId`, `getResumeCommand`, `PROVIDER_BADGE_STYLES`.
- `src/services/analyticsApi.ts` — `fetchGlobalStatsSummary(..., claudeInternalPath?)`.
- `src/store/slices/globalStatsSlice.ts` — resolves `claudeInternalPath` from store providers and threads it through both stats fetches.

### i18n

- `src/i18n/locales/{en,ja,ko,zh-CN,zh-TW}/common.json` — `common.provider.claude-internal`.
- `src/i18n/types.generated.ts` — both key unions extended.

## 12. Verification

- `cargo check --manifest-path src-tauri/Cargo.toml` — clean (no warnings, no errors).
- `npx tsc --noEmit` — clean (no type errors).
- Smoke testing: with `~/.claude-internal/projects/...` populated, the provider tab appears with the yellow badge, sessions load/search correctly, and the global analytics totals include claude-internal session costs.

## 13. Addendum: CodeBuddy Provider

A second Claude-compatible CLI (`~/.codebuddy/`) was added later using the **exact same recipe** documented in this file. The pattern is now generalizable for any Claude-format-compatible fork:

| Concern | Implementation |
|---------|---------------|
| Detection module | `src-tauri/src/providers/codebuddy.rs` mirrors `claude_internal.rs` with `~/.codebuddy` base. |
| Provider identity | `ProviderId::CodeBuddy` (string `"codebuddy"`); display name `CodeBuddy`. |
| Multi-provider pipeline | A `codebuddy` branch in each of `scan_all_projects`, `load_provider_sessions`, `load_provider_messages`, `search_all_providers` reuses the Claude pipeline with `~/.codebuddy` as the base path. |
| Stats folding | `parse_active_stats_providers` collapses `"codebuddy"` into `StatsProvider::Claude`. `get_global_stats_summary` adds a `codebuddy_path: Option<String>` parameter and a parallel scan loop that prefixes project names with `codebuddy:`. |
| Watching | `lib::collect_watch_paths` watches `~/.codebuddy/projects` if present. |
| Frontend | `ProviderId` union, `PROVIDER_IDS`, `PROVIDER_TRANSLATIONS`, `PROVIDER_SESSION_CAPABILITIES`, `getResumeCommand` (`codebuddy --resume <id>`), `PROVIDER_BADGE_STYLES` (pink). |
| Stats wiring | `fetchGlobalStatsSummary` adds a `codebuddyPath` parameter; `globalStatsSlice` resolves it from detected providers and threads it through both stats fetches. |
| i18n | `common.provider.codebuddy` = `CodeBuddy` in all five locales; `types.generated.ts` extended in both key unions. |

Backward compatibility, self-disabling behavior (when `~/.codebuddy/` is absent), and all design principles (P1–P5) carry over identically.
