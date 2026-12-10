BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $PsExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
}

Describe '二重起動の防止（構成）' {
    It 'エントリーポイント以外のモジュールで exit しない（ドットソース先の exit は起動を止められない）' {
        $files = Get-ChildItem -Path (Join-Path $Root 'Bootstrap'), (Join-Path $Root 'Domain'), (Join-Path $Root 'UI') -Recurse -Filter '*.ps1'
        foreach ($f in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $exits = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.ExitStatementAst] }, $true))
            if ($f.Name -eq 'StartApplication.ps1') {
                # メッセージループ終了後の最後の文だけは許可
                $exits.Count | Should -BeLessOrEqual 1
                if ($exits.Count -eq 1) { $exits[0].Extent.StartLineNumber | Should -Be $ast.EndBlock.Statements[-1].Extent.StartLineNumber }
            } else {
                $exits.Count | Should -Be 0 -Because $f.FullName
            }
        }
    }
    It 'エントリーポイントがモジュールごとに終了要求を確認する' {
        (Get-Content (Join-Path $Root 'Cloudsync_Agent.ps1') -Raw) | Should -Match 'if \(\$null -ne \$script:ExitRequested\) \{ exit \$script:ExitRequested \}'
    }
}

# 実際にアプリを 2 つ起動して確認する（トレイ起動・既定以外のインスタンスなのでショートカットは作られない）
Describe '二重起動の防止（実プロセス）' {
    BeforeAll {
        $App = Join-Path $TestDrive 'app'
        Push-Location $Root
        try {
            foreach ($f in @(git ls-files 2>$null)) {
                $t = Join-Path $App $f
                New-Item -ItemType Directory -Path (Split-Path $t) -Force | Out-Null
                Copy-Item -LiteralPath (Join-Path $Root $f) -Destination $t
            }
        } finally { Pop-Location }
        if (-not (Test-Path (Join-Path $App 'Cloudsync_Agent.ps1'))) {
            Copy-Item -Path (Join-Path $Root '*') -Destination $App -Recurse -Exclude 'Data', 'Tests', '.git'
        }
        $Inst = 'PesterDup' + [guid]::NewGuid().ToString('N').Substring(0, 6)
        function Start-App([string]$inst) {
            Start-Process $PsExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f (Join-Path $App 'Cloudsync_Agent.ps1')), '-InstanceName', $inst, '-Tray') -PassThru -WindowStyle Hidden
        }
        $First = Start-App $Inst
        $deadline = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $deadline -and -not (Test-Path (Join-Path $App "Data\$Inst\config.json"))) { Start-Sleep -Milliseconds 300 }
        Start-Sleep 2
    }
    AfterAll {
        if ($First -and -not $First.HasExited) { Stop-Process -Id $First.Id -Force }
    }

    It '1 つ目は起動したままになる' {
        $First.HasExited | Should -BeFalse
    }
    It '同じインスタンスの 2 つ目はすぐ終了する（大文字小文字違いも同じ扱い）' -ForEach @(@{ Case = 'same' }, @{ Case = 'lower' }, @{ Case = 'upper' }) {
        $name = switch ($Case) { 'same' { $Inst } 'lower' { $Inst.ToLowerInvariant() } 'upper' { $Inst.ToUpperInvariant() } }
        $p = Start-App $name
        $exited = $p.WaitForExit(30000)
        if (-not $exited) { Stop-Process -Id $p.Id -Force }
        $exited | Should -BeTrue
        $p.ExitCode | Should -Be 0
        $First.HasExited | Should -BeFalse
    }
    It '起動エラーを記録していない' {
        Get-ChildItem -Path (Join-Path $App 'Data') -Recurse -Filter 'app_error.log' -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}
