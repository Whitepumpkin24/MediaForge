#Requires -Version 5.1
# MediaForge 2.5.1 compression module | FFmpeg, ImageMagick and CaesiumCLT.
param($Window, [bool]$ValidateUI = $false)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms,System.Drawing
Import-Module (Join-Path $PSScriptRoot 'CompletionDialog.psm1') -DisableNameChecking

# =====================================================================
# 1. CONFIG
# =====================================================================
$script:AppName = 'MediaForge'
$script:Cfg = @{
    MaxMB          = 10000  # largest accepted target size
    MarginCpu      = 0.95   # Two-pass CPU encoders use a 5% target-size safety margin.
    MarginGpu      = 0.92   # 1-pass GPU VBR is looser -> 8% safety margin
    MinVideoKbps   = 50     # below this the video target is refused
    LowQualityKbps = 300    # below this the user is warned
    TimerMs        = 500    # video progress polling interval
    ImageTimerMs   = 150    # each image attempt is short, so poll faster
    ImgQualityMax  = 95     # first quality tried
    ImgQualityMin  = 45     # below this the picture is shrunk instead of degraded further
    ImgScaleMin    = 20     # minimum permitted resolution percentage
    ImgScaleMargin = 0.98   # safety margin when estimating resolution
    CaesiumPngOpt  = 6      # lossless PNG optimization level (0-6)
    ErrorLogMax    = 5MB    # maximum size of each new error log
    ErrorLogKeep   = 3      # number of rotated error logs to retain
    ProbeTimeoutMs = 30000  # bounded media analysis
    GpuTimeoutMs   = 15000  # per GPU capability test
    ImageTimeoutSec = 300   # per image compression attempt
    VideoIdleSec   = 600    # no advancing encoding progress; not a total time cap
}
$script:AppData = Join-Path $env:LOCALAPPDATA 'MediaForge'
$script:ErrLog  = Join-Path $script:AppData 'error.log'

# Accepted input types by compression engine.
$script:VideoExts = @('.mp4', '.mkv', '.mov', '.avi', '.wmv', '.webm', '.flv', '.m4v')
$script:ImageExts = @{ '.jpg' = 'JPEG'; '.jpeg' = 'JPEG'; '.png' = 'PNG'; '.webp' = 'WEBP'; '.bmp' = 'BMP'; '.tif' = 'TIFF'; '.tiff' = 'TIFF' }
$script:CaesiumExts = @('.jpg', '.jpeg', '.png', '.webp')   # tested input formats
$script:VideoDemuxers = 'mov,matroska,webm,avi,asf,flv'

# Encoder table. Opts are the same options used for the real encode AND for the detection test.
$script:Encoders = @(
    @{ Id = 'h264_nvenc'; Name = 'NVIDIA NVENC (GPU)';     Gpu = $true; Opts = '-preset p5 -tune hq -rc vbr' },
    @{ Id = 'h264_qsv';   Name = 'Intel Quick Sync (GPU)'; Gpu = $true; Opts = '-preset slow' },
    @{ Id = 'h264_amf';   Name = 'AMD AMF (GPU)';          Gpu = $true; Opts = '-quality quality -rc vbr_peak' }
)
$script:CpuEncoder = @{ Id = 'libx264';    Name = 'CPU (x264)'; Gpu = $false; Opts = '-preset medium' }
$script:HevcEncoders = @(
    @{ Id = 'hevc_nvenc'; Name = 'NVIDIA NVENC (H.265 GPU)'; Gpu = $true; Opts = '-preset p5 -tune hq -rc vbr' },
    @{ Id = 'hevc_qsv';   Name = 'Intel Quick Sync (H.265 GPU)'; Gpu = $true; Opts = '-preset slow' },
    @{ Id = 'hevc_amf';   Name = 'AMD AMF (H.265 GPU)'; Gpu = $true; Opts = '-quality quality -rc vbr_peak' }
)
$script:HevcCpuEncoder = @{ Id = 'libx265'; Name = 'CPU (x265 / H.265)'; Gpu = $false; Opts = '-preset medium' }
$script:Vp9Encoder = @{ Id = 'libvpx-vp9'; Name = 'CPU (VP9)';  Gpu = $false; Opts = '-deadline good -cpu-used 4 -row-mt 1' }
$script:Av1Encoder = @{ Id = 'libaom-av1'; Name = 'CPU (AV1)'; Gpu = $false; Opts = '-cpu-used 6 -row-mt 1' }

# Output formats. Container and video codec are independent; WebM uses Opus.
$script:Formats = @(
    @{ Name = 'MP4  - H.264 + AAC (most compatible)'; Ext = '.mp4';  Muxer = 'mp4';      Kind = 'h264'; Flags = '-movflags +faststart' },
    @{ Name = 'MKV  - H.264 + AAC (flexible container)'; Ext = '.mkv';  Muxer = 'matroska'; Kind = 'h264'; Flags = '' },
    @{ Name = 'MOV  - H.264 + AAC (Apple / editors)'; Ext = '.mov';  Muxer = 'mov';      Kind = 'h264'; Flags = '-movflags +faststart' },
    @{ Name = 'MP4  - H.265 + AAC (efficient compression)'; Ext = '.mp4';  Muxer = 'mp4';      Kind = 'hevc'; Flags = '-movflags +faststart -tag:v hvc1' },
    @{ Name = 'MKV  - H.265 + AAC (flexible container)';    Ext = '.mkv';  Muxer = 'matroska'; Kind = 'hevc'; Flags = '' },
    @{ Name = 'MOV  - H.265 + AAC (Apple HEVC)';           Ext = '.mov';  Muxer = 'mov';      Kind = 'hevc'; Flags = '-movflags +faststart -tag:v hvc1' },
    @{ Name = 'WebM - VP9 + Opus (CPU only, slower)'; Ext = '.webm'; Muxer = 'webm';     Kind = 'vp9';  Flags = '' },
    @{ Name = 'MP4 - AV1 + AAC (efficient, CPU only)'; Ext = '.mp4'; Muxer = 'mp4'; Kind = 'av1'; Flags = '-movflags +faststart' },
    @{ Name = 'MKV - AV1 + AAC (efficient, CPU only)'; Ext = '.mkv'; Muxer = 'matroska'; Kind = 'av1'; Flags = '' },
    @{ Name = 'WebM - AV1 + Opus (CPU only)'; Ext = '.webm'; Muxer = 'webm'; Kind = 'av1'; Flags = '' }
)

# Image output formats. JPG/WebP use quality search; PNG uses lossless optimization and resizing.
$script:ImageFormats = @(
    @{ Name = 'JPG  - best for photos (small, works everywhere)'; Ext = '.jpg';  Kind = 'jpg';  Coder = 'JPEG' },
    @{ Name = 'WebP - smaller than JPG (modern apps and web)';    Ext = '.webp'; Kind = 'webp'; Coder = 'WEBP' },
    @{ Name = 'PNG  - lossless (resize if needed)';             Ext = '.png';  Kind = 'png';  Coder = 'PNG' }
)

# =====================================================================
# 2. ERROR HANDLING + TOOL LOOKUP
# =====================================================================
# ---- 2A. Error reporting and bounded log rotation ----

function Show-Msg([string]$text, [string]$title = $script:AppName, [string]$buttons = 'OK', [string]$icon = 'Information') {
    return [System.Windows.Forms.MessageBox]::Show($text, $title, $buttons, $icon)
}

function Rotate-ErrorLog {
    # Check every destination before altering any log; never follow links.
    for ($i = 0; $i -le $script:Cfg.ErrorLogKeep; $i++) {
        $path = if ($i -eq 0) { $script:ErrLog } else { "$($script:ErrLog).$i" }
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw 'Unsafe error log path.'
        }
    }
    $oldest = "$($script:ErrLog).$($script:Cfg.ErrorLogKeep)"
    if ([IO.File]::Exists($oldest)) { Remove-Item -LiteralPath $oldest -Force -ErrorAction Stop }
    for ($i = $script:Cfg.ErrorLogKeep - 1; $i -ge 1; $i--) {
        $from = "$($script:ErrLog).$i"
        if ([IO.File]::Exists($from)) { Move-Item -LiteralPath $from -Destination "$($script:ErrLog).$($i + 1)" -ErrorAction Stop }
    }
    if ([IO.File]::Exists($script:ErrLog)) { Move-Item -LiteralPath $script:ErrLog -Destination "$($script:ErrLog).1" -ErrorAction Stop }
}

function Write-ErrorLog([string]$msg) {
    $mutex = $null; $locked = $false
    try {
        # Serialize rotation across app instances in the same Windows session.
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $mutex = New-Object System.Threading.Mutex($false, "Local\MediaForge.ErrorLog.$sid")
        try { $locked = $mutex.WaitOne(1000) } catch [System.Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { return }
        [void][IO.Directory]::CreateDirectory($script:AppData)
        $dir = Get-Item -LiteralPath $script:AppData -Force -ErrorAction Stop
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
        $item = Get-Item -LiteralPath $script:ErrLog -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) { return }

        $encoding = New-Object System.Text.UTF8Encoding($false)
        $entry = "[{0}] {1}`r`n" -f (Get-Date -Format 's'), $msg
        # Truncate exceptionally large entries so one error cannot fill a log.
        if ($encoding.GetByteCount($entry) -gt $script:Cfg.ErrorLogMax) {
            $limit = [int][math]::Floor(($script:Cfg.ErrorLogMax - 64) / 4)
            $entry = $entry.Substring(0, $limit) + " [truncated]`r`n"
        }
        $size = if ($item) { $item.Length } else { 0 }
        if ($size + $encoding.GetByteCount($entry) -gt $script:Cfg.ErrorLogMax) { Rotate-ErrorLog }
        [IO.File]::AppendAllText($script:ErrLog, $entry, $encoding)
    } catch {}
    finally {
        if ($locked) { $mutex.ReleaseMutex() }
        if ($mutex) { $mutex.Dispose() }
    }
}

# The console is hidden when launched from the shortcut, so errors must be shown in a dialog.
function Show-Fatal([string]$msg) {
    Write-ErrorLog $msg
    [void](Show-Msg ($msg + "`n`nDetails: " + $script:ErrLog) "$($script:AppName) - Error" 'OK' 'Error')
}

# ---- 2B. Local path validation and bounded engine analysis ----
function Get-CompressionLocalPath([string]$Path, [switch]$Directory, [switch]$AllowMissing) {
    if (-not $Path -or $Path -notmatch '^[A-Za-z]:[\\/]') { throw 'Select a local drive path.' }
    $full = [IO.Path]::GetFullPath($Path)
    if ($full.Substring(2).Contains(':')) { throw 'Alternate data streams are not supported.' }
    if ($full.Substring(3) -match '[<>"|?*]' -or ($full.Substring(3) -split '[\\/]' | Where-Object { $_ -match '[. ]$' })) { throw 'Invalid local path.' }
    $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($full))
    if ($drive.DriveType -notin @('Fixed','Removable','CDRom','Ram')) { throw 'Network drives are not supported.' }
    $item = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
    if (-not $item) {
        if (-not $AllowMissing -or $Directory) { throw 'File or folder does not exist.' }
        [void](Get-CompressionLocalPath (Split-Path $full -Parent) -Directory)
        return $full
    }
    if ([bool]$Directory -ne [bool]$item.PSIsContainer) { throw 'Unexpected file or folder type.' }
    $cursor = $item
    while ($null -ne $cursor) {
        if ($cursor.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Symbolic links and junctions are not supported.' }
        if ($cursor -is [IO.FileInfo]) { $cursor = $cursor.Directory } else { $cursor = $cursor.Parent }
    }
    return $full
}

function Test-CompressionLocalFile([string]$Path) {
    try { [void](Get-CompressionLocalPath $Path); return $true } catch { return $false }
}

function Quote-CompressionArgument([string]$Value) {
    if ($Value -ne '' -and $Value -notmatch '[\s"]') { return $Value }
    return '"' + ([regex]::Replace([regex]::Replace($Value, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"'
}

function Invoke-BoundedAnalysis([string]$Executable, [string[]]$Arguments, [int]$TimeoutMs) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Get-CompressionLocalPath $Executable
    $info.Arguments = ($Arguments | ForEach-Object { Quote-CompressionArgument $_ }) -join ' '
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try {
        if (-not $process.Start()) { throw 'Could not start media analysis.' }
        $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMs)) {
            try { $process.Kill() } catch {}
            [void]$process.WaitForExit(5000)
            throw 'Media analysis timed out.'
        }
        if (-not $stdout.Wait(1000) -or -not $stderr.Wait(1000)) { throw 'Media analysis output timed out.' }
        return [pscustomobject]@{ Code=$process.ExitCode; Out=$stdout.Result }
    } finally { $process.Dispose() }
}

# ---- 2C. Compression engine discovery ----
function Find-Tool([string]$name, [string]$subDir = '') {
    $dir = Join-Path $PSScriptRoot 'tools'
    if ($subDir) { $dir = Join-Path $dir $subDir }
    $path = Join-Path $dir "$name.exe"
    if (Test-CompressionLocalFile $path) { return (Get-CompressionLocalPath $path) }
    return $null
}

$script:ffmpeg  = Find-Tool 'ffmpeg'
$script:ffprobe = Find-Tool 'ffprobe'
if (-not $script:ffmpeg -or -not $script:ffprobe) {
    Show-Fatal "ffmpeg.exe / ffprobe.exe not found.`n`nPlace both files in the MediaForge tools folder."
    return
}
# Image engines are independently optional; at least one enables Image mode.
$script:magick = Find-Tool 'magick' 'imagemagick'
$script:caesium = Find-Tool 'caesiumclt' 'caesium'
$script:caesiumUnavailable = ''
if ($script:caesium) {
    try {
        $version = Invoke-BoundedAnalysis $script:caesium @('--version') $script:Cfg.ProbeTimeoutMs
        $versionText = [string]($version.Out -split '\r?\n' | Select-Object -First 1)
        if ($versionText -notmatch '(\d+\.\d+\.\d+)' -or [version]$Matches[1] -lt [version]'1.5.0') {
            throw 'CaesiumCLT 1.5.0 or newer is required.'
        }
    } catch {
        $script:caesiumUnavailable = $_.Exception.Message
        $script:caesium = $null
    }
}
$script:ImageEngines = @()
if ($script:magick)  { $script:ImageEngines += 'ImageMagick' }
if ($script:caesium) { $script:ImageEngines += 'CaesiumCLT' }

# =====================================================================
# 3. STATE
# =====================================================================
$script:detected    = $script:CpuEncoder   # replaced after the window opens
$script:detectedHevc = $null                 # detected on first use of an HEVC profile
$script:enc         = $script:CpuEncoder
$script:fmt         = $script:Formats[0]
$script:mode        = 'video'              # 'video' | 'image'
$script:modeLock    = $false               # true while Set-Mode updates the radio buttons
$script:busy        = $false
$script:proc        = $null
$script:inFile      = ''
$script:outFile     = ''
$script:outTmp      = ''                   # unique sibling .part file, published only on success
$script:outOverwrite = $false             # existing output may be replaced only with confirmation
$script:targetBytes = [long]0
$script:batchFiles = @()
$script:queues = @{ video = (New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'); image = (New-Object 'System.Collections.ObjectModel.ObservableCollection[object]') }
$script:batchJobs = @()
$script:batchActive = $false
$script:batchIndex = 0
$script:batchSuccess = 0
$script:batchFailed = 0
$script:batchPending = $false
$script:batchCancelled = $false

# video run
$script:pass        = 0
$script:totalPasses = 2
$script:margin      = $script:Cfg.MarginCpu
$script:duration    = 0.0
$script:vkbps       = 0
$script:akbps       = 128
$script:resolutionHeight = 0             # 0 = original size (even encoder dimensions)
$script:audioRate = 0                    # 0 = automatic audio bitrate

# image run
$script:imageEngine = 'ImageMagick'       # selected engine for the current run
$script:img         = $null                # search state (see Step-ImageSearch)
$script:imgSrc      = ''                   # private copy of the input inside the work folder
$script:imgTry      = ''                   # current attempt
$script:imgBest     = ''                   # best attempt that fit the target
$script:maxPx       = 0
$script:strip       = $true

# Info-line caches (avoid repeated analysis of the same selected file).
$script:durPath     = ''
$script:durVal      = 0.0
$script:dimPath     = ''
$script:dimVal      = ''
$script:InfoDefault = 'Pick a file to begin'

# Per-run paths are allocated after all user confirmations.
$script:workDir     = ''
$script:logBase     = ''
$script:progFile    = ''
$script:errFile     = ''

# ============================================================================
# 4. WPF COMPRESSION VIEW (uses the MediaForge window theme)
# ============================================================================
[xml]$compressionXaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Margin="22">
 <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*" MinHeight="110"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
 <StackPanel>
  <TextBlock Text="MEDIAFORGE" FontSize="11" FontWeight="Bold" Foreground="#38BDF8"/>
  <TextBlock x:Name="CompressionHeading" Text="Compress your video." FontSize="29" FontWeight="SemiBold" Margin="0,4,0,0"/>
  <TextBlock Text="Target file size per file  &#x2022;  Offline  &#x2022;  Batch compression" Foreground="#9AADC4" Margin="0,5,0,8"/>
 </StackPanel>
 <WrapPanel Grid.Row="1" Margin="0,0,0,8">
   <Button x:Name="btnIn" Content="+ Add files" ToolTip="Choose multiple files"/><Button x:Name="btnRemove" Content="Remove selected"/><Button x:Name="btnClear" Content="Clear queue"/><Button x:Name="btnTarget" Content="Edit target" ToolTip="Set a custom target for selected files or restore the default"/><TextBlock x:Name="queueCount" Text="0 files" Foreground="#9AADC4"/>
 </WrapPanel>
 <Border Grid.Row="2" Background="#172130" CornerRadius="10" Padding="10" Margin="0,0,0,8"><Grid>
  <ListView x:Name="queueList" Tag="True" Background="#172130" Foreground="#E6EAF2" BorderThickness="0" SelectionMode="Extended" ScrollViewer.HorizontalScrollBarVisibility="Auto" ScrollViewer.VerticalScrollBarVisibility="Auto">
   <ListView.View><GridView>
    <GridViewColumn Header="FILE NAME" Width="220"><GridViewColumn.CellTemplate><DataTemplate><TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Name}"/></DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
    <GridViewColumn Header="TARGET" Width="95"><GridViewColumn.CellTemplate><DataTemplate>
     <Button Tag="EditTargetCell" Content="{Binding TargetLabel}" IsEnabled="{Binding Tag, RelativeSource={RelativeSource AncestorType=ListView}, FallbackValue=True}" Foreground="#B5EBFF" Background="#263449" Padding="5,4" Margin="0" ToolTip="Click to edit this file's target size"/>
    </DataTemplate></GridViewColumn.CellTemplate></GridViewColumn>
    <GridViewColumn Header="ORIGINAL" Width="95" DisplayMemberBinding="{Binding OriginalSize}"/>
    <GridViewColumn Header="COMPRESSED" Width="110" DisplayMemberBinding="{Binding OutputSize}"/>
    <GridViewColumn Header="SAVED" Width="75" DisplayMemberBinding="{Binding Saved}"/>
    <GridViewColumn Header="STATUS" Width="105" DisplayMemberBinding="{Binding Status}"/>
   </GridView></ListView.View>
  </ListView>
  <Grid Margin="0,36,0,0" IsHitTestVisible="False"><StackPanel x:Name="emptyQueue" HorizontalAlignment="Center" VerticalAlignment="Center"><StackPanel Orientation="Horizontal" HorizontalAlignment="Center"><TextBlock Text="&#x2295;" FontSize="19" Foreground="#38BDF8" Margin="0,0,8,0"/><TextBlock x:Name="dropHint" Text="Drop video files here" FontSize="16" FontWeight="SemiBold"/></StackPanel><TextBlock Text="or choose Add files to build your queue" FontSize="12" Foreground="#9AADC4" HorizontalAlignment="Center" Margin="0,3,0,0"/></StackPanel></Grid>
 </Grid></Border>
 <Border Grid.Row="3" Background="#172130" CornerRadius="10" Padding="10" Margin="0,0,0,8"><StackPanel>
   <WrapPanel>
    <StackPanel Margin="0,0,12,4"><TextBlock x:Name="lblTarget" Text="Target size:" Foreground="#9AADC4" FontSize="11"/><WrapPanel Margin="0,5,0,0"><TextBox x:Name="txtMB" Width="76" Height="36" MaxLength="8"/><Button x:Name="btnMinus" Content="-" Margin="5,0,0,0"/><Button x:Name="btnPlus" Content="+" Margin="5,0,0,0"/><ComboBox x:Name="cmbUnit" Margin="5,0,0,0" MinWidth="65"/></WrapPanel></StackPanel>
    <StackPanel Margin="0,0,0,4"><TextBlock Text="OUTPUT FORMAT" Foreground="#9AADC4" FontSize="10"/><ComboBox x:Name="cmbFmt" Width="310" MaxWidth="340"/></StackPanel>
   </WrapPanel>
   <WrapPanel x:Name="videoOptions" Margin="0,2,0,0" VerticalAlignment="Center">
    <TextBlock Text="Max height:" Foreground="#9AADC4" Margin="0,0,5,0"/><ComboBox x:Name="cmbResolution" Width="112" Margin="0,0,10,4" ToolTip="Original or maximum video height; never upscales"/>
    <TextBlock Text="Audio:" Foreground="#9AADC4" Margin="0,0,5,0"/><ComboBox x:Name="cmbVideoAudio" Width="112" Margin="0,0,10,4" ToolTip="Automatic or manual audio bitrate; counts toward target file size"/>
    <TextBlock x:Name="lblEnc" Text="Encoder: detecting..." Foreground="#9AADC4" Margin="0,0,10,4"/>
    <CheckBox x:Name="chkCpu" Content="Force CPU" IsEnabled="False" Margin="0,0,0,4"/>
   </WrapPanel>
   <WrapPanel>
    <TextBlock x:Name="lblMax" Text="Max width/height (px):" Visibility="Collapsed" Foreground="#9AADC4" Margin="0,0,8,5"/>
    <TextBox x:Name="txtMax" Width="72" Height="36" MaxLength="5" Visibility="Collapsed" Margin="0,0,12,5"/>
    <CheckBox x:Name="chkStrip" Content="Remove metadata (EXIF, GPS)" IsChecked="True" Visibility="Collapsed" Margin="0,0,12,5"/>
    <TextBlock x:Name="lblImageEngine" Text="Image engine:" Visibility="Collapsed" Foreground="#9AADC4" Margin="0,0,8,5"/>
    <ComboBox x:Name="cmbImageEngine" Width="150" Visibility="Collapsed" Margin="0,0,0,5"/>
   </WrapPanel>
   <TextBlock x:Name="lblOut" Text="Output file:" Foreground="#9AADC4" FontSize="11" Margin="0,4,0,0"/>
   <DockPanel Margin="0,6,0,0" Height="38"><Button x:Name="btnOut" DockPanel.Dock="Right" Content="Save as..." Margin="8,0,0,0"/><TextBox x:Name="txtOut"/></DockPanel>
 </StackPanel></Border>
 <Border x:Name="logPanel" Grid.Row="4" Background="#172130" CornerRadius="10" Padding="10" Height="90" Visibility="Collapsed">
  <DockPanel><TextBlock DockPanel.Dock="Top" Text="COMPRESSION LOG" FontSize="10" Foreground="#9AADC4" Margin="0,0,0,8"/>
   <TextBox x:Name="log" Style="{x:Null}" Background="#111927" Foreground="#E6EAF2" BorderThickness="0" Padding="8" IsReadOnly="True" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"/>
  </DockPanel>
 </Border>
 <StackPanel Grid.Row="5" Margin="0,12,0,0"><TextBlock x:Name="lblInfo" Text="Pick a file to begin" Foreground="#9AADC4" TextWrapping="Wrap"/><ProgressBar x:Name="bar" Height="6" Margin="0,8,0,12" Minimum="0" Maximum="100" Foreground="#38BDF8" Background="#263449" BorderThickness="0"/><WrapPanel><Button x:Name="btnGo" Content="Compress queue" Background="#0877B5" IsEnabled="False"/><Button x:Name="btnCancel" Content="Cancel" IsEnabled="False"/><Button x:Name="btnLog" Content="Show log"/></WrapPanel></StackPanel>
</Grid>
'@
$compressionReader = New-Object Xml.XmlNodeReader $compressionXaml
$script:CompressionView = [Windows.Markup.XamlReader]::Load($compressionReader)
$Window.FindName('CompressionHost').Content = $script:CompressionView
# Compatibility properties keep the original engine and run-control logic independent of WPF.
foreach ($name in @('btnIn','btnRemove','btnClear','btnTarget','queueCount','queueList','emptyQueue','dropHint','lblOut','txtOut','btnOut','lblTarget','txtMB','btnMinus','btnPlus','cmbUnit','cmbFmt','videoOptions','cmbResolution','cmbVideoAudio','lblEnc','chkCpu','lblMax','txtMax','chkStrip','lblImageEngine','cmbImageEngine','lblInfo','btnGo','btnCancel','btnLog','logPanel','bar','log','CompressionHeading')) {
    $control = $script:CompressionView.FindName($name)
    $control | Add-Member AliasProperty Enabled IsEnabled
    $control | Add-Member ScriptProperty Visible { $this.Visibility -eq [Windows.Visibility]::Visible } { $this.Visibility = if ($args[0]) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed } }
    if ($control -is [Windows.Controls.Primitives.ToggleButton]) { $control | Add-Member AliasProperty Checked IsChecked }
    if ($control -is [Windows.Controls.ContentControl]) { $control | Add-Member AliasProperty Text Content }
    Set-Variable -Name $name -Value $control -Scope Script
}
[void]$cmbUnit.Items.Add('MB'); [void]$cmbUnit.Items.Add('KB'); $cmbUnit.SelectedIndex = 0
foreach ($f in $script:Formats) { [void]$cmbFmt.Items.Add($f.Name) }; $cmbFmt.SelectedIndex = 0
foreach ($height in @('Original','480p','720p','1080p','1440p','2160p')) { [void]$cmbResolution.Items.Add($height) }; $cmbResolution.SelectedIndex = 0
foreach ($rate in @('Automatic','64 kbps','96 kbps','128 kbps','160 kbps','192 kbps','256 kbps','320 kbps')) { [void]$cmbVideoAudio.Items.Add($rate) }; $cmbVideoAudio.SelectedIndex = 0
foreach ($name in $script:ImageEngines) { [void]$cmbImageEngine.Items.Add($name) }
if ($cmbImageEngine.Items.Count -gt 0) { $cmbImageEngine.SelectedIndex = 0 }
$queueList.ItemsSource = $script:queues['video']

# =====================================================================
# 5. GENERAL HELPERS (used by both modes)
# =====================================================================
function Write-Log([string]$msg) {
    $log.AppendText(("[{0}] {1}`r`n" -f (Get-Date -Format 'HH:mm:ss'), $msg))
    if ($logPanel.Visibility -eq 'Visible') { $log.ScrollToEnd() }
}

function Remove-Quiet([string]$path, [switch]$Recurse) {
    if ($path -and (Test-Path -LiteralPath $path)) {
        Remove-Item -LiteralPath $path -Force -Recurse:$Recurse -ErrorAction SilentlyContinue
    }
}

function Format-Bytes([double]$b) {
    if ($b -ge 1MB) { return ('{0:N1} MB' -f ($b / 1MB)) }
    if ($b -ge 1KB) { return ('{0:N0} KB' -f ($b / 1KB)) }
    return ('{0} B' -f [int]$b)
}

# 'video', 'image', or $null when the extension is not supported.
function Get-MediaKind([string]$path) {
    $ext = [IO.Path]::GetExtension($path)
    if (-not $ext) { return $null }
    $ext = $ext.ToLowerInvariant()
    if ($script:VideoExts -contains $ext)   { return 'video' }
    if ($script:ImageExts.ContainsKey($ext)) { return 'image' }
    return $null
}

# =====================================================================
# 6. UI STATE HELPERS (read and update the controls)
# =====================================================================
# Target size in bytes from the size box + unit, or 0 when empty/invalid (valid: 1 KB .. MaxMB).
function ConvertTo-TargetBytes([string]$Text,[string]$Unit) {
    $n = [long]0
    if ([long]::TryParse($Text.Trim(), [ref]$n) -and $n -ge 1 -and $n -le 100000000 -and $Unit -in @('KB','MB')) {
        $factor = if ($Unit -eq 'KB') { 1KB } else { 1MB }
        $bytes  = $n * $factor
        if ($bytes -ge 1KB -and $bytes -le ($script:Cfg.MaxMB * 1MB)) { return [long]$bytes }
    }
    return [long]0
}
function Get-TargetBytes { return (ConvertTo-TargetBytes $txtMB.Text ([string]$cmbUnit.SelectedItem)) }
function Get-EffectiveTarget([string]$Path,[long]$DefaultBytes) {
    foreach ($row in $script:queues[$script:mode]) { if ($row.Path -ieq $Path -and $row.TargetBytes -gt 0) { return [long]$row.TargetBytes } }
    return $DefaultBytes
}

function Get-VideoResolution {
    $choice = [string]$cmbResolution.SelectedItem
    if ($choice -eq 'Original') { return 0 }
    return [int]$choice.TrimEnd('p')
}
function Get-VideoAudioRate {
    $choice = [string]$cmbVideoAudio.SelectedItem
    if ($choice -eq 'Automatic') { return 0 }
    return [int]($choice -split ' ')[0]
}

function Get-SizeStep {
    if ($cmbUnit.SelectedItem -eq 'KB') { return 50 }
    return 1
}

function Get-FormatList {
    if ($script:mode -eq 'image') { return $script:ImageFormats }
    return $script:Formats
}

function Get-ImageEngine {
    return [string]$cmbImageEngine.SelectedItem
}

function Test-ImageEngineInput([string]$path) {
    if ((Get-ImageEngine) -eq 'CaesiumCLT') {
        return ($script:CaesiumExts -contains [IO.Path]::GetExtension($path).ToLowerInvariant())
    }
    return ($script:magick -and (Get-MediaKind $path) -eq 'image')
}

function Get-Format {
    $list = @(Get-FormatList)
    return $list[[math]::Max(0, [math]::Min($cmbFmt.SelectedIndex, $list.Count - 1))]
}

# Output name next to the input: <name>_compressed<ext>. Only touches the box when the input is a valid file of the current mode.
function Sync-OutputName([bool]$clearIfNone) {
    if ($script:batchFiles.Count -gt 1) { return }
    $path = if ($script:batchFiles.Count -eq 1) { $script:batchFiles[0] } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($path) -and (Test-CompressionLocalFile $path) -and ((Get-MediaKind $path) -eq $script:mode)) {
        $dir  = Split-Path $path -Parent
        $name = [IO.Path]::GetFileNameWithoutExtension($path)
        $txtOut.Text = Join-Path $dir ($name + '_compressed' + (Get-Format).Ext)
    } elseif ($clearIfNone) {
        $txtOut.Text = ''
    }
}

# ---- 6A. Queue state and output selection ----
function Refresh-CompressionQueue {
    $queue = $script:queues[$script:mode]
    $script:batchFiles = @($queue | ForEach-Object { $_.Path })
    $queueCount.Text = "$($queue.Count) files"
    $emptyQueue.Visibility = if ($queue.Count) { 'Collapsed' } else { 'Visible' }
    $dropHint.Text = if ($script:mode -eq 'image') { 'Drop image files here' } else { 'Drop video files here' }
    $multi = $queue.Count -gt 1
    $lblOut.Text = if ($multi) { 'Output folder (blank = original folders):' } else { 'Output file:' }
    $btnOut.Text = if ($multi) { 'Folder...' } else { 'Save as...' }
    $lblTarget.Text = 'Default target size:'
    $queueList.Items.Refresh()
    $btnRemove.Enabled = (-not $script:busy -and $queueList.SelectedItems.Count -gt 0)
    $btnTarget.Enabled = $btnRemove.Enabled
    $btnClear.Enabled = (-not $script:busy -and $queue.Count -gt 0)
    $btnGo.Enabled = (-not $script:busy -and $queue.Count -gt 0)
}

function New-CompressionQueueItem([string]$Path) {
    $length = (Get-Item -LiteralPath $Path -ErrorAction Stop).Length
    [pscustomobject]@{ Name=[IO.Path]::GetFileName($Path); Path=$Path; Status='Queued'; TargetBytes=[long]0; TargetLabel='Default'; OriginalBytes=[long]$length; OriginalSize=(Format-Bytes $length); OutputSize='-'; Saved='-' }
}

function Reset-QueueItemResult($Row) {
    $Row.OriginalBytes = (Get-Item -LiteralPath (Get-CompressionLocalPath $Row.Path) -ErrorAction Stop).Length
    $Row.OriginalSize = Format-Bytes $Row.OriginalBytes
    $Row.OutputSize = '-'; $Row.Saved = '-'; $Row.Status = 'Queued'
}

function Set-QueueItemResult([string]$Path,[long]$OutputBytes) {
    foreach ($row in $script:queues[$script:mode]) {
        if ($row.Path -ieq $Path) {
            $row.OutputSize = Format-Bytes $OutputBytes
            $row.Saved = if ($row.OriginalBytes -gt 0) { '{0:N1}%' -f (100.0 * (1 - $OutputBytes / [double]$row.OriginalBytes)) } else { '-' }
            break
        }
    }
    $queueList.Items.Refresh()
}

# ---- 6B. Per-file target overrides and editor ----
function Set-SelectedTargets($Rows,[long]$Bytes) {
    foreach ($row in $Rows) { $row.TargetBytes=$Bytes; $row.TargetLabel=if ($Bytes -gt 0) { Format-Bytes $Bytes } else { 'Default' } }
    $queueList.Items.Refresh(); Update-Info
}

function Show-TargetEditor([object[]]$Rows = @($queueList.SelectedItems), [switch]$ValidateUI) {
    $rows = @($Rows)
    if (-not $ValidateUI -and ($script:busy -or $rows.Count -eq 0)) { return }
    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="MediaForge - Per-file target" Width="440" Height="260" ResizeMode="NoResize" WindowStartupLocation="CenterOwner" Background="#10151F" Foreground="#E6EAF2" FontFamily="Segoe UI" FontSize="13" ShowInTaskbar="False">
 <StackPanel Margin="22"><TextBlock x:Name="Heading" FontSize="22" FontWeight="SemiBold"/><TextBlock Text="Override the default target for the selected files." Foreground="#9AADC4" Margin="0,8,0,14"/><WrapPanel><TextBox x:Name="Size" Width="120" Height="36" MaxLength="8"/><ComboBox x:Name="Unit" Width="90" Margin="8,0,0,0"/></WrapPanel><TextBlock x:Name="ErrorText" Foreground="#FCA5A5" Margin="0,8,0,8" TextWrapping="Wrap"/><WrapPanel><Button x:Name="Apply" Content="Apply" Background="#0877B5"/><Button x:Name="Default" Content="Use default"/><Button x:Name="Cancel" Content="Cancel"/></WrapPanel></StackPanel>
</Window>
'@
    $reader = New-Object Xml.XmlNodeReader $xaml
    $dialog = [Windows.Markup.XamlReader]::Load($reader)
    $dialog.Icon=$Window.Icon
    $dialog.Resources.MergedDictionaries.Add($Window.Resources)
    if ($ValidateUI) {
        foreach ($name in 'Heading','Size','Unit','Apply','Default','Cancel','ErrorText') { if (-not $dialog.FindName($name)) { throw "Missing target editor control: $name" } }
        [void]$dialog.FindName('Apply').ApplyTemplate(); return
    }
    $dialog.Owner=$Window
    $dialog.Add_SourceInitialized({
        param($sender,$eventArgs)
        try {
            $handle=(New-Object Windows.Interop.WindowInteropHelper $sender).Handle
            $dark=1; $caption=0x001F1510; $text=0x00F2EAE6
            if ([MediaForgeCaption]::DwmSetWindowAttribute($handle,20,[ref]$dark,4) -ne 0) { [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,19,[ref]$dark,4) }
            [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,35,[ref]$caption,4)
            [void][MediaForgeCaption]::DwmSetWindowAttribute($handle,36,[ref]$text,4)
        } catch {}
    })
    $script:TargetEditor=@{ Dialog=$dialog; Size=$dialog.FindName('Size'); Unit=$dialog.FindName('Unit'); ErrorText=$dialog.FindName('ErrorText'); Bytes=[long]0 }
    $e=$script:TargetEditor
    $dialog.FindName('Heading').Text="Target for $($rows.Count) selected file(s)"
    [void]$e.Unit.Items.Add('MB'); [void]$e.Unit.Items.Add('KB'); $e.Unit.SelectedItem=$cmbUnit.SelectedItem
    $initial = if ($rows.Count -eq 1 -and $rows[0].TargetBytes -gt 0) { $rows[0].TargetBytes } else { Get-TargetBytes }
    if ($initial -gt 0) { $e.Unit.SelectedItem=if ($initial % 1MB -eq 0) { 'MB' } else { 'KB' }; $e.Size.Text=[string]($initial / $(if ($e.Unit.SelectedItem -eq 'MB'){1MB}else{1KB})) }
    $dialog.FindName('Apply').Add_Click({
        $editor=$script:TargetEditor; $bytes=ConvertTo-TargetBytes $editor.Size.Text ([string]$editor.Unit.SelectedItem)
        if ($bytes -le 0) { $editor.ErrorText.Text='Enter a valid positive target in KB or MB.'; return }
        $editor.Bytes=$bytes; $editor.Dialog.DialogResult=$true
    })
    $dialog.FindName('Default').Add_Click({ $script:TargetEditor.Bytes=[long]0; $script:TargetEditor.Dialog.DialogResult=$true })
    $dialog.FindName('Cancel').Add_Click({ $script:TargetEditor.Dialog.DialogResult=$false })
    try { if ($dialog.ShowDialog()) { Set-SelectedTargets $rows $e.Bytes } } finally { $script:TargetEditor=$null }
}

function Invoke-TargetCellEdit($Source) {
    if ($script:busy -or $Source -isnot [Windows.Controls.Button] -or $Source.Tag -ne 'EditTargetCell') { return }
    $row = $Source.DataContext
    if ($null -ne $row -and $script:queues[$script:mode].Contains($row)) {
        # A cell click edits exactly its own row, regardless of other selected rows.
        Show-TargetEditor -Rows @($row)
    }
}

function Update-CompressionSelection([switch]$ResetOutput) {
    $keepFolder = (-not $ResetOutput -and $script:batchFiles.Count -gt 1 -and $script:queues[$script:mode].Count -gt 1)
    $script:durPath = ''; $script:durVal = 0.0
    $script:dimPath = ''; $script:dimVal = ''
    if (-not $keepFolder) { $txtOut.Text = '' }
    Refresh-CompressionQueue
    Sync-OutputName $true
    Update-Info
}

function Set-QueueItemStatus([string]$Path, [string]$Status) {
    foreach ($row in $script:queues[$script:mode]) {
        if ($row.Path -ieq $Path) { $row.Status = $Status; break }
    }
    $queueList.Items.Refresh()
}

# ---- 6C. Compression mode and file selection ----
# Switch the whole window between Video and Image mode.
function Set-Mode([string]$mode) {
    if ($mode -eq 'image' -and $script:ImageEngines.Count -eq 0) {
        [void](Show-Msg "Image mode requires ImageMagick or CaesiumCLT.`n`nPlace magick.exe in imagemagick or caesiumclt.exe in caesium next to this script." 'Image engine not found' 'OK' 'Warning')
        $mode = 'video'
    }
    $changed = ($script:mode -ne $mode)
    $script:mode = $mode
    $CompressionHeading.Text = if ($mode -eq 'image') { 'Compress your images.' } else { 'Compress your videos.' }
    if ($Window.FindName('CompressionHost').Visibility -eq 'Visible') {
        $Window.FindName('NavVideo').Background = if ($mode -eq 'video') { '#0877B5' } else { '#263449' }
        $Window.FindName('NavImage').Background = if ($mode -eq 'image') { '#0877B5' } else { '#263449' }
    }
    $script:modeLock = $true
    try {
        if ($changed) {
            $queueList.ItemsSource = $script:queues[$mode]
            $script:batchFiles = @($script:queues[$mode] | ForEach-Object { $_.Path })
        }
        $isImg = ($mode -eq 'image')
        $cmbFmt.Items.Clear()
        foreach ($f in @(Get-FormatList)) { [void]$cmbFmt.Items.Add($f.Name) }
        $cmbFmt.SelectedIndex = 0
        $cmbUnit.SelectedIndex = if ($isImg) { 1 } else { 0 }     # images are small: default to KB
        if ($changed) { $txtMB.Text = '' }

        $videoOptions.Visible = -not $isImg; $lblEnc.Visible = -not $isImg; $chkCpu.Visible = -not $isImg
        $lblMax.Visible   = $isImg;      $txtMax.Visible = $isImg;      $chkStrip.Visible = $isImg
        $lblImageEngine.Visible = $isImg; $cmbImageEngine.Visible = $isImg
        $cmbImageEngine.Enabled = ($isImg -and $script:ImageEngines.Count -gt 1)

        if ($changed) { Update-CompressionSelection -ResetOutput } else { Refresh-CompressionQueue; Sync-OutputName $false }
        Update-EncoderUi
    } finally {
        $script:modeLock = $false
    }
    Update-Info
}

function Set-InputFiles([string[]]$paths) {
    try { $paths = @($paths | ForEach-Object { Get-CompressionLocalPath $_ } | Select-Object -Unique) }
    catch { [void](Show-Msg $_.Exception.Message 'Selection' 'OK' 'Warning'); return }
    if ($paths.Count -eq 0) { return }
    $kind = Get-MediaKind $paths[0]
    foreach ($path in $paths) {
        if (-not $kind -or (Get-MediaKind $path) -ne $kind) {
            [void](Show-Msg 'Select only supported files of the same type (all videos or all images).' 'Selection' 'OK' 'Warning'); return
        }
    }
    if ($kind -eq 'image' -and $script:ImageEngines.Count -eq 0) {
        [void](Show-Msg 'No image compression engine is installed.' 'Selection' 'OK' 'Warning'); return
    }
    $queue = $script:queues[$kind]
    $added = 0
    foreach ($path in $paths) {
        if (-not (@($queue | ForEach-Object { $_.Path }) -contains $path)) {
            $queue.Add((New-CompressionQueueItem $path))
            $added++
        }
    }
    if ($kind -ne $script:mode) { Set-Mode $kind }
    elseif ($added -gt 0) { Update-CompressionSelection }
}

# ---- 6D. Busy state and selection details ----
function Set-Busy([bool]$busy) {
    $script:busy       = $busy
    $btnGo.Enabled     = (-not $busy -and $script:batchFiles.Count -gt 0)
    $btnCancel.Enabled = $busy
    # Keep the queue active for reading and scrolling; only its target buttons become disabled.
    # Disabling the ListView itself invokes WPF's default light disabled background.
    $queueList.Tag = -not $busy
    foreach ($c in @($txtOut, $btnIn, $btnOut, $txtMB, $btnMinus, $btnPlus, $cmbUnit, $cmbFmt,
                     $cmbResolution, $cmbVideoAudio, $txtMax, $chkStrip)) { $c.Enabled = -not $busy }
    $btnRemove.Enabled = (-not $busy -and $queueList.SelectedItems.Count -gt 0)
    $btnTarget.Enabled = $btnRemove.Enabled
    $btnClear.Enabled = (-not $busy -and $script:batchFiles.Count -gt 0)
    if ($busy -and -not $script:batchActive) { Set-QueueItemStatus $script:inFile 'Compressing' }
    $cmbImageEngine.Enabled = (-not $busy -and $script:mode -eq 'image' -and $script:ImageEngines.Count -gt 1)
    if ($busy) { $chkCpu.Enabled = $false } else { Update-EncoderUi }
}

function Update-Info {
    if ($script:batchFiles.Count -gt 1) {
        $lblInfo.Text = "$($script:batchFiles.Count) files queued | default target applies unless overridden"
        return
    }
    $path = if ($script:batchFiles.Count -eq 1) { $script:batchFiles[0] } else { '' }
    if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-CompressionLocalFile $path)) {
        $lblInfo.Text = $script:InfoDefault
        return
    }
    $kind = Get-MediaKind $path
    if (-not $kind) { $lblInfo.Text = 'Unsupported file type'; return }
    if ($kind -ne $script:mode) { $lblInfo.Text = "This is a $kind file - switch Mode to $kind"; return }
    $bytes = Get-EffectiveTarget $path (Get-TargetBytes)
    if ($script:mode -eq 'image') { Update-ImageInfo $path $bytes } else { Update-VideoInfo $path $bytes }
}

# =====================================================================
# 7. VIDEO MODE (ffmpeg only)
# =====================================================================
# ---- GPU detection (H.264 on startup, H.265 on first selection) ----
# "Listed in ffmpeg" does not mean the hardware exists, so each candidate gets a tiny real test encode.
function Test-Encoder($e) {
    try { $listed = (Invoke-BoundedAnalysis $script:ffmpeg @('-hide_banner','-encoders') $script:Cfg.GpuTimeoutMs).Out | Select-String -SimpleMatch $e.Id } catch { return $false }
    if (-not $listed) { return $false }
    $testArgs = @('-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=black:s=256x256:d=0.2', '-c:v', $e.Id) +
                ($e.Opts -split ' ') +
                @('-b:v', '1000k', '-pix_fmt', 'yuv420p', '-f', 'null', '-')
    try { return ((Invoke-BoundedAnalysis $script:ffmpeg $testArgs $script:Cfg.GpuTimeoutMs).Code -eq 0) } catch { return $false }
}

function Get-CpuEncoder([string]$kind) {
    switch ($kind) {
        'hevc' { return $script:HevcCpuEncoder }
        'vp9' { return $script:Vp9Encoder }
        'av1' { return $script:Av1Encoder }
        default { return $script:CpuEncoder }
    }
}

function Get-BestEncoder([string]$kind = 'h264') {
    $candidates = if ($kind -eq 'hevc') { $script:HevcEncoders } else { $script:Encoders }
    foreach ($e in $candidates) { if (Test-Encoder $e) { return $e } }
    return (Get-CpuEncoder $kind)
}

function Get-DetectedEncoder([string]$kind) {
    if ($kind -eq 'vp9') { return $script:Vp9Encoder }
    if ($kind -eq 'av1') { return $script:Av1Encoder }
    if ($kind -eq 'hevc') {
        if (-not $script:detectedHevc) {
            $lblEnc.Text = 'Encoder: detecting H.265 GPU...'
            try { $script:detectedHevc = Get-BestEncoder 'hevc' } catch { $script:detectedHevc = $script:HevcCpuEncoder }
            Write-Log "Detected H.265 encoder: $($script:detectedHevc.Name)"
        }
        return $script:detectedHevc
    }
    return $script:detected
}

# ---- encoder choice ----
# CPU encoders (x264, x265, VP9, AV1) run 2 passes. GPU encoders run 1 pass.
function Set-Encoder($e) {
    $script:enc         = $e
    $script:totalPasses = if ($e.Gpu) { 1 } else { 2 }
    $script:margin      = if ($e.Gpu) { $script:Cfg.MarginGpu } else { $script:Cfg.MarginCpu }
}

function Get-ChosenEncoder {
    $kind = (Get-Format).Kind
    if ($chkCpu.Checked) { return (Get-CpuEncoder $kind) }
    return (Get-DetectedEncoder $kind)
}

# Refresh the encoder label and the Force CPU checkbox (not while an encode is running).
function Update-EncoderUi {
    if ($script:mode -ne 'video') { $chkCpu.Enabled = $false; return }
    $lblEnc.Text = 'Encoder: ' + (Get-ChosenEncoder).Name
    if (-not $script:busy) {
        $chkCpu.Enabled = [bool](Get-DetectedEncoder (Get-Format).Kind).Gpu
    }
}

# ---- measuring + info line ----
function Get-Duration([string]$file) {
    try { $file = Get-CompressionLocalPath $file } catch { return 0.0 }
    # Some containers (mkv/webm) have no format-level duration, so fall back to the video stream.
    foreach ($entry in 'format=duration', 'stream=duration') {
        try { $result = Invoke-BoundedAnalysis $script:ffprobe @('-v','error','-protocol_whitelist','file,pipe','-format_whitelist',$script:VideoDemuxers,'-select_streams','v:0','-show_entries',$entry,'-of','csv=p=0','-i',$file) $script:Cfg.ProbeTimeoutMs } catch { return 0.0 }
        if ($result.Code -ne 0) { continue }
        $line = $result.Out -split '\r?\n' | Select-Object -First 1
        $d = 0.0
        if ($line -and [double]::TryParse([string]$line, [Globalization.NumberStyles]::Float,
                [Globalization.CultureInfo]::InvariantCulture, [ref]$d) -and $d -gt 0) { return $d }
    }
    return 0.0
}

# Video: split the byte budget into audio + video bitrate (kbps).
function Get-Bitrates([double]$duration, [double]$targetBytes, [int]$audioRate = 0) {
    $totalKbps = ($targetBytes * 8 * $script:margin) / $duration / 1000
    $audio = if ($audioRate -gt 0) { $audioRate } elseif ($totalKbps -gt 400) { 128 } else { 64 }
    $video = [math]::Floor($totalKbps - $audio)
    return [pscustomobject]@{ Video = $video; Audio = $audio }
}

function Update-VideoInfo([string]$path, [long]$bytes) {
    if ($script:durPath -ne $path) { $script:durVal = Get-Duration $path; $script:durPath = $path }   # cached: runs on every keystroke
    $d = $script:durVal
    if ($d -le 0) { $lblInfo.Text = $script:InfoDefault; return }
    Set-Encoder (Get-ChosenEncoder)
    if ($bytes -le 0) { $lblInfo.Text = ("Duration: {0:N1}s   |   Enter a target size" -f $d); return }
    $br = Get-Bitrates $d $bytes (Get-VideoAudioRate)
    $hint = ''
    if ($br.Video -lt $script:Cfg.MinVideoKbps)       { $hint = '  (target too small)' }
    elseif ($br.Video -lt $script:Cfg.LowQualityKbps) { $hint = '  (very low quality)' }
    $lblInfo.Text = ("Duration: {0:N1}s   |   Est. video: {1} kbps | Audio: {2} kbps{3}" -f $d, $br.Video, $br.Audio, $hint)
}

# ---- ffmpeg run: arguments, start, progress, step ----
function Get-VideoScaleFilter([int]$height) {
    # Both dimensions are rounded down to even values for yuv420p; never upscale.
    if ($height -eq 0) { return '-vf "scale=trunc(iw/2)*2:trunc(ih/2)*2"' }
    if ($height -notin @(480,720,1080,1440,2160)) { throw 'Invalid video resolution.' }
    return "-vf `"scale='trunc(iw*min(1,$height/ih)/2)*2':'trunc(min($height,ih)/2)*2'`""
}

function New-EncodeArguments([int]$pass) {
    $v   = $script:vkbps
    $fmt = $script:fmt

    $vf = Get-VideoScaleFilter $script:resolutionHeight

    $acodec = if ($fmt.Muxer -eq 'webm') { 'libopus' } else { 'aac' }
    $base   = "-y -nostdin -hide_banner -nostats -loglevel error -progress `"$($script:progFile)`" -protocol_whitelist file,pipe -format_whitelist $($script:VideoDemuxers) -i `"$($script:inFile)`" $vf -pix_fmt yuv420p"
    $out    = "-c:a $acodec -b:a $($script:akbps)k $($fmt.Flags) -f $($fmt.Muxer) `"$($script:outTmp)`""
    $opts   = $script:enc.Opts

    if (-not $script:enc.Gpu) {
        # x265 uses its own statistics options; x264, VP9 and AV1 use FFmpeg's pass log.
        if ($script:enc.Id -eq 'libx265') {
            $c = "-c:v libx265 $opts -b:v ${v}k -x265-params pass=${pass}:stats=x265.stats"
        } else {
            $c = "-c:v $($script:enc.Id) $opts -b:v ${v}k -pass $pass -passlogfile `"$($script:logBase)`""
        }
        if ($pass -eq 1) { return "$base $c -an -f null NUL" }
        return "$base $c $out"
    }
    $c = "-c:v $($script:enc.Id) $opts -b:v ${v}k -maxrate ${v}k -bufsize $($v * 2)k"
    return "$base $c $out"
}

function Start-Pass([int]$pass) {
    $script:pass = $pass
    Set-Content -LiteralPath $script:progFile -Value '' -Encoding ascii -ErrorAction Stop
    Write-Log "Encoding with $($script:enc.Name) - pass $pass/$($script:totalPasses)"
    Start-ToolProcess $script:ffmpeg (New-EncodeArguments $pass)
}

# Reads only the tail of the progress file (it grows for the whole encode).
function Get-ProgressSeconds {
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($script:progFile, 'Open', 'Read', 'ReadWrite')
        $take = [int][math]::Min($fs.Length, 4096)
        if ($take -le 0) { return 0.0 }
        [void]$fs.Seek(-$take, 'End')
        $buf  = New-Object byte[] $take
        $read = $fs.Read($buf, 0, $take)
        $text = [System.Text.Encoding]::ASCII.GetString($buf, 0, $read)
        $m = [regex]::Matches($text, 'out_time_us=(\d+)')
        if ($m.Count -gt 0) { return [double]$m[$m.Count - 1].Groups[1].Value / 1e6 }
    } catch {
    } finally {
        if ($fs) { $fs.Close() }
    }
    return 0.0
}

function Start-VideoRun {
    $script:resolutionHeight = Get-VideoResolution
    $script:audioRate = Get-VideoAudioRate
    $script:duration = Get-Duration $script:inFile
    if ($script:duration -le 0) { if ($script:batchActive) { throw 'Could not read the video duration.' }; [void](Show-Msg 'Could not read the video duration. Is the file a valid video?' 'Error' 'OK' 'Warning'); return }

    Set-Encoder (Get-ChosenEncoder)
    $br = Get-Bitrates $script:duration $script:targetBytes $script:audioRate
    if ($br.Video -lt $script:Cfg.MinVideoKbps) {
        if ($script:batchActive) { throw 'Target is too small for this video and selected audio bitrate.' }
        [void](Show-Msg "Target is too small for a $([int]$script:duration)s video. Increase the size or reduce the audio bitrate." 'Error' 'OK' 'Warning'); return }
    if ($br.Video -lt $script:Cfg.LowQualityKbps) {
        $msg = "At $(Format-Bytes $script:targetBytes) the video quality will be very low ($($br.Video) kbps). Continue?"
        if ($script:batchActive) { Write-Log $msg } elseif ((Show-Msg $msg 'Low quality warning' 'YesNo' 'Warning') -ne 'Yes') { return }
    }
    $script:vkbps = $br.Video; $script:akbps = $br.Audio

    Initialize-RunPaths
    if (-not $script:batchActive) { $log.Clear() }; Set-RunProgress 0
    Write-Log ("Video {0} ({1}) | target {2} | video {3} kbps | audio {4} kbps" -f $script:fmt.Ext, $script:fmt.Kind, (Format-Bytes $script:targetBytes), $script:vkbps, $script:akbps)
    Set-Busy $true
    $timer.Interval = [TimeSpan]::FromMilliseconds($script:Cfg.TimerMs)
    Start-Pass 1
    $timer.Start()
}

function Step-VideoRun {
    $secs = Get-ProgressSeconds
    $pct  = if ($script:duration -gt 0) { [math]::Min(1.0, $secs / $script:duration) } else { 0 }
    Set-RunProgress ([int]((($script:pass - 1) + $pct) / $script:totalPasses * 100))

    if (-not $script:proc.HasExited) { return }
    $script:proc.WaitForExit()
    $code = $script:proc.ExitCode

    if ($code -ne 0) {
        if ($script:enc.Gpu) {
            # GPU encode failed (driver / unsupported input) -> automatic CPU fallback
            Write-Log "$($script:enc.Name) failed (exit $code): $(Get-ToolError)"
            $fallback = Get-CpuEncoder $script:fmt.Kind
            Write-Log "Falling back to $($fallback.Name)."
            Set-Encoder $fallback
            $br = Get-Bitrates $script:duration $script:targetBytes $script:audioRate
            if ($br.Video -lt $script:Cfg.MinVideoKbps) { throw 'Target is too small after CPU fallback.' }
            $script:vkbps = $br.Video; $script:akbps = $br.Audio
            $lblEnc.Text = "Encoder: $($fallback.Name) [fallback]"
            Start-Pass 1
            return
        }
        $detail = Get-ToolError
        $wasBatch = $script:batchActive
        Finish $false "ffmpeg failed on pass $($script:pass) (exit code $code). $detail"
        if ($wasBatch) { return }
        [void](Show-Msg "Compression failed.`n`n$detail" 'Error' 'OK' 'Error')
        return
    }
    if ($script:pass -lt $script:totalPasses) {
        $statsPath = if ($script:enc.Id -eq 'libx265') { Join-Path $script:workDir 'x265.stats' } else { $script:logBase + '-0.log' }
        if (-not (Test-Path -LiteralPath $statsPath -PathType Leaf)) {
            $detail = Get-ToolError
            throw "FFmpeg completed pass 1 without a usable statistics file. $detail"
        }
        Start-Pass ($script:pass + 1)
        return
    }

    # Success: promote the .part file to the final name
    $sizeBytes = (Get-Item -LiteralPath $script:outTmp -ErrorAction Stop).Length
    if ($sizeBytes -le 0) { throw 'FFmpeg produced an empty file.' }
    Publish-Output
    Set-QueueItemResult $script:inFile $sizeBytes
    $msg = "Done: $($script:outFile)`n$(Format-Bytes $sizeBytes) (target $(Format-Bytes $script:targetBytes))"
    if ($sizeBytes -gt $script:targetBytes) { $msg += "`n`nWarning: the file is larger than the target. Try a smaller target size." }
    $wasBatch = $script:batchActive
    Finish $true ($msg -replace "`n", ' ')
    if ($wasBatch) { return }
    Show-MediaForgeCompletion -Owner $Window -Tool 'Video compression' -Completed 1 -OutputFolders ([IO.Path]::GetDirectoryName($script:outFile)) -OutputFile $script:outFile -Detail $msg
}

# =====================================================================
# 8. IMAGE MODE (shared helpers, ImageMagick and CaesiumCLT)
# =====================================================================
# ---- 8A. Shared image information and output ----
# Read WebP dimensions directly from the RIFF header. This avoids depending
# on ImageMagick or FFprobe when CaesiumCLT is selected.
function Get-WebPDimensions([string]$file) {
    $fs = $null
    try {
        $fs = [IO.File]::OpenRead($file)
        $h = New-Object byte[] 30
        $read = $fs.Read($h, 0, $h.Length)
        if ($read -lt 25) { return '' }
        $ascii = [Text.Encoding]::ASCII
        if ($ascii.GetString($h, 0, 4) -ne 'RIFF' -or $ascii.GetString($h, 8, 4) -ne 'WEBP') { return '' }
        switch ($ascii.GetString($h, 12, 4)) {
            'VP8X' {
                if ($read -lt 30) { return '' }
                $w = 1 + [int]$h[24] + ([int]$h[25] -shl 8) + ([int]$h[26] -shl 16)
                $v = 1 + [int]$h[27] + ([int]$h[28] -shl 8) + ([int]$h[29] -shl 16)
            }
            'VP8L' {
                if ($h[20] -ne 47) { return '' }
                $w = 1 + ([int]$h[21] -bor (([int]$h[22] -band 63) -shl 8))
                $v = 1 + (([int]$h[22] -shr 6) -bor ([int]$h[23] -shl 2) -bor (([int]$h[24] -band 15) -shl 10))
            }
            'VP8 ' {
                if ($read -lt 30 -or $h[23] -ne 157 -or $h[24] -ne 1 -or $h[25] -ne 42) { return '' }
                $w = [BitConverter]::ToUInt16($h, 26) -band 16383
                $v = [BitConverter]::ToUInt16($h, 28) -band 16383
            }
            default { return '' }
        }
        if ($w -gt 0 -and $v -gt 0) { return "${w}x${v}" }
    } catch {} finally { if ($fs) { $fs.Dispose() } }
    return ''
}

function Get-CaesiumDimensions([string]$file) {
    if ([IO.Path]::GetExtension($file) -ieq '.webp') { return (Get-WebPDimensions $file) }
    $im = $null
    try {
        $im = [Drawing.Image]::FromFile($file)
        return ('{0}x{1}' -f $im.Width, $im.Height)
    } catch {} finally { if ($im) { $im.Dispose() } }
    return ''
}

# Image dimensions in WIDTHxHEIGHT format, using the selected engine's information path.
function Get-Dimensions([string]$file) {
    try { $file = Get-CompressionLocalPath $file } catch { return '' }
    if ((Get-ImageEngine) -eq 'CaesiumCLT') { return (Get-CaesiumDimensions $file) }
    if (-not $script:magick) { return '' }
    $coder = $script:ImageExts[[IO.Path]::GetExtension($file).ToLowerInvariant()]
    if (-not $coder) { return '' }
    try {
        $result = Invoke-BoundedAnalysis $script:magick @('identify','-limit','time','30','-format','%wx%h',"${coder}:${file}[0]") $script:Cfg.ProbeTimeoutMs
        if ($result.Code -ne 0) { return '' }
        $line = [string]($result.Out -split '\r?\n' | Select-Object -First 1)
        if ($line -match '^\d+x\d+$') { return $line }
    } catch {}
    return ''
}

function Update-ImageInfo([string]$path, [long]$bytes) {
    if (-not (Test-ImageEngineInput $path)) {
        $lblInfo.Text = 'CaesiumCLT supports JPG, PNG and WebP. Use ImageMagick for BMP or TIFF.'
        return
    }
    if ($script:dimPath -ne $path) { $script:dimVal = Get-Dimensions $path; $script:dimPath = $path }
    $orig = (Get-Item -LiteralPath $path).Length
    if ($orig -le 0) { $lblInfo.Text = 'The input file is empty.'; return }
    $dims = if ($script:dimVal) { " ($($script:dimVal))" } else { '' }
    $text = "Original: $(Format-Bytes $orig)$dims"
    if ($bytes -le 0)           { $text += '   |   Enter a target size' }
    elseif ($bytes -ge $orig)   { $text += '   |   Target is not smaller than the original' }
    else                        { $text += ("   |   Needs {0:N0}% of the original size" -f ($bytes / $orig * 100)) }
    $lblInfo.Text = $text
}

function Complete-ImageRun([string]$how) {
    # Both engines must pass the same final size check before publishing.
    $actual = (Get-Item -LiteralPath $script:imgBest -ErrorAction Stop).Length
    if ($actual -le 0 -or $actual -gt $script:targetBytes) { throw 'The final image does not meet the target size.' }
    # Stage next to the final output so publication is a same-volume operation.
    Copy-Item -LiteralPath $script:imgBest -Destination $script:outTmp -ErrorAction Stop
    Publish-Output
    Set-QueueItemResult $script:inFile $actual
    $msg = "Done: $($script:outFile)`n$(Format-Bytes $actual) (target $(Format-Bytes $script:targetBytes))`n$($script:imageEngine): $how"
    $wasBatch = $script:batchActive
    Finish $true ($msg -replace "`n", ' | ')
    if ($wasBatch) { return }
    Show-MediaForgeCompletion -Owner $Window -Tool 'Image compression' -Completed 1 -OutputFolders ([IO.Path]::GetDirectoryName($script:outFile)) -OutputFile $script:outFile -Detail $msg
}

# Shared adaptive resolution search. Estimate from the size ratio, then
# refine the bracket between fitting and oversized resolutions.
function Get-NextImageScale([long]$size) {
    $s = $script:img
    $minScale = $script:Cfg.ImgScaleMin
    if ($s.ScaleLow -gt 0) {
        if (($s.ScaleHigh - $s.ScaleLow) -le 1) { return 0 }
        return [int][math]::Floor(($s.ScaleLow + $s.ScaleHigh) / 2.0)
    }
    if ($s.Scale -le $minScale) { return 0 }
    $ratio = $script:targetBytes / [double]$size
    $estimate = [int][math]::Floor($s.Scale * [math]::Sqrt($ratio) * $script:Cfg.ImgScaleMargin)
    return [int][math]::Max($minScale, [math]::Min($s.Scale - 1, $estimate))
}

# ---- 8B. ImageMagick: arguments, adaptive quality search, start, step ----
# One ImageMagick call. Input is the private copy in the work folder, read with an explicit coder
# (JPEG:, PNG: ...) so ImageMagick never guesses the format from the file contents.
function New-MagickArguments([int]$scalePct, [int]$quality) {
    $s   = $script:img
    $inp = "$($s.InCoder):$($script:imgSrc)[0]"     # [0] = first frame only
    $out = "$($s.Coder):$($script:imgTry)"
    $a = "-limit memory 2GiB -limit map 4GiB -limit disk 8GiB -limit time 300 `"$inp`" -auto-orient"
    # Convert incompatible color spaces before removing profiles or resizing.
    if ($s.ConvertToSRGB) {
        if ($s.HasICC) { $a += " -profile `"$($s.SRGBProfile)`"" }
        else          { $a += ' -colorspace sRGB' }
    }
    # Keep ICC color information while removing personal metadata.
    if ($script:strip) { $a += ' +profile "!icc,icm" +set comment +set label' }
    if ($script:maxPx -gt 0) { $a += " -resize `"$($script:maxPx)x$($script:maxPx)>`"" }   # '>' = only ever shrink
    if ($scalePct -lt 100)   { $a += " -resize $scalePct%" }
    switch ($s.Kind) {
        'jpg'  { $a += " -background white -alpha remove -alpha off -interlace Plane -sampling-factor 4:2:0 -define jpeg:optimize-coding=on -quality $quality" }
        'webp' { $a += " -define webp:method=5 -quality $quality" }
        'png'  {
            $a += " -define png:compression-level=9 -define png:compression-filter=$($s.PngFilter)"
            if ($script:strip) { $a += ' -define png:exclude-chunk=eXIf,tEXt,zTXt,iTXt,tIME' }
        }
    }
    return "$a `"$out`""
}

function Start-ImageAttempt([int]$scalePct, [int]$quality, [int]$pngFilter = 5) {
    $s = $script:img
    $s.Scale = $scalePct
    $s.Q     = $quality
    $s.PngFilter = $pngFilter
    if ($pngFilter -eq 5) { $s.PngFirstSize = [long]0 }
    $s.Tries++
    Remove-Quiet $script:imgTry
    $qText = if ($s.Kind -eq 'png') { ", PNG filter $pngFilter" } else { ", quality $quality" }
    Write-Log ("Try {0}: scale {1}%{2}" -f $s.Tries, $scalePct, $qText)
    Start-ToolProcess $script:magick (New-MagickArguments $scalePct $quality)
}

# ---- Adaptive quality estimation ----
# Interpolate between a fitting and oversized quality result. Keep the
# estimate away from the ends of the bracket to guarantee search progress.
function Get-NextImageQuality {
    $s = $script:img
    $lo = $s.Lo; $hi = $s.Hi
    if (($hi - $lo) -le 1) { return 0 }
    $mid = [int][math]::Floor(($lo + $hi) / 2.0)
    if ($s.HiSize -le $s.LoSize) { return $mid }
    $fraction = ($script:targetBytes - $s.LoSize) / [double]($s.HiSize - $s.LoSize)
    $estimate = [int][math]::Round($lo + ($hi - $lo) * $fraction)
    $guard = [int][math]::Max(1, [math]::Floor(($hi - $lo) * 0.20))
    $lower = $lo + $guard; $upper = $hi - $guard
    if ($lower -gt $upper) { return $mid }
    return [int][math]::Max($lower, [math]::Min($upper, $estimate))
}

# Start quality refinement at the largest resolution found to fit.
function Start-ImageQualitySearch {
    $s = $script:img
    $s.Phase = 'search'
    $s.Lo = $script:Cfg.ImgQualityMin
    $s.LoSize = $s.BestSize
    if ($s.BestScale -eq 100) {
        $s.Hi = $script:Cfg.ImgQualityMax
        $s.HiSize = $s.TopSize
    } else {
        $s.Hi = $script:Cfg.ImgQualityMax + 1
        $s.HiSize = [long]0
        Start-ImageAttempt $s.BestScale $script:Cfg.ImgQualityMax
        return 'continue'
    }
    $q = Get-NextImageQuality
    if ($q -eq 0) { return 'done' }
    Start-ImageAttempt $s.BestScale $q
    return 'continue'
}

# ---- Adaptive image search ----
# Prioritize resolution, then quality. PNG tries two lossless filters before
# resizing. Always retain a measured output no larger than the target.
function Step-ImageSearch([long]$size) {
    $s  = $script:img
    $ok = ($size -le $script:targetBytes)
    if ($ok -and ($s.BestSize -eq 0 -or $s.Scale -gt $s.BestScale -or
        ($s.Scale -eq $s.BestScale -and $s.Q -gt $s.BestQ))) {
        Copy-Item -LiteralPath $script:imgTry -Destination $script:imgBest -Force -ErrorAction Stop
        $s.BestSize = $size; $s.BestQ = $s.Q; $s.BestScale = $s.Scale
    }
    $qMax   = $script:Cfg.ImgQualityMax
    $qMin   = $script:Cfg.ImgQualityMin

    if ($s.Kind -eq 'png') {
        if (-not $ok -and $s.PngFilter -eq 5) {
            $s.PngFirstSize = $size
            Start-ImageAttempt $s.Scale 0 9
            return 'continue'
        }
        if ($ok) {
            $s.ScaleLow = $s.Scale
            if ($s.Scale -eq 100) { return 'done' }
        } else {
            $s.ScaleHigh = $s.Scale
            if ($s.PngFirstSize -gt 0) { $size = [math]::Min($size, $s.PngFirstSize) }
        }
        $nextScale = Get-NextImageScale $size
        if ($nextScale -eq 0) {
            if ($s.BestSize -gt 0) { return 'done' }
            return 'fail'
        }
        Start-ImageAttempt $nextScale 0 5
        return 'continue'
    }

    switch ($s.Phase) {
        'top' {
            if ($ok) { return 'done' }
            $s.TopSize = $size
            $s.Phase = 'floor'
            Start-ImageAttempt 100 $qMin
            return 'continue'
        }
        'floor' {
            if ($ok) { $s.ScaleLow = 100; return (Start-ImageQualitySearch) }
            $s.ScaleHigh = 100
            $s.Phase = 'scale'
        }
        'search' {
            if ($ok) {
                $s.Lo = $s.Q; $s.LoSize = $size
                if ($s.Q -eq $qMax) { return 'done' }
            } else {
                $s.Hi = $s.Q; $s.HiSize = $size
            }
            $nextQuality = Get-NextImageQuality
            if ($nextQuality -eq 0) { return 'done' }
            Start-ImageAttempt $s.BestScale $nextQuality
            return 'continue'
        }
        'scale' {
            if ($ok) { $s.ScaleLow = $s.Scale }
            else     { $s.ScaleHigh = $s.Scale }
        }
    }
    $nextScale = Get-NextImageScale $size
    if ($nextScale -eq 0) {
        if ($s.BestSize -le 0) { return 'fail' }
        return (Start-ImageQualitySearch)
    }
    Start-ImageAttempt $nextScale $qMin
    return 'continue'
}

function Start-MagickRun {
    $fmt   = $script:fmt
    $inExt = [IO.Path]::GetExtension($script:inFile).ToLowerInvariant()

    $m = 0
    $script:maxPx = 0
    if ([int]::TryParse($txtMax.Text.Trim(), [ref]$m) -and $m -gt 0) { $script:maxPx = $m }
    $script:strip = $chkStrip.Checked

    $script:imgSrc  = Join-Path $script:workDir ('src'  + $inExt)
    $script:imgTry  = Join-Path $script:workDir ('try'  + $fmt.Ext)
    $script:imgBest = Join-Path $script:workDir ('best' + $fmt.Ext)
    Copy-Item -LiteralPath $script:inFile -Destination $script:imgSrc -Force -ErrorAction Stop

    # ---- Source color management ----
    $inCoder = $script:ImageExts[$inExt]
    $analysis = Invoke-BoundedAnalysis $script:magick @('identify','-quiet','-limit','time','30','-format','%[colorspace]|%[profiles]',"${inCoder}:$($script:imgSrc)[0]") $script:Cfg.ProbeTimeoutMs
    $colorInfo = if ($analysis.Code -eq 0) { $analysis.Out } else { '' }
    if (-not $colorInfo) { throw 'Could not determine the source image color space.' }
    $colorParts = ([string]($colorInfo | Select-Object -First 1)) -split '\|', 2
    $colorSpace = $colorParts[0]
    $hasICC = ($colorParts.Count -gt 1 -and $colorParts[1] -match '\b(icc|icm)\b')
    $srgbProfile = Join-Path (Split-Path $script:magick -Parent) 'sRGB.icc'
    $convertToSRGB = ($colorSpace -eq 'CMYK' -or ($fmt.Kind -eq 'webp' -and $colorSpace -match 'Gray'))
    if ($convertToSRGB -and $hasICC -and -not (Test-Path -LiteralPath $srgbProfile -PathType Leaf)) {
        throw 'The bundled sRGB.icc color profile is missing.'
    }

    $script:img = @{
        # Format and color management.
        Kind = $fmt.Kind; Coder = $fmt.Coder; InCoder = $inCoder
        HasICC = [bool]$hasICC; ConvertToSRGB = $convertToSRGB; SRGBProfile = $srgbProfile
        # Adaptive search state.
        Phase = 'top'; Lo = 0; Hi = 0; Q = 0; Scale = 100; Tries = 0
        ScaleLow = 0; ScaleHigh = 101; LoSize = [long]0; HiSize = [long]0; TopSize = [long]0
        PngFilter = 5; PngFirstSize = [long]0
        # Best valid result.
        BestSize = [long]0; BestQ = 0; BestScale = 100
    }
    if (-not $script:batchActive) { $log.Clear() }; Set-RunProgress 0
    $extra = if ($script:maxPx -gt 0) { " | max $($script:maxPx) px" } else { '' }
    Write-Log ("ImageMagick {0} | target {1}{2}" -f $fmt.Ext, (Format-Bytes $script:targetBytes), $extra)
    if ($hasICC) { Write-Log 'ICC color profile detected.' }
    if ($convertToSRGB) { Write-Log 'Converting incompatible color space to sRGB.' }
    if ($script:strip) { Write-Log 'Metadata removal enabled; compatible ICC profile preserved.' }
    Set-Busy $true
    $timer.Interval = [TimeSpan]::FromMilliseconds($script:Cfg.ImageTimerMs)
    $q = if ($fmt.Kind -eq 'png') { 0 } else { $script:Cfg.ImgQualityMax }
    Start-ImageAttempt 100 $q
    $timer.Start()
}

function Step-MagickRun {
    $s = $script:img
    Set-RunProgress ([int][math]::Min(95, 8 * $s.Tries))
    if (-not $script:proc.HasExited) { return }
    $script:proc.WaitForExit()
    $code = $script:proc.ExitCode

    if ($code -ne 0) {
        $detail = Get-ToolError
        $wasBatch = $script:batchActive
        Finish $false "ImageMagick failed (exit code $code). $detail"
        if ($wasBatch) { return }
        [void](Show-Msg "Image compression failed.`n`n$detail" 'Error' 'OK' 'Error')
        return
    }

    $size = (Get-Item -LiteralPath $script:imgTry -ErrorAction Stop).Length
    if ($size -le 0) { throw 'ImageMagick produced an empty file.' }
    Write-Log ("   -> {0}" -f (Format-Bytes $size))
    $next = Step-ImageSearch $size
    if ($next -eq 'continue') { return }

    if ($next -eq 'fail') {
        $msg = "Could not reach $(Format-Bytes $script:targetBytes), even at $($script:Cfg.ImgScaleMin)% resolution scale."
        if ($s.Kind -eq 'png') { $msg += " PNG is lossless, so try JPG or WebP." } else { $msg += " Choose a larger target." }
        $wasBatch = $script:batchActive
        Finish $false $msg
        if ($wasBatch) { return }
        [void](Show-Msg $msg 'Target too small' 'OK' 'Warning')
        return
    }

    $how = if ($s.Kind -eq 'png') { "scale $($s.BestScale)%" } else { "quality $($s.BestQ), scale $($s.BestScale)%" }
    Complete-ImageRun $how
}

# ---- 8C. CaesiumCLT: native target-size compression ----
# Caesium handles JPEG/WebP quality search internally. PNG uses lossless
# optimization. Measure real output and refine resolution when necessary.
# Never use another compression engine as a hidden fallback.
function New-CaesiumArguments([int]$scalePct) {
    $s = $script:img
    if ($s.Kind -eq 'png') {
        $a = "--lossless --png-opt-level $($script:Cfg.CaesiumPngOpt)"
    } else {
        $a = "--max-size $($script:targetBytes)"
    }
    # Explicit conversion to the same format is rejected by CaesiumCLT.
    if ($s.ConvertFormat) { $a += " --format $($s.ConvertFormat)" }
    if ($script:strip) { $a += ' --keep-orientation' }
    else               { $a += ' --exif' }
    # JPEG ICC profiles are retained by default (do not use --strip-icc).
    if ($s.BaseEdge -gt 0) {
        $edge = [int][math]::Max(1, [math]::Floor($s.BaseEdge * $scalePct / 100.0))
        if ($scalePct -lt 100 -or $script:maxPx -gt 0) { $a += " --long-edge $edge --no-upscale" }
    } elseif ($script:maxPx -gt 0) {
        $a += " --long-edge $($script:maxPx) --no-upscale"
    }
    return "$a --overwrite all --json -o `"$($s.OutputDir)`" `"$($script:imgSrc)`""
}

function Start-CaesiumAttempt([int]$scalePct) {
    $s = $script:img
    $s.Scale = $scalePct; $s.Tries++
    Remove-Quiet $script:imgTry
    Remove-Quiet $s.JsonFile
    $method = if ($s.Kind -eq 'png') { 'lossless PNG' } else { 'native target size' }
    Write-Log ("Try {0}: scale {1}% | {2}" -f $s.Tries, $scalePct, $method)
    Start-ToolProcess $script:caesium (New-CaesiumArguments $scalePct) $s.JsonFile
}

function Start-CaesiumRun {
    $fmt = $script:fmt
    $inExt = [IO.Path]::GetExtension($script:inFile).ToLowerInvariant()
    if ($inExt -eq '.jpeg') { $inExt = '.jpg' }
    $m = 0; $script:maxPx = 0
    if ([int]::TryParse($txtMax.Text.Trim(), [ref]$m) -and $m -gt 0) { $script:maxPx = $m }
    $script:strip = $chkStrip.Checked

    $outDir = Join-Path $script:workDir 'caesium-out'
    New-Item -ItemType Directory -Path $outDir -ErrorAction Stop | Out-Null
    $script:imgSrc = Join-Path $script:workDir ('src' + $inExt)
    $script:imgTry = Join-Path $outDir ('src' + $fmt.Ext)
    $script:imgBest = Join-Path $script:workDir ('best' + $fmt.Ext)
    Copy-Item -LiteralPath $script:inFile -Destination $script:imgSrc -Force -ErrorAction Stop

    $dims = Get-CaesiumDimensions $script:imgSrc
    $baseEdge = 0
    if ($dims -match '^(\d+)x(\d+)$') {
        $baseEdge = [int][math]::Max([int]$Matches[1], [int]$Matches[2])
        if ($script:maxPx -gt 0) { $baseEdge = [math]::Min($baseEdge, $script:maxPx) }
    }
    $convert = ''
    if ($inExt -ne $fmt.Ext) {
        $convert = if ($fmt.Kind -eq 'jpg') { 'jpeg' } else { $fmt.Kind }
    }
    $script:img = @{
        Kind = $fmt.Kind; ConvertFormat = $convert; OutputDir = $outDir
        JsonFile = Join-Path $script:workDir 'caesium-result.json'
        BaseEdge = $baseEdge; Scale = 100; ScaleLow = 0; ScaleHigh = 101; Tries = 0
        BestSize = [long]0; BestScale = 100
    }
    if (-not $script:batchActive) { $log.Clear() }; Set-RunProgress 0
    $extra = if ($script:maxPx -gt 0) { " | max $($script:maxPx) px" } else { '' }
    Write-Log ("CaesiumCLT {0} | target {1}{2}" -f $fmt.Ext, (Format-Bytes $script:targetBytes), $extra)
    if ($script:strip) { Write-Log 'Metadata removal enabled; orientation retained where supported. JPEG ICC retained by default.' }
    if ($baseEdge -eq 0) { Write-Log 'Source dimensions unknown; automatic resolution refinement may be unavailable.' }
    Set-Busy $true
    $timer.Interval = [TimeSpan]::FromMilliseconds($script:Cfg.ImageTimerMs)
    Start-CaesiumAttempt 100
    $timer.Start()
}

function Step-CaesiumRun {
    $s = $script:img
    Set-RunProgress ([int][math]::Min(95, 8 * $s.Tries))
    if (-not $script:proc.HasExited) { return }
    $script:proc.WaitForExit()
    $code = $script:proc.ExitCode
    $result = $null
    try { $result = Get-Content -LiteralPath $s.JsonFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch {}
    $fileResult = @($result.files) | Select-Object -First 1
    # CaesiumCLT may report per-file errors in JSON even if its exit code is 0.
    if ($code -ne 0 -or -not $result -or $result.error -or $fileResult.status -ne 'success' -or
        -not (Test-Path -LiteralPath $script:imgTry -PathType Leaf)) {
        $detail = if ($result.error) { $result.error } elseif ($fileResult.message) { $fileResult.message } else { Get-ToolError }
        if (-not $detail) { $detail = 'No valid output was produced.' }
        $wasBatch = $script:batchActive
        Finish $false "CaesiumCLT failed (exit code $code). $detail"
        if ($wasBatch) { return }
        [void](Show-Msg "CaesiumCLT compression failed.`n`n$detail" 'Error' 'OK' 'Error')
        return
    }

    $size = (Get-Item -LiteralPath $script:imgTry -ErrorAction Stop).Length
    if ($size -le 0) { throw 'CaesiumCLT produced an empty file.' }
    Write-Log ("   -> {0}" -f (Format-Bytes $size))
    if ($size -le $script:targetBytes) {
        if ($s.BestSize -eq 0 -or $s.Scale -gt $s.BestScale) {
            Copy-Item -LiteralPath $script:imgTry -Destination $script:imgBest -Force -ErrorAction Stop
            $s.BestSize = $size; $s.BestScale = $s.Scale
        }
        $s.ScaleLow = $s.Scale
        if ($s.Scale -eq 100) { Complete-ImageRun "scale 100%"; return }
    } else {
        $s.ScaleHigh = $s.Scale
    }

    $nextScale = if ($s.BaseEdge -gt 0) { Get-NextImageScale $size } else { 0 }
    if ($nextScale -gt 0) { Start-CaesiumAttempt $nextScale; return }
    if ($s.BestSize -gt 0) { Complete-ImageRun "scale $($s.BestScale)%"; return }

    $msg = if ($s.BaseEdge -gt 0) {
        "Could not reach $(Format-Bytes $script:targetBytes), even at $($script:Cfg.ImgScaleMin)% resolution scale."
    } else {
        'Could not reach the target and source dimensions could not be read. Try ImageMagick or a larger target.'
    }
    if ($s.Kind -eq 'png') { $msg += ' PNG is lossless; try JPG or WebP.' }
    $wasBatch = $script:batchActive
    Finish $false $msg
    if ($wasBatch) { return }
    [void](Show-Msg $msg 'Target too small' 'OK' 'Warning')
}

# ---- 8D. Image engine dispatch ----
function Start-ImageRun {
    $script:imageEngine = Get-ImageEngine
    Initialize-RunPaths
    switch ($script:imageEngine) {
        'ImageMagick' { Start-MagickRun }
        'CaesiumCLT'  { Start-CaesiumRun }
        default       { throw 'No image compression engine is selected.' }
    }
}

function Step-ImageRun {
    switch ($script:imageEngine) {
        'ImageMagick' { Step-MagickRun }
        'CaesiumCLT'  { Step-CaesiumRun }
        default       { throw 'Unknown image compression engine.' }
    }
}

# =====================================================================
# 9. RUN CONTROL (shared: stop, finish, and the timer that drives both modes)
# =====================================================================
# ---- 9A. Run paths and output publication ----
function Initialize-RunPaths {
    if ($script:workDir -or $script:outTmp) { throw 'A previous compression run has not been cleaned up.' }
    $script:inFile = Get-CompressionLocalPath $script:inFile
    $script:outFile = Get-CompressionLocalPath $script:outFile -AllowMissing
    $id = [guid]::NewGuid().ToString('N')
    $dir = Join-Path (Get-CompressionLocalPath $env:TEMP -Directory) ('vc_' + $id)
    $part = Join-Path (Split-Path $script:outFile -Parent) ('vc_' + $id + '.part')
    if ((Test-Path -LiteralPath $dir) -or (Test-Path -LiteralPath $part)) { throw 'Temporary path already exists.' }
    New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
    $script:workDir = $dir
    $script:outTmp  = $part
    $script:logBase  = Join-Path $dir 'pass'
    $script:progFile = Join-Path $dir 'progress.txt'
    $script:errFile  = Join-Path $dir 'tool_err.txt'
}

# Publish only a verified, complete temporary file. A newly appearing output
# is not overwritten unless the user previously approved replacing that path.
function Publish-Output {
    [void](Get-CompressionLocalPath $script:outTmp)
    [void](Get-CompressionLocalPath $script:outFile -AllowMissing)
    if ($script:outOverwrite -and (Test-Path -LiteralPath $script:outFile -PathType Leaf)) {
        [IO.File]::Replace($script:outTmp, $script:outFile, [NullString]::Value)
    } else {
        [IO.File]::Move($script:outTmp, $script:outFile)
    }
    $script:outTmp = ''
}

# ---- 9B. External process lifecycle ----
function Start-ToolProcess([string]$exe, [string]$arguments, [string]$stdoutFile = '') {
    if ($script:proc) {
        if (-not $script:proc.HasExited) { throw 'A compression process is already running.' }
        $script:proc.Dispose()
        $script:proc = $null
    }
    $start = @{
        FilePath = (Get-CompressionLocalPath $exe); ArgumentList = $arguments
        NoNewWindow = $true; PassThru = $true
        RedirectStandardError = $script:errFile; ErrorAction = 'Stop'
        WorkingDirectory = $script:workDir  # isolates relative x265 statistics files
    }
    if ($stdoutFile) { $start.RedirectStandardOutput = $stdoutFile }
    $script:proc = Start-Process @start
    $null = $script:proc.Handle   # keep ExitCode available after the process exits
    $script:processStarted = [DateTime]::UtcNow
    $script:lastProgressAt = $script:processStarted
    $script:lastProgressSeconds = -1.0
    $script:pendingTimeout = ''
}

function Get-CompressionTimeout {
    $now = [DateTime]::UtcNow
    if ($script:mode -eq 'image') {
        if (($now - $script:processStarted).TotalSeconds -ge $script:Cfg.ImageTimeoutSec) { return 'Image compression attempt timed out.' }
    } else {
        $seconds = Get-ProgressSeconds
        if ($seconds -gt $script:lastProgressSeconds) { $script:lastProgressSeconds = $seconds; $script:lastProgressAt = $now }
        if (($now - $script:lastProgressAt).TotalSeconds -ge $script:Cfg.VideoIdleSec) { return 'Video compression stopped: no encoding progress for 10 minutes.' }
    }
    return ''
}

function Stop-Encode {
    if (-not $script:proc) { return $true }
    try {
        if (-not $script:proc.HasExited) {
            try { $script:proc.Kill() } catch {}
            if (-not $script:proc.WaitForExit(5000)) { return $false }
        }
        $script:proc.WaitForExit()
        $script:proc.Dispose()
        $script:proc = $null
        return $true
    } catch { return $false }
}

# Last lines the active tool wrote to stderr.
function Get-ToolError {
    try {
        if (Test-Path -LiteralPath $script:errFile) {
            return ((Get-Content -LiteralPath $script:errFile -Tail 12) -join ' | ')
        }
    } catch {}
    return ''
}

# ---- 9C. Cleanup and UI state ----
function Clear-RunFiles {
    Remove-Quiet $script:outTmp
    Remove-Quiet $script:workDir -Recurse
    $script:outTmp = ''; $script:workDir = ''
    $script:logBase = ''; $script:progFile = ''; $script:errFile = ''
    $script:imgSrc = ''; $script:imgTry = ''; $script:imgBest = ''; $script:img = $null
    $script:outOverwrite = $false
    $script:pendingTimeout = ''
}

function Set-RunProgress([int]$percent) {
    if ($script:batchActive) {
        $percent = [int][math]::Floor((100 * $script:batchIndex + $percent) / $script:batchJobs.Count)
    }
    $bar.Value = [math]::Max(0, [math]::Min(100, $percent))
}

# ---- 9D. Batch queue and execution ----
function Start-Batch {
    $bytes = Get-TargetBytes
    $fmt = Get-Format
    $folder = $txtOut.Text.Trim().Trim('"')
    if ($folder) { $folder = Get-CompressionLocalPath $folder -Directory }
    $inputs = @($script:batchFiles | ForEach-Object { Get-CompressionLocalPath $_ })
    $jobs = @()
    foreach ($path in $inputs) {
        if ((Get-MediaKind $path) -ne $script:mode -or ($script:mode -eq 'image' -and -not (Test-ImageEngineInput $path))) { throw "Unsupported input for selected mode or engine: $path" }
        $item = Get-Item -LiteralPath $path -ErrorAction Stop
        if ($item.Length -le 0) { throw "Empty input: $path" }
        $target = Get-EffectiveTarget $path $bytes
        if ($target -le 0) { throw 'Set a default target size or edit the target for every file in the queue.' }
        $dir = if ($folder) { $folder } else { Get-CompressionLocalPath $item.DirectoryName -Directory }
        $stem = [IO.Path]::GetFileNameWithoutExtension($path) + '_compressed'
        $out = Join-Path $dir ($stem + $fmt.Ext)
        $n = 2
        while (($inputs -contains $out) -or ($jobs.Output -contains $out) -or (Test-Path -LiteralPath $out)) {
            $out = Join-Path $dir ($stem + '_' + $n + $fmt.Ext); $n++
        }
        $jobs += [pscustomobject]@{ Input = $path; Output = $out; TargetBytes = $target }
    }
    foreach ($row in $script:queues[$script:mode]) { Reset-QueueItemResult $row }
    $script:batchJobs = $jobs; $script:batchIndex = 0
    $script:batchSuccess = 0; $script:batchFailed = 0
    $script:batchCancelled = $false; $script:batchActive = $true
    $script:fmt = $fmt
    $queueList.Items.Refresh()
    $log.Clear(); $bar.Value = 0
    Set-Busy $true
    $script:batchPending = $true; $timer.Start()
}

function Start-NextBatchFile {
    $script:batchPending = $false
    $job = $script:batchJobs[$script:batchIndex]
    $script:inFile = $job.Input; $script:outFile = $job.Output; $script:outOverwrite = $false
    $script:targetBytes = $job.TargetBytes
    Set-QueueItemStatus $job.Input 'Compressing'
    $lblInfo.Text = "Compressing file $($script:batchIndex + 1) of $($script:batchJobs.Count)"
    Write-Log "$($lblInfo.Text): $($job.Input)"
    try {
        if ($script:mode -eq 'image') { Start-ImageRun } else { Start-VideoRun }
    } catch {
        Write-ErrorLog $_.Exception.ToString()
        Finish $false "Could not start: $($_.Exception.Message)"
    }
}

# Cleanup + log only. Callers show any dialogs afterwards.
function Finish([bool]$ok, [string]$msg) {
    $timer.Stop()
    if (-not (Stop-Encode)) {
        Write-Log 'Could not stop the active process. Waiting for it to exit; try Cancel again.'
        $timer.Start()
        return
    }
    Clear-RunFiles
    if ($script:batchActive) {
        Write-Log $msg
        if (-not $script:batchCancelled) {
            Set-QueueItemStatus $script:batchJobs[$script:batchIndex].Input $(if ($ok) { 'Completed' } else { 'Failed' })
            if ($ok) { $script:batchSuccess++ } else { $script:batchFailed++ }
            $script:batchIndex++
        } else {
            for ($i = $script:batchIndex; $i -lt $script:batchJobs.Count; $i++) { Set-QueueItemStatus $script:batchJobs[$i].Input 'Cancelled' }
        }
        Set-RunProgress 0
        if (-not $script:batchCancelled -and $script:batchIndex -lt $script:batchJobs.Count) {
            $script:batchPending = $true; $timer.Start(); return
        }
        $summary = "Batch finished: $($script:batchSuccess) succeeded, $($script:batchFailed) failed, $($script:batchJobs.Count - $script:batchIndex) unprocessed."
        $completedPaths = @($script:queues[$script:mode] | Where-Object Status -eq 'Completed' | ForEach-Object Path)
        $folders = @($script:batchJobs | Where-Object { $_.Input -in $completedPaths } | ForEach-Object { [IO.Path]::GetDirectoryName($_.Output) } | Select-Object -Unique)
        $tool = if ($script:mode -eq 'image') { 'Image compression' } else { 'Video compression' }
        $script:batchPending = $false; $script:batchActive = $false
        Set-Busy $false; $lblInfo.Text = $summary; Write-Log $summary
        Show-MediaForgeCompletion -Owner $Window -Tool $tool -Completed $script:batchSuccess -Failed $script:batchFailed -Cancelled ($script:batchJobs.Count - $script:batchIndex) -OutputFolders $folders -Detail $summary
        return
    }
    if ($script:busy) { Set-QueueItemStatus $script:inFile $(if ($ok) { 'Completed' } elseif ($msg -eq 'Cancelled.') { 'Cancelled' } else { 'Failed' }) }
    Set-Busy $false
    Write-Log $msg
    $bar.Value = if ($ok) { 100 } else { 0 }
}

# ---- 9E. Progress timer ----
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds($script:Cfg.TimerMs)
$timer.Add_Tick({
    try {
        if ($script:batchActive -and $script:batchPending) { Start-NextBatchFile; return }
        if ($script:batchActive -and $script:batchCancelled) { Finish $false 'Cancelled.'; return }
        if (-not $script:busy -or -not $script:proc) { return }
        if ($script:pendingTimeout) { Finish $false $script:pendingTimeout; return }
        if (-not $script:proc.HasExited) {
            $script:pendingTimeout = Get-CompressionTimeout
            if ($script:pendingTimeout) { Finish $false $script:pendingTimeout; return }
        }
        if ($script:mode -eq 'image') { Step-ImageRun } else { Step-VideoRun }
    } catch {
        Write-ErrorLog $_.Exception.ToString()
        Finish $false "Unexpected error: $($_.Exception.Message)"
        if ($script:batchFiles.Count -gt 1) { return }
        [void](Show-Msg "Unexpected error:`n$($_.Exception.Message)`n`nDetails: $($script:ErrLog)" 'Error' 'OK' 'Error')
    }
})

# =====================================================================
# 10. EVENTS
# =====================================================================
# ---- mode ----
$cmbImageEngine.Add_SelectionChanged({
    if ($script:modeLock -or $script:busy) { return }
    $script:dimPath = ''; $script:dimVal = ''
    if ($script:mode -eq 'image') { Update-Info }
})

# ---- input / output files ----
$btnIn.Add_Click({
    $vid = ($script:VideoExts | ForEach-Object { "*$_" }) -join ';'
    $exts = if ((Get-ImageEngine) -eq 'CaesiumCLT') { $script:CaesiumExts } else { $script:ImageExts.Keys }
    $img = ($exts | ForEach-Object { "*$_" }) -join ';'
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter      = "Supported files|$vid;$img|Video files|$vid|Image files|$img|All files|*.*"
    $dlg.FilterIndex = if ($script:mode -eq 'image') { 3 } else { 2 }
    $dlg.Multiselect = $true
    try { if ($dlg.ShowDialog() -eq 'OK') { Set-InputFiles $dlg.FileNames } } finally { $dlg.Dispose() }
})
$btnRemove.Add_Click({
    if ($script:busy) { return }
    foreach ($row in @($queueList.SelectedItems)) { [void]$script:queues[$script:mode].Remove($row) }
    Update-CompressionSelection
})
$btnClear.Add_Click({
    if ($script:busy) { return }
    $script:queues[$script:mode].Clear()
    Update-CompressionSelection
})
$queueList.Add_SelectionChanged({ $btnRemove.Enabled = (-not $script:busy -and $queueList.SelectedItems.Count -gt 0); $btnTarget.Enabled=$btnRemove.Enabled })
$btnTarget.Add_Click({ Show-TargetEditor })
# Routed cell-button clicks share the same editor as the toolbar action.
$queueList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
    param($sender,$eventArgs)
    if ($eventArgs.OriginalSource -is [Windows.Controls.Button] -and $eventArgs.OriginalSource.Tag -eq 'EditTargetCell') {
        $eventArgs.Handled = $true
        Invoke-TargetCellEdit $eventArgs.OriginalSource
    }
})
$btnLog.Add_Click({
    $logPanel.Visibility = if ($logPanel.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }
    $btnLog.Content = if ($logPanel.Visibility -eq 'Visible') { 'Hide log' } else { 'Show log' }
    if ($logPanel.Visibility -eq 'Visible') { $log.ScrollToEnd() }
})
Refresh-CompressionQueue
$btnOut.Add_Click({
    if ($script:batchFiles.Count -gt 1) {
        $folderDlg = New-Object System.Windows.Forms.FolderBrowserDialog
        try { if ($folderDlg.ShowDialog() -eq 'OK') { $txtOut.Text = $folderDlg.SelectedPath } } finally { $folderDlg.Dispose() }
        return
    }
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    if ($script:mode -eq 'image') { $dlg.Filter = 'JPG image|*.jpg|WebP image|*.webp|PNG image|*.png' }
    else                          { $dlg.Filter = ($script:Formats | ForEach-Object { "$($_.Name)|*$($_.Ext)" }) -join '|' }
    $dlg.FilterIndex = $cmbFmt.SelectedIndex + 1
    if ($dlg.ShowDialog() -eq 'OK') {
        $txtOut.Text = $dlg.FileName
        $cmbFmt.SelectedIndex = $dlg.FilterIndex - 1   # triggers the extension sync below
    }
})

# ---- target size, format and options ----
$txtMB.Add_TextChanged({
    $clean = $txtMB.Text -replace '\D', ''          # also strips pasted non-digits
    if ($clean -ne $txtMB.Text) { $txtMB.Text = $clean; $txtMB.SelectionStart = $txtMB.Text.Length }
    Update-Info
})
$btnMinus.Add_Click({
    $step = Get-SizeStep
    $n = [long]0; [void][long]::TryParse($txtMB.Text.Trim(), [ref]$n)
    if ($n -gt $step) { $txtMB.Text = [string]($n - $step) } elseif ($n -gt 1) { $txtMB.Text = '1' }
})
$btnPlus.Add_Click({
    $step = Get-SizeStep
    $n = [long]0; [void][long]::TryParse($txtMB.Text.Trim(), [ref]$n)
    $txtMB.Text = [string]([math]::Min($n + $step, 99999999))
})
$cmbUnit.Add_SelectionChanged({ Update-Info })
$cmbVideoAudio.Add_SelectionChanged({ if (-not $script:modeLock) { Update-Info } })

$txtMax.Add_TextChanged({
    $clean = $txtMax.Text -replace '\D', ''
    if ($clean -ne $txtMax.Text) { $txtMax.Text = $clean; $txtMax.SelectionStart = $txtMax.Text.Length }
})

$chkCpu.Add_Checked({ Update-EncoderUi; Update-Info })
$chkCpu.Add_Unchecked({ Update-EncoderUi; Update-Info })
$cmbFmt.Add_SelectionChanged({
    if ($script:modeLock) { return }
    # keep the output file extension in sync with the chosen format
    $o = $txtOut.Text.Trim().Trim('"')
    if ($o -and $script:batchFiles.Count -le 1) { $txtOut.Text = [IO.Path]::ChangeExtension($o, (Get-Format).Ext) }
    Update-EncoderUi
    Update-Info
})

# ---- run / cancel ----
$btnCancel.Add_Click({ if ($script:batchActive) { $script:batchCancelled = $true; $script:batchPending = $false }; $script:pendingTimeout = 'Cancelled.'; Finish $false 'Cancelled.' })

$btnGo.Add_Click({
    try {
        if ($script:batchFiles.Count -gt 1) { Start-Batch; return }
        # ---- validate input ----
        $in = if ($script:batchFiles.Count -eq 1) { $script:batchFiles[0] } else { '' }
        if ([string]::IsNullOrWhiteSpace($in) -or -not (Test-CompressionLocalFile $in)) { [void](Show-Msg 'Select a valid local input file.' 'Error' 'OK' 'Warning'); return }
        $inFull = Get-CompressionLocalPath $in
        $kind = Get-MediaKind $inFull
        if ($kind -ne $script:mode) {
            [void](Show-Msg "This file is not a $($script:mode) file. Switch the Mode, or choose another file." 'Wrong file type' 'OK' 'Warning'); return }
        if ($kind -eq 'image' -and -not (Test-ImageEngineInput $inFull)) {
            [void](Show-Msg 'The selected image engine does not support this input. CaesiumCLT supports JPG, PNG and WebP. Use ImageMagick for BMP or TIFF.' 'Unsupported input' 'OK' 'Warning'); return
        }

        # ---- validate target size (box starts empty) ----
        $bytes = Get-EffectiveTarget $inFull (Get-TargetBytes)
        if ($bytes -le 0) {
            [void](Show-Msg "Enter a target size, for example 20 MB for a video or 500 KB for an image (maximum $($script:Cfg.MaxMB) MB)." 'Target size needed' 'OK' 'Warning')
            $txtMB.Focus(); return }

        # ---- validate output ----
        $out = $txtOut.Text.Trim().Trim('"')
        if ([string]::IsNullOrWhiteSpace($out)) { [void](Show-Msg 'Choose an output file.' 'Error' 'OK' 'Warning'); return }
        $fmt = Get-Format
        if ([IO.Path]::GetExtension($out) -ine $fmt.Ext) { $out = [IO.Path]::ChangeExtension($out, $fmt.Ext) }
        $txtOut.Text = $out
        $outFull = Get-CompressionLocalPath $out -AllowMissing
        if ($outFull -ieq $inFull) { [void](Show-Msg 'Output must be a different file than the input.' 'Error' 'OK' 'Warning'); return }
        if (-not (Test-Path -LiteralPath (Split-Path $outFull -Parent) -PathType Container)) {
            [void](Show-Msg 'The output folder does not exist.' 'Error' 'OK' 'Warning'); return }
        if (Test-Path -LiteralPath $outFull -PathType Container) {
            [void](Show-Msg 'Output must be a file, not a folder.' 'Error' 'OK' 'Warning'); return
        }
        $overwrite = Test-Path -LiteralPath $outFull -PathType Leaf
        if ($overwrite) {
            if ((Show-Msg "$outFull already exists.`n`nOverwrite it?" 'Confirm' 'YesNo' 'Question') -ne 'Yes') { return }
        }

        $origBytes = (Get-Item -LiteralPath $inFull -ErrorAction Stop).Length
        if ($origBytes -le 0) {
            [void](Show-Msg 'The input file is empty.' 'Error' 'OK' 'Warning'); return
        }
        if ($bytes -ge $origBytes) {
            $msg = "Target ({0}) is not smaller than the source ({1}). Continue anyway?" -f (Format-Bytes $bytes), (Format-Bytes $origBytes)
            if ((Show-Msg $msg 'Confirm' 'YesNo' 'Question') -ne 'Yes') { return }
        }

        $script:fmt         = $fmt
        $script:inFile      = $inFull
        $script:outFile     = $outFull
        $script:outOverwrite = $overwrite
        $script:targetBytes = $bytes
        Reset-QueueItemResult $script:queues[$script:mode][0]
        $queueList.Items.Refresh()

        if ($script:mode -eq 'image') { Start-ImageRun } else { Start-VideoRun }
    } catch {
        Write-ErrorLog $_.Exception.ToString()
        Finish $false "Could not start: $($_.Exception.Message)"
        [void](Show-Msg "Could not start:`n$($_.Exception.Message)`n`nDetails: $($script:ErrLog)" 'Error' 'OK' 'Error')
    }
})

# ---- window lifecycle ----
$Window.Add_Closing({
    param($sender, $eventArgs)
    if ($eventArgs.Cancel) { return }
    $timer.Stop()
    if (-not (Stop-Encode)) {
        $eventArgs.Cancel = $true
        $timer.Start()
        [void](Show-Msg 'Could not stop the active process. Try Cancel again before closing.' 'Warning' 'OK' 'Warning')
        return
    }
    Clear-RunFiles
})

# GPU detection runs after the window is visible (it takes a few seconds on some PCs).
$Window.Add_ContentRendered({
    $lblEnc.Text = 'Encoder: detecting GPU...'
    $script:CompressionView.UpdateLayout()
    try { $script:detected = Get-BestEncoder } catch { $script:detected = $script:CpuEncoder }
    Set-Encoder (Get-ChosenEncoder)
    Update-EncoderUi
    Refresh-CompressionQueue
    Write-Log "Detected video encoder: $($script:detected.Name)"
    if ($script:ImageEngines.Count -gt 0) { Write-Log ('Available image engines: ' + ($script:ImageEngines -join ', ')) }
    if ($script:caesiumUnavailable) { Write-Log ('CaesiumCLT unavailable: ' + $script:caesiumUnavailable) }
})

# ============================================================================
# 11. Host navigation API
# ============================================================================
function Test-CompressionBusy { return [bool]$script:busy }
function Get-CompressionMode { return $script:mode }
function Select-CompressionMode([string]$Mode) {
    if ($script:busy) { return }
    if ($Mode -eq 'image' -and $script:ImageEngines.Count -eq 0) { [void](Show-Msg 'Image engines are missing from tools.' 'MediaForge' 'OK' 'Warning'); return }
    if ($script:mode -ne $Mode) { Set-Mode $Mode }
}
function Add-CompressionFiles([string[]]$Paths) { if (-not $script:busy) { Set-InputFiles $Paths } }
function Test-CompressionView {
    if (-not $script:CompressionView -or $cmbFmt.Items.Count -ne $script:Formats.Count) { throw 'Compression view initialization failed.' }
    Select-CompressionMode 'image'
    if ($script:ImageEngines.Count -gt 0 -and ($cmbFmt.Items.Count -ne 3 -or -not $cmbImageEngine.Visible)) { throw 'Image compression settings failed.' }
    if ($script:ImageEngines.Count -gt 0 -and ($videoOptions.Visible -or -not $chkStrip.Visible -or -not $txtMax.Visible)) { throw 'Image-only controls failed.' }
    Select-CompressionMode 'video'
    if ($cmbFmt.Items.Count -ne $script:Formats.Count -or $cmbImageEngine.Visible) { throw 'Video compression settings failed.' }
    if (-not $videoOptions.Visible -or $chkStrip.Visible -or $txtMax.Visible -or $cmbResolution.Items.Count -ne 6 -or $cmbVideoAudio.Items.Count -ne 8) { throw 'Video-only controls failed.' }
    Show-TargetEditor -ValidateUI
    $targetCell = $queueList.View.Columns[1].CellTemplate.LoadContent()
    if ($targetCell -isnot [Windows.Controls.Button] -or $targetCell.Tag -ne 'EditTargetCell') { throw 'Clickable target cell is missing.' }
    if (-not $targetCell.GetBindingExpression([Windows.UIElement]::IsEnabledProperty)) { throw 'Target cell busy-state binding is missing.' }
    try {
        Set-Busy $true
        if (-not $queueList.IsEnabled -or $queueList.Tag -ne $false -or $btnTarget.Enabled -or $btnRemove.Enabled -or $btnClear.Enabled) { throw 'Compression queue busy-state validation failed.' }
    } finally { Set-Busy $false }
    if ((ConvertTo-TargetBytes '20' 'MB') -ne 20MB -or (ConvertTo-TargetBytes '500' 'KB') -ne 500KB -or (ConvertTo-TargetBytes '0' 'MB') -ne 0) { throw 'Target size validation failed.' }
    $oldHevc = $script:detectedHevc
    try {
        $script:detectedHevc = $script:HevcCpuEncoder
        $cmbFmt.SelectedIndex = 3
        if ((Get-Format).Kind -ne 'hevc' -or (Get-ChosenEncoder).Id -ne 'libx265') { throw 'H.265 codec selection failed.' }
        $cmbFmt.SelectedIndex = 6
        if ((Get-ChosenEncoder).Id -ne 'libvpx-vp9') { throw 'VP9 codec selection failed.' }
        $cmbFmt.SelectedIndex = 7
        if ((Get-Format).Kind -ne 'av1' -or (Get-ChosenEncoder).Id -ne 'libaom-av1') { throw 'AV1 codec selection failed.' }
    } finally {
        $cmbFmt.SelectedIndex = 0
        $script:detectedHevc = $oldHevc
    }
    'Compression view passed.'
}
Export-ModuleMember -Function Test-CompressionBusy,Get-CompressionMode,Select-CompressionMode,Add-CompressionFiles,Test-CompressionView

