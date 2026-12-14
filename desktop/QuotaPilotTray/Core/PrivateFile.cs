namespace QuotaPilotTray.Core;

/// <summary>Writes a file that only its owner can read, so that readers see the old file or the whole new one: the bytes go to a new temporary file in the same folder
/// (<c>CreateNew</c>, mode 0600 on Linux and macOS, the per-user folder's own protection on Windows), then replace the target in one move. A failed or interrupted
/// write leaves the old file alone and no temporary file behind. A link at the target is replaced as a name, never written through.</summary>
public static class PrivateFile
{
    public static void WriteAtomic(string path, byte[] data)
    {
        var folder = System.IO.Path.GetDirectoryName(System.IO.Path.GetFullPath(path))!;
        var temp = System.IO.Path.Combine(folder, "." + System.IO.Path.GetFileName(path) + "-" + Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            var options = new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write, Share = FileShare.None };
            if (!OperatingSystem.IsWindows()) options.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;
            using (var stream = new FileStream(temp, options))
            {
                stream.Write(data, 0, data.Length);
                stream.Flush(true);
            }
            File.Move(temp, path, overwrite: true);
        }
        catch
        {
            try { File.Delete(temp); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            throw;
        }
    }
}
