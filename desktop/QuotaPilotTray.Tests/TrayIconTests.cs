using Avalonia;
using Avalonia.Headless.XUnit;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

public class TrayIconTests
{
    static string OutDir()
    {
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        return dir;
    }

    static readonly byte[] PngMagic = [0x89, 0x50, 0x4E, 0x47];

    static StatusSnapshot Snapshot(
        QuotaDisplay display = QuotaDisplay.Used,
        IReadOnlyList<QuotaWindow>? windows = null,
        ClaudeSource? claude = null) =>
        new("0.10.0", Now, windows ?? [], null, null, new Dictionary<string, string>(), Claude: claude)
        {
            Display = display,
        };

    static QuotaWindow Window(double? used, bool limitReached = false, double? resetsAt = null, string name = "Codex") =>
        new("id", name, null, used, resetsAt, 300, limitReached);

    [Theory]
    [InlineData("ok.json", "92", Severity.Critical)]
    [InlineData("limit-reached.json", "100", Severity.Critical)]
    [InlineData("client-missing.json", "12", Severity.Ok)]
    [InlineData("client-unusable.json", "12", Severity.Ok)]
    [InlineData("deepseek-antigravity.json", "40", Severity.Ok)]
    [InlineData("multi-agent.json", "92", Severity.Critical)]
    [InlineData("budget.json", "92", Severity.Critical)]
    public void FixturesProduceExpectedModel(string fixture, string expectedText, Severity expectedSeverity)
    {
        var snapshot = Load(fixture);
        var model = TrayIconModel.From(snapshot);
        Assert.NotNull(model);
        Assert.Equal(expectedText, model!.Text);
        Assert.Equal(expectedSeverity, model.Severity);
        Assert.Contains(expectedText + "%", Format.Tooltip(snapshot, Now, En));
    }

    [Fact]
    public void EmptyFixtureAndNullSnapshotReturnNull()
    {
        var empty = Load("empty.json");
        Assert.Null(TrayIconModel.From(empty));
        Assert.Equal(En["tip.none"], Format.Tooltip(empty, Now, En));
        Assert.Null(TrayIconModel.From(null));
    }

    [Fact]
    public void ErrorModelHasBangAndUnknownSeverity()
    {
        Assert.Equal("!", TrayIconModel.Error.Text);
        Assert.Equal(Severity.Unknown, TrayIconModel.Error.Severity);
    }

    [Theory]
    [InlineData(74.0, QuotaDisplay.Used, "74", Severity.Ok)]
    [InlineData(74.4, QuotaDisplay.Used, "74", Severity.Ok)]
    [InlineData(74.5, QuotaDisplay.Used, "75", Severity.Ok)]
    [InlineData(74.9, QuotaDisplay.Used, "75", Severity.Ok)]
    [InlineData(75.0, QuotaDisplay.Used, "75", Severity.Warning)]
    [InlineData(89.0, QuotaDisplay.Used, "89", Severity.Warning)]
    [InlineData(89.9, QuotaDisplay.Used, "90", Severity.Warning)]
    [InlineData(90.0, QuotaDisplay.Used, "90", Severity.Critical)]
    [InlineData(74.0, QuotaDisplay.Remaining, "26", Severity.Ok)]
    [InlineData(75.0, QuotaDisplay.Remaining, "25", Severity.Warning)]
    [InlineData(89.0, QuotaDisplay.Remaining, "11", Severity.Warning)]
    [InlineData(90.0, QuotaDisplay.Remaining, "10", Severity.Critical)]
    public void ThresholdsAndUsedVsRemainingUseUsedForSeverity(double used, QuotaDisplay display, string expectedText, Severity expectedSeverity)
    {
        var snapshot = Snapshot(display, [Window(used)]);
        var model = TrayIconModel.From(snapshot);
        Assert.NotNull(model);
        Assert.Equal(expectedText, model!.Text);
        Assert.Equal(expectedSeverity, model.Severity);
    }

    [Theory]
    [InlineData(20.0, QuotaDisplay.Used, "100")]
    [InlineData(null, QuotaDisplay.Used, "100")]
    [InlineData(20.0, QuotaDisplay.Remaining, "0")]
    [InlineData(null, QuotaDisplay.Remaining, "0")]
    public void LimitReachedCountsAs100Used(double? used, QuotaDisplay display, string expectedText)
    {
        var snapshot = Snapshot(display, [Window(used, limitReached: true)]);
        var model = TrayIconModel.From(snapshot);
        Assert.NotNull(model);
        Assert.Equal(expectedText, model!.Text);
        Assert.Equal(Severity.Critical, model.Severity);
    }

    [Theory]
    [InlineData(QuotaDisplay.Used, "85")]
    [InlineData(QuotaDisplay.Remaining, "15")]
    public void EstimateFallbackUsesHighestEstimateWithUnknownSeverity(QuotaDisplay display, string expectedText)
    {
        var estimate = new ClaudeEstimate(Now, [
            new EstimateWindow("claude:five_hour:desktop", "Claude Code", 34.5, 300, true, Now),
            new EstimateWindow("claude:seven_day:desktop", "Claude Code", 85.0, 10080, false, Now),
        ]);
        var snapshot = Snapshot(display, windows: [], claude: new ClaudeSource(null, false, null, estimate));
        var model = TrayIconModel.From(snapshot);
        Assert.NotNull(model);
        Assert.Equal(expectedText, model!.Text);
        Assert.Equal(Severity.Unknown, model.Severity);
        Assert.Contains("≈" + expectedText + "%", Format.Tooltip(snapshot, Now, En));
    }

    public static IEnumerable<object[]> RenderCases()
    {
        var samples = new (string Text, Severity Severity)[]
        {
            ("0", Severity.Ok),
            ("42", Severity.Ok),
            ("80", Severity.Warning),
            ("90", Severity.Critical),
            ("100", Severity.Critical),
            ("!", Severity.Unknown),
        };
        int[] sizes = [16, 20, 24, 32];
        foreach (var (text, severity) in samples)
            foreach (var size in sizes)
                yield return [text, severity, size];
    }

    [AvaloniaTheory]
    [MemberData(nameof(RenderCases))]
    public void RendersTrayIconToPng(string text, Severity severity, int size)
    {
        var model = new TrayIconModel(text, severity);
        using var bitmap = TrayIconRenderer.Render(model, size);
        Assert.Equal(new PixelSize(size, size), bitmap.PixelSize);

        var tag = text == "!" ? "error" : text;
        var path = Path.Combine(OutDir(), $"tray-icon-{tag}-{size}.png");
        bitmap.Save(path);

        var bytes = File.ReadAllBytes(path);
        Assert.True(bytes.Length > 100, $"tray-icon-{tag}-{size}.png looks blank ({bytes.Length} bytes)");
        Assert.Equal(PngMagic, bytes.Take(4).ToArray());
    }

    [AvaloniaFact]
    public void RenderedIconsDifferAcrossSeveritiesAndTexts()
    {
        static byte[] Png(TrayIconModel model)
        {
            using var bitmap = TrayIconRenderer.Render(model, 32);
            using var stream = new MemoryStream();
            bitmap.Save(stream);
            return stream.ToArray();
        }

        Assert.NotEqual(Png(new("42", Severity.Ok)), Png(new("42", Severity.Warning)));
        Assert.NotEqual(Png(new("42", Severity.Warning)), Png(new("42", Severity.Critical)));
        Assert.NotEqual(Png(new("42", Severity.Ok)), Png(new("90", Severity.Ok)));
        Assert.NotEqual(Png(new("100", Severity.Critical)), Png(TrayIconModel.Error));
    }

    sealed class FakeStatusSource(StatusResult result) : IStatusSource
    {
        public StatusResult Next { get; set; } = result;
        public Task<StatusResult> FetchAsync(CancellationToken ct) => Task.FromResult(Next);
    }

    static TrayController CreateController(FakeStatusSource source, string dir)
    {
        Directory.CreateDirectory(dir);
        var settingsPath = Path.Combine(dir, "settings.json");
        var prefs = new TraySettings { AlwaysOnTop = false, CompanionEnabled = false };
        return new TrayController(source, new FakeAutostart(), En, showCardAfterFirstRead: false,
            cliConfig: new FakeCli(), traySettings: prefs, settingsPath: settingsPath, hadSettingsFile: true);
    }

    [AvaloniaFact]
    public async Task SetIconReusesLogoSkipsUnchangedAndFallsBackOnRenderError()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-trayicon-test-" + Guid.NewGuid().ToString("N"));
        var source = new FakeStatusSource(new StatusResult(null, "err.cliFailed", "init"));
        using var controller = CreateController(source, dir);
        try
        {
            Assert.Same(controller.LogoIconForTest, controller.TrayIconForTest.Icon);
            Assert.Null(controller.CurrentIconModelForTest);

            // Wait for FirstRefreshAsync (started in ctor) to finish so RefreshAsync() is not skipped by `fetching`.
            for (var i = 0; i < 200 && controller.CurrentIconModelForTest is null; i++) await Task.Delay(10);
            Assert.Equal(TrayIconModel.Error, controller.CurrentIconModelForTest);

            // Null restores the cached logo icon.
            controller.SetIcon(null);
            Assert.Same(controller.LogoIconForTest, controller.TrayIconForTest.Icon);
            Assert.Null(controller.CurrentIconModelForTest);

            // Setting null when already on logo is a no-op.
            controller.SetIcon(null);
            Assert.Same(controller.LogoIconForTest, controller.TrayIconForTest.Icon);

            // Non-null model renders a new WindowIcon.
            controller.SetIcon(new TrayIconModel("42", Severity.Ok));
            var rendered = controller.TrayIconForTest.Icon;
            Assert.NotNull(rendered);
            Assert.NotSame(controller.LogoIconForTest, rendered);
            Assert.Equal(new TrayIconModel("42", Severity.Ok), controller.CurrentIconModelForTest);

            // Equal model skips re-render (A8).
            controller.SetIcon(new TrayIconModel("42", Severity.Ok));
            Assert.Same(rendered, controller.TrayIconForTest.Icon);

            // Different model re-renders.
            controller.SetIcon(new TrayIconModel("90", Severity.Critical));
            Assert.NotSame(rendered, controller.TrayIconForTest.Icon);

            // Null restores the cached logo icon.
            controller.SetIcon(null);
            Assert.Same(controller.LogoIconForTest, controller.TrayIconForTest.Icon);
            Assert.Null(controller.CurrentIconModelForTest);

            // Rendering exception falls back to logo without crashing.
            controller.SetIcon(new TrayIconModel("42", Severity.Ok));
            Assert.NotSame(controller.LogoIconForTest, controller.TrayIconForTest.Icon);
            controller.SetIcon(new TrayIconModel(null!, Severity.Ok));
            Assert.Same(controller.LogoIconForTest, controller.TrayIconForTest.Icon);
            Assert.Null(controller.CurrentIconModelForTest);

            // RefreshAsync success sets model from snapshot.
            source.Next = new StatusResult(Load("ok.json"), null, null);
            await controller.RefreshAsync();
            Assert.Equal(new TrayIconModel("92", Severity.Critical), controller.CurrentIconModelForTest);
            var okIcon = controller.TrayIconForTest.Icon;
            Assert.NotSame(controller.LogoIconForTest, okIcon);

            // RefreshAsync failure sets TrayIconModel.Error.
            source.Next = new StatusResult(null, "err.cliFailed", "boom");
            await controller.RefreshAsync();
            Assert.Equal(TrayIconModel.Error, controller.CurrentIconModelForTest);
            Assert.NotSame(okIcon, controller.TrayIconForTest.Icon);

            // RefreshAsync with empty snapshot restores logo.
            source.Next = new StatusResult(Load("empty.json"), null, null);
            await controller.RefreshAsync();
            Assert.Null(controller.CurrentIconModelForTest);
            Assert.Same(controller.LogoIconForTest, controller.TrayIconForTest.Icon);

            // ApplyLanguage updates icon from last snapshot immediately before its background refresh completes.
            source.Next = new StatusResult(Load("ok.json"), null, null);
            await controller.RefreshAsync();
            Assert.Equal(new TrayIconModel("92", Severity.Critical), controller.CurrentIconModelForTest);
            controller.ApplyLanguage(Zh);
            Assert.Equal(new TrayIconModel("92", Severity.Critical), controller.CurrentIconModelForTest);
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
    }
}
