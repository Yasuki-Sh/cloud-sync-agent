#  共通関数（画面側と転送処理側の両方で使用）
# ============================================================
$CommonFunctions = {
    # パスワードは DPAPI（Windowsユーザー＋PC単位）で暗号化して保存
    function Protect-Password([string]$plain) {
        if (-not $plain) { return '' }
        ConvertTo-SecureString $plain -AsPlainText -Force | ConvertFrom-SecureString
    }
    function Unprotect-Password([string]$enc) {
        if (-not $enc) { return '' }
        $ss = ConvertTo-SecureString $enc -ErrorAction Stop
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
        try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    }
    # $path が $roots のいずれか（またはその配下）なら $true。大文字小文字・末尾の \ は区別しない
    function Test-PathUnder([string]$path, [string[]]$roots) {
        if (-not $path) { return $false }
        $p = $path.TrimEnd('\')
        foreach ($r in @($roots)) {
            if (-not $r) { continue }
            $root = ([string]$r).TrimEnd('\')
            if (-not $root) { continue }
            if ([string]::Equals($p, $root, [StringComparison]::OrdinalIgnoreCase)) { return $true }
            if ($p.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    }
    function Get-ShareRoot([string]$path) {
        if ($path -match '^(\\\\[^\\]+\\[^\\]+)') { return $Matches[1] }
        return $null
    }
    function Connect-Share([string]$path, [string]$user, [string]$password) {
        $root = Get-ShareRoot $path
        if (-not $root) { return @{ Ok = $false; AuthError = $false; Message = "認証付き接続は UNC パス（\\サーバー\共有）で指定してください: $($path)" } }
        $code = [CsaNative]::Connect($root, $user, $password)
        switch ($code) {
            0    { return @{ Ok = $true;  AuthError = $false; Message = "接続しました: $($root)" } }
            1219 { return @{ Ok = $false; AuthError = $false; Message = "同じサーバーに別の資格情報で接続済みです(1219)。既存の接続を切断するか、IPアドレスで指定してください: $($root)" } }
            1326 { return @{ Ok = $false; AuthError = $true;  Message = "ユーザー名またはパスワードが正しくありません(1326): $($root)" } }
            86   { return @{ Ok = $false; AuthError = $true;  Message = "パスワードが正しくありません(86): $($root)" } }
            1909 { return @{ Ok = $false; AuthError = $true;  Message = "アカウントがロックされています(1909): $($root)" } }
            1330 { return @{ Ok = $false; AuthError = $true;  Message = "パスワードの有効期限が切れています(1330): $($root)" } }
            53   { return @{ Ok = $false; AuthError = $false; Message = "サーバーが見つかりません(53): $($root)" } }
            67   { return @{ Ok = $false; AuthError = $false; Message = "共有名が見つかりません(67): $($root)" } }
            default { return @{ Ok = $false; AuthError = $false; Message = "接続に失敗しました(エラー $($code)): $($root)" } }
        }
    }
}
. $CommonFunctions

# ============================================================
