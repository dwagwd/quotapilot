namespace QuotaPilotTray.Core;

/// <summary>Whether Claude Code is installed. QuotaPilot never reads its login: Claude quota comes from its status line.</summary>
public static class ClaudeCode
{
    public static bool Installed =>
        Directory.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude"));
}
