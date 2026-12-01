using System.Reflection;

namespace QuotaPilotTray.Core;

/// <summary>The version in the exe's version resource (releases pass <c>-p:Version=&lt;VERSION&gt;</c>); 0.0.0 for a development build.</summary>
public static class AppVersion
{
    public static string Current =>
        typeof(AppVersion).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.0.0";
}
