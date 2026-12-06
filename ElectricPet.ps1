param([string]$AiModule, [string]$DesktopModule, [string]$CompanionModule, [string]$VoiceModule, [switch]$SmokeTest, [switch]$IntegrationTest)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, System.Windows.Forms, System.Drawing
if (!$AiModule) { throw '请启动 dist/ElectricPet.exe，或使用 Build.ps1 从源码构建。' }

$script:root = Join-Path $env:LOCALAPPDATA 'ElectricPet'
if ($SmokeTest) { $script:root = Join-Path $env:TEMP ('ElectricPet-test-' + [guid]::NewGuid()) }
$script:configPath = Join-Path $script:root 'settings.json'
$script:state = [ordered]@{ size = 240; min = 100; max = 600; top = $true; left = $null; y = $null; idle = ''; hover = ''; click = ''; scheme = '黑白'; mode = '跟随系统'; accent = '' }
try {
    if (Test-Path -LiteralPath $script:configPath) {
        $previous = Get-Content -Raw -LiteralPath $script:configPath | ConvertFrom-Json
        foreach ($key in @($script:state.Keys)) {
            if ($previous.PSObject.Properties[$key]) { $script:state[$key] = $previous.$key }
        }
    }
} catch { Write-Warning '无法读取旧设置，已使用默认值。' }

. ([scriptblock]::Create($AiModule))
. ([scriptblock]::Create($DesktopModule))
. ([scriptblock]::Create($CompanionModule))
. ([scriptblock]::Create($VoiceModule))

function Save-Settings {
    $null = New-Item -ItemType Directory -Force -Path $script:root
    $temp = "$script:configPath.tmp"
    $script:state | ConvertTo-Json | Set-Content -LiteralPath $temp -Encoding UTF8
    if (Test-Path -LiteralPath $script:configPath) {
        [IO.File]::Replace($temp, $script:configPath, [NullString]::Value)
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
    $stream = [ElectricPetHost]::Asset("$key.png")
    try {
        $bitmap = [Windows.Media.Imaging.BitmapFrame]::Create($stream,'PreservePixelFormat','OnLoad')
        $bitmap.Freeze()
        $script:example[$key] = $bitmap
    } finally { $stream.Dispose() }
}
$iconStream = [ElectricPetHost]::Asset('pet.ico')
try {
    $decoder = [Windows.Media.Imaging.IconBitmapDecoder]::new($iconStream,'PreservePixelFormat','OnLoad')
    $script:appIcon = $decoder.Frames | Sort-Object PixelWidth -Descending | Select-Object -First 1
    $script:pet.Icon = $script:appIcon
} finally { $iconStream.Dispose() }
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

# Colors: window, sidebar, panel, text, surface, border, accent.
$script:themes = [ordered]@{
    '黑白' = @{
        light = '#F1F1F1','#E7E7E7','#FFFFFF','#171717','#F6F6F6','#C6C6C6','#262626'
        dark  = '#141414','#1B1B1B','#222222','#F4F4F4','#2D2D2D','#666666','#F4F4F4'
    }
    '雾紫电台' = @{
        light = '#F3EFF8','#EAE2F3','#FFFBFF','#2F2141','#F1E8FA','#B7A6C8','#654591'
        dark  = '#171629','#201D30','#252239','#F7F1FD','#302943','#726184','#C9AFFF'
    }
    '奶油手账' = @{
        light = '#F4E8D7','#EDE0CE','#FFFDF7','#382B3B','#FFF8EC','#BCA292','#854966'
        dark  = '#231B20','#302329','#392A30','#FFF0E3','#49363E','#8B6878','#F3B6CC'
    }
    '复古终端' = @{
        light = '#E4F1E9','#D8EBE0','#F6FFF9','#132F27','#EDF8F0','#7B9F90','#17624C'
        dark  = '#0A1918','#0C1719','#102220','#DFF7EB','#142C29','#537C70','#7FE4B5'
    }
}

function Get-ThemeVariant {
    switch ($script:state.mode) {
        '日间' { return 'light' }
        '夜间' { return 'dark' }
    }
    $personalize = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction SilentlyContinue
    if ($null -ne $personalize -and $personalize.AppsUseLightTheme -eq 0) { return 'dark' }
    return 'light'
}

function Update-Theme {
    if (!$script:settingsWindow -and !$script:chat -and !$script:bubble -and !$script:menuPanel) { return }
    $variant = Get-ThemeVariant
    $name = $script:state.scheme
    if (!$script:themes.Contains($name)) { $name = '黑白' }
    $accent = $script:state.accent
    $key = "$name/$variant/$accent"
    if ($script:appliedTheme -eq $key -and $script:settingsWindow -eq $script:themedSettings -and $script:chat -eq $script:themedChat) { return }
    $script:themedSettings = $script:settingsWindow
    $script:themedChat = $script:chat
    $script:appliedTheme = $key
    $colors = $script:themes[$name][$variant]
    $roles = 'Window','Sidebar','Panel','Text','Surface','Border','Accent'
    $resources = [Windows.ResourceDictionary]::new()
    for ($index = 0; $index -lt $roles.Count; $index++) {
        $color = [Windows.Media.ColorConverter]::ConvertFromString($colors[$index])
        $resources[$roles[$index]] = [Windows.Media.SolidColorBrush]::new($color)
    }
    if ($accent -match '^#[0-9a-fA-F]{6}$') {
        $resources['Accent'] = [Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString($accent))
    }
    $channels = foreach ($channel in @($resources['Accent'].Color.R, $resources['Accent'].Color.G, $resources['Accent'].Color.B)) {
        $value = $channel / 255.0
        if ($value -le 0.04045) { $value / 12.92 }
        else { [Math]::Pow(($value + 0.055) / 1.055, 2.4) }
    }
    $luminance = 0.2126 * $channels[0] + 0.7152 * $channels[1] + 0.0722 * $channels[2]
    $resources['AccentText'] = if ($luminance -gt 0.179) { [Windows.Media.Brushes]::Black } else { [Windows.Media.Brushes]::White }
    foreach ($window in @($script:settingsWindow,$script:chat,$script:bubble,$script:menuPanel)) {
        if (!$window) { continue }
        foreach ($role in $resources.Keys) { $window.Resources[$role] = $resources[$role] }
    }
}

function Add-ThemeSelector([string]$Label, [string]$Setting, [string[]]$Options) {
    Add-Label $Label
    $picker = [Windows.Controls.ComboBox]::new()
    $picker.Tag = $Setting
    $picker.Margin = '0,0,0,16'
    $picker.MaxWidth = 220
    $picker.HorizontalAlignment = 'Left'
    $picker.MinWidth = 160
    foreach ($option in $Options) { $null = $picker.Items.Add($option) }
    $picker.SelectedItem = $script:state[$Setting]
    if ($picker.SelectedIndex -lt 0) { $picker.SelectedIndex = 0 }
    $picker.Add_SelectionChanged({
        $script:state[[string]$this.Tag] = [string]$this.SelectedItem
        Update-Theme
        Save-Settings
    })
    $null = $script:body.Children.Add($picker)
}

function Show-Settings {
    if ($script:settingsWindow) { $script:settingsWindow.Activate(); return }
    $script:settingsWindow = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="电波桌宠 · 设置" Width="870" Height="688" MinWidth="610" MinHeight="470" WindowStyle="None"
 WindowStartupLocation="CenterScreen" Background="{DynamicResource Window}" Foreground="{DynamicResource Text}" FontFamily="Microsoft YaHei UI">
 <Window.Resources>

  <Style TargetType="CheckBox"><Setter Property="Foreground" Value="{DynamicResource Text}"/></Style>
  <Style TargetType="ListBoxItem">
   <Setter Property="Foreground" Value="{DynamicResource Text}"/>
   <Setter Property="Padding" Value="10,8"/>
   <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
    <Border x:Name="Tile" Background="Transparent" Padding="{TemplateBinding Padding}" CornerRadius="6">
     <ContentPresenter/>
    </Border>
    <ControlTemplate.Triggers>
     <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Tile" Property="Background" Value="{DynamicResource Surface}"/></Trigger>
     <Trigger Property="IsSelected" Value="True">
      <Setter TargetName="Tile" Property="Background" Value="{DynamicResource Accent}"/>
      <Setter Property="Foreground" Value="{DynamicResource AccentText}"/>
     </Trigger>
    </ControlTemplate.Triggers>
   </ControlTemplate></Setter.Value></Setter>
  </Style>
 </Window.Resources>
 <Border Background="{DynamicResource Window}" BorderBrush="{DynamicResource Border}" BorderThickness="1" Padding="16,0,16,16">
 <DockPanel>
  <DockPanel DockPanel.Dock="Top" Height="53" LastChildFill="False">
   <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center">
    <Image Name="WindowMark" Width="29" Height="29" Margin="2,0,9,0"/>
    <TextBlock Text="电波桌宠" FontWeight="SemiBold" FontSize="14" VerticalAlignment="Center"/>
   </StackPanel>
   <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
    <Button Name="MinimizeWindow" AutomationProperties.Name="最小化" Content="—" Background="Transparent" BorderThickness="0"/>
    <Button Name="CloseWindow" AutomationProperties.Name="关闭" Content="×" Background="Transparent" BorderThickness="0" FontSize="17"/>
   </StackPanel>
  </DockPanel>
  <Grid>
   <Grid.ColumnDefinitions><ColumnDefinition Width="182"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
   <Border Background="{DynamicResource Sidebar}" CornerRadius="12" Padding="10,12" Margin="0,0,12,0">
    <DockPanel>
     <TextBlock DockPanel.Dock="Top" Text="设置" FontSize="19" FontWeight="SemiBold" Margin="10,4,0,12"/>
     <ListBox Name="Nav" BorderThickness="0" Background="Transparent" FontSize="14"/>
    </DockPanel>
   </Border>
   <Border Grid.Column="1" Background="{DynamicResource Panel}" CornerRadius="12" Padding="23,19">
    <ScrollViewer Name="SettingsScroll" VerticalScrollBarVisibility="Auto"><StackPanel Name="Body"/></ScrollViewer>
   </Border>
  </Grid>
 </DockPanel>
 </Border>
</Window>
'@)
    $script:settingsWindow.Resources.MergedDictionaries.Add((New-WidgetStyles))
    Set-WindowChrome $script:settingsWindow
    $script:settingsWindow.Icon = $script:appIcon
    $script:appliedTheme = ''
    Update-Theme
    $nav = $script:settingsWindow.FindName('Nav')
    $script:body = $script:settingsWindow.FindName('Body')
    foreach ($name in @('外观','立绘与差分','桌面与互动','AI 与会话','人设与世界书','语音','待机发言','桌面感知')) { $null = $nav.Items.Add($name) }
    $nav.Add_SelectionChanged({ Render-Settings ([string]$this.SelectedItem) })
    $script:settingsWindow.Add_Closed({ $script:settingsWindow = $null; $script:themedSettings = $null })
    $nav.SelectedIndex = 0
    $script:settingsWindow.Show()
}

function Add-Label([string]$Value,[int]$Size = 14) {
    $label = [Windows.Controls.TextBlock]::new()
    $label.Text = $Value
    $label.TextWrapping = 'Wrap'
    $label.FontSize = $Size
    if ($Size -ge 22) { $label.FontWeight = 'SemiBold' }
    $label.Margin = '0,0,0,12'
    $null = $script:body.Children.Add($label)
}

function Add-Button([string]$Title,[string]$Tag,[scriptblock]$Callback,$Container = $script:body) {
    $button = [Windows.Controls.Button]::new()
    $button.Content = $Title
    $button.Tag = $Tag
    $button.Padding = '12,7'
    $button.Margin = '0,0,0,10'
    $button.HorizontalAlignment = 'Left'
    $button.Add_Click($Callback)
    $null = $Container.Children.Add($button)
}

function Render-Settings([string]$Page) {
    $script:body.Children.Clear()
    $script:settingsWindow.FindName('SettingsScroll').ScrollToTop()
    Add-Label $Page 28
    switch ($Page) {
        '外观' {
            Add-ThemeSelector '明暗模式' 'mode' @('跟随系统','日间','夜间')
            Add-ThemeSelector '主题库' 'scheme' @($script:themes.Keys)
            Add-Label '自定义主题色'
            Add-Label '输入 #RRGGBB，以覆盖侧栏选中色。留空则使用主题库配色。'
            $script:accentField = [Windows.Controls.TextBox]::new()
            $script:accentField.Text = [string]$script:state.accent
            $script:accentField.MaxLength = 7
            $script:accentField.MinWidth = 120
            $script:accentField.HorizontalAlignment = 'Left'
            $script:accentField.Margin = '0,0,0,10'
            $null = $script:body.Children.Add($script:accentField)
            Add-Button '应用主题色' '' {
                $value = $script:accentField.Text.Trim()
                if ($value -and $value -notmatch '^#[0-9a-fA-F]{6}$') {
                    $null = [Windows.MessageBox]::Show('请输入 #RRGGBB，例如 #9F92F6。','主题色')
                    return
                }
                $script:state.accent = $value
                Update-Theme
                Save-Settings
            }
            Add-Button '恢复主题库颜色' '' {
                $script:accentField.Clear()
                $script:state.accent = ''
                Update-Theme
                Save-Settings
            }
        }
        '立绘与差分' {
            Add-Label '从本机选图。支持 PNG、JPEG、BMP，透明立绘推荐 PNG。'
            $names = @{idle='待机立绘';hover='悬停差分';click='点击差分'}
            $gallery = New-Object Windows.Controls.WrapPanel
            $gallery.Margin = '0,4,0,10'
            $null = $script:body.Children.Add($gallery)
            foreach ($key in @('idle','hover','click')) {
                $status = if ($script:artCache[$key]) { '自定义' } else { '默认' }
                $tile = New-Object Windows.Controls.Border
                $tile.Width = 183
                $tile.Padding = '11'
                $tile.Margin = '0,0,8,8'
                $tile.CornerRadius = '10'
                $tile.BorderThickness = '1'
                $tile.SetResourceReference([Windows.Controls.Border]::BorderBrushProperty,'Border')
                $tile.SetResourceReference([Windows.Controls.Border]::BackgroundProperty,'Surface')
                $card = New-Object Windows.Controls.StackPanel
                $tile.Child = $card
                $null = $gallery.Children.Add($tile)
                $preview = New-Object Windows.Controls.Image
                $preview.Height = 120
                $preview.Source = if ($script:artCache[$key]) { $script:artCache[$key] } elseif ($script:artCache['idle']) { $script:artCache['idle'] } else { $script:example[$key] }
                $null = $card.Children.Add($preview)
                $caption = New-Object Windows.Controls.TextBlock
                $caption.Text = "$($names[$key]) · $status"
                $caption.FontSize = 13
                $caption.Margin = '0,4,0,9'
                $null = $card.Children.Add($caption)
                Add-Button '选择图片' $key {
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
                } $card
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
        'AI 与会话' { Show-AiSettings }
        '人设与世界书' { Add-Label '角色人设、预设、世界书与上下文预览将在 M1 实现。' }
        '语音' { Show-VoiceSettings }
        '待机发言' { Show-IdleSettings }
        '桌面感知' { Add-Label '待机发言根据本机空闲时间触发。屏幕观察将在 M3 实现。' }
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
    if ($_.ClickCount -ge 2 -or ($script:lastClick -and ([DateTime]::UtcNow - $script:lastClick).TotalMilliseconds -lt 400)) {
        $script:lastClick = $null
        Show-Chat
    } else { $script:lastClick = [DateTime]::UtcNow }
    $script:reaction.Stop()
    Set-Art click
    $script:reaction.Start()
})
$script:art.Add_MouseRightButtonUp({ Show-PetMenu })
$script:pet.Add_LocationChanged({ if ($script:bubble -and $script:bubble.IsVisible) { Move-IdleBubble } })
$script:displayTimer = [Windows.Threading.DispatcherTimer]::new()
$script:displayTimer.Interval = [TimeSpan]::FromSeconds(2)
$script:displayKey = ''
$script:displayTimer.Add_Tick({
    Update-Theme
    Update-Idle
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
    $script:testNav = $script:settingsWindow.FindName('Nav')
    if ($script:testNav.SelectedItem -ne '外观') { throw 'Appearance page did not open' }
    $selectors = @($script:body.Children | Where-Object { $_ -is [Windows.Controls.ComboBox] })
    if ($selectors.Count -ne 2) { throw 'Theme selectors are missing' }
    $selectors[0].SelectedItem = '夜间'
    $selectors[1].SelectedItem = '雾紫电台'
    if ($script:state.mode -ne '夜间' -or $script:state.scheme -ne '雾紫电台') { throw 'Theme selection event failed' }
    if ($script:settingsWindow.Background.Color.ToString() -ne '#FF171629') { throw 'Window did not update' }
    foreach ($theme in $script:themes.Keys) {
        foreach ($mode in @('日间','夜间')) {
            $script:state.scheme = $theme
            $script:state.mode = $mode
            Update-Theme
            $colors = $script:themes[$theme][(Get-ThemeVariant)]
            $expected = [Windows.Media.ColorConverter]::ConvertFromString($colors[6])
            if ($script:settingsWindow.Resources['Accent'].Color -ne $expected) { throw "Theme failed: $theme / $mode" }
        }
    }
    $script:state.mode = '跟随系统'
    $script:state.accent = '#9F92F6'
    Update-Theme
    if ($script:settingsWindow.Resources['Accent'].Color.ToString() -ne '#FF9F92F6') { throw 'Custom accent failed' }
    $script:testNav.SelectedItem = 'AI 与会话'
    if (@($script:body.Children | Where-Object { $_ -is [Windows.Controls.ComboBox] })[0].Items.Count -ne 6) { throw 'AI providers are missing' }
    Show-Chat
    if (!$script:chat.IsVisible) { throw 'Chat window did not load' }
    $script:testNav.SelectedIndex = 1
    if ($IntegrationTest) { Invoke-AiIntegrationTest }
    $script:testNav.SelectedItem = '语音'
    if (@($script:body.Children | Where-Object { $_ -is [Windows.Controls.ComboBox] })[0].Items.Count -ne 2) { throw 'Speech providers are missing' }
    $script:testNav.SelectedItem = '待机发言'
    Show-IdleBubble '气泡预览'
    if (!$script:bubble.IsVisible -or $script:bubble.FindName('Line').Text -ne '气泡预览') { throw 'Idle bubble failed' }
    Show-PetMenu
    if (!$script:petMenu.IsOpen -or !$script:petMenu.FindName('MenuIdle')) { throw 'Pet menu failed' }
    $script:petMenu.IsOpen = $false
    $draft = @{ enabled=$true; minutes=5; quiet=$true; from='23:00'; until='08:00'; count=20; lines=@('早安','早安','有电波') }
    $idleCheck = Convert-IdleSettings $draft
    if ($idleCheck.lines.Count -ne 2 -or !(Test-Quiet $idleCheck ([TimeSpan]::FromHours(1))) -or
        (Test-Quiet $idleCheck ([TimeSpan]::FromHours(12)))) { throw 'Idle validation failed' }
    $draft.lines = @(1..21 | ForEach-Object { "台词 $_" })
    $rejected = $false
    try { $null = Convert-IdleSettings $draft } catch { $rejected = $true }
    if (!$rejected) { throw 'Idle limit failed' }
    $script:chat.Close()
    $script:state.min = 120
    $script:state.max = 300
    $script:state.size = 400
    Apply-Size
    if ($script:pet.Width -ne 300 -or !$script:settingsWindow.IsVisible) { throw 'Smoke test failed' }
    Save-Settings
    $persisted = Get-Content -Raw $script:configPath | ConvertFrom-Json
    if ($persisted.size -ne 300 -or $persisted.mode -ne '跟随系统' -or $persisted.scheme -ne '复古终端' -or $persisted.accent -ne '#9F92F6') {
        throw 'Persistence failed'
    }
    Remove-Item -LiteralPath $script:configPath
    $script:settingsWindow.Close()
    $script:app.Shutdown()
    Write-Output 'Electric Pet smoke test passed'
    return
}
$script:tray = [Windows.Forms.NotifyIcon]::new()
$trayIconStream = [ElectricPetHost]::Asset('pet.ico')
$script:tray.Icon = [Drawing.Icon]::new($trayIconStream)
$script:tray.Text = '电波桌宠'
$script:tray.Add_MouseUp({
    if ($_.Button -eq [Windows.Forms.MouseButtons]::Right) { Show-PetMenu }
})
$script:tray.Add_DoubleClick({ Show-Chat })
$script:tray.Visible = $true
try {
    $script:pet.Show()
    $script:displayTimer.Start()
    $null = $script:app.Run()
} finally {
    $script:displayTimer.Stop()
    Stop-Voice
    $script:tray.Icon.Dispose()
    $script:tray.Dispose()
    $trayIconStream.Dispose()
}
