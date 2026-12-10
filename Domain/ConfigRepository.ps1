#  設定（タスク／ジョブ）
# ============================================================
function New-TaskConfig([string]$name) {
    [ordered]@{
        Id = [guid]::NewGuid().ToString('N'); Name = $name; AutoStart = $false
        Routes = (New-Object System.Collections.ArrayList)
        RealtimeEnabled = $true; ScanIntervalMinutes = 10
        ScheduleEnabled = $false; ScheduleStart = '08:00'; ScheduleEnd = '20:00'
        LogEnabled = $true; LogDir = (Join-Path $InstanceDir 'Logs'); LogMaxSizeMB = 10
        MaxFileSizeMB = 5; MaxQueue = 100; MinSendIntervalSec = 5
        DestFolderMaxEntries = 3000                  # コピー先の各フォルダー直下の最大件数（SecureSAMBA の上限。0 は無制限）
        OverwriteNewerEnabled = $false               # コピー元が新しくなったファイルを上書き（無効時は既存ファイルを一切上書きしない）
        RetryIntervalSec = 60; LockedRetryIntervalSec = 30
        DupSkipEnabled = $false; DupMatchMode = 'NameSizeTime'; DupIndexRefreshMinutes = 60
    }
}
function New-RouteConfig {
    [ordered]@{
        Id = [guid]::NewGuid().ToString('N'); Name = ''
        SourceRoot = ''; SourceAuthEnabled = $false; SourceUser = ''; SourcePassword = ''
        DestRoot   = ''; DestAuthEnabled   = $false; DestUser   = ''; DestPassword   = ''
    }
}
function ConvertTo-HashtableDeep($o) {
    if ($null -eq $o) { return $null }
    if ($o -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}; foreach ($k in @($o.Keys)) { $h[$k] = ConvertTo-HashtableDeep $o[$k] }; return $h
    }
    if ($o -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ConvertTo-HashtableDeep $p.Value }; return $h
    }
    if ($o -is [System.Collections.IEnumerable] -and $o -isnot [string]) {
        $a = New-Object System.Collections.ArrayList
        foreach ($i in $o) { [void]$a.Add((ConvertTo-HashtableDeep $i)) }
        return , $a
    }
    return $o
}
function Copy-RouteList($routes) {
    $list = New-Object System.Collections.ArrayList
    foreach ($r in @($routes)) {
        if ($null -eq $r) { continue }
        $h = [ordered]@{}
        foreach ($k in @($r.Keys)) { $h[$k] = $r[$k] }
        [void]$list.Add($h)
    }
    return , $list
}
function Save-AppConfig {
    $script:Config['Version'] = $AppVersion
    $json = ConvertTo-Json -InputObject $script:Config -Depth 8
    $tmp = "$ConfigPath.tmp"
    Set-Content -LiteralPath $tmp -Value $json -Encoding UTF8
    if (Test-Path -LiteralPath $ConfigPath) { Copy-Item -LiteralPath $ConfigPath -Destination "$ConfigPath.bak" -Force }
    Move-Item -LiteralPath $tmp -Destination $ConfigPath -Force
}
function Load-AppConfig {
    $cfg = $null
    if (Test-Path -LiteralPath $ConfigPath) {
        try { $cfg = ConvertTo-HashtableDeep (Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json) }
        catch {
            [System.Windows.Forms.MessageBox]::Show(("設定ファイルを読み込めませんでした。新しい設定で起動します。`n{0}" -f $_.Exception.Message), '読み込みエラー', 'OK', 'Warning') | Out-Null
            try { Copy-Item -LiteralPath $ConfigPath -Destination "$ConfigPath.broken" -Force } catch { }
            $cfg = $null
        }
    }
    if (-not ($cfg -is [System.Collections.IDictionary])) { $cfg = [ordered]@{ Version = $AppVersion } }
    $tasks = New-Object System.Collections.ArrayList
    foreach ($t in @($cfg['Tasks'])) { if ($t -is [System.Collections.IDictionary]) { [void]$tasks.Add($t) } }
    $cfg['Tasks'] = $tasks

    # v9 の設定（config.json）があれば「既存タスク」として取り込む
    if ($tasks.Count -eq 0 -and $InstanceName -eq 'Default' -and (Test-Path -LiteralPath $LegacyConfig)) {
        try {
            $old = ConvertTo-HashtableDeep (Get-Content -LiteralPath $LegacyConfig -Raw -Encoding UTF8 | ConvertFrom-Json)
            $t = New-TaskConfig '既存タスク（v9から移行）'
            foreach ($k in @('RealtimeEnabled', 'ScanIntervalMinutes', 'ScheduleEnabled', 'ScheduleStart', 'ScheduleEnd',
                             'LogEnabled', 'LogDir', 'LogMaxSizeMB', 'MaxFileSizeMB', 'MaxQueue', 'MinSendIntervalSec',
                             'RetryIntervalSec', 'LockedRetryIntervalSec')) {
                if ($old.Contains($k)) { $t[$k] = $old[$k] }
            }
            $r = New-RouteConfig
            $r['Name'] = 'ジョブ1'
            foreach ($k in @('SourceRoot', 'SourceAuthEnabled', 'SourceUser', 'SourcePassword', 'DestRoot', 'DestAuthEnabled', 'DestUser', 'DestPassword')) {
                if ($old.Contains($k)) { $r[$k] = $old[$k] }
            }
            if ($r['SourceRoot'] -and $r['DestRoot']) { [void]$t['Routes'].Add($r) }
            $t['AutoStart'] = $true
            [void]$tasks.Add($t)
        } catch { Write-AppError "v9設定の移行に失敗: $($_.Exception.Message)" }
    }
    if ($tasks.Count -eq 0) { [void]$tasks.Add((New-TaskConfig 'タスク1')) }

    # 項目の不足を既定値で補う
    foreach ($t in $tasks) {
        $def = New-TaskConfig ''
        foreach ($k in @($def.Keys)) { if (-not $t.Contains($k)) { $t[$k] = $def[$k] } }
        if (-not $t['Id']) { $t['Id'] = $def['Id'] }
        # 旧 Bootstrap\Data 配下のログ出力先は、移行後の Data 配下へ付け替える
        $ld = [string]$t['LogDir']
        if ($LegacyDataRoot -and $ld.StartsWith($LegacyDataRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $t['LogDir'] = $DataRoot + $ld.Substring($LegacyDataRoot.Length)
        }
        $routes = New-Object System.Collections.ArrayList
        foreach ($r in @($t['Routes'])) {
            if (-not ($r -is [System.Collections.IDictionary])) { continue }
            $rd = New-RouteConfig
            foreach ($k in @($rd.Keys)) { if (-not $r.Contains($k)) { $r[$k] = $rd[$k] } }
            if (-not $r['Id']) { $r['Id'] = $rd['Id'] }
            [void]$routes.Add($r)
        }
        $t['Routes'] = $routes
    }
    $script:Config = $cfg
    try { Save-AppConfig } catch { Write-AppError "設定の保存に失敗: $($_.Exception.Message)" }
}
function Find-Task([string]$id) {
    foreach ($t in $script:Config.Tasks) { if ($t.Id -eq $id) { return $t } }
    return $null
}
function Get-TaskDir([string]$id) {
    $d = Join-Path $TasksDir $id
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    $d
}
function Load-Ui { try { if (Test-Path -LiteralPath $UiFile) { return (Get-Content -LiteralPath $UiFile -Raw -Encoding UTF8 | ConvertFrom-Json) } } catch { }; $null }
function Save-Ui($obj) { try { $obj | ConvertTo-Json | Set-Content -LiteralPath $UiFile -Encoding UTF8 } catch { } }
function Set-UiValue([string]$name, $value) {
    $o = [ordered]@{}
    $cur = Load-Ui
    if ($cur) { foreach ($p in $cur.PSObject.Properties) { $o[$p.Name] = $p.Value } }
    $o[$name] = $value
    Save-Ui ([pscustomobject]$o)
}

# ============================================================
