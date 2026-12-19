using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;

namespace QuotaPilotTray;

public sealed class App : Application
{
    TrayController? controller;

    public override void Initialize() => Theme.Apply(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            desktop.ShutdownMode = Avalonia.Controls.ShutdownMode.OnExplicitShutdown;
            // A tray app must outlive a failing UI callback: log it and carry on instead of letting Avalonia exit.
            Avalonia.Threading.Dispatcher.UIThread.UnhandledException += (_, e) =>
            {
                TrayLog.Error("ui-unhandled", ("error", e.Exception.GetType().Name + ": " + e.Exception.Message));
                if (e.Exception is not OutOfMemoryException) e.Handled = true;
            };
            var exe = Environment.ProcessPath ?? "QuotaPilot";
            var hadSettingsFile = File.Exists(TraySettings.DefaultPath);   // read before Load: a first start has no file yet
            var prefs = TraySettings.Load();
            controller = new TrayController(new CliRunner(), AutostartFactory.Create(exe), prefs.ToLoc(),
                showCardAfterFirstRead: desktop.Args?.Contains("--show-card") == true, traySettings: prefs, hadSettingsFile: hadSettingsFile);
            desktop.Exit += (_, _) => controller.Dispose();
        }
        base.OnFrameworkInitializationCompleted();
    }
}
