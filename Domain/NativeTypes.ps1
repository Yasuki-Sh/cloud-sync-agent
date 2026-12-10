#  ネイティブ機能（共有フォルダー接続・コンソール非表示・フォルダー監視・軽量データ型）
# ============================================================
if (-not ('CsaEntry' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Collections.Concurrent;
using System.Runtime.InteropServices;

public static class CsaNative {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public class NETRESOURCE {
        public int dwScope; public int dwType; public int dwDisplayType; public int dwUsage;
        public string lpLocalName; public string lpRemoteName; public string lpComment; public string lpProvider;
    }
    [DllImport("mpr.dll", CharSet = CharSet.Unicode)]
    static extern int WNetAddConnection2(NETRESOURCE nr, string password, string user, int flags);
    public static int Connect(string remote, string user, string password) {
        NETRESOURCE nr = new NETRESOURCE(); nr.dwType = 1; nr.lpRemoteName = remote;
        return WNetAddConnection2(nr, password, user, 0);
    }
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")]   public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")]   public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")]   public static extern bool DestroyIcon(IntPtr hIcon);
    // タスクバーで powershell.exe と別のアプリとして扱わせ、ウィンドウのアイコンを表示させる
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
}

// コピー先一覧の1件分（メモリ使用量を抑えるための軽量な型）
public class CsaEntry {
    public string Path; public long Length; public long Ticks;
    public CsaEntry(string path, long length, long ticks) { Path = path; Length = length; Ticks = ticks; }
}

// 変更通知をスレッドセーフなキューに貯める監視クラス（バックグラウンド処理から安全に読み出せる）
public class CsaWatcher : IDisposable {
    private FileSystemWatcher w;
    public ConcurrentQueue<string> Paths = new ConcurrentQueue<string>();
    public volatile bool Overflow = false;
    public CsaWatcher(string path) {
        w = new FileSystemWatcher(path);
        w.IncludeSubdirectories = true;
        w.InternalBufferSize = 65536;
        w.NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite | NotifyFilters.Size;
        w.Created += OnChanged;
        w.Changed += OnChanged;
        w.Renamed += OnRenamed;
        w.Error   += OnError;
        w.EnableRaisingEvents = true;
    }
    private void OnChanged(object s, FileSystemEventArgs e) { Paths.Enqueue(e.FullPath); }
    private void OnRenamed(object s, RenamedEventArgs e)    { Paths.Enqueue(e.FullPath); }
    private void OnError(object s, ErrorEventArgs e)        { Overflow = true; }
    public void Dispose() {
        if (w != null) { w.EnableRaisingEvents = false; w.Dispose(); w = null; }
    }
}
"@
}

# 念のため自分のコンソール窓を隠す（ps1 を直接実行された場合の保険）
$hCon = [CsaNative]::GetConsoleWindow()
if ($hCon -ne [IntPtr]::Zero) { [void][CsaNative]::ShowWindow($hCon, 0) }

# ============================================================
