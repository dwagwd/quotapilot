using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

/// <summary>QP-A-9: the tray's save writes an owner-only temporary file and replaces the target in one move.</summary>
public class PrivateFileTests
{
    static string Folder()
    {
        var folder = Path.Combine(Path.GetTempPath(), "qp-private-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        return folder;
    }

    [Fact]
    public void TheFileIsWrittenOwnerOnlyAndReplacedWholeWithNoTemporaryLeft()
    {
        var folder = Folder();
        try
        {
            var path = Path.Combine(folder, "a.png");
            PrivateFile.WriteAtomic(path, [1, 2, 3]);
            PrivateFile.WriteAtomic(path, [9, 8]);
            Assert.Equal(new byte[] { 9, 8 }, File.ReadAllBytes(path));
            Assert.Equal([path], Directory.GetFiles(folder));
            if (!OperatingSystem.IsWindows()) Assert.Equal(UnixFileMode.UserRead | UnixFileMode.UserWrite, File.GetUnixFileMode(path));
        }
        finally { Directory.Delete(folder, true); }
    }

    [Fact]
    public void AFailedSaveKeepsTheOldImageAndLeavesNothingBehind()
    {
        var folder = Folder();
        try
        {
            var path = Path.Combine(folder, "a.png");
            PrivateFile.WriteAtomic(path, [1, 2, 3]);
            // The target is a folder: the final move fails, the old content elsewhere is untouched and the temporary file is removed.
            var blocked = Path.Combine(folder, "dir.png");
            Directory.CreateDirectory(blocked);
            Assert.ThrowsAny<Exception>(() => PrivateFile.WriteAtomic(blocked, [7]));
            Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(path));
            Assert.DoesNotContain(Directory.GetFiles(folder), f => f.EndsWith(".tmp"));
        }
        finally { Directory.Delete(folder, true); }
    }
}
