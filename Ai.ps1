$script:providers = [ordered]@{
    'OpenAI' = @('openai','https://api.openai.com/v1')
    'OpenAI 兼容' = @('openai','')
    'DeepSeek' = @('openai','https://api.deepseek.com')
    '硅基流动' = @('openai','https://api.siliconflow.cn/v1')
    'Claude' = @('claude','https://api.anthropic.com/v1')
    'Gemini' = @('gemini','https://generativelanguage.googleapis.com/v1beta')
}
$script:activeProvider = 'OpenAI'
$script:profiles = @{}
$script:history = @()
$script:aiPath = Join-Path $script:root 'ai.json'
$script:historyPath = Join-Path $script:root 'conversation.json'
try {
    if (Test-Path -LiteralPath $script:aiPath) {
        $saved = Get-Content -LiteralPath $script:aiPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($saved.active -and $script:providers.Contains([string]$saved.active)) { $script:activeProvider = [string]$saved.active }
        foreach ($property in $saved.profiles.PSObject.Properties) { $script:profiles[$property.Name] = $property.Value }
    }
    if (Test-Path -LiteralPath $script:historyPath) {
        $loadedHistory = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $script:historyPath -Raw -Encoding UTF8)
        $script:history = @($loadedHistory | Where-Object { $_.role -in @('user','assistant') -and $_.content })
    }
} catch { Write-Warning '部分 AI 本地数据无法读取。' }

function Save-AiJson([string]$Path, $Value) {
    $null = New-Item -ItemType Directory -Force -Path $script:root
    $temp = "$Path.tmp"
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Value -Depth 10), [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
    else { [IO.File]::Move($temp, $Path) }
}

function Get-Request([string]$Provider, $Profile, [object[]]$Messages) {
    $definition = $script:providers[$Provider]
    if (!$definition) { throw '请选择服务商。' }
    $protocol = $definition[0]
    $base = ([string]$Profile.url).Trim().TrimEnd('/')
    $model = ([string]$Profile.model).Trim()
    $uri = $null
    if (![uri]::TryCreate($base, [UriKind]::Absolute, [ref]$uri) -or
        ($uri.Scheme -ne 'https' -and !($uri.Scheme -eq 'http' -and $uri.IsLoopback)) -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        throw '请输入 HTTPS API 地址。本机服务可用 HTTP。'
    }
    if (!$model -or $model.Length -gt 250) { throw '请填写模型 ID（最多 250 个字符）。' }
    $key = [ElectricPetHost]::Unprotect([string]$Profile.secret)
    if (!$key -and $Provider -ne 'OpenAI 兼容') { throw '请填写 API Key。' }
    $system = ([string]$Profile.instruction).Trim()
    switch ($protocol) {
        'claude' {
            $endpoint = if ($uri.AbsolutePath.EndsWith('/messages')) { $base } else { "$base/messages" }
            $body = @{ model = $model; max_tokens = 1024; messages = $Messages }
            if ($system) { $body.system = $system }
        }
        'gemini' {
            $model = $model -replace '^models/',''
            if (!$model) { throw '请填写 Gemini 模型 ID。' }
            $endpoint = "$base/models/$([uri]::EscapeDataString($model)):generateContent"
            $body = @{ contents = @(
                foreach ($message in $Messages) {
                    $role = if ($message.role -eq 'assistant') { 'model' } else { 'user' }
                    @{ role = $role; parts = @(@{ text = $message.content }) }
                }
            ) }
            if ($system) { $body.systemInstruction = @{ parts = @(@{ text = $system }) } }
        }
        default {
            $endpoint = if ($uri.AbsolutePath.EndsWith('/chat/completions')) { $base } else { "$base/chat/completions" }
            $context = $Messages
            if ($system) { $context = @(@{ role = 'system'; content = $system }) + $Messages }
            $body = @{ model = $model; messages = $context; stream = $false }
        }
    }
    return @{ endpoint = $endpoint; protocol = $protocol; key = $key; json = (ConvertTo-Json $body -Depth 14 -Compress) }
}

function Get-Reply([string]$Protocol, [string]$Json) {
    $reply = ConvertFrom-Json -InputObject $Json
    $answer = switch ($Protocol) {
        'claude' { ($reply.content | Where-Object type -eq 'text' | ForEach-Object text) -join "`n" }
        'gemini' { ($reply.candidates[0].content.parts | Where-Object { !$_.thought } | ForEach-Object text) -join "`n" }
        default { $reply.choices[0].message.content }
    }
    if ($answer -isnot [string] -or !($answer.Trim())) { throw '模型未返回可显示的文字。请检查模型是否支持文本聊天。' }
    return $answer.Trim()
}

function Format-AiError($Failure) {
    $errorInner = $Failure.Exception
    while ($errorInner.InnerException) { $errorInner = $errorInner.InnerException }
    $message = $errorInner.Message
    switch -Regex ($message) {
        '^HTTP (401|403)$' { return "$message · 请检查密钥和模型权限。" }
        '^HTTP 404$' { return "$message · 请检查 API 地址和模型 ID。" }
        '^HTTP 429$' { return "$message · 请求频率过高或额度不足。" }
        '^HTTP [0-9]+$' { return "$message · 服务商拒绝了请求，请检查配置。" }
        '取消|cancel|timeout|超时' { return '请求已取消或超时，请重试。' }
        '^[\u4e00-\u9fff]' { return $message }
        default { return '连接失败。请检查 API 地址、网络和模型设置。' }
    }
}

$script:aiJobs = @{}
function Start-AiRequest([string]$Provider, $Profile, [object[]]$Messages, [scriptblock]$OnSuccess, [scriptblock]$OnFailure, $Context) {
    $request = Get-Request $Provider $Profile $Messages
    $cancel = [Threading.CancellationTokenSource]::new()
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $job = [pscustomobject]@{
        cancel = $cancel; timer = $timer; protocol = $request.protocol
        task = [ElectricPetHost]::Post($request.endpoint,$request.protocol,$request.key,$request.json,$cancel.Token)
        success = $OnSuccess; failure = $OnFailure; context = $Context
    }
    $script:aiJobs[$timer] = $job
    $timer.Add_Tick({
        param($sender, $eventArgs)
        $job = $script:aiJobs[$sender]
        if (!$job.task.IsCompleted) { return }
        $job.timer.Stop()
        $script:aiJobs.Remove($sender)
        $job.cancel.Dispose()
        try {
            $answer = Get-Reply $job.protocol ($job.task.GetAwaiter().GetResult())
            & $job.success $answer $job.context
        } catch { & $job.failure (Format-AiError $_) $job.context }
    })
    $timer.Start()
    return $job
}

function Show-AiSettings {
    Add-Label '填写服务商的模型 ID 和 API Key。连接测试会发送一条简短请求。聊天会把近期对话发给当前启用的服务商。'
    $picker = New-Object Windows.Controls.ComboBox
    $picker.Margin = '0,0,0,14'
    foreach ($provider in $script:providers.Keys) { $null = $picker.Items.Add($provider) }
    $picker.SelectedItem = $script:activeProvider
    $null = $script:body.Children.Add($picker)
    $fields = @{}
    foreach ($entry in @(@('url','API 基础地址'),@('model','模型 ID'),@('secret','API Key'),@('instruction','系统提示词（可选）'))) {
        Add-Label $entry[1]
        $field = if ($entry[0] -eq 'secret') { New-Object Windows.Controls.PasswordBox } else { New-Object Windows.Controls.TextBox }
        $field.Margin = '0,0,0,12'
        $field.Padding = '8,5'
        if ($entry[0] -eq 'instruction') { $field.AcceptsReturn = $true; $field.TextWrapping = 'Wrap'; $field.MinHeight = 58 }
        $fields[$entry[0]] = $field
        $null = $script:body.Children.Add($field)
    }
    $status = New-Object Windows.Controls.TextBlock
    $status.TextWrapping = 'Wrap'
    $context = @{ picker = $picker; fields = $fields; status = $status }
    Set-ProfileFields $context
    $picker.Tag = $context
    $picker.Add_SelectionChanged({ Set-ProfileFields $this.Tag })
    $actions = New-Object Windows.Controls.WrapPanel
    $null = $script:body.Children.Add($actions)
    $save = Add-AiButton $actions '保存并启用'
    $test = Add-AiButton $actions '测试连接'
    $clear = Add-AiButton $actions '清除密钥'
    $open = Add-AiButton $actions '打开聊天'
    foreach ($button in @($save,$test,$clear)) { $button.Tag = $context }
    $null = $script:body.Children.Add($status)
    $save.Add_Click({
        $context = $this.Tag
        try {
            $name = [string]$context.picker.SelectedItem
            $profile = Read-ProfileFields $context
            $null = Get-Request $name $profile @(@{role='user';content='你好'})
            $updated = $script:profiles.Clone()
            $updated[$name] = $profile
            Save-AiJson $script:aiPath @{active=$name;profiles=$updated}
            $script:profiles = $updated
            $script:activeProvider = $name
            $context.fields.secret.Clear()
            $context.status.Text = "已启用 $name"
            Update-ChatHeader
        } catch { $context.status.Text = Format-AiError $_ }
    })
    $test.Add_Click({
        $context = $this.Tag
        try {
            $name = [string]$context.picker.SelectedItem
            $context.status.Text = "正在测试 $name…"
            $this.IsEnabled = $false
            $testContext = @{ button = $this; status = $context.status; name = $name }
            $success = {
                param($reply, $testContext)
                $testContext.button.IsEnabled = $true
                $testContext.status.Text = "$($testContext.name) 连接成功，已收到模型回复。"
            }
            $failed = {
                param($message, $testContext)
                $testContext.button.IsEnabled = $true
                $testContext.status.Text = "$($testContext.name) · $message"
            }
            $null = Start-AiRequest $name (Read-ProfileFields $context) @(@{role='user';content='请只回复 OK。'}) $success $failed $testContext
        } catch { $this.IsEnabled = $true; $context.status.Text = Format-AiError $_ }
    })
    $clear.Add_Click({
        $context = $this.Tag
        try {
            $name = [string]$context.picker.SelectedItem
            $previous = $script:profiles[$name]
            if ($previous) {
                $updated = $script:profiles.Clone()
                $updated[$name] = @{url=$previous.url;model=$previous.model;instruction=$previous.instruction;secret=''}
                Save-AiJson $script:aiPath @{active=$script:activeProvider;profiles=$updated}
                $script:profiles = $updated
            }
            $context.fields.secret.Clear()
            $context.status.Text = '已清除该服务商的密钥。'
        } catch { $context.status.Text = Format-AiError $_ }
    })
    $open.Add_Click({ Show-Chat })
}

function Add-AiButton($Parent, [string]$Label) {
    $button = New-Object Windows.Controls.Button
    $button.Content = $Label
    $button.Padding = '13,7'
    $button.Margin = '0,0,8,9'
    $null = $Parent.Children.Add($button)
    return $button
}

function Set-ProfileFields($Context) {
    $name = [string]$Context.picker.SelectedItem
    $profile = $script:profiles[$name]
    $Context.fields.url.Text = if ($profile) { [string]$profile.url } else { $script:providers[$name][1] }
    $Context.fields.model.Text = [string]$profile.model
    $Context.fields.instruction.Text = [string]$profile.instruction
    $Context.fields.secret.Clear()
    $Context.status.Text = if ($profile.secret) { '已保存密钥。留空会保留现有密钥。' } else { '' }
}

function Read-ProfileFields($Context) {
    $name = [string]$Context.picker.SelectedItem
    $fields = $Context.fields
    $secret = $script:profiles[$name].secret
    if ($fields.secret.Password) { $secret = [ElectricPetHost]::Protect($fields.secret.Password.Trim()) }
    return @{ url = $fields.url.Text.Trim(); model = $fields.model.Text.Trim(); instruction = $fields.instruction.Text; secret = $secret }
}

function Update-ChatHeader {
    if (!$script:chat) { return }
    $profile = $script:profiles[$script:activeProvider]
    $script:chat.FindName('ModelLine').Text = if ($profile.model) {
        "$script:activeProvider  /  $($profile.model)"
    } else { '请先在设置中启用一个 AI 服务商' }
}

function Render-Chat {
    $list = $script:chat.FindName('Transcript')
    $list.Children.Clear()
    if (!$script:history.Count) {
        $empty = New-Object Windows.Controls.TextBlock
        $empty.Text = '说声你好，开始你和桌宠的对话。'
        $empty.Margin = '0,16'
        $null = $list.Children.Add($empty)
    }
    foreach ($message in $script:history) {
        $isUser = $message.role -eq 'user'
        $card = New-Object Windows.Controls.Border
        $card.CornerRadius = '12'
        $card.Padding = '15,11'
        $card.Margin = '0,0,4,12'
        $card.MaxWidth = 475
        $card.HorizontalAlignment = if ($isUser) { 'Right' } else { 'Left' }
        $resource = if ($isUser) { 'Surface' } else { 'Panel' }
        $card.SetResourceReference([Windows.Controls.Border]::BackgroundProperty,$resource)
        $card.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty,'Border')
        $card.BorderThickness = '1'
        $stack = New-Object Windows.Controls.StackPanel
        $label = New-Object Windows.Controls.TextBlock
        $label.Text = if ($isUser) { '你' } else { '桌宠' }
        $label.FontWeight = 'SemiBold'
        $label.Margin = '0,0,0,6'
        $textBox = New-Object Windows.Controls.TextBox
        $textBox.Text = $message.content
        $textBox.IsReadOnly = $true
        $textBox.TextWrapping = 'Wrap'
        $textBox.BorderThickness = '0'
        $textBox.Background = [Windows.Media.Brushes]::Transparent
        $textBox.SetResourceReference([Windows.Controls.Control]::ForegroundProperty,'Text')
        $null = $stack.Children.Add($label)
        $null = $stack.Children.Add($textBox)
        $card.Child = $stack
        $null = $list.Children.Add($card)
    }
    $scroll = $script:chat.FindName('ChatScroll')
    $scroll.UpdateLayout()
    $scroll.ScrollToEnd()
}

function Update-ChatControls([string]$Status) {
    if (!$script:chat) { return }
    $script:chat.FindName('ChatStatus').Text = $Status
    $busy = $null -ne $script:chatJob
    $script:chat.FindName('SendButton').Content = if ($busy) { '停止' } else { '发送' }
    $script:chat.FindName('NewButton').IsEnabled = !$busy
    $script:chat.FindName('RetryButton').IsEnabled = !$busy -and $script:history.Count -gt 0 -and $script:history[-1].role -eq 'user'
}

function Get-RecentMessages([object[]]$History) {
    $excerpt = @($History | Select-Object -Last 25)
    while ($excerpt.Count -gt 1) {
        $size = ($excerpt | ForEach-Object { $_.content.Length } | Measure-Object -Sum).Sum
        if ($excerpt[0].role -eq 'user' -and $size -le 28000) { break }
        $excerpt = @($excerpt | Select-Object -Skip 1)
    }
    return $excerpt
}

function Send-Chat([switch]$Retry) {
    if ($script:chatJob) {
        $script:chatJob.cancel.Cancel()
        Update-ChatControls '正在停止…'
        return
    }
    $entry = $script:chat.FindName('ChatInput')
    $text = $entry.Text.Trim()
    if (!$Retry -and !$text) { return }
    if ($Retry -and (!$script:history.Count -or $script:history[-1].role -ne 'user')) { return }
    try {
        $provider = $script:activeProvider
        $profile = $script:profiles[$provider]
        if (!$profile) { throw '请先在「AI 与会话」保存并启用服务商。' }
        $history = $script:history
        if (!$Retry) {
            if ($history.Count -and $history[-1].role -eq 'user') {
                $history = @($history | Select-Object -First ($history.Count - 1))
            }
            $history = $history + @(@{role='user';content=$text})
        }
        $messages = @(Get-RecentMessages $history)
        $null = Get-Request $provider $profile $messages
        if (!$Retry) {
            Save-AiJson $script:historyPath $history
            $script:history = $history
            $entry.Clear()
            Render-Chat
        }
        $script:chatJob = Start-AiRequest $provider $profile $messages {
            param($reply)
            $script:chatJob = $null
            $history = $script:history + @(@{role='assistant';content=$reply})
            Save-AiJson $script:historyPath $history
            $script:history = $history
            if ($script:chat) { Render-Chat }
            Update-ChatControls ''
            Invoke-AutoVoice $reply 'chat'
        } {
            param($message)
            $script:chatJob = $null
            Update-ChatControls $message
        } $null
        Update-ChatControls '桌宠正在回复…'
    } catch { Update-ChatControls (Format-AiError $_) }
}

function Show-Chat {
    if ($script:chat) { $null = $script:chat.Activate(); return }
    $script:chat = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
 Title="电波桌宠 · 对话" Width="640" Height="710" MinWidth="460" MinHeight="460" WindowStyle="None"
 FontFamily="Microsoft YaHei UI" FontSize="14" WindowStartupLocation="CenterScreen"
 Background="{DynamicResource Window}" Foreground="{DynamicResource Text}">
 <Border Background="{DynamicResource Window}" BorderBrush="{DynamicResource Border}" BorderThickness="1" Padding="18,0,18,18">
 <DockPanel>
  <DockPanel DockPanel.Dock="Top" Height="53" LastChildFill="False">
   <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center">
    <Image Name="WindowMark" Width="28" Height="28" Margin="2,0,8,0"/>
    <TextBlock Text="电波桌宠" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center"/>
   </StackPanel>
   <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
    <Button Name="MinimizeWindow" AutomationProperties.Name="最小化" Content="—" Background="Transparent" BorderThickness="0"/>
    <Button Name="CloseWindow" AutomationProperties.Name="关闭" Content="×" Background="Transparent" BorderThickness="0" FontSize="17"/>
   </StackPanel>
  </DockPanel>
  <Border DockPanel.Dock="Top" Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Border}"
   BorderThickness="1" CornerRadius="14" Padding="17,13" Margin="0,0,0,14">
   <DockPanel>
    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
     <Button Name="NewButton" Content="新对话"/>
     <Button Name="SettingsButton" Content="AI 设置"/>
    </StackPanel>
    <StackPanel>
     <TextBlock Text="和桌宠聊天" FontSize="23" FontWeight="SemiBold"/>
     <TextBlock Name="ModelLine" Margin="0,5,0,0" TextTrimming="CharacterEllipsis"/>
    </StackPanel>
   </DockPanel>
  </Border>
  <Border DockPanel.Dock="Bottom" Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Border}"
   BorderThickness="1" CornerRadius="14" Padding="14" Margin="0,14,0,0">
   <StackPanel>
    <TextBox Name="ChatInput" MinHeight="64" MaxHeight="146" MaxLength="8000" Padding="10,8"
     AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
     AutomationProperties.Name="输入消息" BorderThickness="1"
     Background="{DynamicResource Surface}" Foreground="{DynamicResource Text}"
     BorderBrush="{DynamicResource Border}" CaretBrush="{DynamicResource Text}"/>
    <DockPanel Margin="0,10,0,0">
     <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
      <Button Name="RetryButton" Content="重试"/>
      <Button Name="SendButton" Content="发送" Background="{DynamicResource Accent}"
       Foreground="{DynamicResource AccentText}"/>
     </StackPanel>
     <TextBlock Name="ChatStatus" VerticalAlignment="Center" TextWrapping="Wrap"/>
    </DockPanel>
   </StackPanel>
  </Border>
  <ScrollViewer Name="ChatScroll" VerticalScrollBarVisibility="Auto"><StackPanel Name="Transcript"/></ScrollViewer>
 </DockPanel>
 </Border>
</Window>
'@)
    $script:chat.Resources.MergedDictionaries.Add((New-WidgetStyles))
    Set-WindowChrome $script:chat
    $script:chat.Icon = $script:appIcon
    $script:chat.FindName('SendButton').Add_Click({ Send-Chat })
    $script:chat.FindName('RetryButton').Add_Click({ Send-Chat -Retry })
    $script:chat.FindName('ChatInput').Add_PreviewKeyDown({
        if ($_.Key -eq 'Enter' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') {
            $_.Handled = $true
            if (!$script:chatJob) { Send-Chat }
        }
    })
    $script:chat.FindName('SettingsButton').Add_Click({
        Show-Settings
        $script:settingsWindow.FindName('Nav').SelectedItem = 'AI 与会话'
    })
    $script:chat.FindName('NewButton').Add_Click({
        if (!$script:history.Count) { return }
        $response = [Windows.MessageBox]::Show($script:chat,'清除本地聊天记录并开始新对话？','新对话','YesNo','Question')
        if ($response -ne 'Yes') { return }
        try {
            Save-AiJson $script:historyPath @()
            $script:history = @()
            Render-Chat
            Update-ChatControls ''
        } catch { Update-ChatControls '无法清除本地记录。' }
    })
    $script:chat.Add_Closed({
        $script:chat = $null
        $script:themedChat = $null
        if ($script:chatJob) { $script:chatJob.cancel.Cancel() }
    })
    Update-Theme
    Update-ChatHeader
    Render-Chat
    Update-ChatControls 'Ctrl + Enter 发送'
    $script:chat.Show()
    $null = $script:chat.FindName('ChatInput').Focus()
}

function Wait-AiTest([scriptblock]$Condition) {
    $timeout = [DateTime]::UtcNow.AddSeconds(8)
    while (!(& $Condition)) {
        if ([DateTime]::UtcNow -ge $timeout) {
            throw "Async test timed out. $($script:chat.FindName('ChatStatus').Text)"
        }
        $null = $script:chat.Dispatcher.Invoke([Action]{}, [Windows.Threading.DispatcherPriority]::Background)
        Start-Sleep -Milliseconds 25
    }
}

function Invoke-AiIntegrationTest {
    $mock = $env:ELECTRIC_PET_TEST_ENDPOINT
    if (!$mock) { throw 'ELECTRIC_PET_TEST_ENDPOINT is required' }
    foreach ($name in $script:providers.Keys) {
        $profile = @{
            url = "$mock/$($script:providers[$name][0])"
            model = 'fixture'; instruction = 'Stay in character.'
            secret = [ElectricPetHost]::Protect('test-key')
        }
        $script:profiles[$name] = $profile
        $req = Get-Request $name $profile @(@{role='user';content='ping'})
        $raw = [ElectricPetHost]::Post($req.endpoint,$req.protocol,$req.key,$req.json,[Threading.CancellationToken]::None).GetAwaiter().GetResult()
        if ((Get-Reply $req.protocol $raw) -ne 'pong') { throw "Adapter failed: $name" }
    }

    $script:settingsWindow.FindName('Nav').SelectedItem = 'AI 与会话'
    $providerPicker = @($script:body.Children | Where-Object { $_ -is [Windows.Controls.ComboBox] })[0]
    $providerPicker.SelectedItem = 'OpenAI 兼容'
    $actions = @($script:body.Children | Where-Object { $_ -is [Windows.Controls.WrapPanel] })[0]
    $actions.Children[0].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if ($script:activeProvider -ne 'OpenAI 兼容') { throw 'Saving selected provider failed' }
    $actions.Children[1].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Wait-AiTest { $actions.Children[1].IsEnabled }
    if ($providerPicker.Tag.status.Text -notmatch '连接成功') { throw "Connection test failed: $($providerPicker.Tag.status.Text)" }

    $script:chat.FindName('ChatInput').Text = '第一轮'
    $script:chat.FindName('SendButton').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Wait-AiTest { $null -eq $script:chatJob }
    if ($script:history.Count -ne 2 -or $script:history[1].content -ne '第一轮回复') { throw 'First turn failed' }
    $script:chat.FindName('ChatInput').Text = '第二轮'
    $script:chat.FindName('SendButton').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Wait-AiTest { $null -eq $script:chatJob }
    if ($script:history.Count -ne 4 -or $script:history[3].content -ne '记得第一轮') { throw 'The second request omitted context' }
    $disk = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $script:historyPath -Raw -Encoding UTF8)
    if ($disk.Count -ne 4 -or $disk[-1].content -ne '记得第一轮') { throw 'Chat history did not persist' }

    $script:chat.FindName('ChatInput').Text = '重试检查'
    Send-Chat
    Wait-AiTest { $null -eq $script:chatJob }
    if ($script:history.Count -ne 5 -or !$script:chat.FindName('RetryButton').IsEnabled) { throw 'Failed message was not retained' }
    Send-Chat -Retry
    Wait-AiTest { $null -eq $script:chatJob }
    if ($script:history.Count -ne 6 -or $script:history[5].content -ne '重试成功') { throw 'Retry did not preserve a single user turn' }

    $script:settingsWindow.FindName('Nav').SelectedItem = '待机发言'
    $idleActions = @($script:body.Children | Where-Object { $_ -is [Windows.Controls.WrapPanel] })
    $generate = $idleActions[1].Children[1]
    $form = $generate.Tag
    $form.editor.Text = '已有台词'
    $form.count.Text = '2'
    $generate.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Wait-AiTest { $generate.IsEnabled }
    if ($form.editor.Text -notmatch '电波到了' -or $form.editor.Text -notmatch '桌边见') { throw 'Idle generation failed' }
    $idleActions[2].Children[0].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    $saved = Get-Content -Raw -LiteralPath $script:idlePath -Encoding UTF8 | ConvertFrom-Json
    if ($saved.lines.Count -ne 3 -or $saved.count -ne 2) { throw 'Idle messages did not persist' }

    foreach ($name in $script:voiceModels.Keys) {
        $route = if ($name -eq 'Fish Audio') { 'fish' } else { 'minimax' }
        $profile = @{url="$mock/$route";model='voice-model';voice='voice-id';secret=[ElectricPetHost]::Protect('test-key')}
        $request = Get-VoiceRequest $name $profile '测试语音'
        $bytes = [ElectricPetHost]::Speak($request.url,$request.fish,$request.model,$request.key,$request.json,[Threading.CancellationToken]::None).GetAwaiter().GetResult()
        if ((Get-VoiceWave $request.fish $bytes).Length -le 44) { throw "$name voice failed" }
    }
}
