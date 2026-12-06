param([switch]$SmokeTest)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, System.Windows.Forms, System.Drawing

$script:root = Join-Path $env:LOCALAPPDATA 'ElectricPet'
if ($SmokeTest) { $script:root = Join-Path $env:TEMP ('ElectricPet-test-' + [guid]::NewGuid()) }
$script:configPath = Join-Path $script:root 'settings.json'
$script:state = [ordered]@{ size = 240; min = 100; max = 600; top = $true; left = $null; y = $null; idle = ''; hover = ''; click = '' }
try {
    if (Test-Path -LiteralPath $script:configPath) {
        $previous = Get-Content -Raw -LiteralPath $script:configPath | ConvertFrom-Json
        foreach ($key in @($script:state.Keys)) {
            if ($previous.PSObject.Properties[$key]) { $script:state[$key] = $previous.$key }
        }
    }
} catch { Write-Warning '无法读取旧设置，已使用默认值。' }

function Save-Settings {
    $null = New-Item -ItemType Directory -Force -Path $script:root
    $temp = "$script:configPath.tmp"
    $script:state | ConvertTo-Json | Set-Content -LiteralPath $temp -Encoding UTF8
    if (Test-Path -LiteralPath $script:configPath) {
        [IO.File]::Replace($temp, $script:configPath, $null)
    } else { [IO.File]::Move($temp, $script:configPath) }
}

function Read-Art([string]$File) {
    $bitmap = [Windows.Media.Imaging.BitmapImage]::new()
    $bitmap.BeginInit()
    $bitmap.CacheOption = 'OnLoad'
    $bitmap.UriSource = [uri]$File
    $bitmap.EndInit()
    $bitmap.Freeze()
    return $bitmap
}

$script:pet = [Windows.Window]::new()
$script:pet.Title = '电波桌宠'
$script:pet.WindowStyle = 'None'
$script:pet.ResizeMode = 'NoResize'
$script:pet.AllowsTransparency = $true
$script:pet.Background = [Windows.Media.Brushes]::Transparent
$script:pet.ShowInTaskbar = $false
$script:pet.ShowActivated = $false
$script:pet.WindowStartupLocation = 'Manual'
$script:art = [Windows.Controls.Image]::new()
$script:art.Stretch = 'Uniform'
$script:pet.Content = $script:art
$script:example = @{}
foreach ($key in @('idle','hover','click')) {
    $script:example[$key] = Read-Art (Join-Path $PSScriptRoot "assets\$key.png")
}
$script:artCache = @{}
foreach ($key in @('idle','hover','click')) {
    if ($script:state[$key]) {
        try { $script:artCache[$key] = Read-Art (Join-Path $script:root $script:state[$key]) }
        catch { Write-Warning "无法读取 $key 立绘，已使用备用图。" }
    }
}

function Set-Art([string]$Kind) {
    $bitmap = $script:artCache[$Kind]
    if (!$bitmap) { $bitmap = $script:artCache['idle'] }
    if (!$bitmap) { $bitmap = $script:example[$Kind] }
    $script:art.Source = $bitmap
}

function Apply-Size {
    $script:state.size = [Math]::Max($script:state.min, [Math]::Min($script:state.max, $script:state.size))
    $script:pet.Width = $script:state.size
    $script:pet.Height = $script:state.size
    $script:pet.Topmost = $script:state.top
}

function Keep-Visible {
    if (!$script:pet.IsLoaded) { return }
    $point = $script:pet.PointToScreen([Windows.Point]::new($script:pet.Width / 2, $script:pet.Height / 2))
    $screen = [System.Windows.Forms.Screen]::FromPoint([Drawing.Point]::new([int]$point.X,[int]$point.Y))
    $work = $screen.WorkingArea
    $transform = [Windows.PresentationSource]::FromVisual($script:pet).CompositionTarget.TransformFromDevice
    $start = $transform.Transform([Windows.Point]::new($work.Left,$work.Top))
    $end = $transform.Transform([Windows.Point]::new($work.Right,$work.Bottom))
    $script:pet.Left = [Math]::Max($start.X,[Math]::Min($script:pet.Left,$end.X - $script:pet.Width))
    $script:pet.Top = [Math]::Max($start.Y,[Math]::Min($script:pet.Top,$end.Y - $script:pet.Height))
}

function Save-Position {
    $script:state.left = $script:pet.Left
    $script:state.y = $script:pet.Top
    Save-Settings
}

function Show-Settings {
    if ($script:settingsWindow) { $script:settingsWindow.Activate(); return }
    $script:settingsWindow = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
 Title="电波桌宠 · 设置" Width="730" Height="530" MinWidth="560" MinHeight="430"
 WindowStartupLocation="CenterScreen" Background="#F4F5F9" FontFamily="Microsoft YaHei UI">
 <Grid Margin="22">
  <Grid.ColumnDefinitions><ColumnDefinition Width="168"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <DockPanel Margin="0,0,22,0">
   <TextBlock DockPanel.Dock="Top" Text="电波桌宠" FontSize="21" FontWeight="Bold" Margin="0,0,0,18"/>
   <ListBox Name="Nav" BorderThickness="0" Background="Transparent" FontSize="14"/>
  </DockPanel>
  <Border Grid.Column="1" Background="White" CornerRadius="12" Padding="24">
   <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel Name="Body"/></ScrollViewer>
  </Border>
 </Grid>
</Window>
'@)
    $nav = $script:settingsWindow.FindName('Nav')
    $script:body = $script:settingsWindow.FindName('Body')
    foreach ($name in @('立绘与差分','桌面与互动','AI 与会话','人设与世界书','语音','主动消息与感知')) { $null = $nav.Items.Add($name) }
    $nav.Add_SelectionChanged({ Render-Settings ([string]$this.SelectedItem) })
    $script:settingsWindow.Add_Closed({ $script:settingsWindow = $null })
    $nav.SelectedIndex = 0
    $script:settingsWindow.Show()
}

function Add-Label([string]$Value,[int]$Size = 14) {
    $label = [Windows.Controls.TextBlock]::new()
    $label.Text = $Value
    $label.TextWrapping = 'Wrap'
    $label.FontSize = $Size
    $label.Margin = '0,0,0,12'
    $null = $script:body.Children.Add($label)
}

function Add-Button([string]$Title,[string]$Tag,[scriptblock]$Callback) {
    $button = [Windows.Controls.Button]::new()
    $button.Content = $Title
    $button.Tag = $Tag
    $button.Padding = '12,7'
    $button.Margin = '0,0,0,10'
    $button.HorizontalAlignment = 'Left'
    $button.Add_Click($Callback)
    $null = $script:body.Children.Add($button)
}

function Render-Settings([string]$Page) {
    $script:body.Children.Clear()
    Add-Label $Page 24
    switch ($Page) {
        '立绘与差分' {
            Add-Label '从本机选图。支持 PNG、JPEG、BMP，透明立绘推荐 PNG。'
            $names = @{idle='待机立绘';hover='悬停差分';click='点击差分'}
            foreach ($key in @('idle','hover','click')) {
                $status = if ($script:artCache[$key]) { '自定义' } else { '默认' }
                Add-Button ("导入 " + $names[$key] + " · " + $status) $key {
                    $key = [string]$this.Tag
                    $picker = [Microsoft.Win32.OpenFileDialog]::new()
                    $picker.Filter = '图片 (*.png;*.jpg;*.jpeg;*.bmp)|*.png;*.jpg;*.jpeg;*.bmp'
                    if (!$picker.ShowDialog($script:settingsWindow)) { return }
                    try {
                        $source = Get-Item -LiteralPath $picker.FileName
                        if ($source.Length -gt 20MB) { throw '请选择 20 MB 以内的图片。' }
                        $bitmap = Read-Art $source.FullName
                        if ($bitmap.PixelWidth -gt 4096 -or $bitmap.PixelHeight -gt 4096) { throw '图片长宽需在 4096 像素以内。' }
                        $file = "$key-" + [guid]::NewGuid().ToString('N') + $source.Extension
                        $null = New-Item -ItemType Directory -Force -Path $script:root
                        Copy-Item -LiteralPath $source.FullName -Destination (Join-Path $script:root $file)
                        $old = $script:state[$key]
                        $script:state[$key] = $file
                        try { Save-Settings } catch { $script:state[$key] = $old; throw }
                        $script:artCache[$key] = $bitmap
                        Set-Art idle
                        Render-Settings '立绘与差分'
                    } catch { $null = [Windows.MessageBox]::Show($_.Exception.Message,'导入失败') }
                }
            }
            Add-Button '恢复示例立绘' '' {
                foreach ($key in @('idle','hover','click')) { $script:state[$key] = '' }
                Save-Settings
                $script:artCache.Clear()
                Set-Art idle
                Render-Settings '立绘与差分'
            }
        }
        '桌面与互动' {
            Add-Label '尺寸按立绘容器的长边计算，保持图片比例。范围 64–800 DIP。'
            $script:fields = @{}
            $labels = @{min='最小尺寸';max='最大尺寸';size='当前尺寸'}
            foreach ($key in @('min','max','size')) {
                Add-Label $labels[$key]
                $field = [Windows.Controls.TextBox]::new()
                $field.Text = [string]$script:state[$key]
                $field.Width = 100
                $field.HorizontalAlignment = 'Left'
                $field.Margin = '0,0,0,8'
                $null = $script:body.Children.Add($field)
                $script:fields[$key] = $field
            }
            $script:top = [Windows.Controls.CheckBox]::new()
            $script:top.Content = '始终置顶'
            $script:top.IsChecked = $script:state.top
            $script:top.Margin = '0,4,0,12'
            $null = $script:body.Children.Add($script:top)
            Add-Button '应用设置' '' {
                $values = @{}
                foreach ($key in @('min','max','size')) {
                    $number = 0
                    if (![int]::TryParse($script:fields[$key].Text,[ref]$number) -or $number -lt 64 -or $number -gt 800) {
                        $null = [Windows.MessageBox]::Show('请输入 64–800 之间的整数。','尺寸设置')
                        return
                    }
                    $values[$key] = $number
                }
                if ($values.min -gt $values.max) {
                    $null = [Windows.MessageBox]::Show('最小尺寸不能大于最大尺寸。','尺寸设置')
                    return
                }
                foreach ($key in $values.Keys) { $script:state[$key] = $values[$key] }
                $script:state.top = [bool]$script:top.IsChecked
                Apply-Size
                if ($script:pet.IsVisible) { Keep-Visible }
                Save-Position
                $script:fields.size.Text = [string]$script:state.size
            }
        }
        'AI 与会话' { Add-Label '计划接入 OpenAI、自定义 OpenAI 兼容、DeepSeek、硅基流动、Claude 和 Gemini。模型连接与连续聊天将在 M1 实现。' }
        '人设与世界书' { Add-Label '角色人设、预设、世界书与上下文预览将在 M1 实现。' }
        '语音' { Add-Label 'Fish Audio 和 MiniMax 朗读、音色切换与试听将在 M2 实现。' }
        '主动消息与感知' { Add-Label '主动消息将在 M2 实现。屏幕观察将在 M3 实现，默认关闭。' }
    }
}

Set-Art idle
Apply-Size
$work = [Windows.SystemParameters]::WorkArea
$script:pet.Left = if ($null -eq $script:state.left) { $work.Right - $script:pet.Width - 24 } else { $script:state.left }
$script:pet.Top = if ($null -eq $script:state.y) { $work.Bottom - $script:pet.Height - 24 } else { $script:state.y }
$script:pet.Add_Loaded({ Keep-Visible })
$script:reaction = [Windows.Threading.DispatcherTimer]::new()
$script:reaction.Interval = [TimeSpan]::FromMilliseconds(750)
$script:reaction.Add_Tick({
    $script:reaction.Stop()
    if ($script:art.IsMouseOver) { Set-Art hover } else { Set-Art idle }
})
$script:art.Add_MouseEnter({ if (!$script:reaction.IsEnabled) { Set-Art hover } })
$script:art.Add_MouseLeave({ if (!$script:reaction.IsEnabled) { Set-Art idle } })
$script:art.Add_MouseLeftButtonDown({
    $script:press = [Windows.Forms.Cursor]::Position
    $null = $script:art.CaptureMouse()
})
$script:art.Add_MouseMove({
    if (!$script:press -or $_.LeftButton -ne 'Pressed') { return }
    $cursor = [Windows.Forms.Cursor]::Position
    if ([Math]::Abs($cursor.X - $script:press.X) -lt 5 -and [Math]::Abs($cursor.Y - $script:press.Y) -lt 5) { return }
    $script:press = $null
    $script:art.ReleaseMouseCapture()
    $script:pet.DragMove()
    Keep-Visible
    Save-Position
})
$script:art.Add_MouseLeftButtonUp({
    if (!$script:press) { return }
    $script:press = $null
    $script:art.ReleaseMouseCapture()
    $script:reaction.Stop()
    Set-Art click
    $script:reaction.Start()
})
$script:art.Add_MouseRightButtonUp({ Show-Settings })
$script:displayTimer = [Windows.Threading.DispatcherTimer]::new()
$script:displayTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:displayKey = ''
$script:displayTimer.Add_Tick({
    $layout = [Windows.Forms.Screen]::AllScreens | ForEach-Object { $_.WorkingArea.ToString() }
    $key = $layout -join '|'
    if ($key -ne $script:displayKey -and !$script:press -and $script:pet.IsVisible) {
        $script:displayKey = $key
        Keep-Visible
    }
})
$script:app = [Windows.Application]::new()
$script:app.ShutdownMode = 'OnExplicitShutdown'
if ($SmokeTest) {
    $script:pet.Show()
    Show-Settings
    $script:state.min = 120
    $script:state.max = 300
    $script:state.size = 400
    Apply-Size
    if ($script:pet.Width -ne 300 -or !$script:settingsWindow.IsVisible) { throw 'Smoke test failed' }
    Save-Settings
    if ((Get-Content -Raw $script:configPath | ConvertFrom-Json).size -ne 300) { throw 'Persistence failed' }
    Remove-Item -LiteralPath $script:configPath
    $script:settingsWindow.Close()
    $script:app.Shutdown()
    Write-Output 'M0 smoke test passed'
    return
}
$script:tray = [Windows.Forms.NotifyIcon]::new()
$script:tray.Icon = [Drawing.SystemIcons]::Application
$script:tray.Text = '电波桌宠'
$script:tray.ContextMenuStrip = [Windows.Forms.ContextMenuStrip]::new()
$null = $script:tray.ContextMenuStrip.Items.Add('设置', $null, [EventHandler]{ Show-Settings })
$null = $script:tray.ContextMenuStrip.Items.Add('显示 / 隐藏', $null, [EventHandler]{
    if ($script:pet.IsVisible) { $script:pet.Hide() } else { $script:pet.Show(); Keep-Visible }
})
$null = $script:tray.ContextMenuStrip.Items.Add('退出', $null, [EventHandler]{ $script:app.Shutdown() })
$script:tray.Add_DoubleClick({ Show-Settings })
$script:tray.Visible = $true
try {
    $script:pet.Show()
    $script:displayTimer.Start()
    $null = $script:app.Run()
} finally {
    $script:displayTimer.Stop()
    $script:tray.Dispose()
}
