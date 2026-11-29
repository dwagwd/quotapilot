using System.Diagnostics;
using System.Runtime.InteropServices;

namespace QuotaPilotTray.Core;

/// <summary>Desktop notification. <c>onClick</c> runs when the person clicks it (best effort: not every system reports clicks).</summary>
public interface INotifier
{
    /// <summary>True when the notification was handed to the system (so the caller may remember it as sent).</summary>
    bool Show(string title, string body, Action onClick);
}

public sealed class NullNotifier : INotifier
{
    public bool Show(string title, string body, Action onClick) => false;
}

public static class NotifierFactory
{
    public static INotifier Create(Action<Action> runOnUi) =>
        OperatingSystem.IsWindows() ? new WindowsBalloonNotifier(runOnUi)
        : OperatingSystem.IsLinux() ? new LinuxNotifier(runOnUi)
        : new NullNotifier();
}

/// <summary>
/// Linux: <c>notify-send</c> (freedesktop notifications) when it is installed, otherwise nothing. With a libnotify that knows
/// <c>--action</c> and <c>--wait</c> a click on the notification is reported, otherwise a plain notification is sent.
/// </summary>
public sealed class LinuxNotifier(Action<Action> runOnUi) : INotifier
{
    public static string? FindNotifySend() =>
        (Environment.GetEnvironmentVariable("PATH") ?? "").Split(':', StringSplitOptions.RemoveEmptyEntries)
            .Select(d => Path.Combine(d, "notify-send")).FirstOrDefault(File.Exists);

    /// <summary>Some notification daemons read the body as markup, so a "&lt;1m" must be escaped.</summary>
    public static string EscapeMarkup(string s) => s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;");

    public bool Show(string title, string body, Action onClick)
    {
        var exe = FindNotifySend();
        if (exe is null) return false;
        body = EscapeMarkup(body);
        _ = Task.Run(() =>
        {
            var started = DateTime.UtcNow;
            // "--" ends the options, so a title that starts with "-" is not read as one.
            var code = Run(exe, ["--app-name=QuotaPilot", "--action=open=Open", "--wait", "--expire-time=15000", "--", title, body], out var output);
            if (code == 0) { if (output.Trim() == "open") runOnUi(onClick); }
            // An older notify-send does not know --action or --wait and fails at once, before showing anything: send the plain one.
            else if (code > 0 && DateTime.UtcNow - started < TimeSpan.FromSeconds(3)) Run(exe, ["--app-name=QuotaPilot", "--", title, body], out _);
        });
        return true;
    }

    /// <summary>Exit code of notify-send; -1 when it could not run, -2 when it had to be stopped.</summary>
    static int Run(string exe, string[] args, out string output)
    {
        output = "";
        try
        {
            var psi = new ProcessStartInfo(exe) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false };
            foreach (var a in args) psi.ArgumentList.Add(a);
            using var p = Process.Start(psi);
            if (p is null) return -1;
            if (!p.WaitForExit(60000)) { try { p.Kill(); } catch (InvalidOperationException) { } return -2; }
            output = p.StandardOutput.ReadToEnd();
            return p.ExitCode;
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { return -1; }
    }
}

/// <summary>
/// Windows: a notification-area balloon through Shell_NotifyIcon. Windows 10 and 11 show it as a normal toast in the action center, it needs no
/// installer, package or app registration, and it reports clicks (NIN_BALLOONUSERCLICK). A short-lived second icon carries each balloon and is
/// removed when the balloon is clicked, hidden or timed out.
/// </summary>
public sealed class WindowsBalloonNotifier(Action<Action> runOnUi) : INotifier, IDisposable
{
    const uint NIM_ADD = 0, NIM_DELETE = 2, NIF_MESSAGE = 1, NIF_ICON = 2, NIF_TIP = 4, NIF_INFO = 0x10, NIIF_INFO = 1, NIIF_NOSOUND = 0x10;
    const uint WM_APP_NOTIFY = 0x8001, NIN_BALLOONHIDE = 0x403, NIN_BALLOONTIMEOUT = 0x404, NIN_BALLOONUSERCLICK = 0x405;
    const int GWLP_WNDPROC = -4;
    static readonly IntPtr HWND_MESSAGE = new(-3);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct NOTIFYICONDATA
    {
        public uint cbSize; public IntPtr hWnd; public uint uID; public uint uFlags; public uint uCallbackMessage; public IntPtr hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szTip;
        public uint dwState, dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string szInfo;
        public uint uVersion;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string szInfoTitle;
        public uint dwInfoFlags;
        public Guid guidItem; public IntPtr hBalloonIcon;
    }

    delegate IntPtr WndProc(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern bool Shell_NotifyIconW(uint message, ref NOTIFYICONDATA data);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr ExtractIconW(IntPtr hInst, string file, uint index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowExW(uint exStyle, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int index, IntPtr value);
    [DllImport("user32.dll")] static extern IntPtr CallWindowProcW(IntPtr prev, IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr hWnd);
    [DllImport("user32.dll")] static extern IntPtr LoadIconW(IntPtr hInst, IntPtr name);

    IntPtr hwnd, previousProc, icon;
    WndProc? proc; // kept alive for the window
    uint nextId = 100;
    readonly Dictionary<uint, Action> pending = new();

    bool EnsureWindow()
    {
        if (hwnd != IntPtr.Zero) return true;
        // A message-only window of the predefined STATIC class, subclassed to see the balloon events; it lives on the UI thread, whose message loop delivers them.
        hwnd = CreateWindowExW(0, "STATIC", "QuotaPilotNotify", 0, 0, 0, 0, 0, HWND_MESSAGE, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (hwnd == IntPtr.Zero) return false;
        proc = OnMessage;
        try { previousProc = SetWindowLongPtr(hwnd, GWLP_WNDPROC, Marshal.GetFunctionPointerForDelegate(proc)); }
        catch (EntryPointNotFoundException) { previousProc = IntPtr.Zero; }
        if (previousProc == IntPtr.Zero)
        {
            // Without the subclass no click would arrive: start clean next time instead of keeping a half-made window.
            DestroyWindow(hwnd); hwnd = IntPtr.Zero; proc = null;
            return false;
        }
        var exe = Environment.ProcessPath;
        icon = exe is null ? IntPtr.Zero : ExtractIconW(IntPtr.Zero, exe, 0);
        if (icon.ToInt64() <= 1) icon = LoadIconW(IntPtr.Zero, new IntPtr(32512)); // IDI_APPLICATION
        return true;
    }

    IntPtr OnMessage(IntPtr h, uint msg, IntPtr wParam, IntPtr lParam)
    {
        if (msg == WM_APP_NOTIFY)
        {
            var id = (uint)wParam.ToInt64();
            var ev = (uint)(lParam.ToInt64() & 0xFFFF);
            if (ev is NIN_BALLOONUSERCLICK or NIN_BALLOONTIMEOUT or NIN_BALLOONHIDE)
            {
                if (pending.Remove(id, out var click)) { Remove(id); if (ev == NIN_BALLOONUSERCLICK) runOnUi(click); }
            }
            return IntPtr.Zero;
        }
        return CallWindowProcW(previousProc, h, msg, wParam, lParam);
    }

    NOTIFYICONDATA Data(uint id) => new()
    {
        cbSize = (uint)Marshal.SizeOf<NOTIFYICONDATA>(), hWnd = hwnd, uID = id, hIcon = icon, szTip = "QuotaPilot", szInfo = "", szInfoTitle = "",
        uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP, uCallbackMessage = WM_APP_NOTIFY,
    };

    void Remove(uint id) { var d = Data(id); Shell_NotifyIconW(NIM_DELETE, ref d); }

    /// <summary>Removes balloons still pending and the message window, so Quit leaves no ghost icon.</summary>
    public void Dispose()
    {
        if (hwnd == IntPtr.Zero) return;
        foreach (var id in pending.Keys.ToList()) Remove(id);
        pending.Clear();
        DestroyWindow(hwnd);
        hwnd = IntPtr.Zero;
    }

    public bool Show(string title, string body, Action onClick)
    {
        try
        {
            if (!EnsureWindow()) return false;
            var id = nextId++;
            var d = Data(id);
            d.uFlags |= NIF_INFO;
            d.szInfoTitle = title.Length > 63 ? title[..63] : title;
            d.szInfo = body.Length > 255 ? body[..255] : body;
            d.dwInfoFlags = NIIF_INFO;
            if (!Shell_NotifyIconW(NIM_ADD, ref d)) return false;
            pending[id] = onClick;
            // Some systems never send a timeout (notifications disabled, focus assist): do not leave the icon behind.
            _ = Task.Delay(TimeSpan.FromSeconds(60)).ContinueWith(_ => runOnUi(() => { if (pending.Remove(id)) Remove(id); }));
            return true;
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException or MarshalDirectiveException) { return false; }
    }
}
