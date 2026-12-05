using System.Globalization;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

/// <summary>
/// The tray's part of QuotaPilot's local log: the same folder, line format and redaction as the CLI and the macOS app (<c>AppLog</c> in
/// the Swift core), in its own file <c>tray.log</c> so two processes never rotate one file. A few files of about 1 MB. Callers pass names,
/// codes and counts only; every line also goes through <see cref="Redact"/>, which removes keys, tokens, JWTs, e-mail addresses and
/// ids, and shows the home folder as <c>~</c>.
/// </summary>
public static class TrayLog
{
    public const int MaxBytes = 1_000_000, Keep = 4;

    /// <summary>The level stored in the CLI (<c>quotapilot config log-level</c>); the settings model keeps it current. QUOTAPILOT_DEBUG=1 overrides it.</summary>
    public static volatile string StoredLevel = "normal";
    static readonly object Gate = new();
    static string? directoryOverride;
    static string? homeOverride;

    /// <summary>Redirects the log (tests). Pass null to go back to the real folder.</summary>
    public static void UseFolder(string? directory, string? home = null) { directoryOverride = directory; homeOverride = home; }

    /// <summary>The per-OS state folder's logs: <c>%LOCALAPPDATA%\QuotaPilot\logs</c>, <c>$XDG_STATE_HOME/quotapilot/logs</c>, or on macOS <c>~/Library/Application Support/QuotaPilot/logs</c>.</summary>
    public static string Directory => directoryOverride ?? DefaultDirectory;

    /// <summary>The real folder for this operating system, whatever <see cref="UseFolder"/> redirected.</summary>
    public static string DefaultDirectory
    {
        get
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (OperatingSystem.IsWindows())
            {
                var local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
                if (string.IsNullOrEmpty(local)) local = Path.Combine(home, "AppData", "Local");
                return Path.Combine(local, "QuotaPilot", "logs");
            }
            if (OperatingSystem.IsMacOS()) return Path.Combine(home, "Library", "Application Support", "QuotaPilot", "logs");
            var state = Environment.GetEnvironmentVariable("XDG_STATE_HOME");
            return Path.Combine(string.IsNullOrEmpty(state) ? Path.Combine(home, ".local", "state") : state, "quotapilot", "logs");
        }
    }

    public static string FilePath => Path.Combine(Directory, "tray.log");

    public static bool DebugOn
    {
        get
        {
            var env = Environment.GetEnvironmentVariable("QUOTAPILOT_DEBUG")?.ToLowerInvariant();
            if (!string.IsNullOrEmpty(env) && env is not ("0" or "false" or "off" or "no")) return true;
            return StoredLevel == "debug";
        }
    }

    public static void Info(string name, params (string Key, string Value)[] fields) => Write("INFO", name, fields);
    public static void Warn(string name, params (string Key, string Value)[] fields) => Write("WARN", name, fields);
    public static void Error(string name, params (string Key, string Value)[] fields) => Write("ERROR", name, fields);
    public static void Debug(string name, params (string Key, string Value)[] fields) { if (DebugOn) Write("DEBUG", name, fields); }

    static void Write(string severity, string name, (string Key, string Value)[] fields)
    {
        try
        {
            var line = DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture) + " " + severity + " tray " + name;
            foreach (var (k, v) in fields.OrderBy(f => f.Key, StringComparer.Ordinal))
                line += " " + k + "=" + (v.Contains(' ') || v.Contains('"') ? "\"" + v.Replace('"', '\'') + "\"" : v);
            line = Redact(line, homeOverride ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)).Replace('\n', ' ').Replace('\r', ' ');
            if (line.Length > 600) line = line[..600] + "…";
            lock (Gate)
            {
                System.IO.Directory.CreateDirectory(Directory);
                var path = FilePath;
                if (File.Exists(path) && new FileInfo(path).Length + line.Length + 1 > MaxBytes) Rotate(path);
                File.AppendAllText(path, line + "\n");
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { /* a log must never break the app */ }
    }

    static void Rotate(string path)
    {
        File.Delete($"{path}.{Keep - 1}");
        for (var i = Keep - 2; i >= 1; i--) if (File.Exists($"{path}.{i}")) File.Move($"{path}.{i}", $"{path}.{i + 1}", overwrite: true);
        File.Move(path, path + ".1", overwrite: true);
    }

    static readonly (Regex Pattern, string Replacement)[] Rules =
    [
        (new(@"\b(authorization|api[_-]?key|x-api-key|secret|password|passwd|token|access[_-]?token|refresh[_-]?token|id[_-]?token|cookie|session[_-]?key)\b([""']?\s*[:=]\s*[""']?)((?:bearer|basic|token|digest)\s+)?[^\s""',;&]+", RegexOptions.IgnoreCase | RegexOptions.Compiled), "$1$2[redacted]"),
        (new(@"\bbearer\s+[A-Za-z0-9._~+/=-]{8,}", RegexOptions.IgnoreCase | RegexOptions.Compiled), "Bearer [redacted]"),
        (new(@"\bsk-[A-Za-z0-9_-]{6,}", RegexOptions.Compiled), "[redacted-key]"),
        (new(@"\b(?:ghp|gho|ghu|ghs|github_pat)_[A-Za-z0-9_]{10,}", RegexOptions.Compiled), "[redacted-key]"),
        (new(@"\bAKIA[0-9A-Z]{12,}", RegexOptions.Compiled), "[redacted-key]"),
        (new(@"\bxox[abprs]-[A-Za-z0-9-]{8,}", RegexOptions.Compiled), "[redacted-key]"),
        (new(@"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]*)?", RegexOptions.Compiled), "[redacted-token]"),
        (new(@"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b", RegexOptions.Compiled), "[id]"),
        (new(@"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", RegexOptions.Compiled), "[email]"),
        (new(@"\b(?=[A-Za-z0-9_-]*\d)(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9_-]{32,}\b", RegexOptions.Compiled), "[redacted]"),
    ];

    /// <summary>The text with the home folder shown as <c>~</c> and everything secret-shaped removed. Same rules as the Swift <c>LogRedactor</c>.</summary>
    public static string Redact(string text, string? home = null)
    {
        var result = text;
        if (!string.IsNullOrEmpty(home) && home.Length > 3)
        {
            var trimmed = home.TrimEnd('/', '\\');
            foreach (var form in new[] { trimmed, trimmed.Replace('\\', '/'), trimmed.Replace('/', '\\') }.Distinct().OrderByDescending(f => f.Length))
                result = result.Replace(form, "~", StringComparison.OrdinalIgnoreCase);
        }
        foreach (var (pattern, replacement) in Rules) result = pattern.Replace(result, replacement);
        return result;
    }
}
