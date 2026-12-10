BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    . (Join-Path $Root 'Domain\CommonFunctions.ps1')
    function Write-AppError([string]$message) { $script:AppErrors += $message }
}

Describe '共通関数（実際の動作）' {
    It 'パスワードを DPAPI で暗号化し、同じユーザーで復号できる' {
        $enc = Protect-Password 'p@ss-日本語'
        $enc | Should -Not -BeNullOrEmpty
        $enc | Should -Not -Match 'p@ss'
        Unprotect-Password $enc | Should -Be 'p@ss-日本語'
    }
    It '空のパスワードは空文字のまま' {
        Protect-Password '' | Should -Be ''
        Unprotect-Password '' | Should -Be ''
    }
    It '復号できない値は例外にする（画面で再入力を促すため）' {
        { Unprotect-Password 'invalid-cipher-text' } | Should -Throw
    }
    It 'UNC パスから共有ルートを取り出す' {
        Get-ShareRoot '\\server\share\dir\sub' | Should -Be '\\server\share'
        Get-ShareRoot 'C:\local\dir' | Should -BeNullOrEmpty
    }
}

Describe '設定の読み込み・保存（実ファイル）' {
    BeforeEach {
        $app = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $AppVersion     = '13.0'
        $InstanceName   = 'Default'
        $DataRoot       = Join-Path $app 'Data'
        $InstanceDir    = Join-Path $DataRoot 'Default'
        $TasksDir       = Join-Path $InstanceDir 'Tasks'
        $ConfigPath     = Join-Path $InstanceDir 'config.json'
        $LegacyConfig   = Join-Path $app 'config.json'
        $LegacyDataRoot = Join-Path $app 'Bootstrap\Data'
        New-Item -ItemType Directory -Path $TasksDir -Force | Out-Null
        $script:AppErrors = @()
        . (Join-Path $Root 'Domain\ConfigRepository.ps1')
    }

    It '設定ファイルが無ければ既定のタスクを 1 件作って保存する' {
        Load-AppConfig
        $script:Config.Tasks.Count | Should -Be 1
        $t = $script:Config.Tasks[0]
        $t.Name | Should -Be 'タスク1'
        $t.DestFolderMaxEntries | Should -Be 3000
        $t.OverwriteNewerEnabled | Should -BeFalse
        Test-Path -LiteralPath $ConfigPath | Should -BeTrue
        (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).Version | Should -Be '13.0'
    }

    It '旧版の設定で足りない項目を既定値で補い、既存の値は残す' {
        $old = @{ Version = '12.0'; Tasks = @(@{ Id = 'abc'; Name = '旧タスク'; MaxQueue = 77; Routes = @(@{ Name = 'J'; SourceRoot = 'C:\s'; DestRoot = 'C:\d' }) }) }
        ConvertTo-Json -InputObject $old -Depth 6 | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
        Load-AppConfig
        $t = $script:Config.Tasks[0]
        $t.Id | Should -Be 'abc'
        $t.MaxQueue | Should -Be 77
        $t.DestFolderMaxEntries | Should -Be 3000
        $t.OverwriteNewerEnabled | Should -BeFalse
        $t.Routes[0].Id | Should -Not -BeNullOrEmpty
        $t.Routes[0].DestAuthEnabled | Should -BeFalse
    }

    It 'v9 の設定（ルートの config.json）を「既存タスク」として取り込む' {
        @{ SourceRoot = 'C:\v9src'; DestRoot = 'C:\v9dst'; MaxQueue = 55 } | ConvertTo-Json | Set-Content -LiteralPath $LegacyConfig -Encoding UTF8
        Load-AppConfig
        $t = $script:Config.Tasks[0]
        $t.Name | Should -Be '既存タスク（v9から移行）'
        $t.AutoStart | Should -BeTrue
        $t.MaxQueue | Should -Be 55
        $t.Routes[0].SourceRoot | Should -Be 'C:\v9src'
    }

    It '旧 Bootstrap\Data 配下のログ出力先を Data 配下へ付け替える' {
        $old = @{ Tasks = @(@{ Id = 'x'; Name = 'T'; LogDir = (Join-Path $LegacyDataRoot 'Default\Logs'); Routes = @() }) }
        ConvertTo-Json -InputObject $old -Depth 6 | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
        Load-AppConfig
        $script:Config.Tasks[0].LogDir | Should -Be (Join-Path $DataRoot 'Default\Logs')
    }

    It '保存時に前回の設定を .bak に残す' {
        Load-AppConfig
        $script:Config.Tasks[0].Name = '変更後'
        Save-AppConfig
        Test-Path -LiteralPath "$ConfigPath.bak" | Should -BeTrue
        (Get-Content -LiteralPath "$ConfigPath.bak" -Raw | ConvertFrom-Json).Tasks[0].Name | Should -Be 'タスク1'
        (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json).Tasks[0].Name | Should -Be '変更後'
        Test-Path -LiteralPath "$ConfigPath.tmp" | Should -BeFalse
    }
}

Describe 'タスク開始前の確認（実際の動作）' {
    BeforeEach {
        $InstanceDir = Join-Path $TestDrive 'inst'
        $TasksDir = Join-Path $InstanceDir 'Tasks'
        $DataRoot = $TestDrive
        . (Join-Path $Root 'Domain\ConfigRepository.ps1')
        . (Join-Path $Root 'Domain\EngineManager.ps1')
        function New-T([string]$id, [string]$src, [string]$dst) {
            $t = New-TaskConfig $id; $t.Id = $id
            $r = New-RouteConfig; $r.Name = 'J'; $r.SourceRoot = $src; $r.DestRoot = $dst
            [void]$t.Routes.Add($r); $t
        }
    }

    It 'ジョブが無いタスクは開始しない' {
        $script:Config = @{ Tasks = @() }
        Start-TaskEngine (New-TaskConfig 'empty') | Should -Match 'ジョブが登録されていません'
    }
    It '認証が有効でパスワードが空のジョブがあれば開始しない' {
        $t = New-T 'a' 'C:\s' 'C:\d'; $t.Routes[0].SourceAuthEnabled = $true
        $script:Config = @{ Tasks = @($t) }
        Start-TaskEngine $t | Should -Match 'パスワードが未入力'
    }
    It '実行中のタスクと同じコピー元・コピー先（大文字小文字・末尾 \ 違いも含む）なら開始しない' {
        $running = New-T 'run' 'C:\Src' 'C:\Dst'
        $t = New-T 'new' 'c:\src\' 'C:\DST'
        $script:Config = @{ Tasks = @($running, $t) }
        $script:Engines['run'] = @{ Handle = @{ IsCompleted = $false }; Ctx = @{} }
        Start-TaskEngine $t | Should -Match '実行中のタスク「run」に同じコピー元・コピー先'
    }
}

Describe '設定の出力（パスワードを含めない）' {
    BeforeAll {
        . (Join-Path $Root 'Domain\ConfigRepository.ps1')
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'UI\Main\MainController.ps1'), [ref]$null, [ref]$null)
        $fn = $ast.Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'ConvertTo-NewTaskCopy' }, $true)
        . ([scriptblock]::Create($fn.Extent.Text))
    }
    It 'パスワードを空にし、ID を振り直し、自動開始をオフにする' {
        $InstanceDir = $TestDrive
        $t = New-TaskConfig '元'; $t.AutoStart = $true
        $r = New-RouteConfig; $r.SourcePassword = 'ENC1'; $r.DestPassword = 'ENC2'; $r.DestUser = 'user1'
        [void]$t.Routes.Add($r)
        $c = ConvertTo-NewTaskCopy $t 'コピー' -ClearPasswords
        $c.Name | Should -Be 'コピー'
        $c.Id | Should -Not -Be $t.Id
        $c.AutoStart | Should -BeFalse
        $c.Routes[0].Id | Should -Not -Be $r.Id
        $c.Routes[0].SourcePassword | Should -Be ''
        $c.Routes[0].DestPassword | Should -Be ''
        $c.Routes[0].DestUser | Should -Be 'user1'
        $t.Routes[0].SourcePassword | Should -Be 'ENC1'      # 元の設定は変えない
    }
}
