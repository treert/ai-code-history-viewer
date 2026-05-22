use super::ProviderInfo;

/// Detect `CodeBuddy` installation
///
/// `CodeBuddy` is a Claude Code-compatible CLI that writes session history in the
/// same JSONL format as Claude, but persists everything under `~/.codebuddy/`
/// instead of `~/.claude/`. Mirrors the standard Claude provider so that the
/// downstream parsing/scanning/stats pipeline can be reused as-is.
pub fn detect() -> Option<ProviderInfo> {
    let home = dirs::home_dir()?;
    let base = home.join(".codebuddy");
    let projects_path = base.join("projects");

    Some(ProviderInfo {
        id: "codebuddy".to_string(),
        display_name: "CodeBuddy".to_string(),
        base_path: base.to_string_lossy().to_string(),
        is_available: projects_path.exists() && projects_path.is_dir(),
    })
}

/// Get the `CodeBuddy` base path (~/.codebuddy)
pub fn get_base_path() -> Option<String> {
    let home = dirs::home_dir()?;
    let base = home.join(".codebuddy");
    if base.exists() {
        Some(base.to_string_lossy().to_string())
    } else {
        None
    }
}
