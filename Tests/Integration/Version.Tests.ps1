BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $bootstrap = Get-Content (Join-Path $Root 'Bootstrap\App.Bootstrap.ps1') -Raw -Encoding UTF8
    $Version = [regex]::Match($bootstrap, "(?m)^\`$AppVersion\s*=\s*'([^']+)'").Groups[1].Value
}

Describe 'バージョン表記' {
    It 'アプリのバージョンは 13.0' {
        $Version | Should -Be '13.0'
    }
    It 'README の見出しがアプリのバージョンと一致する' {
        (Get-Content (Join-Path $Root 'README.md') -TotalCount 1 -Encoding UTF8) | Should -Be "# Cloudsync_Agent v$Version"
    }
    It 'VBS ランチャーのコメントがアプリのバージョンと一致する' {
        $vbs = [System.Text.Encoding]::GetEncoding(932).GetString([System.IO.File]::ReadAllBytes((Join-Path $Root 'Cloudsync_Agent.vbs')))
        $vbs | Should -Match ([regex]::Escape("Cloudsync_Agent v$Version launcher"))
    }
    It 'CHANGELOG に記載がある' {
        (Get-Content (Join-Path $Root 'CHANGELOG.md') -Raw -Encoding UTF8) | Should -Match ("(?m)^## v{0}\s*$" -f [regex]::Escape($Version))
    }
    It 'スクリプト中に現在・前回のバージョン番号を直接書かない（$AppVersion を使う）' {
        # 「v11.7 運用支援」のような機能追加時期の注記は対象外
        $files = Get-ChildItem -Path (Join-Path $Root 'Domain'), (Join-Path $Root 'UI'), (Join-Path $Root 'Bootstrap') -Recurse -Filter '*.ps1'
        foreach ($f in $files) {
            $text = Get-Content $f.FullName -Raw -Encoding UTF8
            foreach ($v in @($Version, '12.0')) {
                $text | Should -Not -Match ('v' + [regex]::Escape($v) + '(?![\d-])') -Because $f.FullName
            }
        }
    }
}
