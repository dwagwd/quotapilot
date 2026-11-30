using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class SystemReadingsTests
{
    [Fact]
    public void LineIsFormattedLikeMacOS()
    {
        var all = new SystemReading(54.4, 8, 64.2, 77.6, 96);
        Assert.Equal("CPU 54% · GPU 8% · 64°C · RAM 78% · Disk 96%", SystemLine.Format(all, SystemLine.Fields, false));
        Assert.Equal("CPU 54% · 148°F", SystemLine.Format(all, new[] { "cpu", "temperature" }, true));
        Assert.Equal("", SystemLine.Format(all, [], false));
        // A selected reading that is not available shows a dash and keeps the shape.
        Assert.Equal("CPU — · GPU — · —°C · RAM 10% · Disk —", SystemLine.Format(new SystemReading(null, null, null, 10, null), SystemLine.Fields, false));
    }

    const string Stat1 = "cpu  100 0 100 800 0 0 0 0 0 0\ncpu0 50 0 50 400 0 0 0 0 0 0\n";
    const string Stat2 = "cpu  200 0 200 1000 0 0 0 0 0 0\ncpu0 1 0 1 1 0 0 0 0 0 0\n";

    [Fact]
    public void ProcStatGivesBusyAndTotal()
    {
        Assert.Equal((200.0, 1000.0), LinuxProc.ParseCpu(Stat1));
        Assert.Null(LinuxProc.ParseCpu("intr 1 2 3"));
        Assert.Null(LinuxProc.ParseCpu(null));
        // iowait counts as idle.
        Assert.Equal((100.0, 200.0), LinuxProc.ParseCpu("cpu 50 0 50 50 50 0 0 0"));
    }

    [Fact]
    public void MeminfoGivesUsedShareFromAvailable()
    {
        Assert.Equal(75.0, LinuxProc.ParseMemory("MemTotal:  1000 kB\nMemFree: 10 kB\nMemAvailable:  250 kB\n"));
        Assert.Null(LinuxProc.ParseMemory("MemTotal: 1000 kB\n"));
        Assert.Null(LinuxProc.ParseMemory(""));
    }

    [Theory]
    [InlineData("64000\n", 64.0)]
    [InlineData("0", null)]
    [InlineData("-5000", null)]
    [InlineData("900000", null)]
    [InlineData("abc", null)]
    public void SysfsTemperatureIsMillidegrees(string text, double? expected) => Assert.Equal(expected, LinuxProc.ParseMilliCelsius(text));

    [Fact]
    public void LinuxProbeReadsCpuAsDeltaAndTheOtherNumbers()
    {
        var files = new Dictionary<string, string?>
        {
            ["/proc/stat"] = Stat1, ["/proc/meminfo"] = "MemTotal: 1000 kB\nMemAvailable: 400 kB\n",
            ["/sys/class/thermal/thermal_zone0/type"] = "acpitz", ["/sys/class/thermal/thermal_zone0/temp"] = "95000",     // not the CPU
            ["/sys/class/thermal/thermal_zone1/type"] = "x86_pkg_temp", ["/sys/class/thermal/thermal_zone1/temp"] = "71000",
            ["/sys/class/hwmon/hwmon0/name"] = "nvme", ["/sys/class/hwmon/hwmon0/temp1_input"] = "99000",              // a drive
            ["/sys/class/hwmon/hwmon1/name"] = "amdgpu", ["/sys/class/hwmon/hwmon1/temp1_input"] = "98000",            // the GPU
            ["/sys/class/hwmon/hwmon2/name"] = "coretemp", ["/sys/class/hwmon/hwmon2/temp1_input"] = "60000",
            ["/sys/class/drm/card0/device/gpu_busy_percent"] = "37", ["/sys/class/drm/card0-DP-1/device/gpu_busy_percent"] = "99",
        };
        var dirs = new Dictionary<string, string[]>
        {
            ["/sys/class/thermal"] = ["/sys/class/thermal/thermal_zone0", "/sys/class/thermal/thermal_zone1", "/sys/class/thermal/cooling_device0"],
            ["/sys/class/drm"] = ["/sys/class/drm/card0", "/sys/class/drm/card0-DP-1"],
            ["/sys/class/hwmon"] = ["/sys/class/hwmon/hwmon0", "/sys/class/hwmon/hwmon1", "/sys/class/hwmon/hwmon2"],
        };
        var probe = new LinuxProbe(p => files.GetValueOrDefault(p), p => dirs.GetValueOrDefault(p) ?? []);
        var first = probe.Read();
        Assert.Null(first.Cpu);                     // needs two samples
        Assert.Equal(60.0, first.Memory);
        Assert.Equal(71.0, first.TemperatureC);     // the hottest CPU sensor; the drive, the GPU and the ACPI zone are ignored
        Assert.Equal(37.0, first.Gpu);              // connectors (card0-DP-1) are not GPUs
        files["/proc/stat"] = Stat2;
        // Stat1: busy 200 of 1000; Stat2: busy 400 of 1400 -> (400-200)/(1400-1000) = 50%.
        Assert.Equal(50.0, probe.Read().Cpu);
        Assert.True(probe.TemperatureSupported);
    }

    [Fact]
    public void LinuxProbeReadsOnlyTheSelectedFields()
    {
        var reads = new List<string>();
        var probe = new LinuxProbe(p => { reads.Add(p); return p == "/proc/meminfo" ? "MemTotal: 1000 kB\nMemAvailable: 500 kB\n" : null; },
            p => { reads.Add("list:" + p); return []; });
        var r = probe.Read(["memory"]);
        Assert.Equal(50.0, r.Memory);
        Assert.Null(r.Cpu); Assert.Null(r.Gpu); Assert.Null(r.TemperatureC);
        Assert.Equal(["/proc/meminfo"], reads);     // no thermal, drm, hwmon or /proc/stat access: a sleeping GPU is left alone
        reads.Clear();
        probe.Read([]);
        Assert.Empty(reads);
    }

    [Fact]
    public void CpuLoadStartsFreshWhenTheReadingIsSelectedAgain()
    {
        var stat = Stat1;
        var probe = new LinuxProbe(p => p == "/proc/stat" ? stat : null, _ => []);
        Assert.Null(probe.Read(["cpu"]).Cpu);
        stat = Stat2;
        Assert.Equal(50.0, probe.Read(["cpu"]).Cpu);
        probe.Read(["memory"]);                       // CPU deselected for a while
        stat = "cpu  900 0 900 5000 0 0 0 0 0 0\n";
        Assert.Null(probe.Read(["cpu"]).Cpu);         // no delta against the old sample
    }

    [Fact]
    public void ShortProcStatLinesDoNotThrow()
    {
        Assert.Equal((6.0, 10.0), LinuxProc.ParseCpu("cpu 1 2 3 4"));
        Assert.Null(LinuxProc.ParseCpu("cpu 1 2 3"));
    }

    [Fact]
    public void LinuxProbeWithoutSensorsHidesTemperatureAndShowsDashesForGpu()
    {
        var probe = new LinuxProbe(_ => null, _ => []);
        Assert.False(probe.TemperatureSupported);
        var r = probe.Read();
        Assert.Null(r.TemperatureC); Assert.Null(r.Gpu); Assert.Null(r.Memory);
    }

    [Fact]
    public void GpuEngineCountersAreSummedPerEngineAndTheBusiestWins()
    {
        var items = new[]
        {
            ("pid_10_luid_0x00000000_0x0000A1_phys_0_eng_0_engtype_3D", 30.0), ("pid_22_luid_0x00000000_0x0000A1_phys_0_eng_0_engtype_3D", 25.5),
            ("pid_10_luid_0x00000000_0x0000A1_phys_0_eng_1_engtype_Copy", 70.0), ("garbage", 99.0),
        };
        Assert.Equal(70.0, GpuCounters.Combine(items));
        Assert.Equal(100.0, GpuCounters.Combine([("pid_1_luid_0x0_0x1_phys_0_eng_0_engtype_3D", 80.0), ("pid_2_luid_0x0_0x1_phys_0_eng_0_engtype_3D", 60.0)]));
        Assert.Null(GpuCounters.Combine([]));
        Assert.Null(GpuCounters.Combine([("garbage", 5.0)]));
    }

    [Fact]
    public void RealProbeOfThisSystemGivesSaneNumbers()
    {
        // Runs on whatever system the tests run on (Windows CI exercises GetSystemTimes, GlobalMemoryStatusEx and the GPU counters).
        var probe = SystemProbes.Create();
        probe.Read();
        Thread.Sleep(300);
        var r = probe.Read();
        foreach (var v in new[] { r.Cpu, r.Gpu, r.Memory, r.Disk })
            if (v is { } n) Assert.InRange(n, 0, 100);
        if (OperatingSystem.IsWindows() || OperatingSystem.IsLinux()) { Assert.NotNull(r.Memory); Assert.NotNull(r.Disk); Assert.NotNull(r.Cpu); }
        if (OperatingSystem.IsWindows()) { Assert.False(probe.TemperatureSupported); Assert.Null(r.TemperatureC); }
        (probe as IDisposable)?.Dispose();
    }

    [Fact]
    public void SettingsKeepSelectedFieldsInOrderAndRejectUnknownOnes()
    {
        var path = Path.Combine(Path.GetTempPath(), "qp-sys-" + Guid.NewGuid().ToString("N") + ".json");
        var m = new SettingsModel(new FakeCli(), new FakeAutostart(), new Loc("en"), new TraySettings(), path);
        m.SetSystemField("memory", true); m.SetSystemField("cpu", true); m.SetSystemField("nonsense", true);
        Assert.Equal(["cpu", "memory"], m.Tray.SystemFields);
        m.SetSystemField("memory", false); m.SetFahrenheit(true);
        var again = TraySettings.Load(path);
        Assert.Equal(["cpu"], again.SystemFields);
        Assert.True(again.Fahrenheit);
        Assert.Equal(["cpu"], CardOptions.From(again).SystemFields);
        File.WriteAllText(path, "{\"SystemFields\":[\"gpu\",\"bad\",\"gpu\"]}");
        Assert.Equal(["gpu"], TraySettings.Load(path).SystemFields);
    }

    [Fact]
    public void LoadedSettingsDropATemperatureThatThisSystemCanNeverShow()
    {
        var path = Path.Combine(Path.GetTempPath(), "qp-sys-" + Guid.NewGuid().ToString("N") + ".json");
        File.WriteAllText(path, "{\"SystemFields\":[\"cpu\",\"temperature\"]}");
        var loaded = TraySettings.Load(path).SystemFields;
        Assert.Equal(OperatingSystem.IsLinux() ? ["cpu", "temperature"] : ["cpu"], loaded);
    }
}
