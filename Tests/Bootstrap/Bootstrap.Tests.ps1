BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $BootstrapFile = Join-Path $Root 'Bootstrap\App.Bootstrap.ps1'
}

Describe 'App.Bootstrap のパス解決' {
    BeforeEach {
        $app = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $app 'Bootstrap') -Force | Out-Null
    }

    It 'Data とランチャーをアプリのルート直下に解決する（Bootstrap 配下にしない）' {
        $script:AppRoot = $app
        $InstanceName = 'Default'
        . $BootstrapFile
        $DataRoot | Should -Be (Join-Path $app 'Data')
        $Launcher | Should -Be (Join-Path $app 'Cloudsync_Agent.vbs')
        $ConfigPath | Should -Be (Join-Path $app 'Data\Default\config.json')
        Test-Path -LiteralPath (Join-Path $app 'Data\Default\Tasks') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $app 'Bootstrap\Data') | Should -BeFalse
    }

    It '旧 Bootstrap\Data の設定を Data へ引き継ぐ' {
        $legacy = Join-Path $app 'Bootstrap\Data\Default'
        New-Item -ItemType Directory -Path (Join-Path $legacy 'Tasks\t1') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $legacy 'config.json') -Value '{"Tasks":[]}' -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $legacy 'Tasks\t1\queue.json') -Value '[]' -Encoding UTF8
        $script:AppRoot = $app
        $InstanceName = 'Default'
        . $BootstrapFile
        Test-Path -LiteralPath (Join-Path $app 'Data\Default\config.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $app 'Data\Default\Tasks\t1\queue.json') | Should -BeTrue
    }

    It '移行済みの設定は上書きしない' {
        $legacy = Join-Path $app 'Bootstrap\Data\Default'
        New-Item -ItemType Directory -Path $legacy -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $legacy 'config.json') -Value 'old' -Encoding UTF8
        New-Item -ItemType Directory -Path (Join-Path $app 'Data\Default') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $app 'Data\Default\config.json') -Value 'new' -Encoding UTF8
        $script:AppRoot = $app
        $InstanceName = 'Default'
        . $BootstrapFile
        (Get-Content -LiteralPath (Join-Path $app 'Data\Default\config.json') -Raw).Trim() | Should -Be 'new'
    }

    It 'インスタンス名の禁止文字を置き換える' {
        $script:AppRoot = $app
        $InstanceName = 'a/b:c'
        . $BootstrapFile
        $InstanceName | Should -Be 'a_b_c'
    }
}

Describe 'エントリーポイント' {
    It 'trap をエントリーポイントに置き、全モジュールのエラーを受ける' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'Cloudsync_Agent.ps1'), [ref]$null, [ref]$null)
        @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.TrapStatementAst] }, $false)).Count | Should -Be 1
    }
}
