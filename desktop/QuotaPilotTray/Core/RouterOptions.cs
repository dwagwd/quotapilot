namespace QuotaPilotTray.Core;

/// <summary>One entry of a router dropdown: the value stored through <c>quotapilot config</c> and the text shown.</summary>
public sealed record RouterChoice(string Value, string Label);

/// <summary>
/// Builds the "Quota router" and per-task dropdowns from the agents the CLI reports (<c>status --json</c> → <c>router.routable</c>),
/// the same lists the macOS Settings window shows. A stored value whose agent is no longer detected stays in the list as
/// "&lt;name&gt; (not detected)" so the window never silently changes it.
/// </summary>
public static class RouterOptions
{
    /// <summary>The agent a mode value puts first, or null for Automatic and unknown values.</summary>
    public static string? AgentOfMode(string mode) => mode switch
    {
        "preferCodex" => "codex",
        "preferClaude" => "claude",
        _ when mode.StartsWith("prefer:", StringComparison.Ordinal) && mode.Length > 7 => mode[7..],
        _ => null,
    };

    /// <summary>The stored mode value for "agent first": the long-standing names for Codex and Claude, <c>prefer:&lt;id&gt;</c> otherwise.</summary>
    public static string ModeFor(string agent) => agent switch { "codex" => "preferCodex", "claude" => "preferClaude", _ => "prefer:" + agent };

    /// <summary>The agents to offer: the CLI's list, or Codex and Claude alone when the CLI (or the status read) gives none.</summary>
    public static IReadOnlyList<RoutableAgent> Agents(StatusSnapshot? status) =>
        status?.Router?.Routable is { Count: > 0 } list
            ? list
            : [new RoutableAgent("codex", "Codex", true, true), new RoutableAgent("claude", "Claude", true, true)];

    static string Name(string id, StatusSnapshot? status) =>
        Agents(status).FirstOrDefault(a => a.Id == id)?.Name ?? (CompanionShareContent.AgentName(id) is { Length: > 0 } known ? known : id.Length == 0 ? id : char.ToUpperInvariant(id[0]) + id[1..]);

    static string Missing(Loc loc, string id, StatusSnapshot? status) => loc["set.router.notDetected"].Replace("{0}", Name(id, status));

    /// <summary>Automatic, then "&lt;Agent&gt; first" for each agent the router can rank (quota windows; Codex and Claude always).</summary>
    public static List<RouterChoice> ModeChoices(Loc loc, StatusSnapshot? status, string? stored)
    {
        var result = new List<RouterChoice> { new("auto", loc["set.router.auto"]) };
        foreach (var a in Agents(status))
            if (a.HasQuota || a.Id is "codex" or "claude")
                result.Add(new RouterChoice(ModeFor(a.Id), loc["set.router.preferAgent"].Replace("{0}", a.Name)));
        if (!string.IsNullOrEmpty(stored) && result.All(c => c.Value != stored))
            result.Add(new RouterChoice(stored, AgentOfMode(stored) is { } id ? Missing(loc, id, status) : stored));
        return result;
    }

    /// <summary>Automatic, then every detected agent (also those without quota numbers, which only a rule can pick).</summary>
    public static List<RouterChoice> RuleChoices(Loc loc, StatusSnapshot? status, string? stored)
    {
        var result = new List<RouterChoice> { new("auto", loc["set.assignee.auto"]) };
        foreach (var a in Agents(status))
            if (a.Detected || a.Id is "codex" or "claude") result.Add(new RouterChoice(a.Id, a.Name));
        if (!string.IsNullOrEmpty(stored) && result.All(c => c.Value != stored))
            result.Add(new RouterChoice(stored, Missing(loc, stored, status)));
        return result;
    }

    /// <summary>True when some listed agent has no quota numbers, so the window should explain that Automatic skips it.</summary>
    public static bool HasAgentWithoutQuota(StatusSnapshot? status) => Agents(status).Any(a => a.Detected && !a.HasQuota);
}
