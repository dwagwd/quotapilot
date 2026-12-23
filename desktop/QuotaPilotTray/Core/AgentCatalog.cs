namespace QuotaPilotTray.Core;

/// <summary>The one table of agent names in the tray, looked up by the exact id (the same names as Swift's <c>AgentCatalog</c>).
/// The ids are stored in settings and never change; Cursor became Grok Build on 2026-11-30 and keeps the id <c>cursor</c>.</summary>
public static class AgentCatalog
{
    public static readonly IReadOnlyDictionary<string, string> Names = new Dictionary<string, string>
    {
        ["codex"] = "Codex", ["claude"] = "Claude", ["gemini"] = "Gemini", ["grok"] = "Grok Build TUI", ["antigravity"] = "Antigravity", ["cursor"] = "Grok Build",
        ["deepseek"] = "DeepSeek", ["kimi"] = "Kimi", ["glm"] = "GLM", ["qwen"] = "Qwen", ["minimax"] = "MiniMax", ["gpt"] = "GPT",
    };

    /// <summary>The name of <paramref name="id"/>; an id that is not in the table is shown as itself with a capital first letter, never as another agent.</summary>
    public static string DisplayName(string id) =>
        Names.TryGetValue(id, out var name) ? name : id.Length == 0 ? id : char.ToUpperInvariant(id[0]) + id[1..];
}
