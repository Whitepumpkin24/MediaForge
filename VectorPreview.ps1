# MediaForge | Non-blocking VTracer preview dialog, using a bounded temporary image.
# The original full-resolution input and the main conversion queue are never modified.

# 01 | Preview state, settings and temporary files
$script:VectorPreview = $null

function Get-VectorPreviewSettings($State) {
    $c = $State.Controls
    return [pscustomobject]@{
        Format='SVG'; TracePreset=[string]$c.Preset.SelectedItem; TraceMode=[string]$c.Mode.SelectedItem
        TracePrecision=[int]$c.Precision.Value; TraceSpeckle=[int]$c.Speckle.Value
    }
}

function Clear-VectorPreviewFiles($State,[string[]]$Names) {
    $folder = Get-LocalPath $State.Folder -Directory
    foreach ($name in $Names) {
        $path = Join-Path $folder $name
        if ([IO.File]::Exists($path)) { [IO.File]::Delete((Get-LocalPath $path)) }
    }
}

function Read-VectorPreviewBitmap([string]$Path) {
    $local = Get-LocalPath $Path
    $bitmap = New-Object Windows.Media.Imaging.BitmapImage
    $stream = [IO.File]::OpenRead($local)
    try {
        $bitmap.BeginInit()
        $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bitmap.StreamSource = $stream
        $bitmap.EndInit(); $bitmap.Freeze()
    } finally { $stream.Dispose() }
    return $bitmap
}

function Request-VectorPreview {
    $s = $script:VectorPreview
    if (-not $s -or $s.CloseRequested) { return }
    $s.Controls.Precision.IsEnabled = $s.Controls.Preset.SelectedItem -ne 'Black & white'
    $s.Revision++
    $s.Pending = $true; $s.Due = [DateTime]::UtcNow.AddMilliseconds(400)
    $s.Controls.Apply.IsEnabled = $false
    $s.Controls.Status.Text = if ($s.OriginalReady) { 'Preview will refresh automatically...' } else { 'Preparing preview image...' }
}

# 02 | Sequential, cancellable preview stages
function Start-VectorPreviewTrace($State) {
    Clear-VectorPreviewFiles $State @('image.svg','vector-input.svg','preview.png')
    $settings = Get-VectorPreviewSettings $State
    $State.JobRevision = $State.Revision
    $State.Pending = $false; $State.Phase = 'trace'
    $State.Job = Start-Engine $script:ImageConvertTools.VTracer (Get-VectorTraceArguments $settings (Join-Path $State.Folder 'original.png') $State.Folder)
    $State.Controls.Status.Text = 'Tracing preview...'
}

function Complete-VectorPreviewJob($State) {
    Close-EngineJob $State.Job; $State.Job = $null
}

function Update-VectorPreview {
    $s = $script:VectorPreview
    if (-not $s) { return }
    try {
        if ($s.Job) {
            $job = $s.Job
            Complete-EngineInput $job
            $stale = $s.Phase -ne 'prepare' -and $s.JobRevision -ne $s.Revision
            if (-not $job.Process.HasExited) {
                if (([DateTime]::UtcNow - $job.Started).TotalSeconds -ge 30) { $s.TimedOut = $true }
                if ($s.CloseRequested -or $stale -or $s.TimedOut) { Stop-EngineJob $s.Job }
                return
            }
            $code = $job.Process.ExitCode
            $inputError = $job.InputError -or $job.InputTask
            Complete-VectorPreviewJob $s
            if ($s.CloseRequested) { $s.Window.Close(); return }
            if ($stale) { $s.TimedOut=$false; return }
            if ($s.TimedOut) { $s.TimedOut=$false; throw 'Preview timed out. Try a simpler image or settings.' }
            if ($code -ne 0 -or $inputError) { throw 'The preview engine could not process this image.' }
            switch ($s.Phase) {
                'prepare' {
                    $s.Controls.Original.Source = Read-VectorPreviewBitmap (Join-Path $s.Folder 'original.png')
                    $s.OriginalReady = $true; $s.Pending = $true; $s.Due = [DateTime]::UtcNow
                }
                'trace' {
                    $svg = Join-Path $s.Folder 'image.svg'
                    Assert-VectorTraceOutput $svg
                    $prepared = Write-SafeVectorInput $svg $s.Folder 96
                    $bytes = [IO.File]::ReadAllBytes((Get-LocalPath $prepared))
                    if ($bytes.Length -gt 8MB) { throw 'The generated preview is too complex to render.' }
                    $s.Phase = 'render'
                    $argsList = @('-limit','time','30','-limit','width','8192','-limit','height','8192','-background','none','-density','96','SVG:-',('PNG:'+(Join-Path $s.Folder 'preview.png')))
                    $s.Job = Start-Engine $script:ImageConvertTools.ImageMagick $argsList -InputBytes $bytes
                    $s.Controls.Status.Text = 'Rendering traced SVG...'
                }
                'render' {
                    $s.Controls.Traced.Source = Read-VectorPreviewBitmap (Join-Path $s.Folder 'preview.png')
                    $s.Controls.Status.Text = 'Preview ready. Adjust settings or apply them to your conversion.'
                    $s.Controls.Apply.IsEnabled = $true
                }
            }
        }
        if ($s.CloseRequested) { $s.Window.Close(); return }
        if (-not $s.Job -and $s.OriginalReady -and $s.Pending -and [DateTime]::UtcNow -ge $s.Due) { Start-VectorPreviewTrace $s }
    } catch {
        Stop-EngineJob $s.Job
        $s.Pending=$false; $s.Controls.Apply.IsEnabled=$false
        $s.Controls.Status.Text = 'Preview: ' + $_.Exception.Message
    }
}

# 03 | Shared zoom and scroll position
function Sync-VectorPreviewScroll($Sender) {
    $s = $script:VectorPreview
    if (-not $s -or $s.Syncing) { return }
    $other = if ([object]::ReferenceEquals($Sender,$s.Controls.OriginalScroll)) { $s.Controls.TracedScroll } else { $s.Controls.OriginalScroll }
    $s.Syncing = $true
    try {
        $x = if ($Sender.ScrollableWidth -gt 0) { $Sender.HorizontalOffset / $Sender.ScrollableWidth } else { 0 }
        $y = if ($Sender.ScrollableHeight -gt 0) { $Sender.VerticalOffset / $Sender.ScrollableHeight } else { 0 }
        $targetX = $x*$other.ScrollableWidth; $targetY = $y*$other.ScrollableHeight
        if ([math]::Abs($other.HorizontalOffset-$targetX) -gt 0.5) { $other.ScrollToHorizontalOffset($targetX) }
        if ([math]::Abs($other.VerticalOffset-$targetY) -gt 0.5) { $other.ScrollToVerticalOffset($targetY) }
    } finally { $s.Syncing=$false }
}

# 04 | Modern modal preview window
function Show-VectorTracePreview($Owner,[string]$Source,$Initial,[switch]$ValidateUI) {
    if ($script:VectorPreview) { return }
    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="MediaForge - SVG Preview" Width="920" Height="680" MinWidth="760" MinHeight="550" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" Background="#10151F" Foreground="#E6EAF2" FontFamily="Segoe UI" FontSize="13">
 <Window.Resources>
  <Style TargetType="Slider"><Setter Property="MinWidth" Value="100"/><Setter Property="Height" Value="24"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider"><Grid Background="Transparent"><Border Height="4" Background="#35445B" CornerRadius="2" VerticalAlignment="Center"/><Track x:Name="PART_Track" Minimum="{TemplateBinding Minimum}" Maximum="{TemplateBinding Maximum}" Value="{Binding Value, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}"><Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Background="#38BDF8"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Height="4" Background="{TemplateBinding Background}" CornerRadius="2" VerticalAlignment="Center"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.DecreaseRepeatButton><Track.Thumb><Thumb Width="15" Height="15"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="#38BDF8" CornerRadius="8" BorderBrush="#B5EBFF" BorderThickness="1"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb><Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.IncreaseRepeatButton></Track></Grid><ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
 </Window.Resources>
 <Grid Margin="22"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*" MinHeight="140"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Margin="0,0,0,12"><TextBlock Text="MEDIAFORGE" FontSize="11" FontWeight="Bold" Foreground="#38BDF8"/><TextBlock Text="Fine-tune your SVG." FontSize="26" FontWeight="SemiBold" Margin="0,4,0,0"/><TextBlock x:Name="SourceName" Foreground="#9AADC4" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/></StackPanel>
  <Grid Grid.Row="1"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
   <Border Background="#172130" CornerRadius="10" Padding="12"><DockPanel><TextBlock DockPanel.Dock="Top" Text="ORIGINAL" Foreground="#9AADC4" FontWeight="SemiBold" Margin="0,0,0,8"/><ScrollViewer x:Name="OriginalScroll" Background="#111927" HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"><Image x:Name="Original" Width="350" Height="270" Stretch="Uniform"/></ScrollViewer></DockPanel></Border>
   <Border Grid.Column="2" Background="#172130" CornerRadius="10" Padding="12"><DockPanel><TextBlock DockPanel.Dock="Top" Text="TRACED SVG" Foreground="#38BDF8" FontWeight="SemiBold" Margin="0,0,0,8"/><ScrollViewer x:Name="TracedScroll" Background="#111927" HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"><Image x:Name="Traced" Width="350" Height="270" Stretch="Uniform"/></ScrollViewer></DockPanel></Border>
  </Grid>
  <Border Grid.Row="2" Margin="0,12,0,12" Background="#172130" CornerRadius="10" Padding="13"><StackPanel>
   <WrapPanel><StackPanel Margin="0,0,12,6"><TextBlock Text="PRESET" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="Preset" MinWidth="140"/></StackPanel><StackPanel Margin="0,0,12,6"><TextBlock Text="CURVE FITTING" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="Mode" MinWidth="115"/></StackPanel><StackPanel Width="150" Margin="0,0,12,6"><StackPanel Orientation="Horizontal"><TextBlock Text="COLOR PRECISION  " FontSize="10" Foreground="#9AADC4"/><TextBlock Text="{Binding Value, ElementName=Precision, StringFormat={}{0:0}}" Foreground="#38BDF8"/></StackPanel><Slider x:Name="Precision" Minimum="1" Maximum="8" TickFrequency="1" IsSnapToTickEnabled="True"/></StackPanel><StackPanel Width="180" Margin="0,0,12,6"><StackPanel Orientation="Horizontal"><TextBlock Text="REMOVE SPECKLES  " FontSize="10" Foreground="#9AADC4"/><TextBlock Text="{Binding Value, ElementName=Speckle, StringFormat={}{0:0}}" Foreground="#38BDF8"/></StackPanel><Slider x:Name="Speckle" Minimum="0" Maximum="128" TickFrequency="1" IsSnapToTickEnabled="True"/></StackPanel></WrapPanel>
   <WrapPanel Margin="0,4,0,0"><TextBlock Text="ZOOM (BOTH)" FontSize="10" Foreground="#9AADC4" Margin="0,0,8,0"/><Slider x:Name="Zoom" Minimum="100" Maximum="400" Value="100" TickFrequency="25" IsSnapToTickEnabled="True" Width="160"/><TextBlock Text="{Binding Value, ElementName=Zoom, StringFormat={}{0:0}%}" Margin="8,0,18,0" Foreground="#38BDF8"/><Button x:Name="Reset" Content="Reset settings"/></WrapPanel>
   <TextBlock Text="Preview is traced at a maximum edge of 640 px. Final conversion uses the full-resolution original." TextWrapping="Wrap" Foreground="#9AADC4" FontSize="11" Margin="0,6,0,0"/>
  </StackPanel></Border>
  <DockPanel Grid.Row="3" LastChildFill="True"><WrapPanel DockPanel.Dock="Right"><Button x:Name="Apply" Content="Apply settings" Background="#0877B5" IsEnabled="False"/><Button x:Name="Close" Content="Close"/></WrapPanel><TextBlock x:Name="Status" Text="Preparing preview..." Foreground="#9AADC4" TextWrapping="Wrap" Margin="0,0,10,0"/></DockPanel>
 </Grid>
</Window>
'@
    $dialog = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
    $dialog.Resources.MergedDictionaries.Add($Owner.Resources)
    $dialog.Icon = $Owner.Icon
    $controls = @{}
    foreach ($name in @('SourceName','Original','Traced','OriginalScroll','TracedScroll','Preset','Mode','Precision','Speckle','Zoom','Reset','Apply','Close','Status')) {
        $controls[$name] = $dialog.FindName($name)
        if (-not $controls[$name]) { throw "Missing SVG preview control: $name" }
    }
    foreach ($preset in @('Poster','Photo','Black & white')) { [void]$controls.Preset.Items.Add($preset) }
    foreach ($mode in @('Spline','Polygon','Pixel')) { [void]$controls.Mode.Items.Add($mode) }
    $controls.Preset.SelectedItem = $Initial.TracePreset; $controls.Mode.SelectedItem = $Initial.TraceMode
    $controls.Precision.Value = $Initial.TracePrecision; $controls.Speckle.Value = $Initial.TraceSpeckle
    $controls.Precision.IsEnabled = $controls.Preset.SelectedItem -ne 'Black & white'
    $controls.Preset.ToolTip = New-HelpTip 'Preset' 'Poster for graphics, Photo for detailed images, Black & white for monochrome artwork.'
    $controls.Mode.ToolTip = New-HelpTip 'Curve fitting' 'Spline uses smooth curves, Polygon uses straight segments, and Pixel keeps stepped pixel edges.'
    $controls.Precision.ToolTip = New-HelpTip 'Color precision' 'Higher values retain more color detail and may increase SVG complexity.'
    $controls.Speckle.ToolTip = New-HelpTip 'Remove speckles' 'Higher values discard more small regions. Fine detail may be lost.'
    $controls.Zoom.ToolTip = New-HelpTip 'Synchronized zoom' 'Zoom both images together; use the scrollbars to compare the same region.'
    if ($ValidateUI) { [void]$controls.Precision.ApplyTemplate(); [void]$controls.Apply.ApplyTemplate(); return }
    $sourcePath = Get-LocalPath $Source
    if (-not (Test-VectorTraceInput $sourcePath) -or (Get-Item -LiteralPath $sourcePath).Length -gt 64MB) { throw 'Select a PNG or JPEG file of at most 64 MiB.' }
    $folder = Join-Path (Get-LocalPath ([IO.Path]::GetTempPath()) -Directory) ('mf-preview-'+[guid]::NewGuid().ToString('N'))
    $dialog.Owner = $Owner
    $controls.SourceName.Text = [IO.Path]::GetFileName($sourcePath)
    $controls.SourceName.ToolTip = $sourcePath
    foreach ($key in @('Original','Traced')) { $controls[$key].LayoutTransform = [Windows.Media.ScaleTransform]::new(1,1) }
    $script:VectorPreview = @{Window=$dialog;Controls=$controls;Folder=$folder;Job=$null;Phase='prepare';Revision=0;JobRevision=0;OriginalReady=$false;Pending=$true;Due=[DateTime]::UtcNow;CloseRequested=$false;TimedOut=$false;Syncing=$false;Result=$null}
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(100)
    $timer.Add_Tick({ Update-VectorPreview })
    $controls.Preset.Add_SelectionChanged({ Request-VectorPreview }); $controls.Mode.Add_SelectionChanged({ Request-VectorPreview })
    $controls.Precision.Add_ValueChanged({ Request-VectorPreview }); $controls.Speckle.Add_ValueChanged({ Request-VectorPreview })
    $controls.Zoom.Add_ValueChanged({
        $s=$script:VectorPreview; $scale=$s.Controls.Zoom.Value/100
        foreach ($key in @('Original','Traced')) { $s.Controls[$key].LayoutTransform.ScaleX=$scale; $s.Controls[$key].LayoutTransform.ScaleY=$scale }
    })
    $controls.OriginalScroll.Add_ScrollChanged({ param($sender,$e) Sync-VectorPreviewScroll $sender })
    $controls.TracedScroll.Add_ScrollChanged({ param($sender,$e) Sync-VectorPreviewScroll $sender })
    $controls.Reset.Add_Click({ $c=$script:VectorPreview.Controls; $c.Preset.SelectedIndex=0; $c.Mode.SelectedIndex=0; $c.Precision.Value=6; $c.Speckle.Value=4; Request-VectorPreview })
    $controls.Apply.Add_Click({ $s=$script:VectorPreview; $s.Result=Get-VectorPreviewSettings $s; $s.Window.Close() })
    $controls.Close.Add_Click({ $script:VectorPreview.Window.Close() })
    $dialog.Add_Closing({
        param($sender,$e)
        $s=$script:VectorPreview
        if ($s.Job) { $e.Cancel=$true; $s.CloseRequested=$true; $s.Pending=$false; $s.Controls.Apply.IsEnabled=$false; $s.Controls.Status.Text='Stopping preview...'; Stop-EngineJob $s.Job }
    })
    $dialog.Add_SourceInitialized({
        param($sender,$e)
        try { $handle=(New-Object Windows.Interop.WindowInteropHelper $sender).Handle; $dark=1; [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,20,[ref]$dark,4) } catch {}
    })
    try {
        [void][IO.Directory]::CreateDirectory($folder)
        [void](Get-LocalPath $folder -Directory)
        $coder = if ([IO.Path]::GetExtension($sourcePath) -ieq '.png') { 'PNG' } else { 'JPEG' }
        $argsList = @('-limit','time','30',"${coder}:${sourcePath}[0]",'-auto-orient','-resize','640x640>','-strip',('PNG:'+(Join-Path $folder 'original.png')))
        $script:VectorPreview.Job = Start-Engine $script:ImageConvertTools.ImageMagick $argsList
        $timer.Start(); [void]$dialog.ShowDialog()
        return $script:VectorPreview.Result
    } finally {
        $timer.Stop()
        if ($script:VectorPreview.Job) {
            Stop-EngineJob $script:VectorPreview.Job
            try { if ($script:VectorPreview.Job.Process.WaitForExit(2000)) { Complete-VectorPreviewJob $script:VectorPreview } } catch {}
        }
        if (-not $script:VectorPreview.Job) {
            try { Clear-VectorPreviewFiles $script:VectorPreview @('original.png','image.svg','vector-input.svg','preview.png'); [IO.Directory]::Delete($folder,$false) } catch {}
        }
        $script:VectorPreview=$null
    }
}
