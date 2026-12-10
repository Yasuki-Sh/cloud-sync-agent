#  転送処理（タスクごとにバックグラウンドで実行）
#    $TaskJson / $Ctx / $TaskDir / $ExcludeDirs / $AppVersion は起動時に画面側から渡される。
# ============================================================
$EngineBody = {
    $ErrorActionPreference = 'Continue'
    $cfg = $TaskJson | ConvertFrom-Json

    $AppName                = 'Cloudsync_Agent'
    $TaskName               = [string]$cfg.Name
    $QueueFile              = Join-Path $TaskDir 'queue.json'
    $RealtimeEnabled        = [bool]$cfg.RealtimeEnabled
    $ScanIntervalSec        = [Math]::Max(1, [int]$cfg.ScanIntervalMinutes) * 60
    $ScheduleEnabled        = [bool]$cfg.ScheduleEnabled
    $ScheduleStart          = [TimeSpan]::FromHours(8)
    $ScheduleEnd            = [TimeSpan]::FromHours(20)
    $ts = [TimeSpan]::Zero
    if ([TimeSpan]::TryParse([string]$cfg.ScheduleStart, [ref]$ts)) { $ScheduleStart = $ts }
    if ([TimeSpan]::TryParse([string]$cfg.ScheduleEnd, [ref]$ts))   { $ScheduleEnd = $ts }
    $LogEnabled             = [bool]$cfg.LogEnabled
    $LogDir                 = [string]$cfg.LogDir
    $LogMaxBytes            = [int64][Math]::Max(1, [int]$cfg.LogMaxSizeMB) * 1MB
    $LogKeepFiles           = 30
    $MaxFileSizeBytes       = [int64]$cfg.MaxFileSizeMB * 1MB
    $MaxQueue               = [Math]::Max(1, [int]$cfg.MaxQueue)
    $MinSendIntervalSec     = [int]$cfg.MinSendIntervalSec
    $RetryIntervalSec       = [int]$cfg.RetryIntervalSec
    $LockedRetryIntervalSec = [int]$cfg.LockedRetryIntervalSec
    $DupSkip                = [bool]$cfg.DupSkipEnabled
    $DupMode                = [string]$cfg.DupMatchMode
    if (@('NameSizeTime', 'NameSize', 'Hash') -notcontains $DupMode) { $DupMode = 'NameSizeTime' }
    $DupRefreshSec          = [Math]::Max(1, [int]$cfg.DupIndexRefreshMinutes) * 60
    # コピー元の更新日時が新しくなったファイルは上書きする（移動済みのコピーも上書き）。
    # 無効（既定）の場合、コピー先に既にあるファイルは一切上書きしない
    $OverwriteNewer         = [bool]$cfg.OverwriteNewerEnabled
    # コピー先一覧は、重複スキップと移動済みファイルの上書きで使う
    $UseIndex               = $DupSkip -or $OverwriteNewer
    $DupTimeToleranceTicks  = [int64]20000000      # 更新日時の許容差（2秒。SMB の時刻精度差を吸収）
    # コピー先の各フォルダー直下（ファイル＋フォルダー）の最大件数。0 は無制限。
    # SecureSAMBA は 1 フォルダー 3000 件を超えると受け入れないため、超える分は送らず PASS にする
    $DestDirMax             = 3000
    if ($null -ne $cfg.DestFolderMaxEntries -and "$($cfg.DestFolderMaxEntries)" -ne '') { $DestDirMax = [Math]::Max(0, [int]$cfg.DestFolderMaxEntries) }
    $DirCountTtlSec         = 60                   # コピー先フォルダー件数を数え直す間隔
    $DebounceSec            = 3
    $ReconnectSec           = 30
    $SafeName               = ($TaskName -replace '[\\/:*?"<>|]', '_')
    # アプリ自身のデータ・ログ（画面側から渡される）。コピー元の中にあっても転送しない
    $ExcludeRoots           = @(@($ExcludeDirs) | Where-Object { $_ } | ForEach-Object { ([string]$_).TrimEnd('\') })
    if ($LogDir) { $ExcludeRoots += $LogDir.TrimEnd('\') }

    # 負荷調整（1回の処理で扱う件数と待機時間）
    $ScanBatch    = 200        # コピー元: 1回に確認するファイル数
    $IndexBatch   = 1000       # コピー先一覧: 1回に読み取るファイル数
    $BusySleepMs  = 150        # スキャン中の待機
    $IdleSleepMs  = 500        # 処理がないときの待機
    $DoneMax      = 500000     # 判定済みとして記憶する上限（超えたら記憶をリセット）
    $LogFlushSec  = 5          # ログをまとめて書き込む間隔

    # ---------- ログ（まとめて書き込み） ----------
    $LogFile = $null
    $LogBuf  = New-Object 'System.Collections.Generic.List[string]'
    $Utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $script:LastFlush = Get-Date
    if ($LogEnabled) {
        try {
            if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
            $LogFile = Join-Path $LogDir ('{0}_{1}.log' -f $AppName, $SafeName)
        } catch { $LogEnabled = $false }
    }
    function Flush-Log {
        $script:LastFlush = Get-Date
        if (-not $LogEnabled -or $LogBuf.Count -eq 0) { return }
        try {
            $lf = [System.IO.FileInfo]::new($LogFile)
            if ($lf.Exists -and $lf.Length -ge $LogMaxBytes) {
                $archive = Join-Path $LogDir ('{0}_{1}_{2}.log' -f $AppName, $SafeName, (Get-Date -Format 'yyyyMMdd_HHmmss'))
                [System.IO.File]::Move($LogFile, $archive)
                Get-ChildItem -LiteralPath $LogDir -Filter ('{0}_{1}_*.log' -f $AppName, $SafeName) |
                    Sort-Object LastWriteTime -Descending | Select-Object -Skip $LogKeepFiles |
                    Remove-Item -Force -ErrorAction SilentlyContinue
            }
            [System.IO.File]::AppendAllLines($LogFile, $LogBuf, $Utf8Bom)
        } catch { }
        $LogBuf.Clear()
    }
    function Write-Log([string]$Level, [string]$Message) {
        if (-not $LogEnabled) { return }
        $LogBuf.Add(('{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message))
        if ($LogBuf.Count -ge 200) { Flush-Log }
    }

    # ---------- フォルダーを少しずつ読む仕組み（途中で止めて、続きから再開できる） ----------
    function New-Walker([string]$root) {
        $st = New-Object 'System.Collections.Generic.Stack[string]'
        $st.Push($root)
        @{ Root = $root; Stack = $st; Items = $null; Idx = 0; Done = $false; Count = 0; Started = (Get-Date) }
    }
    function Get-WalkerBatch($w, [int]$max) {
        $out = New-Object System.Collections.ArrayList
        while ($out.Count -lt $max) {
            if ($null -ne $w.Items -and $w.Idx -lt $w.Items.Length) {
                $it = $w.Items[$w.Idx]
                $w.Idx++
                if ($it -is [System.IO.DirectoryInfo]) {
                    # ジャンクション等は辿らない（無限ループ防止）
                    if (($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) { $w.Stack.Push($it.FullName) }
                } else {
                    [void]$out.Add($it)
                    $w.Count++
                }
                continue
            }
            if ($w.Stack.Count -eq 0) { $w.Done = $true; break }
            $dir = $w.Stack.Pop()
            try { $w.Items = ([System.IO.DirectoryInfo]::new($dir)).GetFileSystemInfos() } catch { $w.Items = @() }
            $w.Idx = 0
        }
        return , $out
    }

    # ---------- ジョブ（コピー元／コピー先の組み合わせ） ----------
    $Routes    = New-Object System.Collections.ArrayList
    $RouteById = @{}
    foreach ($r in @($cfg.Routes)) {
        if (-not $r) { continue }
        $src = ([string]$r.SourceRoot).TrimEnd('\')
        $dst = ([string]$r.DestRoot).TrimEnd('\')
        $route = @{
            Id           = [string]$r.Id
            Name         = [string]$r.Name
            Src          = $src
            Dst          = $dst
            Auth         = @(
                @{ Name = 'コピー元'; Path = $src; Enabled = [bool]$r.SourceAuthEnabled; User = [string]$r.SourceUser; Enc = [string]$r.SourcePassword },
                @{ Name = 'コピー先'; Path = $dst; Enabled = [bool]$r.DestAuthEnabled;   User = [string]$r.DestUser;   Enc = [string]$r.DestPassword }
            )
            Ready        = $false
            Warned       = $false
            Watcher      = $null
            NeedScan     = $true
            Overflow     = $false
            LastTry      = [datetime]::MinValue
            LastScan     = [datetime]::MinValue
            Walker       = $null
            Pending      = (New-Object 'System.Collections.Generic.Queue[object]')
            ScanAdded    = 0
            FullNotified = $false
            DupIndex     = $null
            NewIndex     = $null
            IdxWalker    = $null
            DupBuilt     = [datetime]::MinValue
            NeedIndex    = $true
        }
        if (-not $route.Name) { $route.Name = 'ジョブ{0}' -f ($Routes.Count + 1) }
        [void]$Routes.Add($route)
        $RouteById[$route.Id] = $route
    }

    # ---------- 状態 ----------
    $Queue      = New-Object System.Collections.ArrayList
    $QueueIndex = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $Done       = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $ConnWarned = New-Object 'System.Collections.Generic.HashSet[string]'
    $HashCache  = @{}
    $script:LastSend    = [datetime]::MinValue
    $script:LastSave    = [datetime]::MinValue
    $script:QueueDirty  = $false
    $script:CopiedCount = 0
    $script:PassCount   = 0
    $script:DupCount    = 0
    $script:ErrorCount  = 0
    $script:LastCopied  = ''
    $script:State       = '起動中'
    $script:FinalState  = ''

    function Test-InSchedule {
        if (-not $ScheduleEnabled) { return $true }
        $now = (Get-Date).TimeOfDay
        if ($ScheduleStart -lt $ScheduleEnd) { return ($now -ge $ScheduleStart -and $now -lt $ScheduleEnd) }
        return ($now -ge $ScheduleStart -or $now -lt $ScheduleEnd)
    }
    function Test-StopRequested { return [bool]$Ctx.Stop }
    function Get-RelPath($route, [string]$full) {
        if ($full.Length -le $route.Src.Length) { return $null }
        if (-not $full.StartsWith($route.Src + '\', [StringComparison]::OrdinalIgnoreCase)) { return $null }
        return $full.Substring($route.Src.Length + 1)
    }
    function Write-Status {
        $ready = 0
        foreach ($rt in $Routes) { if ($rt.Ready) { $ready++ } }
        $Ctx.State      = $script:State
        $Ctx.Queue      = $Queue.Count
        $Ctx.Copied     = $script:CopiedCount
        $Ctx.Passed     = $script:PassCount
        $Ctx.Dup        = $script:DupCount
        $Ctx.Errors     = $script:ErrorCount
        $Ctx.LastCopied = $script:LastCopied
        $Ctx.Ready      = '{0}/{1}' -f $ready, $Routes.Count
        $Ctx.Updated    = Get-Date
    }
    function Save-Queue {
        try {
            $arr = @($Queue | ForEach-Object { [pscustomobject]@{ RouteId = $_.RouteId; Rel = $_.Rel; Attempts = $_.Attempts } })
            ConvertTo-Json -InputObject $arr -Depth 3 | Set-Content -LiteralPath $QueueFile -Encoding UTF8
            $script:QueueDirty = $false
            $script:LastSave = Get-Date
        } catch { Write-Log 'WARN' "キュー保存失敗: $($_.Exception.Message)" }
    }
    function Load-Queue {
        if (-not (Test-Path -LiteralPath $QueueFile)) { return }
        try {
            $items = Get-Content -LiteralPath $QueueFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($i in @($items)) {
                if (-not $i -or -not $i.Rel -or -not $RouteById.ContainsKey([string]$i.RouteId)) { continue }
                $full = [System.IO.Path]::Combine($RouteById[[string]$i.RouteId].Src, [string]$i.Rel)
                if (Test-PathUnder $full $ExcludeRoots) { continue }
                $key = '{0}|{1}' -f $i.RouteId, $i.Rel
                if ($QueueIndex.Add($key)) {
                    [void]$Queue.Add(@{ Key = $key; RouteId = [string]$i.RouteId; Rel = [string]$i.Rel; NextTry = Get-Date; Attempts = [int]$i.Attempts })
                }
            }
            if ($Queue.Count -gt 0) { Write-Log 'INFO' "前回のキューを復元: $($Queue.Count) 件" }
        } catch { Write-Log 'WARN' "キュー復元失敗: $($_.Exception.Message)" }
    }

    # 判定済み（コピー済み・重複・PASS・コピー先と同一）として記憶。2回目以降は通信せずに飛ばす
    function Get-FileSig([string]$key, [System.IO.FileInfo]$fi) { '{0}|{1}|{2}' -f $key, $fi.Length, $fi.LastWriteTimeUtc.Ticks }
    function Add-Done([string]$sig) {
        if ($Done.Count -ge $DoneMax) {
            $Done.Clear()
            Write-Log 'INFO' "判定済みの記憶が上限($($DoneMax) 件)に達したためリセットしました。"
        }
        return $Done.Add($sig)
    }

    # ---------- コピー先一覧（重複スキップ用） ----------
    #   コピー先配下を少しずつ読み取り、「ファイル名 → (パス, サイズ, 更新日時)」の一覧をメモリに作る。
    #   作り直し中は古い一覧で処理を続け、読み終わったら入れ替える。
    function Step-Index($route) {
        if (-not $route.IdxWalker) {
            $route.IdxWalker = New-Walker $route.Dst
            $route.NewIndex  = @{}
        }
        $batch = Get-WalkerBatch $route.IdxWalker $IndexBatch
        foreach ($f in $batch) {
            if ($f.Extension -eq '.csa_tmp') { continue }
            $list = $route.NewIndex[$f.Name]
            if ($null -eq $list) { $list = New-Object System.Collections.ArrayList; $route.NewIndex[$f.Name] = $list }
            [void]$list.Add([CsaEntry]::new($f.FullName, $f.Length, $f.LastWriteTimeUtc.Ticks))
        }
        if ($route.IdxWalker.Done) {
            $n = $route.IdxWalker.Count
            $sec = [int]((Get-Date) - $route.IdxWalker.Started).TotalSeconds
            $route.DupIndex  = $route.NewIndex
            $route.NewIndex  = $null
            $route.IdxWalker = $null
            $route.DupBuilt  = Get-Date
            $route.NeedIndex = $false
            Write-Log 'INFO' ("[{0}] コピー先一覧を更新: {1} ファイル（{2} 秒）" -f $route.Name, $n, $sec)
        }
    }
    function Add-IndexEntry($idx, [string]$path, [System.IO.FileInfo]$fi) {
        if ($null -eq $idx) { return }
        $name = [System.IO.Path]::GetFileName($path)
        $list = $idx[$name]
        if ($null -eq $list) { $list = New-Object System.Collections.ArrayList; $idx[$name] = $list }
        for ($i = $list.Count - 1; $i -ge 0; $i--) {
            if ([string]::Equals($list[$i].Path, $path, [StringComparison]::OrdinalIgnoreCase)) { $list.RemoveAt($i) }
        }
        [void]$list.Add([CsaEntry]::new($path, $fi.Length, $fi.LastWriteTimeUtc.Ticks))
    }
    function Get-FileHashCached([string]$path, [int64]$len, [int64]$ticks) {
        $key = '{0}|{1}|{2}' -f $path, $len, $ticks
        if ($HashCache.ContainsKey($key)) { return $HashCache[$key] }
        $h = $null
        try {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
            try { $h = [BitConverter]::ToString($sha.ComputeHash($fs)) }
            finally { $fs.Dispose(); $sha.Dispose() }
        } catch { return $null }
        if ($HashCache.Count -gt 20000) { $HashCache.Clear() }
        $HashCache[$key] = $h
        return $h
    }
    # ---------- 送信先の決定（既存ファイルの上書き） ----------
    # コピー先のファイル情報 @{ Path; Length; Ticks }（無ければ $null）。
    # $Live でなければコピー先一覧で判定し、通信しない（一覧が無い場合は実ファイルを確認）
    function Get-DstEntry($route, [string]$path, [switch]$Live) {
        if (-not $Live -and $UseIndex -and $route.DupIndex) {
            $list = $route.DupIndex[[System.IO.Path]::GetFileName($path)]
            if ($null -ne $list) {
                foreach ($e in $list) {
                    if ([string]::Equals($e.Path, $path, [StringComparison]::OrdinalIgnoreCase)) { return @{ Path = $e.Path; Length = $e.Length; Ticks = $e.Ticks } }
                }
            }
            return $null
        }
        $di = [System.IO.FileInfo]::new($path)
        if (-not $di.Exists) { return $null }
        return @{ Path = $path; Length = $di.Length; Ticks = $di.LastWriteTimeUtc.Ticks }
    }
    # SecureSAMBA の分割フォルダー等へ移動済みのコピーを探す（上書きオプション有効時のみ）。
    #   コピー先一覧から同名ファイルを探し、別のコピー元ファイルの送信先に当たるものは除く。
    #   1 件に絞れた場合だけ返す（複数ある場合はどれか判断できないため $null）
    function Find-MovedCopy($route, [System.IO.FileInfo]$fi, [string]$dst, [switch]$Live) {
        if (-not $OverwriteNewer -or -not $route.DupIndex) { return $null }
        $list = $route.DupIndex[$fi.Name]
        if ($null -eq $list) { return $null }
        $found = @()
        foreach ($e in @($list)) {
            if ([string]::Equals($e.Path, $dst, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if (-not $e.Path.StartsWith($route.Dst + '\', [StringComparison]::OrdinalIgnoreCase)) { continue }
            $otherSrc = [System.IO.Path]::Combine($route.Src, $e.Path.Substring($route.Dst.Length + 1))
            if ([System.IO.File]::Exists($otherSrc)) { continue }      # 別のコピー元ファイルのコピー
            $found += $e
        }
        if ($found.Count -ne 1) { return $null }
        if ($Live) { return (Get-DstEntry $route $found[0].Path -Live) }
        return @{ Path = $found[0].Path; Length = $found[0].Length; Ticks = $found[0].Ticks }
    }
    # 送信するか・どこへ送るかを決める。
    #   Action: Send（送る）/ Current（コピー先が最新のため何もしない）/ Pass（上書きしない設定のため送らない）
    #   Target: 送信先パス、Overwrite: 既存ファイルの上書きか、Moved: 移動先を上書きするか
    function Resolve-SendTarget($route, [System.IO.FileInfo]$fi, [string]$rel, [switch]$Live) {
        $dst = [System.IO.Path]::Combine($route.Dst, $rel)
        $cur = Get-DstEntry $route $dst -Live:$Live
        $moved = $false
        if (-not $cur) {
            $cur = Find-MovedCopy $route $fi $dst -Live:$Live
            $moved = [bool]$cur
        }
        if (-not $cur) { return @{ Action = 'Send'; Target = $dst; Overwrite = $false; Moved = $false } }
        $srcTicks = $fi.LastWriteTimeUtc.Ticks
        $newer = ($srcTicks -gt $cur.Ticks + $DupTimeToleranceTicks)
        if (-not $newer -and $cur.Length -eq $fi.Length) { return @{ Action = 'Current'; Target = $cur.Path } }
        if ($OverwriteNewer -and $newer) { return @{ Action = 'Send'; Target = $cur.Path; Overwrite = $true; Moved = $moved } }
        $why = $(if ($OverwriteNewer) { 'コピー元の更新日時がコピー先より新しくないため上書きしません' } else { '既存ファイルを上書きしない設定のため送信しません' })
        return @{ Action = 'Pass'; Target = $cur.Path; Reason = $why }
    }
    function Write-OverwritePass($route, [string]$rel, $decision, [string]$sig) {
        if (Add-Done $sig) {
            $script:PassCount++
            Write-Log 'PASS' ("[{0}] {1}: {2} （既存: {3}）" -f $route.Name, $decision.Reason, $rel, $decision.Target)
        }
    }
    # 一致する既存ファイルのパスを返す（なければ $null）。本来の送信先パス自体は対象外
    function Find-Duplicate($route, [System.IO.FileInfo]$fi, [string]$selfDst) {
        if (-not $DupSkip -or -not $route.DupIndex) { return $null }
        $list = $route.DupIndex[$fi.Name]
        if ($null -eq $list) { return $null }
        foreach ($e in @($list)) {
            if ($e.Length -ne $fi.Length) { continue }
            if ($selfDst -and [string]::Equals($e.Path, $selfDst, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($DupMode -eq 'NameSize') { return $e.Path }
            if ($DupMode -eq 'NameSizeTime') {
                if ([Math]::Abs($e.Ticks - $fi.LastWriteTimeUtc.Ticks) -le $DupTimeToleranceTicks) { return $e.Path }
                continue
            }
            # Hash：名前とサイズが一致した候補だけ SHA-256 を比較
            $h1 = Get-FileHashCached $fi.FullName $fi.Length $fi.LastWriteTimeUtc.Ticks
            if (-not $h1) { return $null }
            $h2 = Get-FileHashCached $e.Path $e.Length $e.Ticks
            if ($h2 -and $h1 -eq $h2) { return $e.Path }
        }
        return $null
    }

    # ---------- コピー先フォルダーの件数上限 ----------
    #   フォルダーごとの直下件数をキャッシュし（$DirCountTtlSec 秒）、送信で増えた分は加算する
    $DirCounts = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    function Get-DirEntryCount([string]$dir) {
        $c = $null
        if ($DirCounts.TryGetValue($dir, [ref]$c) -and ((Get-Date) - $c.At).TotalSeconds -lt $DirCountTtlSec) { return $c.Count }
        $n = 0
        foreach ($x in [System.IO.Directory]::EnumerateFileSystemEntries($dir)) { $n++ }
        $DirCounts[$dir] = @{ Count = $n; At = (Get-Date) }
        return $n
    }
    function Add-DirEntryCount([string]$dir, [int]$delta) {
        $c = $null
        if ($dir -and $DirCounts.TryGetValue($dir, [ref]$c)) { $c.Count += $delta }
    }
    # 送信すると $dst のためにファイルまたはフォルダーが新しく作られる「既存の一番深いフォルダー」を返す。
    # 上書き（件数が増えない）の場合は $null
    function Get-DestGrowDir([string]$dst) {
        if ([System.IO.File]::Exists($dst)) { return $null }
        $dir = [System.IO.Path]::GetDirectoryName($dst)
        while ($dir -and -not [System.IO.Directory]::Exists($dir)) { $dir = [System.IO.Path]::GetDirectoryName($dir) }
        return $dir
    }
    # 上限に達していて送れない場合は @{ Folder; Count } を返す。送れる場合は $null
    #（数えられない場合は送信を試み、通常のコピーエラーとして扱う）
    function Test-DestDirFull([string]$dst) {
        if ($DestDirMax -le 0) { return $null }
        $dir = Get-DestGrowDir $dst
        if (-not $dir) { return $null }
        try { $n = Get-DirEntryCount $dir } catch { return $null }
        if ($n -ge $DestDirMax) { return @{ Folder = $dir; Count = $n } }
        return $null
    }

    function Add-ToQueue($route, [System.IO.FileInfo]$fi, [int]$delaySec = 0) {
        $rel = Get-RelPath $route $fi.FullName
        if (-not $rel) { return }
        if (Test-PathUnder $fi.FullName $ExcludeRoots) { return }      # 自分のログ・キューを自分で送り続けない
        if ($fi.Name -like '~$*' -or $fi.Extension -in @('.tmp', '.partial', '.crdownload', '.csa_tmp')) { return }
        $key = '{0}|{1}' -f $route.Id, $rel
        $sig = Get-FileSig $key $fi
        if ($Done.Contains($sig)) { return }                      # 判定済み：通信せずに飛ばす
        if ($QueueIndex.Contains($key)) {
            if ($delaySec -gt 0) {
                foreach ($q in $Queue) { if ($q.Key -eq $key) { $q.NextTry = (Get-Date).AddSeconds($delaySec); break } }
            }
            return
        }
        if ($fi.Length -gt $MaxFileSizeBytes) {
            if (Add-Done $sig) {
                $script:PassCount++
                Write-Log 'PASS' ("[{0}] サイズ超過のため送信しません: {1} ({2:N1} MB > {3} MB)" -f $route.Name, $rel, ($fi.Length / 1MB), ($MaxFileSizeBytes / 1MB))
            }
            return
        }
        $dst = [System.IO.Path]::Combine($route.Dst, $rel)
        $decision = Resolve-SendTarget $route $fi $rel
        if ($decision.Action -eq 'Current') { [void](Add-Done $sig); return }
        if ($decision.Action -eq 'Pass') { Write-OverwritePass $route $rel $decision $sig; return }
        if ($DupSkip -and -not $decision.Overwrite) {
            $found = Find-Duplicate $route $fi $dst
            if ($found) {
                if (Add-Done $sig) {
                    $script:DupCount++
                    Write-Log 'DUP' ("[{0}] コピー先に同じファイルがあるため送信しません: {1} （既存: {2}）" -f $route.Name, $rel, $found)
                }
                return
            }
        }
        if ($Queue.Count -ge $MaxQueue) {
            if (-not $route.Overflow) { Write-Log 'INFO' "[$($route.Name)] キューが上限($($MaxQueue) 件)のため、空き次第スキャンで追加します。" }
            $route.Overflow = $true
            return
        }
        [void]$QueueIndex.Add($key)
        [void]$Queue.Add(@{ Key = $key; RouteId = $route.Id; Rel = $rel; NextTry = (Get-Date).AddSeconds($delaySec); Attempts = 0 })
        $script:QueueDirty = $true
    }

    # コピー元を少しずつ確認する。キューが満杯なら一時停止し、空いたら続きから再開する
    #   戻り値: スキャン作業をした（または続きがある）場合 $true
    function Step-Scan($route) {
        if (-not $route.Walker -and $route.Pending.Count -eq 0) {
            $periodic = (-not $RealtimeEnabled) -or (-not $route.Watcher)
            $due = $route.NeedScan -or
                   ($periodic -and ((Get-Date) - $route.LastScan).TotalSeconds -ge $ScanIntervalSec) -or
                   ($route.Overflow -and $Queue.Count -lt $MaxQueue)
            if (-not $due) { return $false }
            $route.Walker       = New-Walker $route.Src
            $route.NeedScan     = $false
            $route.Overflow     = $false
            $route.ScanAdded    = 0
            $route.FullNotified = $false
        }
        if ($Queue.Count -ge $MaxQueue) {
            if (-not $route.FullNotified) {
                $route.FullNotified = $true
                Write-Log 'INFO' "[$($route.Name)] キューが上限($($MaxQueue) 件)のためスキャンを一時停止します。送信で空きができたら続きから再開します。"
            }
            return $false
        }
        $route.FullNotified = $false
        $processed = 0
        while ($processed -lt $ScanBatch -and $Queue.Count -lt $MaxQueue) {
            if ($route.Pending.Count -eq 0) {
                if (-not $route.Walker -or $route.Walker.Done) { break }
                foreach ($f in (Get-WalkerBatch $route.Walker $ScanBatch)) { $route.Pending.Enqueue($f) }
                continue
            }
            $before = $Queue.Count
            $f = $route.Pending.Dequeue()
            # 1ファイルの例外（パス長超過など）でタスク全体を止めない
            try { Add-ToQueue $route $f }
            catch { Write-Log 'WARN' ("[{0}] 確認できないファイルをスキップ: {1} : {2}" -f $route.Name, $f.FullName, $_.Exception.Message) }
            if ($Queue.Count -gt $before) { $route.ScanAdded++ }
            $processed++
        }
        if ($route.Walker -and $route.Walker.Done -and $route.Pending.Count -eq 0) {
            $sec = [int]((Get-Date) - $route.Walker.Started).TotalSeconds
            Write-Log 'INFO' ("[{0}] スキャン完了: 確認 {1} 件 / 追加 {2} 件 / キュー {3} 件（{4} 秒）" -f $route.Name, $route.Walker.Count, $route.ScanAdded, $Queue.Count, $sec)
            $route.Walker   = $null
            $route.LastScan = Get-Date
        }
        return $true
    }
    function Test-FileLocked([string]$path) {
        try { $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'Read'); $fs.Close(); return $false }
        catch [System.IO.IOException] { return $true }
        # アクセス拒否などは「使用中」ではない。コピー処理側でエラーとして記録・再試行させる
        #（ここで例外を外へ出すと、タスク全体が異常終了してしまう）
        catch { return $false }
    }
    function Remove-FromQueue($item) {
        $Queue.Remove($item)
        [void]$QueueIndex.Remove($item.Key)
        $script:QueueDirty = $true
    }
    # 認証エラーは再試行するとアカウントロックの恐れがあるため、タスク全体を停止
    function Connect-Route($route) {
        foreach ($a in $route.Auth) {
            if (-not $a.Enabled) { continue }
            if (Test-Path -LiteralPath $a.Path) { continue }
            try { $pw = Unprotect-Password $a.Enc }
            catch { Write-Log 'ERROR' "[$($route.Name)] $($a.Name)のパスワードを復号できません。設定画面で再入力してください。"; throw 'AUTHFAIL' }
            $r = Connect-Share $a.Path $a.User $pw
            $pw = $null
            if ($r.Ok) { Write-Log 'INFO' "[$($route.Name)] $($a.Name): $($r.Message) (ユーザー: $($a.User))" }
            elseif ($r.AuthError) { Write-Log 'ERROR' "[$($route.Name)] $($a.Name): $($r.Message) - 認証エラーのため停止します。"; throw 'AUTHFAIL' }
            elseif ($ConnWarned.Add($r.Message)) { Write-Log 'WARN' "[$($route.Name)] $($a.Name): $($r.Message)" }
        }
    }
    function Start-RouteWatcher($route) {
        if (-not $RealtimeEnabled -or $route.Watcher) { return }
        try {
            $route.Watcher = New-Object CsaWatcher($route.Src)
            Write-Log 'INFO' "[$($route.Name)] リアルタイム監視を開始: $($route.Src)"
        } catch {
            $route.Watcher = $null
            Write-Log 'WARN' "[$($route.Name)] リアルタイム監視を開始できません。定期スキャンで処理します: $($_.Exception.Message)"
        }
    }
    function Stop-RouteWatcher($route) {
        if ($route.Watcher) { try { $route.Watcher.Dispose() } catch { }; $route.Watcher = $null }
    }
    function Reset-RouteWork($route) {
        $route.Walker = $null
        $route.Pending.Clear()
        $route.IdxWalker = $null
        $route.NewIndex = $null
    }
    # 接続できていないジョブを30秒ごとに再確認（ほかのジョブは止めずに処理を続ける）
    function Update-Routes {
        foreach ($route in $Routes) {
            if ($route.Ready) { continue }
            if (((Get-Date) - $route.LastTry).TotalSeconds -lt $ReconnectSec) { continue }
            $route.LastTry = Get-Date
            Connect-Route $route
            if ([System.IO.Directory]::Exists($route.Src) -and [System.IO.Directory]::Exists($route.Dst)) {
                $route.Ready = $true
                $route.Warned = $false
                $route.NeedScan = $true
                $route.NeedIndex = $true
                Reset-RouteWork $route
                Write-Log 'INFO' "[$($route.Name)] 接続OK: $($route.Src) → $($route.Dst)"
                Start-RouteWatcher $route
            } elseif (-not $route.Warned) {
                $route.Warned = $true
                Write-Log 'WARN' "[$($route.Name)] コピー元またはコピー先にアクセスできません。$($ReconnectSec)秒ごとに再確認します。"
            }
        }
    }
    function Set-RouteDisconnected($route) {
        $route.Ready = $false
        $route.LastTry = [datetime]::MinValue
        Stop-RouteWatcher $route
        Reset-RouteWork $route
        Write-Log 'WARN' "[$($route.Name)] 接続が切れました。再接続を試みます。"
    }
    function Receive-WatcherEvents {
        foreach ($route in $Routes) {
            $w = $route.Watcher
            if (-not $w) { continue }
            if ($w.Overflow) {
                $w.Overflow = $false
                Write-Log 'WARN' "[$($route.Name)] 監視バッファがあふれました。再スキャンします。"
                $route.NeedScan = $true
            }
            $p = $null
            $n = 0
            while ($n -lt 2000 -and $w.Paths.TryDequeue([ref]$p)) {
                $n++
                if (Test-PathUnder $p $ExcludeRoots) { continue }
                try {
                    if ([System.IO.Directory]::Exists($p)) {
                        foreach ($f in (Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue)) { Add-ToQueue $route $f $DebounceSec }
                    } elseif ([System.IO.File]::Exists($p)) {
                        Add-ToQueue $route ([System.IO.FileInfo]::new($p)) $DebounceSec
                    }
                } catch { }
            }
        }
    }
    function Invoke-SendOne {
        $now = Get-Date
        $item = $null
        foreach ($q in $Queue) {
            if ($q.NextTry -gt $now) { continue }
            $rt = $RouteById[$q.RouteId]
            if (-not $rt.Ready) { continue }
            if ($UseIndex -and -not $rt.DupIndex) { continue }     # コピー先一覧ができるまで送信しない（重複・移動済みの誤判定防止）
            $item = $q
            break
        }
        if (-not $item) { return }
        $script:SendingItem = $item
        $route = $RouteById[$item.RouteId]
        $src = [System.IO.Path]::Combine($route.Src, $item.Rel)
        $dst = [System.IO.Path]::Combine($route.Dst, $item.Rel)

        if (-not [System.IO.File]::Exists($src)) {
            if (-not [System.IO.Directory]::Exists($route.Src)) { Set-RouteDisconnected $route; return }
            Write-Log 'INFO' "[$($route.Name)] コピー元から削除されたため除外: $($item.Rel)"
            Remove-FromQueue $item
            return
        }
        $fi = [System.IO.FileInfo]::new($src)
        if ($fi.Length -gt $MaxFileSizeBytes) { Remove-FromQueue $item; Add-ToQueue $route $fi; return }
        # 書き込み直後のファイルは少し待つ（書き込み途中のコピーを防ぐ）
        if (($now - $fi.LastWriteTime).TotalSeconds -lt 2) { $item.NextTry = $now.AddSeconds($DebounceSec); return }
        if (Test-FileLocked $src) {
            $item.NextTry = $now.AddSeconds($LockedRetryIntervalSec)
            Write-Log 'RETRY' "[$($route.Name)] 使用中のため $($LockedRetryIntervalSec) 秒後に再試行: $($item.Rel)"
            return
        }
        $sig = Get-FileSig $item.Key $fi
        # 送信直前に実ファイルで送信先を決め直す（キューに入った後でコピー先に作られた・移動された場合や、
        # 前回のキューを復元した場合でも、上書きしない設定を守る）
        $decision = Resolve-SendTarget $route $fi $item.Rel -Live
        if ($decision.Action -eq 'Current') { [void](Add-Done $sig); Remove-FromQueue $item; return }
        if ($decision.Action -eq 'Pass') { Write-OverwritePass $route $item.Rel $decision $sig; Remove-FromQueue $item; return }
        $dst = $decision.Target
        # 送信直前にも重複を再確認（キューに入った後でコピー先へ移動・追加された場合に対応）
        if ($DupSkip -and -not $decision.Overwrite) {
            $found = Find-Duplicate $route $fi $dst
            if ($found) {
                if (Add-Done $sig) {
                    $script:DupCount++
                    Write-Log 'DUP' ("[{0}] コピー先に同じファイルがあるため送信しません: {1} （既存: {2}）" -f $route.Name, $item.Rel, $found)
                }
                Remove-FromQueue $item
                return
            }
        }
        # コピー先フォルダーの件数上限（受け入れ拒否されるフォルダーへは送らない）
        $full = Test-DestDirFull $dst
        if ($full) {
            if (Add-Done $sig) {
                $script:PassCount++
                Write-Log 'PASS' ("[{0}] コピー先フォルダーの件数が上限({1} 件)に達しているため送信しません: {2} （フォルダー: {3}、現在 {4} 件）" -f $route.Name, $DestDirMax, $item.Rel, $full.Folder, $full.Count)
            }
            Remove-FromQueue $item
            return
        }
        $growDir = Get-DestGrowDir $dst
        # 上書きで、一時ファイルを置くと上限を超えるフォルダーでは直接上書きする
        $direct = $false
        if (-not $growDir -and $DestDirMax -gt 0) {
            try { $direct = ((Get-DirEntryCount ([System.IO.Path]::GetDirectoryName($dst))) + 1 -gt $DestDirMax) } catch { }
        }
        $item.Attempts++
        $tmp = $dst + '.csa_tmp'
        try {
            $dstDir = [System.IO.Path]::GetDirectoryName($dst)
            if (-not [System.IO.Directory]::Exists($dstDir)) { [void][System.IO.Directory]::CreateDirectory($dstDir) }
            if ($direct) {
                [System.IO.File]::Copy($src, $dst, $true)
            } else {
                # 一時ファイルへコピーしてから置き換える（途中で切れても壊れたファイルを残さない）
                [System.IO.File]::Copy($src, $tmp, $true)
                if ([System.IO.File]::Exists($dst)) { [System.IO.File]::Delete($dst) }
                [System.IO.File]::Move($tmp, $dst)
            }
            if ($growDir) { Add-DirEntryCount $growDir 1 }
            $script:CopiedCount++
            $script:LastCopied = '[{0}] {1}' -f $route.Name, $item.Rel
            $how = $(if ($decision.Moved) { ', 移動先を上書き: ' + $dst } elseif ($decision.Overwrite) { ', 上書き' } else { '' })
            Write-Log 'COPY' ("[{0}] {1} ({2:N1} KB, 試行 {3} 回目{4})" -f $route.Name, $item.Rel, ($fi.Length / 1KB), $item.Attempts, $how)
            [void](Add-Done $sig)
            if ($UseIndex) { Add-IndexEntry $route.DupIndex $dst $fi; Add-IndexEntry $route.NewIndex $dst $fi }
            Remove-FromQueue $item
        } catch {
            try { if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) } } catch { }
            $script:ErrorCount++
            $item.NextTry = (Get-Date).AddSeconds($RetryIntervalSec)
            Write-Log 'ERROR' ("[{0}] コピー失敗 (試行 {1} 回目、{2} 秒後に再試行): {3} : {4}" -f $route.Name, $item.Attempts, $RetryIntervalSec, $item.Rel, $_.Exception.Message)
            if (-not [System.IO.Directory]::Exists($route.Dst) -or -not [System.IO.Directory]::Exists($route.Src)) { Set-RouteDisconnected $route }
        }
        $script:LastSend = Get-Date
    }

    # ---------- メイン ----------
    Write-Log 'INFO' "===== タスク開始: $($TaskName) (ジョブ $($Routes.Count) 件) v$($AppVersion) ====="
    Write-Log 'INFO' ("設定: 監視={0} 稼働時間={1} 最大={2}MB キュー={3} 間隔={4}秒 再試行={5}/{6}秒 重複スキップ={7}" -f `
        $(if ($RealtimeEnabled) { 'リアルタイム' } else { "定期($($ScanIntervalSec / 60)分)" }),
        $(if ($ScheduleEnabled) { "$($cfg.ScheduleStart)-$($cfg.ScheduleEnd)" } else { '常時' }),
        ($MaxFileSizeBytes / 1MB), $MaxQueue, $MinSendIntervalSec, $RetryIntervalSec, $LockedRetryIntervalSec,
        $(if ($DupSkip) { "有効($($DupMode)、一覧更新 $($DupRefreshSec / 60)分)" } else { '無効' }))
    Write-Log 'INFO' ("設定: コピー先フォルダー内の最大件数={0} 既存ファイルの上書き={1}" -f $(if ($DestDirMax -gt 0) { "$($DestDirMax)件" } else { '無制限' }),
        $(if ($OverwriteNewer) { 'コピー元が新しい場合のみ（移動済みも上書き）' } else { 'しない' }))
    foreach ($route in $Routes) {
        Write-Log 'INFO' "ジョブ [$($route.Name)] $($route.Src) → $($route.Dst)"
        foreach ($x in $ExcludeRoots) {
            if (Test-PathUnder $x @($route.Src)) { Write-Log 'INFO' "[$($route.Name)] アプリのデータ・ログはコピー元の中にあるため転送対象外: $($x)" }
        }
    }

    try {
        if ($Routes.Count -eq 0) { throw 'NOROUTE' }
        Load-Queue
        while (-not (Test-StopRequested)) {
            Update-Routes
            if ($RealtimeEnabled) { Receive-WatcherEvents }
            $busy = $false
            $waitIndex = $false
            $scanning = $false
            foreach ($route in $Routes) {
                if (-not $route.Ready) { continue }
                if ($UseIndex -and ($route.IdxWalker -or $route.NeedIndex -or ((Get-Date) - $route.DupBuilt).TotalSeconds -ge $DupRefreshSec)) {
                    Step-Index $route
                    $busy = $true
                    # 初回の一覧ができるまでは、このジョブのスキャンを待つ（重複の誤判定防止）
                    if (-not $route.DupIndex) { $waitIndex = $true; continue }
                }
                if (Step-Scan $route) { $busy = $true; $scanning = $true }
                if (Test-StopRequested) { break }
            }
            $anyReady = $false
            foreach ($route in $Routes) { if ($route.Ready) { $anyReady = $true; break } }
            if (-not $anyReady) {
                $script:State = 'フォルダー待機中'
            } elseif (-not (Test-InSchedule)) {
                $script:State = '時間外（待機）'
            } else {
                if (((Get-Date) - $script:LastSend).TotalSeconds -ge $MinSendIntervalSec) {
                    $script:SendingItem = $null
                    try { Invoke-SendOne }
                    catch {
                        # 想定外の例外でもタスクは止めず、そのファイルだけ後で再試行する
                        $script:ErrorCount++
                        $si = $script:SendingItem
                        if ($si) { $si.NextTry = (Get-Date).AddSeconds($RetryIntervalSec) }
                        Write-Log 'ERROR' ("送信処理で例外 ({0} 秒後に再試行): {1} : {2}" -f $RetryIntervalSec, $(if ($si) { $si.Rel } else { '-' }), $_.Exception.Message)
                        $script:LastSend = Get-Date
                    }
                }
                $script:State = $(if ($waitIndex) { 'コピー先を確認中' } elseif ($scanning) { '稼働中（スキャン中）' } else { '稼働中' })
            }
            if ($script:QueueDirty -and ((Get-Date) - $script:LastSave).TotalSeconds -ge 10) { Save-Queue }
            if (((Get-Date) - $script:LastFlush).TotalSeconds -ge $LogFlushSec) { Flush-Log }
            Write-Status
            Start-Sleep -Milliseconds $(if ($busy) { $BusySleepMs } else { $IdleSleepMs })
        }
    } catch {
        $m = [string]$_.Exception.Message
        if ($m -eq 'AUTHFAIL')    { $script:FinalState = '認証エラーで停止' }
        elseif ($m -eq 'NOROUTE') { $script:FinalState = 'ジョブ未登録'; Write-Log 'ERROR' 'ジョブが登録されていません。' }
        else { Write-Log 'ERROR' "異常終了: $($m)"; $script:FinalState = '異常終了' }
    } finally {
        foreach ($route in $Routes) { Stop-RouteWatcher $route }
        Save-Queue
        $script:State = $(if ($script:FinalState) { $script:FinalState } else { '停止' })
        Write-Status
        Write-Log 'INFO' "===== タスク停止: $($TaskName) ====="
        Flush-Log
    }
}
$EngineScriptText = $CommonFunctions.ToString() + "`r`n" + $EngineBody.ToString()

# ============================================================
