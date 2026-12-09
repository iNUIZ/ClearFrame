// ClearFrame başlatıcısı: yanındaki ClearFrame.ps1'i konsol penceresi göstermeden açar.
// Yönetici izni manifest ile istenir (UAC'de "ClearFrame" görünür); başka hiçbir şey yapmaz.
// Derleme: installer\build.ps1 (Windows'taki .NET Framework csc.exe ile).
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

static class Launcher
{
    [STAThread]
    static int Main()
    {
        string ps1 = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ClearFrame.ps1");
        if (!File.Exists(ps1))
        {
            MessageBox.Show("ClearFrame.ps1 bulunamadı. Lütfen ClearFrame'i yeniden kurun.", "ClearFrame",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        var psi = new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" + ps1 + "\"",
            WorkingDirectory = Path.GetDirectoryName(ps1),
            UseShellExecute = false,
            CreateNoWindow = true
        };
        Process.Start(psi);
        return 0;
    }
}
