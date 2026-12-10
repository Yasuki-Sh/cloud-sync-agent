#  v11.7 運用支援（FAQ / トラブル診断）
# ============================================================
$FaqItems = @(
 @{Q='ファイルがコピーされません。';A='状態、キュー、エラーを確認し、接続テストを実行してください。コピー元とコピー先の両方がOKか確認します。'},
 @{Q='キューが100件のままです。';A='上限が100件なら一時的に正常です。v11.6以降は空きができるとスキャンの続きから補充します。COPYまたはDUPが増えていれば処理中です。'},
 @{Q='DUPとは何ですか？';A='コピー先の別フォルダーを含め、同一と判定されたファイルが存在するため再送しなかった件数です。転送失敗ではありません。'},
 @{Q='PASSとは何ですか？';A='最大ファイルサイズや、既存ファイルを上書きしない設定などの条件で意図的に転送しなかった件数です。理由はログの PASS 行に記録されます。ジョブの送信が終わると、PASS にしたファイルを再送するかを確認する画面が表示されます。'},
 @{Q='「件数上限で停止」と表示され、ジョブが止まりました。';A='コピー先フォルダー内のファイルとフォルダーの合計が「コピー先フォルダー内の最大件数」（SecureSAMBA は 3000 件）に達したため、そのジョブを停止しました。ほかのジョブは処理を続けます。停止すると「再送の確認」画面が表示されます。「フォルダーを分割して再送」は同じ階層に「フォルダー名_002」などを作って残りを送ります。「再送」は件数を減らした後に元の場所へ送ります。「再送しない」を選ぶとジョブは停止したままになり、すべてのジョブが止まるとタスクが停止します。'},
 @{Q='状態が「コピー先を確認中」です。';A='重複スキップ用のコピー先一覧を作成中です。大量ファイルでは時間が必要ですが、少しずつ読み取ることで負荷を抑えています。'},
 @{Q='コピー元のファイルを更新しましたが、コピー先が上書きされません。';A='「コピー元の更新日時が新しくなったファイルは上書きする」がオフ（既定）の場合、コピー先に既にあるファイルは上書きせず PASS としてログに記録します。オンにすると、更新日時が新しくなったファイルだけ、コピー元と同じ場所のファイルを上書きします。'},
 @{Q='コピー先でファイルを別フォルダーへ移動しました。';A='重複スキップが有効なら別フォルダーでも検知します。すぐ反映したい場合はタスクを停止して再開始してください。'},
 @{Q='PCが重く感じます。';A='通常は「ファイル名＋サイズ＋更新日時」を推奨します。SHA-256はCPUとディスクI/Oが増えます。'},
 @{Q='Cloudsync_Agentを閉じても動いています。';A='正常です。完全終了は通知領域のCloudsync_Agentを右クリックして「終了」を選択します。'},
 @{Q='別PCへ設定を移行できますか？';A='タスク設定は移行できますが、認証パスワードはWindows DPAPIで保護されています。別PCや別Windowsユーザーでは再入力してください。'},
 @{Q='「デジタル署名されていません」と表示されます。';A='配布ZIPのプロパティで「許可する」を適用するか初回セットアップを使用してください。AllSignedが強制されている場合は管理者対応が必要です。'},
 @{Q='問い合わせ時に何を確認しますか？';A='バージョン、タスク名、発生時刻、状態、キュー、COPY/DUP/PASS/ERROR件数、直近のERROR/WARN/RETRYログを確認します。パスワードは共有しないでください。'},
 @{Q='同じ設定を別のタスクや別PCで使いたいです。';A='「複製」で同じPC内にコピーできます。別PCへは「設定を出力」で保存したファイルを「設定を読込」で取り込みます。認証パスワードは含まれないため、読み込み後にジョブを編集して入力してください。'},
 @{Q='「同じコピー元・コピー先のジョブがあるため開始できません」と表示されます。';A='同じフォルダーを二重に転送しないための保護です。複製したタスクはコピー元・コピー先を変更してから開始してください。'},
 @{Q='プリセットはどれを選べばよいですか？';A='通常業務中のPCは「低負荷」、一般的なNASや共有フォルダーは「標準」、移行専用PCや高速LANは「高速」、VPNや拠点間は「低速回線」が目安です。適用後に「保存」を押してください。'}
)
function Show-Faq {
 $f=New-Object Windows.Forms.Form;$f.Text="$AppName FAQ";$f.Font=$UiFont;$f.Icon=$Icons.App;$f.Size=New-Object Drawing.Size(760,600);$f.MinimumSize=New-Object Drawing.Size(600,420);$f.StartPosition='CenterParent';$f.ShowInTaskbar=$false
 $search=New-Object Windows.Forms.TextBox;$search.Dock='Top';$search.Height=28
 $box=New-Object Windows.Forms.TextBox;$box.Multiline=$true;$box.ReadOnly=$true;$box.ScrollBars='Vertical';$box.Dock='Fill';$box.Font=$UiFont
 $f.Controls.Add($box);$f.Controls.Add($search)
 $refresh={ $k=$search.Text.Trim();$lines=@();foreach($x in $FaqItems){if(!$k-or$x.Q.Contains($k)-or$x.A.Contains($k)){$lines+='Q. '+$x.Q;$lines+='A. '+$x.A;$lines+=''}};$box.Lines=$lines }
 $search.Add_TextChanged($refresh);&$refresh;[void]$f.ShowDialog($form)
}
function Get-QueueLevelText($task,$st){$max=[Math]::Max(1,[int]$task.MaxQueue);$q=$(if($st){[int]$st.Queue}else{0});$pct=[int](100*$q/$max);if($pct-ge100){return "上限到達 ($q/$max, $pct%)"};if($pct-ge90){return "警告 ($q/$max, $pct%)"};if($pct-ge70){return "注意 ($q/$max, $pct%)"};return "正常 ($q/$max, $pct%)"}
function Show-Diagnostics {
 $t=$script:CurrentTask;if(!$t){return};$st=Get-TaskStatus $t.Id;$lines=New-Object Collections.ArrayList
 [void]$lines.Add("Cloudsync_Agent v$AppVersion 診断");[void]$lines.Add("タスク: $($t.Name)");[void]$lines.Add("状態: $(if(Test-TaskRunning $t.Id){$st.State}else{'停止'})");[void]$lines.Add("キュー: $(Get-QueueLevelText $t $st)")
 if($st){[void]$lines.Add("送信=$($st.Copied) / DUP=$($st.Dup) / PASS=$($st.Passed) / ERROR=$($st.Errors)");[void]$lines.Add("最終送信: $($st.LastCopied)")}
 [void]$lines.Add('');foreach($r in @($t.Routes)){$src=Test-Path -LiteralPath ([string]$r.SourceRoot) -PathType Container;$dst=Test-Path -LiteralPath ([string]$r.DestRoot) -PathType Container;[void]$lines.Add("[$($r.Name)] コピー元: $(if($src){'OK'}else{'NG'})  コピー先: $(if($dst){'OK'}else{'NG'})")};[void]$lines.Add("ログ: $(if($t.LogEnabled){$t.LogDir}else{'無効'})")
 $f=New-Object Windows.Forms.Form;$f.Text="$AppName トラブル診断";$f.Font=$UiFont;$f.Icon=$Icons.App;$f.Size=New-Object Drawing.Size(700,520);$f.StartPosition='CenterParent';$f.ShowInTaskbar=$false
 $box=New-Object Windows.Forms.TextBox;$box.Multiline=$true;$box.ReadOnly=$true;$box.ScrollBars='Both';$box.Dock='Fill';$box.Font=New-Object Drawing.Font('Consolas',9);$box.Text=$lines -join "`r`n"
 $bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Bottom';$bar.Height=42;$copy=New-Button '診断情報をコピー';$faq=New-Button 'FAQ';$close=New-Button '閉じる';$bar.Controls.AddRange(@($copy,$faq,$close));$f.Controls.Add($box);$f.Controls.Add($bar)
 $copy.Add_Click({if($box.Text){[Windows.Forms.Clipboard]::SetText($box.Text)}});$faq.Add_Click({Show-Faq});$close.Add_Click({$f.Close()});[void]$f.ShowDialog($form)
}
$btnFaq.Add_Click({Show-Faq})
$btnDiag.Add_Click({Show-Diagnostics})

# ============================================================
