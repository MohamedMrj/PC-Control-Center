// PC Control Center setup: one file that installs, updates and removes the app for the current user.
// No administrator rights, no service, no download: the app is inside this file (payload.zip).
// Installs to %LOCALAPPDATA%\SystemManagement\App. The data folders beside it are never touched by an update.
// Options: --quiet (no windows), --uninstall, --remove-data (only with --uninstall), --test-folder <dir>
// (used by Tests\Setup.Tests.ps1: shortcuts go to that folder and the Windows entries get a test name).
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

static class PccSetup
{
    const string AppName = "PC Control Center";
    const string ExeName = "PC Control Center.exe";
    static bool quiet; static string testFolder = "";
    static string Root { get { return Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SystemManagement"); } }
    static string App { get { return Path.Combine(Root, "App"); } }
    static string Uninstaller { get { return Path.Combine(Root, "Uninstall PC Control Center.exe"); } }
    static string EntryKey { get { return @"Software\Microsoft\Windows\CurrentVersion\Uninstall\PCControlCenter" + (testFolder.Length > 0 ? "-Test" : ""); } }
    static string Version { get { Version v = Assembly.GetExecutingAssembly().GetName().Version; return v.Major + "." + v.Minor + "." + v.Build; } }
    static string DesktopLink { get { return Path.Combine(testFolder.Length > 0 ? testFolder : Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), AppName + ".lnk"); } }
    static string MenuLink { get { return Path.Combine(testFolder.Length > 0 ? Path.Combine(testFolder, "Menu") : Environment.GetFolderPath(Environment.SpecialFolder.Programs), AppName + ".lnk"); } }

    [STAThread]
    static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        quiet = Array.IndexOf(args, "--quiet") >= 0;
        int t = Array.IndexOf(args, "--test-folder");
        if (t >= 0 && t + 1 < args.Length) testFolder = args[t + 1];
        try
        {
            if (Array.IndexOf(args, "--uninstall") >= 0) return Uninstall(args);
            string problem = CheckPc();
            if (problem.Length > 0) return Fail(problem, 2);
            if (quiet) { Install(true); return 0; }
            using (SetupForm f = new SetupForm(Version, Directory.Exists(App)))
            {
                if (f.ShowDialog() != DialogResult.OK) return 1;
                Cursor.Current = Cursors.WaitCursor;
                Install(f.Desktop.Checked);
                Cursor.Current = Cursors.Default;
                if (f.Start.Checked) Process.Start(new ProcessStartInfo(Path.Combine(App, ExeName)) { UseShellExecute = false, WorkingDirectory = App });
                else Say(AppName + " is ready. Open it from the Start menu.");
            }
            return 0;
        }
        catch (Exception ex) { return Fail("Setup could not finish. Nothing was left half done.\n\n" + ex.Message, 3); }
    }

    static void Say(string text) { if (!quiet) MessageBox.Show(text, AppName + " Setup", MessageBoxButtons.OK, MessageBoxIcon.Information); }
    static int Fail(string text, int code)
    {
        if (quiet) Console.Error.WriteLine(text); else MessageBox.Show(text, AppName + " Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
        return code;
    }

    static string CheckPc()
    {
        int build = 0;
        using (RegistryKey k = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
            if (k != null) int.TryParse(Convert.ToString(k.GetValue("CurrentBuildNumber")), out build);
        if (build < 17763) return AppName + " needs Windows 10 (version 1809 or newer) or Windows 11.";
        if (!File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe")))
            return "Windows PowerShell 5.1 is missing on this PC. It is a normal part of Windows; without it the app cannot run.";
        // The developer's own copy is a Git repository: never replace it.
        if (IsSourceCopy()) return "This PC has the development copy of " + AppName + " (a Git repository) in:\n" + App + "\n\nSetup never replaces or removes it.";
        return "";
    }
    static bool IsSourceCopy() { string g = Path.Combine(App, ".git"); return Directory.Exists(g) || File.Exists(g); }

    static void Install(bool desktop)
    {
        Directory.CreateDirectory(Root);
        string id = Guid.NewGuid().ToString("N").Substring(0, 8);
        string fresh = Path.Combine(Root, "App-new-" + id), old = Path.Combine(Root, "App-old-" + id);
        bool hadOld = false, placed = false;
        try
        {
            Extract(fresh);
            if (!File.Exists(Path.Combine(fresh, "Dashboard.ps1")) || !File.Exists(Path.Combine(fresh, ExeName))) throw new Exception("This setup file is damaged. Please download or copy it again.");
            if (Directory.Exists(App))
            {
                try { Directory.Move(App, old); hadOld = true; }
                catch (IOException) { throw new Exception(AppName + " is still open. Close it, then run Setup again."); }
            }
            Directory.Move(fresh, App); placed = true;
            if (testFolder.Length > 0) Directory.CreateDirectory(Path.Combine(testFolder, "Menu"));
            string self = Assembly.GetExecutingAssembly().Location;
            if (!string.Equals(self, Uninstaller, StringComparison.OrdinalIgnoreCase)) File.Copy(self, Uninstaller, true);
            MakeLink(MenuLink); if (desktop) MakeLink(DesktopLink);
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(EntryKey))
            {
                k.SetValue("DisplayName", AppName); k.SetValue("DisplayVersion", Version); k.SetValue("DisplayIcon", Path.Combine(App, ExeName));
                k.SetValue("InstallLocation", App); k.SetValue("UninstallString", "\"" + Uninstaller + "\" --uninstall");
                k.SetValue("NoModify", 1); k.SetValue("NoRepair", 1);
            }
        }
        catch
        {
            // Put the previous version back.
            if (placed && hadOld) { try { Directory.Delete(App, true); } catch { } }
            if (hadOld && !Directory.Exists(App)) { try { Directory.Move(old, App); } catch { } }
            TryDelete(fresh); throw;
        }
        if (hadOld) TryDelete(old);
    }
    static void TryDelete(string dir) { try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { } }

    static void Extract(string target)
    {
        string full = Path.GetFullPath(target).TrimEnd('\\') + "\\";
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
        {
            if (s == null) throw new Exception("This setup file is damaged. Please download or copy it again.");
            using (ZipArchive zip = new ZipArchive(s, ZipArchiveMode.Read))
                foreach (ZipArchiveEntry e in zip.Entries)
                {
                    if (e.Name.Length == 0) continue;
                    string p = Path.GetFullPath(Path.Combine(target, e.FullName.Replace('/', '\\')));
                    if (!p.StartsWith(full, StringComparison.OrdinalIgnoreCase)) throw new Exception("This setup file is damaged (unexpected path).");
                    Directory.CreateDirectory(Path.GetDirectoryName(p));
                    using (Stream i = e.Open()) using (FileStream o = File.Create(p)) i.CopyTo(o);
                }
        }
    }

    static void MakeLink(string path)
    {
        string exe = Path.Combine(App, ExeName);
        PCC.ShellLink.Create(path, exe, "", App, exe, "Look after this PC: problems, storage, programs and updates");
    }
    static bool LinkIsOurs(string path) { return File.Exists(path) && string.Equals(PCC.ShellLink.Target(path), Path.Combine(App, ExeName), StringComparison.OrdinalIgnoreCase); }

    static int Uninstall(string[] args)
    {
        if (IsSourceCopy()) return Fail("This is the development copy (a Git repository). It is not removed.", 2);
        bool data = Array.IndexOf(args, "--remove-data") >= 0;
        // A running program cannot delete itself: continue from a copy in the temporary folder.
        string self = Assembly.GetExecutingAssembly().Location;
        if (string.Equals(self, Uninstaller, StringComparison.OrdinalIgnoreCase))
        {
            string copy = Path.Combine(Path.GetTempPath(), "PCC-Uninstall-" + Guid.NewGuid().ToString("N").Substring(0, 8) + ".exe");
            File.Copy(self, copy);
            string a = "--uninstall" + (quiet ? " --quiet" : "") + (data ? " --remove-data" : "") + (testFolder.Length > 0 ? " --test-folder \"" + testFolder + "\"" : "");
            Process.Start(new ProcessStartInfo(copy, a) { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() });
            return 0;
        }
        if (!quiet)
        {
            if (MessageBox.Show("Remove " + AppName + " from this PC?", AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return 1;
            data = MessageBox.Show("Also delete its settings, logs and reports?\n\nChoose No to keep them for a later installation. Records of archived projects are always kept.", AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2) == DialogResult.Yes;
        }
        // Rename first: if the app is open this fails and nothing has been removed yet.
        string gone = Path.Combine(Root, "App-old-" + Guid.NewGuid().ToString("N").Substring(0, 8));
        if (Directory.Exists(App))
        {
            try { Directory.Move(App, gone); } catch (IOException) { return Fail(AppName + " is still open. Close it, then try again. Nothing was removed.", 3); }
        }
        foreach (string l in new string[] { MenuLink, DesktopLink }) { try { if (LinkIsOurs(l)) File.Delete(l); } catch { } }
        try
        {
            using (RegistryKey run = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true))
                if (run != null && Convert.ToString(run.GetValue(AppName)).IndexOf(App + "\\", StringComparison.OrdinalIgnoreCase) >= 0) run.DeleteValue(AppName, false);
        }
        catch { }
        RemoveTask();
        TryDelete(gone);
        if (data) foreach (string d in new string[] { "Logs", "Configuration", "Inventory" }) TryDelete(Path.Combine(Root, d));
        Registry.CurrentUser.DeleteSubKeyTree(EntryKey, false);
        for (int i = 0; i < 20 && File.Exists(Uninstaller); i++) { try { File.Delete(Uninstaller); } catch { System.Threading.Thread.Sleep(250); } }
        try { if (Directory.Exists(Root) && Directory.GetFileSystemEntries(Root).Length == 0) Directory.Delete(Root); } catch { }
        Say(AppName + " was removed." + (data ? "" : "\n\nYour settings and reports are still in:\n" + Root));
        return 0;
    }

    // The automatic storage check, only when it starts THIS copy of the app.
    static void RemoveTask()
    {
        try
        {
            const string name = "\\PCControlCenter\\Storage check";
            string xml = Run("/query /tn \"" + name + "\" /xml");
            if (xml.IndexOf(App + "\\", StringComparison.OrdinalIgnoreCase) >= 0) Run("/delete /tn \"" + name + "\" /f");
        }
        catch { }
    }
    static string Run(string a)
    {
        ProcessStartInfo i = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "schtasks.exe"), a) { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true };
        using (Process p = Process.Start(i)) { string o = p.StandardOutput.ReadToEnd(); p.WaitForExit(); return o; }
    }
}

class SetupForm : Form
{
    public CheckBox Desktop = new CheckBox(), Start = new CheckBox();
    public SetupForm(string version, bool update)
    {
        Text = "PC Control Center Setup"; Font = new Font("Segoe UI", 10); BackColor = Color.White;
        AutoScaleDimensions = new SizeF(96, 96); AutoScaleMode = AutoScaleMode.Dpi;
        FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false; StartPosition = FormStartPosition.CenterScreen; ClientSize = new Size(500, 300);
        try { Icon = Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); } catch { }
        Label h = new Label(); h.Text = (update ? "Update to version " : "Install PC Control Center ") + version; h.Font = new Font("Segoe UI Semibold", 15); h.SetBounds(24, 20, 452, 34);
        Label b = new Label(); b.SetBounds(24, 62, 452, 100);
        b.Text = update
            ? "Your settings, reports and history are kept.\r\n\r\nClose PC Control Center before you continue."
            : "It is installed for your account only. You do not need administrator rights.\r\n\r\nWhen it opens for the first time, it asks you a few short questions.";
        Desktop.Text = "Create desktop shortcut"; Desktop.Checked = true; Desktop.SetBounds(26, 170, 440, 26);
        Start.Text = "Open PC Control Center when done"; Start.Checked = true; Start.SetBounds(26, 198, 440, 26);
        Button ok = new Button(); ok.Text = update ? "Update" : "Install"; ok.DialogResult = DialogResult.OK; ok.SetBounds(260, 246, 104, 34); ok.FlatStyle = FlatStyle.Flat; ok.BackColor = Color.FromArgb(37, 84, 214); ok.ForeColor = Color.White;
        Button no = new Button(); no.Text = "Cancel"; no.DialogResult = DialogResult.Cancel; no.SetBounds(372, 246, 104, 34); no.FlatStyle = FlatStyle.Flat;
        AcceptButton = ok; CancelButton = no; Controls.AddRange(new Control[] { h, b, Desktop, Start, ok, no });
    }
}
