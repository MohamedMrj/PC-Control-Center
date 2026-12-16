// Creates and reads .lnk files with the Unicode shell interface. WScript.Shell replaces letters outside the
// PC's own code page, which breaks the shortcut for many user names outside Western Europe.
// Compiled into the setup program and loaded by Dashboard.ps1 when a shortcut is created.
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace PCC
{
    public static class ShellLink
    {
        [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class CShellLink { }
        [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("000214F9-0000-0000-C000-000000000046")]
        interface IShellLinkW
        {
            void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder file, int max, IntPtr data, uint flags);
            void GetIDList(out IntPtr pidl);
            void SetIDList(IntPtr pidl);
            void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder name, int max);
            void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string name);
            void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder dir, int max);
            void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string dir);
            void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder args, int max);
            void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string args);
            void GetHotkey(out short key);
            void SetHotkey(short key);
            void GetShowCmd(out int cmd);
            void SetShowCmd(int cmd);
            void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int max, out int index);
            void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index);
            void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
            void Resolve(IntPtr window, uint flags);
            void SetPath([MarshalAs(UnmanagedType.LPWStr)] string file);
        }
        public static void Create(string link, string target, string arguments, string folder, string icon, string description)
        {
            IShellLinkW l = (IShellLinkW)new CShellLink();
            l.SetPath(target); l.SetArguments(arguments ?? ""); l.SetWorkingDirectory(folder); l.SetDescription(description);
            if (!string.IsNullOrEmpty(icon)) l.SetIconLocation(icon, 0);
            ((IPersistFile)l).Save(link, true);
        }
        static IShellLinkW Open(string link) { IShellLinkW l = (IShellLinkW)new CShellLink(); ((IPersistFile)l).Load(link, 0); return l; }
        public static string Target(string link) { StringBuilder s = new StringBuilder(1024); Open(link).GetPath(s, s.Capacity, IntPtr.Zero, 0); return s.ToString(); }
        public static string Arguments(string link) { StringBuilder s = new StringBuilder(2048); Open(link).GetArguments(s, s.Capacity); return s.ToString(); }
    }
}
