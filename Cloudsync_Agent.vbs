Option Explicit

' ============================================================
' Cloudsync_Agent v12.0 launcher
'
' Cloudsync_Agent.vbs と同一フォルダーにある
' Cloudsync_Agent.ps1 を Windows PowerShell 5.1 で起動します。
'
' 引数:
'   Cloudsync_Agent.vbs
'       -> Default インスタンス
'
'   Cloudsync_Agent.vbs Instance2
'       -> Instance2 インスタンス
'
'   Cloudsync_Agent.vbs /tray
'       -> Default インスタンスをトレイ起動
'
'   Cloudsync_Agent.vbs Instance2 /tray
'       -> Instance2 インスタンスをトレイ起動
' ============================================================

Dim sh
Dim fso
Dim baseDir
Dim ps1
Dim psExe
Dim instName
Dim trayArg
Dim i
Dim arg
Dim dataDir
Dim errFile
Dim cmd
Dim rc
Dim msg
Dim ts

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

' ------------------------------------------------------------
' パス
' ------------------------------------------------------------

baseDir = fso.GetParentFolderName(WScript.ScriptFullName)

ps1 = fso.BuildPath( _
    baseDir, _
    "Cloudsync_Agent.ps1" _
)

psExe = sh.ExpandEnvironmentStrings( _
    "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" _
)

dataDir = fso.BuildPath(baseDir, "Data")

errFile = fso.BuildPath( _
    dataDir, _
    "launcher_error.txt" _
)

' ------------------------------------------------------------
' 引数
' ------------------------------------------------------------

instName = "Default"
trayArg = ""

For i = 0 To WScript.Arguments.Count - 1

    arg = Trim(WScript.Arguments(i))

    If LCase(arg) = "/tray" Then

        trayArg = " -Tray"

    ElseIf Len(arg) > 0 Then

        instName = arg

    End If

Next

' ------------------------------------------------------------
' 必須ファイル確認
' ------------------------------------------------------------

If Not fso.FileExists(ps1) Then

    MsgBox _
        "Cloudsync_Agent.ps1 が見つかりません。" & vbCrLf & vbCrLf & _
        "Cloudsync_Agent.vbs と同じフォルダーへ配置してください。" & vbCrLf & vbCrLf & _
        "検索した場所:" & vbCrLf & _
        ps1, _
        vbCritical, _
        "Cloudsync_Agent"

    WScript.Quit 1

End If

If Not fso.FileExists(psExe) Then

    MsgBox _
        "Windows PowerShell 5.1 が見つかりません。" & vbCrLf & vbCrLf & _
        "検索した場所:" & vbCrLf & _
        psExe, _
        vbCritical, _
        "Cloudsync_Agent"

    WScript.Quit 1

End If

' ------------------------------------------------------------
' Data フォルダー
' ------------------------------------------------------------

If Not fso.FolderExists(dataDir) Then

    On Error Resume Next

    fso.CreateFolder dataDir

    If Err.Number <> 0 Then

        msg = _
            "Data フォルダーを作成できませんでした。" & vbCrLf & vbCrLf & _
            "場所:" & vbCrLf & _
            dataDir & vbCrLf & vbCrLf & _
            "エラー: " & Err.Number & vbCrLf & _
            Err.Description

        Err.Clear
        On Error GoTo 0

        MsgBox msg, vbCritical, "Cloudsync_Agent"

        WScript.Quit 1

    End If

    On Error GoTo 0

End If

' ------------------------------------------------------------
' 前回のランチャーエラーを削除
'
' 古い launcher_error.txt が残っていると、
' 今回のエラーと誤認する可能性があるため、
' 削除に失敗した場合は起動を中止します。
' ------------------------------------------------------------

If fso.FileExists(errFile) Then

    On Error Resume Next

    fso.DeleteFile errFile, True

    If Err.Number <> 0 Then

        msg = _
            "前回のエラーログを削除できませんでした。" & vbCrLf & vbCrLf & _
            "ファイル:" & vbCrLf & _
            errFile & vbCrLf & vbCrLf & _
            "エラー: " & Err.Number & vbCrLf & _
            Err.Description

        Err.Clear
        On Error GoTo 0

        MsgBox msg, vbCritical, "Cloudsync_Agent"

        WScript.Quit 1

    End If

    On Error GoTo 0

End If

' ------------------------------------------------------------
' PowerShell 起動
'
' -NoLogo
' -NoProfile
' -ExecutionPolicy RemoteSigned
' -STA
' -WindowStyle Hidden
'
' Bypass は使用しません。
'
' 標準エラーは
' Data\launcher_error.txt
' へ出力します。
' ------------------------------------------------------------

cmd = _
    """" & psExe & """" & _
    " -NoLogo" & _
    " -NoProfile" & _
    " -ExecutionPolicy RemoteSigned" & _
    " -STA" & _
    " -WindowStyle Hidden" & _
    " -File """ & ps1 & """" & _
    " -InstanceName """ & Replace(instName, """", """""") & """" & _
    trayArg & _
    " 2>""" & errFile & """"

' ------------------------------------------------------------
' 非表示で実行
'
' 第2引数 0    = ウィンドウ非表示
' 第3引数 True = PowerShell終了まで待機
'
' Cloudsync_Agent 自体はNotifyIconで常駐するため、
' アプリ終了までVBSも待機します。
' ------------------------------------------------------------

rc = sh.Run(cmd, 0, True)

' ------------------------------------------------------------
' 異常終了
' ------------------------------------------------------------

If rc <> 0 Then

    msg = ""

    If fso.FileExists(errFile) Then

        If fso.GetFile(errFile).Size > 0 Then

            On Error Resume Next

            Set ts = fso.OpenTextFile( _
                errFile, _
                1, _
                False, _
                -2 _
            )

            If Err.Number = 0 Then
                msg = ts.ReadAll
                ts.Close
            Else
                msg = _
                    "エラーログを読み取れませんでした。" & vbCrLf & _
                    Err.Description

                Err.Clear
            End If
            On Error GoTo 0
        End If
    End If
    If Len(msg) = 0 Then
        msg = _
            "PowerShellから詳細なエラー情報を取得できませんでした。"
    End If
    If Len(msg) > 3000 Then
        msg = Left(msg, 3000) & _
              vbCrLf & _
              "...（以下省略）"
    End If
    MsgBox _
        "Cloudsync_Agent を起動できませんでした。" & vbCrLf & vbCrLf & _
        "終了コード: " & rc & vbCrLf & vbCrLf & _
        "実行PS1:" & vbCrLf & _
        ps1 & vbCrLf & vbCrLf & _
        "エラー:" & vbCrLf & _
        msg & vbCrLf & vbCrLf & _
        "詳細ログ:" & vbCrLf & _
        errFile & vbCrLf & vbCrLf & _
        "「デジタル署名されていません」と表示される場合は、" & _
        "初回セットアップを確認してください。" & vbCrLf & _
        "組織で AllSigned が強制されている場合は管理者対応が必要です。", _
        vbExclamation, _
        "Cloudsync_Agent"
End If

Set ts  = Nothing
Set fso = Nothing
Set sh  = Nothing

WScript.Quit rc