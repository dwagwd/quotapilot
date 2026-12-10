using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Avalonia.Controls;

namespace QuotaPilotTray.UI;

/// <summary>Windows: keeps a window from taking focus when it is clicked (WS_EX_NOACTIVATE) and out of Alt+Tab (WS_EX_TOOLWINDOW). Avalonia has no cross-platform "never
/// activate" flag; <c>ShowActivated = false</c> covers the first show, this covers the clicks. Elsewhere the window manager decides, and failures are ignored.</summary>
internal static class NoActivate
{
    const int GwlExStyle = -20;
    const int WsExToolWindow = 0x00000080, WsExNoActivate = 0x08000000;

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hWnd);

    public static void Apply(Window window) => Set(window, true);

    /// <summary>Windows: the window that has the keyboard focus now (zero elsewhere or on failure), to hand focus back to it after Pilot's menu.</summary>
    public static IntPtr Foreground()
    {
        if (!OperatingSystem.IsWindows()) return IntPtr.Zero;
        try { return GetForegroundWindow(); }
        catch (Exception e) when (e is not OutOfMemoryException) { return IntPtr.Zero; }
    }

    /// <summary>Windows: gives the focus back to <paramref name="previous"/> unless it is zero or is <paramref name="window"/> itself. The system may refuse; that is ignored.</summary>
    public static void HandBack(Window window, IntPtr previous)
    {
        if (!OperatingSystem.IsWindows() || previous == IntPtr.Zero) return;
        try
        {
            if (window.TryGetPlatformHandle()?.Handle is { } own && own == previous) return;
            SetForegroundWindow(previous);
        }
        catch (Exception e) when (e is not OutOfMemoryException) { }
    }

    /// <summary>Turns the "never activate" style on or off (off while a context menu is open, so the menu can close when another window is clicked).</summary>
    public static void Set(Window window, bool noActivate)
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            if (window.TryGetPlatformHandle()?.Handle is { } handle && handle != IntPtr.Zero)
            {
                var style = GetWindowLong(handle, GwlExStyle);
                SetWindowLong(handle, GwlExStyle, noActivate ? style | WsExNoActivate | WsExToolWindow : (style & ~WsExNoActivate) | WsExToolWindow);
            }
        }
        catch (Exception e) when (e is not OutOfMemoryException) { }
    }
}

/// <summary>Whether the system asks for less motion: Windows "Show animations in Windows" off (SPI_GETCLIENTAREAANIMATION), GNOME "enable-animations" off. When it cannot be told,
/// Pilot's one short animation on a mood change still runs; nothing loops.</summary>
internal static class ReduceMotion
{
    const uint SpiGetClientAreaAnimation = 0x1042;
    [DllImport("user32.dll", SetLastError = true)] static extern bool SystemParametersInfo(uint action, uint param, ref int value, uint winIni);

    static volatile bool linuxReduced;

    /// <summary>The Linux answer needs a process, so it is read once off the UI thread (call at start); Windows answers at once.</summary>
    public static void WarmUp()
    {
        if (!OperatingSystem.IsLinux()) return;
        _ = Task.Run(() =>
        {
            try
            {
                using var process = Process.Start(new ProcessStartInfo("gsettings", "get org.gnome.desktop.interface enable-animations")
                { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true });
                if (process is null) return;
                if (!process.WaitForExit(1500)) { try { process.Kill(); } catch (Exception e) when (e is not OutOfMemoryException) { } return; }
                linuxReduced = process.StandardOutput.ReadToEnd().Trim() == "false";
            }
            catch (Exception e) when (e is not OutOfMemoryException) { }
        });
    }

    public static bool IsOn()
    {
        try
        {
            if (OperatingSystem.IsWindows())
            {
                var enabled = 1;
                return SystemParametersInfo(SpiGetClientAreaAnimation, 0, ref enabled, 0) && enabled == 0;
            }
            return OperatingSystem.IsLinux() && linuxReduced;
        }
        catch (Exception e) when (e is not OutOfMemoryException) { return false; }
    }
}
