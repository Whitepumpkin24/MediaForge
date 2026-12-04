#requires -Version 5.1
<#
    MediaForge 2.5.1 | Whitepumpkin24
    Windows PowerShell / WPF / FFmpeg. No elevation or network access required.
#>

param([switch]$SelfTest, [switch]$ValidateUI)
$ErrorActionPreference = 'Stop'

# ============================================================================
# 01 | Configuration and format profiles
# ============================================================================
$script:Root = $PSScriptRoot
$script:AppVersion = [version]'2.5.1'
$script:AppUserModelID = 'Whitepumpkin24.MediaForge'
$script:FFmpeg = Join-Path $script:Root 'tools\ffmpeg.exe'
$script:FFprobe = Join-Path $script:Root 'tools\ffprobe.exe'
$script:Formats = @('mp4','mkv','mov','webm','avi','mp3','wav','flac','aac','ogg','m4a')
$script:FormatHelp = @{
    MP4 = 'Video | Best all-round choice for phones, computers and sharing.'
    MKV = 'Video | Flexible container popular for movies and high-quality media.'
    MOV = 'Video | Common in Apple devices and video editing workflows.'
    WEBM = 'Video | Web-friendly format for browsers and online playback.'
    AVI = 'Video | Older format for compatibility with legacy players.'
    MP3 = 'Audio | Small music files with broad device compatibility.'
    WAV = 'Audio | Uncompressed PCM, useful for editing; larger files.'
    FLAC = 'Audio | Lossless compression that preserves decoded audio quality.'
    AAC = 'Audio | Efficient compressed sound, commonly used in streaming.'
    OGG = 'Audio | Open container; this app uses the Vorbis codec.'
    M4A = 'Audio | AAC in an MP4-based container, common on Apple devices.'
}
$script:BitrateHelp = @{
    128 = 'Compact | Smaller files, suitable for speech and casual listening. Approx. 0.96 MB/min.'
    192 = 'Balanced | Recommended for everyday music and general use. Approx. 1.44 MB/min.'
    256 = 'High quality | More audio detail at a larger file size. Approx. 1.92 MB/min.'
    320 = 'Highest selectable bitrate | Best for minimizing additional lossy compression. Approx. 2.40 MB/min.'
}
$script:Demuxers = 'mov,matroska,webm,avi,mp3,wav,flac,aac,ogg'
$script:Queue = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:Engine = $null
$script:Batch = $null
$script:Current = $null
$script:Stage = ''
$script:Cancel = $false
$script:FailurePending = ''
$script:ProbeTimeoutSec = 30
$script:VideoIdleSec = 600

# ============================================================================
# 02 | Local filesystem validation and Windows argument quoting
# ============================================================================
function Get-LocalPath([string]$Path, [switch]$Directory) {
    if (-not $Path -or $Path -notmatch '^[A-Za-z]:[\\/]') { throw 'Select a local drive path.' }
    $full = [IO.Path]::GetFullPath($Path)
    if ($full.Substring(2).Contains(':')) { throw 'Alternate data streams are not supported.' }
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($full))
    if ($drive.DriveType -notin @('Fixed','Removable','CDRom','Ram')) { throw 'Network drives are not supported.' }
    $item = Get-Item -LiteralPath $full -Force
    if ($Directory -ne [bool]$item.PSIsContainer) { throw 'Unexpected file or folder type.' }
    $cursor = $item
    while ($null -ne $cursor) {
        if ($cursor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Symbolic links and junctions are not supported.' }
        if ($cursor -is [IO.FileInfo]) { $cursor = $cursor.Directory } else { $cursor = $cursor.Parent }
    }
    return $full
}
function Quote-Argument([string]$Value) {
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    return '"' + ([regex]::Replace([regex]::Replace($Value, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"'
}
function Get-UniqueOutput([string]$Source, [string]$Folder, [string]$Extension) {
    $stem = [IO.Path]::GetFileNameWithoutExtension($Source)
    for ($i = 0; $i -lt 10000; $i++) {
        $name = if ($i -eq 0) { "$stem.$Extension" } else { "$stem ($i).$Extension" }
        $candidate = Join-Path $Folder $name
        if (-not (Test-Path -LiteralPath $candidate) -and -not [string]::Equals($candidate,$Source,[StringComparison]::OrdinalIgnoreCase)) { return $candidate }
    }
    throw 'Could not find an unused output name.'
}

# Converter destinations remain folders internally. A single-item queue shows
# the proposed or completed filename without changing the batch destination.
function Get-ConversionOutputFolder($Control) {
    if ($Control.IsReadOnly) { return [string]$Control.Tag }
    return [string]$Control.Text
}
function Set-ConversionOutputFolder($Control,[string]$Folder) {
    $Control.Tag = $Folder
    if (-not $Control.IsReadOnly) { $Control.Text = $Folder }
}
function Get-ConversionCompletedFile($Control,$Queue,[string]$Extension,[string]$PathProperty) {
    if ($Queue.Count -ne 1 -or $Queue[0].Status -ne 'Completed') { return '' }
    try {
        $folder = Get-LocalPath (Get-ConversionOutputFolder $Control) -Directory
        $path = Get-LocalPath ([string]$Queue[0].$PathProperty)
        if ([IO.Path]::GetDirectoryName($path).TrimEnd('\','/') -ieq $folder.TrimEnd('\','/') -and [IO.Path]::GetExtension($path) -ieq ".$Extension") { return $path }
    } catch {}
    return ''
}
function Update-ConversionOutputDisplay($Control,$Queue,[string]$Extension,[string]$PathProperty) {
    $folder = Get-ConversionOutputFolder $Control
    $Control.Tag = $folder
    $single = $Queue.Count -eq 1
    $modeChanged = $Control.IsReadOnly -ne $single
    $Control.IsReadOnly = $single
    $display = $folder
    if ($single -and $Extension) {
        try {
            $completed = Get-ConversionCompletedFile $Control $Queue $Extension $PathProperty
            $display = if ($completed) { $completed } else { Get-UniqueOutput $Queue[0].Path (Get-LocalPath $folder -Directory) $Extension }
        } catch {}
    }
    $textChanged = $Control.Text -cne $display
    if ($textChanged) { $Control.Text = $display }
    if ($modeChanged -or $textChanged -or $Control.ToolTip -isnot [Windows.Controls.ToolTip]) {
        $Control.ToolTip = New-HelpTip $(if ($single) { 'Output file' } else { 'Output folder' }) $(if ($single) { "$display`nUse Output folder to change the destination." } else { 'Choose a local output folder.' })
    }
}

function Test-ConversionOutputDisplay {
    $folder = Get-LocalPath $script:Root -Directory
    $control = New-Object Windows.Controls.TextBox
    $control.Text = $folder
    $source = Join-Path $folder 'MediaForge.png'
    $row = [pscustomobject]@{Path=$source;Status='Queued';OutputPath=''}
    Update-ConversionOutputDisplay $control @($row) 'png' 'OutputPath'
    if (-not $control.IsReadOnly -or (Get-ConversionOutputFolder $control) -ne $folder -or $control.Text -ne (Get-UniqueOutput $source $folder 'png')) { throw 'Single-file output preview failed.' }
    Update-ConversionOutputDisplay $control @($row,$row) 'png' 'OutputPath'
    if ($control.IsReadOnly -or $control.Text -ne $folder) { throw 'Batch output folder display failed.' }
    $row.Status = 'Completed'; $row.OutputPath = $source
    Update-ConversionOutputDisplay $control @($row) 'png' 'OutputPath'
    if ($control.Text -ne $source -or (Get-ConversionCompletedFile $control @($row) 'png' 'OutputPath') -ne $source) { throw 'Completed output display failed.' }
}

# ============================================================================
# 03 | Media process execution (no shell; fixed local executables)
# ============================================================================
function Start-Engine([string]$Executable, [string[]]$Arguments, [byte[]]$InputBytes) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Get-LocalPath $Executable
    $info.Arguments = ($Arguments | ForEach-Object { Quote-Argument $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.RedirectStandardInput = $null -ne $InputBytes
    $info.WorkingDirectory = $script:Root
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try { if (-not $process.Start()) { throw 'Could not start media engine.' } } catch { $process.Dispose(); throw }
    $now = [DateTime]::UtcNow
    $job = [pscustomobject]@{ Process=$process; Out=$process.StandardOutput.ReadToEndAsync(); Error=$process.StandardError.ReadToEndAsync(); Started=$now; LastProgressAt=$now; LastProgress=-1.0; InputTask=$null; InputStream=$null; InputError='' }
    if ($null -ne $InputBytes) {
        try {
            $job.InputStream = $process.StandardInput.BaseStream
            $job.InputTask = $job.InputStream.WriteAsync($InputBytes,0,$InputBytes.Length)
        } catch {
            Stop-EngineJob $job
            Close-EngineJob $job; throw
        }
    }
    return $job
}
function Stop-EngineJob($Job) {
    if ($Job -and -not $Job.Process.HasExited) { try { $Job.Process.Kill() } catch {} }
}
function Complete-EngineInput($Job) {
    if (-not $Job.InputTask -or -not $Job.InputTask.IsCompleted) { return }
    try { $Job.InputTask.GetAwaiter().GetResult() }
    catch { $Job.InputError = 'Could not send the prepared SVG to ImageMagick.'; Stop-EngineJob $Job }
    finally {
        if ($Job.InputStream) { try { $Job.InputStream.Dispose() } catch {} }
        $Job.InputStream=$null; $Job.InputTask=$null
    }
}
function Close-EngineJob($Job) {
    if ($Job.InputStream) { try { $Job.InputStream.Dispose() } catch {} }
    $Job.Process.Dispose()
}
function Stop-Engine {
    Stop-EngineJob $script:Engine
}
function Get-EngineResult {
    $job = $script:Engine
    if (-not $job.Process.HasExited) { throw 'The engine is still running.' }
    try {
        if (-not $job.Out.Wait(1000) -or -not $job.Error.Wait(1000)) { throw 'Engine output timed out.' }
        return [pscustomobject]@{ Code=$job.Process.ExitCode; Out=$job.Out.Result; Error=$job.Error.Result }
    } finally { Close-EngineJob $job; $script:Engine = $null }
}
function Get-ProbeArguments([string]$Path) {
    return @('-v','error','-protocol_whitelist','file,pipe','-format_whitelist',$script:Demuxers,'-show_entries','format=duration:stream=codec_type,width,height:stream_disposition=attached_pic','-of','json','-i',$Path)
}

# ============================================================================
# 04 | FFmpeg conversion profiles and audio-to-video modes
# ============================================================================
function Get-ConversionArguments($Item, $Settings, $Probe) {
    $audio = @($Probe.streams | Where-Object codec_type -eq 'audio').Count -gt 0
    $video = @($Probe.streams | Where-Object { $_.codec_type -eq 'video' -and $_.disposition.attached_pic -ne 1 }).Count -gt 0
    $format = $Settings.Format
    $audioOutput = $format -in @('mp3','wav','flac','aac','ogg','m4a')
    $argsList = @('-hide_banner','-loglevel','error','-nostdin','-n','-protocol_whitelist','file,pipe','-format_whitelist',$script:Demuxers,'-i',$Item.Path)
    if ($audioOutput) {
        if (-not $audio) { throw 'This file does not contain an audio track.' }
        $argsList += @('-map','0:a:0','-vn')
        switch ($format) {
            'mp3' { $argsList += @('-c:a','libmp3lame','-b:a',"$($Settings.Bitrate)k") }
            'wav' { $argsList += @('-c:a','pcm_s16le') }
            'flac' { $argsList += @('-c:a','flac') }
            'aac' { $argsList += @('-c:a','aac','-b:a',"$($Settings.Bitrate)k") }
            'm4a' { $argsList += @('-c:a','aac','-b:a',"$($Settings.Bitrate)k") }
            'ogg' { $argsList += @('-c:a','libvorbis','-b:a',"$($Settings.Bitrate)k") }
        }
    } else {
        $height = [int]$Settings.Height
        # H.264/yuv420p requires even dimensions, including the 480p profile.
        $width = [int](2 * [math]::Round(($height * 16 / 9) / 2))
        if (-not $video) {
            if (-not $audio) { throw 'No playable media streams found.' }
            if ($Settings.Cover) {
                $argsList += @('-protocol_whitelist','file,pipe','-format_whitelist','image2','-f','image2','-pattern_type','none','-loop','1','-framerate','25','-i',$Settings.Cover,'-map','1:v:0','-map','0:a:0','-vf',"scale=${width}:${height}:force_original_aspect_ratio=decrease,pad=${width}:${height}:(ow-iw)/2:(oh-ih)/2,setsar=1",'-shortest')
            } elseif ($Settings.Visual -eq 'Waveform') {
                $argsList += @('-filter_complex',"[0:a:0]showwaves=s=${width}x${height}:mode=line:rate=25:colors=0x38bdf8[v]",'-map','[v]','-map','0:a:0','-shortest')
            } else {
                $argsList += @('-filter_complex',"color=c=black:s=${width}x${height}:r=25[v]",'-map','[v]','-map','0:a:0','-shortest')
            }
        } else {
            $argsList += @('-map','0:V:0','-map','0:a:0?','-vf',"scale=-2:${height}:force_original_aspect_ratio=decrease,setsar=1")
        }
        if ($format -eq 'webm') { $argsList += @('-c:v','libvpx-vp9','-crf','32','-b:v','0','-c:a','libopus','-b:a',"$($Settings.Bitrate)k") }
        elseif ($format -eq 'avi') { $argsList += @('-c:v','mpeg4','-q:v','4','-c:a','libmp3lame','-b:a',"$($Settings.Bitrate)k") }
        else { $argsList += @('-c:v','libx264','-preset','medium','-crf','23','-pix_fmt','yuv420p','-c:a','aac','-b:a',"$($Settings.Bitrate)k") }
        if ($format -in @('mp4','mov')) { $argsList += @('-movflags','+faststart') }
        if ($format -eq 'm4a') { throw 'Invalid video profile.' }
    }
    if ($Settings.RemoveMetadata) { $argsList += @('-map_metadata','-1','-map_chapters','-1') }
    $argsList += @('-progress',$Item.ProgressPath,'-nostats',$Item.TempPath)
    return $argsList
}

if ($SelfTest) {
    if ((Quote-Argument 'C:\a b\') -ne '"C:\a b\\"') { throw 'Argument quoting self-test failed.' }
    $dummy = [pscustomobject]@{Path='C:\test.mp4';ProgressPath='C:\progress.txt';TempPath='C:\temp.mp3'}
    $settings = [pscustomobject]@{Format='mp3';Bitrate=192;RemoveMetadata=$true}
    $probe = [pscustomobject]@{streams=@([pscustomobject]@{codec_type='audio'})}
    $a = Get-ConversionArguments $dummy $settings $probe
    if ('libmp3lame' -notin $a -or '-protocol_whitelist' -notin $a -or '-n' -notin $a) { throw 'Audio profile self-test failed.' }
    [void](Get-LocalPath $PSCommandPath)
    [void](Get-LocalPath $PSScriptRoot -Directory)
    $videoSettings = [pscustomobject]@{Format='mp4';Bitrate=192;Height=720;Cover='';Visual='Waveform';RemoveMetadata=$false}
    $videoArgs = Get-ConversionArguments $dummy $videoSettings $probe
    if ('libx264' -notin $videoArgs -or '-filter_complex' -notin $videoArgs -or '-shortest' -notin $videoArgs) { throw 'Audio-to-video profile self-test failed.' }
    Write-Output 'MediaForge self-test passed.'
    return
}

# ============================================================================
# 05 | WPF interface and theme
# ============================================================================
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'Launch with Windows PowerShell -STA.' }
# Register the stable application identity before creating any windows.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MediaForgeShellIdentity {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
    [DllImport("shell32.dll", ExactSpelling = true)]
    private static extern int GetCurrentProcessExplicitAppUserModelID(out IntPtr appId);
    public static string GetIdentity() {
        IntPtr value;
        Marshal.ThrowExceptionForHR(GetCurrentProcessExplicitAppUserModelID(out value));
        try { return Marshal.PtrToStringUni(value); }
        finally { Marshal.FreeCoTaskMem(value); }
    }
}
'@
[Runtime.InteropServices.Marshal]::ThrowExceptionForHR([MediaForgeShellIdentity]::SetCurrentProcessExplicitAppUserModelID($script:AppUserModelID))
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="MediaForge 2.5.1" Width="900" Height="760" MinWidth="760" MinHeight="700" WindowStartupLocation="CenterScreen" Background="#10151F" Foreground="#E6EAF2" FontFamily="Segoe UI" FontSize="13" AllowDrop="True">
 <Window.Resources>
  <!-- Modern hover cards for format explanations and existing help tips. -->
  <Style TargetType="ToolTip">
   <Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="Background" Value="#202D40"/><Setter Property="Padding" Value="14,11"/><Setter Property="BorderBrush" Value="#40556E"/><Setter Property="BorderThickness" Value="1"/><Setter Property="MaxWidth" Value="320"/><Setter Property="HasDropShadow" Value="False"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToolTip"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10" Padding="{TemplateBinding Padding}"><ContentPresenter/></Border></ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="Button"><Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="Background" Value="#263449"/><Setter Property="Padding" Value="12,9"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.8"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
  <!-- Shared dark input surfaces and keyboard focus. -->
  <Style TargetType="TextBox">
   <Setter Property="Background" Value="#111927"/><Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="BorderBrush" Value="#35445B"/><Setter Property="Padding" Value="10,8"/><Setter Property="CaretBrush" Value="#38BDF8"/><Setter Property="BorderThickness" Value="1"/>
   <Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox"><Border x:Name="frame" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="10,0"><ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Disabled" Focusable="False"/></Border><ControlTemplate.Triggers><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="frame" Property="BorderBrush" Value="#38BDF8"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="frame" Property="Opacity" Value="0.55"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="Thumb"><Setter Property="Background" Value="#485A72"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb"><Border Background="{TemplateBinding Background}" CornerRadius="4" Margin="2"/></ControlTemplate></Setter.Value></Setter></Style>
  <Style x:Key="ScrollPage" TargetType="RepeatButton"><Setter Property="Focusable" Value="False"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter></Style>
  <Style TargetType="ScrollBar">
   <Setter Property="Width" Value="9"/><Setter Property="Background" Value="#192332"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar"><Grid Background="{TemplateBinding Background}"><Track x:Name="PART_Track" IsDirectionReversed="True"><Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton><Track.Thumb><Thumb/></Track.Thumb><Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton></Track></Grid></ControlTemplate></Setter.Value></Setter>
   <Style.Triggers><Trigger Property="Orientation" Value="Horizontal"><Setter Property="Width" Value="Auto"/><Setter Property="Height" Value="9"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar"><Grid Background="{TemplateBinding Background}"><Track x:Name="PART_Track"><Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton><Track.Thumb><Thumb/></Track.Thumb><Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton></Track></Grid></ControlTemplate></Setter.Value></Setter></Trigger></Style.Triggers>
  </Style>
  <!-- Dropdown menu, including popup and highlighted choices. -->
  <Style TargetType="ComboBoxItem"><Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="Padding" Value="11,8"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem"><Border x:Name="row" Background="Transparent" Padding="{TemplateBinding Padding}" CornerRadius="5"><ContentPresenter/></Border><ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="row" Property="Background" Value="#263B51"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="row" Property="Background" Value="#1D425A"/><Setter Property="Foreground" Value="#B5EBFF"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#75859A"/><Setter TargetName="row" Property="Opacity" Value="0.65"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
  <Style TargetType="ComboBox">
   <Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="Background" Value="#111927"/><Setter Property="BorderBrush" Value="#35445B"/><Setter Property="Padding" Value="10,7"/><Setter Property="MinWidth" Value="92"/><Setter Property="MinHeight" Value="36"/><Setter Property="Margin" Value="0,5,12,0"/><Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox"><Grid>
    <ToggleButton x:Name="toggle" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen,Mode=TwoWay,RelativeSource={RelativeSource TemplatedParent}}"><ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border x:Name="surface" Background="#111927" BorderBrush="#35445B" BorderThickness="1" CornerRadius="7"><Grid><Path Data="M 0 0 L 4 4 L 8 0" Stroke="#9AADC4" StrokeThickness="1.5" StrokeLineJoin="Round" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/></Grid></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="surface" Property="BorderBrush" Value="#38BDF8"/></Trigger><Trigger Property="IsChecked" Value="True"><Setter TargetName="surface" Property="BorderBrush" Value="#38BDF8"/></Trigger></ControlTemplate.Triggers></ControlTemplate></ToggleButton.Template></ToggleButton>
    <ContentPresenter Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
    <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade"><Border Background="#172130" BorderBrush="#35445B" BorderThickness="1" CornerRadius="8" Padding="4" MinWidth="{Binding ActualWidth,RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="260"><ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer></Border></Popup>
   </Grid><ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter TargetName="toggle" Property="Opacity" Value="0.5"/><Setter Property="Foreground" Value="#68788E"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter Property="Foreground" Value="#B5EBFF"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
  </Style>
  <!-- Modern checkbox and queue header/selection. -->
  <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><StackPanel Orientation="Horizontal"><Border x:Name="box" Width="18" Height="18" Background="#111927" BorderBrush="#51637B" BorderThickness="1" CornerRadius="5" VerticalAlignment="Center"><Path x:Name="mark" Data="M 3 8 L 7 12 L 14 4" Stroke="#10151F" StrokeThickness="2" Visibility="Collapsed" Stretch="Uniform" Margin="3"/></Border><ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/></StackPanel><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="box" Property="Background" Value="#38BDF8"/><Setter TargetName="box" Property="BorderBrush" Value="#38BDF8"/><Setter TargetName="mark" Property="Visibility" Value="Visible"/></Trigger><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#38BDF8"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
  <!-- Keep WPF's native column-resizing gripper while styling it for the dark theme. -->
  <Style TargetType="GridViewColumnHeader">
   <Setter Property="Background" Value="#202D40"/><Setter Property="Foreground" Value="#A9BCD4"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Padding" Value="11,9"/><Setter Property="HorizontalContentAlignment" Value="Left"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="GridViewColumnHeader">
    <Grid Background="{TemplateBinding Background}">
     <Border Padding="{TemplateBinding Padding}" ClipToBounds="True"><ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/></Border>
     <Thumb x:Name="PART_HeaderGripper" Width="10" HorizontalAlignment="Right" Cursor="SizeWE" ToolTip="Drag to resize; double-click to fit">
      <Thumb.Style><Style TargetType="Thumb"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
       <Grid Background="Transparent"><Border x:Name="Divider" Width="1" HorizontalAlignment="Center" Margin="0,5" Background="#40536B" CornerRadius="1"/></Grid>
       <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Divider" Property="Background" Value="#38BDF8"/><Setter TargetName="Divider" Property="Width" Value="2"/></Trigger><Trigger Property="IsDragging" Value="True"><Setter TargetName="Divider" Property="Background" Value="#38BDF8"/><Setter TargetName="Divider" Property="Width" Value="2"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter></Style></Thumb.Style>
     </Thumb>
    </Grid>
    <ControlTemplate.Triggers><Trigger Property="Role" Value="Padding"><Setter TargetName="PART_HeaderGripper" Property="Visibility" Value="Collapsed"/></Trigger><Trigger Property="Role" Value="Floating"><Setter TargetName="PART_HeaderGripper" Property="Visibility" Value="Collapsed"/></Trigger></ControlTemplate.Triggers>
   </ControlTemplate></Setter.Value></Setter>
  </Style>
  <DataTemplate x:Key="QueueFileNameTemplate"><TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Name}"/></DataTemplate>
  <Style TargetType="ProgressBar"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar"><Border Background="{TemplateBinding Background}" CornerRadius="3" ClipToBounds="True"><Grid x:Name="PART_Track"><Border x:Name="PART_Indicator" Background="{TemplateBinding Foreground}" HorizontalAlignment="Left" CornerRadius="3"/></Grid></Border><ControlTemplate.Triggers><Trigger Property="IsIndeterminate" Value="True"><Setter TargetName="PART_Indicator" Property="Opacity" Value="0.65"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
  <Style TargetType="ListViewItem"><Setter Property="Foreground" Value="#E6EAF2"/><Setter Property="Padding" Value="10,8"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListViewItem"><Border x:Name="item" Background="Transparent" CornerRadius="6" Padding="{TemplateBinding Padding}" Margin="0,2"><GridViewRowPresenter Content="{TemplateBinding Content}" Columns="{Binding View.Columns,RelativeSource={RelativeSource AncestorType=ListView}}"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="item" Property="Background" Value="#223146"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="item" Property="Background" Value="#1C425D"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="item" Property="BorderBrush" Value="#38BDF8"/><Setter TargetName="item" Property="BorderThickness" Value="1"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
  <Style TargetType="TextBlock"><Setter Property="VerticalAlignment" Value="Center"/></Style>
 </Window.Resources>
 <DockPanel LastChildFill="True">
  <Border DockPanel.Dock="Top" Background="#172130" Padding="22,12"><DockPanel LastChildFill="True"><Button x:Name="CheckUpdates" DockPanel.Dock="Right" Content="Check for updates" ToolTip="Manually check GitHub Releases for a newer MediaForge version"/><WrapPanel><Button x:Name="NavVideo" Content="Video compressor" Background="#0877B5"/><Button x:Name="NavImage" Content="Image compressor"/><Button x:Name="NavImageConvert" Content="Image converter"/><Button x:Name="NavSvgConvert" Content="SVG converter"/><Button x:Name="NavConvert" Content="Media converter"/></WrapPanel></DockPanel></Border>
  <Grid><ContentControl x:Name="CompressionHost" Visibility="Visible" HorizontalContentAlignment="Stretch" VerticalContentAlignment="Stretch"/>
  <Grid x:Name="ImageConverterView" Margin="22" Visibility="Collapsed">
   <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*" MinHeight="100"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
   <StackPanel><TextBlock Text="MEDIAFORGE" FontSize="11" FontWeight="Bold" Foreground="#38BDF8"/><TextBlock Text="Convert your images." FontSize="29" FontWeight="SemiBold" Margin="0,4,0,0"/><TextBlock Text="ImageMagick / CaesiumCLT  &#x2022;  Offline  &#x2022;  Batch conversion" Foreground="#9AADC4" Margin="0,5,0,12"/></StackPanel>
   <WrapPanel Grid.Row="1" Margin="0,0,0,12"><Button x:Name="ICAdd" Content="+ Add files"/><Button x:Name="ICRemove" Content="Remove selected"/><Button x:Name="ICClear" Content="Clear queue"/><TextBlock x:Name="ICCount" Text="0 files" Foreground="#9AADC4"/></WrapPanel>
   <Border Grid.Row="2" Background="#172130" CornerRadius="10" Padding="10"><Grid><ListView x:Name="ICFiles" Background="#172130" Foreground="#E6EAF2" BorderThickness="0" SelectionMode="Extended" ScrollViewer.HorizontalScrollBarVisibility="Auto" ScrollViewer.VerticalScrollBarVisibility="Auto"><ListView.View><GridView><GridViewColumn Header="FILE NAME" Width="340" CellTemplate="{StaticResource QueueFileNameTemplate}"/><GridViewColumn Header="STATUS" Width="300" DisplayMemberBinding="{Binding Status}"/></GridView></ListView.View></ListView><StackPanel x:Name="ICEmpty" IsHitTestVisible="False" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,36,0,0"><TextBlock Text="&#x2295;  Drop image files here" FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center"/><TextBlock Text="or choose Add files to build your queue" Foreground="#9AADC4" FontSize="12" Margin="0,4,0,0"/></StackPanel></Grid></Border>
   <Border Grid.Row="3" Background="#172130" CornerRadius="10" Padding="13" Margin="0,12,0,12"><StackPanel>
    <WrapPanel><StackPanel><TextBlock Text="ENGINE" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="ICEngine" MinWidth="130"/></StackPanel><StackPanel><TextBlock Text="OUTPUT FORMAT" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="ICFormat" MinWidth="100" ToolTip="ICO and BMP require ImageMagick"/></StackPanel><StackPanel><TextBlock Text="QUALITY" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="ICQuality"/></StackPanel><StackPanel><TextBlock Text="MAX EDGE (PX)" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="ICEdge"/></StackPanel><StackPanel><TextBlock Text="ICO SIZE (PX)" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="ICIconSize" MinWidth="125" ToolTip="Multi-resolution includes 16, 32, 48, 64, 128 and 256 pixels"/></StackPanel></WrapPanel>
    <CheckBox x:Name="ICMetadata" Content="Remove metadata" Margin="0,8,0,0" Foreground="#E6EAF2"/><TextBlock Text="ICO and BMP are available with ImageMagick only. Icon output preserves proportions and adds transparent padding." TextWrapping="Wrap" Foreground="#9AADC4" FontSize="11" Margin="0,6,0,0"/>
    <DockPanel Margin="0,8,0,0" Height="38"><Button x:Name="ICBrowse" DockPanel.Dock="Right" Content="Output folder"/><TextBox x:Name="ICOutput"/></DockPanel>
   </StackPanel></Border>
   <StackPanel Grid.Row="4"><TextBlock x:Name="ICStatus" Text="Ready. Drop images to begin." Foreground="#9AADC4" TextWrapping="Wrap"/><ProgressBar x:Name="ICProgress" Height="6" Margin="0,8,0,12" Minimum="0" Maximum="100" Foreground="#38BDF8" Background="#263449"/><WrapPanel><Button x:Name="ICStart" Content="Convert queue" Background="#0877B5"/><Button x:Name="ICCancel" Content="Cancel" IsEnabled="False"/><Button x:Name="ICOpen" Content="Open output"/></WrapPanel></StackPanel>
  </Grid>
  <Grid x:Name="SvgConverterView" Margin="22" Visibility="Collapsed">
   <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*" MinHeight="100"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
   <StackPanel><TextBlock Text="MEDIAFORGE" FontSize="11" FontWeight="Bold" Foreground="#38BDF8"/><TextBlock Text="Convert your vectors." FontSize="29" FontWeight="SemiBold" Margin="0,4,0,0"/><TextBlock x:Name="VCSubtitle" Text="Vector to image  &#x2022;  ImageMagick  &#x2022;  Offline batch conversion" Foreground="#9AADC4" Margin="0,5,0,12"/></StackPanel>
   <WrapPanel Grid.Row="1" Margin="0,0,0,12"><Button x:Name="VCAdd" Content="+ Add files"/><Button x:Name="VCRemove" Content="Remove selected"/><Button x:Name="VCClear" Content="Clear queue"/><Button x:Name="VCPreview" Content="Preview" Visibility="Collapsed" IsEnabled="False"/><TextBlock x:Name="VCCount" Text="0 files" Foreground="#9AADC4"/></WrapPanel>
   <Border Grid.Row="2" Background="#172130" CornerRadius="10" Padding="10"><Grid><ListView x:Name="VCFiles" Background="#172130" Foreground="#E6EAF2" BorderThickness="0" SelectionMode="Extended" ScrollViewer.HorizontalScrollBarVisibility="Auto" ScrollViewer.VerticalScrollBarVisibility="Auto"><ListView.View><GridView><GridViewColumn Header="FILE NAME" Width="340" CellTemplate="{StaticResource QueueFileNameTemplate}"/><GridViewColumn Header="STATUS" Width="300" DisplayMemberBinding="{Binding Status}"/></GridView></ListView.View></ListView><StackPanel x:Name="VCEmpty" IsHitTestVisible="False" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,36,0,0"><TextBlock x:Name="VCDropHint" Text="Drop SVG or SVGZ files here" FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center"/><TextBlock Text="or choose Add files to build your queue" Foreground="#9AADC4" FontSize="12" Margin="0,4,0,0"/></StackPanel></Grid></Border>
   <Border Grid.Row="3" Background="#172130" CornerRadius="10" Padding="13" Margin="0,12,0,12"><StackPanel>
    <WrapPanel><StackPanel><TextBlock Text="ENGINE (AUTO)" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCEngine" MinWidth="130" IsEnabled="False"/></StackPanel><StackPanel><TextBlock Text="OUTPUT FORMAT" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCFormat" MinWidth="100"/></StackPanel><StackPanel x:Name="VCQualityPanel"><TextBlock Text="QUALITY" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCQuality"/></StackPanel><StackPanel x:Name="VCEdgePanel"><TextBlock Text="MAX EDGE (PX)" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCEdge"/></StackPanel><StackPanel x:Name="VCIconPanel"><TextBlock Text="ICO SIZE (PX)" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCIconSize" MinWidth="125"/></StackPanel></WrapPanel>
    <WrapPanel x:Name="VCRenderPanel" Margin="0,8,0,0"><CheckBox x:Name="VCMetadata" Content="Remove metadata" Margin="0,0,14,0" Foreground="#E6EAF2"/><TextBlock Text="VECTOR DPI" FontSize="10" Foreground="#9AADC4" Margin="0,0,8,0"/><ComboBox x:Name="VCVectorDpi" MinWidth="80"/></WrapPanel>
    <WrapPanel x:Name="VCTracePanel" Margin="0,8,0,0" Visibility="Collapsed"><StackPanel><TextBlock Text="PRESET" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCTracePreset" MinWidth="130"/></StackPanel><StackPanel><TextBlock Text="CURVE FITTING" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCTraceMode" MinWidth="110"/></StackPanel><StackPanel><TextBlock Text="COLOR PRECISION" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCTracePrecision" MinWidth="100"/></StackPanel><StackPanel><TextBlock Text="REMOVE SPECKLES (PX)" FontSize="10" Foreground="#9AADC4"/><ComboBox x:Name="VCTraceSpeckle" MinWidth="110"/></StackPanel></WrapPanel>
    <TextBlock x:Name="VCHelp" Text="Render self-contained vector artwork to raster images or icons. Transparent backgrounds are preserved where supported." TextWrapping="Wrap" Foreground="#9AADC4" FontSize="11" Margin="0,6,0,0"/>
    <DockPanel Margin="0,8,0,0" Height="38"><Button x:Name="VCBrowse" DockPanel.Dock="Right" Content="Output folder"/><TextBox x:Name="VCOutput"/></DockPanel>
   </StackPanel></Border>
   <StackPanel Grid.Row="4"><TextBlock x:Name="VCStatus" Text="Ready. Drop SVG or SVGZ files to begin." Foreground="#9AADC4" TextWrapping="Wrap"/><ProgressBar x:Name="VCProgress" Height="6" Margin="0,8,0,12" Minimum="0" Maximum="100" Foreground="#38BDF8" Background="#263449"/><WrapPanel><Button x:Name="VCStart" Content="Convert queue" Background="#0877B5"/><Button x:Name="VCCancel" Content="Cancel" IsEnabled="False"/><Button x:Name="VCOpen" Content="Open output"/></WrapPanel></StackPanel>
  </Grid>
 <Grid x:Name="ConverterView" Margin="22" Visibility="Collapsed"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*" MinHeight="100"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel><TextBlock Text="MEDIAFORGE" FontSize="11" FontWeight="Bold" Foreground="#38BDF8"/><TextBlock Text="Transform your media." FontSize="29" FontWeight="SemiBold" Margin="0,4,0,0"/><TextBlock Text="Audio &amp; Video Converter  &#x2022;  Offline  &#x2022;  FFmpeg" Foreground="#9AADC4" Margin="0,5,0,12"/></StackPanel>
  <WrapPanel Grid.Row="1" Margin="0,0,0,12"><Button x:Name="Add" Content="+ Add files" ToolTip="Choose multiple audio or video files"/><Button x:Name="Remove" Content="Remove selected"/><Button x:Name="Clear" Content="Clear queue"/><TextBlock x:Name="Count" Text="0 files" Foreground="#9AADC4"/></WrapPanel>
  <Border Grid.Row="2" Background="#172130" CornerRadius="10" Padding="10"><Grid><ListView x:Name="Files" Background="#172130" Foreground="#E6EAF2" BorderThickness="0" SelectionMode="Extended" ScrollViewer.HorizontalScrollBarVisibility="Auto" ScrollViewer.VerticalScrollBarVisibility="Auto"><ListView.View><GridView><GridViewColumn Header="FILE NAME" Width="340" CellTemplate="{StaticResource QueueFileNameTemplate}"/><GridViewColumn Header="STATUS" Width="240" DisplayMemberBinding="{Binding Status}"/></GridView></ListView.View></ListView><Grid Margin="0,36,0,0" IsHitTestVisible="False"><StackPanel x:Name="EmptyQueue" HorizontalAlignment="Center" VerticalAlignment="Center"><StackPanel Orientation="Horizontal" HorizontalAlignment="Center"><TextBlock Text="&#x2295;" FontSize="19" Foreground="#38BDF8" Margin="0,0,8,0"/><TextBlock Text="Drop media files here" FontSize="16" FontWeight="SemiBold"/></StackPanel><TextBlock Text="or choose Add files to build your queue" FontSize="12" Foreground="#9AADC4" HorizontalAlignment="Center" Margin="0,3,0,0"/></StackPanel></Grid></Grid></Border>
  <Border Grid.Row="3" Background="#172130" CornerRadius="10" Padding="13" Margin="0,12,0,12"><StackPanel>
   <WrapPanel><StackPanel><TextBlock Text="OUTPUT FORMAT" Foreground="#9AADC4" FontSize="10"/><ComboBox x:Name="Format"/></StackPanel><StackPanel><TextBlock Text="AUDIO BITRATE" Foreground="#9AADC4" FontSize="10"/><ComboBox x:Name="Bitrate"/></StackPanel><StackPanel><TextBlock Text="VIDEO HEIGHT" Foreground="#9AADC4" FontSize="10"/><ComboBox x:Name="Height"/></StackPanel><StackPanel><TextBlock Text="AUDIO TO VIDEO" Foreground="#9AADC4" FontSize="10"/><ComboBox x:Name="Visual"/></StackPanel><CheckBox x:Name="Metadata" Content="Remove metadata" VerticalAlignment="Bottom" Foreground="#E6EAF2" Margin="0,0,0,6"/></WrapPanel>
   <DockPanel Margin="0,12,0,0" Height="38"><Button x:Name="CoverButton" DockPanel.Dock="Right" Content="Cover image"/><Button x:Name="CoverClear" DockPanel.Dock="Right" Content="Clear cover"/><TextBox x:Name="Cover" IsReadOnly="True" ToolTip="Optional JPG or PNG used for audio-to-video"/></DockPanel>
   <DockPanel Margin="0,8,0,0" Height="38"><Button x:Name="Browse" DockPanel.Dock="Right" Content="Output folder"/><TextBox x:Name="Output" ToolTip="Choose a local output folder"/></DockPanel>
  </StackPanel></Border>
  <StackPanel Grid.Row="4"><TextBlock x:Name="Status" Text="Ready. Drop media files to begin." Foreground="#9AADC4" TextWrapping="Wrap"/><ProgressBar x:Name="Progress" Height="6" Margin="0,8,0,12" Minimum="0" Maximum="100" Foreground="#38BDF8" Background="#263449" BorderThickness="0"/><WrapPanel><Button x:Name="Start" Content="Convert queue" Background="#0877B5"/><Button x:Name="Cancel" Content="Cancel" IsEnabled="False"/><Button x:Name="OpenOutput" Content="Open output"/></WrapPanel></StackPanel>
 </Grid>
  </Grid>
 </DockPanel>
</Window>
'@
$reader = New-Object Xml.XmlNodeReader $xaml
$script:Window = [Windows.Markup.XamlReader]::Load($reader)
try { $script:Window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new((Join-Path $script:Root 'MediaForge.ico'))) } catch {}
# Keep native window controls and resizing; request a dark caption on supported Windows builds.
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MediaForgeCaption {
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}
'@
    $script:Window.Add_SourceInitialized({
        try {
            $handle = (New-Object Windows.Interop.WindowInteropHelper $script:Window).Handle
            $dark = 1; $caption = 0x001F1510; $text = 0x00F2EAE6
            if ([MediaForgeCaption]::DwmSetWindowAttribute($handle,20,[ref]$dark,4) -ne 0) { [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,19,[ref]$dark,4) }
            [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,35,[ref]$caption,4)
            [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,36,[ref]$text,4)
        } catch { }
    })
} catch { }
$ui = @{}
foreach ($name in @('Add','Remove','Clear','Count','Files','EmptyQueue','Format','Bitrate','Height','Visual','Metadata','CoverButton','CoverClear','Cover','Browse','Output','Status','Progress','Start','Cancel','OpenOutput')) { $ui[$name] = $script:Window.FindName($name) }
$ui.Files.ItemsSource = $script:Queue
function New-HelpTip([string]$Heading, [string]$Detail) {
    $tip = New-Object Windows.Controls.ToolTip
    $tip.Style = $script:Window.FindResource([Windows.Controls.ToolTip])
    $panel = New-Object Windows.Controls.StackPanel
    $title = New-Object Windows.Controls.TextBlock
    $title.Text = $Heading; $title.FontWeight = 'SemiBold'; $title.FontSize = 14; $title.Foreground = '#38BDF8'
    $description = New-Object Windows.Controls.TextBlock
    $description.Text = $Detail; $description.TextWrapping = 'Wrap'; $description.MaxWidth = 278; $description.Margin = '0,5,0,0'
    [void]$panel.Children.Add($title); [void]$panel.Children.Add($description)
    $tip.Content = $panel
    return $tip
}
function New-FormatTip([string]$Format) { New-HelpTip $Format $script:FormatHelp[$Format] }
function New-BitrateTip([int]$Rate) { New-HelpTip "$Rate kbps" ($script:BitrateHelp[$Rate] + ' Actual size varies by codec; higher bitrate cannot restore lost quality.') }
$ui.Format.SelectedValuePath = 'Content'
foreach ($format in $script:Formats) {
    $name = $format.ToUpperInvariant()
    $choice = New-Object Windows.Controls.ComboBoxItem
    $choice.Content = $name
    $choice.ToolTip = New-FormatTip $name
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($choice,350)
    [Windows.Controls.ToolTipService]::SetShowDuration($choice,12000)
    [Windows.Controls.ToolTipService]::SetPlacement($choice,[Windows.Controls.Primitives.PlacementMode]::Right)
    [void]$ui.Format.Items.Add($choice)
}
$ui.Format.SelectedValue = 'MP3'
[Windows.Controls.ToolTipService]::SetInitialShowDelay($ui.Format,350)
[Windows.Controls.ToolTipService]::SetShowDuration($ui.Format,12000)
$ui.Bitrate.SelectedValuePath = 'Tag'
foreach ($rate in @(128,192,256,320)) {
    $choice = New-Object Windows.Controls.ComboBoxItem
    $choice.Content = "$rate kbps"; $choice.Tag = $rate
    $choice.ToolTip = New-BitrateTip $rate
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($choice,350)
    [Windows.Controls.ToolTipService]::SetShowDuration($choice,12000)
    [Windows.Controls.ToolTipService]::SetPlacement($choice,[Windows.Controls.Primitives.PlacementMode]::Right)
    [void]$ui.Bitrate.Items.Add($choice)
}
$ui.Bitrate.SelectedValue = 192
[Windows.Controls.ToolTipService]::SetInitialShowDelay($ui.Bitrate,350)
[Windows.Controls.ToolTipService]::SetShowDuration($ui.Bitrate,12000)
[Windows.Controls.ToolTipService]::SetShowOnDisabled($ui.Bitrate,$true)
foreach ($height in @(480,720,1080)) { [void]$ui.Height.Items.Add($height) }; $ui.Height.SelectedItem = 720
foreach ($mode in @('Black background','Waveform')) { [void]$ui.Visual.Items.Add($mode) }; $ui.Visual.SelectedIndex = 0
$ui.Output.Text = [Environment]::GetFolderPath('MyDocuments')

# ============================================================================
# 06 | Queue management and local output selection
# ============================================================================
function Update-Queue {
    $ui.Count.Text = "$($script:Queue.Count) files"; $ui.EmptyQueue.Visibility = if ($script:Queue.Count) { 'Collapsed' } else { 'Visible' }; $ui.Files.Items.Refresh()
    Update-ConversionOutputDisplay $ui.Output $script:Queue ([string]$ui.Format.SelectedItem.Content).ToLowerInvariant() 'FinalPath'
}
function Add-Files([string[]]$Paths) {
    if ($script:Batch) { return }
    $rejected = 0
    foreach ($path in $Paths) {
        try {
            $full = Get-LocalPath $path
            if ([IO.Path]::GetExtension($full).TrimStart('.').ToLowerInvariant() -notin $script:Formats) { throw 'Unsupported media extension.' }
            if (@($script:Queue | Where-Object Path -eq $full).Count -eq 0) { $script:Queue.Add([pscustomobject]@{Name=[IO.Path]::GetFileName($full);Path=$full;Status='Queued';TempPath='';ProgressPath='';FinalPath='';Duration=0}) }
        } catch { $rejected++ }
    }
    Update-Queue
    $ui.Status.Text = if ($rejected) { "$rejected unsupported or non-local file(s) skipped." } else { 'Ready to convert.' }
}
function Update-FormatControls {
    $format = [string]$ui.Format.SelectedItem.Content
    if ($script:FormatHelp.ContainsKey($format)) { $ui.Format.ToolTip = New-FormatTip $format }
    $idle = -not [bool]$script:Batch
    $video = $format -in @('MP4','MKV','MOV','WEBM','AVI')
    $ui.Bitrate.IsEnabled = $idle -and $format -notin @('WAV','FLAC')
    Update-BitrateHelp
    foreach ($name in @('Height','Visual','Cover','CoverButton','CoverClear')) { $ui[$name].IsEnabled = $idle -and $video }
    Update-ConversionOutputDisplay $ui.Output $script:Queue $format.ToLowerInvariant() 'FinalPath'
}
function Update-BitrateHelp {
    if ([string]$ui.Format.SelectedItem.Content -in @('WAV','FLAC')) {
        $ui.Bitrate.ToolTip = New-HelpTip 'Lossless audio' 'Bitrate selection is not applicable to WAV or FLAC. Size depends on the audio properties and format.'
    } elseif ($ui.Bitrate.SelectedItem) { $ui.Bitrate.ToolTip = New-BitrateTip ([int]$ui.Bitrate.SelectedItem.Tag) }
}
function Set-Busy([bool]$Busy) {
    foreach ($name in @('Add','Remove','Clear','Format','Bitrate','Height','Visual','Metadata','CoverButton','CoverClear','Browse','Output','Start')) { $ui[$name].IsEnabled = -not $Busy }
    $ui.Cancel.IsEnabled = $Busy
    if (-not $Busy) { Update-FormatControls } else { $ui.Cover.IsEnabled = $false }
}
function Clear-Temporary($Item) {
    foreach ($p in @($Item.TempPath,$Item.ProgressPath)) { if ($p -and [IO.File]::Exists($p)) { try { [IO.File]::Delete($p) } catch {} } }
    $Item.TempPath = ''; $Item.ProgressPath = ''
}

# ============================================================================
# 07 | Sequential asynchronous conversion and progress
# ============================================================================
function Finish-Batch {
    $done = @($script:Queue | Where-Object Status -eq 'Completed').Count
    $failed = @($script:Queue | Where-Object Status -like 'Failed*').Count
    $cancelled = @($script:Queue | Where-Object Status -eq 'Cancelled').Count
    $folder = $script:Batch.Settings.Output
    $detail = if ($done -eq 1) { [string](@($script:Queue | Where-Object Status -eq 'Completed')[0].FinalPath) } else { '' }
    $singleOutput = if ($script:Queue.Count -eq 1 -and $done -eq 1) { $detail } else { '' }
    $ui.Status.Text = if ($script:Cancel) { "Cancelled. $done completed; $failed failed." } else { "Finished. $done completed; $failed failed." }
    $script:Batch = $null; $script:Current = $null; $ui.Progress.IsIndeterminate = $false; $ui.Progress.Value = 0
    Set-Busy $false; Update-Queue
    Show-MediaForgeCompletion -Owner $script:Window -Tool 'Media conversion' -Completed $done -Failed $failed -Cancelled $cancelled -OutputFolders $folder -OutputFile $singleOutput -Detail $detail
}
function Start-Next {
    $script:FailurePending = ''
    while (-not $script:Cancel -and $script:Batch.Index -lt $script:Batch.Items.Count) {
        $script:Current = $script:Batch.Items[$script:Batch.Index]; $script:Batch.Index++
        $item = $script:Current
        try {
            $item.Path = Get-LocalPath $item.Path
            $item.Status = 'Analyzing'; $script:Stage = 'probe'; $ui.Progress.IsIndeterminate = $true
            $ui.Status.Text = "Analyzing $($item.Name) ($($script:Batch.Index)/$($script:Batch.Items.Count))"
            $script:Engine = Start-Engine $script:FFprobe (Get-ProbeArguments $item.Path)
            Update-Queue; return
        } catch { $item.Status = 'Failed: could not start'; Clear-Temporary $item; Update-Queue }
    }
    if ($script:Cancel) { foreach ($item in $script:Batch.Items) { if ($item.Status -eq 'Queued') { $item.Status = 'Cancelled' } } }
    Finish-Batch
}
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
    if (-not $script:Engine) { return }
    $item = $script:Current
    try {
        if (-not $script:Engine.Process.HasExited) {
            if ($script:Cancel -or $script:FailurePending) { Stop-Engine; return }
            $now = [DateTime]::UtcNow
            if ($script:Stage -eq 'probe' -and ($now - $script:Engine.Started).TotalSeconds -gt $script:ProbeTimeoutSec) { throw 'Media analysis timed out.' }
            if ($script:Stage -eq 'convert') {
                if ([IO.File]::Exists($item.ProgressPath)) {
                    try {
                        $last = Get-Content -LiteralPath $item.ProgressPath -Tail 32 | Where-Object { $_ -match '^out_time_us=\d+$' } | Select-Object -Last 1
                        if ($last) {
                            $seconds = [double]($last -split '=')[1] / 1000000
                            if ($seconds -gt $script:Engine.LastProgress) { $script:Engine.LastProgress = $seconds; $script:Engine.LastProgressAt = $now }
                            if ($item.Duration -gt 0) { $ui.Progress.Value = [math]::Min(99,($seconds / $item.Duration * 100)) }
                        }
                    } catch {}
                }
                if (($now - $script:Engine.LastProgressAt).TotalSeconds -ge $script:VideoIdleSec) { throw 'Conversion stopped: no encoding progress for 10 minutes.' }
            }
            return
        }
        $result = Get-EngineResult
        if ($script:Cancel) { $item.Status = 'Cancelled'; Clear-Temporary $item; Start-Next; return }
        if ($script:FailurePending) { throw $script:FailurePending }
        if ($result.Code -ne 0) { throw ('FFmpeg/FFprobe: ' + ($result.Error -split '\r?\n' | Select-Object -First 1)) }
        if ($script:Stage -eq 'probe') {
            $probe = $result.Out | ConvertFrom-Json
            $duration = 0.0; [void][double]::TryParse([string]$probe.format.duration,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$duration); $item.Duration = $duration
            $settings = $script:Batch.Settings
            $folder = Get-LocalPath $settings.Output -Directory
            $item.FinalPath = Get-UniqueOutput $item.Path $folder $settings.Format
            $id = [Guid]::NewGuid().ToString('N')
            $item.TempPath = Join-Path $folder ".media-$id.$($settings.Format)"
            $item.ProgressPath = Join-Path $folder ".media-$id.progress"
            $argsList = Get-ConversionArguments $item $settings $probe
            $item.Status = 'Converting'; $script:Stage = 'convert'; $ui.Progress.Value = 0; $ui.Progress.IsIndeterminate = $duration -le 0
            $ui.Status.Text = "Converting $($item.Name) ($($script:Batch.Index)/$($script:Batch.Items.Count))"
            $script:Engine = Start-Engine $script:FFmpeg $argsList
            Update-Queue
        } else {
            if (-not [IO.File]::Exists($item.TempPath) -or (Get-Item -LiteralPath $item.TempPath).Length -eq 0) { throw 'No output was created.' }
            # File.Move does not overwrite an existing destination.
            [IO.File]::Move($item.TempPath,$item.FinalPath)
            $item.Status = 'Completed'; Clear-Temporary $item; Start-Next
        }
    } catch {
        if ($script:Engine -and -not $script:Engine.Process.HasExited) {
            $script:FailurePending = $_.Exception.Message
            $ui.Status.Text = 'Stopping unresponsive engine...'
            Stop-Engine; return
        }
        if ($script:Engine) { try { [void](Get-EngineResult) } catch {} }
        $item.Status = 'Failed: ' + $_.Exception.Message.Substring(0,[math]::Min(120,$_.Exception.Message.Length))
        Clear-Temporary $item; Update-Queue; Start-Next
    }
})

# ============================================================================
# 08 | UI event bindings and shutdown
# ============================================================================
$ui.Add.Add_Click({ $d = New-Object Microsoft.Win32.OpenFileDialog; $d.Multiselect=$true; $d.Filter='Media files|*.mp4;*.mkv;*.mov;*.webm;*.avi;*.mp3;*.wav;*.flac;*.aac;*.ogg;*.m4a|All files|*.*'; if ($d.ShowDialog()) { Add-Files $d.FileNames } })
$ui.Remove.Add_Click({ foreach ($item in @($ui.Files.SelectedItems)) { [void]$script:Queue.Remove($item) }; Update-Queue })
$ui.Clear.Add_Click({ $script:Queue.Clear(); Update-Queue })

$ui.Browse.Add_Click({ $d=New-Object Windows.Forms.FolderBrowserDialog; try { if ($d.ShowDialog() -eq 'OK') { Set-ConversionOutputFolder $ui.Output (Get-LocalPath $d.SelectedPath -Directory); Update-Queue } } catch { $ui.Status.Text=$_.Exception.Message } finally { $d.Dispose() } })
$ui.CoverButton.Add_Click({ $d=New-Object Microsoft.Win32.OpenFileDialog; $d.Filter='Cover artwork|*.png;*.jpg;*.jpeg'; if ($d.ShowDialog()) { try { $ui.Cover.Text=Get-LocalPath $d.FileName } catch { $ui.Status.Text=$_.Exception.Message } } })
$ui.CoverClear.Add_Click({ $ui.Cover.Text='' })
$ui.Format.Add_SelectionChanged({ Update-FormatControls })
$ui.Bitrate.Add_SelectionChanged({ Update-BitrateHelp })
Update-FormatControls
$ui.OpenOutput.Add_Click({ try { $dir=Get-LocalPath (Get-ConversionOutputFolder $ui.Output) -Directory; $file=Get-ConversionCompletedFile $ui.Output $script:Queue ([string]$ui.Format.SelectedItem.Content).ToLowerInvariant() 'FinalPath'; Open-MediaForgeOutput $dir $file } catch { $ui.Status.Text=$_.Exception.Message } })
$ui.Start.Add_Click({
    if ($script:Batch -or -not $script:Queue.Count) { return }
    try {
        [void](Get-LocalPath $script:FFmpeg); [void](Get-LocalPath $script:FFprobe)
        $folder=Get-LocalPath (Get-ConversionOutputFolder $ui.Output) -Directory
        $cover = if ($ui.Cover.IsEnabled -and $ui.Cover.Text) { Get-LocalPath $ui.Cover.Text } else { '' }
        if ($cover -and [IO.Path]::GetExtension($cover).ToLowerInvariant() -notin @('.png','.jpg','.jpeg')) { throw 'Cover must be PNG or JPEG.' }
        $settings=[pscustomobject]@{Format=([string]$ui.Format.SelectedItem.Content).ToLowerInvariant();Bitrate=[int]$ui.Bitrate.SelectedItem.Tag;Height=[int]$ui.Height.SelectedItem;Visual=$ui.Visual.SelectedItem;Cover=$cover;Output=$folder;RemoveMetadata=[bool]$ui.Metadata.IsChecked}
        foreach ($item in $script:Queue) { $item.Status='Queued'; $item.FinalPath='' }
        $script:Cancel=$false; $script:Batch=[pscustomobject]@{Items=@($script:Queue);Index=0;Settings=$settings}; Set-Busy $true; Start-Next
    } catch { $ui.Status.Text = 'Check dependencies and output folder: ' + $_.Exception.Message }
})
$ui.Cancel.Add_Click({ if ($script:Batch) { $script:Cancel=$true; $ui.Status.Text='Cancelling...'; Stop-Engine } })
$script:Window.Add_Closing({ param($sender,$e) if ($script:Batch) { $e.Cancel=$true; $ui.Status.Text='Cancel the active conversion before closing.' } })
# ============================================================================
# 09 | Unified navigation and local tab preferences
# ============================================================================
Import-Module (Join-Path $script:Root 'CompletionDialog.psm1') -DisableNameChecking
Import-Module (Join-Path $script:Root 'Compression.psm1') -ArgumentList @($script:Window, [bool]$ValidateUI) -Force -DisableNameChecking
. (Join-Path $script:Root 'ImageConverter.ps1')
# ---- Last active tool preference ----
$script:ViewPreference = Join-Path $env:LOCALAPPDATA 'MediaForge\last-view.txt'
function Get-LastMediaView([string]$Path) {
    try {
        $file = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($file.PSIsContainer -or $file.Length -gt 32 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return 'video' }
        [void](Get-LocalPath $Path)
        $value = [IO.File]::ReadAllText($Path).Trim()
        if ($value -cin @('video','image','imageconvert','svgconvert','convert')) { return $value }
    } catch {}
    return 'video'
}
function Save-LastMediaView([string]$Path, [string]$Mode) {
    if ($Mode -cnotin @('video','image','imageconvert','svgconvert','convert')) { return }
    try {
        $folder = Split-Path $Path -Parent
        if (-not [IO.Directory]::Exists($folder)) { [void][IO.Directory]::CreateDirectory($folder) }
        [void](Get-LocalPath $folder -Directory)
        if (Test-Path -LiteralPath $Path) { [void](Get-LocalPath $Path) }
        [IO.File]::WriteAllText($Path, $Mode, [Text.Encoding]::ASCII)
    } catch {} # A missing/unwritable preference must never prevent startup or shutdown.
}
# ---- Navigation and visibility ----
$script:ActiveView = 'video'
$script:ConverterView = $script:Window.FindName('ConverterView')
$script:CompressionHost = $script:Window.FindName('CompressionHost')
function Select-MediaView([string]$Mode) {
    if ($script:Batch -or $script:ImageConvertBatch -or (Test-CompressionBusy)) {
        [void][Windows.MessageBox]::Show('Finish or cancel the active operation before switching tools.','MediaForge')
        return
    }
    $script:ActiveView = $Mode
    $script:ConverterView.Visibility = if ($Mode -eq 'convert') { 'Visible' } else { 'Collapsed' }
    $script:Window.FindName('ImageConverterView').Visibility = if ($Mode -eq 'imageconvert') { 'Visible' } else { 'Collapsed' }
    $script:Window.FindName('SvgConverterView').Visibility = if ($Mode -eq 'svgconvert') { 'Visible' } else { 'Collapsed' }
    if ($Mode -in @('imageconvert','svgconvert')) { Select-ImageConvertView $Mode }
    $script:CompressionHost.Visibility = if ($Mode -in @('video','image')) { 'Visible' } else { 'Collapsed' }
    if ($Mode -in @('video','image')) { Select-CompressionMode $Mode; $Mode = Get-CompressionMode; $script:ActiveView = $Mode }
    foreach ($pair in @(@('NavVideo','video'),@('NavImage','image'),@('NavImageConvert','imageconvert'),@('NavSvgConvert','svgconvert'),@('NavConvert','convert'))) {
        $script:Window.FindName($pair[0]).Background = if ($Mode -eq $pair[1]) { '#0877B5' } else { '#263449' }
    }
}
$script:Window.FindName('NavVideo').Add_Click({ Select-MediaView 'video' })
$script:Window.FindName('NavImage').Add_Click({ Select-MediaView 'image' })
$script:Window.FindName('NavImageConvert').Add_Click({ Select-MediaView 'imageconvert' })
$script:Window.FindName('NavSvgConvert').Add_Click({ Select-MediaView 'svgconvert' })
$script:Window.FindName('NavConvert').Add_Click({ Select-MediaView 'convert' })
Select-MediaView $(if ($ValidateUI) { 'video' } else { Get-LastMediaView $script:ViewPreference })
# ---- Shared drag-and-drop routing ----
$script:Window.Add_PreviewDragOver({
    param($sender,$e)
    $e.Effects = if (-not $script:Batch -and -not $script:ImageConvertBatch -and -not (Test-CompressionBusy) -and $e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { [Windows.DragDropEffects]::Copy } else { [Windows.DragDropEffects]::None }
    $e.Handled = $true
})
$script:Window.Add_PreviewDrop({
    param($sender,$e)
    if (-not $script:Batch -and -not $script:ImageConvertBatch -and -not (Test-CompressionBusy) -and $e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) {
        $paths = $e.Data.GetData([Windows.DataFormats]::FileDrop)
        if ($script:ActiveView -eq 'convert') { Add-Files $paths } elseif ($script:ActiveView -in @('imageconvert','svgconvert')) { Add-ImageConvertFiles $paths } else { Add-CompressionFiles $paths }
    }
    $e.Handled = $true
})

# ============================================================================
# 10 | Optional GitHub release updates
# ============================================================================
Import-Module (Join-Path $script:Root 'Updater.psm1') -Force -DisableNameChecking
$script:PendingInstaller = $null
$script:UpdateButton = $script:Window.FindName('CheckUpdates')
$script:UpdateButton.Add_Click({
    if ($script:Batch -or $script:ImageConvertBatch -or (Test-CompressionBusy)) { [void][Windows.MessageBox]::Show('Finish or cancel the active media operation before checking for updates.','MediaForge'); return }
    $script:UpdateButton.IsEnabled = $false
    try {
        $result = Show-MediaForgeUpdater $script:Window $script:AppVersion
        if ($result) {
            $script:PendingInstaller = $result
            $script:Window.Close()
        }
    } catch { [void][Windows.MessageBox]::Show('Unable to check for updates: ' + $_.Exception.Message,'MediaForge') }
    finally { $script:UpdateButton.IsEnabled = $true }
})

# ============================================================================
# 11 | Interface validation and application lifecycle
# ============================================================================
if ($ValidateUI) {
    if ([MediaForgeShellIdentity]::GetIdentity() -cne $script:AppUserModelID -or -not $script:Window.Icon) { throw 'Taskbar identity or application icon validation failed.' }
    Test-MediaForgeUpdater
    Show-MediaForgeUpdater $script:Window $script:AppVersion -ValidateUI
    if (-not $script:UpdateButton) { throw 'Update button is missing.' }
    if ($script:ActiveView -ne 'video' -or $script:CompressionHost.Visibility -ne 'Visible' -or $script:ConverterView.Visibility -ne 'Collapsed') { throw 'Default video compressor view failed.' }
    Test-CompressionView
    Test-ConversionOutputDisplay
    Show-MediaForgeCompletion -Owner $script:Window -Tool 'Image conversion' -Completed 1 -OutputFolders $script:Root -OutputFile (Join-Path $script:Root 'MediaForge.png') -ValidateUI
    Show-MediaForgeCompletion -Owner $script:Window -Tool 'Video compression' -Completed 2 -Failed 1 -OutputFolders $script:Root -Detail 'Sample output' -ValidateUI
    Show-MediaForgeCompletion -Owner $script:Window -Tool 'Image conversion' -Completed 0 -Cancelled 1 -ValidateUI
    Select-MediaView 'imageconvert'
    if ($script:Window.FindName('ImageConverterView').Visibility -ne 'Visible') { throw 'Image converter navigation failed.' }
    Test-ImageConverterView
    Select-MediaView 'svgconvert'
    if ($script:Window.FindName('SvgConverterView').Visibility -ne 'Visible' -or $script:Window.FindName('ImageConverterView').Visibility -ne 'Collapsed') { throw 'SVG converter navigation failed.' }
    Test-SvgConverterView
    Select-MediaView 'video'
    if ($script:CompressionHost.Visibility -ne 'Visible') { throw 'Compression navigation failed.' }
    Select-MediaView 'image'
    Select-MediaView 'convert'
    if ($script:ConverterView.Visibility -ne 'Visible') { throw 'Converter navigation failed.' }
    foreach ($choice in $ui.Bitrate.Items) { if (-not $choice.ToolTip -or -not $script:BitrateHelp.ContainsKey([int]$choice.Tag)) { throw 'Missing bitrate tooltip.' }; [void]$choice.ToolTip.ApplyTemplate() }
    $ui.Bitrate.SelectedValue = 320
    if ($ui.Bitrate.ToolTip.Content.Children[0].Text -ne '320 kbps') { throw 'Selected bitrate tooltip failed.' }
    $ui.Bitrate.SelectedValue = 192
    if ($ui.Height.IsEnabled -or $ui.Visual.IsEnabled -or $ui.Cover.IsEnabled -or -not $ui.Bitrate.IsEnabled) { throw 'MP3 setting availability failed.' }
    foreach ($choice in $ui.Format.Items) { if (-not $choice.ToolTip -or -not $script:FormatHelp.ContainsKey([string]$choice.Content)) { throw 'Missing format tooltip.' }; [void]$choice.ToolTip.ApplyTemplate() }
    $ui.Format.SelectedValue = 'MP4'
    if (-not $ui.Height.IsEnabled -or -not $ui.Visual.IsEnabled -or -not $ui.Cover.IsEnabled) { throw 'MP4 setting availability failed.' }
    $ui.Format.SelectedValue = 'FLAC'
    if ($ui.Bitrate.IsEnabled -or $ui.Height.IsEnabled) { throw 'FLAC setting availability failed.' }
    $ui.Format.SelectedValue = 'MP3'
    if ($ui.Format.ToolTip.Content.Children[0].Text -ne 'MP3') { throw 'Selected format tooltip failed.' }
    $script:Window.Measure([Windows.Size]::new(900,760))
    $script:Window.Arrange([Windows.Rect]::new(0,0,900,760))
    $script:Window.UpdateLayout()
    foreach ($key in @('Format','Bitrate','Visual','Metadata','Files','Progress','Output')) { [void]$ui[$key].ApplyTemplate() }
    # Exercise the content at the smallest supported window size, allowing for window chrome.
    $content = $script:Window.Content
    $content.Measure([Windows.Size]::new(744,660))
    $content.Arrange([Windows.Rect]::new(0,0,744,660))
    $content.UpdateLayout()
    $empty = $ui.EmptyQueue
    $available = $empty.Parent.ActualHeight
    if ($empty.DesiredSize.Height -gt ($available + 0.5)) { throw 'Empty queue instructions do not fit at minimum size.' }
    Write-Output 'WPF interface, control templates and event bindings loaded successfully.'; return
}
$timer.Start()
try {
    [void]$script:Window.ShowDialog()
    # Compression can switch modes automatically when a different media type is dropped.
    $lastView = if ($script:ActiveView -in @('convert','imageconvert','svgconvert')) { $script:ActiveView } else { Get-CompressionMode }
    Save-LastMediaView $script:ViewPreference $lastView
} finally { $timer.Stop(); $script:ImageConvertTimer.Stop(); Stop-Engine }
if ($script:PendingInstaller) {
    try {
        # Verify once more immediately before handing control to normal, visible Windows Setup.
        [void](Test-MediaForgeInstaller $script:PendingInstaller.Update $script:PendingInstaller.Path)
        Start-Process -FilePath $script:PendingInstaller.Path
    } catch { [void][Windows.MessageBox]::Show('Unable to open the verified installer: ' + $_.Exception.Message,'MediaForge') }
}
