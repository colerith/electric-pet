function Set-WindowChrome($Window) {
    $chrome = New-Object Windows.Shell.WindowChrome
    $chrome.CaptionHeight = 54
    $chrome.ResizeBorderThickness = '6'
    $chrome.GlassFrameThickness = '0'
    $chrome.CornerRadius = '12'
    $chrome.UseAeroCaptionButtons = $false
    [Windows.Shell.WindowChrome]::SetWindowChrome($Window,$chrome)
    $minimize = $Window.FindName('MinimizeWindow')
    $close = $Window.FindName('CloseWindow')
    foreach ($control in @($close,$minimize)) {
        [Windows.Shell.WindowChrome]::SetIsHitTestVisibleInChrome($control,$true)
    }
    $minimize.Add_Click({ [Windows.Window]::GetWindow($this).WindowState = 'Minimized' })
    $close.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $Window.Add_PreviewKeyDown({
        if ($_.Key -eq 'Escape') { $this.Close(); $_.Handled = $true }
    })
    $Window.FindName('WindowMark').Source = $script:appIcon
}

function Show-IdleBubble([string]$Message) {
    if (!$script:pet.IsVisible -or !$Message) { return }
    if (!$script:bubble) {
        $script:bubble = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
 WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
 ShowInTaskbar="False" ShowActivated="False" Topmost="True" SizeToContent="WidthAndHeight"
 FontFamily="Microsoft YaHei UI" FontSize="14">
 <StackPanel IsHitTestVisible="False" Margin="2">
  <Border CornerRadius="15" Padding="15,10" BorderThickness="1" MaxWidth="292"
   Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Border}">
   <TextBlock Name="Line" TextWrapping="Wrap" Foreground="{DynamicResource Text}"/>
  </Border>
  <Path Data="M0,0 L14,0 L7,8 Z" Fill="{DynamicResource Panel}"
   Stroke="{DynamicResource Border}" HorizontalAlignment="Center" Margin="0,-1,0,0"/>
 </StackPanel>
</Window>
'@)
        $script:appliedTheme = ''
        $script:bubble.Add_SourceInitialized({
            $handle = [Windows.Interop.WindowInteropHelper]::new($this).Handle
            [ElectricPetHost]::MakePassive($handle)
        })
    }
    $script:bubble.FindName('Line').Text = $Message
    $script:bubbleUntil = [DateTime]::UtcNow.AddSeconds(7)
    Update-Theme
    Move-IdleBubble
    if (!$script:bubble.IsVisible) { $script:bubble.Show() }
    Move-IdleBubble
}

function Move-IdleBubble {
    if (!$script:bubble -or !$script:pet.IsVisible) { return }
    $bubble = $script:bubble
    $bubble.Measure([Windows.Size]::new([double]::PositiveInfinity,[double]::PositiveInfinity))
    $width = $bubble.DesiredSize.Width
    $height = $bubble.DesiredSize.Height
    $petCenter = $script:pet.PointToScreen([Windows.Point]::new($script:pet.Width / 2,$script:pet.Height / 2))
    $monitor = [Windows.Forms.Screen]::FromPoint([Drawing.Point]::new([int]$petCenter.X,[int]$petCenter.Y))
    $transform = [Windows.PresentationSource]::FromVisual($script:pet).CompositionTarget.TransformFromDevice
    $area = $monitor.WorkingArea
    $start = $transform.Transform([Windows.Point]::new($area.Left,$area.Top))
    $end = $transform.Transform([Windows.Point]::new($area.Right,$area.Bottom))
    $imageHeight = $script:pet.Height
    if ($script:art.Source) {
        $imageHeight = [Math]::Min($imageHeight,$script:pet.Width * $script:art.Source.Height / $script:art.Source.Width)
    }
    $imageTop = $script:pet.Top + ($script:pet.Height - $imageHeight) / 2
    $left = $script:pet.Left + ($script:pet.Width - $width) / 2
    $bubble.Left = [Math]::Max($start.X + 6,[Math]::Min($left,$end.X - $width - 6))
    $bubble.Top = [Math]::Max($start.Y + 4,$imageTop - $height - 6)
}

function Show-PetMenu {
    if (!$script:petMenu) {
        $script:petMenu = [Windows.Markup.XamlReader]::Parse(@'
<Popup xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
 AllowsTransparency="True" StaysOpen="False" Placement="MousePoint" PopupAnimation="Fade">
 <Border Name="MenuSurface" Width="210" Padding="8" CornerRadius="13" BorderThickness="1"
  Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Border}"
  TextElement.Foreground="{DynamicResource Text}" TextElement.FontFamily="Microsoft YaHei UI">
  <StackPanel>
   <TextBlock Text="电波桌宠" FontWeight="SemiBold" FontSize="13" Margin="10,6,8,8"/>
   <Button Name="MenuChat" Content="打开聊天"/>
   <Button Name="MenuSettings" Content="设置"/>
   <Button Name="MenuIdle" Content="待机发言"/>
   <Button Name="MenuToggle" Content="隐藏桌宠"/>
   <Separator Margin="8,4"/>
   <Button Name="MenuExit" Content="退出"/>
  </StackPanel>
 </Border>
</Popup>
'@)
        $script:appliedTheme = ''
        $script:menuPanel = $script:petMenu.Child
        $script:menuPanel.Resources.MergedDictionaries.Add((New-WidgetStyles))
        foreach ($name in @('MenuChat','MenuSettings','MenuIdle','MenuToggle','MenuExit')) {
            $button = $script:petMenu.FindName($name)
            $button.HorizontalContentAlignment = 'Left'
            $button.Margin = '0,1'
            $button.Padding = '10,7'
            $button.BorderThickness = '0'
            $button.Background = [Windows.Media.Brushes]::Transparent
            $button.Add_Click({
                $script:petMenu.IsOpen = $false
                switch ($this.Name) {
                    'MenuChat' { Show-Chat }
                    'MenuSettings' { Show-Settings }
                    'MenuIdle' {
                        Show-Settings
                        $script:settingsWindow.FindName('Nav').SelectedItem = '待机发言'
                    }
                    'MenuToggle' {
                        if ($script:pet.IsVisible) {
                            $script:pet.Hide()
                            if ($script:bubble) { $script:bubble.Hide() }
                        } else { $script:pet.Show(); Keep-Visible }
                    }
                    'MenuExit' { $script:app.Shutdown() }
                }
            })
        }
        $script:petMenu.Add_Opened({ $null = $this.FindName('MenuChat').Focus() })
        $script:petMenu.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape') { $this.IsOpen = $false } })
    }
    $script:petMenu.FindName('MenuToggle').Content = if ($script:pet.IsVisible) { '隐藏桌宠' } else { '显示桌宠' }
    Update-Theme
    $script:petMenu.IsOpen = $true
}

function New-WidgetStyles {
    return [Windows.Markup.XamlReader]::Parse(@'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
 <Style TargetType="Button">
  <Setter Property="Foreground" Value="{DynamicResource Text}"/>
  <Setter Property="Background" Value="{DynamicResource Surface}"/>
  <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
  <Setter Property="BorderThickness" Value="1"/>
  <Setter Property="Padding" Value="13,7"/>
  <Setter Property="Cursor" Value="Hand"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
   <Border x:Name="Face" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
    <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"
     VerticalAlignment="{TemplateBinding VerticalContentAlignment}" RecognizesAccessKey="True"/>
   </Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Face" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter TargetName="Face" Property="Opacity" Value=".78"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="Face" Property="Opacity" Value=".58"/></Trigger>
    <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Face" Property="Opacity" Value=".45"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
 </Style>
 <Style TargetType="TextBox">
  <Setter Property="Foreground" Value="{DynamicResource Text}"/>
  <Setter Property="Background" Value="{DynamicResource Surface}"/>
  <Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
  <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
  <Setter Property="BorderThickness" Value="1"/>
  <Setter Property="Padding" Value="10,7"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
   <Border x:Name="InputBorder" CornerRadius="8" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"
    BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">
    <ScrollViewer x:Name="PART_ContentHost"/>
   </Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="InputBorder" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
 </Style>
 <Style TargetType="PasswordBox">
  <Setter Property="Foreground" Value="{DynamicResource Text}"/>
  <Setter Property="Background" Value="{DynamicResource Surface}"/>
  <Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
  <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
  <Setter Property="BorderThickness" Value="1"/>
  <Setter Property="Padding" Value="10,7"/>
  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="PasswordBox">
   <Border x:Name="InputBorder" CornerRadius="8" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"
    BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">
    <ScrollViewer x:Name="PART_ContentHost"/>
   </Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="InputBorder" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate></Setter.Value></Setter>
 </Style>
</ResourceDictionary>
'@)
}
