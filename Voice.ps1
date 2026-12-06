$script:voiceModels = [ordered]@{
    'Fish Audio' = @('https://api.fish.audio/v1/tts','s3-pro')
    'MiniMax' = @('https://api.minimax.io/v1/t2a_v2','speech-2.8-turbo')
}
$script:voicePath = Join-Path $script:root 'voice.json'
$script:voiceName = 'Fish Audio'
$script:voiceProfiles = @{}
try {
    if (Test-Path -LiteralPath $script:voicePath) {
        $voiceData = Get-Content -LiteralPath $script:voicePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($script:voiceModels.Contains([string]$voiceData.active)) { $script:voiceName = [string]$voiceData.active }
        foreach ($item in $voiceData.profiles.PSObject.Properties) { $script:voiceProfiles[$item.Name] = $item.Value }
    }
} catch { Write-Warning '无法读取语音配置。' }

function Get-VoiceRequest([string]$Name,$Profile,[string]$Text) {
    $uri = $null
    if (![uri]::TryCreate([string]$Profile.url,[UriKind]::Absolute,[ref]$uri) -or
        ($uri.Scheme -ne 'https' -and !($uri.Scheme -eq 'http' -and $uri.IsLoopback)) -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment) { throw '请填写完整 HTTPS 合成地址。本机可用 HTTP。' }
    if (!$Profile.model -or !$Profile.voice -or !$Profile.secret) { throw '请填写模型、音色 ID 和 API Key。' }
    $text = $Text.Trim()
    if ($text.Length -gt 500) { $text = $text.Substring(0,500) }
    $fish = $Name -eq 'Fish Audio'
    if ($fish) {
        $body = @{text=$text;reference_id=$Profile.voice;format='wav';sample_rate=24000}
    } else {
        $body = @{model=$Profile.model;text=$text;stream=$false;output_format='hex'
            voice_setting=@{voice_id=$Profile.voice};audio_setting=@{format='wav';sample_rate=24000;channel=1}}
    }
    return @{url=$uri.AbsoluteUri; fish=$fish; model=[string]$Profile.model
        key=[ElectricPetHost]::Unprotect([string]$Profile.secret); json=(ConvertTo-Json $body -Depth 8 -Compress)}
}

function Get-VoiceWave([bool]$Fish,[byte[]]$Bytes) {
    if ($Fish) { $wave = $Bytes }
    else {
        $response = ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($Bytes))
        if ($response.base_resp.status_code -ne 0 -or !$response.data.audio) { throw 'MiniMax 未返回音频，请检查音色和账户状态。' }
        $wave = [ElectricPetHost]::DecodeHex([string]$response.data.audio)
    }
    if ($wave.Length -lt 44 -or [Text.Encoding]::ASCII.GetString($wave,0,4) -ne 'RIFF' -or
        [Text.Encoding]::ASCII.GetString($wave,8,4) -ne 'WAVE') { throw '语音服务未返回有效的 WAV 音频。' }
    return ,$wave
}

function Stop-Voice {
    if ($script:voiceJob) {
        $script:voiceJob.cancel.Cancel()
        $script:voiceJob = $null
    }
    if ($script:voicePlayer) {
        $script:voicePlayer.Stop()
        $script:voicePlayer.Dispose()
        $script:voiceStream.Dispose()
        $script:voicePlayer = $null
        $script:voiceStream = $null
    }
}

$script:voiceJobs = @{}
function Start-Voice([string]$Name,$Profile,[string]$Text,$Status) {
    if (!$Text.Trim()) { return }
    $request = Get-VoiceRequest $Name $Profile $Text
    Stop-Voice
    if ($Status) { $Status.Text = '正在合成…' }
    $cancel = [Threading.CancellationTokenSource]::new()
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(120)
    $job = [pscustomobject]@{
        cancel=$cancel; fish=$request.fish; status=$Status
        task=[ElectricPetHost]::Speak($request.url,$request.fish,$request.model,$request.key,$request.json,$cancel.Token)
    }
    $script:voiceJob = $job
    $script:voiceJobs[$timer] = $job
    $timer.Add_Tick({
        param($sender,$eventArgs)
        $job = $script:voiceJobs[$sender]
        if (!$job.task.IsCompleted) { return }
        $sender.Stop()
        $script:voiceJobs.Remove($sender)
        $job.cancel.Dispose()
        if (![object]::ReferenceEquals($job,$script:voiceJob)) {
            if ($job.status -and !$script:voiceJob) { $job.status.Text = '已停止。' }
            return
        }
        $script:voiceJob = $null
        try {
            $bytes = Get-VoiceWave $job.fish ($job.task.GetAwaiter().GetResult())
            $script:voiceStream = [IO.MemoryStream]::new($bytes,$false)
            $script:voicePlayer = [Media.SoundPlayer]::new($script:voiceStream)
            $script:voicePlayer.Play()
            if ($job.status) { $job.status.Text = '已开始播放。' }
        } catch {
            if ($job.status) { $job.status.Text = Format-AiError $_ }
        }
    })
    $timer.Start()
}

function Invoke-AutoVoice([string]$Text,[string]$Source) {
    $profile = $script:voiceProfiles[$script:voiceName]
    if (!$profile -or !$profile.$Source) { return }
    try { Start-Voice $script:voiceName $profile $Text $null }
    catch { Write-Warning '自动朗读失败。可在语音设置中试听。' }
}

function Set-VoiceFields($Context) {
    $name = [string]$Context.picker.SelectedItem
    $profile = $script:voiceProfiles[$name]
    $defaults = $script:voiceModels[$name]
    $fields = $Context.fields
    $fields.url.Text = if ($profile.url) { [string]$profile.url } else { $defaults[0] }
    $fields.model.Text = if ($profile.model) { [string]$profile.model } else { $defaults[1] }
    $fields.voice.Text = [string]$profile.voice
    $fields.secret.Clear()
    $Context.chat.IsChecked = [bool]$profile.chat
    $Context.idle.IsChecked = [bool]$profile.idle
    $Context.status.Text = if ($profile.secret) { '留空会保留已保存的密钥。' } else { '' }
}

function Read-VoiceFields($Context) {
    $fields = $Context.fields
    $secret = $script:voiceProfiles[[string]$Context.picker.SelectedItem].secret
    if ($fields.secret.Password) { $secret = [ElectricPetHost]::Protect($fields.secret.Password.Trim()) }
    return @{url=$fields.url.Text.Trim();model=$fields.model.Text.Trim();voice=$fields.voice.Text.Trim()
        secret=$secret;chat=[bool]$Context.chat.IsChecked;idle=[bool]$Context.idle.IsChecked}
}

function Show-VoiceSettings {
    Add-Label '配置常用音色，并选择是否自动朗读聊天回复或待机发言。语音服务只收到要朗读的文字。'
    $picker = New-Object Windows.Controls.ComboBox
    $picker.Margin = '0,0,0,12'
    foreach ($name in $script:voiceModels.Keys) { $null = $picker.Items.Add($name) }
    $picker.SelectedItem = $script:voiceName
    $null = $script:body.Children.Add($picker)
    $fields = @{}
    foreach ($entry in @(@('url','合成地址'),@('model','语音模型'),@('voice','音色 ID'),@('secret','API Key'))) {
        Add-Label $entry[1]
        $control = if ($entry[0] -eq 'secret') { New-Object Windows.Controls.PasswordBox } else { New-Object Windows.Controls.TextBox }
        $control.Margin = '0,0,0,10'
        $fields[$entry[0]] = $control
        $null = $script:body.Children.Add($control)
    }
    $chat = New-Object Windows.Controls.CheckBox
    $chat.Content = '朗读聊天回复'
    $chat.Margin = '0,0,0,8'
    $null = $script:body.Children.Add($chat)
    $idle = New-Object Windows.Controls.CheckBox
    $idle.Content = '朗读待机发言'
    $idle.Margin = '0,0,0,12'
    $null = $script:body.Children.Add($idle)
    $actions = New-Object Windows.Controls.WrapPanel
    $null = $script:body.Children.Add($actions)
    $save = Add-AiButton $actions '保存并启用'
    $test = Add-AiButton $actions '试听'
    $stop = Add-AiButton $actions '停止播放'
    $status = New-Object Windows.Controls.TextBlock
    $status.TextWrapping = 'Wrap'
    $null = $script:body.Children.Add($status)
    $form = @{picker=$picker;fields=$fields;chat=$chat;idle=$idle;status=$status}
    foreach ($element in @($picker,$save,$test,$stop)) { $element.Tag = $form }
    Set-VoiceFields $form
    $picker.Add_SelectionChanged({ Set-VoiceFields $this.Tag })
    $save.Add_Click({
        $form = $this.Tag
        try {
            $name = [string]$form.picker.SelectedItem
            $profile = Read-VoiceFields $form
            $null = Get-VoiceRequest $name $profile '你好'
            $profiles = $script:voiceProfiles.Clone()
            $profiles[$name] = $profile
            Save-AiJson $script:voicePath @{ active=$name; profiles=$profiles }
            $script:voiceProfiles = $profiles
            $script:voiceName = $name
            $form.fields.secret.Clear()
            $form.status.Text = "已启用 $name"
        } catch { $form.status.Text = Format-AiError $_ }
    })
    $test.Add_Click({
        $form = $this.Tag
        try { Start-Voice ([string]$form.picker.SelectedItem) (Read-VoiceFields $form) '你好，这里是电波桌宠。' $form.status }
        catch { $form.status.Text = Format-AiError $_ }
    })
    $stop.Add_Click({ Stop-Voice; $this.Tag.status.Text = '已停止。' })
}
