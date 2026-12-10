BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'TestHelpers\EngineHarness.ps1')
    $T0 = (Get-Date).AddDays(-10)
    $DoneOrPass = { param($c) ($c.Copied + $c.Passed) -ge 1 }
}

Describe '既存ファイルの上書き：オフ（既定）' {
    BeforeEach { $e = New-EngineEnv }

    It 'コピー元が新しくなっても上書きせず、PASS としてログに残す' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $r = Invoke-TestEngine $e (New-EngineTask $e) $DoneOrPass
        $r.Ctx.Copied | Should -Be 0
        $r.Ctx.Passed | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD1'
        $r.Log | Should -Match '\[PASS\] \[ジョブ1\] 既存ファイルを上書きしない設定のため送信しません: a\.txt'
    }

    It 'サイズが違っても上書きしない' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW-LONGER' $T0.AddDays(-1)
        $r = Invoke-TestEngine $e (New-EngineTask $e) $DoneOrPass
        $r.Ctx.Copied | Should -Be 0
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD'
    }

    It '同じファイル（サイズ・更新日時が一致）は何もしない（PASS にも数えない）' {
        Set-TestFile "$($e.Dst)\a.txt" 'SAME' $T0
        Set-TestFile "$($e.Src)\a.txt" 'SAME' $T0
        Set-TestFile "$($e.Src)\b.txt" 'B' $T0
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1        # b.txt のみ
        $r.Ctx.Passed | Should -Be 0
    }

    It '新しいファイルは送る' {
        Set-TestFile "$($e.Src)\new.txt" 'N' $T0
        $r = Invoke-TestEngine $e (New-EngineTask $e) { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\new.txt" | Should -Be 'N'
    }

    It '前回のキューに残っていたファイルも、送信直前に確認して上書きしない' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        ConvertTo-Json -InputObject @([pscustomobject]@{ RouteId = 'r1'; Rel = 'a.txt'; Attempts = 0 }) | Set-Content -LiteralPath "$($e.TaskDir)\queue.json" -Encoding UTF8
        $r = Invoke-TestEngine $e (New-EngineTask $e) $DoneOrPass
        $r.Ctx.Copied | Should -Be 0
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD1'
    }

    It '設定項目が無い旧設定ではオフとして動く' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $t = New-EngineTask $e; $t.Remove('OverwriteNewerEnabled')
        $r = Invoke-TestEngine $e $t $DoneOrPass
        $r.Ctx.Copied | Should -Be 0
        $r.Log | Should -Match '既存ファイルの上書き=しない'
    }
}

Describe '既存ファイルの上書き：オン' {
    BeforeEach {
        $e = New-EngineEnv
        $On = @{ OverwriteNewerEnabled = $true }
    }

    It 'コピー元が新しくなったファイルは上書きする' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $r = Invoke-TestEngine $e (New-EngineTask $e $On) $DoneOrPass
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'NEW1'
        $r.Log | Should -Match '\[COPY\] \[ジョブ1\] a\.txt .*上書き\)'
        @(Get-ChildItem -LiteralPath $e.Dst -Filter '*.csa_tmp').Count | Should -Be 0
    }

    It '更新日時の差が許容差（2 秒）以内なら新しいとみなさない' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEWER' $T0.AddSeconds(1)
        $r = Invoke-TestEngine $e (New-EngineTask $e $On) $DoneOrPass
        $r.Ctx.Copied | Should -Be 0
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD'
    }

    It 'コピー元の更新日時が古い場合は（内容・サイズが違っても）上書きせず PASS にする' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'OLDER-AND-LONGER' $T0.AddDays(-1)
        $r = Invoke-TestEngine $e (New-EngineTask $e $On) $DoneOrPass
        $r.Ctx.Copied | Should -Be 0
        $r.Ctx.Passed | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'OLD1'
        $r.Log | Should -Match 'コピー元の更新日時がコピー先より新しくないため上書きしません: a\.txt'
    }

    It 'コピー先で別のフォルダーへ移したファイルは追跡せず、元の場所へ送る（重複は許容）' {
        Set-TestFile "$($e.Dst)\moved\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $r = Invoke-TestEngine $e (New-EngineTask $e $On) $DoneOrPass
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'NEW1'
        Get-TestFile "$($e.Dst)\moved\a.txt" | Should -Be 'OLD1'
    }

    It '別の場所にある同名ファイルは上書きしない' {
        Set-TestFile "$($e.Src)\other\a.txt" 'OTHER' $T0
        Set-TestFile "$($e.Dst)\other\a.txt" 'OTHER' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $r = Invoke-TestEngine $e (New-EngineTask $e $On) { param($c) $c.Copied -ge 1 }
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'NEW1'
        Get-TestFile "$($e.Dst)\other\a.txt" | Should -Be 'OTHER'
    }

    It '上書きは同じ場所のファイルが対象で、重複スキップ「ファイル名＋サイズ」より優先する' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $r = Invoke-TestEngine $e (New-EngineTask $e @{ OverwriteNewerEnabled = $true; DupSkipEnabled = $true; DupMatchMode = 'NameSize' }) $DoneOrPass
        $r.Ctx.Dup | Should -Be 0
        $r.Ctx.Copied | Should -Be 1
        Get-TestFile "$($e.Dst)\a.txt" | Should -Be 'NEW1'
    }
    It '上書き後に同じファイルを再判定しても送り直さない' {
        Set-TestFile "$($e.Dst)\a.txt" 'OLD1' $T0
        Set-TestFile "$($e.Src)\a.txt" 'NEW1' $T0.AddDays(1)
        $null = Invoke-TestEngine $e (New-EngineTask $e $On) $DoneOrPass
        $r = Invoke-TestEngine $e (New-EngineTask $e $On) { param($c) $false } -timeoutSec 3
        $r.Ctx.Copied | Should -Be 0
        $r.Ctx.Passed | Should -Be 0
    }
}
