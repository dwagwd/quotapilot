using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

/// <summary>
/// A short plain-text summary of a GitHub release body, shown before "Update now". Mirrors <c>ReleaseNotes.summary</c> in UsageCore (Swift)
/// and both are tested with the same cases: markup is removed, at most eight lines and 600 characters are kept.
/// </summary>
public static class ReleaseNotes
{
    public const int MaxCharacters = 600, MaxLines = 8, MaxInput = 8000;

    static readonly Regex Comments = new(@"<!--[\s\S]*?-->", RegexOptions.Compiled);
    static readonly Regex Images = new(@"!\[[^\]]*\]\([^)]*\)", RegexOptions.Compiled);
    static readonly Regex Links = new(@"\[([^\]]+)\]\([^)]*\)", RegexOptions.Compiled);
    static readonly Regex Tags = new(@"<[^>]+>", RegexOptions.Compiled);
    static readonly Regex Heading = new(@"^\s{0,3}#{1,6}\s*", RegexOptions.Compiled);
    static readonly Regex Bullet = new(@"^\s*[-*+]\s+", RegexOptions.Compiled);

    public static string? Summary(string? body)
    {
        if (string.IsNullOrEmpty(body)) return null;
        var text = body.Replace("\r\n", "\n").Replace("\r", "\n");
        if (text.Length > MaxInput) text = text[..MaxInput];
        text = Comments.Replace(text, "");
        text = Images.Replace(text, "");
        text = Links.Replace(text, "$1");
        text = Tags.Replace(text, "");
        var lines = new List<string>();
        foreach (var raw in text.Split('\n'))
        {
            var line = Heading.Replace(raw, "");
            line = Bullet.Replace(line, "• ");
            line = line.Replace("**", "").Replace("__", "").Replace("`", "").Trim();
            if (line.Length > 0) lines.Add(line);
        }
        if (lines.Count == 0) return null;
        var truncated = false;
        if (lines.Count > MaxLines) { lines = lines.Take(MaxLines).ToList(); truncated = true; }
        var result = string.Join("\n", lines);
        if (result.Length > MaxCharacters)
        {
            var cut = result[..MaxCharacters];
            var space = cut.LastIndexOf(' ');
            result = space >= 0 ? cut[..space] : cut;
            truncated = true;
        }
        return truncated ? result + "…" : result;
    }
}

public enum AutoUpdateDecision { Install, NotifyOnly, Skip }

/// <summary>What the daily check does about a newer release when "Install updates automatically" is on. The same table as <c>AutoUpdate.decide</c> in Swift.</summary>
public static class AutoUpdatePolicy
{
    public static AutoUpdateDecision Decide(bool enabled, bool newerAvailable, InstallKind kind, bool idle, bool failedBefore)
    {
        if (!enabled || !newerAvailable) return AutoUpdateDecision.Skip;
        if (kind != InstallKind.WindowsInstaller) return AutoUpdateDecision.NotifyOnly;
        // A failed or half-verified attempt is never repeated unasked: "Try again" is the person's.
        if (failedBefore) return AutoUpdateDecision.NotifyOnly;
        return idle ? AutoUpdateDecision.Install : AutoUpdateDecision.Skip;
    }
}

/// <summary>"Updated to X.Y.Z" after a restart: the version of the last run is remembered and compared with this one.</summary>
public static class UpdatedNotice
{
    public static string? Check(string? previous, string current) =>
        !string.IsNullOrEmpty(previous) && UpdateCheck.CanCompare(current) && UpdateCheck.CanCompare(previous) && UpdateCheck.IsNewer(current, previous) ? current : null;
}

/// <summary>"Report a problem": the diagnostics go to the clipboard and the repository's bug form opens in the browser. QuotaPilot sends nothing, and the address carries no personal data.</summary>
public static class ReportProblem
{
    public const string IssueUrl = "https://github.com/dwagwd/quotapilot/issues/new?template=bug_report.yml";
}
