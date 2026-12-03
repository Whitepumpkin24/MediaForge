# MediaForge 2.5.0 | Shared raster and SVG converter (loaded by MediaForge.ps1).
# Shares the application's local path validation, process launcher and WPF theme.

# 01 | State and supported image inputs
. (Join-Path $script:Root 'VectorInput.ps1')
. (Join-Path $script:Root 'VectorTrace.ps1')
. (Join-Path $script:Root 'VectorPreview.ps1')
$script:ImageConvertQueues = @{
    imageconvert = (New-Object 'System.Collections.ObjectModel.ObservableCollection[object]')
    svgconvert = (New-Object 'System.Collections.ObjectModel.ObservableCollection[object]')
    svgtrace = (New-Object 'System.Collections.ObjectModel.ObservableCollection[object]')
}
$script:ImageConvertViews = @{}
$script:ImageConvertViewMode = 'imageconvert'
$script:SvgLastRasterFormat = 1 # PNG; remember the last raster output when changing directions.
$script:ImageConvertBatch = $null
$script:ImageConvertJob = $null
$script:ImageConvertCurrent = $null
$script:ImageConvertStage = $null
$script:ImageConvertCancelled = $false
$script:ImageConvertTimeout = $false
$script:ImageConvertCoders = @{ '.jpg'='JPEG'; '.jpeg'='JPEG'; '.png'='PNG'; '.webp'='WEBP'; '.bmp'='BMP'; '.tif'='TIFF'; '.tiff'='TIFF' }
$script:ImageConvertTools = @{ ImageMagick=(Join-Path $script:Root 'tools\imagemagick\magick.exe'); CaesiumCLT=(Join-Path $script:Root 'tools\caesium\caesiumclt.exe'); VTracer=(Join-Path $script:Root 'tools\vtracer\vtracer.exe') }
foreach ($mode in @('imageconvert','svgconvert')) {
    $prefix = if ($mode -eq 'svgconvert') { 'VC' } else { 'IC' }
    $script:IC = @{}
    foreach ($name in @('Engine','Format','Quality','Edge','IconSize','Metadata','Output','Browse','Add','Remove','Clear','Files','Count','Empty','Status','Progress','Start','Cancel','Open')) {
        $script:IC[$name] = $script:Window.FindName("$prefix$name")
    }
    $script:IC.VectorDpi = if ($mode -eq 'svgconvert') { $script:Window.FindName('VCVectorDpi') } else { $null }
    if ($mode -eq 'svgconvert') {
        foreach ($name in @('TracePanel','TracePreset','TraceMode','TracePrecision','TraceSpeckle','Preview','Subtitle','DropHint','Help','QualityPanel','EdgePanel','IconPanel','RenderPanel')) { $script:IC[$name] = $script:Window.FindName("VC$name") }
    }
    $script:ImageConvertViews[$mode] = $script:IC
    $script:ImageConvertQueue = $script:ImageConvertQueues[$mode]
    $script:IC.Files.ItemsSource = $script:ImageConvertQueue
    $engineNames = if ($mode -eq 'svgconvert') { @('ImageMagick','VTracer') } else { @('ImageMagick','CaesiumCLT') }
    foreach ($engine in $engineNames) {
        if (Test-Path -LiteralPath $script:ImageConvertTools[$engine] -PathType Leaf) { [void]$script:IC.Engine.Items.Add($engine) }
    }
    $formatNames = @('JPG','PNG','WebP','TIFF','BMP','ICO')
    if ($mode -eq 'svgconvert') { $formatNames += 'SVG' }
    foreach ($format in $formatNames) {
        $choice = New-Object Windows.Controls.ComboBoxItem
        $choice.Content = $format
        [Windows.Controls.ToolTipService]::SetShowOnDisabled($choice,$true)
        [void]$script:IC.Format.Items.Add($choice)
    }
    foreach ($q in @(100,95,90,85,80,75,60,40,20,1)) { [void]$script:IC.Quality.Items.Add($q) }
    foreach ($edge in @('Original','256','512','1024','1920','2560','3840')) { [void]$script:IC.Edge.Items.Add($edge) }
    foreach ($size in @('Multi-resolution','16','32','48','64','128','256')) { [void]$script:IC.IconSize.Items.Add($size) }
    if ($script:IC.VectorDpi) {
        foreach ($dpi in @(96,150,200,300)) { [void]$script:IC.VectorDpi.Items.Add($dpi) }
        $script:IC.VectorDpi.SelectedItem = 96
        $script:IC.VectorDpi.ToolTip = New-HelpTip 'Vector rendering DPI' '96 DPI is the default. Higher values increase rendering resolution for vector inputs only.'
        foreach ($preset in @('Poster','Photo','Black & white')) { [void]$script:IC.TracePreset.Items.Add($preset) }
        foreach ($curve in @('Spline','Polygon','Pixel')) { [void]$script:IC.TraceMode.Items.Add($curve) }
        foreach ($precision in 1..8) { [void]$script:IC.TracePrecision.Items.Add($precision) }
        foreach ($speckle in 0..128) { [void]$script:IC.TraceSpeckle.Items.Add($speckle) }
        $script:IC.TracePreset.SelectedIndex=0; $script:IC.TraceMode.SelectedIndex=0
        $script:IC.TracePrecision.SelectedItem=6; $script:IC.TraceSpeckle.SelectedItem=4
        $script:IC.TracePreset.ToolTip = New-HelpTip 'Tracing preset' 'Poster for logos and graphics, Photo for detailed color images, Black & white for monochrome line art.'
        $script:IC.TraceMode.ToolTip = New-HelpTip 'Curve fitting' 'Spline creates smooth curves; Polygon uses straight segments; Pixel retains pixel-like edges.'
        $script:IC.TracePrecision.ToolTip = New-HelpTip 'Color precision' 'Higher values retain more color detail and can create larger SVG files.'
        $script:IC.TraceSpeckle.ToolTip = New-HelpTip 'Remove speckles' 'Discard small regions below the selected pixel threshold.'
        $script:IC.Preview.ToolTip = New-HelpTip 'Live SVG preview' 'Select one image to compare it with a traced preview. Apply your settings to the full-resolution conversion.'
        [Windows.Controls.ToolTipService]::SetShowOnDisabled($script:IC.Preview,$true)
        $script:IC.Engine.ToolTip = New-HelpTip 'Automatic engine' 'MediaForge selects ImageMagick for vector-to-image or VTracer for image-to-vector based on the output format.'
        [Windows.Controls.ToolTipService]::SetShowOnDisabled($script:IC.Engine,$true)
    }
    $script:IC.Quality.SelectedItem = 100
    $script:IC.Edge.SelectedIndex = 0
    $script:IC.IconSize.SelectedIndex = 0
    $script:IC.Output.Text = [Environment]::GetFolderPath('MyDocuments')
    $script:IC.Format.ToolTip = New-HelpTip 'Output format' 'ICO and BMP are available only with ImageMagick.'
    $script:IC.IconSize.ToolTip = New-HelpTip 'Icon size' 'Multi-resolution includes 16, 32, 48, 64, 128 and 256 pixels in a single ICO file.'
    $script:IC.Engine.SelectedIndex = 0
    $script:IC.Format.SelectedIndex = if ($mode -eq 'svgconvert') { if ('ImageMagick' -in $script:IC.Engine.Items) { 1 } elseif ('VTracer' -in $script:IC.Engine.Items) { 6 } else { 1 } } else { 0 }
}
$script:IC = $script:ImageConvertViews['imageconvert']
$script:ImageConvertQueue = $script:ImageConvertQueues['imageconvert']

# 02 | Engine-dependent settings and queue controls
function Get-ImageConvertFileFilter([string]$Engine,[string]$Mode='imageconvert') {
    if ($Mode -eq 'svgconvert') { return 'SVG / SVGZ and PNG / JPEG|*.svg;*.svgz;*.png;*.jpg;*.jpeg' }
    if ($Engine -eq 'ImageMagick') { return 'Images|*.jpg;*.jpeg;*.png;*.webp;*.bmp;*.tif;*.tiff' }
    return 'Images|*.jpg;*.jpeg;*.png;*.webp;*.tif;*.tiff'
}
function Get-SvgConversionEngine([string]$Format) {
    if ($Format -eq 'SVG') { return 'VTracer' }
    if ($Format -in @('JPG','PNG','WebP','TIFF','BMP','ICO')) { return 'ImageMagick' }
    return ''
}
function Get-SvgInputQueue([string]$Path) {
    if (Test-VectorInput $Path) { return 'svgconvert' }
    if (Test-VectorTraceInput $Path) { return 'svgtrace' }
    return ''
}
function Update-ImageConvertEngineFormats {
    if ($script:ImageConvertViewMode -eq 'svgconvert') {
        $engine = Get-SvgConversionEngine ([string]$script:IC.Format.SelectedItem.Content)
        $trace = $engine -eq 'VTracer'
        if (-not $trace -and $script:IC.Format.SelectedIndex -ge 0 -and $script:IC.Format.SelectedIndex -lt 6) { $script:SvgLastRasterFormat = $script:IC.Format.SelectedIndex }
        $script:IC.Engine.SelectedItem = $engine
        $queueKey = if ($trace) { 'svgtrace' } else { 'svgconvert' }
        $script:ImageConvertQueue = $script:ImageConvertQueues[$queueKey]
        if (-not [object]::ReferenceEquals($script:IC.Files.ItemsSource,$script:ImageConvertQueue)) {
            $script:IC.Files.ItemsSource = $script:ImageConvertQueue
            $script:IC.Status.Text = 'Ready. Add files to begin.'
            $script:IC.Progress.Value = 0
        }
        $script:IC.Subtitle.Text = if ($trace) { 'Image to vector  |  VTracer  |  Offline batch conversion' } else { 'Vector to image  |  ImageMagick  |  Offline batch conversion' }
        $script:IC.DropHint.Text = 'Drop SVG, SVGZ, PNG or JPEG files here'
        $script:IC.Help.Text = if ($trace) { 'VTracer traces raster artwork into SVG paths. Select a raster output to view the vector-to-image queue.' } else { 'ImageMagick renders self-contained vectors to images or icons. Select SVG output to view the image-to-vector queue.' }
        $script:IC.Add.ToolTip = New-HelpTip 'Add files' 'Add vector or raster files. The matching engine and output are selected automatically.'
        foreach ($choice in $script:IC.Format.Items) {
            $required = Get-SvgConversionEngine ([string]$choice.Content)
            $choice.IsEnabled = $required -in $script:IC.Engine.Items
            $choice.ToolTip = New-HelpTip ([string]$choice.Content) $(if ($choice.IsEnabled) { "Automatically uses $required." } else { "$required is not installed." })
        }
        Update-ImageConvertQueue
        return
    }
    $engine = [string]$script:IC.Engine.SelectedItem
    $script:IC.Add.ToolTip = New-HelpTip 'Add files' 'Select raster images. Use SVG Converter for vector files.'
    foreach ($choice in $script:IC.Format.Items) {
        $choice.IsEnabled = $engine -eq 'ImageMagick' -or $choice.Content -notin @('ICO','BMP')
        $choice.ToolTip = if ($engine -ne 'ImageMagick' -and $choice.Content -in @('ICO','BMP')) {
            New-HelpTip "$($choice.Content) - ImageMagick only" 'Select ImageMagick as the conversion engine to enable this format.'
        } else { New-HelpTip ([string]$choice.Content) "Convert to $($choice.Content)." }
    }
    if (-not $script:IC.Format.SelectedItem) { $script:IC.Format.SelectedIndex = 0 }
    elseif ($engine -ne 'ImageMagick' -and $script:IC.Format.SelectedItem.Content -in @('ICO','BMP')) {
        $script:IC.Status.Text = 'ICO and BMP conversion require ImageMagick. Select that engine to enable these formats.'
        $script:IC.Format.SelectedIndex = 0
    }
    Update-ImageConvertQueue
}
function Update-ImageConvertControls {
    $engine = [string]$script:IC.Engine.SelectedItem
    $ico = $script:IC.Format.SelectedItem.Content -eq 'ICO'
    $idle = -not $script:ImageConvertBatch
    $trace = $engine -eq 'VTracer'
    if ($script:IC.TracePanel) {
        $script:IC.TracePanel.Visibility = if ($trace) { 'Visible' } else { 'Collapsed' }
        foreach ($panel in @('QualityPanel','EdgePanel','IconPanel','RenderPanel')) { $script:IC[$panel].Visibility = if ($trace) { 'Collapsed' } else { 'Visible' } }
        $script:IC.TracePanel.IsEnabled = $idle -and $trace
        $script:IC.TracePrecision.IsEnabled = $script:IC.TracePreset.SelectedItem -ne 'Black & white'
        $script:IC.Preview.Visibility = if ($trace) { 'Visible' } else { 'Collapsed' }
        $script:IC.Preview.IsEnabled = $idle -and $trace -and (Test-Path -LiteralPath $script:ImageConvertTools.ImageMagick -PathType Leaf) -and ($script:IC.Files.SelectedItems.Count -eq 1 -or $script:ImageConvertQueue.Count -eq 1)
    }
    if ($script:IC.VectorDpi) { $script:IC.VectorDpi.IsEnabled = $idle -and $engine -eq 'ImageMagick' }
    $script:IC.Engine.IsEnabled = $idle -and $script:ImageConvertViewMode -eq 'imageconvert' -and $script:IC.Engine.Items.Count -gt 1
    $script:IC.Add.IsEnabled = $idle -and $script:IC.Engine.Items.Count -gt 0
    if ($idle -and -not $engine) { $script:IC.Status.Text = 'Required image engine is not installed.' }
    $script:IC.IconSize.IsEnabled = $idle -and $ico
    $script:IC.Edge.IsEnabled = $idle -and -not $ico -and -not $trace
    $script:IC.Metadata.IsEnabled = $idle -and -not $trace
    $script:IC.Quality.IsEnabled = $idle -and -not $trace -and $script:IC.Format.SelectedItem.Content -in @('JPG','WebP')
    $script:IC.Start.IsEnabled = $idle -and $script:ImageConvertQueue.Count -gt 0 -and [bool]$engine
    $script:IC.Remove.IsEnabled = $idle -and $script:IC.Files.SelectedItems.Count -gt 0
    $script:IC.Clear.IsEnabled = $idle -and $script:ImageConvertQueue.Count -gt 0
    Update-ConversionOutputDisplay $script:IC.Output $script:ImageConvertQueue ([string]$script:IC.Format.SelectedItem.Content).ToLowerInvariant() 'OutputPath'
}
function Update-ImageConvertQueue {
    $script:IC.Count.Text = "$($script:ImageConvertQueue.Count) files"
    if ($script:ImageConvertViewMode -eq 'svgconvert') {
        $otherKey = if ($script:IC.Format.SelectedItem.Content -eq 'SVG') { 'svgconvert' } else { 'svgtrace' }
        $otherCount = $script:ImageConvertQueues[$otherKey].Count
        if ($otherCount) { $script:IC.Count.Text += "  |  $otherCount in other direction" }
    }
    $script:IC.Empty.Visibility = if ($script:ImageConvertQueue.Count) { 'Collapsed' } else { 'Visible' }
    $script:IC.Files.Items.Refresh()
    Update-ImageConvertControls
}
function Add-ImageConvertFiles([string[]]$Paths) {
    if ($script:ImageConvertBatch) { return }
    $skipped = 0
    $firstDirection = ''
    foreach ($path in $Paths) {
        try {
            $full = Get-LocalPath $path
            $queue = $script:ImageConvertQueue
            if ($script:ImageConvertViewMode -eq 'svgconvert') {
                $direction = Get-SvgInputQueue $full
                if (-not $direction) { throw 'Unsupported SVG converter input.' }
                $required = if ($direction -eq 'svgtrace') { 'VTracer' } else { 'ImageMagick' }
                if ($required -notin $script:IC.Engine.Items) { throw 'Required engine is not installed.' }
                $queue = $script:ImageConvertQueues[$direction]
                if (-not $firstDirection) { $firstDirection = $direction }
            } elseif (-not $script:ImageConvertCoders.ContainsKey([IO.Path]::GetExtension($full))) { throw 'Unsupported raster image format.' }
            if ($full -in @($queue | ForEach-Object Path)) { continue }
            $queue.Add([pscustomobject]@{Path=$full;Name=[IO.Path]::GetFileName($full);Status='Queued';OutputPath=''})
        } catch { $skipped++ }
    }
    if ($firstDirection) {
        $script:IC.Format.SelectedIndex = if ($firstDirection -eq 'svgtrace') { 6 } else { $script:SvgLastRasterFormat }
        Update-ImageConvertEngineFormats
    }
    $script:IC.Status.Text = if ($skipped) { "Skipped $skipped unsupported or non-local files." } else { 'Ready to convert.' }
    Update-ImageConvertQueue
}
function Set-ImageConvertBusy([bool]$Busy) {
    foreach ($key in @('Engine','Format','Metadata','Output','Browse','Add')) { $script:IC[$key].IsEnabled = -not $Busy }
    $script:IC.Cancel.IsEnabled = $Busy
    Update-ImageConvertControls
}

# 03 | Command construction and isolated output staging
function Get-ImageConvertArguments($Settings,[string]$InputPath,[string]$Stage,[switch]$Vector) {
    $ext = [IO.Path]::GetExtension($InputPath).ToLowerInvariant()
    $format = $Settings.Format.ToLowerInvariant()
    if ($Settings.Engine -eq 'ImageMagick') {
        if ($Vector) {
            # Stream validated SVG to the bundled renderer; external delegates stay disabled.
            $argsList = @('-limit','time','300','-limit','width','8192','-limit','height','8192','-background','none','-density',[string]$Settings.VectorDpi,'SVG:-')
        } else {
            $coder = $script:ImageConvertCoders[$ext]
            if (-not $coder) { throw 'Unsupported image input.' }
            $argsList = @('-limit','time','300',"${coder}:${InputPath}[0]",'-auto-orient')
        }
        if ($Settings.Strip) { $argsList += '-strip' }
        if ($format -eq 'ico') {
            $size = if ($Settings.IconSize -eq 'Multi-resolution') { '256' } else { $Settings.IconSize }
            $argsList += @('-resize',"${size}x${size}",'-background','none','-gravity','center','-extent',"${size}x${size}")
            if ($Settings.IconSize -eq 'Multi-resolution') { $argsList += @('-define','icon:auto-resize=256,128,64,48,32,16') }
        } elseif ($Settings.Edge -ne 'Original') { $argsList += @('-resize',"$($Settings.Edge)x$($Settings.Edge)>") }
        if ($format -eq 'jpg') { $argsList += @('-background','white','-alpha','remove','-alpha','off','-quality',[string]$Settings.Quality) }
        if ($format -eq 'webp') { $argsList += @('-quality',[string]$Settings.Quality) }
        $outputCoder = if ($format -eq 'jpg') { 'JPEG' } else { $format.ToUpperInvariant() }
        return $argsList + "${outputCoder}:$(Join-Path $Stage "image.$format")"
    }
    if ($format -notin @('jpg','png','webp','tiff') -or $ext -notin @('.jpg','.jpeg','.png','.webp','.tif','.tiff')) { throw 'This format requires ImageMagick.' }
    $target = if ($format -eq 'jpg') { 'jpeg' } else { $format }
    $source = switch ($ext) { '.jpg' {'jpeg'} '.jpeg' {'jpeg'} '.tif' {'tiff'} default {$ext.Substring(1)} }
    $argsList = @(if ($format -in @('jpg','webp')) { '--quality'; [string]$Settings.Quality } else { '--lossless' })
    if ($source -ne $target) { $argsList += @('--format',$target) }
    if ($Settings.Edge -ne 'Original') { $argsList += @('--long-edge',$Settings.Edge,'--no-upscale') }
    if ($Settings.Strip) { $argsList += '--keep-orientation' } else { $argsList += '--exif' }
    return $argsList + @('--output',$Stage,$InputPath)
}
function Clear-ImageConvertStage {
    if (-not $script:ImageConvertStage) { return }
    try {
        $stage = Get-LocalPath $script:ImageConvertStage -Directory
        foreach ($file in @(Get-ChildItem -LiteralPath $stage -File -Force)) {
            if (-not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { [IO.File]::Delete($file.FullName) }
        }
        [IO.Directory]::Delete($stage,$false)
    } catch {}
    $script:ImageConvertStage = $null
}

# 04 | Sequential conversion, cancellation and bounded runtime
function Start-NextImageConversion {
    while (-not $script:ImageConvertCancelled -and $script:ImageConvertBatch.Index -lt $script:ImageConvertBatch.Items.Count) {
        $item = $script:ImageConvertBatch.Items[$script:ImageConvertBatch.Index]
        $script:ImageConvertBatch.Index++
        $script:ImageConvertCurrent = $item
        try {
            $inputPath = Get-LocalPath $item.Path
            $settings = $script:ImageConvertBatch.Settings
            $folder = Get-LocalPath $settings.Output -Directory
            $script:ImageConvertStage = Join-Path $folder ('mf-image-' + [guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory($script:ImageConvertStage)
            [void](Get-LocalPath $script:ImageConvertStage -Directory)
            if ($settings.Engine -eq 'VTracer') {
                if ((Get-Item -LiteralPath $inputPath).Length -gt 64MB) { throw 'VTracer input exceeds the 64 MiB limit.' }
                $arguments = Get-VectorTraceArguments $settings $inputPath $script:ImageConvertStage
                $script:ImageConvertJob = Start-Engine $script:ImageConvertTools[$settings.Engine] $arguments
            } elseif ($script:ImageConvertViewMode -eq 'svgconvert') {
                if ($settings.Engine -ne 'ImageMagick') { throw 'SVG and SVGZ require ImageMagick.' }
                if (-not (Test-VectorInput $inputPath)) { throw 'Only SVG and SVGZ are supported here.' }
                $safeInput = Write-SafeVectorInput $inputPath $script:ImageConvertStage $settings.VectorDpi
                $arguments = Get-ImageConvertArguments $settings $safeInput $script:ImageConvertStage -Vector
                $safeBytes = [IO.File]::ReadAllBytes((Get-LocalPath $safeInput))
                if ($safeBytes.Length -gt 8MB) { throw 'Prepared SVG exceeds the rendering limit.' }
                $script:ImageConvertJob = Start-Engine $script:ImageConvertTools[$settings.Engine] $arguments -InputBytes $safeBytes
            } else {
                $arguments = Get-ImageConvertArguments $settings $inputPath $script:ImageConvertStage
                $script:ImageConvertJob = Start-Engine $script:ImageConvertTools[$settings.Engine] $arguments
            }
            $script:ImageConvertTimeout = $false
            $item.Status = 'Converting'; $script:IC.Status.Text = "Converting $($item.Name)"
            Update-ImageConvertQueue; return
        } catch { $item.Status = 'Failed: ' + $_.Exception.Message; Clear-ImageConvertStage }
    }
    foreach ($item in $script:ImageConvertQueue) { if ($item.Status -eq 'Queued') { $item.Status = 'Cancelled' } }
    $done = @($script:ImageConvertQueue | Where-Object Status -eq 'Completed').Count
    $failed = @($script:ImageConvertQueue | Where-Object Status -like 'Failed*').Count
    $cancelled = @($script:ImageConvertQueue | Where-Object Status -eq 'Cancelled').Count
    $folder = $script:ImageConvertBatch.Settings.Output
    $detail = if ($done -eq 1) { [string](@($script:ImageConvertQueue | Where-Object Status -eq 'Completed')[0].OutputPath) } else { '' }
    $singleOutput = if ($script:ImageConvertQueue.Count -eq 1 -and $done -eq 1) { $detail } else { '' }
    $script:IC.Status.Text = "Finished: $done completed, $failed failed." + $(if ($script:ImageConvertCancelled) { ' Cancelled.' })
    $script:ImageConvertTimer.Stop()
    $script:ImageConvertBatch = $null; $script:ImageConvertCurrent = $null
    $script:IC.Progress.IsIndeterminate = $false; $script:IC.Progress.Value = 0
    Set-ImageConvertBusy $false; Update-ImageConvertQueue
    $tool = if ($script:ImageConvertViewMode -eq 'svgconvert') { 'SVG conversion' } else { 'Image conversion' }
    Show-MediaForgeCompletion -Owner $script:Window -Tool $tool -Completed $done -Failed $failed -Cancelled $cancelled -OutputFolders $folder -OutputFile $singleOutput -Detail $detail
}
$script:ImageConvertTimer = New-Object Windows.Threading.DispatcherTimer
$script:ImageConvertTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:ImageConvertTimer.Add_Tick({
    $job = $script:ImageConvertJob
    if (-not $job) { return }
    Complete-EngineInput $job
    if (-not $job.Process.HasExited) {
        if (([DateTime]::UtcNow - $job.Started).TotalSeconds -ge 300) { $script:ImageConvertTimeout = $true }
        if ($script:ImageConvertTimeout -or $script:ImageConvertCancelled) { Stop-EngineJob $job }
        return
    }
    $item = $script:ImageConvertCurrent
    try {
        if ($script:ImageConvertCancelled) { $item.Status = 'Cancelled' }
        elseif ($script:ImageConvertTimeout) { throw 'Conversion timed out.' }
        elseif ($job.InputError) { throw $job.InputError }
        elseif ($job.InputTask) { throw 'ImageMagick exited before reading the prepared SVG.' }
        elseif ($job.Process.ExitCode -ne 0) { throw 'Image engine could not convert this file.' }
        else {
            $settings = $script:ImageConvertBatch.Settings
            $format = $settings.Format.ToLowerInvariant()
            $acceptable = switch ($format) { 'jpg' { @('.jpg','.jpeg') } 'tiff' { @('.tif','.tiff') } default { ".$format" } }
            $files = @(Get-ChildItem -LiteralPath $script:ImageConvertStage -File | Where-Object { $_.Extension -in $acceptable -and $_.Length -gt 0 })
            if ($files.Count -ne 1) { throw 'Expected exactly one converted image.' }
            $src = Get-LocalPath $files[0].FullName
            if ($settings.Engine -eq 'VTracer') { Assert-VectorTraceOutput $src }
            $dest = Get-UniqueOutput $item.Path (Get-LocalPath $settings.Output -Directory) $format
            [IO.File]::Move($src,$dest)
            $item.OutputPath = $dest
            $item.Status = 'Completed'
        }
    } catch { $item.Status = 'Failed: ' + $_.Exception.Message }
    finally { Close-EngineJob $job; $script:ImageConvertJob = $null; Clear-ImageConvertStage }
    $script:IC.Progress.Value = 100 * $script:ImageConvertBatch.Index / $script:ImageConvertBatch.Items.Count
    Update-ImageConvertQueue; Start-NextImageConversion
})

# 05 | UI handlers and validation
function Select-ImageConvertView([string]$Mode) {
    if ($script:ImageConvertBatch -or $Mode -notin @('imageconvert','svgconvert')) { return }
    $script:ImageConvertViewMode = $Mode
    $script:IC = $script:ImageConvertViews[$Mode]
    $script:ImageConvertQueue = $script:ImageConvertQueues[$Mode]
    Update-ImageConvertEngineFormats
}
foreach ($mode in @('imageconvert','svgconvert')) {
    $script:IC = $script:ImageConvertViews[$mode]
    $script:IC.Engine.Add_SelectionChanged({ param($sender,$e) if ($sender -eq $script:IC.Engine -and $script:ImageConvertViewMode -eq 'imageconvert') { Update-ImageConvertEngineFormats } })
    $script:IC.Format.Add_SelectionChanged({
        param($sender,$e)
        if ($sender -eq $script:IC.Format) {
            if ($script:ImageConvertViewMode -eq 'svgconvert') { Update-ImageConvertEngineFormats } else { Update-ImageConvertControls }
        }
    })
    $script:IC.Files.Add_SelectionChanged({ param($sender,$e) if ($sender -eq $script:IC.Files) { Update-ImageConvertControls } })
    if ($script:IC.TracePreset) { $script:IC.TracePreset.Add_SelectionChanged({ param($sender,$e) if ($sender -eq $script:IC.TracePreset) { Update-ImageConvertControls } }) }
    if ($script:IC.Preview) { $script:IC.Preview.Add_Click({
        if ($script:ImageConvertBatch -or $script:IC.Engine.SelectedItem -ne 'VTracer') { return }
        $row = if ($script:IC.Files.SelectedItems.Count -eq 1) { $script:IC.Files.SelectedItems[0] } elseif ($script:ImageConvertQueue.Count -eq 1) { $script:ImageConvertQueue[0] } else { $null }
        if (-not $row) { return }
        try {
            $initial=[pscustomobject]@{TracePreset=[string]$script:IC.TracePreset.SelectedItem;TraceMode=[string]$script:IC.TraceMode.SelectedItem;TracePrecision=[int]$script:IC.TracePrecision.SelectedItem;TraceSpeckle=[int]$script:IC.TraceSpeckle.SelectedItem}
            $result = Show-VectorTracePreview $script:Window $row.Path $initial
            if ($result) {
                $script:IC.TracePreset.SelectedItem=$result.TracePreset; $script:IC.TraceMode.SelectedItem=$result.TraceMode
                $script:IC.TracePrecision.SelectedItem=$result.TracePrecision; $script:IC.TraceSpeckle.SelectedItem=$result.TraceSpeckle
                $script:IC.Status.Text='Preview settings applied to the SVG conversion queue.'
            }
        } catch { $script:IC.Status.Text='Preview: '+$_.Exception.Message }
    }) }
    $script:IC.Add.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Multiselect = $true; $dialog.Filter = Get-ImageConvertFileFilter ([string]$script:IC.Engine.SelectedItem) $script:ImageConvertViewMode
        if ($dialog.ShowDialog($script:Window)) { Add-ImageConvertFiles $dialog.FileNames }
    })
    $script:IC.Remove.Add_Click({ foreach ($item in @($script:IC.Files.SelectedItems)) { [void]$script:ImageConvertQueue.Remove($item) }; Update-ImageConvertQueue })
    $script:IC.Clear.Add_Click({ $script:ImageConvertQueue.Clear(); Update-ImageConvertQueue })
    $script:IC.Browse.Add_Click({
        $dialog = New-Object Windows.Forms.FolderBrowserDialog
        try { if ($dialog.ShowDialog() -eq 'OK') { Set-ConversionOutputFolder $script:IC.Output (Get-LocalPath $dialog.SelectedPath -Directory); Update-ImageConvertControls } } catch { $script:IC.Status.Text = $_.Exception.Message } finally { $dialog.Dispose() }
    })
    $script:IC.Open.Add_Click({
        try {
            $dir = Get-LocalPath (Get-ConversionOutputFolder $script:IC.Output) -Directory
            $file = Get-ConversionCompletedFile $script:IC.Output $script:ImageConvertQueue ([string]$script:IC.Format.SelectedItem.Content).ToLowerInvariant() 'OutputPath'
            Open-MediaForgeOutput $dir $file
        } catch { $script:IC.Status.Text = $_.Exception.Message }
    })
    $script:IC.Start.Add_Click({
        try {
            $dpi = if ($script:IC.VectorDpi) { [int]$script:IC.VectorDpi.SelectedItem } else { 96 }
            $settings = [pscustomobject]@{Engine=[string]$script:IC.Engine.SelectedItem;Format=[string]$script:IC.Format.SelectedItem.Content;Quality=[int]$script:IC.Quality.SelectedItem;Edge=[string]$script:IC.Edge.SelectedItem;IconSize=[string]$script:IC.IconSize.SelectedItem;VectorDpi=$dpi;Strip=[bool]$script:IC.Metadata.IsChecked;Output=(Get-LocalPath (Get-ConversionOutputFolder $script:IC.Output) -Directory)}
            if ($script:ImageConvertViewMode -eq 'svgconvert' -and $settings.Engine -ne (Get-SvgConversionEngine $settings.Format)) { throw 'The required automatic conversion engine is unavailable.' }
            if (-not $script:IC.Format.SelectedItem.IsEnabled -or -not $script:ImageConvertQueue.Count -or -not $settings.Engine) { throw 'Choose an available engine, format and input files.' }
            if ($script:ImageConvertViewMode -eq 'svgconvert' -and $settings.Engine -eq 'VTracer') {
                $settings | Add-Member NoteProperty TracePreset ([string]$script:IC.TracePreset.SelectedItem)
                $settings | Add-Member NoteProperty TraceMode ([string]$script:IC.TraceMode.SelectedItem)
                $settings | Add-Member NoteProperty TracePrecision ([int]$script:IC.TracePrecision.SelectedItem)
                $settings | Add-Member NoteProperty TraceSpeckle ([int]$script:IC.TraceSpeckle.SelectedItem)
            }
            foreach ($item in $script:ImageConvertQueue) { $item.Status = 'Queued'; $item.OutputPath = '' }
            $script:ImageConvertCancelled = $false
            $script:ImageConvertBatch = [pscustomobject]@{Items=@($script:ImageConvertQueue);Index=0;Settings=$settings}
            $script:IC.Progress.Value = 0
            Set-ImageConvertBusy $true
            $script:ImageConvertTimer.Start()
            Start-NextImageConversion
        } catch { $script:IC.Status.Text = $_.Exception.Message }
    })
    $script:IC.Cancel.Add_Click({ $script:ImageConvertCancelled = $true; $script:IC.Status.Text = 'Cancelling...' })
}
$script:Window.Add_Closing({ param($sender,$e) if ($script:ImageConvertBatch) { $e.Cancel = $true; $script:IC.Status.Text = 'Cancel the active image conversion before closing.' } })
Select-ImageConvertView 'svgconvert'
Select-ImageConvertView 'imageconvert'
function Test-ImageConverterView {
    if ($script:IC.Quality.SelectedItem -ne 100) { throw 'Default image conversion quality failed.' }
    if ($script:IC.VectorDpi -or $script:ImageConvertViewMode -ne 'imageconvert') { throw 'Raster view must not include vector controls.' }
    if ('CaesiumCLT' -in $script:IC.Engine.Items) {
        $script:IC.Engine.SelectedItem = 'CaesiumCLT'
        if ($script:IC.Format.Items[5].IsEnabled) { throw 'CaesiumCLT must not offer ICO.' }
        if ((Get-ImageConvertFileFilter 'CaesiumCLT') -match '\*\.svg') { throw 'Raster file picker must not offer vector input.' }
        if ($script:IC.Format.Items[5].ToolTip.Content.Children[1].TextWrapping -ne 'Wrap') { throw 'ICO tooltip wrapping failed.' }
        $settings = [pscustomobject]@{Engine='CaesiumCLT';Format='PNG';Edge='Original';Strip=$false}
        $arguments = @(Get-ImageConvertArguments $settings 'C:\sample.jpg' 'C:\output')
        if ('--lossless' -notin $arguments -or '--format' -notin $arguments -or 'png' -notin $arguments) { throw 'CaesiumCLT conversion arguments failed.' }
    }
    if ('ImageMagick' -in $script:IC.Engine.Items) {
        $script:IC.Engine.SelectedItem = 'ImageMagick'; $script:IC.Format.SelectedIndex = 5
        if ((Get-ImageConvertFileFilter 'ImageMagick') -match '\*\.svg') { throw 'Raster file picker must not offer vector input.' }
        if (-not $script:IC.IconSize.IsEnabled -or $script:IC.Edge.IsEnabled) { throw 'ICO size controls failed.' }
        $settings = [pscustomobject]@{Engine='ImageMagick';Format='ICO';IconSize='Multi-resolution';Strip=$false}
        if ('icon:auto-resize=256,128,64,48,32,16' -notin (Get-ImageConvertArguments $settings 'C:\sample.png' 'C:\output')) { throw 'Multi-resolution ICO arguments failed.' }
    }
    $script:IC.Format.SelectedIndex = 0
}
function Test-SvgConverterView {
    if ($script:ImageConvertViewMode -ne 'svgconvert' -or $script:IC.VectorDpi.SelectedItem -ne 96 -or 'CaesiumCLT' -in $script:IC.Engine.Items) { throw 'SVG converter controls failed.' }
    if ((Get-ImageConvertFileFilter 'ImageMagick' 'svgconvert') -ne 'SVG / SVGZ and PNG / JPEG|*.svg;*.svgz;*.png;*.jpg;*.jpeg') { throw 'SVG file filter failed.' }
    if ((Get-SvgInputQueue 'C:\sample.svgz') -ne 'svgconvert' -or (Get-SvgInputQueue 'C:\sample.jpg') -ne 'svgtrace' -or (Get-SvgConversionEngine 'ICO') -ne 'ImageMagick' -or (Get-SvgConversionEngine 'SVG') -ne 'VTracer') { throw 'Automatic SVG routing failed.' }
    if ([object]::ReferenceEquals($script:ImageConvertQueues.imageconvert,$script:ImageConvertQueues.svgconvert)) { throw 'Raster and vector queues must be separate.' }
    if ('ImageMagick' -in $script:IC.Engine.Items) {
        $script:IC.Format.SelectedIndex = 1
        if ($script:IC.Engine.SelectedItem -ne 'ImageMagick' -or $script:IC.Engine.IsEnabled -or $script:IC.TracePanel.Visibility -ne 'Collapsed' -or $script:IC.Preview.Visibility -ne 'Collapsed') { throw 'Automatic ImageMagick selection failed.' }
        $settings = [pscustomobject]@{Engine='ImageMagick';Format='ICO';IconSize='Multi-resolution';Strip=$false;VectorDpi=96}
        $vectorArgs = @(Get-ImageConvertArguments $settings 'C:\vector-input.svg' 'C:\output' -Vector)
        if ('-density' -notin $vectorArgs -or '96' -notin $vectorArgs -or 'SVG:-' -notin $vectorArgs) { throw 'Vector rendering arguments failed.' }
        Test-VectorInputPreparation
    }
    if ('VTracer' -in $script:IC.Engine.Items) {
        $script:IC.Format.SelectedIndex = 6
        if ($script:IC.Engine.SelectedItem -ne 'VTracer' -or $script:IC.Engine.IsEnabled -or $script:IC.Format.SelectedItem.Content -ne 'SVG' -or $script:IC.VectorDpi.IsEnabled -or $script:IC.TracePanel.Visibility -ne 'Visible' -or $script:IC.Preview.Visibility -ne 'Visible') { throw 'Automatic VTracer selection failed.' }
        if (-not [object]::ReferenceEquals($script:ImageConvertQueue,$script:ImageConvertQueues.svgtrace)) { throw 'Vector tracing queue failed.' }
        if ((Get-ImageConvertFileFilter 'VTracer' 'svgconvert') -notmatch '\*\.svg;\*\.svgz;\*\.png') { throw 'Combined SVG file filter failed.' }
        $traceSettings = [pscustomobject]@{Format='SVG';TracePreset='Poster';TraceMode='Spline';TracePrecision=6;TraceSpeckle=4}
        Show-VectorTracePreview $script:Window 'C:\sample.png' $traceSettings -ValidateUI
        $traceArgs = @(Get-VectorTraceArguments $traceSettings 'C:\sample.png' 'C:\output')
        if ('--preset' -notin $traceArgs -or 'poster' -notin $traceArgs -or 'C:\output\image.svg' -notin $traceArgs) { throw 'VTracer arguments failed.' }
        $script:IC.TracePreset.SelectedItem = 'Black & white'
        if ($script:IC.TracePrecision.IsEnabled) { throw 'Black-and-white precision control failed.' }
        $script:IC.TracePreset.SelectedItem = 'Poster'
    }
    if ('ImageMagick' -in $script:IC.Engine.Items) { $script:IC.Format.SelectedIndex = 1 }
}
