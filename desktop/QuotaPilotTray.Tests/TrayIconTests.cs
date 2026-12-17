using Avalonia;
using Avalonia.Headless.XUnit;
using Avalonia.Threading;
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
    [InlineData(double.NaN)]
    [InlineData(double.PositiveInfinity)]
    [InlineData(double.NegativeInfinity)]
    public void NonFinitePercentagesReturnNullExceptWhenLimitReached(double used)
    {
        foreach (var display in new[] { QuotaDisplay.Used, QuotaDisplay.Remaining })
        {
            Assert.Null(TrayIconModel.From(Snapshot(display, [Window(used)])));

            var estimate = new ClaudeEstimate(Now, [new EstimateWindow("claude:five_hour:desktop", "Claude Code", used, 300, true, Now)]);
            Assert.Null(TrayIconModel.From(Snapshot(display, windows: [], claude: new ClaudeSource(null, false, null, estimate))));
        }

        var reached = TrayIconModel.From(Snapshot(QuotaDisplay.Used, [Window(used, limitReached: true)]));
        Assert.Equal(new TrayIconModel("100", Severity.Critical), reached);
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
        public Func<CancellationToken, Task<StatusResult>>? OnFetch { get; set; }
        public int FetchCount { get; private set; }

        public Task<StatusResult> FetchAsync(CancellationToken ct)
        {
            FetchCount++;
            return OnFetch is { } fn ? fn(ct) : Task.FromResult(Next);
        }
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

            // ApplyLanguage updates icon and tooltip from last snapshot immediately while its background refresh is blocked.
            var futureReset = DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 3600;
            source.Next = new StatusResult(Snapshot(QuotaDisplay.Used, [Window(92, resetsAt: futureReset)]), null, null);
            await controller.RefreshAsync();
            Assert.Equal(new TrayIconModel("92", Severity.Critical), controller.CurrentIconModelForTest);
            var enTip = controller.TrayIconForTest.ToolTipText;
            controller.SetIcon(new TrayIconModel("1", Severity.Ok));
            var blocked = new TaskCompletionSource<StatusResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            source.OnFetch = _ => blocked.Task;
            controller.ApplyLanguage(Zh);
            Assert.Equal(new TrayIconModel("92", Severity.Critical), controller.CurrentIconModelForTest);
            Assert.NotEqual(enTip, controller.TrayIconForTest.ToolTipText);
            Assert.Contains("92%", controller.TrayIconForTest.ToolTipText);
            blocked.TrySetResult(new StatusResult(Load("ok.json"), null, null));
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
    }

    [AvaloniaFact]
    public void SetIconCachesWindowIconsByModelAndDoesNotLeakOnAlternation()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-trayicon-cache-" + Guid.NewGuid().ToString("N"));
        var source = new FakeStatusSource(new StatusResult(Load("empty.json"), null, null));
        using var controller = CreateController(source, dir);
        try
        {
            var m42 = new TrayIconModel("42", Severity.Ok);
            var m90 = new TrayIconModel("90", Severity.Critical);

            controller.SetIcon(m42);
            var icon42 = controller.TrayIconForTest.Icon;
            Assert.NotNull(icon42);

            controller.SetIcon(m90);
            var icon90 = controller.TrayIconForTest.Icon;
            Assert.NotNull(icon90);
            Assert.NotSame(icon42, icon90);

            var countAfterPair = TrayController.IconCacheCountForTest;
            for (var i = 0; i < 20; i++)
            {
                controller.SetIcon(new TrayIconModel("42", Severity.Ok));
                Assert.Same(icon42, controller.TrayIconForTest.Icon);
                controller.SetIcon(new TrayIconModel("90", Severity.Critical));
                Assert.Same(icon90, controller.TrayIconForTest.Icon);
            }
            Assert.Equal(countAfterPair, TrayController.IconCacheCountForTest);
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
    }

    [AvaloniaFact]
    public async Task RefreshAsyncCoalescesPendingRequestDuringInFlightFetch()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-trayicon-coalesce-" + Guid.NewGuid().ToString("N"));
        var source = new FakeStatusSource(new StatusResult(Load("empty.json"), null, null));
        using var controller = CreateController(source, dir);
        try
        {
            // Let FirstRefreshAsync finish completely.
            for (var i = 0; i < 200 && (source.FetchCount == 0 || controller.FetchingForTest); i++) await Task.Delay(10);
            Assert.False(controller.FetchingForTest);
            var baselineFetches = source.FetchCount;

            var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var release = new TaskCompletionSource<StatusResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            var usedSnapshot = Load("ok.json") with { Display = QuotaDisplay.Used };
            var remainingSnapshot = Load("ok.json") with { Display = QuotaDisplay.Remaining };

            source.OnFetch = _ =>
            {
                if (source.FetchCount == baselineFetches + 1)
                {
                    entered.TrySetResult();
                    return release.Task;
                }
                return Task.FromResult(new StatusResult(remainingSnapshot, null, null));
            };

            var inFlight = controller.RefreshAsync();
            await entered.Task;

            // Display setting change fires CardRefreshNeeded -> Dispatcher.UIThread.Post(() => _ = RefreshAsync()) while fetching is true.
            Assert.True(await controller.SettingsModelForTest.SetQuotaDisplayAsync(QuotaDisplay.Remaining));
            Dispatcher.UIThread.RunJobs();

            release.SetResult(new StatusResult(usedSnapshot, null, null));
            await inFlight;

            Assert.Equal(baselineFetches + 2, source.FetchCount);
            Assert.Equal(new TrayIconModel("8", Severity.Critical), controller.CurrentIconModelForTest);
            Assert.Contains("8%", controller.TrayIconForTest.ToolTipText);
            Assert.Contains(En["card.remaining"], controller.TrayIconForTest.ToolTipText);
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
    }

    [AvaloniaFact]
    public async Task ApplyLanguageKeepsErrorIconAndTooltipAfterSuccessThenFailure()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-trayicon-lang-fail-" + Guid.NewGuid().ToString("N"));
        var source = new FakeStatusSource(new StatusResult(Load("ok.json"), null, null));
        using var controller = CreateController(source, dir);
        try
        {
            for (var i = 0; i < 200 && controller.CurrentIconModelForTest is null; i++) await Task.Delay(10);
            Assert.Equal(new TrayIconModel("92", Severity.Critical), controller.CurrentIconModelForTest);

            source.Next = new StatusResult(null, "err.cliFailed", "boom");
            await controller.RefreshAsync();
            Assert.Equal(TrayIconModel.Error, controller.CurrentIconModelForTest);
            Assert.Equal(En["tip.error"], controller.TrayIconForTest.ToolTipText);

            var blocked = new TaskCompletionSource<StatusResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            source.OnFetch = _ => blocked.Task;
            controller.ApplyLanguage(Zh);

            Assert.Equal(TrayIconModel.Error, controller.CurrentIconModelForTest);
            Assert.Equal(Zh["tip.error"], controller.TrayIconForTest.ToolTipText);
            blocked.TrySetResult(new StatusResult(null, "err.cliFailed", "boom"));
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
    }

    [AvaloniaFact]
    public async Task ApplyLanguageKeepsErrorIconAndTooltipAfterInitialFailure()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-trayicon-lang-initfail-" + Guid.NewGuid().ToString("N"));
        var source = new FakeStatusSource(new StatusResult(null, "err.cliFailed", "init"));
        using var controller = CreateController(source, dir);
        try
        {
            for (var i = 0; i < 200 && controller.CurrentIconModelForTest is null; i++) await Task.Delay(10);
            Assert.Equal(TrayIconModel.Error, controller.CurrentIconModelForTest);
            Assert.Equal(En["tip.error"], controller.TrayIconForTest.ToolTipText);

            var blocked = new TaskCompletionSource<StatusResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            source.OnFetch = _ => blocked.Task;
            controller.ApplyLanguage(Zh);

            Assert.Equal(TrayIconModel.Error, controller.CurrentIconModelForTest);
            Assert.Equal(Zh["tip.error"], controller.TrayIconForTest.ToolTipText);
            blocked.TrySetResult(new StatusResult(null, "err.cliFailed", "init"));
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, recursive: true);
        }
    }
}
