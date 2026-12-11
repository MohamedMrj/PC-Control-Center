#requires -Version 5.1
# Find files (1.14.0): a name index of every file and folder, searched in memory.
# Read-only: it lists names, sizes and dates and never opens, changes or deletes a file.
# - Build: FindFirstFileEx (large fetch, basic info) over each root, links never followed. Folders that
#   cannot be read are counted; when a previous index (for example one built with administrator rights)
#   has them, their contents are carried forward, so protected folders stay searchable.
# - Save/Load: one binary file (Logs\Index\FileIndex.bin), written to a temporary name and then moved.
# - Live changes: FileSystemWatcher events go to an overlay (added / changed / deleted paths) that the
#   search merges; renamed or new folders ask for a background rebuild.
# C# 5 only (Windows PowerShell 5.1 compiles with the .NET Framework compiler). ASCII-only on purpose.

if (-not ('PCC.FileSearchIndex' -as [type])) {
    Add-Type -ReferencedAssemblies System.Data, System.Xml -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Data;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;

namespace PCC {

public sealed class IndexJob {
    public volatile int Count;
    public volatile bool Cancel;
    public volatile bool Done;
    public volatile bool IsLoad;
    public FileSearchIndex Result;
    public string Error;
    public DateTime StartedUtc;

    public static IndexJob StartBuild(string[] roots, FileSearchIndex previous, string savePath) {
        IndexJob j = new IndexJob(); j.StartedUtc = DateTime.UtcNow;
        Thread t = new Thread(delegate() {
            try {
                FileSearchIndex ix = FileSearchIndex.Build(roots, previous, j, null);
                if (!j.Cancel) { ix.PrepareSearch(); if (savePath != null) ix.Save(savePath); j.Result = ix; }
            } catch (Exception ex) { j.Error = ex.Message; }
            finally { j.Done = true; }
        });
        t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start();
        return j;
    }
    public static IndexJob StartLoad(string path) {
        IndexJob j = new IndexJob(); j.StartedUtc = DateTime.UtcNow; j.IsLoad = true;
        Thread t = new Thread(delegate() {
            try { FileSearchIndex ix = FileSearchIndex.Load(path); ix.PrepareSearch(); j.Result = ix; j.Count = ix.Count; }
            catch (Exception ex) { j.Error = ex.Message; }
            finally { j.Done = true; }
        });
        t.IsBackground = true; t.Start();
        return j;
    }
}

public sealed class OverlayEntry {
    public string Path; public string Name; public string Folder; public bool IsDir; public long Size; public long Time; public DateTime SeenUtc;
}

// Live changes since the index was built. Thread-safe: FileSystemWatcher events arrive on pool threads.
public sealed class IndexOverlay {
    readonly object gate = new object();
    readonly Dictionary<string, OverlayEntry> added = new Dictionary<string, OverlayEntry>(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, DateTime> shadowed = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, DateTime> deleted = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
    public volatile bool RebuildRequested;
    public volatile bool Stale;
    public string StaleReason = "";
    public long Events;
    public const int MaxEntries = 200000;
    long requestedTicks;
    void Request() { Interlocked.Exchange(ref requestedTicks, DateTime.UtcNow.Ticks); RebuildRequested = true; }

    public int Count { get { lock (gate) { return added.Count + shadowed.Count + deleted.Count; } } }

    public void Upsert(string path, bool changedOnly) {
        Interlocked.Increment(ref Events);
        try {
            if (Directory.Exists(path)) {
                if (changedOnly) return;               // a folder's own "changed" event is noise
                DirectoryInfo d = new DirectoryInfo(path);
                Put(path, true, 0, d.LastWriteTimeUtc.ToFileTimeUtc());
                Request();                             // a new folder may arrive with contents (move, extract)
                return;
            }
            FileInfo f = new FileInfo(path);
            if (!f.Exists) { Delete(path); return; }
            if ((f.Attributes & FileAttributes.ReparsePoint) != 0) return;
            Put(path, false, f.Length, f.LastWriteTimeUtc.ToFileTimeUtc());
        } catch { }
    }
    void Put(string path, bool isDir, long size, long time) {
        OverlayEntry e = new OverlayEntry();
        e.Path = path; e.Name = System.IO.Path.GetFileName(path); e.Folder = System.IO.Path.GetDirectoryName(path) ?? "";
        e.IsDir = isDir; e.Size = isDir ? -1 : size; e.Time = time; e.SeenUtc = DateTime.UtcNow;
        lock (gate) { added[path] = e; shadowed[path] = e.SeenUtc; deleted.Remove(path); CheckSize(); }
    }
    public void Delete(string path) {
        Interlocked.Increment(ref Events);
        lock (gate) {
            added.Remove(path); shadowed.Remove(path); deleted[path] = DateTime.UtcNow;
            string prefix = path.TrimEnd('\\') + "\\";
            List<string> gone = new List<string>();
            foreach (string k in added.Keys) if (k.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) gone.Add(k);
            foreach (string k in gone) added.Remove(k);
            CheckSize();
        }
    }
    public void Rename(string oldPath, string newPath) {
        Delete(oldPath);
        if (Directory.Exists(newPath)) Request();
        Upsert(newPath, false);
    }
    public void MarkStale(string reason) { StaleReason = reason; Stale = true; Request(); }
    void CheckSize() { if (added.Count + shadowed.Count + deleted.Count > MaxEntries) { StaleReason = "Very many changes since the last refresh."; Stale = true; Request(); } }

    // After a rebuild that started at startedUtc, changes seen before it are in the new index.
    public void ClearBefore(DateTime startedUtc) {
        lock (gate) {
            List<string> k1 = new List<string>(); foreach (KeyValuePair<string, OverlayEntry> p in added) if (p.Value.SeenUtc < startedUtc) k1.Add(p.Key);
            foreach (string k in k1) added.Remove(k);
            List<string> k2 = new List<string>(); foreach (KeyValuePair<string, DateTime> p in shadowed) if (p.Value < startedUtc) k2.Add(p.Key);
            foreach (string k in k2) shadowed.Remove(k);
            List<string> k3 = new List<string>(); foreach (KeyValuePair<string, DateTime> p in deleted) if (p.Value < startedUtc) k3.Add(p.Key);
            foreach (string k in k3) deleted.Remove(k);
            // A request that came in after the rebuild started still stands.
            if (Interlocked.Read(ref requestedTicks) < startedUtc.Ticks) { Stale = false; StaleReason = ""; RebuildRequested = false; }
        }
    }
    public void Clear() { lock (gate) { added.Clear(); shadowed.Clear(); deleted.Clear(); Stale = false; StaleReason = ""; RebuildRequested = false; } }

    internal void Snapshot(out List<OverlayEntry> a, out HashSet<string> hide, out HashSet<string> gone) {
        lock (gate) {
            a = new List<OverlayEntry>(added.Values);
            hide = new HashSet<string>(shadowed.Keys, StringComparer.OrdinalIgnoreCase);
            gone = new HashSet<string>(deleted.Keys, StringComparer.OrdinalIgnoreCase);
        }
    }
}

public sealed class IndexWatcher : IDisposable {
    readonly List<FileSystemWatcher> watchers = new List<FileSystemWatcher>();
    public readonly string[] Roots;
    public IndexWatcher(string[] roots, IndexOverlay ov) {
        Roots = roots;
        foreach (string r in roots) {
            string root = r.TrimEnd('\\') + "\\";
            if (!Directory.Exists(root)) continue;
            FileSystemWatcher w = new FileSystemWatcher(root);
            w.IncludeSubdirectories = true; w.InternalBufferSize = 65536;
            w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.Size | NotifyFilters.LastWrite;
            w.Created += delegate(object s, FileSystemEventArgs e) { ov.Upsert(e.FullPath, false); };
            w.Changed += delegate(object s, FileSystemEventArgs e) { ov.Upsert(e.FullPath, true); };
            w.Deleted += delegate(object s, FileSystemEventArgs e) { ov.Delete(e.FullPath); };
            w.Renamed += delegate(object s, RenamedEventArgs e) { ov.Rename(e.OldFullPath, e.FullPath); };
            w.Error += delegate(object s, ErrorEventArgs e) { ov.MarkStale("Windows reported more changes at once than could be followed."); };
            w.EnableRaisingEvents = true;
            watchers.Add(w);
        }
    }
    public int Count { get { return watchers.Count; } }
    public void Dispose() { foreach (FileSystemWatcher w in watchers) { try { w.EnableRaisingEvents = false; w.Dispose(); } catch { } } watchers.Clear(); }
}

public sealed class SearchResult {
    public DataTable Table; public int Total; public string Error = ""; public long Milliseconds;
}

public sealed class FileSearchIndex {
    public const byte FlagDir = 1, FlagRoot = 2, FlagCarried = 4, FlagLink = 8;
    public List<string> Names = new List<string>();
    public List<int> Parents = new List<int>();
    public List<byte> Flags = new List<byte>();
    public List<long> Sizes = new List<long>();
    public List<long> Times = new List<long>();
    public string[] Roots = new string[0];
    public DateTime BuiltUtc;
    public bool Elevated;
    public int Unreadable;
    public int Carried;
    public List<string> UnreadablePaths = new List<string>();
    string[] dirPaths;

    public int Count { get { return Names.Count; } }

    int Add(string name, int parent, byte flags, long size, long time) {
        Names.Add(name); Parents.Add(parent); Flags.Add(flags); Sizes.Add(size); Times.Add(time);
        return Names.Count - 1;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData {
        public uint Attr; public uint C1, C2, A1, A2, W1, W2; public uint SizeHigh, SizeLow, R0, R1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Alt;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr FindFirstFileExW(string p, int infoLevel, out FindData d, int search, IntPtr f, int flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool FindNextFileW(IntPtr h, out FindData d);
    [DllImport("kernel32.dll")]
    static extern bool FindClose(IntPtr h);

    static string LongPath(string p) { return p.StartsWith(@"\\?\") ? p : @"\\?\" + p; }

    // denyForTest: folder paths treated as unreadable (tests only).
    public static FileSearchIndex Build(string[] roots, FileSearchIndex previous, IndexJob job, string[] denyForTest) {
        FileSearchIndex ix = new FileSearchIndex();
        ix.BuiltUtc = DateTime.UtcNow;
        List<string> used = new List<string>();
        HashSet<string> deny = new HashSet<string>(denyForTest ?? new string[0], StringComparer.OrdinalIgnoreCase);
        foreach (string r0 in roots) {
            string root = r0.TrimEnd('\\');
            if (root.Length == 0 || !Directory.Exists(root + "\\")) continue;
            used.Add(root);
            int ri = ix.Add(root, -1, (byte)(FlagDir | FlagRoot), -1, 0);
            Stack<KeyValuePair<string, int>> st = new Stack<KeyValuePair<string, int>>();
            st.Push(new KeyValuePair<string, int>(root, ri));
            while (st.Count > 0) {
                if (job != null && job.Cancel) return ix;
                KeyValuePair<string, int> cur = st.Pop();
                FindData d = new FindData();
                IntPtr h = deny.Contains(cur.Key) ? new IntPtr(-1) : FindFirstFileExW(LongPath(cur.Key) + "\\*", 1, out d, 0, IntPtr.Zero, 2);
                if (h == new IntPtr(-1)) {
                    int err = deny.Contains(cur.Key) ? 5 : Marshal.GetLastWin32Error();
                    if (err == 2 || err == 3 || err == 18) continue;   // empty or vanished
                    ix.Unreadable++;
                    if (ix.UnreadablePaths.Count < 1000) ix.UnreadablePaths.Add(cur.Key);
                    if (previous != null) ix.Carried += ix.CarryForward(previous, cur.Key, cur.Value);
                    continue;
                }
                do {
                    string n = d.Name;
                    if (n == "." || n == "..") continue;
                    bool isDir = (d.Attr & 0x10) != 0, isLink = (d.Attr & 0x400) != 0;
                    long time = ((long)d.W2 << 32) | d.W1;
                    byte fl = (byte)((isDir ? FlagDir : 0) | (isLink ? FlagLink : 0));
                    int i = ix.Add(n, cur.Value, fl, isDir ? -1 : (((long)d.SizeHigh << 32) | d.SizeLow), time);
                    if (isDir && !isLink) st.Push(new KeyValuePair<string, int>(cur.Key + "\\" + n, i));
                    if (job != null && (i & 4095) == 0) job.Count = i;
                } while (FindNextFileW(h, out d));
                FindClose(h);
            }
        }
        ix.Roots = used.ToArray();
        if (job != null) job.Count = ix.Count;
        return ix;
    }

    // Copies the contents of a folder this scan could not read from the previous index (if it has them).
    int CarryForward(FileSearchIndex prev, string path, int newParent) {
        int pi = prev.DirIndexOf(path);
        if (pi < 0) return 0;
        int[] first, next; prev.ChildLists(out first, out next);
        int copied = 0;
        Stack<KeyValuePair<int, int>> st = new Stack<KeyValuePair<int, int>>();
        st.Push(new KeyValuePair<int, int>(pi, newParent));
        while (st.Count > 0) {
            KeyValuePair<int, int> c = st.Pop();
            for (int k = first[c.Key]; k >= 0; k = next[k]) {
                int ni = Add(prev.Names[k], c.Value, (byte)(prev.Flags[k] | FlagCarried), prev.Sizes[k], prev.Times[k]);
                copied++;
                if ((prev.Flags[k] & FlagDir) != 0 && (prev.Flags[k] & FlagLink) == 0) st.Push(new KeyValuePair<int, int>(k, ni));
            }
        }
        return copied;
    }
    Dictionary<string, int> dirMap;
    int DirIndexOf(string path) {
        if (dirMap == null) {
            PrepareSearch();
            Dictionary<string, int> m = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < Count; i++) if ((Flags[i] & FlagDir) != 0 && dirPaths[i] != null) m[dirPaths[i]] = i;
            dirMap = m;
        }
        int v; return dirMap.TryGetValue(path.TrimEnd('\\'), out v) ? v : -1;
    }
    int[] firstChild, nextSibling;
    void ChildLists(out int[] first, out int[] next) {
        if (firstChild == null) {
            int[] f = new int[Count], n = new int[Count];
            for (int i = 0; i < Count; i++) { f[i] = -1; n[i] = -1; }
            for (int i = Count - 1; i >= 0; i--) { int p = Parents[i]; if (p >= 0) { n[i] = f[p]; f[p] = i; } }
            firstChild = f; nextSibling = n;
        }
        first = firstChild; next = nextSibling;
    }

    // Full paths of folders (parents always come before their children, so one pass is enough).
    public void PrepareSearch() {
        if (dirPaths != null) return;
        string[] p = new string[Count];
        for (int i = 0; i < Count; i++) {
            if ((Flags[i] & FlagDir) == 0) continue;
            int par = Parents[i];
            p[i] = par < 0 ? Names[i] : p[par] + "\\" + Names[i];
        }
        dirPaths = p;
    }
    public string PathOf(int i) { PrepareSearch(); int par = Parents[i]; return par < 0 ? Names[i] : dirPaths[par] + "\\" + Names[i]; }
    public string FolderOf(int i) { PrepareSearch(); int par = Parents[i]; return par < 0 ? "" : dirPaths[par]; }

    // ---- persistence ----
    const string Magic = "PCCFIDX1";
    public void Save(string path) {
        string dir = System.IO.Path.GetDirectoryName(path);
        if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
        string tmp = path + ".tmp";
        using (FileStream fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 20))
        using (BinaryWriter w = new BinaryWriter(fs, System.Text.Encoding.UTF8)) {
            w.Write(Magic); w.Write(BuiltUtc.Ticks); w.Write(Elevated); w.Write(Unreadable); w.Write(Carried);
            w.Write(Roots.Length); foreach (string r in Roots) w.Write(r);
            w.Write(UnreadablePaths.Count); foreach (string u in UnreadablePaths) w.Write(u);
            w.Write(Count);
            for (int i = 0; i < Count; i++) { w.Write(Parents[i]); w.Write(Flags[i]); w.Write(Sizes[i]); w.Write(Times[i]); w.Write(Names[i]); }
        }
        if (File.Exists(path)) File.Delete(path);
        File.Move(tmp, path);
    }
    public static FileSearchIndex Load(string path) {
        FileSearchIndex ix = new FileSearchIndex();
        using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20))
        using (BinaryReader r = new BinaryReader(fs, System.Text.Encoding.UTF8)) {
            if (r.ReadString() != Magic) throw new InvalidDataException("Not a file index of this app.");
            ix.BuiltUtc = new DateTime(r.ReadInt64(), DateTimeKind.Utc); ix.Elevated = r.ReadBoolean(); ix.Unreadable = r.ReadInt32(); ix.Carried = r.ReadInt32();
            int rc = r.ReadInt32(); ix.Roots = new string[rc]; for (int i = 0; i < rc; i++) ix.Roots[i] = r.ReadString();
            int uc = r.ReadInt32(); for (int i = 0; i < uc; i++) ix.UnreadablePaths.Add(r.ReadString());
            int n = r.ReadInt32();
            if (n < 0 || n > 50000000) throw new InvalidDataException("The file index is damaged.");
            ix.Names.Capacity = n; ix.Parents.Capacity = n; ix.Flags.Capacity = n; ix.Sizes.Capacity = n; ix.Times.Capacity = n;
            for (int i = 0; i < n; i++) {
                int p = r.ReadInt32(); if (p >= i) throw new InvalidDataException("The file index is damaged.");
                ix.Parents.Add(p); ix.Flags.Add(r.ReadByte()); ix.Sizes.Add(r.ReadInt64()); ix.Times.Add(r.ReadInt64()); ix.Names.Add(r.ReadString());
            }
        }
        return ix;
    }

    // ---- search ----
    sealed class Term {
        public int Kind; public bool Not; public string Text; public Regex Rx; public string[] Exts; public int Op; public long Num;
    }
    const int TName = 0, TWild = 1, TPath = 2, TExt = 3, TSize = 4, TIn = 5, TSince = 6, TFile = 7, TFolder = 8;

    static List<string> Tokens(string q) {
        List<string> t = new List<string>(); int i = 0;
        while (i < q.Length) {
            while (i < q.Length && q[i] == ' ') i++;
            if (i >= q.Length) break;
            System.Text.StringBuilder sb = new System.Text.StringBuilder(); bool quoted = false;
            while (i < q.Length && (quoted || q[i] != ' ')) { if (q[i] == '"') quoted = !quoted; else sb.Append(q[i]); i++; }
            if (sb.Length > 0) t.Add(sb.ToString());
        }
        return t;
    }
    static long ParseSize(string s) {
        s = s.Trim().ToUpperInvariant().Replace(',', '.');
        long mul = 1;
        string[] units = { "TB", "GB", "MB", "KB", "B" }; long[] m = { 1L << 40, 1L << 30, 1L << 20, 1L << 10, 1 };
        for (int u = 0; u < units.Length; u++) if (s.EndsWith(units[u])) { mul = m[u]; s = s.Substring(0, s.Length - units[u].Length).Trim(); break; }
        double v;
        if (!double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out v) || v < 0) throw new FormatException("size: needs a number, for example size:>500MB");
        return (long)(v * mul);
    }
    static List<Term> Parse(string query) {
        List<Term> terms = new List<Term>();
        foreach (string raw in Tokens(query)) {
            Term t = new Term(); string s = raw;
            if (s.Length > 1 && s[0] == '!') { t.Not = true; s = s.Substring(1); }
            string low = s.ToLowerInvariant();
            if (low == "file:" || low == "files:") { t.Kind = TFile; }
            else if (low == "folder:" || low == "folders:") { t.Kind = TFolder; }
            else if (low.StartsWith("ext:")) { t.Kind = TExt; t.Exts = s.Substring(4).Split(new char[] { ';', ',' }, StringSplitOptions.RemoveEmptyEntries); for (int k = 0; k < t.Exts.Length; k++) t.Exts[k] = t.Exts[k].TrimStart('.', '*'); if (t.Exts.Length == 0) throw new FormatException("ext: needs an extension, for example ext:pdf"); }
            else if (low.StartsWith("size:")) {
                string v = s.Substring(5); t.Kind = TSize; t.Op = 0;
                if (v.StartsWith(">=")) { t.Op = 2; v = v.Substring(2); } else if (v.StartsWith("<=")) { t.Op = -2; v = v.Substring(2); }
                else if (v.StartsWith(">")) { t.Op = 1; v = v.Substring(1); } else if (v.StartsWith("<")) { t.Op = -1; v = v.Substring(1); } else if (v.StartsWith("=")) { v = v.Substring(1); }
                t.Num = ParseSize(v);
            }
            else if (low.StartsWith("in:") || low.StartsWith("path:")) { t.Kind = TIn; t.Text = s.Substring(s.IndexOf(':') + 1); if (t.Text.Length == 0) throw new FormatException("in: needs part of a folder name, for example in:Downloads"); }
            else if (low.StartsWith("modified:")) {
                string v = low.Substring(9); t.Kind = TSince; DateTime since;
                if (v == "today") since = DateTime.Today.ToUniversalTime();
                else {
                    Match m = Regex.Match(v, "^(\\d{1,4})(d|h|w)$");
                    if (!m.Success) throw new FormatException("modified: needs a period, for example modified:7d, modified:24h or modified:today");
                    int n = int.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture);
                    since = DateTime.UtcNow - (m.Groups[2].Value == "h" ? TimeSpan.FromHours(n) : m.Groups[2].Value == "w" ? TimeSpan.FromDays(7 * n) : TimeSpan.FromDays(n));
                }
                t.Num = since.ToFileTimeUtc();
            }
            else if (s.IndexOf('*') >= 0 || s.IndexOf('?') >= 0) {
                // The longest plain part is checked first (fast); only names that contain it go through the regex.
                string longest = ""; foreach (string part in s.Split('*', '?')) if (part.Length > longest.Length) longest = part;
                t.Text = longest;
                t.Kind = TWild; t.Rx = new Regex("^" + Regex.Escape(s).Replace("\\*", ".*").Replace("\\?", ".") + "$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
            }
            else if (s.IndexOf('\\') >= 0) { t.Kind = TPath; t.Text = s; }
            else { t.Kind = TName; t.Text = s; }
            terms.Add(t);
        }
        return terms;
    }
    static bool Test(Term t, string name, bool isDir, long size, long time, string folder) {
        switch (t.Kind) {
            case TName: return name.IndexOf(t.Text, StringComparison.OrdinalIgnoreCase) >= 0;
            case TWild: return (t.Text.Length == 0 || name.IndexOf(t.Text, StringComparison.OrdinalIgnoreCase) >= 0) && t.Rx.IsMatch(name);
            case TPath: return (folder + "\\" + name).IndexOf(t.Text, StringComparison.OrdinalIgnoreCase) >= 0;
            case TIn: return folder.IndexOf(t.Text, StringComparison.OrdinalIgnoreCase) >= 0;
            case TFile: return !isDir;
            case TFolder: return isDir;
            case TExt: {
                if (isDir) return false;
                int dot = name.LastIndexOf('.'); if (dot < 0) return false;
                string e = name.Substring(dot + 1);
                foreach (string x in t.Exts) if (string.Equals(e, x, StringComparison.OrdinalIgnoreCase)) return true;
                return false;
            }
            case TSize: {
                if (isDir) return false;
                switch (t.Op) { case 1: return size > t.Num; case 2: return size >= t.Num; case -1: return size < t.Num; case -2: return size <= t.Num; default: return size == t.Num; }
            }
            case TSince: return time >= t.Num;
        }
        return false;
    }
    static bool TestAll(List<Term> terms, string name, bool isDir, long size, long time, string folder) {
        foreach (Term t in terms) { if (Test(t, name, isDir, size, time, folder) == t.Not) return false; }
        return true;
    }

    // kind: 0 all, 1 files, 2 folders. sort: name | size | date | path. Rows beyond max are counted, not returned.
    public SearchResult Search(string query, int kind, string sort, int max, IndexOverlay overlay) {
        System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
        SearchResult res = new SearchResult();
        DataTable tb = new DataTable("Results");
        tb.Columns.Add("Name", typeof(string)); tb.Columns.Add("Folder", typeof(string)); tb.Columns.Add("Size", typeof(long));
        tb.Columns.Add("Modified", typeof(DateTime)); tb.Columns.Add("Path", typeof(string));
        res.Table = tb;
        List<Term> terms;
        try { terms = Parse(query ?? ""); } catch (Exception ex) { res.Error = ex.Message; return res; }
        if (terms.Count == 0) return res;
        PrepareSearch();
        List<OverlayEntry> added = null; HashSet<string> hide = null, gone = null;
        if (overlay != null) overlay.Snapshot(out added, out hide, out gone);
        bool checkHide = (hide != null && hide.Count > 0) || (gone != null && gone.Count > 0);
        bool[] dirGone = null;
        if (gone != null && gone.Count > 0) {
            dirGone = new bool[Count];
            for (int i = 0; i < Count; i++) {
                if ((Flags[i] & FlagDir) == 0) continue;
                int p = Parents[i];
                dirGone[i] = (p >= 0 && dirGone[p]) || gone.Contains(dirPaths[i]);
            }
        }
        List<int> hits = new List<int>();
        for (int i = 0; i < Count; i++) {
            byte f = Flags[i];
            if ((f & FlagRoot) != 0) continue;
            bool isDir = (f & FlagDir) != 0;
            if (kind == 1 && isDir) continue;
            if (kind == 2 && !isDir) continue;
            int par = Parents[i];
            string folder = dirPaths[par];
            if (!TestAll(terms, Names[i], isDir, Sizes[i], Times[i], folder)) continue;
            if (checkHide) {
                if (dirGone != null && dirGone[par]) continue;
                string full = folder + "\\" + Names[i];
                if (hide.Contains(full) || gone.Contains(full)) continue;
            }
            hits.Add(i);
        }
        List<OverlayEntry> extra = new List<OverlayEntry>();
        if (added != null) foreach (OverlayEntry e in added) {
            if (kind == 1 && e.IsDir) continue; if (kind == 2 && !e.IsDir) continue;
            if (TestAll(terms, e.Name, e.IsDir, e.Size, e.Time, e.Folder)) extra.Add(e);
        }
        res.Total = hits.Count + extra.Count;
        // One list of rows (index hits and live additions), sorted, then the first max rows.
        int total = res.Total;
        int[] order = new int[total]; for (int k = 0; k < total; k++) order[k] = k;
        string[] keyS = null; long[] keyL = null;
        Func<int, string> nameOf = delegate(int k) { return k < hits.Count ? Names[hits[k]] : extra[k - hits.Count].Name; };
        Func<int, string> pathOf = delegate(int k) { return k < hits.Count ? PathOf(hits[k]) : extra[k - hits.Count].Path; };
        if (sort == "size") { keyL = new long[total]; for (int k = 0; k < total; k++) keyL[k] = -(k < hits.Count ? Sizes[hits[k]] : extra[k - hits.Count].Size); }
        else if (sort == "date") { keyL = new long[total]; for (int k = 0; k < total; k++) keyL[k] = -(k < hits.Count ? Times[hits[k]] : extra[k - hits.Count].Time); }
        else { keyS = new string[total]; for (int k = 0; k < total; k++) keyS[k] = sort == "path" ? pathOf(k) : nameOf(k); }
        if (keyL != null) Array.Sort(keyL, order); else Array.Sort(keyS, order, StringComparer.OrdinalIgnoreCase);
        int take = Math.Min(max, total);
        tb.BeginLoadData();
        for (int r = 0; r < take; r++) {
            int k = order[r];
            if (k < hits.Count) {
                int i = hits[k]; bool isDir = (Flags[i] & FlagDir) != 0;
                tb.Rows.Add(Names[i], FolderOf(i), isDir ? -1L : Sizes[i], Times[i] > 0 ? DateTime.FromFileTimeUtc(Times[i]).ToLocalTime() : DateTime.MinValue, PathOf(i));
            } else {
                OverlayEntry e = extra[k - hits.Count];
                tb.Rows.Add(e.Name, e.Folder, e.IsDir ? -1L : e.Size, e.Time > 0 ? DateTime.FromFileTimeUtc(e.Time).ToLocalTime() : DateTime.MinValue, e.Path);
            }
        }
        tb.EndLoadData();
        res.Milliseconds = sw.ElapsedMilliseconds;
        return res;
    }
}
}
'@
}

function Get-FileIndexPath { Join-Path $env:LOCALAPPDATA 'SystemManagement\Logs\Index\FileIndex.bin' }

# Roots to index: the system drive, plus the registered external drive while it is connected and verified.
function Get-FileIndexRoots {
    $roots = New-Object 'System.Collections.Generic.List[string]'
    $roots.Add(($env:SystemDrive.TrimEnd('\')))
    try {
        $ext = (Get-PccSettings).ExternalDrive
        if ($ext -and $ext.VolumeGuid -and $ext.Letter -and (Test-ExternalDrive)) { $l = "$($ext.Letter):"; if ($roots -notcontains $l) { $roots.Add($l) } }
    } catch {}
    $roots.ToArray()
}
