use super::ProviderInfo;

/// Detect Claude Code (Internal) installation
///
/// Mirrors the standard Claude provider but lives under `~/.claude-internal/`
/// to support a corporate-customized fork that uses the same JSONL format.
pub fn detect() -> Option<ProviderInfo> {
    let home = dirs::home_dir()?;
    let claude_path = home.join(".claude-internal");
    let projects_path = claude_path.join("projects");

    Some(ProviderInfo {
        id: "claude-internal".to_string(),
        display_name: "Claude Code (Internal)".to_string(),
        base_path: claude_path.to_string_lossy().to_string(),
        is_available: projects_path.exists() && projects_path.is_dir(),
    })
}

/// Get the Claude Internal base path (~/.claude-internal)
pub fn get_base_path() -> Option<String> {
    let home = dirs::home_dir()?;
    let claude_path = home.join(".claude-internal");
    if claude_path.exists() {
        Some(claude_path.to_string_lossy().to_string())
    } else {
        None
    }
}
