BeforeAll {
    $Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}

Describe 'PowerShell構文' {

    $testCases = @(
        Get-ChildItem -Path $Root -Recurse -Filter '*.ps1' -File |
            Where-Object {
                $_.FullName -notlike '*\Tests\*'
            } |
            ForEach-Object {
                @{
                    FileName = $_.Name
                    FilePath = $_.FullName
                }
            }
    )

    It '<FileName> に構文エラーがない' -ForEach $testCases {
        param(
            $FileName,
            $FilePath
        )

        $tokens = $null
        $parseErrors = $null

        [void][System.Management.Automation.Language.Parser]::ParseFile(
            $FilePath,
            [ref]$tokens,
            [ref]$parseErrors
        )

        $parseErrors | Should -BeNullOrEmpty
    }
}

Describe '分割構成' {

    It 'VBSランチャーが存在する' {
        Test-Path (Join-Path $Root 'Cloudsync_Agent.vbs') |
            Should -BeTrue
    }
}