using System.Globalization;
using System.Runtime.InteropServices;

namespace QuotaPilotTray.Core;

/// <summary>CPU, GPU, temperature, memory and disk readings; a null member is not available (shown as "—").</summary>
public sealed record SystemReading(double? Cpu, double? Gpu, double? TemperatureC, double? Memory, double? Disk);

/// <summary>The card's system line, formatted exactly as on macOS: <c>CPU 54% · GPU 8% · 64°C · RAM 78% · Disk 96%</c>.</summary>
public static class SystemLine
{
    public static readonly string[] Fields = ["cpu", "gpu", "temperature", "memory", "disk"];

    public static string Format(SystemReading r, IReadOnlyCollection<string> fields, bool fahrenheit)
    {
        var parts = new List<string>();
        static string Pct(double v) => v.ToString("0", CultureInfo.InvariantCulture) + "%";
        // A selected reading that is not available yet shows "—" so the line keeps its shape.
        if (fields.Contains("cpu")) parts.Add("CPU " + (r.Cpu is { } c ? Pct(c) : "—"));
        if (fields.Contains("gpu")) parts.Add("GPU " + (r.Gpu is { } g ? Pct(g) : "—"));
        if (fields.Contains("temperature"))
            parts.Add(r.TemperatureC is { } t ? (fahrenheit ? (t * 9 / 5 + 32).ToString("0", CultureInfo.InvariantCulture) + "°F" : t.ToString("0", CultureInfo.InvariantCulture) + "°C") : (fahrenheit ? "—°F" : "—°C"));
        if (fields.Contains("memory")) parts.Add("RAM " + (r.Memory is { } m ? Pct(m) : "—"));
        if (fields.Contains("disk")) parts.Add("Disk " + (r.Disk is { } d ? Pct(d) : "—"));
        return string.Join(" · ", parts);
    }
}

/// <summary>Reads the numbers from the operating system; no administrator rights are needed by any of them.</summary>
public interface ISystemProbe
{
    /// <summary>False when this system has no temperature that an ordinary user can read: the option is then hidden.</summary>
    bool TemperatureSupported { get; }
    /// <summary>
    /// One reading of the selected <paramref name="fields"/> only (null means all); the others are not even touched, because some are
    /// expensive (the GPU counters) or can wake a sleeping GPU. CPU is the load since the previous call that asked for it, so the first
    /// call after it was off reports it as unknown.
    /// </summary>
    SystemReading Read(IReadOnlyCollection<string>? fields = null);
}

public static class ProbeFields
{
    public static bool Wants(IReadOnlyCollection<string>? fields, string field) => fields is null || fields.Contains(field);
}

/// <summary>The text formats of <c>/proc</c> and <c>/sys</c>, parsed apart from the reading so they can be tested anywhere.</summary>
public static class LinuxProc
{
    /// <summary>The first line of <c>/proc/stat</c> as (busy, total) jiffies; null when it is not the aggregate CPU line.</summary>
    public static (double Busy, double Total)? ParseCpu(string? stat)
    {
        var line = stat?.Split('\n').FirstOrDefault(l => l.StartsWith("cpu ", StringComparison.Ordinal));
        if (line is null) return null;
        var v = line.Split(' ', StringSplitOptions.RemoveEmptyEntries).Skip(1).Select(x => double.TryParse(x, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) ? n : 0).ToArray();
        if (v.Length < 4) return null;
        var total = v.Take(8).Sum();
        var idle = v[3] + (v.Length > 4 ? v[4] : 0);
        return (total - idle, total);
    }

    /// <summary>Used share of memory from <c>/proc/meminfo</c> (MemTotal and MemAvailable).</summary>
    public static double? ParseMemory(string? meminfo)
    {
        double? Kb(string key)
        {
            var line = meminfo?.Split('\n').FirstOrDefault(l => l.StartsWith(key + ":", StringComparison.Ordinal));
            var field = line?.Split(' ', StringSplitOptions.RemoveEmptyEntries).Skip(1).FirstOrDefault();
            return double.TryParse(field, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) ? n : null;
        }
        return Kb("MemTotal") is { } total and > 0 && Kb("MemAvailable") is { } avail ? Math.Clamp((total - avail) / total * 100, 0, 100) : null;
    }

    /// <summary>A sysfs temperature in millidegrees (<c>thermal_zone*/temp</c>, <c>hwmon*/temp*_input</c>); null for nonsense values.</summary>
    public static double? ParseMilliCelsius(string? text) =>
        double.TryParse(text?.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var milli) && milli / 1000 is > 0 and < 150 ? milli / 1000 : null;

    public static double? ParsePercent(string? text) =>
        double.TryParse(text?.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var p) && p is >= 0 and <= 100 ? p : null;
}

public static class DiskUsage
{
    /// <summary>Used share of the drive that holds <paramref name="path"/> (the macOS card shows the same).</summary>
    public static double? UsedPercent(string path)
    {
        try
        {
            var drive = new DriveInfo(Path.GetPathRoot(Path.GetFullPath(path)) ?? path);
            return drive.IsReady && drive.TotalSize > 0 ? Math.Clamp((drive.TotalSize - drive.AvailableFreeSpace) * 100.0 / drive.TotalSize, 0, 100) : null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { return null; }
    }
}

public sealed class LinuxProbe(Func<string, string?>? read = null, Func<string, IEnumerable<string>>? list = null) : ISystemProbe
{
    readonly Func<string, string?> read = read ?? (p => { try { return File.ReadAllText(p); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; } });
    readonly Func<string, IEnumerable<string>> list = list ?? (p => { try { return Directory.Exists(p) ? Directory.GetDirectories(p) : []; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; } });
    (double Busy, double Total)? previous;

    /// <summary>Sensors that measure the processor: hwmon chips of the CPU drivers and the CPU thermal zones. Never drives, GPUs, Wi-Fi or batteries.</summary>
    static readonly string[] CpuHwmon = ["coretemp", "k10temp", "zenpower", "cpu_thermal", "cpu-thermal"];
    static readonly string[] CpuZones = ["x86_pkg_temp", "cpu-thermal", "cpu_thermal", "tcpu"];

    IEnumerable<string> TemperatureFiles()
    {
        foreach (var zone in list("/sys/class/thermal").Where(d => Path.GetFileName(d).StartsWith("thermal_zone", StringComparison.Ordinal)))
            if (CpuZones.Contains(read(zone + "/type")?.Trim().ToLowerInvariant())) yield return zone + "/temp";
        foreach (var hwmon in list("/sys/class/hwmon"))
            if (CpuHwmon.Contains(read(hwmon + "/name")?.Trim().ToLowerInvariant())) yield return hwmon + "/temp1_input";
    }

    double? Temperature() =>
        TemperatureFiles().Select(f => LinuxProc.ParseMilliCelsius(read(f))).Where(t => t is not null).Select(t => t!.Value).DefaultIfEmpty(double.NaN).Max() is var m && !double.IsNaN(m) ? m : null;

    public bool TemperatureSupported => Temperature() is not null;

    public SystemReading Read(IReadOnlyCollection<string>? fields = null)
    {
        double? cpu = null;
        if (ProbeFields.Wants(fields, "cpu"))
        {
            if (LinuxProc.ParseCpu(read("/proc/stat")) is { } now)
            {
                if (previous is { } p && now.Total > p.Total) cpu = Math.Clamp((now.Busy - p.Busy) / (now.Total - p.Total) * 100, 0, 100);
                previous = now;
            }
        }
        else previous = null;   // a delta over a long gap would be nonsense when the line comes back
        // AMD exposes the busy percentage in sysfs; other vendors need their own tools, so they show "—". Only read when selected.
        double? gpu = null;
        if (ProbeFields.Wants(fields, "gpu"))
        {
            var busiest = list("/sys/class/drm").Where(d => Path.GetFileName(d).StartsWith("card", StringComparison.Ordinal) && !Path.GetFileName(d).Contains('-'))
                .Select(d => LinuxProc.ParsePercent(read(d + "/device/gpu_busy_percent"))).Where(v => v is not null).Select(v => v!.Value).DefaultIfEmpty(double.NaN).Max();
            gpu = double.IsNaN(busiest) ? null : busiest;
        }
        return new SystemReading(cpu, gpu, ProbeFields.Wants(fields, "temperature") ? Temperature() : null,
            ProbeFields.Wants(fields, "memory") ? LinuxProc.ParseMemory(read("/proc/meminfo")) : null,
            ProbeFields.Wants(fields, "disk") ? DiskUsage.UsedPercent("/") : null);
    }
}

/// <summary>Windows: <c>GetSystemTimes</c>, <c>GlobalMemoryStatusEx</c>, the drive that holds Windows and the "GPU Engine" performance counters (PDH).</summary>
public sealed class WindowsProbe : ISystemProbe, IDisposable
{
    // There is no temperature that Windows hands to a normal user without a driver or administrator rights, so the option is hidden.
    public bool TemperatureSupported => false;

    [StructLayout(LayoutKind.Sequential)] struct FileTime { public uint Low, High; public ulong Value => ((ulong)High << 32) | Low; }
    [StructLayout(LayoutKind.Sequential)] struct MemoryStatus
    {
        public uint Length, MemoryLoad; public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtendedVirtual;
    }
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out FileTime idle, out FileTime kernel, out FileTime user);
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref MemoryStatus status);

    (ulong Busy, ulong Total)? previous;
    readonly GpuCounters gpu = new();

    public SystemReading Read(IReadOnlyCollection<string>? fields = null)
    {
        double? cpu = null;
        if (ProbeFields.Wants(fields, "cpu"))
        {
            if (GetSystemTimes(out var idle, out var kernel, out var user))
            {
                // Kernel time includes idle time.
                var total = kernel.Value + user.Value;
                var busy = total - idle.Value;
                if (previous is { } p && total > p.Total) cpu = Math.Clamp((busy - p.Busy) * 100.0 / (total - p.Total), 0, 100);
                previous = (busy, total);
            }
        }
        else previous = null;
        double? memory = null;
        if (ProbeFields.Wants(fields, "memory"))
        {
            var status = new MemoryStatus { Length = (uint)Marshal.SizeOf<MemoryStatus>() };
            if (GlobalMemoryStatusEx(ref status)) memory = status.MemoryLoad;
        }
        // The GPU counters are the expensive part: they run only while the GPU is selected, and stop (and are released) otherwise.
        double? gpuValue = null;
        if (ProbeFields.Wants(fields, "gpu")) gpuValue = gpu.Read(); else gpu.Pause();
        return new SystemReading(cpu, gpuValue, null, memory, ProbeFields.Wants(fields, "disk") ? DiskUsage.UsedPercent(Environment.SystemDirectory) : null);
    }

    public void Dispose() => gpu.Dispose();
}

/// <summary>
/// GPU utilisation from the "GPU Engine" performance counters through PDH (Task Manager's source). The busiest engine decides, as in Task Manager.
/// The counter list is created again every 30 seconds so new processes are included. Any failure means "not available".
/// </summary>
public sealed class GpuCounters : IDisposable
{
    const uint FormatDouble = 0x200, MoreData = 0x800007D2, Ok = 0;
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQuery(string? source, IntPtr user, out IntPtr query);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr query, string path, IntPtr user, out IntPtr counter);
    [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr query);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhGetFormattedCounterArrayW(IntPtr counter, uint format, ref uint size, ref uint count, IntPtr buffer);
    [DllImport("pdh.dll")] static extern uint PdhCloseQuery(IntPtr query);
    [StructLayout(LayoutKind.Sequential)] struct Item { public IntPtr Name; public uint Status; public double Value; }

    IntPtr query, counter;
    DateTime createdAt;
    double? last;

    public double? Read()
    {
        try
        {
            if (!OperatingSystem.IsWindows()) return null;
            if (query == IntPtr.Zero || DateTime.UtcNow - createdAt > TimeSpan.FromSeconds(30))
            {
                Close();
                if (PdhOpenQuery(null, IntPtr.Zero, out query) != Ok) { query = IntPtr.Zero; return null; }
                if (PdhAddEnglishCounterW(query, @"\GPU Engine(*)\Utilization Percentage", IntPtr.Zero, out counter) != Ok) { Close(); createdAt = DateTime.UtcNow; return null; }
                createdAt = DateTime.UtcNow;
                PdhCollectQueryData(query);   // a rate needs two samples: this is the first one
                return last;
            }
            if (PdhCollectQueryData(query) != Ok) return last;
            uint size = 0, count = 0;
            if (PdhGetFormattedCounterArrayW(counter, FormatDouble, ref size, ref count, IntPtr.Zero) != MoreData || size == 0) return last;
            var buffer = Marshal.AllocHGlobal((int)size);
            try
            {
                if (PdhGetFormattedCounterArrayW(counter, FormatDouble, ref size, ref count, buffer) != Ok) return last;
                var items = new List<(string Name, double Value)>();
                for (var i = 0; i < count; i++)
                {
                    var item = Marshal.PtrToStructure<Item>(buffer + i * Marshal.SizeOf<Item>());
                    if (item.Status is 0 or 0x00000001 or 0x00000002) items.Add((Marshal.PtrToStringUni(item.Name) ?? "", item.Value));
                }
                last = Combine(items);
            }
            finally { Marshal.FreeHGlobal(buffer); }
            return last;
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException or SEHException or ArgumentException or OverflowException) { return null; }
    }

    /// <summary>
    /// Instance names look like <c>pid_123_luid_0x00000000_0x0000A1B2_phys_0_eng_3_engtype_3D</c>. The values of one engine are added over
    /// all processes; the busiest engine is the GPU's utilisation. Null when there are no instances (no GPU counters).
    /// </summary>
    public static double? Combine(IEnumerable<(string Name, double Value)> items)
    {
        var engines = new Dictionary<string, double>();
        foreach (var (name, value) in items)
        {
            var luid = name.IndexOf("luid_", StringComparison.Ordinal);
            if (luid < 0 || !double.IsFinite(value)) continue;
            var engine = name[luid..];
            engines[engine] = engines.GetValueOrDefault(engine) + value;
        }
        return engines.Count == 0 ? null : Math.Clamp(engines.Values.Max(), 0, 100);
    }

    /// <summary>The GPU is not selected: release the query so nothing keeps sampling, and forget the old value.</summary>
    public void Pause() { Close(); last = null; }

    void Close()
    {
        if (query != IntPtr.Zero) PdhCloseQuery(query);
        query = IntPtr.Zero; counter = IntPtr.Zero;
    }

    public void Dispose() => Close();
}

/// <summary>Probe for systems with nothing to read (macOS builds of the tray exist for development only): just the disk.</summary>
public sealed class BasicProbe : ISystemProbe
{
    public bool TemperatureSupported => false;
    public SystemReading Read(IReadOnlyCollection<string>? fields = null) => new(null, null, null, null, ProbeFields.Wants(fields, "disk") ? DiskUsage.UsedPercent("/") : null);
}

public static class SystemProbes
{
    static readonly Lazy<Task<bool>> temperatureSupported = new(() => Task.Run(() => OperatingSystem.IsLinux() && new LinuxProbe().TemperatureSupported));

    /// <summary>Starts the sensor check in the background (sysfs can be slow); the Settings window asks for the answer later.</summary>
    public static void WarmUp() => _ = temperatureSupported.Value;

    /// <summary>A Linux machine may or may not have readable CPU sensors. False until the background check has finished, so the option stays hidden rather than blocking the window.</summary>
    public static bool TemperatureSupportedOnThisSystem => temperatureSupported.Value is { IsCompletedSuccessfully: true } done && done.Result;

    public static ISystemProbe Create() =>
        OperatingSystem.IsWindows() ? new WindowsProbe() : OperatingSystem.IsLinux() ? new LinuxProbe() : new BasicProbe();
}
