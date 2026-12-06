$script:idlePath = Join-Path $script:root 'idle.json'
$script:idle = @{
    enabled = $false; minutes = 3; quiet = $false; from = '23:00'; until = '08:00'
    count = 5; lines = @('我在这儿，忙完再找我也行。','刚刚接到一小段安静的电波。','要不要把肩膀放松一下？')
}
$script:idleSeen = -1
$script:lastIdleLine = ''
$script:idleShownAt = [DateTime]::MinValue

function Get-IdleLines([string]$Text) {
    return @($Text -split '\r?\n' | ForEach-Object { $_.Trim() } |
        Where-Object { $_ } | Select-Object -Unique)
}

function Convert-IdleSettings($Draft) {
    $minutes = 0
    $count = 0
    if (![int]::TryParse([string]$Draft.minutes,[ref]$minutes) -or $minutes -lt 1 -or $minutes -gt 120) {
        throw '待机间隔须为 1–120 分钟。'
    }
    if (![int]::TryParse([string]$Draft.count,[ref]$count) -or $count -lt 1 -or $count -gt 20) {
        throw '一次生成数量须为 1–20。'
    }
    $pattern = '^(?:[01][0-9]|2[0-3]):[0-5][0-9]$'
    if ($Draft.from -notmatch $pattern -or $Draft.until -notmatch $pattern) { throw '免打扰时间请填写 HH:mm。' }
    if ($Draft.quiet -and $Draft.from -eq $Draft.until) { throw '免打扰的开始与结束时间不能相同。' }
    $lines = @(Get-IdleLines ($Draft.lines -join "`n"))
    if ($lines.Count -gt 20) { throw '最多可保存 20 条待机消息。' }
    if (@($lines | Where-Object Length -gt 100).Count) { throw '每条待机消息最多 100 个字符。' }
    if ($Draft.enabled -and !$lines.Count) { throw '请先准备至少一条待机消息。' }
    return @{
        enabled = [bool]$Draft.enabled; minutes = $minutes; count = $count
        quiet = [bool]$Draft.quiet; from = [string]$Draft.from; until = [string]$Draft.until; lines = $lines
    }
}

try {
    if (Test-Path -LiteralPath $script:idlePath) {
        $loaded = Get-Content -LiteralPath $script:idlePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:idle = Convert-IdleSettings $loaded
    }
} catch { Write-Warning '待机设置读取失败，已恢复默认设置。' }

function Test-Quiet($Settings, [TimeSpan]$Time) {
    if (!$Settings.quiet) { return $false }
    $start = [TimeSpan]::ParseExact($Settings.from,'hh\:mm',[Globalization.CultureInfo]::InvariantCulture)
    $end = [TimeSpan]::ParseExact($Settings.until,'hh\:mm',[Globalization.CultureInfo]::InvariantCulture)
    if ($start -lt $end) { return $Time -ge $start -and $Time -lt $end }
    return $Time -ge $start -or $Time -lt $end
}

function Update-Idle {
    if ($script:bubble -and $script:bubble.IsVisible -and
        ([DateTime]::UtcNow -ge $script:bubbleUntil -or !$script:pet.IsVisible)) { $script:bubble.Hide() }
    if (!$script:idle.enabled -or !$script:idle.lines.Count -or !$script:pet.IsVisible) { return }
    $seconds = [ElectricPetHost]::IdleSeconds()
    $threshold = 60 * $script:idle.minutes
    if ($seconds -lt $threshold) { $script:idleSeen = -1; return }
    if ($script:idleSeen -ge 0 -and $seconds -lt $script:idleSeen) { $script:idleSeen = -1 }
    if ($script:idleSeen -ge 0 -or $script:settingsWindow -or $script:chat -or $script:chatJob -or
        ($script:petMenu -and $script:petMenu.IsOpen) -or (Test-Quiet $script:idle ([DateTime]::Now.TimeOfDay)) -or
        [ElectricPetHost]::ForegroundCoversMonitor() -or
        ([DateTime]::UtcNow - $script:idleShownAt).TotalSeconds -lt $threshold) { return }
    $choices = @($script:idle.lines | Where-Object { $_ -ne $script:lastIdleLine })
    if (!$choices.Count) { $choices = $script:idle.lines }
    $script:lastIdleLine = Get-Random -InputObject $choices
    Show-IdleBubble $script:lastIdleLine
    Invoke-AutoVoice $script:lastIdleLine 'idle'
    $script:idleSeen = $seconds
    $script:idleShownAt = [DateTime]::UtcNow
}

function Add-IdleField($Parent,[string]$Label,[string]$Value,[int]$Width) {
    $group = New-Object Windows.Controls.StackPanel
    $group.Margin = '0,0,12,10'
    $caption = New-Object Windows.Controls.TextBlock
    $caption.Text = $Label
    $caption.Margin = '0,0,0,5'
    $inputBox = New-Object Windows.Controls.TextBox
    $inputBox.Text = $Value
    $inputBox.Width = $Width
    $inputBox.MaxLength = 5
    $null = $group.Children.Add($caption)
    $null = $group.Children.Add($inputBox)
    $null = $Parent.Children.Add($group)
    return $inputBox
}

function Show-IdleSettings {
    Add-Label '电脑闲置时，桌宠会从台词库挑一句，显示在它上方。每次连续闲置只说一次。'
    $enabled = New-Object Windows.Controls.CheckBox
    $enabled.Content = '开启待机发言'
    $enabled.IsChecked = $script:idle.enabled
    $enabled.Margin = '0,0,0,13'
    $null = $script:body.Children.Add($enabled)
    $timing = New-Object Windows.Controls.WrapPanel
    $null = $script:body.Children.Add($timing)
    $minutes = Add-IdleField $timing '闲置分钟数' $script:idle.minutes 102
    $from = Add-IdleField $timing '免打扰开始' $script:idle.from 102
    $until = Add-IdleField $timing '免打扰结束' $script:idle.until 102
    $quiet = New-Object Windows.Controls.CheckBox
    $quiet.Content = '启用免打扰时段'
    $quiet.IsChecked = $script:idle.quiet
    $quiet.Margin = '0,0,0,18'
    $null = $script:body.Children.Add($quiet)
    Add-Label '待机台词'
    Add-Label '每行一条，最多 20 条。可以直接编辑，也可以让当前 AI 生成。'
    $editor = New-Object Windows.Controls.TextBox
    $editor.Text = $script:idle.lines -join "`r`n"
    $editor.AcceptsReturn = $true
    $editor.TextWrapping = 'Wrap'
    $editor.MinHeight = 116
    $editor.MaxHeight = 170
    $editor.MaxLength = 2500
    $editor.VerticalScrollBarVisibility = 'Auto'
    $editor.Margin = '0,0,0,12'
    $null = $script:body.Children.Add($editor)
    $generation = New-Object Windows.Controls.WrapPanel
    $null = $script:body.Children.Add($generation)
    $count = Add-IdleField $generation '生成数量' $script:idle.count 102
    $generate = Add-AiButton $generation '生成并追加'
    $generate.VerticalAlignment = 'Bottom'
    $actions = New-Object Windows.Controls.WrapPanel
    $null = $script:body.Children.Add($actions)
    $save = Add-AiButton $actions '保存待机设置'
    $save.SetResourceReference([Windows.Controls.Control]::BackgroundProperty,'Accent')
    $save.SetResourceReference([Windows.Controls.Control]::ForegroundProperty,'AccentText')
    $preview = Add-AiButton $actions '预览气泡'
    $status = New-Object Windows.Controls.TextBlock
    $status.TextWrapping = 'Wrap'
    $status.Text = "已保存 $($script:idle.lines.Count) 条"
    $null = $script:body.Children.Add($status)
    $context = @{ enabled=$enabled; minutes=$minutes; quiet=$quiet; from=$from; until=$until; count=$count; editor=$editor; status=$status }
    foreach ($button in @($generate,$save,$preview)) { $button.Tag = $context }
    $save.Add_Click({
        $form = $this.Tag
        try {
            $draft = Convert-IdleSettings @{
                enabled=$form.enabled.IsChecked; minutes=$form.minutes.Text; quiet=$form.quiet.IsChecked
                from=$form.from.Text; until=$form.until.Text; count=$form.count.Text; lines=@(Get-IdleLines $form.editor.Text)
            }
            Save-AiJson $script:idlePath $draft
            $script:idle = $draft
            if (!$draft.enabled -and $script:bubble) { $script:bubble.Hide() }
            $form.status.Text = "已保存 $($draft.lines.Count) 条"
        } catch { $form.status.Text = Format-AiError $_ }
    })
    $preview.Add_Click({
        $form = $this.Tag
        $lines = @(Get-IdleLines $form.editor.Text)
        if (!$lines.Count) { $form.status.Text = '先写一句台词再预览。'; return }
        if (!$script:pet.IsVisible) { $form.status.Text = '请先显示桌宠。'; return }
        $form.status.Text = '已在桌宠上方显示预览。'
        Show-IdleBubble $lines[0]
    })
    $generate.Add_Click({
        $form = $this.Tag
        try {
            $number = 0
            if (![int]::TryParse($form.count.Text,[ref]$number) -or $number -lt 1 -or $number -gt 20) { throw '生成数量须为 1–20。' }
            $existing = @(Get-IdleLines $form.editor.Text)
            if ($existing.Count + $number -gt 20) {
                throw "库里已有 $($existing.Count) 条，请减少生成数量或先删除部分台词。"
            }
            $profile = $script:profiles[$script:activeProvider]
            if (!$profile) { throw '请先在「AI 与会话」启用一个服务商。' }
            $prompt = "写 $number 条不同的中文桌宠待机短句，每条不超过 36 字。语气自然，不猜测用户正在做什么。只返回 JSON 字符串数组。"
            if ($existing.Count) { $prompt += " 避免重复这些台词：$($existing -join ' / ')" }
            $form.status.Text = "正在生成 $number 条…"
            $this.IsEnabled = $false
            $pending = @{ form=$form; button=$this; count=$number }
            $null = Start-AiRequest $script:activeProvider $profile @(@{role='user';content=$prompt}) {
                param($reply,$pending)
                $form = $pending.form
                $pending.button.IsEnabled = $true
                $raw = $reply.Trim() -replace '^\x60{3}(?:json)?\s*','' -replace '\s*\x60{3}$',''
                try {
                    if (!$raw.StartsWith('[')) { throw '模型没有返回台词数组。' }
                    $parsed = ConvertFrom-Json -InputObject $raw
                    $current = @(Get-IdleLines $form.editor.Text)
                    $added = @($parsed | Where-Object { $_ -is [string] -and $_.Trim() -and $_.Length -le 100 -and $_ -notmatch '[\r\n]' } |
                        ForEach-Object { $_.Trim() } | Where-Object { $_ -notin $current } | Select-Object -Unique)
                    $remaining = [Math]::Max(0,[Math]::Min(20 - $current.Count,$pending.count))
                    if (!$remaining -or !$added.Count) { throw '没有可追加的新台词。请检查剩余位置，或重新生成。' }
                    $added = @($added | Select-Object -First $remaining)
                    $form.editor.Text = ($current + $added) -join "`r`n"
                    $form.status.Text = "已追加 $($added.Count) 条，确认后点击保存。"
                } catch { $form.status.Text = '生成结果无法追加，请检查容量或重试。' }
            } {
                param($message,$pending)
                $pending.button.IsEnabled = $true
                $pending.form.status.Text = $message
            } $pending
        } catch {
            $this.IsEnabled = $true
            $form.status.Text = Format-AiError $_
        }
    })
}
